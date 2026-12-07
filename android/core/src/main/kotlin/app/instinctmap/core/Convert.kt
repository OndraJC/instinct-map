package app.instinctmap.core

import kotlin.math.floor

/**
 * Colour map -> 1 bit, as tile-origin/convert.py ("lines", the OpenTopoMap method) and the bicubic turn of
 * server.py bw_tile_rot. Images are packed RGB ints (0xRRGGBB), row by row. The steps follow Pillow's
 * integer and float arithmetic, so the result is the VPS's pixel for pixel (checked by tools/parity.sh).
 */
object Convert {
    class Rgb(val w: Int, val h: Int, val px: IntArray = IntArray(w * h) { 0xFFFFFF })

    /** Adaptive threshold: black where darker than the 11x11 neighbourhood, or dark anyway. */
    fun lines(img: Rgb): BooleanArray {
        val n = img.w * img.h
        val l = FloatArray(n)
        val l8 = IntArray(n)
        for (i in 0 until n) {
            val p = img.px[i]
            val r = (p shr 16 and 255).toFloat() / 255f
            val g = (p shr 8 and 255).toFloat() / 255f
            val b = (p and 255).toFloat() / 255f
            val v = r * 0.299f + g * 0.587f + b * 0.114f
            l[i] = v
            l8[i] = (v * 255f).toInt() // numpy astype(uint8): truncation
        }
        val mean = boxBlur(l8, img.w, img.h, 5)
        return BooleanArray(n) { i -> l[i] < mean[i].toFloat() / 255f - 0.07f || l[i] < 0.32f }
    }

    /** Pillow's ImageFilter.BoxBlur(radius), one pass: horizontal then vertical, 8-bit rounding each time,
     *  edges repeated, and its fixed-point weights (ww per pixel in the box, fw for the two just outside). */
    private fun boxBlur(src: IntArray, w: Int, h: Int, radius: Int): IntArray {
        val ww = (1L shl 24) / (radius * 2 + 1)
        val fw = ((1L shl 24) - (radius * 2 + 1) * ww) / 2
        fun line(get: (Int) -> Int, len: Int, put: (Int, Int) -> Unit) {
            for (x in 0 until len) {
                var acc = 0L
                for (k in x - radius..x + radius) acc += get(k.coerceIn(0, len - 1))
                val far = get((x - radius - 1).coerceIn(0, len - 1)) + get((x + radius + 1).coerceIn(0, len - 1))
                put(x, ((acc * ww + far * fw + (1L shl 23)) shr 24).toInt())
            }
        }
        val tmp = IntArray(w * h)
        for (y in 0 until h) line({ src[y * w + it] }, w) { x, v -> tmp[y * w + x] = v }
        val out = IntArray(w * h)
        for (x in 0 until w) line({ tmp[it * w + x] }, h) { y, v -> out[y * w + x] = v }
        return out
    }

    /** img.crop: (x0, y0) top left, size w x h, inside img */
    fun crop(img: Rgb, x0: Int, y0: Int, w: Int, h: Int): Rgb {
        val out = Rgb(w, h)
        for (y in 0 until h) System.arraycopy(img.px, (y0 + y) * img.w + x0, out.px, y * w, w)
        return out
    }

    /**
     * Pillow's Image.transform(size, AFFINE, a, BICUBIC, fillcolor=white): output pixel (X, Y) samples the
     * input at (a0 x + a1 y + a2, a3 x + a4 y + a5) for x = X + 0.5, y = Y + 0.5; Pillow's cubic (a = -1),
     * truncated to 8 bits; white where that point is off the input.
     */
    fun affineBicubic(img: Rgb, w: Int, h: Int, a: DoubleArray): Rgb {
        val out = Rgb(w, h)
        val v = DoubleArray(4)
        for (oy in 0 until h) for (ox in 0 until w) {
            val xs = ox + 0.5
            val ys = oy + 0.5
            var xin = a[0] * xs + a[1] * ys + a[2]
            var yin = a[3] * xs + a[4] * ys + a[5]
            if (xin < 0.0 || xin >= img.w || yin < 0.0 || yin >= img.h) continue // stays white
            xin -= 0.5
            yin -= 0.5
            var x = floor(xin).toInt()
            var y = floor(yin).toInt()
            val dx = xin - x
            val dy = yin - y
            x--
            y--
            val x0 = x.coerceIn(0, img.w - 1)
            val x1 = (x + 1).coerceIn(0, img.w - 1)
            val x2 = (x + 2).coerceIn(0, img.w - 1)
            val x3 = (x + 3).coerceIn(0, img.w - 1)
            var rgb = 0
            for (sh in intArrayOf(16, 8, 0)) {
                fun row(yy: Int): Double {
                    val o = yy * img.w
                    return cubic(
                        (img.px[o + x0] shr sh and 255).toDouble(), (img.px[o + x1] shr sh and 255).toDouble(),
                        (img.px[o + x2] shr sh and 255).toDouble(), (img.px[o + x3] shr sh and 255).toDouble(), dx,
                    )
                }
                v[0] = row(y.coerceIn(0, img.h - 1))
                v[1] = if (y + 1 in 0 until img.h) row(y + 1) else v[0]
                v[2] = if (y + 2 in 0 until img.h) row(y + 2) else v[1]
                v[3] = if (y + 3 in 0 until img.h) row(y + 3) else v[2]
                val c = cubic(v[0], v[1], v[2], v[3], dy)
                val b = if (c <= 0.0) 0 else if (c >= 255.0) 255 else c.toInt()
                rgb = rgb or (b shl sh)
            }
            out.px[oy * w + ox] = rgb
        }
        return out
    }

    private fun cubic(v1: Double, v2: Double, v3: Double, v4: Double, d: Double): Double {
        val p1 = v2
        val p2 = -v1 + v3
        val p3 = 2 * (v1 - v2) + v3 - v4
        val p4 = -v1 + v2 - v3 + v4
        return p1 + d * (p2 + d * (p3 + d * p4))
    }
}
