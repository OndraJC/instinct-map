package app.instinctmap.companion

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** after a phone restart the watch has its server again without opening the app */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED && ServerService.wanted(ctx)) runCatching { ServerService.start(ctx) } // Android may refuse a late start: then on next opening
    }
}
