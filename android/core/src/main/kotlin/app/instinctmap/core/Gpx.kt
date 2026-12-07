package app.instinctmap.core

import java.io.ByteArrayInputStream
import javax.xml.parsers.DocumentBuilderFactory
import kotlin.math.PI
import kotlin.math.asin
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt
import org.w3c.dom.Element

/** A point in Web Mercator pixels at zoom 20 (WORLD_Z). */
data class P(val x: Int, val y: Int)

/** GPX -> the route the watch draws: Web Mercator pixels at zoom 20, simplified. As tile-origin/gpx.py. */
object Gpx {
    const val WORLD_Z = 20
    const val WORLD = (256L shl WORLD_Z).toDouble() // 2^28, fits a 32-bit Number on the watch
    const val MAX_POINTS = 300 // as the Worker (worker/src/instinct/route.ts), before the ramp points

    fun project(lat: Double, lon: Double): DoubleArray {
        val x = (lon + 180.0) / 360.0 * WORLD
        val s = sin(Math.toRadians(lat))
        val y = (0.5 - ln((1 + s) / (1 - s)) / (4 * PI)) * WORLD
        return doubleArrayOf(x, y)
    }

    /** (name, [lat, lon]) from track points, else route points. Throws on what does not parse. */
    fun parse(data: ByteArray): Pair<String, List<DoubleArray>> {
        val f = DocumentBuilderFactory.newInstance()
        f.isNamespaceAware = true
        runCatching { f.setFeature("http://apache.org/xml/features/disallow-doctype-decl", true) }
        f.isExpandEntityReferences = false
        val root = f.newDocumentBuilder().parse(ByteArrayInputStream(data)).documentElement
        val ns = root.namespaceURI
        fun all(parent: Element, tag: String): List<Element> {
            val nl = if (ns != null) parent.getElementsByTagNameNS(ns, tag) else parent.getElementsByTagName(tag)
            return (0 until nl.length).map { nl.item(it) as Element }
        }
        fun pts(tag: String) = all(root, tag).map {
            doubleArrayOf(it.getAttribute("lat").toDouble(), it.getAttribute("lon").toDouble())
        }
        var p = pts("trkpt")
        if (p.isEmpty()) p = pts("rtept")
        // the track's name, else the first name anywhere
        val nameEl = all(root, "trk").flatMap { trk ->
            all(trk, "name").filter { it.parentNode == trk }
        }.firstOrNull() ?: all(root, "name").firstOrNull()
        return Pair(nameEl?.textContent?.trim() ?: "", p)
    }

    /** Douglas-Peucker, iterative: the indices kept. */
    private fun dp(pts: List<DoubleArray>, tol: Double): List<Int> {
        val keep = BooleanArray(pts.size)
        keep[0] = true
        keep[pts.size - 1] = true
        val stack = ArrayDeque<IntArray>()
        stack.addLast(intArrayOf(0, pts.size - 1))
        val t2 = tol * tol
        while (stack.isNotEmpty()) {
            val (a, b) = stack.removeLast()
            val (ax, ay) = pts[a]
            val (bx, by) = pts[b]
            val dx = bx - ax
            val dy = by - ay
            val l = dx * dx + dy * dy
            var best = -1.0
            var bi = -1
            for (i in a + 1 until b) {
                val (px, py) = pts[i]
                val d = if (l == 0.0) {
                    (px - ax) * (px - ax) + (py - ay) * (py - ay)
                } else {
                    val t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / l))
                    val ex = ax + t * dx - px
                    val ey = ay + t * dy - py
                    ex * ex + ey * ey
                }
                if (d > best) {
                    best = d
                    bi = i
                }
            }
            if (bi >= 0 && best > t2) {
                keep[bi] = true
                stack.addLast(intArrayOf(a, bi))
                stack.addLast(intArrayOf(bi, b))
            }
        }
        return keep.indices.filter { keep[it] }
    }

    /** Project and simplify; the tolerance starts at ~1 px at zoom 16 and grows until it fits. */
    fun simplify(latlons: List<DoubleArray>, maxPoints: Int = MAX_POINTS): List<P> {
        val pts = latlons.map { project(it[0], it[1]) }
        fun round(i: Int) = P(Math.rint(pts[i][0]).toInt(), Math.rint(pts[i][1]).toInt())
        if (pts.size < 3) return pts.indices.map(::round)
        var tol = 16.0
        while (true) {
            val idx = dp(pts, tol)
            if (idx.size <= maxPoints) return idx.map(::round)
            tol *= 1.5
        }
    }

    fun lengthM(latlons: List<DoubleArray>): Double {
        val r = 6371000.0
        var total = 0.0
        for (i in 1 until latlons.size) {
            val (a, b) = latlons[i - 1]
            val (c, d) = latlons[i]
            val p1 = Math.toRadians(a)
            val p2 = Math.toRadians(c)
            val h = sin((p2 - p1) / 2).let { it * it } +
                cos(p1) * cos(p2) * sin(Math.toRadians(d - b) / 2).let { it * it }
            total += 2 * r * asin(sqrt(h))
        }
        return total
    }
}
