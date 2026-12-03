import Foundation

public enum EffectEditError: Error, Equatable, LocalizedError {
    case noSuchEffect(Int)
    /// A V2 effect can't go into a creature storing V1 effects without losing its V2 fields.
    case olderFormat

    public var errorDescription: String? {
        switch self {
        case let .noSuchEffect(index): String(localized: "There's no effect \(index + 1).", bundle: .module)
        case .olderFormat: String(localized: "This character stores effects in the older format (EFF V1), which can't hold this effect's fields.", bundle: .module)
        }
    }
}

extension CRE {
    /// A new permanent effect with the opcode, laid out as the engine writes them.
    public func newEffect(opcode: UInt32) -> Effect {
        var effect = Self.permanentEffect(version: effectVersion)
        effect.opcode = opcode
        return effect
    }

    /// The effect in this creature's format: V1 feature blocks become V2; V2 into a V1 creature
    /// is refused.
    public func fitting(_ effect: Effect) throws -> Effect {
        if effect.version == effectVersion { return effect }
        guard effectVersion == .v2 else { throw EffectEditError.olderFormat }
        return effect.convertedToV2()
    }

    /// Removes the effects at these indices (others keep their order).
    public mutating func removeEffects(at indices: [Int]) throws {
        if let bad = indices.first(where: { !effects.indices.contains($0) }) { throw EffectEditError.noSuchEffect(bad) }
        for index in Set(indices).sorted(by: >) { effects.remove(at: index) }
    }

    /// Inserts effects (converted to this creature's format) at an index, or at the end.
    public mutating func insertEffects(_ new: [Effect], at index: Int? = nil) throws {
        let fitted = try new.map(fitting)
        let position = index ?? effects.count
        guard (0 ... effects.count).contains(position) else { throw EffectEditError.noSuchEffect(position) }
        effects.insert(contentsOf: fitted, at: position)
    }

    public mutating func replaceEffect(at index: Int, with effect: Effect) throws {
        guard effects.indices.contains(index) else { throw EffectEditError.noSuchEffect(index) }
        effects[index] = try fitting(effect)
    }
}

/// Effects on the pasteboard: JSON marked as EEditor's, with the game they came from and their
/// raw bytes, so every field survives a copy between characters or saves.
public struct EffectClipboard: Codable, Equatable, Sendable {
    public var eeditor = "effects"
    public let game: String
    /// "v1" or "v2".
    public let version: String
    /// Base64 of each effect's bytes.
    public let effects: [String]

    public init(game: String, effects: [Effect]) {
        self.game = game
        version = effects.first?.version == .v1 ? "v1" : "v2"
        self.effects = effects.map { Data($0.raw).base64EncodedString() }
    }

    public var text: String? { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } }

    /// Nil when the text isn't EEditor's effects JSON.
    public init?(text: String?) {
        guard let data = text?.data(using: .utf8), let clip = try? JSONDecoder().decode(Self.self, from: data),
              clip.eeditor == "effects" else { return nil }
        self = clip
    }

    /// The effects, or nil if any is malformed.
    public var decoded: [Effect]? {
        let version: EffectVersion = self.version == "v1" ? .v1 : .v2
        let decoded = effects.compactMap { Data(base64Encoded: $0).flatMap { try? Effect(version: version, raw: [UInt8]($0)) } }
        return decoded.count == effects.count ? decoded : nil
    }
}
