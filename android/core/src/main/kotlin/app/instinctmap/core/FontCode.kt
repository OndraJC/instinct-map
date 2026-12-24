package app.instinctmap.core

/**
 * 1-bit rows as map-font strings (the glyphs: watch/tools/mapfont.py).
 *   U+0100 + b  8 px literal, leftmost pixel = bit 7;  U+0200 + i / U+0300 + i  a white / black run of the i-th
 *   run length (runIndex: 8..16, then 24, 32, ... 128); U+0200 (8 white px) is also a blank row
 */
object FontCode {
    private const val LITERAL = 0x100
    private const val WHITE = 0x200
    private const val BLACK = 0x300
    private const val RUN_MAX = 128 // must match mapfont.py
    private const val MIN_RUN = 8
    private const val RUN_STEP = 8
    /** of the encoding (its version), in the tile cache's names: tiles for another font are not reused */
    const val VERSION = 2

    /** the longest run with a glyph of at most r px (r >= MIN_RUN): 8..16, then 24, 32, ... 128 (fontcode.run_glyph) */
    fun runGlyph(r: Int): Int {
        val m = minOf(r, RUN_MAX)
        return if (m <= 2 * RUN_STEP) m else m - m % RUN_STEP
    }

    /** the number of run length g (a runGlyph): 8..16 -> 0..8, 24 -> 9, ... 128 -> 22 (fontcode.RUN_INDEX) */
    fun runIndex(g: Int): Int = if (g <= 2 * RUN_STEP) g - MIN_RUN else g / RUN_STEP + 6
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
                r = runGlyph(r)
                out.append(((if (c) BLACK else WHITE) + runIndex(r)).toChar())
                x += r
                continue
            }
            var b = 0
            for (i in 0 until 8) if (x + i < n && black[off + x + i]) b = b or (0x80 shr i)
            out.append((LITERAL + b).toChar())
            x += 8
        }
        if (out.isEmpty()) out.append(WHITE.toChar())
        return out.toString()
    }

    /** encodeRow's string back into black[off until off + w] (which is all white) */
    fun decodeRow(s: String, black: BooleanArray, off: Int, w: Int) {
        var x = 0
        for (ch in s) {
            val c = ch.code
            if (c < WHITE) {
                for (i in 0 until 8) if (c shr (7 - i) and 1 != 0 && x + i < w) black[off + x + i] = true
                x += 8
            } else {
                val k = c and 0xFF
                val n = if (k <= RUN_STEP) k + MIN_RUN else (k - 6) * RUN_STEP // runIndex's inverse
                if (c >= BLACK) for (i in x until minOf(x + n, w)) black[off + i] = true
                x += n
            }
        }
    }

    /** rows -> CUT_N strings: string c holds rows c, c + n, ... joined with "\n" (fontcode.cut_rows) */
    fun cut(rows: List<String>, n: Int = CUT_N): List<String> =
        (0 until n).map { c -> rows.indices.filter { it % n == c }.joinToString("\n") { rows[it] } }
}
