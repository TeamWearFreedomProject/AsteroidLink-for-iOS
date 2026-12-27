import Foundation

/// NetBridge v1 BLE byte-stream framing.
/// 2-byte big-endian body length, 1-byte type, 2-byte stream id, payload.
/// GATT notifications/writes carry *fragments*, not necessarily full frames.
enum BridgeKind: UInt8 {
    case open = 1
    case openOK = 2
    case data = 3
    case close = 4
    case openFail = 5
    case ping = 6
    case pong = 7
}

struct BridgeFrame {
    let kind: BridgeKind
    let streamID: UInt16
    let payload: Data

    func encode() -> Data? {
        guard payload.count <= 512 else { return nil }
        let n = payload.count + 3
        return Data([
            UInt8(n >> 8), UInt8(n & 0xff),
            kind.rawValue,
            UInt8(streamID >> 8), UInt8(streamID & 0xff)
        ]) + payload
    }
}

struct BridgeFrameDecoder {
    private var bytes: [UInt8] = []

    mutating func reset() { bytes.removeAll(keepingCapacity: false) }

    mutating func feed(_ chunk: Data) -> [BridgeFrame] {
        guard !chunk.isEmpty else { return [] }
        if bytes.count + chunk.count > 32_768 {
            reset()
            return []
        }
        bytes.append(contentsOf: chunk)
        var frames: [BridgeFrame] = []
        while bytes.count >= 2 {
            let bodyLength = (Int(bytes[0]) << 8) | Int(bytes[1])
            guard (3...515).contains(bodyLength) else {
                reset() // never let malformed input grow indefinitely
                return frames
            }
            guard bytes.count >= bodyLength + 2 else { break }
            let kind = BridgeKind(rawValue: bytes[2])
            let stream = (UInt16(bytes[3]) << 8) | UInt16(bytes[4])
            let payload = Data(bytes[5..<(bodyLength + 2)])
            bytes.removeFirst(bodyLength + 2)
            if let kind {
                frames.append(BridgeFrame(kind: kind, streamID: stream, payload: payload))
            }
        }
        return frames
    }
}
