// The app's object graph, written by hand, built once at launch.
import Foundation
import os
import TercumanCore
import UIKit

/// Everything the screens share, built once by `TercumanApp` (through `AppLaunch`) and kept for the app's life.
///
/// One of each: the strings, the settings, the history, the session slot, the microphone, the player and the audio
/// route (ruling I37: the conversation and every saved-conversation screen get the same slot, player and route; whoever
/// takes the slot sets the player's and the route's listeners, never the container), a way to build a session client,
/// and the conversation's model. The container holds no rule of its own.
@MainActor final class AppContainer {
    let strings: Strings
    let settings: SettingsStore
    /// The saved conversations: on this phone (`SwiftDataHistoryStore`) in the app, in memory when that store cannot
    /// be opened (`onDeviceHistory`).
    let history: any HistoryStore
    let slot: SessionSlot
    let mic: any Mic
    let player: any Player
    let route: any AudioRoute
    /// The time the session clients and the player run on.
    let scheduler: any Scheduler
    /// `X-Install-Id` of every connection.
    var installId: String { settings.installId }
    /// Builds a session client whose connections go to this build's engine with this install's id; in debug builds it
    /// logs the numbers of each `timing` message.
    let newSession: SessionFactory
    let conversation: ConversationModel

    /// The graph over fakes or real objects alike: `newTransport` makes one connection for an install id; `mic` and
    /// `sink` are one object in the app (one engine, so the echo canceller hears what is played).
    init(
        strings: Strings, defaults: UserDefaults, history: any HistoryStore = MemoryHistoryStore(),
        mic: any Mic, sink: any PCMSink, route: any AudioRoute,
        newTransport: @escaping @MainActor (_ installId: String) -> any Transport,
        scheduler: any Scheduler = ClockScheduler(), clock: @escaping @MainActor () -> Date = { Date() },
        aroundHidden: @escaping @MainActor (_ work: () -> Void) -> Void = { ConversationModel.inBackgroundTask($0) },
        keepAwake: @escaping @MainActor (Bool) -> Void = ConversationModel.keepPhoneAwake
    ) {
        let settings = SettingsStore(defaults: defaults)
        let player = PCMPlayer(sink: sink, scheduler: scheduler)
        let slot = SessionSlot()
        let installId = settings.installId
        let newSession: SessionFactory = { hello, pair, initial in
            SessionClient(
                newTransport: { newTransport(installId) }, hello: hello, pair: pair, initial: initial,
                scheduler: scheduler, onTiming: Log.timing
            )
        }
        self.strings = strings
        self.settings = settings
        self.history = history
        self.slot = slot
        self.mic = mic
        self.player = player
        self.route = route
        self.scheduler = scheduler
        self.newSession = newSession
        conversation = ConversationModel(
            controller: ConversationController(
                newSession: newSession, slot: slot, mic: mic, player: player, route: route, settings: settings,
                history: history, strings: strings, clock: clock, onUndecoded: Log.undecoded
            ),
            aroundHidden: aroundHidden, keepAwake: keepAwake
        )
    }

    /// The app's graph: the bundled strings, `UserDefaults.standard`, the phone's audio, and connections to the engine
    /// of the build values `EngineHost`, `EnginePath` and `AppToken`.
    static func live(bundle: Bundle = .main) -> AppContainer {
        let strings: Strings
        do {
            strings = try bundledStrings(bundle)
        } catch {
            fatalError("design/strings.json is not in the app bundle or cannot be read")
        }
        let engine = EngineConfig(info: bundle.infoDictionary ?? [:])
        if engine.url == nil { Log.noAddress() }
        let audio = AudioEngine()
        return AppContainer(
            strings: strings, defaults: .standard, history: onDeviceHistory(), mic: audio, sink: audio,
            route: AudioSessionController(),
            newTransport: { installId in
                URLSessionTransport(url: engine.url, token: engine.token, installId: installId)
            }
        )
    }

    /// The history on this phone (`SwiftDataHistoryStore.onDevice()`, given by `open`), or, when it cannot be opened,
    /// a store in memory, on purpose: translation works even when history cannot. A debug build logs that it happened
    /// (the operation and the error's type and code only).
    static func onDeviceHistory(
        _ open: () throws -> any HistoryStore = { try SwiftDataHistoryStore.onDevice() }
    ) -> any HistoryStore {
        do {
            return try open()
        } catch {
            StoreFailure.log("history.openStore", error)
            return MemoryHistoryStore()
        }
    }

    /// The one reader of the bundled `strings.json`.
    static func bundledStrings(_ bundle: Bundle = .main) throws -> Strings {
        guard let url = bundle.url(forResource: "strings", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try Strings(json: Data(contentsOf: url))
    }
}

/// The engine's address and the app token, from the Info.plist values `EngineHost`, `EnginePath` and `AppToken`
/// (Task 1: the host and token come from the git-ignored `Secrets.xcconfig`). Neither is ever logged.
struct EngineConfig: Sendable {
    /// Nil when the build has no usable host: every connection then ends at once (`URLSessionTransport`).
    let url: URL?
    let token: String

    init(info: [String: Any]) {
        url = EngineAddress.url(
            host: info["EngineHost"] as? String ?? "", path: info["EnginePath"] as? String ?? ""
        )
        token = info["AppToken"] as? String ?? ""
    }
}

/// Printing, dumping or reflecting the configuration shows only whether each value is set: never the token (nor the
/// address).
extension EngineConfig: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String {
        "EngineConfig(url: \(url == nil ? "not set" : "set"), token: \(token.isEmpty ? "not set" : "redacted"))"
    }

    var debugDescription: String { description }

    var customMirror: Mirror {
        Mirror(self, children: [
            "url": url == nil ? "not set" : "set", "token": token.isEmpty ? "not set" : "redacted",
        ], displayStyle: .struct)
    }
}

/// Whether this process builds the app's graph: not when the app is the host of the unit tests, so hosted tests run
/// with no session, no microphone and no audio session.
@MainActor enum AppLaunch {
    /// The container of this process: built by the first `start()` unless the app hosts the unit tests.
    private(set) static var container: AppContainer?

    /// True when the app was started as the host of the unit tests (XCTest sets `XCTestConfigurationFilePath`).
    nonisolated static func isHostingTests(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil
    }

    /// The container, built the first time unless hosting the tests.
    static func start() -> AppContainer? {
        if let container { return container }
        guard !isHostingTests() else { return nil }
        let built = AppContainer.live()
        container = built
        return built
    }
}

/// Debug builds only, and numbers only: never text, addresses or the token.
private enum Log {
    #if DEBUG
    private static let subsystem = "org.emdatra.tercuman"
    private static let timingLog = Logger(subsystem: subsystem, category: "timing")
    private static let wireLog = Logger(subsystem: subsystem, category: "wire")
    private static let configLog = Logger(subsystem: subsystem, category: "config")
    #endif

    /// The numbers of a `timing` message (not its id).
    @MainActor static func timing(_ msg: ServerMsg) {
        #if DEBUG
        guard case let .timing(_, endpointMs, finalMs, firstTextMs, firstAudioMs) = msg else { return }
        let firstAudio = firstAudioMs.map { String($0) } ?? "none"
        timingLog.debug(
            "endpoint=\(endpointMs, privacy: .public) final=\(finalMs, privacy: .public) firstText=\(firstTextMs, privacy: .public) firstAudio=\(firstAudio, privacy: .public)"
        )
        #endif
    }

    /// The count of server messages that could not be decoded, each time it grows.
    @MainActor static func undecoded(_ count: Int) {
        #if DEBUG
        wireLog.debug("undecodable messages: \(count, privacy: .public)")
        #endif
    }

    static func noAddress() {
        #if DEBUG
        configLog.warning("EngineHost is not set: every connection ends at once")
        #endif
    }
}
