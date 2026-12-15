package org.emdatra.tercuman.core

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals

class FrameChunkerTest {
    @Test
    fun `chunker - 1280-byte frames across uneven reads, remainder kept`() {
        val c = FrameChunker()
        assertEquals(0, c.push(ByteArray(1000), 1000).size)
        assertEquals(listOf(1280, 1280), c.push(ByteArray(2000), 2000).map { it.size }) // 440 bytes remain inside
        assertEquals(1, c.push(ByteArray(840), 840).size)
    }

    @Test
    fun `frames keep the bytes in order across reads and read only length bytes`() {
        val c = FrameChunker(frameBytes = 4)
        val read = byteArrayOf(1, 2, 3, 99, 99)
        assertEquals(0, c.push(read, 3).size)
        val frames = c.push(byteArrayOf(4, 5, 6, 7, 8, 9), 6)
        assertEquals(2, frames.size)
        assertContentEquals(byteArrayOf(1, 2, 3, 4), frames[0])
        assertContentEquals(byteArrayOf(5, 6, 7, 8), frames[1])
        assertContentEquals(byteArrayOf(9, 10, 11, 12), c.push(byteArrayOf(10, 11, 12), 3).single())
    }

    @Test
    fun `reset drops the remainder`() {
        val c = FrameChunker(frameBytes = 4)
        c.push(byteArrayOf(1, 2, 3), 3)
        c.reset()
        assertContentEquals(byteArrayOf(5, 6, 7, 8), c.push(byteArrayOf(5, 6, 7, 8), 4).single())
    }

    @Test
    fun `a frame returned to the caller is not changed by later pushes`() {
        val c = FrameChunker(frameBytes = 2)
        val first = c.push(byteArrayOf(1, 2), 2).single()
        c.push(byteArrayOf(3, 4), 2)
        assertContentEquals(byteArrayOf(1, 2), first)
    }
}
