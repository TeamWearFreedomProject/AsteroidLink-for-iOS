import Foundation
import Network

/// Explicitly enabled, foreground-first TCP relay over the iPhone's Wi-Fi.
/// Does NOT make iOS a router or supply a VPN. Access to non-public destinations
/// and arbitrary ports is intentionally disabled in this first prototype.
final class NetBridgeProxy {
    var onSend: ((BridgeFrame) -> Void)?
    var onStatus: ((String) -> Void)?
    var onTraffic: ((Int, Int) -> Void)?

    private let queue = DispatchQueue(label: "org.teamwearfreedom.netbridge", qos: .userInitiated)
    private var connections: [UInt16: NWConnection] = [:]
    private var active = false
    private var openedAt: [UInt16: Date] = [:]
    private var bytesUp: [UInt16: Int] = [:]
    private var bytesDown: [UInt16: Int] = [:]

    func start() {
        queue.async {
            self.active = true
            self.report("Wi-Fi限定TCPプロキシを開始")
        }
    }

    func stop() {
        queue.async {
            self.active = false
            let all = Array(self.connections.values)
            self.connections.removeAll()
            self.openedAt.removeAll()
            self.bytesUp.removeAll()
            self.bytesDown.removeAll()
            all.forEach { $0.cancel() }
            self.report("NetBridgeを停止")
        }
    }

    func receive(_ frame: BridgeFrame) {
        queue.async {
            guard self.active else { return }
            switch frame.kind {
            case .open:
                self.open(frame)
            case .data:
                guard let conn = self.connections[frame.streamID] else { return }
                conn.send(content: frame.payload, completion: .contentProcessed { [weak self] error in
                    guard let self else { return }
                    if let error {
                        self.report("TCP書き込みエラー: \(error.localizedDescription)")
                        self.close(frame.streamID)
                    } else {
                        self.bytesUp[frame.streamID, default: 0] += frame.payload.count
                        self.reportTraffic(up: frame.payload.count, down: 0)
                    }
                })
            case .close, .openFail:
                self.close(frame.streamID, informWatch: false)
            case .ping:
                self.emit(BridgeFrame(kind: .pong, streamID: frame.streamID, payload: Data()))
            case .openOK, .pong:
                break
            }
        }
    }

    private func open(_ frame: BridgeFrame) {
        guard frame.payload.count >= 3 else {
            fail(frame.streamID, reason: "invalid request")
            return
        }
        let b = [UInt8](frame.payload)
        let port = (UInt16(b[0]) << 8) | UInt16(b[1])
        guard port == 80 || port == 443 else {
            fail(frame.streamID, reason: "Only TCP ports 80 and 443 are enabled")
            return
        }
        guard let host = String(bytes: b.dropFirst(2), encoding: .utf8),
              validPublicHost(host) else {
            fail(frame.streamID, reason: "Host not permitted")
            return
        }
        guard connections[frame.streamID] == nil,
              let nwPort = NWEndpoint.Port(rawValue: port) else {
            fail(frame.streamID, reason: "Invalid or duplicate stream")
            return
        }
        let params = NWParameters.tcp
        params.requiredInterfaceType = .wifi
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        let id = frame.streamID
        connections[id] = conn
        openedAt[id] = Date()
        bytesUp[id] = 0
        bytesDown[id] = 0
        conn.stateUpdateHandler = { [weak self, weak conn] state in
            guard let self, let conn, self.active,
                  self.connections[id] === conn else { return }
            switch state {
            case .ready:
                self.emit(BridgeFrame(kind: .openOK, streamID: id, payload: Data()))
                self.receiveMore(id, connection: conn)
            case .failed(let error):
                self.fail(id, reason: error.localizedDescription)
                self.close(id, informWatch: false)
            case .cancelled:
                self.connections.removeValue(forKey: id)
            default: break
            }
        }
        conn.start(queue: queue)
    }

    private func receiveMore(_ id: UInt16, connection conn: NWConnection) {
        guard active, connections[id] === conn else { return }
        conn.receive(minimumIncompleteLength: 1, maximumLength: 384) {
            [weak self, weak conn] content, _, complete, error in
            guard let self, let conn, self.active,
                  self.connections[id] === conn else { return }
            if let content, !content.isEmpty {
                self.emit(BridgeFrame(kind: .data, streamID: id, payload: content))
                self.bytesDown[id, default: 0] += content.count
                self.reportTraffic(up: 0, down: content.count)
            }
            if complete || error != nil {
                let seconds = Int(Date().timeIntervalSince(self.openedAt[id] ?? Date()))
                let cause = error.map { String(describing: $0) } ?? "TCP EOF"
                self.report("stream \(id): \(cause); \(seconds)s; up=\(self.bytesUp[id, default: 0]) down=\(self.bytesDown[id, default: 0])")
                self.close(id)
            } else {
                self.receiveMore(id, connection: conn)
            }
        }
    }

    private func close(_ id: UInt16, informWatch: Bool = true) {
        guard let conn = connections.removeValue(forKey: id) else { return }
        conn.cancel()
        openedAt.removeValue(forKey: id)
        bytesUp.removeValue(forKey: id)
        bytesDown.removeValue(forKey: id)
        if informWatch {
            emit(BridgeFrame(kind: .close, streamID: id, payload: Data()))
        }
    }

    private func fail(_ id: UInt16, reason: String) {
        emit(BridgeFrame(kind: .openFail, streamID: id,
                         payload: Data(String(reason.prefix(150)).utf8)))
        report("TCP接続拒否: \(reason)")
    }

    private func validPublicHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.count <= 253,
              host.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return false }
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if h == "localhost" || h.hasSuffix(".local") || h.hasSuffix(".internal")
            || h.hasSuffix(".localhost") || h.hasSuffix(".test") { return false }
        if h.contains(":") { return false } // IPv6 and custom port are deferred.
        let parts = h.split(separator: ".")
        guard parts.count >= 2 else { return false }
        if parts.allSatisfy({ $0.allSatisfy({ $0.isNumber }) }) {
            guard parts.count == 4,
                  let a = UInt8(parts[0]), let b = UInt8(parts[1]),
                  UInt8(parts[2]) != nil, UInt8(parts[3]) != nil else { return false }
            if a == 0 || a == 10 || a == 127 || a >= 224 ||
               (a == 169 && b == 254) || (a == 172 && (16...31).contains(b)) ||
               (a == 192 && b == 168) || (a == 100 && (64...127).contains(b)) {
                return false
            }
            return true
        }
        return parts.allSatisfy { component in
            !component.isEmpty && component.count <= 63 &&
            !component.hasPrefix("-") && !component.hasSuffix("-") &&
            component.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }

    private func emit(_ frame: BridgeFrame) {
        DispatchQueue.main.async { [weak self] in self?.onSend?(frame) }
    }
    private func report(_ message: String) {
        DispatchQueue.main.async { [weak self] in self?.onStatus?(message) }
    }
    private func reportTraffic(up: Int, down: Int) {
        DispatchQueue.main.async { [weak self] in self?.onTraffic?(up, down) }
    }
}
