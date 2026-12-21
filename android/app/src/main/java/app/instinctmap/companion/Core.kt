package app.instinctmap.companion

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ColorSpace
import app.instinctmap.core.Companion
import app.instinctmap.core.Convert
import app.instinctmap.core.Decoder

/** The one companion of the process: the service serves it, the activity adds shared GPX files to it. */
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

    fun get(ctx: Context): Companion = instance ?: synchronized(this) {
        instance ?: run {
            val app = ctx.applicationContext
            // the page is tile-origin's; its heading and title say "Instinct map dev"
            val name = app.getString(R.string.app_name)
            val page = { app.assets.open("index.html").use { it.readBytes() }.decodeToString()
                .replace("Instinct map dev", name).encodeToByteArray() }
            Companion(app.filesDir, decoder, page) { onStatus(it) }
                .also { instance = it }
        }
    }
}
