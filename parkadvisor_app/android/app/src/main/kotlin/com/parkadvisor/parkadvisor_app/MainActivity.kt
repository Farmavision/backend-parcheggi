package com.parkadvisor.parkadvisor_app

import android.Manifest
import android.app.KeyguardManager
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.net.wifi.WifiInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var bgChannel: MethodChannel? = null

    private fun applyLockscreenPresentationFlags(keepScreenOn: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            )
        }
        if (keepScreenOn) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val fromDep = intent?.getBooleanExtra("from_departure_fullscreen", false) == true
        applyLockscreenPresentationFlags(keepScreenOn = fromDep)
        startBgServiceIfPermitted()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val fromDep = intent.getBooleanExtra("from_departure_fullscreen", false)
        val snap = FixedWifiMonitorService.instance?.refreshAndGetSnapshot()
            ?: FixedWifiMonitorService.buildFallbackSnapshot(this)
        val depActive = fromDep || (snap["departureCountdownActive"] == true)
        applyLockscreenPresentationFlags(keepScreenOn = depActive)
        bgChannel?.invokeMethod("onNativeStateUpdated", snap)
    }

    override fun onResume() {
        super.onResume()
        FixedWifiMonitorService.isAppInForeground = true
        FixedWifiMonitorService.instance?.onAppForegroundChanged(true)
        startBgServiceIfPermitted()
        pushForegroundWifiHintIfAvailable()
        val snap = FixedWifiMonitorService.instance?.refreshAndGetSnapshot()
            ?: FixedWifiMonitorService.buildFallbackSnapshot(this)
        applyLockscreenPresentationFlags(keepScreenOn = (snap["departureCountdownActive"] == true))
        bgChannel?.invokeMethod("onNativeStateUpdated", snap)
    }

    private fun readForegroundWifiSsid(): String? {
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            val caps = cm?.getNetworkCapabilities(cm.activeNetwork)
            if (caps != null && caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val wifiInfo = caps.transportInfo as? WifiInfo
                val s = wifiInfo?.ssid?.replace("\"", "")?.trim()
                if (!s.isNullOrEmpty() && s != "<unknown ssid>") return s
            }
        } catch (_: Exception) {}
        return try {
            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            @Suppress("DEPRECATION")
            val s = wm?.connectionInfo?.ssid?.replace("\"", "")?.trim()
            if (!s.isNullOrEmpty() && s != "<unknown ssid>") s else null
        } catch (_: Exception) {
            null
        }
    }

    private fun pushForegroundWifiHintIfAvailable() {
        val fgSsid = readForegroundWifiSsid()
        if (!fgSsid.isNullOrEmpty()) {
            val p = getSharedPreferences(FixedWifiMonitorService.PREFS_NAME, Context.MODE_PRIVATE)
            p.edit().putString("ui_wifi_ssid", fgSsid).apply()
            FixedWifiMonitorService.instance?.onFlutterConfigSynced(mapOf("uiDetectedWifiSsid" to fgSsid))
        }
    }

    private fun persistFallbackConfig(args: Map<String, Any?>) {
        val p = getSharedPreferences(FixedWifiMonitorService.PREFS_NAME, Context.MODE_PRIVATE)
        val ed = p.edit()
        (args["userId"] as? String)?.trim()?.let {
            if (it.isNotEmpty()) ed.putString("user_id", it)
        }
        (args["homeWifiSsid"] as? String)?.trim()?.let {
            if (it.isNotEmpty()) ed.putString("home_wifi_ssid", it.replace("\"", ""))
        }
        if (args["clearHomeWifi"] == true) ed.remove("home_wifi_ssid")
        (args["workWifiSsid"] as? String)?.trim()?.let {
            if (it.isNotEmpty()) ed.putString("work_wifi_ssid", it.replace("\"", ""))
        }
        if (args["clearWorkWifi"] == true) ed.remove("work_wifi_ssid")
        if (args.containsKey("uiDetectedWifiSsid")) {
            val s = (args["uiDetectedWifiSsid"] as? String)?.replace("\"", "")?.trim()
            if (!s.isNullOrEmpty() && s != "<unknown ssid>") ed.putString("ui_wifi_ssid", s)
        }
        (args["carBtMac"] as? String)?.trim()?.let {
            if (it.isNotEmpty()) ed.putString("car_bt_mac", it.uppercase())
        }
        if (args.containsKey("carBtMacP1")) {
            val m1 = (args["carBtMacP1"] as? String)?.trim()?.uppercase() ?: ""
            if (m1.isNotEmpty()) ed.putString("car_bt_mac_p1", m1) else ed.remove("car_bt_mac_p1")
        }
        if (args.containsKey("carBtMacP2")) {
            val m2 = (args["carBtMacP2"] as? String)?.trim()?.uppercase() ?: ""
            if (m2.isNotEmpty()) ed.putString("car_bt_mac_p2", m2) else ed.remove("car_bt_mac_p2")
        }
        if (args.containsKey("p1UseCharging")) ed.putBoolean("car_p1_use_charging", args["p1UseCharging"] != false)
        if (args.containsKey("p2UseCharging")) ed.putBoolean("car_p2_use_charging", args["p2UseCharging"] != false)
        (args["tGpsNoStepSec"] as? Number)?.let {
            ed.putInt("tgps_senzapasso_sec", it.toInt().coerceIn(10, 180))
        }
        (args["geofenceRadiusM"] as? Number)?.let {
            ed.putInt("geofence_radius_m", it.toInt().coerceIn(20, 2000))
        }
        (args["nPassi"] as? Number)?.let {
            ed.putInt("n_passi", it.toInt().coerceIn(5, 500))
        }
        (args["t0PassiSec"] as? Number)?.let {
            ed.putInt("t0_passi_sec", it.toInt().coerceIn(5, 300))
        }
        (args["deltaGpsM"] as? Number)?.let {
            ed.putInt("delta_gps_m", it.toInt().coerceIn(50, 500))
        }
        (args["tGraziaMin"] as? Number)?.let {
            ed.putInt("t_grazia_min", it.toInt().coerceIn(1, 60))
        }
        (args["tCountdownSec"] as? Number)?.let {
            ed.putInt("t_countdown_sec", it.toInt().coerceIn(5, 120))
        }
        if (args.containsKey("parkedLat") && args.containsKey("parkedLon")) {
            val lat = (args["parkedLat"] as? Number)?.toDouble()
            val lon = (args["parkedLon"] as? Number)?.toDouble()
            if (lat != null && lon != null) {
                ed.putString("parked_lat", lat.toString())
                ed.putString("parked_lon", lon.toString())
            } else {
                ed.remove("parked_lat")
                ed.remove("parked_lon")
            }
        }
        (args["schedStoreJson"] as? String)?.let { if (it.isNotBlank()) ed.putString("parknow_sched_store_v1", it) }
        (args["schedAdminConfigJson"] as? String)?.let { if (it.isNotBlank()) ed.putString("parknow_sched_admin_cfg_v1", it) }
        if (args["clearPromptInCar"] == true) ed.putBoolean("prompt_in_car", false)
        if (args["clearPromptRelease"] == true || args["dismissReleaseNotif"] == true) ed.putBoolean("prompt_release", false)
        if (args["manualReleaseConfirmed"] == true || args["confirmLeavingSoon"] == true) ScheduledReleaseEngine.consumeActiveWindowForManualRelease(this, p)
        (args["forceUserState"] as? String)?.trim()?.let {
            if (it.isNotEmpty()) ed.putString("user_state", it)
        }
                (args["schedStoreJson"] as? String)?.let {
            if (it.isNotBlank()) ed.putString(ScheduledReleaseEngine.STORE_KEY, it)
        }
        (args["schedAdminConfigJson"] as? String)?.let {
            if (it.isNotBlank()) ed.putString(ScheduledReleaseEngine.CFG_KEY, it)
        }
        ed.apply()
        if (args["rescheduleScheduledRules"] == true) {
            ScheduledReleaseEngine.reconcileAndSchedule(this, p)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "parknow/bg_service")
        bgChannel = channel

        FixedWifiMonitorService.uiStateListener = { snap ->
            runOnUiThread {
                try {
                    bgChannel?.invokeMethod("onNativeStateUpdated", snap)
                } catch (_: Exception) {}
            }
        }

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "openExternalNavigation" -> {
                    val lat = (call.argument<Number>("lat"))?.toDouble()
                    val lon = (call.argument<Number>("lon"))?.toDouble()
                    val app = call.argument<String>("app") ?: "chooser"
                    if (lat == null || lon == null) {
                        result.error("INVALID_ARGS", "Coordinate mancanti", null)
                    } else {
                        try {
                            val launched = when (app) {
                                "gmaps" -> {
                                    val i = Intent(Intent.ACTION_VIEW, Uri.parse("google.navigation:q=$lat,$lon&mode=w")).apply {
                                        setPackage("com.google.android.apps.maps")
                                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    }
                                    try { startActivity(i); true } catch (_: Exception) { false }
                                }
                                "waze" -> {
                                    val i = Intent(Intent.ACTION_VIEW, Uri.parse("https://waze.com/ul?ll=$lat,$lon&navigate=yes")).apply {
                                        setPackage("com.waze")
                                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    }
                                    try { startActivity(i); true } catch (_: Exception) { false }
                                }
                                else -> false
                            }
                            if (!launched) {
                                val geoIntent = Intent(Intent.ACTION_VIEW, Uri.parse("geo:$lat,$lon?q=$lat,$lon(La+mia+auto)")).apply {
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                try {
                                    startActivity(Intent.createChooser(geoIntent, "Apri navigatore"))
                                } catch (_: Exception) {
                                    val webUri = Uri.parse("https://www.google.com/maps/dir/?api=1&destination=$lat,$lon&travelmode=walking")
                                    startActivity(Intent(Intent.ACTION_VIEW, webUri).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) })
                                }
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("NAV_ERROR", e.message, null)
                        }
                    }
                }
                "shareParkingLocation" -> {
                    val text = call.argument<String>("text")
                    val subject = call.argument<String>("subject") ?: "Posizione parcheggio ParkNow!"
                    val target = (call.argument<String>("target") ?: "chooser").lowercase()
                    if (text.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Testo condivisione mancante", null)
                    } else {
                        try {
                            fun buildSendIntent(pkg: String? = null): Intent = Intent(Intent.ACTION_SEND).apply {
                                type = "text/plain"
                                putExtra(Intent.EXTRA_SUBJECT, subject)
                                putExtra(Intent.EXTRA_TEXT, text)
                                if (!pkg.isNullOrBlank()) setPackage(pkg)
                            }
                            val launchedDirect = when (target) {
                                "whatsapp" -> listOf("com.whatsapp", "com.whatsapp.w4b").any { pkg ->
                                    try { startActivity(buildSendIntent(pkg)); true } catch (_: Exception) { false }
                                }
                                "telegram" -> listOf("org.telegram.messenger", "org.telegram.messenger.web", "org.thunderdog.challegram").any { pkg ->
                                    try { startActivity(buildSendIntent(pkg)); true } catch (_: Exception) { false }
                                }
                                else -> false
                            }
                            if (!launchedDirect) {
                                startActivity(Intent.createChooser(buildSendIntent(), "Condividi posizione parcheggio"))
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SHARE_ERROR", e.message, null)
                        }
                    }
                }
                "requestFullScreenIntentPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                        if (!nm.canUseFullScreenIntent()) {
                            try {
                                startActivity(Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, Uri.parse("package:$packageName")))
                            } catch (_: Exception) {}
                            result.success(false)
                        } else {
                            result.success(true)
                        }
                    } else {
                        result.success(true)
                    }
                }
                "startMonitorService" -> {
                    startBgServiceIfPermitted()
                    pushForegroundWifiHintIfAvailable()
                    result.success(true)
                }
                "getNativeStateSnapshot" -> {
                    startBgServiceIfPermitted()
                    pushForegroundWifiHintIfAvailable()
                    val snap = FixedWifiMonitorService.instance?.refreshAndGetSnapshot()
                        ?: FixedWifiMonitorService.buildFallbackSnapshot(this)
                    result.success(snap)
                }
                "syncConfigToNative" -> {
                    @Suppress("UNCHECKED_CAST")
                    val args = (call.arguments as? Map<String, Any?>) ?: emptyMap()
                    persistFallbackConfig(args)
                    startBgServiceIfPermitted()
                    val snap = FixedWifiMonitorService.instance?.onFlutterConfigSynced(args)
                        ?: FixedWifiMonitorService.buildFallbackSnapshot(this)
                    result.success(snap)
                }
                "confirmInCar" -> {
                    sendBroadcast(Intent(FixedWifiMonitorService.ACTION_CONFIRM_IN_CAR).setPackage(packageName))
                    result.success(true)
                }
                "denyInCar" -> {
                    sendBroadcast(Intent(FixedWifiMonitorService.ACTION_DENY_IN_CAR).setPackage(packageName))
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        FixedWifiMonitorService.uiStateListener = null
        bgChannel = null
        super.onDestroy()
    }

    private fun startBgServiceIfPermitted() {
        val hasFine = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val hasCoarse = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (!hasFine && !hasCoarse) return
        try {
            val svcIntent = Intent(this, FixedWifiMonitorService::class.java).apply {
                action = FixedWifiMonitorService.ACTION_START
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                try { startForegroundService(svcIntent) } catch (_: Throwable) {}
            } else {
                startService(svcIntent)
            }
        } catch (_: Exception) {}
    }

    override fun onPause() {
        FixedWifiMonitorService.isAppInForeground = false
        FixedWifiMonitorService.instance?.onAppForegroundChanged(false)
        super.onPause()
    }
}
