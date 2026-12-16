import SwiftUI
import TercumanCore

// Figma `Seam` (6:308) and `Button/Listen` (9:128).

/// Idle; Me and Guest while that person is heard, translated or voiced; Paused; Off (push-to-talk, or not online).
enum SeamState: CaseIterable {
    case idle, me, guest, paused, off
}

/// Opacity of the marker of the person who is not speaking (Figma).
let quietMarkerOpacity = 0.35

/// Opacity of the seam's bars while paused (Figma).
private let pausedBarOpacity = 0.4

/// Bar heights of the speaking states in points, left group then right group, each left to right (Figma).
private let leftBarHeights: [CGFloat] = [5, 8, 7, 11, 20, 6, 16, 12, 24, 15, 13, 9, 22, 18, 6, 9]
private let rightBarHeights: [CGFloat] = [16, 6, 20, 11, 7, 8, 5, 9, 6, 18, 22, 9, 13, 15, 24, 12]

/// A button style that draws its label as it is: the seam and the other drawn controls show no pressed look.
struct StillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

/// The 112 pt band between the two halves, and the main control: a tap anywhere on it calls `onTap` in every state
/// (pause, resume, or a new session after the connection ended; the caller decides). Without `onTap` it is a
/// picture (Welcome): it takes no taps and is hidden from accessibility, and `label` is not used. It draws no
/// background: the caller lays it over the line between the guest half (above) and the owner half (below). The
/// colours are fixed, as in Figma: bars in Porcelain; the button's upper half (the guest's side) Ink with the
/// guest's circle, its lower half (the owner's side) Porcelain with the owner's diamond. It is drawn the same in
/// either layout direction.
struct Seam: View {
    private let state: SeamState
    private let label: String
    private let onTap: (() -> Void)?

    init(state: SeamState, label: String, onTap: (() -> Void)?) {
        self.state = state
        self.label = label
        self.onTap = onTap
    }

    var body: some View {
        if let onTap {
            Button(action: { onTap() }, label: { drawing.contentShape(Rectangle()) })
                .buttonStyle(StillButtonStyle())
                .accessibilityLabel(label)
        } else {
            drawing.accessibilityHidden(true)
        }
    }

    private var drawing: some View {
        let bars = Palette.of(.porcelain)
        return ZStack {
            SeamBars(state: state)
                .fill(barColor(bars))
                .opacity(state == .paused ? pausedBarOpacity : 1)
            switch state {
            case .idle, .me, .guest:
                SeamSplitButton(state: state)
            case .paused:
                Icon("mic", size: 30)
                    .foregroundStyle(bars.textPrimary)
                    .frame(width: 80, height: 80)
                    .background(Circle().fill(bars.surfaceRaised))
                    .overlay(Circle().strokeBorder(bars.borderSubtle, lineWidth: 1))
            case .off:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 112)
        .environment(\.layoutDirection, .leftToRight)
    }

    private func barColor(_ bars: Palette) -> Color {
        switch state {
        case .me: bars.meSolid
        case .guest: bars.guestSolid
        case .idle, .paused, .off: bars.textTertiary
        }
    }
}

/// The bars of the seam: 3 pt wide, rounded, centred vertically, 8 pt apart, starting and ending 20 pt from the
/// band's edges. Still (3 pt dots) unless someone speaks; Off fills the middle as well, a dotted line across.
private struct SeamBars: Shape {
    let state: SeamState

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let width: CGFloat = 3
        let inset = Tokens.space[5]
        let step = Tokens.space[2]
        let speaking = state == .me || state == .guest
        func bar(_ x: CGFloat, _ height: CGFloat) {
            let box = CGRect(x: rect.minX + x, y: rect.midY - height / 2, width: width, height: height)
            path.addRoundedRect(in: box, cornerSize: CGSize(width: width / 2, height: width / 2))
        }
        for (i, height) in leftBarHeights.enumerated() {
            bar(inset + step * CGFloat(i), speaking ? height : width)
        }
        let rightStart = rect.width - inset - width - step * CGFloat(rightBarHeights.count - 1)
        for (i, height) in rightBarHeights.enumerated() {
            bar(rightStart + step * CGFloat(i), speaking ? height : width)
        }
        if state == .off {
            // Where the button would be: 14 dots from 53 pt before the centre (Figma 148 of 402).
            for i in 0..<14 {
                bar(rect.width / 2 - 53 + step * CGFloat(i), width)
            }
        }
        return path
    }
}

/// The 80 pt button of Idle, Me and Guest: the guest's side above (Ink), the owner's below (Porcelain). The
/// speaker's marker grows on its soft halo; the other one fades.
private struct SeamSplitButton: View {
    let state: SeamState

    var body: some View {
        let guest = Palette.of(.ink)
        let owner = Palette.of(.porcelain)
        ZStack {
            VStack(spacing: 0) {
                guest.surfaceBase
                owner.surfaceBase
            }
            .frame(width: 80, height: 80)
            .clipShape(Circle())
            Group {
                if state == .guest {
                    Circle().fill(guest.guestSoft).frame(width: 34, height: 34)
                }
                SpeakerMarker(
                    who: .guest, color: guest.guestSolid, size: state == .guest ? 20 : 14,
                    opacity: state == .me ? quietMarkerOpacity : 1)
            }
            .offset(y: -19)
            Group {
                if state == .me {
                    Circle().fill(owner.meSoft).frame(width: 34, height: 34)
                }
                SpeakerMarker(
                    who: .me, color: owner.meSolid, size: state == .me ? 20 : 14,
                    opacity: state == .guest ? quietMarkerOpacity : 1)
            }
            .offset(y: 19)
        }
    }
}

/// The 72 pt control of handheld mode: pauses and resumes, like the seam. The two markers sit side by side as in
/// the wordmark (guest left, owner right); the speaker's grows and the other fades. Paused shows the microphone.
/// Off (not in Figma) shows both markers faded. Colours follow the surrounding palette.
struct ListenButton: View {
    private let state: SeamState
    private let label: String
    private let onTap: () -> Void
    @Environment(\.palette) private var palette

    init(state: SeamState, label: String, onTap: @escaping () -> Void) {
        self.state = state
        self.label = label
        self.onTap = onTap
    }

    var body: some View {
        Button(action: { onTap() }, label: { face })
            .buttonStyle(StillButtonStyle())
            .accessibilityLabel(label)
    }

    @ViewBuilder private var face: some View {
        if state == .paused {
            Icon("mic", size: 28)
                .foregroundStyle(palette.textPrimary)
                .frame(width: 72, height: 72)
                .background(Circle().fill(palette.surfaceRaised))
                .overlay(Circle().strokeBorder(palette.borderSubtle, lineWidth: 1))
        } else {
            ZStack {
                Circle().fill(palette.surfaceInverse)
                SpeakerMarker(who: .guest, color: palette.guestSolid, size: box(.guest), opacity: opacity(.guest))
                    .offset(x: -11)
                SpeakerMarker(who: .me, color: palette.meSolid, size: box(.me), opacity: opacity(.me))
                    .offset(x: 11)
            }
            .frame(width: 72, height: 72)
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    private func speaks(_ who: Who) -> Bool {
        (who == .me && state == .me) || (who == .guest && state == .guest)
    }

    private func box(_ who: Who) -> CGFloat { speaks(who) ? 20 : 14 }

    private func opacity(_ who: Who) -> Double {
        switch state {
        case .off: quietMarkerOpacity
        case .me, .guest: speaks(who) ? 1 : quietMarkerOpacity
        case .idle, .paused: 1
        }
    }
}
