import SwiftUI
import TercumanCore

// Figma `Button` (6:48), `Button/Icon` (6:38), `Button/Talk` (9:103), `Toggle` (6:51 / 6:54).

/// Opacity of a control that cannot be used now (not drawn in Figma; as Android).
let disabledOpacity = 0.35

/// The one main action of a screen: `surface/inverse`, label `text/on-inverse`.
struct PrimaryButton: View {
    private let label: String
    private let enabled: Bool
    private let fullWidth: Bool
    private let action: () -> Void
    @Environment(\.palette) private var palette

    init(label: String, enabled: Bool = true, fullWidth: Bool = false, action: @escaping () -> Void) {
        self.label = label
        self.enabled = enabled
        self.fullWidth = fullWidth
        self.action = action
    }

    var body: some View {
        LabelButton(label: label, color: palette.textOnInverse, enabled: enabled, fullWidth: fullWidth, action: action) {
            RoundedRectangle(cornerRadius: buttonRadius).fill(palette.surfaceInverse)
        }
    }
}

/// Beside the primary action: a 1.5 pt `border/strong` outline, label `text/primary`.
struct SecondaryButton: View {
    private let label: String
    private let enabled: Bool
    private let fullWidth: Bool
    private let action: () -> Void
    @Environment(\.palette) private var palette

    init(label: String, enabled: Bool = true, fullWidth: Bool = false, action: @escaping () -> Void) {
        self.label = label
        self.enabled = enabled
        self.fullWidth = fullWidth
        self.action = action
    }

    var body: some View {
        LabelButton(label: label, color: palette.textPrimary, enabled: enabled, fullWidth: fullWidth, action: action) {
            RoundedRectangle(cornerRadius: buttonRadius).strokeBorder(palette.borderStrong, lineWidth: 1.5)
        }
    }
}

/// For dismissals: no fill, label `text/secondary`.
struct QuietButton: View {
    private let label: String
    private let enabled: Bool
    private let fullWidth: Bool
    private let action: () -> Void
    @Environment(\.palette) private var palette

    init(label: String, enabled: Bool = true, fullWidth: Bool = false, action: @escaping () -> Void) {
        self.label = label
        self.enabled = enabled
        self.fullWidth = fullWidth
        self.action = action
    }

    var body: some View {
        LabelButton(label: label, color: palette.textSecondary, enabled: enabled, fullWidth: fullWidth, action: action) {
            Color.clear
        }
    }
}

private var buttonRadius: CGFloat { Tokens.corner(.r16) }

/// A text button 52 pt high or more, 24 pt from its label to its sides, Label/L, over `background`. Dimmed and inert
/// when not `enabled`; as wide as its parent with `fullWidth`.
private struct LabelButton<Background: View>: View {
    let label: String
    let color: Color
    let enabled: Bool
    let fullWidth: Bool
    let action: () -> Void
    let background: () -> Background

    var body: some View {
        Button(action: { action() }, label: {
            Text(label)
                .typeStyle(Typo.labelL)
                .foregroundStyle(color)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Tokens.space[6])
                .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 52)
                .background(background())
                .contentShape(Rectangle())
        })
        .buttonStyle(StillButtonStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : disabledOpacity)
    }
}

/// A 40 pt round control holding one 22 pt design icon in `text/primary`, inside a 44 pt touch target. Tonal adds
/// the `surface/raised` fill and a `border/subtle` outline. `label` is what a screen reader says. Disabled dims the
/// icon and takes no taps.
struct IconButton: View {
    private let icon: String
    private let tonal: Bool
    private let label: String
    private let enabled: Bool
    private let action: () -> Void
    @Environment(\.palette) private var palette

    init(icon: String, tonal: Bool, label: String, enabled: Bool = true, action: @escaping () -> Void) {
        self.icon = icon
        self.tonal = tonal
        self.label = label
        self.enabled = enabled
        self.action = action
    }

    var body: some View {
        Button(action: { action() }, label: {
            Icon(icon, size: 22)
                .foregroundStyle(palette.textPrimary)
                .opacity(enabled ? 1 : disabledOpacity)
                .frame(width: Tokens.space[8], height: Tokens.space[8])
                .background(Circle().fill(tonal ? palette.surfaceRaised : .clear))
                .overlay(Circle().strokeBorder(tonal ? palette.borderSubtle : .clear, lineWidth: 1))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        })
        .buttonStyle(StillButtonStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// A touch on the talk button, as the hold logic sees it.
enum TouchEvent {
    case down, moved, up, cancelled
}

/// Begin-once, end-once logic of a hold: the hold begins when the finger goes down and ends exactly once, when it
/// is lifted or the touch is cancelled. Moving, even off the button, does not end it.
struct HoldTracker {
    private(set) var isHeld = false

    /// The change `event` makes: true when the hold begins, false when it ends, nil when nothing changes.
    mutating func handle(_ event: TouchEvent) -> Bool? {
        switch event {
        case .down:
            if isHeld { return nil }
            isHeld = true
            return true
        case .moved:
            return nil
        case .up, .cancelled:
            guard isHeld else { return nil }
            isHeld = false
            return false
        }
    }
}

/// Push-to-talk for `role`: an 84 pt disc with the microphone, outlined in the role's colour at rest; filled,
/// inside a 112 pt halo of the role's soft colour, while `held`. `onHold` gets true when a finger goes down and
/// false once, when that finger lifts (wherever it has moved), when the touch is cancelled, or when the button
/// leaves the screen mid-press. For a screen reader it is a toggle (held is on) whose action toggles the hold; a hold
/// begun by the screen reader also ends once when the button leaves the screen.
struct TalkButton: View {
    private let role: Who
    private let held: Bool
    private let label: String
    private let onHold: (Bool) -> Void
    @Environment(\.palette) private var palette
    @GestureState private var pressing = false
    @State private var tracker = HoldTracker()

    init(role: Who, held: Bool, label: String, onHold: @escaping (Bool) -> Void) {
        self.role = role
        self.held = held
        self.label = label
        self.onHold = onHold
    }

    var body: some View {
        let solid = role == .me ? palette.meSolid : palette.guestSolid
        let soft = role == .me ? palette.meSoft : palette.guestSoft
        let ink = role == .me ? palette.meText : palette.guestText
        ZStack {
            if held {
                Circle().fill(soft)
            }
            Icon("mic", size: 30)
                .foregroundStyle(held ? palette.textOnAccent : ink)
                .frame(width: 84, height: 84)
                .background(Circle().fill(held ? solid : palette.surfaceRaised))
                .overlay(Circle().strokeBorder(held ? .clear : solid, lineWidth: 1.5))
        }
        .frame(width: 112, height: 112)
        .contentShape(Rectangle())
        // A zero-distance drag tracks the finger wherever it goes; the gesture state falls back to false when the
        // finger lifts and when the system cancels the touch, so both end the hold.
        .gesture(DragGesture(minimumDistance: 0).updating($pressing) { _, state, _ in state = true })
        .onChange(of: pressing) { _, now in
            send(now ? .down : .up)
        }
        .onDisappear { send(.cancelled) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(held ? [.isButton, .isToggle, .isSelected] : [.isButton, .isToggle])
        .accessibilityAction { toggleForScreenReader() }
    }

    /// The screen reader's action goes through the same tracker as a finger, so that the button leaving the screen
    /// while a screen reader holds it sends its one release (`onDisappear`), as for a finger.
    private func toggleForScreenReader() {
        if held {
            if tracker.isHeld { send(.up) } else { onHold(false) }
        } else {
            // A hold of this button that the screen did not take (another button was down) or already ended.
            tracker = HoldTracker()
            send(.down)
        }
    }

    private func send(_ event: TouchEvent) {
        if let change = tracker.handle(event) {
            onHold(change)
        }
    }
}

/// The 52×32 switch of a setting row. On: `surface/inverse` track, knob at the trailing edge. Off: `border/subtle`
/// track, `surface/raised` knob at the leading edge. Drawn only; the row is the control.
struct ThemeSwitch: View {
    private let isOn: Bool
    @Environment(\.palette) private var palette

    init(isOn: Bool) {
        self.isOn = isOn
    }

    var body: some View {
        HStack(spacing: 0) {
            if isOn { Spacer(minLength: 0) }
            Circle()
                .fill(isOn ? palette.textOnInverse : palette.surfaceRaised)
                .frame(width: 26, height: 26)
            if !isOn { Spacer(minLength: 0) }
        }
        .padding(3)
        .frame(width: 52, height: Tokens.space[7])
        .background(Capsule().fill(isOn ? palette.surfaceInverse : palette.borderSubtle))
        .accessibilityHidden(true)
    }
}
