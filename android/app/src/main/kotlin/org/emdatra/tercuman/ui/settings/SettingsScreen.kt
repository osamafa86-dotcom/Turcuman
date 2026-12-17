package org.emdatra.tercuman.ui.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.window.Dialog
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.launch
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.ListenMode
import org.emdatra.tercuman.core.SpeechRate
import org.emdatra.tercuman.core.Voice
import org.emdatra.tercuman.data.HistoryStore
import org.emdatra.tercuman.data.Settings
import org.emdatra.tercuman.data.SettingsStore
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.components.LanguageRow
import org.emdatra.tercuman.ui.components.PrimaryButton
import org.emdatra.tercuman.ui.components.QuietButton
import org.emdatra.tercuman.ui.components.ScreenHeader
import org.emdatra.tercuman.ui.components.SectionHeader
import org.emdatra.tercuman.ui.components.Segmented
import org.emdatra.tercuman.ui.components.SettingRow
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.SystemBarIcons
import org.emdatra.tercuman.ui.theme.TercumanTheme
import org.emdatra.tercuman.ui.theme.Tokens
import org.emdatra.tercuman.ui.theme.Type
import org.emdatra.tercuman.ui.theme.systemMode

// Figma iOS 13 Settings (spec §5 "Controls" and "History"; Figma `Segmented` 6:68).

/** A setting chosen in a dialog of its own. */
enum class SettingsChoice { voice, rate }

/** The voices, by the keys of their names. */
internal val VOICES: List<Pair<Voice, String>> = listOf(Voice.calm to "settings.voice.calm", Voice.clear to "settings.voice.clear")

/** The speech rates the engine takes, slow to fast, by the keys of their names. */
internal val RATES: List<Pair<Double, String>> =
    SpeechRate.rates.zip(listOf("settings.rate.slow", "settings.rate.normal", "settings.rate.fast"))

/** The key of the name of [voice]. */
internal fun voiceKey(voice: Voice): String = VOICES.first { it.first == voice }.second

/** The key of the name of the rate nearest to [rate] (`SpeechRate.snapped`, the one rule for a kept rate). */
internal fun rateKey(rate: Double): String = RATES.first { it.first == SpeechRate.snapped(rate) }.second

/**
 * Settings on [settingsStore]: every row writes through `SettingsStore.update` (the conversation turns a change into
 * `config` or its next `hello`). The voice and the rate are chosen in a dialog listing the choices, the current one
 * checked; choosing writes it and closes the dialog. "Delete all" asks first (`settings.deleteAll.*`) and empties
 * [history] only on confirmation; when the store fails, the question stays open and nothing else happens. Turning
 * saving off deletes nothing. Nothing is drawn until the stored settings have been read.
 */
@Composable
fun SettingsRoute(settingsStore: SettingsStore, history: HistoryStore, onBack: () -> Unit) {
    val settings by produceState<Settings?>(null, settingsStore) { settingsStore.settings.collect { value = it } }
    val scope = rememberCoroutineScope()
    var choosing by rememberSaveable { mutableStateOf<SettingsChoice?>(null) }
    var confirming by rememberSaveable { mutableStateOf(false) }
    val current = settings ?: return
    val write: ((Settings) -> Settings) -> Unit = { change -> scope.launch { settingsStore.update(change) } }
    SettingsScreen(
        settings = current,
        onBack = onBack,
        onToggleSpeak = { write { it.copy(speak = !it.speak) } },
        onChoose = { choosing = it },
        onMode = { mode -> write { it.copy(mode = mode) } },
        onToggleSave = { write { it.copy(saveHistory = !it.saveHistory) } },
        onDeleteAll = { confirming = true },
    )
    val strings = LocalStrings.current
    when (choosing) {
        SettingsChoice.voice -> ChoiceDialog(
            title = strings.get("settings.voiceKind", Lang.ar),
            choices = VOICES.map { it.second },
            chosen = voiceKey(current.voice),
            onChoose = { key ->
                val voice = VOICES.first { it.second == key }.first
                write { it.copy(voice = voice) }
                choosing = null
            },
            onDismiss = { choosing = null },
        )
        SettingsChoice.rate -> ChoiceDialog(
            title = strings.get("settings.rate", Lang.ar),
            choices = RATES.map { it.second },
            chosen = rateKey(current.rate),
            onChoose = { key ->
                val rate = RATES.first { it.second == key }.first
                write { it.copy(rate = rate) }
                choosing = null
            },
            onDismiss = { choosing = null },
        )
        null -> Unit
    }
    if (confirming) {
        DeleteAllDialog(
            onConfirm = {
                scope.launch {
                    try {
                        history.deleteAll()
                        confirming = false
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        // Nothing was deleted: the question stays, and the screen says nothing else.
                    }
                }
            },
            onCancel = { confirming = false },
        )
    }
}

/**
 * Settings as drawn (Figma iOS 13), in the system setting's mode, right to left: the way back and `settings.title`;
 * `settings.voice` — speaking the translation (a switch), the voice and the rate (each with its current value);
 * `settings.listening` — the mode as a segmented control with its hint; `settings.conversations` — saving (a switch)
 * and deleting all (in `me/text`).
 */
@Composable
fun SettingsScreen(
    settings: Settings,
    onBack: () -> Unit,
    onToggleSpeak: () -> Unit,
    onChoose: (SettingsChoice) -> Unit,
    onMode: (ListenMode) -> Unit,
    onToggleSave: () -> Unit,
    onDeleteAll: () -> Unit,
) {
    val strings = LocalStrings.current
    fun text(key: String) = strings.get(key, Lang.ar)
    val mode = systemMode()
    SystemBarIcons(statusBarOver = mode, navigationBarOver = mode)
    TercumanTheme(mode) {
        val p = LocalPalette.current
        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
            Column(
                Modifier
                    .fillMaxSize()
                    .background(p.surfaceBase)
                    .windowInsetsPadding(WindowInsets.safeDrawing)
                    .verticalScroll(rememberScrollState()),
            ) {
                ScreenHeader(text("settings.title"), onBack, text("a11y.back"))
                Column(Modifier.fillMaxWidth().padding(start = Tokens.space[6], end = Tokens.space[6], bottom = Tokens.space[6])) {
                    SectionHeader(text("settings.voice"), Modifier.padding(top = Tokens.space[6]))
                    SettingRow(text("settings.speak"), onToggleSpeak, checked = settings.speak)
                    SettingRow(text("settings.voiceKind"), { onChoose(SettingsChoice.voice) }, value = text(voiceKey(settings.voice)))
                    SettingRow(text("settings.rate"), { onChoose(SettingsChoice.rate) }, value = text(rateKey(settings.rate)))
                    SectionHeader(text("settings.listening"), Modifier.padding(top = Tokens.space[6]))
                    BasicText(
                        text("settings.mode"),
                        Modifier.fillMaxWidth().padding(top = Tokens.space[3]),
                        style = Type.bodyM.copy(color = p.textPrimary, textAlign = TextAlign.Start),
                    )
                    val modes = listOf(ListenMode.auto, ListenMode.ptt)
                    Segmented(
                        labels = listOf(text("settings.mode.auto"), text("settings.mode.ptt")),
                        selected = modes.indexOf(settings.mode),
                        onSelect = { onMode(modes[it]) },
                        modifier = Modifier.padding(top = Tokens.space[3]),
                    )
                    BasicText(
                        text("settings.mode.hint"),
                        Modifier.fillMaxWidth().padding(top = Tokens.space[3]),
                        style = Type.caption.copy(color = p.textTertiary, textAlign = TextAlign.Start),
                    )
                    SectionHeader(text("settings.conversations"), Modifier.padding(top = Tokens.space[6]))
                    SettingRow(text("settings.save"), onToggleSave, checked = settings.saveHistory)
                    SettingRow(text("settings.deleteAll"), onDeleteAll, danger = true)
                }
            }
        }
    }
}

/** An ordinary dialog in the screen's mode: a `surface/raised` card with 28 dp corners and 24 dp of padding. */
@Composable
private fun SettingsDialog(onDismiss: () -> Unit, content: @Composable () -> Unit) {
    val mode = systemMode()
    Dialog(onDismissRequest = onDismiss) {
        TercumanTheme(mode) {
            CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                Column(
                    Modifier
                        .fillMaxWidth()
                        .background(LocalPalette.current.surfaceRaised, RoundedCornerShape(Tokens.radius.getValue("28")))
                        .padding(Tokens.space[6]),
                ) { content() }
            }
        }
    }
}

/** The choices of a setting ([choices], keys of their names): its name, then one row per choice, [chosen] checked. */
@Composable
private fun ChoiceDialog(title: String, choices: List<String>, chosen: String, onChoose: (String) -> Unit, onDismiss: () -> Unit) {
    val strings = LocalStrings.current
    SettingsDialog(onDismiss) {
        val p = LocalPalette.current
        BasicText(
            title,
            Modifier.fillMaxWidth().semantics { heading() },
            style = Type.titleM.copy(color = p.textPrimary, textAlign = TextAlign.Start),
        )
        for (key in choices) {
            LanguageRow(strings.get(key, Lang.ar), onClick = { onChoose(key) }, selected = key == chosen)
        }
    }
}

/** "Delete all": the question, what it does, then confirm and cancel. */
@Composable
private fun DeleteAllDialog(onConfirm: () -> Unit, onCancel: () -> Unit) {
    val strings = LocalStrings.current
    SettingsDialog(onCancel) {
        val p = LocalPalette.current
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(Tokens.space[2])) {
            BasicText(
                strings.get("settings.deleteAll.title", Lang.ar),
                Modifier.fillMaxWidth().semantics { heading() },
                style = Type.titleL.copy(color = p.textPrimary, textAlign = TextAlign.Center),
            )
            BasicText(
                strings.get("settings.deleteAll.body", Lang.ar),
                Modifier.fillMaxWidth(),
                style = Type.bodyM.copy(color = p.textSecondary, textAlign = TextAlign.Center),
            )
        }
        Spacer(Modifier.height(Tokens.space[5]))
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(Tokens.space[2])) {
            PrimaryButton(strings.get("settings.deleteAll.confirm", Lang.ar), onConfirm, Modifier.fillMaxWidth())
            QuietButton(strings.get("settings.deleteAll.cancel", Lang.ar), onCancel, Modifier.fillMaxWidth())
        }
    }
}
