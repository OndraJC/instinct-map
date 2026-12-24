package app.instinctmap.companion

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ColorSpace
import app.instinctmap.core.Companion
import app.instinctmap.core.Convert
import app.instinctmap.core.Decoder
import app.instinctmap.core.HttpServer
import app.instinctmap.core.Response
import android.util.Log

/**
 * The one companion of the process and its HTTP server. The server listens while the app is open (its page comes
 * from it) or the service is on; the watch is answered only with the service on.
 */
object Core {
    const val PORT = 8770 // watch/source-local/Backend.mc: http://127.0.0.1:8770
    @Volatile private var instance: Companion? = null
    /** the pre-load's status line, for the notification */
    @Volatile var onStatus: (String) -> Unit = {}

    private val decoder = Decoder { bytes ->
        val o = BitmapFactory.Options().apply {
            inPreferredConfig = Bitmap.Config.ARGB_8888
            inPremultiplied = false
            inPreferredColorSpace = ColorSpace.get(ColorSpace.Named.SRGB)
        }
        var b = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, o) ?: return@Decoder null
        if (b.width != 256 || b.height != 256) b = Bitmap.createScaledBitmap(b, 256, 256, true)
        val px = IntArray(256 * 256)
        b.getPixels(px, 0, 256, 0, 0, 256, 256)
        for (i in px.indices) px[i] = px[i] and 0xFFFFFF // as Pillow's convert("RGB"): alpha dropped
        Convert.Rgb(256, 256, px)
    }

    private var server: HttpServer? = null
    @Volatile var activityOpen = false

    /** null, or why it cannot listen */
    @Synchronized
    fun listen(ctx: Context): String? {
        if (server != null) return null
        val core = get(ctx)
        try {
            server = HttpServer(PORT, { q ->
                if (!ServerService.running && q.path.startsWith("/api/watch/")) {
                    Response.json(423, mapOf("error" to "stopped")) // watch/source: netState
                } else core.handle(q)
            }) { Log.d("InstinctMap", it) }.also { it.start() }
        } catch (e: Exception) {
            return "port $PORT is taken: ${e.message}"
        }
        core.warm.start()
        core.warm.poke()
        return null
    }

    @Synchronized
    fun closeIfIdle(ctx: Context) {
        if (activityOpen || ServerService.running) return
        server?.stop()
        server = null
        get(ctx).warm.stop()
    }

    fun get(ctx: Context): Companion = instance ?: synchronized(this) {
        instance ?: run {
            val app = ctx.applicationContext
            Companion(app.filesDir, decoder, { app.assets.open("index.html").use { it.readBytes() } },
                { name -> runCatching { app.assets.open(name).use { it.readBytes() } }.getOrNull() }) { onStatus(it) }
                .also { instance = it }
        }
    }
}
