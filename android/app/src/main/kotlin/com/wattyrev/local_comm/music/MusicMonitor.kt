package com.wattyrev.local_comm.music

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import kotlin.concurrent.thread

/**
 * Plays the shared music on this phone, held back so it lines up with what
 * everyone else hears. It uses the call stream, so it follows the call's
 * output and is never captured again as music.
 */
class MusicMonitor(delayMs: Int) {
    private val buffer = ElasticBuffer(MusicMixer.RATE * 2, samples(delayMs), elastic = true)
    @Volatile private var running = true
    @Volatile private var inputRate = MusicMixer.RATE

    private val worker = thread(name = "music-monitor", isDaemon = true) { play() }

    fun setDelay(delayMs: Int) = buffer.setTarget(samples(delayMs))

    fun write(samples: FloatArray, count: Int, rate: Int) {
        inputRate = rate
        buffer.write(samples, count)
    }

    fun stop() {
        running = false
        worker.interrupt()
    }

    private fun play() {
        val format = AudioFormat.Builder()
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
            .setSampleRate(MusicMixer.RATE)
            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
            .build()
        val minimum = AudioTrack.getMinBufferSize(
            MusicMixer.RATE,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        val track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build(),
            )
            .setAudioFormat(format)
            .setBufferSizeInBytes(maxOf(minimum, FRAME * 4))
            .setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
            .build()
        val floats = FloatArray(FRAME)
        val shorts = ShortArray(FRAME)
        try {
            track.play()
            while (running) {
                buffer.read(floats, FRAME, inputRate.toDouble() / MusicMixer.RATE)
                for (i in 0 until FRAME) {
                    shorts[i] = (floats[i].coerceIn(-1f, 1f) * 32767f).toInt().toShort()
                }
                if (track.write(shorts, 0, FRAME) < 0) {
                    break
                }
            }
        } finally {
            track.release()
        }
    }

    private companion object {
        const val FRAME = MusicMixer.RATE / 100

        fun samples(delayMs: Int) = MusicMixer.RATE / 1000 * delayMs.coerceIn(20, 500)
    }
}
