package org.emdatra.tercuman.ui.conversation

import androidx.lifecycle.ViewModel
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.emdatra.tercuman.SessionSlot
import org.emdatra.tercuman.audio.AudioInterruption
import org.emdatra.tercuman.audio.AudioRoute
import org.emdatra.tercuman.audio.Mic
import org.emdatra.tercuman.audio.PlaybackEvent
import org.emdatra.tercuman.audio.Player
import org.emdatra.tercuman.core.AudioEvent
import org.emdatra.tercuman.core.Caption
import org.emdatra.tercuman.core.ClientMsg
import org.emdatra.tercuman.core.Connection
import org.emdatra.tercuman.core.ConversationState
import org.emdatra.tercuman.core.EndReason
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.Line
import org.emdatra.tercuman.core.ListenMode
import org.emdatra.tercuman.core.Phase
import org.emdatra.tercuman.core.PlaybackState
import org.emdatra.tercuman.core.SavedExchange
import org.emdatra.tercuman.core.SessionClient
import org.emdatra.tercuman.core.Side
import org.emdatra.tercuman.core.Strings
import org.emdatra.tercuman.core.Utterance
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.core.halfLines
import org.emdatra.tercuman.core.statusCaption
import org.emdatra.tercuman.data.HistoryStore
import org.emdatra.tercuman.data.Settings
import org.emdatra.tercuman.data.SettingsStore
import org.emdatra.tercuman.ui.components.SeamState

/** Everything the conversation screen draws. */
data class ConversationUi(
    val owner: List<Line>,
    val guest: List<Line>,
    val ownerCaption: Caption?,
    val guestCaption: Caption?,
    val seam: SeamState,
    /**
     * Whose turn the phase belongs to while it is hearing, translating or speaking; null otherwise. From the session
     * state, in both modes: the captions take this person's colour.
     */
    val speaker: Who?,
    val pair: LanguagePair,
    val mode: ListenMode,
    val handheld: Boolean,
    /** The guest's speaker button: [canReplay] and a latest translation for the guest of at most 2000 characters. */
    val canReplayForGuest: Boolean,
    /** The open fix sheet, or null. */
    val fix: FixUi?,
    /** Not null while the connection has ended and is not retried: a tap on the seam or caption starts a new session. */
    val ended: EndReason?,
    /** Replay controls are enabled: online and not paused. */
    val canReplay: Boolean,
)

/** The fix sheet of flag [flag] of utterance [id]: the word as heard and the alternatives once they have arrived. */
data class FixUi(val id: String, val flag: Int, val heard: String, val options: List<String>)

/** Builds the session client of one conversation, running in [scope]; `AppContainer.newSession` in the app. */
fun interface SessionFactory {
    fun create(
        scope: CoroutineScope,
        hello: () -> ClientMsg.Hello,
        pair: () -> LanguagePair,
        initial: List<Utterance>,
    ): SessionClient
}

/**
 * The conversation screen's state and actions (spec §5 "Controls", "Connection", "Recording", "History").
 *
 * Not thread-safe: call it, and run [scope], on the main thread; the session client, the microphone, the player
 * and the audio route are all called from here on that thread. The session is **held** — `pause` sent, microphone
 * and player stopped — while the user has paused, the screen is hidden, an audio interruption is in progress, the
 * microphone or audio focus could not be had, or the connection has ended. The connection is kept while held.
 */
class ConversationViewModel(
    private val sessions: SessionFactory,
    private val slot: SessionSlot,
    private val mic: Mic,
    private val player: Player,
    private val route: AudioRoute,
    private val settingsStore: SettingsStore,
    private val history: HistoryStore,
    private val strings: Strings,
    private val now: () -> Long,
    private val scope: CoroutineScope,
    /** Where saves run: it outlives the view-model, so a save that has been asked for is never cancelled. */
    private val saveScope: CoroutineScope,
    /** Called with the count of undecodable server messages each time it grows (a debug log in the app). */
    private val onUndecoded: (Int) -> Unit = {},
) : ViewModel() {
    /** What is on the screen: one session client, its language pair, and where it is saved. */
    private inner class Conversation(
        val pair: LanguagePair,
        initial: List<Utterance>,
        var startedAt: Long?,
        var savedId: Long?,
    ) {
        val scope = CoroutineScope(this@ConversationViewModel.scope.coroutineContext + SupervisorJob(parentJob))
        val client: SessionClient = sessions.create(scope, { hello(pair) }, { pair }, initial)
        var seen: ConversationState = client.state.value
        var wasOnline = false

        /** Its saved copy was deleted from the history: it is never saved again (A34, iOS ruling I33). */
        var deleted = false

        /**
         * The ids whose audio this conversation's session gave the player and whose end the player has not reported
         * yet, each with whether it has started: the only ids it reports `playback` for (A66). Another holder's
         * replays (`r1`, …) are never among them. An id leaves at its `Ended`; when the player is emptied or the
         * session ends, the ids that never started leave too (the player reports nothing more for them, and an `Ended`
         * comes once per `Started`), so the map holds only what is still in the player.
         */
        val inPlayer = mutableMapOf<String, Boolean>()

        /** The player was emptied, or the session ended: the ids that never started will get no event. */
        fun forgetUnstarted() {
            inPlayer.values.removeAll { started -> !started }
        }
    }

    /** How many ids of the conversation's session the player still holds, as far as the view-model knows (tests). */
    internal val idsInPlayer: Int get() = conversation?.inPlayer?.size ?: 0

    private val parentJob: Job? get() = scope.coroutineContext[Job]

    private var settings: Settings? = null
    private var conversation: Conversation? = null

    // Why the session is held (see the class comment); [ended] is read from the client.
    private var hidden = true
    private var hiddenAt: Long? = null
    private var userPaused = false
    private var interrupted = false
    private var noMicrophone = false

    /** Route acquired, microphone running and `resume` sent. */
    private var running = false

    /** The route was acquired and not released by us since (the router may have let go by itself; that is harmless). */
    private var acquired = false

    /** The push-to-talk button that is down; forgotten when the session becomes held or the connection drops. */
    private var pressed: Who? = null

    /** The open fix sheet: utterance id and flag. */
    private var fixTarget: Pair<String, Int>? = null

    private var replays = 0

    /** The values the engine has: those of the last `hello`, then of each `config`. */
    private var engineHas: Settings? = null

    private var undecoded = 0
    private val saving = Mutex()

    private val _ui = MutableStateFlow(build())
    val ui: StateFlow<ConversationUi> = _ui.asStateFlow()

    init {
        scope.launch { settingsStore.settings.collect(::onSettings) }
        scope.launch { player.events.collect(::onPlayback) }
        scope.launch { route.interruptions.collect(::onInterruption) }
    }

    // --- screen ---

    /**
     * The conversation screen is visible (`ON_START`). A conversation deleted from the history meanwhile is cleared
     * without being saved again (A34); one hidden for 30 minutes or more is saved and cleared; otherwise the session
     * resumes, unless the user had paused. Whether a saved conversation is still in the history is asked of the store
     * before it is shown again.
     */
    fun onVisible() {
        val at = hiddenAt
        hidden = false
        hiddenAt = null
        interrupted = false
        noMicrophone = false
        val current = conversation
        if (current != null && settings != null) {
            when {
                current.deleted -> newConversation(current.pair, saveOld = false)
                at != null && now() - at >= NEW_CONVERSATION_AFTER_MS -> newConversation(current.pair)
                current.savedId == null -> show(current)
                else -> scope.launch {
                    val deleted = isDeleted(current)
                    if (conversation !== current || hidden) return@launch
                    if (deleted) newConversation(current.pair, saveOld = false) else show(current)
                    refresh()
                }
            }
        }
        refresh()
    }

    /** The conversation screen is no longer visible (`ON_STOP`): pause, keep the connection, save. */
    fun onHidden() {
        if (hidden) return
        hidden = true
        hiddenAt = now()
        conversation?.let {
            it.client.setVisible(false)
            reconcile()
            save(it)
        }
        refresh()
    }

    // --- controls ---

    /**
     * The seam, the handheld listen button and the ended caption. Ended: a new session. Not online (connecting
     * or reconnecting): nothing, so a pause set before a drop survives it and none is set during it (A47). Auto
     * mode: pause when running; when paused for any reason, resume. Push-to-talk: nothing (the seam is Off).
     */
    fun toggleListening() {
        val current = conversation ?: return
        val s = settings ?: return
        if (current.client.ended.value != null) {
            clearHolds()
            slot.take(current.client)
            current.client.start()
            reconcile()
        } else if (current.client.state.value.connection != Connection.online) {
            return
        } else if (s.mode == ListenMode.auto) {
            if (running) userPaused = true else clearHolds()
            reconcile()
        }
        refresh()
    }

    /**
     * A push-to-talk button of [who] went down or up; sent only in push-to-talk mode and while online. The seam is
     * Off in that mode, so a press on a session held only by an interruption or a missing microphone first resumes
     * it, as a seam tap would (A46); if that works the press counts.
     */
    fun talk(who: Who, down: Boolean) {
        val current = conversation ?: return
        if (settings?.mode != ListenMode.ptt) return
        if (down) {
            if (pressed != null) return
            if (!running && heldOnlyByAudio(current)) {
                clearHolds()
                reconcile()
                refresh()
            }
            if (!running) return
            if (current.client.send(ClientMsg.Ptt(who, true))) pressed = who
        } else if (pressed == who) {
            pressed = null
            current.client.send(ClientMsg.Ptt(who, false))
        }
    }

    /** Opens the fix sheet for a flag of a live utterance; archived and saved lines have none. */
    fun openFix(id: String, flag: Int) {
        val state = conversation?.client?.state?.value ?: return
        if (fixUi(state, id, flag) == null) return
        fixTarget = id to flag
        refresh()
    }

    /** Sends [replacement] (trimmed) for the open flag and closes the sheet once sent; a blank or too long text is not taken. */
    fun chooseFix(replacement: String) {
        val (id, flag) = fixTarget ?: return
        val text = replacement.trim()
        if (text.isEmpty() || text.length > MAX_FIX_CHARS) return
        // Closed only once the message is accepted for sending; offline the sheet and the typed word stay (A58).
        if (conversation?.client?.send(ClientMsg.Fix(id, flag, text)) == true) dismissFix()
    }

    /** The flagged word was right: `keep`, and the sheet closes once that is sent; offline it stays open (A58). */
    fun keepWord() {
        val (id, flag) = fixTarget ?: return
        if (conversation?.client?.send(ClientMsg.Keep(id, flag)) == true) dismissFix()
    }

    fun dismissFix() {
        fixTarget = null
        refresh()
    }

    /** A new guest language begins a new conversation (the last guest must not read it) and is kept in settings. */
    fun setGuestLanguage(lang: Lang) {
        val current = conversation ?: return
        if (lang == current.pair.guest || lang == current.pair.mine) return
        newConversation(LanguagePair(current.pair.mine, lang))
        scope.launch { settingsStore.update { it.copy(guest = lang) } }
    }

    fun setHandheld(on: Boolean) {
        scope.launch { settingsStore.update { it.copy(layoutHandheld = on) } }
    }

    /** Speaks [text] in [lang] again with the next replay id; only while replay is enabled and for 2000 characters at most. */
    fun replay(text: String, lang: Lang) {
        val current = conversation ?: return
        if (!canReplay(current) || text.length > MAX_REPLAY_CHARS) return
        replays++
        current.client.send(ClientMsg.Speak("r$replays", text, lang))
    }

    /** Replays the latest translation for the guest (whether or not it was voiced). */
    fun replayForGuest() {
        val current = conversation ?: return
        val latest = latestForGuest(current.client.state.value) ?: return
        replay(latest.target, latest.targetLang)
    }

    /**
     * Shows saved conversation [id]: the conversation on screen is saved and ends, the saved lines come first (ids
     * `h/1`, `h/2`, …), the saved pair is used and kept in settings, and what follows is saved into [id]. A history
     * that cannot be read continues nothing, as on the iPhone (`try?`): the conversation on screen stays.
     */
    fun continueSaved(id: Long) {
        scope.launch {
            val (saved, exchanges) = try {
                (history.conversation(id) ?: return@launch) to history.exchanges(id)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                return@launch
            }
            val pair = LanguagePair(saved.mine, saved.guest)
            val initial = exchanges.mapIndexed { i, e -> seeded("h/${i + 1}", e, pair) }
            newConversation(pair, initial, saved.startedAt, id)
            settingsStore.update { it.copy(guest = saved.guest) }
        }
    }

    override fun onCleared() = shutDown()

    /** Ends the session and lets go of the microphone, player and route; [onCleared]. */
    internal fun shutDown() {
        conversation?.let {
            it.client.stop()
            slot.release(it.client)
        }
        if (running) {
            running = false
            mic.stop()
            player.stopAll()
        }
        if (acquired) {
            acquired = false
            route.release()
        }
        scope.cancel()
    }

    // --- events ---

    private fun onSettings(next: Settings) {
        val previous = settings
        settings = next
        val current = conversation
        when {
            current == null -> startConversation(LanguagePair(Lang.ar, next.guest), emptyList(), null, null)
            previous == null -> if (!hidden) show(current) // made by continueSaved before the first settings
            next.guest != previous.guest && next.guest != current.pair.guest ->
                newConversation(LanguagePair(current.pair.mine, next.guest))
            else -> {
                if (next.mode != previous.mode) {
                    pressed = null
                    if (next.mode == ListenMode.ptt) userPaused = false // nothing on that screen could undo it
                    reconcile()
                }
                sendConfig(current)
            }
        }
        refresh()
    }

    /**
     * The player's events for ids of the conversation's own session, while it holds the session slot and with it the
     * phone's audio (I37, A66).
     */
    private fun onPlayback(event: PlaybackEvent) {
        val c = conversation ?: return
        if (event.id !in c.inPlayer) return
        if (event is PlaybackEvent.Ended) c.inPlayer.remove(event.id) else c.inPlayer[event.id] = true
        if (!slot.holds(c.client)) return
        val state = if (event is PlaybackEvent.Started) PlaybackState.started else PlaybackState.ended
        c.client.send(ClientMsg.Playback(event.id, state))
    }

    /** The route's interruptions, while the conversation holds the session slot (I37). */
    private fun onInterruption(event: AudioInterruption) {
        val c = conversation ?: return
        if (!slot.holds(c.client)) return
        interrupted = event == AudioInterruption.Began
        reconcile()
        refresh()
    }

    private fun onState(c: Conversation, state: ConversationState) {
        if (conversation !== c) return
        val before = c.seen
        c.seen = state
        if (c.startedAt == null && state.utterances.isNotEmpty()) c.startedAt = now()
        val online = state.connection == Connection.online
        if (online && !c.wasOnline) {
            if (!running) c.client.send(ClientMsg.Pause) // a new connection starts unpaused on the engine
            sendConfig(c)
        }
        if (!online && c.wasOnline) pressed = null
        c.wasOnline = online
        if (newlyTranslated(before, state)) save(c)
        if (c.client.undecoded > undecoded) {
            undecoded = c.client.undecoded
            onUndecoded(undecoded)
        }
        refresh()
    }

    // --- conversation ---

    private fun startConversation(pair: LanguagePair, initial: List<Utterance>, startedAt: Long?, savedId: Long?) {
        val c = Conversation(pair, initial, startedAt, savedId)
        conversation = c
        undecoded = 0
        c.scope.launch { c.client.state.collect { onState(c, it) } }
        c.scope.launch {
            c.client.ended.drop(1).collect {
                if (it != null) c.forgetUnstarted()
                if (conversation === c) {
                    reconcile()
                    refresh()
                }
            }
        }
        c.scope.launch {
            c.client.audio.collect {
                if (conversation !== c) return@collect
                if (it is AudioEvent.Start) c.inPlayer[it.id] = false
                player.handle(it)
            }
        }
        if (hidden) c.client.setVisible(false) else if (settings != null) show(c)
    }

    /** Saves (unless [saveOld] is false) and ends the conversation on screen, and begins a new one in its place. */
    private fun newConversation(
        pair: LanguagePair,
        initial: List<Utterance> = emptyList(),
        startedAt: Long? = null,
        savedId: Long? = null,
        saveOld: Boolean = true,
    ) {
        conversation?.let { old ->
            if (saveOld) save(old)
            if (running) {
                running = false
                mic.stop()
                player.stopAll()
            }
            old.client.stop()
            slot.release(old.client)
            old.scope.cancel()
        }
        conversation = null
        pressed = null
        fixTarget = null
        engineHas = null
        // A conversation begun while the screen is hidden has been out of sight from now on (iOS ruling I32).
        hiddenAt = if (hidden) now() else null
        startConversation(pair, initial, startedAt, savedId)
        refresh()
    }

    /**
     * Whether [c]'s saved copy was deleted from the history; once found, [c] stays marked as deleted. A store that
     * cannot be read deletes nothing.
     */
    private suspend fun isDeleted(c: Conversation): Boolean {
        if (c.deleted) return true
        val id = c.savedId ?: return false
        c.deleted = try {
            history.conversation(id) == null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            return false
        }
        return c.deleted
    }

    /** The screen shows [c]: it holds the slot, it is visible, and it is started unless its connection has ended. */
    private fun show(c: Conversation) {
        // Taken back from another holder, which emptied the player: nothing queued is this session's any more, and
        // the `Ended` the holder's last replay still reports is not this session's to report (A66).
        if (!slot.holds(c.client)) c.inPlayer.clear()
        slot.take(c.client)
        c.client.setVisible(true)
        if (c.client.ended.value == null) c.client.start()
        reconcile()
    }

    private fun hello(pair: LanguagePair): ClientMsg.Hello {
        val s = checkNotNull(settings) { "no session starts before the first settings" }
        engineHas = s
        return ClientMsg.Hello(mine = pair.mine, guest = pair.guest, mode = s.mode, speak = s.speak, voice = s.voice, rate = s.rate)
    }

    /** While online: one `config` with the values that differ from what the engine has. */
    private fun sendConfig(c: Conversation) {
        val has = engineHas ?: return
        val s = settings ?: return
        if (c.client.state.value.connection != Connection.online) return
        val config = ClientMsg.Config(
            mode = s.mode.takeIf { it != has.mode },
            speak = s.speak.takeIf { it != has.speak },
            voice = s.voice.takeIf { it != has.voice },
            rate = s.rate.takeIf { it != has.rate },
        )
        if (config == ClientMsg.Config()) return
        if (c.client.send(config)) engineHas = s
    }

    // --- holding ---

    /** Held by an interruption and/or a missing microphone, and by nothing else; the connection is online. */
    private fun heldOnlyByAudio(c: Conversation): Boolean =
        (interrupted || noMicrophone) && !userPaused && !hidden && c.client.ended.value == null &&
            c.client.state.value.connection == Connection.online

    private fun clearHolds() {
        userPaused = false
        interrupted = false
        noMicrophone = false
    }

    /**
     * Brings the microphone, player, route and the engine's pause in line with why the session is held. An
     * interruption alone keeps the route acquired (the router sends its end, or has let go by itself: A43); any
     * other reason releases it, and no end of an interruption can come after that.
     */
    private fun reconcile() {
        val c = conversation ?: return
        val ended = c.client.ended.value != null
        val ownHold = userPaused || hidden || noMicrophone || ended
        if (ownHold) interrupted = false
        if (ownHold || interrupted) {
            if (running) {
                running = false
                pressed = null
                if (!ended) c.client.send(ClientMsg.Pause)
                mic.stop()
                player.stopAll()
                c.forgetUnstarted()
            }
            if (ownHold && acquired) {
                acquired = false
                route.release()
            }
            return
        }
        if (running) return
        if (!route.acquire()) return failToListen(c)
        acquired = true
        if (!mic.start(::onFrame, ::onMicStopped)) return failToListen(c)
        running = true
        c.client.send(ClientMsg.Resume)
    }

    /** No microphone or no audio focus: held until the next [onVisible] or the user's tap. */
    private fun failToListen(c: Conversation) {
        noMicrophone = true
        c.client.send(ClientMsg.Pause)
        reconcile()
    }

    /**
     * The microphone stopped by itself after it started (the iPhone's `onMicStopped`): held, as when it cannot start,
     * until the next [onVisible] or the user's tap; `pause` is sent now and again on each new connection.
     */
    private fun onMicStopped() {
        if (!running) return
        noMicrophone = true
        reconcile()
        refresh()
    }

    /** Frames go to the session in both modes: the engine closes a session that gets no audio for 120 s. */
    private fun onFrame(frame: ByteArray) {
        if (running) conversation?.client?.sendAudio(frame)
    }

    // --- saving ---

    /**
     * Saves [c] when saving is on and it has a translated utterance; the first save gives the id later ones use.
     * The save runs in [saveScope], not the view-model's scope, so neither clearing the view-model nor replacing
     * the conversation cancels it (A48); [saving] still runs saves one at a time, in the order they were asked.
     * A conversation whose saved copy was deleted from the history is never written back, on any path (A34, iOS
     * ruling I33): no save of it is even asked of the store. A save that fails changes nothing; the next one tries
     * again.
     */
    private fun save(c: Conversation) {
        if (settings?.saveHistory != true) return
        val exchanges = c.client.state.value.utterances
            .filter { it.translated && it.source.isNotEmpty() && it.target.isNotEmpty() }
            .map { SavedExchange(it.who, it.source, it.target) }
        if (exchanges.isEmpty()) return
        val startedAt = c.startedAt ?: now()
        saveScope.launch {
            saving.withLock {
                if (isDeleted(c)) return@withLock
                try {
                    c.savedId = history.save(c.savedId, startedAt, c.pair, exchanges)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    // Kept as it was; the next save tries again.
                }
            }
        }
    }

    // --- what the screen shows ---

    private fun refresh() {
        _ui.value = build()
    }

    private fun build(): ConversationUi {
        val c = conversation
        val s = settings ?: Settings()
        val state = c?.client?.state?.value ?: ConversationState()
        val ended = c?.client?.ended?.value
        val pair = c?.pair ?: LanguagePair(Lang.ar, s.guest)
        val fix = fixTarget?.let { (id, flag) -> fixUi(state, id, flag) }
        if (fix == null) fixTarget = null
        val replayable = c != null && canReplay(c)
        val latest = latestForGuest(state)
        return ConversationUi(
            owner = halfLines(state, Side.owner),
            guest = halfLines(state, Side.guest),
            ownerCaption = statusCaption(state, Side.owner, pair, strings, ended),
            guestCaption = statusCaption(state, Side.guest, pair, strings, ended),
            seam = seam(state, s.mode, ended),
            speaker = speaker(state),
            pair = pair,
            mode = s.mode,
            handheld = s.layoutHandheld,
            canReplayForGuest = replayable && latest != null && latest.target.length <= MAX_REPLAY_CHARS,
            fix = fix,
            ended = ended,
            canReplay = replayable,
        )
    }

    private fun seam(state: ConversationState, mode: ListenMode, ended: EndReason?): SeamState = when {
        mode == ListenMode.ptt || state.connection != Connection.online || ended != null -> SeamState.Off
        !running || state.phase == Phase.paused -> SeamState.Paused
        state.phase == Phase.idle || state.who == null -> SeamState.Idle
        state.who == Who.me -> SeamState.Me
        else -> SeamState.Guest
    }

    private fun speaker(state: ConversationState): Who? =
        if (state.phase == Phase.hearing || state.phase == Phase.translating || state.phase == Phase.speaking) state.who else null

    private fun canReplay(c: Conversation): Boolean =
        running && c.client.state.value.connection == Connection.online

    private companion object {
        const val MAX_REPLAY_CHARS = 2000
        const val MAX_FIX_CHARS = 200
        const val NEW_CONVERSATION_AFTER_MS = 30 * 60 * 1000L

        /** The latest utterance of `me` with a translation, voiced or not. */
        fun latestForGuest(state: ConversationState): Utterance? =
            state.utterances.lastOrNull { it.who == Who.me && it.translated && it.target.isNotEmpty() }

        /** The sheet for flag [flag] of live utterance [id], or null if that flag is not (or no longer) there. */
        fun fixUi(state: ConversationState, id: String, flag: Int): FixUi? {
            if ('/' in id) return null
            val u = state.utterances.firstOrNull { it.id == id } ?: return null
            val range = u.sourceFlags.firstOrNull { it.n == flag } ?: return null
            if (range.start < 0 || range.end > u.source.length || range.start >= range.end) return null
            return FixUi(id, flag, u.source.substring(range.start, range.end), u.options[flag].orEmpty())
        }

        /** A saved exchange as a final, translated line of the new session. */
        fun seeded(id: String, e: SavedExchange, pair: LanguagePair): Utterance {
            val (source, target) = if (e.who == Who.me) pair.mine to pair.guest else pair.guest to pair.mine
            return Utterance(
                id = id, who = e.who, sourceLang = source, source = e.source, sourceFlags = emptyList(), final = true,
                targetLang = target, target = e.target, targetFlags = emptyList(), translated = true,
                options = emptyMap(), failed = null,
            )
        }

        /** Whether an utterance of the live session got its translation since [before]. */
        fun newlyTranslated(before: ConversationState, after: ConversationState): Boolean =
            after.utterances.any { u ->
                '/' !in u.id && u.translated && before.utterances.none { it.id == u.id && it.translated }
            }
    }
}
