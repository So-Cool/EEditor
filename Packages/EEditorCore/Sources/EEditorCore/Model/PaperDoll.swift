import Foundation

/// How an animation is drawn on the inventory screen, from its INI (`6100.INI` for animation
/// 0x6100, `[character]` section; BG:EE, BG2:EE and IWD:EE).
public struct PaperDollInfo: Sendable, Equatable {
    /// `resref_paperdoll`: the body image is this, the armour level and `INV` (`CHMF4INV`).
    public let prefix: String
    /// The same with its last letter replaced by `resref_armor_specific`: IWD:EE's INIs name
    /// `CHMB` (the "base" armour letter), but only `CHMF…INV` exists.
    public let specificPrefix: String
    /// The one image of an animation without armour levels (`CMNKINV`), else nil.
    public let singleImage: String?
    /// `armor_max_code`: the highest armour level drawn.
    public let armorMax: Int
    /// The size letter of the equipment images (`height_code` `WQL` → `WPL…INV`), for weapons,
    /// helmets and shields (an empty shield code means the weapon's).
    public let weaponSize: String
    public let helmetSize: String
    public let shieldSize: String
    /// `equip_helmet`: whether a helmet is drawn (not for halfling thieves).
    public let showsHelmet: Bool
    /// `false_color`: recoloured from the creature's colours.
    public let falseColor: Bool
    /// `[general] ellipse`: the selection ring's size (half its width).
    public var ellipse: Int = 16
}

extension GameText {
    /// The paper-doll settings of an animation ID, or nil when it has none. `[character]`
    /// INIs name the image (`resref_paperdoll` plus the armour level); others (`[character_old]`
    /// such as the old monk, and monsters) have one image, their `resref` plus `INV` (`CMNKINV`,
    /// `MOGRINV`), when the game has it.
    public func paperDollInfo(animationID: UInt32) -> PaperDollInfo? {
        paperDollInfoCache.value(animationID) { readPaperDollInfo(animationID: animationID) }
    }

    private func readPaperDollInfo(animationID: UInt32) -> PaperDollInfo? {
        let name = String(format: "%04X", animationID & 0xFFFF)
        guard let bytes = try? resources.data(name, .ini) else { return nil }
        let ini = INI(bytes: bytes)
        let section = ini.sections["character"] != nil ? "character" : ini.sections.keys.first { ini.value($0, "resref") != nil } ?? ""
        func size(_ key: String) -> String? {
            guard let code = ini.value(section, key)?.uppercased(), code.count == 3, code != "NONE" else { return nil }
            return String(code.suffix(1)) // WQL → L
        }
        let weapon = size("height_code") ?? "M"
        let helmet = size("height_code_helmet") ?? weapon
        let shield = size("height_code_shield") ?? weapon
        let showsHelmet = ini.value(section, "equip_helmet") == "1"
        let falseColor = ini.value(section, "false_color") == "1"
        let ellipse = Int(ini.value("general", "ellipse") ?? "") ?? 16
        if let prefix = ini.value(section, "resref_paperdoll")?.uppercased(), !prefix.isEmpty, prefix != "NONE" {
            let specific = String(ini.value(section, "resref_armor_specific")?.uppercased().prefix(1) ?? "")
            return PaperDollInfo(prefix: prefix, specificPrefix: specific.isEmpty ? prefix : String(prefix.dropLast()) + specific,
                                 singleImage: nil, armorMax: Int(ini.value(section, "armor_max_code") ?? "") ?? 4,
                                 weaponSize: weapon, helmetSize: helmet, shieldSize: shield, showsHelmet: showsHelmet,
                                 falseColor: falseColor, ellipse: ellipse)
        }
        guard let resref = ini.value(section, "resref")?.uppercased(), resources.contains(resref + "INV", .bam) else { return nil }
        return PaperDollInfo(prefix: resref, specificPrefix: resref, singleImage: resref + "INV", armorMax: 1,
                             weaponSize: weapon, helmetSize: helmet, shieldSize: shield,
                             showsHelmet: showsHelmet && section.hasPrefix("character"), falseColor: falseColor,
                             ellipse: ellipse)
    }

    /// The colour gradients (`RANGES12.BMP`: one 12-shade row per colour number), parsed once.
    public func colorGradients() -> RGBAImage? {
        gradientCache.value { (try? resources.data("RANGES12", .bmp)).flatMap { $0 }.flatMap { try? BMP.decode($0) } }
    }
}

/// One image of the paper doll.
public struct PaperDollLayer: Sendable, Equatable {
    /// What can be shown or hidden. `armor` isn't an image of its own: hiding it draws the body
    /// without armour (level 1).
    public enum Kind: String, Sendable, CaseIterable { case body, armor, offHand, shield, weapon, helmet }
    public let kind: Kind
    public let resref: String
    /// The 7 colour numbers it's drawn with (metal, minor, major, skin, leather, armour, hair).
    public let colors: [UInt8]
    /// The body without armour (level 1), when the armour gives another image.
    public var unarmored: String? = nil
}

/// What a paper doll shows: which layers, and the selection ring under it.
public struct PaperDollOptions: Sendable, Hashable {
    /// The ring's colour, as the game shows a creature's status.
    public enum Ring: String, Sendable, CaseIterable {
        case selected, party, neutral, hostile

        public var title: String {
            switch self {
            case .selected: String(localized: "Selected", bundle: .module)
            case .party: String(localized: "Party (not selected)", bundle: .module)
            case .neutral: String(localized: "Neutral", bundle: .module)
            case .hostile: String(localized: "Hostile", bundle: .module)
            }
        }

        var rgb: [UInt8] {
            switch self {
            case .selected: [0, 255, 0]
            case .party: [0, 128, 0]
            case .neutral: [0, 255, 255]
            case .hostile: [255, 0, 0]
            }
        }
    }

    public var shown: Set<PaperDollLayer.Kind>
    public var ring: Ring?

    public init(shown: Set<PaperDollLayer.Kind> = Set(PaperDollLayer.Kind.allCases), ring: Ring? = nil) {
        self.shown = shown
        self.ring = ring
    }
}

/// Builds a false-colour palette as the engine does: the BAM's palette with entries 4–87 set to
/// the 7 colours' 12-shade gradients, and 88–255 to the 21 pairwise blends (pairs 0+1, 0+2 …
/// 5+6), each 8 entries averaging shades 2–9 of its two ranges. Checked against `CHMF4INV`,
/// whose stored palette this rule reproduces within 2 per channel.
public enum PaperDollPalette {
    public static func make(base: [[UInt8]], colors: [UInt8], gradients: RGBAImage) -> [[UInt8]] {
        var palette = base
        guard palette.count == 256, colors.count == 7 else { return base }
        for (range, color) in colors.enumerated() {
            let row = min(Int(color), gradients.height - 1)
            for shade in 0 ..< 12 where shade < gradients.width {
                var rgba = gradients.pixel(x: shade, y: row)
                rgba[3] = 255
                palette[4 + range * 12 + shade] = rgba
            }
        }
        var pair = 0
        for a in 0 ..< 6 {
            for b in a + 1 ..< 7 {
                for shade in 0 ..< 8 {
                    let x = palette[4 + a * 12 + shade + 2], y = palette[4 + b * 12 + shade + 2]
                    palette[88 + pair * 8 + shade] = [UInt8((Int(x[0]) + Int(y[0])) / 2), UInt8((Int(x[1]) + Int(y[1])) / 2),
                                                      UInt8((Int(x[2]) + Int(y[2])) / 2), 255]
                }
                pair += 1
            }
        }
        return palette
    }
}

extension CRE {
    /// The 7 colour numbers at 0x2C–0x32.
    public var colors: [UInt8] { header.colors }

    /// The paper doll's images, in drawing order: body (armour level from the armour's animation
    /// code, e.g. "4A"), shield (or off-hand weapon), the selected weapon, helmet. Each image must
    /// exist in the game; worn items' opcode 7 effects ("set colour": parameter 1 the colour,
    /// parameter 2's low nibble the range, high nibble 0 the character, 1 weapon, 2 shield,
    /// 3 helmet) and the creature's own override the colours.
    public func paperDollLayers(text: GameText) -> [PaperDollLayer]? {
        guard let info = text.paperDollInfo(animationID: header.animationID) else { return nil }
        func itm(_ slot: Int?) -> (CREItem, ITM)? {
            guard let slot, let item = item(inSlot: slot), let itm = try? text.resources.item(item.resource.name) else { return nil }
            return (item, itm)
        }
        func code(_ itm: ITM) -> String { itm.animation.uppercased().trimmingCharacters(in: .whitespaces) }
        func exists(_ resref: String) -> Bool { text.resources.contains(resref, .bam) }

        // Colour effects: worn items' first, then the creature's own.
        let worn = wornSlots(text: text) + [selectedWeaponSlot, launcherSlot(text: text)].compactMap { $0 }
        var colorEffects = worn.compactMap { itm($0)?.1.equippingEffects }.flatMap { $0 }.filter { $0.opcode == 7 }
        colorEffects += effects.filter { $0.opcode == 7 && ![1, 4, 7].contains($0.timing) }
        func colors(for target: UInt32) -> [UInt8] {
            var result = self.colors
            for effect in colorEffects where (effect.parameter2 >> 4) & 0xF == target {
                let range = Int(effect.parameter2 & 0xF)
                if result.indices.contains(range) { result[range] = UInt8(truncatingIfNeeded: effect.parameter1) }
            }
            return result
        }

        var armor = 1
        if let (_, armour) = itm(1), let digit = code(armour).first?.wholeNumberValue, digit >= 1 { armor = min(digit, info.armorMax) }
        var layers: [PaperDollLayer] = []
        func body(_ level: Int) -> String? {
            let candidates = info.singleImage.map { [$0] } ?? [info.prefix, info.specificPrefix].flatMap { ["\($0)\(level)INV", "\($0)1INV"] }
            return candidates.first(where: exists)
        }
        guard let armored = body(armor) else { return nil }
        let bare = body(1)
        layers.append(PaperDollLayer(kind: .body, resref: armored, colors: colors(for: 0), unarmored: bare != armored ? bare : nil))

        // The shield slot: an off-hand weapon (its own `…OIN` image) or a shield; nothing while a
        // two-handed weapon is wielded.
        if offHandSlot(text: text) != nil, let (_, weapon) = itm(2), !code(weapon).isEmpty {
            let resref = "WP\(info.shieldSize)\(code(weapon))OIN"
            if exists(resref) { layers.append(PaperDollLayer(kind: .offHand, resref: resref, colors: colors(for: 2))) }
        } else if wornSlots(text: text).contains(2), let (_, shield) = itm(2), !code(shield).isEmpty {
            let resref = "WP\(info.shieldSize)\(code(shield))INV"
            if exists(resref) { layers.append(PaperDollLayer(kind: .shield, resref: resref, colors: colors(for: 2))) }
        }
        let weaponSlot = selectedWeaponSlot.map { $0 >= 13 ? launcherSlot(text: text) : $0 } ?? nil
        if let (_, weapon) = itm(weaponSlot), !code(weapon).isEmpty {
            let resref = "WP\(info.weaponSize)\(code(weapon))INV"
            if exists(resref) { layers.append(PaperDollLayer(kind: .weapon, resref: resref, colors: colors(for: 1))) }
        }
        if info.showsHelmet, let (_, helmet) = itm(0), !code(helmet).isEmpty {
            let resref = "WP\(info.helmetSize)\(code(helmet))INV"
            if exists(resref) { layers.append(PaperDollLayer(kind: .helmet, resref: resref, colors: colors(for: 3))) }
        }
        return layers
    }

    /// How far below the upper part's origin the legs' origin lies.
    static let paperDollSplit = 80

    /// The paper doll drawn: each layer's frames, recoloured, aligned on the frame centres. The
    /// canvas fits every layer the character has, shown or not, so hiding one never moves the rest.
    public func paperDoll(text: GameText, options: PaperDollOptions = PaperDollOptions()) -> RGBAImage? {
        guard let layers = paperDollLayers(text: text), let gradients = text.colorGradients(),
              let info = text.paperDollInfo(animationID: header.animationID) else { return nil }
        struct Part { let image: RGBAImage; let x: Int; let y: Int; let shown: Bool; let isLegs: Bool }
        var parts: [Part] = []
        func add(_ resref: String, colors: [UInt8], shown: Bool, isBody: Bool = false) {
            // A paletted (V1) BAM only: a V2 one has no palette to colour.
            guard let data = try? text.resources.data(resref, .bam), let bam = try? BAM(bytes: data),
                  bam.paletteColors.count > max(1, bam.transparentIndex) else { return }
            var palette = bam.paletteColors
            if info.falseColor { palette = PaperDollPalette.make(base: palette, colors: colors, gradients: gradients) }
            palette[bam.transparentIndex] = [0, 0, 0, 0]
            palette[1] = [0, 0, 0, 128] // the shadow entry
            // Each image has two parts, the upper body and the legs (the sequence's slots 0–1 and
            // 2–3), each placed by its own centre; the legs' origin is 80 pixels below. Every body
            // and shield image in BG2:EE meets its upper part exactly that way.
            for (part, slot) in [0, 2].enumerated() {
                guard let index = bam.frameIndex(cycle: 0, index: slot),
                      let image = try? bam.image(frame: index, palette: palette) else { continue }
                parts.append(Part(image: image, x: -bam.frames[index].centerX,
                                  y: part * Self.paperDollSplit - bam.frames[index].centerY, shown: shown, isLegs: isBody && part == 1))
            }
        }
        for layer in layers {
            if layer.kind == .body, let bare = layer.unarmored {
                let armored = options.shown.contains(.armor)
                add(layer.resref, colors: layer.colors, shown: armored, isBody: true)
                add(bare, colors: layer.colors, shown: !armored)
            } else {
                add(layer.resref, colors: layer.colors, shown: layer.kind == .body || options.shown.contains(layer.kind),
                    isBody: layer.kind == .body)
            }
        }
        guard !parts.isEmpty else { return nil }
        // The ring: an ellipse twice `ellipse` wide, centred under the feet (the body's legs:
        // their middle, a little above their bottom).
        let ringWidth = info.ellipse * 2, ringHeight = max(info.ellipse * 3 / 2, 4)
        let legs = parts.first(where: \.isLegs) ?? parts[0]
        let feetX = legs.x + legs.image.width / 2
        let feetY = legs.y + legs.image.height - ringHeight / 3
        let minX = min(parts.map(\.x).min()!, feetX - ringWidth / 2 - 1), minY = parts.map(\.y).min()!
        let maxX = max(parts.map { $0.x + $0.image.width }.max()!, feetX + ringWidth / 2 + 2)
        let maxY = max(parts.map { $0.y + $0.image.height }.max()!, feetY + ringHeight / 2 + 2)
        var canvas = RGBAImage(width: maxX - minX, height: maxY - minY)
        if let ring = options.ring {
            canvas.drawEllipse(centerX: feetX - minX, centerY: feetY - minY, radiusX: ringWidth / 2, radiusY: ringHeight / 2, rgb: ring.rgb)
        }
        for part in parts where part.shown { canvas.draw(part.image, atX: part.x - minX, y: part.y - minY) }
        return canvas
    }
}

/// The names the CRE colour bytes are known by, in their order.
public enum CharacterColor: Int, CaseIterable, Sendable {
    case metal, minor, major, skin, leather, armor, hair

    public var name: String {
        switch self {
        case .metal: String(localized: "Metal", bundle: .module)
        case .minor: String(localized: "Minor", bundle: .module)
        case .major: String(localized: "Major", bundle: .module)
        case .skin: String(localized: "Skin", bundle: .module)
        case .leather: String(localized: "Leather", bundle: .module)
        case .armor: String(localized: "Armour", bundle: .module)
        case .hair: String(localized: "Hair", bundle: .module)
        }
    }
}

extension GameText {
    /// Portraits the game has: each large BMP (name ending in L) with its medium one (same name
    /// ending in M), as pairs of names without the last letter (`MAN1`, `HMB2_`).
    public func portraitStems() -> [String] {
        let bitmaps = Set(resources.names(of: .bmp).map { $0.uppercased() })
        return bitmaps.filter { $0.hasSuffix("L") && bitmaps.contains(String($0.dropLast()) + "M") }
            .map { String($0.dropLast()) }.sorted()
    }
}
