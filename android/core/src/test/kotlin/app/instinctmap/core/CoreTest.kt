package app.instinctmap.core

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CoreTest {
    @Test fun fontRow() {
        val row = BooleanArray(128)
        for (i in 0 until 20) row[i] = true // a run of 20 black
        row[30] = true // a literal
        val s = FontCode.encodeRow(row, 0, 128)
        assertEquals(listOf(0x300 + 20, 0x200 + 10, 0x100 + 0x80), s.map { it.code })
        assertEquals("ȁ", FontCode.encodeRow(BooleanArray(128), 0, 128)) // all white: one glyph, never ""
    }

    @Test fun cut() {
        val rows = (0 until 12).map { "r$it" }
        val c = FontCode.cut(rows)
        assertEquals(5, c.size)
        assertEquals("r0\nr5\nr10", c[0])
        assertEquals("r4\nr9", c[4])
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
