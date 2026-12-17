// The settings screen's voice sample (stage 2 of the voices): a short sentence played in the chosen voice.
import Foundation

/// The voice sample the settings screen plays when a voice is chosen: `guestText` in the guest's language, then
/// `mineText` in Arabic, on a fresh short-lived session, the kind the saved conversation's replay uses (`speak`, no
/// microphone, the 30 s age rule, the 60 s idle stop). Everything about the session and the player is the
/// `ReplayController`'s; this type only gives it the two lines.
///
/// - `play()` always starts from the beginning on a fresh session, so its `hello` carries the voice the settings hold
///   at that moment. A sample still playing or waiting stops first, and none of its audio is heard afterwards.
/// - An interruption (a call, Siri, another app taking the audio) ends the sample: its Arabic half is not played
///   afterwards.
/// - `shutDown()` stops the sample and closes its session; call it when the screen is left. It does nothing when
///   called again.
@MainActor public final class VoiceSample {
    private let replay: ReplayController

    /// `mineText` is the sample sentence in Arabic and `guestText` the same sentence in `guest`.
    public init(
        guest: Lang, mineText: String, guestText: String, newSession: @escaping SessionFactory, slot: SessionSlot,
        player: any Player, route: any AudioRoute, settings: any SettingsSource, scheduler: any Scheduler
    ) {
        replay = ReplayController(
            pair: LanguagePair(mine: .ar, guest: guest),
            exchanges: [
                SavedExchange(who: .me, source: mineText, target: guestText),
                SavedExchange(who: .guest, source: guestText, target: mineText),
            ],
            newSession: newSession, slot: slot, player: player, route: route, settings: settings, scheduler: scheduler
        )
    }

    /// Plays the sample from its start in the current settings' voice, on a fresh session: `guestText` in `guest`,
    /// then `mineText` in Arabic. A sample still playing or waiting stops first.
    public func play() {
        replay.shutDown()
        replay.replay(lines: [0, 1])
    }

    /// Stops the sample and closes its session; calling it again does nothing.
    public func shutDown() {
        replay.shutDown()
    }
}
