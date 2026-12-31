package com.wattyrev.local_comm.music

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.media.projection.MediaProjectionConfig
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Connects the room screen to the native music sources. */
class MusicChannel(private val activity: Activity, private val engine: FlutterEngine) {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "local_comm/music")
    private val main = Handler(Looper.getMainLooper())
    private val audioManager = activity.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private var pendingConsent: MethodChannel.Result? = null
    private var pendingFiles: MethodChannel.Result? = null
    private var pendingUid: Int? = null
    private var capturing = false
    private var player: FilePlayer? = null
    private var monitor: MusicMonitor? = null
    private var mediaVolume: Int? = null

    init {
        channel.setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "canCapture" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
            "listApps" -> result.success(musicApps())
            "startCapture" -> requestCapture(call.argument("package"), result)
            "pickFiles" -> pickFiles(result)
            "startFiles" -> startFiles(call.argument<List<String>>("uris").orEmpty(), result)
            "setPaused" -> {
                player?.setPaused(call.argument<Boolean>("paused") == true)
                result.success(null)
            }
            "skipTo" -> {
                player?.skipTo(call.argument<Int>("index") ?: -1)
                result.success(null)
            }
            "setLevels" -> {
                MusicMixer.setLevels(
                    mic = (call.argument<Double>("mic") ?: 1.0).toFloat(),
                    music = (call.argument<Double>("music") ?: 0.0).toFloat(),
                )
                result.success(null)
            }
            "setMicMuted" -> {
                val attached = MusicMixer.attach(webrtc())
                MusicMixer.setMicMuted(call.argument<Boolean>("muted") == true)
                result.success(attached)
            }
            "setMonitor" -> {
                setMonitor(call.argument<Int>("delayMs"))
                result.success(null)
            }
            "stop" -> {
                stopSources()
                result.success(null)
            }
            "release" -> {
                stopSources()
                MusicMixer.reset()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /**
     * The plugin running this call. Its static `sharedSingleton` is not usable:
     * the foreground service's own engine replaces it with an idle instance.
     */
    private fun webrtc() =
        engine.plugins.get(FlutterWebRTCPlugin::class.java) as? FlutterWebRTCPlugin

    private fun musicApps(): List<Map<String, String>> {
        val packages = activity.packageManager
        val players = packages.queryIntentServices(Intent("android.media.browse.MediaBrowserService"), 0)
            .map { it.serviceInfo.applicationInfo }
        val launchers = packages.queryIntentActivities(
            Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_APP_MUSIC),
            0,
        ).map { it.activityInfo.applicationInfo }
        return (players + launchers)
            .distinctBy { it.packageName }
            .filter {
                it.packageName != activity.packageName &&
                    packages.getLaunchIntentForPackage(it.packageName) != null
            }
            .map { mapOf("package" to it.packageName, "label" to packages.getApplicationLabel(it).toString()) }
            .sortedBy { it.getValue("label").lowercase() }
    }

    private fun requestCapture(packageName: String?, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.error("unsupported", "Sharing another app's audio needs Android 10 or newer.", null)
            return
        }
        if (pendingConsent != null) {
            result.success(false)
            return
        }
        pendingUid = try {
            packageName?.let { activity.packageManager.getApplicationInfo(it, 0).uid }
        } catch (_: Exception) {
            result.error("missing", "That app is no longer installed.", null)
            return
        }
        pendingConsent = result
        val manager = activity.getSystemService(MediaProjectionManager::class.java)
        // The whole-screen choice is the one that carries audio from every app.
        // Which app is heard is limited by PlaybackCapture instead.
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            manager.createScreenCaptureIntent(captureConfig())
        } else {
            manager.createScreenCaptureIntent()
        }
        @Suppress("DEPRECATION")
        activity.startActivityForResult(intent, REQUEST_CAPTURE)
    }

    @androidx.annotation.RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    private fun captureConfig(): MediaProjectionConfig {
        if (Build.VERSION.SDK_INT >= 37) {
            try {
                return MediaProjectionConfig.Builder()
                    .setSourceEnabled(MediaProjectionConfig.PROJECTION_SOURCE_DISPLAY, true)
                    .setAudioRequested(true)
                    .build()
            } catch (_: UnsupportedOperationException) {
                // Some builds ship without the newer prompt.
            }
        }
        return MediaProjectionConfig.createConfigForDefaultDisplay()
    }

    private fun pickFiles(result: MethodChannel.Result) {
        if (pendingFiles != null) {
            result.success(emptyList<Any>())
            return
        }
        pendingFiles = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("audio/*")
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, REQUEST_FILES)
        } catch (_: Exception) {
            pendingFiles = null
            result.error("no_picker", "This phone has no file picker.", null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        when (requestCode) {
            REQUEST_CAPTURE -> {
                val result = pendingConsent ?: return true
                if (resultCode != Activity.RESULT_OK || data == null ||
                    Build.VERSION.SDK_INT < Build.VERSION_CODES.Q
                ) {
                    pendingConsent = null
                    result.success(false)
                    return true
                }
                startCapture(resultCode, data)
            }
            REQUEST_FILES -> {
                val result = pendingFiles ?: return true
                pendingFiles = null
                val clip = data?.clipData
                val uris = when {
                    resultCode != Activity.RESULT_OK -> emptyList()
                    clip != null -> (0 until clip.itemCount).map { clip.getItemAt(it).uri }
                    else -> listOfNotNull(data?.data)
                }
                result.success(uris.map { mapOf("uri" to it.toString(), "name" to displayName(it)) })
            }
            else -> return false
        }
        return true
    }

    @androidx.annotation.RequiresApi(Build.VERSION_CODES.Q)
    private fun startCapture(resultCode: Int, consent: Intent) {
        ProjectionService.listener = object : ProjectionService.Listener {
            override fun onStarted() {
                capturing = true
                pendingConsent?.success(true)
                pendingConsent = null
            }

            override fun onFailed() {
                pendingConsent?.error("capture_failed", "Android could not share that audio.", null)
                pendingConsent = null
            }

            override fun onEnded() {
                capturing = false
                channel.invokeMethod("ended", null)
            }

            override fun onSilent(silent: Boolean) {
                channel.invokeMethod("silent", silent)
            }
        }
        ProjectionService.start(activity, resultCode, consent, pendingUid)
    }

    private fun startFiles(uris: List<String>, result: MethodChannel.Result) {
        player?.stop()
        val next = FilePlayer(
            context = activity.applicationContext,
            files = uris.map(Uri::parse),
            onState = { index, playing ->
                main.post {
                    channel.invokeMethod("fileState", mapOf("index" to index, "playing" to playing))
                }
            },
            onUnreadable = { index -> main.post { channel.invokeMethod("unreadable", index) } },
        )
        player = next
        MusicMixer.setSource(next.buffer)
        next.start()
        result.success(null)
    }

    /** Plays the music here after [delayMs], or only from its own app when null. */
    private fun setMonitor(delayMs: Int?) {
        if (delayMs == null) {
            MusicMixer.setMonitor(null)
            monitor?.stop()
            monitor = null
            restoreMediaVolume()
            return
        }
        // Silence the original so the sharer hears only the delayed copy.
        if (capturing && mediaVolume == null) {
            mediaVolume = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
            audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, 0, 0)
        }
        val current = monitor
        if (current != null) {
            current.setDelay(delayMs)
        } else {
            monitor = MusicMonitor(delayMs).also(MusicMixer::setMonitor)
        }
    }

    private fun restoreMediaVolume() {
        val volume = mediaVolume ?: return
        mediaVolume = null
        if (audioManager.getStreamVolume(AudioManager.STREAM_MUSIC) == 0) {
            audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, volume, 0)
        }
    }

    private fun stopSources() {
        MusicMixer.setSource(null)
        setMonitor(null)
        player?.stop()
        player = null
        capturing = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            // Answer a start that was still waiting for the service.
            if (ProjectionService.listener != null) {
                pendingConsent?.success(false)
                pendingConsent = null
            }
            ProjectionService.listener = null
            ProjectionService.stop(activity)
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        stopSources()
        MusicMixer.reset()
    }

    private fun displayName(uri: Uri): String {
        val name = try {
            activity.contentResolver
                .query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { if (it.moveToFirst()) it.getString(0) else null }
        } catch (_: Exception) {
            null
        }
        return name ?: uri.lastPathSegment ?: "Audio file"
    }

    private companion object {
        const val REQUEST_CAPTURE = 7101
        const val REQUEST_FILES = 7102
    }
}
