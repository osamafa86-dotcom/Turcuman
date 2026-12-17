import SwiftUI
import UIKit

// The values of design/tokens.json (spec §6). ThemeParityTests holds every value here equal to the bundled file.

/// Porcelain is the light mode, Ink the dark one. A half of the conversation takes its mode from here, never from
/// the system colour scheme.
enum Mode: CaseIterable {
    case porcelain, ink
}

/// One colour per colour token of design/tokens.json: `surface/base` is `surfaceBase`, `text/on-inverse` is
/// `textOnInverse`, and so on.
struct Palette {
    let surfaceBase: Color
    let surfaceRaised: Color
    let surfaceSunken: Color
    let surfaceInverse: Color
    let textPrimary: Color
    let textSecondary: Color
    let textTertiary: Color
    let textOnInverse: Color
    let textOnAccent: Color
    let borderSubtle: Color
    let borderStrong: Color
    let meSolid: Color
    let meText: Color
    let meSoft: Color
    let guestSolid: Color
    let guestText: Color
    let guestSoft: Color
    let flagSolid: Color
    let flagText: Color
    let flagSoft: Color

    static func of(_ mode: Mode) -> Palette {
        switch mode {
        case .porcelain:
            Palette(
                surfaceBase: rgb(0xF4F1E9),
                surfaceRaised: rgb(0xFFFFFF),
                surfaceSunken: rgb(0xE9E4D8),
                surfaceInverse: rgb(0x0B1423),
                textPrimary: rgb(0x0B1423),
                textSecondary: rgb(0x4B576E),
                textTertiary: rgb(0x7E8798),
                textOnInverse: rgb(0xF4F1E9),
                textOnAccent: rgb(0xFFFFFF),
                borderSubtle: rgb(0xDCD6C8),
                borderStrong: rgb(0x0B1423),
                meSolid: rgb(0xE4472B),
                meText: rgb(0xC2371E),
                meSoft: rgb(0xFADFD8),
                guestSolid: rgb(0x0FA596),
                guestText: rgb(0x0A7A70),
                guestSoft: rgb(0xD5EEEA),
                flagSolid: rgb(0xD8901F),
                flagText: rgb(0x8F5C07),
                flagSoft: rgb(0xF8E9CC)
            )
        case .ink:
            Palette(
                surfaceBase: rgb(0x0B1423),
                surfaceRaised: rgb(0x142038),
                surfaceSunken: rgb(0x070D18),
                surfaceInverse: rgb(0xF4F1E9),
                textPrimary: rgb(0xF4F1E9),
                textSecondary: rgb(0xA5AFC2),
                textTertiary: rgb(0x647089),
                textOnInverse: rgb(0x0B1423),
                textOnAccent: rgb(0x0B1423),
                borderSubtle: rgb(0x1E2B45),
                borderStrong: rgb(0xF4F1E9),
                meSolid: rgb(0xFF6A4D),
                meText: rgb(0xFF8A72),
                meSoft: rgb(0x3B1C19),
                guestSolid: rgb(0x2FD0BD),
                guestText: rgb(0x5CDCCB),
                guestSoft: rgb(0x0E2E33),
                flagSolid: rgb(0xF2B54E),
                flagText: rgb(0xF5C674),
                flagSoft: rgb(0x3A2B0D)
            )
        }
    }

    /// The token names a palette covers, as written in design/tokens.json.
    static var tokenNames: Set<String> { Set(of(.porcelain).byToken.keys) }

    /// The colour of the token named as in design/tokens.json (`"me/solid"`), as `#RRGGBB` in upper case. A name
    /// the palette does not have gives a text that is not a colour, so a parity check fails on it.
    func hex(_ token: String) -> String {
        guard let value = color(token) else { return "no colour named \(token)" }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(value).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func byte(_ component: CGFloat) -> Int { Int((component * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    /// The colour of the token named as in design/tokens.json; nil for a name the palette does not have.
    func color(_ token: String) -> Color? {
        byToken[token]
    }

    private var byToken: [String: Color] {
        [
            "surface/base": surfaceBase,
            "surface/raised": surfaceRaised,
            "surface/sunken": surfaceSunken,
            "surface/inverse": surfaceInverse,
            "text/primary": textPrimary,
            "text/secondary": textSecondary,
            "text/tertiary": textTertiary,
            "text/on-inverse": textOnInverse,
            "text/on-accent": textOnAccent,
            "border/subtle": borderSubtle,
            "border/strong": borderStrong,
            "me/solid": meSolid,
            "me/text": meText,
            "me/soft": meSoft,
            "guest/solid": guestSolid,
            "guest/text": guestText,
            "guest/soft": guestSoft,
            "flag/solid": flagSolid,
            "flag/text": flagText,
            "flag/soft": flagSoft,
        ]
    }

    private static func rgb(_ value: UInt32) -> Color {
        Color(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

enum Tokens {
    /// The spacing scale in points, smallest first: `space[4]` is 16.
    static let space: [CGFloat] = [2, 4, 8, 12, 16, 20, 24, 32, 40, 48]

    /// Corner radii in points by token name: "8", "12", "16", "20", "28", "full".
    static let radius: [String: CGFloat] = [
        "8": 8,
        "12": 12,
        "16": 16,
        "20": 20,
        "28": 28,
        "full": 999,
    ]

    /// The names of the radius tokens of design/tokens.json.
    enum Radius: String, CaseIterable {
        case r8 = "8", r12 = "12", r16 = "16", r20 = "20", r28 = "28", full
    }

    /// The corner radius of `token`. Never a fallback: a name missing from `radius` stops the app, and
    /// ThemeParityTests holds every case equal to the bundled file.
    static func corner(_ token: Radius) -> CGFloat {
        guard let value = radius[token.rawValue] else {
            preconditionFailure("no radius token \(token.rawValue)")
        }
        return value
    }
}
