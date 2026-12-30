package app.grooly.mobile

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address

/** Finds Google Cast devices on the Wi-Fi, and keeps the Wi-Fi awake while one plays. */
class Speakers(context: Context) : EventChannel.StreamHandler, MethodChannel.MethodCallHandler {
    private val app = context.applicationContext
    private val nsd = app.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val wifi = app.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private val main = Handler(Looper.getMainLooper())

    private var sink: EventChannel.EventSink? = null
    private var search: NsdManager.DiscoveryListener? = null
    private var hearing: WifiManager.MulticastLock? = null
    private val found = LinkedHashMap<String, Map<String, Any?>>()

    // Older versions of Android look up one address at a time and refuse the rest.
    private val waiting = ArrayDeque<Pair<NsdServiceInfo, Int>>()
    private var looking = false

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stop()
        sink = events
        hearing = wifi.createMulticastLock("grooly:speakers").apply {
            setReferenceCounted(false)
            try {
                acquire()
            } catch (e: Exception) {
                // Searching usually works without it.
            }
        }
        val listener = object : NsdManager.DiscoveryListener {
            private fun here(job: () -> Unit) = main.post { if (search === this) job() }
            override fun onDiscoveryStarted(type: String) {}
            override fun onDiscoveryStopped(type: String) {}
            override fun onStopDiscoveryFailed(type: String, code: Int) {}
            override fun onStartDiscoveryFailed(type: String, code: Int) {
                here {
                    search = null
                    sink?.error("search", "Android could not search the network ($code)", null)
                }
            }

            override fun onServiceFound(info: NsdServiceInfo) {
                here {
                    waiting.addLast(info to 0)
                    next()
                }
            }

            override fun onServiceLost(info: NsdServiceInfo) {
                here {
                    waiting.removeAll { it.first.serviceName == info.serviceName }
                    if (found.remove(info.serviceName) != null) tell()
                }
            }
        }
        search = listener
        try {
            nsd.discoverServices("_googlecast._tcp", NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (e: Exception) {
            search = null
            events.error("search", e.message, null)
        }
    }

    override fun onCancel(arguments: Any?) = stop()

    private fun stop() {
        val old = search
        search = null
        sink = null
        found.clear()
        waiting.clear()
        if (old != null) {
            try {
                nsd.stopServiceDiscovery(old)
            } catch (e: IllegalArgumentException) {
                // It had not begun.
            }
        }
        hearing?.let { if (it.isHeld) it.release() }
        hearing = null
    }

    private fun tell() {
        sink?.success(found.values.toList())
    }

    @Suppress("DEPRECATION")
    private fun next() {
        if (looking) return
        val (info, tries) = waiting.removeFirstOrNull() ?: return
        looking = true
        fun done(job: () -> Unit) = main.post {
            looking = false
            job()
            next()
        }
        try {
            nsd.resolveService(info, object : NsdManager.ResolveListener {
                override fun onResolveFailed(failed: NsdServiceInfo, code: Int) {
                    // Another app may have been looking something up.
                    main.postDelayed({
                        looking = false
                        if (search != null && tries < 4) waiting.addLast(info to tries + 1)
                        next()
                    }, 300)
                }

                override fun onServiceResolved(service: NsdServiceInfo) {
                    done { if (search != null) add(info.serviceName, service) }
                }
            })
        } catch (e: Exception) {
            done {}
        }
    }

    @Suppress("DEPRECATION")
    private fun add(key: String, s: NsdServiceInfo) {
        val all = if (Build.VERSION.SDK_INT >= 34) s.hostAddresses else listOfNotNull(s.host)
        val host = all.firstOrNull { it is Inet4Address }?.hostAddress ?: return
        fun text(name: String) = s.attributes[name]?.toString(Charsets.UTF_8)
        found[key] = mapOf(
            "id" to (text("id") ?: key),
            "name" to (text("fn") ?: key),
            "model" to (text("md") ?: ""),
            "can" to (text("ca") ?: ""),
            "host" to host,
            "port" to s.port,
        )
        tell()
    }

    // --- Wi-Fi --------------------------------------------------------------

    private var awake: WifiManager.WifiLock? = null

    @Suppress("DEPRECATION")
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "hold") return result.notImplemented()
        try {
            awake?.let { if (it.isHeld) it.release() }
            awake = null
            if (call.arguments == true) {
                awake = wifi.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "grooly:cast").apply {
                    setReferenceCounted(false)
                    acquire()
                }
            }
            result.success(null)
        } catch (e: Exception) {
            result.error("wifi", e.message, null)
        }
    }
}
