import Foundation

@main
struct NetBridgeReceiveBufferTest {
    static func main() {
        let b = NetBridgeReceiveBuffer(limit: 1024)
        let source = Data((0..<1024).map { UInt8($0 % 251) })
        precondition(b.append(source))
        precondition(b.available == 0)
        precondition(!b.append(Data([99])))
        var result = Data()
        b.terminal = "reset"
        b.reading = true
        while let frame = b.next(maxPayload: 359) {
            result.append(frame)
            precondition(b.next(maxPayload: 359) == nil)
            precondition(!b.canFinish)
            precondition(b.acknowledge() == frame.count)
        }
        precondition(!b.canFinish)
        b.reading = false
        precondition(b.canFinish)
        precondition(result == source && b.acknowledged == 1024 && b.received == 1024)

        let late = NetBridgeReceiveBuffer()
        late.reading = true
        late.terminal = "TCP reset"
        precondition(!late.canFinish)
        let large = Data((0..<32768).map { UInt8($0 % 251) })
        precondition(late.append(large))
        late.reading = false
        var output = Data()
        while let packet = late.next(maxPayload: 359) {
            output.append(packet)
            precondition(!late.canFinish)
            late.acknowledge()
        }
        precondition(output == large && late.canFinish)
        precondition(late.received == late.acknowledged)
        print("PASS: bounded buffering, ordering, ACK-gated close and late terminal receive")
    }
}
