package com.wattyrev.local_comm.music

import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import com.cloudwebrtc.webrtc.audio.AudioProcessingAdapter
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.tanh

/**
 * Adds music to the outgoing microphone audio.
 *
 * WebRTC calls [process] every 10 ms, after echo cancellation and noise
 * suppression, so the music is not treated as noise.
 */
object MusicMixer : AudioProcessingAdapter.ExternalAudioFrameProcessing {
    const val RATE = 48000
    private const val FULL_SCALE = 32768f
    private const val KNEE = 0.8f

    @Volatile private var source: ElasticBuffer? = null
    @Volatile private var monitor: MusicMonitor? = null
    @Volatile private var micGain = 1f
    @Volatile private var musicGain = 0.25f
    @Volatile private var micMuted = false

    private var attachedTo: AudioProcessingAdapter? = null
    private var currentMic = 1f
    private var currentMusic = 0f
    private var music = FloatArray(RATE / 100)

    /** Safe to call repeatedly. WebRTC must already be initialized. */
    fun attach(plugin: FlutterWebRTCPlugin?): Boolean {
        val adapter = plugin
            ?.audioProcessingController
            ?.capturePostProcessing
            ?: return false
        if (attachedTo !== adapter) {
            attachedTo?.removeProcessor(this)
            adapter.addProcessor(this)
            attachedTo = adapter
        }
        return true
    }

    fun setLevels(mic: Float, music: Float) {
        micGain = mic.coerceIn(0f, 1f)
        musicGain = music.coerceIn(0f, 1f)
    }

    fun setMicMuted(muted: Boolean) {
        micMuted = muted
    }

    fun setSource(buffer: ElasticBuffer?) {
        source = buffer
    }

    fun setMonitor(next: MusicMonitor?) {
        monitor = next
    }

    /** Returns the mixer to passing the microphone through untouched. */
    fun reset() {
        source = null
        monitor = null
        micMuted = false
    }

    override fun initialize(sampleRateHz: Int, numChannels: Int) = Unit

    override fun reset(newRate: Int) = Unit

    override fun process(numBands: Int, numFrames: Int, buffer: ByteBuffer) {
        val input = source
        val muted = micMuted
        if (input == null && !muted && currentMic == 1f && currentMusic == 0f) {
            return
        }
        val samples = buffer.order(ByteOrder.nativeOrder()).asFloatBuffer()
        val count = minOf(numFrames, samples.capacity())
        if (count == 0) {
            return
        }
        if (music.size < count) {
            music = FloatArray(count)
        }
        val playing = input?.read(music, count, RATE / (numFrames * 100.0)) ?: false

        val targetMic = when {
            muted -> 0f
            input == null -> 1f
            else -> micGain
        }
        val targetMusic = if (input == null) 0f else musicGain
        // A muted mic is cut at once. Other changes fade across this frame.
        if (muted) {
            currentMic = 0f
        }
        val micStep = (targetMic - currentMic) / count
        val musicStep = (targetMusic - currentMusic) / count
        for (i in 0 until count) {
            val voice = samples.get(i) / FULL_SCALE * (currentMic + micStep * i)
            val added = if (playing) music[i] * (currentMusic + musicStep * i) else 0f
            music[i] = added
            samples.put(i, limit(voice + added) * FULL_SCALE)
        }
        currentMic = targetMic
        currentMusic = targetMusic
        if (input != null) {
            monitor?.write(music, count, numFrames * 100)
        }
    }

    /** Leaves normal levels alone and rounds off anything that would clip. */
    internal fun limit(value: Float): Float {
        val size = abs(value)
        if (size <= KNEE) {
            return value
        }
        val rounded = KNEE + (1f - KNEE) * tanh((size - KNEE) / (1f - KNEE))
        return if (value < 0) -rounded else rounded
    }
}
