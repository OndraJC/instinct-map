package app.instinctmap.core

/**
 * 1-bit rows as map-font strings (tile-origin/fontcode.py; the glyphs: watch/tools/mapfont.py).
 *   U+0100 + b  8 px literal, leftmost pixel = bit 7;  U+0200 + n  n white;  U+0300 + n  n black
 */
object FontCode {
    private const val LITERAL = 0x100
    private const val WHITE = 0x200
    private const val BLACK = 0x300
    private const val RUN_MAX = 128 // must match mapfont.py
    private const val MIN_RUN = 8
    const val CUT_N = 5 // watch/source/Config.mc CUT_N

    /** black[off until off + w], true = black. Trailing white is dropped; never "". */
    fun encodeRow(black: BooleanArray, off: Int, w: Int): String {
        var n = w
        while (n > 0 && !black[off + n - 1]) n--
        val out = StringBuilder()
        var x = 0
        while (x < n) {
            val c = black[off + x]
            var r = 1
            while (x + r < n && black[off + x + r] == c && r < RUN_MAX) r++
            if (r >= MIN_RUN) {
                out.append(((if (c) BLACK else WHITE) + r).toChar())
                x += r
                continue
            }
            var b = 0
            for (i in 0 until 8) if (x + i < n && black[off + x + i]) b = b or (0x80 shr i)
            out.append((LITERAL + b).toChar())
            x += 8
        }
        if (out.isEmpty()) out.append((WHITE + 1).toChar())
        return out.toString()
    }

    /** rows -> CUT_N strings: string c holds rows c, c + n, ... joined with "\n" (fontcode.cut_rows) */
    fun cut(rows: List<String>, n: Int = CUT_N): List<String> =
        (0 until n).map { c -> rows.indices.filter { it % n == c }.joinToString("\n") { rows[it] } }
}
