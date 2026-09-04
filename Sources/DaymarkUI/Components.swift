import SwiftUI
import Foundation
import AppKit

extension Notification.Name {
    /// Shared by the AppKit-backed capture fields and the full-task editor so only the real
    /// first responder keeps an active accent outline.
    static let daymarkTextEditorDidBeginEditing = Notification.Name(
        "DaymarkTextEditorDidBeginEditing"
    )
}

/// A circular icon button that lifts on hover — used for header navigation and the overflow.
struct IconHoverButton: View {
    let systemName: String
    var size: CGFloat = 13
    var diameter: CGFloat = 26
    var accessibilityLabel: String = ""
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(hovering ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(width: diameter, height: diameter)
                .background(Circle().fill(hovering ? Theme.hoverFill : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering = $0 }
        .accessibilityLabel(accessibilityLabel.isEmpty ? systemName : accessibilityLabel)
    }
}

/// Shared text input used by every top-level capture/search surface. It owns focus so every
/// screen gets identical system-accent icon, fill, and outline behavior.
public struct TodoTextInput: View {
    @Binding private var text: String

    private let placeholder: String
    private let systemName: String
    private let autoFocus: Bool
    private let showsClearButton: Bool
    private let trailingSystemName: String?
    private let trailingActionActive: Bool
    private let trailingAccessibilityLabel: String
    private let onTrailingAction: (() -> Void)?
    private let focusRequest: UUID?
    private let onSubmit: () -> Void

    @State private var focused = false
    @State private var localFocusRequest = UUID()

    public init(
        text: Binding<String>,
        placeholder: String,
        systemName: String,
        autoFocus: Bool = true,
        showsClearButton: Bool = false,
        trailingSystemName: String? = nil,
        trailingActionActive: Bool = false,
        trailingAccessibilityLabel: String = "",
        onTrailingAction: (() -> Void)? = nil,
        focusRequest: UUID? = nil,
        onSubmit: @escaping () -> Void = {}
    ) {
        _text = text
        self.placeholder = placeholder
        self.systemName = systemName
        self.autoFocus = autoFocus
        self.showsClearButton = showsClearButton
        self.trailingSystemName = trailingSystemName
        self.trailingActionActive = trailingActionActive
        self.trailingAccessibilityLabel = trailingAccessibilityLabel
        self.onTrailingAction = onTrailingAction
        self.focusRequest = focusRequest
        self.onSubmit = onSubmit
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(focused ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))

            CaretTextField(
                text: $text,
                placeholder: placeholder,
                autoFocus: autoFocus,
                focusRequest: TextInputFocusRequest(
                    external: focusRequest,
                    local: localFocusRequest
                ),
                isFocused: $focused,
                onSubmit: onSubmit
            )
            .frame(maxWidth: .infinity)

            if showsClearButton && !text.isEmpty {
                Button {
                    text = ""
                    localFocusRequest = UUID()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(focused ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("Clear")
                .accessibilityLabel("Clear")
            }

            if let trailingSystemName, let onTrailingAction {
                Button(action: onTrailingAction) {
                    Image(systemName: trailingSystemName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(
                            focused || trailingActionActive
                                ? AnyShapeStyle(Theme.accent)
                                : AnyShapeStyle(.secondary)
                        )
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(trailingAccessibilityLabel)
                .accessibilityLabel(trailingAccessibilityLabel)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(focused ? Theme.fieldFillActive : Theme.fieldFill)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(Theme.accent.opacity(focused ? 0.55 : 0), lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 9))
        .animation(Theme.ease, value: focused)
    }
}

private struct TextInputFocusRequest: Equatable {
    let external: UUID?
    let local: UUID
}

/// Top-level capture/search wrapper around the same permanent editor used by task rows.
private struct CaretTextField: View {
    @Binding var text: String
    let placeholder: String
    let autoFocus: Bool
    let focusRequest: TextInputFocusRequest
    @Binding var isFocused: Bool
    let onSubmit: () -> Void

    var body: some View {
        StableSingleLineTextEditor(
            text: $text,
            placeholder: placeholder,
            autoFocus: autoFocus,
            focusRequest: focusRequest,
            isFocused: $isFocused,
            textColor: .labelColor,
            strikethrough: false,
            accessibilityLabel: placeholder,
            onSubmit: onSubmit
        )
        .frame(height: 16)
    }
}

/// Inline task editor backed by a permanent NSTextView. It never switches to AppKit's shared
/// field editor, so overflowing titles keep exactly the same origin when editing begins.
struct TodoInlineTextField: View {
    @Binding var text: String
    let isCompleted: Bool
    @Binding var isFocused: Bool
    let onSubmit: () -> Void
    let onEditingEnded: () -> Void

    var body: some View {
        StableSingleLineTextEditor(
            text: $text,
            placeholder: "",
            autoFocus: false,
            focusRequest: nil,
            isFocused: $isFocused,
            textColor: isCompleted ? .secondaryLabelColor : .labelColor,
            strikethrough: isCompleted,
            accessibilityLabel: "Task title",
            onSubmit: onSubmit,
            onEditingEnded: onEditingEnded
        )
        .frame(height: 16)
    }
}

/// A single permanent text surface for idle display, mouse editing, and programmatic focus.
/// Unlike NSTextField, it never swaps to the window's shared field editor, eliminating the
/// visible origin change on long strings.
private struct StableSingleLineTextEditor: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let autoFocus: Bool
    let focusRequest: TextInputFocusRequest?
    @Binding var isFocused: Bool
    let textColor: NSColor
    let strikethrough: Bool
    let accessibilityLabel: String
    let onSubmit: () -> Void
    var onEditingEnded: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> SingleLineEditorScrollView {
        let view = SingleLineEditorScrollView()
        view.editor.delegate = context.coordinator
        view.editor.setAccessibilityLabel(accessibilityLabel)
        context.coordinator.attach(to: view)
        context.coordinator.lastFocusRequest = focusRequest
        update(view)
        if autoFocus {
            view.requestFocusAtTextEnd()
        }
        return view
    }

    func updateNSView(_ view: SingleLineEditorScrollView, context: Context) {
        context.coordinator.parent = self
        view.editor.setAccessibilityLabel(accessibilityLabel)
        update(view)

        if context.coordinator.lastFocusRequest != focusRequest {
            context.coordinator.lastFocusRequest = focusRequest
            view.requestFocusAtTextEnd()
        }
    }

    static func dismantleNSView(_ view: SingleLineEditorScrollView, coordinator: Coordinator) {
        view.editor.delegate = nil
        coordinator.detach()
    }

    private func update(_ view: SingleLineEditorScrollView) {
        var replacedText = false
        if view.editor.string != text {
            let selection = view.editor.selectedRange()
            view.editor.string = text
            replacedText = true
            view.editor.setSelectedRange(
                NSRange(location: min(selection.location, text.utf16.count), length: 0)
            )
        }
        view.placeholder = placeholder
        view.applyAppearance(
            textColor: textColor,
            strikethrough: strikethrough,
            restyleTextStorage: replacedText
        )
        view.updateDocumentGeometry()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: StableSingleLineTextEditor
        var lastFocusRequest: TextInputFocusRequest?
        weak var control: SingleLineEditorScrollView?

        init(_ parent: StableSingleLineTextEditor) {
            self.parent = parent
        }

        func attach(to control: SingleLineEditorScrollView) {
            self.control = control
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(daymarkTextEditorDidBegin(_:)),
                name: .daymarkTextEditorDidBeginEditing,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidResignKey(_:)),
                name: NSWindow.didResignKeyNotification,
                object: nil
            )
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
            control = nil
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @MainActor @objc private func daymarkTextEditorDidBegin(_ notification: Notification) {
            guard let editor = control?.editor else { return }
            let ownsFocus = (notification.object as? NSTextView) === editor
            if parent.isFocused, !ownsFocus {
                parent.text = editor.string
                parent.onEditingEnded()
            }
            parent.isFocused = ownsFocus
        }

        @MainActor @objc private func windowDidResignKey(_ notification: Notification) {
            guard let window = notification.object as? NSWindow,
                  window === control?.window else { return }
            parent.isFocused = false
        }

        func textDidBeginEditing(_ notification: Notification) {
            guard notification.object is NSTextView else { return }
            parent.isFocused = true
        }

        func textDidEndEditing(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            parent.text = editor.string
            parent.isFocused = false
            parent.onEditingEnded()
        }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            parent.text = editor.string
            control?.updateDocumentGeometry()
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.insertNewline(_:)) else {
                return false
            }
            parent.onSubmit()
            return true
        }
    }
}

private final class SingleLineEditorScrollView: NSScrollView {
    let editor = PlaceholderTextView(frame: .zero)

    var placeholder: String {
        get { editor.placeholder }
        set { editor.placeholder = newValue }
    }

    private var focusAtTextEndPending = false
    private var focusAttemptsRemaining = 0
    private var appliedTextColor: NSColor?
    private var appliedStrikethrough: Bool?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        borderType = .noBorder
        hasHorizontalScroller = false
        hasVerticalScroller = false
        horizontalScrollElasticity = .none
        verticalScrollElasticity = .none
        contentView.drawsBackground = false

        editor.drawsBackground = false
        editor.isEditable = true
        editor.isSelectable = true
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.isHorizontallyResizable = true
        editor.isVerticallyResizable = false
        editor.autoresizingMask = [.height]
        editor.minSize = NSSize(width: 0, height: 16)
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: 16)
        editor.textContainerInset = .zero
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.containerSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: 16
        )
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.heightTracksTextView = true
        editor.textContainer?.maximumNumberOfLines = 1
        editor.textContainer?.lineBreakMode = .byClipping
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.setAccessibilityRole(.textField)
        editor.setAccessibilityElement(true)
        setAccessibilityElement(false)
        documentView = editor
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 16)
    }

    override func layout() {
        super.layout()
        updateDocumentGeometry()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, focusAtTextEndPending else { return }
        schedulePendingFocus()
    }

    func requestFocusAtTextEnd() {
        focusAtTextEndPending = true
        focusAttemptsRemaining = 3
        schedulePendingFocus()
    }

    func applyAppearance(
        textColor: NSColor,
        strikethrough: Bool,
        restyleTextStorage: Bool = false
    ) {
        let font = NSFont.systemFont(ofSize: 13)
        editor.insertionPointColor = .controlAccentColor

        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
        ]
        if strikethrough {
            attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            attributes[.strikethroughColor] = textColor
        }
        editor.typingAttributes = attributes

        let styleChanged = appliedTextColor?.isEqual(textColor) != true
            || appliedStrikethrough != strikethrough
        guard styleChanged || restyleTextStorage else {
            editor.needsDisplay = true
            return
        }

        appliedTextColor = textColor
        appliedStrikethrough = strikethrough
        editor.font = font
        editor.textColor = textColor

        let range = NSRange(location: 0, length: editor.string.utf16.count)
        guard range.length > 0 else {
            editor.needsDisplay = true
            return
        }
        editor.textStorage?.beginEditing()
        editor.textStorage?.setAttributes(attributes, range: range)
        editor.textStorage?.endEditing()
        editor.needsDisplay = true
    }

    func updateDocumentGeometry() {
        guard let layoutManager = editor.layoutManager,
              let textContainer = editor.textContainer else { return }
        layoutManager.ensureLayout(for: textContainer)
        let usedWidth = layoutManager.usedRect(for: textContainer).maxX
        let targetSize = NSSize(
            width: max(contentSize.width, ceil(usedWidth) + 1),
            height: max(contentSize.height, 16)
        )
        guard editor.frame.size != targetSize else { return }
        editor.frame = NSRect(origin: .zero, size: targetSize)
    }

    private func schedulePendingFocus() {
        DispatchQueue.main.async { [weak self] in
            self?.applyPendingFocus()
        }
    }

    private func applyPendingFocus() {
        guard focusAtTextEndPending, let window else { return }
        guard window.makeFirstResponder(editor) else {
            focusAttemptsRemaining -= 1
            guard focusAttemptsRemaining > 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                self?.applyPendingFocus()
            }
            return
        }

        focusAtTextEndPending = false
        let location = editor.string.utf16.count
        editor.setSelectedRange(NSRange(location: location, length: 0))
        editor.scrollRangeToVisible(NSRange(location: location, length: 0))
    }
}

private final class PlaceholderTextView: NSTextView {
    var placeholder = "" {
        didSet {
            if placeholder != oldValue { needsDisplay = true }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if string.isEmpty, !placeholder.isEmpty {
            (placeholder as NSString).draw(
                at: textContainerOrigin,
                withAttributes: [
                    .font: font ?? NSFont.systemFont(ofSize: 13),
                    .foregroundColor: NSColor.placeholderTextColor,
                ]
            )
        }
        super.draw(dirtyRect)
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        NotificationCenter.default.post(
            name: .daymarkTextEditorDidBeginEditing,
            object: self
        )
        return true
    }
}

/// Animated completion toggle: an open ring that springs into a filled accent disc with a
/// checkmark when completed.
struct Checkbox: View {
    let isOn: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            ZStack {
                Circle()
                    .strokeBorder(
                        isOn ? Theme.accent : Color.secondary.opacity(0.55),
                        lineWidth: 1.6
                    )
                    .frame(width: 18, height: 18)

                Circle()
                    .fill(Theme.accent)
                    .frame(width: 18, height: 18)
                    .opacity(isOn ? 1 : 0)
                    .scaleEffect(isOn ? 1 : 0.4)

                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .opacity(isOn ? 1 : 0)
                    .scaleEffect(isOn ? 1 : 0.2)
            }
            .animation(Theme.pop, value: isOn)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "Mark as not done" : "Mark as done")
    }
}

/// A slim day-completion bar that animates as tasks are completed.
struct DayProgressBar: View {
    let fraction: Double // 0...1

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.trackFill)
                Rectangle()
                    .fill(Theme.progressGradient)
                    .frame(width: max(0, geo.size.width * fraction))
                    .animation(.spring(response: 0.45, dampingFraction: 0.85), value: fraction)
            }
        }
        .frame(height: 3)
    }
}

/// Subtle accent capsule used for the roll-over action.
struct CapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(Theme.accent.opacity(configuration.isPressed ? 0.30 : 0.16))
            )
            .foregroundStyle(Theme.accent)
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Theme.ease, value: configuration.isPressed)
    }
}

/// Non-modal storage warning. The menu reveals the last error without interrupting work.
struct PersistenceWarning: View {
    let message: String?

    var body: some View {
        if let message {
            Menu {
                Text(message)
            } label: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
                    .frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Daymark could not save changes.")
            .accessibilityLabel("Storage warning")
            .accessibilityHint(message)
        }
    }
}
