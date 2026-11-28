package com.parkadvisor.parkadvisor_app

// [GEOFENCE_SOLID_V4]
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.content.ContextCompat

class GeofenceBroadcastReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val svc = FixedWifiMonitorService.instance
        if (svc != null) {
            svc.onExternalGeofenceIntent(intent)
        } else {
            val startSvc = Intent(context, FixedWifiMonitorService::class.java).apply {
                action = FixedWifiMonitorService.ACTION_GEOFENCE_TRANSITION
                intent.extras?.let { putExtras(it) }
            }
            try {
                ContextCompat.startForegroundService(context, startSvc)
            } catch (_: Exception) {}
        }
    }
}
