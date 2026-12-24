package app.instinctmap.core

import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketTimeoutException
import java.net.URLDecoder
import java.util.concurrent.Executors

class Request(val method: String, val path: String, val query: Map<String, String>, val body: ByteArray)

class Response(val code: Int, val body: ByteArray, val type: String = "application/json; charset=utf-8") {
    companion object {
        fun json(code: Int, v: Any?) = Response(code, Json.encode(v).toByteArray())
    }
}

/**
 * The companion: the watch's HTTP API and the app's own, on 127.0.0.1 only. The watch reaches it through
 * Garmin Connect on the same phone (Connect IQ makeWebRequest to http://127.0.0.1:8770); the app's own page
 * (app/src/main/assets/index.html), from [page], and the map library it uses (assets/leaflet/), from [asset].
 */
class Companion(dataDir: File, decoder: Decoder, private val page: () -> ByteArray,
                private val asset: (String) -> ByteArray? = { null }, onStatus: (String) -> Unit = {}) {
    val routes = Routes(File(dataDir, "data"))
    val tiles = Tiles(File(dataDir, "tiles"), decoder)
    val router = Router(File(dataDir, "paths"))
    val warm = Warm(routes, tiles, File(dataDir, "area.txt"), onStatus)

    fun handle(q: Request): Response = try {
        if (q.method == "POST") post(q) else get(q)
    } catch (e: SourceUnavailable) {
        Response.json(504, mapOf("error" to e.message)) // no signal: the watch retries
    } catch (e: Exception) {
        Response.json(400, mapOf("error" to (e.message ?: e.toString())))
    }

    private fun get(q: Request): Response {
        val p = q.query
        when (q.path) {
            "/health" -> return Response.json(200, mapOf("ok" to true, "source" to Tiles.SOURCE, "method" to Tiles.METHOD))
            "/api/watch/i2/route" -> return Response.json(200, routes.watchRoute(p["have"] ?: "", p["rn"], p["ramp"] != "0"))
            "/api/watch/i2/tile" -> {
                val z = p.getValue("z").toInt()
                val x = p.getValue("x").toInt()
                val y = p.getValue("y").toInt()
                val r = p["r"]?.toInt() ?: 0
                val n = p["rn"]?.toInt() ?: 1
                if (z !in 3..Tiles.ZMAX) return Response.json(404, mapOf("error" to "zoom"))
                if (n !in 1..64 || r !in 0 until n || maxOf(Math.abs(x), Math.abs(y)) > 4 shl z) {
                    return Response.json(400, mapOf("error" to "bad tile"))
                }
                val body = when (p["f"]) {
                    "k" -> tiles.cellsJson(z, x, y, r, n)
                    "c" -> tiles.cutJson(z, x, y, r, n)
                    else -> tiles.fullJson(z, x, y, r, n)
                }
                return Response(200, body.toByteArray())
            }
        }
        routes.lastWeb = System.currentTimeMillis()
        if (q.path == "/") return Response(200, page(), "text/html; charset=utf-8")
        Regex("""/(leaflet/(?:leaflet\.(?:js|css)|images/[\w-]+\.png))""").matchEntire(q.path)?.let { m ->
            val name = m.groupValues[1]
            val type = when (name.substringAfterLast('.')) { "js" -> "text/javascript"; "css" -> "text/css"; else -> "image/png" }
            val data = asset(name) ?: return Response.json(404, mapOf("error" to "not found"))
            return Response(200, data, type)
        }
        Regex("""/tile/(\d+)/(\d+)/(\d+)\.png""").matchEntire(q.path)?.let { m ->
            val (z, x, y) = m.destructured
            return Response(200, tiles.png(z.toInt(), x.toInt(), y.toInt()), "image/png")
        }
        Regex("""/src/(\d+)/(\d+)/(\d+)""").matchEntire(q.path)?.let { m -> // the colour source, the page's default view
            val (z, x, y) = m.destructured
            val data = tiles.sourceBytes(z.toInt(), x.toInt(), y.toInt())
            if (data.isEmpty()) return Response.json(404, mapOf("error" to "no tile"))
            return Response(200, data, if (data[0] == 0xFF.toByte()) "image/jpeg" else "image/png")
        }
        if (q.path == "/api/routes") {
            return Response.json(200, mapOf(
                "routes" to routes.list(), "source" to Tiles.SOURCE, "method" to Tiles.METHOD,
                "tile" to Tiles.TILE, "zmax" to Tiles.ZMAX, "status" to warm.status, "area" to warm.hasArea,
            ))
        }
        if (q.path == "/api/preload") {
            fun n(k: String) = p.getValue(k).toInt()
            val z = n("z")
            require(z in 11..Tiles.ZMAX) { "zoom" }
            return Response.json(200, warm.outline(z, n("x0"), n("y0"), n("x1"), n("y1")))
        }
        if (q.path == "/api/area") { // how many tiles a download would be
            val lat = p.getValue("lat").toDouble()
            val lon = p.getValue("lon").toDouble()
            require(lat in -85.0..85.0 && lon in -180.0..180.0) { "bad area" }
            return Response.json(200, mapOf("tiles" to Warm.areaCount(lat, lon)))
        }
        if (q.path == "/api/leg") { // from and to: "lat,lon"
            val a = p.getValue("from").split(',').map { it.toDouble() }
            val b = p.getValue("to").split(',').map { it.toDouble() }
            val way = router.leg(a[0], a[1], b[0], b[1])
            return Response.json(200, mapOf("latlons" to way?.map { listOf(it[0], it[1]) }))
        }
        if (q.path == "/api/pathdata") return Response.json(200, mapOf("status" to router.status))
        if (q.path == "/api/track") {
            return Response.json(200, mapOf("latlons" to routes.track(Routes.safeName(p["name"])).map { listOf(it[0], it[1]) }))
        }
        if (q.path == "/api/route") {
            val r = routes.route(Routes.safeName(p["name"]))
            return Response.json(200, mapOf(
                "name" to r.name, "latlons" to r.latlons.map { listOf(it[0], it[1]) },
                "watch" to r.points.map { listOf(it.x, it.y) },
            ))
        }
        return Response.json(404, mapOf("error" to "not found"))
    }

    private fun post(q: Request): Response {
        routes.lastWeb = System.currentTimeMillis()
        val p = q.query
        when (q.path) {
            "/api/routes" -> routes.add(Routes.safeName(p["name"]), q.body)
            "/api/active" -> routes.active = p["name"]?.ifEmpty { null }?.let { Routes.safeName(it) }
            "/api/delete" -> routes.delete(Routes.safeName(p["name"]))
            "/api/area" -> warm.setArea(p["lat"]?.let { it.toDouble() to p.getValue("lon").toDouble() }) // none: stop
            else -> return Response.json(404, mapOf("error" to "not found"))
        }
        warm.poke()
        return Response.json(200, mapOf("ok" to true))
    }
}

/** A minimal HTTP/1.1 server (keep-alive, Content-Length bodies): enough for Garmin Connect and a WebView. */
class HttpServer(private val port: Int, private val handler: (Request) -> Response, private val log: (String) -> Unit = {}) {
    private var socket: ServerSocket? = null
    private val pool = Executors.newCachedThreadPool { r -> Thread(r, "http").apply { isDaemon = true } }

    /** throws when the port is taken */
    fun start() {
        val s = ServerSocket(port, 50, InetAddress.getByName("127.0.0.1"))
        s.reuseAddress = true
        socket = s
        Thread({
            while (!s.isClosed) {
                val c = try { s.accept() } catch (_: IOException) { break }
                pool.execute { serve(c) }
            }
        }, "http-accept").apply { isDaemon = true; start() }
    }

    fun stop() {
        socket?.close()
        socket = null
    }

    private fun line(inp: InputStream): String? {
        val b = ByteArrayOutputStream()
        while (true) {
            val c = inp.read()
            if (c < 0) return if (b.size() == 0) null else b.toString("ISO-8859-1")
            if (c == '\n'.code) return b.toString("ISO-8859-1").trimEnd('\r')
            if (b.size() > 16384) throw IOException("line too long")
            b.write(c)
        }
    }

    private fun decode(s: String) = URLDecoder.decode(s, "UTF-8")

    private fun serve(c: Socket) {
        c.use {
            c.soTimeout = 30_000
            val inp = BufferedInputStream(c.getInputStream())
            val out = c.getOutputStream()
            try {
                while (true) {
                    val start = line(inp) ?: return
                    if (start.isEmpty()) continue
                    val (method, target, version) = start.split(' ').let { if (it.size == 3) it else return }
                    val headers = HashMap<String, String>()
                    while (true) {
                        val h = line(inp) ?: return
                        if (h.isEmpty()) break
                        val i = h.indexOf(':')
                        if (i > 0) headers[h.substring(0, i).trim().lowercase()] = h.substring(i + 1).trim()
                    }
                    val len = headers["content-length"]?.toIntOrNull() ?: 0
                    if (len > 20_000_000) return
                    val body = ByteArray(len).also { java.io.DataInputStream(inp).readFully(it) } // readNBytes: API 33+
                    val path = decode(target.substringBefore('?'))
                    val query = target.substringAfter('?', "").split('&').filter { it.isNotEmpty() }.associate {
                        decode(it.substringBefore('=')) to decode(it.substringAfter('=', ""))
                    }
                    val t0 = System.nanoTime()
                    val r = handler(Request(method, path, query, body))
                    val close = version == "HTTP/1.0" || headers["connection"].equals("close", true)
                    val head = "HTTP/1.1 ${r.code} ${if (r.code == 200) "OK" else "Status"}\r\n" +
                        "Content-Type: ${r.type}\r\nContent-Length: ${r.body.size}\r\nCache-Control: no-store\r\n" +
                        (if (close) "Connection: close\r\n" else "") + "\r\n"
                    out.write(head.toByteArray(Charsets.ISO_8859_1))
                    out.write(r.body)
                    out.flush()
                    log("$method $target ${r.code} ${r.body.size} B ${(System.nanoTime() - t0) / 1_000_000} ms")
                    if (close) return
                }
            } catch (_: SocketTimeoutException) {
            } catch (_: IOException) {
            }
        }
    }
}
