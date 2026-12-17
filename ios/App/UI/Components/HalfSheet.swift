import SwiftUI

// The sheet of 06 Fix a word, with `Sheet/Handle` (9:137) and its scrim.

/// A sheet drawn inside its parent (a half of the conversation), never in a window of its own, so it turns with the
/// half. While presented it fills the parent with an opaque `surface/sunken` scrim (a tap on it closes the sheet)
/// and raises a `surface/raised` sheet from the bottom edge (a tap on the sheet itself does not close it): 28 pt top
/// corners, the handle, then `content` 20 pt apart, 24 pt from the sides and 36 pt from the bottom. Content taller
/// than the room under the handle (large type, a short half, the keyboard's share) scrolls under the handle, which
/// stays; content that fits is laid out as if there were no scrolling. For a screen reader the scrim is hidden, the
/// sheet is modal, and the escape gesture or the action named `closeLabel` closes it.
///
/// The sheet's surface reaches `sheetBleed` (from the environment) past the parent's bottom edge, so that on a half that
/// ends at a safe-area inset (the home indicator, or the status bar over the turned guest half) the sheet, not the
/// screen behind it, shows down to the screen's edge; its content stays inside the parent. While `reveal` names the
/// `.id` of a view of the content, that view is scrolled into the sheet's room, again each time the room changes (a
/// focused field above the keyboard).
struct HalfSheet<Content: View>: View {
    @Binding private var isPresented: Bool
    private let closeLabel: String
    private let scrollAnchor: UnitPoint
    private let reveal: String?
    private let content: Content
    @Environment(\.palette) private var palette
    @Environment(\.sheetBleed) private var bleed

    /// `scrollAnchor` is where scrolling content starts: the top, or `.bottom` to show its end (snapshots).
    init(
        isPresented: Binding<Bool>,
        closeLabel: String,
        scrollAnchor: UnitPoint = .top,
        reveal: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        _isPresented = isPresented
        self.closeLabel = closeLabel
        self.scrollAnchor = scrollAnchor
        self.reveal = reveal
        self.content = content()
    }

    var body: some View {
        if isPresented {
            ZStack(alignment: .bottom) {
                palette.surfaceSunken
                    .contentShape(Rectangle())
                    .onTapGesture { isPresented = false }
                    .accessibilityHidden(true)
                sheet
            }
        }
    }

    private var sheet: some View {
        let radius = Tokens.corner(.r28)
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: radius, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: radius)
        return VStack(spacing: Tokens.space[5]) {
            Capsule()
                .fill(palette.textTertiary)
                .frame(width: 36, height: 5)
                .accessibilityHidden(true)
            // One scroll view, one copy of the content: it is as high as the content when that fits, and as high as
            // the room otherwise, so short content looks unscrolled and its state survives a change of room.
            ScrollViewReader { proxy in
                HuggingHeight {
                    ScrollView {
                        stacked(content)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .defaultScrollAnchor(scrollAnchor)
                }
                .onChange(of: reveal) { _, target in
                    if let target { withAnimation { proxy.scrollTo(target, anchor: .bottom) } }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
                    if let reveal { proxy.scrollTo(reveal, anchor: .bottom) }
                }
            }
        }
        .padding(.top, Tokens.space[3])
        .padding(.horizontal, Tokens.space[6])
        .frame(maxWidth: .infinity)
        .background(
            shape
                .fill(palette.surfaceRaised)
                .padding(.bottom, -bleed)
                // Elevation/Sheet: Ink surface/base at 28 %, 40 blur, offset 12 towards the sheet's bottom, so that
                // only a faint edge shows above it (measured against reference frame 08).
                .shadow(color: Palette.of(.ink).surfaceBase.opacity(0.28), radius: 20, x: 0, y: 12)
                // A tap on the sheet's own surface (between its controls, on the handle) is the sheet's: it does not
                // fall through to the scrim, which would close it. The surface is no element of its own for a screen
                // reader (it would have no name).
                .onTapGesture {}
                .accessibilityHidden(true)
        )
        .contentShape(shape)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("sheet")
        .accessibilityAction(.escape) { isPresented = false }
        .accessibilityAction(named: Text(closeLabel)) { isPresented = false }
    }

    private func stacked(_ content: Content) -> some View {
        VStack(spacing: Tokens.space[5]) {
            content
        }
        .frame(maxWidth: .infinity)
        // 36 pt under the last control (Figma).
        .padding(.bottom, 36)
    }
}

/// Lays out its one subview, a vertical scroll view, at the height of its content (the scroll view's ideal height)
/// when that fits the height proposed, else at the height proposed.
private struct HuggingHeight: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let ideal = subview.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let height = min(ideal.height, proposal.height ?? ideal.height)
        return CGSize(width: proposal.width ?? ideal.width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let size = ProposedViewSize(width: bounds.width, height: bounds.height)
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: size)
    }
}

private struct SheetBleedKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// How far past its parent's bottom edge a `HalfSheet`'s surface reaches: the safe-area inset beyond that edge.
    var sheetBleed: CGFloat {
        get { self[SheetBleedKey.self] }
        set { self[SheetBleedKey.self] = newValue }
    }
}
