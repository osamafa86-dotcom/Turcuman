import SwiftUI
import TercumanCore

// Figma `Status` (9:72) and the idle hint of iOS 03 Ready (node 10:63).

/// How a status caption is drawn: in the colour of `speaker` (neutral when nil) after `icon` (none when nil).
struct CaptionLook: Equatable {
    let speaker: Who?
    let icon: String?

    /// The look of a caption of `kind` while `speaker` has the turn, as Figma draws it. Listening, translating and
    /// reading take the speaker's colour; paused, offline, ended, limit and idle stay neutral. The icon follows what
    /// the caption is: the microphone while listening, the speaker while reading, pause while paused, no connection
    /// while offline or ended; none while translating or idle. Chosen from the kind, never from the text.
    static func of(_ kind: CaptionKind?, speaker: Who?) -> CaptionLook {
        switch kind {
        case .listening: CaptionLook(speaker: speaker, icon: "mic")
        case .translating: CaptionLook(speaker: speaker, icon: nil)
        case .reading: CaptionLook(speaker: speaker, icon: "speaker")
        case .paused: CaptionLook(speaker: nil, icon: "pause")
        case .offline, .ended, .limit: CaptionLook(speaker: nil, icon: "wifi-off")
        case .idle, nil: CaptionLook(speaker: nil, icon: nil)
        }
    }
}

/// What the app is doing for a half: a 16 pt icon and the caption's title in Label/M, in the colour of the
/// speaker for the captions that belong to someone (`me/text`, `guest/text`), else `text/secondary`. A caption
/// with a body is the idle hint: the speaker's marker, the title in Title/L and the body in Body/M, centred. Nil
/// draws nothing. With `onTap` the caption is a button (the ended-connection caption starts a new session).
struct StatusCaptionView: View {
    private let caption: Caption?
    private let speaker: Who?
    private let onTap: (() -> Void)?
    @Environment(\.palette) private var palette

    init(caption: Caption?, speaker: Who?, onTap: (() -> Void)? = nil) {
        self.caption = caption
        self.speaker = speaker
        self.onTap = onTap
    }

    var body: some View {
        if let caption {
            if let onTap {
                Button(action: { onTap() }, label: { content(caption).contentShape(Rectangle()) })
                    .buttonStyle(StillButtonStyle())
            } else {
                content(caption)
            }
        }
    }

    @ViewBuilder private func content(_ caption: Caption) -> some View {
        if let hint = caption.body {
            VStack(spacing: Tokens.space[3]) {
                if let speaker {
                    SpeakerMarker(who: speaker, color: markerColor(speaker, palette), size: 16)
                }
                Text(caption.title)
                    .typeStyle(Typo.titleL)
                    .foregroundStyle(palette.textPrimary)
                Text(hint)
                    .typeStyle(Typo.bodyM)
                    .foregroundStyle(palette.textSecondary)
                    .padding(.horizontal, Tokens.space[7])
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
        } else {
            let look = CaptionLook.of(caption.kind, speaker: speaker)
            let color = lookColor(look.speaker)
            // 6 pt between the icon and the text (Figma).
            HStack(spacing: 6) {
                if let icon = look.icon {
                    Icon(icon, size: 16).foregroundStyle(color)
                }
                Text(caption.title)
                    .typeStyle(Typo.labelM)
                    .foregroundStyle(color)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func lookColor(_ who: Who?) -> Color {
        switch who {
        case .me: palette.meText
        case .guest: palette.guestText
        case nil: palette.textSecondary
        }
    }
}
