package org.emdatra.tercuman.ui.conversation

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.InputTransformation
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.maxLengthTrim
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import org.emdatra.tercuman.core.Flag
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.Line
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.components.ChoiceChip
import org.emdatra.tercuman.ui.components.HalfSheet
import org.emdatra.tercuman.ui.components.IconButton
import org.emdatra.tercuman.ui.components.SecondaryButton
import org.emdatra.tercuman.ui.components.annotatedLine
import org.emdatra.tercuman.ui.components.drawnText
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.Tokens
import org.emdatra.tercuman.ui.theme.Type

// Figma A2 Fix a word (15:171), sheet 15:237; iOS 06 (12:335).

/** The most a typed replacement may hold (A16); the view-model refuses longer ones too. */
internal const val MAX_TYPED_FIX = 200

/**
 * The fix sheet of the owner's half, in Arabic: `fix.heard` over the sentence as heard (Title/L) with the doubtful
 * word underlined, `fix.question`, the alternatives as choice chips followed by `fix.own`, `fix.caption`, and the
 * `fix.correct` button. Until the alternatives arrive a progress row stands in their place. `fix.own` shows a field
 * for the word; its confirm button is enabled once the field holds more than blanks.
 *
 * [line] is the owner half's line of [fix] (its text and flags as stored, not as drawn); without it the sheet
 * shows the heard word alone. Everything sent comes from [fix] and the typed text: [onChoose] gets the
 * alternative or the typed word, [onKeep] is `fix.correct`, [onDismiss] the scrim and system back.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun FixWordSheet(fix: FixUi, line: Line?, onChoose: (String) -> Unit, onKeep: () -> Unit, onDismiss: () -> Unit) {
    val strings = LocalStrings.current
    val p = LocalPalette.current
    // A new flag starts with the chips, not with what was typed for another.
    var typing by rememberSaveable(fix.id, fix.flag) { mutableStateOf(false) }
    val typed = rememberSaveable(fix.id, fix.flag, saver = TextFieldState.Saver) { TextFieldState() }
    HalfSheet(visible = true, onDismiss = onDismiss) {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(Tokens.space[1])) {
            BasicText(strings.get("fix.heard", Lang.ar), style = Type.labelM.copy(color = p.textSecondary))
            HeardSentence(fix, line)
        }
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(Tokens.space[3])) {
            BasicText(strings.get("fix.question", Lang.ar), style = Type.labelM.copy(color = p.textSecondary))
            FlowRow(
                Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(Tokens.space[2]),
                verticalArrangement = Arrangement.spacedBy(Tokens.space[2]),
            ) {
                if (fix.options.isEmpty()) {
                    Progress(Modifier.align(Alignment.CenterVertically))
                } else {
                    fix.options.forEach { option -> ChoiceChip(option, selected = false, onClick = { onChoose(option) }) }
                }
                ChoiceChip(strings.get("fix.own", Lang.ar), selected = typing, onClick = { typing = true })
            }
            if (typing) {
                TypedWord(typed, onConfirm = { typed.text.toString().let { if (it.isNotBlank()) onChoose(it) } })
            }
            BasicText(strings.get("fix.caption", Lang.ar), style = Type.caption.copy(color = p.textTertiary))
        }
        SecondaryButton(strings.get("fix.correct", Lang.ar), onKeep, Modifier.fillMaxWidth())
    }
}

/** The sentence as heard, with the flag of [fix] underlined; the heard word alone when the line is not on screen. */
@Composable
private fun HeardSentence(fix: FixUi, line: Line?) {
    val p = LocalPalette.current
    val flag = line?.flags?.firstOrNull { it.n == fix.flag }
    val (text, flags) = if (line != null && flag != null) line.text to listOf(flag) else fix.heard to listOf(Flag(fix.flag, 0, fix.heard.length))
    val shown = remember(text, flags) { drawnText(text, flags) }
    BasicText(
        remember(shown, p.flagText) { annotatedLine(shown.text, shown.flags, p.flagText) },
        Modifier.fillMaxWidth(),
        style = Type.titleL.copy(color = p.textPrimary, textAlign = TextAlign.Start, textDirection = TextDirection.Rtl),
    )
}

/**
 * The alternatives are on their way: three still dots in `text/tertiary` where the chips will be, as tall as a
 * chip, announced as a progress indicator. Figma draws no such row; it does not move, so that screenshots and
 * tests stay still.
 */
@Composable
private fun Progress(modifier: Modifier = Modifier) {
    val p = LocalPalette.current
    Row(
        modifier
            .height(44.dp)
            .padding(horizontal = Tokens.space[4])
            .semantics { progressBarRangeInfo = ProgressBarRangeInfo.Indeterminate },
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        repeat(3) { Box(Modifier.size(6.dp).background(p.textTertiary, CircleShape)) }
    }
}

/**
 * The field for the owner's own word: Body/M Strong on `surface/sunken`, 12 dp corners, at most [MAX_TYPED_FIX]
 * characters, and a check button that sends it ([onConfirm]; also the keyboard's done key). The check is disabled
 * while the field is blank.
 */
@Composable
private fun TypedWord(state: TextFieldState, onConfirm: () -> Unit) {
    val strings = LocalStrings.current
    val p = LocalPalette.current
    val shape = RoundedCornerShape(Tokens.radius.getValue("12"))
    // When the field takes focus the row (field and check) is scrolled into the sheet's view, above the keyboard (A57).
    val inView = remember { BringIntoViewRequester() }
    val scope = rememberCoroutineScope()
    Row(
        Modifier.fillMaxWidth().bringIntoViewRequester(inView),
        horizontalArrangement = Arrangement.spacedBy(Tokens.space[2]),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        BasicTextField(
            state = state,
            modifier = Modifier
                .weight(1f)
                .height(46.dp)
                .background(p.surfaceSunken, shape)
                .border(1.dp, p.borderSubtle, shape)
                .padding(horizontal = Tokens.space[3], vertical = Tokens.space[2])
                .onFocusChanged { if (it.isFocused) scope.launch { inView.bringIntoView() } }
                .semantics { contentDescription = strings.get("fix.own", Lang.ar) },
            textStyle = Type.bodyMStrong.copy(color = p.textPrimary, textAlign = TextAlign.Start, textDirection = TextDirection.Rtl),
            inputTransformation = InputTransformation.maxLengthTrim(MAX_TYPED_FIX),
            lineLimits = TextFieldLineLimits.SingleLine,
            cursorBrush = SolidColor(p.textPrimary),
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
            onKeyboardAction = { onConfirm() },
        )
        IconButton(
            "check", tonal = true,
            contentDescription = strings.get("a11y.fix.confirm", Lang.ar),
            onClick = onConfirm,
            enabled = state.text.isNotBlank(),
        )
    }
}
