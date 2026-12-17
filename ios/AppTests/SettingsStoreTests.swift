import Foundation
import Observation
import os
import Testing
@testable import Tercuman
import TercumanCore

/// `SettingsStore` over a `UserDefaults` suite of the test's own.
@MainActor
struct SettingsStoreTests {
    @Test func aFreshInstallHasTheDefaultsAndAVersion4InstallIdInLowerCase() {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        let store = SettingsStore(defaults: scratch.defaults)
        #expect(store.current == Settings())
        #expect(store.installId.wholeMatch(of: /[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}/) != nil)
    }

    @Test func everyFieldSurvivesARoundTripAndTheInstallIdIsKept() {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        let store = SettingsStore(defaults: scratch.defaults)
        let changed = Settings(
            speak: false, voice: .womanClear, rate: 0.85, mode: .ptt, guest: .en, layoutHandheld: true, saveHistory: false,
            onboarded: true
        )
        store.update { $0 = changed }
        #expect(store.current == changed)
        let again = SettingsStore(defaults: scratch.defaults)
        #expect(again.current == changed)
        #expect(again.installId == store.installId)
    }

    @Test func legacyVoiceNamesReadAsTheirKinds() {
        for (kept, kind) in [("calm", Voice.manCalm), ("clear", .womanClear), ("woman-calm", .womanCalm)] {
            let scratch = ScratchDefaults()
            defer { scratch.remove() }
            scratch.defaults.set(kept, forKey: "settings.voice")
            let store = SettingsStore(defaults: scratch.defaults)
            #expect(store.current.voice == kind, "\(kept)")
            store.update { $0.rate = 1.15 }
            #expect(scratch.defaults.string(forKey: "settings.voice") == kind.rawValue, "written as its raw value")
        }
    }

    @Test func onChangeIsCalledOnceForAChangeAndNeverForAnUpdateThatChangesNothing() {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        let store = SettingsStore(defaults: scratch.defaults)
        var seen: [Settings] = []
        store.onChange = { seen.append($0) }
        store.update { $0.guest = .tr } // already Turkish
        #expect(seen.isEmpty)
        store.update { $0.onboarded = true }
        #expect(seen == [Settings(onboarded: true)])
    }

    @Test func currentIsObservable() {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        let store = SettingsStore(defaults: scratch.defaults)
        let changed = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking({ _ = store.current }, onChange: { changed.withLock { $0 = true } })
        store.update { $0.mode = .ptt }
        #expect(changed.withLock { $0 })
    }

    @Test func aStoredValueThatDoesNotDecodeReadsAsTheDefaultOfThatField() {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        let d = scratch.defaults
        d.set("loud", forKey: "settings.voice")
        d.set("fast", forKey: "settings.rate")
        d.set(7, forKey: "settings.mode")
        d.set("ar", forKey: "settings.guest") // the owner's own language is never the guest's
        d.set("maybe", forKey: "settings.speak")
        d.set(0, forKey: "settings.saveHistory") // a number, not a Boolean (read as one, it would be false)
        d.set(true, forKey: "settings.onboarded") // valid: kept
        d.set(true, forKey: "settings.layoutHandheld") // valid: kept
        let store = SettingsStore(defaults: d)
        #expect(store.current == Settings(layoutHandheld: true, onboarded: true))
    }

    @Test func aStoredRateIsReadAsTheNearestRateTheEngineTakes() {
        for (stored, read) in [(1.07, 1.0), (0.5, 0.85), (3.0, 1.15), (1.15, 1.15)] {
            let scratch = ScratchDefaults()
            defer { scratch.remove() }
            scratch.defaults.set(stored, forKey: "settings.rate")
            #expect(SettingsStore(defaults: scratch.defaults).current.rate == read, "for \(stored)")
        }
    }

    @Test func aRateThatIsNotAPositiveNumberReadsAsTheDefault() {
        for bad: Any in [0.0, -1.0, true, "fast"] {
            let scratch = ScratchDefaults()
            defer { scratch.remove() }
            scratch.defaults.set(bad, forKey: "settings.rate")
            #expect(SettingsStore(defaults: scratch.defaults).current.rate == 1.0, "for \(bad)")
        }
    }

    @Test func anInstallIdThatIsNotALowerCaseVersion4UUIDIsReplacedOnce() {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        scratch.defaults.set("not-an-id", forKey: "installId")
        let store = SettingsStore(defaults: scratch.defaults)
        #expect(store.installId != "not-an-id")
        #expect(SettingsStore.isInstallId(store.installId))
        #expect(SettingsStore(defaults: scratch.defaults).installId == store.installId)
        #expect(!SettingsStore.isInstallId("00000000-0000-4000-8000-00000000000A")) // upper case
        #expect(!SettingsStore.isInstallId("00000000-0000-1000-8000-000000000000")) // version 1
        #expect(SettingsStore.isInstallId("00000000-0000-4000-8000-000000000000"))
    }
}
