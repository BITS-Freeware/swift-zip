import Foundation

/// Limits for reading and writing ZIP archives, to keep a hostile archive
/// from exhausting memory or CPU (APPNOTE does not define these; they are
/// this library's own safety net).
public struct ZipLimits: Sendable {
    /// The maximum number of entries in an archive.
    public var maxEntries: Int
    /// The maximum total uncompressed size, in bytes.
    public var maxTotalUncompressedSize: UInt64
    /// The maximum uncompressed size of one entry, in bytes.
    public var maxEntryUncompressedSize: UInt64
    /// The maximum compression ratio (uncompressed / compressed) before an
    /// error. A value of 0 means no ratio limit.
    public var maxCompressionRatio: Double
    /// The maximum length of an entry's name, in bytes.
    public var maxNameLength: Int
    /// The maximum size of an entry's extra fields, in bytes.
    public var maxExtraFieldSize: Int

    public init(
        maxEntries: Int = 100_000,
        maxTotalUncompressedSize: UInt64 = 100 << 30, // 100 GiB
        maxEntryUncompressedSize: UInt64 = 10 << 30, // 10 GiB
        maxCompressionRatio: Double = 1000,
        maxNameLength: Int = 4096,
        maxExtraFieldSize: Int = 65_535
    ) {
        self.maxEntries = maxEntries
        self.maxTotalUncompressedSize = maxTotalUncompressedSize
        self.maxEntryUncompressedSize = maxEntryUncompressedSize
        self.maxCompressionRatio = maxCompressionRatio
        self.maxNameLength = maxNameLength
        self.maxExtraFieldSize = maxExtraFieldSize
    }

    /// Limits that allow any archive: no cap on entries, sizes, or ratio.
    public static var unlimited: ZipLimits {
        ZipLimits(
            maxEntries: Int.max,
            maxTotalUncompressedSize: UInt64.max,
            maxEntryUncompressedSize: UInt64.max,
            maxCompressionRatio: 0,
            maxNameLength: Int.max,
            maxExtraFieldSize: Int.max
        )
    }

    /// Check an entry against the limits. Throws `ZipError.limitExceeded`
    /// when the entry breaks a limit.
    public func check(entry: ZipEntry) throws {
        if entry.name.utf8.count > maxNameLength {
            throw ZipError.limitExceeded("name too long")
        }
        var extraSize = 0
        for field in entry.extraFields {
            extraSize += 4 + field.data.count
        }
        if extraSize > maxExtraFieldSize {
            throw ZipError.limitExceeded("extra fields too large")
        }
        if entry.uncompressedSize > maxEntryUncompressedSize {
            throw ZipError.limitExceeded("entry uncompressed size too large")
        }
        if maxCompressionRatio > 0 && entry.compressedSize > 0 {
            let ratio = Double(entry.uncompressedSize) / Double(entry.compressedSize)
            if ratio > maxCompressionRatio {
                throw ZipError.limitExceeded("compression ratio too high")
            }
        }
    }

    /// Check the whole archive against the limits. Throws
    /// `ZipError.limitExceeded` when the archive breaks a limit.
    public func check(archive entries: [ZipEntry]) throws {
        if entries.count > maxEntries {
            throw ZipError.limitExceeded("too many entries")
        }
        var total: UInt64 = 0
        for entry in entries {
            try check(entry: entry)
            total += entry.uncompressedSize
            if total > maxTotalUncompressedSize {
                throw ZipError.limitExceeded("total uncompressed size too large")
            }
        }
    }
}
