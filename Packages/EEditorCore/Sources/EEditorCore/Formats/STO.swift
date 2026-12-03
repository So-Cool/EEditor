/// An item in a store, or in a container (containers are stores of type 5): the CRE item
/// fields plus how many are in stock.
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/sto_v1.htm#storv1_0_Sale
public struct STOItem: Equatable, Sendable {
    static let size = 0x1C
    /// Resref, expiry, charges and flags, laid out exactly as in a CRE item.
    public var item: CREItem
    /// Copies of the item (containers use it for stacks too: 40 arrows can be charges 1, stock 40).
    public var stock: UInt32
    /// Non-zero for an endless supply (shops).
    public var infinite: UInt32

    public init(item: CREItem, stock: UInt32 = 1, infinite: UInt32 = 0) {
        self.item = item
        self.stock = stock
        self.infinite = infinite
    }

    init(_ r: inout ByteReader) throws {
        self.init(item: try CREItem(&r), stock: try r.u32(), infinite: try r.u32())
    }

    func write(to w: inout ByteWriter) {
        item.write(to: &w)
        w.u32(stock)
        w.u32(infinite)
    }
}

/// STO V1.0: a store, tavern, temple or container's contents. Containers (bags, cases, the SoD
/// key ring) keep their items here, in a store named after the container item, in `BALDUR.SAV`
/// once the game has changed them. Read/write, layout-preserving like `CRE`.
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/sto_v1.htm
///
/// Unedited stores write back byte-for-byte. When the item count changes, sections keep their
/// original order (the game writes items first; shipped stores sometimes put accepted types
/// first), gap and trailing bytes are kept, and every offset is rewritten. Empty sections keep
/// a position too: the game points their offset at where they'd be (often the end of the file).
public struct STO: Equatable, Sendable {
    public static let format = "STO"
    static let headerSize = 0x9C

    /// The 0x9C-byte header, kept raw. Section offsets and counts are rewritten by `serialize()`.
    public private(set) var header: [UInt8]
    /// Item types the store buys, or for a container, the types it accepts (ITM 0x1C values).
    public var acceptedTypes: [UInt32]
    public var items: [STOItem]
    /// Drinks (0x14 each) and cures (0x0C each), kept raw.
    public let drinks: [UInt8]
    public let cures: [UInt8]
    let layout: Layout

    /// 5 = container (IESDP store types).
    public var type: UInt32 { header.u32(at: 0x08) }
    public var isContainer: Bool { type == 5 }
    /// How many items it holds at most (containers), 0 = no limit.
    public var capacity: UInt16 { header.u16(at: 0x22) }

    public init(bytes: [UInt8]) throws {
        let r = ByteReader(bytes, format: Self.format)
        try r.checkRegion(offset: 0, count: 1, size: Self.headerSize, field: "header")
        let header = Array(bytes[0 ..< Self.headerSize])
        guard header.prefix(4).elementsEqual("STOR".utf8) else {
            throw FormatError.badSignature(format: Self.format, found: String(decoding: header.prefix(4), as: UTF8.self))
        }
        guard header[4 ..< 8].elementsEqual("V1.0".utf8) else {
            throw FormatError.unsupportedVersion(format: Self.format, found: String(decoding: header[4 ..< 8], as: UTF8.self))
        }
        var offsets: [Section: Int] = [:]
        var lengths: [Section: Int] = [:]
        for section in Section.allCases {
            let offset = Int(header.u32(at: section.offsetField))
            let count = Int(header.u32(at: section.countField))
            lengths[section] = try r.checkRegion(offset: offset, count: count, size: section.entrySize, field: "\(section)")
            offsets[section] = offset
        }
        // File order; empty sections sort by their offset too, ties by engine rank.
        let order = Section.allCases.sorted { (offsets[$0]!, $0.rawValue) < (offsets[$1]!, $1.rawValue) }
        var gaps: [Section: [UInt8]] = [:]
        var position = Self.headerSize
        var previous = "header"
        for section in order where lengths[section]! > 0 {
            let start = offsets[section]!
            guard start >= position else {
                throw FormatError.overlappingSections(format: Self.format, first: previous, second: "\(section)")
            }
            if start > position { gaps[section] = Array(bytes[position ..< start]) }
            position = start + lengths[section]!
            previous = "\(section)"
        }

        func slice(_ section: Section) -> [UInt8] {
            Array(bytes[offsets[section]! ..< offsets[section]! + lengths[section]!])
        }
        var purchased = ByteReader(slice(.acceptedTypes), format: Self.format)
        var sale = ByteReader(slice(.items), format: Self.format)
        self.header = header
        acceptedTypes = try (0 ..< lengths[.acceptedTypes]! / 4).map { _ in try purchased.u32() }
        items = try (0 ..< lengths[.items]! / STOItem.size).map { _ in try STOItem(&sale) }
        drinks = slice(.drinks)
        cures = slice(.cures)
        layout = Layout(order: order, offsets: offsets, lengths: lengths, gaps: gaps, trailing: Array(bytes[position...]))
    }

    /// Writes the store: unchanged sizes go back at their original offsets; otherwise sections are
    /// laid out again in their original order with every offset and count updated.
    public func serialize() -> [UInt8] {
        var encoded: [Section: [UInt8]] = [:]
        var w = ByteWriter()
        acceptedTypes.forEach { w.u32($0) }
        encoded[.acceptedTypes] = w.bytes
        w = ByteWriter()
        items.forEach { $0.write(to: &w) }
        encoded[.items] = w.bytes
        encoded[.drinks] = drinks
        encoded[.cures] = cures

        var out = header
        let unchanged = Section.allCases.allSatisfy { encoded[$0]!.count == layout.lengths[$0]! }
        if !unchanged {
            var position = Self.headerSize
            for section in layout.order {
                position += layout.gaps[section]?.count ?? 0
                out.setU32(UInt32(position), at: section.offsetField)
                out.setU32(UInt32(encoded[section]!.count / section.entrySize), at: section.countField)
                position += encoded[section]!.count
            }
        }
        for section in layout.order {
            out += layout.gaps[section] ?? []
            out += encoded[section]!
        }
        out += layout.trailing
        return out
    }

    /// Sections; `rawValue` is the order the game writes them in.
    enum Section: Int, CaseIterable, Sendable, CustomStringConvertible {
        case items, acceptedTypes, drinks, cures

        var offsetField: Int {
            switch self {
            case .items: 0x34
            case .acceptedTypes: 0x2C
            case .drinks: 0x4C
            case .cures: 0x70
            }
        }

        var countField: Int { offsetField + 4 }

        var entrySize: Int {
            switch self {
            case .items: STOItem.size
            case .acceptedTypes: 4
            case .drinks: 0x14
            case .cures: 0x0C
            }
        }

        var description: String {
            switch self {
            case .items: "items"
            case .acceptedTypes: "accepted item types"
            case .drinks: "drinks"
            case .cures: "cures"
            }
        }
    }

    struct Layout: Equatable, Sendable {
        let order: [Section]
        let offsets: [Section: Int]
        let lengths: [Section: Int]
        let gaps: [Section: [UInt8]]
        let trailing: [UInt8]
    }
}
