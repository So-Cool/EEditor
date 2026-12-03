import Foundation

/// An action a character animation shows in the game world, and where its frames are
/// (GemRB `CharAnimations.cpp`, `AddVHRSuffix`, for the "code mirror" type the class/race
/// animations 0x5000–0x6FFF use; checked against BG2:EE's files).
public enum WorldAction: String, CaseIterable, Sendable {
    case stand, ready, walk, attackSlash, attackBackslash, attackJab, shoot, cast, conjure, damage, die, twitch, headTurn, getUp

    public var title: String {
        switch self {
        case .stand: String(localized: "Stand", bundle: .module)
        case .ready: String(localized: "Ready", bundle: .module)
        case .walk: String(localized: "Walk", bundle: .module)
        case .attackSlash: String(localized: "Attack (slash)", bundle: .module)
        case .attackBackslash: String(localized: "Attack (backslash)", bundle: .module)
        case .attackJab: String(localized: "Attack (jab)", bundle: .module)
        case .shoot: String(localized: "Shoot", bundle: .module)
        case .cast: String(localized: "Cast", bundle: .module)
        case .conjure: String(localized: "Conjure", bundle: .module)
        case .damage: String(localized: "Hit", bundle: .module)
        case .die: String(localized: "Die", bundle: .module)
        case .twitch: String(localized: "Twitch / Sleep", bundle: .module)
        case .headTurn: String(localized: "Head turn", bundle: .module)
        case .getUp: String(localized: "Get up", bundle: .module)
        }
    }

    /// The body file's suffix and the cycle of direction 0 (south); `weapon`: 0 one-handed,
    /// 1 two-handed, 2 two weapons; `ranged`: 0 bow, 1 crossbow, 2 sling.
    func suffix(weapon: Int, ranged: Int?) -> (body: String, equipment: String, offset: Int)? {
        switch self {
        case .walk: ("G1", "G1", 0)
        case .ready: weapon == 1 ? ("G1", "G1", 27) : ("G1", "G1", 9)
        case .headTurn: ("G1", "G1", 18)
        case .damage: ("G1", "G1", 36)
        case .die: ("G1", "G1", 45)
        case .twitch: ("G1", "G1", 54)
        case .stand: ("G1", "G1", 63)
        case .getUp: ("G1", "G1", 81)
        case .conjure: ("CA", "CA", 0)
        case .cast: ("CA", "CA", 9)
        case .attackSlash: (["A1", "A2", "A7"][weapon], ["A1", "A2", "A7"][weapon], 0)
        case .attackBackslash: (["A3", "A4", "A8"][weapon], ["A3", "A4", "A8"][weapon], 0)
        case .attackJab: (["A5", "A6", "A9"][weapon], ["A5", "A6", "A9"][weapon], 0)
        case .shoot: ranged.map { (["SA", "SX", "SS"][$0], ["SA", "SX", "SS"][$0], 0) }
        }
    }
}

/// A direction a character faces, as the game numbers them: 0 south, 4 west, 8 north, 12 east.
/// Files hold 0–8; 9–15 are 7–1 mirrored.
public enum WorldDirection: Int, CaseIterable, Sendable {
    case south = 0, southWest = 2, west = 4, northWest = 6, north = 8, northEast = 10, east = 12, southEast = 14

    public var title: String {
        switch self {
        case .south: String(localized: "S", bundle: .module, comment: "Compass direction, abbreviated: south")
        case .southWest: String(localized: "SW", bundle: .module, comment: "Compass direction, abbreviated: south-west")
        case .west: String(localized: "W", bundle: .module, comment: "Compass direction, abbreviated: west")
        case .northWest: String(localized: "NW", bundle: .module, comment: "Compass direction, abbreviated: north-west")
        case .north: String(localized: "N", bundle: .module, comment: "Compass direction, abbreviated: north")
        case .northEast: String(localized: "NE", bundle: .module, comment: "Compass direction, abbreviated: north-east")
        case .east: String(localized: "E", bundle: .module, comment: "Compass direction, abbreviated: east")
        case .southEast: String(localized: "SE", bundle: .module, comment: "Compass direction, abbreviated: south-east")
        }
    }

    var storedCycle: Int { rawValue <= 8 ? rawValue : 16 - rawValue }
    var isMirrored: Bool { rawValue > 8 }

    /// The order the parts are drawn in (0 body, 1 weapon, 2 off-hand or shield, 3 helmet):
    /// GemRB's `zOrder_Mirror16`.
    var drawingOrder: [Int] {
        switch rawValue {
        case 0, 1, 15: [0, 3, 2, 1]
        case 2, 3, 13, 14: [0, 3, 1, 2]
        default: [1, 0, 3, 2]
        }
    }
}

/// An action's frames, all on one canvas (the character's feet at `origin`).
public struct WorldAnimation: Sendable {
    public let frames: [RGBAImage]
    /// Where the feet (the frames' common centre) are on the canvas.
    public let originX: Int
    public let originY: Int
    /// The engine's creature animations: 15 frames a second.
    public static let framesPerSecond = 15
}

extension GameText {
    /// The INI settings the in-world view needs, for a `[character]` animation of type 6000 or
    /// 5000 (the "low" ones, e.g. 0x5012 cleric female dwarf: the same files and cycles).
    struct WorldInfo {
        let resref: String
        let armorBase: String
        let armorSpecific: String
        let armorMax: Int
        let weaponSize, helmetSize, shieldSize: String
        let showsHelmet: Bool
        let falseColor: Bool
        let ellipse: Int
    }

    func worldInfo(animationID: UInt32) -> WorldInfo? {
        worldInfoCache.value(animationID) { readWorldInfo(animationID: animationID) }
    }

    private func readWorldInfo(animationID: UInt32) -> WorldInfo? {
        let name = String(format: "%04X", animationID & 0xFFFF)
        guard let bytes = try? resources.data(name, .ini) else { return nil }
        let ini = INI(bytes: bytes)
        guard ["5000", "6000"].contains(ini.value("general", "animation_type")), ini.sections["character"] != nil,
              let resref = ini.value("character", "resref")?.uppercased(), resref.count >= 4 else { return nil }
        func size(_ key: String) -> String? {
            guard let code = ini.value("character", key)?.uppercased(), code.count == 3, code != "NONE" else { return nil }
            return String(code.suffix(1))
        }
        let weapon = size("height_code") ?? "M"
        return WorldInfo(resref: resref, armorBase: ini.value("character", "resref_armor_base")?.uppercased() ?? String(resref.suffix(1)),
                         armorSpecific: ini.value("character", "resref_armor_specific")?.uppercased() ?? String(resref.suffix(1)),
                         armorMax: Int(ini.value("character", "armor_max_code") ?? "") ?? 4,
                         weaponSize: weapon, helmetSize: size("height_code_helmet") ?? weapon,
                         shieldSize: size("height_code_shield") ?? weapon,
                         showsHelmet: ini.value("character", "equip_helmet") == "1",
                         falseColor: ini.value("character", "false_color") == "1",
                         ellipse: Int(ini.value("general", "ellipse") ?? "") ?? 16)
    }

    /// A BAM, parsed once (the in-world files hold hundreds of frames).
    func cachedBAM(_ resref: String) -> BAM? {
        bamCache.value(resref.uppercased()) { (try? resources.data(resref, .bam)).flatMap { $0 }.flatMap { try? BAM(bytes: $0) } }
    }
}

extension BAM {
    /// Whether a cycle has a real frame, not only 1-pixel placeholders.
    func hasFrames(cycle: Int) -> Bool {
        (0 ..< 300).lazy.map { self.frameIndex(cycle: cycle, index: $0) }.prefix { $0 != nil }
            .contains { self.frames[$0!].width > 1 || self.frames[$0!].height > 1 }
    }
}

extension CRE {
    /// A split `G1` body file and its siblings (`CHMF4G14` → `CHMF4G1`, `CHMF4G11`…`G19`).
    static func splitSiblings(_ name: String) -> [String] {
        var stem = name
        if name.dropLast().hasSuffix("G1"), name.last?.isNumber == true { stem = String(name.dropLast()) }
        guard stem.hasSuffix("G1") else { return [name] }
        return [stem] + (1 ... 9).map { "\(stem)\($0)" }
    }

    /// The actions its files have, in the menu's order.
    public func worldActions(text: GameText) -> [WorldAction] {
        WorldAction.allCases.filter { action in
            guard let parts = worldParts(text: text, action: action, options: PaperDollOptions()) else { return false }
            return text.cachedBAM(parts[0].resref) != nil
        }
    }

    /// The files drawn for an action, in part order (0 body, 1 weapon, 2 off-hand or shield,
    /// 3 helmet), each with its colours; nil when the action has no files for this character.
    func worldParts(text: GameText, action: WorldAction, options: PaperDollOptions)
        -> [(part: Int, resref: String, colors: [UInt8], offset: Int)]? {
        guard let info = text.worldInfo(animationID: header.animationID) else { return nil }
        let layers = paperDollLayers(text: text) ?? []
        func itm(_ slot: Int?) -> ITM? {
            guard let slot, let item = item(inSlot: slot) else { return nil }
            return try? text.resources.item(item.resource.name)
        }
        func code(_ itm: ITM?) -> String? {
            let code = itm?.animation.uppercased().trimmingCharacters(in: .whitespaces) ?? ""
            return code.isEmpty ? nil : code
        }
        let launcher = launcherSlot(text: text)
        let ranged: Int? = launcher.flatMap { itm($0) }.flatMap { [15: 0, 27: 1, 18: 2][Int($0.itemType)] }
        let mainSlot = selectedWeaponSlot.map { $0 >= 13 ? launcher : $0 } ?? nil
        let twoHanded = itm(mainSlot).map { $0.flags & 0x2 != 0 } ?? false
        let offHand = offHandSlot(text: text)
        let weaponType = offHand != nil ? 2 : twoHanded ? 1 : 0
        guard let suffix = action.suffix(weapon: weaponType, ranged: ranged) else { return nil }
        // With a launcher selected the character shoots; it doesn't swing it.
        if ranged != nil, [.attackSlash, .attackBackslash, .attackJab].contains(action) { return nil }

        // The armour level: up to the top one, which uses the "specific" letter (`CHMF4`); the
        // others the base one (`CHMB1`–`CHMB3`).
        var armor = 1
        if options.shown.contains(.armor), let digit = code(itm(1))?.first?.wholeNumberValue, digit >= 1 { armor = min(digit, info.armorMax) }
        let stem = String(info.resref.dropLast())
        let letter = armor >= info.armorMax ? info.armorSpecific : info.armorBase
        let bodies = ["\(stem)\(letter)\(armor)\(suffix.body)", "\(stem)\(info.armorBase)\(armor)\(suffix.body)",
                      "\(info.resref)\(armor)\(suffix.body)"]
        // BG:EE splits `G1` into `G11`–`G19`, each file holding some of the 99 cycles and 1-pixel
        // placeholders for the rest (`CHMF4G1` itself only the ready ones).
        let files = suffix.body == "G1" ? bodies.flatMap { name in [name] + (1 ... 9).map { "\(name)\($0)" } } : bodies
        guard let body = files.first(where: { text.cachedBAM($0)?.hasFrames(cycle: suffix.offset) == true }) else { return nil }
        let colors = layers.first?.colors ?? self.colors
        func layerColors(_ kind: PaperDollLayer.Kind) -> [UInt8] { layers.first { $0.kind == kind }?.colors ?? colors }

        var parts = [(part: 0, resref: body, colors: colors, offset: suffix.offset)]
        if options.shown.contains(.weapon), let weapon = code(itm(action == .shoot ? launcher : mainSlot)) {
            parts.append((1, "WQ\(info.weaponSize)\(weapon)\(suffix.equipment)", layerColors(.weapon), suffix.offset))
        }
        // An off-hand weapon hidden draws nothing there (not its main-hand image, as a shield).
        if let offHand {
            if options.shown.contains(.offHand), let weapon = code(itm(offHand)) {
                parts.append((2, "WQ\(info.shieldSize)\(weapon)O\(suffix.equipment)", layerColors(.offHand), suffix.offset))
            }
        } else if !twoHanded, options.shown.contains(.shield), wornSlots(text: text).contains(2), let shield = code(itm(2)) {
            parts.append((2, "WQ\(info.shieldSize)\(shield)\(suffix.equipment)", layerColors(.shield), suffix.offset))
        }
        if info.showsHelmet, options.shown.contains(.helmet), let helmet = code(itm(0)) {
            parts.append((3, "WQ\(info.helmetSize)\(helmet)\(suffix.equipment)", layerColors(.helmet), suffix.offset))
        }
        return parts.filter { text.cachedBAM($0.resref) != nil }
    }

    /// An action's frames facing a direction: body and equipment recoloured, drawn in the
    /// direction's order, mirrored for the east side, on one canvas fitting every frame.
    public func worldAnimation(text: GameText, action: WorldAction, direction: WorldDirection,
                               options: PaperDollOptions = PaperDollOptions()) -> WorldAnimation? {
        guard let info = text.worldInfo(animationID: header.animationID), let gradients = text.colorGradients(),
              let parts = worldParts(text: text, action: action, options: options), !parts.isEmpty else { return nil }
        struct Placed { let image: RGBAImage; let x: Int; let y: Int }
        var frameParts: [[Int: Placed]] = []
        var palettes: [String: [[UInt8]]] = [:]
        let cycle = parts[0].offset + direction.storedCycle
        guard let bodyBAM = text.cachedBAM(parts[0].resref) else { return nil }
        let count = (0 ..< 200).prefix { bodyBAM.frameIndex(cycle: cycle, index: $0) != nil }.count
        guard count > 0 else { return nil }
        // A split body can spread even one cycle over its files (BG:EE's die: some frames in
        // `G14`, the rest in `G15`), each with placeholders for the frames it lacks.
        let bodyFiles = Self.splitSiblings(parts[0].resref).compactMap { name in
            text.cachedBAM(name).flatMap { $0.hasFrames(cycle: cycle) ? (name, $0) : nil }
        }
        func isReal(_ bam: BAM, _ index: Int) -> Bool { bam.frames[index].width > 1 || bam.frames[index].height > 1 }
        for frame in 0 ..< count {
            var placed: [Int: Placed] = [:]
            for part in parts {
                let file: (name: String, bam: BAM, index: Int)?
                if part.part == 0 {
                    file = bodyFiles.lazy.compactMap { name, bam in
                        bam.frameIndex(cycle: cycle, index: frame).flatMap { isReal(bam, $0) ? (name, bam, $0) : nil }
                    }.first
                } else {
                    file = text.cachedBAM(part.resref).flatMap { bam in
                        (bam.frameIndex(cycle: cycle, index: frame) ?? bam.frameIndex(cycle: cycle, index: 0)).map { (part.resref, bam, $0) }
                    }
                }
                // A paletted (V1) BAM only: a V2 one has no palette to colour.
                guard let (name, bam, index) = file, bam.paletteColors.count > max(1, bam.transparentIndex) else { continue }
                if palettes[name] == nil {
                    var palette = bam.paletteColors
                    if info.falseColor { palette = PaperDollPalette.make(base: palette, colors: part.colors, gradients: gradients) }
                    palette[bam.transparentIndex] = [0, 0, 0, 0]
                    palette[1] = [0, 0, 0, 128] // the shadow entry
                    palettes[name] = palette
                }
                guard var image = try? bam.image(frame: index, palette: palettes[name]!) else { continue }
                let f = bam.frames[index]
                var x = -f.centerX
                if direction.isMirrored {
                    image = image.mirrored()
                    x = f.centerX - image.width
                }
                placed[part.part] = Placed(image: image, x: x, y: -f.centerY)
            }
            frameParts.append(placed)
        }
        let all = frameParts.flatMap(\.values)
        guard !all.isEmpty else { return nil }
        let ringWidth = info.ellipse * 2, ringHeight = max(info.ellipse * 3 / 2, 4)
        let minX = min(all.map(\.x).min()!, -ringWidth / 2 - 1), minY = min(all.map(\.y).min()!, -ringHeight / 2 - 1)
        let maxX = max(all.map { $0.x + $0.image.width }.max()!, ringWidth / 2 + 2)
        let maxY = max(all.map { $0.y + $0.image.height }.max()!, ringHeight / 2 + 2)
        let frames = frameParts.map { placed -> RGBAImage in
            var canvas = RGBAImage(width: maxX - minX, height: maxY - minY)
            if let ring = options.ring {
                canvas.drawEllipse(centerX: -minX, centerY: -minY, radiusX: ringWidth / 2, radiusY: ringHeight / 2, rgb: ring.rgb)
            }
            for part in direction.drawingOrder { if let p = placed[part] { canvas.draw(p.image, atX: p.x - minX, y: p.y - minY) } }
            return canvas
        }
        return WorldAnimation(frames: frames, originX: -minX, originY: -minY)
    }
}
