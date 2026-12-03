/// Which of a creature's effects differ from the saved ones, for the Effects tab's dots.
public struct EffectChanges: Equatable, Sendable {
    /// Indices (into the edited list) of effects with no identical saved effect: added or changed.
    public var changed: Set<Int> = []
    /// How many more saved effects are unmatched than edited ones: effects removed. (One removed
    /// and one added count as one changed.)
    public var removed = 0

    public init(changed: Set<Int>, removed: Int) {
        self.changed = changed
        self.removed = removed
    }

    public var isEmpty: Bool { changed.isEmpty && removed == 0 }

    /// Matches identical effects as a multiset, so order doesn't matter (setting a proficiency
    /// may rewrite its effect in place or append one).
    public init(edited: [Effect], saved: [Effect]) {
        var unmatched: [Effect: Int] = [:]
        for effect in saved { unmatched[effect, default: 0] += 1 }
        for (index, effect) in edited.enumerated() {
            if let count = unmatched[effect], count > 0 {
                unmatched[effect] = count - 1
            } else {
                changed.insert(index)
            }
        }
        // A changed effect leaves its old version unmatched; that's not a removal.
        removed = max(0, unmatched.values.reduce(0, +) - changed.count)
    }
}
