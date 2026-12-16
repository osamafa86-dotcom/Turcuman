import SwiftUI
import UIKit

// The type scale of design/tokens.json (spec §6). ThemeParityTests holds it equal to the bundled file.

/// One type style of design/tokens.json as a plain value: weight (400, 500 or 600), size and line height in points,
/// and the system text style it scales with under Dynamic Type. The `Font` and the line spacing are made from it.
struct TypeStyle: Equatable {
    let weight: Int
    let size: CGFloat
    let line: CGFloat
    var textStyle: Font.TextStyle = .body

    /// Readex Pro is one variable file, listed in `UIAppFonts`; each of its named instances (wght 200 to 700 in
    /// steps of 100) is registered under its own PostScript name. The scale uses 400, 500 and 600.
    private static let instanceNames: [Int: String] = [
        200: "ReadexPro-ExtraLight",
        300: "ReadexPro-Light",
        400: "ReadexPro-Regular",
        500: "ReadexPro-Medium",
        600: "ReadexPro-SemiBold",
        700: "ReadexPro-Bold",
    ]

    /// The PostScript name of the font instance at this weight. A weight with no instance gets a name no font has,
    /// so `uiFont` is nil and the text shows in the system font: never Regular in its place unseen.
    var fontName: String { Self.instanceNames[weight] ?? "ReadexPro-NoInstanceAtWeight\(weight)" }

    /// The font at this style's size, scaled with Dynamic Type from the environment like `textStyle`.
    var font: Font { .custom(fontName, size: size, relativeTo: textStyle) }

    /// The font at this style's size before Dynamic Type; nil when the font is not registered.
    var uiFont: UIFont? { UIFont(name: fontName, size: size) }

    /// The space between two lines that makes each line `line` high: the token's line height minus the font's own
    /// line height at this size, from the font's metrics.
    var lineSpacing: CGFloat {
        line - (uiFont ?? UIFont.systemFont(ofSize: size)).lineHeight
    }
}

/// The ten type styles of design/tokens.json.
enum Typo {
    static var displayHero: TypeStyle { TypeStyle(weight: 600, size: 40, line: 54, textStyle: .largeTitle) }
    static var displayLive: TypeStyle { TypeStyle(weight: 500, size: 28, line: 44, textStyle: .title) }
    static var titleL: TypeStyle { TypeStyle(weight: 600, size: 24, line: 36, textStyle: .title2) }
    static var titleM: TypeStyle { TypeStyle(weight: 600, size: 20, line: 32, textStyle: .title3) }
    static var bodyL: TypeStyle { TypeStyle(weight: 400, size: 18, line: 30, textStyle: .body) }
    static var bodyM: TypeStyle { TypeStyle(weight: 400, size: 16, line: 26, textStyle: .body) }
    static var bodyMStrong: TypeStyle { TypeStyle(weight: 500, size: 16, line: 26, textStyle: .body) }
    static var labelL: TypeStyle { TypeStyle(weight: 500, size: 15, line: 22, textStyle: .subheadline) }
    static var labelM: TypeStyle { TypeStyle(weight: 500, size: 13, line: 18, textStyle: .footnote) }
    static var caption: TypeStyle { TypeStyle(weight: 400, size: 12, line: 18, textStyle: .caption) }

    /// The styles by their name in design/tokens.json.
    static var byToken: [String: TypeStyle] {
        [
            "Display/Hero": displayHero,
            "Display/Live": displayLive,
            "Title/L": titleL,
            "Title/M": titleM,
            "Body/L": bodyL,
            "Body/M": bodyM,
            "Body/M Strong": bodyMStrong,
            "Label/L": labelL,
            "Label/M": labelM,
            "Caption": caption,
        ]
    }

    /// The line spacing of the style named as in design/tokens.json, before Dynamic Type; 0 for an unknown name.
    static func lineSpacing(_ token: String) -> CGFloat {
        byToken[token]?.lineSpacing ?? 0
    }
}

extension View {
    /// Sets `style`'s font and makes every line `style.line` high, both scaled with Dynamic Type: the spacing goes
    /// between the lines and half of it above the first and below the last, as Figma centres text in its line.
    func typeStyle(_ style: TypeStyle) -> some View {
        modifier(TypeStyleModifier(style: style))
    }
}

private struct TypeStyleModifier: ViewModifier {
    let style: TypeStyle
    @ScaledMetric private var spacing: CGFloat

    init(style: TypeStyle) {
        self.style = style
        _spacing = ScaledMetric(wrappedValue: style.lineSpacing, relativeTo: style.textStyle)
    }

    func body(content: Content) -> some View {
        content
            .font(style.font)
            .lineSpacing(spacing)
            .padding(.vertical, spacing / 2)
    }
}
