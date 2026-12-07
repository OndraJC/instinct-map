package app.instinctmap.core

import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max

/**
 * Pre-load: every tile within MARGIN px of the active route at the watch's zooms, on each stretch's rotation,
 * converted and kept on the phone, so the map works later without a signal. As tile-origin/warm.py, but in
 * the same process and on the plan the watch asks for (rn = 8).
 */
class Warm(private val routes: Routes, private val tiles: Tiles, private val onStatus: (String) -> Unit = {}) {
    companion object {
        const val WORLD_Z = 20
        val ZOOMS = intArrayOf(15, 16, 14, 17, 13, 12) // the app's default zoom first
        const val MARGIN = 96 // px around the route at each zoom
        const val STEP = 32 // px between samples along the route
        const val PAUSE_MS = 250L // after a tile that needed source downloads: easy on OpenTopoMap
        const val RN = 8 // the watch's rotSteps (watch/source/Config.mc)

        data class T(val z: Int, val x: Int, val y: Int, val r: Int)

        /** flat: x0, y0, dx1, dy1, ... (zoom 20 px) -> the tiles near the route, per zoom (warm.py corridor) */
        fun corridor(flat: List<Int>, rr: List<Int>?, rn: Int, zooms: IntArray = ZOOMS, margin: Int = MARGIN): List<T> {
            val pts = ArrayList<DoubleArray>()
            var x = 0.0
            var y = 0.0
            var i = 0
            while (i < flat.size - 1) {
                x += flat[i]; y += flat[i + 1]
                pts.add(doubleArrayOf(x, y))
                i += 2
            }
            val rots = pts.indices.map { if (rr != null) Rotation.rotationAt(rr, it) else 0 }
            val out = ArrayList<T>()
            for (z in zooms) {
                val sc = (1 shl (WORLD_Z - z)).toDouble()
                val seen = HashSet<T>()
                val zp = pts.map { doubleArrayOf(it[0] / sc, it[1] / sc) }
                val samples = arrayListOf(Triple(zp[0][0], zp[0][1], rots[0]))
                for (k in 0 until zp.size - 1) {
                    val (ax, ay) = zp[k]
                    val (bx, by) = zp[k + 1]
                    val n = max(1, (max(abs(bx - ax), abs(by - ay)) / STEP).toInt())
                    for (s in 1..n) samples.add(Triple(ax + (bx - ax) * s / n, ay + (by - ay) * s / n, rots[k]))
                    if (rots[k + 1] != rots[k]) samples.add(Triple(bx, by, rots[k + 1]))
                }
                for ((sx0, sy0, r) in samples) {
                    var sx = sx0
                    var sy = sy0
                    if (r != 0) Rotation.toFrame(sx, sy, r, rn).let { sx = it[0]; sy = it[1] }
                    for (tx in floor((sx - margin) / Tiles.TILE).toInt()..floor((sx + margin) / Tiles.TILE).toInt()) {
                        for (ty in floor((sy - margin) / Tiles.TILE).toInt()..floor((sy + margin) / Tiles.TILE).toInt()) {
                            val t = T(z, tx, ty, r)
                            if (seen.add(t)) out.add(t)
                        }
                    }
                }
            }
            return out
        }
    }

    @Volatile var status = ""
        private set
    private val lock = Object()
    private var thread: Thread? = null

    private fun say(s: String) {
        status = s
        onStatus(s)
    }

    /** look at the active route now (after a change), not at the next poll */
    fun poke() = synchronized(lock) { lock.notifyAll() }

    fun start() {
        if (thread != null) return
        thread = Thread({ loop() }, "preload").apply { isDaemon = true; start() }
    }

    fun stop() {
        thread?.interrupt()
        thread = null
    }

    private fun loop() {
        var done = "" // route version whose tiles are all here
        try {
            while (!Thread.currentThread().isInterrupted) {
                val changes = routes.changes
                val ver = try {
                    warm(done, changes)
                } catch (e: InterruptedException) {
                    throw e
                } catch (e: Exception) {
                    say("pre-load: ${e.message}")
                    null
                }
                if (ver != null) done = ver
                synchronized(lock) { if (routes.changes == changes) lock.wait(if (ver == null) 120_000 else 600_000) }
            }
        } catch (_: InterruptedException) {
        }
    }

    /** the version when every tile of the active route is on the phone, null when some failed or a change came */
    private fun warm(done: String, changes: Int): String? {
        val a = routes.active ?: return "".also { say("") }
        val r = routes.watchRoute("", RN.toString())
        val ver = r["v"] as String
        if (ver.isEmpty() || ver == done) return ver
        @Suppress("UNCHECKED_CAST")
        val all = corridor(r["p"] as List<Int>, r["rr"] as List<Int>, RN)
        val todo = all.filter { !tiles.has(it.z, it.x, it.y, it.r, RN) }
        var bad = 0
        for ((k, t) in todo.withIndex()) {
            if (routes.changes != changes || Thread.currentThread().isInterrupted) return null
            if (k % 10 == 0) say("pre-loading the map of $a: ${all.size - todo.size + k} of ${all.size} tiles")
            val before = tiles.downloads.get()
            try {
                tiles.rows(t.z, t.x, t.y, t.r, RN)
            } catch (e: Exception) {
                bad++
                if (bad >= 20 && bad == k + 1) break // nothing gets through: no signal, try later
            }
            if (tiles.downloads.get() != before) Thread.sleep(PAUSE_MS)
        }
        if (bad > 0) {
            say("pre-load of $a: $bad of ${all.size} tiles failed, trying again later")
            return null
        }
        say("map of $a on the phone: ${all.size} tiles")
        return ver
    }
}
