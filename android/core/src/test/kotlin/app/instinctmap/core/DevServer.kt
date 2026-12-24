package app.instinctmap.core

import java.io.ByteArrayInputStream
import java.io.File
import javax.imageio.ImageIO

/** ImageIO's PNG decoder: the JVM stand-in for Android's BitmapFactory */
val imageIoDecoder = Decoder { bytes ->
    ImageIO.read(ByteArrayInputStream(bytes))?.let { img ->
        if (img.width != 256 || img.height != 256) return@let null
        Convert.Rgb(256, 256, img.getRGB(0, 0, 256, 256, null, 0, 256).map { it and 0xFFFFFF }.toIntArray())
    }
}

/**
 * The companion's server on this PC (./gradlew :core:devServer): the simulator's watch/build.sh (without -c)
 * talks to it as to the phone. DATA: its folder (default build/dev); PORT (8770); the app's page.
 */
fun main() {
    val data = File(System.getenv("DATA") ?: "build/dev")
    val page = File("../app/src/main/assets/index.html")
    val c = Companion(data, imageIoDecoder, { page.readBytes() },
        { name -> File(page.parentFile, name).takeIf { it.isFile }?.readBytes() }) { println("status: $it") }
    val port = (System.getenv("PORT") ?: "8770").toInt()
    HttpServer(port, c::handle) { println(it) }.start()
    c.warm.start()
    println("companion on http://127.0.0.1:$port/ (data ${data.absolutePath})")
    Thread.currentThread().join()
}
