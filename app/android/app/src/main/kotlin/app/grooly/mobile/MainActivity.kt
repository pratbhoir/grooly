package app.grooly.mobile

import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private var music: PhoneMusic? = null
    private var share: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        music = PhoneMusic(this).also {
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.grooly/phone_music")
                .setMethodCallHandler(it)
        }
        share = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.grooly/share").also {
            it.setMethodCallHandler { call, result ->
                if (call.method != "take") return@setMethodCallHandler result.notImplemented()
                result.success(ShareActivity.text)
                ShareActivity.text = null
            }
        }
        Speakers(this).also {
            EventChannel(flutterEngine.dartExecutor.binaryMessenger, "app.grooly/speakers").setStreamHandler(it)
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.grooly/wifi").setMethodCallHandler(it)
        }
    }

    override fun onResume() {
        super.onResume()
        // While the app is still starting nobody listens yet. It asks by itself then.
        if (ShareActivity.text != null) share?.invokeMethod("here", null)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == PhoneMusic.REQUEST) music?.answered()
    }
}
