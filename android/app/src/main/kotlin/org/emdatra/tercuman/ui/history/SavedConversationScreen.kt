package org.emdatra.tercuman.ui.history

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.LayoutDirection
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import java.time.ZoneId
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import org.emdatra.tercuman.core.Caption
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.SavedConversation
import org.emdatra.tercuman.core.SavedExchange
import org.emdatra.tercuman.core.Strings
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.core.savedCopyText
import org.emdatra.tercuman.core.savedMeta
import org.emdatra.tercuman.core.savedTitle
import org.emdatra.tercuman.data.HistoryStore
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.components.ExchangeBlock
import org.emdatra.tercuman.ui.components.IconButton
import org.emdatra.tercuman.ui.components.NavBar
import org.emdatra.tercuman.ui.components.PrimaryButton
import org.emdatra.tercuman.ui.components.SecondaryButton
import org.emdatra.tercuman.ui.components.StatusCaption
import org.emdatra.tercuman.ui.conversation.captionLook
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.SystemBarIcons
import org.emdatra.tercuman.ui.theme.TercumanTheme
import org.emdatra.tercuman.ui.theme.Tokens
import org.emdatra.tercuman.ui.theme.Type
import org.emdatra.tercuman.ui.theme.systemMode

// Figma iOS 12 Saved conversation (spec §5 "History"; iOS rulings I36, I37, I50).

/** Builds the replay logic of one saved conversation, running in the given scope (`AppContainer.replayController`). */
fun interface ReplayFactory {
    fun create(pair: LanguagePair, exchanges: List<SavedExchange>, scope: CoroutineScope): ReplayController
}

/** What the saved-conversation screen holds. */
sealed interface SavedPage {
    /** The store is being read. */
    data object Loading : SavedPage

    /** The store has no conversation under this id (deleted since the list was drawn, a stale route), or could not be read. */
    data object Missing : SavedPage

    /** The conversation as read when the screen was opened, and the screen's one replay logic. */
    class Shown(val conversation: SavedConversation, val exchanges: List<SavedExchange>, val controller: ReplayController) : SavedPage
}

/**
 * The saved-conversation screen's state for one visit of saved conversation [id]: it reads the conversation and its
 * exchanges once and builds its one [ReplayController] (through [replays], in [scope]) once, so neither a
 * recomposition nor a configuration change builds another. A conversation that is not there, or a store that fails,
 * gives [SavedPage.Missing] and no controller: the screen then leaves at once.
 *
 * [shutDown] ends the replay (`bye`, the slot, the player and the route let go); it is called at every exit of the
 * screen and when the view-model is cleared, and a later replay tap opens a session again (iOS ruling I50). Run
 * [scope] on the main thread; it is cancelled when the view-model is cleared.
 */
class SavedConversationViewModel(
    private val id: Long,
    private val history: HistoryStore,
    private val replays: ReplayFactory,
    private val scope: CoroutineScope,
) : ViewModel() {
    private val _page = MutableStateFlow<SavedPage>(SavedPage.Loading)
    val page: StateFlow<SavedPage> = _page.asStateFlow()

    init {
        scope.launch {
            _page.value = try {
                val conversation = history.conversation(id)
                if (conversation == null) {
                    SavedPage.Missing
                } else {
                    val exchanges = history.exchanges(id)
                    val pair = LanguagePair(conversation.mine, conversation.guest)
                    SavedPage.Shown(conversation, exchanges, replays.create(pair, exchanges, scope))
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                SavedPage.Missing
            }
        }
    }

    /** Plays line [line] again (its button is enabled only when the controller offers it). */
    fun replay(line: Int) {
        (_page.value as? SavedPage.Shown)?.controller?.replay(line)
    }

    /** The screen is left, or the app left the front: the replay session closes now. Idempotent. */
    fun shutDown() {
        (_page.value as? SavedPage.Shown)?.controller?.shutDown()
    }

    override fun onCleared() {
        shutDown()
        scope.cancel()
    }
}

/**
 * The saved conversation on [viewModel]. Every exit ends with the replay shut down (iOS ruling I50): [onBack] and
 * [onContinue] (the screen's own buttons) shut it down before they navigate; the system back and any other way the
 * screen's back-stack entry stops — the app leaving the front included — shut it down at `ON_STOP`; leaving the
 * composition shuts it down; clearing the view-model shuts it down. A conversation that is missing calls [onMissing]
 * at once, so no empty saved screen is shown.
 */
@Composable
fun SavedConversationRoute(
    viewModel: SavedConversationViewModel,
    now: () -> Long,
    zone: ZoneId,
    onBack: () -> Unit,
    onContinue: (Long) -> Unit,
    onMissing: () -> Unit,
) {
    val page by viewModel.page.collectAsStateWithLifecycle()
    val missing by rememberUpdatedState(onMissing)
    val owner = LocalLifecycleOwner.current
    DisposableEffect(owner, viewModel) {
        val observer = LifecycleEventObserver { _, event -> if (event == Lifecycle.Event.ON_STOP) viewModel.shutDown() }
        owner.lifecycle.addObserver(observer)
        onDispose {
            owner.lifecycle.removeObserver(observer)
            viewModel.shutDown()
        }
    }
    when (val p = page) {
        SavedPage.Loading -> SavedBackground()
        SavedPage.Missing -> {
            SavedBackground()
            LaunchedEffect(Unit) { missing() }
        }
        is SavedPage.Shown -> {
            val ui by p.controller.ui.collectAsStateWithLifecycle()
            val context = LocalContext.current
            val strings = LocalStrings.current
            val text = savedCopyText(p.exchanges)
            val c = p.conversation
            SavedConversationScreen(
                ui = ui,
                title = savedTitle(c.startedAt, now(), zone, strings),
                meta = savedMeta(LanguagePair(c.mine, c.guest), strings),
                onReplay = viewModel::replay,
                onBack = {
                    viewModel.shutDown()
                    onBack()
                },
                onContinue = {
                    viewModel.shutDown()
                    onContinue(c.id)
                },
                onCopy = { copyText(context, strings.get("saved.copy", Lang.ar), text) },
                onShare = { shareText(context, text) },
            )
        }
    }
}

/** Only the screen's background, while the store is read or before a missing conversation's screen leaves. */
@Composable
private fun SavedBackground() {
    val mode = systemMode()
    SystemBarIcons(statusBarOver = mode, navigationBarOver = mode)
    TercumanTheme(mode) { Box(Modifier.fillMaxSize().background(LocalPalette.current.surfaceBase)) }
}

/**
 * The saved conversation as drawn (Figma iOS 12), in the system setting's mode, right to left. The bar: the way
 * back, [title] (the day as History writes it, ` · `, the start's time) and the share button (`a11y.share`); under
 * it [meta] (the two languages' Arabic names); then the lines of [ui] (`ExchangeBlock`: the speaker's marker, the
 * Arabic text above the other language's, whoever spoke), each with its replay button when it has a translation,
 * disabled when the controller does not offer it. At the bottom the replay's status caption when there is one, in
 * Arabic, then `saved.continue` and `saved.copy`.
 */
@Composable
fun SavedConversationScreen(
    ui: ReplayUi,
    title: String,
    meta: String,
    onReplay: (Int) -> Unit,
    onBack: () -> Unit,
    onContinue: () -> Unit,
    onCopy: () -> Unit,
    onShare: () -> Unit,
) {
    val strings = LocalStrings.current
    val mode = systemMode()
    SystemBarIcons(statusBarOver = mode, navigationBarOver = mode)
    TercumanTheme(mode) {
        val p = LocalPalette.current
        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
            Column(Modifier.fillMaxSize().background(p.surfaceBase).windowInsetsPadding(WindowInsets.safeDrawing)) {
                NavBar(title, onBack, strings.get("a11y.back", Lang.ar)) {
                    IconButton("share", tonal = false, contentDescription = strings.get("a11y.share", Lang.ar), onClick = onShare)
                }
                LazyColumn(
                    Modifier.fillMaxWidth().weight(1f),
                    contentPadding = PaddingValues(
                        start = Tokens.space[6], end = Tokens.space[6], top = Tokens.space[3], bottom = Tokens.space[5],
                    ),
                    verticalArrangement = Arrangement.spacedBy(Tokens.space[5]),
                ) {
                    item(key = "meta") {
                        BasicText(
                            meta,
                            Modifier.fillMaxWidth(),
                            style = Type.caption.copy(color = p.textSecondary, textAlign = TextAlign.Start),
                        )
                    }
                    itemsIndexed(ui.lines) { index, line ->
                        SavedLine(line, index, active = ui.waiting == index || ui.playing == index, onReplay, strings)
                    }
                }
                Column(
                    Modifier.fillMaxWidth().padding(start = Tokens.space[6], end = Tokens.space[6], top = Tokens.space[3], bottom = Tokens.space[3]),
                    verticalArrangement = Arrangement.spacedBy(Tokens.space[3]),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    ui.caption?.let { kind ->
                        // The app's one caption rule (no speaker here): offline, ended and limit get the no-connection icon.
                        val caption = Caption(strings.get(kind.key, Lang.ar), kind = kind)
                        val look = captionLook(caption, speaker = null)
                        StatusCaption(caption, role = look.role, icon = look.icon)
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(Tokens.space[3])) {
                        PrimaryButton(strings.get("saved.continue", Lang.ar), onContinue, Modifier.weight(1f))
                        SecondaryButton(strings.get("saved.copy", Lang.ar), onCopy, Modifier.weight(1f))
                    }
                }
            }
        }
    }
}

/**
 * One saved line; for a screen reader its two texts are one node, described with the stored texts (A38). Its replay
 * button is [active] while its replay is asked for or playing, so the tap is seen at once (iOS ruling I38).
 */
@Composable
private fun SavedLine(line: SavedLineUi, index: Int, active: Boolean, onReplay: (Int) -> Unit, strings: Strings) {
    val speaker = strings.get(if (line.who == Who.me) "a11y.speaker.me" else "a11y.speaker.guest", Lang.ar)
    val spoken = listOf(speaker, line.arabic, line.other).filter { it.isNotEmpty() }.joinToString("\n")
    ExchangeBlock(
        role = line.who,
        text = line.arabic,
        otherLanguage = line.other,
        live = false,
        onReplay = if (line.replay == ReplayOffer.hidden) null else { { onReplay(index) } },
        replayEnabled = line.replay == ReplayOffer.enabled,
        replayActive = active,
        replayDescription = strings.get("a11y.replay", Lang.ar),
        textSemantics = { contentDescription = spoken },
    )
}

/** Puts [text] on the system clipboard, under [label]. */
fun copyText(context: Context, label: String, text: String) {
    val clipboard = context.getSystemService(ClipboardManager::class.java) ?: return
    clipboard.setPrimaryClip(ClipData.newPlainText(label, text))
}

/** Offers [text] to the system's share sheet (`ACTION_SEND`, `text/plain`). */
fun shareText(context: Context, text: String) {
    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
    val chooser = Intent.createChooser(send, null)
    if (context !is Activity) chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    context.startActivity(chooser)
}
