/// CRC-32 (the ZIP checksum, polynomial 0xEDB88320, reflected).
///
/// The same table-driven implementation swift-deflate uses; kept here so
/// the ZIP reader can check entry data without depending on swift-deflate's
/// internal checksum module.
public enum CRC32 {
    /// The reflected CRC-32 table, indices 0 through 255.
    private static let table: [UInt32] = {
        var t = [UInt32](repeating: 0, count: 256)
        var i = 0
        while i < 256 {
            var c = UInt32(i)
            var k = 0
            while k < 8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
                k += 1
            }
            t[i] = c
            i += 1
        }
        return t
    }()

    /// The CRC-32 of the whole buffer.
    public static func checksum(_ data: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    /// The initial CRC state (all ones), for streaming.
    public static func initial() -> UInt32 { 0xFFFFFFFF }

    /// Update a running CRC state with more bytes.
    public static func update(_ state: UInt32, _ data: [UInt8]) -> UInt32 {
        var crc = state
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc
    }

    /// Finalize a running CRC state.
    public static func finalize(_ state: UInt32) -> UInt32 { state ^ 0xFFFFFFFF }
}
