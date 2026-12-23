package app.instinctmap.core

import java.io.File
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.max

/**
 * Pre-load: every tile within MARGIN px of the active route at the watch's zooms, on each stretch's rotation,
 * converted and kept on the phone, so the map works later without a signal. As tile-origin/warm.py, but in
 * the same process and on the plan the watch asks for (rn = 8).
 *
 * Also, on request: the source tiles of an area (no route needed), kept in [areaFile] until they are all here.
 */
class Warm(
    private val routes: Routes,
    private val tiles: Tiles,
    private val areaFile: File,
    private val onStatus: (String) -> Unit = {},
) {
    companion object {
        const val WORLD_Z = 20
        val ZOOMS = intArrayOf(15, 16, 14) // the watch's default zoom and its neighbours; others: on demand
        const val MARGIN = 128 // px around the route at each zoom
        const val STEP = 32 // px between samples along the route
        const val PARALLEL = 4 // tiles at a time, as a browser loads a map
        const val PAUSE_MS = 300L // after 2 * PARALLEL that needed downloads: some 25 tiles a second, easy on OpenTopoMap
        const val RN = 8 // the watch's rotSteps (watch/source/Config.mc)

        data class T(val z: Int, val x: Int, val y: Int, val r: Int)

        const val RADIUS_M = 20_000.0 // the area download

        /** source tiles (256 px) of zoom z within radius m of (lat, lon), nearest first */
        fun circle(lat: Double, lon: Double, z: Int, radius: Double): List<Pair<Int, Int>> {
            val (wx, wy) = Gpx.project(lat, lon)
            val size = 256.0 * (1 shl (WORLD_Z - z)) // a tile, in zoom 20 px
            val rad = radius / (40_075_016.7 * cos(Math.toRadians(lat)) / Gpx.WORLD)
            val out = ArrayList<Pair<Double, Pair<Int, Int>>>()
            for (x in floor((wx - rad) / size).toInt()..floor((wx + rad) / size).toInt()) {
                for (y in floor((wy - rad) / size).toInt()..floor((wy + rad) / size).toInt()) {
                    val dx = max(max(x * size - wx, wx - (x + 1) * size), 0.0)
                    val dy = max(max(y * size - wy, wy - (y + 1) * size), 0.0)
                    if (dx * dx + dy * dy > rad * rad) continue
                    val cx = (x + 0.5) * size - wx
                    val cy = (y + 0.5) * size - wy
                    out.add(Pair(cx * cx + cy * cy, Pair(x, y)))
                }
            }
            return out.sortedBy { it.first }.map { it.second }
        }

        /** of the area download: zoom to radius; some 900 tiles, 20 MB */
        val AREA = mapOf(13 to RADIUS_M, 14 to RADIUS_M, 15 to 6_000.0)

        fun areaCount(lat: Double, lon: Double) = AREA.keys.sumOf { circle(lat, lon, it, AREA.getValue(it)).size }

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
    private var doneAt = 0L
    private var purgedAt = 0L
    private val pool = Executors.newFixedThreadPool(PARALLEL) { r -> Thread(r, "download").apply { isDaemon = true } }

    /**
     * work on every item of todo, PARALLEL at a time: the number that failed, null when stale() became true.
     * Gives up when nothing gets through (no signal).
     */
    private fun <T> each(todo: List<T>, stale: () -> Boolean, progress: (Int) -> Unit, work: (T) -> Unit): Int? {
        var bad = 0
        var k = 0
        for (chunk in todo.chunked(2 * PARALLEL)) {
            if (stale() || Thread.currentThread().isInterrupted) return null
            progress(k)
            val before = tiles.downloads.get()
            bad += pool.invokeAll(chunk.map { t -> Callable { runCatching { work(t) }.isFailure } }).count { it.get() }
            k += chunk.size
            if (bad == k && bad >= 16) return todo.size
            if (tiles.downloads.get() != before) Thread.sleep(PAUSE_MS)
        }
        return bad
    }
    private val lock = Object()
    private var thread: Thread? = null

    private fun say(s: String) {
        status = s
        onStatus(s)
    }

    private class Area(val lat: Double, val lon: Double)

    @Volatile private var areaChanges = 0
    private var area: Area? = runCatching {
        val (a, b) = areaFile.readText().trim().split(' ')
        Area(a.toDouble(), b.toDouble())
    }.getOrNull()

    val hasArea get() = area != null

    /** start the download of the area around a point, or stop it (null) */
    fun setArea(at: Pair<Double, Double>?) {
        synchronized(lock) {
            area = at?.let { (lat, lon) ->
                require(lat in -85.0..85.0 && lon in -180.0..180.0) { "bad area" }
                Area(lat, lon)
            }
            if (at == null) areaFile.delete() else {
                areaFile.parentFile?.mkdirs()
                areaFile.writeText("${at.first} ${at.second}")
            }
            areaChanges++
            if (area == null) say("")
            lock.notifyAll()
        }
    }

    /**
     * The source tiles of zoom z being fetched (the active route's surroundings, else the area) inside the
     * window x0..x1, y0..y1: flat x, y pairs, on the phone and still missing.
     */
    fun outline(z: Int, x0: Int, y0: Int, x1: Int, y1: Int): Map<String, List<Int>> {
        val want: Collection<Pair<Int, Int>> = if (routes.active != null) {
            val r = routes.watchRoute("", RN.toString())
            @Suppress("UNCHECKED_CAST")
            if ((r["v"] as String).isEmpty()) emptyList()
            else corridor(r["p"] as List<Int>, null, RN, intArrayOf(z))
                .mapTo(LinkedHashSet()) { Pair(Math.floorDiv(it.x, 2), Math.floorDiv(it.y, 2)) }
        } else {
            area?.let { a -> AREA[z]?.let { circle(a.lat, a.lon, z, it) } } ?: emptyList()
        }
        val done = ArrayList<Int>()
        val todo = ArrayList<Int>()
        for ((x, y) in want) {
            if (x !in x0..x1 || y !in y0..y1) continue
            (if (tiles.hasSource(z, x, y)) done else todo).apply { add(x); add(y) }
        }
        return mapOf("done" to done, "todo" to todo)
    }

    /** false when some tiles of the area failed */
    private fun warmArea(changes: Int, gen: Int): Boolean {
        val a = area ?: return true
        val all = AREA.flatMap { (z, radius) -> circle(a.lat, a.lon, z, radius).map { Triple(z, it.first, it.second) } }
        val todo = all.filter { !tiles.hasSource(it.first, it.second, it.third) }
        val bad = each(todo, { routes.changes != changes || areaChanges != gen },
            { say("downloading the area: ${all.size - todo.size + it} of ${all.size} tiles") },
        ) { tiles.sourceBytes(it.first, it.second, it.third) } ?: return true
        if (bad > 0) {
            say("downloading the area: $bad tiles failed, trying again later")
            return false
        }
        synchronized(lock) {
            if (areaChanges != gen) return true
            area = null
            areaFile.delete()
        }
        say("area on the phone: ${all.size} tiles")
        return true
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
                if (System.currentTimeMillis() - purgedAt > 24 * 3600 * 1000) {
                    tiles.purge()
                    purgedAt = System.currentTimeMillis()
                }
                val changes = routes.changes
                val gen = areaChanges
                val ver = try {
                    warm(done, changes)
                } catch (e: InterruptedException) {
                    throw e
                } catch (e: Exception) {
                    say("pre-load: ${e.message}")
                    null
                }
                var areaOk = true
                if (ver != null) {
                    done = ver
                    areaOk = warmArea(changes, gen) // after the route's tiles
                }
                synchronized(lock) {
                    if (routes.changes == changes && areaChanges == gen) lock.wait(if (ver == null || !areaOk) 120_000 else 600_000)
                }
            }
        } catch (_: InterruptedException) {
        }
    }

    /** the version when every tile of the active route is on the phone, null when some failed or a change came */
    private fun warm(done: String, changes: Int): String? {
        val a = routes.active ?: return "".also { say("") }
        val r = routes.watchRoute("", RN.toString())
        val ver = r["v"] as String
        // looked at again once a day: tiles turn obsolete (Tiles.MAX_AGE_MS)
        if (ver.isEmpty() || ver == done && System.currentTimeMillis() - doneAt < 24 * 3600 * 1000) return ver
        @Suppress("UNCHECKED_CAST")
        val all = corridor(r["p"] as List<Int>, r["rr"] as List<Int>, RN)
        val todo = all.filter { !tiles.has(it.z, it.x, it.y, it.r, RN) }
        val bad = each(todo, { routes.changes != changes },
            { say("pre-loading the map of $a: ${all.size - todo.size + it} of ${all.size} tiles") },
        ) { tiles.rows(it.z, it.x, it.y, it.r, RN) } ?: return null
        if (bad > 0) {
            say("pre-load of $a: $bad of ${all.size} tiles failed, trying again later")
            return null
        }
        say("map of $a on the phone: ${all.size} tiles")
        doneAt = System.currentTimeMillis()
        return ver
    }
}
