package app.instinctmap.core

import java.io.File
import java.security.MessageDigest
import kotlin.math.max

/** GPX routes in dir/routes/ and the active one (dir/active). */
class Routes(private val dir: File) {
    companion object {
        const val MIN_POINTS = 150 // watchPoints: simplified at most down to this many points to make room for the ramps
        private val NAME = Regex("""[\p{L}\p{M}\p{N}_ .()+-]{1,80}\.gpx""")

        fun safeName(name: String?): String {
            val n = (name ?: "").substringAfterLast('/')
            require(NAME.matches(n)) { "bad file name" }
            return n
        }

        /** the route the watch gets: points and the route-up plan with its ramps, at most Gpx.MAX_POINTS points */
        fun watchPoints(latlons: List<DoubleArray>, n: Int = Rotation.ROT_N): Pair<List<P>, List<Int>> {
            var limit = Gpx.MAX_POINTS
            while (true) {
                val pts = Gpx.simplify(latlons, limit)
                val (p, rr) = Rotation.withRamps(pts, Rotation.plan(pts, n), n)
                if (p.size <= Gpx.MAX_POINTS) return Pair(p, rr)
                if (limit <= MIN_POINTS) break
                limit = max(MIN_POINTS, pts.size - (p.size - Gpx.MAX_POINTS))
            }
            val pts = Gpx.simplify(latlons)
            return Pair(pts, Rotation.plan(pts, n))
        }
    }

    class Route(
        val name: String, val title: String, val ver: String, val km: Double,
        val latlons: List<DoubleArray>, val points: List<P>, val rr: List<Int>, val n: Int,
    )

    private val routes = File(dir, "routes")
    private val activeFile = File(dir, "active")
    private val cache = HashMap<String, Route>()

    /** last use of the app's page (ms): the watch checks the route more often meanwhile */
    @Volatile var lastWeb = 0L

    /** bumped on every change (the pre-load watches it) */
    @Volatile var changes = 0
        private set

    var active: String?
        get() = activeFile.takeIf { it.exists() }?.readText()?.trim()?.ifEmpty { null }
        set(v) {
            dir.mkdirs()
            activeFile.writeText(v ?: "")
            changes++
        }

    /** every point of the file, for editing */
    fun track(name: String): List<DoubleArray> = Gpx.parse(File(routes, safeName(name)).readBytes()).second

    /** the route with a plan of n steps (the watch asks for rn=8: fewer turns of the map); without ramps each turn
     *  of the map is one jump, not steps 20 m apart (each step would load a whole screen of tiles) */
    @Synchronized
    fun route(name: String, n: Int = Rotation.ROT_N, ramps: Boolean = true): Route {
        val f = File(routes, safeName(name))
        val key = "$name/${f.lastModified()}/$n/$ramps"
        cache[key]?.let { return it }
        val data = f.readBytes()
        val (title, latlons) = Gpx.parse(data)
        val (pts, rr) = if (ramps) watchPoints(latlons, n) else Gpx.simplify(latlons).let { Pair(it, Rotation.plan(it, n)) }
        val sha = MessageDigest.getInstance("SHA-1").apply { update(name.toByteArray()); update(data) }.digest()
        val r = Route(
            name = name,
            title = title.ifEmpty { name.dropLast(4) },
            ver = sha.joinToString("") { "%02x".format(it) }.take(10) + if (ramps) "" else "d",
            km = Math.round(Gpx.lengthM(latlons) / 10) / 100.0,
            latlons = latlons.filterIndexed { i, _ -> i % max(1, latlons.size / 2000) == 0 },
            points = pts, rr = rr, n = n,
        )
        if (cache.size > 32) cache.clear()
        cache[key] = r
        return r
    }

    fun list(): List<Map<String, Any?>> {
        val active = active
        return (routes.listFiles { f -> f.name.endsWith(".gpx") } ?: emptyArray()).sortedBy { it.name }.map { f ->
            try {
                val r = route(f.name)
                mapOf("name" to f.name, "title" to r.title, "km" to r.km, "points" to r.points.size, "active" to (f.name == active))
            } catch (e: Exception) { // a broken file is listed, not fatal
                mapOf("name" to f.name, "error" to (e.message ?: e.toString()), "active" to (f.name == active))
            }
        }
    }

    fun add(name: String, data: ByteArray) {
        val n = safeName(name)
        Gpx.parse(data) // refuse what does not parse
        routes.mkdirs()
        File(routes, n).writeBytes(data)
        changes++
    }

    fun delete(name: String) {
        val n = safeName(name)
        File(routes, n).delete()
        if (active == n) active = null
        changes++
    }

    /** GET /api/watch/i2/route?have=&rn=&ramp= (ramp=0: a plan without ramps) */
    fun watchRoute(have: String, rn: String?, ramps: Boolean = true): Map<String, Any?> {
        val check = if (System.currentTimeMillis() - lastWeb < 600_000) 30 else 600
        val a = active
        if (a == null || !File(routes, a).exists()) return mapOf("v" to "", "c" to check)
        val n = if (rn == "8") 8 else Rotation.ROT_N
        val r = route(a, n, ramps)
        if (have == r.ver && rn in listOf(null, Rotation.ROT_N.toString(), "8")) return mapOf("v" to r.ver, "c" to check)
        val flat = ArrayList<Int>(r.points.size * 2)
        var px = 0
        var py = 0
        for ((i, p) in r.points.withIndex()) {
            if (i == 0) { flat.add(p.x); flat.add(p.y) } else { flat.add(p.x - px); flat.add(p.y - py) }
            px = p.x; py = p.y
        }
        val title = r.title.let { if (it.codePointCount(0, it.length) > 40) it.substring(0, it.offsetByCodePoints(0, 40)) else it }
        return mapOf("v" to r.ver, "n" to title, "p" to flat, "rn" to n, "rr" to r.rr, "c" to check)
    }
}
