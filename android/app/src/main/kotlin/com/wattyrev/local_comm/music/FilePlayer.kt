package com.wattyrev.local_comm.music

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.util.Log
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.concurrent.thread

/** Decodes the chosen files in order. The mixer sets the pace. */
class FilePlayer(
    private val context: Context,
    private val files: List<Uri>,
    /** Called with the current file and whether it is playing, or -1 at the end. */
    private val onState: (index: Int, playing: Boolean) -> Unit,
    private val onUnreadable: (index: Int) -> Unit,
) {
    val buffer = ElasticBuffer(MusicMixer.RATE * 2, MusicMixer.RATE / 10, elastic = false)
    @Suppress("PLATFORM_CLASS_MAPPED_TO_KOTLIN")
    private val lock = Object()
    private var running = true
    private var paused = false
    private var requested = -1
    private var index = 0
    private var worker: Thread? = null

    fun start() {
        worker = thread(name = "music-files", isDaemon = true) { run() }
    }

    fun setPaused(value: Boolean) {
        val current = synchronized(lock) {
            paused = value
            lock.notifyAll()
            index
        }
        MusicMixer.setSource(if (value) SILENCE else buffer)
        onState(current, !value)
    }

    fun skipTo(next: Int) {
        if (next !in files.indices) {
            return
        }
        synchronized(lock) {
            requested = next
            lock.notifyAll()
        }
        buffer.clear()
    }

    fun stop() {
        synchronized(lock) {
            running = false
            lock.notifyAll()
        }
        buffer.close()
        worker?.join(500)
    }

    private fun interrupted() = synchronized(lock) { !running || requested >= 0 }

    private fun waitWhilePaused() = synchronized(lock) {
        while (paused && running && requested < 0) {
            lock.wait()
        }
    }

    private fun run() {
        var failures = 0
        while (true) {
            val current = synchronized(lock) {
                if (!running) return
                if (requested >= 0) {
                    index = requested
                    requested = -1
                }
                index
            }
            if (current >= files.size) {
                onState(-1, false)
                return
            }
            onState(current, synchronized(lock) { !paused })
            try {
                decode(files[current])
                failures = 0
            } catch (error: Exception) {
                Log.w("FilePlayer", "Could not play file $current", error)
                failures++
                onUnreadable(current)
            }
            synchronized(lock) {
                if (requested < 0) {
                    index = current + 1
                }
            }
            if (failures >= files.size) {
                onState(-1, false)
                return
            }
        }
    }

    private fun decode(uri: Uri) {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(context, uri, null)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: throw IllegalArgumentException("No audio track")
            extractor.selectTrack(track)
            val input = extractor.getTrackFormat(track)
            codec = MediaCodec.createDecoderByType(input.getString(MediaFormat.KEY_MIME)!!)
            codec.configure(input, null, null, 0)
            codec.start()
            drain(extractor, codec, input)
        } finally {
            try {
                codec?.stop()
            } catch (_: IllegalStateException) {
                // The decoder already failed; releasing it is enough.
            }
            codec?.release()
            extractor.release()
        }
    }

    private fun drain(extractor: MediaExtractor, codec: MediaCodec, input: MediaFormat) {
        val info = MediaCodec.BufferInfo()
        var writer = PcmWriter(input)
        var inputDone = false
        while (true) {
            waitWhilePaused()
            if (interrupted()) return
            if (!inputDone) {
                val slot = codec.dequeueInputBuffer(5_000)
                if (slot >= 0) {
                    val size = extractor.readSampleData(codec.getInputBuffer(slot)!!, 0)
                    if (size < 0) {
                        codec.queueInputBuffer(slot, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        inputDone = true
                    } else {
                        codec.queueInputBuffer(slot, 0, size, extractor.sampleTime, 0)
                        extractor.advance()
                    }
                }
            }
            val slot = codec.dequeueOutputBuffer(info, 5_000)
            if (slot == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                writer = PcmWriter(codec.outputFormat)
            } else if (slot >= 0) {
                val decoded = codec.getOutputBuffer(slot)!!
                decoded.position(info.offset)
                decoded.limit(info.offset + info.size)
                val keepGoing = writer.write(decoded)
                codec.releaseOutputBuffer(slot, false)
                if (!keepGoing || info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                    return
                }
            }
        }
    }

    /** Converts decoded audio to mono at the mixer's rate. */
    private inner class PcmWriter(format: MediaFormat) {
        private val channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
        private val step = format.getInteger(MediaFormat.KEY_SAMPLE_RATE).toDouble() / MusicMixer.RATE
        private val isFloat = format.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
            format.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
        private val history = FloatArray(4)
        private var position = 0.0
        private val out = FloatArray(CHUNK)
        private var filled = 0

        fun write(bytes: ByteBuffer): Boolean {
            val source = bytes.order(ByteOrder.nativeOrder())
            val bytesPerFrame = channels * if (isFloat) 4 else 2
            repeat(source.remaining() / bytesPerFrame) {
                var sum = 0f
                repeat(channels) {
                    sum += if (isFloat) source.float else source.short / 32768f
                }
                history[0] = history[1]
                history[1] = history[2]
                history[2] = history[3]
                history[3] = sum / channels
                while (position < 1.0) {
                    out[filled++] = cubic(history[0], history[1], history[2], history[3], position.toFloat())
                    position += step
                    if (filled == CHUNK) {
                        filled = 0
                        if (!push()) return false
                    }
                }
                position -= 1.0
            }
            return true
        }

        private fun push(): Boolean {
            waitWhilePaused()
            return !interrupted() && buffer.writeBlocking(out, CHUNK)
        }
    }

    private companion object {
        const val CHUNK = 480
        val SILENCE = ElasticBuffer(MusicMixer.RATE, MusicMixer.RATE / 10, elastic = false)
    }
}
