import SwiftUI
import Testing
@testable import Tercuman

/// The theme drawn: the palette, the icons as the asset catalogue renders them, the three font weights, and Dynamic
/// Type.
@MainActor
struct ThemeSnapshotTests {
    /// Every colour token as a swatch, in both modes, in the full-screen form of the snapshot helper (the swatches
    /// start below the status bar's safe-area inset).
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

    /// Body/M at the default Dynamic Type size, then at `.xxxLarge` as the snapshot helper sets it.
    @Test func typeScale() {
        assertViewSnapshot("type_scale", of: TypeScale(), dynamicType: .xxxLarge)
    }
}

private struct PaletteSwatches: View {
    @Environment(\.palette) private var palette

    var body: some View {
        let names = Palette.tokenNames.sorted()
        let rows = stride(from: 0, to: names.count, by: 2).map { Array(names[$0..<min($0 + 2, names.count)]) }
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
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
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
            Group {
                label("Body/M, default size")
                sample.environment(\.dynamicTypeSize, .large)
                label("Body/M, xxxLarge")
            }
            .environment(\.dynamicTypeSize, .large)
            sample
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
