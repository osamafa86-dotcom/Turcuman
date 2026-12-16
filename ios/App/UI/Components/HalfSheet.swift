import SwiftUI

// The sheet of 06 Fix a word, with `Sheet/Handle` (9:137) and its scrim.

/// A sheet drawn inside its parent (a half of the conversation), never in a window of its own, so it turns with the
/// half. While presented it fills the parent with an opaque `surface/sunken` scrim (a tap on it closes the sheet)
/// and raises a `surface/raised` sheet from the bottom edge: 28 pt top corners, the handle, then `content` 20 pt
/// apart, 24 pt from the sides and 36 pt from the bottom. Content taller than the room under the handle (large
/// type, a short half, the keyboard's share) scrolls under the handle, which stays; content that fits is laid out
/// as if there were no scrolling. For a screen reader the scrim is hidden, the sheet is modal, and the escape
/// gesture or the action named `closeLabel` closes it.
struct HalfSheet<Content: View>: View {
    @Binding private var isPresented: Bool
    private let closeLabel: String
    private let scrollAnchor: UnitPoint
    private let content: Content
    @Environment(\.palette) private var palette

    /// `scrollAnchor` is where scrolling content starts: the top, or `.bottom` to show its end (snapshots).
    init(
        isPresented: Binding<Bool>,
        closeLabel: String,
        scrollAnchor: UnitPoint = .top,
        @ViewBuilder content: () -> Content
    ) {
        _isPresented = isPresented
        self.closeLabel = closeLabel
        self.scrollAnchor = scrollAnchor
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
        let radius = Tokens.radius["28"] ?? 28
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: radius, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: radius)
        return VStack(spacing: Tokens.space[5]) {
            Capsule()
                .fill(palette.textTertiary)
                .frame(width: 36, height: 5)
                .accessibilityHidden(true)
            ViewThatFits(in: .vertical) {
                stacked(content)
                ScrollView {
                    stacked(content)
                }
                .defaultScrollAnchor(scrollAnchor)
            }
        }
        .padding(.top, Tokens.space[3])
        .padding(.horizontal, Tokens.space[6])
        .frame(maxWidth: .infinity)
        .background(
            shape
                .fill(palette.surfaceRaised)
                // Elevation/Sheet: Ink surface/base at 28 %, 40 blur, offset 12 towards the sheet's bottom, so that
                // only a faint edge shows above it (measured against reference frame 08).
                .shadow(color: Palette.of(.ink).surfaceBase.opacity(0.28), radius: 20, x: 0, y: 12)
        )
        .contentShape(shape)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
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
