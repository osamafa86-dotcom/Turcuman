import SwiftUI
import TercumanCore

// One half of the facing layout, as in Figma A1 (15:2) and iOS 03 to 05, measured from the line between the halves:
// the controls row 24 pt from it and 40 pt high, the transcript 16 pt under the row, 24 pt from the sides and 16 pt
// from the half's outer edge.

/// The visual height of the controls row (Figma `Chip/Language`, `Button/Icon`); its controls' touch targets are 44 pt,
/// 2 pt more above and below.
private let controlsHeight: CGFloat = 40

/// The coordinate space of a transcript's scroll view: the visible part of the lines.
private let transcriptSpace = "transcript"

/// Where a status row starts: past a line's 12 pt marker and the 12 pt gap after it, so it lines up with the text.
let textInset: CGFloat = 12 + Tokens.space[3]

/// One half of the conversation, drawn for its reader: the owner's (Ink, right to left) as it stands, the guest's
/// (Porcelain, left to right) turned 180°. Its top, as its reader sees it, is the seam: the `controls` row first,
/// then the transcript, whose newest line sits at the reader's edge, the far side from the seam (spec §5: lines are
/// bottom-aligned towards the reader). Older lines run up towards the controls row and fade into the surface under
/// it; a new line brings the transcript back to the newest, the newest line growing does not. The `caption` stands over
/// the newest line; with no line it stands where the newest line would be, and the idle hint (a caption with a body) is
/// centred in the half with the reader's marker. Once there are lines the idle hint is reduced to its title.
///
/// The half's frame reaches from the line between the halves to the edge of the safe area. It draws no background:
/// the screen paints both surfaces under the seam, so that the seam can lie under the controls rows and still get
/// the taps that miss them.
///
/// For a screen reader the half is a container named `title`; every line reads its speaker (Arabic on both halves:
/// the screen reader belongs to the owner), then its text. With `onFlagTap` (the owner half) a tap on a flagged word
/// calls it with the line's id and the flag's `n`, and each flag is also a custom action. `captionSpeaker` colours the
/// caption (A52); `onCaptionTap` makes it a button.
///
/// `footer` (the push-to-talk control) stands under the transcript, at the reader's edge. `sheet` (a `HalfSheet`, or
/// nothing) is drawn over everything below the controls row, from 12 pt under it to the half's outer edge, in this
/// half's theme and direction and turned with it (Figma 06 to 08): the controls row stays in view. `outerInset` is the
/// safe-area inset beyond the half's outer edge (the home indicator under the owner's half, the status bar over the
/// guest's): the sheet's surface reaches across it to the screen's edge.
struct HalfView<Controls: View, Footer: View, Sheet: View>: View {
    private let side: Side
    private let lines: [Line]
    private let caption: Caption?
    private let captionSpeaker: Who?
    private let title: String
    private let strings: Strings
    private let onCaptionTap: (() -> Void)?
    private let onFlagTap: ((_ id: String, _ flag: Int) -> Void)?
    private let outerInset: CGFloat
    private let controls: Controls
    private let footer: Footer
    private let sheet: Sheet

    init(
        side: Side,
        lines: [Line],
        caption: Caption?,
        captionSpeaker: Who?,
        title: String,
        strings: Strings,
        onCaptionTap: (() -> Void)?,
        onFlagTap: ((_ id: String, _ flag: Int) -> Void)?,
        outerInset: CGFloat = 0,
        @ViewBuilder controls: () -> Controls,
        @ViewBuilder footer: () -> Footer,
        @ViewBuilder sheet: () -> Sheet
    ) {
        self.side = side
        self.lines = lines
        self.caption = caption
        self.captionSpeaker = captionSpeaker
        self.title = title
        self.strings = strings
        self.onCaptionTap = onCaptionTap
        self.onFlagTap = onFlagTap
        self.outerInset = outerInset
        self.controls = controls()
        self.footer = footer()
        self.sheet = sheet()
    }

    var body: some View {
        let guest = side == .guest
        ThemeScope(guest ? .porcelain : .ink) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    controls
                }
                .frame(minHeight: controlsHeight)
                // 16 pt to the chip; 14 pt to the 44 pt target of the last icon, which puts the icon 16 pt from the
                // edge (frames 03 to 05).
                .padding(.leading, Tokens.space[4])
                .padding(.trailing, Tokens.space[4] - Tokens.space[0])
                // The controls' touch targets reach 2 pt past the row: the row's 40 pt stay 24 pt from the line.
                .padding(.top, Tokens.space[6] - Tokens.space[0])
                VStack(spacing: 0) {
                    Transcript(
                        side: side, lines: lines, caption: caption, captionSpeaker: captionSpeaker, strings: strings,
                        onCaptionTap: onCaptionTap, onFlagTap: onFlagTap
                    )
                    .padding(.horizontal, Tokens.space[6])
                    footer
                }
                .padding(.top, Tokens.space[4] - Tokens.space[0])
                .padding(.bottom, Tokens.space[4])
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    sheet
                        .environment(\.sheetBleed, outerInset)
                        .padding(.top, Tokens.space[3] - Tokens.space[0])
                }
            }
            .environment(\.layoutDirection, guest ? .leftToRight : .rightToLeft)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(title)
            .accessibilityIdentifier(guest ? "half.guest" : "half.owner")
        }
        .rotationEffect(.degrees(guest ? 180 : 0))
    }
}

/// The lines of a half, oldest first, the newest at the bottom (the reader's edge), with the caption over the newest.
private struct Transcript: View {
    let side: Side
    let lines: [Line]
    let caption: Caption?
    let captionSpeaker: Who?
    let strings: Strings
    let onCaptionTap: (() -> Void)?
    let onFlagTap: ((_ id: String, _ flag: Int) -> Void)?
    @Environment(\.palette) private var palette

    var body: some View {
        if lines.isEmpty {
            empty
        } else {
            NewestAtBottom(newest: lines.last?.id, spacing: Tokens.space[4]) {
                ForEach(lines) { line in
                    row(line).id(line.id)
                }
            }
            .overlay(alignment: .top) {
                // Older lines fade into the surface towards the controls row.
                LinearGradient(colors: [palette.surfaceBase, palette.surfaceBase.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: Tokens.space[9])
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private var empty: some View {
        LonelyCaption(caption: caption, reader: side == .owner ? .me : .guest, speaker: captionSpeaker, onTap: onCaptionTap)
    }

    @ViewBuilder private func row(_ line: Line) -> some View {
        if let caption, line.id == lines.last?.id {
            VStack(alignment: .leading, spacing: Tokens.space[1]) {
                status(caption)
                text(line)
            }
        } else {
            text(line)
        }
    }

    private func status(_ caption: Caption) -> some View {
        CaptionOverLines(caption: caption, speaker: captionSpeaker, onTap: onCaptionTap)
    }

    private func text(_ line: Line) -> some View {
        // The screen reader belongs to the owner: the speaker and the fix action are Arabic on both halves.
        let speaker = strings.get(line.role == .me ? "a11y.speaker.me" : "a11y.speaker.guest", .ar)
        let fix = strings.get("a11y.fix", .ar)
        let tap: ((Int) -> Void)? = onFlagTap.map { onFlagTap in { n in onFlagTap(line.id, n) } }
        return UtteranceText(
            line: line,
            speakerLabel: speaker,
            flagActionLabel: tap == nil ? nil : { word in "\(fix) \(word)" },
            onFlagTap: tap
        )
        .accessibilityIdentifier(lineIdentifier(side, line.id))
    }
}

/// The accessibility identifier of the line `id` on `side`'s half (UI tests find a line by it).
func lineIdentifier(_ side: Side, _ id: String) -> String {
    "line.\(side == .owner ? "owner" : "guest").\(id)"
}

/// The caption of a transcript with no line: the idle hint (a caption with a body) centred with the marker of the
/// `reader`, any other caption where the newest line would be, at the reader's edge, lined up with a line's text.
struct LonelyCaption: View {
    let caption: Caption?
    let reader: Who
    let speaker: Who?
    let onTap: (() -> Void)?

    var body: some View {
        if let caption, caption.body != nil {
            StatusCaptionView(caption: caption, speaker: reader, onTap: onTap)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            StatusCaptionView(caption: caption, speaker: speaker, onTap: onTap)
                .padding(.leading, textInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
    }
}

/// The caption over the newest line, lined up with its text. Over a conversation the idle hint is its title alone, like
/// any other status row, and neutral (A51).
struct CaptionOverLines: View {
    let caption: Caption
    let speaker: Who?
    let onTap: (() -> Void)?

    var body: some View {
        Group {
            if caption.body != nil {
                StatusCaptionView(caption: Caption(title: caption.title, kind: caption.kind), speaker: nil, onTap: onTap)
            } else {
                StatusCaptionView(caption: caption, speaker: speaker, onTap: onTap)
            }
        }
        .padding(.leading, textInset)
    }
}

/// A list whose newest entry is at the bottom, the reader's edge, used by both halves and by the handheld layout.
/// Fewer entries than the room gather at the bottom. The scroll rule (Task 12B, item 1): a new entry (`newest`
/// changes) brings the list to it; at the newest entry the bottom is kept while that entry grows; once the reader has
/// scrolled back, an entry growing scrolls nothing. Each entry of `content` carries its own `.id`, the one `newest`
/// names.
struct NewestAtBottom<Content: View>: View {
    private let newest: String?
    private let spacing: CGFloat
    private let content: Content
    /// Whether the reader is at the newest entry: the entries' lower edge is at the list's.
    @State private var atNewest = true

    init(newest: String?, spacing: CGFloat, @ViewBuilder content: () -> Content) {
        self.newest = newest
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        GeometryReader { geometry in
            let room = geometry.size.height
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: spacing) {
                        content
                    }
                    // Fewer entries than the room: they gather at the reader's edge.
                    .frame(maxWidth: .infinity, minHeight: room, alignment: .bottom)
                    .onGeometryChange(for: Bool.self) { entries in
                        entries.frame(in: .named(transcriptSpace)).maxY <= room + 2
                    } action: { atNewest = $0 }
                }
                .coordinateSpace(.named(transcriptSpace))
                .scrollIndicators(.hidden)
                // At the newest entry the list keeps to it while that entry grows; scrolled back, it stays where the
                // reader is (a partial does not pull the reader to the newest entry).
                .defaultScrollAnchor(atNewest ? .bottom : nil)
                // A new entry brings the list back to the newest, as Android (keyed on the newest entry's id).
                .onChange(of: newest) { _, newest in
                    if let newest { proxy.scrollTo(newest, anchor: .bottom) }
                }
            }
        }
    }
}
