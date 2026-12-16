package org.emdatra.tercuman.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import org.emdatra.tercuman.core.Caption
import org.emdatra.tercuman.core.Flag
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.Level
import org.emdatra.tercuman.core.Line
import org.emdatra.tercuman.core.Strings
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.shot
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.Mode
import org.emdatra.tercuman.ui.theme.TercumanTheme
import org.emdatra.tercuman.ui.theme.Tokens
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode

// Goldens under app/src/test/snapshots/components/. Each is compared by eye with its Figma component board
// (spec §8) and the reference frames in design/reference/. The device is the shared one (412×915 dp, 2x).
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ComponentsScreenshotTest {
    private val s = Strings.load()

    // Every state on the band as the conversation screen shows it: guest half (Porcelain) above, owner half (Ink)
    // below, the seam centred on the line between them.
    @Test fun seam_all_states_ink() = shot("components/seam_ink") {
        TercumanTheme(Mode.Ink) {
            Column(Modifier.width(412.dp)) {
                SeamState.entries.forEach { state ->
                    Box(Modifier.fillMaxWidth().height(112.dp).drawBehind {
                        drawRect(Tokens.porcelain.surfaceBase, size = Size(size.width, size.height / 2))
                        drawRect(Tokens.ink.surfaceBase, topLeft = androidx.compose.ui.geometry.Offset(0f, size.height / 2))
                    }) { Seam(state, {}) }
                }
            }
        }
    }

    @Test fun utterance_levels_me_and_guest_rtl_and_ltr() = shot("components/utterance") {
        Column {
            Half(Mode.Ink, Lang.ar) {
                Level.entries.forEach { UtteranceText(line(Who.me, Lang.ar, "مرحبا، البيت لسّا للإيجار؟", it), null) }
                Level.entries.forEach { UtteranceText(line(Who.guest, Lang.ar, "نعم، ما زال للإيجار.", it), null) }
            }
            Half(Mode.Porcelain, Lang.tr) {
                Level.entries.forEach { UtteranceText(line(Who.me, Lang.tr, "Merhaba, ev hâlâ kiralık mı?", it), null) }
                Level.entries.forEach { UtteranceText(line(Who.guest, Lang.tr, "Evet, hâlâ kiralık.", it), null) }
            }
        }
    }

    @Test fun utterance_flagged() = shot("components/utterance_flagged") {
        Column {
            Half(Mode.Ink, Lang.ar) {
                UtteranceText(line(Who.me, Lang.ar, "ممكن أشوفه اليوم بعد القصر؟", Level.recent, Flag(1, 21, 26)), null)
                UtteranceText(line(Who.me, Lang.ar, "ممكن أشوفه اليوم بعد القصر؟", Level.live, Flag(1, 21, 26)), {})
            }
            Half(Mode.Porcelain, Lang.tr) {
                UtteranceText(line(Who.me, Lang.tr, "Bugün saraydan sonra görebilir miyim?", Level.recent, Flag(1, 6, 14)), null)
                UtteranceText(line(Who.me, Lang.tr, "Bugün saraydan sonra görebilir miyim?", Level.live, Flag(1, 6, 14)), null)
            }
        }
    }

    // Review Focus 5: an Arabic line with a Latin name and digits, a long Turkish word, font scale 1.3. The name
    // is flagged so the underline can be checked on the right glyphs.
    @Test fun utterance_mixed_direction_scale_1_3() = shot("components/utterance_mixed") {
        val d = LocalDensity.current
        CompositionLocalProvider(LocalDensity provides Density(d.density, fontScale = 1.3f)) {
            val mixed = "اتصل بـ Mehmet Yılmaz على 0532 555 12 34"
            Column {
                Half(Mode.Ink, Lang.ar) {
                    UtteranceText(line(Who.guest, Lang.ar, mixed, Level.old), null)
                    UtteranceText(line(Who.guest, Lang.ar, mixed, Level.recent, Flag(1, 8, 14)), null)
                    UtteranceText(line(Who.me, Lang.ar, mixed, Level.live, Flag(1, 8, 14)), {})
                }
                Half(Mode.Porcelain, Lang.tr) {
                    UtteranceText(line(Who.me, Lang.tr, "Mehmet Yılmaz'ı 0532 555 12 34'ten arayın.", Level.recent), null)
                    UtteranceText(line(Who.me, Lang.tr, "Çekoslovakyalılaştıramadıklarımızdanmışsınız, değil mi?", Level.live, Flag(1, 0, 44)), null)
                }
            }
        }
    }

    // Ruling A38: numbers written in groups read left to right inside an Arabic line. A range with one hyphen is
    // left to the bidirectional algorithm; the flag on the last line sits on its word.
    @Test fun utterance_numbers() = shot("components/utterance_numbers") {
        val spoken = "رقمي 0532 555 12 34 صحيح"
        Column {
            Half(Mode.Ink, Lang.ar) {
                UtteranceText(line(Who.guest, Lang.ar, "من 5-10 دقائق", Level.old), null)
                UtteranceText(line(Who.guest, Lang.ar, "اتصل على +90 532 555 12 34 غداً", Level.recent), null)
                UtteranceText(line(Who.me, Lang.ar, spoken, Level.live, Flag(1, spoken.indexOf("صحيح"), spoken.length)), {})
            }
            Half(Mode.Porcelain, Lang.tr) {
                UtteranceText(line(Who.me, Lang.tr, "Numaram 0532 555 12 34.", Level.live), null)
            }
        }
    }

    @Test fun buttons_chips_rows_both_modes() = shot("components/controls") {
        Column {
            Mode.entries.forEach { mode ->
                Half(mode, Lang.ar) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        LanguageChip(s.languageName(Lang.ar, Lang.ar), {})
                        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
                            LanguageChip(s.languageName(Lang.tr, Lang.tr), {})
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        ChoiceChip("العصر", selected = false, onClick = {})
                        ChoiceChip("الظهر", selected = true, onClick = {})
                        ChoiceChip(s.get("fix.own", Lang.ar), selected = false, onClick = {})
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        IconButton("history", tonal = false, contentDescription = s.get("history.title", Lang.ar), onClick = {})
                        IconButton("speaker", tonal = true, contentDescription = s.get("a11y.replay", Lang.ar), onClick = {})
                        IconButton("speaker", tonal = false, contentDescription = s.get("a11y.replay", Lang.ar), onClick = {}, enabled = false)
                        IconButton("speaker", tonal = true, contentDescription = s.get("a11y.replay", Lang.ar), onClick = {}, enabled = false)
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        PrimaryButton(s.get("welcome.start", Lang.ar), {})
                        SecondaryButton(s.get("fix.correct", Lang.ar), {})
                        QuietButton(s.get("mic.later", Lang.ar), {})
                    }
                }
            }
        }
    }

    @Test fun talk_and_listen_both_modes() = shot("components/talk_listen") {
        Column {
            Mode.entries.forEach { mode ->
                Half(mode, Lang.ar) {
                    Row {
                        TalkButton(Who.me, held = false, onHold = {})
                        TalkButton(Who.me, held = true, onHold = {})
                        TalkButton(Who.guest, held = false, onHold = {})
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        TalkButton(Who.guest, held = true, onHold = {})
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                SeamState.entries.take(3).forEach { ListenButton(it, {}) }
                            }
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                SeamState.entries.drop(3).forEach { ListenButton(it, {}) }
                            }
                        }
                    }
                }
            }
        }
    }

    @Test fun status_captions_both_modes() = shot("components/status") {
        Column {
            Mode.entries.forEach { mode ->
                Half(mode, Lang.ar) {
                    Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        StatusCaption(Caption(s.get("status.listening", Lang.ar)), Who.me, icon = "mic")
                        StatusCaption(Caption(s.get("status.reading", Lang.ar)), Who.guest, icon = "speaker")
                        StatusCaption(Caption(s.get("status.paused", Lang.ar)), null, icon = "pause")
                    }
                    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
                        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                            StatusCaption(Caption(s.get("status.translating", Lang.tr)), Who.me)
                            StatusCaption(Caption(s.get("status.listening", Lang.tr)), Who.guest, icon = "mic")
                            StatusCaption(Caption(s.get("status.offline", Lang.en)), null, icon = "wifi-off")
                        }
                    }
                    StatusCaption(Caption(s.get("status.ended", Lang.ar)), null, icon = "wifi-off", onTap = {})
                    StatusCaption(
                        Caption(s.get("idle.title", Lang.ar), s.get("idle.body", Lang.ar, mapOf("guestLanguage" to s.languageName(Lang.tr, Lang.ar)))),
                        Who.me,
                        Modifier.fillMaxWidth(),
                    )
                }
            }
        }
    }

    @Test fun rows_porcelain() = shot("components/rows_porcelain") { Rows(Mode.Porcelain) }

    @Test fun rows_ink() = shot("components/rows_ink") { Rows(Mode.Ink) }

    @Test fun exchange_both_modes() = shot("components/exchange") {
        Column {
            Mode.entries.forEach { mode ->
                Half(mode, Lang.ar) {
                    val replay = s.get("a11y.replay", Lang.ar)
                    ExchangeBlock(Who.me, "ممكن أشوفه اليوم بعد العصر؟", "Bugün ikindiden sonra görebilir miyim?", live = false, onReplay = {}, replayDescription = replay)
                    ExchangeBlock(Who.guest, "طبعاً، هل الساعة الخامسة مناسبة لك؟", "Tabii, beşte olur mu?", live = true, onReplay = {}, replayDescription = replay)
                    ExchangeBlock(Who.guest, "نعم، ما زال للإيجار.", "Evet, hâlâ kiralık.", live = false, onReplay = null)
                    ExchangeBlock(Who.me, "مرحبا، البيت لسّا للإيجار؟", "Merhaba, ev hâlâ kiralık mı?", live = false, onReplay = {}, replayEnabled = false, replayDescription = replay)
                }
            }
        }
    }

    // A2 Fix a word: the sheet inside the owner half (Ink), and the same sheet in a Porcelain half.
    @Test fun half_sheet_both_modes() = shot("components/half_sheet") {
        Column(Modifier.width(412.dp)) {
            Mode.entries.reversed().forEach { mode ->
                TercumanTheme(mode) {
                    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                        Box(Modifier.fillMaxWidth().height(440.dp).background(LocalPalette.current.surfaceBase)) {
                            LanguageChip(s.languageName(Lang.ar, Lang.ar), {}, Modifier.padding(16.dp))
                            Box(Modifier.padding(top = 76.dp).fillMaxSize()) {
                                HalfSheet(visible = true, onDismiss = {}) {
                                    UtteranceText(line(Who.me, Lang.ar, "ممكن أشوفه اليوم بعد القصر؟", Level.recent, Flag(1, 21, 26)), null)
                                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        ChoiceChip("العصر", selected = false, onClick = {})
                                        ChoiceChip("الظهر", selected = false, onClick = {})
                                        ChoiceChip(s.get("fix.own", Lang.ar), selected = false, onClick = {})
                                    }
                                    SecondaryButton(s.get("fix.correct", Lang.ar), {}, Modifier.fillMaxWidth())
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @Composable private fun Rows(mode: Mode) {
        TercumanTheme(mode) {
            CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                Column(Modifier.width(412.dp).background(LocalPalette.current.surfaceBase)) {
                    NavBar(s.get("settings.title", Lang.ar), onBack = {}, backDescription = s.get("a11y.back", Lang.ar))
                    Column(Modifier.padding(horizontal = 24.dp)) {
                        SearchField("", {}, s.get("history.search", Lang.ar))
                        SearchField("البيت", {}, s.get("history.search", Lang.ar), Modifier.padding(top = 8.dp))
                        SessionRow("مرحبا، البيت لسّا للإيجار؟", "التركية · 12 دقيقة", "14:20", {})
                        SettingRow(s.get("settings.speak", Lang.ar), {}, checked = true)
                        SettingRow(s.get("settings.save", Lang.ar), {}, checked = false)
                        SettingRow(s.get("settings.rate", Lang.ar), {}, value = s.get("settings.rate.normal", Lang.ar))
                        SettingRow(s.get("settings.deleteAll", Lang.ar), {}, danger = true)
                        LanguageRow(s.languageName(Lang.tr, Lang.ar), {}, native = s.languageName(Lang.tr, Lang.tr), selected = true)
                        LanguageRow(s.languageName(Lang.en, Lang.ar), {}, native = s.languageName(Lang.en, Lang.en), selected = false)
                        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
                            LanguageRow(s.languageName(Lang.tr, Lang.tr), {}, selected = true)
                            LanguageRow(s.languageName(Lang.en, Lang.en), {}, selected = false)
                        }
                    }
                }
            }
        }
    }

    /** A half of the screen in [mode], laid out in the direction of [lang], 24 dp from its edges. */
    @Composable private fun Half(mode: Mode, lang: Lang, content: @Composable ColumnScope.() -> Unit) {
        TercumanTheme(mode) {
            val dir = if (lang == Lang.ar) LayoutDirection.Rtl else LayoutDirection.Ltr
            CompositionLocalProvider(LocalLayoutDirection provides dir) {
                Column(
                    Modifier.width(412.dp).background(LocalPalette.current.surfaceBase).padding(24.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                    content = content,
                )
            }
        }
    }

    private fun line(who: Who, lang: Lang, text: String, level: Level, vararg flags: Flag) =
        Line(id = "u", role = who, lang = lang, text = text, flags = flags.toList(), level = level, failed = false)
}
