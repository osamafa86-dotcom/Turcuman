package org.emdatra.tercuman.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertTrue

class SmokeTest {
    @Test
    fun repositoryRootHoldsTheProtocolFixtures() {
        assertTrue(File(System.getProperty("repo.root"), "protocol/fixtures/rent-dialogue.jsonl").exists())
    }
}
