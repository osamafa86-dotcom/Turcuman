package org.emdatra.tercuman.core

/** The speech rates the engine takes in `hello` and `config`; any other rate ends the session (close code 4400). */
object SpeechRate {
    const val SLOW = 0.85
    const val NORMAL = 1.0
    const val FAST = 1.15

    /** Slow, normal, fast. */
    val rates: List<Double> = listOf(SLOW, NORMAL, FAST)

    /** The rate of a fresh install. */
    const val DEFAULT = NORMAL

    /**
     * The rate of [rates] nearest to [rate]: the one rule for a kept rate (when settings are read, and for the
     * settings screen's label). A rate exactly halfway between two goes to normal; a value that is not a finite
     * positive number gives [DEFAULT].
     */
    fun snapped(rate: Double): Double = when {
        !rate.isFinite() || rate <= 0.0 -> DEFAULT
        rate < 0.925 -> SLOW
        rate > 1.075 -> FAST
        else -> NORMAL
    }
}
