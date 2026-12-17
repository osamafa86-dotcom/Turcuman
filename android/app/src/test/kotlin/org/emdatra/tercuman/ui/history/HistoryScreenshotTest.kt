package org.emdatra.tercuman.ui.history

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import org.emdatra.tercuman.core.CaptionKind
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.SavedConversation
import org.emdatra.tercuman.core.SavedExchange
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.core.historySections
import org.emdatra.tercuman.core.savedMeta
import org.emdatra.tercuman.core.savedTitle
import org.emdatra.tercuman.shot
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.nav.NOW
import org.emdatra.tercuman.ui.nav.S
import org.emdatra.tercuman.ui.nav.ZONE
import org.emdatra.tercuman.ui.nav.at
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The six conversations of Figma Android A3 (and iOS 11): today, yesterday and Sunday 13 December 2026. */
private val A3 = listOf(
    SavedConversation(6, at(15, 14, 20), Lang.ar, Lang.tr, "مرحبا، البيت لسّا للإيجار؟", 8),
    SavedConversation(5, at(15, 10, 5), Lang.ar, Lang.tr, "بكم الكيلو لو سمحت؟", 3),
    SavedConversation(4, at(14, 17, 40), Lang.ar, Lang.tr, "أريد موعداً عند طبيب الأسنان", 5),
    SavedConversation(3, at(14, 9, 15), Lang.ar, Lang.en, "وين أقرب صيدلية؟", 2),
    SavedConversation(2, at(13, 12, 30), Lang.ar, Lang.en, "أحتاج فاتورة باسم الشركة", 7),
    SavedConversation(1, at(13, 11, 2), Lang.ar, Lang.tr, "هل يشمل السعر الضريبة؟", 4),
)

/** The lines of Figma iOS 12: the rent dialogue's first five utterances. */
private val RENT_FIVE = listOf(
    SavedExchange(Who.me, "مرحبا، البيت لسّا للإيجار؟", "Merhaba, ev hâlâ kiralık mı?"),
    SavedExchange(Who.guest, "Evet, hâlâ kiralık. Aylık yirmi beş bin lira.", "نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر."),
    SavedExchange(Who.me, "ممكن أشوفه اليوم بعد العصر؟", "Bugün ikindiden sonra görebilir miyim?"),
    SavedExchange(Who.guest, "Tabii, beşte olur mu?", "طبعاً، هل الساعة الخامسة مناسبة لك؟"),
    SavedExchange(Who.me, "تمام، وين العنوان بالضبط؟", "Tamam, adres tam olarak nerede?"),
)

// Goldens under app/src/test/snapshots/history/, compared by eye with design/reference/android/A3.png (and
// ios/11.png) and ios/12.png; each in the frame's mode (light) and once in the other (no frame). The device is the
// shared one (412×915 dp, 2x); Robolectric gives no system bars.
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class HistoryScreenshotTest {
    @Composable
    private fun WithStrings(content: @Composable () -> Unit) {
        CompositionLocalProvider(LocalStrings provides S, content = content)
    }

    @Composable
    private fun History() = WithStrings {
        HistoryScreen(historySections(A3, NOW, ZONE, S), query = "", onQueryChange = {}, onOpen = {}, onDelete = {}, onBack = {})
    }

    @Composable
    private fun Saved(waiting: Int? = null, caption: CaptionKind? = null) = WithStrings {
        val pair = LanguagePair(Lang.ar, Lang.tr)
        SavedConversationScreen(
            ui = ReplayUi(pair, RENT_FIVE.map { SavedLineUi(it.who, it.source, it.target, ReplayOffer.enabled) }, null, waiting, caption),
            title = savedTitle(at(15, 14, 20), NOW, ZONE, S),
            meta = savedMeta(pair, S),
            onReplay = {}, onBack = {}, onContinue = {}, onCopy = {}, onShare = {},
        )
    }

    // Figma Android A3 (light system setting).
    @Test fun history() = shot("history/history") { History() }

    // No frame: A3's layout in the Ink tokens of a dark system setting.
    @Config(qualifiers = "+night")
    @Test fun history_dark() = shot("history/history_dark") { History() }

    // Figma iOS 12 (light system setting).
    @Test fun saved_conversation() = shot("history/saved") { Saved() }

    // The iPhone's `saved_offline`: the guest's line asked for and waiting while the connection is down, its button in
    // the guest's colour and the offline caption above the buttons (light system setting, as frame 12).
    @Test fun saved_waiting_offline() = shot("history/saved_offline") { Saved(waiting = 1, caption = CaptionKind.offline) }

    // No frame: iOS 12's layout in the Ink tokens of a dark system setting.
    @Config(qualifiers = "+night")
    @Test fun saved_conversation_dark() = shot("history/saved_dark") { Saved() }
}
