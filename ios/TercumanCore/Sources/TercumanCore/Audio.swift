// The audio the conversation talks to: the microphone, the player and the phone's audio route (spec section 5,
// "Recording"). The app implements these over AVFAudio; the conversation logic is tested with fakes.
import Foundation

/// What the speaker really did with an id: the engine's `playback` report (spec section 3). Ids are opaque:
/// utterance ids and replay ids are reported alike.
public enum PlaybackEvent: Equatable, Sendable {
    /// The first sample of the id has been presented.
    case started(String)
    /// Every sample of the id has been presented, or the id was silenced after it had started. Once per `started`.
    case ended(String)
}

/// An audio interruption: it pauses the session; when it ends, the session resumes unless the user had paused.
public enum AudioInterruption: Equatable, Sendable {
    /// Pause now. Either passing (a call, Siri): the route stays acquired and `ended` follows when it is over; or
    /// permanent (a headset came or went, media services were reset): the route is no longer acquired, lets go of
    /// the audio session itself once this report has been handled, and no `ended` follows; the user resumes.
    case began
    /// The passing interruption is over: resume. Only after a passing `began`.
    case ended
}

/// The microphone. Frames are 1280 bytes of PCM s16le mono 16 kHz, delivered to `onFrame` on the main actor in
/// order.
///
/// - `start` is false when there is no microphone to be had (no permission, or the engine would not start).
/// - `start` while already running replaces the frame handler and answers true, without starting a second engine.
/// - `stop` when not started does nothing.
/// - No `onFrame` call arrives after `stop()` has returned or after `onStopped` has been called, until the next
///   `start`: a frame still on its way to the main actor then is dropped.
@MainActor public protocol Mic: AnyObject {
    /// Called when a started microphone has stopped by itself and could not be started again (ruling I31): the
    /// microphone is gone until the next `start`. A microphone that recovers by itself (it rebuilds and restarts
    /// after a configuration change) does not call it; `stop()` does not call it.
    var onStopped: (@MainActor () -> Void)? { get set }
    func start(onFrame: @escaping @MainActor (Data) -> Void) -> Bool
    func stop()
}

/// Plays the engine's speech and reports what the speaker really did.
@MainActor public protocol Player: AnyObject {
    var onEvent: (@MainActor (PlaybackEvent) -> Void)? { get set }
    func handle(_ event: AudioEvent)
    /// Silences everything at once and forgets what was queued. Reports `ended` for the id that had been reported
    /// `started` and not yet `ended`, if there is one, and nothing otherwise.
    func stopAll()
}

/// The phone's audio for a conversation.
///
/// Contract: `acquire()` when the session starts or resumes; `release()` when the session stops for its own
/// reasons (the user paused, the screen is hidden, the conversation is closed). Never `release()` because of an
/// interruption: after a passing `began` the route must stay acquired to see `ended`, and after a permanent one it
/// lets go of itself (it is no longer acquired when `began` is reported). Resuming is always `acquire()`.
/// `release()` when not acquired does nothing. Acquisitions are not counted: `acquire()` called again while the route
/// is held changes nothing about holding it (it only activates afresh), and one `release()` lets go however many times
/// `acquire()` was called, as `RouteRules` does; the replay screen relies on this when a tap acquires afresh on an
/// open session.
@MainActor public protocol AudioRoute: AnyObject {
    /// Called only while acquired.
    var onInterruption: (@MainActor (AudioInterruption) -> Void)? { get set }
    /// Readies the phone's audio for a conversation (play and record, voice chat, the loudspeaker by default,
    /// Bluetooth allowed) and activates it; calling it while acquired does so afresh. False if the system refuses;
    /// nothing more is changed then.
    func acquire() -> Bool
    /// Deactivates what `acquire()` activated.
    func release()
}
