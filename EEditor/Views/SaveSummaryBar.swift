import EEditorCore
import SwiftUI

/// Party-wide values from the GAM header;
/// gold and reputation are editable.
/// Takes its values as parameters (environment objects in leaf views).
struct SaveSummaryBar: View {
    let gam: GAM
    let gameDataProblem: String?
    @Binding var gold: UInt32
    @Binding var reputation: Int
    var isGoldEdited = false
    var isReputationEdited = false
    /// Heal & Refill for the selected character (nil when none is selected) and the whole party.
    var healSelected: (() -> Void)?
    var healParty: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let gameDataProblem {
                Label(gameDataProblem, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                GridRow {
                    Text("Gold").foregroundStyle(.secondary)
                    HStack(spacing: 4) {
                        // A save already above the limit keeps its value until it's edited.
                        NumberField(title: String(localized: "Gold"), value: goldValue,
                                    range: 0 ... max(SaveDocumentModel.goldLimit, Int(gold)), grouped: true)
                            .help("Party gold")
                        EditedDot(isGoldEdited)
                    }
                }
                GridRow {
                    Text("Reputation").foregroundStyle(.secondary)
                    HStack(spacing: 4) {
                        NumberField(title: String(localized: "Reputation"), value: reputationValue, range: 1 ... 20)
                            .help("Party reputation, 1–20")
                        EditedDot(isReputationEdited)
                    }
                }
                GridRow {
                    Text("Game time").foregroundStyle(.secondary)
                    Text(gameTime)
                }
                if !gam.header.campaign.isEmpty {
                    GridRow {
                        Text("Campaign").foregroundStyle(.secondary)
                        Text(gam.header.campaign)
                    }
                }
            }
            .font(.callout)
            .lineLimit(1)
            .controlSize(.small)
            if let healParty {
                // One row when the sidebar is wide enough, else the buttons go below.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        healLabel
                        Spacer(minLength: 4)
                        healButtons(healParty)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        healLabel
                        HStack(spacing: 6) { healButtons(healParty) }
                    }
                }
                .font(.callout)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .endsEditingOnBackgroundClick()
    }

    private var healLabel: some View {
        HStack(spacing: 3) {
            Text("Heal & Refill").foregroundStyle(.secondary)
            NoteButton(title: String(localized: "Heal & Refill"), lines: Self.healNote,
                       footnote: String(localized: "Selected: the character shown. Party: everyone in the party."))
        }
        .fixedSize()
    }

    @ViewBuilder private func healButtons(_ healParty: @escaping () -> Void) -> some View {
        Button("Selected") { healSelected?() }
            .disabled(healSelected == nil)
            .fixedSize()
        Button("Party", action: healParty)
            .fixedSize()
    }

    static let healNote = [
        String(localized: "Restores spent spells, sorcerer casts and innate uses."),
        String(localized: "Sets HP to maximum."),
        String(localized: "Clears fatigue and intoxication."),
        String(localized: "Unlike resting in the game, no time passes and effects stay as they are."),
    ]

    /// Gold as typed, kept within what the save can store.
    private var goldValue: Binding<Int> {
        Binding(get: { Int(gold) }, set: { gold = UInt32(clamping: $0) })
    }

    private var reputationValue: Binding<Int> {
        Binding(get: { reputation }, set: { reputation = min(max($0, 1), 20) })
    }

    /// 300 game-time units are one in-game hour; days count from 0, as the game shows them
    /// (checked in-game: the ToB sequencer save, time 2121, shows day 0, hour 7).
    private var gameTime: String {
        let hours = Int(gam.header.gameTime) / 300
        return String(localized: "Day \(String(hours / 24)), hour \(String(hours % 24))")
    }
}
