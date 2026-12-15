package org.emdatra.tercuman.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

internal fun fixtureDir(): File = File(System.getProperty("repo.root"), "protocol/fixtures")

/** The message lines (`msg` present) of one fixture file whose `dir` is `c2s` or `s2c`. */
internal fun fixtureLines(file: File, dir: String): List<JsonObject> =
    file.readLines()
        .map { Json.parseToJsonElement(it).jsonObject }
        .filter { it["dir"]!!.jsonPrimitive.content == dir && "msg" in it }
