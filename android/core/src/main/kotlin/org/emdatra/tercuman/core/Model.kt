package org.emdatra.tercuman.core

import kotlinx.serialization.Serializable

enum class Lang { ar, tr, en }
enum class Who { me, guest }
enum class Phase { idle, hearing, translating, speaking, paused }
enum class Connection { connecting, online, reconnecting, offline }
enum class ListenMode { auto, ptt }
enum class Voice { calm, clear }
enum class PlaybackState { started, ended }
enum class DropReason { echo, noise }

/** `start`/`end` are UTF-16 code-unit offsets, `end` exclusive; equal `n` links a source word to its translation. */
@Serializable
data class Flag(val n: Int, val start: Int, val end: Int)

data class LanguagePair(val mine: Lang, val guest: Lang)
