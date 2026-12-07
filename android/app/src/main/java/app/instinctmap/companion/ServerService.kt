package app.instinctmap.companion

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import app.instinctmap.core.HttpServer

/**
 * Keeps the server on 127.0.0.1:8770 running while the app is in the background (a foreground service with a
 * quiet notification). Stop: the notification's Stop; the watch then gets no map or route until the app is
 * opened again (or the phone restarts: BootReceiver).
 */
class ServerService : Service() {
    companion object {
        private const val CHANNEL = "server"
        private const val ACTION_STOP = "stop"
        @Volatile var running = false
            private set

        fun start(ctx: Context) {
            ctx.startForegroundService(Intent(ctx, ServerService::class.java))
        }
    }

    private var server: HttpServer? = null
    private var error: String? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CHANNEL, "Watch map server", NotificationManager.IMPORTANCE_LOW))
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(1, notification(""), ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(1, notification(""))
        }
        val core = Core.get(this)
        Core.onStatus = { nm.notify(1, notification(it)) }
        try {
            server = HttpServer(Core.PORT, core::handle) { Log.d("InstinctMap", it) }.also { it.start() }
            running = true
        } catch (e: Exception) {
            error = "port ${Core.PORT} is taken: ${e.message}"
            nm.notify(1, notification(""))
        }
        core.warm.start()
        core.warm.poke()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        Core.onStatus = {}
        server?.stop()
        Core.get(this).warm.stop()
        super.onDestroy()
    }

    private fun notification(status: String): Notification {
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val stop = PendingIntent.getService(
            this, 1, Intent(this, ServerService::class.java).setAction(ACTION_STOP), PendingIntent.FLAG_IMMUTABLE,
        )
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.ic_dialog_map)
            .setContentTitle(error ?: "Map server for the watch is on")
            .setContentText(status.ifEmpty { "127.0.0.1:${Core.PORT}" })
            .setStyle(Notification.BigTextStyle().bigText(status.ifEmpty { "127.0.0.1:${Core.PORT}" }))
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .addAction(Notification.Action.Builder(null, "Stop", stop).build())
            .build()
    }
}
