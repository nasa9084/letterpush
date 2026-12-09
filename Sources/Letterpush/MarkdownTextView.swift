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

/// A UITextView that keeps its own size when the keyboard appears and makes room with a bottom content inset.
///
/// When SwiftUI shrank the editor for the keyboard and the keyboard then closed because the user tapped
/// another app in Split View, the editor sometimes did not grow back, leaving the lower part blank.
/// The editor ignores the keyboard safe area (see EditorView) and this view handles the keyboard instead.
final class KeyboardInsetTextView: UITextView {
    /// The frame of this app's keyboard, in screen coordinates; nil while it is hidden
    private var keyboardFrame: CGRect?
    /// Extra room above the keyboard, so the cursor line does not touch the accessory bar
    private let keyboardMargin: CGFloat = 24
    /// How much of this view the keyboard (with its accessory bar) covers
    private var keyboardOverlap: CGFloat = 0
    /// Hides the text under the keyboard. The accessory bar's buttons float without a background,
    /// so text scrolled behind them would otherwise show between and under the buttons.
    private let visibleAreaMask: UIView = {
        let view = UIView()
        view.backgroundColor = .black
        return view
    }()

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self)
        guard window != nil else { return }
        center.addObserver(self, selector: #selector(keyboardWillChangeFrame(_:)),
                           name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        center.addObserver(self, selector: #selector(keyboardWillHide(_:)),
                           name: UIResponder.keyboardWillHideNotification, object: nil)
        center.addObserver(self, selector: #selector(sceneDidActivate),
                           name: UIScene.didActivateNotification, object: window?.windowScene)
    }

    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        let info = notification.userInfo
        // Another app's keyboard (Split View) does not need room in this editor
        let isLocal = info?[UIResponder.keyboardIsLocalUserInfoKey] as? Bool ?? true
        keyboardFrame = isLocal ? info?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect : nil
        updateKeyboardInset()
        if keyboardFrame != nil, isFirstResponder { scrollRangeToVisible(selectedRange) }
    }

    @objc private func keyboardWillHide(_ notification: Notification) {
        keyboardFrame = nil
        updateKeyboardInset()
    }

    /// The keyboard may have closed while another app had focus; drop a stale inset.
    @objc private func sceneDidActivate() {
        if !isFirstResponder { keyboardFrame = nil }
        updateKeyboardInset()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateKeyboardInset()
        updateMask()
    }

    /// The mask is in content coordinates (bounds), so it follows the scroll position; layoutSubviews
    /// runs on every scroll.
    private func updateMask() {
        guard keyboardOverlap > 0 else {
            if mask != nil { mask = nil }
            return
        }
        visibleAreaMask.frame = CGRect(x: bounds.minX, y: bounds.minY,
                                       width: bounds.width, height: max(0, bounds.height - keyboardOverlap))
        if mask !== visibleAreaMask { mask = visibleAreaMask }
    }

    private func updateKeyboardInset() {
        var covered: CGFloat = 0
        if let keyboardFrame, let window, let superview {
            let inSuperview = superview.convert(keyboardFrame, from: window.screen.coordinateSpace)
            let intersection = frame.intersection(inSuperview)
            if !intersection.isNull, intersection.height > 0 { covered = intersection.height }
        }
        if keyboardOverlap != covered {
            keyboardOverlap = covered
            updateMask()
        }
        let overlap = covered > 0 ? covered + keyboardMargin : 0
        guard contentInset.bottom != overlap else { return }
        contentInset.bottom = overlap
        verticalScrollIndicatorInsets.bottom = overlap
    }
}

/// The body editor: a UITextView, so Japanese input (marked text) and the keyboard accessory bar work natively.
struct MarkdownTextView: UIViewRepresentable {
    @Binding var text: String
    let controller: EditorController

    func makeUIView(context: Context) -> UITextView {
        let textView = KeyboardInsetTextView()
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
