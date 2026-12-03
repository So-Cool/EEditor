import Foundation

/// Random-access, read-only bytes. Archives (BIFs up to ~120 MB, the 1.9 GB SoD zip) are read
/// through this so only the requested regions are ever loaded.
public protocol ByteSource: Sendable {
    /// Name used in errors (usually a file name).
    var name: String { get }
    var size: Int { get }
    /// Reads exactly `count` bytes at `offset`, or throws if the region is out of range.
    func read(offset: Int, count: Int) throws -> [UInt8]
}

extension ByteSource {
    func checkRange(offset: Int, count: Int) throws {
        let (end, overflow) = offset.addingReportingOverflow(count)
        guard offset >= 0, count >= 0, !overflow, end <= size else {
            throw FormatError.outOfBounds(format: name, field: "read", offset: offset, length: count, fileSize: size)
        }
    }

    /// The whole source as a `ByteReader`. Only for small sources (KEY files, single resources).
    func reader(format: String) throws -> ByteReader {
        ByteReader(try read(offset: 0, count: size), format: format)
    }
}

/// A file read with `pread`. The file stays open between reads (opening it per read was most of
/// the time spent reading a game's items), up to `SharedDescriptor.limit` files app-wide; past
/// that, it's opened and closed per read, so hundreds of BIFs never exhaust descriptors.
public struct FileSource: ByteSource {
    public let url: URL
    public let size: Int
    public var name: String { url.lastPathComponent }
    private let descriptor: SharedDescriptor

    public init(url: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = (attributes[.size] as? NSNumber)?.intValue else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        self.url = url
        self.size = size
        descriptor = SharedDescriptor(path: url.path)
    }

    public func read(offset: Int, count: Int) throws -> [UInt8] {
        try checkRange(offset: offset, count: count)
        guard count > 0 else { return [] }
        let kept = descriptor.fd()
        let fd = kept ?? open(url.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { if kept == nil { close(fd) } }

        var result = [UInt8](repeating: 0, count: count)
        var done = 0
        try result.withUnsafeMutableBytes { buffer in
            while done < count {
                let n = pread(fd, buffer.baseAddress! + done, count - done, off_t(offset + done))
                if n < 0 {
                    if errno == EINTR { continue }
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                // The file shrank since we measured it.
                guard n > 0 else {
                    throw FormatError.truncated(format: name, offset: offset + done, needed: count - done, available: 0)
                }
                done += n
            }
        }
        return result
    }
}

/// A file's descriptor, opened on first use and closed when the last `FileSource` copy goes
/// (nothing can be reading then). `pread` takes its own offset, so concurrent reads can share it.
private final class SharedDescriptor: @unchecked Sendable {
    /// Descriptors kept open app-wide (the default per-process limit is 256).
    static let limit = 64
    nonisolated(unsafe) private static var open = 0
    private static let countLock = NSLock()

    private let path: String
    private let lock = NSLock()
    private var descriptor: Int32 = -1

    init(path: String) { self.path = path }

    /// The open descriptor, or nil when the limit is reached (the caller opens its own).
    func fd() -> Int32? {
        lock.lock()
        defer { lock.unlock() }
        if descriptor >= 0 { return descriptor }
        Self.countLock.lock()
        defer { Self.countLock.unlock() }
        guard Self.open < Self.limit else { return nil }
        let fd = Darwin.open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        descriptor = fd
        Self.open += 1
        return fd
    }

    deinit {
        guard descriptor >= 0 else { return }
        close(descriptor)
        Self.countLock.lock()
        Self.open -= 1
        Self.countLock.unlock()
    }
}

/// Bytes already in memory.
public struct MemorySource: ByteSource {
    public let bytes: [UInt8]
    public let name: String
    public var size: Int { bytes.count }

    public init(_ bytes: [UInt8], name: String) {
        self.bytes = bytes
        self.name = name
    }

    public func read(offset: Int, count: Int) throws -> [UInt8] {
        try checkRange(offset: offset, count: count)
        return Array(bytes[offset ..< offset + count])
    }
}

/// A window into another source, e.g. a stored member of a zip archive.
public struct SubrangeSource: ByteSource {
    public let base: any ByteSource
    public let offset: Int
    public let size: Int
    public let name: String

    public init(base: any ByteSource, offset: Int, size: Int, name: String) throws {
        try base.checkRange(offset: offset, count: size)
        self.base = base
        self.offset = offset
        self.size = size
        self.name = name
    }

    public func read(offset: Int, count: Int) throws -> [UInt8] {
        try checkRange(offset: offset, count: count)
        return try base.read(offset: self.offset + offset, count: count)
    }
}
