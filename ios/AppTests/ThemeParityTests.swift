import CoreText
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Tercuman

/// Every value typed in App/UI/Theme is checked here against the bundled design/tokens.json and against
/// design/icons/ in the repository. The checks walk the file, so a token added to it fails here until Swift has it.
@MainActor
struct ThemeParityTests {
    @Test func tokenFileHasTheShapeTheThemeCovers() throws {
        let tokens = try bundledTokens()
        #expect(Set(tokens.keys) == ["color", "space", "radius", "type"])
        for (name, modes) in try colorTokens() {
            #expect(Set(modes.keys) == ["porcelain", "ink"], "colour \(name)")
        }
        for (name, fields) in try typeTokens() {
            #expect(Set(fields.keys) == ["weight", "size", "line"], "type style \(name)")
        }
    }

    @Test func everyColourTokenEqualsThePaletteInBothModes() throws {
        let colors = try colorTokens()
        #expect(colors.count == 20)
        for (name, modes) in colors {
            #expect(Palette.of(.porcelain).hex(name) == modes["porcelain"], "\(name) porcelain")
            #expect(Palette.of(.ink).hex(name) == modes["ink"], "\(name) ink")
        }
        #expect(Palette.tokenNames == Set(colors.keys))
    }

    @Test func spaceScaleEqualsTokens() throws {
        let space = try #require(try bundledTokens()["space"] as? [Double])
        #expect(Tokens.space == space.map { CGFloat($0) })
    }

    @Test func radiusScaleEqualsTokens() throws {
        let radius = try #require(try bundledTokens()["radius"] as? [String: Double])
        #expect(Tokens.radius == radius.mapValues { CGFloat($0) })
    }

    /// Every radius name the components use is a token of the file, with its value.
    @Test func everyRadiusNameIsAToken() throws {
        let radius = try #require(try bundledTokens()["radius"] as? [String: Double])
        #expect(Set(Tokens.Radius.allCases.map(\.rawValue)) == Set(radius.keys))
        for token in Tokens.Radius.allCases {
            #expect(Double(Tokens.corner(token)) == radius[token.rawValue], "radius \(token.rawValue)")
        }
    }

    @Test func typeStylesEqualTokens() throws {
        let types = try typeTokens()
        #expect(types.count == 10)
        #expect(Set(Typo.byToken.keys) == Set(types.keys))
        for (name, fields) in types {
            let style = try #require(Typo.byToken[name], "no style \(name)")
            #expect(Double(style.weight) == fields["weight"], "\(name) weight")
            #expect(Double(style.size) == fields["size"], "\(name) size")
            #expect(Double(style.line) == fields["line"], "\(name) line")
        }
        // Each named style is the one its token names.
        let named: [String: TypeStyle] = [
            "Display/Hero": Typo.displayHero, "Display/Live": Typo.displayLive, "Title/L": Typo.titleL,
            "Title/M": Typo.titleM, "Body/L": Typo.bodyL, "Body/M": Typo.bodyM, "Body/M Strong": Typo.bodyMStrong,
            "Label/L": Typo.labelL, "Label/M": Typo.labelM, "Caption": Typo.caption,
        ]
        #expect(named == Typo.byToken)
    }

    @Test func lineSpacingIsTheLineMinusTheFontsOwnLineHeight() throws {
        for name in try typeTokens().keys {
            let style = try #require(Typo.byToken[name], "no style \(name)")
            let font = try #require(UIFont(name: style.fontName, size: style.size), "\(name): no font")
            let expected = style.line - font.lineHeight
            #expect(abs(Typo.lineSpacing(name) - expected) < 0.001, "\(name)")
            #expect(Typo.lineSpacing(name) > 0, "\(name): the font's own line is taller than the token's")
        }
    }

    /// Measured, not recomputed: each style drawn through `.typeStyle` at the default text size is `line` high for
    /// one line and 3 × `line` for three. Tolerance: one device pixel (1/3 pt on this 3x simulator) per line plus
    /// one for the total. SwiftUI rounds each line of the font up to the pixel grid (Body/L's 22.5 pt line is
    /// drawn 22.67 pt), so three Body/L lines measure 91 pt against 90; without the modifier's padding every style
    /// is off by 1.7 to 9 pt.
    @Test func renderedLinesAreTheTokensLineHeight() throws {
        for (name, fields) in try typeTokens() {
            let style = try #require(Typo.byToken[name], "no style \(name)")
            let line = try CGFloat(#require(fields["line"]))
            let one = renderedHeight("Ag حديث 12", style: style)
            let three = renderedHeight("Ag حديث 12\nAg\nحديث", style: style)
            let pixel: CGFloat = 1.0 / 3
            #expect(abs(one - line) <= 2 * pixel + 0.001, "\(name): one line is \(one) pt, the token says \(line)")
            #expect(
                abs(three - 3 * line) <= 4 * pixel + 0.001,
                "\(name): three lines are \(three) pt, the token says \(3 * line)")
        }
    }

    @Test func readexProIsRegistered() {
        #expect(UIFont(name: "ReadexPro-Regular", size: 16) != nil)
    }

    /// Every weight in tokens.json resolves to the font the variable file draws at that `wght`, each a different font,
    /// and a weight with no instance resolves to no font (it must not fall back to Regular unseen).
    @Test func everyWeightInTokensIsTheFontOfThatWeight() throws {
        let weights = try Set(typeTokens().values.compactMap { $0["weight"] }).map { Int($0) }.sorted()
        #expect(!weights.isEmpty)
        var ink: [Int] = []
        for weight in weights {
            let font = try #require(TypeStyle(weight: weight, size: 32, line: 40).uiFont, "no font at weight \(weight)")
            let reference = fontAtVariation(weight, size: 32)
            #expect(font.fontName == reference.fontName, "weight \(weight): \(font.fontName), not \(reference.fontName)")
            #expect(font.familyName == "Readex Pro", "weight \(weight)")
            let sample = "حديث واحد Speak 0532"
            #expect(inkCoverage(sample, font: font) == inkCoverage(sample, font: reference), "weight \(weight)")
            ink.append(inkCoverage(sample, font: font))
        }
        // Heavier is darker: the same Arabic and Latin line covers strictly more pixels at each step.
        #expect(zip(ink, ink.dropFirst()).allSatisfy { $0 < $1 }, "ink per weight \(weights): \(ink)")
        #expect(TypeStyle(weight: 450, size: 32, line: 40).uiFont == nil, "an unknown weight resolved a font")
    }

    @Test func everyDesignIconResolvesToAnImage() throws {
        // The list is read from design/icons/ in the repository checkout, at the path this file had when it was
        // compiled (`designIconNames`), not from the app bundle. That works because the tests run in the iOS
        // simulator, whose processes see the Mac's own file system, on the machine that built them from that
        // checkout. On a real iPhone the path does not exist and this test would fail.
        let names = try designIconNames()
        #expect(names.count == 25)
        for name in names {
            #expect(UIImage(named: name, in: .main, with: nil) != nil, "no image named \(name)")
        }
    }
}

/// The names of the SVG files in design/icons/ of the repository, without `.svg`, sorted. The tests run on the
/// machine that holds the checkout, so the directory is found from this file's path.
func designIconNames() throws -> [String] {
    let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // AppTests
        .deletingLastPathComponent()  // ios
        .deletingLastPathComponent()  // the repository
        .appendingPathComponent("design/icons")
    return try FileManager.default.contentsOfDirectory(atPath: directory.path)
        .filter { $0.hasSuffix(".svg") }
        .map { String($0.dropLast(4)) }
        .sorted()
}

private func bundledTokens() throws -> [String: Any] {
    let url = try #require(Bundle.main.url(forResource: "tokens", withExtension: "json"))
    return try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
}

private func colorTokens() throws -> [String: [String: String]] {
    try #require(try bundledTokens()["color"] as? [String: [String: String]])
}

private func typeTokens() throws -> [String: [String: Double]] {
    try #require(try bundledTokens()["type"] as? [String: [String: Double]])
}

/// The height SwiftUI gives `text` in `style` at the default text size, 360 pt wide.
@MainActor
private func renderedHeight(_ text: String, style: TypeStyle) -> CGFloat {
    let view = Text(verbatim: text)
        .typeStyle(style)
        .environment(\.dynamicTypeSize, .large)
    let controller = UIHostingController(rootView: view)
    return controller.sizeThatFits(in: CGSize(width: 360, height: CGFloat.greatestFiniteMagnitude)).height
}

/// Readex Pro with its `wght` axis set to `weight` through the font descriptor: an independent way to the font of
/// that weight.
private func fontAtVariation(_ weight: Int, size: CGFloat) -> UIFont {
    let variation = UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)
    let wght = 0x7767_6874  // the four letters "wght"
    let descriptor = UIFontDescriptor(fontAttributes: [.name: "ReadexPro-Regular", variation: [wght: weight]])
    return UIFont(descriptor: descriptor, size: size)
}

/// The number of pixels darker than mid-grey when `text` is drawn black on white in `font`.
@MainActor
private func inkCoverage(_ text: String, font: UIFont) -> Int {
    let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.black])
    let size = attributed.size()
    let width = Int(size.width.rounded(.up)), height = Int(size.height.rounded(.up))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
        UIColor.white.setFill()
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        attributed.draw(at: .zero)
    }
    guard let cgImage = image.cgImage else { return 0 }
    var pixels = [UInt8](repeating: 0, count: width * height)
    let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
        guard let gray = CGContext(
            data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return false }
        gray.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }
    return drawn ? pixels.filter { $0 < 128 }.count : 0
}
