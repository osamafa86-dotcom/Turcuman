import SwiftUI
import TercumanCore

// Figma `Exchange` (11:146).

/// One sentence in both languages, for handheld mode and saved conversations: the marker of `role` at the leading
/// edge, the reader's `text` as the headline (Display/Live when `live`, else Body/L, `text/primary`), and
/// `otherLanguage` under it in Body/M `text/secondary`; an empty `otherLanguage` (not translated yet) draws no second
/// line. Each line takes its direction from its own text (a Turkish line keeps its "?" at its end) and both line up
/// with the leading edge of the layout. Both are drawn through `drawnText`; `flags` and `otherFlags` index into
/// `text` and `otherLanguage` and are underlined in `flag/text`; with `onFlagTap` a flagged word of the headline is a
/// link that reports its `n`.
///
/// With `onReplay` a 20 pt speaker at the trailing edge, in a 44 pt touch target, replays the translation;
/// `replayLabel` is what a screen reader says, and `replayEnabled` false dims it and makes it inert (paused,
/// offline, text too long); `replayActive` draws it in the speaker's colour (`me/text`, `guest/text`) while its replay
/// is asked for or playing. For a screen reader the two lines are one element: `accessibilityDescription` when
/// given, else the two texts as written (never the drawn strings); with `onFlagTap` and `flagActionLabel` each flag
/// of the headline is also a custom action. Fading older blocks is the caller's business.
struct ExchangeBlock: View {
    private let role: Who
    private let text: String
    private let flags: [Flag]
    private let otherLanguage: String
    private let otherFlags: [Flag]
    private let live: Bool
    private let replayLabel: String
    private let replayEnabled: Bool
    private let replayActive: Bool
    private let onReplay: (() -> Void)?
    private let onFlagTap: ((Int) -> Void)?
    private let flagActionLabel: ((String) -> String)?
    private let accessibilityDescription: String?
    @Environment(\.palette) private var palette
    @Environment(\.layoutDirection) private var direction
    @ScaledMetric private var lineHeight: CGFloat

    init(
        role: Who,
        text: String,
        flags: [Flag] = [],
        otherLanguage: String,
        otherFlags: [Flag] = [],
        live: Bool,
        replayLabel: String,
        replayEnabled: Bool = true,
        replayActive: Bool = false,
        onReplay: (() -> Void)?,
        onFlagTap: ((Int) -> Void)? = nil,
        flagActionLabel: ((String) -> String)? = nil,
        accessibilityDescription: String? = nil
    ) {
        self.role = role
        self.text = text
        self.flags = flags
        self.otherLanguage = otherLanguage
        self.otherFlags = otherFlags
        self.live = live
        self.replayLabel = replayLabel
        self.replayEnabled = replayEnabled
        self.replayActive = replayActive
        self.onReplay = onReplay
        self.onFlagTap = onFlagTap
        self.flagActionLabel = flagActionLabel
        self.accessibilityDescription = accessibilityDescription
        let style = live ? Typo.displayLive : Typo.bodyL
        _lineHeight = ScaledMetric(wrappedValue: style.line, relativeTo: style.textStyle)
    }

    var body: some View {
        HStack(alignment: .top, spacing: Tokens.space[3]) {
            SpeakerMarker(who: role, color: markerColor(role, palette))
                .frame(height: lineHeight)
            texts
            if let onReplay {
                replayButton(onReplay)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var texts: some View {
        VStack(spacing: Tokens.space[0]) {
            aligned(
                FlaggedText(
                    text: text, flags: flags, style: live ? Typo.displayLive : Typo.bodyL,
                    color: palette.textPrimary, onFlagTap: onFlagTap),
                text: text)
            if !otherLanguage.isEmpty {
                aligned(
                    FlaggedText(
                        text: otherLanguage, flags: otherFlags, style: Typo.bodyM, color: palette.textSecondary,
                        onFlagTap: nil),
                    text: otherLanguage)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            exchangeAccessibilityLabel(text: text, otherLanguage: otherLanguage, description: accessibilityDescription))
        .accessibilityActions {
            ForEach(actions) { action in
                Button(action.label) { action.perform() }
            }
        }
    }

    private var actions: [FlagAction] {
        guard let onFlagTap, let flagActionLabel else { return [] }
        return flagActions(text: text, flags: flags, label: flagActionLabel, onFlagTap: onFlagTap)
    }

    /// `view` laid out in the direction of `text`, against the leading edge of this block's layout.
    private func aligned<V: View>(_ view: V, text: String) -> some View {
        let own = textDirection(of: text) ?? direction
        let sameSide = own == direction
        return view
            .multilineTextAlignment(sameSide ? .leading : .trailing)
            .frame(maxWidth: .infinity, alignment: sameSide ? .leading : .trailing)
            .environment(\.layoutDirection, own)
    }

    /// The 20 pt icon keeps a 20 pt slot in the layout, centred on the headline's first line; its 44 pt touch
    /// target reaches past the slot without moving anything.
    private func replayButton(_ onReplay: @escaping () -> Void) -> some View {
        Button(action: { onReplay() }, label: {
            Icon("speaker", size: 20)
                .foregroundStyle(replayActive ? (role == .me ? palette.meText : palette.guestText) : palette.textSecondary)
                .opacity(replayEnabled ? 1 : disabledOpacity)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        })
        .buttonStyle(StillButtonStyle())
        .disabled(!replayEnabled)
        .accessibilityLabel(replayLabel)
        .padding(-Tokens.space[3])
        .frame(height: lineHeight)
    }
}

/// What a screen reader says for an exchange: `description` when the caller gives one, else the two texts as the
/// block was given them (never the drawn strings); an empty `otherLanguage` is left out.
func exchangeAccessibilityLabel(text: String, otherLanguage: String, description: String?) -> String {
    if let description { return description }
    return otherLanguage.isEmpty ? text : "\(text), \(otherLanguage)"
}

/// The direction of `text` by its first strong letter: right-to-left for Hebrew and Arabic script, left-to-right
/// for any other letter; nil when it has no letter.
func textDirection(of text: String) -> LayoutDirection? {
    for scalar in text.unicodeScalars {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF:
            return .rightToLeft
        default:
            if scalar.properties.isAlphabetic { return .leftToRight }
        }
    }
    return nil
}
