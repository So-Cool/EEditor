import SwiftUI

/// A section title that stands out from the rows beneath it: save list groups, spell types,
/// journal chapters. With `isExpanded`, it shows a disclosure chevron and the whole header folds
/// the section.
struct SectionHeader: View {
    let title: String
    var detail: String?
    var isExpanded: Binding<Bool>?
    /// Shows the edited dot.
    var isEdited = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let isExpanded {
                Image(systemName: "chevron.right")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                    .frame(width: 12)
            }
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(.primary)
            if isEdited { EditedDot(true) }
            if let detail {
                Text(detail).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .textCase(nil)
        .contentShape(Rectangle())
        .onTapGesture {
            guard let isExpanded else { return }
            withAnimation(.easeInOut(duration: 0.2)) { isExpanded.wrappedValue.toggle() }
        }
        .accessibilityAddTraits(isExpanded == nil ? [.isHeader] : [.isHeader, .isButton])
    }
}

extension SectionHeader {
    /// Used as a list row: no separator, a little space above.
    func listHeaderRow() -> some View {
        padding(.top, 10).padding(.bottom, 2).listRowSeparator(.hidden)
    }
}

extension Set {
    /// A binding to "is expanded" for a section whose key is in the set while it's folded.
    @MainActor static func expandedBinding(_ folded: Binding<Set<Element>>, for key: Element) -> Binding<Bool> {
        Binding(get: { !folded.wrappedValue.contains(key) },
                set: { if $0 { folded.wrappedValue.remove(key) } else { folded.wrappedValue.insert(key) } })
    }
}
