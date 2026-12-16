package com.lightwave.wait.net

import android.content.Context
import android.net.ConnectivityManager
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import java.net.Inet4Address
import java.net.NetworkInterface

/**
 * Announces the TV on the local network the way Park Pulse on Apple TV does (a "_parkwait._tcp"
 * service named ParkWait), so Park Pulse on iPhone, iPad and Mac finds it without an address.
 */
class Advertiser(private val context: Context) {
    private val nsd = context.applicationContext.getSystemService(Context.NSD_SERVICE) as? NsdManager
    private var listener: NsdManager.RegistrationListener? = null
    private var port: Int? = null
    private var lock: WifiManager.MulticastLock? = null

    /** Announces this port, or stops announcing when it is null. */
    fun update(newPort: Int?) {
        if (newPort == port) return
        port = newPort
        stop()
        if (newPort == null || nsd == null) return
        val info = NsdServiceInfo()
        info.serviceName = SERVICE_NAME
        info.serviceType = SERVICE_TYPE
        info.port = newPort
        val l = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(info: NsdServiceInfo) {}
            override fun onRegistrationFailed(info: NsdServiceInfo, errorCode: Int) {}
            override fun onServiceUnregistered(info: NsdServiceInfo) {}
            override fun onUnregistrationFailed(info: NsdServiceInfo, errorCode: Int) {}
        }
        try {
            nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, l)
            listener = l
        } catch (e: Exception) {
            listener = null
        }
        // Some Wi-Fi chips drop the network's discovery traffic unless an app asks for it.
        try {
            val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            val held = wifi?.createMulticastLock("parkpulse")
            held?.setReferenceCounted(false)
            held?.acquire()
            lock = held
        } catch (e: Exception) {
            lock = null
        }
    }

    private fun stop() {
        val l = listener
        listener = null
        if (l != null) {
            try { nsd?.unregisterService(l) } catch (e: Exception) { }
        }
        try { lock?.release() } catch (e: Exception) { }
        lock = null
    }

    companion object {
        const val SERVICE_NAME = "ParkWait"
        const val SERVICE_TYPE = "_parkwait._tcp"

        /** This TV's address on the home network (IPv4), or null when it has none. */
        fun localAddress(context: Context): String? {
            if (Build.VERSION.SDK_INT >= 23) {
                try {
                    val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                    val props = cm?.activeNetwork?.let { cm.getLinkProperties(it) }
                    val found = props?.linkAddresses?.map { it.address }
                        ?.firstOrNull { it is Inet4Address && !it.isLoopbackAddress && !it.isLinkLocalAddress }
                    if (found != null) return found.hostAddress
                } catch (e: Exception) {
                    // Fall through to the plain list of network interfaces.
                }
            }
            try {
                var best: String? = null
                var bestRank = Int.MAX_VALUE
                val all = NetworkInterface.getNetworkInterfaces() ?: return null
                for (ni in all) {
                    if (!ni.isUp || ni.isLoopback) continue
                    val name = ni.name ?: ""
                    val rank = when {
                        name.startsWith("eth") -> 0
                        name.startsWith("wlan") -> 1
                        name.startsWith("p2p") || name.startsWith("rmnet") || name.startsWith("tun") -> 9
                        else -> 5
                    }
                    for (a in ni.inetAddresses) {
                        if (a is Inet4Address && !a.isLoopbackAddress && !a.isLinkLocalAddress && rank < bestRank) {
                            best = a.hostAddress
                            bestRank = rank
                        }
                    }
                }
                return best
            } catch (e: Exception) {
                return null
            }
        }
    }
}
