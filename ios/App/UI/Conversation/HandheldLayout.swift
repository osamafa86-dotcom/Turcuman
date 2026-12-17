import SwiftUI
import TercumanCore

// Figma iOS 10 Handheld (13:784), drawn in Ink as spec §5 says (the frame is Porcelain; A7). Measured from the frame:
// the controls row 6 pt under the status bar, the exchanges 16 pt under it, 24 pt from the sides and 20 pt apart, the
// 112 pt waveform band 16 pt under them and 8 pt above the home indicator.

/// Opacity of the exchange before the newest one (Figma instance 13:869).
private let previousOpacity = 0.8

/// Opacity of every older exchange (Figma instances 13:837 and 13:853).
private let olderOpacity = 0.5

/// An exchange of the handheld list with its place counted from the newest (0 for the newest), taken from the
/// enumeration of the list rather than searched for row by row.
private struct PlacedExchange: Identifiable {
    let exchange: HandheldExchange
    let fromNewest: Int
    var id: String { exchange.id }
}

/// Handheld mode (spec §5): one Ink, right-to-left screen for one phone passed between two people. A controls row
/// (both language chips at the leading edge, both opening the owner's language sheet through `onOpenSheet` (A56), then
/// history, the layout button and settings), the exchanges with the newest at the bottom (`handheldExchanges`: one
/// `ExchangeBlock` per utterance, the newest Live, the one before at 0.8, older ones at 0.5), and the listen button
/// over the `Waveform`; in push-to-talk mode two talk buttons stand in its place, the owner's at the leading edge
/// (A26). The owner's caption stands over the newest exchange; when the connection has ended it is the control that
/// starts again. The list follows the halves' scroll rule (`TranscriptScroll`).
///
/// `sheet` (the fix sheet or the owner's language sheet) covers everything under the controls row and reaches the
/// screen's bottom edge. `held` is the talk button that is down; `onHold` reports a press or a release.
struct HandheldLayout<Sheet: View>: View {
    private let ui: ConversationUi
    private let strings: Strings
    private let actions: ConversationActions
    private let held: Who?
    private let onHold: (Who, Bool) -> Void
    private let onOpenSheet: (LanguageSheet) -> Void
    private let sheet: Sheet

    init(
        ui: ConversationUi, strings: Strings, actions: ConversationActions, held: Who?,
        onHold: @escaping (Who, Bool) -> Void, onOpenSheet: @escaping (LanguageSheet) -> Void,
        @ViewBuilder sheet: () -> Sheet
    ) {
        self.ui = ui
        self.strings = strings
        self.actions = actions
        self.held = held
        self.onHold = onHold
        self.onOpenSheet = onOpenSheet
        self.sheet = sheet()
    }

    var body: some View {
        ThemeScope(.ink) {
            GeometryReader { geometry in
                VStack(spacing: 0) {
                    controls
                    VStack(spacing: 0) {
                        exchanges
                            .padding(.horizontal, Tokens.space[6])
                        bottomControl
                            .padding(.top, Tokens.space[4])
                    }
                    .padding(.top, Tokens.space[4] - Tokens.space[0])
                    .padding(.bottom, Tokens.space[2])
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay {
                        sheet
                            .environment(\.sheetBleed, geometry.safeAreaInsets.bottom)
                            .padding(.top, Tokens.space[3] - Tokens.space[0])
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .background {
                Palette.of(.ink).surfaceBase
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
            .environment(\.layoutDirection, .rightToLeft)
        }
    }

    // MARK: - Controls row

    private var controls: some View {
        HStack(spacing: 0) {
            LanguageChip(label: strings.languageName(of: ui.pair.mine, in: ui.pair.mine), action: { onOpenSheet(.mine) })
                .accessibilityIdentifier("chip.owner")
            Spacer().frame(width: Tokens.space[2])
            // The guest's language reads left to right, its chevron on its right, as in frame 10.
            LanguageChip(label: strings.languageName(of: ui.pair.guest, in: ui.pair.guest), action: { onOpenSheet(.mine) })
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityIdentifier("chip.guest")
            Spacer(minLength: Tokens.space[2])
            // In reading order (right to left): history, the layout, settings; the icons' 44 pt targets touch.
            HStack(spacing: 0) {
                IconButton(
                    icon: "history", tonal: false, label: strings.get("history.title", .ar), action: actions.openHistory)
                IconButton(
                    icon: "layout-handheld", tonal: false, label: strings.get("a11y.layout.toFacing", .ar),
                    action: actions.toggleLayout)
                IconButton(
                    icon: "settings", tonal: false, label: strings.get("settings.title", .ar), action: actions.openSettings)
            }
        }
        .frame(minHeight: 40)
        .padding(.leading, Tokens.space[4])
        .padding(.trailing, Tokens.space[4] - Tokens.space[0])
        // 6 pt from the status bar to the 40 pt row; its 44 pt touch targets reach 2 pt further.
        .padding(.top, 6 - Tokens.space[0])
    }

    // MARK: - Exchanges

    private var captionTap: (() -> Void)? {
        ui.ended != nil ? actions.toggleListening : nil
    }

    @ViewBuilder private var exchanges: some View {
        let items = handheldExchanges(owner: ui.owner, guest: ui.guest)
        if items.isEmpty {
            LonelyCaption(caption: ui.ownerCaption, reader: .me, speaker: ui.speaker, onTap: captionTap)
        } else {
            let placed = items.enumerated().map {
                PlacedExchange(exchange: $0.element, fromNewest: items.count - 1 - $0.offset)
            }
            TranscriptScroll(items: placed, spacing: Tokens.space[5]) { entry in
                let fromNewest = entry.fromNewest
                VStack(alignment: .leading, spacing: Tokens.space[1]) {
                    if fromNewest == 0, let caption = ui.ownerCaption {
                        CaptionOverLines(caption: caption, speaker: ui.speaker, onTap: captionTap)
                    }
                    exchange(entry.exchange, live: fromNewest == 0)
                        .opacity(fromNewest == 0 ? 1 : fromNewest == 1 ? previousOpacity : olderOpacity)
                }
            }
        }
    }

    /// One exchange: the Arabic as the headline and the guest's language under it, as stored. A flag of the owner's
    /// sentence opens the fix sheet, by a tap or a screen reader's action; a screen reader reads the exchange as one
    /// element (the speaker, then both stored texts), the replay button as its own. Replay speaks the translation.
    private func exchange(_ item: HandheldExchange, live: Bool) -> some View {
        let speaker = strings.get(item.role == .me ? "a11y.speaker.me" : "a11y.speaker.guest", .ar)
        let other = item.translation?.text ?? ""
        let fix = strings.get("a11y.fix", .ar)
        let openFix = actions.openFix
        let replay = actions.replay
        let tap: ((Int) -> Void)? = item.fixable ? { n in openFix(item.id, n) } : nil
        let onReplay: (() -> Void)? = item.replayTarget.map { target in { replay(target.text, target.lang) } }
        return ExchangeBlock(
            role: item.role,
            text: item.headline.text,
            flags: item.headline.flags,
            otherLanguage: other,
            otherFlags: item.translation?.flags ?? [],
            live: live,
            replayLabel: strings.get("a11y.replay", .ar),
            replayEnabled: item.replayEnabled(canReplay: ui.canReplay),
            onReplay: onReplay,
            onFlagTap: tap,
            flagActionLabel: tap == nil ? nil : { word in "\(fix) \(word)" },
            accessibilityDescription: "\(speaker), "
                + exchangeAccessibilityLabel(text: item.headline.text, otherLanguage: other, description: nil)
        )
    }

    // MARK: - Listen button or talk buttons

    @ViewBuilder private var bottomControl: some View {
        if ui.mode == .ptt {
            HStack(spacing: 0) {
                talk(.me)
                talk(.guest)
            }
        } else {
            ZStack {
                Waveform(speaker: ui.voicedSpeaker)
                ListenButton(state: ui.seam, label: listenLabel(ui, strings), onTap: actions.toggleListening)
                    .accessibilityHidden(listenIsSilent(ui))
                    .accessibilityIdentifier("listen")
            }
            .frame(height: 112)
        }
    }

    private func talk(_ who: Who) -> some View {
        TalkControl(
            role: who, held: held == who,
            caption: strings.get(held == who ? "ptt.release" : "ptt.hold", .ar),
            description: strings.get(who == .me ? "a11y.speaker.me" : "a11y.speaker.guest", .ar),
            onHold: { onHold(who, $0) }
        )
        .frame(maxWidth: .infinity)
    }
}
