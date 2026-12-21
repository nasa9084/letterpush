import SwiftUI
import UIKit

/// Gives the editor's buttons access to the text view (cursor position, selection).
@MainActor
final class EditorController {
    weak var textView: UITextView?
    /// Called with the new text after a programmatic edit
    var onChange: ((String) -> Void)?
    /// Adds a new photo from the library
    var onInsertImage: (() -> Void)?
    /// Picks one of the images already in the post's images directory
    var onInsertExistingImage: (() -> Void)?
    /// Shortcodes the site can use, for the shortcode menu (empty for sites that are not Hugo)
    var shortcodes: [Shortcode] = []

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

    /// The heading level of the cursor's line (0 for none).
    var currentHeadingLevel: Int {
        guard let textView else { return 0 }
        return HeadingEdit.currentLevel(in: textView.text ?? "", at: textView.selectedRange.location)
    }

    /// Makes the cursor's line a heading of `level`; 0 makes it plain text again.
    func setHeading(_ level: Int) {
        guard let textView else { return }
        let change = HeadingEdit.change(in: textView.text ?? "", selection: textView.selectedRange, toLevel: level)
        guard let start = textView.position(from: textView.beginningOfDocument, offset: change.range.location),
              let end = textView.position(from: start, offset: change.range.length),
              let range = textView.textRange(from: start, to: end) else { return }
        if change.range.length > 0 || !change.replacement.isEmpty {
            textView.replace(range, withText: change.replacement)
        }
        textView.selectedRange = change.selection
        changed()
    }

    /// One tap on the heading button: none → ## → ### → #### → none.
    func cycleHeading() {
        setHeading(HeadingEdit.nextLevel(after: currentHeadingLevel))
    }

    /// Inserts a shortcode at the cursor, around the selection or with it as the first value.
    func insert(_ shortcode: Shortcode) {
        guard let textView, let range = textView.selectedTextRange else { return }
        let snippet = shortcode.snippet(selection: textView.text(in: range) ?? "")
        let location = textView.offset(from: textView.beginningOfDocument, to: range.start)
        textView.replace(range, withText: snippet.text)
        textView.selectedRange = NSRange(location: location + snippet.cursor, length: 0)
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
        // Only this class's own observations: removeObserver(self) without a name would also drop the ones
        // UITextView registers on itself, and the text view then stops updating its content size
        for name in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillHideNotification,
                     UIScene.didActivateNotification] {
            center.removeObserver(self, name: name, object: nil)
        }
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
    /// The keyboard has its own Markdown keys (Kanaria), so the bar leaves out the buttons those keys repeat
    @AppStorage(EditorSettings.syntaxKeyboardKey) private var usesSyntaxKeyboard = false

    func makeUIView(context: Context) -> UITextView {
        let textView = KeyboardInsetTextView()
        // Let SwiftUI shrink it to the space it has, whatever height the text asks for (see sizeThatFits)
        textView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        textView.setContentHuggingPriority(.defaultLow, for: .vertical)
        textView.font = UIFont.preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.autocapitalizationType = .none
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        // Tells keyboards that understand it (Kanaria) to show Markdown + Hugo syntax keys
        textView.textContentType = .markdownHugo
        textView.alwaysBounceVertical = true
        textView.keyboardDismissMode = .interactive
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        textView.delegate = context.coordinator
        textView.text = text
        textView.inputAccessoryView = makeAccessoryBar(textView: textView, compact: usesSyntaxKeyboard)
        context.coordinator.compactBar = usesSyntaxKeyboard
        textView.accessibilityIdentifier = "editor-body"
        controller.textView = textView
        controller.onChange = { context.coordinator.parent.text = $0 }
        return textView
    }

    /// Always exactly the space offered. Left to UIKit's own sizing, the text view can ask for the height
    /// of its whole text and SwiftUI then makes it taller than the screen, so it cannot scroll to the end
    /// (or, when the whole text is laid out up front, cannot scroll at all).
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height,
              width.isFinite, height.isFinite else { return nil }
        return CGSize(width: width, height: height)
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.compactBar != usesSyntaxKeyboard {
            context.coordinator.compactBar = usesSyntaxKeyboard
            textView.inputAccessoryView = makeAccessoryBar(textView: textView, compact: usesSyntaxKeyboard)
            textView.reloadInputViews()
        }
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
        /// Whether the accessory bar was built without the buttons the syntax keyboard repeats
        var compactBar = false

        init(parent: MarkdownTextView) { self.parent = parent }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
        }
    }

    /// `compact` leaves out heading, bold, link, code and list, which a syntax keyboard has as keys;
    /// image and the site's shortcode menu stay, since a keyboard cannot do those.
    private func makeAccessoryBar(textView: UITextView, compact: Bool) -> UIView {
        let controller = controller
        func button(_ symbol: String, _ label: String, _ action: (@MainActor () -> Void)?,
                    menu: UIMenu? = nil) -> UIButton {
            // The glass circles the system's own toolbars use since iOS 26
            var configuration: UIButton.Configuration
            if #available(iOS 26.0, *) { configuration = .glass() } else { configuration = .plain() }
            configuration.image = UIImage(systemName: symbol)
            configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .body)
            let button = UIButton(configuration: configuration)
            if let action { button.addAction(UIAction { _ in action() }, for: .primaryActionTriggered) }
            button.menu = menu
            // A menu-only button opens its menu on tap; one with an action opens it on a long press
            button.showsMenuAsPrimaryAction = action == nil && menu != nil
            button.accessibilityLabel = label
            return button
        }
        // Tap: none → ## → ### → #### → none. Long press: pick any level
        let heading = button("number", String(localized: "見出し"), { controller.cycleHeading() }, menu: UIMenu(title: String(localized: "見出し"), children: [
            UIDeferredMenuElement.uncached { completion in
                MainActor.assumeIsolated {
                    let current = controller.currentHeadingLevel
                    var actions = (1...6).map { level in
                        UIAction(title: String(localized: "見出し\(level)（\(String(repeating: "#", count: level))）", comment: "見出しのレベルを選ぶメニュー。括弧の中は Markdown の記法"),
                                 state: level == current ? .on : .off) { _ in controller.setHeading(level) }
                    }
                    actions.append(UIAction(title: String(localized: "見出しをやめる"), image: UIImage(systemName: "xmark"),
                                            attributes: current == 0 ? .disabled : []) { _ in controller.setHeading(0) })
                    completion(actions)
                }
            },
        ]))
        // Opens a menu of the site's shortcodes on tap; built when opened, since the list loads after the editor
        let shortcodes = button("curlybraces", String(localized: "ショートコード"), nil, menu: UIMenu(title: String(localized: "ショートコード"), children: [
            UIDeferredMenuElement.uncached { completion in
                MainActor.assumeIsolated {
                    completion(controller.shortcodes.map { shortcode in
                        UIAction(title: shortcode.name, subtitle: shortcode.summary) { _ in controller.insert(shortcode) }
                    })
                }
            },
        ]))
        // Opens a menu on tap: a new photo, or an image the post already has
        let image = button("photo", String(localized: "画像"), nil, menu: UIMenu(title: String(localized: "画像"), children: [
            UIAction(title: String(localized: "写真から追加"), image: UIImage(systemName: "photo.on.rectangle")) { _ in controller.onInsertImage?() },
            UIAction(title: String(localized: "この記事の画像から選ぶ"), image: UIImage(systemName: "photo.stack")) { _ in controller.onInsertExistingImage?() },
        ]))
        let buttons: [UIButton] = compact ? [image, shortcodes] : [
            heading,
            button("bold", String(localized: "太字")) { controller.wrap("**", "**") },
            button("link", String(localized: "リンク")) { controller.link() },
            image,
            button("chevron.left.forwardslash.chevron.right", String(localized: "コード")) { controller.code() },
            button("list.bullet", String(localized: "リスト")) { controller.toggleLinePrefix("- ") },
            shortcodes,
        ]
        return KeyboardAccessoryBar(buttons: buttons)
    }
}

/// The row of buttons above the keyboard. It spans the keyboard's whole width but has no background, so the
/// screen shows through around its buttons; a tap there must reach what is shown (see hitTest). A UIToolbar
/// took those taps itself: on the iPhone Duo outer display the editor's "…" menu button sits right above the
/// keyboard, beside the bar's buttons, and most of it could not be pressed.
final class KeyboardAccessoryBar: UIView {
    static let height: CGFloat = 44

    /// The buttons are spread over the width, the first and last at the two ends
    init(buttons: [UIButton]) {
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: Self.height))
        autoresizingMask = .flexibleWidth
        let row = UIStackView(arrangedSubviews: buttons)
        row.axis = .horizontal
        row.alignment = .center
        row.distribution = .equalSpacing
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 4),
            row.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -4),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        for button in buttons {
            button.widthAnchor.constraint(equalToConstant: Self.height).isActive = true
            button.heightAnchor.constraint(equalToConstant: Self.height).isActive = true
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Only the buttons take touches; anywhere else the touch goes on to the app's window below the keyboard's
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        return view === self || view is UIStackView ? nil : view
    }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: Self.height) }
}

extension UITextContentType {
    /// The body is Markdown for a Hugo site. Not a system value: keyboards that know it show syntax keys for it,
    /// and the system ignores it (no AutoFill).
    static let markdownHugo = UITextContentType(rawValue: "markdown+hugo")
}

/// Editor settings that belong to this device (the keyboard in use), not to the repository
enum EditorSettings {
    static let syntaxKeyboardKey = "editor.usesSyntaxKeyboard"
}
