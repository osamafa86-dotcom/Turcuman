import SwiftUI
import TercumanCore

// Measured in Figma iOS 01 Welcome (14:870) from the line between the two parts, as the Android screen; values off the
// token scale.
/// The Latin wordmark's lower edge above the line (its top as the guest reads it).
private let latinAboveLine: CGFloat = 134
private let latinSize = CGSize(width: 236, height: 40.165)
private let arabicBelowLine: CGFloat = 96
private let arabicSize = CGSize(width: 208, height: 64.1)
private let pitchBelowWordmark: CGFloat = 44
private let languagesBelowPitch: CGFloat = 100
/// The seam band is 112 pt, centred on the line.
private let seamHalf: CGFloat = 56

/// The first screen (spec §5, Figma iOS 01, ruling A59), the same whatever the system setting: above, the guest's part
/// in Porcelain with the Latin wordmark turned 180°; below, the owner's part in Ink, right to left, with the Arabic
/// wordmark, `welcome.title`, `welcome.body`, `welcome.languages` and the `welcome.start` button. The seam, idle, lies
/// on the line between them as the brand symbol: a picture here, not a control. The surfaces reach the screen's edges;
/// the content keeps to the safe area.
///
/// Start is always on the screen and can be pressed: when the owner's text does not fit (a short screen, a large text
/// size) it scrolls above the button, and the guest's part keeps room for its wordmark, which is never drawn outside
/// it. Drawn from values only; every text comes from `strings`. The status bar's dark content (Porcelain is on top) is
/// asked for by `AppNavigation`, which knows what is on the screen.
struct WelcomeScreen: View {
    private let strings: Strings
    private let onStart: () -> Void

    init(strings: Strings, onStart: @escaping () -> Void) {
        self.strings = strings
        self.onStart = onStart
    }

    var body: some View {
        VStack(spacing: 0) {
            ThemeScope(.porcelain) { GuestPart() }
                // Never smaller than the wordmark over the seam's upper half.
                .frame(minHeight: latinSize.height + seamHalf)
            ThemeScope(.ink) { OwnerPart(strings: strings, onStart: onStart) }
                // Offered the room first, less the guest part's minimum; it takes what its content needs.
                .layoutPriority(1)
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}

/// The guest's part: Porcelain under the status bar too, the Latin wordmark turned 180°, 134 pt above the line or as
/// high as the part allows, clipped to the part.
private struct GuestPart: View {
    @Environment(\.palette) private var palette

    var body: some View {
        GeometryReader { geometry in
            let above = min(latinAboveLine, max(0, geometry.size.height - latinSize.height))
            BrandMark(name: "wordmark-latin")
                .frame(width: latinSize.width, height: latinSize.height)
                .rotationEffect(.degrees(180))
                .position(x: geometry.size.width / 2, y: geometry.size.height - above - latinSize.height / 2)
        }
        .clipped()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { palette.surfaceBase.ignoresSafeArea(.container, edges: .top) }
        .accessibilityHidden(true)
    }
}

/// The owner's part: the Arabic wordmark and the pitch (scrolling when it does not fit), then Start; Ink under the
/// home indicator too, and the seam on its upper edge.
private struct OwnerPart: View {
    let strings: Strings
    let onStart: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .vertical) {
                pitch
                ScrollView { pitch }
                    .scrollIndicators(.hidden)
                    // A little room between the scrolled text and Start.
                    .padding(.bottom, Tokens.space[2])
            }
            PrimaryButton(label: strings.get("welcome.start", .ar), fullWidth: true, action: onStart)
                .accessibilityIdentifier("welcome.start")
                .padding(.horizontal, Tokens.space[6])
                .padding(.bottom, Tokens.space[4])
        }
        .frame(maxWidth: .infinity)
        .background { palette.surfaceBase.ignoresSafeArea(.container, edges: .bottom) }
        .overlay(alignment: .top) {
            // A picture here: no taps, nothing for a screen reader.
            Seam(state: .idle, label: "", onTap: nil)
                .offset(y: -seamHalf)
                .allowsHitTesting(false)
        }
    }

    private var pitch: some View {
        VStack(spacing: 0) {
            BrandMark(name: "wordmark-ar")
                .frame(width: arabicSize.width, height: arabicSize.height)
                .accessibilityHidden(true)
                .padding(.top, arabicBelowLine)
            VStack(spacing: Tokens.space[3]) {
                Text(strings.get("welcome.title", .ar))
                    .typeStyle(Typo.titleL)
                    .foregroundStyle(palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(strings.get("welcome.body", .ar))
                    .typeStyle(Typo.bodyM)
                    .foregroundStyle(palette.textSecondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Tokens.space[7])
            .padding(.top, pitchBelowWordmark)
            Text(strings.get("welcome.languages", .ar))
                .typeStyle(Typo.labelM)
                .foregroundStyle(palette.textTertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Tokens.space[6])
                .padding(.top, languagesBelowPitch)
                .padding(.bottom, Tokens.space[5])
        }
    }
}

/// A wordmark of `design/brand/` (`wordmark-ar`, `wordmark-latin`) in the colours of the surrounding palette: the asset
/// catalogue holds each as three template layers of the same canvas (`<name>-letters`, `<name>-me`, `<name>-guest`),
/// drawn in `text/primary`, `me/solid` and `guest/solid`. Decorative.
struct BrandMark: View {
    let name: String
    @Environment(\.palette) private var palette

    var body: some View {
        ZStack {
            layer("letters", palette.textPrimary)
            layer("me", palette.meSolid)
            layer("guest", palette.guestSolid)
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private func layer(_ part: String, _ color: Color) -> some View {
        Image("\(name)-\(part)")
            .renderingMode(.template)
            .resizable()
            .foregroundStyle(color)
    }
}
