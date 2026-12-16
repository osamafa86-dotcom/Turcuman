import Foundation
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

    @Test func readexProIsRegistered() {
        #expect(UIFont(name: "ReadexPro-Regular", size: 16) != nil)
    }

    @Test func theThreeWeightsAreThreeDifferentFonts() throws {
        var fonts: [UIFont] = []
        for weight in [400, 500, 600] {
            let style = TypeStyle(weight: weight, size: 32, line: 40)
            fonts.append(try #require(style.uiFont, "no font at weight \(weight)"))
        }
        #expect(Set(fonts.map(\.fontName)).count == 3, "\(fonts.map(\.fontName))")
        #expect(Set(fonts.map(\.familyName)) == ["Readex Pro"])
        // Heavier is darker: the same Arabic and Latin line covers strictly more pixels at each step.
        let ink = fonts.map { inkCoverage("حديث واحد Speak 0532", font: $0) }
        #expect(ink[0] < ink[1] && ink[1] < ink[2], "ink per weight: \(ink)")
    }

    @Test func everyDesignIconResolvesToAnImage() throws {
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
