package app.instinctmap.core

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sinh

/**
 * Route-up map: the map turned so the route ahead points roughly up, in n steps planned from the route alone.
 * A line-by-line port of tile-origin/rotation.py (which documents the model); keep the two the same.
 */
object Rotation {
    const val ROT_N = 16
    const val SWITCH_M = 800.0
    const val RAMP_STEP_M = 20.0
    const val RAMP_MAX_M = 120.0
    const val EARTH = 40075016.686
    private val WORLD = Gpx.WORLD

    fun angle(r: Int, n: Int) = 2 * PI * r / n

    /** the same rotation with the smallest n (2 of 16 = 1 of 8): one cache entry per angle */
    fun reduce(r: Int, n: Int): Pair<Int, Int> {
        tailrec fun gcd(a: Int, b: Int): Int = if (b == 0) a else gcd(b, a % b)
        val g = gcd(r, n)
        return Pair(r / g, n / g)
    }

    fun toFrame(x: Double, y: Double, r: Int, n: Int): DoubleArray {
        val a = angle(r, n)
        val c = cos(a)
        val s = sin(a)
        return doubleArrayOf(x * c + y * s, -x * s + y * c)
    }

    fun fromFrame(u: Double, v: Double, r: Int, n: Int): DoubleArray {
        val a = angle(r, n)
        val c = cos(a)
        val s = sin(a)
        return doubleArrayOf(u * c - v * s, u * s + v * c)
    }

    /** real metres per world pixel at a world y (zoom 20) */
    private fun mpp(y: Double): Double {
        val lat = atan(sinh(PI - 2 * PI * y / WORLD))
        return EARTH * cos(lat) / WORLD
    }

    /** Python's float %: the result has the divisor's sign */
    private fun pmod(a: Double, b: Double): Double {
        val m = a % b
        return if (m != 0.0 && (m < 0) != (b < 0)) m + b else m
    }

    private fun segM(a: P, b: P) =
        hypot((b.x - a.x).toDouble(), (b.y - a.y).toDouble()) * mpp((a.y + b.y) / 2.0)

    /** points -> [i0, r0, i1, r1, ...]: from point i_k on, rotation r_k. Dynamic programming. */
    fun plan(points: List<P>, n: Int = ROT_N): List<Int> {
        if (points.size < 2) return listOf(0, 0)
        val step = 360.0 / n
        var best: DoubleArray? = null
        val back = ArrayList<IntArray>()
        for (i in 0 until points.size - 1) {
            val a = points[i]
            val b = points[i + 1]
            val m = segM(a, b)
            val heading = pmod(Math.toDegrees(atan2((b.x - a.x).toDouble(), -(b.y - a.y).toDouble())), 360.0)
            val cost = DoubleArray(n) { r ->
                val off = abs(pmod(heading - r * step + 180, 360.0) - 180)
                m * (off / 45) * (off / 45)
            }
            val prev = best
            if (prev == null) {
                best = cost
                back.add(IntArray(n))
                continue
            }
            val frm = IntArray(n)
            best = DoubleArray(n) { r ->
                var k = r // staying is free; ties keep the rotation, then the lowest r
                var v = prev[r]
                for (q in 0 until n) {
                    if (prev[q] + SWITCH_M < v) {
                        k = q
                        v = prev[q] + SWITCH_M
                    }
                }
                frm[r] = k
                v + cost[r]
            }
            back.add(frm)
        }
        val fin = best!!
        var r = (0 until n).minWith(compareBy<Int>({ fin[it] }, { it }))
        val rots = IntArray(back.size)
        for (i in back.indices.reversed()) {
            rots[i] = r
            r = back[i][r]
        }
        val out = ArrayList<Int>()
        for ((i, q) in rots.withIndex()) {
            if (out.isEmpty() || out.last() != q) {
                out.add(i)
                out.add(q)
            }
        }
        return out
    }

    /** points, plan -> points with a point at each step of each turn's ramp, and the plan with those steps. */
    fun withRamps(points: List<P>, rr: List<Int>, n: Int = ROT_N): Pair<List<P>, List<Int>> {
        if (points.size < 2 || rr.size < 4) return Pair(points.toList(), rr.toList())
        val s = DoubleArray(points.size)
        for (i in 1 until points.size) s[i] = s[i - 1] + segM(points[i - 1], points[i])
        data class Turn(val sk: Double, val a: Int, val d: Int)
        val turns = ArrayList<Turn>()
        var k = 2
        while (k < rr.size - 1) {
            val a = rr[k - 1]
            val b = rr[k + 1]
            turns.add(Turn(s[rr[k]], a, Math.floorMod(b - a + n / 2, n) - n / 2))
            k += 2
        }
        val swM = ArrayList<Double>()
        val swR = ArrayList<Int>()
        for ((t, turn) in turns.withIndex()) {
            val ad = abs(turn.d)
            var h = min(ad * RAMP_STEP_M, RAMP_MAX_M) / 2
            if (t > 0) h = min(h, (turn.sk - turns[t - 1].sk) / 2)
            if (t + 1 < turns.size) h = min(h, (turns[t + 1].sk - turn.sk) / 2)
            for (j in 1..ad) {
                val m = turn.sk + (j - 0.5) * 2 * h / ad - h
                swM.add(min(max(m, 0.0), s.last()))
                swR.add(Math.floorMod(turn.a + if (turn.d > 0) j else -j, n))
            }
        }
        // the point of each switch: an existing one within half a metre, else a new one on its segment
        val extra = HashMap<Int, MutableList<Pair<Double, Int>>>()
        val atKind = CharArray(swM.size)
        val atIdx = IntArray(swM.size)
        for (w in swM.indices) {
            val m = swM[w]
            var hi = s.size // bisect_right
            var lo = 0
            while (lo < hi) {
                val mid = (lo + hi) / 2
                if (m < s[mid]) hi = mid else lo = mid + 1
            }
            val i = max(0, min(points.size - 2, lo - 1))
            when {
                m - s[i] < 0.5 -> { atKind[w] = 'p'; atIdx[w] = i }
                s[i + 1] - m < 0.5 -> { atKind[w] = 'p'; atIdx[w] = i + 1 }
                else -> { extra.getOrPut(i) { ArrayList() }.add(Pair(m, w)); atKind[w] = 'x' }
            }
        }
        val out = ArrayList<P>()
        val index = IntArray(points.size)
        for ((i, p) in points.withIndex()) {
            index[i] = out.size
            out.add(p)
            val ex = extra[i] ?: continue
            for ((m, w) in ex.sortedWith(compareBy({ it.first }, { it.second }))) {
                val a = points[i]
                val b = points[i + 1]
                val f = (m - s[i]) / (s[i + 1] - s[i])
                atKind[w] = 'n'
                atIdx[w] = out.size
                out.add(P(floor(a.x + (b.x - a.x) * f + 0.5).toInt(), floor(a.y + (b.y - a.y) * f + 0.5).toInt()))
            }
        }
        val plan = arrayListOf(0, rr[1])
        for (w in swM.indices) {
            val r = swR[w]
            val i = if (atKind[w] == 'p') index[atIdx[w]] else atIdx[w]
            if (plan[plan.size - 2] == i) {
                plan[plan.size - 1] = r
            } else if (plan.last() != r) {
                plan.add(i)
                plan.add(r)
            }
        }
        return Pair(out, plan)
    }

    /** the rotation of point i from a plan */
    fun rotationAt(rr: List<Int>, i: Int): Int {
        var r = rr[1]
        var k = 0
        while (k < rr.size) {
            if (rr[k] <= i) r = rr[k + 1]
            k += 2
        }
        return r
    }
}
