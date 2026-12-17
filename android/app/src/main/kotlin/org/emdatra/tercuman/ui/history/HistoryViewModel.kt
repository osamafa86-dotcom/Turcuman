package org.emdatra.tercuman.ui.history

import androidx.lifecycle.ViewModel
import java.time.ZoneId
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import org.emdatra.tercuman.core.HistorySection
import org.emdatra.tercuman.core.SavedConversation
import org.emdatra.tercuman.core.Strings
import org.emdatra.tercuman.core.historySections
import org.emdatra.tercuman.data.HistoryStore

/**
 * What the history screen lists (spec §5 "History"; iOS ruling I35): the store's conversations for [query], in day
 * sections with the texts of `:core` (`historySections`), counted from [now] in [zone]. The store's list is followed
 * while the view-model lives, so a delete — here, in settings, or by the conversation — shows at once and a day left
 * without a conversation loses its header.
 *
 * A store that fails changes nothing on the screen: a list that cannot be read keeps the sections already shown (none
 * if nothing was read yet), a delete that fails keeps its row; nothing is shown to the user and nothing is thrown.
 * Run [scope] on the main thread; it is cancelled when the view-model is cleared.
 */
class HistoryViewModel(
    private val store: HistoryStore,
    private val strings: Strings,
    private val now: () -> Long,
    private val zone: () -> ZoneId,
    private val scope: CoroutineScope,
) : ViewModel() {
    private val _query = MutableStateFlow("")
    val query: StateFlow<String> = _query.asStateFlow()

    private val _sections = MutableStateFlow<List<HistorySection>>(emptyList())
    val sections: StateFlow<List<HistorySection>> = _sections.asStateFlow()

    /** The store's latest answer, kept to place it in days again ([refresh]). */
    private var listed: List<SavedConversation>? = null

    init {
        scope.launch {
            _query.collectLatest { q ->
                try {
                    store.list(q).collect { conversations ->
                        listed = conversations
                        refresh()
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    // Kept as shown; the next query or change reads again.
                }
            }
        }
    }

    /** The text in the search field. */
    fun search(query: String) {
        _query.value = query
    }

    /** Places the conversations in days again from [now] (the screen is shown again: "today" may have moved). */
    fun refresh() {
        val conversations = listed ?: return
        _sections.value = historySections(conversations, now(), zone(), strings)
    }

    /** Deletes conversation [id] (a swiped row, or the screen reader's `a11y.delete`), with no confirmation. */
    fun delete(id: Long) {
        scope.launch {
            try {
                store.delete(id)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // The row stays.
            }
        }
    }

    override fun onCleared() = scope.cancel()
}
