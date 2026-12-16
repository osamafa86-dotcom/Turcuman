import SwiftUI
import TercumanCore

// Measured in Figma iOS 02 Microphone (14:942), as the Android screen; values off the token scale.
/// The art's top under the safe area (168 in the frame, under its 62 pt status bar).
private let contentBelowSafeTop: CGFloat = 106
private let artSize: CGFloat = 180
private let artDisc: CGFloat = 132
private let artDiscAt: CGFloat = 24
private let artIcon: CGFloat = 48
/// The controls row of the in-place variant, as the conversation's owner half: 40 pt high, 6 pt under the safe area.
private let controlsTop: CGFloat = 6

/// The microphone screen (spec §5, Figma iOS 02, rulings A60 and A61), drawn from values only. It follows the system
/// setting (light: Porcelain, as frame 02; dark: Ink), right to left, Arabic: the art (the microphone in a disc, the two
/// speakers' markers), `mic.title`, `mic.body`, and at the bottom the main button, labelled for `action`
/// (`mic.allow`, or `mic.openSettings` once the system no longer asks; none when `action` is nil).
///
/// Two places, one screen: after Welcome (`inPlace` false) it also has `mic.later`; in the conversation's place
/// (`inPlace` true) it has instead the owner half's history and settings buttons at the top, so the app stays usable
/// without the microphone. The text scrolls when it does not fit; the buttons stay at the bottom, reachable at every
/// text size.
struct MicPermissionScreen: View {
    private let strings: Strings
    private let inPlace: Bool
    private let action: MicAction?
    private let onMain: () -> Void
    private let onLater: () -> Void
    private let onOpenHistory: () -> Void
    private let onOpenSettings: () -> Void

    init(
        strings: Strings, inPlace: Bool, action: MicAction?, onMain: @escaping () -> Void,
        onLater: @escaping () -> Void, onOpenHistory: @escaping () -> Void, onOpenSettings: @escaping () -> Void
    ) {
        self.strings = strings
        self.inPlace = inPlace
        self.action = action
        self.onMain = onMain
        self.onLater = onLater
        self.onOpenHistory = onOpenHistory
        self.onOpenSettings = onOpenSettings
    }

    var body: some View {
        MicPermissionContent(screen: self)
            .systemThemeScope()
    }

    /// The main button's label for `action`.
    static func mainLabel(_ action: MicAction, _ strings: Strings) -> String {
        strings.get(action == .allow ? "mic.allow" : "mic.openSettings", .ar)
    }

    fileprivate struct MicPermissionContent: View {
        let screen: MicPermissionScreen
        @Environment(\.palette) private var palette

        var body: some View {
            let strings = screen.strings
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 0) {
                        MicArt()
                            .padding(.top, contentBelowSafeTop)
                        Text(strings.get("mic.title", .ar))
                            .typeStyle(Typo.titleL)
                            .foregroundStyle(palette.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.top, Tokens.space[7])
                        Text(strings.get("mic.body", .ar))
                            .typeStyle(Typo.bodyM)
                            .foregroundStyle(palette.textSecondary)
                            .padding(.top, Tokens.space[3])
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, Tokens.space[7])
                    .padding(.bottom, Tokens.space[4])
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                VStack(spacing: Tokens.space[2]) {
                    if let action = screen.action {
                        PrimaryButton(
                            label: MicPermissionScreen.mainLabel(action, strings), fullWidth: true, action: screen.onMain)
                            .accessibilityIdentifier("mic.main")
                    }
                    if !screen.inPlace {
                        QuietButton(label: strings.get("mic.later", .ar), fullWidth: true, action: screen.onLater)
                            .accessibilityIdentifier("mic.later")
                    }
                }
                .padding(.horizontal, Tokens.space[6])
                .padding(.bottom, Tokens.space[4])
            }
            .overlay(alignment: .top) {
                if screen.inPlace { controls }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { palette.surfaceBase.ignoresSafeArea() }
            .environment(\.layoutDirection, .rightToLeft)
        }

        /// As the conversation's owner half: the buttons at the trailing edge (the left), history then settings in
        /// reading order, their 44 pt targets touching.
        private var controls: some View {
            let strings = screen.strings
            return HStack(spacing: 0) {
                Spacer(minLength: 0)
                IconButton(icon: "history", tonal: false, label: strings.get("history.title", .ar), action: screen.onOpenHistory)
                    .accessibilityIdentifier("mic.history")
                IconButton(icon: "settings", tonal: false, label: strings.get("settings.title", .ar), action: screen.onOpenSettings)
                    .accessibilityIdentifier("mic.settings")
            }
            .frame(minHeight: 40)
            .padding(.leading, Tokens.space[4])
            .padding(.trailing, Tokens.space[4] - Tokens.space[0])
            .padding(.top, controlsTop)
        }
    }
}

/// The microphone in a `surface/raised` disc outlined in `border/subtle`, the owner's diamond above it at the right
/// and the guest's circle below it at the left, placed as in Figma (left-to-right coordinates). Decorative.
private struct MicArt: View {
    @Environment(\.palette) private var palette

    var body: some View {
        ZStack(alignment: .topLeading) {
            Icon("mic", size: artIcon)
                .foregroundStyle(palette.textPrimary)
                .frame(width: artDisc, height: artDisc)
                .background(Circle().fill(palette.surfaceRaised))
                .overlay(Circle().strokeBorder(palette.borderSubtle, lineWidth: 1))
                .offset(x: artDiscAt, y: artDiscAt)
            SpeakerMarker(who: .me, color: palette.meSolid, size: 20)
                .offset(x: 148, y: 18)
            SpeakerMarker(who: .guest, color: palette.guestSolid, size: 16)
                .offset(x: 10, y: 140)
        }
        .frame(width: artSize, height: artSize, alignment: .topLeading)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }
}
