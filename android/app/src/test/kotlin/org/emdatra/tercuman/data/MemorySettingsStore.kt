package org.emdatra.tercuman.data

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/** Settings held in memory, for view-model tests. */
class MemorySettingsStore(initial: Settings = Settings()) : SettingsStore {
    private val state = MutableStateFlow(initial)
    override val settings: Flow<Settings> = state.asStateFlow()

    val current: Settings get() = state.value

    override suspend fun update(f: (Settings) -> Settings) = state.update(f)
}
