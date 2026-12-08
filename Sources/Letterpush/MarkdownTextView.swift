import SwiftUI
import UIKit

/// Gives the editor's buttons access to the text view (cursor position, selection).
@MainActor
final class EditorController {
    weak var textView: UITextView?
    /// Called with the new text after a programmatic edit
    var onChange: ((String) -> Void)?
    var onInsertImage: (() -> Void)?

    /// Inserts text at the cursor (replacing the selection).
    func insert(_ text: String) {
        guard let textView else { return }
        textView.replace(textView.selectedTextRange ?? textView.textRange(from: textView.endOfDocument, to: textView.endOfDocument)!,
                         withText: text)
        changed()
    }

    /// Wraps the selection (or places the cursor between the markers).
    func wrap(_ prefix: String, _ suffix: String) {
        guard let textView, let range = textView.selectedTextRange else { return }
        let selected = textView.text(in: range) ?? ""
        textView.replace(range, withText: prefix + selected + suffix)
        if selected.isEmpty, let position = textView.position(from: range.start, offset: prefix.count) {
            textView.selectedTextRange = textView.textRange(from: position, to: position)
        }
        changed()
    }

    /// Inserts a link around the selection: [selection](), with the cursor inside the parentheses.
    func link() {
        guard let textView, let range = textView.selectedTextRange else { return }
        let selected = textView.text(in: range) ?? ""
        textView.replace(range, withText: "[\(selected)]()")
        if let position = textView.position(from: range.start, offset: selected.count + 3) {
            textView.selectedTextRange = textView.textRange(from: position, to: position)
        }
        changed()
    }

    /// Adds `marker` at the start of the current line (or removes it if already there).
    func toggleLinePrefix(_ marker: String) {
        guard let textView, let range = textView.selectedTextRange else { return }
        let text = textView.text ?? ""
        let cursor = textView.offset(from: textView.beginningOfDocument, to: range.start)
        let nsText = text as NSString
        let lineStart = nsText.lineRange(for: NSRange(location: min(cursor, nsText.length), length: 0)).location
        guard let start = textView.position(from: textView.beginningOfDocument, offset: lineStart) else { return }
        let lineHead = nsText.substring(from: lineStart)
        if lineHead.hasPrefix(marker), let end = textView.position(from: start, offset: (marker as NSString).length),
           let markerRange = textView.textRange(from: start, to: end) {
            textView.replace(markerRange, withText: "")
        } else if let insertion = textView.textRange(from: start, to: start) {
            textView.replace(insertion, withText: marker)
        }
        changed()
    }

    /// Inline code, or a fenced block when the selection spans lines.
    func code() {
        guard let textView, let range = textView.selectedTextRange else { return }
        let selected = textView.text(in: range) ?? ""
        if selected.contains("\n") {
            wrap("```\n", selected.hasSuffix("\n") ? "```\n" : "\n```")
        } else {
            wrap("`", "`")
        }
    }

    private func changed() {
        guard let textView else { return }
        onChange?(textView.text)
    }
}

/// A UITextView that lays out TextKit 2's viewport again when its size changes or the app becomes active.
///
/// TextKit 2 lays out only the text in the visible viewport. When the keyboard closes while another app
/// in Split View has focus, SwiftUI grows the text view back without any scroll or edit, and the part the
/// keyboard covered sometimes stays blank until the user scrolls.
final class ViewportRefreshingTextView: UITextView {
    private var laidOutSize: CGSize = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOutSize else { return }
        laidOutSize = bounds.size
        layoutViewportOnNextRunLoop()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: UIScene.didActivateNotification, object: nil)
        guard let scene = window?.windowScene else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(sceneDidActivate),
                                               name: UIScene.didActivateNotification, object: scene)
    }

    @objc private func sceneDidActivate() {
        setNeedsLayout()
        layoutViewportOnNextRunLoop()
    }

    /// Deferred so that it runs after the current layout pass (SwiftUI's resize, content inset and offset
    /// adjustments) has finished; a viewport laid out in the middle of it can end up stale.
    private func layoutViewportOnNextRunLoop() {
        DispatchQueue.main.async { [weak self] in
            self?.textLayoutManager?.textViewportLayoutController.layoutViewport()
        }
    }
}

/// The body editor: a UITextView, so Japanese input (marked text) and the keyboard accessory bar work natively.
struct MarkdownTextView: UIViewRepresentable {
    @Binding var text: String
    let controller: EditorController

    func makeUIView(context: Context) -> UITextView {
        let textView = ViewportRefreshingTextView()
        textView.font = UIFont.preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.autocapitalizationType = .none
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.alwaysBounceVertical = true
        textView.keyboardDismissMode = .interactive
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        textView.delegate = context.coordinator
        textView.text = text
        textView.inputAccessoryView = makeAccessoryBar(textView: textView)
        textView.accessibilityIdentifier = "editor-body"
        controller.textView = textView
        controller.onChange = { context.coordinator.parent.text = $0 }
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        context.coordinator.parent = self
        // Never replace the text while the user is composing (IME marked text)
        if textView.markedTextRange == nil, textView.text != text {
            let selection = textView.selectedRange
            textView.text = text
            let length = (text as NSString).length
            textView.selectedRange = NSRange(location: min(selection.location, length), length: 0)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MarkdownTextView

        init(parent: MarkdownTextView) { self.parent = parent }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
        }
    }

    private func makeAccessoryBar(textView: UITextView) -> UIToolbar {
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        let controller = controller
        func item(_ symbol: String, _ label: String, _ action: @escaping @MainActor () -> Void) -> UIBarButtonItem {
            let button = UIBarButtonItem(image: UIImage(systemName: symbol), primaryAction: UIAction { _ in action() })
            button.accessibilityLabel = label
            return button
        }
        let flexible = UIBarButtonItem.flexibleSpace()
        bar.items = [
            item("number", "見出し") { controller.toggleLinePrefix("## ") }, flexible,
            item("bold", "太字") { controller.wrap("**", "**") }, flexible,
            item("link", "リンク") { controller.link() }, flexible,
            item("photo", "画像") { controller.onInsertImage?() }, flexible,
            item("chevron.left.forwardslash.chevron.right", "コード") { controller.code() }, flexible,
            item("list.bullet", "リスト") { controller.toggleLinePrefix("- ") }, flexible,
            item("keyboard.chevron.compact.down", "キーボードを閉じる") { [weak textView] in textView?.resignFirstResponder() },
        ]
        return bar
    }
}
