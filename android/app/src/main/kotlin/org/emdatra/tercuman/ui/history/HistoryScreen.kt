package org.emdatra.tercuman.ui.history

import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.runtime.Composable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.getValue
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlin.math.roundToInt
import org.emdatra.tercuman.core.HistoryRow
import org.emdatra.tercuman.core.HistorySection
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.components.ScreenHeader
import org.emdatra.tercuman.ui.components.SearchField
import org.emdatra.tercuman.ui.components.SectionHeader
import org.emdatra.tercuman.ui.components.SessionRow
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.SystemBarIcons
import org.emdatra.tercuman.ui.theme.TercumanIcon
import org.emdatra.tercuman.ui.theme.TercumanTheme
import org.emdatra.tercuman.ui.theme.Tokens
import org.emdatra.tercuman.ui.theme.systemMode

// Figma Android A3 and iOS 11 History (spec §5 "History"; iOS ruling I35).

/** How far a row must be swiped (from its trailing edge towards its leading one) to be deleted when it is let go. */
private val DELETE_DISTANCE = 96.dp

/** History on [viewModel]: [onOpen] gets the id of the conversation tapped. */
@Composable
fun HistoryRoute(viewModel: HistoryViewModel, onOpen: (Long) -> Unit, onBack: () -> Unit) {
    val sections by viewModel.sections.collectAsStateWithLifecycle()
    val query by viewModel.query.collectAsStateWithLifecycle()
    LifecycleEventEffect(Lifecycle.Event.ON_START) { viewModel.refresh() }
    HistoryScreen(
        sections = sections,
        query = query,
        onQueryChange = viewModel::search,
        onOpen = onOpen,
        onDelete = viewModel::delete,
        onBack = onBack,
    )
}

/**
 * History as drawn (Figma Android A3, iOS 11), in the system setting's mode, right to left: the way back and
 * `history.title`, the search field, then [sections] under their day headers, newest first, each row a
 * `SessionRow` (title; the guest language's Arabic name; the start's time) that opens its conversation. A row is
 * deleted, with no confirmation, by the platform's trailing swipe (end to start: in this right-to-left screen the
 * row is dragged to the right, uncovering its delete action at its trailing edge, the left; ruling A70, iOS I49) or
 * by the screen reader's custom action `a11y.delete`. The bar, title and search field stay put; the list scrolls under them, and the whole screen
 * keeps above the keyboard (safe-drawing insets include it). An empty history shows the title and the search field
 * only.
 */
@Composable
fun HistoryScreen(
    sections: List<HistorySection>,
    query: String,
    onQueryChange: (String) -> Unit,
    onOpen: (Long) -> Unit,
    onDelete: (Long) -> Unit,
    onBack: () -> Unit,
) {
    val strings = LocalStrings.current
    val mode = systemMode()
    SystemBarIcons(statusBarOver = mode, navigationBarOver = mode)
    TercumanTheme(mode) {
        val p = LocalPalette.current
        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
            Column(Modifier.fillMaxSize().background(p.surfaceBase).windowInsetsPadding(WindowInsets.safeDrawing)) {
                ScreenHeader(strings.get("history.title", Lang.ar), onBack, strings.get("a11y.back", Lang.ar))
                SearchField(
                    query,
                    onQueryChange,
                    strings.get("history.search", Lang.ar),
                    Modifier.padding(start = Tokens.space[6], end = Tokens.space[6], top = Tokens.space[5]),
                )
                val deleteLabel = strings.get("a11y.delete", Lang.ar)
                LazyColumn(Modifier.fillMaxWidth().weight(1f)) {
                    for (section in sections) {
                        item(key = "day ${section.header}") {
                            SectionHeader(
                                section.header,
                                Modifier.padding(start = Tokens.space[6], end = Tokens.space[6], top = Tokens.space[5]),
                            )
                        }
                        items(section.rows, key = { it.id }) { row ->
                            SwipeToDelete(onDelete = { onDelete(row.id) }) {
                                HistoryRowItem(row, deleteLabel, onOpen = { onOpen(row.id) }, onDelete = { onDelete(row.id) })
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun HistoryRowItem(row: HistoryRow, deleteLabel: String, onOpen: () -> Unit, onDelete: () -> Unit) {
    SessionRow(
        title = row.title,
        meta = row.meta,
        time = row.time,
        onClick = onOpen,
        modifier = Modifier
            .background(LocalPalette.current.surfaceBase)
            .padding(horizontal = Tokens.space[6])
            .semantics {
                customActions = listOf(CustomAccessibilityAction(deleteLabel) { onDelete(); true })
            },
    )
}

/**
 * A row with the platform's trailing swipe to delete (Compose's `EndToStart`): it follows a horizontal drag from its
 * end towards its start — to the right in right-to-left, to the left in left-to-right — and the strip it uncovers at
 * its trailing edge (the left in right-to-left) shows the trash icon on `me/solid`. Let go farther than
 * [DELETE_DISTANCE], it calls [onDelete] and goes back into place (the list drops it once the store has deleted it;
 * a delete that fails leaves it where it was). A drag the other way does nothing.
 */
@Composable
private fun SwipeToDelete(onDelete: () -> Unit, content: @Composable () -> Unit) {
    val p = LocalPalette.current
    val delete by rememberUpdatedState(onDelete)
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    // How far the row is moved from its end towards its start, in pixels (never negative).
    var moved by remember { mutableFloatStateOf(0f) }
    Box(
        Modifier
            .fillMaxWidth()
            .clipToBounds()
            .pointerInput(rtl) {
                val limit = DELETE_DISTANCE.toPx()
                detectHorizontalDragGestures(
                    onDragEnd = {
                        if (moved >= limit) delete()
                        moved = 0f
                    },
                    onDragCancel = { moved = 0f },
                ) { change, dx ->
                    change.consume()
                    // End to start: in right-to-left the start is the right, so a drag to the right moves the row.
                    val endToStart = if (rtl) dx else -dx
                    moved = (moved + endToStart).coerceIn(0f, size.width.toFloat())
                }
            },
    ) {
        if (moved > 0f) {
            Box(
                Modifier.matchParentSize().background(p.meSolid).padding(horizontal = Tokens.space[6]),
                contentAlignment = Alignment.CenterEnd,
            ) {
                TercumanIcon("trash", p.textOnAccent, Modifier.size(22.dp))
            }
        }
        Box(Modifier.fillMaxWidth().absoluteOffset { IntOffset(if (rtl) moved.roundToInt() else -moved.roundToInt(), 0) }) {
            content()
        }
    }
}
