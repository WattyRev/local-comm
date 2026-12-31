package com.wattyrev.local_comm.music

import android.annotation.SuppressLint
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.projection.MediaProjection
import android.os.Build
import android.os.Process
import androidx.annotation.RequiresApi
import kotlin.concurrent.thread

/** Copies what another app is playing into the mixer. */
@RequiresApi(Build.VERSION_CODES.Q)
class PlaybackCapture(
    private val projection: MediaProjection,
    /** The app to capture, or null for any app except this one. */
    private val uid: Int?,
    private val audioManager: AudioManager,
    private val onSilent: (Boolean) -> Unit,
    private val onFailed: () -> Unit,
) {
    val buffer = ElasticBuffer(MusicMixer.RATE * 2, MusicMixer.RATE / 25, elastic = true)
    @Volatile private var running = true
    private var worker: Thread? = null

    @SuppressLint("MissingPermission")
    fun start() {
        val config = AudioPlaybackCaptureConfiguration.Builder(projection)
            .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
            .addMatchingUsage(AudioAttributes.USAGE_GAME)
            .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
            .apply { if (uid != null) addMatchingUid(uid) else excludeUid(Process.myUid()) }
            .build()
        val minimum = AudioRecord.getMinBufferSize(
            MusicMixer.RATE,
            AudioFormat.CHANNEL_IN_STEREO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        val record = AudioRecord.Builder()
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(MusicMixer.RATE)
                    .setChannelMask(AudioFormat.CHANNEL_IN_STEREO)
                    .build(),
            )
            .setBufferSizeInBytes(maxOf(minimum, FRAME * 4 * 4))
            .setAudioPlaybackCaptureConfig(config)
            .build()
        try {
            record.startRecording()
            check(record.recordingState == AudioRecord.RECORDSTATE_RECORDING)
        } catch (error: Exception) {
            record.release()
            throw error
        }
        worker = thread(name = "music-capture", isDaemon = true) { pump(record) }
    }

    fun stop() {
        running = false
        buffer.close()
        worker?.join(500)
    }

    private fun pump(record: AudioRecord) {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
        val stereo = ShortArray(FRAME * 2)
        val mono = FloatArray(FRAME)
        var quietFrames = 0
        var reported = false
        try {
            while (running) {
                val read = record.read(stereo, 0, stereo.size)
                if (read < 0) {
                    if (running) onFailed()
                    return
                }
                val count = read / 2
                var heard = false
                for (i in 0 until count) {
                    val left = stereo[i * 2].toInt()
                    val right = stereo[i * 2 + 1].toInt()
                    heard = heard || left != 0 || right != 0
                    mono[i] = (left + right) / 65536f
                }
                buffer.write(mono, count)

                // Apps that refuse capture deliver exact silence while they play.
                if (heard) {
                    quietFrames = 0
                    if (reported) {
                        reported = false
                        onSilent(false)
                    }
                } else if (audioManager.isMusicActive) {
                    quietFrames++
                    if (!reported && quietFrames >= SILENT_FRAMES) {
                        reported = true
                        onSilent(true)
                    }
                } else {
                    quietFrames = 0
                }
            }
        } finally {
            record.release()
        }
    }

    private companion object {
        const val FRAME = MusicMixer.RATE / 100
        const val SILENT_FRAMES = 500
    }
}
