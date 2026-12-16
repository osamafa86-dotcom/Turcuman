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
private let textInset: CGFloat = 12 + Tokens.space[3]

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
struct HalfView<Controls: View>: View {
    private let side: Side
    private let lines: [Line]
    private let caption: Caption?
    private let captionSpeaker: Who?
    private let title: String
    private let strings: Strings
    private let onCaptionTap: (() -> Void)?
    private let onFlagTap: ((_ id: String, _ flag: Int) -> Void)?
    private let controls: Controls

    init(
        side: Side,
        lines: [Line],
        caption: Caption?,
        captionSpeaker: Who?,
        title: String,
        strings: Strings,
        onCaptionTap: (() -> Void)?,
        onFlagTap: ((_ id: String, _ flag: Int) -> Void)?,
        @ViewBuilder controls: () -> Controls
    ) {
        self.side = side
        self.lines = lines
        self.caption = caption
        self.captionSpeaker = captionSpeaker
        self.title = title
        self.strings = strings
        self.onCaptionTap = onCaptionTap
        self.onFlagTap = onFlagTap
        self.controls = controls()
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
                Transcript(
                    side: side, lines: lines, caption: caption, captionSpeaker: captionSpeaker, strings: strings,
                    onCaptionTap: onCaptionTap, onFlagTap: onFlagTap
                )
                .padding(.horizontal, Tokens.space[6])
                .padding(.top, Tokens.space[4] - Tokens.space[0])
                .padding(.bottom, Tokens.space[4])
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
            // A scroll view of its own, with its own state: lines that come back after an empty half open at the newest.
            TranscriptScroll(lines: lines) { line in row(line) }
            .overlay(alignment: .top) {
                // Older lines fade into the surface towards the controls row.
                LinearGradient(colors: [palette.surfaceBase, palette.surfaceBase.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: Tokens.space[9])
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if let caption, caption.body != nil {
            // The idle hint, with the marker of this half's reader (iOS 03).
            StatusCaptionView(caption: caption, speaker: side == .owner ? .me : .guest, onTap: onCaptionTap)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            StatusCaptionView(caption: caption, speaker: captionSpeaker, onTap: onCaptionTap)
                .padding(.leading, textInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
    }

    @ViewBuilder private func row(_ line: Line) -> some View {
        if let caption, line.id == lines.last?.id {
            VStack(alignment: .leading, spacing: Tokens.space[1]) {
                status(caption)
                    .padding(.leading, textInset)
                text(line)
            }
        } else {
            text(line)
        }
    }

    /// Over a conversation the idle hint is its title alone, like any other status row, and neutral (A51).
    @ViewBuilder private func status(_ caption: Caption) -> some View {
        if caption.body != nil {
            StatusCaptionView(caption: Caption(title: caption.title, kind: caption.kind), speaker: nil, onTap: onCaptionTap)
        } else {
            StatusCaptionView(caption: caption, speaker: captionSpeaker, onTap: onCaptionTap)
        }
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

/// The scrolling lines of a transcript, the newest at the bottom. A new line scrolls to it. While the reader is at the
/// newest line the transcript keeps to it as that line grows (the bottom anchor); once the reader has scrolled back,
/// nothing moves until a new line arrives.
///
/// "At the newest line" changes only on what the reader does, never on the lines growing: it becomes true when the
/// lines' lower edge is at the transcript's (within 2 pt), and false only when the lines move towards the reader's
/// edge while their lower edge is past it, which is a scroll back. A line growing moves the lower edge alone (or, as
/// the anchor follows, moves the lines away from the reader's edge), so a frame in which the line has grown and the
/// offset has not yet followed cannot turn the anchor off. The state lives as long as this scroll view.
private struct TranscriptScroll<Row: View>: View {
    let lines: [Line]
    @ViewBuilder let row: (Line) -> Row
    @State private var atNewest = true
    /// The lines' upper edge in the transcript's coordinate space at the last change.
    @State private var lastTop = CGFloat.infinity

    var body: some View {
        GeometryReader { geometry in
            let room = geometry.size.height
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Tokens.space[4]) {
                        ForEach(lines) { line in
                            row(line).id(line.id)
                        }
                    }
                    // Fewer lines than the room: they gather at the reader's edge.
                    .frame(maxWidth: .infinity, minHeight: room, alignment: .bottom)
                    .onGeometryChange(for: CGRect.self) { content in
                        content.frame(in: .named(transcriptSpace))
                    } action: { frame in
                        if frame.maxY <= room + 2 {
                            atNewest = true
                        } else if frame.minY > lastTop + 0.25 {
                            atNewest = false
                        }
                        lastTop = frame.minY
                    }
                }
                .coordinateSpace(.named(transcriptSpace))
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(atNewest ? .bottom : nil)
                // A new line brings the transcript back to the newest, as Android (keyed on the newest line's id).
                .onChange(of: lines.last?.id) { _, newest in
                    if let newest { proxy.scrollTo(newest, anchor: .bottom) }
                }
            }
        }
    }
}

/// The accessibility identifier of the line `id` on `side`'s half (UI tests find a line by it).
func lineIdentifier(_ side: Side, _ id: String) -> String {
    "line.\(side == .owner ? "owner" : "guest").\(id)"
}
