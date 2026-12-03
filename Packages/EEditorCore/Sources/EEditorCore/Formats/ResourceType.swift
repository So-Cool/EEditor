/// Resource type codes as used in KEY and BIF files, with their file extensions.
/// https://gibberlings3.github.io/iesdp/file_formats/general.htm
public struct ResourceType: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: UInt16

    public init(rawValue: UInt16) { self.rawValue = rawValue }

    /// Looks up a type by file extension (case-insensitive, without the dot).
    public init?(extension ext: String) {
        guard let raw = Self.byExtension[ext.lowercased()] else { return nil }
        self.rawValue = raw
    }

    /// The extension, without the dot, or nil for an unknown type.
    public var fileExtension: String? { Self.extensions[rawValue] }

    public var description: String {
        fileExtension?.uppercased() ?? "0x" + String(rawValue, radix: 16)
    }

    public static let bmp = ResourceType(rawValue: 0x0001)
    public static let wav = ResourceType(rawValue: 0x0004)
    public static let bam = ResourceType(rawValue: 0x03E8)
    public static let tis = ResourceType(rawValue: 0x03EB)
    public static let mos = ResourceType(rawValue: 0x03EC)
    public static let itm = ResourceType(rawValue: 0x03ED)
    public static let spl = ResourceType(rawValue: 0x03EE)
    public static let bcs = ResourceType(rawValue: 0x03EF)
    public static let ids = ResourceType(rawValue: 0x03F0)
    public static let cre = ResourceType(rawValue: 0x03F1)
    public static let are = ResourceType(rawValue: 0x03F2)
    public static let dlg = ResourceType(rawValue: 0x03F3)
    public static let twoDA = ResourceType(rawValue: 0x03F4)
    public static let gam = ResourceType(rawValue: 0x03F5)
    public static let sto = ResourceType(rawValue: 0x03F6)
    public static let eff = ResourceType(rawValue: 0x03F8)
    public static let chr = ResourceType(rawValue: 0x03FA)
    public static let pvrz = ResourceType(rawValue: 0x0404)
    public static let ini = ResourceType(rawValue: 0x0802)
    public static let lua = ResourceType(rawValue: 0x0409)

    static let extensions: [UInt16: String] = [
        0x0001: "bmp", 0x0002: "mve", 0x0004: "wav", 0x0005: "wfx", 0x0006: "plt",
        0x03E8: "bam", 0x03E9: "wed", 0x03EA: "chu", 0x03EB: "tis", 0x03EC: "mos",
        0x03ED: "itm", 0x03EE: "spl", 0x03EF: "bcs", 0x03F0: "ids", 0x03F1: "cre",
        0x03F2: "are", 0x03F3: "dlg", 0x03F4: "2da", 0x03F5: "gam", 0x03F6: "sto",
        0x03F7: "wmp", 0x03F8: "eff", 0x03F9: "bs", 0x03FA: "chr", 0x03FB: "vvc",
        0x03FC: "vef", 0x03FD: "pro", 0x03FE: "bio", 0x03FF: "wbm", 0x0400: "fnt",
        0x0402: "gui", 0x0403: "sql", 0x0404: "pvrz", 0x0405: "glsl", 0x0406: "tot",
        0x0407: "toh", 0x0408: "menu", 0x0409: "lua", 0x040A: "ttf", 0x040B: "png",
        0x044C: "bah", 0x0802: "ini", 0x0803: "src", 0x0804: "maze",
    ]

    static let byExtension: [String: UInt16] = Dictionary(
        extensions.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first }
    )
}
