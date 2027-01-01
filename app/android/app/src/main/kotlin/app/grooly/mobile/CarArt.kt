package app.grooly.mobile

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import com.ryanheise.audioservice.AudioServicePlugin
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Gives Android Auto the pictures of its lists. The app says where a picture is, or how to draw it,
 * and only for names it put in a list itself. The sign-in never leaves the app.
 */
class CarArt : ContentProvider() {
    companion object {
        private const val SIDE = 400
        private const val PATIENCE = 9L
        private const val DAY = 24 * 60 * 60 * 1000L
        private val name = Regex("[0-9a-f]{16}")
        private val main = Handler(Looper.getMainLooper())
    }

    override fun onCreate() = true
    override fun getType(uri: Uri) = "image/*"

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        val key = uri.lastPathSegment ?: ""
        // Waiting for the app on its own main thread would never end.
        if (mode != "r" || !name.matches(key) || Looper.myLooper() == Looper.getMainLooper()) throw FileNotFoundException(key)
        val folder = File(context!!.cacheDir, "car")
        val drawn = File(folder, "$key.png")
        if (drawn.length() > 0 && System.currentTimeMillis() - drawn.lastModified() < DAY) return open(drawn)
        val plan = ask(key) ?: throw FileNotFoundException(key)
        (plan["file"] as? String)?.let { return open(File(it)) }
        try {
            folder.mkdirs()
            folder.listFiles()?.forEach { if (System.currentTimeMillis() - it.lastModified() > DAY) it.delete() }
            val picture = draw(plan)
            // Two lists may ask for the same picture at once.
            val part = File.createTempFile("part", null, folder)
            part.outputStream().use { picture.compress(Bitmap.CompressFormat.PNG, 100, it) }
            picture.recycle()
            if (!part.renameTo(drawn)) part.delete()
        } catch (e: Exception) {
            throw FileNotFoundException("$key: $e")
        } catch (e: OutOfMemoryError) {
            throw FileNotFoundException("$key: $e")
        }
        return open(drawn)
    }

    private fun open(file: File) = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)

    private fun ask(key: String): Map<*, *>? {
        val done = CountDownLatch(1)
        var plan: Map<*, *>? = null
        main.post {
            val engine = FlutterEngineCache.getInstance().get(AudioServicePlugin.getFlutterEngineId())
            if (engine == null) return@post done.countDown()
            MethodChannel(engine.dartExecutor.binaryMessenger, "app.grooly/car").invokeMethod("art", key, object : MethodChannel.Result {
                override fun success(result: Any?) {
                    plan = result as? Map<*, *>
                    done.countDown()
                }
                override fun error(code: String, message: String?, details: Any?) = done.countDown()
                override fun notImplemented() = done.countDown()
            })
        }
        return if (done.await(PATIENCE, TimeUnit.SECONDS)) plan else null
    }

    // --- Drawing, the same pictures as in the app -----------------------------------

    private fun draw(plan: Map<*, *>): Bitmap {
        val side = SIDE.toFloat()
        val picture = Bitmap.createBitmap(SIDE, SIDE, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(picture)
        val brush = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        val back = numbers(plan["back"])
        if (back.isNotEmpty()) {
            brush.shader = LinearGradient(.25f * side, .065f * side, .75f * side, .935f * side, back.first(), back.last(), Shader.TileMode.CLAMP)
            canvas.drawRect(0f, 0f, side, side, brush)
            brush.shader = null
        }
        brush.color = (plan["ink"] as? Number)?.toInt() ?: -1
        val covers = (plan["covers"] as? List<*>).orEmpty().map { (it as? String)?.let(::read) }
        val bars = numbers(plan["bars"])
        val text = plan["text"] as? String
        when {
            bars.isNotEmpty() -> mix(canvas, brush, bars, covers, side)
            covers.size >= 4 -> for (i in 0 until 4) {
                val x = (i % 2) * side / 2
                val y = (i / 2) * side / 2
                put(canvas, brush, covers[i], RectF(x, y, x + side / 2, y + side / 2))
            }
            text != null -> letters(canvas, brush, text, side)
            else -> sound(canvas, brush, side)
        }
        covers.forEach { it?.recycle() }
        return picture
    }

    private fun numbers(list: Any?) = (list as? List<*>).orEmpty().map { (it as Number).toInt() }

    /** A cover, not much larger than it is drawn. */
    private fun read(path: String): Bitmap? {
        val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, size)
        var step = 1
        while (minOf(size.outWidth, size.outHeight) / (step * 2) >= SIDE) step *= 2
        return BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = step })
    }

    /** Fills [to] with the middle of [cover]. */
    private fun put(canvas: Canvas, brush: Paint, cover: Bitmap?, to: RectF) {
        if (cover == null) return
        val s = minOf(cover.width, cover.height)
        val x = (cover.width - s) / 2
        val y = (cover.height - s) / 2
        canvas.drawBitmap(cover, Rect(x, y, x + s, y + s), to, brush)
    }

    private fun mix(canvas: Canvas, brush: Paint, heights: List<Int>, covers: List<Bitmap?>, side: Float) {
        val wide = side * .15f
        val gap = side * .055f
        var x = (side - wide * heights.size - gap * (heights.size - 1)) / 2
        heights.forEachIndexed { i, h ->
            val high = side * h / 100
            val bar = RectF(x, (side - high) / 2, x + wide, (side + high) / 2)
            canvas.drawRoundRect(bar, wide / 2, wide / 2, brush)
            if (covers.isNotEmpty()) {
                canvas.save()
                canvas.clipPath(Path().apply { addRoundRect(bar, wide / 2, wide / 2, Path.Direction.CW) })
                put(canvas, brush, covers[i % covers.size], RectF(bar.centerX() - high / 2, bar.top, bar.centerX() + high / 2, bar.bottom))
                canvas.restore()
            }
            x += wide + gap
        }
    }

    private fun letters(canvas: Canvas, brush: Paint, text: String, side: Float) {
        brush.typeface = Typeface.DEFAULT_BOLD
        brush.textAlign = Paint.Align.CENTER
        brush.textSize = 100f
        brush.textSize = minOf(100f * side * .56f / brush.measureText(text), side * .34f)
        canvas.drawText(text, side / 2, side / 2 - (brush.ascent() + brush.descent()) / 2, brush)
    }

    private fun sound(canvas: Canvas, brush: Paint, side: Float) {
        val unit = side * .38f / 24
        brush.strokeWidth = 2.6f * unit
        brush.strokeCap = Paint.Cap.ROUND
        val middle = side / 2
        for ((x, top, end) in listOf(Triple(6f, 10f, 14f), Triple(10f, 7f, 17f), Triple(14f, 4.5f, 19.5f), Triple(18f, 9f, 15f))) {
            canvas.drawLine(middle + (x - 12) * unit, middle + (top - 12) * unit, middle + (x - 12) * unit, middle + (end - 12) * unit, brush)
        }
    }

    // --- There is nothing else to see or change ---------------------------------------

    override fun query(uri: Uri, columns: Array<out String>?, where: String?, args: Array<out String>?, order: String?): Cursor? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun update(uri: Uri, values: ContentValues?, where: String?, args: Array<out String>?) = 0
    override fun delete(uri: Uri, where: String?, args: Array<out String>?) = 0
}
