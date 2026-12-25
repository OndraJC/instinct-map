package app.instinctmap.companion

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.widget.FrameLayout
import android.webkit.GeolocationPermissions
import android.webkit.JavascriptInterface
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Toast
import app.instinctmap.core.Routes

/**
 * The app's page (assets/index.html, from its own server) in a WebView: routes, upload, planning, the active
 * route, the 1-bit map as the watch sees it. GPX files shared to the app or opened with it are added and
 * made active.
 */
class MainActivity : Activity() {
    private lateinit var web: WebView
    private var chooser: ValueCallback<Array<Uri>>? = null
    private val ui = Handler(Looper.getMainLooper())
    private val home = "http://127.0.0.1:${Core.PORT}/"
    /** the page waiting for the location permission; Android shows one permission dialog at a time */
    private var geo: Pair<String, GeolocationPermissions.Callback>? = null
    private var askingNotifications = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Core.activityOpen = true
        // opened afresh: the map server goes on, also after a Stop; only a screen Android restores (rotation, theme,
        // memory) leaves a stopped one off
        if (savedInstanceState == null || ServerService.wanted(this)) ServerService.start(this)
        Core.listen(this)?.let { Toast.makeText(this, it, Toast.LENGTH_LONG).show() }
        web = WebView(this)
        val frame = FrameLayout(this) // a WebView ignores its own padding
        frame.addView(web)
        frame.setBackgroundColor(getColor(R.color.bg)) // behind the system bars
        web.setBackgroundColor(getColor(R.color.bg))
        setContentView(frame)
        if (Build.VERSION.SDK_INT >= 30) { // edge to edge (always from Android 15): keep the page clear of the bars
            frame.setOnApplyWindowInsetsListener { v, insets ->
                val b = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
                v.setPadding(b.left, b.top, b.right, b.bottom)
                WindowInsets.CONSUMED
            }
        }
        web.settings.javaScriptEnabled = true
        web.settings.domStorageEnabled = true
        web.settings.userAgentString += " InstinctMap/0.1" // the public tile servers ask apps to name themselves
        web.addJavascriptInterface(Page(), "app")
        web.webViewClient = object : WebViewClient() {
            override fun onReceivedError(view: WebView, req: WebResourceRequest, err: WebResourceError) {
                if (req.isForMainFrame) ui.postDelayed({ view.loadUrl(home) }, 700) // the server is still starting
            }

            override fun shouldOverrideUrlLoading(view: WebView, req: WebResourceRequest): Boolean {
                if (req.url.toString().startsWith(home)) return false
                startActivity(Intent(Intent.ACTION_VIEW, req.url)) // attribution links: the browser
                return true
            }
        }
        web.webChromeClient = object : WebChromeClient() {
            override fun onGeolocationPermissionsShowPrompt(origin: String, cb: GeolocationPermissions.Callback) {
                if (!home.startsWith(origin.trimEnd('/'))) return cb.invoke(origin, false, false)
                if (hasLocation()) return cb.invoke(origin, true, false)
                geo = origin to cb
                if (!askingNotifications) askLocation()
            }

            override fun onShowFileChooser(view: WebView, cb: ValueCallback<Array<Uri>>, p: FileChooserParams): Boolean {
                chooser?.onReceiveValue(null)
                chooser = cb
                val i = Intent(Intent.ACTION_GET_CONTENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                    .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, p.mode == FileChooserParams.MODE_OPEN_MULTIPLE)
                startActivityForResult(Intent.createChooser(i, "GPX file"), 1)
                return true
            }
        }
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            askingNotifications = true
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 2)
        }
        askBatteryOnce()
        web.loadUrl(home)
        handle(intent)
    }

    override fun onDestroy() {
        Core.activityOpen = false
        Core.closeIfIdle(this)
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handle(intent)
    }

    @Deprecated("Activity without AndroidX")
    override fun onBackPressed() {
        web.evaluateJavascript("!!(window.onBack && window.onBack())") {
            @Suppress("DEPRECATION")
            if (it != "true") super.onBackPressed()
        }
    }

    @Deprecated("Activity without AndroidX")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != 1) return super.onActivityResult(requestCode, resultCode, data)
        val uris = data?.clipData?.let { c -> Array(c.itemCount) { c.getItemAt(it).uri } }
            ?: data?.data?.let { arrayOf(it) }
        chooser?.onReceiveValue(if (resultCode == RESULT_OK) uris else null)
        chooser = null
    }

    /** what the page may ask of the app */
    private inner class Page {
        /** is the watch answered */
        @JavascriptInterface
        fun serving() = ServerService.running

        @JavascriptInterface
        fun serve(on: Boolean) = ui.post {
            if (on) ServerService.start(this@MainActivity) else ServerService.stop(this@MainActivity)
        }.let {}

        /** planning a route: the map on the whole screen; a swipe from an edge shows the bars for a moment */
        @JavascriptInterface
        fun fullscreen(on: Boolean) = ui.post {
            if (Build.VERSION.SDK_INT >= 30) {
                val c = window.insetsController ?: return@post
                c.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                if (on) c.hide(WindowInsets.Type.systemBars()) else c.show(WindowInsets.Type.systemBars())
            } else {
                @Suppress("DEPRECATION")
                window.decorView.systemUiVisibility = if (!on) 0 else View.SYSTEM_UI_FLAG_FULLSCREEN or
                    View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
            }
        }.let {}
    }

    private fun hasLocation() =
        checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    private fun askLocation() = requestPermissions(
        arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION), 3)

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 2) {
            askingNotifications = false
            if (geo != null) askLocation()
        } else if (requestCode == 3) {
            geo?.let { (origin, cb) -> cb.invoke(origin, hasLocation(), false) }
            geo = null
        }
    }

    /** the server runs on while the phone may doze: once, the battery optimisation list, to take the app out of
     *  it (Google Play allows the direct request, REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, only to a few kinds of
     *  apps) */
    private fun askBatteryOnce() {
        val prefs = getSharedPreferences("app", MODE_PRIVATE)
        val pm = getSystemService(PowerManager::class.java)
        if (pm.isIgnoringBatteryOptimizations(packageName) || prefs.getBoolean("askedBattery", false)) return
        prefs.edit().putBoolean("askedBattery", true).apply()
        runCatching {
            startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            Toast.makeText(this, "So the watch gets its map with the screen off: set ${getString(R.string.app_name)} " +
                "to \"Not optimized\" (\"All apps\" in the list)", Toast.LENGTH_LONG).show()
        }
    }

    /** a GPX opened with / shared to the app: added and made active */
    private fun handle(intent: Intent?) {
        val uris = when (intent?.action) {
            Intent.ACTION_VIEW -> listOfNotNull(intent.data)
            Intent.ACTION_SEND -> listOfNotNull(stream(intent))
            Intent.ACTION_SEND_MULTIPLE -> streams(intent)
            else -> emptyList()
        }
        if (uris.isEmpty()) return
        setIntent(Intent(Intent.ACTION_MAIN))
        Thread {
            val core = Core.get(this)
            var last: String? = null
            val msgs = uris.map { uri ->
                try {
                    val name = gpxName(displayName(uri) ?: uri.lastPathSegment ?: "route.gpx")
                    val data = contentResolver.openInputStream(uri)!!.use { it.readBytes() }
                    core.routes.add(name, data)
                    last = name
                    "Added $name"
                } catch (e: Exception) {
                    "Not a GPX route: ${e.message}"
                }
            }
            last?.let { core.routes.active = it; core.warm.poke() }
            ui.post {
                Toast.makeText(this, msgs.joinToString("\n") + (if (last != null) "\nActive: $last" else "") +
                    (if (ServerService.running) "" else "\nThe map server is off"), Toast.LENGTH_LONG).show()
                web.loadUrl(home)
            }
        }.start()
    }

    @Suppress("DEPRECATION")
    private fun stream(i: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) i.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java) else i.getParcelableExtra(Intent.EXTRA_STREAM)

    @Suppress("DEPRECATION")
    private fun streams(i: Intent): List<Uri> =
        (if (Build.VERSION.SDK_INT >= 33) i.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else i.getParcelableArrayListExtra(Intent.EXTRA_STREAM)) ?: emptyList()

    private fun displayName(uri: Uri): String? = runCatching {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        }
    }.getOrNull()

    /** a file name the store accepts (as the page does: odd characters to _, .gpx at the end) */
    private fun gpxName(raw: String): String {
        var n = raw.substringAfterLast('/').replace(Regex("""[^\p{L}\p{M}\p{N}_ .()+-]"""), "_")
        if (!n.lowercase().endsWith(".gpx")) n += ".gpx" else n = n.dropLast(4) + ".gpx"
        if (n.length > 84) n = n.take(80) + ".gpx"
        return Routes.safeName(n)
    }
}
