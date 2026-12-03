/// Bounds-checked little-endian reader. Every read validates against the data length and
/// throws `FormatError` rather than trapping.
public struct ByteReader: Sendable {
    public let bytes: [UInt8]
    public private(set) var offset: Int
    /// Format name used in thrown errors.
    public let format: String

    public init(_ bytes: [UInt8], format: String) {
        self.bytes = bytes
        self.offset = 0
        self.format = format
    }

    public var count: Int { bytes.count }
    public var remaining: Int { bytes.count - offset }

    public mutating func seek(to newOffset: Int) throws {
        guard newOffset >= 0, newOffset <= bytes.count else {
            throw FormatError.truncated(format: format, offset: newOffset, needed: 0, available: bytes.count)
        }
        offset = newOffset
    }

    /// Validates that `count` items of `size` bytes starting at `offset` lie inside the data,
    /// using overflow-safe arithmetic. Returns the byte length of the region.
    @discardableResult
    public func checkRegion(offset: Int, count: Int, size: Int, field: String) throws -> Int {
        guard offset >= 0, count >= 0, size >= 0 else {
            throw FormatError.outOfBounds(format: format, field: field, offset: offset, length: count, fileSize: bytes.count)
        }
        let (length, lengthOverflow) = count.multipliedReportingOverflow(by: size)
        guard !lengthOverflow, length <= bytes.count else {
            throw FormatError.countTooLarge(format: format, field: field, count: count)
        }
        let (end, endOverflow) = offset.addingReportingOverflow(length)
        guard !endOverflow, end <= bytes.count else {
            throw FormatError.outOfBounds(format: format, field: field, offset: offset, length: length, fileSize: bytes.count)
        }
        return length
    }

    /// Returns `count` bytes at an absolute offset without moving the cursor.
    public func slice(offset: Int, count: Int, field: String) throws -> ArraySlice<UInt8> {
        try checkRegion(offset: offset, count: count, size: 1, field: field)
        return bytes[offset ..< offset + count]
    }

    public mutating func bytes(_ n: Int) throws -> [UInt8] {
        try require(n)
        defer { offset += n }
        return Array(bytes[offset ..< offset + n])
    }

    public mutating func skip(_ n: Int) throws {
        try require(n)
        offset += n
    }

    public mutating func u8() throws -> UInt8 {
        try require(1)
        defer { offset += 1 }
        return bytes[offset]
    }

    public mutating func u16() throws -> UInt16 {
        try require(2)
        defer { offset += 2 }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    public mutating func u32() throws -> UInt32 {
        try require(4)
        defer { offset += 4 }
        return UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
    }

    public mutating func i8() throws -> Int8 { Int8(bitPattern: try u8()) }
    public mutating func i16() throws -> Int16 { Int16(bitPattern: try u16()) }
    public mutating func i32() throws -> Int32 { Int32(bitPattern: try u32()) }

    public mutating func resRef() throws -> ResRef {
        ResRef(raw: try bytes(ResRef.size))
    }

    /// Reads `n` raw bytes and returns them as a Latin-1 string cut at the first NUL.
    /// Use for signatures and diagnostics; keep the raw bytes when they must be written back.
    public mutating func fixedString(_ n: Int) throws -> String {
        let raw = try bytes(n)
        return latin1(raw.prefix { $0 != 0 })
    }

    private func require(_ n: Int) throws {
        guard n >= 0, n <= remaining else {
            throw FormatError.truncated(format: format, offset: offset, needed: n, available: max(remaining, 0))
        }
    }
}
