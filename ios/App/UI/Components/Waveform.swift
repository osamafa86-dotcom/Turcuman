import SwiftUI
import TercumanCore

// Figma `Waveform` (instance 13:908 in 10 Handheld, 402×112): an instance of `Seam` (6:308) with its button hidden,
// its bars at the heights of the speaking states in guest/solid.

/// The bars behind the handheld listen button, as wide as its parent and 112 pt high. While `speaker` is heard or
/// spoken they stand at the heights of the seam's speaking states in that person's solid colour (`me/solid`,
/// `guest/solid`); with no speaker they rest flat, 3 pt dots in `text/tertiary`, as the seam's Idle state. Colours
/// follow the surrounding palette. A picture: hidden from a screen reader.
struct Waveform: View {
    private let speaker: Who?
    @Environment(\.palette) private var palette

    init(speaker: Who?) {
        self.speaker = speaker
    }

    var body: some View {
        SeamBars(state: state)
            .fill(color)
            .frame(maxWidth: .infinity)
            .frame(height: 112)
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityHidden(true)
    }

    private var state: SeamState {
        switch speaker {
        case .me: .me
        case .guest: .guest
        case nil: .idle
        }
    }

    private var color: Color {
        switch speaker {
        case .me: palette.meSolid
        case .guest: palette.guestSolid
        case nil: palette.textTertiary
        }
    }
}
