package org.emdatra.tercuman.core

import kotlin.test.Test
import kotlin.test.assertEquals

/** Ported from the iPhone core's `SpeechRateTests`. */
class SpeechRateTest {
    @Test fun `the engine takes three rates`() {
        assertEquals(listOf(0.85, 1.0, 1.15), SpeechRate.rates)
        assertEquals(1.0, SpeechRate.DEFAULT)
    }

    @Test fun `an accepted rate is kept`() {
        for (rate in listOf(0.85, 1.0, 1.15)) assertEquals(rate, SpeechRate.snapped(rate))
    }

    @Test fun `any other positive rate goes to the nearest`() {
        val cases = listOf(
            0.9 to 0.85, 0.95 to 1.0, 1.07 to 1.0, 1.1 to 1.15, // between
            0.5 to 0.85, 0.01 to 0.85, // below
            1.25 to 1.15, 3.0 to 1.15, 1e300 to 1.15, // above
        )
        for ((rate, snapped) in cases) assertEquals(snapped, SpeechRate.snapped(rate), "$rate")
    }

    @Test fun `a rate halfway between two goes to normal`() {
        for (rate in listOf(0.925, 1.075)) assertEquals(1.0, SpeechRate.snapped(rate), "$rate")
    }

    @Test fun `a rate that is not a finite positive number is the default`() {
        for (rate in listOf(0.0, -0.0, -1.0, -1.15, Double.NaN, Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY)) {
            assertEquals(SpeechRate.DEFAULT, SpeechRate.snapped(rate), "$rate")
        }
    }
}
