package app.instinctmap.core

import java.io.ByteArrayOutputStream
import java.util.zip.CRC32
import java.util.zip.DeflaterOutputStream

/** Compact JSON as Python's json.dumps(ensure_ascii=False, separators=(",", ":")): maps, lists, strings,
 *  numbers, booleans, null. */
object Json {
    fun encode(v: Any?): String = StringBuilder().also { write(it, v) }.toString()

    private fun write(sb: StringBuilder, v: Any?) {
        when (v) {
            null -> sb.append("null")
            is String -> str(sb, v)
            is Boolean -> sb.append(v)
            is Int, is Long -> sb.append(v)
            is Double -> if (v == Math.rint(v) && Math.abs(v) < 1e15) sb.append(v.toLong()).append(".0") else sb.append(v)
            is Number -> sb.append(v)
            is Map<*, *> -> {
                sb.append('{')
                var first = true
                for ((k, x) in v) {
                    if (!first) sb.append(',')
                    first = false
                    str(sb, k.toString())
                    sb.append(':')
                    write(sb, x)
                }
                sb.append('}')
            }
            is Iterable<*> -> {
                sb.append('[')
                var first = true
                for (x in v) {
                    if (!first) sb.append(',')
                    first = false
                    write(sb, x)
                }
                sb.append(']')
            }
            is IntArray -> write(sb, v.asList())
            else -> str(sb, v.toString())
        }
    }

    private fun str(sb: StringBuilder, s: String) {
        sb.append('"')
        for (c in s) {
            when (c) {
                '"' -> sb.append("\\\"")
                '\\' -> sb.append("\\\\")
                '\n' -> sb.append("\\n")
                '\r' -> sb.append("\\r")
                '\t' -> sb.append("\\t")
                '\b' -> sb.append("\\b")
                '\u000c' -> sb.append("\\f")
                else -> if (c < ' ') sb.append("\\u%04x".format(c.code)) else sb.append(c)
            }
        }
        sb.append('"')
    }
}

/** A 1-bit greyscale PNG (white = 1): the web manager's view of a tile. */
object Png {
    fun oneBit(black: BooleanArray, w: Int, h: Int): ByteArray {
        val stride = (w + 7) / 8
        val raw = ByteArray((stride + 1) * h)
        for (y in 0 until h) {
            val o = y * (stride + 1) // filter byte 0 at o
            for (x in 0 until w) {
                if (!black[y * w + x]) raw[o + 1 + x / 8] = (raw[o + 1 + x / 8].toInt() or (0x80 shr (x % 8))).toByte()
            }
        }
        val out = ByteArrayOutputStream()
        out.write(byteArrayOf(137.toByte(), 80, 78, 71, 13, 10, 26, 10))
        val ihdr = ByteArrayOutputStream().apply {
            int32(w); int32(h); write(1); write(0); write(0); write(0); write(0)
        }.toByteArray()
        chunk(out, "IHDR", ihdr)
        val z = ByteArrayOutputStream()
        DeflaterOutputStream(z).use { it.write(raw) }
        chunk(out, "IDAT", z.toByteArray())
        chunk(out, "IEND", ByteArray(0))
        return out.toByteArray()
    }

    private fun ByteArrayOutputStream.int32(v: Int) {
        write(v ushr 24); write(v ushr 16 and 255); write(v ushr 8 and 255); write(v and 255)
    }

    private fun chunk(out: ByteArrayOutputStream, type: String, data: ByteArray) {
        out.int32(data.size)
        val t = type.toByteArray(Charsets.US_ASCII)
        out.write(t)
        out.write(data)
        val crc = CRC32()
        crc.update(t)
        crc.update(data)
        out.int32(crc.value.toInt())
    }
}
