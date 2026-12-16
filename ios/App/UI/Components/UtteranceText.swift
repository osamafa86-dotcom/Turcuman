import SwiftUI
import TercumanCore

// Figma `Utterance` (6:142) and `Marker` (5:137).

/// Opacity of the marker of an Old line (the faded diamond and circle of the Figma board).
private let oldMarkerOpacity = 0.45

/// One line of a half: the marker of who spoke at its leading edge, then the text. Live is Display/Live in
/// `text/primary`; Recent and Old are Body/L in `text/secondary` and `text/tertiary`, and an Old line's marker
/// fades. The line lays itself out in the direction of its language (Arabic right-to-left, the others
/// left-to-right), whatever its parent's direction.
///
/// The text is drawn from `drawnText` (numbers written in groups read left to right and do not break); a flagged
/// range is underlined in `flag/text`. With `onFlagTap` each flag is a link that reports the flag's `n`; without
/// it the flags cannot be tapped (the guest half). For a screen reader the line is one element, `speakerLabel`
/// then the line's own text; with `onFlagTap` and `flagActionLabel` each flag is also a custom action named
/// `flagActionLabel(word)`.
struct UtteranceText: View {
    private let line: Line
    private let speakerLabel: String
    private let flagActionLabel: ((String) -> String)?
    private let onFlagTap: ((Int) -> Void)?
    @Environment(\.palette) private var palette
    @ScaledMetric private var lineHeight: CGFloat

    init(
        line: Line,
        speakerLabel: String,
        flagActionLabel: ((String) -> String)? = nil,
        onFlagTap: ((Int) -> Void)? = nil
    ) {
        self.line = line
        self.speakerLabel = speakerLabel
        self.flagActionLabel = flagActionLabel
        self.onFlagTap = onFlagTap
        let style = Self.style(of: line.level)
        _lineHeight = ScaledMetric(wrappedValue: style.line, relativeTo: style.textStyle)
    }

    var body: some View {
        let style = Self.style(of: line.level)
        HStack(alignment: .top, spacing: Tokens.space[3]) {
            SpeakerMarker(
                who: line.role, color: markerColor(line.role, palette),
                opacity: line.level == .old ? oldMarkerOpacity : 1
            )
            .frame(height: lineHeight)
            FlaggedText(
                text: line.text, flags: line.flags, style: style, color: textColor, onFlagTap: onFlagTap)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .environment(\.layoutDirection, line.lang == .ar ? .rightToLeft : .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(utteranceAccessibilityLabel(line: line, speakerLabel: speakerLabel))
        .accessibilityActions {
            ForEach(actions) { action in
                Button(action.label) { action.perform() }
            }
        }
    }

    private var actions: [FlagAction] {
        guard let onFlagTap, let flagActionLabel else { return [] }
        return flagActions(line: line, label: flagActionLabel, onFlagTap: onFlagTap)
    }

    private var textColor: Color {
        switch line.level {
        case .live: palette.textPrimary
        case .recent: palette.textSecondary
        case .old: palette.textTertiary
        }
    }

    private static func style(of level: Level) -> TypeStyle {
        level == .live ? Typo.displayLive : Typo.bodyL
    }
}

/// `text` drawn through `drawnText` in `style` and `color`, its flags underlined in `flag/text`; with `onFlagTap`
/// each flag is a link whose tap reports its `n`. The link looks like the rest of the flag: its colour is the
/// theme's, not the system's link style.
struct FlaggedText: View {
    private let text: String
    private let flags: [Flag]
    private let style: TypeStyle
    private let color: Color
    private let onFlagTap: ((Int) -> Void)?
    @Environment(\.palette) private var palette

    init(text: String, flags: [Flag], style: TypeStyle, color: Color, onFlagTap: ((Int) -> Void)?) {
        self.text = text
        self.flags = flags
        self.style = style
        self.color = color
        self.onFlagTap = onFlagTap
    }

    var body: some View {
        Text(flaggedAttributedString(text, flags: flags, palette: palette, links: onFlagTap != nil))
            .typeStyle(style)
            .foregroundStyle(color)
            .tint(palette.flagText)
            .environment(
                \.openURL,
                OpenURLAction { url in
                    guard let onFlagTap else { return .discarded }
                    return FlagLink.handle(url, onFlagTap: onFlagTap) ? .handled : .discarded
                })
    }
}

/// The colour of the marker of `who`: coral for the owner, turquoise for the guest.
func markerColor(_ who: Who, _ palette: Palette) -> Color {
    who == .me ? palette.meSolid : palette.guestSolid
}

/// Who spoke: a diamond for the owner, a circle for the guest, drawn in `color` in a `size`-wide square (12 in
/// lines, 14 or 20 in the seam and the listen button, 16 over the idle hint); geometry as the Figma vectors.
struct SpeakerMarker: View {
    let who: Who
    let color: Color
    var size: CGFloat = 12
    var opacity: Double = 1

    var body: some View {
        let unit = size / 12
        Group {
            if who == .me {
                MarkerDiamond()
                    .fill(color)
                    .overlay(MarkerDiamond().stroke(color, style: StrokeStyle(lineWidth: 1.4 * unit, lineJoin: .round)))
            } else {
                Circle().fill(color).frame(width: 9.2 * unit, height: 9.2 * unit)
            }
        }
        .frame(width: size, height: size)
        .opacity(opacity)
        .accessibilityHidden(true)
    }
}

/// The owner's diamond: corners 4.8 of 12 from the centre.
private struct MarkerDiamond: Shape {
    func path(in rect: CGRect) -> Path {
        let r = rect.width * 0.4
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.midY - r))
        path.addLine(to: CGPoint(x: rect.midX + r, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.midY + r))
        path.addLine(to: CGPoint(x: rect.midX - r, y: rect.midY))
        path.closeSubpath()
        return path
    }
}

/// The line as drawn, from `drawnText`, with each flagged range in `flag/text` and underlined in it. A flag that is
/// empty or does not fit the text is ignored.
func flaggedAttributedString(_ line: Line, palette: Palette) -> AttributedString {
    flaggedAttributedString(line.text, flags: line.flags, palette: palette, links: false)
}

/// As `flaggedAttributedString(_:palette:)` for any text; with `links` each flagged range also carries the link of
/// its flag (`FlagLink`).
func flaggedAttributedString(_ text: String, flags: [Flag], palette: Palette, links: Bool) -> AttributedString {
    let drawn = drawnText(text, flags: flags)
    var result = AttributedString(drawn.text)
    let units = drawn.text.utf16
    for flag in drawn.flags {
        guard flag.start >= 0, flag.start < flag.end, flag.end <= units.count else { continue }
        let lower = units.index(units.startIndex, offsetBy: flag.start)
        let upper = units.index(units.startIndex, offsetBy: flag.end)
        guard let range = Range<AttributedString.Index>(lower..<upper, in: result) else { continue }
        result[range][AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = palette.flagText
        result[range][AttributeScopes.SwiftUIAttributes.UnderlineStyleAttribute.self] =
            Text.LineStyle(pattern: .solid, color: palette.flagText)
        if links, let url = FlagLink.url(flag.n) {
            result[range][AttributeScopes.FoundationAttributes.LinkAttribute.self] = url
        }
    }
    return result
}

/// The links that carry a flag tap from a line's text to its `OpenURLAction`: `tercuman-flag:<n>`.
enum FlagLink {
    static let scheme = "tercuman-flag"

    static func url(_ n: Int) -> URL? {
        URL(string: "\(scheme):\(n)")
    }

    /// The `n` of a flag's link; nil for any other URL.
    static func flag(of url: URL) -> Int? {
        guard url.scheme == scheme else { return nil }
        return Int(url.absoluteString.dropFirst(scheme.count + 1))
    }

    /// Calls `onFlagTap` with the flag's `n` when `url` is a flag's link, and says whether it was one.
    static func handle(_ url: URL, onFlagTap: (Int) -> Void) -> Bool {
        guard let n = flag(of: url) else { return false }
        onFlagTap(n)
        return true
    }
}

/// What a screen reader says for a line: who spoke, then the line's text as written (never the drawn one). Built
/// from the `Line` itself, so a caller cannot hand it a drawn string.
func utteranceAccessibilityLabel(line: Line, speakerLabel: String) -> String {
    "\(speakerLabel), \(line.text)"
}

/// A custom accessibility action that fixes one flagged word.
struct FlagAction: Identifiable {
    let id: Int
    let n: Int
    let label: String
    let perform: () -> Void
}

/// One action per flag of `line` that fits its text, named `label(word)` with the word cut from the text as
/// written, calling `onFlagTap(n)`.
func flagActions(line: Line, label: (String) -> String, onFlagTap: @escaping (Int) -> Void) -> [FlagAction] {
    flagActions(text: line.text, flags: line.flags, label: label, onFlagTap: onFlagTap)
}

/// As `flagActions(line:label:onFlagTap:)` for a text the caller was given as written (the exchange's headline).
func flagActions(
    text: String, flags: [Flag], label: (String) -> String, onFlagTap: @escaping (Int) -> Void
) -> [FlagAction] {
    flags.enumerated().compactMap { index, flag in
        guard let word = text.substring(flag), !word.isEmpty else { return nil }
        let n = flag.n
        return FlagAction(id: index, n: n, label: label(String(word)), perform: { onFlagTap(n) })
    }
}
