import SwiftUI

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
    private let onSubmit: () -> Void

    @FocusState private var focused: Bool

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
        self.onSubmit = onSubmit
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(focused ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
                .onSubmit(onSubmit)

            if showsClearButton && !text.isEmpty {
                Button {
                    text = ""
                    focused = true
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
        .onTapGesture { focused = true }
        .animation(Theme.ease, value: focused)
        .onAppear {
            guard autoFocus else { return }
            DispatchQueue.main.async { focused = true }
        }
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
