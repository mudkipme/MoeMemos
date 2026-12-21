import SwiftUI

/// Applies programmatic edits through `UITextView` so they can be undone.
@MainActor
final class TextViewController {
    weak var textView: UITextView?

    enum EditResult: Equatable { case applied, unavailable, ignored }

    var text: String? { textView?.text }
    var selectedRange: NSRange? { textView?.selectedRange }
    var isComposing: Bool { textView?.markedTextRange != nil }

    func commitComposition() {
        guard let textView else { return }
        textView.unmarkText()
        textView.delegate?.textViewDidChange?(textView)
        textView.delegate?.textViewDidChangeSelection?(textView)
    }

    /// Only an unavailable view permits a binding fallback. Composition and stale
    /// selections must never turn into a direct replacement of the editor text.
    @discardableResult
    func apply(_ edit: MarkdownEdit) -> EditResult {
        guard let textView else { return .unavailable }
        guard !isComposing, textView.isEditable, edit.isValid(in: textView.text),
              let start = textView.position(from: textView.beginningOfDocument, offset: edit.range.location),
              let end = textView.position(from: start, offset: edit.range.length),
              let range = textView.textRange(from: start, to: end) else { return .ignored }
        textView.replace(range, withText: edit.replacement)
        textView.selectedRange = edit.selection
        // `replace(_:withText:)` doesn't reliably notify the delegate, so sync the bindings here.
        textView.delegate?.textViewDidChange?(textView)
        textView.delegate?.textViewDidChangeSelection?(textView)
        return .applied
    }
}

private final class MarkdownTextView: UITextView {
    private struct Shortcut {
        let id: String
        let input: String
        let modifiers: UIKeyModifierFlags
        let title: () -> String
        let perform: (MarkdownTextView) -> Void
    }

    private static let shortcuts: [Shortcut] = [
        Shortcut(id: "bold", input: "b", modifiers: .command, title: { MarkdownFormat.bold.title }) { $0.onFormat?(.bold) },
        Shortcut(id: "italic", input: "i", modifiers: .command, title: { MarkdownFormat.italic.title }) { $0.onFormat?(.italic) },
        Shortcut(id: "link", input: "k", modifiers: .command, title: { MarkdownFormat.link.title }) { $0.onFormat?(.link) },
        Shortcut(id: "strikethrough", input: "x", modifiers: [.command, .shift], title: { MarkdownFormat.strikethrough.title }) { $0.onFormat?(.strikethrough) },
        Shortcut(id: "numberedList", input: "7", modifiers: [.command, .shift], title: { MarkdownFormat.numberedList.title }) { $0.onFormat?(.numberedList) },
        Shortcut(id: "bulletList", input: "8", modifiers: [.command, .shift], title: { MarkdownFormat.bulletList.title }) { $0.onFormat?(.bulletList) },
        Shortcut(id: "toggleTodo", input: "9", modifiers: [.command, .shift], title: {
            Bundle.main.localizedString(forKey: "input.toggle-checklist", value: nil, table: nil)
        }) { $0.onToggleTodo?() },
    ]

    var onFormat: ((MarkdownFormat) -> Void)?
    var onToggleTodo: (() -> Void)?

    override var keyCommands: [UIKeyCommand]? {
        Self.shortcuts.map { shortcut in
            let command = UIKeyCommand(
                title: shortcut.title(),
                action: #selector(performEditorKeyCommand(_:)),
                input: shortcut.input,
                modifierFlags: shortcut.modifiers,
                propertyList: shortcut.id
            )
            command.wantsPriorityOverSystemBehavior = true
            return command
        } + (super.keyCommands ?? [])
    }

    @objc private func performEditorKeyCommand(_ command: UIKeyCommand) {
        guard isEditable, markedTextRange == nil,
              let id = command.propertyList as? String,
              let shortcut = Self.shortcuts.first(where: { $0.id == id }) else { return }
        shortcut.perform(self)
    }
}

struct TextView: UIViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    @Binding var text: String
    @Binding var selection: TextSelection?
    @Binding var isFocused: Bool
    var controller: TextViewController?
    var onFormat: ((MarkdownFormat) -> Void)?
    var onToggleTodo: (() -> Void)?
    var onCompositionChange: ((Bool) -> Void)?

    func makeUIView(context: Context) -> UITextView {
        let textView = MarkdownTextView(frame: .zero)
        textView.font = .preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.delegate = context.coordinator
        textView.isScrollEnabled = true
        textView.backgroundColor = .clear
        textView.isEditable = true
        textView.isSelectable = true
        textView.keyboardDismissMode = .interactive
        controller?.textView = textView
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        // Delegates must use the latest bindings and avoid publishing state while
        // SwiftUI applies programmatic text, selection, or focus changes.
        context.coordinator.parent = self
        context.coordinator.updateView(textView, isEnabled: isEnabled)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    static func dismantleUIView(_ textView: UITextView, coordinator: Coordinator) {
        coordinator.responderUpdateTask?.cancel()
    }

    private func nsRange(for selection: TextSelection?, in text: String) -> NSRange? {
        guard let selection else { return nil }
        switch selection.indices {
        case .selection(let range):
            guard let lower = String.Index(range.lowerBound, within: text),
                  let upper = String.Index(range.upperBound, within: text) else { return nil }
            return NSRange(lower..<upper, in: text)
        case .multiSelection:
            return nil
        @unknown default:
            return nil
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: TextView
        var isUpdatingView = false
        private(set) var responderUpdateTask: Task<Void, Never>?
        private var isComposing = false

        init(_ parent: TextView) {
            self.parent = parent
        }

        func updateView(_ textView: UITextView, isEnabled: Bool) {
            parent.controller?.textView = textView
            if let markdownTextView = textView as? MarkdownTextView {
                markdownTextView.onFormat = parent.onFormat
                markdownTextView.onToggleTodo = parent.onToggleTodo
            }
            isUpdatingView = true
            defer { isUpdatingView = false }
            // Marked text and its selection belong to the input method until committed.
            if textView.markedTextRange == nil {
                // Canonically equal NFC/NFD strings can have different UTF-16
                // lengths. UIKit text must match the selection's actual encoding.
                if !textView.text.utf16.elementsEqual(parent.text.utf16) {
                    textView.text = parent.text
                }
                if let selectionRange = parent.nsRange(for: parent.selection, in: parent.text), textView.selectedRange != selectionRange {
                    textView.selectedRange = selectionRange
                }
            }

            // First-responder changes query SwiftUI's responder graph. Performing
            // them inside updateUIView can re-enter that graph while it is updating,
            // especially when saving after the Duo changes display or orientation.
            // Changing isEditable can also resign focus, so defer it with the rest.
            responderUpdateTask?.cancel()
            responderUpdateTask = Task { @MainActor [weak self, weak textView] in
                guard !Task.isCancelled, let self, let textView else { return }
                let hadMarkedText = textView.markedTextRange != nil
                self.isUpdatingView = true
                textView.isEditable = isEnabled
                if isEnabled, self.parent.isFocused, !textView.isFirstResponder {
                    textView.becomeFirstResponder()
                } else if (!isEnabled || !self.parent.isFocused), textView.isFirstResponder {
                    textView.resignFirstResponder()
                }
                self.isUpdatingView = false
                if hadMarkedText, textView.markedTextRange == nil {
                    // Resigning can commit an input-method candidate synchronously.
                    self.textViewDidChange(textView)
                }
            }
        }

        func textViewDidChange(_ textView: UITextView) {
            guard !isUpdatingView else { return }
            updateComposition(from: textView)
            parent.text = textView.text
            updateSelection(from: textView)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isUpdatingView else { return }
            updateComposition(from: textView)
            updateSelection(from: textView)
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard text == "\n", textView.markedTextRange == nil,
                  textView.undoManager?.isUndoing != true,
                  textView.undoManager?.isRedoing != true,
                  let edit = MemoTextEditing.newlineEdit(in: textView.text, selection: range) else { return true }
            let controller = TextViewController()
            controller.textView = textView
            return controller.apply(edit) != .applied
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            guard !isUpdatingView else { return }
            parent.isFocused = true
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            guard !isUpdatingView else { return }
            updateComposition(from: textView)
            parent.text = textView.text
            updateSelection(from: textView)
            parent.isFocused = false
        }

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard range.length > 0, textView.isEditable, textView.markedTextRange == nil,
                  let onFormat = parent.onFormat else { return nil }
            let formats: [MarkdownFormat] = [.bold, .italic, .strikethrough, .code, .link]
            let actions = formats.map { format in
                UIAction(title: format.title, image: UIImage(systemName: format.systemImage)) { _ in
                    onFormat(format)
                }
            }
            let formatMenu = UIMenu(
                title: NSLocalizedString("input.format", comment: "Format"),
                image: UIImage(systemName: "textformat"),
                children: actions
            )
            return UIMenu(children: suggestedActions + [formatMenu])
        }

        private func updateSelection(from textView: UITextView) {
            guard let range = EditorTextRange.characters(textView.selectedRange, in: textView.text) else { return }
            parent.selection = TextSelection(range: range)
        }

        private func updateComposition(from textView: UITextView) {
            let composing = textView.markedTextRange != nil
            guard composing != isComposing else { return }
            isComposing = composing
            parent.onCompositionChange?(composing)
        }
    }
}
