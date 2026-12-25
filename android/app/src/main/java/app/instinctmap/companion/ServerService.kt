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

/**
 * Keeps the server on 127.0.0.1:8770 answering the watch while the app is in the background (a foreground service
 * with a quiet notification). Stopped from the notification or the page, it stays off (also after a phone restart)
 * until started again on the page or the app is opened afresh.
 */
class ServerService : Service() {
    companion object {
        private const val CHANNEL = "server"
        private const val ACTION_STOP = "stop"
        @Volatile var running = false
            private set

        private fun prefs(ctx: Context) = ctx.getSharedPreferences("app", Context.MODE_PRIVATE)

        /** false once the user has stopped it */
        fun wanted(ctx: Context) = !prefs(ctx).getBoolean("stopped", false)

        fun stop(ctx: Context) {
            prefs(ctx).edit().putBoolean("stopped", true).apply()
            running = false // the watch is turned away at once, before onDestroy
            ctx.stopService(Intent(ctx, ServerService::class.java))
        }

        fun start(ctx: Context) {
            prefs(ctx).edit().putBoolean("stopped", false).apply()
            ctx.startForegroundService(Intent(ctx, ServerService::class.java))
        }
    }

    private var error: String? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CHANNEL, "Map server", NotificationManager.IMPORTANCE_LOW))
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(1, notification(""), ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(1, notification(""))
        }
        Core.onStatus = { if (running) nm.notify(1, notification(it)) }
        running = true
        error = Core.listen(this)
        if (error != null) running = false
        nm.notify(1, notification(Core.get(this).warm.status))
        Core.get(this).warm.poke()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stop(this)
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        Core.onStatus = {}
        Core.closeIfIdle(this)
        super.onDestroy()
    }

    private fun notification(status: String): Notification {
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val stop = PendingIntent.getService(
            this, 1, Intent(this, ServerService::class.java).setAction(ACTION_STOP), PendingIntent.FLAG_IMMUTABLE,
        )
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.ic_dialog_map)
            .setContentTitle(error ?: "Map server is on")
            .setContentText(status.ifEmpty { "127.0.0.1:${Core.PORT}" })
            .setStyle(Notification.BigTextStyle().bigText(status.ifEmpty { "127.0.0.1:${Core.PORT}" }))
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .addAction(Notification.Action.Builder(null, "Stop", stop).build())
            .build()
    }
}
