package app.grooly.mobile

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.StatFs
import android.provider.MediaStore
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private companion object {
        const val PLAYLIST = "android.intent.extra.playlist"
    }

    private var music: PhoneMusic? = null
    private var share: MethodChannel? = null
    private var pictures: Pictures? = null
    private var car: MethodChannel? = null

    /** What the listener asked the phone to play, until the app takes it. */
    private var asked: Map<String, String?>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Opening the app again from the list of recent apps must not repeat an old request.
        if (savedInstanceState == null && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) hear(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        hear(intent)
    }

    private fun hear(intent: Intent) {
        if (intent.action != MediaStore.INTENT_ACTION_MEDIA_PLAY_FROM_SEARCH) return
        asked = listOf("query", MediaStore.EXTRA_MEDIA_FOCUS, MediaStore.EXTRA_MEDIA_TITLE, MediaStore.EXTRA_MEDIA_ARTIST, MediaStore.EXTRA_MEDIA_ALBUM, PLAYLIST)
            .associateWith { intent.getStringExtra(it) }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        music = PhoneMusic(this).also {
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.grooly/phone_music")
                .setMethodCallHandler(it)
        }
        share = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.grooly/share").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "take" -> {
                        result.success(ShareActivity.text)
                        ShareActivity.text = null
                    }
                    "visit" -> result.success(visit(call.arguments as? String))
                    else -> result.notImplemented()
                }
            }
        }
        pictures = Pictures(this).also {
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.grooly/picture").setMethodCallHandler(it)
        }
        val files = applicationContext.filesDir.path
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.grooly/storage").setMethodCallHandler { call, result ->
            when (call.method) {
                "free" -> result.success(StatFs(files).availableBytes)
                "battery" -> {
                    val battery = applicationContext.getSystemService(BATTERY_SERVICE) as BatteryManager
                    result.success(mapOf(
                        "level" to battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY),
                        "charging" to battery.isCharging,
                    ))
                }
                else -> result.notImplemented()
            }
        }
        car = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.grooly/phone").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "car" -> result.success(inCar())
                    "system" -> result.success("Android ${Build.VERSION.RELEASE}")
                    "asked" -> {
                        result.success(asked)
                        asked = null
                    }
                    else -> result.notImplemented()
                }
            }
        }
        Speakers(this).also {
            EventChannel(flutterEngine.dartExecutor.binaryMessenger, "app.grooly/speakers").setStreamHandler(it)
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.grooly/wifi").setMethodCallHandler(it)
        }
    }

    /** Whether the phone shows its apps on the screen of a car right now. Android Auto tells anyone who asks. */
    private fun inCar(): Boolean = try {
        applicationContext.contentResolver.query(Uri.parse("content://androidx.car.app.connection"), arrayOf("CarConnectionState"), null, null, null)?.use {
            val at = it.getColumnIndex("CarConnectionState")
            at >= 0 && it.moveToNext() && it.getInt(at) != 0
        } ?: false
    } catch (_: RuntimeException) {
        false
    }

    /** Opens a web page in the app that is meant for it, or in the browser. */
    private fun visit(address: String?): Boolean {
        val page = Uri.parse(address ?: return false)
        if (page.scheme != "https") return false
        return try {
            startActivity(Intent(Intent.ACTION_VIEW, page))
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }

    override fun onResume() {
        super.onResume()
        // While the app is still starting nobody listens yet. It asks by itself then.
        if (ShareActivity.text != null) share?.invokeMethod("here", null)
        if (asked != null) car?.invokeMethod("asked", null)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == Pictures.REQUEST) return pictures?.chosen(data?.data) ?: Unit
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == PhoneMusic.REQUEST) music?.answered()
    }
}
