import CZlib

/// zlib streams via the system libz. The EE games write level-9 streams (`78 DA`), and
/// `compress2` at level 9 reproduces them byte-for-byte (see docs/format-notes.md).
enum Zlib {
    static let format = "zlib"

    /// Decompresses a zlib stream that must expand to exactly `expectedSize` bytes.
    static func inflate(_ data: [UInt8], expectedSize: Int) throws -> [UInt8] {
        guard expectedSize >= 0 else {
            throw FormatError.malformedData(format: format, reason: "negative size")
        }
        // One spare byte detects streams longer than declared.
        var output = [UInt8](repeating: 0, count: expectedSize + 1)
        var outputLength = uLongf(output.count)
        let status = output.withUnsafeMutableBufferPointer { out in
            data.withUnsafeBufferPointer { input in
                uncompress(out.baseAddress, &outputLength, input.baseAddress, uLong(input.count))
            }
        }
        guard status == Z_OK else {
            throw FormatError.malformedData(format: format, reason: status == Z_BUF_ERROR
                ? "stream is larger than the declared \(expectedSize) bytes"
                : "zlib error \(status)")
        }
        guard Int(outputLength) == expectedSize else {
            throw FormatError.malformedData(format: format, reason: "expanded to \(outputLength) bytes, expected \(expectedSize)")
        }
        output.removeLast()
        return output
    }

    /// Compresses at level 9, as the games do.
    static func deflate(_ data: [UInt8]) throws -> [UInt8] {
        var output = [UInt8](repeating: 0, count: Int(compressBound(uLong(data.count))))
        var outputLength = uLongf(output.count)
        let status = output.withUnsafeMutableBufferPointer { out in
            data.withUnsafeBufferPointer { input in
                compress2(out.baseAddress, &outputLength, input.baseAddress, uLong(input.count), 9)
            }
        }
        guard status == Z_OK else {
            throw FormatError.malformedData(format: format, reason: "compression failed (zlib error \(status))")
        }
        return Array(output.prefix(Int(outputLength)))
    }
}
