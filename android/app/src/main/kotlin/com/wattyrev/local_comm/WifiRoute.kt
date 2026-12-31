package com.wattyrev.local_comm

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Handler
import android.os.Looper
import android.util.Log
import java.net.InetAddress

/**
 * Sends this app's traffic over the Wi-Fi network that contains the room's host.
 *
 * A hotspot without internet is not Android's default network, so without this
 * the traffic goes to mobile data. Holding the request also asks Android to keep
 * that Wi-Fi connected.
 */
class WifiRoute(context: Context) {
    private val connectivity =
        context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val handler = Handler(Looper.getMainLooper())
    private var callback: ConnectivityManager.NetworkCallback? = null
    private var pending: ((String) -> Unit)? = null
    private var bound: Network? = null

    /** [host] must be a numeric address, so that no name lookup happens here. */
    fun use(host: String, onResult: (String) -> Unit) {
        release()
        val address = InetAddress.getByName(host)
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .build()
        val next = object : ConnectivityManager.NetworkCallback() {
            override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) {
                if (callback !== this || bound == network) {
                    return
                }
                // Leave the route alone when the host is somewhere else.
                if (properties.routes.none { !it.isDefaultRoute && it.matches(address) }) {
                    return
                }
                if (connectivity.bindProcessToNetwork(network)) {
                    bound = network
                    answer("bound")
                } else {
                    Log.w(TAG, "Android refused to bind to Wi-Fi. A VPN may be active.")
                    answer("refused")
                }
            }

            override fun onLost(network: Network) {
                if (callback === this && bound == network) {
                    bound = null
                    connectivity.bindProcessToNetwork(null)
                }
            }
        }
        callback = next
        pending = onResult
        try {
            connectivity.requestNetwork(request, next, handler)
        } catch (error: RuntimeException) {
            Log.w(TAG, "Could not request Wi-Fi", error)
            callback = null
            answer("unavailable")
            return
        }
        handler.postDelayed({
            if (callback === next) {
                answer("unavailable")
            }
        }, TIMEOUT_MS)
    }

    fun release() {
        answer("unavailable")
        callback?.let(connectivity::unregisterNetworkCallback)
        callback = null
        if (bound != null) {
            bound = null
            connectivity.bindProcessToNetwork(null)
        }
    }

    private fun answer(result: String) {
        val reply = pending
        pending = null
        reply?.invoke(result)
    }

    private companion object {
        const val TAG = "WifiRoute"
        const val TIMEOUT_MS = 2000L
    }
}
