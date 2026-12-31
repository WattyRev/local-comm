package com.wattyrev.local_comm.music

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.concurrent.thread
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MusicAudioTest {
    @After
    fun reset() {
        MusicMixer.reset()
        // Let the fades finish so tests do not affect each other.
        repeat(2) { mix(0f) }
        MusicMixer.setLevels(1f, 1f)
    }

    private fun constant(value: Float, count: Int = FRAME) = FloatArray(count) { value }

    /** Sends one frame of mic audio through the mixer. */
    private fun mix(mic: Float, count: Int = FRAME): FloatArray {
        val bytes = ByteBuffer.allocateDirect(count * 4)
        val floats = bytes.order(ByteOrder.nativeOrder()).asFloatBuffer()
        repeat(count) { floats.put(it, mic * 32768f) }
        MusicMixer.process(1, count, bytes)
        return FloatArray(count) { floats.get(it) / 32768f }
    }

    private fun source(value: Float) =
        ElasticBuffer(48000, FRAME, elastic = false).also { it.write(constant(value, FRAME * 20), FRAME * 20) }

    @Test
    fun `waits for enough audio, then keeps it in order`() {
        val buffer = ElasticBuffer(4800, 960, elastic = false)
        val out = FloatArray(FRAME)
        buffer.write(FloatArray(FRAME) { it.toFloat() }, FRAME)
        assertFalse(buffer.read(out, FRAME))
        buffer.write(FloatArray(FRAME) { (FRAME + it).toFloat() }, FRAME)
        assertTrue(buffer.read(out, FRAME))
        assertEquals(1f, out[0], 0.001f)
        assertEquals(FRAME.toFloat(), out[FRAME - 1], 0.001f)
    }

    @Test
    fun `follows a source clock that runs fast or slow`() {
        for (extra in listOf(-1, 1)) {
            val target = 1920
            val buffer = ElasticBuffer(96000, target, elastic = true)
            val out = FloatArray(FRAME)
            buffer.write(FloatArray(target), target)
            buffer.read(out, FRAME)
            var gaps = 0
            // Two minutes at about 0.2% off, far worse than real phones.
            repeat(12_000) {
                buffer.write(FloatArray(FRAME + extra), FRAME + extra)
                if (!buffer.read(out, FRAME)) gaps++
            }
            assertEquals(0, gaps)
            assertTrue("level ${buffer.available}", abs(buffer.available - target) < FRAME * 2)
        }
    }

    @Test
    fun `resamples without changing the pitch or level`() {
        val buffer = ElasticBuffer(48000, FRAME, elastic = false)
        buffer.write(FloatArray(24000) { sin(2 * PI * 1000 * it / 48000).toFloat() }, 24000)
        val out = FloatArray(160)
        repeat(20) { frame ->
            assertTrue(buffer.read(out, 160, 3.0))
            for (i in 0 until 160) {
                val expected = sin(2 * PI * 1000 * ((frame * 160 + i) * 3 + 1) / 48000).toFloat()
                assertEquals(expected, out[i], 0.01f)
            }
        }
    }

    @Test
    fun `closing releases a waiting decoder`() {
        val buffer = ElasticBuffer(48000, FRAME, elastic = false)
        var accepted = true
        val writer = thread {
            while (accepted) accepted = buffer.writeBlocking(constant(0f), FRAME)
        }
        Thread.sleep(50)
        assertTrue(writer.isAlive)
        buffer.close()
        writer.join(1000)
        assertFalse(writer.isAlive)
    }

    @Test
    fun `leaves the microphone untouched without music`() {
        assertEquals(0.5f, mix(0.5f)[FRAME / 2], 0.0001f)
    }

    @Test
    fun `mixes music and microphone at separate levels`() {
        MusicMixer.setLevels(mic = 0.5f, music = 0.25f)
        MusicMixer.setSource(source(0.4f))
        mix(0.2f)
        assertEquals(0.2f * 0.5f + 0.4f * 0.25f, mix(0.2f)[FRAME / 2], 0.001f)
    }

    @Test
    fun `muting removes every microphone sample and keeps the music`() {
        MusicMixer.setLevels(mic = 1f, music = 0.5f)
        MusicMixer.setSource(source(0.4f))
        repeat(3) { mix(0.3f) }
        MusicMixer.setMicMuted(true)
        mix(0.3f).forEach { assertEquals(0.2f, it, 0.001f) }
    }

    @Test
    fun `loud music and voice never clip`() {
        MusicMixer.setLevels(mic = 1f, music = 1f)
        MusicMixer.setSource(source(1f))
        repeat(3) { mix(1f) }
        mix(1f).forEach { assertTrue(it > 0.9f && it <= 1f) }
    }

    private companion object {
        const val FRAME = 480
    }
}
