/// Typed errors for malformed or unsupported files. Parsers throw these instead of trapping.
public enum FormatError: Error, Equatable, Sendable {
    /// The file doesn't start with the expected signature.
    case badSignature(format: String, found: String)
    /// The signature matched but the version isn't one we support.
    case unsupportedVersion(format: String, found: String)
    /// A read ran past the end of the data.
    case truncated(format: String, offset: Int, needed: Int, available: Int)
    /// An offset/length pair from the file points outside the data.
    case outOfBounds(format: String, field: String, offset: Int, length: Int, fileSize: Int)
    /// A count from the file is impossibly large for the data it describes.
    case countTooLarge(format: String, field: String, count: Int)
    /// A text format (2DA, IDS) is structurally wrong.
    case malformedText(format: String, line: Int, reason: String)
    /// A valid file using a feature we deliberately don't handle (e.g. a compressed zip member).
    case unsupported(format: String, reason: String)
    /// An index (e.g. a KEY locator) refers to an entry that doesn't exist.
    case missingEntry(format: String, entry: String)
    /// Two sections of a file claim the same bytes.
    case overlappingSections(format: String, first: String, second: String)
    /// A binary payload (e.g. a zlib stream) that fails to decode.
    case malformedData(format: String, reason: String)
    /// An in-memory model that can't be written as-is (e.g. a V1 effect in a V2 creature).
    case invalidModel(format: String, reason: String)
}
