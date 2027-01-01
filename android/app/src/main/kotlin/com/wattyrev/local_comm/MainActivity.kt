package com.wattyrev.local_comm

import android.annotation.SuppressLint
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import com.wattyrev.local_comm.music.MusicChannel
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address
import java.net.NetworkInterface

class MainActivity : FlutterActivity() {
    private val channelName = "local_comm/hotspot"
    private val appInfoChannelName = "local_comm/app_info"
    private var reservation: WifiManager.LocalOnlyHotspotReservation? = null
    private val wifiRoute by lazy { WifiRoute(applicationContext) }
    private var music: MusicChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        music = MusicChannel(this, flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> startHotspot(result)
                    "stop" -> {
                        stopHotspot()
                        result.success(null)
                    }
                    "openSettings" -> {
                        openHotspotSettings()
                        result.success(null)
                    }
                    "useWifi" -> wifiRoute.use(call.arguments as String) { result.success(it) }
                    "releaseWifi" -> {
                        wifiRoute.release()
                        result.success(null)
                    }
                    "hasWifiOrHotspot" -> result.success(hasWifiOrHotspot())
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, appInfoChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAppVersion" -> result.success(appVersion())
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Version shown in the drawer. USB installs (adb / flutter install via
     * the shell) show the short git commit the build came from; APKs
     * installed on-device show the release semver ([BuildConfig.VERSION_NAME]).
     */
    private fun appVersion(): String {
        val installer = installerPackageName()
        val isUsbInstall = installer.isNullOrEmpty() || installer == "com.android.shell"
        val commit = BuildConfig.GIT_COMMIT
        return if (isUsbInstall && commit.isNotBlank()) commit else BuildConfig.VERSION_NAME
    }

    private fun installerPackageName(): String? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                packageManager.getInstallSourceInfo(packageName).installingPackageName
            } catch (_: Exception) {
                null
            }
        } else {
            @Suppress("DEPRECATION")
            packageManager.getInstallerPackageName(packageName)
        }
    }

    @SuppressLint("MissingPermission")
    private fun startHotspot(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.error(
                "unsupported",
                "Local-only hotspot requires Android 8 or newer.",
                null,
            )
            return
        }
        reservation?.let {
            result.success(credentials())
            return
        }
        val wifi = applicationContext.getSystemService(WIFI_SERVICE) as WifiManager
        var replied = false
        try {
            wifi.startLocalOnlyHotspot(
                object : WifiManager.LocalOnlyHotspotCallback() {
                    override fun onStarted(reservation: WifiManager.LocalOnlyHotspotReservation) {
                        this@MainActivity.reservation = reservation
                        if (!replied) {
                            replied = true
                            result.success(credentials())
                        }
                    }

                    override fun onStopped() {
                        this@MainActivity.reservation = null
                    }

                    override fun onFailed(reason: Int) {
                        this@MainActivity.reservation = null
                        if (!replied) {
                            replied = true
                            result.error(
                                "hotspot_failed",
                                "Local-only hotspot failed ($reason).",
                                reason,
                            )
                        }
                    }
                },
                Handler(Looper.getMainLooper()),
            )
        } catch (error: SecurityException) {
            if (!replied) {
                replied = true
                result.error(
                    "permission",
                    "Nearby Wi-Fi permission is required to start a hotspot.",
                    error.message,
                )
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun credentials(): Map<String, String?> {
        var ssid: String? = null
        var password: String? = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val softAp = reservation?.softApConfiguration
            ssid = softAp?.wifiSsid?.toString()?.trim('"')
            password = softAp?.passphrase
        }
        val config = reservation?.wifiConfiguration
        if (ssid.isNullOrBlank()) {
            ssid = config?.SSID?.trim('"')
        }
        if (password.isNullOrBlank()) {
            password = config?.preSharedKey?.trim('"')
        }
        return mapOf("ssid" to ssid, "password" to password)
    }

    private fun stopHotspot() {
        reservation?.close()
        reservation = null
    }

    @Suppress("DEPRECATION")
    private fun hasWifiOrHotspot(): Boolean {
        if (reservation != null) {
            return true
        }
        val connectivity =
            applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val hasWifi = connectivity.allNetworks.any { network ->
            connectivity
                .getNetworkCapabilities(network)
                ?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
        }
        if (hasWifi) {
            return true
        }
        val wifi = applicationContext.getSystemService(WIFI_SERVICE) as WifiManager
        val apEnabled = try {
            val method = wifi.javaClass.getDeclaredMethod("isWifiApEnabled")
            method.isAccessible = true
            method.invoke(wifi) as? Boolean ?: false
        } catch (_: Exception) {
            false
        }
        if (apEnabled) {
            return true
        }
        return hasActiveHotspotInterface()
    }

    private fun hasActiveHotspotInterface(): Boolean {
        val prefixes = listOf("wlan", "ap", "swlan", "softap", "tether")
        val interfaces = try {
            NetworkInterface.getNetworkInterfaces()?.toList().orEmpty()
        } catch (_: Exception) {
            return false
        }
        for (iface in interfaces) {
            val name = iface.name.lowercase()
            if (!iface.isUp || iface.isLoopback || prefixes.none { name.startsWith(it) }) {
                continue
            }
            val hasPrivateIpv4 = iface.inetAddresses.toList().any { addr ->
                addr is Inet4Address && addr.isSiteLocalAddress
            }
            if (hasPrivateIpv4) {
                return true
            }
        }
        return false
    }

    private fun openHotspotSettings() {
        val tether = Intent().apply {
            component = ComponentName(
                "com.android.settings",
                "com.android.settings.TetherSettings",
            )
            flags = Intent.FLAG_ACTIVITY_NEW_TASK
        }
        try {
            startActivity(tether)
        } catch (_: Exception) {
            startActivity(
                Intent(Settings.ACTION_WIRELESS_SETTINGS).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK
                },
            )
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (music?.onActivityResult(requestCode, resultCode, data) != true) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onDestroy() {
        stopHotspot()
        wifiRoute.release()
        music?.dispose()
        music = null
        super.onDestroy()
    }
}
