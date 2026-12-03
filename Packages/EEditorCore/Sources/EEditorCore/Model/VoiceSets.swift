import Foundation

/// A sound set a player character can speak with: WAV files named its stem plus one character
/// (`Male1a.wav` … `Male1z.wav`), in the game's `lang/<language>/sounds` folder or the player's
/// own `sounds` folder. The chosen stem is the GAM record's "Voice Set" (0x158), and character
/// creation copies the stem's column of `CHARSND.2DA` into the CRE's sound strrefs (row N → slot
/// N). See docs/format-notes.md.
public struct VoiceSet: Sendable, Hashable, Identifiable {
    /// Upper case, as the GAM stores it (`MALE1`, `BDTPBE`).
    public let stem: String
    /// The game's name for it (`AoN: Baeloth`), or the stem as the files spell it (`Male1`).
    public let name: String
    public var id: String { stem }

    public init(stem: String, name: String) {
        self.stem = stem.uppercased()
        self.name = name
    }
}

extension GameText {
    /// The voices the game offers: every stem with sound files (≤ 8 letters, as the GAM field
    /// holds), named from `BGEE.LUA`'s `filenames_stringrefs` where it gives a short name; sorted
    /// as character creation sorts them, the Dragonspear (`BDTP`) ones last. PST:EE has none.
    public func voiceSets(folders: [URL]) -> [VoiceSet] {
        guard game != .pstee else { return [] }
        var spelled: [String: String] = [:] // upper-case stem → the files' spelling
        for folder in folders {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for file in names where file.lowercased().hasSuffix(".wav") {
                let stem = String(file.dropLast(4).dropLast())
                guard (1 ... 8).contains(stem.count) else { continue }
                if spelled[stem.uppercased()] == nil { spelled[stem.uppercased()] = stem }
            }
        }
        let names = voiceNames()
        return spelled.map { key, stem in VoiceSet(stem: key, name: names[key] ?? stem) }
            .sorted { a, b in
                let aNon = a.stem.hasPrefix("BDTP"), bNon = b.stem.hasPrefix("BDTP")
                return aNon != bNon ? bNon : a.stem < b.stem
            }
    }

    /// `filenames_stringrefs['BDTPBE'] = {32902, 2}` lines, read as names where the string is one
    /// (short, one line): the others point at unrelated lines in this game's text.
    private func voiceNames() -> [String: String] {
        guard let bytes = try? resources.data("BGEE", .lua) else { return [:] }
        var names: [String: String] = [:]
        for line in String(decoding: bytes, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let code = line.trimmingCharacters(in: .whitespaces)
            guard code.hasPrefix("filenames_stringrefs['"), let close = code.dropFirst(22).firstIndex(of: "'") else { continue }
            let stem = code[code.index(code.startIndex, offsetBy: 22) ..< close].uppercased()
            guard let brace = code.firstIndex(of: "{"),
                  let strref = code[brace...].dropFirst().split(separator: ",").first.flatMap({ UInt32($0.trimmingCharacters(in: .whitespaces)) }),
                  let text = string(strref), text.count <= 32, !text.contains(where: \.isNewline) else { continue }
            names[stem] = text
        }
        return names
    }

    /// The game's sound folders: `lang/<language>/sounds`, then English's, then the player's own
    /// (`sounds` next to the save folders, if given).
    public func soundFolders(documents: URL?) -> [URL] {
        let lang = resources.installRoot.appendingPathComponent("lang", isDirectory: true)
        return [lang.appendingPathComponent("\(resources.language)/sounds", isDirectory: true),
                lang.appendingPathComponent("en_US/sounds", isDirectory: true)]
            + (documents.map { [$0.appendingPathComponent("sounds", isDirectory: true)] } ?? [])
    }

    /// The CRE sound strrefs a voice gives (`CHARSND.2DA`'s column: slot → strref, −1 included),
    /// or nil when the table has no column for it (a voice of the player's own).
    public func voiceSlots(_ stem: String) -> [Int: StrRef]? {
        guard let table = try? resources.twoDA("CHARSND"), let column = table.columnIndex(stem.uppercased()) else { return nil }
        var slots: [Int: StrRef] = [:]
        for (row, label) in table.rowLabels.enumerated() {
            guard let slot = Int(label), (0 ..< 100).contains(slot),
                  let value = table.int(rowIndex: row, columnIndex: column) else { continue }
            slots[slot] = StrRef(truncatingIfNeeded: value)
        }
        return slots
    }
}

extension CRE {
    /// The strref slot holding the biography: `CHARSND.2DA` has a row for it (−1), which
    /// character creation doesn't apply.
    public static let biographySlot = 74

    /// Sets the sound strrefs a voice gives (each slot `CHARSND.2DA` has a row for, except the
    /// biography's); the others are left as they are.
    public mutating func applyVoice(_ slots: [Int: StrRef]) {
        for (slot, strref) in slots where slot != Self.biographySlot { header.setStrref(slot, strref) }
    }
}
