package org.emdatra.tercuman.ui.conversation

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.components.HalfSheet
import org.emdatra.tercuman.ui.components.LanguageRow
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.Type

// Figma iOS 07 Languages · mine (12:474, sheet 12:540) and 08 Languages · guest (12:623).

/** The languages a guest may speak in v1 (spec §1), in the order the sheets list them. */
internal val GUEST_LANGUAGES: List<Lang> = listOf(Lang.tr, Lang.en)

/** Which language sheet is open: the owner's (in the owner half) or the guest's (in the guest half). */
enum class LanguageSheet { mine, guest }

/**
 * The owner's language sheet, in Arabic: `languages.mine.title` with Arabic, selected; `languages.mine.guestHeading`
 * with the guest languages, each under its Arabic name and its own, the current one selected; then
 * `languages.more`. Choosing a guest language calls [onChooseGuest]; Arabic only closes the sheet ([onDismiss]).
 */
@Composable
fun MyLanguageSheet(pair: LanguagePair, onChooseGuest: (Lang) -> Unit, onDismiss: () -> Unit) {
    val strings = LocalStrings.current
    val p = LocalPalette.current
    HalfSheet(visible = true, onDismiss = onDismiss) {
        Column(Modifier.fillMaxWidth()) {
            BasicText(strings.get("languages.mine.title", Lang.ar), style = Type.labelM.copy(color = p.textSecondary))
            LanguageRow(strings.languageName(pair.mine, Lang.ar), onClick = onDismiss, selected = true)
        }
        Column(Modifier.fillMaxWidth()) {
            BasicText(strings.get("languages.mine.guestHeading", Lang.ar), style = Type.labelM.copy(color = p.textSecondary))
            GUEST_LANGUAGES.forEach { lang ->
                LanguageRow(
                    strings.languageName(lang, Lang.ar),
                    onClick = { onChooseGuest(lang) },
                    native = strings.languageName(lang, lang),
                    selected = lang == pair.guest,
                )
            }
        }
        BasicText(strings.get("languages.more", Lang.ar), style = Type.caption.copy(color = p.textTertiary))
    }
}

/**
 * The guest's language sheet, in the guest's current language ([LanguagePair.guest]): `languages.guest.title`,
 * the guest languages each under its own name, the current one selected, then `languages.more`. Choosing one calls
 * [onChoose].
 */
@Composable
fun GuestLanguageSheet(pair: LanguagePair, onChoose: (Lang) -> Unit, onDismiss: () -> Unit) {
    val strings = LocalStrings.current
    val p = LocalPalette.current
    HalfSheet(visible = true, onDismiss = onDismiss) {
        Column(Modifier.fillMaxWidth()) {
            BasicText(strings.get("languages.guest.title", pair.guest), style = Type.labelM.copy(color = p.textSecondary))
            GUEST_LANGUAGES.forEach { lang ->
                LanguageRow(strings.languageName(lang, lang), onClick = { onChoose(lang) }, selected = lang == pair.guest)
            }
        }
        BasicText(strings.get("languages.more", pair.guest), style = Type.caption.copy(color = p.textTertiary))
    }
}
