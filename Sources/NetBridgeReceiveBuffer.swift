import Foundation

/// Queue-confined, bounded TCP-to-BLE staging state. Pending bytes plus the
/// one in-flight BLE frame are counted against the limit.
final class NetBridgeReceiveBuffer {
    let limit: Int
    private var pending = Data()
    private(set) var inFlight = 0
    private(set) var received = 0
    private(set) var acknowledged = 0
    var reading = false
    var ready = false
    var terminal: String?

    init(limit: Int = 256 * 1024) { self.limit = max(1, limit) }
    var pendingCount: Int { pending.count }
    var available: Int { max(0, limit - pending.count - inFlight) }
    var canFinish: Bool { terminal != nil && !reading && pending.isEmpty && inFlight == 0 }

    @discardableResult func append(_ data: Data) -> Bool {
        guard data.count <= available else { return false }
        pending.append(data)
        received += data.count
        return true
    }

    func next(maxPayload: Int) -> Data? {
        guard inFlight == 0, !pending.isEmpty, maxPayload > 0 else { return nil }
        let count = min(maxPayload, pending.count)
        let data = Data(pending.prefix(count))
        pending.removeFirst(count)
        inFlight = count
        return data
    }

    @discardableResult func acknowledge() -> Int {
        let count = inFlight
        inFlight = 0
        acknowledged += count
        return count
    }
}
