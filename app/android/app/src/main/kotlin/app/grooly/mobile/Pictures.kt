package app.grooly.mobile

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import kotlin.concurrent.thread
import kotlin.math.max
import kotlin.math.min

/** Lets the owner choose one picture as a cover. The app sees that picture and no other. */
class Pictures(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val REQUEST = 7312

        // A cover is never shown larger. Sending more would only take longer.
        private const val SIDE = 1400
        private const val LONGEST = 4000
        private const val MOST = 20 shl 20
    }

    private var waiting: MethodChannel.Result? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "pick") return result.notImplemented()
        waiting?.success(null)
        waiting = result
        val ways = buildList {
            if (Build.VERSION.SDK_INT >= 33) add(Intent(MediaStore.ACTION_PICK_IMAGES).setType("image/*"))
            add(Intent(Intent.ACTION_GET_CONTENT).setType("image/*").addCategory(Intent.CATEGORY_OPENABLE))
        }
        for (way in ways) {
            try {
                @Suppress("DEPRECATION")
                activity.startActivityForResult(way, REQUEST)
                return
            } catch (_: ActivityNotFoundException) {
                // The next way is older and found on more phones.
            }
        }
        waiting = null
        result.error("none", "No app on this phone can show pictures.", null)
    }

    fun chosen(uri: Uri?) {
        val result = waiting ?: return
        waiting = null
        if (uri == null) return result.success(null)
        val main = Handler(Looper.getMainLooper())
        thread {
            val bytes = try {
                read(uri)
            } catch (_: Exception) {
                null
            } catch (_: OutOfMemoryError) {
                null
            }
            main.post {
                if (bytes != null) result.success(bytes)
                else result.error("unread", "This picture cannot be read, or it is larger than 20 MB. Choose another one.", null)
            }
        }
    }

    /** As a JPEG the right way up, so that the camera's own formats work too. */
    private fun read(uri: Uri): ByteArray? {
        if (Build.VERSION.SDK_INT < 28) {
            val out = ByteArrayOutputStream()
            activity.contentResolver.openInputStream(uri)?.use {
                val part = ByteArray(1 shl 16)
                while (true) {
                    val n = it.read(part)
                    if (n < 0) break
                    out.write(part, 0, n)
                    if (out.size() > MOST) return null
                }
            } ?: return null
            return out.toByteArray()
        }
        val picture = ImageDecoder.decodeBitmap(ImageDecoder.createSource(activity.contentResolver, uri)) { decoder, info, _ ->
            val w = info.size.width
            val h = info.size.height
            val scale = min(1f, min(SIDE.toFloat() / min(w, h), LONGEST.toFloat() / max(w, h)))
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            decoder.setTargetSize(max(1, (w * scale).toInt()), max(1, (h * scale).toInt()))
        }
        return ByteArrayOutputStream().also { picture.compress(Bitmap.CompressFormat.JPEG, 92, it) }.toByteArray()
    }
}
