import Foundation

/// What the item picker and slot rules need to know about one game item.
public struct ItemInfo: Sendable, Identifiable, Hashable {
    public var id: String { resref }
    public let resref: String
    /// Identified name, else unidentified, else the resref.
    public let name: String
    /// ITM 0x1C (IESDP item types).
    public let type: UInt16
    /// ITM 0x38: how many fit in one slot (1 = not stackable).
    public let stackAmount: Int
    /// Each ability's maximum charges (up to three abilities matter for the CRE's charges).
    public let maxCharges: [Int]
    public let icon: ResRef
    /// ITM flag 0x2.
    public let isTwoHanded: Bool
    /// An ability used from an item slot (ability location 3): quick-slot items.
    public let hasItemSlotAbility: Bool
    /// Who may use it: usability flags, kit bytes, requirements and opcode-319 rules.
    public let use: ItemUseRules

    public var isStackable: Bool { stackAmount > 1 }

    /// The charges a newly added item starts with: quantity 1 for stackables, else each
    /// ability's maximum.
    public var startingCharges: [UInt16] {
        if isStackable { return [1, 0, 0] }
        let charges = maxCharges.prefix(3).map { UInt16(clamping: $0) }
        return charges + Array(repeating: 0, count: 3 - charges.count)
    }

    public init(resref: String, name: String, type: UInt16, stackAmount: Int, maxCharges: [Int], icon: ResRef,
                isTwoHanded: Bool, hasItemSlotAbility: Bool, use: ItemUseRules = ItemUseRules()) {
        self.resref = resref
        self.name = name
        self.type = type
        self.stackAmount = stackAmount
        self.maxCharges = maxCharges
        self.icon = icon
        self.isTwoHanded = isTwoHanded
        self.hasItemSlotAbility = hasItemSlotAbility
        self.use = use
    }

    init(resref: String, itm: ITM, tlk: TLK?) {
        let name = tlk.flatMap { try? itm.name(in: $0, identified: true) }.flatMap { $0.isEmpty ? nil : $0 }
        self.init(resref: resref, name: name ?? resref, type: itm.itemType, stackAmount: Int(itm.stackAmount),
                  maxCharges: itm.abilities.map { Int($0.maxCharges) }, icon: itm.inventoryIcon,
                  isTwoHanded: itm.flags & 0x2 != 0, hasItemSlotAbility: itm.abilities.contains { $0.location == 3 },
                  use: ItemUseRules(itm: itm))
    }
}

extension GameText {
    /// Every item in the game, sorted by name. Reads every ITM, so it takes a moment; call it
    /// off the main thread and keep the result.
    public func itemCatalog() -> [ItemInfo] {
        resources.names(of: .itm).compactMap { name in
            guard let itm = try? resources.item(name) else { return nil }
            return ItemInfo(resref: name, itm: itm, tlk: tlk)
        }
        .sorted {
            switch $0.name.localizedCaseInsensitiveCompare($1.name) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: $0.resref < $1.resref
            }
        }
    }

    /// One item's info, or nil if the game doesn't have it.
    public func itemInfo(_ resref: String) -> ItemInfo? {
        guard let itm = try? resources.item(resref) else { return nil }
        return ItemInfo(resref: resref.uppercased(), itm: itm, tlk: tlk)
    }
}

extension GameText {
    /// The game's description of an item: identified text (ITM 0x54), or unidentified (0x50) when
    /// it isn't identified or has no identified text, with its placeholders filled in. Nil without one.
    public func itemDescription(_ resref: String, identified: Bool = true, overrides: TOH? = nil,
                                tokens: TextTokens = TextTokens()) -> String? {
        guard let itm = try? resources.item(resref) else { return nil }
        let refs = identified ? [itm.identifiedDescription, itm.unidentifiedDescription] : [itm.unidentifiedDescription]
        return refs.lazy.compactMap { self.descriptionText($0, overrides: overrides, tokens: tokens) }.first
    }

    /// The game's description of a spell (SPL 0x50), with its placeholders filled in. Nil without one.
    public func spellDescription(_ resref: String, overrides: TOH? = nil, tokens: TextTokens = TextTokens()) -> String? {
        guard let spl = try? resources.spell(resref) else { return nil }
        return descriptionText(spl.descriptionStrRef, overrides: overrides, tokens: tokens)
    }

    private func descriptionText(_ strref: StrRef, overrides: TOH?, tokens: TextTokens) -> String? {
        guard strref != 0, strref != 0xFFFF_FFFF,
              let text = string(strref, overrides: overrides).map(tokens.resolve)?
                  .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { return nil }
        return text
    }
}

/// What the game fills in for the placeholders in item and spell descriptions. Found in the EE
/// games' texts: `<PRO_HESHE>`, `<PRO_HIMHER>` (and a stray `<HIMHER>`), `<PRO_HISHER>`,
/// `<PRO_MANWOMAN>` for the character's gender, and `<CHARNAME>`. Anything else (PST:EE's
/// tutorial hints such as `<UNSTACK>`) is dropped, as are PST:EE's `^N`…`^-` highlight codes.
public struct TextTokens: Sendable, Equatable {
    /// GENDER.IDS value of the character the text is about; nil reads "he or she" and so on.
    public var gender: UInt8?
    /// The protagonist's name, for `<CHARNAME>`.
    public var protagonist: String?

    public init(gender: UInt8? = nil, protagonist: String? = nil) {
        self.gender = gender
        self.protagonist = protagonist
    }

    func value(_ token: String) -> String? {
        let forms: (male: String, female: String)
        switch token {
        case "PRO_HESHE": forms = ("he", "she")
        case "PRO_HIMHER", "HIMHER": forms = ("him", "her")
        case "PRO_HISHER": forms = ("his", "her")
        case "PRO_MANWOMAN": forms = ("man", "woman")
        case "CHARNAME": return protagonist ?? "the protagonist"
        default: return nil
        }
        switch gender {
        case nil: return "\(forms.male) or \(forms.female)"
        case 2: return forms.female
        default: return forms.male
        }
    }

    public func resolve(_ text: String) -> String {
        guard text.contains("<") || text.contains("^") else { return text }
        var result = ""
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "<") {
            result += rest[..<open]
            let after = rest[rest.index(after: open)...]
            guard let close = after.firstIndex(of: ">"),
                  after[..<close].allSatisfy({ $0.isUppercase || $0.isNumber || $0 == "_" }), close > after.startIndex
            else {
                result.append("<")
                rest = after
                continue
            }
            rest = after[after.index(after: close)...]
            if var value = value(String(after[..<close])) {
                // Capitalised at the start of a sentence.
                let before = result.last(where: { !$0.isWhitespace })
                if before == nil || [".", "!", "?", ":"].contains(before) { value = value.prefix(1).uppercased() + value.dropFirst() }
                result += value
            } else if result.last == " ", rest.first == " " || rest.first == nil {
                result.removeLast()
            }
        }
        result += rest
        return result.replacingOccurrences(of: "^N", with: "").replacingOccurrences(of: "^-", with: "")
    }
}
