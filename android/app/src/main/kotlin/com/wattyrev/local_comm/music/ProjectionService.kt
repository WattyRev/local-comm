package com.wattyrev.local_comm.music

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioManager
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import androidx.annotation.RequiresApi
import com.wattyrev.local_comm.R

/**
 * Holds the capture permission while another app's audio is shared. Android
 * only allows capture from a foreground service of this type, started after
 * the user approves the system prompt.
 */
@RequiresApi(Build.VERSION_CODES.Q)
class ProjectionService : Service() {
    interface Listener {
        fun onStarted()
        fun onFailed()
        fun onEnded()
        fun onSilent(silent: Boolean)
    }

    private val main = Handler(Looper.getMainLooper())
    private var projection: MediaProjection? = null
    private var capture: PlaybackCapture? = null
    private var finished = false

    private val projectionCallback = object : MediaProjection.Callback() {
        override fun onStop() = finish()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForeground(
            NOTIFICATION_ID,
            notification(),
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION,
        )
        @Suppress("DEPRECATION")
        val consent = intent?.getParcelableExtra<Intent>(EXTRA_CONSENT)
        if (intent == null || consent == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            val manager = getSystemService(MediaProjectionManager::class.java)
            val granted = manager.getMediaProjection(intent.getIntExtra(EXTRA_RESULT, 0), consent)
                ?: throw IllegalStateException("No projection was granted")
            projection = granted
            granted.registerCallback(projectionCallback, main)
            val next = PlaybackCapture(
                projection = granted,
                uid = intent.getIntExtra(EXTRA_UID, -1).takeIf { it >= 0 },
                audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager,
                onSilent = { silent -> main.post { listener?.onSilent(silent) } },
                onFailed = { main.post { finish() } },
            )
            next.start()
            capture = next
            MusicMixer.setSource(next.buffer)
            listener?.onStarted()
        } catch (error: Exception) {
            Log.w("ProjectionService", "Could not capture audio", error)
            finished = true
            listener?.onFailed()
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun finish() {
        if (finished) {
            return
        }
        finished = true
        listener?.onEnded()
        stopSelf()
    }

    override fun onDestroy() {
        finished = true
        if (capture != null) {
            MusicMixer.setSource(null)
        }
        capture?.stop()
        capture = null
        projection?.unregisterCallback(projectionCallback)
        projection?.stop()
        projection = null
        super.onDestroy()
    }

    private fun notification(): Notification {
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, "Shared music", NotificationManager.IMPORTANCE_LOW).apply {
                description = "Shown while Bridle shares another app's audio."
            },
        )
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Bridle")
            .setContentText("Sharing music with the room")
            .setOngoing(true)
            .build()
    }

    companion object {
        private const val CHANNEL = "local_comm_music"
        private const val NOTIFICATION_ID = 4102
        private const val EXTRA_RESULT = "result"
        private const val EXTRA_CONSENT = "consent"
        private const val EXTRA_UID = "uid"

        /** Set and called on the main thread. */
        var listener: Listener? = null

        fun start(context: Context, resultCode: Int, consent: Intent, uid: Int?) {
            context.startForegroundService(
                Intent(context, ProjectionService::class.java)
                    .putExtra(EXTRA_RESULT, resultCode)
                    .putExtra(EXTRA_CONSENT, consent)
                    .putExtra(EXTRA_UID, uid ?: -1),
            )
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, ProjectionService::class.java))
        }
    }
}
