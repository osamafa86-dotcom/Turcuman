import SwiftUI

/// Lays out `content` (chips) in rows from the leading edge, `spacing` apart in both directions, and moves a chip to
/// the next row when the row is full. A chip keeps its own width (its text is never cut) while the row is wide enough
/// to hold it alone; only a chip wider than the whole row is given the row's width. The layout itself is done left to
/// right and mirrored here for right-to-left, so it does not depend on how SwiftUI mirrors a custom layout; each chip
/// keeps the direction of its surroundings.
struct ChipFlow<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content
    @Environment(\.layoutDirection) private var direction

    init(spacing: CGFloat, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        FlowLayout(spacing: spacing, rightToLeft: direction == .rightToLeft) {
            content.environment(\.layoutDirection, direction)
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}

/// The rows of `ChipFlow`, placed left to right, or right to left when `rightToLeft`.
struct FlowLayout: Layout {
    let spacing: CGFloat
    let rightToLeft: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(width: width, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let used = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? used, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x: CGFloat = 0
            for item in row.items {
                let left = rightToLeft ? bounds.maxX - x - item.size.width : bounds.minX + x
                let top = y + (row.height - item.size.height) / 2
                subviews[item.index].place(
                    at: CGPoint(x: left, y: top), anchor: .topLeading,
                    proposal: ProposedViewSize(width: item.size.width, height: item.size.height))
                x += item.size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Item {
        let index: Int
        let size: CGSize
    }

    private struct Row {
        var items: [Item] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// The chips in rows no wider than `width`, each at its ideal size (or the row's width, when it is wider).
    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for (index, subview) in subviews.enumerated() {
            var size = subview.sizeThatFits(.unspecified)
            if size.width > width {
                size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
                size.width = min(size.width, width)
            }
            let needed = row.items.isEmpty ? size.width : row.width + spacing + size.width
            if !row.items.isEmpty && needed > width {
                rows.append(row)
                row = Row()
            }
            row.width = row.items.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.items.append(Item(index: index, size: size))
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}
