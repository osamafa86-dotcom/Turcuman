package org.emdatra.tercuman.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/** Interface copy from `design/strings.json` (`key -> { lang -> text }`). Missing copy throws; there is no fallback. */
class Strings(json: String) {
    private val table: Map<String, Map<String, String>> =
        Json.parseToJsonElement(json).jsonObject.mapValues { (_, langs) ->
            langs.jsonObject.mapValues { it.value.jsonPrimitive.content }
        }

    val keys: Set<String> get() = table.keys

    /** The text of [key] in [lang], with each `{name}` replaced by `args[name]`. Throws if the key or its language is missing. */
    fun get(key: String, lang: Lang, args: Map<String, String> = emptyMap()): String {
        val langs = requireNotNull(table[key]) { "missing string key: $key" }
        val text = requireNotNull(langs[lang.name]) { "string $key has no text in $lang" }
        return args.entries.fold(text) { acc, (name, value) -> acc.replace("{$name}", value) }
    }

    /** The name of [of] written in [inLang]; where the file has no such spelling, the language's own name. */
    fun languageName(of: Lang, inLang: Lang): String {
        val langs = requireNotNull(table["languages.name.${of.name}"]) { "missing string key: languages.name.${of.name}" }
        return langs[inLang.name] ?: langs.getValue(of.name)
    }

    companion object {
        /** Loads the copy of `design/strings.json` packed into this module's resources. */
        fun load(): Strings {
            val stream = requireNotNull(Strings::class.java.getResourceAsStream("/strings.json")) { "strings.json is not on the class path" }
            return Strings(stream.use { it.readBytes().decodeToString() })
        }
    }
}
