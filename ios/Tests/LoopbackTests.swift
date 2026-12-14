// swiftc ios/Tunnel/Loopback.swift ios/Tests/LoopbackTests.swift -o /tmp/aw-loopback && /tmp/aw-loopback
import Foundation

@main
enum LoopbackTests {
    static func main() {
        let header = Data([0x45, 0, 0, 28, 0, 0, 0, 0, 64, 17, 0, 0])
        let udp = Data([0, 1, 0, 2, 0, 8, 0, 0])
        let input = header + Data(Loopback.local + Loopback.peer) + udp
        let output = header + Data(Loopback.peer + Loopback.local) + udp
        precondition(Loopback.reflect(input) == output)
        precondition(Loopback.reflect(output) == nil)
        for n in 0..<input.count { precondition(Loopback.reflect(input.prefix(n)) == nil) }
        for index in [0, 12, 16] {
            var other = input
            other[index] ^= 1
            precondition(Loopback.reflect(other) == nil)
        }
    }
}
