package com.parkadvisor.parkadvisor_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.PowerManager

class ScheduledReleaseReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent == null) return
        val appCtx = context.applicationContext
        var wl: PowerManager.WakeLock? = null
        try {
            val pm = appCtx.getSystemService(Context.POWER_SERVICE) as? PowerManager
            wl = pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "parknow:sched_alarm_rx_wl")?.apply {
                setReferenceCounted(false)
                acquire(15_000L)
            }
        } catch (_: Exception) {}
        try {
            ScheduledReleaseEngine.handleReceiverIntent(appCtx, intent)
        } finally {
            val heldWl = wl
            if (heldWl != null) {
                Thread {
                    try { Thread.sleep(5_000L) } catch (_: Exception) {}
                    try { if (heldWl.isHeld) heldWl.release() } catch (_: Exception) {}
                }.start()
            }
        }
    }
}
