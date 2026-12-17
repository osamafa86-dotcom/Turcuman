package org.emdatra.tercuman.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.TercumanIcon
import org.emdatra.tercuman.ui.theme.Tokens
import org.emdatra.tercuman.ui.theme.Type

// Figma `Row/Session` (9:147), `Row/Setting` (9:163), `Row/Language` (9:184), `Row/Language Native` (11:156),
// `Field/Search` (9:192), `Nav/Bar` (9:211), `Segmented` (6:68); the tops of History and Settings (Figma iOS 11, 13).

/** The chevron that points to the trailing edge (a row that opens something). */
@Composable
private fun forwardChevron() = if (LocalLayoutDirection.current == LayoutDirection.Rtl) "chevron-left" else "chevron-right"

/** One saved conversation: its [title] (first line) and [meta] (language, length), then its [time] and a chevron. */
@Composable
fun SessionRow(title: String, meta: String, time: String, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val p = LocalPalette.current
    RowFrame(modifier.clickable(role = Role.Button, onClick = onClick), gap = Tokens.space[3]) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(Tokens.space[0])) {
            BasicText(title, style = Type.bodyMStrong.copy(color = p.textPrimary), maxLines = 1, overflow = TextOverflow.Ellipsis)
            BasicText(meta, style = Type.caption.copy(color = p.textSecondary))
        }
        BasicText(time, style = Type.caption.copy(color = p.textTertiary))
        TercumanIcon(forwardChevron(), p.textSecondary, Modifier.size(16.dp))
    }
}

/**
 * One line of Settings, 60 dp or more. With [checked] it is a switch (the whole row toggles; [onClick] is called);
 * with [value] it shows the current choice and a chevron; with [danger] the label is `me/text` (a destructive
 * action); with none of them, a plain label.
 */
@Composable
fun SettingRow(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    value: String? = null,
    checked: Boolean? = null,
    danger: Boolean = false,
) {
    val p = LocalPalette.current
    val action = if (checked != null) {
        Modifier.toggleable(value = checked, role = Role.Switch, onValueChange = { onClick() })
    } else {
        Modifier.clickable(role = Role.Button, onClick = onClick)
    }
    RowFrame(modifier.then(action), gap = Tokens.space[2], minHeight = 60.dp) {
        BasicText(label, Modifier.weight(1f), style = Type.bodyM.copy(color = if (danger) p.meText else p.textPrimary))
        if (value != null) {
            BasicText(value, style = Type.bodyM.copy(color = p.textSecondary), maxLines = 1)
            TercumanIcon(forwardChevron(), p.textSecondary, Modifier.size(16.dp))
        }
        if (checked != null) Toggle(checked)
    }
}

/**
 * A language in a list: its [name], then its own name [native] in `text/secondary` when given (the owner's
 * list); a check at the trailing edge when [selected]. Without [native] it is `Row/Language Native` (the
 * guest's list, each language under its own name).
 */
@Composable
fun LanguageRow(name: String, onClick: () -> Unit, modifier: Modifier = Modifier, native: String? = null, selected: Boolean = false) {
    val p = LocalPalette.current
    RowFrame(
        modifier
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { this.selected = selected },
        gap = Tokens.space[2],
        minHeight = 60.dp,
    ) {
        BasicText(name, style = Type.bodyMStrong.copy(color = p.textPrimary), maxLines = 1)
        if (native != null) BasicText(native, style = Type.bodyM.copy(color = p.textSecondary), maxLines = 1)
        Spacer(Modifier.weight(1f))
        if (selected) TercumanIcon("check", p.textPrimary, Modifier.size(20.dp))
    }
}

@Composable
private fun RowFrame(modifier: Modifier, gap: Dp, minHeight: Dp = 0.dp, content: @Composable RowScope.() -> Unit) {
    val line = LocalPalette.current.borderSubtle
    Row(
        modifier
            .fillMaxWidth()
            .heightIn(min = minHeight)
            .drawBehind {
                val stroke = 1.dp.toPx()
                drawLine(line, Offset(0f, size.height - stroke / 2), Offset(size.width, size.height - stroke / 2), stroke)
            }
            .padding(vertical = Tokens.space[4]),
        horizontalArrangement = Arrangement.spacedBy(gap),
        verticalAlignment = Alignment.CenterVertically,
        content = content,
    )
}

/**
 * The search box of History: 46 dp, `surface/sunken`, 12 dp corners; the search icon at the leading edge, then
 * [query] in Body/M, or [placeholder] in `text/tertiary` while it is empty.
 */
@Composable
fun SearchField(query: String, onQueryChange: (String) -> Unit, placeholder: String, modifier: Modifier = Modifier) {
    val p = LocalPalette.current
    Row(
        modifier
            .fillMaxWidth()
            .height(46.dp)
            .background(p.surfaceSunken, RoundedCornerShape(Tokens.radius.getValue("12")))
            .padding(horizontal = Tokens.space[3]),
        horizontalArrangement = Arrangement.spacedBy(Tokens.space[2]),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        TercumanIcon("search", p.textSecondary, Modifier.size(20.dp))
        Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
            BasicTextField(
                value = query,
                onValueChange = onQueryChange,
                modifier = Modifier.fillMaxWidth().semantics { contentDescription = placeholder },
                textStyle = Type.bodyM.copy(color = p.textPrimary, textAlign = TextAlign.Start),
                singleLine = true,
                cursorBrush = SolidColor(p.textPrimary),
            )
            if (query.isEmpty()) BasicText(placeholder, style = Type.bodyM.copy(color = p.textTertiary), maxLines = 1)
        }
    }
}

/**
 * The top bar of an inner screen, 52 dp: the way back at the leading edge (the right in right-to-left), the
 * [title] centred in Title/M, and an optional [action] (40 dp) at the trailing edge.
 */
@Composable
fun NavBar(
    title: String?,
    onBack: () -> Unit,
    backDescription: String,
    modifier: Modifier = Modifier,
    action: (@Composable () -> Unit)? = null,
) {
    val p = LocalPalette.current
    val back = if (LocalLayoutDirection.current == LayoutDirection.Rtl) "chevron-right" else "chevron-left"
    Row(
        modifier.fillMaxWidth().height(52.dp).padding(horizontal = Tokens.space[2]),
        horizontalArrangement = Arrangement.spacedBy(Tokens.space[1]),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        IconButton(back, tonal = false, contentDescription = backDescription, onClick = onBack)
        BasicText(
            title ?: "",
            Modifier.weight(1f),
            style = Type.titleM.copy(color = p.textPrimary, textAlign = TextAlign.Center),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Box(Modifier.width(40.dp), contentAlignment = Alignment.Center) { action?.invoke() }
    }
}

/**
 * The top of a list screen (History, Settings): a 52 dp bar with the way back at the leading edge (the right in
 * right-to-left), then [title] in Display/Hero, 24 dp from the sides. For a screen reader the title is a heading.
 */
@Composable
fun ScreenHeader(title: String, onBack: () -> Unit, backDescription: String, modifier: Modifier = Modifier) {
    val p = LocalPalette.current
    val back = if (LocalLayoutDirection.current == LayoutDirection.Rtl) "chevron-right" else "chevron-left"
    Column(modifier.fillMaxWidth()) {
        Row(
            Modifier.fillMaxWidth().height(52.dp).padding(horizontal = Tokens.space[2]),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(back, tonal = false, contentDescription = backDescription, onClick = onBack)
        }
        BasicText(
            title,
            Modifier.fillMaxWidth().padding(horizontal = Tokens.space[6]).semantics { heading() },
            style = Type.displayHero.copy(color = p.textPrimary, textAlign = TextAlign.Start),
        )
    }
}

/** The name of a group of rows: Label/M in `text/secondary` at the leading edge; a heading for a screen reader. */
@Composable
fun SectionHeader(text: String, modifier: Modifier = Modifier) {
    BasicText(
        text,
        modifier.fillMaxWidth().semantics { heading() },
        style = Type.labelM.copy(color = LocalPalette.current.textSecondary, textAlign = TextAlign.Start),
    )
}

/**
 * Two or more choices side by side ([labels], the first at the leading edge) in a `surface/sunken` track with 12 dp
 * corners; the one at [selected] is raised on a `surface/raised` segment with 8 dp corners, its label in
 * `text/primary`, the others' in `text/secondary`, Label/L, centred. Each segment is as wide as the others and at
 * least 44 dp high, the track's whole height being its touch target (the raised segment sits 4 dp inside it); a
 * label that does not fit wraps and the track grows. For a screen reader each segment is a radio button.
 */
@Composable
fun Segmented(labels: List<String>, selected: Int, onSelect: (Int) -> Unit, modifier: Modifier = Modifier) {
    val p = LocalPalette.current
    Row(
        modifier
            .fillMaxWidth()
            .height(IntrinsicSize.Min)
            .background(p.surfaceSunken, RoundedCornerShape(Tokens.radius.getValue("12")))
            .padding(horizontal = Tokens.space[0]),
    ) {
        labels.forEachIndexed { i, label ->
            val chosen = i == selected
            Box(
                Modifier
                    .weight(1f)
                    .fillMaxHeight()
                    .heightIn(min = 44.dp)
                    .selectable(selected = chosen, role = Role.RadioButton, onClick = { onSelect(i) })
                    .padding(vertical = Tokens.space[1], horizontal = Tokens.space[0]),
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    Modifier
                        .fillMaxWidth()
                        .fillMaxHeight()
                        .then(
                            if (chosen) Modifier.background(p.surfaceRaised, RoundedCornerShape(Tokens.radius.getValue("8")))
                            else Modifier,
                        )
                        .padding(horizontal = Tokens.space[2], vertical = Tokens.space[1]),
                    contentAlignment = Alignment.Center,
                ) {
                    BasicText(
                        label,
                        Modifier.wrapContentHeight(),
                        style = Type.labelL.copy(color = if (chosen) p.textPrimary else p.textSecondary, textAlign = TextAlign.Center),
                    )
                }
            }
        }
    }
}
