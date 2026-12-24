package app.instinctmap.core

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CoreTest {
    @Test fun tilesAreKeptForAMonth() {
        val dir = java.nio.file.Files.createTempDirectory("tiles").toFile()
        var fetches = 0
        var online = true
        val tiles = Tiles(dir, { null }, {
            fetches++
            if (!online) throw SourceUnavailable("no signal")
            byteArrayOf(fetches.toByte())
        })
        val get = { tiles.sourceBytes(14, 8800, 5500)[0].toInt() }
        assertEquals(1, get())
        assertEquals(1, get()) // used again
        assertEquals(1, fetches)
        val file = File(dir, "otm/14/8800/5500.img")
        file.setLastModified(System.currentTimeMillis() - Tiles.MAX_AGE_MS - 1000)
        assertTrue(!tiles.hasSource(14, 8800, 5500)) // obsolete: the downloads fetch it again
        online = false
        org.junit.Assert.assertThrows(SourceUnavailable::class.java) { get() } // a month old: not served
        online = true
        assertEquals(3, get())
        file.setLastModified(System.currentTimeMillis() - Tiles.MAX_AGE_MS - 1000)
        tiles.purge()
        assertTrue(!file.exists() && !file.parentFile.exists() && dir.exists())
        dir.deleteRecursively()
    }

    @Test fun areaDownloadIsAboutTwentyMegabytes() {
        for (lat in listOf(46.4, 50.1)) assertTrue(Warm.areaCount(lat, 14.4) in 700..1100)
    }

    @Test fun fontRow() {
        val row = BooleanArray(128)
        for (i in 0 until 20) row[i] = true // 20 black: no glyph for that run, 16 and the rest in a literal
        row[30] = true
        val s = FontCode.encodeRow(row, 0, 128)
        assertEquals(listOf(0x300 + 8, 0x100 + 0xf0, 0x100 + 0x02), s.map { it.code }) // 16 px is run 8
        val runs = (8..128).map { FontCode.runGlyph(it) }.distinct() // the font's runs: 8..16, then 24, 32, ... 128
        assertEquals(listOf(8, 9, 10, 11, 12, 13, 14, 15, 16) + (24..128 step 8), runs)
        assertEquals(runs.indices.toList(), runs.map { FontCode.runIndex(it) }) // numbered without gaps
        for (n in 8..128) assertTrue(n - FontCode.runGlyph(n) < 8) // the rest fits in a literal
        assertEquals("Ȁ", FontCode.encodeRow(BooleanArray(128), 0, 128)) // all white: one glyph, never ""
    }

    @Test fun cut() {
        val rows = (0 until 12).map { "r$it" }
        val c = FontCode.cut(rows)
        assertEquals(5, c.size)
        assertEquals("r0\nr5\nr10", c[0])
        assertEquals("r4\nr9", c[4])
    }

    @Test fun fontRowBack() {
        val rnd = java.util.Random(1)
        for (n in 0 until 300) { // rows of runs of random lengths
            val row = BooleanArray(128)
            var x = 0
            var v = n % 2 == 0
            while (x < 128) {
                val r = 1 + rnd.nextInt(if (n % 3 == 0) 5 else 130)
                for (i in x until minOf(x + r, 128)) row[i] = v
                x += r
                v = !v
            }
            val back = BooleanArray(128)
            FontCode.decodeRow(FontCode.encodeRow(row, 0, 128), back, 0, 128)
            assertTrue(row.contentEquals(back))
        }
    }

    @Test fun cellsBlankTile() {
        val c = CellCode.encode(BooleanArray(128 * 128), 128, 128)
        assertEquals(listOf(22, 21), c.map { it.split('\n').size }) // 43 rows of cells
        assertTrue(c.all { s -> s.split('\n').all { it.length == 1 } }) // one glyph a row, never ""
    }

    @Test fun routeWithoutRamps() {
        val pts = (0..100).map { doubleArrayOf(50.0 + it * 0.00018, 14.4) } + (1..100).map { doubleArrayOf(50.018, 14.4 + it * 0.00028) }
        val p = Gpx.simplify(pts)
        assertEquals(4, Rotation.plan(p, 8).size) // the corner is one jump of 90 degrees
        assertEquals(6, Routes.watchPoints(pts, 8).second.size) // with ramps: two steps
    }

    @Test fun reduce() {
        assertEquals(Pair(1, 8), Rotation.reduce(2, 16))
        assertEquals(Pair(3, 8), Rotation.reduce(3, 8))
    }

    @Test fun json() {
        assertEquals("""{"t":["a\nb","č"],"n":[1,2],"x":null,"k":6.5}""",
            Json.encode(mapOf("t" to listOf("a\nb", "č"), "n" to listOf(1, 2), "x" to null, "k" to 6.5)))
    }

    @Test fun png() {
        val b = Png.oneBit(BooleanArray(128 * 128) { it % 3 == 0 }, 128, 128)
        val img = javax.imageio.ImageIO.read(b.inputStream())
        assertEquals(128, img.width)
        assertEquals(0, img.getRGB(0, 0) and 0xFFFFFF) // black
        assertEquals(0xFFFFFF, img.getRGB(1, 0) and 0xFFFFFF) // white
    }

    @Test fun routeAndPlan() {
        // an L: 2 km north, then 2 km east
        val pts = ArrayList<DoubleArray>()
        for (i in 0..100) pts.add(doubleArrayOf(50.0 + i * 0.00018, 14.4))
        for (i in 1..100) pts.add(doubleArrayOf(50.018, 14.4 + i * 0.00028))
        val (p, rr) = Routes.watchPoints(pts, 8)
        assertEquals(0, rr[1]) // north first
        assertEquals(2, rr.last()) // then east: 2 of 8
        assertTrue(p.size in 3..300)
    }

    @Test fun mapLibraryFromTheApp() {
        val dir = java.nio.file.Files.createTempDirectory("companion").toFile()
        val c = Companion(dir, imageIoDecoder, { "page".toByteArray() }, { if (it == "leaflet/leaflet.js") "js".toByteArray() else null })
        fun get(path: String) = c.handle(Request("GET", path, emptyMap(), ByteArray(0)))
        assertEquals("js", String(get("/leaflet/leaflet.js").body))
        assertEquals(404, get("/leaflet/images/layers.png").code) // not there
        assertTrue(get("/leaflet/../index.html").code != 200)
        dir.deleteRecursively()
    }

    @Test fun server() {
        val dir = java.nio.file.Files.createTempDirectory("companion").toFile()
        val c = Companion(dir, imageIoDecoder, { "page".toByteArray() })
        val gpx = """<?xml version="1.0"?><gpx xmlns="http://www.topografix.com/GPX/1/1"><trk><name>Loop</name><trkseg>
            <trkpt lat="50.0" lon="14.4"/><trkpt lat="50.01" lon="14.4"/><trkpt lat="50.01" lon="14.42"/></trkseg></trk></gpx>"""
        assertEquals(200, c.handle(Request("POST", "/api/routes", mapOf("name" to "loop.gpx"), gpx.toByteArray())).code)
        assertEquals(400, c.handle(Request("POST", "/api/routes", mapOf("name" to "x.txt"), gpx.toByteArray())).code)
        assertEquals(400, c.handle(Request("POST", "/api/routes", mapOf("name" to "bad.gpx"), "<gpx".toByteArray())).code)
        assertEquals("""{"v":"","c":30}""", String(c.handle(Request("GET", "/api/watch/i2/route", emptyMap(), ByteArray(0))).body))
        c.handle(Request("POST", "/api/active", mapOf("name" to "loop.gpx"), ByteArray(0)))
        val r = String(c.handle(Request("GET", "/api/watch/i2/route", mapOf("rn" to "8"), ByteArray(0))).body)
        assertTrue(r, r.contains("\"n\":\"Loop\"") && r.contains("\"rn\":8"))
        val v = Regex("\"v\":\"(\\w+)\"").find(r)!!.groupValues[1]
        assertEquals("""{"v":"$v","c":30}""", String(c.handle(Request("GET", "/api/watch/i2/route", mapOf("have" to v, "rn" to "8"), ByteArray(0))).body))
        dir.deleteRecursively()
    }
}
