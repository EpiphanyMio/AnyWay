import Foundation

enum Loopback {
    static let local = [UInt8](arrayLiteral: 10, 7, 1, 1)
    static let peer = [UInt8](arrayLiteral: 10, 7, 0, 1)

    static func reflect(_ packet: Data) -> Data? {
        var bytes = Array(packet)
        guard bytes.count >= 20, bytes[0] == 0x45,
              Int(bytes[2]) * 256 + Int(bytes[3]) == bytes.count,
              bytes[12..<16].elementsEqual(local),
              bytes[16..<20].elementsEqual(peer) else { return nil }
        // Swapping addresses preserves both IPv4 and transport checksum sums.
        for i in 12..<16 { bytes.swapAt(i, i + 4) }
        return Data(bytes)
    }
}
