import SwiftUI
import Testing
@testable import Tercuman

/// The theme drawn: the palette, the icons as the asset catalogue renders them, the three font weights, and Dynamic
/// Type.
@MainActor
struct ThemeSnapshotTests {
    /// Every colour token as a swatch, in both modes, in the full-screen form of the snapshot helper. A 2 pt me/solid
    /// bar lies along each edge of the safe area, so the 62 pt and 34 pt insets can be measured on the image: the
    /// top bar fills pixel rows 124-127, the bottom bar rows 1676-1679 of 1748.
    @Test func palette() {
        for mode in Mode.allCases {
            assertViewSnapshot("palette", of: PaletteSwatches(), layout: .screen, mode: mode)
        }
    }

    /// All 25 icons with their names, at 24 and 48 points, in both modes: compared with the SVGs of design/icons/.
    @Test func icons() throws {
        let names = try designIconNames()
        for mode in Mode.allCases {
            assertViewSnapshot("icons", of: IconGrid(names: names), mode: mode)
        }
    }

    /// The same Arabic line (with digits, which stay Western) and the same Latin line at weights 400, 500 and 600.
    @Test func typeWeights() {
        assertViewSnapshot("type_weights", of: TypeWeights())
    }

    /// Body/M at the default Dynamic Type size, then at `.xxxLarge`.
    @Test func typeScale() {
        assertViewSnapshot("type_scale", of: TypeScale())
    }

    /// The helper's direction and Dynamic Type parameters: the same view right-to-left at the default size and at
    /// `.xxxLarge`, two images under one name (`direction.porcelain_rtl`, `direction.porcelain_rtl_xxxLarge`). Right to
    /// left, the box numbered 1 and the word "start" are at the right edge.
    @Test func direction() {
        assertViewSnapshot("direction", of: DirectionSample(), direction: .rightToLeft)
        assertViewSnapshot("direction", of: DirectionSample(), direction: .rightToLeft, dynamicType: .xxxLarge)
    }

    /// The file name of a snapshot: the existing names stay as they are; a direction or text size other than the
    /// default is part of the name.
    @Test func variantNames() {
        #expect(snapshotVariant(mode: .porcelain, direction: .leftToRight, dynamicType: .large) == "porcelain")
        #expect(snapshotVariant(mode: .ink, direction: .leftToRight, dynamicType: .large) == "ink")
        #expect(snapshotVariant(mode: .porcelain, direction: .rightToLeft, dynamicType: .large) == "porcelain_rtl")
        #expect(snapshotVariant(mode: .ink, direction: .leftToRight, dynamicType: .xxxLarge) == "ink_xxxLarge")
        #expect(
            snapshotVariant(mode: .ink, direction: .rightToLeft, dynamicType: .accessibility2)
                == "ink_rtl_accessibility2")
    }
}

private struct PaletteSwatches: View {
    @Environment(\.palette) private var palette

    var body: some View {
        let names = Palette.tokenNames.sorted()
        let rows = stride(from: 0, to: names.count, by: 2).map { Array(names[$0..<min($0 + 2, names.count)]) }
        VStack(spacing: 0) {
            edgeMarker
            swatches(rows)
            Spacer(minLength: 0)
            edgeMarker
        }
    }

    /// A bar along one edge of the safe area.
    private var edgeMarker: some View {
        Rectangle().fill(palette.meSolid).frame(height: 2)
    }

    private func swatches(_ rows: [[String]]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 12) {
                    ForEach(row, id: \.self) { name in
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: Tokens.radius["8"] ?? 8)
                                .fill(palette.color(name) ?? .clear)
                                .overlay(
                                    RoundedRectangle(cornerRadius: Tokens.radius["8"] ?? 8)
                                        .stroke(palette.borderSubtle, lineWidth: 1)
                                )
                                .frame(width: 40, height: 40)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(verbatim: name)
                                    .typeStyle(Typo.labelM)
                                    .foregroundStyle(palette.textPrimary)
                                Text(verbatim: palette.hex(name))
                                    .typeStyle(Typo.caption)
                                    .foregroundStyle(palette.textSecondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }
}

private struct IconGrid: View {
    let names: [String]
    @Environment(\.palette) private var palette

    var body: some View {
        let rows = stride(from: 0, to: names.count, by: 3).map { Array(names[$0..<min($0 + 3, names.count)]) }
        Grid(horizontalSpacing: 0, verticalSpacing: 16) {
            ForEach(rows, id: \.self) { row in
                GridRow {
                    ForEach(row, id: \.self) { name in
                        VStack(spacing: 4) {
                            HStack(alignment: .center, spacing: 12) {
                                Icon(name)
                                Icon(name, size: 48)
                            }
                            .foregroundStyle(palette.textPrimary)
                            Text(verbatim: name)
                                .typeStyle(Typo.caption)
                                .foregroundStyle(palette.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .padding(.vertical, 16)
    }
}

private struct TypeWeights: View {
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach([400, 500, 600], id: \.self) { weight in
                let style = TypeStyle(weight: weight, size: 24, line: 36)
                Text(verbatim: "\(weight)")
                    .typeStyle(Typo.caption)
                    .foregroundStyle(palette.textTertiary)
                Text(verbatim: "حديث واحد بلغتين 0532 555 12 34")
                    .typeStyle(style)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, .rightToLeft)
                Text(verbatim: "Bugün saraydan sonra, 0532")
                    .typeStyle(style)
            }
        }
        .foregroundStyle(palette.textPrimary)
        .padding(16)
    }
}

private struct TypeScale: View {
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("Body/M, default size")
            sample
            label("Body/M, xxxLarge")
            sample.environment(\.dynamicTypeSize, .xxxLarge)
        }
        .padding(16)
    }

    private var sample: some View {
        Text(verbatim: "تكلم متى شئت. Speak whenever you like, 12")
            .typeStyle(Typo.bodyM)
            .foregroundStyle(palette.textPrimary)
    }

    private func label(_ text: String) -> some View {
        Text(verbatim: text)
            .typeStyle(Typo.caption)
            .foregroundStyle(palette.textTertiary)
    }
}

private struct DirectionSample: View {
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach(1...3, id: \.self) { number in
                    Text(verbatim: "\(number)")
                        .typeStyle(Typo.labelL)
                        .foregroundStyle(palette.textOnAccent)
                        .frame(width: 40, height: 40)
                        .background(number == 1 ? palette.meSolid : palette.guestSolid)
                }
                Spacer(minLength: 0)
            }
            HStack {
                Text(verbatim: "start").typeStyle(Typo.bodyM)
                Spacer(minLength: 0)
                Icon("chevron-right")
            }
            .foregroundStyle(palette.textPrimary)
            Text(verbatim: "تكلم متى شئت")
                .typeStyle(Typo.bodyL)
                .foregroundStyle(palette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
    }
}
