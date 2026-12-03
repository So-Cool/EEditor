import AppKit
import SwiftUI

/// A whole-number field with up/down buttons. It edits freely and commits on Return or when it
/// loses focus; an empty field commits as 0, clamped to `range`. With `grouped`, digits are shown
/// in threes with a narrow space, also while typing. A leading minus is accepted when the range
/// allows negatives.
struct NumberField: View {
    /// A number grouped the way the fields show it ("8 000 000").
    static func grouped(_ value: Int) -> String { DigitsField.format(value: value, grouped: true) }

    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var grouped = false
    var width: CGFloat = 96
    var showsStepper = true
    /// Called when the field gains keyboard focus (e.g. to select its table row).
    var onFocus: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            DigitsField(value: $value, range: range, grouped: grouped, onFocus: onFocus)
                .frame(width: width)
                .accessibilityLabel(title)
            if showsStepper {
                Stepper(title, value: $value, in: range)
                    .labelsHidden()
            }
        }
    }
}

/// The text part of `NumberField`. AppKit, because re-grouping the digits on every keystroke
/// means rewriting the text, and SwiftUI's text field (before macOS 15) then moves the cursor to
/// the end; this keeps it after the same digit.
private struct DigitsField: NSViewRepresentable {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let grouped: Bool
    let onFocus: (() -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = FocusReportingField(string: Self.format(value: value, grouped: grouped))
        field.onFocus = onFocus
        context.coordinator.field = field
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.commit(_:))
        field.alignment = .right
        field.controlSize = .small
        field.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        field.bezelStyle = .roundedBezel
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        (field as? FocusReportingField)?.onFocus = onFocus
        // Leave the text alone while it's being typed, unless the value changed underneath (undo,
        // Heal & Refill, Discard): then the typed text is stale and would be written back.
        let coordinator = context.coordinator
        guard field.currentEditor() == nil || value != coordinator.shown else { return }
        coordinator.shown = value
        let text = Self.format(value: value, grouped: grouped)
        if field.stringValue != text { field.stringValue = text }
    }

    static func format(value: Int, grouped: Bool) -> String {
        (value < 0 ? "-" : "") + format(String(value.magnitude), grouped: grouped)
    }

    /// The typed text reduced to an optional leading minus (when allowed) and digits.
    static func clean(_ text: String, allowsNegative: Bool) -> (negative: Bool, digits: String) {
        let negative = allowsNegative && text.trimmingCharacters(in: .whitespaces).hasPrefix("-")
        return (negative, String(text.filter(\.isASCIIDigit).prefix(18)))
    }

    /// "1234567" → "1 234 567" with narrow no-break spaces.
    static func format(_ digits: String, grouped: Bool) -> String {
        guard grouped else { return digits }
        var groups: [Substring] = []
        var rest = Substring(digits)
        while rest.count > 3 {
            groups.insert(rest.suffix(3), at: 0)
            rest = rest.dropLast(3)
        }
        groups.insert(rest, at: 0)
        return groups.joined(separator: "\u{202F}")
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: DigitsField

        /// The model value the field last showed or committed.
        var shown: Int
        weak var field: NSTextField?

        init(_ parent: DigitsField) {
            self.parent = parent
            shown = parent.value
        }

        // MARK: Typing undo
        //
        // The text is rewritten on every keystroke (re-grouped), which AppKit's own typing undo
        // can't follow: it would remove the wrong digits. So typing is one undo step of our own,
        // back to the text as it was when editing began (as the Mac treats a run of typing), in
        // the window's undo manager next to the document's edits; it goes when editing ends.

        /// The text and selection to go back to, and whether a step for it is registered.
        private var typingStart: (text: String, selection: NSRange)?
        private var hasTypingStep = false

        func controlTextDidBeginEditing(_ notification: Notification) {
            (notification.userInfo?["NSFieldEditor"] as? NSTextView)?.allowsUndo = false
            let text = DigitsField.format(value: shown, grouped: parent.grouped)
            typingStart = (text, NSRange(location: 0, length: text.utf16.count))
            hasTypingStep = false
        }

        private func registerTypingStep() {
            guard !hasTypingStep, let start = typingStart, let undoManager = field?.window?.undoManager else { return }
            hasTypingStep = true
            undoManager.registerUndo(withTarget: self) { coordinator in
                MainActor.assumeIsolated { coordinator.restore(start) }
            }
            undoManager.setActionName(String(localized: "Typing"))
        }

        /// Puts the text back (undo) or forward again (redo), registering the way back.
        private func restore(_ state: (text: String, selection: NSRange)) {
            guard let field, let editor = field.currentEditor() as? NSTextView, let undoManager = field.window?.undoManager else { return }
            let current = (text: editor.string, selection: editor.selectedRange())
            editor.string = state.text
            editor.setSelectedRange(NSRange(location: min(state.selection.location, state.text.utf16.count),
                                            length: min(state.selection.length, max(0, state.text.utf16.count - state.selection.location))))
            undoManager.registerUndo(withTarget: self) { coordinator in
                MainActor.assumeIsolated { coordinator.restore(current) }
            }
            undoManager.setActionName(String(localized: "Typing"))
            // After an undo, more typing starts a new step from here; after a redo, the step is back.
            hasTypingStep = !undoManager.isUndoing
            if undoManager.isUndoing { typingStart = state }
        }

        /// Keeps only digits, re-groups them, and puts the cursor back after the same digit.
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField,
                  let editor = field.currentEditor() as? NSTextView else { return }
            registerTypingStep()
            let old = editor.string
            let cursor = editor.selectedRange().location
            let digitsBeforeCursor = String(old.utf16.prefix(cursor)).flatMap { $0.filter(\.isASCIIDigit).count } ?? 0
            let (negative, digits) = DigitsField.clean(old, allowsNegative: parent.range.lowerBound < 0)
            let new = (negative ? "-" : "") + DigitsField.format(digits, grouped: parent.grouped)
            guard new != old else { return }
            editor.string = new
            var seen = 0
            var location = 0
            if negative, digitsBeforeCursor == 0, cursor > 0 { location = 1 } // just after the minus
            for unit in new.utf16 where seen < digitsBeforeCursor {
                location += 1
                if (0x30 ... 0x39).contains(unit) { seen += 1 }
            }
            editor.setSelectedRange(NSRange(location: location, length: 0))
        }

        /// The group spaces aren't stops: arrow keys hop over them, and deleting next to one
        /// deletes the digit beyond it.
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            let text = textView.string as NSString
            let location = textView.selectedRange().location
            func isSpace(_ index: Int) -> Bool {
                index >= 0 && index < text.length && text.character(at: index) == 0x202F
            }
            /// The selection edge a move changed (the caret, or the end being extended).
            func movedEdge(from old: NSRange, to new: NSRange) -> Int {
                new.location != old.location ? new.location : new.location + new.length
            }
            /// Runs the text view's own action. Not `doCommand(by:)`, which would ask this delegate
            /// again and recurse forever.
            func run(_ action: Selector) { _ = textView.perform(action, with: nil) }
            let before = textView.selectedRange()
            let collapsesSelection = before.length > 0 && !NSStringFromSelector(selector).contains("ModifySelection")
            switch selector {
            case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveLeftAndModifySelection(_:)),
                 #selector(NSResponder.moveBackward(_:)), #selector(NSResponder.moveBackwardAndModifySelection(_:)):
                run(selector)
                // Moving left crosses the character just right of the new edge (nothing is crossed
                // when a selection just collapses).
                if !collapsesSelection, isSpace(movedEdge(from: before, to: textView.selectedRange())) { run(selector) }
                return true
            case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveRightAndModifySelection(_:)),
                 #selector(NSResponder.moveForward(_:)), #selector(NSResponder.moveForwardAndModifySelection(_:)):
                run(selector)
                // Moving right crosses the character just left of the new edge.
                if !collapsesSelection, isSpace(movedEdge(from: before, to: textView.selectedRange()) - 1) { run(selector) }
                return true
            case #selector(NSResponder.deleteBackward(_:)):
                guard textView.selectedRange().length == 0, isSpace(location - 1) else { return false }
                textView.setSelectedRange(NSRange(location: location - 1, length: 0))
                run(selector)
                return true
            case #selector(NSResponder.deleteForward(_:)):
                guard textView.selectedRange().length == 0, isSpace(location) else { return false }
                textView.setSelectedRange(NSRange(location: location + 1, length: 0))
                run(selector)
                return true
            default:
                return false
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            (notification.userInfo?["NSFieldEditor"] as? NSTextView)?.allowsUndo = true
            // The typing steps go with the editing: they'd act on whatever field is edited next.
            field.window?.undoManager?.removeAllActions(withTarget: self)
            typingStart = nil
            hasTypingStep = false
            commit(field)
        }

        @objc func commit(_ sender: NSTextField) {
            let (negative, digits) = DigitsField.clean(sender.stringValue, allowsNegative: parent.range.lowerBound < 0)
            let typed = (Int(digits) ?? 0) * (negative ? -1 : 1)
            let value = min(max(typed, parent.range.lowerBound), parent.range.upperBound)
            if value != parent.value { parent.value = value }
            shown = value
            sender.stringValue = DigitsField.format(value: value, grouped: parent.grouped)
        }
    }
}

/// A text field that says when it gains focus (a click or Tab: event handling, not a view update,
/// so the callback may change view state).
private final class FocusReportingField: NSTextField {
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
