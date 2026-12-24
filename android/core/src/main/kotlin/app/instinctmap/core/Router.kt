package app.instinctmap.core

import btools.router.OsmNodeNamed
import btools.router.RoutingContext
import btools.router.RoutingEngine
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.net.HttpURLConnection
import java.net.URL
import java.nio.ByteBuffer
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/**
 * Walking routes on the phone, with BRouter (:brouter, hiking-mountain). Its data comes from [base] in files of
 * 5 x 5 degrees (100-250 MB), each 25 squares of 1 degree behind an index: only the squares a leg needs are
 * fetched (a few MB each), into a sparse file of the full length.
 */
class Router(private val dir: File, private val base: String = "https://brouter.de/brouter/segments4/") {
    /** "" or what is being downloaded, for the page */
    @Volatile var status = ""
        private set

    /** [lat, lon] along the way from a to b, null if there is none. Throws SourceUnavailable without the data. */
    @Synchronized
    fun leg(aLat: Double, aLon: Double, bLat: Double, bLon: Double): List<DoubleArray>? {
        require(listOf(aLat, bLat).all { it in -85.0..85.0 } && listOf(aLon, bLon).all { it in -180.0..<180.0 }) { "bad leg" }
        require(Gpx.lengthM(listOf(doubleArrayOf(aLat, aLon), doubleArrayOf(bLat, bLon))) < MAX_M) { "too far apart" }
        // the squares under both ends and some way around them: a path may go round
        val m = max(0.04, 0.25 * max(Math.abs(aLat - bLat), Math.abs(aLon - bLon)))
        try {
            for (lat in floor(min(aLat, bLat) - m).toInt()..floor(max(aLat, bLat) + m).toInt()) {
                for (lon in floor(min(aLon, bLon) - m).toInt()..floor(max(aLon, bLon) + m).toInt()) {
                    need(lat, lon)
                }
            }
        } catch (e: IOException) {
            throw SourceUnavailable("no path data: ${e.message}")
        } finally {
            status = ""
        }
        val rc = RoutingContext()
        rc.localFunction = profile().absolutePath
        val points = mutableListOf(point("from", aLat, aLon), point("to", bLat, bLon)) // the engine edits it
        val engine = RoutingEngine(null, null, dir, points, rc)
        engine.quite = true
        engine.doRun(20_000)
        if (engine.errorMessage != null) return null
        val way = engine.foundTrack.nodes.map { doubleArrayOf(it.iLat / 1e6 - 90, it.iLon / 1e6 - 180) }
        return way.ifEmpty { null }
    }

    private fun point(label: String, lat: Double, lon: Double) = OsmNodeNamed().apply {
        name = label
        ilat = ((lat + 90) * 1e6 + 0.5).toInt()
        ilon = ((lon + 180) * 1e6 + 0.5).toInt()
    }

    private fun profile(): File {
        val out = File(dir, "profile")
        out.mkdirs()
        for (name in listOf("hiking-mountain.brf", "lookups.dat")) {
            val data = Router::class.java.getResourceAsStream("/brouter/$name")!!.use { it.readBytes() }
            val f = File(out, name)
            if (f.length() != data.size.toLong()) f.writeBytes(data)
        }
        return File(out, "hiking-mountain.brf")
    }

    /** makes sure the square of 1 degree with its south-west corner at lat/lon is in its file */
    private fun need(lat: Int, lon: Int) {
        val lon5 = Math.floorDiv(lon, 5) * 5
        val lat5 = Math.floorDiv(lat, 5) * 5
        val name = (if (lon5 < 0) "W${-lon5}" else "E$lon5") + "_" + (if (lat5 < 0) "S${-lat5}" else "N$lat5") + ".rd5"
        val file = File(dir, name)
        val none = File(dir, "$name.none") // open sea: the server has no such file
        if (none.exists()) return
        dir.mkdirs()
        if (!file.exists() && !create(name, file)) {
            none.createNewFile()
            return
        }
        RandomAccessFile(file, "rw").use { f ->
            val index = ByteArray(200).also { f.readFully(it) }
            val ends = ByteBuffer.wrap(index).let { b -> LongArray(25) { b.getLong() and 0xffffffffffffL } }
            val i = (lon - lon5) * 5 + (lat - lat5)
            val from = if (i > 0) ends[i - 1] else 200L
            val size = (ends[i] - from).toInt()
            if (size == 0) return
            val head = ByteArray(min(size, 4096))
            f.seek(from)
            f.readFully(head)
            if (head.any { it != 0.toByte() }) return // here already
            // the server rebuilds its files weekly: a changed one is started anew
            if (!fetch(name, 0, 200).first.contentEquals(index)) {
                f.close()
                file.delete()
                return need(lat, lon)
            }
            val data = fetch(name, from, size) { got ->
                status = "Getting path data: ${got / 100_000 / 10.0} of ${size / 100_000 / 10.0} MB"
            }.first
            // its own index last: a broken download is not taken for a whole one
            f.seek(from + head.size)
            f.write(data, head.size, size - head.size)
            f.fd.sync()
            f.seek(from)
            f.write(data, 0, head.size)
        }
    }

    /** an empty file of the right length with its index and its tail; false if the server has none */
    private fun create(name: String, file: File): Boolean {
        status = "Getting path data"
        val (index, total) = try {
            fetch(name, 0, 200)
        } catch (e: NoSuchFile) {
            return false
        }
        val end = ByteBuffer.wrap(index, 24 * 8, 8).getLong() and 0xffffffffffffL
        val tail = fetch(name, end, (total - end).toInt()).first
        val part = File(dir, "$name.part")
        RandomAccessFile(part, "rw").use { f ->
            f.setLength(total)
            f.write(index)
            f.seek(end)
            f.write(tail)
        }
        if (!part.renameTo(file)) throw IOException("cannot write $name")
        return true
    }

    private class NoSuchFile : IOException("no such file")

    /** size bytes from offset, and the length of the whole file */
    private fun fetch(name: String, offset: Long, size: Int, progress: (Int) -> Unit = {}): Pair<ByteArray, Long> {
        val c = URL(base + name).openConnection() as HttpURLConnection
        c.connectTimeout = 10_000
        c.readTimeout = 20_000
        c.setRequestProperty("User-Agent", "InstinctMap/0.1")
        c.setRequestProperty("Range", "bytes=$offset-${offset + size - 1}")
        try {
            if (c.responseCode == 404) throw NoSuchFile()
            if (c.responseCode != 206) throw IOException("HTTP ${c.responseCode}")
            val total = c.getHeaderField("Content-Range").substringAfter('/').toLong()
            val data = ByteArray(size)
            var got = 0
            c.inputStream.use { inp ->
                while (got < size) {
                    val n = inp.read(data, got, min(size - got, 65536))
                    if (n < 0) throw IOException("cut short")
                    got += n
                    progress(got)
                }
            }
            return data to total
        } finally {
            c.disconnect()
        }
    }

    companion object {
        const val MAX_M = 60_000.0 // a leg of a route on foot
    }
}
