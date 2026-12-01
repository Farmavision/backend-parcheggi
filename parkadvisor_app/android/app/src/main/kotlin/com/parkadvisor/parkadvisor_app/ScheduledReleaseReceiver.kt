package com.parkadvisor.parkadvisor_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class ScheduledReleaseReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent == null) return
        ScheduledReleaseEngine.handleReceiverIntent(context.applicationContext, intent)
    }
}
