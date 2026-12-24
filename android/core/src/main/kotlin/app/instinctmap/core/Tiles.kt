package app.instinctmap.core

import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.sin

/** A 256 px source tile (PNG bytes) -> RGB, or null when it does not decode. */
fun interface Decoder {
    fun decode(bytes: ByteArray): Convert.Rgb?
}

/** The source could not be reached (no signal): the watch gets 504 and retries. */
class SourceUnavailable(msg: String) : IOException(msg)

/**
 * Watch tiles from OpenTopoMap: source tiles kept on disk
 * (dir/otm/z/x/y.img, empty = none there), converted tiles too (dir/out/.../z/x/y.txt, one map-font row a line).
 * Every tile is kept and used again for MAX_AGE_MS; then it is useless: not served, and deleted by [purge].
 * A converted tile is as old as the oldest source tile it was made from.
 */
class Tiles(
    private val dir: File,
    private val decoder: Decoder,
    private val fetch: (String) -> ByteArray? = ::download,
) {
    companion object {
        const val TILE = 128 // must match TILE in watch/source/Config.mc
        const val PAD = 16 // context around a tile for the conversion, so neighbouring tiles join
        const val ZMAX = 17
        const val SOURCE = "otm"
        const val METHOD = "lines"
        const val URL_FMT = "https://tile.opentopomap.org/%d/%d/%d.png"
        const val UA = "instinct-map-companion/0.1"
        const val MAX_AGE_MS = 30L * 24 * 3600 * 1000

        fun fresh(f: File) = f.exists() && System.currentTimeMillis() - f.lastModified() < MAX_AGE_MS

        /** bytes, null on 404 (no tile there); throws when the source cannot be reached */
        fun download(url: String): ByteArray? {
            val c = URL(url).openConnection() as HttpURLConnection
            c.setRequestProperty("User-Agent", UA)
            c.connectTimeout = 10_000
            c.readTimeout = 20_000
            try {
                val code = c.responseCode
                if (code == 404) return null
                if (code != 200) throw SourceUnavailable("$url: HTTP $code")
                return c.inputStream.use { it.readBytes() }
            } catch (e: IOException) {
                throw e as? SourceUnavailable ?: SourceUnavailable("$url: ${e.message}")
            } finally {
                c.disconnect()
            }
        }
    }

    /** source tiles downloaded so far (the pre-load paces itself on this) */
    val downloads = AtomicInteger()
    private val oldest = ThreadLocal<Long>() // of the source tiles the running conversion used
    private val locks = ConcurrentHashMap<String, Any>()
    private val pool = Executors.newFixedThreadPool(4) { r -> Thread(r, "source").apply { isDaemon = true } }
    private val bwCache = lru<String, BooleanArray>(256)

    private fun <K, V> lru(n: Int) = object : LinkedHashMap<K, V>(16, 0.75f, true) {
        override fun removeEldestEntry(e: MutableMap.MutableEntry<K, V>?) = size > n
    }

    private fun white() = Convert.Rgb(256, 256)

    fun hasSource(z: Int, x: Int, y: Int): Boolean {
        val n = 1 shl z
        return y !in 0 until n || fresh(File(dir, "$SOURCE/$z/${Math.floorMod(x, n)}/$y.img"))
    }

    /** the source tile as the source sent it (PNG), kept on disk; empty where it has none */
    fun sourceBytes(z: Int, x0: Int, y: Int): ByteArray {
        val n = 1 shl z
        if (y !in 0 until n) return ByteArray(0)
        val x = Math.floorMod(x0, n)
        val f = File(dir, "$SOURCE/$z/$x/$y.img")
        return synchronized(locks.computeIfAbsent(f.path) { Any() }) {
            if (!fresh(f)) {
                val b = fetch(URL_FMT.format(z, x, y)) ?: ByteArray(0)
                downloads.incrementAndGet()
                f.parentFile.mkdirs()
                val tmp = File(f.path + ".tmp")
                tmp.writeBytes(b)
                tmp.renameTo(f)
            }
            f.readBytes()
        }
    }

    /** delete what is older than MAX_AGE_MS */
    fun purge() {
        dir.walkBottomUp().forEach { f ->
            if (f.isFile && !fresh(f)) f.delete()
            else if (f.isDirectory && f != dir) f.delete() // only when empty
        }
    }

    /** 256 px source tile; white where the source has none */
    fun source(z: Int, x: Int, y: Int): Convert.Rgb {
        val data = sourceBytes(z, x, y)
        if (data.isEmpty()) return white()
        return decoder.decode(data) ?: white()
    }

    /** the source tiles sx0..sx1 x sy0..sy1 side by side, fetched 4 at a time (as a browser would) */
    private fun paste(z: Int, sx0: Int, sy0: Int, sx1: Int, sy1: Int): Convert.Rgb {
        val cw = (sx1 - sx0 + 1) * 256
        val canvas = Convert.Rgb(cw, (sy1 - sy0 + 1) * 256)
        val jobs = (sx0..sx1).flatMap { sx -> (sy0..sy1).map { sy -> Triple(sx, sy, pool.submit<Convert.Rgb> { source(z, sx, sy) }) } }
        for ((sx, sy, job) in jobs) {
            val img = try {
                job.get()
            } catch (e: java.util.concurrent.ExecutionException) {
                throw e.cause ?: e
            }
            val f = File(dir, "$SOURCE/$z/${Math.floorMod(sx, 1 shl z)}/$sy.img")
            if (f.exists()) oldest.set(minOf(oldest.get() ?: Long.MAX_VALUE, f.lastModified()))
            val ox = (sx - sx0) * 256
            val oy = (sy - sy0) * 256
            for (row in 0 until 256) System.arraycopy(img.px, row * 256, canvas.px, (oy + row) * cw + ox, 256)
        }
        return canvas
    }

    private fun inner(black: BooleanArray, size: Int): BooleanArray {
        val out = BooleanArray(TILE * TILE)
        for (y in 0 until TILE) System.arraycopy(black, (PAD + y) * size + PAD, out, y * TILE, TILE)
        return out
    }

    /** north-up tile (x, y) on the TILE px grid at zoom z, true = black */
    fun bw(z: Int, x: Int, y: Int): BooleanArray {
        val key = "$z/$x/$y"
        synchronized(bwCache) { bwCache[key] }?.let { return it }
        val left = x * TILE - PAD
        val top = y * TILE - PAD
        val size = TILE + 2 * PAD
        val sx0 = Math.floorDiv(left, 256)
        val sy0 = Math.floorDiv(top, 256)
        val canvas = paste(z, sx0, sy0, Math.floorDiv(left + size - 1, 256), Math.floorDiv(top + size - 1, 256))
        val region = Convert.crop(canvas, left - sx0 * 256, top - sy0 * 256, size, size)
        val out = inner(Convert.lines(region), size)
        synchronized(bwCache) { bwCache[key] = out }
        return out
    }

    /** tile (i, j) of the route-up map turned by rotation r of n: the colour source turned first, then converted */
    fun bwRot(z: Int, i: Int, j: Int, r: Int, n: Int): BooleanArray {
        val size = TILE + 2 * PAD
        val u0 = (i * TILE - PAD).toDouble()
        val v0 = (j * TILE - PAD).toDouble()
        val xs = ArrayList<Double>()
        val ys = ArrayList<Double>()
        for (du in intArrayOf(0, size)) for (dv in intArrayOf(0, size)) {
            val c = Rotation.fromFrame(u0 + du, v0 + dv, r, n)
            xs.add(c[0]); ys.add(c[1])
        }
        val sx0 = floor((xs.min() - 3) / 256).toInt()
        val sy0 = floor((ys.min() - 3) / 256).toInt()
        val sx1 = floor((xs.max() + 3) / 256).toInt()
        val sy1 = floor((ys.max() + 3) / 256).toInt()
        val canvas = paste(z, sx0, sy0, sx1, sy1)
        val a = Rotation.angle(r, n)
        val c = cos(a)
        val s = sin(a)
        val coeffs = doubleArrayOf(c, -s, u0 * c - v0 * s - sx0 * 256, s, c, u0 * s + v0 * c - sy0 * 256)
        val region = Convert.affineBicubic(canvas, size, size, coeffs)
        return inner(Convert.lines(region), size)
    }

    private fun outFile(z: Int, x: Int, y: Int, r: Int, n: Int): File {
        val rot = if (r != 0) "-rot$n.$r" else ""
        return File(dir, "out/$SOURCE-$METHOD-$TILE-f${FontCode.VERSION}$rot/$z/$x/$y.txt")
    }

    /** already converted (on disk) */
    fun has(z: Int, x: Int, y: Int, r0: Int = 0, n0: Int = 1): Boolean {
        val (r, n) = if (r0 != 0) Rotation.reduce(r0, n0) else Pair(0, 1)
        return fresh(outFile(z, x, y, r, n))
    }

    /** the tile's rows as map-font strings, kept on disk once converted */
    fun rows(z: Int, x: Int, y: Int, r0: Int = 0, n0: Int = 1): List<String> {
        val (r, n) = if (r0 != 0) Rotation.reduce(r0, n0) else Pair(0, 1)
        val f = outFile(z, x, y, r, n)
        if (fresh(f)) return f.readText().split('\n')
        synchronized(bwCache) { bwCache.remove("$z/$x/$y") } // made anew, so that its age is known
        oldest.remove()
        val black = if (r != 0) bwRot(z, x, y, r, n) else bw(z, x, y)
        val rows = (0 until TILE).map { FontCode.encodeRow(black, it * TILE, TILE) }
        f.parentFile.mkdirs()
        val tmp = File(f.path + ".${Thread.currentThread().id}.tmp")
        tmp.writeText(rows.joinToString("\n"))
        tmp.renameTo(f)
        oldest.get()?.let { f.setLastModified(it) }
        return rows
    }

    /** the watch's format since the end of December 2026 (f=k, CellCode): {"t": [2 strings]} */
    fun cellsJson(z: Int, x: Int, y: Int, r: Int, n: Int): String {
        val black = BooleanArray(TILE * TILE)
        rows(z, x, y, r, n).forEachIndexed { i, row -> FontCode.decodeRow(row, black, i * TILE, TILE) }
        return Json.encode(mapOf("t" to CellCode.encode(black, TILE, TILE)))
    }

    /** the format before it (f=c): {"t": [CUT_N strings]} */
    fun cutJson(z: Int, x: Int, y: Int, r: Int, n: Int): String = Json.encode(mapOf("t" to FontCode.cut(rows(z, x, y, r, n))))

    /** the old format: {"t": all rows in one string, "n": the length of each row} */
    fun fullJson(z: Int, x: Int, y: Int, r: Int, n: Int): String {
        val rows = rows(z, x, y, r, n)
        return Json.encode(mapOf("t" to rows.joinToString(""), "n" to rows.map { it.length }))
    }

    fun png(z: Int, x: Int, y: Int): ByteArray = Png.oneBit(bw(z, x, y), TILE, TILE)

    /** bytes kept on disk (sources + converted) */
    fun diskBytes(): Long = dir.walkTopDown().filter { it.isFile }.sumOf { it.length() }

    fun clear() {
        File(dir, SOURCE).deleteRecursively()
        File(dir, "out").deleteRecursively()
        synchronized(bwCache) { bwCache.clear() }
    }
}
