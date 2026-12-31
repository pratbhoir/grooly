package app.grooly.mobile

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private var music: PhoneMusic? = null
    private var share: MethodChannel? = null
    private var pictures: Pictures? = null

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
        Speakers(this).also {
            EventChannel(flutterEngine.dartExecutor.binaryMessenger, "app.grooly/speakers").setStreamHandler(it)
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.grooly/wifi").setMethodCallHandler(it)
        }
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
