package app.instinctmap.core

/**
 * Tiles in the "cells" format (f=k), as watch/tools/cellcode.py: cells of 2 x 3 px, runs of blank / black cells and 32
 * frequent neighbour pairs, the most frequent glyphs with 1-byte code points (CellTables, the watch's font:
 * watch/tools/cellfont.py). About 40% of the bytes of the cut format, without loss.
 */
object CellCode {
    private const val CW = 2
    private const val CH = 3
    private const val FULL = (1 shl CW * CH) - 1
    private const val STRINGS = 2 // watch/source/Config.mc CUT_N

    // symbols as numbers: 0..63 a cell pattern, W + n / B + n a run of n cells, P + k a pair
    private const val W = 100
    private const val B = 200
    private const val P = 300

    private fun sym(s: String): Int = s.substring(1).toInt() + when (s[0]) { 'W' -> W; 'B' -> B; 'P' -> P; else -> 0 }

    private val pairs = CellTables.PAIRS.split(' ').map { p -> p.split('+').let { sym(it[0]) to sym(it[1]) } }
    private val code = CharArray(400).also { t ->
        // 1..127 without \n and \r (1 byte in UTF-8), then from U+0100
        val codes = (1..127).filter { it != 10 && it != 13 } + (0x100 until 0x200)
        CellTables.ALPHABET.split(' ').forEachIndexed { i, s -> t[sym(s)] = codes[i].toChar() }
    }
    /** the longest run with a glyph of at most r cells (r >= 2): 2..16, then 20, 24, ... 64 */
    private fun run(r: Int) = if (r <= 16) r else minOf(r - r % 4, 64)

    private fun symbols(row: IntArray): IntArray {
        var n = row.size
        while (n > 0 && row[n - 1] == 0) n--
        val out = IntArray(maxOf(n, 1))
        var k = 0
        var x = 0
        while (x < n) {
            val v = row[x]
            var r = 1
            while (x + r < n && row[x + r] == v) r++
            if (r >= 2 && (v == 0 || v == FULL)) {
                r = run(r)
                out[k++] = (if (v == 0) W else B) + r
            } else {
                r = 1
                out[k++] = v
            }
            x += r
        }
        if (k == 0) out[k++] = W + 2 // never an empty row
        // the pairs, in the order they were learned
        for ((i, p) in pairs.withIndex()) {
            var w = 0
            var q = 0
            while (q < k) {
                if (q + 1 < k && out[q] == p.first && out[q + 1] == p.second) {
                    out[w++] = P + i
                    q += 2
                } else {
                    out[w++] = out[q++]
                }
            }
            k = w
        }
        return out.copyOf(k)
    }

    /** black (w x h, true = black) -> 2 strings: string c holds the rows of cells c, c + 2, ... joined with "\n" */
    fun encode(black: BooleanArray, w: Int, h: Int): List<String> {
        val rows = (h + CH - 1) / CH
        val out = List(STRINGS) { StringBuilder() }
        val row = IntArray((w + CW - 1) / CW)
        for (j in 0 until rows) {
            for (i in row.indices) {
                var v = 0
                for (y in 0 until CH) for (x in 0 until CW) {
                    val px = i * CW + x
                    val py = j * CH + y
                    v = v shl 1 or (if (px < w && py < h && black[py * w + px]) 1 else 0)
                }
                row[i] = v
            }
            val s = out[j % STRINGS]
            if (j >= STRINGS) s.append('\n')
            for (g in symbols(row)) s.append(code[g])
        }
        return out.map { it.toString() }
    }
}
