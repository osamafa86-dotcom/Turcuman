// iOS 13 Settings (spec section 5, "Controls" and "History"; Figma `Segmented` 6:68).
import Foundation
import Observation
import SwiftUI
import TercumanCore

/// A setting chosen in a sheet of its own.
enum SettingsChoice: Equatable {
    case voice, rate
}

/// What the settings screen shows and does: every change goes through the settings source (`update`), which keeps it
/// and tells the conversation; "delete all" asks first and deletes only on confirmation.
@MainActor @Observable final class SettingsPanel {
    /// The settings as last written or read.
    private(set) var current: Settings
    /// The open choice sheet, if any.
    var choosing: SettingsChoice?
    /// Whether the delete-all confirmation is open.
    var confirmingDeleteAll = false

    /// Whether a choice sheet is open; setting it false closes it.
    var isChoosing: Bool {
        get { choosing != nil }
        set { if !newValue { choosing = nil } }
    }

    private let settings: any SettingsSource
    private let history: any HistoryStore
    private let playSample: @MainActor () -> Void

    /// The voices, by their string keys.
    static let voices: [(value: Voice, key: String)] = [
        (.womanCalm, "settings.voice.womanCalm"), (.womanClear, "settings.voice.womanClear"),
        (.manCalm, "settings.voice.manCalm"), (.manClear, "settings.voice.manClear"),
    ]
    /// The speech rates the engine takes (`Settings.rates`, slow to fast), by their string keys.
    static let rates: [(value: Double, key: String)] = zip(
        Settings.rates, ["settings.rate.slow", "settings.rate.normal", "settings.rate.fast"]
    ).map { (value: $0, key: $1) }

    /// `playSample` plays the voice sample; it is called each time a voice is chosen.
    init(settings: any SettingsSource, history: any HistoryStore, playSample: @escaping @MainActor () -> Void = {}) {
        self.settings = settings
        self.history = history
        self.playSample = playSample
        current = settings.current
    }

    /// The key of the rate nearest to the current one (`Settings.snappedRate`, the rule the settings store reads by).
    var rateKey: String {
        let rate = Settings.snappedRate(current.rate)
        return Self.rates.first { $0.value == rate }?.key ?? "settings.rate.normal"
    }

    var voiceKey: String {
        Self.voices.first { $0.value == current.voice }?.key ?? "settings.voice.manCalm"
    }

    func toggleSpeak() { write { $0.speak.toggle() } }

    func toggleSaveHistory() { write { $0.saveHistory.toggle() } }

    func setMode(_ mode: ListenMode) { write { $0.mode = mode } }

    /// Writes the voice and plays its sample. The sheet stays open, so the owner can hear one voice after another;
    /// choosing the voice already chosen plays the sample again.
    func setVoice(_ voice: Voice) {
        write { $0.voice = voice }
        playSample()
    }

    /// Writes the rate and closes its sheet.
    func setRate(_ rate: Double) {
        write { $0.rate = rate }
        choosing = nil
    }

    func askDeleteAll() { confirmingDeleteAll = true }

    func cancelDeleteAll() { confirmingDeleteAll = false }

    /// Deletes every saved conversation and closes the confirmation. When the store fails, the confirmation stays open
    /// (nothing was deleted, and the screen does not say otherwise) and the failure is logged in debug builds.
    func confirmDeleteAll() {
        do {
            try history.deleteAll()
        } catch {
            StoreFailure.log("history.deleteAll", error)
            return
        }
        confirmingDeleteAll = false
    }

    private func write(_ change: (inout Settings) -> Void) {
        settings.update(change)
        current = settings.current
    }
}

/// iOS 13 Settings. The way back and the title; `settings.voice`: speaking the translation (a switch), the voice and
/// the rate (each a row with its current value that opens a sheet of the choices, the chosen one checked; choosing a
/// rate writes it and closes the sheet, choosing a voice writes it, plays its sample and leaves the sheet open);
/// `settings.listening`: the mode as a segmented control with its hint;
/// `settings.conversations`: saving (a switch) and deleting all, which asks first in a sheet. Each row writes through
/// the settings source. In the mode of the system appearance, right to left.
struct SettingsScreen: View {
    @State private var panel: SettingsPanel
    private let strings: Strings
    private let onBack: () -> Void

    /// `history` is the store "delete all" empties; `playSample` plays the voice sample when a voice is chosen.
    init(
        settings: any SettingsSource, history: any HistoryStore, strings: Strings, onBack: @escaping () -> Void,
        playSample: @escaping @MainActor () -> Void = {}
    ) {
        self.init(
            panel: SettingsPanel(settings: settings, history: history, playSample: playSample), strings: strings,
            onBack: onBack)
    }

    /// The screen over a panel made by the caller (tests and snapshots open its sheets).
    init(panel: SettingsPanel, strings: Strings, onBack: @escaping () -> Void) {
        _panel = State(initialValue: panel)
        self.strings = strings
        self.onBack = onBack
    }

    var body: some View {
        SettingsContent(panel: panel, strings: strings, onBack: onBack)
            .environment(\.layoutDirection, .rightToLeft)
            .systemThemeScope()
    }
}

/// The screen inside its theme.
private struct SettingsContent: View {
    @Bindable var panel: SettingsPanel
    let strings: Strings
    let onBack: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        let s = panel.current
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ScreenHeader(title: text("settings.title"), backLabel: text("a11y.back"), onBack: onBack)
                    VStack(alignment: .leading, spacing: 0) {
                        SectionHeader(text("settings.voice"))
                            .padding(.top, Tokens.space[6])
                        SettingRow(label: text("settings.speak"), accessory: .toggle(s.speak)) { panel.toggleSpeak() }
                        SettingRow(label: text("settings.voiceKind"), accessory: .value(text(panel.voiceKey))) {
                            panel.choosing = .voice
                        }
                        SettingRow(label: text("settings.rate"), accessory: .value(text(panel.rateKey))) {
                            panel.choosing = .rate
                        }
                        SectionHeader(text("settings.listening"))
                            .padding(.top, Tokens.space[6])
                        Text(text("settings.mode"))
                            .typeStyle(Typo.bodyM)
                            .foregroundStyle(palette.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, Tokens.space[3])
                        Segmented(
                            options: [
                                SegmentedOption(value: ListenMode.auto, label: text("settings.mode.auto")),
                                SegmentedOption(value: ListenMode.ptt, label: text("settings.mode.ptt")),
                            ],
                            selection: s.mode,
                            onSelect: { panel.setMode($0) }
                        )
                        .padding(.top, Tokens.space[3])
                        Text(text("settings.mode.hint"))
                            .typeStyle(Typo.caption)
                            .foregroundStyle(palette.textTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, Tokens.space[3])
                        SectionHeader(text("settings.conversations"))
                            .padding(.top, Tokens.space[6])
                        SettingRow(label: text("settings.save"), accessory: .toggle(s.saveHistory)) {
                            panel.toggleSaveHistory()
                        }
                        SettingRow(label: text("settings.deleteAll"), danger: true) { panel.askDeleteAll() }
                    }
                    .padding(.horizontal, Tokens.space[6])
                    .padding(.bottom, Tokens.space[6])
                }
            }
            HalfSheet(isPresented: $panel.isChoosing, closeLabel: text("a11y.close")) {
                choices
            }
            .ignoresSafeArea()
            HalfSheet(isPresented: $panel.confirmingDeleteAll, closeLabel: text("a11y.close")) {
                confirmation
            }
            .ignoresSafeArea()
        }
        .background(palette.surfaceBase.ignoresSafeArea())
    }

    /// The choices of the open sheet: its setting's name, then one row per choice.
    @ViewBuilder private var choices: some View {
        switch panel.choosing {
        case .voice:
            choiceList(title: text("settings.voiceKind")) {
                ForEach(SettingsPanel.voices, id: \.key) { voice in
                    LanguageRow(name: text(voice.key), selected: voice.key == panel.voiceKey) {
                        panel.setVoice(voice.value)
                    }
                }
            }
        case .rate:
            choiceList(title: text("settings.rate")) {
                ForEach(SettingsPanel.rates, id: \.key) { rate in
                    LanguageRow(name: text(rate.key), selected: rate.key == panel.rateKey) {
                        panel.setRate(rate.value)
                    }
                }
            }
        case nil:
            EmptyView()
        }
    }

    private func choiceList<Rows: View>(title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .typeStyle(Typo.titleM)
                .foregroundStyle(palette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            rows()
        }
    }

    /// Delete all: the question, what it does, then confirm and cancel.
    private var confirmation: some View {
        VStack(spacing: Tokens.space[5]) {
            VStack(spacing: Tokens.space[2]) {
                Text(text("settings.deleteAll.title"))
                    .typeStyle(Typo.titleL)
                    .foregroundStyle(palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(text("settings.deleteAll.body"))
                    .typeStyle(Typo.bodyM)
                    .foregroundStyle(palette.textSecondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            VStack(spacing: Tokens.space[2]) {
                PrimaryButton(label: text("settings.deleteAll.confirm"), fullWidth: true) { panel.confirmDeleteAll() }
                QuietButton(label: text("settings.deleteAll.cancel"), fullWidth: true) { panel.cancelDeleteAll() }
            }
        }
    }

    private func text(_ key: String) -> String {
        strings.get(key, .ar)
    }
}
