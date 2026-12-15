package org.emdatra.tercuman.core

/** Cuts microphone reads of any length into frames of exactly [frameBytes]; a short remainder waits for the next read. */
class FrameChunker(private val frameBytes: Int = 1280) {
    private val pending = ByteArray(frameBytes)
    private var filled = 0

    /** The whole frames completed by the first [length] bytes of [bytes]; each is a new array. */
    fun push(bytes: ByteArray, length: Int): List<ByteArray> {
        val frames = mutableListOf<ByteArray>()
        var read = 0
        while (read < length) {
            val n = minOf(frameBytes - filled, length - read)
            bytes.copyInto(pending, filled, read, read + n)
            filled += n
            read += n
            if (filled == frameBytes) {
                frames += pending.copyOf()
                filled = 0
            }
        }
        return frames
    }

    /** Forgets the remainder, e.g. when the microphone stops. */
    fun reset() {
        filled = 0
    }
}
