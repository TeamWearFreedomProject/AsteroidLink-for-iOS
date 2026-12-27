import Foundation
import Network
import Darwin

/// Explicitly enabled, foreground-first TCP relay over the iPhone's Wi-Fi.
/// Does NOT make iOS a router or supply a VPN. Access to non-public destinations
/// and arbitrary ports is intentionally disabled in this first prototype.
final class NetBridgeProxy {
    var onSend: ((BridgeFrame, (() -> Void)?) -> Void)?
    var onStatus: ((String) -> Void)?
    var onTraffic: ((Int, Int) -> Void)?

    private let queue = DispatchQueue(label: "org.teamwearfreedom.netbridge", qos: .userInitiated)
    private let resolver = DispatchQueue(label: "org.teamwearfreedom.netbridge.dns", qos: .utility, attributes: .concurrent)
    private var resolving: [UInt16: UUID] = [:]
    private var connections: [UInt16: NWConnection] = [:]
    private var active = false
    private var receivePayloadLimit = 384
    private var openedAt: [UInt16: Date] = [:]
    private var bytesUp: [UInt16: Int] = [:]
    private var bytesDown: [UInt16: Int] = [:]

    func start(maxPayload: Int) {
        queue.async {
            self.receivePayloadLimit = max(1, min(512, maxPayload))
            self.active = true
            self.report("Wi-Fi限定TCPプロキシを開始")
        }
    }

    func stop() {
        queue.async {
            self.active = false
            let all = Array(self.connections.values)
            self.connections.removeAll()
            self.resolving.removeAll()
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
                    guard let self, self.active, self.connections[frame.streamID] === conn else { return }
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
        guard connections[frame.streamID] == nil, resolving[frame.streamID] == nil,
              let nwPort = NWEndpoint.Port(rawValue: port) else {
            fail(frame.streamID, reason: "Invalid or duplicate stream")
            return
        }
        let id = frame.streamID
        let ticket = UUID()
        resolving[id] = ticket
        resolver.async { [weak self] in
            let address = Self.resolvePublicIPv4(host)
            guard let self else { return }
            self.queue.async {
                guard self.active, self.resolving[id] == ticket else { return }
                self.resolving.removeValue(forKey: id)
                guard let address else { self.fail(id, reason: "No permitted public IPv4 address"); return }
                self.connect(id, address: address, port: nwPort)
            }
        }
        queue.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, self.resolving[id] == ticket else { return }
            self.resolving.removeValue(forKey: id)
            self.fail(id, reason: "DNS lookup timeout")
        }
    }

    private func connect(_ id: UInt16, address: IPv4Address, port: NWEndpoint.Port) {
        let params = NWParameters.tcp
        params.requiredInterfaceType = .wifi
        // Pin the validated numeric address; do not resolve the hostname again.
        let conn = NWConnection(host: .ipv4(address), port: port, using: params)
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
                self.close(id)
            case .cancelled:
                self.connections.removeValue(forKey: id)
            default: break
            }
        }
        conn.start(queue: queue)
    }

    private func receiveMore(_ id: UInt16, connection conn: NWConnection) {
        guard active, connections[id] === conn else { return }
        conn.receive(minimumIncompleteLength: 1, maximumLength: receivePayloadLimit) {
            [weak self, weak conn] content, _, complete, error in
            guard let self, let conn, self.active,
                  self.connections[id] === conn else { return }
            let advance: () -> Void = { [weak self, weak conn] in
                guard let self, let conn else { return }
                self.queue.async {
                    guard self.active, self.connections[id] === conn else { return }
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
            if let content, !content.isEmpty {
                self.bytesDown[id, default: 0] += content.count
                self.reportTraffic(up: 0, down: content.count)
                // Only read the next TCP chunk once the last BLE fragment is acknowledged.
                self.emit(BridgeFrame(kind: .data, streamID: id, payload: content), completion: advance)
            } else {
                advance()
            }
        }
    }

    private func close(_ id: UInt16, informWatch: Bool = true) {
        resolving.removeValue(forKey: id)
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
        ["example.com", "speed.cloudflare.com", "release.asteroidos.org"].contains(host.lowercased())
    }

    private static func resolvePublicIPv4(_ host: String) -> IPv4Address? {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return nil }
        defer { freeaddrinfo(first) }
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let item = cursor {
            cursor = item.pointee.ai_next
            guard item.pointee.ai_family == AF_INET,
                  let sockaddr = item.pointee.ai_addr,
                  item.pointee.ai_addrlen >= socklen_t(MemoryLayout<sockaddr_in>.size) else { continue }
            let address = sockaddr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            let n = UInt32(bigEndian: address)
            let a = Int(n >> 24), b = Int((n >> 16) & 255), c = Int((n >> 8) & 255), d = Int(n & 255)
            // Reject special-use, loopback, link-local, private, CGNAT, documentation,
            // benchmark and multicast space. Only exact approved DNS names are resolved.
            if a == 0 || a == 10 || a == 127 || a >= 224 ||
                (a == 100 && (64...127).contains(b)) ||
                (a == 169 && b == 254) || (a == 172 && (16...31).contains(b)) ||
                (a == 192 && (b == 168 || (b == 0 && (c == 0 || c == 2)) || (b == 88 && c == 99))) ||
                (a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100))) ||
                (a == 203 && b == 0 && c == 113) { continue }
            if let ip = IPv4Address("\(a).\(b).\(c).\(d)") { return ip }
        }
        return nil
    }

    private func emit(_ frame: BridgeFrame, completion: (() -> Void)? = nil) {
        DispatchQueue.main.async { [weak self] in self?.onSend?(frame, completion) }
    }
    private func report(_ message: String) {
        DispatchQueue.main.async { [weak self] in self?.onStatus?(message) }
    }
    private func reportTraffic(up: Int, down: Int) {
        DispatchQueue.main.async { [weak self] in self?.onTraffic?(up, down) }
    }
}
