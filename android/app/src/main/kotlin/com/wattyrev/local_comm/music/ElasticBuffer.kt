package com.wattyrev.local_comm.music

import kotlin.math.floor

/**
 * A mono float queue between two audio clocks.
 *
 * The reader starts once [target] samples are waiting. When [elastic] is set it
 * then reads very slightly faster or slower to hold that level, because the
 * device that produces samples and the one that consumes them never run at
 * exactly the same speed. Samples are resampled with a cubic curve.
 */
class ElasticBuffer(private val capacity: Int, target: Int, private val elastic: Boolean) {
    private val data = FloatArray(capacity)
    @Suppress("PLATFORM_CLASS_MAPPED_TO_KOTLIN")
    private val lock = Object()
    private var start = 0
    private var size = 0
    private var phase = 0.0
    private var primed = false
    private var closed = false
    private var target = target.coerceIn(MARGIN, capacity / 2)

    val available: Int
        get() = synchronized(lock) { size }

    /** Adds samples, dropping the oldest if the reader has stopped. */
    fun write(samples: FloatArray, count: Int) = synchronized(lock) {
        for (i in 0 until count) {
            if (size == capacity) {
                start = (start + 1) % capacity
                size--
            }
            data[(start + size) % capacity] = samples[i]
            size++
        }
        // The reader stalled for a while. Skip ahead instead of staying late.
        if (elastic && primed && size > target + MAX_EXCESS) {
            discard(size - target)
        }
    }

    /**
     * Waits for the reader to make room, then adds samples.
     * Returns false if the buffer was closed while waiting.
     */
    fun writeBlocking(samples: FloatArray, count: Int): Boolean = synchronized(lock) {
        while (!closed && size + count > target * 2) {
            lock.wait(100)
        }
        if (closed) {
            return@synchronized false
        }
        write(samples, count)
        true
    }

    /** Fills [out], using silence when nothing is ready. [step] is input samples per output sample. */
    fun read(out: FloatArray, count: Int, step: Double = 1.0): Boolean = synchronized(lock) {
        if (!primed) {
            if (size < target) {
                out.fill(0f, 0, count)
                return@synchronized false
            }
            primed = true
        }
        val drift = if (elastic) {
            ((size - target).toDouble() / target * 0.01).coerceIn(-MAX_DRIFT, MAX_DRIFT)
        } else {
            0.0
        }
        val advance = step * (1.0 + drift)
        val needed = floor(phase + advance * count).toInt() + MARGIN
        if (size < needed) {
            primed = false
            out.fill(0f, 0, count)
            lock.notifyAll()
            return@synchronized false
        }
        for (i in 0 until count) {
            val position = phase + advance * i
            val index = floor(position).toInt()
            out[i] = cubic(at(index), at(index + 1), at(index + 2), at(index + 3), (position - index).toFloat())
        }
        val end = phase + advance * count
        val consumed = floor(end).toInt()
        phase = end - consumed
        discard(consumed)
        lock.notifyAll()
        true
    }

    /** Changes how far behind the writer the reader stays. */
    fun setTarget(samples: Int) = synchronized(lock) {
        val next = samples.coerceIn(MARGIN, capacity / 2)
        if (next == target) {
            return@synchronized
        }
        target = next
        if (size > target) {
            discard(size - target)
        } else {
            primed = false
        }
    }

    fun clear() = synchronized(lock) {
        start = 0
        size = 0
        phase = 0.0
        primed = false
        lock.notifyAll()
    }

    fun close() = synchronized(lock) {
        closed = true
        lock.notifyAll()
    }

    private fun at(offset: Int) = data[(start + offset) % capacity]

    private fun discard(count: Int) {
        start = (start + count) % capacity
        size -= count
    }

    private companion object {
        const val MARGIN = 4
        const val MAX_DRIFT = 0.005
        const val MAX_EXCESS = MusicMixer.RATE / 5
    }
}

/** Catmull-Rom interpolation between [b] and [c]. */
internal fun cubic(a: Float, b: Float, c: Float, d: Float, t: Float): Float {
    val c1 = 0.5f * (c - a)
    val c2 = a - 2.5f * b + 2f * c - 0.5f * d
    val c3 = 0.5f * (d - a) + 1.5f * (b - c)
    return ((c3 * t + c2) * t + c1) * t + b
}
