import EEditorCore
import SwiftUI

/// The class's HLA table (`LU*.2DA`): each ability with how often it's been taken out of how
/// often it can be, and why the game wouldn't offer it now (a missing prerequisite, an ability
/// that rules it out, the limit). Those are warnings, not blocks, as with proficiency stars above
/// the class's maximum. Add takes it once more; the sheet stays open for more.
struct HighLevelAbilityPicker: View {
    let document: SaveDocumentModel
    let member: Int
    let images: ImageCache
    @State private var message: String?
    @Environment(\.dismiss) private var dismiss

    private var table: [GameText.HighLevelAbility] { document.highLevelAbilityTable(member) ?? [] }
    private var picks: [String: Int] { document.creature(member)?.highLevelAbilityPicks ?? [:] }

    var body: some View {
        VStack(spacing: 0) {
            // A plain stack, not a List: a List in a sheet got stuck re-laying out its rows (the
            // app hung) when Add was clicked quickly and rows grew a warning line.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(table, id: \.resref) { hla in
                        row(hla).padding(.horizontal, 14)
                        Divider()
                    }
                }
                .padding(.vertical, 4)
            }
            Divider()
            HStack {
                if let message {
                    Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.orange).lineLimit(2)
                } else {
                    Text("Taken as the game takes them at level-up: passive abilities as effects, the others as innate abilities.")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 600, height: 560)
        .task(id: message) {
            guard message != nil, (try? await Task.sleep(for: .seconds(5))) != nil else { return }
            message = nil
        }
    }

    private func row(_ hla: GameText.HighLevelAbility) -> some View {
        let taken = picks[hla.resref] ?? 0
        let notes = warnings(hla, taken: taken)
        return HStack(spacing: 8) {
            IconImage(kind: .spell(hla.resref), images: images, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name(hla.resref))
                    if hla.isPassive {
                        Text("Passive").font(.caption)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(.quaternary))
                    }
                }
                Text(hla.resref).font(.caption).foregroundStyle(.secondary)
                ForEach(notes, id: \.self) { Text($0).font(.caption).foregroundStyle(.orange) }
            }
            Spacer()
            InfoButton(subject: .spell(hla.resref), document: document)
            Text(hla.numAllowed.map { String(localized: "\(taken) of \($0)") } ?? "\(taken)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 60, alignment: .trailing)
            Button("Add") {
                message = document.addHighLevelAbility(hla, member: member)
                if message != nil { NSSound.beep() }
            }
        }
        .padding(.vertical, 5)
    }

    private func name(_ resref: String) -> String { document.spellInfo(resref)?.name ?? resref }

    private func warnings(_ hla: GameText.HighLevelAbility, taken: Int) -> [String] {
        var notes: [String] = []
        let missing = hla.prerequisites.filter { (picks[$0] ?? 0) == 0 }
        if !missing.isEmpty { notes.append(String(localized: "Needs \(missing.map(name).joined(separator: ", "))")) }
        let excluding = hla.excludedBy.filter { (picks[$0] ?? 0) > 0 }
        if !excluding.isEmpty {
            // An ability excluded by itself can be taken once.
            notes.append(excluding == [hla.resref] ? String(localized: "Can be taken once")
                          : String(localized: "Ruled out by \(excluding.map(name).joined(separator: ", "))"))
        }
        if let limit = hla.numAllowed, taken >= limit { notes.append(String(localized: "Taken as often as the game allows (\(limit))")) }
        return notes
    }
}
