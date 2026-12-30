package app.grooly.mobile

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.MediaStore
import android.provider.Settings
import android.util.Size
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/** Reads the music stored on the phone. It never changes, moves or uploads a file. */
class PhoneMusic(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val REQUEST = 7311
        private const val COVER = 640

        // Two at a time, so covers do not hold up scrolling.
        private val workers: ExecutorService = Executors.newFixedThreadPool(2)
        private val main = Handler(Looper.getMainLooper())
    }

    private val app: Context = activity.applicationContext
    private var waiting: MethodChannel.Result? = null
    private var askedAt = 0L

    private val permission =
        if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_AUDIO else Manifest.permission.READ_EXTERNAL_STORAGE

    private val granted get() = app.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "access" -> result.success(if (granted) "granted" else "ask")
            "ask" -> ask(result)
            "settings" -> {
                val page = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", app.packageName, null))
                try {
                    activity.startActivity(page)
                    result.success(true)
                } catch (e: Exception) {
                    result.success(false)
                }
            }
            "songs" -> work(result) { songs() }
            "cover" -> {
                val id = call.argument<Number>("id")!!.toLong()
                val path = call.argument<String>("path")!!
                work(result) { writeCover(id, File(path)) }
            }
            else -> result.notImplemented()
        }
    }

    private fun ask(result: MethodChannel.Result) {
        if (granted) return result.success("granted")
        // Only one question can be on screen.
        waiting?.success("ask")
        waiting = result
        askedAt = SystemClock.elapsedRealtime()
        activity.requestPermissions(arrayOf(permission), REQUEST)
    }

    fun answered() {
        val result = waiting ?: return
        waiting = null
        // After two refusals Android answers at once without asking anyone.
        val unasked = SystemClock.elapsedRealtime() - askedAt < 350
        result.success(
            when {
                granted -> "granted"
                unasked && !activity.shouldShowRequestPermissionRationale(permission) -> "blocked"
                else -> "ask"
            },
        )
    }

    private fun work(result: MethodChannel.Result, job: () -> Any?) {
        workers.execute {
            try {
                val value = job()
                main.post { result.success(value) }
            } catch (e: Exception) {
                main.post { result.error("failed", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    private val table: Uri
        get() =
            if (Build.VERSION.SDK_INT >= 29) MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
            else MediaStore.Audio.Media.EXTERNAL_CONTENT_URI

    /** Newest first. Each song is a list, in the order Dart reads it. */
    private fun songs(): List<List<Any?>> {
        val columns = mutableListOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.ALBUM_ID,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.TRACK,
            MediaStore.Audio.Media.DATA,
            MediaStore.Audio.Media.DATE_MODIFIED,
            MediaStore.Audio.Media.SIZE,
        )
        if (Build.VERSION.SDK_INT >= 30) columns += MediaStore.Audio.Media.ALBUM_ARTIST
        val numbers = setOf(0, 4, 5, 6, 8, 9)
        val out = ArrayList<List<Any?>>()
        app.contentResolver.query(
            table,
            columns.toTypedArray(),
            "${MediaStore.Audio.Media.IS_MUSIC} != 0 AND ${MediaStore.Audio.Media.DURATION} >= 30000",
            null,
            "${MediaStore.Audio.Media.DATE_ADDED} DESC, ${MediaStore.Audio.Media._ID} DESC",
        )?.use { c ->
            while (c.moveToNext()) {
                out += columns.indices.map { i ->
                    if (c.isNull(i)) null else if (i in numbers) c.getLong(i) else c.getString(i)
                }
            }
        }
        return out
    }

    /** Saves the song's picture as a JPEG. False when it has none. */
    private fun writeCover(id: Long, file: File): Boolean {
        val song = ContentUris.withAppendedId(table, id)
        var picture: Bitmap? = null
        if (Build.VERSION.SDK_INT >= 29) {
            picture = try {
                app.contentResolver.loadThumbnail(song, Size(COVER, COVER), null)
            } catch (e: Exception) {
                null
            }
        }
        picture = picture ?: embedded(song) ?: return false
        file.parentFile?.mkdirs()
        val temp = File("${file.path}.tmp")
        temp.outputStream().use { picture.compress(Bitmap.CompressFormat.JPEG, 88, it) }
        picture.recycle()
        return temp.renameTo(file)
    }

    private fun embedded(song: Uri): Bitmap? {
        val reader = MediaMetadataRetriever()
        return try {
            reader.setDataSource(app, song)
            val data = reader.embeddedPicture ?: return null
            val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(data, 0, data.size, size)
            var step = 1
            while (minOf(size.outWidth, size.outHeight) / (step * 2) >= COVER) step *= 2
            BitmapFactory.decodeByteArray(data, 0, data.size, BitmapFactory.Options().apply { inSampleSize = step })
        } catch (e: Exception) {
            null
        } finally {
            reader.release()
        }
    }
}
