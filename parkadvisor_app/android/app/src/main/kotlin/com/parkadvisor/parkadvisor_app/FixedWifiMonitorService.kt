package com.parkadvisor.parkadvisor_app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.speech.tts.TextToSpeech
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothA2dp
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothHeadset
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.Location
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiInfo
import android.net.wifi.WifiManager
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.google.android.gms.location.FusedLocationProviderClient
import com.google.android.gms.location.Geofence
import com.google.android.gms.location.GeofencingClient
import com.google.android.gms.location.GeofencingEvent
import com.google.android.gms.location.GeofencingRequest
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import android.os.SystemClock
import kotlin.math.abs
import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

class FixedWifiMonitorService : Service(), SensorEventListener {

    companion object {
        @Volatile var isAppInForeground: Boolean = false
        const val PREFS_NAME = "parknow_native_store"
        const val CHANNEL_FG = "parknow_fg_service_v1"
        const val CHANNEL_ALERT = "parknow_urgent_alarm_v6"
        const val CHANNEL_DEPARTURE_FS = "parknow_departure_fullscreen_v4"
        // [LIVE_NOTIFICATIONS_V1]
        const val CHANNEL_SILENT = "parknow_silent_info_v1"
        const val FG_NOTIF_ID = 4101
        const val PROMPT_NOTIF_ID = 4102
        const val IN_CAR_PROMPT_NOTIF_ID = 4103
        const val RELEASED_NOTIF_ID = 4104
        const val WIFI_PROMPT_NOTIF_ID = 9042

        const val ACTION_START = "com.parkadvisor.ACTION_START"
        const val ACTION_CONFIRM_RELEASE = "com.parkadvisor.ACTION_CONFIRM_RELEASE"
        const val ACTION_CONFIRM_RELEASE_P2 = "com.parkadvisor.ACTION_CONFIRM_RELEASE_P2"
        const val ACTION_DENY_RELEASE = "com.parkadvisor.ACTION_DENY_RELEASE"
        const val ACTION_CONFIRM_IN_CAR = "com.parkadvisor.ACTION_CONFIRM_IN_CAR"
        const val ACTION_DENY_IN_CAR = "com.parkadvisor.ACTION_DENY_IN_CAR"
        const val ACTION_DETACH_COTRAVEL = "com.parkadvisor.ACTION_DETACH_COTRAVEL"
        const val ACTION_GEOFENCE_TRANSITION = "com.parkadvisor.ACTION_GEOFENCE_TRANSITION"
        // [GEOFENCE_SOLID_V4]
        const val ACTION_DISMISS_RELEASE_NOTIF = "com.parkadvisor.ACTION_DISMISS_RELEASE_NOTIF"
        const val ACTION_SAVE_WIFI_HOME = "com.parkadvisor.ACTION_SAVE_WIFI_HOME"
        const val ACTION_SAVE_WIFI_WORK = "com.parkadvisor.ACTION_SAVE_WIFI_WORK"
        const val ACTION_IGNORE_WIFI = "com.parkadvisor.ACTION_IGNORE_WIFI"
        const val BT_PROMPT_NOTIF_ID = 9043
        const val ACTION_SAVE_BT_P1 = "com.parkadvisor.ACTION_SAVE_BT_P1"
        const val ACTION_SAVE_BT_P2 = "com.parkadvisor.ACTION_SAVE_BT_P2"
        const val ACTION_IGNORE_BT = "com.parkadvisor.ACTION_IGNORE_BT"
        const val ACTION_SOS_ETA_5 = "com.parkadvisor.ACTION_SOS_ETA_5"
        const val ACTION_SOS_ETA_15 = "com.parkadvisor.ACTION_SOS_ETA_15"
        const val ACTION_SOS_DECLINE = "com.parkadvisor.ACTION_SOS_DECLINE"
        private const val SOS_NOTIF_ID = 9415

        const val GEOFENCE_REQ_ID = "parknow_active_stall_geofence"
        const val GEOFENCE_REQ_ID_P2 = "parknow_active_stall_geofence_p2"

        const val STATE_AT_HOME = "atHome"
        const val STATE_AT_WORK = "atWork"
        const val STATE_STILL = "still"
        const val STATE_MOVING = "moving"
        const val STATE_IN_CAR = "inCar"
        const val STATE_CO_MOVING = "coMoving"
        const val NO_STEP_GPS_WINDOW_ACTIVE_PARKING_SEC = 90
        const val NO_STEP_GPS_WINDOW_DEFAULT_SEC = 45
        const val NO_STEP_GPS_WINDOW_CONFIRM_CYCLE_SEC = 30

        @Volatile var instance: FixedWifiMonitorService? = null
        @Volatile var uiStateListener: ((HashMap<String, Any?>) -> Unit)? = null

        fun getPrefs(ctx: Context): SharedPreferences = ctx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

        fun buildFallbackSnapshot(ctx: Context): HashMap<String, Any?> {
            val p = ctx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val hasParked = p.contains("parked_lat") && p.contains("parked_lon")
            return hashMapOf(
                "userActivityState" to (p.getString("user_state", STATE_STILL) ?: STATE_STILL),
                "gpsActive" to false,
                "gpsRemainingSec" to 0,
                "gpsCycle" to 0,
                "speedKmh" to 0.0,
                "sessionSteps" to p.getInt("session_steps", 0),
                "carBtConnected" to false,
                "promptInCar" to p.getBoolean("prompt_in_car", false),
                "promptRelease" to p.getBoolean("prompt_release", false),
                "hasParked" to hasParked,
                "parkedLat" to if (hasParked) p.getString("parked_lat", null)?.toDoubleOrNull() else null,
                "parkedLon" to if (hasParked) p.getString("parked_lon", null)?.toDoubleOrNull() else null,
                "homeWifiSsid" to (p.getString("home_wifi_ssid", "") ?: ""),
                "workWifiSsid" to (p.getString("work_wifi_ssid", "") ?: ""),
                "connectedWifiSsid" to (p.getString("ui_wifi_ssid", "") ?: ""),
                "onFixedWifi" to false,
                "anchoredSteps" to 0,
                "nPassi" to p.getInt("n_passi", 50).coerceIn(5, 500),
                "t0PassiSec" to p.getInt("t0_passi_sec", 30).coerceIn(5, 300),
                "tGpsNoStepSec" to if (hasParked) NO_STEP_GPS_WINDOW_ACTIVE_PARKING_SEC else NO_STEP_GPS_WINDOW_DEFAULT_SEC,
                "tCountdownSec" to p.getInt("t_countdown_sec", 30).coerceIn(5, 120),
                "dtCountdownMin" to p.getInt("dt_countdown_min", 5).coerceIn(1, 60),
                "dSgancioM" to p.getInt("d_sgancio_m", 80).coerceIn(40, 300),
                "coTravelLeaderName" to (p.getString("co_travel_leader_name", null) ?: ""),
                "coTravelLeaderUserId" to (p.getString("co_travel_leader_user_id", null) ?: ""),
                "autoReleaseDelaySec" to p.getInt("auto_release_delay_s", 60).coerceIn(5, 600),
                "kRetroProiezioneParcheggio" to (try { p.getFloat("k_retro_proiezione_parcheggio", 1.0f) } catch (_: Exception) { 1.0f }).coerceIn(0.0f, 2.5f).toDouble(),
                "vMinRipartenzaKmh" to (try { p.getFloat("v_min_ripartenza_kmh", 10.0f) } catch (_: Exception) { 10.0f }).coerceIn(6.0f, 25.0f).toDouble(),
                "nMisureRipartenza" to p.getInt("n_misure_ripartenza", 3).coerceIn(2, 8),
                "dMinRipartenzaM" to p.getInt("d_min_ripartenza_m", 25).coerceIn(10, 100),
                "rProssimitaStalloM" to p.getInt("r_prossimita_stallo_m", 30).coerceIn(10, 80),
                "tImbarcoAutoSec" to p.getInt("t_imbarco_auto_sec", 180).coerceIn(30, 600),
                "isCharging" to false,
                "departureCountdownActive" to false,
                "departureCountdownSec" to 0,
                "departureTriggerSource" to ""
            )
        }
    }

    private data class NativeGpsSample(
        val timestampMs: Long,
        val lat: Double,
        val lon: Double,
        val speedKmh: Float,
        val accuracy: Float
    )

    private val handler = Handler(Looper.getMainLooper())
    private lateinit var prefs: SharedPreferences
    private lateinit var fusedLocationClient: FusedLocationProviderClient
    private lateinit var geofencingClient: GeofencingClient
    private var sensorManager: SensorManager? = null
    private var stepCounterSensor: Sensor? = null
    private var stepDetectorSensor: Sensor? = null
    private var accelerometerSensor: Sensor? = null

    private var stepCounterRegistered = false
    private var stepDetectorRegistered = false
    private var accelListenerRegistered = false

    private var connectivityManager: ConnectivityManager? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null

    private var userActivityState: String = STATE_STILL
    private var anchoredStationaryState: String? = null
    private var activeWifiIsFixed: Boolean = false
    private var lastNotifiedTitleState: String = ""
    private var lastNotifiedGpsMode: Boolean? = null
    private var currentConnectedWifiSsid: String? = null
    @Volatile private var lastCallbackWifiSsid: String? = null
    @Volatile private var pendingUnknownWifiSsid: String? = null
    private var lastPromptedWifiSsid: String? = null
    private var unknownWifiPromptRunnable: Runnable? = null
    private var unknownWifiCandidateSsid: String? = null
    private var lastFixedWifiExitMs: Long = 0L
    // [DUAL_TRIGGER_HOME_EXIT_V1]
    private var promptShownForCurrentSession = false
    private var homeExitPromptShownForSession = false
    private var lastHomeExitPromptMs = 0L
    // [L3_OUTCASA_APPROACHING_V2]
    private var outCasaMonitorActive = false
    private var outCasaStartMs = 0L
    private var outCasaTimeoutRunnable: Runnable? = null
    private var outCasaHeartbeatRunnable: Runnable? = null
    private var outCasaLastLeaseRenewMs = 0L
    private var outCasaLocationCallback: LocationCallback? = null
    private var outCasaExitOriginLoc: Location? = null
    private var outCasaMoveAnchorLoc: Location? = null
    private var outCasaMoveAnchorMs = 0L
    private var outCasaMaxSessionMs = 420_000L
    private var outCasaFastStreak = 0
    private val outCasaBaseDist = mutableMapOf<Int, Float>()
    private val outCasaMinDist = mutableMapOf<Int, Float>()
    private val outCasaPrevDist = mutableMapOf<Int, Float>()
    private val outCasaConsecDec = mutableMapOf<Int, Int>()
    private val outCasaLastMoveMs = mutableMapOf<Int, Long>()
    private val outCasaAwayStreak = mutableMapOf<Int, Int>()
    private val outCasaLateralStreak = mutableMapOf<Int, Int>()
    private val outCasaPromptedSlots = mutableSetOf<Int>()
    private val outCasaApproachingSlots = mutableSetOf<Int>()
    private var awaitingGeofenceExitBeforeTrigger2 = false
    private var wasOutsideGeofenceAfterHomeExit = false
    private var canSpatialRearmOnExit = false
    private var armedForDeparturePrompt = true
    private var graceRearmRunnable: Runnable? = null

    private var hasStepHardware = false
    private var lastStepCounterHardwareVal: Int? = null
    private var lastStepCounterEventMs = 0L
    private var lastStepTimestampMs = 0L
    private var sessionSteps = 0
    private var recentWindowSteps = 0
    private var boutStepsSinceStationary = 0
    private var anchoredStepCount = 0
    private var isWalking = false

    private var gravX = 0f
    private var gravY = 0f
    private var gravZ = 0f
    private var gravInitialized = false
    private var inertialWakeupHits = 0
    private var lastInertialHitMs = 0L

    private var gpsHighAccuracyActive = false
    private var gpsWindowRemainingSec = 0
    private var noStepGpsCycleCount = 0
    private var gpsRestingAfterAnalysis = false
    private var carPromptShownInCurrentBout = false
    private var currentSpeedKmh = 0f
    private val gpsWindowSamples = mutableListOf<NativeGpsSample>()

    // [IN_CAR_BLINDATA_V1]
    private var isCarBtConnected = false
    private var btDeniedUntilDisconnect = false
    private var isDeviceCharging = false
    private var chargingIgnoredUntilUnplug = false
    private var chargingSessionHandled = false
    private var departureCountdownRemainingSec = 0
    private var countdownPreReleaseSentSlot = 0
    private var countdownPreReleaseSeq = 0L
    private var departureTriggerSource = ""
    private var inCarDepartureConfirmedForSession = false
    private var departureCountdownRunnable: Runnable? = null
    private var departureCountdownEndElapsedMs: Long = 0L
    private var departureCountdownWakeLock: android.os.PowerManager.WakeLock? = null
    private var serviceTts: TextToSpeech? = null
    private var serviceTtsReady: Boolean = false
    private var pendingServiceTtsText: String? = null
    private var pendingServiceTtsQueuedElapsedMs: Long = 0L
    private var pendingDepartureTtsRunnable: Runnable? = null
    private var activeTtsFocusReq: Any? = null
    private var abandonTtsFocusRunnable: Runnable? = null
    private var btDisconnectDebounceRunnable: Runnable? = null
    private var btDisconnectPendingSlot: Int = 0
    private var btDisconnectCurbSnapshot: Location? = null
    private val aclActiveCarMacs = mutableSetOf<String>()
    private var powerUnplugDebounceRunnable: Runnable? = null
    private val deviceTraceLock = Any()
    private val deviceTraceBuffer = mutableListOf<JSONObject>()
    private var lastDeviceTraceFlushMs: Long = 0L
    private var lastMoratoriumSkipZeroLogMs: Long = 0L
    private var lastDeviceTraceTsMs: Long = 0L
    @Volatile private var deviceTraceFlushInFlight: Boolean = false
    @Volatile private var deviceTraceFlushPending: Boolean = false
    private var cableUnplugFastFixCount: Int = 0
    private var passedThroughStall = false
    private var cabinBoardingArmedUntilMs: Long = 0L
    private var cabinBoardingSlot: Int = 0
    private var cabinBoardingArmedInCurrentStill: Boolean = false
    private var cabinBoardingConsumedForStillSession: Boolean = false
    private var lastGeofenceCoords: Pair<Double, Double>? = null
    private var lastGeofenceRadiusMeters: Float = -1f
    private var lastDistanceFromCarMeters: Float? = null
    private var lastKnownUserLocation: Location? = null
    private var approachMonitorMode: Int = 0
    private var lastMovingStateMs: Long = 0L
    // [RELEASE_CONFLICT_FIX_V1]
    private var lastRemoteSpotSyncMs: Long = 0L
    private var lastLocalConfirmReleaseMs: Long = 0L
    private var lastGeofenceCoordsP2: Pair<Double, Double>? = null
    private var hasSyncedWithLocationOnce: Boolean = false
    private var fastPromptSyncInFlight: Boolean = false

    private fun handleRemoteAccountDeleted410() {
        prefs.edit()
            .remove("parked_lat").remove("parked_lon").remove("parked_source")
            .remove("parked_lat_p2").remove("parked_lon_p2").remove("parked_source_p2")
            .remove("pending_park_body_s1").remove("pending_park_ts_s1")
            .remove("pending_park_body_s2").remove("pending_park_ts_s2")
            .remove("pending_server_release_body").remove("pending_server_release_slot").remove("pending_server_release_ts")
            .remove("parked_local_epoch_ms").remove("parked_local_epoch_ms_p2")
            .remove(ScheduledReleaseEngine.ACTIVE_REL_ID_KEY)
            .remove(ScheduledReleaseEngine.ACTIVE_RULE_TYPE_KEY)
            .remove(ScheduledReleaseEngine.ACTIVE_OCC_KEY)
            .putBoolean("p2_hidden_by_privacy", false)
            .putBoolean("p2_leaving_soon", false)
            .putBoolean("has_secondary_car_configured", false)
            .putBoolean("prompt_release", false)
            .putBoolean("prompt_in_car", false)
            .putBoolean("remote_account_deleted", true)
            .apply()
        isLeavingSoonActive = false
        isScheduledLeavingSoon = false
        isBetaAutoLeavingSoon = false
        clearScheduledStageOneState()
        declaredLeavingSlot = 0
        activeTargetVehicleSlot = 1
        lastSentEtaMinutes = -1
        lastDistanceFromCarMeters = null
        clearDenyReleaseMute()
        cancelGracePeriodRearm()
        stopGeofenceApproachMonitor()
        cancelPromptNotification()
        cancelInCarPromptNotification()
        lastGeofenceCoords = null
        lastGeofenceCoordsP2 = null
        lastGeofenceRadiusMeters = -1f
        try { geofencingClient.removeGeofences(listOf(GEOFENCE_REQ_ID, GEOFENCE_REQ_ID_P2)) } catch (_: Exception) {}
        persistAndBroadcastState(forceNotification = true)
    }

    private fun recomputeDistanceToSlotIfPossible(slot: Int) {
        val loc = lastKnownUserLocation ?: return
        val coords = getParkedLatLonForSlot(slot) ?: return
        lastDistanceFromCarMeters = distanceMetersBetween(loc.latitude, loc.longitude, coords.first, coords.second)
    }

    private fun parseIsoUtcMs(raw: String?): Long {
        val s = raw?.trim() ?: return 0L
        if (s.length < 19) return 0L
        return try {
            val base19 = s.substring(0, 19).replace(' ', 'T')
            var msPart = 0L
            if (s.length > 20 && s[19] == '.') {
                val digits = s.substring(20).takeWhile { it.isDigit() }
                if (digits.isNotEmpty()) {
                    msPart = digits.padEnd(3, '0').substring(0, 3).toLongOrNull() ?: 0L
                }
            }
            val sdf = java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", java.util.Locale.US).apply {
                timeZone = java.util.TimeZone.getTimeZone("UTC")
            }
            (sdf.parse(base19)?.time ?: 0L) + msPart
        } catch (_: Exception) {
            0L
        }
    }

    private fun flushPendingParkUploadsBlocking() {
        for (slot in listOf(1, 2)) {
            val keyBody = "pending_park_body_s$slot"
            val keyTs = "pending_park_ts_s$slot"
            val pendingBody = prefs.getString(keyBody, null) ?: continue
            val ts = prefs.getLong(keyTs, 0L)
            if (pendingBody.isBlank() || (System.currentTimeMillis() - ts) > 6 * 3600_000L) {
                prefs.edit().remove(keyBody).remove(keyTs).apply()
                continue
            }
            try {
                val conn = (URL("https://parknow-api.onrender.com/api/parking/park").openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 12000
                    readTimeout = 12000
                    setRequestProperty("Content-Type", "application/json")
                    doOutput = true
                }
                conn.outputStream.use { it.write(pendingBody.toByteArray()) }
                val code = conn.responseCode
                conn.disconnect()
                if (code in 200..299 || code in 400..499) {
                    prefs.edit().remove(keyBody).remove(keyTs).apply()
                }
            } catch (_: Exception) {}
        }
    }

    private fun refreshRemoteSpotsBlockingForPrompt(loc: Location) {
        val userId = resolveActiveUserId()
        if (userId.isBlank()) return
        persistUserLocationForPrivacyIfNeeded(loc.latitude, loc.longitude)
        try {
            val url = "https://parknow-api.onrender.com/api/parking/my-spot?userId=$userId&lat=${loc.latitude}&lon=${loc.longitude}"
            val conn = (URL(url).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 2500
                readTimeout = 2500
            }
            if (conn.responseCode == 200) {
                val root = JSONObject(conn.inputStream.bufferedReader().use { it.readText() })
                val spotP1 = root.optJSONObject("spotP1") ?: root.optJSONObject("spot")
                val st1 = spotP1?.optString("status", "") ?: ""
                val lat1 = when { spotP1 == null -> Double.NaN; !spotP1.isNull("lat") -> spotP1.optDouble("lat", Double.NaN); else -> spotP1.optDouble("latitude", Double.NaN) }
                val lon1 = when { spotP1 == null -> Double.NaN; !spotP1.isNull("lon") -> spotP1.optDouble("lon", Double.NaN); else -> spotP1.optDouble("longitude", Double.NaN) }

                val spotP2 = root.optJSONObject("spotP2")
                val st2 = spotP2?.optString("status", "") ?: ""
                val lat2 = when { spotP2 == null -> Double.NaN; !spotP2.isNull("lat") -> spotP2.optDouble("lat", Double.NaN); else -> spotP2.optDouble("latitude", Double.NaN) }
                val lon2 = when { spotP2 == null -> Double.NaN; !spotP2.isNull("lon") -> spotP2.optDouble("lon", Double.NaN); else -> spotP2.optDouble("longitude", Double.NaN) }
                val pendingSos = root.optJSONObject("pendingSos")
                if (pendingSos != null) handler.post { maybeShowSosNotification(pendingSos) }
                val p2Reason = root.optJSONObject("p2Privacy")?.optString("reason", "") ?: ""
                val p2Hidden = (p2Reason == "OUTSIDE_MACRO")
                val p2LocReq = (p2Reason == "LOCATION_REQUIRED")
                val priVeh = root.optJSONObject("primaryVehicle")
                val secVeh = root.optJSONObject("secondaryVehicle")

                val ed = prefs.edit()
                if (!p2LocReq) ed.putBoolean("p2_hidden_by_privacy", p2Hidden)
                val hasSec = secVeh != null && secVeh.optString("status", "") == "ACTIVE"
                ed.putBoolean("has_secondary_car_configured", hasSec)
                if (priVeh != null) {
                    val l1 = listOf(priVeh.optString("brand", "").trim(), priVeh.optString("model", "").trim()).filter { it.isNotEmpty() }.joinToString(" ").ifEmpty { "Auto P1" }
                    ed.putString("car_p1_label", l1)
                }
                if (secVeh != null) {
                    val l2 = listOf(secVeh.optString("brand", "").trim(), secVeh.optString("model", "").trim()).filter { it.isNotEmpty() }.joinToString(" ").ifEmpty { "Auto P2" }
                    ed.putString("car_p2_label", l2)
                }
                val nowFast = System.currentTimeMillis()
                val hasPendingS1 = !prefs.getString("pending_park_body_s1", null).isNullOrBlank()
                val recentlyRelP1 = (nowFast - lastLocalReleaseMs) < 45_000L
                val recentlyParkP1 = (nowFast - lastLocalParkP1Ms) < 20_000L
                val srcP1 = prefs.getString("parked_source", "") ?: ""
                val prevP1 = getParkedLatLonForSlot(1)
                val localEpochP1 = prefs.getLong("parked_local_epoch_ms", 0L)
                val remoteUpdP1 = parseIsoUtcMs(spotP1?.optString("updated_at", null))
                val remoteNewerP1 = remoteUpdP1 > 0L && (localEpochP1 == 0L || remoteUpdP1 > (localEpochP1 + 5_000L))
                val simProtP1 = (srcP1 == "sim") && !remoteNewerP1 && (nowFast - lastLocalParkP1Ms) < 15 * 60_000L
                val busyInCarFast = (userActivityState == STATE_IN_CAR) || parkingCaptureGpsActive || activeCaptureChannel.isNotEmpty()
                val curUserLvl = prefs.getInt("user_level", 3).coerceIn(1, 3)
                val allowFastP1 = curUserLvl != 1 && !hasPendingS1 && !recentlyRelP1 && !recentlyParkP1 && !busyInCarFast && !simProtP1 &&
                    ((prevP1 == null) || (srcP1 == "remote") || remoteNewerP1 || isAutoShareEnabled())
                if (allowFastP1 && spotP1 != null && (st1 == "OCCUPIED" || st1 == "LEAVING_SOON") && !lat1.isNaN() && !lon1.isNaN()) {
                    val ch1Fast = prevP1 == null || abs(prevP1.first - lat1) > 0.000025 || abs(prevP1.second - lon1) > 0.000025
                    if (ch1Fast) {
                        ed.putString("parked_lat", lat1.toString()).putString("parked_lon", lon1.toString()).putString("parked_source", "remote")
                        if (remoteUpdP1 > 0L) ed.putLong("parked_local_epoch_ms", remoteUpdP1)
                    }
                }
                val relUidP2Fast = spotP2?.optString("releasing_user_id", "")?.trim() ?: ""
                val p2LeavingByMeFast = (st2 == "LEAVING_SOON") && (relUidP2Fast.isEmpty() || relUidP2Fast.equals(userId, ignoreCase = true))
                val recentlyRelP2 = (nowFast - lastLocalReleaseP2Ms) < 45_000L
                val recentlyParkP2 = (nowFast - lastLocalParkP2Ms) < 25_000L
                val hasPendingS2 = !prefs.getString("pending_park_body_s2", null).isNullOrBlank()
                if (!p2Hidden && spotP2 != null && (st2 == "OCCUPIED" || st2 == "LEAVING_SOON") && !lat2.isNaN() && !lon2.isNaN() && !recentlyRelP2 && !hasPendingS2) {
                    ed.putString("parked_lat_p2", lat2.toString()).putString("parked_lon_p2", lon2.toString())
                        .putString("parked_source_p2", "remote").putBoolean("p2_leaving_soon", p2LeavingByMeFast)
                } else if (!p2LocReq && !recentlyParkP2 && !hasPendingS2 && (p2Hidden || spotP2 == null || st2 == "FREE")) {
                    ed.remove("parked_lat_p2").remove("parked_lon_p2").remove("parked_source_p2").putBoolean("p2_leaving_soon", false)
                }
                ed.apply()
                hasSyncedWithLocationOnce = true
                lastRemoteSpotSyncMs = System.currentTimeMillis()
            } else if (conn.responseCode == 410) {
                handler.post { handleRemoteAccountDeleted410() }
            }
            conn.disconnect()
        } catch (_: Exception) {}
    }
    // [LEAVING_ETA_LIVE_V1]
    private var lastLocalReleaseMs: Long = 0L
    private var isLeavingSoonActive: Boolean = false
    private var activeTargetVehicleSlot: Int = 1
    private var declaredLeavingSlot: Int = 0
    private var connectedCarBtSlot: Int = 0
    private var lastDisconnectedCarBtSlot: Int = 0
    private var lastDisconnectedCarBtMs: Long = 0L
    private var lastDrivenVehicleSlot: Int = 0
    private var tripDepartureReleasedSlot: Int = 0
    private var inCarBoardingLocation: Location? = null
    private var inCarBoardingMs: Long = 0L
    private var lastLocalReleaseP2Ms: Long = 0L
    private var lastLocalParkP1Ms: Long = 0L
    private var lastLocalParkP2Ms: Long = 0L
    private var lastPersistedUserLocMs: Long = 0L
    private var lastSlowOriginLocation: Location? = null
    private var lastSlowOriginMs: Long = 0L
    private var lastNearStallP1Ms: Long = 0L
    private var lastNearStallP2Ms: Long = 0L
    private var isBetaAutoLeavingSoon = false
    private var precisionGateSuppressedForSession = false
    private var denyReleaseMuteUntilMs: Long = 0L
    private var denyMuteExpireRunnable: Runnable? = null
    private var releasePromptDeniedForSession: Boolean = false
    private var geofencePromptIgnoreCount: Int = 0
    private var geofenceNextRetryAtMs: Long = 0L

    private fun resetReleasePromptHybridState() {
        releasePromptDeniedForSession = false
        geofencePromptIgnoreCount = 0
        geofenceNextRetryAtMs = 0L
        prefs.edit()
            .remove("release_prompt_denied_session")
            .remove("geofence_prompt_ignore_count")
            .remove("geofence_next_retry_at_ms")
            .apply()
    }

    private fun resetIgnoredGeofenceEscalationOnly() {
        if (isReleasePromptDeniedForSession()) return
        geofencePromptIgnoreCount = 0
        geofenceNextRetryAtMs = 0L
        prefs.edit()
            .remove("geofence_prompt_ignore_count")
            .remove("geofence_next_retry_at_ms")
            .apply()
    }

    private fun isReleasePromptDeniedForSession(): Boolean {
        if (!hasActiveParking()) return false
        if (!releasePromptDeniedForSession) {
            releasePromptDeniedForSession = prefs.getBoolean("release_prompt_denied_session", false)
        }
        return releasePromptDeniedForSession
    }

    private fun getGeofencePromptCount(): Int {
        if (!hasActiveParking()) return 0
        if (geofencePromptIgnoreCount == 0) {
            geofencePromptIgnoreCount = prefs.getInt("geofence_prompt_ignore_count", 0).coerceAtLeast(0)
        }
        return geofencePromptIgnoreCount
    }

    private fun getGeofenceNextRetryAtMs(): Long {
        if (!hasActiveParking()) return 0L
        if (geofenceNextRetryAtMs == 0L) {
            geofenceNextRetryAtMs = prefs.getLong("geofence_next_retry_at_ms", 0L).coerceAtLeast(0L)
        }
        return geofenceNextRetryAtMs
    }

    private fun armIgnoredGeofenceRetryRunnable(delayMs: Long) {
        cancelGracePeriodRearm()
        promptShownForCurrentSession = true
        precisionGateSuppressedForSession = true
        canSpatialRearmOnExit = false
        outsideRearmStreak = 0
        pendingGraceInitialInsideCheck = false
        graceRearmRunnable = Runnable {
            graceRearmRunnable = null
            geofenceNextRetryAtMs = 0L
            prefs.edit().remove("geofence_next_retry_at_ms").apply()
            if (hasActiveParking() && !isLeavingSoonActive && !isDenyReleaseMuteActive() && !isReleasePromptDeniedForSession() && getGeofencePromptCount() < 3) {
                promptShownForCurrentSession = false
                canSpatialRearmOnExit = false
                awaitingGeofenceExitBeforeTrigger2 = false
                pendingHomeExitFirstFixCheck = false
                pendingGraceInitialInsideCheck = false
                outsideRearmStreak = 0
                armedForDeparturePrompt = true
                prefs.edit().putBoolean("prompt_release", false).apply()
                if (userActivityState == STATE_MOVING && !isOnFixedWifi()) {
                    updateGeofenceApproachMonitor(triggerImmediateCheck = true)
                }
            }
            persistAndBroadcastState(forceNotification = false)
        }
        handler.postDelayed(graceRearmRunnable!!, delayMs)
    }

    private fun isPreReleaseGeofenceBlocked(nowMs: Long = System.currentTimeMillis()): Boolean {
        if (isReleasePromptDeniedForSession()) return true
        val count = getGeofencePromptCount()
        if (count >= 3) return true
        val retryAt = getGeofenceNextRetryAtMs()
        if (retryAt > 0L) {
            if (nowMs < retryAt) {
                if (graceRearmRunnable == null) {
                    armIgnoredGeofenceRetryRunnable((retryAt - nowMs).coerceAtLeast(1_000L))
                }
                return true
            } else {
                geofenceNextRetryAtMs = 0L
                prefs.edit().remove("geofence_next_retry_at_ms").apply()
                if (!isLeavingSoonActive) {
                    promptShownForCurrentSession = false
                    canSpatialRearmOnExit = false
                    awaitingGeofenceExitBeforeTrigger2 = false
                    pendingHomeExitFirstFixCheck = false
                    pendingGraceInitialInsideCheck = false
                    armedForDeparturePrompt = true
                }
            }
        }
        return false
    }

    private fun registerGeofencePromptDisplayedAndScheduleRetry(): Pair<Int, Int> {
        val attempt = (getGeofencePromptCount() + 1).coerceAtMost(3)
        geofencePromptIgnoreCount = attempt
        val nextMultiplier = when (attempt) {
            1 -> 3L
            2 -> 6L
            else -> 0L
        }
        if (nextMultiplier > 0L) {
            val nextMin = (getTGraziaMin().toLong() * nextMultiplier).toInt()
            val delayMs = nextMin * 60_000L
            val untilMs = System.currentTimeMillis() + delayMs
            geofenceNextRetryAtMs = untilMs
            prefs.edit()
                .putInt("geofence_prompt_ignore_count", attempt)
                .putLong("geofence_next_retry_at_ms", untilMs)
                .apply()
            armIgnoredGeofenceRetryRunnable(delayMs)
            return Pair(attempt, nextMin)
        } else {
            cancelGracePeriodRearm()
            geofenceNextRetryAtMs = 0L
            prefs.edit()
                .putInt("geofence_prompt_ignore_count", attempt)
                .remove("geofence_next_retry_at_ms")
                .apply()
            promptShownForCurrentSession = true
            precisionGateSuppressedForSession = true
            canSpatialRearmOnExit = false
            outsideRearmStreak = 0
            pendingGraceInitialInsideCheck = false
            if (userActivityState == STATE_MOVING && !isOnFixedWifi()) {
                updateGeofenceApproachMonitor(triggerImmediateCheck = false)
            }
            return Pair(attempt, 0)
        }
    }

    private fun isDenyReleaseMuteActive(nowMs: Long = System.currentTimeMillis()): Boolean {
        if (denyReleaseMuteUntilMs == 0L) {
            val saved = prefs.getLong("deny_release_mute_until_ms", 0L)
            if (saved > 0L) denyReleaseMuteUntilMs = saved
        }
        if (denyReleaseMuteUntilMs <= 0L) return false
        if (nowMs >= denyReleaseMuteUntilMs) {
            denyMuteExpireRunnable?.let { handler.removeCallbacks(it) }
            denyMuteExpireRunnable = null
            denyReleaseMuteUntilMs = 0L
            prefs.edit().remove("deny_release_mute_until_ms").apply()
            return false
        }
        val maxAllowedUntil = nowMs + getTGraziaMin() * 60_000L
        if (denyReleaseMuteUntilMs > maxAllowedUntil) {
            denyReleaseMuteUntilMs = maxAllowedUntil
            prefs.edit().putLong("deny_release_mute_until_ms", denyReleaseMuteUntilMs).apply()
        }
        return true
    }

    private var denyStartedInsideGeofence: Boolean = false

    private fun isDenyStartedInsideGeofence(): Boolean {
        if (!denyStartedInsideGeofence && prefs.contains("deny_started_inside_geofence")) {
            denyStartedInsideGeofence = prefs.getBoolean("deny_started_inside_geofence", false)
        }
        return denyStartedInsideGeofence
    }

    private fun setDenyStartedInsideGeofence(inside: Boolean) {
        denyStartedInsideGeofence = inside
        if (inside) {
            prefs.edit().putBoolean("deny_started_inside_geofence", true).apply()
        } else if (prefs.contains("deny_started_inside_geofence")) {
            prefs.edit().remove("deny_started_inside_geofence").apply()
        }
    }

    private fun clearDenyReleaseMute() {
        denyMuteExpireRunnable?.let { handler.removeCallbacks(it) }
        denyMuteExpireRunnable = null
        setDenyStartedInsideGeofence(false)
        if (denyReleaseMuteUntilMs != 0L || prefs.contains("deny_release_mute_until_ms")) {
            denyReleaseMuteUntilMs = 0L
            prefs.edit().remove("deny_release_mute_until_ms").apply()
        }
        resetReleasePromptHybridState()
    }

    private fun unlockMoratoriaOnSpatialExit(source: String, distM: Float, radiusM: Float) {
        val nowMs = System.currentTimeMillis()
        val shortMuteActive = isDenyReleaseMuteActive(nowMs)
        if (shortMuteActive && !isDenyStartedInsideGeofence()) return
        val hadMoratoria = isReleasePromptDeniedForSession() ||
            shortMuteActive ||
            getGeofencePromptCount() >= 3
        val preserveShortMute = shortMuteActive && source != "OUTSIDE_GEOFENCE_AFTER_GRACE"
        outsideRearmStreak = 0
        cancelGracePeriodRearm()
        if (preserveShortMute) {
            setDenyStartedInsideGeofence(false)
            resetReleasePromptHybridState()
        } else {
            clearDenyReleaseMute()
        }
        promptShownForCurrentSession = false
        precisionGateSuppressedForSession = false
        awaitingGeofenceExitBeforeTrigger2 = false
        canSpatialRearmOnExit = false
        armedForDeparturePrompt = true
        prefs.edit().putBoolean("prompt_release", false).apply()
        if (hadMoratoria) {
            logDeviceTrace(
                "DEV_SPATIAL_EXIT_CLEAR_MUTE",
                source,
                mapOf(
                    "distM" to distM.toInt(),
                    "radiusM" to radiusM.toInt(),
                    "preservedGraceMute" to preserveShortMute
                ),
                flushNow = true
            )
            persistAndBroadcastState(forceNotification = false)
        }
    }

    private fun startDenyReleaseMute() {
        denyMuteExpireRunnable?.let { handler.removeCallbacks(it) }
        cancelGracePeriodRearm()
        val curLoc = lastKnownUserLocation
        val curDist = lastDistanceFromCarMeters
        val gRadius = getGeofenceRadiusMeters()
        val startedInside = when {
            curLoc != null && isLocationFresh(curLoc, 60L) -> !isOutsideAllParkedCarGeofences(curLoc, gRadius + 15f)
            curDist != null -> curDist <= gRadius + 15f
            else -> true
        }
        setDenyStartedInsideGeofence(startedInside)
        releasePromptDeniedForSession = true
        geofenceNextRetryAtMs = 0L
        val delayMs = getTGraziaMin() * 60_000L
        val untilMs = System.currentTimeMillis() + delayMs
        denyReleaseMuteUntilMs = untilMs
        prefs.edit()
            .putLong("deny_release_mute_until_ms", untilMs)
            .putBoolean("release_prompt_denied_session", true)
            .remove("geofence_next_retry_at_ms")
            .apply()
        precisionGateSuppressedForSession = true
        promptShownForCurrentSession = true
        canSpatialRearmOnExit = true
        pendingGraceInitialInsideCheck = false
        pendingHomeExitFirstFixCheck = false
        awaitingGeofenceExitBeforeTrigger2 = false
        schedHomeExitReadyForMacro = false
        outsideRearmStreak = 0
        resetBetaApproachState()
        val r = Runnable {
            denyMuteExpireRunnable = null
            denyReleaseMuteUntilMs = 0L
            prefs.edit().remove("deny_release_mute_until_ms").apply()
            val locAfter = lastKnownUserLocation
            val dAfter = lastDistanceFromCarMeters
            val rAfter = getGeofenceRadiusMeters()
            val outsideAllAfter = when {
                locAfter != null && isLocationFresh(locAfter, 120L) -> isOutsideAllParkedCarGeofences(locAfter, rAfter)
                dAfter != null -> dAfter > rAfter
                else -> false
            }
            if (isReleasePromptDeniedForSession() && !isDenyStartedInsideGeofence() && outsideAllAfter) {
                unlockMoratoriaOnSpatialExit("OUTSIDE_GEOFENCE_AFTER_GRACE", dAfter ?: (rAfter + 50f), rAfter)
                if (userActivityState == STATE_MOVING && !isOnFixedWifi() && hasActiveParking()) {
                    updateGeofenceApproachMonitor(triggerImmediateCheck = true)
                }
            } else {
                if (!isReleasePromptDeniedForSession() && userActivityState == STATE_MOVING && !isOnFixedWifi() && hasActiveParking()) {
                    updateGeofenceApproachMonitor(triggerImmediateCheck = true)
                }
                persistAndBroadcastState(forceNotification = false)
            }
        }
        denyMuteExpireRunnable = r
        handler.postDelayed(r, delayMs)
        handler.post {
            if (userActivityState == STATE_MOVING && !isOnFixedWifi() && hasActiveParking()) {
                updateGeofenceApproachMonitor(triggerImmediateCheck = false)
            }
        }
    }
    private var isScheduledLeavingSoon = false
    private var isScheduledWindowPinActive = false
    private var schedNextTickRunnable: Runnable? = null
    private var isScheduledWindowPinConfirmed = true
    private var schedWindowActiveOccKey = ""
    private var schedWindowExpiryRunnable: Runnable? = null
    private var schedHomeExitReadyForMacro = false
    private var schedLeavingStartedMs = 0L
    private var schedActiveWindowEndMs = 0L
    private var schedWifiReturnStartMs = 0L
    private var schedMacroStreak = 0
    private var schedMacroStartDist = -1f
    private var schedMacroPrevDist = -1f
    private var schedLastMacroFixTime = 0L
    private var schedMaxEtaStreak = 0
    private var schedLastEtaFixTime = 0L
    private var schedRollbackWatchdogRunnable: Runnable? = null
    private var betaApproachStreak = 0
    private var betaApproachStartDist = -1f
    private var betaPrevDist = -1f
    private var betaLastApproachFixTime = 0L
    private var betaRevokeOutsideStreak = 0
    private var betaLastRevokeFixTime = 0L
    @Volatile private var lastBetaProfileSyncMs = 0L
    private fun isBetaTester(): Boolean = prefs.getBoolean("is_beta_tester", false)
    private fun resetBetaApproachState() {
        betaApproachStreak = 0
        betaApproachStartDist = -1f
        betaPrevDist = -1f
        betaLastApproachFixTime = 0L
        betaRevokeOutsideStreak = 0
        betaLastRevokeFixTime = 0L
    }
    private var lastSentEtaMinutes: Int = -1
    // [AUDIT_FIXES_V1]
    private var activeRingtone: android.media.Ringtone? = null
    private var ringtoneStopRunnable: Runnable? = null

    // [DEPARTURE_SYNC_FIX_V1] + [GPS_SOLO_DEPARTURE_V9]
    private var lastRemoteSettingsSyncMs: Long = 0L
    private val recentMotionSamples = mutableListOf<NativeGpsSample>()
    private val consecutiveDepartureFixes = mutableListOf<NativeGpsSample>()
    private val recentRealStepTimesMs = mutableListOf<Long>()
    private val rawRunCadenceTimesMs = mutableListOf<Long>()
    private var lastConfirmedRunMs: Long = 0L
    private fun getUserLevel(): Int = prefs.getInt("user_level", 3).coerceIn(1, 3)
    private fun isActiveJoggingBlockingGpsInCar(speedKmh: Float, nearParkedCar: Boolean, nowMs: Long): Boolean {
        if (userActivityState == STATE_IN_CAR) return false
        if (isCarBtConnected || isDeviceCharging || nearParkedCar) return false
        if (speedKmh >= 22.0f) return false
        while (rawRunCadenceTimesMs.isNotEmpty() && (nowMs - rawRunCadenceTimesMs.first()) > 12_000L) {
            rawRunCadenceTimesMs.removeAt(0)
        }
        while (recentRealStepTimesMs.isNotEmpty() && (nowMs - recentRealStepTimesMs.first()) > 8_000L) {
            recentRealStepTimesMs.removeAt(0)
        }
        val s12 = rawRunCadenceTimesMs.size
        val s6 = rawRunCadenceTimesMs.count { (nowMs - it) <= 6_000L }
        if (s12 >= 18 && s6 >= 8) {
            lastConfirmedRunMs = nowMs
            return true
        }
        if ((nowMs - lastConfirmedRunMs) <= 45_000L) return true
        if (s6 >= 6) return true
        val walk8 = recentRealStepTimesMs.size
        val walk5 = recentRealStepTimesMs.count { (nowMs - it) <= 5_000L }
        return walk8 >= 4 && walk5 >= 2
    }
    private var lastHighAccGnssLockMs: Long = 0L
    private var gnssWarmupAnchorNeeded: Boolean = true
    private var preDepartureAnchorLat: Double? = null
    private var preDepartureAnchorLon: Double? = null
    private var preDepartureAnchorMs: Long = 0L
    private var mode1PrevLoc: Location? = null
    private var pedestrianStepsSinceLastDeny: Int = 0
    private var approachHighAccSinceMs: Long = 0L
    private var approachMonitorRelaxed: Boolean = false
    // [CARBON_AUDIT_FIX_V2]
    private var movingGpsVerifyActive: Boolean = false
    private var movingWalkStartMs: Long = 0L
    private var lastMovingVerifyCooldownMs: Long = 0L
    private var movingVerifyNextCooldownMs: Long = 40_000L

    // [GEOFENCE_SOLID_V4]
    private var lastInCarDenyMs: Long = 0L
    private var coTravelLeaderName: String? = null
    private var coTravelLeaderUserId: String? = null
    private var coTravelAttachedAtMs: Long = 0L
    private var coTravelStepsSinceCheck: Int = 0
    private var coTravelWifiDetachRunnable: Runnable? = null
    private var coTravelPlus45Runnable: Runnable? = null
    private var coTravelBtVerifyRunnable: Runnable? = null
    private var coTravelDormantPollRunnable: Runnable? = null
    private var coTravelLeaderHeartbeatRunnable: Runnable? = null
    private var coTravelSpotCheckTimeoutRunnable: Runnable? = null
    private var coTravelSpotCheckActive: Boolean = false
    private var coTravelSpotCheckReason: String = "NPASSI"
    private val coTravelSpotCheckLocationCallback = object : LocationCallback() {
        override fun onLocationResult(result: LocationResult) {
            if (!coTravelSpotCheckActive) return
            val loc = result.lastLocation ?: return
            if (loc.accuracy > 35f) return
            val r = coTravelSpotCheckReason; stopCoTravelSpotCheckGps(); lastKnownUserLocation = loc
            submitCoTravelSpotCheckAsync(r, loc, if (loc.hasSpeed()) loc.speed * 3.6f else 0f)
        }
    }
    private var lastNativeServerReleaseMs: Long = 0L
    private var chargingPlugStepsBaseline: Int = 0
    private var deferredChargingCheckRunnable: Runnable? = null
    private var pendingHomeExitFirstFixCheck: Boolean = false
    private var pendingGraceInitialInsideCheck: Boolean = false
    private var outsideRearmStreak: Int = 0
    private var lastReleasePromptIsHomeExit: Boolean = false
    private var movingVerifyTimeoutRunnable: Runnable? = null
    private val movingVerifyLocationCallback = object : LocationCallback() {
        override fun onLocationResult(result: LocationResult) {
            val loc = result.lastLocation ?: return
            lastKnownUserLocation = loc
            trackPassiveStallProximity(loc)
            val spd = checkVehicleDepartureFromGps(loc)
            currentSpeedKmh = spd
            if (userActivityState != STATE_IN_CAR) {
                persistAndBroadcastState(forceNotification = false)
            }
        }
    }

    // [K_RETRO_PARKING_V1]
    private data class WalkFixSample(
        val lat: Double,
        val lon: Double,
        val accuracy: Float,
        val speedKmh: Float,
        val elapsedNs: Long,
        val stepsAtFix: Int
    )
    private var detectorStepsSinceLastCounterSync: Int = 0
    private var passiveInCarActive: Boolean = false
    private var lastPassiveCarLocation: Location? = null
    private var parkingCaptureGpsActive: Boolean = false
    private var activeCaptureChannel: String = ""
    private var activeCaptureMethod: String = ""
    private var captureStartElapsedNs: Long = 0L
    private var captureBestFix: Location? = null
    private var captureEarlyCableFix: Location? = null
    private var captureHardTimeoutRunnable: Runnable? = null
    private var canaleCSessionActive: Boolean = false
    private var canaleCT0Ns: Long = 0L
    private var canaleCTotalSteps: Int = 0
    private var canaleCNPreSteps: Int = 0
    private var canaleCPassiveCandidate: Location? = null
    private var canaleCP1: WalkFixSample? = null
    private var canaleCLatest: WalkFixSample? = null
    private val canaleCPoly = mutableListOf<WalkFixSample>()
    private var canaleCStepTimeoutRunnable: Runnable? = null

    private val passiveInCarLocationCallback = object : LocationCallback() {
        override fun onLocationResult(result: LocationResult) {
            val loc = result.lastLocation ?: return
            lastKnownUserLocation = loc
            if (loc.accuracy <= 25f) {
                lastPassiveCarLocation = loc
            }
        }
    }

    private val parkingCaptureLocationCallback = object : LocationCallback() {
        override fun onLocationResult(result: LocationResult) {
            val loc = result.lastLocation ?: return
            handleParkingCaptureLocation(loc)
        }
    }

    private var gpsWindowTickRunnable: Runnable? = null
    private var stepStoppedRunnable: Runnable? = null
    private var anchoredStepResetRunnable: Runnable? = null
    private var geofenceWatchdogRunnable: Runnable? = null
    private var homeRearmRunnable: Runnable? = null

    private val fusedLocationCallback = object : LocationCallback() {
        override fun onLocationResult(result: LocationResult) {
            val loc = result.lastLocation ?: return
            trackPassiveStallProximity(loc)
            handleFusedLocation(loc)
        }
    }

    private val approachLocationCallback = object : LocationCallback() {
        override fun onLocationResult(result: LocationResult) {
            val loc = result.lastLocation ?: return
            trackPassiveStallProximity(loc)
            handleApproachLocation(loc)
        }
    }

    @Volatile private var pendingUnknownBtMac: String? = null
    @Volatile private var pendingUnknownBtName: String? = null
    @Volatile private var lastLocalBtAssignMs: Long = 0L
    private val sessionPromptedBtMacs = mutableSetOf<String>()
    private val activelyConnectedUnknownBtMacs = mutableSetOf<String>()

    fun onBluetoothPermissionGranted() {
        handler.post {
            checkInitialBluetoothConnection(triggerTransition = true, promptUnknown = true)
        }
    }

    private val internalReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                ACTION_CONFIRM_RELEASE -> handleUserConfirmRelease(1)
                ACTION_CONFIRM_RELEASE_P2 -> handleUserConfirmRelease(2)
                ACTION_DENY_RELEASE -> handleUserDenyRelease()
                ACTION_CONFIRM_IN_CAR -> handleUserConfirmInCarFromNotif()
                ACTION_DENY_IN_CAR -> handleUserDenyInCarFromNotif()
                ACTION_DETACH_COTRAVEL -> detachCoTravel("MANUAL_USER", resumeStandard = true)
                ACTION_GEOFENCE_TRANSITION -> { selectNearestSlotFromGeofenceIntent(intent); handleGeofenceEnterEvent(intent) }
                ACTION_DISMISS_RELEASE_NOTIF -> stopAlarmRingtone()
                ACTION_SAVE_WIFI_HOME -> handleSaveWifiAction(intent.getStringExtra("wifi_ssid"), isHome = true)
                ACTION_SAVE_WIFI_WORK -> handleSaveWifiAction(intent.getStringExtra("wifi_ssid"), isHome = false)
                ACTION_IGNORE_WIFI -> handleIgnoreWifiAction(intent.getStringExtra("wifi_ssid"))
                ACTION_SAVE_BT_P1 -> handleSaveBtAction(intent.getStringExtra("bt_mac"), intent.getStringExtra("bt_name"), slot = 1)
                ACTION_SAVE_BT_P2 -> handleSaveBtAction(intent.getStringExtra("bt_mac"), intent.getStringExtra("bt_name"), slot = 2)
                ACTION_IGNORE_BT -> handleIgnoreBtAction(intent.getStringExtra("bt_mac"))
                ACTION_SOS_ETA_5 -> handleSosResponseAction("ETA_5", intent.getStringExtra("sos_request_id"), intent.getStringExtra("sos_spot_id"))
                ACTION_SOS_ETA_15 -> handleSosResponseAction("ETA_15", intent.getStringExtra("sos_request_id"), intent.getStringExtra("sos_spot_id"))
                ACTION_SOS_DECLINE -> handleSosResponseAction("DECLINE", intent.getStringExtra("sos_request_id"), intent.getStringExtra("sos_spot_id"))
            }
        }
    }

    private val systemReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val action = intent?.action ?: return
            if (action == WifiManager.WIFI_STATE_CHANGED_ACTION) {
                val wifiState = intent.getIntExtra(WifiManager.EXTRA_WIFI_STATE, WifiManager.WIFI_STATE_UNKNOWN)
                if (wifiState == WifiManager.WIFI_STATE_DISABLED || wifiState == WifiManager.WIFI_STATE_DISABLING) {
                    if (activeWifiIsFixed) lastFixedWifiExitMs = System.currentTimeMillis()
                    activeWifiIsFixed = false
                    lastCallbackWifiSsid = null
                    currentConnectedWifiSsid = null
                    cancelPendingUnknownWifiPrompt(dismissNotification = true)
                    prefs.edit().remove("ui_wifi_ssid").apply()
                    gpsRestingAfterAnalysis = false
                    evaluateNoFixedWifiAlgorithm()
                } else if (wifiState == WifiManager.WIFI_STATE_ENABLED) {
                    handler.postDelayed({ evaluateConnectedWifiState() }, 1500L)
                }
                return
            }

            if (action == Intent.ACTION_POWER_CONNECTED ||
                action == Intent.ACTION_POWER_DISCONNECTED ||
                action == Intent.ACTION_BATTERY_CHANGED) {
                handleBatteryOrPowerIntent(intent)
                return
            }

            if (action == BluetoothDevice.ACTION_ACL_CONNECTED ||
                action == BluetoothDevice.ACTION_ACL_DISCONNECTED ||
                action == BluetoothHeadset.ACTION_CONNECTION_STATE_CHANGED ||
                action == BluetoothA2dp.ACTION_CONNECTION_STATE_CHANGED ||
                action == BluetoothDevice.ACTION_BOND_STATE_CHANGED) {
                val dev: BluetoothDevice? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE, BluetoothDevice::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
                }
                val devMac = dev?.address?.trim()?.uppercase() ?: return
                val devName = safeReadBtDeviceName(dev, devMac)

                val isConnectEvent = when (action) {
                    BluetoothDevice.ACTION_ACL_CONNECTED -> true
                    BluetoothHeadset.ACTION_CONNECTION_STATE_CHANGED,
                    BluetoothA2dp.ACTION_CONNECTION_STATE_CHANGED ->
                        intent.getIntExtra(BluetoothProfile.EXTRA_STATE, -1) == BluetoothProfile.STATE_CONNECTED
                    BluetoothDevice.ACTION_BOND_STATE_CHANGED ->
                        intent.getIntExtra(BluetoothDevice.EXTRA_BOND_STATE, -1) == BluetoothDevice.BOND_BONDED &&
                            (activelyConnectedUnknownBtMacs.contains(devMac) || isBtDeviceCurrentlyConnected(dev))
                    else -> false
                }
                val isDisconnectEvent = when (action) {
                    BluetoothDevice.ACTION_ACL_DISCONNECTED -> true
                    BluetoothHeadset.ACTION_CONNECTION_STATE_CHANGED,
                    BluetoothA2dp.ACTION_CONNECTION_STATE_CHANGED ->
                        intent.getIntExtra(BluetoothProfile.EXTRA_STATE, -1) == BluetoothProfile.STATE_DISCONNECTED
                    else -> false
                }

                val matchedSlot = resolveCarBtSlotForMac(devMac)
                if (matchedSlot == 1 || matchedSlot == 2) {
                    if (isConnectEvent) {
                        if (action == BluetoothDevice.ACTION_ACL_CONNECTED) {
                            aclActiveCarMacs.add(devMac)
                        }
                        activelyConnectedUnknownBtMacs.remove(devMac)
                        if (pendingUnknownBtMac == devMac) {
                            pendingUnknownBtMac = null
                            pendingUnknownBtName = null
                            cancelBtPromptNotification()
                        }
                        val recoveredFromDebounce = (btDisconnectDebounceRunnable != null && (btDisconnectPendingSlot == 0 || btDisconnectPendingSlot == matchedSlot))
                        if (recoveredFromDebounce) {
                            btDisconnectDebounceRunnable?.let { handler.removeCallbacks(it) }
                            btDisconnectDebounceRunnable = null
                            btDisconnectPendingSlot = 0
                            btDisconnectCurbSnapshot = null
                        }
                        val alreadyActive = isCarBtConnected && connectedCarBtSlot == matchedSlot && userActivityState == STATE_IN_CAR
                        isCarBtConnected = true
                        connectedCarBtSlot = matchedSlot
                        btDeniedUntilDisconnect = false
                        if (recoveredFromDebounce && userActivityState == STATE_IN_CAR) {
                            logDeviceTrace("DEV_BT_EVENT", "RECONNECTED_IN_DEBOUNCE", mapOf("slot" to matchedSlot, "action" to action, "remSec" to departureCountdownRemainingSec, "inCarConf" to inCarDepartureConfirmedForSession))
                            persistAndBroadcastState(forceNotification = false)
                        } else if (!alreadyActive) {
                            logDeviceTrace("DEV_BT_EVENT", "CONNECTED", mapOf("slot" to matchedSlot, "action" to action, "state" to userActivityState))
                            onCarBluetoothConnected()
                            if (isOnFixedWifi()) persistAndBroadcastState(forceNotification = false)
                        } else {
                            persistAndBroadcastState(forceNotification = false)
                        }
                    } else if (isDisconnectEvent) {
                        if (action == BluetoothDevice.ACTION_ACL_DISCONNECTED) {
                            aclActiveCarMacs.remove(devMac)
                        }
                        if (!isCarBtConnected) return
                        if (connectedCarBtSlot != 0 && connectedCarBtSlot != matchedSlot) return
                        if (action != BluetoothDevice.ACTION_ACL_DISCONNECTED && (isBtDeviceCurrentlyConnected(dev) || aclActiveCarMacs.contains(devMac))) {
                            logDeviceTrace("DEV_BT_EVENT", "PROFILE_DISC_ACL_STILL_UP", mapOf("slot" to matchedSlot, "action" to action, "state" to userActivityState))
                            return
                        }
                        if (userActivityState == STATE_IN_CAR) {
                            if (btDisconnectDebounceRunnable != null && btDisconnectPendingSlot == matchedSlot) return
                            btDisconnectDebounceRunnable?.let { handler.removeCallbacks(it) }
                            btDisconnectPendingSlot = matchedSlot
                            val snapCand = lastPassiveCarLocation?.takeIf { isLocationFresh(it, 15L) && it.accuracy <= 25f }
                                ?: lastKnownUserLocation?.takeIf { isLocationFresh(it, 15L) && it.accuracy <= 28f }
                            btDisconnectCurbSnapshot = snapCand?.let { Location(it) }
                            val targetDev = dev
                            val targetMac = devMac
                            val targetAction = action ?: "UNKNOWN"
                            logDeviceTrace("DEV_BT_EVENT", "DISC_DEBOUNCE_START", mapOf("slot" to matchedSlot, "action" to targetAction, "remSec" to departureCountdownRemainingSec, "inCarConf" to inCarDepartureConfirmedForSession, "spd" to getRecentVehicleSpeedKmh()))
                            btDisconnectDebounceRunnable = Runnable {
                                btDisconnectDebounceRunnable = null
                                btDisconnectPendingSlot = 0
                                if (aclActiveCarMacs.contains(targetMac) || isBtDeviceCurrentlyConnected(targetDev) || isMacCurrentlyConnected(targetMac)) {
                                    btDisconnectCurbSnapshot = null
                                    logDeviceTrace("DEV_BT_EVENT", "DISC_CANCELLED_STILL_CONN", mapOf("slot" to matchedSlot, "action" to targetAction))
                                    return@Runnable
                                }
                                val spd = getRecentVehicleSpeedKmh()
                                val protectActiveCountdown = departureCountdownRemainingSec > 0 &&
                                    (departureTriggerSource != "bt" || spd >= 8.0f || (isLeavingSoonActive && !isWalking && recentWindowSteps < 6))
                                val protectDrivingSession = (inCarDepartureConfirmedForSession || protectActiveCountdown) &&
                                    (spd >= 10.0f || protectActiveCountdown) && !isWalking
                                if (userActivityState == STATE_IN_CAR && protectDrivingSession) {
                                    btDisconnectCurbSnapshot = null
                                    lastDisconnectedCarBtSlot = matchedSlot
                                    lastDisconnectedCarBtMs = System.currentTimeMillis()
                                    isCarBtConnected = false
                                    connectedCarBtSlot = 0
                                    btDeniedUntilDisconnect = false
                                    logDeviceTrace("DEV_BT_EVENT", "DISC_MORATORIUM_HOLD", mapOf("slot" to matchedSlot, "spd" to spd, "remSec" to departureCountdownRemainingSec, "inCarConf" to inCarDepartureConfirmedForSession, "leavingSoon" to isLeavingSoonActive), flushNow = true)
                                    persistAndBroadcastState(forceNotification = false)
                                    return@Runnable
                                }
                                btDisconnectCurbSnapshot?.let { curb ->
                                    if (curb.accuracy <= 25f) lastPassiveCarLocation = curb
                                }
                                btDisconnectCurbSnapshot = null
                                lastDisconnectedCarBtSlot = matchedSlot
                                lastDisconnectedCarBtMs = System.currentTimeMillis()
                                isCarBtConnected = false
                                connectedCarBtSlot = 0
                                btDeniedUntilDisconnect = false
                                logDeviceTrace("DEV_BT_EVENT", "DISC_CONFIRMED", mapOf("slot" to matchedSlot, "action" to targetAction, "spd" to spd, "remSec" to departureCountdownRemainingSec, "inCarConf" to inCarDepartureConfirmedForSession), flushNow = true)
                                onCarBluetoothDisconnected()
                            }
                            handler.postDelayed(btDisconnectDebounceRunnable!!, 6_500L)
                            return
                        }
                        lastDisconnectedCarBtSlot = matchedSlot
                        lastDisconnectedCarBtMs = System.currentTimeMillis()
                        isCarBtConnected = false
                        connectedCarBtSlot = 0
                        btDeniedUntilDisconnect = false
                        onCarBluetoothDisconnected()
                    }
                    return
                }

                // Dispositivo Bluetooth non ancora attribuito a un'auto registrata
                if (isConnectEvent) {
                    if (isBtMacIgnored(devMac)) return
                    val bondState = try { dev?.bondState ?: BluetoothDevice.BOND_NONE } catch (_: Exception) { BluetoothDevice.BOND_NONE }
                    val devType = try { dev?.type ?: BluetoothDevice.DEVICE_TYPE_UNKNOWN } catch (_: Exception) { BluetoothDevice.DEVICE_TYPE_UNKNOWN }
                    val isAudioProfile = (action == BluetoothHeadset.ACTION_CONNECTION_STATE_CHANGED || action == BluetoothA2dp.ACTION_CONNECTION_STATE_CHANGED)
                    if (!isAudioProfile && bondState == BluetoothDevice.BOND_NONE && devType == BluetoothDevice.DEVICE_TYPE_LE) {
                        return
                    }
                    activelyConnectedUnknownBtMacs.add(devMac)
                    if (bondState == BluetoothDevice.BOND_BONDING && !isAudioProfile) {
                        handler.postDelayed({
                            if (activelyConnectedUnknownBtMacs.contains(devMac) && resolveCarBtSlotForMac(devMac) == 0 && !isBtMacIgnored(devMac)) {
                                promptUnknownCarBluetooth(devMac, safeReadBtDeviceName(dev, devMac))
                            }
                        }, 1800L)
                    } else {
                        promptUnknownCarBluetooth(devMac, devName)
                    }
                } else if (isDisconnectEvent && action == BluetoothDevice.ACTION_ACL_DISCONNECTED) {
                    activelyConnectedUnknownBtMacs.remove(devMac)
                    sessionPromptedBtMacs.remove(devMac)
                }
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        instance = this
        prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        Thread { syncBetaTesterProfileFromServer(force = true) }.start()
        migrateLegacyPrefsIfNeeded()
        userActivityState = prefs.getString("user_state", STATE_STILL) ?: STATE_STILL
        anchoredStationaryState = prefs.getString("anchored_place_state", null)
        if (anchoredStationaryState == null && (userActivityState == STATE_AT_HOME || userActivityState == STATE_AT_WORK)) {
            anchoredStationaryState = userActivityState
        }

        fusedLocationClient = LocationServices.getFusedLocationProviderClient(this)
        geofencingClient = LocationServices.getGeofencingClient(this)

        createNotificationChannels()
        startForegroundCompat()

        checkInitialBluetoothConnection(triggerTransition = false, promptUnknown = true)
        checkInitialPowerState()
        registerStepSensors()
        registerReceivers()
        registerWifiNetworkCallback()
        syncRemoteSystemSettingsIfNeeded(force = true)
        ScheduledReleaseEngine.reconcileAndSchedule(this, prefs)
        startGeofenceSyncWatchdog()
        warmUpServiceTts()

        evaluateConnectedWifiState()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        Thread { syncBetaTesterProfileFromServer() }.start()
        instance = this
        registerStepSensors()
        if (networkCallback == null) {
            registerWifiNetworkCallback()
        }
        syncNativeGeofenceWithActiveParking()
        evaluateConnectedWifiState()
        handler.post {
            ScheduledReleaseEngine.reconcileAndSchedule(this, prefs)
            syncScheduledWindowEmptyPin()
            if (hasActiveParking() && !isLeavingSoonActive && ScheduledReleaseEngine.hasEligibleOccurrence(this, prefs)) {
                updateGeofenceApproachMonitor(triggerImmediateCheck = true)
            }
        }
        if (intent?.action == ACTION_GEOFENCE_TRANSITION) {
            handler.post { handleGeofenceEnterEvent(intent) }
        }
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        cancelPendingHomeExitMacroCheck()
        if (instance === this) instance = null
        stopNoStepGpsWindow()
        stopGeofenceApproachMonitor()
        stopMovingVerifyGps()
        cleanupCoTravelTimersAndGps()
        stopPassiveInCarLocation()
        stopParkingCaptureSession()
        pendingDepartureTtsRunnable?.let { handler.removeCallbacks(it); pendingDepartureTtsRunnable = null }
        abandonServiceTtsAudioFocus()
        try {
            serviceTts?.stop()
            serviceTts?.shutdown()
        } catch (_: Exception) {}
        serviceTts = null
        serviceTtsReady = false
        pendingServiceTtsText = null
        pendingServiceTtsQueuedElapsedMs = 0L
        updateDynamicAccelerometerRegistration(shouldListen = false)
        stepStoppedRunnable?.let { handler.removeCallbacks(it) }
        anchoredStepResetRunnable?.let { handler.removeCallbacks(it) }
        geofenceWatchdogRunnable?.let { handler.removeCallbacks(it) }
        schedWindowExpiryRunnable?.let { handler.removeCallbacks(it) }
        schedRollbackWatchdogRunnable?.let { handler.removeCallbacks(it) }
        homeRearmRunnable?.let { handler.removeCallbacks(it) }
        btDisconnectDebounceRunnable?.let { handler.removeCallbacks(it); btDisconnectDebounceRunnable = null }
        btDisconnectPendingSlot = 0
        btDisconnectCurbSnapshot = null
        aclActiveCarMacs.clear()
        stopDepartureCountdown(clearNotif = false, reason = "SERVICE_DESTROY")
        releaseDepartureCountdownWakeLock()
        stopAlarmRingtone()
        powerUnplugDebounceRunnable?.let { handler.removeCallbacks(it) }
        deferredChargingCheckRunnable?.let { handler.removeCallbacks(it) }
        unknownWifiPromptRunnable?.let { handler.removeCallbacks(it) }
        try {
            sensorManager?.unregisterListener(this)
            unregisterReceiver(internalReceiver)
            unregisterReceiver(systemReceiver)
            networkCallback?.let { connectivityManager?.unregisterNetworkCallback(it) }
            cancelGracePeriodRearm()
            geofencingClient.removeGeofences(listOf(GEOFENCE_REQ_ID, GEOFENCE_REQ_ID_P2))
        } catch (_: Exception) {}
        super.onDestroy()
    }

    private fun migrateLegacyPrefsIfNeeded() {
        try {
            val legacy = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val ed = prefs.edit()
            if (!prefs.contains("home_wifi_ssid")) {
                legacy.getString("flutter.home_wifi_ssid", null)?.takeIf { it.isNotBlank() }?.let {
                    ed.putString("home_wifi_ssid", it.replace("\"", "").trim())
                }
            }
            if (!prefs.contains("work_wifi_ssid")) {
                legacy.getString("flutter.work_wifi_ssid", null)?.takeIf { it.isNotBlank() }?.let {
                    ed.putString("work_wifi_ssid", it.replace("\"", "").trim())
                }
            }
            if (!prefs.contains("car_bt_mac")) {
                legacy.getString("flutter.car_bt_mac", null)?.takeIf { it.isNotBlank() }?.let {
                    ed.putString("car_bt_mac", it.trim().uppercase())
                }
            }
            ed.apply()
        } catch (_: Exception) {}
    }

    fun buildSnapshotMap(): HashMap<String, Any?> {
        val coordsP1 = getParkedLatLonForSlot(1)
        val coordsP2 = getParkedLatLonForSlot(2)
        return hashMapOf(
            "userActivityState" to userActivityState,
            "gpsActive" to (gpsHighAccuracyActive || approachMonitorMode == 2 || parkingCaptureGpsActive || movingGpsVerifyActive),
            "gpsRemainingSec" to gpsWindowRemainingSec,
            "gpsCycle" to noStepGpsCycleCount,
            "speedKmh" to currentSpeedKmh.toDouble(),
            "sessionSteps" to sessionSteps,
            "carBtConnected" to isCarBtConnected,
            "connectedCarBtSlot" to connectedCarBtSlot,
            "carBtMacP1" to (prefs.getString("car_bt_mac_p1", "") ?: ""),
            "carBtMacP2" to (prefs.getString("car_bt_mac_p2", "") ?: ""),
            "carBtMac" to (prefs.getString("car_bt_mac", "") ?: ""),
            "ignoredBtMacs" to ((prefs.getStringSet("ignored_bt_macs", emptySet()) ?: emptySet()).toList()),
            "pendingUnknownBtMac" to (pendingUnknownBtMac ?: ""),
            "pendingUnknownBtName" to (pendingUnknownBtName ?: ""),
            "promptInCar" to prefs.getBoolean("prompt_in_car", false),
            "promptRelease" to prefs.getBoolean("prompt_release", false),
            "hasParked" to (coordsP1 != null),
            "parkedLat" to coordsP1?.first,
            "parkedLon" to coordsP1?.second,
            "hasParkedP2" to (coordsP2 != null),
            "parkedLatP2" to coordsP2?.first,
            "parkedLonP2" to coordsP2?.second,
            "p2HiddenByPrivacy" to prefs.getBoolean("p2_hidden_by_privacy", false),
            "p2LeavingSoon" to prefs.getBoolean("p2_leaving_soon", false),
            "primaryCarLabel" to (prefs.getString("car_p1_label", "Auto 1 (P1)") ?: "Auto 1 (P1)"),
            "secondaryCarLabel" to (prefs.getString("car_p2_label", "Auto 2 (P2)") ?: "Auto 2 (P2)"),
            "activeTargetVehicleSlot" to activeTargetVehicleSlot,
            "declaredLeavingSlot" to declaredLeavingSlot,
            "hasSecondaryCarConfigured" to hasSecondaryCarConfigured(),
            "pendingParkUploadS1" to !prefs.getString("pending_park_body_s1", null).isNullOrBlank(),
            "lastLocalParkP1Ms" to lastLocalParkP1Ms,
            "accountDeletedRemotely" to prefs.getBoolean("remote_account_deleted", false),
            "distanceFromCarM" to lastDistanceFromCarMeters?.toDouble(),
            "geofenceRadiusM" to getGeofenceRadiusMeters().toInt(),
            "userLat" to lastKnownUserLocation?.latitude,
            "userLon" to lastKnownUserLocation?.longitude,
            "homeWifiSsid" to (prefs.getString("home_wifi_ssid", "") ?: ""),
            "workWifiSsid" to (prefs.getString("work_wifi_ssid", "") ?: ""),
            "connectedWifiSsid" to (currentConnectedWifiSsid ?: ""),
            "onFixedWifi" to isOnFixedWifi(),
            "anchoredSteps" to anchoredStepCount,
            "nPassi" to getNPassi(),
            "t0PassiSec" to getT0PassiSec(),
            "deltaGpsM" to getDeltaGpsMeters().toInt(),
            "tGpsNoStepSec" to getTGpsNoStepSec(),
            "tGraziaMin" to getTGraziaMin(),
            "tCountdownSec" to getTCountdownSec(),
            "dtCountdownMin" to getDTCountdownMin(),
            "dSgancioM" to getDSgancioM(),
            "coTravelLeaderName" to (coTravelLeaderName ?: ""),
            "coTravelLeaderUserId" to (coTravelLeaderUserId ?: ""),
            "autoReleaseDelaySec" to prefs.getInt("auto_release_delay_s", 60).coerceIn(5, 600),
            "kRetroProiezioneParcheggio" to getKRetroProiezioneParcheggio().toDouble(),
            "vMinRipartenzaKmh" to getVMinRipartenzaKmh().toDouble(),
            "nMisureRipartenza" to getNMisureRipartenza(),
            "dMinRipartenzaM" to getDMinRipartenzaM(),
            "schedStoreJson" to (prefs.getString(ScheduledReleaseEngine.STORE_KEY, "") ?: ""),
            "schedActiveReleaseId" to (prefs.getString(ScheduledReleaseEngine.ACTIVE_REL_ID_KEY, "") ?: ""),
            "hasScheduledImminent" to ScheduledReleaseEngine.hasImminentOrActiveOccurrence(this, prefs),
            "isCharging" to isDeviceCharging,
            "departureCountdownActive" to (departureCountdownRemainingSec > 0),
            "departureCountdownSec" to departureCountdownRemainingSec,
            "departureTriggerSource" to departureTriggerSource,
            "departurePromptMode" to if (getUserLevel() == 2) "L2_OPT_IN_YES_ONLY" else "L3_COUNTDOWN",
            "notifDepartureTitle" to getNotifText("departure_countdown", "title", "Il sistema ha rilevato la ripartenza"),
            "notifDepartureBody" to getNotifText("departure_countdown", "body", "Conferma automatica tra {sec}s • Premi NEGA se non sei in auto."),
            "notifReleaseTitle" to if (lastReleasePromptIsHomeExit) getNotifText("home_exit_release", "title", "Stai andando a prendere l'auto?") else getNotifText("geofence_release", "title", "Stai lasciando il parcheggio?"),
            "notifReleaseBody" to if (lastReleasePromptIsHomeExit) getNotifText("home_exit_release", "body", "Hai appena lasciato casa o lavoro. Conferma se stai per liberare il tuo parcheggio.") else getNotifText("geofence_release", "body", "Ti stai avvicinando alla tua auto. Conferma per segnalare lo stallo in rilascio."),
            "isLeavingSoon" to isLeavingSoonActive,
            "graceRearmActive" to (graceRearmRunnable != null),
            "lastNativeServerReleaseMs" to lastNativeServerReleaseMs
        )
    }

    fun refreshAndGetSnapshot(): HashMap<String, Any?> {
        checkWallClockScheduledWindowExpiry()
        registerStepSensors()
        evaluateConnectedWifiState()
        return buildSnapshotMap()
    }

    fun onFlutterConfigSynced(args: Map<String, Any?>): HashMap<String, Any?> {
        if (args["manualReleaseConfirmed"] == true) {
            handler.post {
                schedWindowExpiryRunnable?.let { handler.removeCallbacks(it) }
                schedWindowExpiryRunnable = null
                isScheduledWindowPinActive = false
                isScheduledWindowPinConfirmed = true
                schedWindowActiveOccKey = ""
                schedHomeExitReadyForMacro = false
                ScheduledReleaseEngine.consumeActiveWindowForManualRelease(this, prefs)
            }
        }
        val ed = prefs.edit()
        (args["isBetaTester"] as? Boolean)?.let { ed.putBoolean("is_beta_tester", it) }
        (args["schedStoreJson"] as? String)?.let { if (it.isNotBlank()) ed.putString(ScheduledReleaseEngine.STORE_KEY, it) }
        (args["schedAdminConfigJson"] as? String)?.let { if (it.isNotBlank()) ed.putString(ScheduledReleaseEngine.CFG_KEY, it) }
        (args["homeWifiSsid"] as? String)?.trim()?.let {
            val clean = it.replace("\"", "")
            if (clean.isNotEmpty()) {
                ed.putString("home_wifi_ssid", clean)
                if (prefs.getString("work_wifi_ssid", "").equals(clean, ignoreCase = true) &&
                    (args["workWifiSsid"] as? String)?.trim()?.replace("\"", "")?.equals(clean, ignoreCase = true) != true) {
                    ed.remove("work_wifi_ssid")
                }
            }
        }
        if (args["clearHomeWifi"] == true) {
            ed.remove("home_wifi_ssid")
            if (anchoredStationaryState == STATE_AT_HOME) anchoredStationaryState = null
        }

        (args["workWifiSsid"] as? String)?.trim()?.let {
            val clean = it.replace("\"", "")
            if (clean.isNotEmpty()) ed.putString("work_wifi_ssid", clean)
        }
        (args["deltaGpsM"] as? Number)?.toInt()?.let { ed.putInt("delta_gps_m", it.coerceIn(50, 500)) }
        (args["tGraziaMin"] as? Number)?.toInt()?.let { ed.putInt("t_grazia_min", it.coerceIn(1, 60)) }
        (args["tCountdownSec"] as? Number)?.toInt()?.let { ed.putInt("t_countdown_sec", it.coerceIn(5, 120)) }
        (args["dtCountdownMin"] as? Number)?.toInt()?.let { ed.putInt("dt_countdown_min", it.coerceIn(1, 60)) }
        (args["dSgancioM"] as? Number)?.toInt()?.let { ed.putInt("d_sgancio_m", it.coerceIn(40, 300)) }
        (args["kRetroProiezioneParcheggio"] as? Number)?.toFloat()?.let {
            ed.putFloat("k_retro_proiezione_parcheggio", it.coerceIn(0.0f, 2.5f))
        }
        (args["vMinRipartenzaKmh"] as? Number)?.toFloat()?.let {
            ed.putFloat("v_min_ripartenza_kmh", it.coerceIn(6.0f, 25.0f))
        }
        (args["nMisureRipartenza"] as? Number)?.toInt()?.let {
            ed.putInt("n_misure_ripartenza", it.coerceIn(2, 8))
        }
        (args["dMinRipartenzaM"] as? Number)?.toInt()?.let {
            ed.putInt("d_min_ripartenza_m", it.coerceIn(10, 100))
        }
        (args["rProssimitaStalloM"] as? Number)?.toInt()?.let {
            ed.putInt("r_prossimita_stallo_m", it.coerceIn(10, 80))
        }
        (args["tImbarcoAutoSec"] as? Number)?.toInt()?.let {
            ed.putInt("t_imbarco_auto_sec", it.coerceIn(30, 600))
        }

        (args["notifications"] as? Map<*, *>)?.let { nMap ->
            for (nKey in listOf("home_exit_release", "geofence_release", "departure_countdown", "unknown_wifi", "departure_released")) {
                val entry = nMap[nKey] as? Map<*, *> ?: continue
                val t = (entry["title"] as? String)?.trim()
                val b = (entry["body"] as? String)?.trim()
                if (!t.isNullOrEmpty()) ed.putString("notif_${nKey}_title", t)
                if (!b.isNullOrEmpty()) ed.putString("notif_${nKey}_body", b)
            }
        }
        (args["autoShareEnabled"] as? Boolean)?.let { ed.putBoolean("auto_share_enabled", it) }
        (args["userLevel"] as? Number)?.toInt()?.let {
            val cleanLvl = it.coerceIn(1, 3)
            ed.putInt("user_level", cleanLvl)
            ed.putBoolean("auto_share_enabled", cleanLvl == 3)
        }
        val triggerBleConnect = args["triggerCarBtConnected"] == true
        val triggerBleDisconnect = args["triggerCarBtDisconnected"] == true
        if (triggerBleConnect) {
            isCarBtConnected = true
            btDeniedUntilDisconnect = false
        }
        if (args.containsKey("ignoredWifis")) {
            val rawList = args["ignoredWifis"] as? List<*>
            val cleanSet = rawList?.mapNotNull { (it as? String)?.replace("\"", "")?.trim()?.takeIf { s -> s.isNotEmpty() } }?.toSet() ?: emptySet()
            ed.putStringSet("ignored_wifis", cleanSet)
        }
        if (args.containsKey("ignoredBtMacs")) {
            val rawBtIgn = args["ignoredBtMacs"] as? List<*>
            val cleanBtIgn = rawBtIgn?.mapNotNull { (it as? String)?.trim()?.uppercase()?.takeIf { s -> s.isNotEmpty() } }?.toSet() ?: emptySet()
            ed.putStringSet("ignored_bt_macs", cleanBtIgn)
            val curPendingBt = pendingUnknownBtMac
            if (curPendingBt != null && cleanBtIgn.contains(curPendingBt)) {
                pendingUnknownBtMac = null
                pendingUnknownBtName = null
                cancelBtPromptNotification()
            }
        }
        if (args["clearWorkWifi"] == true) {
            ed.remove("work_wifi_ssid")
            if (anchoredStationaryState == STATE_AT_WORK) anchoredStationaryState = null
        }

        if (args.containsKey("uiDetectedWifiSsid")) {
            val rawUiSsid = (args["uiDetectedWifiSsid"] as? String)?.replace("\"", "")?.trim()
            val uiSsid = cleanValidWifiSsid(rawUiSsid)
            if (uiSsid != null) {
                lastCallbackWifiSsid = uiSsid
                ed.putString("ui_wifi_ssid", uiSsid)
            } else if (rawUiSsid != null && rawUiSsid.isEmpty() && !isWifiTransportConnected()) {
                lastCallbackWifiSsid = null
                ed.remove("ui_wifi_ssid")
            }
        }

        (args["userId"] as? String)?.trim()?.let { nextUid ->
            if (nextUid.isNotEmpty()) {
                val prevUid = prefs.getString("user_id", null)?.trim() ?: ""
                ed.putString("user_id", nextUid)
                if ((prevUid.isNotEmpty() && prevUid != nextUid) || args["resetAccountCache"] == true) {
                    ed.remove("parked_lat").remove("parked_lon").remove("parked_source")
                        .remove("parked_lat_p2").remove("parked_lon_p2").remove("parked_source_p2")
                        .remove("pending_park_body_s1").remove("pending_park_ts_s1")
                        .remove("pending_park_body_s2").remove("pending_park_ts_s2")
                        .remove("parked_local_epoch_ms").remove("parked_local_epoch_ms_p2")
                        .remove("car_bt_mac").remove("car_bt_mac_p1").remove("car_bt_mac_p2")
                        .remove("car_p1_label").remove("car_p2_label")
                        .remove("home_wifi_ssid").remove("work_wifi_ssid")
                        .remove(ScheduledReleaseEngine.ACTIVE_REL_ID_KEY)
                        .remove(ScheduledReleaseEngine.ACTIVE_RULE_TYPE_KEY)
                        .remove(ScheduledReleaseEngine.ACTIVE_OCC_KEY)
                        .putBoolean("is_beta_tester", false)
                        .putBoolean("p2_hidden_by_privacy", false)
                        .putBoolean("p2_leaving_soon", false)
                        .putBoolean("has_secondary_car_configured", false)
                        .putBoolean("remote_account_deleted", false)
                        .putBoolean("prompt_release", false)
                        .putBoolean("prompt_in_car", false)
                    isLeavingSoonActive = false
                    isScheduledLeavingSoon = false
                    isBetaAutoLeavingSoon = false
                    clearScheduledStageOneState()
                    declaredLeavingSlot = 0
                    activeTargetVehicleSlot = 1
                    connectedCarBtSlot = 0
                    lastDisconnectedCarBtSlot = 0
                    clearActiveTripVehicleLock()
                    lastDistanceFromCarMeters = null
                    lastRemoteSpotSyncMs = 0L
                    lastBetaProfileSyncMs = 0L
                    hasSyncedWithLocationOnce = false
                    lastGeofenceCoords = null
                    lastGeofenceCoordsP2 = null
                    lastGeofenceRadiusMeters = -1f
                    stopGeofenceApproachMonitor()
                    cancelPromptNotification()
                    try { geofencingClient.removeGeofences(listOf(GEOFENCE_REQ_ID, GEOFENCE_REQ_ID_P2)) } catch (_: Exception) {}
                }
            }
        }
        (args["carBtMac"] as? String)?.trim()?.let { rawLegacyBt ->
            if (rawLegacyBt.isNotEmpty()) {
                val p2Set = splitCsv(prefs.getString("car_bt_mac_p2", null)).map { m -> m.uppercase() }.toSet()
                val cleanedLegacy = splitCsv(rawLegacyBt).map { m -> m.uppercase() }.filter { m -> m !in p2Set }.distinct().joinToString(",")
                if (cleanedLegacy.isNotEmpty()) ed.putString("car_bt_mac", cleanedLegacy) else ed.remove("car_bt_mac")
            }
        }
        (args["connectedCarBtMac"] as? String)?.trim()?.uppercase()?.takeIf { it.isNotEmpty() }?.let { bleMac ->
            val bSlot = resolveCarBtSlotForMac(bleMac)
            if (bSlot == 1 || bSlot == 2) connectedCarBtSlot = bSlot
        }
        if (args.containsKey("carBtMacP1")) {
            val m1 = (args["carBtMacP1"] as? String)?.trim()?.uppercase() ?: ""
            if (m1.isNotEmpty()) ed.putString("car_bt_mac_p1", m1) else ed.remove("car_bt_mac_p1")
        }
        if (args.containsKey("carBtMacP2")) {
            val m2 = (args["carBtMacP2"] as? String)?.trim()?.uppercase() ?: ""
            if (m2.isNotEmpty()) ed.putString("car_bt_mac_p2", m2) else ed.remove("car_bt_mac_p2")
        }
        if (args.containsKey("p1UseCharging")) {
            ed.putBoolean("car_p1_use_charging", args["p1UseCharging"] != false)
        }
        if (args.containsKey("p2UseCharging")) {
            ed.putBoolean("car_p2_use_charging", args["p2UseCharging"] != false)
        }
        (args["vehicleSlot"] as? Number)?.toInt()?.let { reqSlot ->
            if (reqSlot == 1 || reqSlot == 2) {
                activeTargetVehicleSlot = reqSlot
                if (args["confirmLeavingSoon"] == true) {
                    declaredLeavingSlot = reqSlot
                }
            }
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

        if (args["clearParking"] == true) {
            /* SCHED_CLEAR_HOOK */
        schedRollbackWatchdogRunnable?.let { handler.removeCallbacks(it) }
        schedRollbackWatchdogRunnable = null
        isScheduledLeavingSoon = false
        schedWifiReturnStartMs = 0L
        schedMacroStreak = 0; schedMacroStartDist = -1f; schedMacroPrevDist = -1f; schedMaxEtaStreak = 0
        prefs.edit().remove(ScheduledReleaseEngine.ACTIVE_REL_ID_KEY).remove(ScheduledReleaseEngine.ACTIVE_RULE_TYPE_KEY).remove(ScheduledReleaseEngine.ACTIVE_OCC_KEY).apply()
            lastInCarDenyMs = 0L
            pendingHomeExitFirstFixCheck = false
            pendingGraceInitialInsideCheck = false
            outsideRearmStreak = 0
            val clearSlot = (args["vehicleSlot"] as? Number)?.toInt() ?: 1
            if (!isOnFixedWifi() || userActivityState == STATE_IN_CAR) {
                lockDrivenTripSlot(clearSlot, markReleased = true)
            } else {
                clearReleasedTripGuard()
                setDeclaredLeavingSlotPersisted(clearSlot)
            }
            if (clearSlot == 2) {
                ed.remove("parked_lat_p2")
                ed.remove("parked_lon_p2")
                ed.remove("parked_source_p2")
                ed.putBoolean("p2_leaving_soon", false)
                lastLocalReleaseP2Ms = System.currentTimeMillis()
            } else {
                ed.remove("parked_lat")
                ed.remove("parked_lon")
                ed.remove("parked_source")
                lastLocalReleaseMs = System.currentTimeMillis()
            }
            ed.putBoolean("prompt_release", false)
            declaredLeavingSlot = 0
            activeTargetVehicleSlot = if (clearSlot == 1 && getParkedLatLonForSlot(2) != null && !prefs.getBoolean("p2_hidden_by_privacy", false)) 2 else 1
            isLeavingSoonActive = false
            lastSentEtaMinutes = -1
            lastDistanceFromCarMeters = null
            cancelGracePeriodRearm()
            promptShownForCurrentSession = false
            canSpatialRearmOnExit = false
            resetHomeExitSessionFlags()
            passedThroughStall = false
            stopGeofenceApproachMonitor()
            cancelPromptNotification()
            handler.post { syncNativeGeofenceWithActiveParking() }
        } else if (args.containsKey("parkedLat") && args.containsKey("parkedLon")) {
            val lat = (args["parkedLat"] as? Number)?.toDouble()
            val lon = (args["parkedLon"] as? Number)?.toDouble()
            if (lat != null && lon != null) {
                val syncSlot = if (((args["vehicleSlot"] as? Number)?.toInt() ?: 1) == 2) 2 else 1
                val prevCoords = getParkedLatLonForSlot(syncSlot)
                val hadSlotBefore = prevCoords != null
                val isSim = args["isSimulation"] == true
                val existingSrc = if (syncSlot == 2) (prefs.getString("parked_source_p2", "") ?: "") else (prefs.getString("parked_source", "") ?: "")
                val lastRelMs = if (syncSlot == 2) lastLocalReleaseP2Ms else lastLocalReleaseMs
                val recentlyReleased = (System.currentTimeMillis() - lastRelMs) < 45_000L
                val allowSyncWrite = isSim || (!recentlyReleased && userActivityState != STATE_IN_CAR && (!hadSlotBefore || existingSrc != "auto"))
                if (allowSyncWrite) {
                    clearPendingServerReleaseQueue()
                    val coordsChanged = prevCoords == null ||
                        abs(prevCoords.first - lat) > 0.00015 ||
                        abs(prevCoords.second - lon) > 0.00015
                    if (syncSlot == 2) {
                        ed.putString("parked_lat_p2", lat.toString())
                        ed.putString("parked_lon_p2", lon.toString())
                        ed.putString("parked_source_p2", if (isSim) "sim" else "local")
                        ed.putBoolean("p2_hidden_by_privacy", false)
                        ed.putBoolean("p2_leaving_soon", false)
                        lastLocalParkP2Ms = System.currentTimeMillis()
                    } else {
                        ed.putString("parked_lat", lat.toString())
                        ed.putString("parked_lon", lon.toString())
                        ed.putString("parked_source", if (isSim) "sim" else "local")
                        lastLocalParkP1Ms = System.currentTimeMillis()
                    }
                    if (!(isLeavingSoonActive && (declaredLeavingSlot == 1 || declaredLeavingSlot == 2) && declaredLeavingSlot != syncSlot)) activeTargetVehicleSlot = syncSlot
                    if (!hadSlotBefore || isSim || coordsChanged) {
                        lastMovingStateMs = 0L
                        passedThroughStall = false
                        if (isSim || userActivityState != STATE_IN_CAR) {
                            inCarDepartureConfirmedForSession = false
                        }
                        if (declaredLeavingSlot == syncSlot || declaredLeavingSlot == 0) {
                            isLeavingSoonActive = false
                            declaredLeavingSlot = 0
                            lastSentEtaMinutes = -1
                        }
                        armedForDeparturePrompt = true
                        resetHomeExitSessionFlags()
                        ed.putBoolean("prompt_release", false)
                        clearDenyReleaseMute()
                        scheduleGracePeriodRearm(initiallyInsideGeofence = true)
                        if (isSim) {
                            lastInCarDenyMs = 0L
                            pendingHomeExitFirstFixCheck = false
                            pendingGraceInitialInsideCheck = false
                            outsideRearmStreak = 0
                            isWalking = false
                            boutStepsSinceStationary = 0
                            recentWindowSteps = 0
                            resetAnchoredStepsCounter()
                            if (!isOnFixedWifi() && userActivityState == STATE_MOVING) {
                                userActivityState = anchoredStationaryState ?: STATE_STILL
                            }
                        }
                    }
                    handler.post { syncNativeGeofenceWithActiveParking() }
                }
            }
        }
        if (args["simulateApproach"] == true) {
            val simSlot = if (((args["vehicleSlot"] as? Number)?.toInt() ?: 1) == 2) 2 else 1
            activeTargetVehicleSlot = simSlot
            lastDistanceFromCarMeters = ((args["simulateDistanceM"] as? Number)?.toFloat() ?: 45f)
            clearDenyReleaseMute()
            cancelGracePeriodRearm()
            pendingGraceInitialInsideCheck = false
        }

        if (args["clearPromptInCar"] == true) {
            ed.putBoolean("prompt_in_car", false)
            cancelInCarPromptNotification()
        }
        if (args["clearPromptRelease"] == true) {
            ed.putBoolean("prompt_release", false)
        }
        if (args["syncRemoteP2FromUi"] == true) {
            if (args.containsKey("hasSecondaryCarConfigured")) {
                ed.putBoolean("has_secondary_car_configured", args["hasSecondaryCarConfigured"] == true)
            }
            if (args.containsKey("p2HiddenByPrivacy")) {
                ed.putBoolean("p2_hidden_by_privacy", args["p2HiddenByPrivacy"] == true)
            }
            (args["carP1Label"] as? String)?.trim()?.takeIf { it.isNotEmpty() }?.let { ed.putString("car_p1_label", it) }
            (args["carP2Label"] as? String)?.trim()?.takeIf { it.isNotEmpty() }?.let { ed.putString("car_p2_label", it) }
            val p2LatUi = (args["parkedLatP2"] as? Number)?.toDouble()
            val p2LonUi = (args["parkedLonP2"] as? Number)?.toDouble()
            val hasPendingS2 = !prefs.getString("pending_park_body_s2", null).isNullOrBlank()
            val recentlyRelP2 = (System.currentTimeMillis() - lastLocalReleaseP2Ms) < 45_000L
            if (p2LatUi != null && p2LonUi != null && args["p2HiddenByPrivacy"] != true && !recentlyRelP2 && !hasPendingS2) {
                ed.putString("parked_lat_p2", p2LatUi.toString())
                ed.putString("parked_lon_p2", p2LonUi.toString())
                ed.putString("parked_source_p2", "remote")
                if (args.containsKey("p2LeavingSoon")) {
                    ed.putBoolean("p2_leaving_soon", args["p2LeavingSoon"] == true)
                }
            } else if (args["clearParkedP2"] == true && !hasPendingS2 && (System.currentTimeMillis() - lastLocalParkP2Ms) >= 25_000L) {
                ed.remove("parked_lat_p2").remove("parked_lon_p2").remove("parked_source_p2")
                ed.putBoolean("p2_leaving_soon", false)
            }
            handler.post { syncNativeGeofenceWithActiveParking() }
        }
        if (args["confirmLeavingSoon"] == true) {
            val reqSlot = (args["vehicleSlot"] as? Number)?.toInt()
            if (reqSlot == 1 || reqSlot == 2) {
                activeTargetVehicleSlot = reqSlot
                declaredLeavingSlot = reqSlot
            } else if (declaredLeavingSlot != 2) {
                declaredLeavingSlot = activeTargetVehicleSlot.coerceIn(1, 2)
            }
            lastLocalConfirmReleaseMs = System.currentTimeMillis()
            clearReleasedTripGuard()
            setDeclaredLeavingSlotPersisted(declaredLeavingSlot)
            recomputeDistanceToSlotIfPossible(declaredLeavingSlot)
            ed.putBoolean("p2_leaving_soon", declaredLeavingSlot == 2)
            ed.putBoolean("prompt_release", false)
            ed.remove(ScheduledReleaseEngine.ACTIVE_REL_ID_KEY)
            ed.remove(ScheduledReleaseEngine.ACTIVE_RULE_TYPE_KEY)
            ed.remove(ScheduledReleaseEngine.ACTIVE_OCC_KEY)
            cancelPromptNotification()
            clearDenyReleaseMute()
            cancelGracePeriodRearm()
            isLeavingSoonActive = true
            isBetaAutoLeavingSoon = false
            isScheduledLeavingSoon = false
            clearScheduledStageOneState()
            schedRollbackWatchdogRunnable?.let { handler.removeCallbacks(it) }
            schedRollbackWatchdogRunnable = null
            ScheduledReleaseEngine.consumeActiveWindowForManualRelease(this, prefs)
            promptShownForCurrentSession = true
            homeExitPromptShownForSession = true
            awaitingGeofenceExitBeforeTrigger2 = false
            lastSentEtaMinutes = (args["etaMinutes"] as? Number)?.toInt() ?: computeEtaMinutes(lastDistanceFromCarMeters)
            updateGeofenceApproachMonitor(triggerImmediateCheck = true)
        }
        if (args["silenceReleaseAlarm"] == true) {
            stopAlarmRingtone()
        }
        if (args["dismissReleaseNotif"] == true) {
            val hadPromptPending = prefs.getBoolean("prompt_release", false)
            ed.putBoolean("prompt_release", false)
            cancelPromptNotification()
            if (hasActiveParking()) {
                startDenyReleaseMute()
                logDeviceTrace(
                    "DEV_PROMPT_DENIED",
                    "UI_DISMISS_PROMPT",
                    mapOf(
                        "hadPrompt" to hadPromptPending,
                        "muteMin" to getTGraziaMin(),
                        "sessionLocked" to true,
                        "state" to userActivityState,
                        "distM" to (lastDistanceFromCarMeters?.toInt() ?: -1)
                    ),
                    flushNow = true
                )
            }
        }
        val forceRemoteSync = args["syncRemoteSpot"] == true

        val forced = (args["forceUserState"] as? String)?.trim()
        ed.apply()
        val assignBtMacArg = (args["assignBtMac"] as? String)?.trim()?.uppercase()?.takeIf { it.isNotEmpty() }
        if (assignBtMacArg != null) {
            val assignSlotArg = ((args["assignBtSlot"] as? Number)?.toInt() ?: 1).let { if (it == 2) 2 else 1 }
            val assignNameArg = (args["assignBtName"] as? String)?.trim()
            handleSaveBtAction(assignBtMacArg, assignNameArg, slot = assignSlotArg)
            return buildSnapshotMap()
        }
        (args["connectedCarBtMac"] as? String)?.trim()?.uppercase()?.takeIf { it.isNotEmpty() }?.let { bleMac ->
            val bSlot = resolveCarBtSlotForMac(bleMac)
            if (bSlot == 1 || bSlot == 2) connectedCarBtSlot = bSlot
        }
        if (args["cancelLeavingSoon"] == true) {
            handler.post {
                isLeavingSoonActive = false
                declaredLeavingSlot = 0
                activeTargetVehicleSlot = 1
                setDeclaredLeavingSlotPersisted(0)
                if (userActivityState != STATE_IN_CAR && getPersistedTripReleasedSlot() == 0) setLastDrivenVehicleSlot(0)
                prefs.edit().putBoolean("p2_leaving_soon", false).apply()
                isBetaAutoLeavingSoon = false
                isScheduledLeavingSoon = false
                clearScheduledStageOneState()
                ScheduledReleaseEngine.cancelActiveWindowForToday(this, prefs)
                schedRollbackWatchdogRunnable?.let { handler.removeCallbacks(it) }
                schedRollbackWatchdogRunnable = null
                resetBetaApproachState()
                lastSentEtaMinutes = -1
                passedThroughStall = false
                awaitingGeofenceExitBeforeTrigger2 = false
                promptShownForCurrentSession = true
                prefs.edit()
                    .putBoolean("prompt_release", false)
                    .remove(ScheduledReleaseEngine.ACTIVE_REL_ID_KEY)
                    .remove(ScheduledReleaseEngine.ACTIVE_RULE_TYPE_KEY)
                    .remove(ScheduledReleaseEngine.ACTIVE_OCC_KEY)
                    .apply()
                cancelPromptNotification()
                if (hasActiveParking()) {
                    startDenyReleaseMute()
                }
                if (userActivityState == STATE_MOVING && !isOnFixedWifi() && hasActiveParking()) {
                    updateGeofenceApproachMonitor(triggerImmediateCheck = false)
                }
                persistAndBroadcastState(forceNotification = false)
            }
        }
        /* SCHED_POST_APPLY_V940 */
        if (args["rescheduleScheduledRules"] == true || args["clearParking"] == true || (args.containsKey("parkedLat") && args.containsKey("parkedLon"))) {
            ScheduledReleaseEngine.reconcileAndSchedule(this, prefs)
            handler.post { onScheduledStateChanged() }
        }

        registerStepSensors()
        if (forceRemoteSync) syncRemoteActiveParkingIfNeeded(force = true)
        syncNativeGeofenceWithActiveParking()

        if (triggerBleDisconnect) {
            isCarBtConnected = false
            btDeniedUntilDisconnect = false
            onCarBluetoothDisconnected()
            return buildSnapshotMap()
        }
        if (triggerBleConnect) {
            isCarBtConnected = true
            btDeniedUntilDisconnect = false
            if (connectedCarBtSlot != 1 && connectedCarBtSlot != 2) {
                connectedCarBtSlot = when {
                    !prefs.getString("car_bt_mac_p1", null).isNullOrBlank() || !prefs.getString("car_bt_mac", null).isNullOrBlank() -> 1
                    !prefs.getString("car_bt_mac_p2", null).isNullOrBlank() -> 2
                    else -> 1
                }
            }
            onCarBluetoothConnected()
            if (isOnFixedWifi()) persistAndBroadcastState(forceNotification = false)
            return buildSnapshotMap()
        }

        if (forced == STATE_IN_CAR) {
            anchoredStationaryState = null
            gpsRestingAfterAnalysis = true
            stopNoStepGpsWindow()
            stopParkingCaptureSession()
            stopDepartureCountdown(clearNotif = true)
            inCarDepartureConfirmedForSession = true
            if (isDeviceCharging) {
                chargingIgnoredUntilUnplug = true
                chargingSessionHandled = true
            }
            updateDynamicAccelerometerRegistration(shouldListen = false)
            userActivityState = STATE_IN_CAR
            startPassiveInCarLocation()
            persistAndBroadcastState(forceNotification = true)
        } else if (forced == STATE_AT_HOME || forced == STATE_AT_WORK) {
            anchoredStationaryState = forced
            evaluateConnectedWifiState()
        } else {
            evaluateConnectedWifiState()
        }
        if (args.containsKey("hasParked") || args["clearParking"] == true) {
            persistAndBroadcastState(forceNotification = true)
        } else if (args.containsKey("tCountdownSec") || args.containsKey("dSgancioM") || args.containsKey("tGraziaMin") || args.containsKey("kRetroProiezioneParcheggio") || args.containsKey("vMinRipartenzaKmh") || args.containsKey("nMisureRipartenza") || args.containsKey("dMinRipartenzaM") || args.containsKey("nPassi")) {
            persistAndBroadcastState(forceNotification = false)
        }
        return buildSnapshotMap()
    }

    private fun getTGpsNoStepSec(): Int {
        if (noStepGpsCycleCount >= 1) return NO_STEP_GPS_WINDOW_CONFIRM_CYCLE_SEC
        return if (hasActiveParking()) {
            NO_STEP_GPS_WINDOW_ACTIVE_PARKING_SEC
        } else {
            NO_STEP_GPS_WINDOW_DEFAULT_SEC
        }
    }
    private fun getGeofenceRadiusMeters(): Float = prefs.getInt("geofence_radius_m", 100).coerceIn(20, 2000).toFloat()
    private fun getNPassi(): Int = prefs.getInt("n_passi", 50).coerceIn(5, 500)
    private fun getT0PassiSec(): Int = prefs.getInt("t0_passi_sec", 30).coerceIn(5, 300)
    private fun getDeltaGpsMeters(): Float = prefs.getInt("delta_gps_m", 150).coerceIn(50, 500).toFloat()
    private fun getTGraziaMin(): Int = prefs.getInt("t_grazia_min", 5).coerceIn(1, 60)
    private fun getTCountdownSec(): Int = prefs.getInt("t_countdown_sec", 30).coerceIn(5, 120)
    private fun getDTCountdownMin(): Int = prefs.getInt("dt_countdown_min", 5).coerceIn(1, 60)
    private fun getDSgancioM(): Int = prefs.getInt("d_sgancio_m", 80).coerceIn(40, 300)
    private fun getNotifText(key: String, field: String, fallback: String): String {
        val v = prefs.getString("notif_${key}_${field}", null)?.trim()
        return if (!v.isNullOrEmpty()) v else fallback
    }

    private fun getVMinRipartenzaKmh(): Float {
        return try {
            prefs.getFloat("v_min_ripartenza_kmh", 10.0f).coerceIn(6.0f, 25.0f)
        } catch (_: Exception) {
            10.0f
        }
    }
    private fun getNMisureRipartenza(): Int = prefs.getInt("n_misure_ripartenza", 3).coerceIn(2, 8)
    private fun getDMinRipartenzaM(): Int = prefs.getInt("d_min_ripartenza_m", 25).coerceIn(10, 100)
    private fun getRProssimitaStalloM(): Int = prefs.getInt("r_prossimita_stallo_m", 30).coerceIn(10, 80)
    private fun getTImbarcoAutoSec(): Int = prefs.getInt("t_imbarco_auto_sec", 180).coerceIn(30, 600)

    private var lastPostParkMoratoriumLogMs: Long = 0L

    private fun getLastAutoParkedAtMs(): Long {
        return maxOf(lastLocalParkP1Ms, lastLocalParkP2Ms, prefs.getLong("last_auto_parked_at_ms", 0L))
    }

    private fun getPostParkGpsMoratoriumRemainingSec(nowMs: Long = System.currentTimeMillis()): Int {
        if (!hasActiveParking()) return 0
        if (isCarBtConnected || isLeavingSoonActive) return 0
        val lastParkMs = getLastAutoParkedAtMs()
        if (lastParkMs <= 0L || nowMs < lastParkMs) return 0
        val elapsedMs = nowMs - lastParkMs
        val moratoriumMs = getTImbarcoAutoSec() * 1000L
        if (elapsedMs >= moratoriumMs) return 0
        return (((moratoriumMs - elapsedMs) + 999L) / 1000L).toInt()
    }

    private fun clearCabinBoardingWindow(consumeStillSession: Boolean = false) {
        cabinBoardingArmedUntilMs = 0L
        cabinBoardingSlot = 0
        if (consumeStillSession) {
            cabinBoardingConsumedForStillSession = true
        } else {
            cabinBoardingArmedInCurrentStill = false
            cabinBoardingConsumedForStillSession = false
        }
    }

    private fun armCabinBoardingWindow(slotHint: Int = 0) {
        if (!hasActiveParking() || isOnFixedWifi() || userActivityState == STATE_IN_CAR) return
        if (isGpsInCarBlockedByRecentDeny()) return
        val nowMs = System.currentTimeMillis()
        val windowSec = getTImbarcoAutoSec()
        if (slotHint == 1 || slotHint == 2) {
            cabinBoardingSlot = slotHint
        }
        if (isWalking || userActivityState == STATE_MOVING) {
            cabinBoardingArmedInCurrentStill = false
            cabinBoardingConsumedForStillSession = false
            cabinBoardingArmedUntilMs = nowMs + (windowSec * 1000L)
        } else if (!cabinBoardingArmedInCurrentStill && !cabinBoardingConsumedForStillSession) {
            cabinBoardingArmedInCurrentStill = true
            cabinBoardingArmedUntilMs = nowMs + (windowSec * 1000L)
            if (gpsHighAccuracyActive && userActivityState == STATE_STILL) {
                gpsWindowRemainingSec = max(gpsWindowRemainingSec, windowSec)
            }
        }
    }

    private fun isCabinBoardingWindowActive(nowMs: Long = System.currentTimeMillis()): Boolean {
        if (!hasActiveParking() || isOnFixedWifi() || userActivityState == STATE_IN_CAR) return false
        if (isGpsInCarBlockedByRecentDeny()) return false
        if (nowMs < cabinBoardingArmedUntilMs) return true
        if (isLeavingSoonActive && !cabinBoardingConsumedForStillSession && !cabinBoardingArmedInCurrentStill) {
            val d = lastDistanceFromCarMeters
            if (d != null && d <= max(getGeofenceRadiusMeters(), getRProssimitaStalloM().toFloat() + 25f)) {
                cabinBoardingArmedInCurrentStill = true
                cabinBoardingArmedUntilMs = nowMs + (getTImbarcoAutoSec() * 1000L)
                return true
            }
        }
        return false
    }

    private fun getKRetroProiezioneParcheggio(): Float {
        return try {
            prefs.getFloat("k_retro_proiezione_parcheggio", 1.0f).coerceIn(0.0f, 2.5f)
        } catch (_: Exception) {
            1.0f
        }
    }
    private fun isAutoShareEnabled(): Boolean = prefs.getBoolean("auto_share_enabled", true)

    private fun readRawChargingStatus(intent: Intent?): Boolean {
        val batt = if (intent?.action == Intent.ACTION_BATTERY_CHANGED) {
            intent
        } else {
            try { registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED)) } catch (_: Exception) { null }
        }
        if (batt == null) {
            return when (intent?.action) {
                Intent.ACTION_POWER_CONNECTED -> true
                Intent.ACTION_POWER_DISCONNECTED -> false
                else -> isDeviceCharging
            }
        }
        val plugged = batt.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0)
        return (plugged and (BatteryManager.BATTERY_PLUGGED_AC or
            BatteryManager.BATTERY_PLUGGED_USB or
            BatteryManager.BATTERY_PLUGGED_WIRELESS or 8)) != 0
    }

    private fun checkInitialPowerState() {
        val raw = readRawChargingStatus(null)
        isDeviceCharging = raw
        if (raw) {
            val startAtFixedPlace = isOnFixedWifi() ||
                userActivityState == STATE_AT_HOME ||
                userActivityState == STATE_AT_WORK
            if (startAtFixedPlace) {
                chargingIgnoredUntilUnplug = true
                chargingSessionHandled = true
            }
        }
    }

    private fun handleBatteryOrPowerIntent(intent: Intent) {
        val rawCharging = if (intent.action == Intent.ACTION_POWER_DISCONNECTED) {
            false
        } else if (intent.action == Intent.ACTION_POWER_CONNECTED) {
            true
        } else {
            readRawChargingStatus(intent)
        }

        if (rawCharging) {
            powerUnplugDebounceRunnable?.let {
                handler.removeCallbacks(it)
                powerUnplugDebounceRunnable = null
                if (activeCaptureChannel == "CHARGING_UNPLUG") {
                    stopParkingCaptureSession()
                }
            }
            val wasChargingBefore = isDeviceCharging
            isDeviceCharging = true

            if (!wasChargingBefore) {
                chargingSessionHandled = false
                deferredChargingCheckRunnable?.let { handler.removeCallbacks(it); deferredChargingCheckRunnable = null }
                if (isOnFixedWifi() || isAnchoredWithoutFixedWifi() || !isChargingDetectionAllowedForContext()) {
                    chargingIgnoredUntilUnplug = true
                    chargingSessionHandled = true
                } else if (isWalking) {
                    chargingIgnoredUntilUnplug = false
                    chargingPlugStepsBaseline = sessionSteps
                    deferredChargingCheckRunnable = Runnable {
                        deferredChargingCheckRunnable = null
                        if (!isDeviceCharging || chargingSessionHandled) return@Runnable
                        if (isOnFixedWifi() || isAnchoredWithoutFixedWifi()) {
                            chargingIgnoredUntilUnplug = true
                            chargingSessionHandled = true
                            return@Runnable
                        }
                        val stepsSincePlug = sessionSteps - chargingPlugStepsBaseline
                        if (stepsSincePlug >= 6 && currentSpeedKmh < 12.0f) {
                            chargingIgnoredUntilUnplug = true
                            chargingSessionHandled = true
                            persistAndBroadcastState(forceNotification = false)
                        } else {
                            chargingIgnoredUntilUnplug = false
                            chargingSessionHandled = true
                            lastInCarDenyMs = 0L
                            enterInCarWithDepartureCountdown(source = "charging")
                        }
                    }
                    handler.postDelayed(deferredChargingCheckRunnable!!, 6_800L)
                } else {
                    chargingIgnoredUntilUnplug = false
                    lastInCarDenyMs = 0L
                }
            }

            if (!isOnFixedWifi() && !chargingIgnoredUntilUnplug && !chargingSessionHandled && !isWalking && !isAnchoredWithoutFixedWifi() && deferredChargingCheckRunnable == null) {
                chargingSessionHandled = true
                enterInCarWithDepartureCountdown(source = "charging")
            } else {
                if (gpsHighAccuracyActive) {
                    stopNoStepGpsWindow()
                }
                persistAndBroadcastState(forceNotification = false)
            }
        } else {
            deferredChargingCheckRunnable?.let { handler.removeCallbacks(it); deferredChargingCheckRunnable = null }
            if (!isDeviceCharging && powerUnplugDebounceRunnable == null) return
            if (powerUnplugDebounceRunnable == null) {
                if (userActivityState == STATE_IN_CAR && inCarDepartureConfirmedForSession && !(isCarBtConnected && !btDeniedUntilDisconnect)) {
                    startCableUnplugCandidateCapture()
                }
                powerUnplugDebounceRunnable = Runnable {
                    powerUnplugDebounceRunnable = null
                    if (!readRawChargingStatus(null)) {
                        isDeviceCharging = false
                        chargingIgnoredUntilUnplug = false
                        chargingSessionHandled = false
                        onCarPowerDisconnected()
                    } else if (activeCaptureChannel == "CHARGING_UNPLUG") {
                        stopParkingCaptureSession()
                    }
                }
                handler.postDelayed(powerUnplugDebounceRunnable!!, 8_000L)
            }
        }
    }

    private var departureAlertWakeLock: android.os.PowerManager.WakeLock? = null
    @Volatile private var releaseFlushInFlight: Boolean = false

    private var urgentAlertMediaPlayer: android.media.MediaPlayer? = null
    private var urgentAlertFocusReq: android.media.AudioFocusRequest? = null
    private var urgentDelayedStartRunnable: Runnable? = null
    @Volatile private var isSyncingSchedPinWallClock: Boolean = false

    private fun checkWallClockScheduledWindowExpiry() {
        if (isSyncingSchedPinWallClock || isLeavingSoonActive || departureCountdownRemainingSec > 0) return
        if (isScheduledWindowPinActive && schedActiveWindowEndMs > 0L && System.currentTimeMillis() >= schedActiveWindowEndMs) {
            isSyncingSchedPinWallClock = true
            try {
                syncScheduledWindowEmptyPin()
            } finally {
                isSyncingSchedPinWallClock = false
            }
        }
    }

    private fun getSystemVibrator(): android.os.Vibrator? {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? android.os.VibratorManager)?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Context.VIBRATOR_SERVICE) as? android.os.Vibrator
            }
        } catch (_: Exception) { null }
    }

    private fun triggerStrongUrgentVibration() {
        try {
            val vib = getSystemVibrator() ?: return
            if (!vib.hasVibrator()) return
            val timings = longArrayOf(0L, 480L, 130L, 480L, 130L, 480L, 150L, 800L)
            val amps = intArrayOf(0, 255, 0, 255, 0, 255, 0, 255)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                val effect = if (vib.hasAmplitudeControl()) {
                    android.os.VibrationEffect.createWaveform(timings, amps, -1)
                } else {
                    android.os.VibrationEffect.createWaveform(timings, -1)
                }
                val vAttrs = android.os.VibrationAttributes.Builder()
                    .setUsage(android.os.VibrationAttributes.USAGE_ALARM)
                    .build()
                vib.vibrate(effect, vAttrs)
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val effect = if (vib.hasAmplitudeControl()) {
                    android.os.VibrationEffect.createWaveform(timings, amps, -1)
                } else {
                    android.os.VibrationEffect.createWaveform(timings, -1)
                }
                @Suppress("DEPRECATION")
                val aAttrs = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                @Suppress("DEPRECATION")
                vib.vibrate(effect, aAttrs)
            } else {
                @Suppress("DEPRECATION")
                vib.vibrate(timings, -1)
            }
        } catch (_: Exception) {}
    }

    private fun cancelStrongVibration() {
        try { getSystemVibrator()?.cancel() } catch (_: Exception) {}
    }

    private fun buildUrgentAudioAttributes(): AudioAttributes {
        val am = getSystemService(Context.AUDIO_SERVICE) as? android.media.AudioManager
        val alarmVol = try { am?.getStreamVolume(android.media.AudioManager.STREAM_ALARM) ?: 1 } catch (_: Exception) { 1 }
        val notifVol = try { am?.getStreamVolume(android.media.AudioManager.STREAM_NOTIFICATION) ?: 0 } catch (_: Exception) { 0 }
        val usage = if (alarmVol > 0 || notifVol <= 0) {
            AudioAttributes.USAGE_ALARM
        } else {
            AudioAttributes.USAGE_NOTIFICATION
        }
        return AudioAttributes.Builder()
            .setUsage(usage)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
    }

    private fun launchUrgentRawMediaPlayerNow(playDurationMs: Long) {
        try {
            val attrs = buildUrgentAudioAttributes()
            val am = getSystemService(Context.AUDIO_SERVICE) as? android.media.AudioManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && am != null) {
                val req = android.media.AudioFocusRequest.Builder(android.media.AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                    .setAudioAttributes(attrs)
                    .build()
                am.requestAudioFocus(req)
                urgentAlertFocusReq = req
            }
            val afd = resources.openRawResourceFd(R.raw.parknow_urgent_ping) ?: return
            val mp = android.media.MediaPlayer()
            mp.setAudioAttributes(attrs)
            mp.setDataSource(afd.fileDescriptor, afd.startOffset, afd.length)
            afd.close()
            mp.isLooping = playDurationMs > 2_200L
            mp.prepare()
            mp.start()
            urgentAlertMediaPlayer = mp
            ringtoneStopRunnable?.let { handler.removeCallbacks(it) }
            ringtoneStopRunnable = Runnable { stopAlarmRingtone() }
            handler.postDelayed(ringtoneStopRunnable!!, playDurationMs)
        } catch (_: Exception) {}
    }

    private fun startUrgentAlertSound(totalDurationMs: Long, isDepartureCountdown: Boolean) {
        stopAlarmRingtone()
        triggerStrongUrgentVibration()
        if (isAppInForeground) {
            launchUrgentRawMediaPlayerNow(totalDurationMs)
            return
        }
        val checkRun = Runnable {
            if (isDepartureCountdown && departureCountdownRemainingSec <= 0) return@Runnable
            if (isAppInForeground) {
                launchUrgentRawMediaPlayerNow(totalDurationMs)
            } else {
                val secondPhase = Runnable {
                    if (isDepartureCountdown && departureCountdownRemainingSec <= 0) return@Runnable
                    launchUrgentRawMediaPlayerNow((totalDurationMs - 1_750L).coerceAtLeast(2_000L))
                }
                urgentDelayedStartRunnable = secondPhase
                handler.postDelayed(secondPhase, 1_750L)
            }
        }
        handler.postDelayed({ if (urgentDelayedStartRunnable != null) triggerStrongUrgentVibration() }, 95L)
        urgentDelayedStartRunnable = checkRun
        handler.postDelayed(checkRun, 240L)
    }

    private fun buildServiceTtsAudioAttrs(): android.media.AudioAttributes {
        return android.media.AudioAttributes.Builder()
            .setUsage(android.media.AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
            .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SPEECH)
            .build()
    }

    private fun requestServiceTtsAudioFocus(
        attrs: android.media.AudioAttributes,
        holdMs: Long
    ) {
        try {
            abandonTtsFocusRunnable?.let {
                handler.removeCallbacks(it)
                abandonTtsFocusRunnable = null
            }
            val am = getSystemService(Context.AUDIO_SERVICE)
                as? android.media.AudioManager ?: return
            if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
                abandonServiceTtsAudioFocus()
                val focusListener =
                    android.media.AudioManager.OnAudioFocusChangeListener { _ -> }
                val req = android.media.AudioFocusRequest.Builder(
                    android.media.AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK
                )
                    .setAudioAttributes(attrs)
                    .setOnAudioFocusChangeListener(focusListener)
                    .build()
                activeTtsFocusReq = req
                am.requestAudioFocus(req)
            } else {
                @Suppress("DEPRECATION")
                am.requestAudioFocus(
                    null,
                    android.media.AudioManager.STREAM_MUSIC,
                    android.media.AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK
                )
            }
            val relRun = Runnable {
                abandonTtsFocusRunnable = null
                abandonServiceTtsAudioFocus()
            }
            abandonTtsFocusRunnable = relRun
            handler.postDelayed(relRun, holdMs)
        } catch (_: Exception) {}
    }

    private fun abandonServiceTtsAudioFocus() {
        try {
            abandonTtsFocusRunnable?.let {
                handler.removeCallbacks(it)
                abandonTtsFocusRunnable = null
            }
            val am = getSystemService(Context.AUDIO_SERVICE)
                as? android.media.AudioManager ?: return
            if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
                val req = activeTtsFocusReq as? android.media.AudioFocusRequest
                activeTtsFocusReq = null
                if (req != null) am.abandonAudioFocusRequest(req)
            } else {
                @Suppress("DEPRECATION")
                am.abandonAudioFocus(null)
            }
        } catch (_: Exception) {}
    }

    private fun dispatchServiceTtsPhrase(phrase: String) {
        val tts = serviceTts ?: return
        val audioAttrs = buildServiceTtsAudioAttrs()
        try {
            tts.setAudioAttributes(audioAttrs)
        } catch (_: Exception) {}
        val holdMs = (phrase.length * 80L + 1500L).coerceIn(3000L, 10_000L)
        requestServiceTtsAudioFocus(audioAttrs, holdMs)
        val uttId = "parkadvisor_cd_${System.currentTimeMillis()}"
        val res = try {
            tts.speak(phrase, TextToSpeech.QUEUE_FLUSH, null, uttId)
        } catch (e: Exception) {
            abandonServiceTtsAudioFocus()
            logDeviceTrace(
                "DEV_TTS_EVENT",
                "SPEAK_EXC",
                mapOf("err" to (e.message ?: "err"), "btConn" to isCarBtConnected)
            )
            TextToSpeech.ERROR
        }
        if (res == TextToSpeech.ERROR) {
            abandonServiceTtsAudioFocus()
            logDeviceTrace(
                "DEV_TTS_EVENT",
                "SPEAK_ERR",
                mapOf(
                    "btConn" to isCarBtConnected,
                    "slot" to connectedCarBtSlot,
                    "src" to departureTriggerSource
                )
            )
        } else {
            logDeviceTrace(
                "DEV_TTS_EVENT",
                "SPEAK_OK",
                mapOf(
                    "btConn" to isCarBtConnected,
                    "slot" to connectedCarBtSlot,
                    "src" to departureTriggerSource
                )
            )
        }
    }

    private fun warmUpServiceTts() {
        if (serviceTts != null) return
        serviceTtsReady = false
        val audioAttrs = buildServiceTtsAudioAttrs()
        serviceTts = TextToSpeech(applicationContext) { status ->
            if (status == TextToSpeech.SUCCESS) {
                val langRes = serviceTts?.setLanguage(java.util.Locale.ITALIAN)
                if (langRes == TextToSpeech.LANG_MISSING_DATA ||
                    langRes == TextToSpeech.LANG_NOT_SUPPORTED
                ) {
                    serviceTts?.setLanguage(java.util.Locale.getDefault())
                }
                try {
                    serviceTts?.setAudioAttributes(audioAttrs)
                } catch (_: Exception) {}
                serviceTtsReady = true
                val queued = pendingServiceTtsText
                val queuedAt = pendingServiceTtsQueuedElapsedMs
                pendingServiceTtsText = null
                pendingServiceTtsQueuedElapsedMs = 0L
                val stillFresh = queuedAt > 0L &&
                    (SystemClock.elapsedRealtime() - queuedAt) <= 8_000L
                if (!queued.isNullOrEmpty() &&
                    (departureCountdownRemainingSec > 0 || stillFresh)
                ) {
                    dispatchServiceTtsPhrase(queued)
                }
            } else {
                serviceTtsReady = false
                pendingServiceTtsText = null
                pendingServiceTtsQueuedElapsedMs = 0L
                logDeviceTrace(
                    "DEV_TTS_EVENT",
                    "INIT_ERR",
                    mapOf("status" to status, "btConn" to isCarBtConnected)
                )
            }
        }
    }

    private fun buildDepartureVoicePhrase(
        userLvl: Int,
        slot: Int,
        countdownSec: Int,
        willAutoRelease: Boolean
    ): String {
        fun cleanSpeech(raw: String): String {
            return raw
                .replace(
                    Regex("\\{sec\\}\\s*s\\b", RegexOption.IGNORE_CASE),
                    "$countdownSec secondi"
                )
                .replace("{sec}", "$countdownSec")
                .replace("•", ". ")
                .replace("·", ". ")
                .replace("|", ". ")
                .replace(Regex("\\s+"), " ")
                .trim()
                .trimEnd('.', ',', ';', ':')
        }
        val validSlot = if (slot == 2) 2 else 1
        val rawCar = if (validSlot == 2) {
            prefs.getString("car_p2_label", null)
        } else {
            prefs.getString("car_p1_label", null)
        }
        val defCar = if (validSlot == 2) "Auto 2" else "Auto 1"
        val spokenCar = cleanCarDisplayLabel(rawCar, defCar)
            .replace(Regex("\\s*\\(P[12]\\)\\s*", RegexOption.IGNORE_CASE), " ")
            .replace(Regex("\\s+"), " ")
            .trim()
            .ifEmpty { defCar }
        val isCustomSingleCar = !spokenCar.equals("Auto 1", ignoreCase = true) &&
            !spokenCar.equals("Auto P1", ignoreCase = true)
        val includeCar = willAutoRelease &&
            (hasSecondaryCarConfigured() || isCustomSingleCar)

        val rawTitle = getNotifText(
            "departure_countdown",
            "title",
            "Il sistema ha rilevato la ripartenza"
        )
        val baseTitle = cleanSpeech(rawTitle)
            .ifEmpty { "Il sistema ha rilevato la ripartenza" }
        val head = if (includeCar && !baseTitle.contains(spokenCar, ignoreCase = true)) {
            "$baseTitle con $spokenCar"
        } else {
            baseTitle
        }

        if (userLvl == 2) {
            return "$head. Vuoi condividere il parcheggio?"
        }
        if (!willAutoRelease) {
            return "$head. Conferma ingresso in auto tra $countdownSec secondi. Premi nega se non sei in auto."
        }
        if (countdownSec <= 8) {
            return "$head. Condivisione tra $countdownSec secondi."
        }
        val rawBody = getNotifText(
            "departure_countdown",
            "body",
            "Conferma automatica tra {sec}s • Premi NEGA se non sei in auto."
        )
        val bodySpeech = cleanSpeech(rawBody)
        return if (bodySpeech.isNotEmpty()) "$head. $bodySpeech." else head
    }

    private fun speakServiceAnnouncement(text: String) {
        val clean = text.trim()
        if (clean.isEmpty()) return
        if (serviceTts == null) {
            pendingServiceTtsText = clean
            pendingServiceTtsQueuedElapsedMs = SystemClock.elapsedRealtime()
            warmUpServiceTts()
            return
        }
        if (serviceTtsReady) {
            dispatchServiceTtsPhrase(clean)
        } else {
            pendingServiceTtsText = clean
            pendingServiceTtsQueuedElapsedMs = SystemClock.elapsedRealtime()
        }
    }

    private fun wakeScreenForDepartureAlert() {
        triggerStrongUrgentVibration()
        if (isAppInForeground) return
        try {
            val prevWl = departureAlertWakeLock
            departureAlertWakeLock = null
            if (prevWl != null && prevWl.isHeld) prevWl.release()
            val pm = getSystemService(Context.POWER_SERVICE) as? android.os.PowerManager ?: return
            @Suppress("DEPRECATION")
            val wl = pm.newWakeLock(
                android.os.PowerManager.SCREEN_BRIGHT_WAKE_LOCK or
                    android.os.PowerManager.ACQUIRE_CAUSES_WAKEUP or
                    android.os.PowerManager.ON_AFTER_RELEASE,
                "parknow:departure_alert_wl"
            )
            wl.setReferenceCounted(false)
            wl.acquire(8_000L)
            departureAlertWakeLock = wl
        } catch (_: Exception) {}
    }

    private fun releaseDepartureWakeLock() {
        stopAlarmRingtone()
        try {
            val wl = departureAlertWakeLock
            departureAlertWakeLock = null
            if (wl != null && wl.isHeld) wl.release()
        } catch (_: Exception) {}
    }

    private fun acquireDepartureCountdownWakeLock(durationMs: Long) {
        try {
            releaseDepartureCountdownWakeLock()
            val pm = getSystemService(Context.POWER_SERVICE) as? android.os.PowerManager ?: return
            val wl = pm.newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "parknow:departure_countdown_cpu_wl")
            wl.setReferenceCounted(false)
            wl.acquire(durationMs.coerceIn(10_000L, 180_000L))
            departureCountdownWakeLock = wl
        } catch (_: Exception) {}
    }

    private fun releaseDepartureCountdownWakeLock() {
        try {
            val wl = departureCountdownWakeLock
            departureCountdownWakeLock = null
            if (wl != null && wl.isHeld) wl.release()
        } catch (_: Exception) {}
    }

    private fun getRecentVehicleSpeedKmh(): Float {
        val nowNs = SystemClock.elapsedRealtimeNanos()
        var best = 0f
        listOf(lastPassiveCarLocation, lastKnownUserLocation).forEach { loc ->
            if (loc != null && (nowNs - loc.elapsedRealtimeNanos) <= 15_000_000_000L) {
                if (loc.hasSpeed()) {
                    val kmh = loc.speed * 3.6f
                    if (kmh.isFinite() && kmh > best) best = kmh
                }
            }
        }
        val lastLoc = lastKnownUserLocation
        if (lastLoc != null && (nowNs - lastLoc.elapsedRealtimeNanos) <= 15_000_000_000L && currentSpeedKmh.isFinite() && currentSpeedKmh > best) {
            best = currentSpeedKmh
        }
        return best
    }

    private fun logDeviceTrace(eventType: String, triggerSource: String, meta: Map<String, Any?> = emptyMap(), flushNow: Boolean = false) {
        try {
            val metaObj = JSONObject()
            for ((k, v) in meta) {
                val safeV = when (v) {
                    null -> JSONObject.NULL
                    is Float -> if (v.isNaN() || v.isInfinite()) 0.0 else (kotlin.math.round(v * 10.0) / 10.0)
                    is Double -> if (v.isNaN() || v.isInfinite()) 0.0 else (kotlin.math.round(v * 10.0) / 10.0)
                    else -> v
                }
                metaObj.put(k, safeV)
            }
            var shouldFlush = flushNow
            synchronized(deviceTraceLock) {
                if (deviceTraceBuffer.isEmpty()) {
                    val saved = prefs.getString("device_trace_queue", null)
                    if (!saved.isNullOrBlank()) {
                        try {
                            val arr = org.json.JSONArray(saved)
                            for (i in 0 until arr.length()) {
                                arr.optJSONObject(i)?.let {
                                    deviceTraceBuffer.add(it)
                                    val t = it.optLong("tsMs", 0L)
                                    if (t > lastDeviceTraceTsMs) lastDeviceTraceTsMs = t
                                }
                            }
                        } catch (_: Exception) {}
                    }
                }
                val nowMs = System.currentTimeMillis()
                val monoTs = maxOf(nowMs, lastDeviceTraceTsMs + 1L)
                lastDeviceTraceTsMs = monoTs
                val item = JSONObject().apply {
                    put("eventType", eventType)
                    put("triggerSource", triggerSource)
                    put("tsMs", monoTs)
                    put("meta", metaObj)
                }
                deviceTraceBuffer.add(item)
                while (deviceTraceBuffer.size > 80) {
                    deviceTraceBuffer.removeAt(0)
                }
                val arrOut = org.json.JSONArray()
                deviceTraceBuffer.forEach { arrOut.put(it) }
                prefs.edit().putString("device_trace_queue", arrOut.toString()).apply()
                if (deviceTraceBuffer.size >= 12) shouldFlush = true
            }
            if (shouldFlush) flushDeviceTraceBuffer(force = flushNow)
        } catch (_: Exception) {}
    }

    private fun flushDeviceTraceBuffer(force: Boolean = false) {
        val now = System.currentTimeMillis()
        if (deviceTraceFlushInFlight) {
            if (force) deviceTraceFlushPending = true
            return
        }
        if (!force && (now - lastDeviceTraceFlushMs) < 8_000L) return
        val uid = prefs.getString("user_id", null)?.trim()?.takeIf { it.isNotEmpty() }
            ?: prefs.getString("flutter.user_id", null)?.trim()?.takeIf { it.isNotEmpty() }
            ?: return
        val batch: List<JSONObject> = synchronized(deviceTraceLock) {
            if (deviceTraceBuffer.isEmpty()) {
                val saved = prefs.getString("device_trace_queue", null)
                if (!saved.isNullOrBlank()) {
                    try {
                        val arr = org.json.JSONArray(saved)
                        for (i in 0 until arr.length()) {
                            arr.optJSONObject(i)?.let { deviceTraceBuffer.add(it) }
                        }
                    } catch (_: Exception) {}
                }
            }
            if (deviceTraceBuffer.isEmpty()) {
                deviceTraceFlushPending = false
                return
            }
            val copy = deviceTraceBuffer.take(40)
            repeat(copy.size) { deviceTraceBuffer.removeAt(0) }
            if (deviceTraceBuffer.isEmpty()) deviceTraceFlushPending = false
            val arrRem = org.json.JSONArray()
            deviceTraceBuffer.forEach { arrRem.put(it) }
            prefs.edit().putString("device_trace_queue", arrRem.toString()).apply()
            copy
        }
        deviceTraceFlushInFlight = true
        lastDeviceTraceFlushMs = now
        Thread {
            var ok = false
            try {
                val eventsArr = org.json.JSONArray()
                batch.forEach { eventsArr.put(it) }
                val payload = JSONObject().apply {
                    put("userId", uid)
                    put("events", eventsArr)
                }.toString()
                val conn = (URL("https://parknow-api.onrender.com/api/telemetry/device-trace").openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 7000
                    readTimeout = 7000
                    setRequestProperty("Content-Type", "application/json")
                    doOutput = true
                }
                conn.outputStream.use { it.write(payload.toByteArray()) }
                val code = conn.responseCode
                conn.disconnect()
                ok = code in 200..299
            } catch (_: Exception) {
                ok = false
            } finally {
                var rerun = false
                synchronized(deviceTraceLock) {
                    if (!ok) {
                        val restored = (batch + deviceTraceBuffer).takeLast(80)
                        deviceTraceBuffer.clear()
                        deviceTraceBuffer.addAll(restored)
                        val arrOut = org.json.JSONArray()
                        deviceTraceBuffer.forEach { arrOut.put(it) }
                        prefs.edit().putString("device_trace_queue", arrOut.toString()).apply()
                    } else if (deviceTraceFlushPending && deviceTraceBuffer.isNotEmpty()) {
                        rerun = true
                    }
                    deviceTraceFlushPending = false
                }
                deviceTraceFlushInFlight = false
                if (rerun) {
                    handler.postDelayed({ flushDeviceTraceBuffer(force = true) }, 400L)
                }
            }
        }.start()
    }

    private fun notifyServerCountdownPreRelease(
        start: Boolean,
        slot: Int,
        seq: Long,
        countdownSec: Int = 10,
        source: String = "",
        reason: String = ""
    ) {
        val uid = resolveActiveUserId()
        if (uid.isBlank() || slot !in 1..2) return
        if (start && outCasaMonitorActive) {
            stopOutCasaApproachMonitor(cancelRemoteApproaching = false)
        }
        val endpoint = if (start) {
            "https://parknow-api.onrender.com/api/parking/countdown-start"
        } else {
            "https://parknow-api.onrender.com/api/parking/countdown-cancel"
        }
        val payload = JSONObject().apply {
            put("userId", uid)
            put("vehicleSlot", slot)
            put("clientSeq", seq)
            if (start) {
                put("countdownSec", countdownSec)
                put("triggerSource", source.ifEmpty { "GPS" }.uppercase())
            } else {
                put("reason", reason.ifEmpty { "STOP" })
            }
        }.toString()
        Thread {
            try {
                val conn = (URL(endpoint).openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    setRequestProperty("Content-Type", "application/json")
                    doOutput = true
                    connectTimeout = 5000
                    readTimeout = 5000
                }
                conn.outputStream.use { it.write(payload.toByteArray(Charsets.UTF_8)) }
                conn.responseCode
                conn.disconnect()
            } catch (_: Exception) {}
        }.start()
    }

    private var gpsCountdownSteps: Int = 0
    private var preCountdownPedSteps6s: Int = 0
    private var inCarSessionSource: String = ""
    private var inCarEnteredAtMs: Long = 0L
    private var inCarHadBtOrChargingInSession: Boolean = false

    private fun areAllConfiguredCarsParkedElsewhereForSoloGps(nowMs: Long = System.currentTimeMillis()): Boolean {
        if (!hasActiveParking()) return false
        if (isCarBtConnected || isDeviceCharging) return false
        if (getPersistedTripReleasedSlot() in 1..2) return false
        if (boardedNearPartnerP2ReleaseInCurrentTrip || getRecentRemotePartnerP2Departure(nowMs) != null) return false
        val p1Parked = getParkedLatLonForSlot(1) != null
        if (!p1Parked) return false
        if (!hasSecondaryCarConfigured()) return true
        val p2ParkedOrHidden = getParkedLatLonForSlot(2) != null || prefs.getBoolean("p2_hidden_by_privacy", false)
        return p2ParkedOrHidden
    }

    private fun stopDepartureCountdown(clearNotif: Boolean = true, reason: String = "STOP") {
        val prevRem = departureCountdownRemainingSec
        pendingDepartureTtsRunnable?.let { handler.removeCallbacks(it); pendingDepartureTtsRunnable = null }
        if (reason != "COMPLETED") {
            pendingServiceTtsText = null
            pendingServiceTtsQueuedElapsedMs = 0L
            try { serviceTts?.stop() } catch (_: Exception) {}
            abandonServiceTtsAudioFocus()
        }
        gpsCountdownSteps = 0
        preCountdownPedSteps6s = 0
        val prevSrc = departureTriggerSource
        val prevPreSlot = countdownPreReleaseSentSlot
        val prevPreSeq = countdownPreReleaseSeq
        countdownPreReleaseSentSlot = 0
        countdownPreReleaseSeq = 0L
        if (prevPreSlot in 1..2 && reason != "COMPLETED") {
            notifyServerCountdownPreRelease(start = false, slot = prevPreSlot, seq = prevPreSeq, reason = reason)
        }
        departureCountdownRunnable?.let { handler.removeCallbacks(it) }
        departureCountdownRunnable = null
        departureCountdownRemainingSec = 0
        departureCountdownEndElapsedMs = 0L
        departureTriggerSource = ""
        releaseDepartureWakeLock()
        releaseDepartureCountdownWakeLock()
        prefs.edit().putBoolean("prompt_in_car", false).apply()
        if (clearNotif) {
            cancelInCarPromptNotification()
        }
        if (prevRem > 0 && reason != "COMPLETED") {
            logDeviceTrace("DEV_CD_STOP", reason, mapOf("remSec" to prevRem, "src" to prevSrc, "state" to userActivityState, "spd" to getRecentVehicleSpeedKmh()), flushNow = true)
        }
    }

    private fun enterInCarWithDepartureCountdown(source: String, bypassCoTravelPrecheck: Boolean = false) {
        if (isOnFixedWifi()) return
        if (userActivityState == STATE_CO_MOVING) {
            if (source == "bt") scheduleCoTravelBtVerifyCheck()
            return
        }
        if (!bypassCoTravelPrecheck && shouldRunCoTravelChecks()) {
            runCoTravelPrecheckAsync("IN_CAR_$source") { suppress, leaderName, leaderUid, leaderInCarAtMs ->
                if (suppress) enterCoMovingState(leaderName, leaderUid, leaderInCarAtMs)
                else enterInCarWithDepartureCountdown(source, bypassCoTravelPrecheck = true)
            }
            return
        }
        val nowEnterMs = System.currentTimeMillis()
        val curLoc = lastKnownUserLocation
        if (curLoc != null && isLocationFresh(curLoc, 30L) && curLoc.accuracy <= 60f) {
            inCarBoardingLocation = Location(curLoc)
            inCarBoardingMs = nowEnterMs
        }
        if (source == "gps" &&
            areAllConfiguredCarsParkedElsewhereForSoloGps(nowEnterMs) &&
            !shouldExecuteAutoDepartureOnActiveParking()) {
            lastMovingVerifyCooldownMs = nowEnterMs
            movingVerifyNextCooldownMs = 60_000L
            gpsRestingAfterAnalysis = true
            updateDynamicAccelerometerRegistration(shouldListen = true)
            if (userActivityState != STATE_IN_CAR) {
                transitionUserState(STATE_MOVING)
            }
            logDeviceTrace(
                "DEV_GPS_INCAR_BLOCKED",
                "FAR_FROM_ALL_PARKED_CARS",
                mapOf(
                    "hasP2Cfg" to hasSecondaryCarConfigured(),
                    "activeSlot" to activeTargetVehicleSlot,
                    "distM" to (lastDistanceFromCarMeters?.toInt() ?: -1),
                    "spd" to getRecentVehicleSpeedKmh()
                ),
                flushNow = true
            )
            persistAndBroadcastState(forceNotification = false)
            return
        }
        while (recentRealStepTimesMs.isNotEmpty() && (nowEnterMs - recentRealStepTimesMs.first()) > 8_000L) {
            recentRealStepTimesMs.removeAt(0)
        }
        val preSteps6sSnapshot = recentRealStepTimesMs.count { (nowEnterMs - it) <= 6_000L }
        val preDecl = getPersistedDeclaredLeavingSlot()
        if ((preDecl == 1 || preDecl == 2) && !(isCarBtConnected && (connectedCarBtSlot == 1 || connectedCarBtSlot == 2) && connectedCarBtSlot != preDecl)) {
            setLastDrivenVehicleSlot(preDecl)
        }
        captureTripStartP2AndTryAdoptPartnerLock(curLoc)
        if (curLoc != null && (lastSlowOriginLocation == null || (System.currentTimeMillis() - lastSlowOriginMs) > 90_000L)) {
            if (isLocationFresh(curLoc, 25L) && curLoc.accuracy <= 45f) {
                lastSlowOriginLocation = Location(curLoc)
                lastSlowOriginMs = System.currentTimeMillis()
            }
        }
        resetAnchoredStepsCounter()
        anchoredStationaryState = null
        noStepGpsCycleCount = 0
        gpsRestingAfterAnalysis = true
        deferredChargingCheckRunnable?.let { handler.removeCallbacks(it); deferredChargingCheckRunnable = null }
        isWalking = false
        recentWindowSteps = 0
        boutStepsSinceStationary = 0
        stepStoppedRunnable?.let { handler.removeCallbacks(it); stepStoppedRunnable = null }
        resetGnssMotionBuffer(requireWarmup = false)
        stopMovingVerifyGps()
        stopNoStepGpsWindow()
        stopGeofenceApproachMonitor()
        val keepStepAccelForGpsCd = (source == "gps" && !isCarBtConnected && !isDeviceCharging)
        updateDynamicAccelerometerRegistration(shouldListen = keepStepAccelForGpsCd)
        cancelPromptNotification()
        prefs.edit().putBoolean("prompt_release", false).apply()

        if (isDeviceCharging) {
            chargingIgnoredUntilUnplug = false
            chargingSessionHandled = true
        }
        stopParkingCaptureSession()
        if (userActivityState != STATE_IN_CAR) {
            inCarSessionSource = source
            inCarEnteredAtMs = nowEnterMs
            inCarHadBtOrChargingInSession = isCarBtConnected || isDeviceCharging
        } else if (source != "gps" || isCarBtConnected || isDeviceCharging) {
            inCarSessionSource = source
            inCarHadBtOrChargingInSession = true
        }
        startPassiveInCarLocation()
        transitionUserState(STATE_IN_CAR)

        val userLvl = getUserLevel()
        if (userLvl < 2) {
            inCarDepartureConfirmedForSession = true
            persistAndBroadcastState(forceNotification = false)
            return
        }
        if (userLvl == 2 && (!hasActiveParking() || !shouldExecuteAutoDepartureOnActiveParking())) {
            inCarDepartureConfirmedForSession = true
            persistAndBroadcastState(forceNotification = false)
            return
        }

        if (inCarDepartureConfirmedForSession || departureCountdownRemainingSec > 0) {
            val _nowMoratoriumMs = SystemClock.elapsedRealtime()
            val _moratoriumRemSec = departureCountdownRemainingSec
            if (_moratoriumRemSec > 0 || (_nowMoratoriumMs - lastMoratoriumSkipZeroLogMs) >= 60_000L) {
                if (_moratoriumRemSec <= 0) lastMoratoriumSkipZeroLogMs = _nowMoratoriumMs
                logDeviceTrace("DEV_CD_MORATORIUM_SKIP", source.uppercase(), mapOf("inCarConf" to inCarDepartureConfirmedForSession, "remSec" to departureCountdownRemainingSec, "btConn" to isCarBtConnected, "charging" to isDeviceCharging, "spd" to getRecentVehicleSpeedKmh()))
            }
            persistAndBroadcastState(forceNotification = false)
            return
        }

        if (!hasActiveParking()) {
            inCarDepartureConfirmedForSession = true
            gpsRestingAfterAnalysis = true
            logDeviceTrace("DEV_CD_SKIP_NO_ACTIVE_PARKING", source.uppercase(), mapOf("btConn" to isCarBtConnected, "charging" to isDeviceCharging, "spd" to getRecentVehicleSpeedKmh()))
            ensureAlreadyReleasedSlotSyncedOnDeparture()
            persistAndBroadcastState(forceNotification = false)
            return
        }

        departureTriggerSource = source
        gpsCountdownSteps = 0
        preCountdownPedSteps6s = preSteps6sSnapshot
        val baseCountdown = getTCountdownSec()
        departureCountdownRemainingSec = if (source == "bt" && isLeavingSoonActive && hasActiveParking()) {
            min(baseCountdown, 5)
        } else {
            baseCountdown
        }
        departureCountdownEndElapsedMs = SystemClock.elapsedRealtime() + (departureCountdownRemainingSec * 1000L)
        if (userLvl >= 3 && hasActiveParking() && isAutoShareEnabled() && !isOnFixedWifi()) {
            val preSlot = when {
                declaredLeavingSlot == 1 || declaredLeavingSlot == 2 -> declaredLeavingSlot
                else -> resolveActualDepartingSlot()
            }
            val preCoords = if (preSlot in 1..2) getParkedLatLonForSlot(preSlot) else null
            val uLoc = lastKnownUserLocation
            val nearPreSlotNow = preCoords != null && (
                isLeavingSoonActive ||
                passedThroughStall ||
                (source == "bt" && connectedCarBtSlot == preSlot) ||
                isCabinBoardingWindowActive() ||
                (uLoc != null && isLocationFresh(uLoc, 45L) &&
                    preCoords.let { (sLat, sLon) ->
                        distanceMetersBetween(sLat, sLon, uLoc.latitude, uLoc.longitude)
                    } <= max(120f, getDSgancioM().toFloat() + 40f))
            )
            if (preSlot in 1..2 && preCoords != null && getPersistedTripReleasedSlot() != preSlot && nearPreSlotNow) {
                val seq = System.currentTimeMillis()
                countdownPreReleaseSentSlot = preSlot
                countdownPreReleaseSeq = seq
                notifyServerCountdownPreRelease(
                    start = true,
                    slot = preSlot,
                    seq = seq,
                    countdownSec = departureCountdownRemainingSec,
                    source = source
                )
            }
        }
        acquireDepartureCountdownWakeLock((departureCountdownRemainingSec + 15) * 1000L)
        logDeviceTrace("DEV_CD_START", source.uppercase(), mapOf("sec" to departureCountdownRemainingSec, "btConn" to isCarBtConnected, "btSlot" to connectedCarBtSlot, "charging" to isDeviceCharging, "leavingSoon" to isLeavingSoonActive, "activeSlot" to activeTargetVehicleSlot, "declSlot" to declaredLeavingSlot, "spd" to getRecentVehicleSpeedKmh()))
        wakeScreenForDepartureAlert()
        val departingSlotForTts = when {
            isCarBtConnected && (connectedCarBtSlot == 1 || connectedCarBtSlot == 2) -> connectedCarBtSlot
            declaredLeavingSlot == 1 || declaredLeavingSlot == 2 -> declaredLeavingSlot
            else -> resolveActualDepartingSlot()
        }
        val willAutoReleaseForTts = shouldExecuteAutoDepartureOnActiveParking()
        val ttsPhrase = buildDepartureVoicePhrase(
            userLvl = userLvl,
            slot = departingSlotForTts,
            countdownSec = departureCountdownRemainingSec,
            willAutoRelease = willAutoReleaseForTts
        )
        pendingDepartureTtsRunnable?.let { handler.removeCallbacks(it); pendingDepartureTtsRunnable = null }
        if (source == "bt") {
            val r = Runnable {
                pendingDepartureTtsRunnable = null
                if (departureCountdownRemainingSec > 0) {
                    speakServiceAnnouncement(ttsPhrase)
                }
            }
            pendingDepartureTtsRunnable = r
            handler.postDelayed(r, 650L)
        } else {
            speakServiceAnnouncement(ttsPhrase)
        }
        showDepartureCountdownNotification(departureCountdownRemainingSec, isInitial = true)
        persistAndBroadcastState(forceNotification = true)

        departureCountdownRunnable = object : Runnable {
            override fun run() {
                if (isOnFixedWifi()) {
                    stopDepartureCountdown(clearNotif = true, reason = "FIXED_WIFI_DURING_CD")
                    evaluateConnectedWifiState()
                    return
                }
                val remMs = departureCountdownEndElapsedMs - SystemClock.elapsedRealtime()
                departureCountdownRemainingSec = if (remMs <= 250L) 0 else ((remMs + 999L) / 1000L).toInt()
                if (departureCountdownRemainingSec <= 0) {
                    if (getUserLevel() == 2) {
                        handleUserDenyInCarFromNotif()
                        if (isCarBtConnected || getRecentVehicleSpeedKmh() >= 10.0f) {
                            transitionUserState(STATE_IN_CAR)
                        }
                    } else {
                        completeDepartureCountdownAutoAccept()
                    }
                } else {
                    showDepartureCountdownNotification(departureCountdownRemainingSec, isInitial = false)
                    uiStateListener?.invoke(buildSnapshotMap())
                    handler.postDelayed(this, remMs.coerceIn(250L, 1000L))
                }
            }
        }
        handler.postDelayed(departureCountdownRunnable!!, 1000L)
    }

    private fun completeDepartureCountdownAutoAccept() {
        clearDenyReleaseMute()
        val completedSrc = departureTriggerSource.ifEmpty { "UNKNOWN" }
        val preSlotBeforeComplete = countdownPreReleaseSentSlot
        val preSeqBeforeComplete = countdownPreReleaseSeq
        stopDepartureCountdown(clearNotif = true, reason = "COMPLETED")
        inCarHadBtOrChargingInSession = inCarHadBtOrChargingInSession || isCarBtConnected || isDeviceCharging
        val willRelease = shouldExecuteAutoDepartureOnActiveParking()
        logDeviceTrace("DEV_CD_COMPLETE", completedSrc.uppercase(), mapOf("willRelease" to willRelease, "hasActive" to hasActiveParking(), "activeSlot" to activeTargetVehicleSlot, "declSlot" to declaredLeavingSlot, "leavingSoon" to isLeavingSoonActive, "btConn" to isCarBtConnected, "charging" to isDeviceCharging, "spd" to getRecentVehicleSpeedKmh()), flushNow = true)
        if (!willRelease &&
            completedSrc.equals("gps", ignoreCase = true) &&
            areAllConfiguredCarsParkedElsewhereForSoloGps()) {
            if (preSlotBeforeComplete in 1..2) {
                notifyServerCountdownPreRelease(start = false, slot = preSlotBeforeComplete, seq = preSeqBeforeComplete, reason = "NO_AUTO_RELEASE")
            }
            inCarDepartureConfirmedForSession = false
            stopPassiveInCarLocation()
            gpsRestingAfterAnalysis = true
            lastMovingVerifyCooldownMs = System.currentTimeMillis()
            movingVerifyNextCooldownMs = 60_000L
            updateDynamicAccelerometerRegistration(shouldListen = true)
            transitionUserState(STATE_MOVING)
            logDeviceTrace(
                "DEV_CD_ABORT_FAR_FROM_CAR",
                completedSrc.uppercase(),
                mapOf(
                    "hasP2Cfg" to hasSecondaryCarConfigured(),
                    "activeSlot" to activeTargetVehicleSlot,
                    "spd" to getRecentVehicleSpeedKmh()
                ),
                flushNow = true
            )
            persistAndBroadcastState(forceNotification = false)
            return
        }
        inCarDepartureConfirmedForSession = true
        gpsRestingAfterAnalysis = true
        userActivityState = STATE_IN_CAR
        updateDynamicAccelerometerRegistration(shouldListen = false)
        startPassiveInCarLocation()
        if (willRelease) {
            completeAutomaticVehicleDeparture()
            inCarDepartureConfirmedForSession = true
        } else {
            if (preSlotBeforeComplete in 1..2) {
                notifyServerCountdownPreRelease(start = false, slot = preSlotBeforeComplete, seq = preSeqBeforeComplete, reason = "NO_AUTO_RELEASE")
            }
            ensureAlreadyReleasedSlotSyncedOnDeparture()
            persistAndBroadcastState(forceNotification = true)
        }
    }

    private fun splitCsv(raw: String?): MutableList<String> {
        if (raw.isNullOrBlank()) return mutableListOf()
        return raw.split(",").map { it.replace("\"", "").trim() }.filter { it.isNotEmpty() }.toMutableList()
    }

    private fun cancelGracePeriodRearm() {
        graceRearmRunnable?.let { handler.removeCallbacks(it) }
        graceRearmRunnable = null
    }

    private fun isLocationFresh(loc: Location?, maxAgeSec: Long = 20L): Boolean {
        if (loc == null) return false
        val ageNs = SystemClock.elapsedRealtimeNanos() - loc.elapsedRealtimeNanos
        return ageNs in -2_000_000_000L..(maxAgeSec * 1_000_000_000L)
    }

    private fun resetHomeExitSessionFlags() {
        homeExitPromptShownForSession = false
        lastHomeExitPromptMs = 0L
        awaitingGeofenceExitBeforeTrigger2 = false
        wasOutsideGeofenceAfterHomeExit = false
        pendingHomeExitFirstFixCheck = false
        cancelPendingHomeExitMacroCheck()
    }

    fun isEligibleLocationForPreNotify(macroRadiusM: Float): Boolean {
        if (!hasActiveParking() || isLeavingSoonActive || userActivityState == STATE_IN_CAR) return false
        val loc = lastKnownUserLocation ?: return true
        if (!isLocationFresh(loc, 300L) || loc.accuracy > 100f) return true
        val c1 = getParkedLatLonForSlot(1)
        val c2 = if (!prefs.getBoolean("p2_hidden_by_privacy", false)) getParkedLatLonForSlot(2) else null
        if (c1 == null && c2 == null) return true
        val limitM = macroRadiusM + 100f
        val ok1 = c1 != null && distanceMetersBetween(loc.latitude, loc.longitude, c1.first, c1.second) <= limitM
        val ok2 = c2 != null && distanceMetersBetween(loc.latitude, loc.longitude, c2.first, c2.second) <= limitM
        return ok1 || ok2
    }

    fun traceScheduledEvent(eventType: String, triggerSource: String, meta: Map<String, Any?> = emptyMap(), flushNow: Boolean = false) {
        logDeviceTrace(eventType, triggerSource, meta, flushNow = flushNow)
    }

        fun onAppForegroundChanged(inForeground: Boolean) {
        checkWallClockScheduledWindowExpiry()
        isAppInForeground = inForeground
        if (inForeground) flushDeviceTraceBuffer(force = false)
        if (inForeground && isScheduledWindowPinActive && schedActiveWindowEndMs > System.currentTimeMillis()) {
            schedWindowExpiryRunnable?.let { handler.removeCallbacks(it) }
            val expRun = Runnable { syncScheduledWindowEmptyPin(); persistAndBroadcastState(forceNotification = false) }
            schedWindowExpiryRunnable = expRun
            val remMs = (schedActiveWindowEndMs - System.currentTimeMillis()).coerceAtLeast(500L) + 500L
            handler.postDelayed(expRun, remMs)
        }
        if (inForeground) {
            handler.postDelayed({
                if (isAppInForeground) {
                    try {
                        (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(IN_CAR_PROMPT_NOTIF_ID)
                    } catch (_: Exception) {}
                }
            }, 150L)
        }
    }

    fun scheduleServiceWakeTick(triggerAtMs: Long) {
        handler.post {
            schedNextTickRunnable?.let { handler.removeCallbacks(it) }
            schedNextTickRunnable = null
            if (triggerAtMs == Long.MAX_VALUE) return@post
            val delayMs = (triggerAtMs - System.currentTimeMillis()).coerceAtLeast(500L)
            if (delayMs > 12 * 3_600_000L) return@post
            val r = Runnable {
                ScheduledReleaseEngine.reconcileAndSchedule(this, prefs)
                onScheduledStateChanged()
            }
            schedNextTickRunnable = r
            handler.postDelayed(r, delayMs + 300L)
        }
    }

    private var schedNextStartRunnable: Runnable? = null

    private fun scheduleExactNextWindowTick() {
        schedNextStartRunnable?.let { handler.removeCallbacks(it) }
        schedNextStartRunnable = null
        val delayMs = ScheduledReleaseEngine.getNextWindowStartDelayMs(this, prefs) ?: return
        if (delayMs > 6 * 3600_000L) return
        val r = Runnable { onScheduledStateChanged() }
        schedNextStartRunnable = r
        handler.postDelayed(r, delayMs.coerceAtLeast(100L) + 120L)
    }

    fun onScheduledStateChanged() {
        handler.post {
            if (isOnFixedWifi()) {
                schedHomeExitReadyForMacro = false
            }
            if (ScheduledReleaseEngine.hasImminentOrActiveOccurrence(this, prefs)) {
                if (prefs.getBoolean("prompt_release", false)) {
                    prefs.edit().putBoolean("prompt_release", false).apply()
                }
                cancelPromptNotification()
            }
            scheduleExactNextWindowTick()
            syncScheduledWindowEmptyPin()
            if (hasActiveParking() && !isLeavingSoonActive && ScheduledReleaseEngine.hasEligibleOccurrence(this, prefs)) {
                updateGeofenceApproachMonitor(triggerImmediateCheck = true)
            }
            persistAndBroadcastState(forceNotification = false)
        }
    }

    private fun getFreshDistanceFromCarMeters(maxAgeSec: Long = 30L): Float? {
        val loc = lastKnownUserLocation ?: return null
        if (!isLocationFresh(loc, maxAgeSec) || loc.accuracy > 65f) return null
        val coords = getParkedLatLon() ?: return null
        return distanceMetersBetween(loc.latitude, loc.longitude, coords.first, coords.second)
    }

    private fun clearScheduledStageOneState() {
        schedWindowExpiryRunnable?.let { handler.removeCallbacks(it) }
        schedWindowExpiryRunnable = null
        isScheduledWindowPinActive = false
        isScheduledWindowPinConfirmed = true
        schedWindowActiveOccKey = ""
        schedHomeExitReadyForMacro = false
    }

    private fun syncScheduledWindowEmptyPin() {
        if (getUserLevel() < 3) {
            clearScheduledStageOneState()
            return
        }
        if (!hasActiveParking()) {
            if (isScheduledWindowPinActive) {
                ScheduledReleaseEngine.consumeActiveWindowForManualRelease(this, prefs)
            }
            clearScheduledStageOneState()
            return
        }
        if (isLeavingSoonActive || departureCountdownRemainingSec > 0) return
        val winHit = ScheduledReleaseEngine.getActiveWindowOccurrence(this, prefs)
        if (winHit != null) {
            if (isOnFixedWifi()) {
                schedHomeExitReadyForMacro = false
            }
            if (schedHomeExitReadyForMacro && !isOnFixedWifi()) {
                val freshD = getFreshDistanceFromCarMeters(30L)
                if (freshD != null && freshD <= ScheduledReleaseEngine.getMacroRadiusM(prefs)) {
                    val consumed = ScheduledReleaseEngine.tryConsumeEligibleOccurrence(this, prefs)
                    if (consumed != null) {
                        handleScheduledAutoConfirmRelease(consumed, "SCHEDULED_HOME_EXIT", freshD)
                        return
                    }
                }
                applyApproachLocationRequest(2)
            }
            val stateChanged = !isScheduledWindowPinActive ||
                schedWindowActiveOccKey != winHit.occurrenceKey ||
                isScheduledWindowPinConfirmed != winHit.isConfirmed
            if (stateChanged) {
                isScheduledWindowPinActive = true
                isScheduledWindowPinConfirmed = winHit.isConfirmed
                schedWindowActiveOccKey = winHit.occurrenceKey
                schedActiveWindowEndMs = winHit.effectiveEndEpochMs
                promptShownForCurrentSession = true
                prefs.edit()
                    .putBoolean("prompt_release", false)
                    .putString(ScheduledReleaseEngine.ACTIVE_REL_ID_KEY, winHit.ruleId)
                    .putString(ScheduledReleaseEngine.ACTIVE_RULE_TYPE_KEY, winHit.ruleType)
                    .putString(ScheduledReleaseEngine.ACTIVE_OCC_KEY, winHit.occurrenceKey)
                    .apply()
                cancelPromptNotification()
                val remMin = kotlin.math.max(1, kotlin.math.ceil((winHit.effectiveEndEpochMs - System.currentTimeMillis()) / 60_000.0).toInt())
                triggerScheduledWindowOpenServer(winHit, remMin)
                scheduleExactNextWindowTick()
                schedWindowExpiryRunnable?.let { handler.removeCallbacks(it) }
                val expRun = Runnable { syncScheduledWindowEmptyPin(); persistAndBroadcastState(forceNotification = false) }
                schedWindowExpiryRunnable = expRun
                val delayMs = (winHit.effectiveEndEpochMs - System.currentTimeMillis()).coerceAtLeast(1_000L) + 1_500L
                handler.postDelayed(expRun, delayMs)
            }
        } else if (isScheduledWindowPinActive) {
            clearScheduledStageOneState()
            promptShownForCurrentSession = false
            prefs.edit()
                .remove(ScheduledReleaseEngine.ACTIVE_REL_ID_KEY)
                .remove(ScheduledReleaseEngine.ACTIVE_RULE_TYPE_KEY)
                .remove(ScheduledReleaseEngine.ACTIVE_OCC_KEY)
                .apply()
            cancelServerRelease("SCHEDULED_WINDOW_EXPIRED_NO_MOVEMENT")
            if (!isSyncingSchedPinWallClock) persistAndBroadcastState(forceNotification = false)
        }
    }

    private fun triggerScheduledWindowOpenServer(hit: ScheduledReleaseEngine.ConsumedHit, windowRemMin: Int) {
        val uid = resolveActiveUserId()
        if (uid.isBlank()) return
        val src = if (hit.isConfirmed) "SCHEDULED_WINDOW_OPEN" else "SCHEDULED_WINDOW_UNCONFIRMED"
        val suffix = if (hit.isConfirmed) "open_conf" else "open_unconf"
        val ruleSlot = ScheduledReleaseEngine.findRuleVehicleSlot(prefs, hit.ruleId)
        val body = JSONObject().apply {
            put("userId", uid)
            put("vehicleSlot", ruleSlot)
            put("availableInMinutes", JSONObject.NULL)
            put("windowRemainingMinutes", windowRemMin)
            put("windowEndEpochMs", hit.effectiveEndEpochMs)
            put("triggerSource", src)
            put("ruleId", hit.ruleId)
            put("ruleType", hit.ruleType)
            put("occurrenceKey", hit.occurrenceKey)
            put("idempotencyKey", "${hit.occurrenceKey}_$suffix")
        }.toString()
        Thread {
            val delays = longArrayOf(0L, 2_500L, 4_500L)
            for (d in delays) {
                if (d > 0L) try { Thread.sleep(d) } catch (_: Exception) {}
                if (!isScheduledWindowPinActive || isLeavingSoonActive) break
                var ok = false
                try {
                    val conn = (java.net.URL("https://parknow-api.onrender.com/api/parking/confirm-release").openConnection() as java.net.HttpURLConnection).apply {
                        requestMethod = "POST"
                        connectTimeout = 8000
                        readTimeout = 8000
                        doOutput = true
                        setRequestProperty("Content-Type", "application/json")
                    }
                    conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
                    ok = conn.responseCode in 200..299
                    conn.disconnect()
                } catch (_: Exception) {}
                if (ok) break
            }
        }.start()
    }

    private fun startSchedRollbackWatchdog() {
        schedRollbackWatchdogRunnable?.let { handler.removeCallbacks(it) }
        val r = object : Runnable {
            override fun run() {
                if (!isLeavingSoonActive || !isScheduledLeavingSoon || !hasActiveParking()) {
                    isScheduledLeavingSoon = false
                    return
                }
                val now = System.currentTimeMillis()
                if (userActivityState == STATE_IN_CAR || isCarBtConnected) {
                    schedWifiReturnStartMs = 0L
                } else if (isOnFixedWifi()) {
                    if (now - schedLeavingStartedMs >= 45_000L) {
                        if (schedWifiReturnStartMs == 0L) schedWifiReturnStartMs = now
                        else if (now - schedWifiReturnStartMs >= 90_000L) {
                            revokeScheduledAutoLeavingSoon("WIFI_RETURN_HYSTERESIS")
                            return
                        }
                    }
                } else {
                    schedWifiReturnStartMs = 0L
                    if (schedActiveWindowEndMs > 0L && now > schedActiveWindowEndMs + 15 * 60_000L) {
                        revokeScheduledAutoLeavingSoon("WINDOW_TIMEOUT_NO_DEPARTURE")
                        return
                    }
                }
                handler.postDelayed(this, 5_000L)
            }
        }
        schedRollbackWatchdogRunnable = r
        handler.postDelayed(r, 5_000L)
    }

    private fun handleScheduledAutoConfirmRelease(hit: ScheduledReleaseEngine.ConsumedHit, source: String, verifiedDistMeters: Float? = null) {
        lastLocalConfirmReleaseMs = System.currentTimeMillis()
        clearScheduledStageOneState()
        resetBetaApproachState()
        prefs.edit().putBoolean("prompt_release", false).apply()
        cancelPromptNotification()
        cancelGracePeriodRearm()
        val schedSlot = ScheduledReleaseEngine.findRuleVehicleSlot(prefs, hit.ruleId)
        activeTargetVehicleSlot = schedSlot
        declaredLeavingSlot = schedSlot
        clearReleasedTripGuard()
        setDeclaredLeavingSlotPersisted(schedSlot)
        prefs.edit().putBoolean("p2_leaving_soon", schedSlot == 2).apply()
        isLeavingSoonActive = true
        isBetaAutoLeavingSoon = false
        isScheduledLeavingSoon = true
        schedLeavingStartedMs = System.currentTimeMillis()
        schedActiveWindowEndMs = hit.effectiveEndEpochMs
        schedWifiReturnStartMs = 0L
        schedMacroStreak = 0; schedMacroStartDist = -1f; schedMacroPrevDist = -1f; schedMaxEtaStreak = 0
        promptShownForCurrentSession = true
        homeExitPromptShownForSession = true
        pendingHomeExitFirstFixCheck = false
        pendingGraceInitialInsideCheck = false
        awaitingGeofenceExitBeforeTrigger2 = false
        val distForEta = verifiedDistMeters ?: getFreshDistanceFromCarMeters(30L) ?: lastDistanceFromCarMeters
        val initEta = computeEtaMinutes(distForEta)
        lastSentEtaMinutes = initEta
        triggerServerRelease(initEta, source, hit.ruleId, hit.ruleType, hit.occurrenceKey)
        startSchedRollbackWatchdog()
        applyApproachLocationRequest(2)
        updateGeofenceApproachMonitor(triggerImmediateCheck = false)
        persistAndBroadcastState(forceNotification = true)
    }

    private fun revokeScheduledAutoLeavingSoon(reason: String) {
        schedRollbackWatchdogRunnable?.let { handler.removeCallbacks(it) }
        schedRollbackWatchdogRunnable = null
        isLeavingSoonActive = false
        isScheduledLeavingSoon = false
        declaredLeavingSlot = 0
        setDeclaredLeavingSlotPersisted(0)
        if (userActivityState != STATE_IN_CAR && getPersistedTripReleasedSlot() == 0) setLastDrivenVehicleSlot(0)
        lastSentEtaMinutes = -1
        schedWifiReturnStartMs = 0L
        schedMaxEtaStreak = 0
        prefs.edit()
            .putBoolean("prompt_release", false)
            .remove(ScheduledReleaseEngine.ACTIVE_REL_ID_KEY)
            .remove(ScheduledReleaseEngine.ACTIVE_RULE_TYPE_KEY)
            .remove(ScheduledReleaseEngine.ACTIVE_OCC_KEY)
            .apply()
        ScheduledReleaseEngine.cancelActiveWindowForToday(this, prefs)
        cancelServerRelease(reason)
        persistAndBroadcastState(forceNotification = false)
    }

    private var homeExitMacroCheckRunnable: Runnable? = null
    private var homeExitMacroWakeLock: android.os.PowerManager.WakeLock? = null

    private fun releaseHomeExitMacroWakeLock() {
        try {
            val wl = homeExitMacroWakeLock
            homeExitMacroWakeLock = null
            if (wl != null && wl.isHeld) wl.release()
        } catch (_: Exception) {}
    }

    private fun cancelPendingHomeExitMacroCheck() {
        homeExitMacroCheckRunnable?.let { handler.removeCallbacks(it) }
        homeExitMacroCheckRunnable = null
        releaseHomeExitMacroWakeLock()
    }

    private fun getEffectiveMacroRadiusM(): Float {
        val schedMacro = ScheduledReleaseEngine.getMacroRadiusM(prefs)
        val minCoherent = getGeofenceRadiusMeters().toFloat() + getDeltaGpsMeters().toFloat()
        return kotlin.math.max(schedMacro, minCoherent)
    }

    /**
     * Valuta la compatibilita' con la macro-geofence parametrica:
     * - Fix fresco (<= 5 min, acc <= 350m): false se chiaramente fuori (dist - acc > macroR e dist > macroR + 100m), altrimenti true.
     * - Fix medio in cache (5..45 min, acc <= 500m): false se cinematicamente impossibile rientrare anche a 35 m/s (126 km/h), altrimenti null.
     * - Fix assente/vecchio/impreciso: null (richiede lettura rapida).
     */
    private fun evaluateMacroGeofenceForHomeExit(
        loc: Location?,
        coords: Pair<Double, Double>,
        macroR: Float
    ): Boolean? {
        if (loc == null) return null
        val ageNs = SystemClock.elapsedRealtimeNanos() - loc.elapsedRealtimeNanos
        if (ageNs < -5_000_000_000L) return null
        val ageSec = (ageNs.coerceAtLeast(0L)) / 1_000_000_000f
        val dist = distanceMetersBetween(loc.latitude, loc.longitude, coords.first, coords.second)
        if (ageSec <= 300f && loc.accuracy <= 350f) {
            if (lastKnownUserLocation == null || loc.elapsedRealtimeNanos >= lastKnownUserLocation!!.elapsedRealtimeNanos) {
                lastKnownUserLocation = loc
                lastDistanceFromCarMeters = dist
            }
            val clearlyOutside = (dist - loc.accuracy) > macroR && dist > (macroR + 100f)
            return !clearlyOutside
        }
        if (ageSec <= 2_700f && loc.accuracy <= 500f) {
            val maxClosingM = ageSec * 35f
            if ((dist - loc.accuracy - maxClosingM) > (macroR + 250f)) {
                if (lastKnownUserLocation == null || loc.elapsedRealtimeNanos >= lastKnownUserLocation!!.elapsedRealtimeNanos) {
                    lastKnownUserLocation = loc
                    lastDistanceFromCarMeters = dist
                }
                return false
            }
        }
        return null
    }

    private fun suppressHomeExitPromptOutsideMacro() {
        schedHomeExitReadyForMacro = false
        resetHomeExitSessionFlags()
        prefs.edit().putBoolean("prompt_release", false).apply()
        if (userActivityState == STATE_MOVING && !isOnFixedWifi()) {
            updateGeofenceApproachMonitor(triggerImmediateCheck = false)
        }
        persistAndBroadcastState(forceNotification = false)
    }

    private fun dispatchHomeExitReleasePromptNow(checkedLoc: Location?) {
        if (isOnFixedWifi() || !hasActiveParking() || isLeavingSoonActive || isScheduledWindowPinActive || isDenyReleaseMuteActive() || isReleasePromptDeniedForSession()) return
        cancelGracePeriodRearm()
        promptShownForCurrentSession = false
        homeExitPromptShownForSession = true
        lastHomeExitPromptMs = System.currentTimeMillis()
        if (checkedLoc != null && isLocationFresh(checkedLoc, 20L) && checkedLoc.accuracy <= 65f) {
            lastKnownUserLocation = checkedLoc
        }
        val refLoc = checkedLoc ?: lastKnownUserLocation
        val targetSlot = if (activeTargetVehicleSlot == 2 && getParkedLatLonForSlot(2) != null) 2 else 1
        val coords = getParkedLatLonForSlot(targetSlot) ?: getParkedLatLon()
        val d = if (refLoc != null && coords != null) {
            distanceMetersBetween(refLoc.latitude, refLoc.longitude, coords.first, coords.second).also {
                lastDistanceFromCarMeters = it
            }
        } else {
            lastDistanceFromCarMeters
        }
        val locFreshAndAccurate = isLocationFresh(refLoc, 20L) && (refLoc == null || refLoc.accuracy <= 65f)
        if (locFreshAndAccurate && d != null) {
            pendingHomeExitFirstFixCheck = false
            if (d <= getGeofenceRadiusMeters() + 10f) {
                awaitingGeofenceExitBeforeTrigger2 = true
                wasOutsideGeofenceAfterHomeExit = false
            } else {
                awaitingGeofenceExitBeforeTrigger2 = false
                wasOutsideGeofenceAfterHomeExit = true
            }
        } else {
            pendingHomeExitFirstFixCheck = true
            awaitingGeofenceExitBeforeTrigger2 = false
            wasOutsideGeofenceAfterHomeExit = false
        }
        lastReleasePromptIsHomeExit = true
        showReleasePromptNotification(isHomeExit = true)
    }

    private fun proceedAfterHomeExitMacroPass(checkedLoc: Location?) {
        if (isOnFixedWifi() || !hasActiveParking() || isLeavingSoonActive || isDenyReleaseMuteActive()) return
        val schedMacroR = ScheduledReleaseEngine.getMacroRadiusM(prefs)
        if (ScheduledReleaseEngine.hasEligibleOccurrence(this, prefs) && getParkedLatLonForSlot(1) != null) {
            activeTargetVehicleSlot = 1
            declaredLeavingSlot = 1
            val coords = getParkedLatLonForSlot(1)
            val freshDist = getFreshDistanceFromCarMeters(30L) ?: run {
                if (checkedLoc != null && coords != null && isLocationFresh(checkedLoc, 30L) && checkedLoc.accuracy <= 65f) {
                    distanceMetersBetween(checkedLoc.latitude, checkedLoc.longitude, coords.first, coords.second)
                } else null
            }
            if (freshDist != null) {
                if (freshDist <= schedMacroR) {
                    val schedHit = ScheduledReleaseEngine.tryConsumeEligibleOccurrence(this, prefs)
                    if (schedHit != null) {
                        handleScheduledAutoConfirmRelease(schedHit, "SCHEDULED_HOME_EXIT", freshDist)
                        return
                    }
                } else if (isScheduledWindowPinActive) {
                    resetHomeExitSessionFlags()
                    return
                }
            } else {
                cancelGracePeriodRearm()
                schedHomeExitReadyForMacro = true
                homeExitPromptShownForSession = true
                applyApproachLocationRequest(2)
                updateGeofenceApproachMonitor(triggerImmediateCheck = true)
                return
            }
        } else if (ScheduledReleaseEngine.hasImminentOrActiveOccurrence(this, prefs)) {
            cancelGracePeriodRearm()
            schedHomeExitReadyForMacro = true
            homeExitPromptShownForSession = true
            prefs.edit().putBoolean("prompt_release", false).apply()
            cancelPromptNotification()
            applyApproachLocationRequest(2)
            updateGeofenceApproachMonitor(triggerImmediateCheck = true)
            return
        }
        if (isScheduledWindowPinActive) return
        if (getUserLevel() == 3) {
            startOutCasaApproachMonitor(checkedLoc)
            return
        }
        dispatchHomeExitReleasePromptNow(checkedLoc)
    }

    private fun postApproachingStateAsync(slot: Int = 0, active: Boolean, ttlSec: Int = 120) {
        val baseUrl = prefs.getString("backend_base_url", null)?.trim()?.trimEnd('/') ?: return
        val uid = prefs.getString("user_id", null)?.trim() ?: return
        if (baseUrl.isEmpty() || uid.isEmpty()) return
        Thread {
            try {
                val ep = if (active) "/api/parking/approaching" else "/api/parking/approaching-cancel"
                val conn = (java.net.URL(baseUrl + ep).openConnection() as java.net.HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 5000
                    readTimeout = 5000
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json")
                }
                val payload = org.json.JSONObject().apply {
                    put("userId", uid)
                    if (slot in 1..2) put("vehicleSlot", slot)
                    if (active) put("ttlSec", ttlSec)
                }.toString()
                conn.outputStream.use { it.write(payload.toByteArray(Charsets.UTF_8)) }
                conn.responseCode
                conn.disconnect()
            } catch (_: Exception) {}
        }.start()
    }

    private fun stopOutCasaApproachMonitor(cancelRemoteApproaching: Boolean = false) {
        outCasaTimeoutRunnable?.let { handler.removeCallbacks(it) }
        outCasaTimeoutRunnable = null
        outCasaHeartbeatRunnable?.let { handler.removeCallbacks(it) }
        outCasaHeartbeatRunnable = null
        outCasaLocationCallback?.let {
            try { fusedLocationClient.removeLocationUpdates(it) } catch (_: Exception) {}
        }
        outCasaLocationCallback = null
        if (cancelRemoteApproaching) {
            postApproachingStateAsync(slot = 0, active = false)
        }
        outCasaMonitorActive = false
        outCasaLastLeaseRenewMs = 0L
        outCasaExitOriginLoc = null
        outCasaMoveAnchorLoc = null
        outCasaMoveAnchorMs = 0L
        outCasaFastStreak = 0
        outCasaBaseDist.clear()
        outCasaMinDist.clear()
        outCasaPrevDist.clear()
        outCasaConsecDec.clear()
        outCasaLastMoveMs.clear()
        outCasaAwayStreak.clear()
        outCasaLateralStreak.clear()
        outCasaPromptedSlots.clear()
        outCasaApproachingSlots.clear()
    }

    private fun startOutCasaApproachMonitor(initialLoc: Location?) {
        if (isOnFixedWifi() || isLeavingSoonActive || !hasActiveParking() || userActivityState == STATE_CO_MOVING) return
        stopOutCasaApproachMonitor(cancelRemoteApproaching = false)

        val noFixTimeoutMs = prefs.getInt("tgps_outcasa_nofix_sec", 120).coerceIn(45, 240) * 1000L
        val warmupMs = prefs.getInt("gps_outcasa_warmup_sec", 4).coerceIn(2, 10) * 1000L
        val maxAccM = prefs.getInt("gps_outcasa_max_acc_m", 28).coerceIn(15, 45).toFloat()
        val configuredMaxDistM = prefs.getInt("d_max_outcasa_m", 2000).coerceIn(300, 5000).toFloat()
        val effectiveMaxDistM = maxOf(configuredMaxDistM, getEffectiveMacroRadiusM().toFloat())
        val geoR = prefs.getInt("r_geofence_prerilascio_m", 100).coerceIn(60, 150).toFloat()
        val doorM = prefs.getInt("d_sotto_portone_m", 35).coerceIn(20, 50).toFloat()
        val under100DeltaM = prefs.getInt("d_avvicinamento_sotto100_m", 12).coerceIn(8, 20).toFloat()
        val leaseTtlSec = prefs.getInt("ttl_approaching_sec", 120).coerceIn(90, 240)
        val guardTickMs = 15_000L
        val leaseRenewIntervalMs = 45_000L
        val baseAwayCancelM = getDSgancioM().toFloat()
        val stillCancelMs = prefs.getInt("t_fermo_outcasa_cancel_sec", 150).coerceIn(60, 300) * 1000L
        val lateralActivateDistM = 150f
        val lateralMinEfficiency = 0.05f

        val candidateSlots = mutableListOf<Pair<Int, Pair<Double, Double>>>()
        getParkedLatLonForSlot(1)?.let { candidateSlots.add(1 to it) }
        if (!prefs.getBoolean("p2_hidden_by_privacy", false)) {
            getParkedLatLonForSlot(2)?.let { candidateSlots.add(2 to it) }
        }
        if (candidateSlots.isEmpty()) return

        val hasReliableInitial = initialLoc != null && isLocationFresh(initialLoc, 45L) && initialLoc.accuracy <= 65f
        val slots = candidateSlots.filter { (_, coords) ->
            if (!hasReliableInitial) true
            else {
                val dInit = distanceMetersBetween(initialLoc!!.latitude, initialLoc.longitude, coords.first, coords.second)
                dInit <= (effectiveMaxDistM + initialLoc.accuracy)
            }
        }
        if (slots.isEmpty()) return

        val startNow = System.currentTimeMillis()
        outCasaMonitorActive = true
        outCasaStartMs = startNow
        outCasaLastLeaseRenewMs = startNow
        outCasaMaxSessionMs = 600_000L

        for ((slot, _) in slots) {
            outCasaApproachingSlots.add(slot)
            outCasaLastMoveMs[slot] = startNow
            postApproachingStateAsync(slot = slot, active = true, ttlSec = leaseTtlSec)
        }

        fun decaySlot(slot: Int) {
            val wasApproaching = outCasaApproachingSlots.remove(slot)
            val wasPrompted = outCasaPromptedSlots.remove(slot)
            if (wasApproaching) {
                postApproachingStateAsync(slot = slot, active = false)
            }
            if (wasPrompted && !isLeavingSoonActive && outCasaPromptedSlots.isEmpty()) {
                prefs.edit().putBoolean("prompt_release", false).apply()
                cancelPromptNotification()
            }
            if (outCasaApproachingSlots.isEmpty()) {
                stopOutCasaApproachMonitor(cancelRemoteApproaching = false)
            }
        }

        val cb = object : LocationCallback() {
            override fun onLocationResult(result: LocationResult) {
                if (!outCasaMonitorActive || isOnFixedWifi() || userActivityState == STATE_CO_MOVING) {
                    stopOutCasaApproachMonitor(cancelRemoteApproaching = true)
                    return
                }
                if (isLeavingSoonActive || isDenyReleaseMuteActive()) {
                    stopOutCasaApproachMonitor(cancelRemoteApproaching = true)
                    return
                }
                if (userActivityState == STATE_IN_CAR || departureCountdownRemainingSec > 0) {
                    stopOutCasaApproachMonitor(cancelRemoteApproaching = false)
                    return
                }
                val loc = result.lastLocation ?: return
                if (loc.accuracy > maxAccM) return
                lastKnownUserLocation = loc
                val now = System.currentTimeMillis()
                if ((now - outCasaStartMs) < warmupMs) return

                if (outCasaExitOriginLoc == null) {
                    outCasaExitOriginLoc = Location(loc)
                    outCasaMoveAnchorLoc = Location(loc)
                    outCasaMoveAnchorMs = now
                    var maxD0 = 0f
                    for ((slot, coords) in slots) {
                        val dInit = distanceMetersBetween(loc.latitude, loc.longitude, coords.first, coords.second)
                        if (dInit > effectiveMaxDistM) {
                            decaySlot(slot)
                            if (!outCasaMonitorActive) return
                        } else {
                            outCasaBaseDist[slot] = dInit
                            outCasaMinDist[slot] = dInit
                            outCasaPrevDist[slot] = dInit
                            if (dInit > maxD0) maxD0 = dInit
                        }
                    }
                    outCasaMaxSessionMs = ((maxD0 / 0.85f).toLong() * 1000L + 150_000L).coerceIn(240_000L, 1_200_000L)
                }

                val anchor = outCasaMoveAnchorLoc
                if (anchor == null || distanceMetersBetween(loc.latitude, loc.longitude, anchor.latitude, anchor.longitude) >= 12f) {
                    outCasaMoveAnchorLoc = Location(loc)
                    outCasaMoveAnchorMs = now
                }
                val stationaryElapsedMs = now - outCasaMoveAnchorMs

                val spdKmh = if (loc.hasSpeed()) loc.speed * 3.6f else 0f
                val allOutsideGeo = slots.none { (s, c) ->
                    outCasaApproachingSlots.contains(s) &&
                        distanceMetersBetween(loc.latitude, loc.longitude, c.first, c.second) <= geoR
                }
                if (spdKmh >= 16.0f && !isCarBtConnected && allOutsideGeo) {
                    outCasaFastStreak += 1
                    if (outCasaFastStreak >= 3) {
                        stopOutCasaApproachMonitor(cancelRemoteApproaching = true)
                        return
                    }
                } else {
                    outCasaFastStreak = 0
                }

                val originLoc = outCasaExitOriginLoc ?: loc
                val distFromExit = distanceMetersBetween(loc.latitude, loc.longitude, originLoc.latitude, originLoc.longitude)

                for ((slot, coords) in slots) {
                    if (!outCasaApproachingSlots.contains(slot)) continue
                    val d = distanceMetersBetween(loc.latitude, loc.longitude, coords.first, coords.second)
                    val d0 = outCasaBaseDist.getOrPut(slot) { d }
                    val prevD = outCasaPrevDist[slot] ?: d
                    val minD = minOf(outCasaMinDist[slot] ?: d, d)
                    outCasaMinDist[slot] = minD
                    outCasaPrevDist[slot] = d

                    if (d < prevD - 1.5f) {
                        outCasaConsecDec[slot] = (outCasaConsecDec[slot] ?: 0) + 1
                        outCasaLastMoveMs[slot] = now
                    } else if (d > prevD + 2.0f) {
                        outCasaConsecDec[slot] = 0
                    }
                    val consec = outCasaConsecDec[slot] ?: 0
                    val delta = d0 - d

                    if (!outCasaPromptedSlots.contains(slot)) {
                        val doorConfirmWaitMs = if (slots.size > 1) 10_000L else 4_000L
                        val triggerGeofencePrompt = when {
                            d0 > geoR -> d <= geoR
                            d0 > doorM -> (delta >= under100DeltaM && consec >= 2) || (d <= doorM && delta >= 4f)
                            else -> d <= 22f || ((now - outCasaStartMs) >= (warmupMs + doorConfirmWaitMs) && d <= doorM && (d - minD) < 6f)
                        }
                        if (triggerGeofencePrompt) {
                            outCasaPromptedSlots.add(slot)
                            activeTargetVehicleSlot = slot
                            dispatchHomeExitReleasePromptNow(loc)
                        }
                    }

                    val effAwayM = maxOf(baseAwayCancelM, loc.accuracy * 1.5f)
                    if ((d - minD) >= effAwayM) {
                        val awayCnt = (outCasaAwayStreak[slot] ?: 0) + 1
                        outCasaAwayStreak[slot] = awayCnt
                        if (awayCnt >= 2) {
                            decaySlot(slot)
                            if (!outCasaMonitorActive) return
                            continue
                        }
                    } else {
                        outCasaAwayStreak[slot] = 0
                    }

                    if (d > geoR && distFromExit >= lateralActivateDistM && consec == 0) {
                        val eta = (d0 - d) / distFromExit
                        if (eta <= lateralMinEfficiency) {
                            val latCnt = (outCasaLateralStreak[slot] ?: 0) + 1
                            outCasaLateralStreak[slot] = latCnt
                            if (latCnt >= 3) {
                                decaySlot(slot)
                                if (!outCasaMonitorActive) return
                                continue
                            }
                        } else {
                            outCasaLateralStreak[slot] = 0
                        }
                    } else {
                        outCasaLateralStreak[slot] = 0
                    }

                    if (d > geoR && stationaryElapsedMs >= stillCancelMs) {
                        decaySlot(slot)
                        if (!outCasaMonitorActive) return
                        continue
                    }
                }
            }
        }
        outCasaLocationCallback = cb
        try {
            val req = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 2000L)
                .setMinUpdateIntervalMillis(1500L)
                .build()
            fusedLocationClient.requestLocationUpdates(req, cb, Looper.getMainLooper())
        } catch (_: Exception) {
            stopOutCasaApproachMonitor(cancelRemoteApproaching = true)
            return
        }

        val hbRun = object : Runnable {
            override fun run() {
                if (!outCasaMonitorActive) return
                val now = System.currentTimeMillis()
                if (isOnFixedWifi() || isLeavingSoonActive || isDenyReleaseMuteActive() || userActivityState == STATE_CO_MOVING) {
                    stopOutCasaApproachMonitor(cancelRemoteApproaching = true)
                    return
                }
                if (userActivityState == STATE_IN_CAR || departureCountdownRemainingSec > 0) {
                    stopOutCasaApproachMonitor(cancelRemoteApproaching = false)
                    return
                }
                if ((now - outCasaStartMs) >= outCasaMaxSessionMs ||
                    (outCasaExitOriginLoc == null && (now - outCasaStartMs) >= noFixTimeoutMs)) {
                    stopOutCasaApproachMonitor(cancelRemoteApproaching = true)
                    return
                }
                if (outCasaMoveAnchorMs > 0L && (now - outCasaMoveAnchorMs) >= stillCancelMs) {
                    val curLoc = lastKnownUserLocation
                    for (s in outCasaApproachingSlots.toList()) {
                        val c = getParkedLatLonForSlot(s)
                        val outsideGeo = curLoc == null || c == null ||
                            distanceMetersBetween(curLoc.latitude, curLoc.longitude, c.first, c.second) > geoR
                        if (outsideGeo) decaySlot(s)
                    }
                    if (!outCasaMonitorActive) return
                }
                if ((now - outCasaLastLeaseRenewMs) >= leaseRenewIntervalMs) {
                    outCasaLastLeaseRenewMs = now
                    for (s in outCasaApproachingSlots.toList()) {
                        postApproachingStateAsync(slot = s, active = true, ttlSec = leaseTtlSec)
                    }
                }
                handler.postDelayed(this, guardTickMs)
            }
        }
        outCasaHeartbeatRunnable = hbRun
        handler.postDelayed(hbRun, guardTickMs)
    }

    private fun triggerHomeExitReleasePrompt() {
        cancelPendingHomeExitMacroCheck()
        if (userActivityState == STATE_CO_MOVING) return
        if (isDenyReleaseMuteActive() || isReleasePromptDeniedForSession()) return
        if (shouldRunCoTravelChecks()) sendCoTravelPingAsync("HOME_EXIT", bestAvailableCoTravelLocation())
        if (isOnFixedWifi() || isLeavingSoonActive || prefs.getBoolean("remote_account_deleted", false)) return
        val canSyncSecondary = !hasSyncedWithLocationOnce ||
            (hasSecondaryCarConfigured() && (getParkedLatLonForSlot(2) == null || (System.currentTimeMillis() - lastRemoteSpotSyncMs) > 15_000L))
        if (!hasActiveParking() && !canSyncSecondary) return
        val effectiveMacroR = getEffectiveMacroRadiusM()

        fun evaluateBothSlotsAndProceed(loc: Location?) {
            if (isOnFixedWifi() || isLeavingSoonActive) return
            if (!hasActiveParking()) return
            val c1 = getParkedLatLonForSlot(1)
            val c2 = if (!prefs.getBoolean("p2_hidden_by_privacy", false)) getParkedLatLonForSlot(2) else null
            if (c1 == null && c2 == null) return
            val v1 = if (c1 != null) evaluateMacroGeofenceForHomeExit(loc, c1, effectiveMacroR) else false
            val v2 = if (c2 != null) evaluateMacroGeofenceForHomeExit(loc, c2, effectiveMacroR) else false
            if (v1 == false && v2 == false) {
                suppressHomeExitPromptOutsideMacro()
            } else {
                syncNativeGeofenceWithActiveParking()
                proceedAfterHomeExitMacroPass(loc)
            }
        }

        fun syncIfNeededThenEvaluate(loc: Location?) {
            val needFastP2Sync = loc != null && (
                !hasSyncedWithLocationOnce ||
                (hasSecondaryCarConfigured() && (getParkedLatLonForSlot(2) == null || (System.currentTimeMillis() - lastRemoteSpotSyncMs) > 15_000L))
            )
            if (!needFastP2Sync) {
                releaseHomeExitMacroWakeLock()
                evaluateBothSlotsAndProceed(loc)
                return
            }
            var dispatched = false
            val fallbackRun = Runnable {
                if (dispatched) return@Runnable
                dispatched = true
                releaseHomeExitMacroWakeLock()
                evaluateBothSlotsAndProceed(loc)
            }
            handler.postDelayed(fallbackRun, 2_200L)
            Thread {
                refreshRemoteSpotsBlockingForPrompt(loc!!)
                handler.post {
                    handler.removeCallbacks(fallbackRun)
                    if (!dispatched) {
                        dispatched = true
                        releaseHomeExitMacroWakeLock()
                        evaluateBothSlotsAndProceed(loc)
                    } else {
                        syncNativeGeofenceWithActiveParking()
                    }
                }
            }.start()
        }

        val cPrimary = getParkedLatLon()
        if (cPrimary != null && !canSyncSecondary) {
            when (evaluateMacroGeofenceForHomeExit(lastKnownUserLocation, cPrimary, effectiveMacroR)) {
                true -> {
                    syncIfNeededThenEvaluate(lastKnownUserLocation)
                    return
                }
                false -> {
                    val cOther = if (!prefs.getBoolean("p2_hidden_by_privacy", false)) getParkedLatLonForSlot(2) else null
                    if (cOther == null || evaluateMacroGeofenceForHomeExit(lastKnownUserLocation, cOther, effectiveMacroR) == false) {
                        suppressHomeExitPromptOutsideMacro()
                        return
                    }
                }
                null -> {}
            }
        }

        try {
            val pm = getSystemService(Context.POWER_SERVICE) as? android.os.PowerManager
            homeExitMacroWakeLock = pm?.newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "parknow:home_exit_macro_wl")?.apply {
                setReferenceCounted(false)
                acquire(6_500L)
            }
        } catch (_: Exception) {}

        var resolved = false

        fun finishMacroCheck(loc: Location?) {
            if (resolved) return
            resolved = true
            homeExitMacroCheckRunnable?.let { handler.removeCallbacks(it) }
            homeExitMacroCheckRunnable = null
            if (isOnFixedWifi() || isLeavingSoonActive) {
                releaseHomeExitMacroWakeLock()
                return
            }
            syncIfNeededThenEvaluate(loc)
        }

        val timeoutRun = Runnable { finishMacroCheck(lastKnownUserLocation) }
        homeExitMacroCheckRunnable = timeoutRun
        handler.postDelayed(timeoutRun, 3_500L)

        fun requestActiveBalancedFix() {
            if (resolved) return
            try {
                fusedLocationClient.getCurrentLocation(Priority.PRIORITY_BALANCED_POWER_ACCURACY, null)
                    .addOnSuccessListener { loc -> handler.post { finishMacroCheck(loc) } }
                    .addOnFailureListener { handler.post { finishMacroCheck(lastKnownUserLocation) } }
            } catch (_: Exception) {
                finishMacroCheck(lastKnownUserLocation)
            }
        }

        try {
            fusedLocationClient.lastLocation
                .addOnSuccessListener { cachedLoc ->
                    handler.post {
                        if (resolved) return@post
                        val refCoords = getParkedLatLon()
                        val cachedVerdict = if (refCoords != null && cachedLoc != null) {
                            evaluateMacroGeofenceForHomeExit(cachedLoc, refCoords, effectiveMacroR)
                        } else if (cachedLoc != null && isLocationFresh(cachedLoc, 300L)) {
                            true
                        } else {
                            null
                        }
                        if (cachedVerdict != null) {
                            finishMacroCheck(cachedLoc)
                        } else {
                            requestActiveBalancedFix()
                        }
                    }
                }
                .addOnFailureListener { handler.post { requestActiveBalancedFix() } }
        } catch (_: Exception) {
            requestActiveBalancedFix()
        }
    }

    private fun scheduleGracePeriodRearm(initiallyInsideGeofence: Boolean = true) {
        if (isPreReleaseGeofenceBlocked()) {
            promptShownForCurrentSession = true
            precisionGateSuppressedForSession = true
            canSpatialRearmOnExit = false
            return
        }
        cancelGracePeriodRearm()
        promptShownForCurrentSession = true
        canSpatialRearmOnExit = initiallyInsideGeofence && getGeofencePromptCount() == 0
        outsideRearmStreak = 0
        pendingGraceInitialInsideCheck = false
        val delayMs = getTGraziaMin() * 60_000L
        graceRearmRunnable = Runnable {
            graceRearmRunnable = null
            if (hasActiveParking() && !isLeavingSoonActive && !isDenyReleaseMuteActive() && !isPreReleaseGeofenceBlocked()) {
                promptShownForCurrentSession = false
                precisionGateSuppressedForSession = false
                awaitingGeofenceExitBeforeTrigger2 = false
                pendingHomeExitFirstFixCheck = false
                pendingGraceInitialInsideCheck = false
                outsideRearmStreak = 0
                armedForDeparturePrompt = true
                prefs.edit().putBoolean("prompt_release", false).apply()
                if (userActivityState == STATE_MOVING && !isOnFixedWifi()) {
                    updateGeofenceApproachMonitor(triggerImmediateCheck = true)
                }
            }
            persistAndBroadcastState(forceNotification = false)
        }
        handler.postDelayed(graceRearmRunnable!!, delayMs)
    }

    private fun isAnchoredWithoutFixedWifi(): Boolean {
        return !isOnFixedWifi() && anchoredStationaryState != null &&
            (userActivityState == STATE_AT_HOME || userActivityState == STATE_AT_WORK)
    }

    private fun resetAnchoredStepsCounter() {
        anchoredStepResetRunnable?.let { handler.removeCallbacks(it) }
        anchoredStepResetRunnable = null
        anchoredStepCount = 0
    }

    private fun getParkedLatLonForSlot(slot: Int): Pair<Double, Double>? {
        val latKey = if (slot == 2) "parked_lat_p2" else "parked_lat"
        val lonKey = if (slot == 2) "parked_lon_p2" else "parked_lon"
        val lat = prefs.getString(latKey, null)?.toDoubleOrNull() ?: return null
        val lon = prefs.getString(lonKey, null)?.toDoubleOrNull() ?: return null
        if (lat == 0.0 && lon == 0.0) return null
        return Pair(lat, lon)
    }

    private fun hasSecondaryCarConfigured(): Boolean {
        return prefs.getBoolean("has_secondary_car_configured", false) ||
            !prefs.getString("car_bt_mac_p2", null).isNullOrBlank() ||
            getParkedLatLonForSlot(2) != null
    }

    private fun resolveCarBtSlotForMac(devMac: String): Int {
        val norm = devMac.trim().uppercase()
        if (norm.isEmpty()) return 0
        val p2Macs = splitCsv(prefs.getString("car_bt_mac_p2", null)).map { it.uppercase() }
        if (p2Macs.any { it == norm }) return 2
        val p1Macs = splitCsv(prefs.getString("car_bt_mac_p1", null)).map { it.uppercase() }
        if (p1Macs.any { it == norm }) return 1
        val legacyMacs = splitCsv(prefs.getString("car_bt_mac", null)).map { it.uppercase() }
        if (legacyMacs.any { it == norm }) return 1
        return 0
    }

    private fun isSlotEligibleInMacroGeofence(slot: Int, isHomeExit: Boolean = false): Boolean {
        val coords = getParkedLatLonForSlot(slot) ?: return false
        if (slot == 2 && prefs.getBoolean("p2_hidden_by_privacy", false)) return false
        if (isCarBtConnected && (connectedCarBtSlot == 1 || connectedCarBtSlot == 2)) {
            return slot == connectedCarBtSlot
        }
        val otherSlot = if (slot == 1) 2 else 1
        val otherCoords = if (otherSlot == 2 && prefs.getBoolean("p2_hidden_by_privacy", false)) {
            null
        } else {
            getParkedLatLonForSlot(otherSlot)
        }
        val baseMacroR = getEffectiveMacroRadiusM().coerceAtLeast(150f)
        val uLoc = lastKnownUserLocation
        if (otherCoords == null) {
            if (uLoc == null) return true
            val ageNs = SystemClock.elapsedRealtimeNanos() - uLoc.elapsedRealtimeNanos
            val ageSec = if (ageNs >= 0L) ageNs / 1_000_000_000f else 9999f
            if (ageSec > 300f || uLoc.accuracy > 250f) return true
            val dist = distanceMetersBetween(uLoc.latitude, uLoc.longitude, coords.first, coords.second)
            val effDist = kotlin.math.max(0f, dist - uLoc.accuracy.coerceAtMost(100f))
            return effDist <= baseMacroR + 50f
        }
        val carsDist = distanceMetersBetween(coords.first, coords.second, otherCoords.first, otherCoords.second)
        if (uLoc == null) {
            if (carsDist <= 120f || (isHomeExit && carsDist <= 220f)) return true
            val preferred = if (activeTargetVehicleSlot == 2) 2 else 1
            return slot == preferred
        }
        val ageNs = SystemClock.elapsedRealtimeNanos() - uLoc.elapsedRealtimeNanos
        val ageSec = if (ageNs >= 0L) ageNs / 1_000_000_000f else 9999f
        val distSlot = distanceMetersBetween(uLoc.latitude, uLoc.longitude, coords.first, coords.second)
        val distOther = distanceMetersBetween(uLoc.latitude, uLoc.longitude, otherCoords.first, otherCoords.second)
        val isFreshGps = ageSec <= 180f && uLoc.accuracy <= 150f
        if (!isFreshGps) {
            val sameSpotLimit = if (isHomeExit) 220f else 120f
            if (carsDist <= sameSpotLimit && (ageSec > 21600f || kotlin.math.min(distSlot, distOther) <= baseMacroR + 200f)) {
                return true
            }
            val minDiff = kotlin.math.max(120f, uLoc.accuracy.coerceAtMost(400f))
            if (ageSec <= 43200f && uLoc.accuracy <= 1500f && kotlin.math.abs(distSlot - distOther) > minDiff) {
                return distSlot < distOther
            }
            val preferred = if (activeTargetVehicleSlot == 2) 2 else 1
            return slot == preferred
        }
        val accPad = uLoc.accuracy.coerceAtMost(80f)
        val effSlot = kotlin.math.max(0f, distSlot - accPad)
        val effOther = kotlin.math.max(0f, distOther - accPad)
        if (effSlot > baseMacroR) {
            return effOther > baseMacroR && distSlot < distOther
        }
        val minDist = kotlin.math.min(distSlot, distOther)
        return if (!isHomeExit || minDist <= 80f) {
            val maxCoDist = if (isHomeExit) 220f else 150f
            distSlot <= minDist + 110f && carsDist <= maxCoDist
        } else {
            distSlot - minDist <= 240f && distSlot <= minDist * 2.2f
        }
    }

    private fun getEffectiveActiveSlot(): Int {
        if (isLeavingSoonActive && (declaredLeavingSlot == 1 || declaredLeavingSlot == 2)) {
            return declaredLeavingSlot
        }
        val p1 = getParkedLatLonForSlot(1)
        val p2 = if (!prefs.getBoolean("p2_hidden_by_privacy", false)) getParkedLatLonForSlot(2) else null
        if (p1 == null && p2 != null) {
            activeTargetVehicleSlot = 2
            return 2
        }
        if (p1 != null && p2 == null) {
            activeTargetVehicleSlot = 1
            return 1
        }
        if (p1 != null && p2 != null) {
            val uLoc = lastKnownUserLocation
            if (uLoc != null && isLocationFresh(uLoc, 120L) && uLoc.accuracy <= 200f) {
                val d1 = distanceMetersBetween(uLoc.latitude, uLoc.longitude, p1.first, p1.second)
                val d2 = distanceMetersBetween(uLoc.latitude, uLoc.longitude, p2.first, p2.second)
                if (d2 + 12f < d1) {
                    activeTargetVehicleSlot = 2
                    return 2
                }
                if (d1 + 12f < d2) {
                    activeTargetVehicleSlot = 1
                    return 1
                }
            }
            if (activeTargetVehicleSlot == 2) return 2
        }
        return 1
    }

    private fun hasActiveParking(): Boolean {
        if (isLeavingSoonActive && (declaredLeavingSlot == 1 || declaredLeavingSlot == 2)) {
            return getParkedLatLonForSlot(declaredLeavingSlot) != null
        }
        return getParkedLatLonForSlot(1) != null || getParkedLatLonForSlot(2) != null
    }

    private fun getParkedLatLon(): Pair<Double, Double>? {
        if (isLeavingSoonActive && (declaredLeavingSlot == 1 || declaredLeavingSlot == 2)) {
            return getParkedLatLonForSlot(declaredLeavingSlot)
        }
        val slot = getEffectiveActiveSlot()
        return getParkedLatLonForSlot(slot) ?: getParkedLatLonForSlot(1) ?: getParkedLatLonForSlot(2)
    }

    private fun isOutsideAllParkedCarGeofences(loc: Location?, minDistMeters: Float): Boolean {
        if (loc == null) return false
        val p1 = getParkedLatLonForSlot(1)
        val p2 = if (!prefs.getBoolean("p2_hidden_by_privacy", false)) getParkedLatLonForSlot(2) else null
        if (p1 == null && p2 == null) return true
        if (p1 != null && distanceMetersBetween(loc.latitude, loc.longitude, p1.first, p1.second) < minDistMeters) return false
        if (p2 != null && distanceMetersBetween(loc.latitude, loc.longitude, p2.first, p2.second) < minDistMeters) return false
        return true
    }

    private fun isChargingDetectionAllowedForContext(): Boolean {
        val p1Chg = prefs.getBoolean("car_p1_use_charging", true)
        val p2Chg = prefs.getBoolean("car_p2_use_charging", true)
        if (!hasSecondaryCarConfigured()) return p1Chg
        if (isLeavingSoonActive && declaredLeavingSlot == 1) return p1Chg
        if (isLeavingSoonActive && declaredLeavingSlot == 2) return p2Chg
        return p1Chg || p2Chg
    }

    private fun persistUserLocationForPrivacyIfNeeded(lat: Double, lon: Double) {
        val nowMs = System.currentTimeMillis()
        if (nowMs - lastPersistedUserLocMs < 20_000L) return
        lastPersistedUserLocMs = nowMs
        prefs.edit().putString("last_user_lat", lat.toString()).putString("last_user_lon", lon.toString()).apply()
    }

    private fun selectNearestSlotFromGeofenceIntent(intent: Intent?) {
        if (intent == null || isLeavingSoonActive || declaredLeavingSlot != 0) return
        try {
            val ev = GeofencingEvent.fromIntent(intent) ?: return
            if (ev.hasError() || ev.geofenceTransition == Geofence.GEOFENCE_TRANSITION_EXIT) return
            val p1 = getParkedLatLonForSlot(1)
            val p2 = if (!prefs.getBoolean("p2_hidden_by_privacy", false)) getParkedLatLonForSlot(2) else null
            if (p1 == null && p2 != null) { activeTargetVehicleSlot = 2; return }
            if (p1 != null && p2 != null) {
                val trigLoc = ev.triggeringLocation
                val ids = ev.triggeringGeofences?.map { it.requestId } ?: emptyList()
                activeTargetVehicleSlot = if (trigLoc != null) {
                    val d1 = distanceMetersBetween(trigLoc.latitude, trigLoc.longitude, p1.first, p1.second)
                    val d2 = distanceMetersBetween(trigLoc.latitude, trigLoc.longitude, p2.first, p2.second)
                    if (d2 + 10f < d1) 2 else 1
                } else if (ids.contains(GEOFENCE_REQ_ID_P2) && !ids.contains(GEOFENCE_REQ_ID)) 2 else 1
            }
        } catch (_: Exception) {}
    }

    private fun trackPassiveStallProximity(loc: Location) {
        if (loc.accuracy <= 150f) persistUserLocationForPrivacyIfNeeded(loc.latitude, loc.longitude)
        if (!isLocationFresh(loc, 20L) || loc.accuracy > 45f) return
        val nowMs = System.currentTimeMillis()
        val speedKmh = if (loc.hasSpeed()) loc.speed * 3.6f else currentSpeedKmh
        if (userActivityState != STATE_IN_CAR && speedKmh < 8.5f) {
            lastSlowOriginLocation = Location(loc)
            lastSlowOriginMs = nowMs
        }
        val rStall = getRProssimitaStalloM().toFloat()
        val d1 = getParkedLatLonForSlot(1)?.let { c1 ->
            distanceMetersBetween(loc.latitude, loc.longitude, c1.first, c1.second).also {
                if (it <= rStall) {
                    lastNearStallP1Ms = nowMs
                    passedThroughStall = true
                    armCabinBoardingWindow(slotHint = 1)
                }
            }
        }
        val d2 = if (!prefs.getBoolean("p2_hidden_by_privacy", false)) getParkedLatLonForSlot(2)?.let { c2 ->
            distanceMetersBetween(loc.latitude, loc.longitude, c2.first, c2.second).also {
                if (it <= rStall) {
                    lastNearStallP2Ms = nowMs
                    passedThroughStall = true
                    armCabinBoardingWindow(slotHint = 2)
                }
            }
        } else null
        if (isWalking && !isLeavingSoonActive && cabinBoardingArmedUntilMs > nowMs) {
            val minD = when {
                d1 != null && d2 != null -> min(d1, d2)
                d1 != null -> d1
                else -> d2
            }
            if (minD != null && minD > max(getGeofenceRadiusMeters(), rStall + 40f)) {
                clearCabinBoardingWindow()
            }
        }
        if (!isLeavingSoonActive && declaredLeavingSlot == 0 && d1 != null && d2 != null && !isOnFixedWifi()) {
            val zone = getGeofenceRadiusMeters().toFloat() + getDeltaGpsMeters().toFloat() + rStall
            if (d2 <= zone && d2 + 20f < d1) activeTargetVehicleSlot = 2
            else if (d1 <= zone && d1 + 20f < d2) activeTargetVehicleSlot = 1
        }
    }

    private fun writeSlotPref(k: String, s: Int): Int {
        val c = if (s == 1 || s == 2) s else 0
        val ed = prefs.edit()
        if (c != 0) {
            ed.putInt(k, c).putLong("${k}_ms", System.currentTimeMillis())
        } else {
            ed.remove(k).remove("${k}_ms")
        }
        ed.apply()
        return c
    }

    private fun readSlotPref(k: String, ram: Int, ttl: Long): Int {
        val ts = prefs.getLong("${k}_ms", 0L)
        val ok = ts > 0L && (System.currentTimeMillis() - ts) <= ttl
        if ((ram == 1 || ram == 2) && (ts == 0L || ok)) return ram
        val s = prefs.getInt(k, 0)
        return if ((s == 1 || s == 2) && ok) s else 0
    }

    private fun setDeclaredLeavingSlotPersisted(s: Int) {
        writeSlotPref("declared_leaving_slot_persisted", s)
    }

    private fun getPersistedDeclaredLeavingSlot(): Int =
        if (isLeavingSoonActive && (declaredLeavingSlot == 1 || declaredLeavingSlot == 2)) {
            declaredLeavingSlot
        } else {
            readSlotPref("declared_leaving_slot_persisted", 0, 30 * 60_000L)
        }

    private fun setLastDrivenVehicleSlot(s: Int) {
        lastDrivenVehicleSlot = writeSlotPref("last_driven_vehicle_slot", s)
    }

    private fun getPersistedLastDrivenVehicleSlot(): Int =
        readSlotPref("last_driven_vehicle_slot", lastDrivenVehicleSlot, 8 * 3600_000L)
            .also { lastDrivenVehicleSlot = it }

    private fun setPersistedTripReleasedSlot(s: Int) {
        tripDepartureReleasedSlot = writeSlotPref("trip_released_vehicle_slot", s)
    }

    private fun getPersistedTripReleasedSlot(): Int =
        readSlotPref("trip_released_vehicle_slot", tripDepartureReleasedSlot, 8 * 3600_000L)
            .also { tripDepartureReleasedSlot = it }

    private fun lockDrivenTripSlot(slot: Int, markReleased: Boolean) {
        if (slot != 1 && slot != 2) return
        setLastDrivenVehicleSlot(slot)
        if (markReleased) {
            setPersistedTripReleasedSlot(slot)
            setDeclaredLeavingSlotPersisted(0)
        }
    }

    private fun clearReleasedTripGuard() {
        setPersistedTripReleasedSlot(0)
        setLastDrivenVehicleSlot(0)
    }

    private var remotePartnerP2DepLat: Double = Double.NaN
    private var remotePartnerP2DepLon: Double = Double.NaN
    private var remotePartnerP2DepAtMs: Long = 0L
    private var tripStartKnownP2Coords: Pair<Double, Double>? = null
    private var boardedNearPartnerP2ReleaseInCurrentTrip: Boolean = false
    private var ambiguousSlotPrecheckInFlight: Boolean = false
    private var bypassAmbiguousSlotPrecheck: Boolean = false

    private fun clearRemotePartnerP2DepartureHint() {
        remotePartnerP2DepLat = Double.NaN
        remotePartnerP2DepLon = Double.NaN
        remotePartnerP2DepAtMs = 0L
        boardedNearPartnerP2ReleaseInCurrentTrip = false
        prefs.edit()
            .remove("rem_partner_p2_dep_lat")
            .remove("rem_partner_p2_dep_lon")
            .remove("rem_partner_p2_dep_ts")
            .apply()
    }

    private fun getRecentRemotePartnerP2Departure(nowMs: Long = System.currentTimeMillis(), maxAgeMs: Long = 300_000L): Pair<Double, Double>? {
        if (remotePartnerP2DepAtMs == 0L) {
            val ts = prefs.getLong("rem_partner_p2_dep_ts", 0L)
            val lat = prefs.getString("rem_partner_p2_dep_lat", null)?.toDoubleOrNull()
            val lon = prefs.getString("rem_partner_p2_dep_lon", null)?.toDoubleOrNull()
            if (ts > 0L && lat != null && lon != null) {
                remotePartnerP2DepAtMs = ts
                remotePartnerP2DepLat = lat
                remotePartnerP2DepLon = lon
            }
        }
        if (remotePartnerP2DepAtMs <= 0L || remotePartnerP2DepLat.isNaN() || remotePartnerP2DepLon.isNaN()) return null
        if ((nowMs - remotePartnerP2DepAtMs) > maxAgeMs) return null
        return Pair(remotePartnerP2DepLat, remotePartnerP2DepLon)
    }

    private fun hasExplicitP1Lock(nowMs: Long = System.currentTimeMillis()): Boolean {
        if (isCarBtConnected && connectedCarBtSlot == 1) return true
        if (lastDisconnectedCarBtSlot == 1 && (nowMs - lastDisconnectedCarBtMs) <= 15 * 60_000L) return true
        if (getPersistedTripReleasedSlot() == 1) return true
        if (getPersistedLastDrivenVehicleSlot() == 1) return true
        if (getPersistedDeclaredLeavingSlot() == 1) return true
        return false
    }

    private fun recordRemotePartnerP2Departure(lat: Double, lon: Double, isFreeNow: Boolean, nowMs: Long = System.currentTimeMillis()) {
        if (!hasSecondaryCarConfigured() || hasExplicitP1Lock(nowMs)) return
        if (isOnFixedWifi() && userActivityState != STATE_IN_CAR) return
        val nearStallP2 = (nowMs - lastNearStallP2Ms) <= 300_000L
        val refLoc = listOfNotNull(
            inCarBoardingLocation?.takeIf { (nowMs - inCarBoardingMs) <= 15 * 60_000L && it.accuracy <= 85f },
            lastSlowOriginLocation?.takeIf { (nowMs - lastSlowOriginMs) <= 10 * 60_000L && it.accuracy <= 85f },
            bestAvailableCoTravelLocation()?.takeIf { isLocationFresh(it, 180L) && it.accuracy <= 95f }
        ).firstOrNull()
        val dP2 = if (refLoc != null) distanceMetersBetween(refLoc.latitude, refLoc.longitude, lat, lon) else Float.MAX_VALUE
        if (!nearStallP2 && dP2 > 220f) return
        val p1 = getParkedLatLonForSlot(1)
        if (p1 != null && refLoc != null) {
            val dP1 = distanceMetersBetween(refLoc.latitude, refLoc.longitude, p1.first, p1.second)
            if (dP1 <= 35f && dP2 > 80f) return
        }
        remotePartnerP2DepLat = lat
        remotePartnerP2DepLon = lon
        remotePartnerP2DepAtMs = nowMs
        prefs.edit()
            .putString("rem_partner_p2_dep_lat", lat.toString())
            .putString("rem_partner_p2_dep_lon", lon.toString())
            .putLong("rem_partner_p2_dep_ts", nowMs)
            .apply()
        if (userActivityState == STATE_IN_CAR) {
            boardedNearPartnerP2ReleaseInCurrentTrip = true
            lockDrivenTripSlot(2, markReleased = isFreeNow)
            logDeviceTrace("DEV_P2_PARTNER_LOCK", "REMOTE_SYNC_WHILE_IN_CAR", mapOf("isFree" to isFreeNow, "distM" to (if (dP2 < 10_000f) dP2.toInt() else -1)))
        }
    }

    private fun captureTripStartP2AndTryAdoptPartnerLock(curLoc: Location?) {
        val nowMs = System.currentTimeMillis()
        tripStartKnownP2Coords = getParkedLatLonForSlot(2)
        if (!hasSecondaryCarConfigured() || hasExplicitP1Lock(nowMs)) return
        val remP2 = getRecentRemotePartnerP2Departure(nowMs, maxAgeMs = 300_000L) ?: return
        val nearStallP2 = (nowMs - lastNearStallP2Ms) <= 300_000L
        val refLoc = curLoc ?: inCarBoardingLocation ?: lastSlowOriginLocation
        val dP2 = if (refLoc != null) distanceMetersBetween(refLoc.latitude, refLoc.longitude, remP2.first, remP2.second) else Float.MAX_VALUE
        if (nearStallP2 || dP2 <= 220f) {
            val p1 = getParkedLatLonForSlot(1)
            if (p1 != null && refLoc != null) {
                val dP1 = distanceMetersBetween(refLoc.latitude, refLoc.longitude, p1.first, p1.second)
                if (dP1 <= 35f && dP2 > 80f) return
            }
            boardedNearPartnerP2ReleaseInCurrentTrip = true
            lockDrivenTripSlot(2, markReleased = true)
            logDeviceTrace("DEV_P2_PARTNER_LOCK", "BOARDING_AFTER_PARTNER_RELEASE", mapOf("distM" to (if (dP2 < 10_000f) dP2.toInt() else -1)))
        }
    }

    private fun hasExplicitSlotLockForNewParking(nowMs: Long = System.currentTimeMillis()): Boolean {
        if (connectedCarBtSlot == 1 || connectedCarBtSlot == 2) return true
        if ((lastDisconnectedCarBtSlot == 1 || lastDisconnectedCarBtSlot == 2) && (nowMs - lastDisconnectedCarBtMs) <= 15 * 60_000L) return true
        if (getPersistedTripReleasedSlot() in 1..2) return true
        if (getPersistedLastDrivenVehicleSlot() in 1..2) return true
        if (getPersistedDeclaredLeavingSlot() in 1..2) return true
        if (prefs.getBoolean("p2_leaving_soon", false)) return true
        if (boardedNearPartnerP2ReleaseInCurrentTrip) return true
        if (activeCaptureChannel == "CHARGING_UNPLUG" || activeCaptureMethod.contains("CHARGING", ignoreCase = true)) {
            val p1Chg = prefs.getBoolean("car_p1_use_charging", true)
            val p2Chg = prefs.getBoolean("car_p2_use_charging", true)
            if ((hasSecondaryCarConfigured() && !p1Chg && p2Chg) || (p1Chg && !p2Chg)) return true
        }
        return false
    }

    private fun clearActiveTripVehicleLock() {
        setDeclaredLeavingSlotPersisted(0)
        setLastDrivenVehicleSlot(0)
        setPersistedTripReleasedSlot(0)
        inCarBoardingLocation = null
        inCarBoardingMs = 0L
        tripStartKnownP2Coords = null
        clearRemotePartnerP2DepartureHint()
    }

    private fun shouldExecuteAutoDepartureOnActiveParking(): Boolean {
        if (!hasActiveParking()) return false
        if (isCarBtConnected && (connectedCarBtSlot == 1 || connectedCarBtSlot == 2)) {
            if (getPersistedTripReleasedSlot() == connectedCarBtSlot) return false
            return getParkedLatLonForSlot(connectedCarBtSlot) != null
        }
        val rel = getPersistedTripReleasedSlot()
        if (rel == 1 || rel == 2) return false
        val decl = getPersistedDeclaredLeavingSlot()
        if (decl == 1 || decl == 2) return getParkedLatLonForSlot(decl) != null
        val drv = getPersistedLastDrivenVehicleSlot()
        val candSlot = resolveActualDepartingSlot()
        val candCoords = getParkedLatLonForSlot(candSlot) ?: return false
        val nowMs = System.currentTimeMillis()
        val nearCand = if (candSlot == 2) (nowMs - lastNearStallP2Ms) <= 300_000L else (nowMs - lastNearStallP1Ms) <= 300_000L
        val switchingFromUnparkedLastDriven = (drv == 1 || drv == 2) && getParkedLatLonForSlot(drv) == null
        if (switchingFromUnparkedLastDriven && candSlot == drv) return false
        if (!nearCand) {
            val refLoc = listOfNotNull(
                inCarBoardingLocation?.takeIf { (nowMs - inCarBoardingMs) <= 180_000L && it.accuracy <= 65f },
                lastSlowOriginLocation?.takeIf { (nowMs - lastSlowOriginMs) <= 180_000L && it.accuracy <= 65f },
                lastKnownUserLocation?.takeIf { isLocationFresh(it, 120L) && it.accuracy <= 80f }
            ).firstOrNull()
            if (refLoc != null) {
                val dCand = distanceMetersBetween(refLoc.latitude, refLoc.longitude, candCoords.first, candCoords.second)
                val maxDepDist = max(140f, getRProssimitaStalloM().toFloat() + 110f)
                if (dCand > maxDepDist) return false
            } else if (switchingFromUnparkedLastDriven) {
                val p1Chg = prefs.getBoolean("car_p1_use_charging", true)
                val p2Chg = prefs.getBoolean("car_p2_use_charging", true)
                val exclusiveChargingMatch = (isDeviceCharging || departureTriggerSource == "charging") &&
                    hasSecondaryCarConfigured() &&
                    ((candSlot == 2 && !p1Chg && p2Chg) || (candSlot == 1 && p1Chg && !p2Chg))
                if (!exclusiveChargingMatch) return false
            }
        }
        return true
    }

    private fun ensureAlreadyReleasedSlotSyncedOnDeparture() {
        val bt = if (isCarBtConnected && (connectedCarBtSlot == 1 || connectedCarBtSlot == 2)) {
            connectedCarBtSlot
        } else 0
        val t = when {
            bt == 1 || bt == 2 -> bt
            getPersistedDeclaredLeavingSlot() in 1..2 -> getPersistedDeclaredLeavingSlot()
            getPersistedLastDrivenVehicleSlot() in 1..2 -> getPersistedLastDrivenVehicleSlot()
            else -> 0
        }
        if (t == 1 || t == 2) {
            val now = System.currentTimeMillis()
            val lastRel = if (t == 2) lastLocalReleaseP2Ms else lastLocalReleaseMs
            if (getPersistedTripReleasedSlot() != t &&
                getParkedLatLonForSlot(t) == null &&
                (now - lastRel) > 45_000L) {
                if (t == 2) lastLocalReleaseP2Ms = now else lastLocalReleaseMs = now
                triggerServerRelease(minutes = 0, vehicleSlotOverride = t)
            }
            lockDrivenTripSlot(t, markReleased = true)
        }
    }

    private fun resolveActualDepartingSlot(): Int {
        if (isCarBtConnected && (connectedCarBtSlot == 1 || connectedCarBtSlot == 2)) {
            return connectedCarBtSlot
        }
        val p1 = getParkedLatLonForSlot(1)
        val p2 = getParkedLatLonForSlot(2)
        val declared = getPersistedDeclaredLeavingSlot()
        val nowMs = System.currentTimeMillis()
        val rStall = getRProssimitaStalloM().toFloat()
        val nearP1 = (nowMs - lastNearStallP1Ms) <= 300_000L
        val nearP2 = (nowMs - lastNearStallP2Ms) <= 300_000L

        if (declared == 1 && nearP1) return 1
        if (declared == 2 && nearP2) return 2

        val bRaw = inCarBoardingLocation
        val bLoc = if (bRaw != null && (nowMs - inCarBoardingMs) <= 180_000L &&
            bRaw.accuracy <= 60f) bRaw else null

        if (p1 != null && p2 != null) {
            val carsDistM = distanceMetersBetween(p1.first, p1.second, p2.first, p2.second)
            val wRaw = lastSlowOriginLocation
            val wLoc = if (wRaw != null && (nowMs - lastSlowOriginMs) <= 180_000L &&
                wRaw.accuracy <= 38f &&
                (lastLocalConfirmReleaseMs <= 0L ||
                    lastSlowOriginMs >= (lastLocalConfirmReleaseMs - 5_000L))
            ) wRaw else null
            val minSep = max(50f, rStall + 20f)
            val bGate = max(45f, rStall + 15f)
            if (carsDistM > minSep && wLoc != null && bLoc != null) {
                val d1w = distanceMetersBetween(wLoc.latitude, wLoc.longitude, p1.first, p1.second)
                val d2w = distanceMetersBetween(wLoc.latitude, wLoc.longitude, p2.first, p2.second)
                val d1b = distanceMetersBetween(bLoc.latitude, bLoc.longitude, p1.first, p1.second)
                val d2b = distanceMetersBetween(bLoc.latitude, bLoc.longitude, p2.first, p2.second)
                if (declared == 1 && d2w <= rStall && d2b <= bGate &&
                    d1w > minSep && d1b > minSep && !nearP1) return 2
                if (declared == 2 && d1w <= rStall && d1b <= bGate &&
                    d2w > minSep && d2b > minSep && !nearP2) return 1
            }
            if (declared == 0 && carsDistM > max(35f, rStall + 10f)) {
                if (nearP2 && !nearP1) return 2
                if (nearP1 && !nearP2) return 1
            }
            val origin = bLoc ?: wLoc ?: lastKnownUserLocation
            val looseStall = max(35f, rStall + 5f)
            val looseSep = max(40f, looseStall + 5f)
            if (declared == 0 && carsDistM > looseSep && origin != null) {
                val d1 = distanceMetersBetween(origin.latitude, origin.longitude, p1.first, p1.second)
                val d2 = distanceMetersBetween(origin.latitude, origin.longitude, p2.first, p2.second)
                if (d2 <= looseStall && d1 > looseSep) return 2
                if (d1 <= looseStall && d2 > looseSep) return 1
            }
        }

        if (declared == 1 || declared == 2) return declared
        if (p1 == null && p2 != null) return 2
        if (p1 != null && p2 == null) return 1
        if ((isDeviceCharging || departureTriggerSource == "charging") && hasSecondaryCarConfigured()) {
            val p1Chg = prefs.getBoolean("car_p1_use_charging", true)
            val p2Chg = prefs.getBoolean("car_p2_use_charging", true)
            if (!p1Chg && p2Chg && p2 != null) return 2
            if (p1Chg && !p2Chg && p1 != null) return 1
        }
        return activeTargetVehicleSlot.coerceIn(1, 2)
    }

    private var lastResolvedParkingSlotReason: String = "DEFAULT_P1"

    private fun resolveSlotForNewParking(lat: Double, lon: Double): Int {
        val nowMs = System.currentTimeMillis()
        if (connectedCarBtSlot == 1 || connectedCarBtSlot == 2) {
            lastResolvedParkingSlotReason = "BT_CONNECTED"
            return connectedCarBtSlot
        }
        if ((lastDisconnectedCarBtSlot == 1 || lastDisconnectedCarBtSlot == 2) &&
            (nowMs - lastDisconnectedCarBtMs) <= 15 * 60_000L) {
            lastResolvedParkingSlotReason = "BT_RECENT_DISCONNECT"
            return lastDisconnectedCarBtSlot
        }
        val rel = getPersistedTripReleasedSlot()
        if (rel == 1 || rel == 2) {
            lastResolvedParkingSlotReason = "TRIP_RELEASED_LOCK"
            return rel
        }
        val drv = getPersistedLastDrivenVehicleSlot()
        if (drv == 1 || drv == 2) {
            lastResolvedParkingSlotReason = "LAST_DRIVEN_LOCK"
            return drv
        }
        val decl = getPersistedDeclaredLeavingSlot()
        if (decl == 1 || decl == 2) {
            lastResolvedParkingSlotReason = "DECLARED_LEAVING_LOCK"
            return decl
        }
        if (prefs.getBoolean("p2_leaving_soon", false)) {
            lastResolvedParkingSlotReason = "P2_LEAVING_SOON_PREF"
            return 2
        }
        if (boardedNearPartnerP2ReleaseInCurrentTrip) {
            lastResolvedParkingSlotReason = "PARTNER_P2_DEPARTURE_PROXIMITY"
            return 2
        }
        if (activeCaptureChannel == "CHARGING_UNPLUG" ||
            activeCaptureMethod.contains("CHARGING", ignoreCase = true)) {
            val p1Chg = prefs.getBoolean("car_p1_use_charging", true)
            val p2Chg = prefs.getBoolean("car_p2_use_charging", true)
            if (hasSecondaryCarConfigured() && !p1Chg && p2Chg) {
                lastResolvedParkingSlotReason = "CHARGING_ONLY_P2"
                return 2
            }
            if (p1Chg && !p2Chg) {
                lastResolvedParkingSlotReason = "CHARGING_ONLY_P1"
                return 1
            }
        }
        if (hasSecondaryCarConfigured()) {
            val p1Coords = getParkedLatLonForSlot(1)
            val p2Coords = getParkedLatLonForSlot(2)
            if (p2Coords != null) {
                val dToP2 = distanceMetersBetween(lat, lon, p2Coords.first, p2Coords.second)
                val dToP1 = if (p1Coords != null) distanceMetersBetween(lat, lon, p1Coords.first, p1Coords.second) else Float.MAX_VALUE
                val startP2 = tripStartKnownP2Coords
                val p2AlreadyHereBeforeTrip = startP2 != null &&
                    distanceMetersBetween(lat, lon, startP2.first, startP2.second) <= 140f
                if (!p2AlreadyHereBeforeTrip && dToP2 <= 95f && dToP1 > 150f) {
                    lastResolvedParkingSlotReason = "CO_ARRIVED_P2_SAME_SPOT"
                    return 2
                }
            }
        }
        lastResolvedParkingSlotReason = "DEFAULT_P1"
        return 1
    }

    private fun showWrongCarPenaltyNotification(declaredSlot: Int, actualSlot: Int) {
        try {
            val declName = if (declaredSlot == 2) (prefs.getString("car_p2_label", "Auto P2") ?: "Auto P2") else (prefs.getString("car_p1_label", "Auto P1") ?: "Auto P1")
            val actName = if (actualSlot == 2) (prefs.getString("car_p2_label", "Auto P2") ?: "Auto P2") else (prefs.getString("car_p1_label", "Auto P1") ?: "Auto P1")
            val openPi = PendingIntent.getActivity(this, 29, Intent(this, MainActivity::class.java), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val msg = "Avevi dichiarato $declName ma sei ripartito con $actName. $declName resta occupata, $actName liberata: applicata penalità Perrata_auto."
            val notif = NotificationCompat.Builder(this, CHANNEL_SILENT)
                .setSmallIcon(android.R.drawable.ic_dialog_alert)
                .setContentTitle("Errata auto rilevata — Penalità applicata")
                .setContentText(msg)
                .setStyle(NotificationCompat.BigTextStyle().bigText(msg))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setAutoCancel(true)
                .setContentIntent(openPi)
                .build()
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(RELEASED_NOTIF_ID, notif)
        } catch (_: Exception) {}
    }

    private fun hasBluetoothConnectPerm(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
    }

    private fun safeReadBtDeviceName(dev: BluetoothDevice?, fallbackMac: String): String {
        if (dev != null && hasBluetoothConnectPerm()) {
            try {
                val n = dev.name?.trim()
                if (!n.isNullOrEmpty()) return n
            } catch (_: Exception) {}
        }
        return "Dispositivo BT ($fallbackMac)"
    }

    private fun isBtDeviceCurrentlyConnected(dev: BluetoothDevice?): Boolean {
        if (dev == null || !hasBluetoothConnectPerm()) return false
        try {
            val m = dev.javaClass.getMethod("isConnected")
            if (m.invoke(dev) == true) return true
        } catch (_: Exception) {}
        return try {
            val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            bm?.getConnectedDevices(BluetoothProfile.GATT)?.any {
                it.address?.equals(dev.address, ignoreCase = true) == true
            } == true
        } catch (_: Exception) {
            false
        }
    }

    private fun isMacCurrentlyConnected(targetMac: String): Boolean {
        val norm = targetMac.trim().uppercase()
        if (norm.isEmpty()) return false
        if (activelyConnectedUnknownBtMacs.contains(norm)) return true
        if (!hasBluetoothConnectPerm()) return false
        return try {
            val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager ?: return false
            if (bm.getConnectedDevices(BluetoothProfile.GATT).any { it.address?.trim()?.uppercase() == norm }) return true
            val bonded = bm.adapter?.bondedDevices?.firstOrNull { it.address?.trim()?.uppercase() == norm }
            isBtDeviceCurrentlyConnected(bonded)
        } catch (_: Exception) {
            false
        }
    }

    private fun checkInitialBluetoothConnection(triggerTransition: Boolean = false, promptUnknown: Boolean = false) {
        if (!hasBluetoothConnectPerm()) return
        val savedMacs = (
            splitCsv(prefs.getString("car_bt_mac_p1", null)) +
            splitCsv(prefs.getString("car_bt_mac_p2", null)) +
            splitCsv(prefs.getString("car_bt_mac", null))
        ).map { it.uppercase() }.distinct()
        try {
            val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager ?: return
            if (savedMacs.isNotEmpty()) {
                val gattMatchedDev = bm.getConnectedDevices(BluetoothProfile.GATT).firstOrNull { dev ->
                    val m = dev.address?.uppercase() ?: ""
                    savedMacs.any { it == m }
                }
                if (gattMatchedDev != null) {
                    val wasConnected = isCarBtConnected
                    isCarBtConnected = true
                    val gSlot = resolveCarBtSlotForMac(gattMatchedDev.address ?: "")
                    if (gSlot == 1 || gSlot == 2) connectedCarBtSlot = gSlot
                    if (triggerTransition && (!wasConnected || userActivityState != STATE_IN_CAR) && !btDeniedUntilDisconnect) {
                        onCarBluetoothConnected()
                    }
                    return
                }
            }
            val adapter: BluetoothAdapter = bm.adapter ?: return
            val allBonded = adapter.bondedDevices?.toList() ?: emptyList()
            if (savedMacs.isNotEmpty()) {
                val bondedMatches = allBonded.filter { dev ->
                    val m = dev.address?.uppercase() ?: ""
                    savedMacs.any { it == m }
                }
                for (bonded in bondedMatches) {
                    if (isBtDeviceCurrentlyConnected(bonded)) {
                        val wasConnected = isCarBtConnected
                        isCarBtConnected = true
                        val bSlot = resolveCarBtSlotForMac(bonded.address ?: "")
                        if (bSlot == 1 || bSlot == 2) connectedCarBtSlot = bSlot
                        if (triggerTransition && (!wasConnected || userActivityState != STATE_IN_CAR) && !btDeniedUntilDisconnect) {
                            onCarBluetoothConnected()
                        }
                        return
                    }
                }
            }
            for (profile in intArrayOf(BluetoothProfile.HEADSET, BluetoothProfile.A2DP)) {
                if (adapter.getProfileConnectionState(profile) != BluetoothProfile.STATE_CONNECTED) continue
                adapter.getProfileProxy(this, object : BluetoothProfile.ServiceListener {
                    override fun onServiceConnected(p: Int, proxy: BluetoothProfile) {
                        try {
                            val connectedList = proxy.connectedDevices ?: emptyList()
                            val matched = connectedList.firstOrNull { dev ->
                                val mac = dev.address?.uppercase() ?: ""
                                savedMacs.any { it == mac }
                            }
                            if (matched != null) {
                                val pSlot = resolveCarBtSlotForMac(matched.address ?: "")
                                handler.post {
                                    val wasConnected = isCarBtConnected
                                    isCarBtConnected = true
                                    if (pSlot == 1 || pSlot == 2) connectedCarBtSlot = pSlot
                                    if ((triggerTransition || !wasConnected) && !btDeniedUntilDisconnect && userActivityState != STATE_IN_CAR) {
                                        onCarBluetoothConnected()
                                    }
                                }
                            } else if (promptUnknown) {
                                val unknownDev = connectedList.firstOrNull { dev ->
                                    val mac = dev.address?.trim()?.uppercase() ?: ""
                                    mac.isNotEmpty() && resolveCarBtSlotForMac(mac) == 0 && !isBtMacIgnored(mac)
                                }
                                if (unknownDev != null) {
                                    val uMac = unknownDev.address?.trim()?.uppercase() ?: ""
                                    val uName = safeReadBtDeviceName(unknownDev, uMac)
                                    handler.post {
                                        if (uMac.isNotEmpty() && resolveCarBtSlotForMac(uMac) == 0 && !isBtMacIgnored(uMac)) {
                                            activelyConnectedUnknownBtMacs.add(uMac)
                                            promptUnknownCarBluetooth(uMac, uName)
                                        }
                                    }
                                }
                            }
                        } catch (_: Exception) {
                        } finally {
                            try { adapter.closeProfileProxy(p, proxy) } catch (_: Exception) {}
                        }
                    }
                    override fun onServiceDisconnected(p: Int) {}
                }, profile)
            }
        } catch (_: Exception) {}
    }

    private fun registerStepSensors() {
        try {
            if (sensorManager == null) {
                sensorManager = getSystemService(Context.SENSOR_SERVICE) as? SensorManager
            }
            val hasActivityPerm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                ContextCompat.checkSelfPermission(this, Manifest.permission.ACTIVITY_RECOGNITION) == PackageManager.PERMISSION_GRANTED
            } else {
                true
            }
            if (!hasActivityPerm) return

            if (stepCounterSensor == null) {
                stepCounterSensor = sensorManager?.getDefaultSensor(Sensor.TYPE_STEP_COUNTER)
            }
            if (stepCounterSensor != null && !stepCounterRegistered) {
                val ok = sensorManager?.registerListener(this, stepCounterSensor, SensorManager.SENSOR_DELAY_FASTEST) ?: false
                if (ok) {
                    stepCounterRegistered = true
                    hasStepHardware = true
                }
            }

            if (stepDetectorSensor == null) {
                stepDetectorSensor = sensorManager?.getDefaultSensor(Sensor.TYPE_STEP_DETECTOR)
            }
            if (stepDetectorSensor != null && !stepDetectorRegistered) {
                val ok = sensorManager?.registerListener(this, stepDetectorSensor, SensorManager.SENSOR_DELAY_FASTEST, 0) ?: false
                if (ok) {
                    stepDetectorRegistered = true
                    hasStepHardware = true
                }
            }
        } catch (_: Exception) {}
    }

    private fun updateDynamicAccelerometerRegistration(shouldListen: Boolean) {
        try {
            if (sensorManager == null) {
                sensorManager = getSystemService(Context.SENSOR_SERVICE) as? SensorManager
            }
            if (shouldListen && !accelListenerRegistered) {
                if (accelerometerSensor == null) {
                    accelerometerSensor = sensorManager?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
                }
                if (accelerometerSensor != null) {
                    gravInitialized = false
                    inertialWakeupHits = 0
                    accelListenerRegistered = sensorManager?.registerListener(
                        this,
                        accelerometerSensor,
                        SensorManager.SENSOR_DELAY_NORMAL
                    ) ?: false
                }
            } else if (!shouldListen && accelListenerRegistered) {
                accelerometerSensor?.let { sensorManager?.unregisterListener(this, it) }
                accelListenerRegistered = false
                gravInitialized = false
                inertialWakeupHits = 0
            }
        } catch (_: Exception) {}
    }

    override fun onSensorChanged(event: SensorEvent?) {
        when (event?.sensor?.type) {
            Sensor.TYPE_STEP_DETECTOR -> {
                detectorStepsSinceLastCounterSync++
                val stepNs = if (event.timestamp > 0L) event.timestamp else SystemClock.elapsedRealtimeNanos()
                onHardwareStepsDetected(1, stepNs)
            }
            Sensor.TYPE_STEP_COUNTER -> {
                val rawTotal = event.values[0].toInt()
                val prev = lastStepCounterHardwareVal
                lastStepCounterHardwareVal = rawTotal
                lastStepCounterEventMs = System.currentTimeMillis()
                if (prev != null && rawTotal >= prev) {
                    val rawDelta = rawTotal - prev
                    val missed = (rawDelta - detectorStepsSinceLastCounterSync).coerceIn(0, 20)
                    detectorStepsSinceLastCounterSync = 0
                    if (missed > 0) {
                        onHardwareStepsDetected(missed, SystemClock.elapsedRealtimeNanos())
                    }
                } else {
                    detectorStepsSinceLastCounterSync = 0
                }
            }
            Sensor.TYPE_ACCELEROMETER -> {
                handleAccelerometerSample(event.values[0], event.values[1], event.values[2])
            }
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    private fun scheduleWalkStopTimeout() {
        stepStoppedRunnable?.let { handler.removeCallbacks(it) }
        stepStoppedRunnable = Runnable {
            val wasWalkingBeforeStop = isWalking
            isWalking = false
            recentWindowSteps = 0
            boutStepsSinceStationary = 0
            movingVerifyNextCooldownMs = 40_000L
            if (wasWalkingBeforeStop && !isOnFixedWifi() && userActivityState != STATE_IN_CAR) {
                gpsRestingAfterAnalysis = false
                evaluateNoFixedWifiAlgorithm()
            }
        }
        handler.postDelayed(stepStoppedRunnable!!, 6_000L)
    }

    private fun onHardwareStepsDetected(stepDelta: Int, eventElapsedNs: Long = SystemClock.elapsedRealtimeNanos()) {
        val now = System.currentTimeMillis()
        repeat(stepDelta.coerceIn(1, 20)) { rawRunCadenceTimesMs.add(now) }
        while (rawRunCadenceTimesMs.isNotEmpty() && (now - rawRunCadenceTimesMs.first()) > 12_000L) {
            rawRunCadenceTimesMs.removeAt(0)
        }
        val anyHighAccGps = gpsHighAccuracyActive || movingGpsVerifyActive || approachMonitorMode == 2
        // Se siamo già in marcia sopra Vmin con GPS attivo (e fuori In Auto), ignora i colpi di sospensione/pavé come passi
        if (userActivityState != STATE_IN_CAR && !isOnFixedWifi() && anyHighAccGps && currentSpeedKmh >= max(9.5f, getVMinRipartenzaKmh())) {
            return
        }
        sessionSteps += stepDelta
        if (userActivityState == STATE_IN_CAR && (isCarBtConnected || isDeviceCharging)) {
            inCarHadBtOrChargingInSession = true
        }
        if (departureCountdownRemainingSec > 0 &&
            departureTriggerSource == "gps" &&
            !isCarBtConnected &&
            !isDeviceCharging) {
            gpsCountdownSteps += stepDelta
            val reqStepsToAbort = if (preCountdownPedSteps6s >= 4) 4 else 6
            if (gpsCountdownSteps >= reqStepsToAbort) {
                val stepsAborted = gpsCountdownSteps
                val preSteps = preCountdownPedSteps6s
                stopDepartureCountdown(clearNotif = true, reason = "WALKING_DURING_GPS_CD")
                stopPassiveInCarLocation()
                inCarDepartureConfirmedForSession = false
                gpsRestingAfterAnalysis = true
                carPromptShownInCurrentBout = true
                pedestrianStepsSinceLastDeny = 0
                lastMovingVerifyCooldownMs = now
                movingVerifyNextCooldownMs = 90_000L
                isWalking = true
                lastStepTimestampMs = now
                scheduleWalkStopTimeout()
                updateDynamicAccelerometerRegistration(shouldListen = true)
                transitionUserState(STATE_MOVING)
                logDeviceTrace(
                    "DEV_CD_ABORT_WALKING",
                    "GPS",
                    mapOf("steps" to stepsAborted, "preSteps6s" to preSteps, "spd" to getRecentVehicleSpeedKmh()),
                    flushNow = true
                )
                persistAndBroadcastState(forceNotification = false)
                return
            }
        }
        if (!anyHighAccGps || currentSpeedKmh < 8.0f) {
            repeat(stepDelta.coerceIn(1, 6)) { recentRealStepTimesMs.add(now) }
            while (recentRealStepTimesMs.isNotEmpty() && (now - recentRealStepTimesMs.first()) > 8_000L) {
                recentRealStepTimesMs.removeAt(0)
            }
            if (lastInCarDenyMs > 0L || carPromptShownInCurrentBout) {
                pedestrianStepsSinceLastDeny += stepDelta
                // Se l'utente è sceso da bus/taxi e ha fatto >= 20 passi reali a piedi, riabilita subito il rilevamento auto
                if (pedestrianStepsSinceLastDeny >= 20) {
                    lastInCarDenyMs = 0L
                    carPromptShownInCurrentBout = false
                    pedestrianStepsSinceLastDeny = 0
                }
            }
        }

        if (isOnFixedWifi()) {
            resetAnchoredStepsCounter()
            lastStepTimestampMs = now
            persistAndBroadcastState(forceNotification = false)
            return
        }

        if (isCarBtConnected) {
            resetAnchoredStepsCounter()
            lastStepTimestampMs = now
            persistAndBroadcastState(forceNotification = false)
            return
        }

        // Soglia Npassi + reset T0passi (su eventi passo) solo se ancorato a Casa/Lavoro senza Wi-Fi
        if (isAnchoredWithoutFixedWifi()) {
            lastStepTimestampMs = now
            anchoredStepCount += stepDelta
            boutStepsSinceStationary += stepDelta

            anchoredStepResetRunnable?.let { handler.removeCallbacks(it) }
            val threshold = getNPassi()
            if (anchoredStepCount >= threshold) {
                val shouldTriggerHomeExit = hasActiveParking() && !homeExitPromptShownForSession
                anchoredStepResetRunnable = null
                anchoredStepCount = 0
                anchoredStationaryState = null
                recentWindowSteps = threshold
                isWalking = true
                if (shouldTriggerHomeExit) {
                    homeExitPromptShownForSession = true
                    lastHomeExitPromptMs = now
                }
                scheduleWalkStopTimeout()
                evaluateNoFixedWifiAlgorithm()
                if (shouldTriggerHomeExit) {
                    triggerHomeExitReleasePrompt()
                }
            } else {
                anchoredStepResetRunnable = Runnable {
                    anchoredStepResetRunnable = null
                    anchoredStepCount = 0
                    boutStepsSinceStationary = 0
                    recentWindowSteps = 0
                    persistAndBroadcastState(forceNotification = false)
                }
                handler.postDelayed(anchoredStepResetRunnable!!, getT0PassiSec() * 1000L)
                persistAndBroadcastState(forceNotification = false)
            }
            return
        }

        boutStepsSinceStationary += stepDelta
        if (now - lastStepTimestampMs > 5_000L) {
            recentWindowSteps = stepDelta
        } else {
            recentWindowSteps += stepDelta
        }
        lastStepTimestampMs = now
        scheduleWalkStopTimeout()

        if (userActivityState == STATE_CO_MOVING) {
            coTravelStepsSinceCheck += stepDelta
            if (coTravelStepsSinceCheck >= prefs.getInt("n_passi", 50).coerceIn(5, 500)) { coTravelStepsSinceCheck = 0; startCoTravelSpotCheckGps("NPASSI") }
            persistAndBroadcastState(forceNotification = false)
            return
        }
        if (userActivityState == STATE_IN_CAR) {
            if (departureCountdownRemainingSec > 0 || isDeviceCharging || (isCarBtConnected && !btDeniedUntilDisconnect)) {
                // In auto con cavo di ricarica o BT connesso (o durante Tcountdown), vibrazioni stradali/traffico lento non attivano mai Canale C né uscita a piedi
                persistAndBroadcastState(forceNotification = false)
            } else if (inCarDepartureConfirmedForSession) {
                handleCanaleCStepInCar(stepDelta, eventElapsedNs)
            } else if (recentWindowSteps >= 8) {
                stopPassiveInCarLocation()
                isWalking = true
                gpsRestingAfterAnalysis = false
                evaluateNoFixedWifiAlgorithm()
            } else {
                persistAndBroadcastState(forceNotification = false)
            }
            return
        }

        if ((gpsHighAccuracyActive || movingGpsVerifyActive || approachMonitorMode == 2) && currentSpeedKmh >= max(9.5f, getVMinRipartenzaKmh())) {
            return
        }

        if (recentWindowSteps >= 3) {
            if (!isWalking) {
                movingWalkStartMs = now
                carPromptShownInCurrentBout = false
            }
            isWalking = true
            evaluateNoFixedWifiAlgorithm()
            // Copre anche Scenario D: stallo attivo > 130m (approachMonitorMode != 2) con vibrazioni stradali
            val needsPeriodicVehicleCheck = !gpsHighAccuracyActive && !movingGpsVerifyActive && approachMonitorMode != 2
            if (needsPeriodicVehicleCheck && (now - movingWalkStartMs) >= 14_000L && (now - lastMovingVerifyCooldownMs) >= movingVerifyNextCooldownMs) {
                startMovingVehicleVerifyGps()
            }
        } else {
            persistAndBroadcastState(forceNotification = false)
        }
    }

    private fun handleAccelerometerSample(ax: Float, ay: Float, az: Float) {
        if (isOnFixedWifi() || isCarBtConnected || isDeviceCharging || isWalking || gpsHighAccuracyActive || userActivityState == STATE_IN_CAR || !gpsRestingAfterAnalysis) {
            return
        }
        if (isAnchoredWithoutFixedWifi() && (System.currentTimeMillis() - lastStepTimestampMs) < 3_000L) {
            return
        }
        if (!gravInitialized) {
            gravX = ax
            gravY = ay
            gravZ = az
            gravInitialized = true
            return
        }
        gravX = 0.9f * gravX + 0.1f * ax
        gravY = 0.9f * gravY + 0.1f * ay
        gravZ = 0.9f * gravZ + 0.1f * az
        val lx = ax - gravX
        val ly = ay - gravY
        val lz = az - gravZ
        val linearAcc = sqrt(lx * lx + ly * ly + lz * lz)

        val nearCarForWake = hasActiveParking() && (lastDistanceFromCarMeters == null || lastDistanceFromCarMeters!! <= 130f)
        val accWakeThreshold = when {
            nearCarForWake -> 0.58f
            hasActiveParking() -> 0.85f
            else -> 1.10f
        }
        if (linearAcc > accWakeThreshold) {
            val now = System.currentTimeMillis()
            if (now - lastInertialHitMs > 3_000L) {
                inertialWakeupHits = 1
            } else {
                inertialWakeupHits++
            }
            lastInertialHitMs = now
            if (inertialWakeupHits >= 2) {
                inertialWakeupHits = 0
                gpsRestingAfterAnalysis = false
                updateDynamicAccelerometerRegistration(shouldListen = false)
                startNoStepGpsWindow(cycleIndex = 0)
            }
        }
    }

    private fun isWifiTransportConnected(): Boolean {
        return try {
            val cm = connectivityManager ?: (getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager)
            val net = cm?.activeNetwork ?: return false
            val caps = cm.getNetworkCapabilities(net) ?: return false
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
        } catch (_: Exception) {
            false
        }
    }

    private fun cleanValidWifiSsid(raw: String?): String? {
        val s = raw?.replace("\"", "")?.trim() ?: return null
        if (s.isEmpty() || s == "0x" || s.equals("<unknown ssid>", ignoreCase = true) || s.equals("unknown ssid", ignoreCase = true)) {
            return null
        }
        return s
    }

    private fun cancelPendingUnknownWifiPrompt(dismissNotification: Boolean = true) {
        unknownWifiPromptRunnable?.let { handler.removeCallbacks(it) }
        unknownWifiPromptRunnable = null
        unknownWifiCandidateSsid = null
        pendingUnknownWifiSsid = null
        if (dismissNotification) {
            try {
                (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(WIFI_PROMPT_NOTIF_ID)
            } catch (_: Exception) {}
        }
    }

    private fun detectActiveWifiSsid(): String? {
        if (!isWifiTransportConnected()) {
            lastCallbackWifiSsid = null
            return null
        }

        try {
            val cm = connectivityManager ?: (getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager)
            val caps = cm?.getNetworkCapabilities(cm.activeNetwork)
            if (caps != null && caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val wifiInfo = caps.transportInfo as? WifiInfo
                val s = cleanValidWifiSsid(wifiInfo?.ssid)
                if (s != null) {
                    lastCallbackWifiSsid = s
                    return s
                }
            }
        } catch (_: Exception) {}

        try {
            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            @Suppress("DEPRECATION")
            val s = cleanValidWifiSsid(wm?.connectionInfo?.ssid)
            if (s != null) {
                lastCallbackWifiSsid = s
                return s
            }
        } catch (_: Exception) {}

        val cached = cleanValidWifiSsid(lastCallbackWifiSsid)
        if (cached != null) return cached

        val uiSsid = cleanValidWifiSsid(prefs.getString("ui_wifi_ssid", null))
        if (uiSsid != null) return uiSsid

        return null
    }

    private fun isHomeWifi(ssid: String?): Boolean {
        val clean = ssid?.replace("\"", "")?.trim() ?: return false
        if (clean.isEmpty()) return false
        return splitCsv(prefs.getString("home_wifi_ssid", "")).any { it.equals(clean, ignoreCase = true) }
    }

    private fun isWorkWifi(ssid: String?): Boolean {
        val clean = ssid?.replace("\"", "")?.trim() ?: return false
        if (clean.isEmpty()) return false
        return splitCsv(prefs.getString("work_wifi_ssid", "")).any { it.equals(clean, ignoreCase = true) }
    }

    private fun isOnFixedWifi(): Boolean {
        if (!isWifiTransportConnected()) {
            activeWifiIsFixed = false
            currentConnectedWifiSsid = null
            return false
        }
        val s = detectActiveWifiSsid()
        currentConnectedWifiSsid = s
        if (!s.isNullOrEmpty()) {
            activeWifiIsFixed = isHomeWifi(s) || isWorkWifi(s)
            return activeWifiIsFixed
        }
        return activeWifiIsFixed
    }

    private fun isIgnoredWifiSsid(ssid: String): Boolean {
        val set = prefs.getStringSet("ignored_wifis", emptySet()) ?: emptySet()
        return set.any { it.equals(ssid, ignoreCase = true) }
    }

    private fun evaluateConnectedWifiState() {
        val wifiConnected = isWifiTransportConnected()
        val ssid = if (wifiConnected) detectActiveWifiSsid() else null
        currentConnectedWifiSsid = ssid
        if (userActivityState == STATE_CO_MOVING) {
            if (isHomeWifi(ssid) || isWorkWifi(ssid)) { activeWifiIsFixed = true; scheduleCoTravelWifiDetach(if (isHomeWifi(ssid)) STATE_AT_HOME else STATE_AT_WORK) }
            else { activeWifiIsFixed = false; cancelCoTravelWifiDetach(); cancelPendingUnknownWifiPrompt(dismissNotification = true) }
            persistAndBroadcastState(forceNotification = false)
            return
        }

        if (isHomeWifi(ssid) || isWorkWifi(ssid)) {
            val targetState = if (isHomeWifi(ssid)) STATE_AT_HOME else STATE_AT_WORK
            activeWifiIsFixed = true
            anchoredStationaryState = targetState
            cancelPendingUnknownWifiPrompt(dismissNotification = true)
            noStepGpsCycleCount = 0
            gpsRestingAfterAnalysis = false
            carPromptShownInCurrentBout = false
            resetAnchoredStepsCounter()
            boutStepsSinceStationary = 0
            recentWindowSteps = 0
            currentSpeedKmh = 0f
            val wasConfirmedInCarBeforeWifi = (userActivityState == STATE_IN_CAR && inCarDepartureConfirmedForSession)
            lastInCarDenyMs = 0L
            deferredChargingCheckRunnable?.let { handler.removeCallbacks(it); deferredChargingCheckRunnable = null }
            stopMovingVerifyGps()
            stopNoStepGpsWindow()
            stopDepartureCountdown(clearNotif = true, reason = "FIXED_WIFI_ARRIVAL")
            inCarDepartureConfirmedForSession = false
            stopPassiveInCarLocation()
            if (wasConfirmedInCarBeforeWifi) {
                logDeviceTrace("DEV_STATE_EXIT_IN_CAR", "FIXED_WIFI_ARRIVAL", mapOf("ssid" to currentConnectedWifiSsid), flushNow = true)
            }
            if (wasConfirmedInCarBeforeWifi && activeCaptureChannel.isEmpty()) {
                startOneShotParkingCapture(channel = "WIFI_ARRIVAL", detectionMethod = "AUTO_WIFI_ARRIVAL", timeoutMs = 6_500L)
            }
            if (isDeviceCharging) {
                chargingIgnoredUntilUnplug = true
                chargingSessionHandled = true
            }
            updateDynamicAccelerometerRegistration(shouldListen = false)
            prefs.edit().putBoolean("prompt_release", false).apply()
            cancelReleasePromptNotification()

            val nowRearmMs = System.currentTimeMillis()
            val hasSessionMuteOrEscalation = isDenyReleaseMuteActive(nowRearmMs) ||
                isReleasePromptDeniedForSession() ||
                getGeofencePromptCount() > 0 ||
                getGeofenceNextRetryAtMs() > 0L
            if ((promptShownForCurrentSession || homeExitPromptShownForSession || isLeavingSoonActive || graceRearmRunnable != null || hasSessionMuteOrEscalation) && homeRearmRunnable == null) {
                val remainingMuteMs = if (isDenyReleaseMuteActive(nowRearmMs)) {
                    (denyReleaseMuteUntilMs - nowRearmMs).coerceAtLeast(0L)
                } else 0L
                val rearmDelayMs = (remainingMuteMs + 1_000L).coerceAtLeast(30_000L)
                homeRearmRunnable = Runnable {
                    homeRearmRunnable = null
                    if (isOnFixedWifi()) {
                        val hadDenyMute = isDenyReleaseMuteActive()
                        val hadSessionDenied = isReleasePromptDeniedForSession()
                        val hadGeofenceEscalation = getGeofencePromptCount() > 0 || getGeofenceNextRetryAtMs() > 0L
                        cancelGracePeriodRearm()
                        isLeavingSoonActive = false
                        lastSentEtaMinutes = -1
                        clearDenyReleaseMute()
                        promptShownForCurrentSession = false
                        precisionGateSuppressedForSession = false
                        canSpatialRearmOnExit = false
                        pendingGraceInitialInsideCheck = false
                        outsideRearmStreak = 0
                        armedForDeparturePrompt = true
                        resetHomeExitSessionFlags()
                        prefs.edit().putBoolean("prompt_release", false).apply()
                        if (hadDenyMute || hadSessionDenied || hadGeofenceEscalation) {
                            logDeviceTrace(
                                "DEV_HOME_WIFI_REARM_CLEAR_MUTE",
                                "FIXED_WIFI_REARM",
                                mapOf(
                                    "ssid" to currentConnectedWifiSsid,
                                    "hadDenyMute" to hadDenyMute,
                                    "hadSessionDenied" to hadSessionDenied,
                                    "hadGeofenceEscalation" to hadGeofenceEscalation
                                ),
                                flushNow = true
                            )
                        }
                    }
                }
                handler.postDelayed(homeRearmRunnable!!, rearmDelayMs)
            }

            transitionUserState(targetState)
            return
        }

        if (ssid == null && wifiConnected && activeWifiIsFixed) {
            persistAndBroadcastState(forceNotification = false)
            return
        }
        if (activeWifiIsFixed) {
            lastFixedWifiExitMs = System.currentTimeMillis()
        }
        activeWifiIsFixed = false

        homeRearmRunnable?.let {
            handler.removeCallbacks(it)
            homeRearmRunnable = null
        }

        val blockedForWifiPrompt = isWalking ||
            isDenyReleaseMuteActive() ||
            userActivityState == STATE_IN_CAR ||
            (isCarBtConnected && !btDeniedUntilDisconnect) ||
            (isDeviceCharging && !chargingIgnoredUntilUnplug) ||
            isLeavingSoonActive ||
            isScheduledWindowPinActive ||
            prefs.getBoolean("prompt_release", false) ||
            (System.currentTimeMillis() - lastFixedWifiExitMs) < 90_000L

        if (ssid.isNullOrEmpty()) {
            cancelPendingUnknownWifiPrompt(dismissNotification = true)
        } else if (isIgnoredWifiSsid(ssid) || blockedForWifiPrompt) {
            cancelPendingUnknownWifiPrompt(dismissNotification = false)
        } else if (!ssid.equals(lastPromptedWifiSsid, ignoreCase = true)) {
            if (!ssid.equals(unknownWifiCandidateSsid, ignoreCase = true) || unknownWifiPromptRunnable == null) {
                unknownWifiPromptRunnable?.let { handler.removeCallbacks(it) }
                unknownWifiCandidateSsid = ssid
                val targetSsid = ssid
                val r = Runnable {
                    unknownWifiPromptRunnable = null
                    val curSsid = if (isWifiTransportConnected()) detectActiveWifiSsid() else null
                    val stillBlocked = isWalking ||
                        isDenyReleaseMuteActive() ||
                        userActivityState == STATE_IN_CAR ||
                        (isCarBtConnected && !btDeniedUntilDisconnect) ||
                        (isDeviceCharging && !chargingIgnoredUntilUnplug) ||
                        isLeavingSoonActive ||
                        isScheduledWindowPinActive ||
                        prefs.getBoolean("prompt_release", false)
                    if (!curSsid.isNullOrEmpty() &&
                        curSsid.equals(targetSsid, ignoreCase = true) &&
                        !isHomeWifi(curSsid) &&
                        !isWorkWifi(curSsid) &&
                        !isIgnoredWifiSsid(curSsid) &&
                        !stillBlocked &&
                        !curSsid.equals(lastPromptedWifiSsid, ignoreCase = true)
                    ) {
                        pendingUnknownWifiSsid = curSsid
                        lastPromptedWifiSsid = curSsid
                        showUnknownWifiPromptNotification(curSsid)
                    }
                }
                unknownWifiPromptRunnable = r
                handler.postDelayed(r, 45_000L)
            }
        }

        evaluateNoFixedWifiAlgorithm()
    }

    private fun evaluateNoFixedWifiAlgorithm() {
        if (isOnFixedWifi()) return
        if (userActivityState == STATE_CO_MOVING) {
            if (isCarBtConnected && !btDeniedUntilDisconnect) scheduleCoTravelBtVerifyCheck()
            stopNoStepGpsWindow(); stopMovingVerifyGps(); stopGeofenceApproachMonitor()
            return
        }

        if (isCarBtConnected) {
            if (!btDeniedUntilDisconnect) {
                if (userActivityState != STATE_IN_CAR || (!inCarDepartureConfirmedForSession && departureCountdownRemainingSec <= 0)) {
                    enterInCarWithDepartureCountdown(source = "bt")
                }
            } else {
                stopNoStepGpsWindow()
                updateDynamicAccelerometerRegistration(shouldListen = false)
                val target = anchoredStationaryState ?: STATE_STILL
                if (userActivityState != target) transitionUserState(target)
            }
            return
        }

        if (isWalking) {
            if (isDeviceCharging && !chargingSessionHandled && deferredChargingCheckRunnable == null) {
                chargingIgnoredUntilUnplug = true
                chargingSessionHandled = true
            }
            anchoredStationaryState = null
            noStepGpsCycleCount = 0
            gpsRestingAfterAnalysis = false
            cabinBoardingArmedInCurrentStill = false
            cabinBoardingConsumedForStillSession = false
            stopNoStepGpsWindow()
            updateDynamicAccelerometerRegistration(shouldListen = false)
            transitionUserState(STATE_MOVING)
            return
        }

        if (isDeviceCharging) {
            if (!chargingIgnoredUntilUnplug && !isAnchoredWithoutFixedWifi()) {
                chargingSessionHandled = true
                if (userActivityState != STATE_IN_CAR || (!inCarDepartureConfirmedForSession && departureCountdownRemainingSec <= 0)) {
                    enterInCarWithDepartureCountdown(source = "charging")
                }
            } else {
                stopNoStepGpsWindow()
                updateDynamicAccelerometerRegistration(shouldListen = false)
                val stationaryTarget = anchoredStationaryState ?: STATE_STILL
                if (userActivityState != stationaryTarget) {
                    transitionUserState(stationaryTarget)
                } else {
                    persistAndBroadcastState(forceNotification = false)
                }
            }
            return
        }

        if (userActivityState == STATE_IN_CAR) {
            stopNoStepGpsWindow()
            updateDynamicAccelerometerRegistration(shouldListen = false)
            persistAndBroadcastState(forceNotification = false)
            return
        }

        // Canale 2 Sensori: no Wi-Fi, no Bluetooth, no Ricarica, no Passi -> finestra precisione GPS (Tgps_senzapasso)
        val stationaryTarget = anchoredStationaryState ?: STATE_STILL
        val hadWarmApproachGps = (approachMonitorMode == 2)
        if (userActivityState != stationaryTarget) {
            transitionUserState(stationaryTarget)
        }

        if (!gpsHighAccuracyActive && !gpsRestingAfterAnalysis) {
            if (hadWarmApproachGps && lastHighAccGnssLockMs > 0L) {
                gnssWarmupAnchorNeeded = false
                lastKnownUserLocation?.let { curLoc ->
                    if (isLocationFresh(curLoc, 8L) && curLoc.accuracy <= 28f) {
                        preDepartureAnchorLat = curLoc.latitude
                        preDepartureAnchorLon = curLoc.longitude
                        preDepartureAnchorMs = curLoc.elapsedRealtimeNanos / 1_000_000L
                    }
                }
            }
            updateDynamicAccelerometerRegistration(shouldListen = false)
            startNoStepGpsWindow(cycleIndex = 0)
        } else {
            updateDynamicAccelerometerRegistration(shouldListen = gpsRestingAfterAnalysis)
            persistAndBroadcastState(forceNotification = false)
        }
    }

    private fun transitionUserState(newState: String) {
        if (userActivityState == STATE_IN_CAR &&
            newState != STATE_IN_CAR &&
            newState != STATE_CO_MOVING &&
            !isOnFixedWifi() &&
            !activeWifiIsFixed &&
            (inCarDepartureConfirmedForSession || departureCountdownRemainingSec > 0 || (isCarBtConnected && !btDeniedUntilDisconnect) || (isDeviceCharging && !chargingIgnoredUntilUnplug))
        ) {
            logDeviceTrace("DEV_MORATORIUM_HOLD", "BLOCK_STATE_EXIT", mapOf("blockedTarget" to newState, "inCarConf" to inCarDepartureConfirmedForSession, "remSec" to departureCountdownRemainingSec, "btConn" to isCarBtConnected, "charging" to isDeviceCharging, "spd" to getRecentVehicleSpeedKmh()))
            return
        }
        val changed = (userActivityState != newState)
        userActivityState = newState

        if (newState == STATE_AT_HOME || newState == STATE_AT_WORK || newState == STATE_STILL) {
            armedForDeparturePrompt = true
        }

        if (newState == STATE_MOVING) {
            lastMovingStateMs = System.currentTimeMillis()
            cabinBoardingArmedInCurrentStill = false
            cabinBoardingConsumedForStillSession = false
        }

        if (newState != STATE_IN_CAR) stopCoTravelLeaderHeartbeat()
        if (newState == STATE_IN_CAR) {
            clearCabinBoardingWindow(); stopGeofenceApproachMonitor()
            if (shouldRunCoTravelChecks()) { sendCoTravelPingAsync("IN_CAR", bestAvailableCoTravelLocation()); startCoTravelLeaderHeartbeat() }
        } else if (newState == STATE_MOVING && !isOnFixedWifi() && hasActiveParking()) {
            updateGeofenceApproachMonitor(triggerImmediateCheck = true)
        } else {
            stopGeofenceApproachMonitor()
        }

        persistAndBroadcastState(forceNotification = changed)
    }

    private fun startNoStepGpsWindow(cycleIndex: Int) {
        if (isOnFixedWifi() || isCarBtConnected || isDeviceCharging || isWalking || userActivityState == STATE_IN_CAR) return
        val hasFine = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val hasCoarse = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (!hasFine && !hasCoarse) {
            transitionUserState(STATE_STILL)
            return
        }

        stopNoStepGpsWindow()
        gpsHighAccuracyActive = true
        noStepGpsCycleCount = cycleIndex
        val boardingNow = userActivityState == STATE_STILL && isCabinBoardingWindowActive()
        gpsWindowRemainingSec = if (boardingNow) max(getTGpsNoStepSec(), getTImbarcoAutoSec()) else getTGpsNoStepSec()
        gpsWindowSamples.clear()
        currentSpeedKmh = 0f

        try {
            val req = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 1000L)
                .setMinUpdateIntervalMillis(500L)
                .build()
            fusedLocationClient.requestLocationUpdates(req, fusedLocationCallback, Looper.getMainLooper())
        } catch (_: SecurityException) {} catch (_: Exception) {}

        gpsWindowTickRunnable = object : Runnable {
            override fun run() {
                if (isOnFixedWifi() || isCarBtConnected || isDeviceCharging || isWalking || userActivityState == STATE_IN_CAR) {
                    stopNoStepGpsWindow()
                    evaluateConnectedWifiState()
                    return
                }
                gpsWindowRemainingSec--
                if (gpsWindowRemainingSec <= 0) {
                    evaluateNoStepGpsWindowResult()
                } else {
                    persistAndBroadcastState(forceNotification = false)
                    handler.postDelayed(this, 1000L)
                }
            }
        }
        persistAndBroadcastState(forceNotification = true)
        handler.postDelayed(gpsWindowTickRunnable!!, 1000L)
    }

    private fun evaluateNoStepGpsWindowResult() {
        var vMedia = 0f
        var vIst = currentSpeedKmh
        var netMeters = 0f
        var minReliableDisp = 25f

        val evalSamples = gpsWindowSamples.lastOrNull()?.let { lastSample ->
            gpsWindowSamples.filter { (lastSample.timestampMs - it.timestampMs) <= 30_000L }
        } ?: emptyList()

        if (evalSamples.size >= 2) {
            val first = evalSamples.first()
            val last = evalSamples.last()
            val elapsedSec = max(1L, (last.timestampMs - first.timestampMs) / 1000L)
            val distArr = FloatArray(1)
            Location.distanceBetween(first.lat, first.lon, last.lat, last.lon, distArr)
            netMeters = distArr[0]
            val netAvgKmh = (netMeters / elapsedSec) * 3.6f
            val dopplerAvgKmh = evalSamples.map { it.speedKmh }.average().toFloat()
            minReliableDisp = max(25f, first.accuracy + last.accuracy)
            vMedia = if (netMeters > minReliableDisp) max(netAvgKmh, dopplerAvgKmh) else dopplerAvgKmh

            val tail = evalSamples.takeLast(2)
            vIst = tail.map { it.speedKmh }.average().toFloat()
        } else if (evalSamples.size == 1) {
            vMedia = evalSamples.first().speedKmh
            vIst = evalSamples.first().speedKmh
        }

        currentSpeedKmh = vIst

        if (vMedia <= 1.5f || (gpsWindowSamples.size >= 2 && netMeters <= minReliableDisp && vIst <= 10.0f)) {
            val stillBoardingActive = userActivityState == STATE_STILL && isCabinBoardingWindowActive()
            if (stillBoardingActive) {
                gpsRestingAfterAnalysis = false
                if (preDepartureAnchorLat == null) {
                    lastKnownUserLocation?.let { curLoc ->
                        if (curLoc.accuracy <= 32f) {
                            preDepartureAnchorLat = curLoc.latitude
                            preDepartureAnchorLon = curLoc.longitude
                            preDepartureAnchorMs = curLoc.elapsedRealtimeNanos / 1_000_000L
                        }
                    }
                }
                if (gpsWindowRemainingSec > 1) {
                    persistAndBroadcastState(forceNotification = false)
                    return
                }
                clearCabinBoardingWindow(consumeStillSession = true)
            }
            val stationaryTarget = anchoredStationaryState ?: STATE_STILL
            stopNoStepGpsWindow()
            noStepGpsCycleCount = 0
            gpsRestingAfterAnalysis = true
            carPromptShownInCurrentBout = false
            boutStepsSinceStationary = 0
            updateDynamicAccelerometerRegistration(shouldListen = true)
            transitionUserState(stationaryTarget)
            return
        }

        val paramVMin = getVMinRipartenzaKmh()
        val paramDMin = max(minReliableDisp, getDMinRipartenzaM().toFloat())
        val reliableVehicleMotion = netMeters >= paramDMin && vIst >= paramVMin && (vMedia >= paramVMin * 0.85f || noStepGpsCycleCount >= 1)
        if (!reliableVehicleMotion && isAnchoredWithoutFixedWifi()) {
            // Non azzerare anchoredStationaryState/Npassi per camminata lenta o drift GPS indoor: attende Npassi o partenza auto reale
            if (noStepGpsCycleCount < 1 && vIst > 6.0f) {
                startNoStepGpsWindow(cycleIndex = 1)
            } else {
                val keepAnchored = anchoredStationaryState ?: STATE_AT_HOME
                stopNoStepGpsWindow()
                noStepGpsCycleCount = 0
                gpsRestingAfterAnalysis = true
                updateDynamicAccelerometerRegistration(shouldListen = true)
                transitionUserState(keepAnchored)
            }
            return
        }

        resetAnchoredStepsCounter()
        anchoredStationaryState = null

        val nowMotionMs = System.currentTimeMillis()
        val rProsJogM = getRProssimitaStalloM().toFloat()
        val recentlyAtParkedStall = (nowMotionMs - max(lastNearStallP1Ms, lastNearStallP2Ms)) <= (getTImbarcoAutoSec() * 1000L)
        val nearForJogCheck = hasActiveParking() && (
            isLeavingSoonActive ||
            passedThroughStall ||
            isCabinBoardingWindowActive() ||
            recentlyAtParkedStall ||
            (lastDistanceFromCarMeters != null && lastDistanceFromCarMeters!! <= rProsJogM)
        )
        if (reliableVehicleMotion && !isActiveJoggingBlockingGpsInCar(vIst, nearForJogCheck, nowMotionMs)) {
            val postParkRemSec = getPostParkGpsMoratoriumRemainingSec(nowMotionMs)
            clearCabinBoardingWindow(consumeStillSession = true)
            stopNoStepGpsWindow()
            noStepGpsCycleCount = 0
            if (postParkRemSec > 0) {
                if (nowMotionMs - lastPostParkMoratoriumLogMs >= 15_000L) {
                    lastPostParkMoratoriumLogMs = nowMotionMs
                    logDeviceTrace("DEV_GPS_MORATORIUM_BLOCK", "NO_STEP_GPS", mapOf("remSec" to postParkRemSec, "spd" to ((vIst * 10f).toInt() / 10.0), "tImbarcoSec" to getTImbarcoAutoSec()))
                }
                gpsRestingAfterAnalysis = true
                updateDynamicAccelerometerRegistration(shouldListen = true)
                transitionUserState(STATE_MOVING)
            } else if (!carPromptShownInCurrentBout && !isGpsInCarBlockedByRecentDeny()) {
                carPromptShownInCurrentBout = true
                enterInCarWithDepartureCountdown(source = "gps")
            } else {
                gpsRestingAfterAnalysis = true
                updateDynamicAccelerometerRegistration(shouldListen = true)
                transitionUserState(STATE_MOVING)
            }
            return
        }

        if (noStepGpsCycleCount < 1) {
            transitionUserState(STATE_MOVING)
            startNoStepGpsWindow(cycleIndex = 1)
        } else {
            stopNoStepGpsWindow()
            noStepGpsCycleCount = 0
            gpsRestingAfterAnalysis = true
            updateDynamicAccelerometerRegistration(shouldListen = true)
            transitionUserState(STATE_MOVING)
        }
    }

    private fun resetGnssMotionBuffer(requireWarmup: Boolean = true) {
        recentMotionSamples.clear()
        consecutiveDepartureFixes.clear()
        preDepartureAnchorLat = null
        preDepartureAnchorLon = null
        preDepartureAnchorMs = 0L
        if (requireWarmup) {
            gnssWarmupAnchorNeeded = true
        }
    }

    private fun stopNoStepGpsWindow() {
        gpsWindowTickRunnable?.let { handler.removeCallbacks(it) }
        gpsWindowTickRunnable = null
        val wasActive = gpsHighAccuracyActive
        gpsHighAccuracyActive = false
        gpsWindowRemainingSec = 0
        try {
            fusedLocationClient.removeLocationUpdates(fusedLocationCallback)
        } catch (_: Exception) {}
        if (wasActive) {
            if (approachMonitorMode != 2 && !movingGpsVerifyActive) {
                resetGnssMotionBuffer(requireWarmup = true)
            }
            lastNotifiedGpsMode = null
        }
    }

    private fun handleFusedLocation(loc: Location) {
        lastKnownUserLocation = loc
        val instKmh = checkVehicleDepartureFromGps(loc)
        currentSpeedKmh = instKmh
        if (userActivityState == STATE_IN_CAR) return
        if (gpsHighAccuracyActive) {
            if (loc.accuracy <= 32f) {
                val fixMs = loc.elapsedRealtimeNanos / 1_000_000L
                if (gpsWindowSamples.isEmpty() || (fixMs - gpsWindowSamples.last().timestampMs) >= 600L) {
                    gpsWindowSamples.add(NativeGpsSample(fixMs, loc.latitude, loc.longitude, instKmh, loc.accuracy))
                }
            }
            persistAndBroadcastState(forceNotification = false)
        }
        evaluateDistanceToParkedCar(loc)
    }

    private fun evaluateScheduledMacroGeofence(loc: Location) {
        if (!isLeavingSoonActive && isScheduledLeavingSoon) isScheduledLeavingSoon = false
        if (isOnFixedWifi()) schedHomeExitReadyForMacro = false
        if (isDenyReleaseMuteActive() && !isLeavingSoonActive) {
            schedHomeExitReadyForMacro = false
            schedMacroStreak = 0
            schedMacroStartDist = -1f
            schedMacroPrevDist = -1f
            return
        }
        val coords = getParkedLatLon() ?: return
        val dist = distanceMetersBetween(loc.latitude, loc.longitude, coords.first, coords.second)
        val schedMacroR = ScheduledReleaseEngine.getMacroRadiusM(prefs)
        if (!isLeavingSoonActive && !isOnFixedWifi() && hasActiveParking() && schedHomeExitReadyForMacro) {
            if (isLocationFresh(loc, 25L) && loc.accuracy <= 65f) {
                if (dist <= schedMacroR) {
                    val hit = ScheduledReleaseEngine.tryConsumeEligibleOccurrence(this, prefs)
                    if (hit != null) {
                        schedHomeExitReadyForMacro = false
                        handleScheduledAutoConfirmRelease(hit, "SCHEDULED_HOME_EXIT", dist)
                        return
                    }
                } else if (dist > schedMacroR + 80f) {
                    schedHomeExitReadyForMacro = false
                }
            }
        }
        if (!isLeavingSoonActive && !isOnFixedWifi() && hasActiveParking() && userActivityState == STATE_MOVING &&
            dist <= schedMacroR && ScheduledReleaseEngine.hasEligibleOccurrence(this, prefs)) {
            applyApproachLocationRequest(2)
            if (isLocationFresh(loc, 18L) && loc.accuracy <= 35f && loc.time != schedLastMacroFixTime) {
                schedLastMacroFixTime = loc.time
                if (schedMacroStartDist < 0f) schedMacroStartDist = dist
                if (schedMacroPrevDist >= 0f && dist > schedMacroPrevDist + 4f) {
                    schedMacroStreak = 1
                    schedMacroStartDist = dist
                } else {
                    schedMacroStreak++
                }
                schedMacroPrevDist = dist
                if (schedMacroStreak >= 2 && ((schedMacroStartDist - dist) >= 10f || dist <= 60f)) {
                    val hit = ScheduledReleaseEngine.tryConsumeEligibleOccurrence(this, prefs)
                    if (hit != null) {
                        handleScheduledAutoConfirmRelease(hit, "SCHEDULED_MACRO_GEOFENCE", dist)
                        return
                    }
                }
            }
        } else if (dist > schedMacroR + 30f || userActivityState != STATE_MOVING) {
            schedMacroStreak = 0; schedMacroStartDist = -1f; schedMacroPrevDist = -1f
        }
        if (isLeavingSoonActive && isScheduledLeavingSoon && !isCarBtConnected && userActivityState != STATE_IN_CAR) {
            val effMaxEta = kotlin.math.max(ScheduledReleaseEngine.getMaxEtaCancelMin(prefs), kotlin.math.ceil(schedMacroR / 75.0).toInt() + 5)
            val curEta = computeEtaMinutes(dist)
            if (isLocationFresh(loc, 20L) && curEta > effMaxEta && loc.time != schedLastEtaFixTime) {
                schedLastEtaFixTime = loc.time
                schedMaxEtaStreak++
                if (schedMaxEtaStreak >= 2) {
                    revokeScheduledAutoLeavingSoon("MAX_ETA_EXCEEDED")
                }
            } else if (curEta <= effMaxEta) {
                schedMaxEtaStreak = 0
            }
        }
    }

    private fun handleApproachLocation(loc: Location) {
        lastKnownUserLocation = loc
        if (approachMonitorMode == 2) {
            val instKmh = checkVehicleDepartureFromGps(loc)
            currentSpeedKmh = instKmh
            if (userActivityState == STATE_IN_CAR) return
        } else {
            // Mode 1 (BALANCED_POWER): MAI alimentare il detector ripartenza (zero falsi positivi da salti cella/Wi-Fi).
            // Se però vede un chiaro movimento veloce, accende solo la finestra di verifica HIGH_ACCURACY (Scenario D).
            currentSpeedKmh = 0f
            if (!movingGpsVerifyActive && !gpsHighAccuracyActive && userActivityState == STATE_MOVING && !isOnFixedWifi() && !isGpsInCarBlockedByRecentDeny()) {
                val speedAccOk = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O && loc.hasSpeedAccuracy()) {
                    loc.speedAccuracyMetersPerSecond <= 3.0f
                } else true
                val hasFastDoppler = loc.hasSpeed() && speedAccOk && loc.accuracy <= 25f && (loc.speed * 3.6f) >= max(14f, getVMinRipartenzaKmh())
                var fastCoarseShift = false
                val prevM1 = mode1PrevLoc
                if (prevM1 != null && loc.accuracy <= 40f && prevM1.accuracy <= 40f) {
                    val dtS = (loc.elapsedRealtimeNanos - prevM1.elapsedRealtimeNanos) / 1_000_000_000.0f
                    if (dtS in 5.0f..25.0f) {
                        val dM = distanceMetersBetween(prevM1.latitude, prevM1.longitude, loc.latitude, loc.longitude)
                        if (dM >= max(95f, (loc.accuracy + prevM1.accuracy) * 2.2f) && ((dM / dtS) * 3.6f) in 25.0f..140.0f) {
                            fastCoarseShift = true
                        }
                    }
                }
                mode1PrevLoc = loc
                if (hasFastDoppler || fastCoarseShift) {
                    startMovingVehicleVerifyGps()
                }
            }
        }
        evaluateDistanceToParkedCar(loc)
        evaluateScheduledMacroGeofence(loc)
        persistAndBroadcastState(forceNotification = false)
    }

    private fun evaluateDistanceToParkedCar(loc: Location) {
        lastKnownUserLocation = loc
        val coords = getParkedLatLon() ?: run {
            lastDistanceFromCarMeters = null; stopGeofenceApproachMonitor(); return
        }
        val res = FloatArray(1)
        Location.distanceBetween(loc.latitude, loc.longitude, coords.first, coords.second, res)
        val dist = res[0]
        lastDistanceFromCarMeters = dist
        if (dist <= 30f) passedThroughStall = true
        if (getUserLevel() >= 3 && isAutoShareEnabled() &&
            passedThroughStall && isCarBtConnected && !btDeniedUntilDisconnect &&
            departureCountdownRemainingSec <= 0 && inCarDepartureConfirmedForSession && dist > 15f &&
            shouldExecuteAutoDepartureOnActiveParking()) {
            completeAutomaticVehicleDeparture(); return
        }
        val r = getGeofenceRadiusMeters()
        val nowMs = System.currentTimeMillis()
        if (isLocationFresh(loc, 20L) && loc.accuracy <= 65f) {
            if (pendingHomeExitFirstFixCheck) {
                pendingHomeExitFirstFixCheck = false
                if (dist <= r + 10f) {
                    awaitingGeofenceExitBeforeTrigger2 = true
                    wasOutsideGeofenceAfterHomeExit = false
                } else {
                    awaitingGeofenceExitBeforeTrigger2 = false
                    wasOutsideGeofenceAfterHomeExit = true
                }
            }
            if (pendingGraceInitialInsideCheck) {
                pendingGraceInitialInsideCheck = false
                canSpatialRearmOnExit = (dist <= r)
            }
        }
        val pendingHomeExitWait = pendingHomeExitFirstFixCheck && (nowMs - lastHomeExitPromptMs) < 35_000L
        val inHomeExitAntiOverlap = homeExitPromptShownForSession && ((nowMs - lastHomeExitPromptMs) < 15_000L || pendingHomeExitWait)

        val denyMuteActive = isDenyReleaseMuteActive(nowMs) || isPreReleaseGeofenceBlocked(nowMs)
        if (dist <= r) {
            outsideRearmStreak = 0
            if (isReleasePromptDeniedForSession()) {
                setDenyStartedInsideGeofence(true)
                canSpatialRearmOnExit = true
            } else if (isDenyReleaseMuteActive(nowMs) || (!pendingGraceInitialInsideCheck && !denyMuteActive && getGeofencePromptCount() == 0)) {
                canSpatialRearmOnExit = true
            }
            if (inHomeExitAntiOverlap && !wasOutsideGeofenceAfterHomeExit) {
                awaitingGeofenceExitBeforeTrigger2 = true
            }
        } else {
            if (homeExitPromptShownForSession && !pendingHomeExitWait && !wasOutsideGeofenceAfterHomeExit) {
                wasOutsideGeofenceAfterHomeExit = true
            }
            if (awaitingGeofenceExitBeforeTrigger2 && dist >= r + 20f && loc.accuracy <= 45f) {
                awaitingGeofenceExitBeforeTrigger2 = false
            }
        }

        val recentMove = (userActivityState == STATE_MOVING) ||
            (userActivityState == STATE_STILL && (nowMs - lastMovingStateMs) < 25_000L)
        val canFireGeofenceTrigger = !denyMuteActive &&
            !promptShownForCurrentSession &&
            !isLeavingSoonActive &&
            !inHomeExitAntiOverlap &&
            !awaitingGeofenceExitBeforeTrigger2
        if (!isLeavingSoonActive && isBetaAutoLeavingSoon) isBetaAutoLeavingSoon = false
        if (precisionGateSuppressedForSession && !isLeavingSoonActive && !denyMuteActive && getGeofencePromptCount() == 0 && graceRearmRunnable == null && isOutsideAllParkedCarGeofences(loc, r + 50f) && loc.accuracy <= 45f) {
            precisionGateSuppressedForSession = false
        }
        val schedPriorityActive = isScheduledWindowPinActive || ScheduledReleaseEngine.hasEligibleOccurrence(this, prefs)
        val canRunPrecisionGate = getUserLevel() >= 3 &&
            !denyMuteActive &&
            getGeofencePromptCount() == 0 &&
            !precisionGateSuppressedForSession &&
            !isLeavingSoonActive &&
            !inHomeExitAntiOverlap &&
            !awaitingGeofenceExitBeforeTrigger2
        if (!isOnFixedWifi() && !schedPriorityActive && canRunPrecisionGate && recentMove && dist <= r) {
            if (userActivityState == STATE_MOVING) applyApproachLocationRequest(2)
            if (canFireGeofenceTrigger) {
                triggerReleaseConfirmationPrompt()
            }
            // [PIONEER_PRECISION_GATE] Di serie su L3 in parallelo alla notifica 100m:
            // se l'utente ignora la notifica e continua ad avvicinarsi entro la micro-geofence parametrica,
            // auto-conferma LEAVING_SOON (bloccato durante il periodo di grazia post-parcheggio/annullamento)
            if (graceRearmRunnable != null) {
                betaApproachStreak = 0
                betaApproachStartDist = -1f
                betaPrevDist = -1f
            } else if (isLocationFresh(loc, 15L) && loc.accuracy <= 20f && loc.time != betaLastApproachFixTime) {
                betaLastApproachFixTime = loc.time
                if (betaApproachStartDist < 0f) betaApproachStartDist = dist
                if (betaPrevDist >= 0f && dist > betaPrevDist + 2.5f) {
                    // L'utente si sta allontanando rispetto al fix precedente: ricomincia sequenza
                    betaApproachStreak = 1
                    betaApproachStartDist = dist
                } else {
                    betaApproachStreak++
                }
                betaPrevDist = dist
                val rMicro = getRProssimitaStalloM().toFloat()
                val converged = (betaApproachStartDist - dist) >= 8f
                val veryClose = dist <= min(15f, rMicro * 0.5f) && ((betaApproachStartDist - dist) >= 3f || dist <= 8f)
                if (betaApproachStreak >= 3 && dist <= rMicro && (converged || veryClose)) {
                    handleBetaAutoConfirmRelease()
                    return
                }
            } else if (isLocationFresh(loc, 15L) && loc.accuracy > 30f) {
                betaApproachStreak = 0
                betaPrevDist = -1f
            }
        } else if (dist > r + 15f) {
            betaApproachStreak = 0
            betaApproachStartDist = -1f
            betaPrevDist = -1f
        }
        // [BETA_GEOFENCE_V1] Auto-revoca LEAVING_SOON -> OCCUPIED se il Beta Tester si allontana a piedi senza salire in auto
        if (isLeavingSoonActive && isBetaAutoLeavingSoon && !isOnFixedWifi() &&
            userActivityState != STATE_IN_CAR && !isCarBtConnected) {
            val speedKmh = if (loc.hasSpeed()) loc.speed * 3.6f else 0f
            if (isLocationFresh(loc, 20L) && loc.accuracy <= 25f && dist >= r + 40f && speedKmh < 8.0f && loc.time != betaLastRevokeFixTime) {
                betaLastRevokeFixTime = loc.time
                betaRevokeOutsideStreak++
                if (betaRevokeOutsideStreak >= 2) {
                    revokeBetaAutoLeavingSoon()
                    return
                }
            } else if (dist < r + 20f) {
                betaRevokeOutsideStreak = 0
            }
        }
        val accComp = min(loc.accuracy, 45f)
        val dEff = max(0f, dist - accComp)
        val canUnlockDeniedByExit = (isReleasePromptDeniedForSession() || getGeofencePromptCount() >= 3) &&
            (!isDenyReleaseMuteActive(nowMs) || isDenyStartedInsideGeofence())
        val canNormalSpatialRearm = !denyMuteActive && promptShownForCurrentSession && canSpatialRearmOnExit
        val allOutsideRearm = !precisionGateSuppressedForSession || isOutsideAllParkedCarGeofences(loc, r + 35f)
        if (!isOnFixedWifi() && !isLeavingSoonActive && (canUnlockDeniedByExit || canNormalSpatialRearm) &&
            !pendingGraceInitialInsideCheck && loc.accuracy <= 45f && dist >= r + 35f && dEff >= r + 5f && allOutsideRearm) {
            outsideRearmStreak++
            if (outsideRearmStreak >= 2) {
                unlockMoratoriaOnSpatialExit("GEOFENCE_100M_EXIT_GPS", dist, r)
            }
        } else if (dist < r + 25f) {
            outsideRearmStreak = 0
        }
        if (userActivityState == STATE_MOVING && !isOnFixedWifi()) {
            val isL3 = getUserLevel() >= 3
            val delta = getDeltaGpsMeters()
            val inSchedMacroEligible = isL3 && !denyMuteActive && !isLeavingSoonActive && dist <= ScheduledReleaseEngine.getMacroRadiusM(prefs) && ScheduledReleaseEngine.hasEligibleOccurrence(this, prefs)
            val nearParkedCar = isL3 && (dist <= 180f || inSchedMacroEligible)
            val needSpatialRearmGps = isL3 && (canUnlockDeniedByExit || canNormalSpatialRearm) && !isLeavingSoonActive && dist in (r + 15f)..(r + 160f)
            val allowHighAccForEta = isL3 && (isLeavingSoonActive || nearParkedCar || needSpatialRearmGps || (!denyMuteActive && !promptShownForCurrentSession && !awaitingGeofenceExitBeforeTrigger2))
            val desired = if (isLeavingSoonActive || inSchedMacroEligible) {
                2
            } else if (!allowHighAccForEta) {
                1
            } else if (approachMonitorMode == 2) {
                if (dEff > r + delta + 30f) 1 else 2
            } else {
                if (dEff <= r + delta) 2 else 1
            }
            if (desired != approachMonitorMode) applyApproachLocationRequest(desired)
            if (isLeavingSoonActive && !isOnFixedWifi() && userActivityState == STATE_MOVING && isLocationFresh(loc, 20L) && loc.accuracy <= 45f) {
                val updatedEta = computeEtaMinutes(dist)
                if (updatedEta != lastSentEtaMinutes) {
                    lastSentEtaMinutes = updatedEta
                    updateServerLeavingEta(updatedEta)
                }
            }
        }
    }

    private fun updateGeofenceApproachMonitor(triggerImmediateCheck: Boolean = false) {
        if (!hasActiveParking() || isOnFixedWifi() || userActivityState != STATE_MOVING) {
            stopGeofenceApproachMonitor(); return
        }
        val fine = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val coarse = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (!fine && !coarse) return
        if (triggerImmediateCheck) {
            val c = lastKnownUserLocation
            if (isLocationFresh(c, 15L) && c != null) {
                evaluateDistanceToParkedCar(c)
                if (promptShownForCurrentSession && !isLeavingSoonActive && !canSpatialRearmOnExit && !isReleasePromptDeniedForSession() && getGeofencePromptCount() < 3) return
            }
            try {
                fusedLocationClient.getCurrentLocation(Priority.PRIORITY_HIGH_ACCURACY, null)
                    .addOnSuccessListener { loc ->
                        if (loc != null) {
                            lastKnownUserLocation = loc; evaluateDistanceToParkedCar(loc)
                        } else if (prefs.getString("parked_source", "") == "sim" &&
                            !isDenyReleaseMuteActive() &&
                            !isPreReleaseGeofenceBlocked() &&
                            !promptShownForCurrentSession &&
                            !awaitingGeofenceExitBeforeTrigger2 &&
                            !(homeExitPromptShownForSession && (System.currentTimeMillis() - lastHomeExitPromptMs) < 15_000L) &&
                            userActivityState == STATE_MOVING) {
                            stopGeofenceApproachMonitor(); triggerReleaseConfirmationPrompt()
                        }
                    }
            } catch (_: Exception) {}
        }
        val r = getGeofenceRadiusMeters()
        val delta = getDeltaGpsMeters()
        val dCur = lastDistanceFromCarMeters
        val denyMuteForMonitor = isDenyReleaseMuteActive() || isPreReleaseGeofenceBlocked()
        val hasSchedMacroForMonitor = !isDenyReleaseMuteActive() && !isLeavingSoonActive && ScheduledReleaseEngine.hasEligibleOccurrence(this, prefs) && (dCur == null || dCur <= ScheduledReleaseEngine.getMacroRadiusM(prefs))
        val nearParkedCar = dCur == null || dCur <= 120f
        val canUnlockDeniedMonitor = (isReleasePromptDeniedForSession() || getGeofencePromptCount() >= 3) &&
            (!isDenyReleaseMuteActive() || isDenyStartedInsideGeofence())
        val needSpatialRearmGps = (canUnlockDeniedMonitor || (!denyMuteForMonitor && getGeofencePromptCount() == 0 && promptShownForCurrentSession && canSpatialRearmOnExit)) &&
            !isLeavingSoonActive && dCur != null && dCur in (r + 15f)..(r + 160f)
        val allowHighAcc = isLeavingSoonActive || hasSchedMacroForMonitor || nearParkedCar || needSpatialRearmGps || (!denyMuteForMonitor && !promptShownForCurrentSession)
        val highAccRadiusM = if (isLeavingSoonActive) max(600f, r + delta) else max(120f, r + delta)
        val desired = if (!allowHighAcc) 1 else if (lastDistanceFromCarMeters == null || lastDistanceFromCarMeters!! <= highAccRadiusM) 2 else 1
        if (approachMonitorMode != desired) {
            applyApproachLocationRequest(desired)
        } else if (desired == 2 && approachHighAccSinceMs > 0L && (System.currentTimeMillis() - approachHighAccSinceMs) > 180_000L && promptShownForCurrentSession && !isLeavingSoonActive && currentSpeedKmh < 7.0f) {
            // Risparmio batteria: dopo 3 min di camminata continua vicino all'auto senza partire, rilassa Mode 2 a 2.5s
            applyApproachLocationRequest(2, relaxedInterval = true)
        }
    }

    private fun applyApproachLocationRequest(mode: Int, relaxedInterval: Boolean = false) {
        val effRelaxed = (mode == 2 && relaxedInterval)
        if (approachMonitorMode == mode && approachMonitorRelaxed == effRelaxed) return
        if (approachMonitorMode != mode) {
            mode1PrevLoc = null
            approachHighAccSinceMs = if (mode == 2) System.currentTimeMillis() else 0L
            resetGnssMotionBuffer(requireWarmup = (mode == 2 && !gpsHighAccuracyActive && !movingGpsVerifyActive))
        } else if (effRelaxed) {
            approachHighAccSinceMs = System.currentTimeMillis()
        }
        try { fusedLocationClient.removeLocationUpdates(approachLocationCallback) } catch (_: Exception) {}
        approachMonitorMode = mode
        approachMonitorRelaxed = effRelaxed
        val req = if (mode == 2) {
            val iv = if (effRelaxed) 2_500L else 1_000L
            val minIv = if (effRelaxed) 1_200L else 600L
            LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, iv).setMinUpdateIntervalMillis(minIv).build()
        } else {
            LocationRequest.Builder(Priority.PRIORITY_BALANCED_POWER_ACCURACY, 8_000L).setMinUpdateIntervalMillis(4_000L).build()
        }
        try {
            fusedLocationClient.requestLocationUpdates(req, approachLocationCallback, Looper.getMainLooper())
        } catch (_: Exception) {
            approachMonitorMode = 0
            approachMonitorRelaxed = false
        }
    }

    private fun stopGeofenceApproachMonitor() {
        if (approachMonitorMode == 0) return
        approachMonitorMode = 0
        approachMonitorRelaxed = false
        approachHighAccSinceMs = 0L
        mode1PrevLoc = null
        if (!gpsHighAccuracyActive && !movingGpsVerifyActive) {
            resetGnssMotionBuffer(requireWarmup = true)
        }
        try { fusedLocationClient.removeLocationUpdates(approachLocationCallback) } catch (_: Exception) {}
    }

    fun onExternalGeofenceIntent(intent: Intent) {
        handler.post { selectNearestSlotFromGeofenceIntent(intent); handleGeofenceEnterEvent(intent) }
    }

    private fun onCarBluetoothConnected() {
        if (isOnFixedWifi()) return
        btDeniedUntilDisconnect = false
        lastInCarDenyMs = 0L
        enterInCarWithDepartureCountdown(source = "bt")
    }

    private fun onCarBluetoothDisconnected() {
        btDisconnectDebounceRunnable?.let { handler.removeCallbacks(it); btDisconnectDebounceRunnable = null }
        btDisconnectPendingSlot = 0
        btDisconnectCurbSnapshot = null
        val wasInCar = (userActivityState == STATE_IN_CAR)
        val shouldRecordParking = (wasInCar && inCarDepartureConfirmedForSession)
        btDeniedUntilDisconnect = false
        if (isDeviceCharging) {
            chargingIgnoredUntilUnplug = true
            chargingSessionHandled = true
        }
        stopDepartureCountdown(clearNotif = true, reason = "BT_DISCONNECT")
        inCarDepartureConfirmedForSession = false
        stopPassiveInCarLocation()
        gpsRestingAfterAnalysis = false
        carPromptShownInCurrentBout = false
        boutStepsSinceStationary = 0
        recentWindowSteps = 0
        if (wasInCar) {
            userActivityState = STATE_STILL
            logDeviceTrace("DEV_STATE_EXIT_IN_CAR", "BT_DISCONNECT", mapOf("recordParking" to shouldRecordParking, "charging" to isDeviceCharging, "spd" to getRecentVehicleSpeedKmh()), flushNow = true)
        }
        if (shouldRecordParking) {
            startOneShotParkingCapture(channel = "BT_DISCONNECT", detectionMethod = "AUTO_BT_DISCONNECT", timeoutMs = 6_500L)
        }
        evaluateConnectedWifiState()
    }

    private fun onCarPowerDisconnected() {
        if (isCarBtConnected && !btDeniedUntilDisconnect) {
            cableUnplugFastFixCount = 0
            if (activeCaptureChannel == "CHARGING_UNPLUG") {
                stopParkingCaptureSession()
            }
            logDeviceTrace("DEV_POWER_EVENT", "UNPLUG_IGNORED_BT_ACTIVE", mapOf("slot" to connectedCarBtSlot, "state" to userActivityState))
            persistAndBroadcastState(forceNotification = false)
            return
        }
        val spd = getRecentVehicleSpeedKmh()
        if (userActivityState == STATE_IN_CAR &&
            departureCountdownRemainingSec > 0 &&
            (departureTriggerSource != "charging" || spd >= 8.0f || (isLeavingSoonActive && !isWalking && recentWindowSteps < 6))
        ) {
            cableUnplugFastFixCount = 0
            if (activeCaptureChannel == "CHARGING_UNPLUG") {
                stopParkingCaptureSession()
            }
            logDeviceTrace("DEV_POWER_EVENT", "UNPLUG_IGNORED_DURING_CD", mapOf("remSec" to departureCountdownRemainingSec, "src" to departureTriggerSource, "spd" to spd, "steps" to recentWindowSteps), flushNow = true)
            persistAndBroadcastState(forceNotification = false)
            return
        }
        val wasInCar = (userActivityState == STATE_IN_CAR)
        val shouldRecordParking = (wasInCar && inCarDepartureConfirmedForSession)
        if (shouldRecordParking && (cableUnplugFastFixCount >= 1 || spd >= 8.0f) && !isWalking) {
            val prevFast = cableUnplugFastFixCount
            cableUnplugFastFixCount = 0
            stopParkingCaptureSession()
            startPassiveInCarLocation()
            logDeviceTrace("DEV_POWER_EVENT", "UNPLUG_MORATORIUM_DRIVING", mapOf("fastFixes" to prevFast, "spd" to spd), flushNow = true)
            persistAndBroadcastState(forceNotification = false)
            return
        }
        cableUnplugFastFixCount = 0
        stopDepartureCountdown(clearNotif = true, reason = "POWER_DISCONNECT")
        inCarDepartureConfirmedForSession = false
        stopPassiveInCarLocation()
        gpsRestingAfterAnalysis = false
        carPromptShownInCurrentBout = false
        boutStepsSinceStationary = 0
        recentWindowSteps = 0
        if (wasInCar) {
            userActivityState = STATE_STILL
            logDeviceTrace("DEV_STATE_EXIT_IN_CAR", "POWER_DISCONNECT", mapOf("recordParking" to shouldRecordParking, "spd" to spd), flushNow = true)
        }
        if (shouldRecordParking) {
            commitCableUnplugCandidateOrFallback()
        } else if (activeCaptureChannel == "CHARGING_UNPLUG") {
            stopParkingCaptureSession()
        }
        evaluateConnectedWifiState()
    }

    // ==================== AUTO-PARKING 2 FASI + RETRO-PROIEZIONE ====================
    private fun hasLocationPermissionForParking(): Boolean {
        val fine = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val coarse = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        return fine || coarse
    }

    private fun startPassiveInCarLocation() {
        if (passiveInCarActive || !hasLocationPermissionForParking()) return
        try {
            val req = LocationRequest.Builder(Priority.PRIORITY_PASSIVE, 2_000L)
                .setMinUpdateIntervalMillis(1_000L)
                .build()
            fusedLocationClient.requestLocationUpdates(req, passiveInCarLocationCallback, Looper.getMainLooper())
            passiveInCarActive = true
        } catch (_: Exception) {
            passiveInCarActive = false
        }
    }

    private fun stopPassiveInCarLocation() {
        if (!passiveInCarActive) return
        passiveInCarActive = false
        try {
            fusedLocationClient.removeLocationUpdates(passiveInCarLocationCallback)
        } catch (_: Exception) {}
    }

    private fun startParkingCaptureGps(intervalMs: Long, minIntervalMs: Long, hardTimeoutMs: Long, onTimeout: () -> Unit) {
        if (!hasLocationPermissionForParking()) {
            onTimeout()
            return
        }
        captureHardTimeoutRunnable?.let { handler.removeCallbacks(it) }
        if (!parkingCaptureGpsActive) {
            try {
                val req = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, intervalMs)
                    .setMinUpdateIntervalMillis(minIntervalMs)
                    .build()
                fusedLocationClient.requestLocationUpdates(req, parkingCaptureLocationCallback, Looper.getMainLooper())
                parkingCaptureGpsActive = true
            } catch (_: Exception) {
                parkingCaptureGpsActive = false
            }
        }
        captureHardTimeoutRunnable = Runnable {
            captureHardTimeoutRunnable = null
            onTimeout()
        }
        handler.postDelayed(captureHardTimeoutRunnable!!, hardTimeoutMs)
        persistAndBroadcastState(forceNotification = false)
    }

    private fun stopParkingCaptureSession() {
        captureHardTimeoutRunnable?.let { handler.removeCallbacks(it) }
        captureHardTimeoutRunnable = null
        canaleCStepTimeoutRunnable?.let { handler.removeCallbacks(it) }
        canaleCStepTimeoutRunnable = null
        if (parkingCaptureGpsActive) {
            parkingCaptureGpsActive = false
            try {
                fusedLocationClient.removeLocationUpdates(parkingCaptureLocationCallback)
            } catch (_: Exception) {}
        }
        activeCaptureChannel = ""
        activeCaptureMethod = ""
        captureBestFix = null
        captureEarlyCableFix = null
        canaleCSessionActive = false
        canaleCTotalSteps = 0
        canaleCNPreSteps = 0
        canaleCPassiveCandidate = null
        canaleCP1 = null
        canaleCLatest = null
        canaleCPoly.clear()
    }

    private fun startOneShotParkingCapture(channel: String, detectionMethod: String, timeoutMs: Long) {
        if (userActivityState == STATE_CO_MOVING) return
        stopParkingCaptureSession()
        activeCaptureChannel = channel
        activeCaptureMethod = detectionMethod
        captureStartElapsedNs = SystemClock.elapsedRealtimeNanos()
        val passive = lastPassiveCarLocation
        if (passive != null) {
            val ageNs = captureStartElapsedNs - passive.elapsedRealtimeNanos
            val slowEnough = !passive.hasSpeed() || passive.speed < 3.5f
            if (ageNs in -1_000_000_000L..6_000_000_000L && passive.accuracy <= 14f && slowEnough) {
                finalizeAutoParkingSpot(
                    lat = passive.latitude,
                    lon = passive.longitude,
                    accuracyM = passive.accuracy,
                    detectionMethod = detectionMethod,
                    telemetry = buildTelemetryJson(channel = channel, source = "PASSIVE_IMMEDIATE", finalLat = passive.latitude, finalLon = passive.longitude, p1Lat = passive.latitude, p1Lon = passive.longitude, accuracyM = passive.accuracy)
                )
                return
            }
        }
        startParkingCaptureGps(intervalMs = 600L, minIntervalMs = 400L, hardTimeoutMs = timeoutMs) {
            val chosen = captureBestFix ?: pickFallbackRecentLocation(maxAgeSec = 60L)
            if (chosen != null) {
                val src = if (captureBestFix != null) "HIGH_ACC_TIMEOUT" else "LAST_KNOWN_FALLBACK"
                finalizeAutoParkingSpot(
                    lat = chosen.latitude,
                    lon = chosen.longitude,
                    accuracyM = chosen.accuracy,
                    detectionMethod = detectionMethod,
                    telemetry = buildTelemetryJson(channel = channel, source = src, finalLat = chosen.latitude, finalLon = chosen.longitude, p1Lat = chosen.latitude, p1Lon = chosen.longitude, accuracyM = chosen.accuracy)
                )
            } else {
                stopParkingCaptureSession()
                persistAndBroadcastState(forceNotification = false)
            }
        }
    }

    private fun startCableUnplugCandidateCapture() {
        stopParkingCaptureSession()
        cableUnplugFastFixCount = 0
        activeCaptureChannel = "CHARGING_UNPLUG"
        activeCaptureMethod = "AUTO_CHARGING_UNPLUG"
        captureStartElapsedNs = SystemClock.elapsedRealtimeNanos()
        val passive = lastPassiveCarLocation
        if (passive != null) {
            val ageNs = captureStartElapsedNs - passive.elapsedRealtimeNanos
            if (ageNs in -1_000_000_000L..6_000_000_000L && passive.accuracy <= 20f && (!passive.hasSpeed() || passive.speed < 3.0f)) {
                captureEarlyCableFix = passive
                captureBestFix = passive
            }
        }
        startParkingCaptureGps(intervalMs = 700L, minIntervalMs = 400L, hardTimeoutMs = 10_500L) {
            if (activeCaptureChannel == "CHARGING_UNPLUG" && powerUnplugDebounceRunnable == null) {
                commitCableUnplugCandidateOrFallback()
            } else {
                stopParkingCaptureSession()
            }
        }
    }

    private fun commitCableUnplugCandidateOrFallback() {
        val candidate = captureEarlyCableFix ?: captureBestFix ?: pickFallbackRecentLocation(maxAgeSec = 45L)
        if (candidate != null) {
            val src = when {
                captureEarlyCableFix != null -> "T0_CABLE_CANDIDATE"
                captureBestFix != null -> "DEBOUNCE_BEST_FIX"
                else -> "LAST_KNOWN_FALLBACK"
            }
            finalizeAutoParkingSpot(
                lat = candidate.latitude,
                lon = candidate.longitude,
                accuracyM = candidate.accuracy,
                detectionMethod = "AUTO_CHARGING_UNPLUG",
                telemetry = buildTelemetryJson(channel = "CHARGING_UNPLUG", source = src, finalLat = candidate.latitude, finalLon = candidate.longitude, p1Lat = candidate.latitude, p1Lon = candidate.longitude, accuracyM = candidate.accuracy)
            )
        } else {
            startOneShotParkingCapture(channel = "CHARGING_UNPLUG_LATE", detectionMethod = "AUTO_CHARGING_UNPLUG", timeoutMs = 3_000L)
        }
    }

    private fun handleCanaleCStepInCar(stepDelta: Int, eventElapsedNs: Long) {
        if (!canaleCSessionActive) {
            stopParkingCaptureSession()
            activeCaptureChannel = "SENSORS_2PHASE"
            activeCaptureMethod = "AUTO_STEPS_2PHASE"
            canaleCSessionActive = true
            canaleCT0Ns = eventElapsedNs
            captureStartElapsedNs = eventElapsedNs
            canaleCTotalSteps = stepDelta
            canaleCNPreSteps = stepDelta
            val passive = lastPassiveCarLocation
            if (passive != null) {
                val ageNs = eventElapsedNs - passive.elapsedRealtimeNanos
                val validSpeed = (!passive.hasSpeed() && ageNs <= 2_500_000_000L) || (passive.hasSpeed() && passive.speed < 2.5f)
                if (ageNs in -1_000_000_000L..8_000_000_000L && passive.accuracy <= 20f && validSpeed) {
                    canaleCPassiveCandidate = passive
                }
            }
        } else {
            canaleCTotalSteps += stepDelta
            if (canaleCP1 == null) {
                canaleCNPreSteps += stepDelta
            }
        }

        canaleCStepTimeoutRunnable?.let { handler.removeCallbacks(it) }
        canaleCStepTimeoutRunnable = Runnable {
            canaleCStepTimeoutRunnable = null
            if (canaleCSessionActive && userActivityState == STATE_IN_CAR) {
                if (canaleCTotalSteps >= 8) {
                    evaluateCanaleCConfirmation(forceCommit = true)
                } else {
                    stopParkingCaptureSession()
                    persistAndBroadcastState(forceNotification = false)
                }
            }
        }
        handler.postDelayed(canaleCStepTimeoutRunnable!!, 6_500L)

        if (canaleCTotalSteps >= 2 && !parkingCaptureGpsActive) {
            startParkingCaptureGps(intervalMs = 1_000L, minIntervalMs = 500L, hardTimeoutMs = 14_000L) {
                if (canaleCSessionActive) {
                    if (canaleCTotalSteps >= 8) {
                        evaluateCanaleCConfirmation(forceCommit = true)
                    } else {
                        stopParkingCaptureSession()
                        persistAndBroadcastState(forceNotification = false)
                    }
                }
            }
        }

        if (canaleCTotalSteps >= 8) {
            evaluateCanaleCConfirmation(forceCommit = false)
        } else {
            persistAndBroadcastState(forceNotification = false)
        }
    }

    private fun handleParkingCaptureLocation(loc: Location) {
        lastKnownUserLocation = loc
        val relNs = loc.elapsedRealtimeNanos - captureStartElapsedNs
        if (relNs < -2_000_000_000L) return

        val instKmh = if (loc.hasSpeed()) max(0f, loc.speed * 3.6f) else 0f
        currentSpeedKmh = instKmh

        when (activeCaptureChannel) {
            "BT_DISCONNECT", "WIFI_ARRIVAL", "CHARGING_UNPLUG_LATE" -> {
                if (loc.accuracy <= 35f && (captureBestFix == null || loc.accuracy < captureBestFix!!.accuracy)) {
                    captureBestFix = loc
                }
                if (loc.accuracy <= 16f && (!loc.hasSpeed() || instKmh < 12f)) {
                    val method = activeCaptureMethod.ifEmpty { "AUTO_BT_DISCONNECT" }
                    val ch = activeCaptureChannel
                    finalizeAutoParkingSpot(
                        lat = loc.latitude,
                        lon = loc.longitude,
                        accuracyM = loc.accuracy,
                        detectionMethod = method,
                        telemetry = buildTelemetryJson(channel = ch, source = "HIGH_ACC_IMMEDIATE", finalLat = loc.latitude, finalLon = loc.longitude, p1Lat = loc.latitude, p1Lon = loc.longitude, accuracyM = loc.accuracy, speedKmh = instKmh)
                    )
                }
            }
            "CHARGING_UNPLUG" -> {
                if (relNs >= 2_500_000_000L && loc.accuracy <= 18f && loc.hasSpeed() && instKmh >= 18.0f && !isWalking) {
                    cableUnplugFastFixCount++
                }
                if (loc.accuracy <= 35f && (captureBestFix == null || loc.accuracy < captureBestFix!!.accuracy)) {
                    captureBestFix = loc
                }
                if (relNs <= 4_500_000_000L && loc.accuracy <= 22f) {
                    if (captureEarlyCableFix == null || loc.accuracy < captureEarlyCableFix!!.accuracy) {
                        captureEarlyCableFix = loc
                    }
                }
            }
            "SENSORS_2PHASE" -> {
                if (!canaleCSessionActive) return
                if (loc.hasSpeed() && instKmh >= 12.0f && loc.accuracy <= 25f) {
                    stopParkingCaptureSession()
                    persistAndBroadcastState(forceNotification = false)
                    return
                }
                if (loc.accuracy <= 22f) {
                    val sample = WalkFixSample(loc.latitude, loc.longitude, loc.accuracy, instKmh, loc.elapsedRealtimeNanos, canaleCTotalSteps)
                    canaleCLatest = sample
                    if (canaleCP1 == null) {
                        canaleCP1 = sample
                        canaleCPoly.clear()
                        canaleCPoly.add(sample)
                    } else {
                        val prev = canaleCPoly.last()
                        val d = distanceMetersBetween(prev.lat, prev.lon, sample.lat, sample.lon)
                        if (d >= 2.5f) {
                            canaleCPoly.add(sample)
                        }
                    }
                } else if (loc.accuracy <= 38f && (captureBestFix == null || loc.accuracy < captureBestFix!!.accuracy)) {
                    captureBestFix = loc
                }
                if (canaleCTotalSteps >= 8) {
                    evaluateCanaleCConfirmation(forceCommit = false)
                }
            }
        }
    }

    private fun evaluateCanaleCConfirmation(forceCommit: Boolean) {
        if (!canaleCSessionActive) return
        if ((isCarBtConnected && !btDeniedUntilDisconnect) || (isDeviceCharging && !chargingIgnoredUntilUnplug) || departureCountdownRemainingSec > 0) {
            logDeviceTrace("DEV_CANALE_C_ABORT", "CAR_LINK_STILL_ACTIVE", mapOf("btConn" to isCarBtConnected, "charging" to isDeviceCharging, "remSec" to departureCountdownRemainingSec))
            stopParkingCaptureSession()
            persistAndBroadcastState(forceNotification = false)
            return
        }
        val passive = canaleCPassiveCandidate
        val p1 = canaleCP1
        val latest = canaleCLatest

        if (passive != null) {
            val latestSpd = maxOf(latest?.speedKmh ?: 0f, getRecentVehicleSpeedKmh())
            if (latestSpd >= 8.0f) {
                logDeviceTrace("DEV_CANALE_C_ABORT", "SPEED_GUARD_PASSIVE", mapOf("spd" to latestSpd, "steps" to canaleCTotalSteps, "force" to forceCommit), flushNow = true)
                stopParkingCaptureSession()
                persistAndBroadcastState(forceNotification = false)
                return
            }
            val walkRef = latest ?: p1
            val passWalkM = if (walkRef != null) distanceMetersBetween(passive.latitude, passive.longitude, walkRef.lat, walkRef.lon) else 0f
            val passElapsedSec = ((SystemClock.elapsedRealtimeNanos() - canaleCT0Ns) / 1_000_000_000.0f).coerceAtLeast(0.1f)
            val passPostSteps = max(0, canaleCTotalSteps - canaleCNPreSteps)
            val passGpsWalkOk = walkRef != null && passWalkM >= 6.0f && (passPostSteps >= 2 || canaleCTotalSteps >= 12) && latestSpd < 6.5f && passElapsedSec >= 4.5f
            val passIndoorWalkOk = forceCommit && walkRef == null && canaleCTotalSteps >= 22 && passElapsedSec >= 12.0f && latestSpd < 4.0f
            if (!passGpsWalkOk && !passIndoorWalkOk) {
                if (forceCommit) {
                    logDeviceTrace("DEV_CANALE_C_ABORT", "PASSIVE_NO_WALK", mapOf("steps" to canaleCTotalSteps, "walkM" to passWalkM.toInt(), "spd" to latestSpd))
                    stopParkingCaptureSession()
                    persistAndBroadcastState(forceNotification = false)
                }
                return
            }
            exitInCarAfterConfirmedWalkParking()
            finalizeAutoParkingSpot(
                lat = passive.latitude,
                lon = passive.longitude,
                accuracyM = passive.accuracy,
                detectionMethod = "AUTO_STEPS_PASSIVE",
                telemetry = buildTelemetryJson(
                    channel = "SENSORS_2PHASE",
                    source = "PASSIVE",
                    finalLat = passive.latitude,
                    finalLon = passive.longitude,
                    p1Lat = p1?.lat ?: passive.latitude,
                    p1Lon = p1?.lon ?: passive.longitude,
                    nPre = canaleCNPreSteps,
                    nPost = passPostSteps,
                    netWalkM = passWalkM,
                    accuracyM = passive.accuracy,
                    speedKmh = latestSpd
                )
            )
            return
        }

        if (p1 == null) {
            if (!forceCommit) return
            val fb = captureBestFix
            val nowNs = SystemClock.elapsedRealtimeNanos()
            val p1NullElapsedSec = ((nowNs - canaleCT0Ns) / 1_000_000_000.0f).coerceAtLeast(0.1f)
            val freshSlowFix = fb != null &&
                (nowNs - fb.elapsedRealtimeNanos) <= 10_000_000_000L &&
                (!fb.hasSpeed() || (fb.speed * 3.6f) < 4.0f) &&
                canaleCTotalSteps >= 22 &&
                p1NullElapsedSec >= 12.0f
            if (freshSlowFix && fb != null) {
                exitInCarAfterConfirmedWalkParking()
                finalizeAutoParkingSpot(
                    lat = fb.latitude,
                    lon = fb.longitude,
                    accuracyM = fb.accuracy,
                    detectionMethod = "AUTO_STEPS_P1_FALLBACK",
                    telemetry = buildTelemetryJson(
                        channel = "SENSORS_2PHASE",
                        source = "COARSE_SLOW_FALLBACK",
                        finalLat = fb.latitude,
                        finalLon = fb.longitude,
                        p1Lat = fb.latitude,
                        p1Lon = fb.longitude,
                        nPre = canaleCNPreSteps,
                        accuracyM = fb.accuracy
                    )
                )
            } else {
                stopParkingCaptureSession()
                persistAndBroadcastState(forceNotification = false)
            }
            return
        }

        val pk = if (canaleCPoly.size >= 2) canaleCPoly.last() else (latest ?: p1)
        val netWalkM = distanceMetersBetween(p1.lat, p1.lon, pk.lat, pk.lon)
        val waitMsAfterP1 = (SystemClock.elapsedRealtimeNanos() - p1.elapsedNs) / 1_000_000L
        val kRetro = getKRetroProiezioneParcheggio()

        if (!forceCommit && kRetro > 0.0f && canaleCNPreSteps >= 2 && netWalkM < 4.5f && waitMsAfterP1 < 4_000L && canaleCTotalSteps < 12) {
            return
        }

        val checkSpeedKmh = if (pk.speedKmh > 0f) {
            pk.speedKmh
        } else if (pk.elapsedNs > p1.elapsedNs) {
            (netWalkM / ((pk.elapsedNs - p1.elapsedNs) / 1_000_000_000.0f)) * 3.6f
        } else {
            0f
        }
        val effCheckSpd = maxOf(checkSpeedKmh, getRecentVehicleSpeedKmh())
        if (effCheckSpd >= 8.0f) {
            if (effCheckSpd >= 12.0f || forceCommit) {
                logDeviceTrace("DEV_CANALE_C_ABORT", "SPEED_GUARD_POLY", mapOf("spd" to effCheckSpd, "steps" to canaleCTotalSteps, "force" to forceCommit), flushNow = true)
                stopParkingCaptureSession()
                persistAndBroadcastState(forceNotification = false)
            }
            return
        }

        var polySumM = 0f
        for (i in 1 until canaleCPoly.size) {
            polySumM += distanceMetersBetween(canaleCPoly[i - 1].lat, canaleCPoly[i - 1].lon, canaleCPoly[i].lat, canaleCPoly[i].lon)
        }
        val straightnessR = if (polySumM > 0.2f) (netWalkM / polySumM).coerceIn(0f, 1f) else 0f
        val nPost = max(0, pk.stepsAtFix - p1.stepsAtFix)
        val strideM = if (nPost >= 3 && netWalkM >= 2.0f) {
            (netWalkM / nPost.toFloat()).coerceIn(0.55f, 0.90f)
        } else {
            0.72f
        }

        var finalLat = p1.lat
        var finalLon = p1.lon
        var dBackM = 0f
        var source = "P1_FALLBACK"
        var method = "AUTO_STEPS_P1_FALLBACK"

        if (kRetro > 0.0f && canaleCNPreSteps >= 2 && netWalkM >= 4.5f && straightnessR >= 0.80f) {
            dBackM = (canaleCNPreSteps.toFloat() * strideM * kRetro).coerceIn(0.0f, 35.0f)
            if (dBackM >= 0.5f) {
                val res = FloatArray(2)
                Location.distanceBetween(p1.lat, p1.lon, pk.lat, pk.lon, res)
                val walkBearingDeg = (res[1] + 360f) % 360f
                val backBearingDeg = (walkBearingDeg + 180f) % 360f
                val projected = projectLatLon(p1.lat, p1.lon, backBearingDeg.toDouble(), dBackM.toDouble())
                finalLat = projected.first
                finalLon = projected.second
                source = "BACKPROJ"
                method = "AUTO_STEPS_BACKPROJ"
            }
        }

        val walkElapsedSec = ((SystemClock.elapsedRealtimeNanos() - canaleCT0Ns) / 1_000_000_000.0f).coerceAtLeast(0.1f)
        val stepRate = canaleCTotalSteps.toFloat() / walkElapsedSec
        val realWalkOk = nPost >= 3 && netWalkM >= 5.5f && effCheckSpd < 6.5f && walkElapsedSec >= 5.0f && stepRate <= 3.5f
        if (!realWalkOk) {
            if (forceCommit) {
                logDeviceTrace("DEV_CANALE_C_ABORT", "INSUFFICIENT_WALK", mapOf("steps" to canaleCTotalSteps, "nPost" to nPost, "netWalkM" to netWalkM.toInt(), "spd" to effCheckSpd))
                stopParkingCaptureSession()
                persistAndBroadcastState(forceNotification = false)
            }
            return
        }
        val nowConfirmMs = System.currentTimeMillis()
        if (isCarBtConnected || isDeviceCharging) {
            inCarHadBtOrChargingInSession = true
        }
        val hadRecentCarBt = isCarBtConnected ||
            ((lastDisconnectedCarBtSlot == 1 || lastDisconnectedCarBtSlot == 2) && (nowConfirmMs - lastDisconnectedCarBtMs) <= 15 * 60_000L)
        val pureSoloGpsNoRelease = inCarSessionSource == "gps" &&
            !inCarHadBtOrChargingInSession &&
            !hadRecentCarBt &&
            !isDeviceCharging &&
            getPersistedTripReleasedSlot() == 0 &&
            getPersistedDeclaredLeavingSlot() == 0 &&
            !isLeavingSoonActive &&
            !boardedNearPartnerP2ReleaseInCurrentTrip
        if (pureSoloGpsNoRelease) {
            val bLoc = inCarBoardingLocation
            val tripDurMs = if (inCarEnteredAtMs > 0L) (nowConfirmMs - inCarEnteredAtMs) else Long.MAX_VALUE
            val tripDispM = if (bLoc != null && (nowConfirmMs - inCarBoardingMs) <= 30 * 60_000L) {
                distanceMetersBetween(bLoc.latitude, bLoc.longitude, finalLat, finalLon)
            } else Float.MAX_VALUE
            if (tripDurMs < 180_000L && tripDispM < 75.0f) {
                logDeviceTrace(
                    "DEV_CANALE_C_ABORT",
                    "SOLO_GPS_NO_VEHICLE_TRIP",
                    mapOf(
                        "tripDispM" to tripDispM.toInt(),
                        "tripSec" to (tripDurMs / 1000L),
                        "netWalkM" to netWalkM.toInt(),
                        "steps" to canaleCTotalSteps
                    ),
                    flushNow = true
                )
                stopParkingCaptureSession()
                exitInCarAfterConfirmedWalkParking()
                persistAndBroadcastState(forceNotification = false)
                return
            }
        }
        val savedNPre = canaleCNPreSteps
        exitInCarAfterConfirmedWalkParking()
        finalizeAutoParkingSpot(
            lat = finalLat,
            lon = finalLon,
            accuracyM = p1.accuracy,
            detectionMethod = method,
            telemetry = buildTelemetryJson(
                channel = "SENSORS_2PHASE",
                source = source,
                finalLat = finalLat,
                finalLon = finalLon,
                p1Lat = p1.lat,
                p1Lon = p1.lon,
                nPre = savedNPre,
                nPost = nPost,
                strideM = strideM,
                straightnessR = straightnessR,
                netWalkM = netWalkM,
                dBackM = dBackM,
                kRetro = kRetro,
                accuracyM = p1.accuracy,
                speedKmh = checkSpeedKmh
            )
        )
    }

    private fun exitInCarAfterConfirmedWalkParking() {
        logDeviceTrace("DEV_STATE_EXIT_IN_CAR", "WALK_PARKING_CONFIRMED", mapOf("steps" to canaleCTotalSteps, "spd" to getRecentVehicleSpeedKmh()), flushNow = true)
        stopDepartureCountdown(clearNotif = true, reason = "WALK_PARKING")
        stopPassiveInCarLocation()
        stopNoStepGpsWindow()
        inCarDepartureConfirmedForSession = false
        anchoredStationaryState = null
        noStepGpsCycleCount = 0
        gpsRestingAfterAnalysis = false
        isWalking = true
        updateDynamicAccelerometerRegistration(shouldListen = false)
        userActivityState = STATE_MOVING
        lastMovingStateMs = System.currentTimeMillis()
    }

    private fun pickFallbackRecentLocation(maxAgeSec: Long): Location? {
        val nowNs = SystemClock.elapsedRealtimeNanos()
        val maxNs = maxAgeSec * 1_000_000_000L
        val p = lastPassiveCarLocation
        if (p != null && (nowNs - p.elapsedRealtimeNanos) <= maxNs && p.accuracy <= 45f) return p
        val k = lastKnownUserLocation
        if (k != null && (nowNs - k.elapsedRealtimeNanos) <= maxNs && k.accuracy <= 50f) return k
        return null
    }

    private fun distanceMetersBetween(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Float {
        val res = FloatArray(1)
        Location.distanceBetween(lat1, lon1, lat2, lon2, res)
        return res[0]
    }

    private fun projectLatLon(latDeg: Double, lonDeg: Double, bearingDeg: Double, distMeters: Double): Pair<Double, Double> {
        val earthR = 6371000.0
        val angDist = distMeters / earthR
        val brng = Math.toRadians(bearingDeg)
        val lat1 = Math.toRadians(latDeg)
        val lon1 = Math.toRadians(lonDeg)
        val sinLat1 = sin(lat1)
        val cosLat1 = cos(lat1)
        val sinAd = sin(angDist)
        val cosAd = cos(angDist)
        val sinLat2 = (sinLat1 * cosAd + cosLat1 * sinAd * cos(brng)).coerceIn(-1.0, 1.0)
        val lat2 = asin(sinLat2)
        val y = sin(brng) * sinAd * cosLat1
        val x = cosAd - sinLat1 * sinLat2
        val lon2 = lon1 + atan2(y, x)
        return Pair(Math.toDegrees(lat2), Math.toDegrees(lon2))
    }

    private fun safeJsonNum(v: Double, decimals: Int = 6): Double {
        if (!v.isFinite()) return 0.0
        var f = 1.0
        repeat(decimals) { f *= 10.0 }
        return kotlin.math.round(v * f) / f
    }

    private fun buildTelemetryJson(
        channel: String,
        source: String,
        finalLat: Double,
        finalLon: Double,
        p1Lat: Double,
        p1Lon: Double,
        nPre: Int = 0,
        nPost: Int = 0,
        strideM: Float = 0f,
        straightnessR: Float = 0f,
        netWalkM: Float = 0f,
        dBackM: Float = 0f,
        kRetro: Float = getKRetroProiezioneParcheggio(),
        accuracyM: Float = 0f,
        speedKmh: Float = 0f
    ): JSONObject {
        return JSONObject().apply {
            put("channel", channel)
            put("source", source)
            put("k_retro", safeJsonNum(kRetro.toDouble(), 3))
            put("n_pre", nPre)
            put("n_post", nPost)
            put("stride_m", safeJsonNum(strideM.toDouble(), 3))
            put("straightness_R", safeJsonNum(straightnessR.toDouble(), 3))
            put("net_walk_m", safeJsonNum(netWalkM.toDouble(), 2))
            put("d_back_m", safeJsonNum(dBackM.toDouble(), 2))
            put("accuracy_m", safeJsonNum(accuracyM.toDouble(), 1))
            put("speed_kmh", safeJsonNum(speedKmh.toDouble(), 1))
            put("p1_lat", safeJsonNum(p1Lat, 6))
            put("p1_lon", safeJsonNum(p1Lon, 6))
            put("final_lat", safeJsonNum(finalLat, 6))
            put("final_lon", safeJsonNum(finalLon, 6))
        }
    }

    private fun finalizeAutoParkingSpot(
        lat: Double,
        lon: Double,
        accuracyM: Float,
        detectionMethod: String,
        telemetry: JSONObject
    ) {
        if (userActivityState == STATE_CO_MOVING) { stopParkingCaptureSession(); return }
        if (!bypassAmbiguousSlotPrecheck &&
            hasSecondaryCarConfigured() &&
            prefs.getString("parked_source", "") != "sim" &&
            !hasExplicitSlotLockForNewParking()) {
            stopParkingCaptureSession()
            if (ambiguousSlotPrecheckInFlight) return
            ambiguousSlotPrecheckInFlight = true
            var resumed = false
            val resumeCommit = {
                if (!resumed) {
                    resumed = true
                    ambiguousSlotPrecheckInFlight = false
                    if (userActivityState != STATE_CO_MOVING) {
                        bypassAmbiguousSlotPrecheck = true
                        try {
                            finalizeAutoParkingSpot(lat, lon, accuracyM, detectionMethod, telemetry)
                        } finally {
                            bypassAmbiguousSlotPrecheck = false
                        }
                    }
                }
            }
            val fallbackRun = Runnable { resumeCommit() }
            handler.postDelayed(fallbackRun, 2_200L)
            val syncLoc = lastKnownUserLocation ?: Location("passive").apply {
                latitude = lat
                longitude = lon
                accuracy = accuracyM
                time = System.currentTimeMillis()
                elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
            }
            val uid = resolveActiveUserId()
            Thread {
                var coSuppressed = false
                var coLeaderName = "Utente"
                var coLeaderUid = ""
                var coLeaderInCarMs = 0L
                try {
                    if (uid.isNotBlank()) {
                        val conn = (URL("https://parknow-api.onrender.com/api/cotravel/status?userId=$uid").openConnection() as HttpURLConnection).apply {
                            requestMethod = "GET"
                            connectTimeout = 1200
                            readTimeout = 1200
                        }
                        val txt = if (conn.responseCode in 200..299) conn.inputStream.bufferedReader().readText() else ""
                        conn.disconnect()
                        if (txt.isNotBlank()) {
                            val obj = JSONObject(txt)
                            val role = obj.optString("role", "NONE")
                            val st = obj.optString("coState", "NONE")
                            if (role == "DORMANT" && (st == "CO_MOVING" || st == "CO_PARKED_TOGETHER")) {
                                coSuppressed = true
                                coLeaderName = obj.optString("leaderName", "Utente")
                                coLeaderUid = obj.optString("leaderUserId", "")
                                coLeaderInCarMs = obj.optLong("leaderInCarAtMs", 0L)
                            }
                        }
                    }
                    if (!coSuppressed) {
                        refreshRemoteSpotsBlockingForPrompt(syncLoc)
                    }
                } catch (_: Exception) {
                } finally {
                    handler.post {
                        handler.removeCallbacks(fallbackRun)
                        if (coSuppressed && !isOnFixedWifi()) {
                            resumed = true
                            ambiguousSlotPrecheckInFlight = false
                            clearActiveTripVehicleLock()
                            enterCoMovingState(coLeaderName, coLeaderUid, coLeaderInCarMs)
                            logDeviceTrace("DEV_PARK_SUPPRESSED", "COTRAVEL_DORMANT_PRECHECK", mapOf("leader" to coLeaderName), flushNow = true)
                        } else {
                            resumeCommit()
                        }
                    }
                }
            }.start()
            return
        }
        clearDenyReleaseMute()
        clearPendingServerReleaseQueue()
        stopParkingCaptureSession()
        lastMovingStateMs = 0L
        passedThroughStall = false
        isLeavingSoonActive = false
        isBetaAutoLeavingSoon = false
        resetBetaApproachState()
        lastSentEtaMinutes = -1
        armedForDeparturePrompt = true
        resetHomeExitSessionFlags()
        val uLoc = lastKnownUserLocation
        lastDistanceFromCarMeters = if (uLoc != null) distanceMetersBetween(uLoc.latitude, uLoc.longitude, lat, lon) else 0f

        val hadExplicitSlotLock = hasExplicitSlotLockForNewParking()
        val parkSlot = resolveSlotForNewParking(lat, lon)
        logDeviceTrace(
            "DEV_PARK_SLOT_RESOLVED",
            lastResolvedParkingSlotReason,
            mapOf("slot" to parkSlot, "explicitLock" to hadExplicitSlotLock, "method" to detectionMethod)
        )
        clearActiveTripVehicleLock()
        declaredLeavingSlot = 0
        activeTargetVehicleSlot = parkSlot
        val nowParkMs = System.currentTimeMillis()
        lastPostParkMoratoriumLogMs = 0L
        if (parkSlot == 2) {
            lastLocalParkP2Ms = nowParkMs
            prefs.edit()
                .putString("parked_lat_p2", lat.toString())
                .putString("parked_lon_p2", lon.toString())
                .putString("parked_source_p2", "auto")
                .putBoolean("p2_hidden_by_privacy", false)
                .putBoolean("p2_leaving_soon", false)
                .putBoolean("prompt_release", false)
                .putLong("last_auto_parked_at_ms", nowParkMs)
                .apply()
        } else {
            lastLocalParkP1Ms = nowParkMs
            prefs.edit()
                .putString("parked_lat", lat.toString())
                .putString("parked_lon", lon.toString())
                .putString("parked_source", "auto")
                .putBoolean("prompt_release", false)
                .putLong("last_auto_parked_at_ms", nowParkMs)
                .apply()
        }

        scheduleGracePeriodRearm(initiallyInsideGeofence = true)
        syncNativeGeofenceWithActiveParking()
        if (userActivityState == STATE_MOVING && !isOnFixedWifi()) {
            updateGeofenceApproachMonitor(triggerImmediateCheck = false)
        }
        persistAndBroadcastState(forceNotification = true)

        val parkUserLvl = prefs.getInt("user_level", 3).coerceIn(1, 3)
        if (parkUserLvl != 1 && (isAutoShareEnabled() || parkUserLvl == 2)) {
            postAutoParkedSpotToServer(lat, lon, accuracyM, detectionMethod, telemetry, vehicleSlot = parkSlot)
        }
    }

    private fun startMovingVehicleVerifyGps() {
        if (movingGpsVerifyActive || gpsHighAccuracyActive || isOnFixedWifi() || userActivityState == STATE_IN_CAR || !hasLocationPermissionForParking()) return
        movingGpsVerifyActive = true
        try {
            val req = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 1_500L)
                .setMinUpdateIntervalMillis(800L)
                .build()
            fusedLocationClient.requestLocationUpdates(req, movingVerifyLocationCallback, Looper.getMainLooper())
        } catch (_: Exception) {
            movingGpsVerifyActive = false
            return
        }
        movingVerifyTimeoutRunnable?.let { handler.removeCallbacks(it) }
        movingVerifyTimeoutRunnable = Runnable {
            lastMovingVerifyCooldownMs = System.currentTimeMillis()
            movingVerifyNextCooldownMs = if (currentSpeedKmh < 8.0f) 150_000L else 45_000L
            stopMovingVerifyGps()
            persistAndBroadcastState(forceNotification = false)
        }
        handler.postDelayed(movingVerifyTimeoutRunnable!!, 18_000L)
        persistAndBroadcastState(forceNotification = false)
    }

    private fun stopMovingVerifyGps() {
        movingVerifyTimeoutRunnable?.let { handler.removeCallbacks(it) }
        movingVerifyTimeoutRunnable = null
        if (!movingGpsVerifyActive) return
        movingGpsVerifyActive = false
        if (!gpsHighAccuracyActive && approachMonitorMode != 2) {
            resetGnssMotionBuffer(requireWarmup = true)
        }
        try {
            fusedLocationClient.removeLocationUpdates(movingVerifyLocationCallback)
        } catch (_: Exception) {}
    }

    // [GPS_SOLO_DEPARTURE_V9]
    private fun checkVehicleDepartureFromGps(loc: Location): Float {
        val nowWallMs = System.currentTimeMillis()
        val nowNs = SystemClock.elapsedRealtimeNanos()
        val ageNs = nowNs - loc.elapsedRealtimeNanos
        if (ageNs !in -1_000_000_000L..5_000_000_000L || loc.accuracy > 32f) {
            return 0f
        }

        val fixMs = loc.elapsedRealtimeNanos / 1_000_000L
        val wasGnssAsleep = lastHighAccGnssLockMs == 0L || (fixMs - lastHighAccGnssLockMs) > 8_500L

        // Mantiene caldo il lock GNSS anche mentre si è fermi in abitacolo (speed == 0) senza sprecare il 1° fix in marcia
        if (loc.provider == "gps" || loc.accuracy <= 28f) {
            lastHighAccGnssLockMs = fixMs
        }

        if (wasGnssAsleep || gnssWarmupAnchorNeeded) {
            recentMotionSamples.clear()
            consecutiveDepartureFixes.clear()
            gnssWarmupAnchorNeeded = false
            if (loc.accuracy <= 28f) {
                preDepartureAnchorLat = loc.latitude
                preDepartureAnchorLon = loc.longitude
                preDepartureAnchorMs = fixMs
                recentMotionSamples.add(NativeGpsSample(fixMs, loc.latitude, loc.longitude, 0f, loc.accuracy))
            }
            return 0f
        }

        if (!loc.hasSpeed()) {
            val prevSample = recentMotionSamples.lastOrNull()
            if (loc.provider != "gps" &&
                consecutiveDepartureFixes.isNotEmpty() &&
                prevSample != null &&
                (fixMs - prevSample.timestampMs) <= 2_500L
            ) {
                return currentSpeedKmh
            }
            if (loc.accuracy <= 28f && (prevSample == null || (fixMs - prevSample.timestampMs) >= 1_200L)) {
                preDepartureAnchorLat = loc.latitude
                preDepartureAnchorLon = loc.longitude
                preDepartureAnchorMs = fixMs
                consecutiveDepartureFixes.clear()
                recentMotionSamples.add(NativeGpsSample(fixMs, loc.latitude, loc.longitude, 0f, loc.accuracy))
                while (recentMotionSamples.size > 1 && (fixMs - recentMotionSamples.first().timestampMs) > 18_000L) {
                    recentMotionSamples.removeAt(0)
                }
            }
            return 0f
        }

        val speedAccOk = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O && loc.hasSpeedAccuracy()) {
            loc.speedAccuracyMetersPerSecond <= 3.5f
        } else true
        val dopplerKmh = max(0f, loc.speed * 3.6f)
        if (!speedAccOk || loc.accuracy > 30f) {
            return if (loc.accuracy <= 32f) dopplerKmh else 0f
        }

        val prev = recentMotionSamples.lastOrNull()
        if (prev != null) {
            val segDtSec = (fixMs - prev.timestampMs) / 1000.0f
            if (segDtSec < 0.55f) return dopplerKmh
            val segDist = distanceMetersBetween(prev.lat, prev.lon, loc.latitude, loc.longitude)
            val segKmh = (segDist / segDtSec) * 3.6f
            val refMaxKmh = max(prev.speedKmh, dopplerKmh)
            // Scarta salti "teletrasporto" post-cella senza penalizzare frenate reali nel traffico
            if (segDist > 25f && (segKmh > 165.0f || segKmh > max(45.0f, refMaxKmh * 2.5f))) {
                recentMotionSamples.clear()
                consecutiveDepartureFixes.clear()
                preDepartureAnchorLat = loc.latitude
                preDepartureAnchorLon = loc.longitude
                preDepartureAnchorMs = fixMs
                recentMotionSamples.add(NativeGpsSample(fixMs, loc.latitude, loc.longitude, 0f, loc.accuracy))
                return 0f
            }
        }

        while (recentMotionSamples.isNotEmpty() && (fixMs - recentMotionSamples.first().timestampMs) > 18_000L) {
            recentMotionSamples.removeAt(0)
        }
        val currentSample = NativeGpsSample(fixMs, loc.latitude, loc.longitude, dopplerKmh, loc.accuracy)
        recentMotionSamples.add(currentSample)

        val baseVMin = getVMinRipartenzaKmh()
        val baseNReq = getNMisureRipartenza()
        val baseDMin = getDMinRipartenzaM().toFloat()
        val rStall = getRProssimitaStalloM().toFloat()

        val boardingWindowActive = isCabinBoardingWindowActive(nowWallMs)
        val nearParkedCarContext = hasActiveParking() && (
            isLeavingSoonActive ||
            passedThroughStall ||
            boardingWindowActive ||
            (lastDistanceFromCarMeters != null && lastDistanceFromCarMeters!! <= max(45f, rStall + 15f))
        )
        val farFromParkedCarContext = !nearParkedCarContext && !isCarBtConnected

        while (recentRealStepTimesMs.isNotEmpty() && (nowWallMs - recentRealStepTimesMs.first()) > 8_000L) {
            recentRealStepTimesMs.removeAt(0)
        }
        val stepsLast6s = recentRealStepTimesMs.count { (nowWallMs - it) <= 6_000L }

        if (isActiveJoggingBlockingGpsInCar(dopplerKmh, nearParkedCarContext, nowWallMs)) {
            consecutiveDepartureFixes.clear()
            return dopplerKmh
        }

        val stillCabinDepartureContext = (userActivityState == STATE_STILL && nearParkedCarContext && stepsLast6s == 0)

        val effVMin = when {
            stillCabinDepartureContext -> baseVMin
            farFromParkedCarContext -> max(baseVMin + 10.0f, 22.0f)
            stepsLast6s >= 8 && !nearParkedCarContext -> max(baseVMin + 4.0f, baseVMin * 1.25f)
            stepsLast6s >= 4 && !nearParkedCarContext -> max(baseVMin + 2.0f, baseVMin * 1.12f)
            else -> baseVMin
        }
        val effNReq = when {
            stillCabinDepartureContext -> baseNReq
            farFromParkedCarContext -> max(baseNReq + 2, 4)
            stepsLast6s >= 8 && !nearParkedCarContext -> max(baseNReq + 2, 4)
            stepsLast6s >= 4 && !nearParkedCarContext -> max(baseNReq + 1, 3)
            else -> baseNReq
        }
        val effDMin = when {
            stillCabinDepartureContext -> baseDMin
            farFromParkedCarContext -> max(baseDMin, 50f)
            stepsLast6s >= 8 && !nearParkedCarContext -> max(baseDMin + 8f, 32f)
            stepsLast6s >= 4 && !nearParkedCarContext -> max(baseDMin + 4f, 28f)
            else -> baseDMin
        }

        if (dopplerKmh >= effVMin) {
            consecutiveDepartureFixes.add(currentSample)
        } else {
            consecutiveDepartureFixes.clear()
        }
        while (consecutiveDepartureFixes.size > effNReq) {
            consecutiveDepartureFixes.removeAt(0)
        }

        if (consecutiveDepartureFixes.size >= effNReq) {
            val firstFix = consecutiveDepartureFixes.first()
            val lastFix = consecutiveDepartureFixes.last()
            val spanSec = (lastFix.timestampMs - firstFix.timestampMs) / 1000.0f
            val avgSpeedKmh = consecutiveDepartureFixes.map { it.speedKmh }.average().toFloat()

            // Regola 3 (anti-zigzag): vicino allo stallo valuta gli ultimi campioni della partenza attiva
            // (almeno 3 punti entro 8s anche con N=2), escludendo drift da fermo e retromarcia iniziale
            val zigSamples: List<NativeGpsSample> = if (nearParkedCarContext) {
                val targetCount = max(consecutiveDepartureFixes.size, 3)
                val tail = ArrayList<NativeGpsSample>(targetCount)
                for (i in recentMotionSamples.indices.reversed()) {
                    val s = recentMotionSamples[i]
                    if ((fixMs - s.timestampMs) > 8_000L) break
                    tail.add(s)
                    if (tail.size >= targetCount) break
                }
                tail.reverse()
                if (tail.size >= 2) tail else consecutiveDepartureFixes
            } else {
                recentMotionSamples
            }
            var seriesPathM = 0f
            for (i in 1 until zigSamples.size) {
                seriesPathM += distanceMetersBetween(
                    zigSamples[i - 1].lat, zigSamples[i - 1].lon,
                    zigSamples[i].lat, zigSamples[i].lon
                )
            }
            val seriesFirst = zigSamples.firstOrNull()
            val seriesChordM = if (seriesFirst != null) {
                distanceMetersBetween(seriesFirst.lat, seriesFirst.lon, loc.latitude, loc.longitude)
            } else 0f
            val minSeriesChordM = if (nearParkedCarContext) (if (effNReq <= 2) 4.0f else 6.0f) else max(10f, effDMin * 0.40f)
            val antiZigzagOk = (zigSamples.size < 2) || (
                seriesChordM >= minSeriesChordM &&
                (seriesPathM <= 1.0f || (seriesChordM / seriesPathM) >= 0.65f)
            )

            // Regola 2 (allontanamento netto reale): distanza dallo stallo attivo (P1/P2) o dall'ancora di sosta
            val targetSlot = when {
                declaredLeavingSlot == 1 || declaredLeavingSlot == 2 -> declaredLeavingSlot
                cabinBoardingSlot == 1 || cabinBoardingSlot == 2 -> cabinBoardingSlot
                else -> resolveActualDepartingSlot()
            }
            val stallCoords = getParkedLatLonForSlot(targetSlot) ?: getParkedLatLonForSlot(1) ?: getParkedLatLonForSlot(2)
            val stallDisp = stallCoords?.let { (sLat, sLon) ->
                distanceMetersBetween(sLat, sLon, loc.latitude, loc.longitude)
            } ?: 0f
            val anchorAgeMs = if (preDepartureAnchorMs > 0L) (fixMs - preDepartureAnchorMs) else Long.MAX_VALUE
            val anchorDisp = if (preDepartureAnchorLat != null && preDepartureAnchorLon != null && anchorAgeMs <= 120_000L) {
                distanceMetersBetween(preDepartureAnchorLat!!, preDepartureAnchorLon!!, loc.latitude, loc.longitude)
            } else 0f
            val effectiveDisp = if (nearParkedCarContext) max(stallDisp, anchorDisp) else max(anchorDisp, seriesChordM)
            val reqDispM = if (nearParkedCarContext && avgSpeedKmh >= max(baseVMin + 4.0f, 14.0f)) {
                min(effDMin, max(15f, effDMin * 0.70f))
            } else {
                effDMin
            }
            val netDisplacementOk = effectiveDisp >= reqDispM
            val minSpanSec = when {
                farFromParkedCarContext -> 6.0f
                nearParkedCarContext && effNReq <= 2 -> 0.8f
                else -> 1.2f
            }

            val rProsVerifyM = getRProssimitaStalloM().toFloat()
            val recentlyAtStallVerify = (nowWallMs - max(lastNearStallP1Ms, lastNearStallP2Ms)) <= (getTImbarcoAutoSec() * 1000L)
            val firstFixStallDisp = stallCoords?.let { (sLat, sLon) ->
                distanceMetersBetween(sLat, sLon, firstFix.lat, firstFix.lon)
            } ?: Float.MAX_VALUE
            val nearStallForJogVerify = hasActiveParking() && (
                isLeavingSoonActive ||
                passedThroughStall ||
                isCabinBoardingWindowActive() ||
                recentlyAtStallVerify ||
                (stallCoords != null && (stallDisp <= rProsVerifyM || firstFixStallDisp <= (rProsVerifyM + 10f)))
            )
            val walkBlockedInVerify = isActiveJoggingBlockingGpsInCar(avgSpeedKmh, nearStallForJogVerify, nowWallMs)

            if (spanSec >= minSpanSec && avgSpeedKmh >= effVMin && antiZigzagOk && netDisplacementOk && !walkBlockedInVerify) {
                val postParkRemSec = getPostParkGpsMoratoriumRemainingSec(nowWallMs)
                if (postParkRemSec > 0) {
                    consecutiveDepartureFixes.clear()
                    if (nowWallMs - lastPostParkMoratoriumLogMs >= 15_000L) {
                        lastPostParkMoratoriumLogMs = nowWallMs
                        logDeviceTrace("DEV_GPS_MORATORIUM_BLOCK", "GPS_VERIFY", mapOf("remSec" to postParkRemSec, "spd" to ((avgSpeedKmh * 10f).toInt() / 10.0), "tImbarcoSec" to getTImbarcoAutoSec()))
                    }
                } else if (userActivityState != STATE_IN_CAR && !carPromptShownInCurrentBout && !isGpsInCarBlockedByRecentDeny()) {
                    carPromptShownInCurrentBout = true
                    clearCabinBoardingWindow(consumeStillSession = true)
                    stopNoStepGpsWindow()
                    noStepGpsCycleCount = 0
                    enterInCarWithDepartureCountdown(source = "gps")
                } else if (userActivityState != STATE_IN_CAR) {
                    clearCabinBoardingWindow(consumeStillSession = true)
                    stopNoStepGpsWindow()
                    noStepGpsCycleCount = 0
                    gpsRestingAfterAnalysis = true
                    updateDynamicAccelerometerRegistration(shouldListen = true)
                    transitionUserState(STATE_MOVING)
                }
            }
        }

        return dopplerKmh
    }

    private fun syncRemoteSystemSettingsIfNeeded(force: Boolean = false) {
        val now = System.currentTimeMillis()
        if (!force && (now - lastRemoteSettingsSyncMs) < 45_000L) return
        lastRemoteSettingsSyncMs = now
        Thread {
            try {
                val conn = (URL("https://parknow-api.onrender.com/api/admin/settings").openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 8000
                    readTimeout = 8000
                }
                if (conn.responseCode == 200) {
                    val raw = conn.inputStream.bufferedReader().use { it.readText() }
                    val root = JSONObject(raw)
                    val cfg = root.optJSONObject("settings") ?: root
                    handler.post {
                        val ed = prefs.edit()
                        var changed = false
                        fun syncInt(key: String, minV: Int, maxV: Int, defV: Int) {
                            if (!cfg.isNull(key)) {
                                val v = cfg.optDouble(key, Double.NaN)
                                if (!v.isNaN()) {
                                    val clamped = v.toInt().coerceIn(minV, maxV)
                                    if (prefs.getInt(key, defV) != clamped) {
                                        ed.putInt(key, clamped)
                                        changed = true
                                    }
                                }
                            }
                        }
                        syncInt("n_passi", 5, 500, 50)
                        syncInt("t0_passi_sec", 5, 300, 30)
                        syncInt("geofence_radius_m", 20, 2000, 100)
                        syncInt("delta_gps_m", 50, 500, 150)
                        syncInt("t_grazia_min", 1, 60, 5)
                        syncInt("t_countdown_sec", 5, 120, 30)
                        syncInt("dt_countdown_min", 1, 60, 5)
                        syncInt("d_sgancio_m", 40, 300, 80)
                        refreshCoTravelStatusAsync()
                        syncInt("auto_release_delay_s", 5, 600, 60)
                        syncInt("n_misure_ripartenza", 2, 8, 3)
                        syncInt("d_min_ripartenza_m", 10, 100, 25)
                        syncInt("r_prossimita_stallo_m", 10, 80, 30)
                        syncInt("t_imbarco_auto_sec", 30, 600, 180)
                        syncInt("fin_rilascio_min", 5, 180, 30)
                        syncInt("r_geofence_rilascioprogrammato_m", 200, 3000, 1000)
                        syncInt("sched_pre_notify_min", 5, 60, 15)
                        syncInt("sched_postpone_step_min", 5, 60, 15)
                        syncInt("sched_max_eta_cancel_min", 5, 60, 20)
                        syncInt("sched_eta_alert_delta_min", 2, 15, 4)
                        syncInt("reward_sched_today", 0, 100, 5)
                        syncInt("reward_sched_recurring", 0, 100, 5)
                        cfg.optJSONObject("sched_texts")?.let { st ->
                            val merged = ScheduledReleaseEngine.loadCfg(prefs)
                            val keys = st.keys()
                            while (keys.hasNext()) { val k = keys.next(); merged.put(k, st.opt(k)) }
                            ed.putString(ScheduledReleaseEngine.CFG_KEY, merged.toString())
                            changed = true
                        }
                        if (!cfg.isNull("v_min_ripartenza_kmh")) {
                            val vv = cfg.optDouble("v_min_ripartenza_kmh", Double.NaN)
                            if (!vv.isNaN()) {
                                val vf = vv.toFloat().coerceIn(6.0f, 25.0f)
                                if (abs(getVMinRipartenzaKmh() - vf) > 0.05f) {
                                    ed.putFloat("v_min_ripartenza_kmh", vf)
                                    changed = true
                                }
                            }
                        }
                        if (!cfg.isNull("k_retro_proiezione_parcheggio")) {
                            val kv = cfg.optDouble("k_retro_proiezione_parcheggio", Double.NaN)
                            if (!kv.isNaN()) {
                                val kf = kv.toFloat().coerceIn(0.0f, 2.5f)
                                val prevK = getKRetroProiezioneParcheggio()
                                if (abs(prevK - kf) > 0.0005f) {
                                    ed.putFloat("k_retro_proiezione_parcheggio", kf)
                                    changed = true
                                }
                            }
                        }
                        val notifsObj = cfg.optJSONObject("notifications")
                        if (notifsObj != null) {
                            for (nKey in listOf("home_exit_release", "geofence_release", "departure_countdown", "unknown_wifi", "departure_released")) {
                                val item = notifsObj.optJSONObject(nKey) ?: continue
                                val t = item.optString("title", "").trim()
                                val b = item.optString("body", "").trim()
                                if (t.isNotEmpty() && prefs.getString("notif_${nKey}_title", null) != t) {
                                    ed.putString("notif_${nKey}_title", t)
                                    changed = true
                                }
                                if (b.isNotEmpty() && prefs.getString("notif_${nKey}_body", null) != b) {
                                    ed.putString("notif_${nKey}_body", b)
                                    changed = true
                                }
                            }
                        }
                        if (changed) {
                            ed.apply()
                            persistAndBroadcastState(forceNotification = false)
                        }
                    }
                }
                conn.disconnect()
            } catch (_: Exception) {}
        }.start()
    }

    private fun postAutoParkedSpotToServer(
        lat: Double,
        lon: Double,
        accuracyM: Float,
        detectionMethod: String,
        telemetry: JSONObject,
        vehicleSlot: Int = 1
    ) {
        if (userActivityState == STATE_CO_MOVING) return
        val uid = resolveActiveUserId()
        if (uid.isBlank()) return
        if (shouldRunCoTravelChecks()) sendCoTravelPingAsync("PARKED", bestAvailableCoTravelLocation())
        val effSlot = if (vehicleSlot == 2) 2 else 1
        val body = JSONObject().apply {
            put("userId", uid)
            put("vehicleSlot", effSlot)
            put("latitude", safeJsonNum(lat, 7))
            put("longitude", safeJsonNum(lon, 7))
            put("detectionMethod", detectionMethod)
            put("accuracyM", safeJsonNum(accuracyM.toDouble(), 1))
            put("telemetry", telemetry)
        }.toString()
        val keyBody = "pending_park_body_s$effSlot"
        val keyTs = "pending_park_ts_s$effSlot"
        prefs.edit().putString(keyBody, body).putLong(keyTs, System.currentTimeMillis()).apply()
        Thread {
            val delays = longArrayOf(0L, 3_500L, 7_500L, 14_000L, 20_000L)
            for (d in delays) {
                if (d > 0L) {
                    try { Thread.sleep(d) } catch (_: Exception) {}
                }
                val curPending = prefs.getString(keyBody, null)
                if (curPending != null && curPending != body) break
                var done = false
                try {
                    val conn = (URL("https://parknow-api.onrender.com/api/parking/park").openConnection() as HttpURLConnection).apply {
                        requestMethod = "POST"
                        connectTimeout = 14000
                        readTimeout = 14000
                        setRequestProperty("Content-Type", "application/json")
                        doOutput = true
                    }
                    conn.outputStream.use { it.write(body.toByteArray()) }
                    val code = conn.responseCode
                    conn.disconnect()
                    if (code in 200..299 || code in 400..499) {
                        if (prefs.getString(keyBody, null) == body) {
                            prefs.edit().remove(keyBody).remove(keyTs).apply()
                        }
                        done = true
                    }
                } catch (_: Exception) {}
                if (done) break
            }
        }.start()
    }

    private fun handleGeofenceEnterEvent(intent: Intent) {
        val event = GeofencingEvent.fromIntent(intent)
        if (event != null && event.hasError()) return
        if (getUserLevel() < 3 || !hasActiveParking() || isOnFixedWifi() || isLeavingSoonActive || userActivityState == STATE_IN_CAR) return
        val tr = event?.geofenceTransition ?: Geofence.GEOFENCE_TRANSITION_ENTER
        if (tr != Geofence.GEOFENCE_TRANSITION_EXIT) {
            selectNearestSlotFromGeofenceIntent(intent)
        }
        val trigLoc = event?.triggeringLocation
        val trigIds = event?.triggeringGeofences?.map { it.requestId } ?: emptyList()
        val exitRefCoords = if (tr == Geofence.GEOFENCE_TRANSITION_EXIT) {
            if (trigIds.contains(GEOFENCE_REQ_ID_P2) && !trigIds.contains(GEOFENCE_REQ_ID)) {
                getParkedLatLonForSlot(2) ?: getParkedLatLon()
            } else {
                getParkedLatLonForSlot(1) ?: getParkedLatLon()
            }
        } else {
            getParkedLatLon()
        }
        var exitDistMeters: Float? = null
        if (trigLoc != null) {
            lastKnownUserLocation = trigLoc
            exitRefCoords?.let { c ->
                val res = FloatArray(1)
                Location.distanceBetween(trigLoc.latitude, trigLoc.longitude, c.first, c.second, res)
                exitDistMeters = res[0]
            }
            getParkedLatLon()?.let { c ->
                val res = FloatArray(1)
                Location.distanceBetween(trigLoc.latitude, trigLoc.longitude, c.first, c.second, res)
                lastDistanceFromCarMeters = res[0]
            }
        }
        val r = getGeofenceRadiusMeters()
        if (tr == Geofence.GEOFENCE_TRANSITION_EXIT) {
            val d = exitDistMeters ?: lastDistanceFromCarMeters
            val accOk = trigLoc == null || trigLoc.accuracy <= 45f
            if (awaitingGeofenceExitBeforeTrigger2 && d != null && d >= r + 20f && accOk) {
                awaitingGeofenceExitBeforeTrigger2 = false
            }
            if (homeExitPromptShownForSession && !pendingHomeExitFirstFixCheck && d != null && d > r && !wasOutsideGeofenceAfterHomeExit) {
                wasOutsideGeofenceAfterHomeExit = true
            }
            val canUnlockDeniedExit = (isReleasePromptDeniedForSession() || getGeofencePromptCount() >= 3) &&
                (!isDenyReleaseMuteActive() || isDenyStartedInsideGeofence())
            val canNormalExitRearm = !isDenyReleaseMuteActive() && !isPreReleaseGeofenceBlocked() &&
                promptShownForCurrentSession && getGeofencePromptCount() == 0 && canSpatialRearmOnExit
            if (!canUnlockDeniedExit && !canNormalExitRearm) return
            val exitLoc = trigLoc ?: lastKnownUserLocation
            val exitEffOk = if (trigLoc != null && d != null) (d - min(trigLoc.accuracy, 45f)) >= r + 5f else (d != null && d >= r + 35f)
            val allOutsideExit = !precisionGateSuppressedForSession ||
                (if (exitLoc != null) isOutsideAllParkedCarGeofences(exitLoc, r + 35f) else !hasSecondaryCarConfigured())
            if (!pendingGraceInitialInsideCheck && d != null && d >= r + 35f && accOk && exitEffOk && allOutsideExit) {
                unlockMoratoriaOnSpatialExit("GEOFENCE_100M_EXIT_OS", d, r)
            } else if (userActivityState == STATE_MOVING) {
                applyApproachLocationRequest(2)
            }
            return
        }
        val nowMs = System.currentTimeMillis()
        if (isDenyReleaseMuteActive(nowMs) || isPreReleaseGeofenceBlocked(nowMs)) return
        val pendingHomeExitWait = pendingHomeExitFirstFixCheck && (nowMs - lastHomeExitPromptMs) < 35_000L
        val inHomeExitAntiOverlap = homeExitPromptShownForSession && ((nowMs - lastHomeExitPromptMs) < 15_000L || pendingHomeExitWait)
        if (!pendingGraceInitialInsideCheck && getGeofencePromptCount() == 0) {
            canSpatialRearmOnExit = true
        }
        if (inHomeExitAntiOverlap && !wasOutsideGeofenceAfterHomeExit) {
            awaitingGeofenceExitBeforeTrigger2 = true
            return
        }
        val recentMove = (userActivityState == STATE_MOVING) ||
            (userActivityState == STATE_STILL && (nowMs - lastMovingStateMs) < 25_000L)
        if (!promptShownForCurrentSession && !inHomeExitAntiOverlap && !awaitingGeofenceExitBeforeTrigger2 && recentMove) {
            triggerReleaseConfirmationPrompt()
            if (userActivityState == STATE_MOVING) applyApproachLocationRequest(2) else stopGeofenceApproachMonitor()
        }
    }

    private fun triggerReleaseConfirmationPrompt() {
        if (getUserLevel() < 3) return
        if (isDenyReleaseMuteActive() || isPreReleaseGeofenceBlocked() || prefs.getBoolean("remote_account_deleted", false) || isOnFixedWifi() || isLeavingSoonActive || isScheduledWindowPinActive || userActivityState == STATE_IN_CAR || (isCarBtConnected && !btDeniedUntilDisconnect) || (isDeviceCharging && !chargingIgnoredUntilUnplug) || ScheduledReleaseEngine.hasImminentOrActiveOccurrence(this, prefs)) return
        if (fastPromptSyncInFlight) return

        fun deliverGeofencePromptNow() {
            if (isDenyReleaseMuteActive() || isPreReleaseGeofenceBlocked() || isOnFixedWifi() || isLeavingSoonActive || isScheduledWindowPinActive || userActivityState == STATE_IN_CAR || (isCarBtConnected && !btDeniedUntilDisconnect) || (isDeviceCharging && !chargingIgnoredUntilUnplug) || ScheduledReleaseEngine.hasImminentOrActiveOccurrence(this, prefs)) return
            val resolvedSlot = getEffectiveActiveSlot()
            activeTargetVehicleSlot = resolvedSlot
            recomputeDistanceToSlotIfPossible(resolvedSlot)
            val wasAlreadyPending = prefs.getBoolean("prompt_release", false)
            promptShownForCurrentSession = true
            canSpatialRearmOnExit = false
            pendingGraceInitialInsideCheck = false
            outsideRearmStreak = 0
            lastReleasePromptIsHomeExit = false
            if (wasAlreadyPending) { prefs.edit().putBoolean("prompt_release", false).apply(); persistAndBroadcastState(forceNotification = false) }
            showReleasePromptNotification(isHomeExit = false)
        }

        val uLoc = lastKnownUserLocation
        val needFastP2Sync = uLoc != null && (
            !hasSyncedWithLocationOnce ||
            (hasSecondaryCarConfigured() && (getParkedLatLonForSlot(2) == null || (System.currentTimeMillis() - lastRemoteSpotSyncMs) > 20_000L))
        )
        if (!needFastP2Sync) {
            deliverGeofencePromptNow()
            return
        }
        fastPromptSyncInFlight = true
        var delivered = false
        val fallbackRun = Runnable {
            if (delivered) return@Runnable
            delivered = true
            fastPromptSyncInFlight = false
            deliverGeofencePromptNow()
        }
        handler.postDelayed(fallbackRun, 2_200L)
        Thread {
            try {
                refreshRemoteSpotsBlockingForPrompt(uLoc!!)
            } finally {
                handler.post {
                    handler.removeCallbacks(fallbackRun)
                    fastPromptSyncInFlight = false
                    syncNativeGeofenceWithActiveParking()
                    if (!delivered) {
                        delivered = true
                        deliverGeofencePromptNow()
                    }
                }
            }
        }.start()
    }

    private fun handleBetaAutoConfirmRelease() {
        if (getUserLevel() < 3) return
        if (graceRearmRunnable != null || isDenyReleaseMuteActive() || isPreReleaseGeofenceBlocked() || getGeofencePromptCount() > 0 || !hasActiveParking() || isLeavingSoonActive) return
        if (isScheduledWindowPinActive || ScheduledReleaseEngine.hasImminentOrActiveOccurrence(this, prefs)) return
        lastLocalConfirmReleaseMs = System.currentTimeMillis()
        prefs.edit().putBoolean("prompt_release", false).apply()
        cancelPromptNotification()
        cancelGracePeriodRearm()
        val betaSlot = getEffectiveActiveSlot()
        activeTargetVehicleSlot = betaSlot
        declaredLeavingSlot = betaSlot
        clearReleasedTripGuard()
        setDeclaredLeavingSlotPersisted(betaSlot)
        prefs.edit().putBoolean("p2_leaving_soon", betaSlot == 2).apply()
        isLeavingSoonActive = true
        isBetaAutoLeavingSoon = true
        precisionGateSuppressedForSession = false
        resetBetaApproachState()
        promptShownForCurrentSession = true
        homeExitPromptShownForSession = true
        pendingHomeExitFirstFixCheck = false
        pendingGraceInitialInsideCheck = false
        awaitingGeofenceExitBeforeTrigger2 = false
        val initEta = computeEtaMinutes(lastDistanceFromCarMeters)
        lastSentEtaMinutes = initEta
        triggerServerRelease(initEta, "BETA_AUTO_GEOFENCE", vehicleSlotOverride = betaSlot)
        showBetaAutoLeavingNotification(initEta)
        updateGeofenceApproachMonitor(triggerImmediateCheck = false)
        persistAndBroadcastState(forceNotification = true)
    }

    private fun revokeBetaAutoLeavingSoon() {
        val revokeSlot = if (declaredLeavingSlot == 1 || declaredLeavingSlot == 2) declaredLeavingSlot else getEffectiveActiveSlot()
        isLeavingSoonActive = false
        isBetaAutoLeavingSoon = false
        lastSentEtaMinutes = -1
        resetBetaApproachState()
        promptShownForCurrentSession = false
        awaitingGeofenceExitBeforeTrigger2 = false
        prefs.edit().putBoolean("prompt_release", false).apply()
        cancelPromptNotification()
        cancelServerRelease("BETA_AUTO_REVOKE_WALKAWAY", vehicleSlotOverride = revokeSlot)
        declaredLeavingSlot = 0
        activeTargetVehicleSlot = 1
        setDeclaredLeavingSlotPersisted(0)
        if (userActivityState != STATE_IN_CAR && getPersistedTripReleasedSlot() == 0) setLastDrivenVehicleSlot(0)
        prefs.edit().putBoolean("p2_leaving_soon", false).apply()
        persistAndBroadcastState(forceNotification = false)
    }

    private fun handleUserConfirmRelease(selectedSlot: Int = 1) {
        if (userActivityState == STATE_CO_MOVING) return
        if (shouldRunCoTravelChecks()) sendCoTravelPingAsync("LEADER_CONFIRM", bestAvailableCoTravelLocation())
        lastLocalConfirmReleaseMs = System.currentTimeMillis()
        val effSlot = when {
            selectedSlot == 2 && (getParkedLatLonForSlot(2) != null || hasSecondaryCarConfigured()) -> 2
            selectedSlot != 2 && getParkedLatLonForSlot(1) == null && getParkedLatLonForSlot(2) != null -> 2
            else -> 1
        }
        activeTargetVehicleSlot = effSlot
        declaredLeavingSlot = effSlot
        stopOutCasaApproachMonitor(cancelRemoteApproaching = true)
        clearReleasedTripGuard()
        setDeclaredLeavingSlotPersisted(effSlot)
        recomputeDistanceToSlotIfPossible(effSlot)
        isScheduledLeavingSoon = false
        clearScheduledStageOneState()
        schedRollbackWatchdogRunnable?.let { handler.removeCallbacks(it) }
        schedRollbackWatchdogRunnable = null
        if (effSlot == 1) {
            ScheduledReleaseEngine.consumeActiveWindowForManualRelease(this, prefs)
        }
        prefs.edit()
            .putBoolean("prompt_release", false)
            .putBoolean("p2_leaving_soon", effSlot == 2)
            .remove(ScheduledReleaseEngine.ACTIVE_REL_ID_KEY)
            .remove(ScheduledReleaseEngine.ACTIVE_RULE_TYPE_KEY)
            .remove(ScheduledReleaseEngine.ACTIVE_OCC_KEY)
            .apply()
        cancelPromptNotification()
        clearDenyReleaseMute()
        cancelGracePeriodRearm()
        isLeavingSoonActive = true
        isBetaAutoLeavingSoon = false
        resetBetaApproachState()
        promptShownForCurrentSession = true
        homeExitPromptShownForSession = true
        pendingHomeExitFirstFixCheck = false
        pendingGraceInitialInsideCheck = false
        awaitingGeofenceExitBeforeTrigger2 = false
        val selCoords = getParkedLatLonForSlot(effSlot)
        val uLoc = lastKnownUserLocation
        if (selCoords != null && uLoc != null) {
            lastDistanceFromCarMeters = distanceMetersBetween(uLoc.latitude, uLoc.longitude, selCoords.first, selCoords.second)
        }
        val initEta = computeEtaMinutes(lastDistanceFromCarMeters)
        lastSentEtaMinutes = initEta
        triggerServerRelease(initEta, vehicleSlotOverride = effSlot)
        syncNativeGeofenceWithActiveParking()
        updateGeofenceApproachMonitor(triggerImmediateCheck = true)
        persistAndBroadcastState(forceNotification = true)
    }

    private fun handleUserDenyRelease() {
        stopOutCasaApproachMonitor(cancelRemoteApproaching = true)
        val cancelSlot = if (declaredLeavingSlot == 1 || declaredLeavingSlot == 2) declaredLeavingSlot else getEffectiveActiveSlot()
        if (shouldRunCoTravelChecks()) sendCoTravelPingAsync("LEADER_CANCEL", bestAvailableCoTravelLocation())
        val wasLeavingSoon = isLeavingSoonActive
        val wasBetaAuto = isBetaAutoLeavingSoon
        prefs.edit().putBoolean("prompt_release", false).apply()
        cancelPromptNotification()
        isLeavingSoonActive = false
        isBetaAutoLeavingSoon = false
        if (wasLeavingSoon) {
            cancelServerRelease(if (wasBetaAuto) "BETA_USER_CANCEL" else "USER_CANCEL", vehicleSlotOverride = cancelSlot)
        }
        declaredLeavingSlot = 0
        activeTargetVehicleSlot = 1
        setDeclaredLeavingSlotPersisted(0)
        if (userActivityState != STATE_IN_CAR && getPersistedTripReleasedSlot() == 0) setLastDrivenVehicleSlot(0)
        prefs.edit().putBoolean("p2_leaving_soon", false).apply()
        lastSentEtaMinutes = -1
        passedThroughStall = false
        startDenyReleaseMute()
        logDeviceTrace(
            "DEV_PROMPT_DENIED",
            "NOTIF_USER_DENY",
            mapOf(
                "slot" to cancelSlot,
                "wasLeavingSoon" to wasLeavingSoon,
                "wasBetaAuto" to wasBetaAuto,
                "muteMin" to getTGraziaMin(),
                "sessionLocked" to true,
                "state" to userActivityState,
                "distM" to (lastDistanceFromCarMeters?.toInt() ?: -1)
            ),
            flushNow = true
        )
        if (userActivityState == STATE_MOVING && !isOnFixedWifi() && hasActiveParking()) {
            updateGeofenceApproachMonitor(triggerImmediateCheck = false)
        }
        persistAndBroadcastState(forceNotification = false)
    }

    private fun handleUserConfirmInCarFromNotif() {
        completeDepartureCountdownAutoAccept()
    }

    private fun isGpsInCarBlockedByRecentDeny(): Boolean {
        if (lastInCarDenyMs <= 0L) return false
        if ((System.currentTimeMillis() - lastInCarDenyMs) >= getDTCountdownMin() * 60_000L) {
            lastInCarDenyMs = 0L
            return false
        }
        return true
    }

    private fun handleUserDenyInCarFromNotif() {
        if (!isLeavingSoonActive && shouldRunCoTravelChecks()) sendCoTravelPingAsync("LEADER_CANCEL", bestAvailableCoTravelLocation())
        lastInCarDenyMs = System.currentTimeMillis()
        pedestrianStepsSinceLastDeny = 0
        deferredChargingCheckRunnable?.let { handler.removeCallbacks(it); deferredChargingCheckRunnable = null }
        if (isCarBtConnected) {
            btDeniedUntilDisconnect = true
        }
        if (isDeviceCharging) {
            chargingIgnoredUntilUnplug = true
            chargingSessionHandled = true
        }
        carPromptShownInCurrentBout = true
        inCarDepartureConfirmedForSession = false
        resetGnssMotionBuffer(requireWarmup = true)
        stopDepartureCountdown(clearNotif = true)
        stopMovingVerifyGps()
        stopPassiveInCarLocation()
        stopParkingCaptureSession()
        gpsRestingAfterAnalysis = true
        stopNoStepGpsWindow()
        if (isLeavingSoonActive && hasActiveParking() && !isOnFixedWifi()) {
            userActivityState = STATE_MOVING
            lastMovingStateMs = System.currentTimeMillis()
            updateDynamicAccelerometerRegistration(shouldListen = false)
            updateGeofenceApproachMonitor(triggerImmediateCheck = true)
        } else {
            val fallbackState = anchoredStationaryState ?: STATE_STILL
            userActivityState = fallbackState
            updateDynamicAccelerometerRegistration(shouldListen = (!isCarBtConnected && !isDeviceCharging))
        }
        persistAndBroadcastState(forceNotification = true)
    }

    private fun completeAutomaticVehicleDeparture() {
        lastNativeServerReleaseMs = System.currentTimeMillis()
        val persistedDecl = getPersistedDeclaredLeavingSlot()
        val declaredSlot = when {
            isLeavingSoonActive && (declaredLeavingSlot == 1 || declaredLeavingSlot == 2) -> declaredLeavingSlot
            persistedDecl == 1 || persistedDecl == 2 -> persistedDecl
            else -> 0
        }
        val actualSlot = resolveActualDepartingSlot()
        val wrongCarTaken = (declaredSlot == 1 || declaredSlot == 2) && actualSlot != declaredSlot
        lockDrivenTripSlot(actualSlot, markReleased = true)

        cancelPromptNotification()
        cancelInCarPromptNotification()
        triggerServerRelease(
            minutes = 0,
            triggerSource = if (wrongCarTaken) "WRONG_CAR_DEPARTURE" else null,
            vehicleSlotOverride = actualSlot,
            declaredSlotOverride = if (wrongCarTaken) declaredSlot else null,
            wrongCarTaken = wrongCarTaken
        )
        schedRollbackWatchdogRunnable?.let { handler.removeCallbacks(it) }
        schedRollbackWatchdogRunnable = null
        isBetaAutoLeavingSoon = false
        isScheduledLeavingSoon = false
        clearScheduledStageOneState()
        resetBetaApproachState()
        if (!wrongCarTaken) {
            ScheduledReleaseEngine.consumeActiveWindowForManualRelease(this, prefs)
        }
        if (wrongCarTaken) {
            showWrongCarPenaltyNotification(declaredSlot, actualSlot)
        } else {
            showDepartureReleasedNotification()
        }
        resetSessionFlagsAndClearParking(slotToClear = actualSlot)
        if (userActivityState == STATE_IN_CAR) {
            inCarDepartureConfirmedForSession = true
            startPassiveInCarLocation()
        }
        val finalUserLvl = prefs.getInt("user_level", 3).coerceIn(1, 3)
        if (finalUserLvl < 3) {
            persistAndBroadcastState(forceNotification = false)
            return
        }
        persistAndBroadcastState(forceNotification = true)
    }

    private fun resetSessionFlagsAndClearParking(slotToClear: Int = activeTargetVehicleSlot, fromRemoteSync: Boolean = false) {
        val nowMs = System.currentTimeMillis()
        val otherSlot = if (slotToClear == 2) 1 else 2
        val preserveOtherLeaving = fromRemoteSync &&
            isLeavingSoonActive &&
            declaredLeavingSlot == otherSlot &&
            getParkedLatLonForSlot(otherSlot) != null
        val ed = prefs.edit()
        if (slotToClear == 2) {
            lastLocalReleaseP2Ms = nowMs
            ed.remove("parked_lat_p2")
                .remove("parked_lon_p2")
                .remove("parked_source_p2")
                .remove("parked_local_epoch_ms_p2")
                .putBoolean("p2_leaving_soon", false)
        } else {
            lastLocalReleaseMs = nowMs
            ed.remove("parked_lat")
                .remove("parked_lon")
                .remove("parked_source")
                .remove("parked_local_epoch_ms")
        }
        if (!preserveOtherLeaving) {
            if (userActivityState != STATE_IN_CAR) {
                inCarDepartureConfirmedForSession = false
            }
            isLeavingSoonActive = false
            lastSentEtaMinutes = -1
            declaredLeavingSlot = 0
            ed.putBoolean("prompt_in_car", false)
                .putBoolean("prompt_release", false)
                .putBoolean("p2_leaving_soon", false)
        }
        ed.apply()
        if (!preserveOtherLeaving) {
            cancelGracePeriodRearm()
            promptShownForCurrentSession = false
            canSpatialRearmOnExit = false
            resetHomeExitSessionFlags()
            passedThroughStall = false
            val lockedTripSlot = getPersistedTripReleasedSlot()
            activeTargetVehicleSlot = when {
                !fromRemoteSync && (lockedTripSlot == 1 || lockedTripSlot == 2) -> lockedTripSlot
                getParkedLatLonForSlot(1) != null -> 1
                getParkedLatLonForSlot(2) != null && !prefs.getBoolean("p2_hidden_by_privacy", false) -> 2
                else -> 1
            }
        }
        lastGeofenceCoords = null
        lastGeofenceCoordsP2 = null
        lastGeofenceRadiusMeters = -1f
        try { geofencingClient.removeGeofences(listOf(GEOFENCE_REQ_ID, GEOFENCE_REQ_ID_P2)) } catch (_: Exception) {}
        if (hasActiveParking()) {
            syncNativeGeofenceWithActiveParking()
        }
    }

    private fun persistAndBroadcastState(forceNotification: Boolean) {
        checkWallClockScheduledWindowExpiry()
        val pendingRelSlot = prefs.getInt("pending_server_release_slot", 1).coerceIn(1, 2)
        if (!releaseFlushInFlight && prefs.contains("pending_server_release_body") && getParkedLatLonForSlot(pendingRelSlot) == null) {
            flushPendingServerReleaseIfAny()
        }
        try {
            val ed = prefs.edit()
                .putString("user_state", userActivityState)
                .putInt("session_steps", sessionSteps)
            if (anchoredStationaryState != null) {
                ed.putString("anchored_place_state", anchoredStationaryState)
            } else {
                ed.remove("anchored_place_state")
            }
            ed.apply()

            if (forceNotification || lastNotifiedTitleState != userActivityState || lastNotifiedGpsMode != gpsHighAccuracyActive) {
                lastNotifiedTitleState = userActivityState
                lastNotifiedGpsMode = gpsHighAccuracyActive
                updateForegroundStatusNotification()
            }

            val snap = buildSnapshotMap()
            uiStateListener?.invoke(snap)
        } catch (_: Exception) {}
    }

    private fun userStateItalianLabel(): String {
        return when (userActivityState) {
            STATE_AT_HOME -> "A casa"
            STATE_AT_WORK -> "Al lavoro"
            STATE_STILL -> "Attualmente fermo"
            STATE_MOVING -> "In Movimento"
            STATE_IN_CAR -> "In Auto"
            STATE_CO_MOVING -> coTravelLeaderName?.trim()?.takeIf { it.isNotEmpty() }?.let { "In movimento con $it" } ?: "In movimento (condiviso)"
            else -> "Attualmente fermo"
        }
    }

    private fun updateForegroundStatusNotification() {
        try {
            val openPi = PendingIntent.getActivity(this, 10, Intent(this, MainActivity::class.java), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val wifiNote = if ((userActivityState == STATE_AT_HOME || userActivityState == STATE_AT_WORK) && !isOnFixedWifi()) " • Wi-Fi assente" else ""
            val gpsText = if (userActivityState == STATE_CO_MOVING) "Notifiche e parcheggio sospesi • Targa condivisa" else (if (gpsHighAccuracyActive) "GPS alta precisione attivo" else "GPS in risparmio") + wifiNote
            val builder = NotificationCompat.Builder(this, CHANNEL_FG)
                .setSmallIcon(android.R.drawable.ic_menu_mylocation)
                .setContentTitle("Stato utente: ${userStateItalianLabel()}")
                .setContentText(gpsText)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(openPi)
            if (userActivityState == STATE_CO_MOVING) {
                val detachPi = PendingIntent.getBroadcast(this, 88, Intent(ACTION_DETACH_COTRAVEL).setPackage(packageName), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                val leader = coTravelLeaderName?.trim()?.ifEmpty { "partner" } ?: "partner"
                builder.addAction(0, "Non sono con $leader — Sgancia", detachPi)
            }
            val notif = builder.build()
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(FG_NOTIF_ID, notif)
        } catch (_: Exception) {}
    }

    private var lastShownSosRequestId: String? = null

    private fun maybeShowSosNotification(sos: JSONObject) {
        val reqId = sos.optString("requestId", "").trim()
        if (reqId.isEmpty() || reqId == lastShownSosRequestId) return
        lastShownSosRequestId = reqId
        val spotId = if (sos.isNull("spotId")) "" else sos.opt("spotId")?.toString().orEmpty()
        val title = sos.optString("title", "SOS Parcheggio nella tua zona").ifBlank { "SOS Parcheggio nella tua zona" }
        val body = sos.optString("body", "Un automobilista cerca posto vicino alla tua auto.").ifBlank { "Un automobilista cerca posto vicino alla tua auto." }
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            fun makePi(code: Int, action: String): PendingIntent {
                val it = Intent(action)
                    .setPackage(packageName)
                    .putExtra("sos_request_id", reqId)
                    .putExtra("sos_spot_id", spotId)
                return PendingIntent.getBroadcast(this, code, it, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            }
            val notif = NotificationCompat.Builder(this, CHANNEL_ALERT)
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setAutoCancel(true)
                .addAction(0, "Entro 5 min", makePi(9416, ACTION_SOS_ETA_5))
                .addAction(0, "Entro 15 min", makePi(9417, ACTION_SOS_ETA_15))
                .addAction(0, "Non parto", makePi(9418, ACTION_SOS_DECLINE))
                .build()
            nm.notify(SOS_NOTIF_ID, notif)
        } catch (_: Exception) {}
    }

    private fun handleSosResponseAction(action: String, requestId: String?, spotId: String?) {
        val reqId = requestId?.trim().orEmpty()
        if (reqId.isEmpty()) return
        try {
            (getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager)?.cancel(SOS_NOTIF_ID)
        } catch (_: Exception) {}
        val userId = resolveActiveUserId()
        if (userId.isBlank()) return
        Thread {
            try {
                val payload = JSONObject().apply {
                    put("userId", userId)
                    put("requestId", reqId)
                    if (!spotId.isNullOrBlank()) put("spotId", spotId)
                    put("action", action)
                }
                val conn = (URL("https://parknow-api.onrender.com/api/parking/sos-respond").openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    setRequestProperty("Content-Type", "application/json")
                    doOutput = true
                    connectTimeout = 5000
                    readTimeout = 5000
                }
                conn.outputStream.use { it.write(payload.toString().toByteArray(Charsets.UTF_8)) }
                val code = conn.responseCode
                val respStr = try {
                    val stream = if (code in 200..299) conn.inputStream else conn.errorStream
                    stream?.bufferedReader()?.use { it.readText() }.orEmpty()
                } catch (_: Exception) { "" }
                conn.disconnect()
                val respObj = try { if (respStr.isNotBlank()) JSONObject(respStr) else null } catch (_: Exception) { null }
                val toastMsg = when {
                    respObj?.optBoolean("expired", false) == true -> "Richiesta SOS già conclusa, grazie!"
                    code in 200..299 && action == "ETA_5" -> "SOS confermato: stima rilascio entro 5 min"
                    code in 200..299 && action == "ETA_15" -> "SOS confermato: stima rilascio entro 15 min"
                    code in 200..299 && action == "DECLINE" -> "Richiesta SOS ignorata (nessuna penalità)"
                    else -> respObj?.optString("error", "")?.ifBlank { "Errore invio risposta SOS" } ?: "Errore invio risposta SOS"
                }
                handler.post {
                    try {
                        android.widget.Toast.makeText(applicationContext, toastMsg, android.widget.Toast.LENGTH_SHORT).show()
                    } catch (_: Exception) {}
                }
            } catch (_: Exception) {}
        }.start()
    }

    private fun handleSaveWifiAction(ssid: String?, isHome: Boolean) {
        val clean = ssid?.replace("\"", "")?.trim()?.takeIf { it.isNotEmpty() } ?: return
        val key = if (isHome) "home_wifi_ssid" else "work_wifi_ssid"
        val otherKey = if (isHome) "work_wifi_ssid" else "home_wifi_ssid"
        val targetState = if (isHome) STATE_AT_HOME else STATE_AT_WORK
        resetAnchoredStepsCounter()
        activeWifiIsFixed = true
        anchoredStationaryState = targetState
        lastCallbackWifiSsid = clean
        currentConnectedWifiSsid = clean
        pendingUnknownWifiSsid = null
        noStepGpsCycleCount = 0
        gpsRestingAfterAnalysis = false
        carPromptShownInCurrentBout = false
        boutStepsSinceStationary = 0
        stopMovingVerifyGps()
        stopPassiveInCarLocation()
        stopParkingCaptureSession()
        stopNoStepGpsWindow()
        stopDepartureCountdown(clearNotif = true)
        inCarDepartureConfirmedForSession = false
        if (isDeviceCharging) {
            chargingIgnoredUntilUnplug = true
            chargingSessionHandled = true
        }
        updateDynamicAccelerometerRegistration(shouldListen = false)
        cancelReleasePromptNotification()
        val targetList = splitCsv(prefs.getString(key, ""))
        if (targetList.none { it.equals(clean, ignoreCase = true) }) targetList.add(clean)
        val otherList = splitCsv(prefs.getString(otherKey, "")).filter { !it.equals(clean, ignoreCase = true) }
        val ignSet = (prefs.getStringSet("ignored_wifis", emptySet()) ?: emptySet()).filter { !it.equals(clean, ignoreCase = true) }.toSet()
        prefs.edit()
            .putString(key, targetList.joinToString(","))
            .putString(otherKey, otherList.joinToString(","))
            .putStringSet("ignored_wifis", ignSet)
            .apply()
        try {
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(WIFI_PROMPT_NOTIF_ID)
        } catch (_: Exception) {}
        transitionUserState(targetState)
    }

    private fun handleIgnoreWifiAction(ssid: String?) {
        val clean = ssid?.replace("\"", "")?.trim()?.takeIf { it.isNotEmpty() } ?: return
        val current = (prefs.getStringSet("ignored_wifis", emptySet()) ?: emptySet()).toMutableSet()
        current.add(clean)
        prefs.edit().putStringSet("ignored_wifis", current).apply()
        pendingUnknownWifiSsid = null
        try {
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(WIFI_PROMPT_NOTIF_ID)
        } catch (_: Exception) {}
    }

    private fun isBtMacIgnored(mac: String): Boolean {
        val norm = mac.trim().uppercase()
        if (norm.isEmpty()) return true
        val ign = prefs.getStringSet("ignored_bt_macs", emptySet()) ?: emptySet()
        return ign.any { it.trim().uppercase() == norm }
    }

    private fun cancelBtPromptNotification() {
        try {
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(BT_PROMPT_NOTIF_ID)
        } catch (_: Exception) {}
    }

    private fun cleanCarDisplayLabel(raw: String?, fallback: String): String {
        val base = (raw ?: "").replace("(P1)", "", ignoreCase = true)
            .replace("(P2)", "", ignoreCase = true)
            .replace("Auto P1", "", ignoreCase = true)
            .replace("Auto P2", "", ignoreCase = true)
            .replace("Auto 1", "", ignoreCase = true)
            .replace("Auto 2", "", ignoreCase = true)
            .trim()
        return if (base.isNotEmpty()) base else fallback
    }

    private fun promptUnknownCarBluetooth(devMac: String, devName: String) {
        val norm = devMac.trim().uppercase()
        if (norm.isEmpty() || resolveCarBtSlotForMac(norm) != 0 || isBtMacIgnored(norm)) return
        if (sessionPromptedBtMacs.contains(norm) && pendingUnknownBtMac == norm) return
        sessionPromptedBtMacs.add(norm)
        pendingUnknownBtMac = norm
        pendingUnknownBtName = devName
        showUnknownBtPromptNotification(norm, devName)
        persistAndBroadcastState(forceNotification = false)
    }

    private fun showUnknownBtPromptNotification(mac: String, name: String) {
        try {
            val hasTwoCars = hasSecondaryCarConfigured()
            val p1Full = cleanCarDisplayLabel(prefs.getString("car_p1_label", null), "Auto 1")
            val p2Full = cleanCarDisplayLabel(prefs.getString("car_p2_label", null), "Auto 2")
            val openAppPi = PendingIntent.getActivity(
                this, 40,
                Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val saveP1Pi = PendingIntent.getBroadcast(
                this, 41,
                Intent(ACTION_SAVE_BT_P1).setPackage(packageName).putExtra("bt_mac", mac).putExtra("bt_name", name),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val saveP2Pi = PendingIntent.getBroadcast(
                this, 42,
                Intent(ACTION_SAVE_BT_P2).setPackage(packageName).putExtra("bt_mac", mac).putExtra("bt_name", name),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val ignorePi = PendingIntent.getBroadcast(
                this, 43,
                Intent(ACTION_IGNORE_BT).setPackage(packageName).putExtra("bt_mac", mac),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            val title = "Bluetooth rilevato: $name"
            val body = if (hasTwoCars) {
                "Scegli a quale auto registrata attribuire questo Bluetooth:\n• A1: $p1Full\n• A2: $p2Full"
            } else {
                "Vuoi attribuire questo Bluetooth alla tua auto ($p1Full)?"
            }

            val builder = NotificationCompat.Builder(this, CHANNEL_ALERT)
                .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setContentIntent(openAppPi)
                .setAutoCancel(true)

            if (hasTwoCars) {
                val p1Short = if (p1Full.length > 9) p1Full.take(9).trim() else p1Full
                val p2Short = if (p2Full.length > 9) p2Full.take(9).trim() else p2Full
                builder.addAction(0, "A1 · $p1Short", saveP1Pi)
                builder.addAction(0, "A2 · $p2Short", saveP2Pi)
                builder.addAction(0, "Ignora", ignorePi)
            } else {
                val p1Short = if (p1Full.length > 13) p1Full.take(13).trim() else p1Full
                builder.addAction(0, "Associa a $p1Short", saveP1Pi)
                builder.addAction(0, "Ignora", ignorePi)
            }

            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(BT_PROMPT_NOTIF_ID, builder.build())
        } catch (_: Exception) {}
    }

    private fun handleSaveBtAction(rawMac: String?, rawName: String?, slot: Int) {
        val cleanMac = rawMac?.trim()?.uppercase()?.takeIf { it.isNotEmpty() } ?: return
        val cleanName = rawName?.trim()?.takeIf { it.isNotEmpty() } ?: "Bluetooth Auto"
        val targetSlot = if (slot == 2) 2 else 1
        lastLocalBtAssignMs = System.currentTimeMillis()

        val p1List = splitCsv(prefs.getString("car_bt_mac_p1", null)).map { it.uppercase() }.toMutableList()
        val legacyList = splitCsv(prefs.getString("car_bt_mac", null)).map { it.uppercase() }
        for (m in legacyList) {
            if (!p1List.contains(m)) p1List.add(m)
        }
        val p2List = splitCsv(prefs.getString("car_bt_mac_p2", null)).map { it.uppercase() }.toMutableList()
        p1List.removeAll { p2List.contains(it) }

        if (targetSlot == 2) {
            p1List.removeAll { it == cleanMac }
            if (!p2List.contains(cleanMac)) p2List.add(cleanMac)
        } else {
            p2List.removeAll { it == cleanMac }
            if (!p1List.contains(cleanMac)) p1List.add(cleanMac)
        }

        val ignSet = (prefs.getStringSet("ignored_bt_macs", emptySet()) ?: emptySet())
            .filter { !it.equals(cleanMac, ignoreCase = true) }
            .toSet()

        val ed = prefs.edit()
        if (p1List.isNotEmpty()) {
            val joinedP1 = p1List.distinct().joinToString(",")
            ed.putString("car_bt_mac_p1", joinedP1)
            ed.putString("car_bt_mac", joinedP1)
        } else {
            ed.remove("car_bt_mac_p1")
            ed.remove("car_bt_mac")
        }
        if (p2List.isNotEmpty()) {
            ed.putString("car_bt_mac_p2", p2List.distinct().joinToString(","))
        } else {
            ed.remove("car_bt_mac_p2")
        }
        ed.putStringSet("ignored_bt_macs", ignSet)
        ed.apply()

        pendingUnknownBtMac = null
        pendingUnknownBtName = null
        sessionPromptedBtMacs.remove(cleanMac)
        cancelBtPromptNotification()

        val currentlyConnected = activelyConnectedUnknownBtMacs.remove(cleanMac) || isMacCurrentlyConnected(cleanMac)
        if (currentlyConnected) {
            isCarBtConnected = true
            connectedCarBtSlot = targetSlot
            btDeniedUntilDisconnect = false
            lastInCarDenyMs = 0L
            onCarBluetoothConnected()
            if (isOnFixedWifi()) {
                persistAndBroadcastState(forceNotification = false)
            }
        } else {
            persistAndBroadcastState(forceNotification = false)
        }

        syncAssignedBtToServer(targetSlot, cleanMac, cleanName)
    }

    private fun handleIgnoreBtAction(rawMac: String?) {
        val cleanMac = rawMac?.trim()?.uppercase()?.takeIf { it.isNotEmpty() } ?: return
        val current = (prefs.getStringSet("ignored_bt_macs", emptySet()) ?: emptySet()).map { it.uppercase() }.toMutableSet()
        current.add(cleanMac)
        prefs.edit().putStringSet("ignored_bt_macs", current).apply()
        activelyConnectedUnknownBtMacs.remove(cleanMac)
        if (pendingUnknownBtMac == cleanMac) {
            pendingUnknownBtMac = null
            pendingUnknownBtName = null
        }
        cancelBtPromptNotification()
        persistAndBroadcastState(forceNotification = false)
    }

    private fun syncAssignedBtToServer(slot: Int, btMac: String, btName: String) {
        val uid = resolveActiveUserId()
        if (uid.isBlank()) return
        Thread {
            try {
                val base = (prefs.getString("backend_base_url", null)?.trim()?.trimEnd('/')?.takeIf { it.isNotEmpty() })
                    ?: "https://parknow-api.onrender.com"
                val conn = (URL("$base/api/vehicles/assign-bluetooth").openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 8000
                    readTimeout = 8000
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json; charset=utf-8")
                }
                val payload = JSONObject().apply {
                    put("userId", uid)
                    put("vehicleSlot", slot)
                    put("btMac", btMac)
                    put("btName", btName)
                }
                conn.outputStream.use { it.write(payload.toString().toByteArray(Charsets.UTF_8)) }
                conn.responseCode
                conn.disconnect()
            } catch (_: Exception) {}
        }.start()
    }

    private fun showUnknownWifiPromptNotification(ssid: String) {
        try {
            val homePi = PendingIntent.getBroadcast(
                this, 31,
                Intent(ACTION_SAVE_WIFI_HOME).setPackage(packageName).putExtra("wifi_ssid", ssid),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val workPi = PendingIntent.getBroadcast(
                this, 32,
                Intent(ACTION_SAVE_WIFI_WORK).setPackage(packageName).putExtra("wifi_ssid", ssid),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val ignorePi = PendingIntent.getBroadcast(
                this, 33,
                Intent(ACTION_IGNORE_WIFI).setPackage(packageName).putExtra("wifi_ssid", ssid),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val wifiTitle = getNotifText("unknown_wifi", "title", "Nuova rete Wi-Fi: {ssid}").replace("{ssid}", ssid)
            val wifiBody = getNotifText("unknown_wifi", "body", "È Casa o Lavoro?").replace("{ssid}", ssid)
            val notif = NotificationCompat.Builder(this, CHANNEL_ALERT)
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle(wifiTitle)
                .setContentText(wifiBody)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setAutoCancel(true)
                .addAction(0, "Casa", homePi)
                .addAction(0, "Lavoro", workPi)
                .addAction(0, "Ignora", ignorePi)
                .build()
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(WIFI_PROMPT_NOTIF_ID, notif)
        } catch (_: Exception) {}
    }

    private fun showAreYouInCarNotification() {
        try {
            val openPi = PendingIntent.getActivity(this, 40, Intent(this, MainActivity::class.java), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val yesPi = PendingIntent.getBroadcast(
                this, 41,
                Intent(ACTION_CONFIRM_IN_CAR).setPackage(packageName),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val noPi = PendingIntent.getBroadcast(
                this, 42,
                Intent(ACTION_DENY_IN_CAR).setPackage(packageName),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val notif = NotificationCompat.Builder(this, CHANNEL_ALERT)
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle("Sei in auto?")
                .setContentText("Rilevata velocità > 10 km/h senza Bluetooth auto collegato.")
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setAutoCancel(true)
                .setContentIntent(openPi)
                .addAction(0, "Sì, sono in auto", yesPi)
                .addAction(0, "No", noPi)
                .build()
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(IN_CAR_PROMPT_NOTIF_ID, notif)
        } catch (_: Exception) {}
    }

    private fun cancelInCarPromptNotification() {
        try {
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(IN_CAR_PROMPT_NOTIF_ID)
        } catch (_: Exception) {}
    }

    private fun registerWifiNetworkCallback() {
        connectivityManager = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        val req = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .build()

        val handleCaps: (NetworkCapabilities) -> Unit = { caps ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val wifiInfo = caps.transportInfo as? WifiInfo
                val raw = cleanValidWifiSsid(wifiInfo?.ssid)
                if (raw != null) {
                    lastCallbackWifiSsid = raw
                }
            }
            handler.post { evaluateConnectedWifiState() }
        }

        val handleLost: () -> Unit = {
            val wasFixed = activeWifiIsFixed
            activeWifiIsFixed = false
            lastCallbackWifiSsid = null
            handler.post {
                if (wasFixed) lastFixedWifiExitMs = System.currentTimeMillis()
                currentConnectedWifiSsid = null
                cancelPendingUnknownWifiPrompt(dismissNotification = true)
                prefs.edit().remove("ui_wifi_ssid").apply()
                gpsRestingAfterAnalysis = false
                evaluateNoFixedWifiAlgorithm()
            }
        }

        networkCallback = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            object : ConnectivityManager.NetworkCallback(FLAG_INCLUDE_LOCATION_INFO) {
                override fun onAvailable(network: Network) {
                    handler.post {
                        evaluateConnectedWifiState()
                        handler.postDelayed({ evaluateConnectedWifiState() }, 1200L)
                    }
                }
                override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) = handleCaps(caps)
                override fun onLost(network: Network) = handleLost()
            }
        } else {
            object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    handler.post {
                        evaluateConnectedWifiState()
                        handler.postDelayed({ evaluateConnectedWifiState() }, 1200L)
                    }
                }
                override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) = handleCaps(caps)
                override fun onLost(network: Network) = handleLost()
            }
        }
        try {
            connectivityManager?.registerNetworkCallback(req, networkCallback!!)
        } catch (_: Exception) {
            networkCallback = null
        }
    }

    private fun startGeofenceSyncWatchdog() {
        geofenceWatchdogRunnable = object : Runnable {
            override fun run() {
                registerStepSensors()
                syncRemoteSystemSettingsIfNeeded(force = false)
                syncRemoteActiveParkingIfNeeded(force = false)
                syncNativeGeofenceWithActiveParking()
                if (!isCarBtConnected) checkInitialBluetoothConnection(triggerTransition = true, promptUnknown = true)
                evaluateConnectedWifiState()
                updateGeofenceApproachMonitor(triggerImmediateCheck = false)
                handler.postDelayed(this, 30_000L)
            }
        }
        handler.post(geofenceWatchdogRunnable!!)
    }

    private fun syncRemoteActiveParkingIfNeeded(force: Boolean = false) {
        val now = System.currentTimeMillis()
        val minInterval = if (prefs.getBoolean("remote_account_deleted", false)) 300_000L else 25_000L
        if (!force && now - lastRemoteSpotSyncMs < minInterval) return
        lastRemoteSpotSyncMs = now
        val userId = resolveActiveUserId()
        if (userId.isBlank()) return
        val uLoc = lastKnownUserLocation
        if (uLoc != null && uLoc.accuracy <= 250f) {
            persistUserLocationForPrivacyIfNeeded(uLoc.latitude, uLoc.longitude)
        } else if (prefs.getString("last_user_lat", null) == null) {
            try {
                fusedLocationClient.lastLocation.addOnSuccessListener { cLoc ->
                    if (cLoc != null && cLoc.accuracy <= 350f) {
                        persistUserLocationForPrivacyIfNeeded(cLoc.latitude, cLoc.longitude)
                        if (!hasSyncedWithLocationOnce) syncRemoteActiveParkingIfNeeded(force = true)
                    }
                }
            } catch (_: Exception) {}
        }
        val qLat = uLoc?.latitude ?: prefs.getString("last_user_lat", null)?.toDoubleOrNull()
        val qLon = uLoc?.longitude ?: prefs.getString("last_user_lon", null)?.toDoubleOrNull()
        val locQuery = if (qLat != null && qLon != null) "&lat=$qLat&lon=$qLon" else ""
        val pendingRelSlotPre = prefs.getInt("pending_server_release_slot", 1).coerceIn(1, 2)
        val pendingRelTsPre = prefs.getLong("pending_server_release_ts", 0L)
        if (!releaseFlushInFlight &&
            !prefs.getString("pending_server_release_body", null).isNullOrBlank() &&
            (now - pendingRelTsPre) < 2 * 3600_000L &&
            getParkedLatLonForSlot(pendingRelSlotPre) == null
        ) {
            flushPendingServerReleaseIfAny()
        }
        flushDeviceTraceBuffer(force = false)
        Thread {
            try {
                flushPendingParkUploadsBlocking()
                val conn = (URL("https://parknow-api.onrender.com/api/parking/my-spot?userId=$userId$locQuery").openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"; connectTimeout = 9000; readTimeout = 9000
                }
                if (conn.responseCode == 200) {
                    if (prefs.getBoolean("remote_account_deleted", false)) prefs.edit().putBoolean("remote_account_deleted", false).apply()
                    if (locQuery.isNotEmpty()) hasSyncedWithLocationOnce = true
                    val root = JSONObject(conn.inputStream.bufferedReader().use { it.readText() })
                    val spot = root.optJSONObject("spotP1") ?: root.optJSONObject("spot")
                    val status = spot?.optString("status", "") ?: ""
                    val lat = when { spot == null -> Double.NaN; !spot.isNull("lat") -> spot.optDouble("lat", Double.NaN); else -> spot.optDouble("latitude", Double.NaN) }
                    val lon = when { spot == null -> Double.NaN; !spot.isNull("lon") -> spot.optDouble("lon", Double.NaN); else -> spot.optDouble("longitude", Double.NaN) }
                    val remoteUpdatedMsP1 = parseIsoUtcMs(spot?.optString("updated_at", null))

                    val spotP2 = root.optJSONObject("spotP2")
                    val statusP2 = spotP2?.optString("status", "") ?: ""
                    val latP2 = when { spotP2 == null -> Double.NaN; !spotP2.isNull("lat") -> spotP2.optDouble("lat", Double.NaN); else -> spotP2.optDouble("latitude", Double.NaN) }
                    val lonP2 = when { spotP2 == null -> Double.NaN; !spotP2.isNull("lon") -> spotP2.optDouble("lon", Double.NaN); else -> spotP2.optDouble("longitude", Double.NaN) }
                    val pendingSos = root.optJSONObject("pendingSos")
                    if (pendingSos != null) handler.post { maybeShowSosNotification(pendingSos) }
                    val p2Privacy = root.optJSONObject("p2Privacy")
                    val p2Reason = p2Privacy?.optString("reason", "") ?: ""
                    val p2Hidden = (p2Reason == "OUTSIDE_MACRO")
                    val p2LocReqOnly = (p2Reason == "LOCATION_REQUIRED")
                    val primaryVeh = root.optJSONObject("primaryVehicle")
                    val secondaryVeh = root.optJSONObject("secondaryVehicle")

                    handler.post {
                        var stateChanged = false
                        val nowPost = System.currentTimeMillis()
                        val confirmGraceElapsed = (nowPost - lastLocalConfirmReleaseMs) > 12_000L
                        val metaEd = prefs.edit()
                        if (!p2LocReqOnly) metaEd.putBoolean("p2_hidden_by_privacy", p2Hidden)
                        val hasSec = secondaryVeh != null && secondaryVeh.optString("status", "") == "ACTIVE"
                        metaEd.putBoolean("has_secondary_car_configured", hasSec)
                        if (primaryVeh != null) {
                            val p1Lbl = listOf(primaryVeh.optString("brand", "").trim(), primaryVeh.optString("model", "").trim()).filter { it.isNotEmpty() }.joinToString(" ").ifEmpty { "Auto P1" }
                            metaEd.putString("car_p1_label", p1Lbl)
                            val srvBt1 = primaryVeh.optString("btMac", "").trim().uppercase()
                            if (srvBt1.isNotEmpty() && (nowPost - lastLocalBtAssignMs) > 30_000L) {
                                val merged1 = (splitCsv(prefs.getString("car_bt_mac_p1", null)) + splitCsv(srvBt1))
                                    .map { it.uppercase() }
                                    .filter { it.isNotEmpty() && !isBtMacIgnored(it) }
                                    .distinct()
                                if (merged1.isNotEmpty()) {
                                    val j1 = merged1.joinToString(",")
                                    metaEd.putString("car_bt_mac_p1", j1)
                                    metaEd.putString("car_bt_mac", j1)
                                }
                            }
                        }
                        if (secondaryVeh != null) {
                            val p2Lbl = listOf(secondaryVeh.optString("brand", "").trim(), secondaryVeh.optString("model", "").trim()).filter { it.isNotEmpty() }.joinToString(" ").ifEmpty { "Auto P2" }
                            metaEd.putString("car_p2_label", p2Lbl)
                            val srvBt2 = secondaryVeh.optString("btMac", "").trim().uppercase()
                            if (srvBt2.isNotEmpty() && (nowPost - lastLocalBtAssignMs) > 30_000L) {
                                val merged2 = (splitCsv(prefs.getString("car_bt_mac_p2", null)) + splitCsv(srvBt2))
                                    .map { it.uppercase() }
                                    .filter { it.isNotEmpty() && !isBtMacIgnored(it) }
                                    .distinct()
                                if (merged2.isNotEmpty()) {
                                    metaEd.putString("car_bt_mac_p2", merged2.joinToString(","))
                                }
                            }
                        }
                        metaEd.apply()

                        // Sync P2 rispettando privacy macro-geofence e coda upload pendente
                        val pendingRelActive = !prefs.getString("pending_server_release_body", null).isNullOrBlank() &&
                            (nowPost - prefs.getLong("pending_server_release_ts", 0L)) < 2 * 3600_000L
                        val pendingRelSlotNow = prefs.getInt("pending_server_release_slot", 1).coerceIn(1, 2)
                        val prevP2 = getParkedLatLonForSlot(2)
                        val recentlyRelP2 = ((nowPost - lastLocalReleaseP2Ms) < 45_000L) || (pendingRelActive && pendingRelSlotNow == 2)
                        val recentlyParkP2 = (nowPost - lastLocalParkP2Ms) < 25_000L
                        val hasPendingS2 = !prefs.getString("pending_park_body_s2", null).isNullOrBlank()
                        val relUidP2 = spotP2?.optString("releasing_user_id", "")?.trim() ?: ""
                        if (!p2Hidden && spotP2 != null && (statusP2 == "OCCUPIED" || statusP2 == "LEAVING_SOON") && !latP2.isNaN() && !lonP2.isNaN() && !recentlyRelP2 && !hasPendingS2) {
                            val ch2 = prevP2 == null || abs(prevP2.first - latP2) > 0.000025 || abs(prevP2.second - lonP2) > 0.000025
                            val p2NowLeaving = (statusP2 == "LEAVING_SOON") && (relUidP2.isEmpty() || relUidP2.equals(userId, ignoreCase = true))
                            if (ch2 || prefs.getBoolean("p2_leaving_soon", false) != p2NowLeaving) {
                                prefs.edit()
                                    .putString("parked_lat_p2", latP2.toString())
                                    .putString("parked_lon_p2", lonP2.toString())
                                    .putString("parked_source_p2", "remote")
                                    .putBoolean("p2_leaving_soon", p2NowLeaving)
                                    .apply()
                                stateChanged = true
                            }
                            if (statusP2 == "LEAVING_SOON" && !p2NowLeaving) {
                                recordRemotePartnerP2Departure(latP2, lonP2, isFreeNow = false, nowMs = nowPost)
                            }
                            val protectLocalP2Confirm = !isOnFixedWifi() && (nowPost - lastLocalConfirmReleaseMs) < 10 * 60_000L
                            if (!p2NowLeaving && isLeavingSoonActive && declaredLeavingSlot == 2 && confirmGraceElapsed && !protectLocalP2Confirm) {
                                setDeclaredLeavingSlotPersisted(0)
                                isLeavingSoonActive = false
                                isBetaAutoLeavingSoon = false
                                declaredLeavingSlot = 0
                                activeTargetVehicleSlot = 1
                                lastSentEtaMinutes = -1
                                stateChanged = true
                            }
                        } else if (!p2LocReqOnly && (p2Hidden || spotP2 == null || statusP2 == "FREE") && !recentlyParkP2 && !hasPendingS2) {
                            if (!p2Hidden && prevP2 != null && (spotP2 == null || statusP2 == "FREE")) {
                                recordRemotePartnerP2Departure(prevP2.first, prevP2.second, isFreeNow = true, nowMs = nowPost)
                            }
                            if (prevP2 != null || prefs.getBoolean("p2_leaving_soon", false)) {
                                prefs.edit()
                                    .remove("parked_lat_p2")
                                    .remove("parked_lon_p2")
                                    .remove("parked_source_p2")
                                    .putBoolean("p2_leaving_soon", false)
                                    .apply()
                                stateChanged = true
                            }
                            if (isLeavingSoonActive && declaredLeavingSlot == 2 && confirmGraceElapsed) {
                                if (spotP2 == null || statusP2 == "FREE") lockDrivenTripSlot(2, markReleased = true)
                                else setLastDrivenVehicleSlot(2)
                                isLeavingSoonActive = false
                                isBetaAutoLeavingSoon = false
                                declaredLeavingSlot = 0
                                activeTargetVehicleSlot = 1
                                lastSentEtaMinutes = -1
                                stateChanged = true
                            }
                        }

                        // Sync P1 (incluso spostamento cross-famiglia da P2 e reset scadenza LEAVING_SOON -> OCCUPIED)
                        val src = prefs.getString("parked_source", "") ?: ""
                        val prev = getParkedLatLonForSlot(1)
                        val localEpochP1 = prefs.getLong("parked_local_epoch_ms", 0L)
                        val hasPendingS1 = !prefs.getString("pending_park_body_s1", null).isNullOrBlank()
                        val recentlyReleased = ((nowPost - lastLocalReleaseMs) < 45_000L) || (pendingRelActive && pendingRelSlotNow == 1)
                        val recentlyParkedP1 = (nowPost - lastLocalParkP1Ms) < 20_000L
                        val busyInCar = (userActivityState == STATE_IN_CAR) || parkingCaptureGpsActive || activeCaptureChannel.isNotEmpty()
                        val remoteIsNewer = remoteUpdatedMsP1 > 0L && (localEpochP1 == 0L || remoteUpdatedMsP1 > (localEpochP1 + 5_000L))
                        val simProtected = (src == "sim") && !remoteIsNewer && (nowPost - lastLocalParkP1Ms) < 15 * 60_000L
                        val syncUserLvl = prefs.getInt("user_level", 3).coerceIn(1, 3)
                        val allowRemoteOverwrite = syncUserLvl != 1 && !recentlyReleased && !recentlyParkedP1 && !busyInCar && !hasPendingS1 && !simProtected &&
                            ((prev == null) || (src == "remote") || remoteIsNewer || isAutoShareEnabled())

                        val relUidP1 = spot?.optString("releasing_user_id", "")?.trim() ?: ""
                        val p1LeavingByMe = (status == "LEAVING_SOON") && (relUidP1.isEmpty() || relUidP1.equals(userId, ignoreCase = true))
                        if (spot != null && (status == "OCCUPIED" || status == "LEAVING_SOON") && !lat.isNaN() && !lon.isNaN()) {
                            if (p1LeavingByMe && !recentlyReleased && getParkedLatLonForSlot(1) != null && !isLeavingSoonActive) {
                                isLeavingSoonActive = true
                                declaredLeavingSlot = 1
                                activeTargetVehicleSlot = 1
                                promptShownForCurrentSession = true
                                homeExitPromptShownForSession = true
                                stateChanged = true
                            } else if (status == "OCCUPIED" && isLeavingSoonActive && declaredLeavingSlot != 2 && confirmGraceElapsed && !(!isOnFixedWifi() && !isScheduledLeavingSoon && (nowPost - lastLocalConfirmReleaseMs) < 10 * 60_000L)) {
                                setDeclaredLeavingSlotPersisted(0)
                                isLeavingSoonActive = false
                                isBetaAutoLeavingSoon = false
                                isScheduledLeavingSoon = false
                                clearScheduledStageOneState()
                                declaredLeavingSlot = 0
                                activeTargetVehicleSlot = 1
                                lastSentEtaMinutes = -1
                                prefs.edit()
                                    .putBoolean("prompt_release", false)
                                    .remove(ScheduledReleaseEngine.ACTIVE_REL_ID_KEY)
                                    .remove(ScheduledReleaseEngine.ACTIVE_RULE_TYPE_KEY)
                                    .remove(ScheduledReleaseEngine.ACTIVE_OCC_KEY)
                                    .apply()
                                armedForDeparturePrompt = true
                                clearDenyReleaseMute()
                                scheduleGracePeriodRearm(initiallyInsideGeofence = true)
                                stateChanged = true
                            }

                            if (allowRemoteOverwrite) {
                                val ch = prev == null || abs(prev.first - lat) > 0.000025 || abs(prev.second - lon) > 0.000025
                                if (ch) {
                                    val edP1 = prefs.edit()
                                        .putString("parked_lat", lat.toString())
                                        .putString("parked_lon", lon.toString())
                                        .putString("parked_source", "remote")
                                        .putBoolean("prompt_release", false)
                                    if (remoteUpdatedMsP1 > 0L) edP1.putLong("parked_local_epoch_ms", remoteUpdatedMsP1)
                                    edP1.apply()
                                    passedThroughStall = false
                                    if (p1LeavingByMe) {
                                        isLeavingSoonActive = true
                                        declaredLeavingSlot = 1
                                        activeTargetVehicleSlot = 1
                                        promptShownForCurrentSession = true
                                        homeExitPromptShownForSession = true
                                        armedForDeparturePrompt = false
                                    } else if (declaredLeavingSlot != 2) {
                                        isLeavingSoonActive = false
                                        armedForDeparturePrompt = true
                                        resetHomeExitSessionFlags()
                                        clearDenyReleaseMute()
                                        scheduleGracePeriodRearm(initiallyInsideGeofence = true)
                                    }
                                    syncNativeGeofenceWithActiveParking()
                                    if (isOnFixedWifi()) evaluateConnectedWifiState()
                                    updateGeofenceApproachMonitor(triggerImmediateCheck = true)
                                    stateChanged = true
                                }
                            }
                        } else if ((spot == null || status == "FREE") && prev != null && !recentlyReleased && !recentlyParkedP1 && !busyInCar && !hasPendingS1 && !simProtected &&
                            (src == "remote" || isAutoShareEnabled())) {
                            if ((isLeavingSoonActive && declaredLeavingSlot == 1) || getPersistedDeclaredLeavingSlot() == 1) {
                                lockDrivenTripSlot(1, markReleased = true)
                            }
                            resetSessionFlagsAndClearParking(slotToClear = 1, fromRemoteSync = true)
                            if (!hasActiveParking()) { lastDistanceFromCarMeters = null; stopGeofenceApproachMonitor() }
                            syncNativeGeofenceWithActiveParking()
                            stateChanged = true
                        }
                        syncNativeGeofenceWithActiveParking()
                        if (stateChanged) {
                            persistAndBroadcastState(forceNotification = false)
                        }
                    }
                } else if (conn.responseCode == 410) {
                    handler.post { handleRemoteAccountDeleted410() }
                }
                conn.disconnect()
            } catch (_: Exception) {}
        }.start()
    }

    private fun syncNativeGeofenceWithActiveParking() {
        val leavingLocked = isLeavingSoonActive && (declaredLeavingSlot == 1 || declaredLeavingSlot == 2)
        val c1 = if (leavingLocked && declaredLeavingSlot == 2) null else getParkedLatLonForSlot(1)
        val rawC2 = if (!prefs.getBoolean("p2_hidden_by_privacy", false) || (leavingLocked && declaredLeavingSlot == 2)) {
            getParkedLatLonForSlot(2)
        } else null
        val c2 = when {
            leavingLocked && declaredLeavingSlot == 1 -> null
            rawC2 != null && c1 != null && distanceMetersBetween(c1.first, c1.second, rawC2.first, rawC2.second) <= 15f -> null
            else -> rawC2
        }
        if (c1 == null && c2 == null) {
            promptShownForCurrentSession = false
            lastGeofenceCoords = null
            lastGeofenceCoordsP2 = null
            lastGeofenceRadiusMeters = -1f
            try { geofencingClient.removeGeofences(listOf(GEOFENCE_REQ_ID, GEOFENCE_REQ_ID_P2)) } catch (_: Exception) {}
            return
        }
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) return
        val r = getGeofenceRadiusMeters()
        if (lastGeofenceCoords == c1 && lastGeofenceCoordsP2 == c2 && lastGeofenceRadiusMeters == r) return
        try { geofencingClient.removeGeofences(listOf(GEOFENCE_REQ_ID, GEOFENCE_REQ_ID_P2)) } catch (_: Exception) {}
        val reqBuilder = GeofencingRequest.Builder()
            .setInitialTrigger(GeofencingRequest.INITIAL_TRIGGER_ENTER or GeofencingRequest.INITIAL_TRIGGER_DWELL)
        if (c1 != null) {
            reqBuilder.addGeofence(
                Geofence.Builder().setRequestId(GEOFENCE_REQ_ID).setCircularRegion(c1.first, c1.second, r)
                    .setExpirationDuration(Geofence.NEVER_EXPIRE).setNotificationResponsiveness(1_000).setLoiteringDelay(3_000)
                    .setTransitionTypes(Geofence.GEOFENCE_TRANSITION_ENTER or Geofence.GEOFENCE_TRANSITION_DWELL or Geofence.GEOFENCE_TRANSITION_EXIT).build()
            )
        }
        if (c2 != null) {
            reqBuilder.addGeofence(
                Geofence.Builder().setRequestId(GEOFENCE_REQ_ID_P2).setCircularRegion(c2.first, c2.second, r)
                    .setExpirationDuration(Geofence.NEVER_EXPIRE).setNotificationResponsiveness(1_000).setLoiteringDelay(3_000)
                    .setTransitionTypes(Geofence.GEOFENCE_TRANSITION_ENTER or Geofence.GEOFENCE_TRANSITION_DWELL or Geofence.GEOFENCE_TRANSITION_EXIT).build()
            )
        }
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE else PendingIntent.FLAG_UPDATE_CURRENT
        val pi = PendingIntent.getBroadcast(this, 7701, Intent(this, GeofenceBroadcastReceiver::class.java), flags)
        try {
            geofencingClient.addGeofences(reqBuilder.build(), pi)
                .addOnSuccessListener {
                    lastGeofenceCoords = c1
                    lastGeofenceCoordsP2 = c2
                    lastGeofenceRadiusMeters = r
                }
                .addOnFailureListener {
                    lastGeofenceCoords = null
                    lastGeofenceCoordsP2 = null
                    lastGeofenceRadiusMeters = -1f
                }
        } catch (_: Exception) {
            lastGeofenceCoords = null
            lastGeofenceCoordsP2 = null
        }
    }

    private fun resolveActiveUserId(): String {
        val direct = prefs.getString("user_id", null)?.trim()
        if (!direct.isNullOrEmpty()) return direct
        return try {
            val fsp = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val flutterUid = fsp.getString("flutter.user_id", null)?.trim()
            if (!flutterUid.isNullOrEmpty()) {
                prefs.edit().putString("user_id", flutterUid).apply()
                return flutterUid
            }
            val hasLegacyData =
                !prefs.getString("home_wifi_ssid", null).isNullOrBlank() ||
                !prefs.getString("work_wifi_ssid", null).isNullOrBlank() ||
                !prefs.getString("car_bt_mac", null).isNullOrBlank() ||
                !prefs.getString("parked_lat", null).isNullOrBlank() ||
                !fsp.getString("flutter.car_plate", null).isNullOrBlank() ||
                !fsp.getString("flutter.user_email", null).isNullOrBlank()
            val resolved = if (hasLegacyData) {
                "USER-" + "001"
            } else {
                val alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
                val rnd = java.security.SecureRandom()
                val p1 = (1..4).map { alphabet[rnd.nextInt(alphabet.length)] }.joinToString("")
                val p2 = (1..4).map { alphabet[rnd.nextInt(alphabet.length)] }.joinToString("")
                "PN-$p1-$p2"
            }
            prefs.edit().putString("user_id", resolved).apply()
            fsp.edit().putString("flutter.user_id", resolved).apply()
            resolved
        } catch (_: Exception) {
            ""
        }
    }

    private fun computeEtaMinutes(distMeters: Float?): Int {
        val d = distMeters ?: 0f
        return (if (d <= 3f) 0 else kotlin.math.ceil((d / 75.0)).toInt()) + 1
    }

    private fun syncBetaTesterProfileFromServer(force: Boolean = false) {
        try {
            val now = System.currentTimeMillis()
            if (!force && (now - lastBetaProfileSyncMs) < 30_000L) return
            val uid = resolveActiveUserId()
            if (uid.isBlank()) return
            lastBetaProfileSyncMs = now
            val url = URL("https://parknow-api.onrender.com/api/user/profile?userId=$uid")
            val conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 6000
                readTimeout = 6000
            }
            if (conn.responseCode in 200..299) {
                val txt = conn.inputStream.bufferedReader().use { it.readText() }
                val json = JSONObject(txt)
                val edProf = prefs.edit()
                var profChanged = false
                if (json.has("is_beta_tester")) {
                    edProf.putBoolean("is_beta_tester", json.optBoolean("is_beta_tester", false))
                    profChanged = true
                }
                if (json.has("user_level")) {
                    val rLvl = json.optInt("user_level", 3).coerceIn(1, 3)
                    edProf.putInt("user_level", rLvl)
                    edProf.putBoolean("auto_share_enabled", rLvl == 3)
                    profChanged = true
                }
                if (profChanged) edProf.apply()
            }
            conn.disconnect()
        } catch (_: Exception) {}
    }

    private fun cancelServerRelease(triggerSource: String = "BETA_AUTO_REVOKE", vehicleSlotOverride: Int? = null) {
        val uid = resolveActiveUserId()
        if (uid.isBlank()) return
        val effSlot = (vehicleSlotOverride ?: getEffectiveActiveSlot()).coerceIn(1, 2)
        val body = JSONObject().apply {
            put("userId", uid)
            put("vehicleSlot", effSlot)
            put("triggerSource", triggerSource)
        }.toString()
        Thread {
            var cWl: android.os.PowerManager.WakeLock? = null
            try {
                val pm = getSystemService(Context.POWER_SERVICE) as? android.os.PowerManager
                cWl = pm?.newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "parknow:cancel_release_wl")?.apply {
                    setReferenceCounted(false)
                    acquire(30_000L)
                }
            } catch (_: Exception) {}
            try {
            val delays = longArrayOf(0L, 2_500L)
            for (d in delays) {
                if (d > 0L) try { Thread.sleep(d) } catch (_: Exception) {}
                var ok = false
                try {
                    val conn = (URL("https://parknow-api.onrender.com/api/parking/cancel-release").openConnection() as HttpURLConnection).apply {
                        requestMethod = "POST"
                        connectTimeout = 8000
                        readTimeout = 8000
                        setRequestProperty("Content-Type", "application/json")
                        doOutput = true
                    }
                    conn.outputStream.use { it.write(body.toByteArray()) }
                    val code = conn.responseCode
                    conn.disconnect()
                    if (code in 200..299 || code == 404) ok = true
                } catch (_: Exception) {}
                if (ok) break
            }
                    } finally {
                try { if (cWl != null && cWl.isHeld) cWl.release() } catch (_: Exception) {}
            }
        }.start()
    }

    private fun updateServerLeavingEta(minutes: Int) {
        val uid = resolveActiveUserId()
        if (uid.isBlank()) return
        Thread {
            try {
                val url = URL("https://parknow-api.onrender.com/api/parking/leaving")
                val conn = url.openConnection() as HttpURLConnection
                conn.requestMethod = "POST"
                conn.connectTimeout = 8000
                conn.readTimeout = 8000
                conn.setRequestProperty("Content-Type", "application/json")
                conn.doOutput = true
                val body = JSONObject().apply {
                    put("userId", uid)
                    put("vehicleSlot", getEffectiveActiveSlot())
                    put("availableInMinutes", minutes)
                }.toString()
                conn.outputStream.use { it.write(body.toByteArray()) }
                conn.responseCode
                conn.disconnect()
            } catch (_: Exception) {}
        }.start()
    }

    private fun triggerServerRelease(
        minutes: Int,
        triggerSource: String? = null,
        ruleId: String? = null,
        ruleType: String? = null,
        occurrenceKey: String? = null,
        vehicleSlotOverride: Int? = null,
        declaredSlotOverride: Int? = null,
        wrongCarTaken: Boolean = false
    ) {
        val uid = resolveActiveUserId()
        if (uid.isBlank()) return
        val effSlot = (vehicleSlotOverride ?: getEffectiveActiveSlot()).coerceIn(1, 2)
        val endpoint = if (minutes <= 0) {
            "https://parknow-api.onrender.com/api/parking/release"
        } else {
            "https://parknow-api.onrender.com/api/parking/confirm-release"
        }
        val body = if (minutes <= 0) {
            val fallbackHit = if (!wrongCarTaken && prefs.getString(ScheduledReleaseEngine.ACTIVE_REL_ID_KEY, null).isNullOrBlank()) {
                ScheduledReleaseEngine.tryConsumeEligibleOccurrence(this, prefs)
            } else null
            val actId = if (!wrongCarTaken) (prefs.getString(ScheduledReleaseEngine.ACTIVE_REL_ID_KEY, null) ?: fallbackHit?.ruleId) else null
            val actType = if (!wrongCarTaken) (prefs.getString(ScheduledReleaseEngine.ACTIVE_RULE_TYPE_KEY, null) ?: fallbackHit?.ruleType) else null
            val actOcc = if (!wrongCarTaken) (prefs.getString(ScheduledReleaseEngine.ACTIVE_OCC_KEY, null) ?: fallbackHit?.occurrenceKey) else null
            if (!actId.isNullOrBlank()) {
                isScheduledLeavingSoon = false
                prefs.edit().remove(ScheduledReleaseEngine.ACTIVE_REL_ID_KEY).remove(ScheduledReleaseEngine.ACTIVE_RULE_TYPE_KEY).remove(ScheduledReleaseEngine.ACTIVE_OCC_KEY).apply()
            }
            JSONObject().apply {
                put("userId", uid)
                put("vehicleSlot", effSlot)
                if (wrongCarTaken) {
                    put("wrongCarTaken", true)
                    if (declaredSlotOverride != null) put("declaredVehicleSlot", declaredSlotOverride)
                    put("triggerSource", triggerSource ?: "WRONG_CAR_DEPARTURE")
                } else if (!actId.isNullOrBlank()) {
                    put("triggerSource", "SCHEDULED_RELEASE_COMPLETE")
                    if (!actType.isNullOrBlank()) put("ruleType", actType)
                    if (!actOcc.isNullOrBlank()) put("occurrenceKey", actOcc)
                } else {
                    put("triggerSource", triggerSource ?: "NATIVE_AUTO_DEPARTURE")
                }
            }.toString()
        } else {
            JSONObject().apply {
                put("userId", uid)
                put("vehicleSlot", effSlot)
                put("availableInMinutes", minutes)
                if (!triggerSource.isNullOrBlank()) put("triggerSource", triggerSource)
                if (!ruleId.isNullOrBlank()) put("ruleId", ruleId)
                if (!ruleType.isNullOrBlank()) put("ruleType", ruleType)
                if (!occurrenceKey.isNullOrBlank()) {
                    put("occurrenceKey", occurrenceKey)
                    put("idempotencyKey", "${uid}_$occurrenceKey")
                }
            }.toString()
        }
        val isFinalRelease = (minutes <= 0)
        if (isFinalRelease) {
            prefs.edit()
                .putString("pending_server_release_body", body)
                .putInt("pending_server_release_slot", effSlot)
                .putLong("pending_server_release_ts", System.currentTimeMillis())
                .apply()
        }
        executeServerReleaseRequest(endpoint, body, isFinalRelease)
    }

    private fun clearPendingServerReleaseQueue() {
        prefs.edit()
            .remove("pending_server_release_body")
            .remove("pending_server_release_slot")
            .remove("pending_server_release_ts")
            .apply()
    }

    private fun flushPendingServerReleaseIfAny() {
        if (releaseFlushInFlight) return
        val pendingBody = prefs.getString("pending_server_release_body", null) ?: return
        val pendingSlot = prefs.getInt("pending_server_release_slot", 1).coerceIn(1, 2)
        if (getParkedLatLonForSlot(pendingSlot) != null) {
            clearPendingServerReleaseQueue()
            return
        }
        val ts = prefs.getLong("pending_server_release_ts", 0L)
        val ageMs = System.currentTimeMillis() - ts
        if (ts <= 0L || ageMs > 15 * 60_000L) {
            clearPendingServerReleaseQueue()
            return
        }
        executeServerReleaseRequest("https://parknow-api.onrender.com/api/parking/release", pendingBody, isFinalRelease = true)
    }

    private fun executeServerReleaseRequest(endpoint: String, body: String, isFinalRelease: Boolean) {
        val reqSlotTrace = try { JSONObject(body).optInt("vehicleSlot", 1) } catch (_: Exception) { 1 }.coerceIn(1, 2)
        logDeviceTrace("DEV_RELEASE_HTTP", if (isFinalRelease) "START_FINAL" else "START_CONFIRM", mapOf("slot" to reqSlotTrace, "isFinal" to isFinalRelease))
        Thread {
            if (isFinalRelease) releaseFlushInFlight = true
            var wl: android.os.PowerManager.WakeLock? = null
            try {
                if (isFinalRelease) {
                    val pm = getSystemService(Context.POWER_SERVICE) as? android.os.PowerManager
                    wl = pm?.newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "parknow:server_release_wl")?.apply {
                        setReferenceCounted(false)
                        acquire(75_000L)
                    }
                }
            } catch (_: Exception) {}
            try {
                val delays = if (isFinalRelease) {
                    longArrayOf(0L, 2_500L, 5_000L, 8_000L, 12_000L, 18_000L, 25_000L)
                } else {
                    longArrayOf(0L, 2_500L, 4_500L)
                }
                var delivered = false
                var aborted = false
                var attemptIdx = 0
                for (d in delays) {
                    attemptIdx++
                    if (d > 0L) {
                        try { Thread.sleep(d) } catch (_: Exception) {}
                        val relSlotCheck = try { JSONObject(body).optInt("vehicleSlot", 1) } catch (_: Exception) { 1 }.coerceIn(1, 2)
                        if (isFinalRelease && getParkedLatLonForSlot(relSlotCheck) != null) {
                            aborted = true
                            logDeviceTrace("DEV_RELEASE_HTTP", "RETRY_ABORTED_SLOT_PARKED", mapOf("slot" to relSlotCheck, "attempt" to attemptIdx), flushNow = true)
                            clearPendingServerReleaseQueue()
                            break
                        }
                    }
                    var ok = false
                    var lastHttpCode = -1
                    var lastErr: String? = null
                    try {
                        val conn = (URL(endpoint).openConnection() as HttpURLConnection).apply {
                            requestMethod = "POST"
                            connectTimeout = 9000
                            readTimeout = 9000
                            setRequestProperty("Content-Type", "application/json")
                            doOutput = true
                        }
                        conn.outputStream.use { it.write(body.toByteArray()) }
                        val code = conn.responseCode
                        lastHttpCode = code
                        conn.disconnect()
                        if (code in 200..299 || code == 404) ok = true
                    } catch (e: Exception) {
                        lastErr = e.javaClass.simpleName
                    }
                    if (ok) {
                        delivered = true
                        if (isFinalRelease) {
                            clearPendingServerReleaseQueue()
                        }
                        logDeviceTrace("DEV_RELEASE_HTTP", "HTTP_OK", mapOf("slot" to reqSlotTrace, "isFinal" to isFinalRelease, "code" to lastHttpCode, "attempt" to attemptIdx), flushNow = true)
                        break
                    } else if (attemptIdx == 1 || attemptIdx == delays.size) {
                        logDeviceTrace("DEV_RELEASE_HTTP", "HTTP_RETRY_ERR", mapOf("slot" to reqSlotTrace, "isFinal" to isFinalRelease, "code" to lastHttpCode, "err" to lastErr, "attempt" to attemptIdx))
                    }
                }
                if (!delivered && !aborted) {
                    logDeviceTrace("DEV_RELEASE_HTTP", "ALL_RETRIES_FAILED", mapOf("slot" to reqSlotTrace, "isFinal" to isFinalRelease, "attempts" to attemptIdx), flushNow = true)
                }
            } finally {
                if (isFinalRelease) releaseFlushInFlight = false
                try {
                    if (wl != null && wl.isHeld) wl.release()
                } catch (_: Exception) {}
            }
        }.start()
    }

    private fun showDepartureCountdownNotification(remainingSec: Int, isInitial: Boolean) {
        if (isAppInForeground) {
            try {
                (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(IN_CAR_PROMPT_NOTIF_ID)
            } catch (_: Exception) {}
            return
        }
        try {
            val fsIntent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra("from_departure_fullscreen", true)
            }
            val fullScreenPi = PendingIntent.getActivity(
                this,
                45,
                fsIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val denyPi = PendingIntent.getBroadcast(
                this,
                46,
                Intent(ACTION_DENY_IN_CAR).setPackage(packageName),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val depTitle = getNotifText("departure_countdown", "title", "Il sistema ha rilevato la ripartenza").replace("{sec}", remainingSec.toString())
            val depBody = getNotifText("departure_countdown", "body", "Conferma automatica tra {sec}s • Premi NEGA se non sei in auto.").replace("{sec}", remainingSec.toString())
            val builder = NotificationCompat.Builder(this, CHANNEL_DEPARTURE_FS)
                .setSmallIcon(android.R.drawable.ic_dialog_alert)
                .setContentTitle(depTitle)
                .setContentText(depBody)
                .setStyle(NotificationCompat.BigTextStyle().bigText(depBody))
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setCategory(NotificationCompat.CATEGORY_ALARM)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
                .setOngoing(true)
                .setAutoCancel(false)
                .setOnlyAlertOnce(!isInitial)
                .setSilent(true)
                .setContentIntent(fullScreenPi)
                .setFullScreenIntent(fullScreenPi, true)
            if (getUserLevel() == 2) {
                val yesPi = PendingIntent.getBroadcast(
                    this,
                    47,
                    Intent(ACTION_CONFIRM_IN_CAR).setPackage(packageName),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                builder.addAction(0, "SÌ, CONDIVIDI", yesPi)
                    .addAction(0, "APRI", fullScreenPi)
            } else {
                builder.addAction(0, "NEGA", denyPi)
                    .addAction(0, "APRI", fullScreenPi)
            }

            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .notify(IN_CAR_PROMPT_NOTIF_ID, builder.build())
        } catch (_: Exception) {}
    }

    private fun registerReceivers() {
        val internalFilter = IntentFilter().apply {
            addAction(ACTION_CONFIRM_RELEASE)
            addAction(ACTION_CONFIRM_RELEASE_P2)
            addAction(ACTION_DENY_RELEASE)
            addAction(ACTION_CONFIRM_IN_CAR)
            addAction(ACTION_DENY_IN_CAR)
            addAction(ACTION_DETACH_COTRAVEL)
            addAction(ACTION_GEOFENCE_TRANSITION)
            addAction(ACTION_DISMISS_RELEASE_NOTIF)
            addAction(ACTION_SAVE_WIFI_HOME)
            addAction(ACTION_SAVE_WIFI_WORK)
            addAction(ACTION_IGNORE_WIFI)
            addAction(ACTION_SAVE_BT_P1)
            addAction(ACTION_SAVE_BT_P2)
            addAction(ACTION_IGNORE_BT)
            addAction(ACTION_SOS_ETA_5)
            addAction(ACTION_SOS_ETA_15)
            addAction(ACTION_SOS_DECLINE)
        }
        ContextCompat.registerReceiver(this, internalReceiver, internalFilter, ContextCompat.RECEIVER_EXPORTED)

        val sysFilter = IntentFilter().apply {
            addAction(BluetoothDevice.ACTION_ACL_CONNECTED)
            addAction(BluetoothDevice.ACTION_ACL_DISCONNECTED)
            addAction(BluetoothHeadset.ACTION_CONNECTION_STATE_CHANGED)
            addAction(BluetoothA2dp.ACTION_CONNECTION_STATE_CHANGED)
            addAction(BluetoothDevice.ACTION_BOND_STATE_CHANGED)
            addAction(WifiManager.WIFI_STATE_CHANGED_ACTION)
            addAction(Intent.ACTION_POWER_CONNECTED)
            addAction(Intent.ACTION_POWER_DISCONNECTED)
            addAction(Intent.ACTION_BATTERY_CHANGED)
        }
        ContextCompat.registerReceiver(this, systemReceiver, sysFilter, ContextCompat.RECEIVER_EXPORTED)
    }

    private fun createNotificationChannels() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                val depSound = android.net.Uri.parse("android.resource://$packageName/raw/parknow_urgent_ping")
                val depAttr = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                val depCh = NotificationChannel(
                    CHANNEL_DEPARTURE_FS,
                    "Avviso Ripartenza In Auto",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Notifica a schermo intero per rilevamento ripartenza in auto"
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                    enableVibration(true)
                    vibrationPattern = longArrayOf(0L, 450L, 130L, 450L, 130L, 450L, 150L, 750L)
                    setSound(depSound, depAttr)
                }
                val depNm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                try { depNm.deleteNotificationChannel("parknow_departure_fullscreen_v1") } catch (_: Exception) {}
                try { depNm.deleteNotificationChannel("parknow_departure_fullscreen_v2") } catch (_: Exception) {}
                try { depNm.deleteNotificationChannel("parknow_departure_fullscreen_v3") } catch (_: Exception) {}
                depNm.createNotificationChannel(depCh)
            } catch (_: Exception) {}
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val fgChannel = NotificationChannel(CHANNEL_FG, "Monitoraggio Stato Utente", NotificationManager.IMPORTANCE_LOW)
            nm.createNotificationChannel(fgChannel)
            val silentChannel = NotificationChannel(CHANNEL_SILENT, "Conferme Silenziose Parcheggio", NotificationManager.IMPORTANCE_LOW).apply {
                setSound(null, null)
                enableVibration(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            nm.createNotificationChannel(silentChannel)

            try { nm.deleteNotificationChannel("parknow_urgent_alarm_v4") } catch (_: Exception) {}
            try { nm.deleteNotificationChannel("parknow_urgent_alarm_v4") } catch (_: Exception) {}
            try { nm.deleteNotificationChannel("parknow_urgent_alarm_v5") } catch (_: Exception) {}
            val alarmUri = android.net.Uri.parse("android.resource://$packageName/raw/parknow_urgent_ping")
            val audioAttrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ALARM)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            val alertChannel = NotificationChannel(CHANNEL_ALERT, "Avvisi Urgenti Rilascio Parcheggio", NotificationManager.IMPORTANCE_HIGH).apply {
                enableVibration(true)
                vibrationPattern = longArrayOf(0L, 450L, 130L, 450L, 130L, 450L, 150L, 750L)
                setSound(alarmUri, audioAttrs)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            nm.createNotificationChannel(alertChannel)
        }
    }

    private fun startForegroundCompat() {
        val openPi = PendingIntent.getActivity(this, 10, Intent(this, MainActivity::class.java), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val notif = NotificationCompat.Builder(this, CHANNEL_FG)
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setContentTitle("Stato utente: ${userStateItalianLabel()}")
            .setContentText("GPS in risparmio")
            .setOngoing(true)
            .setContentIntent(openPi)
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try { startForeground(FG_NOTIF_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION) } catch (_: Throwable) { try { startForeground(FG_NOTIF_ID, notif) } catch (_: Throwable) {} }
        } else {
            startForeground(FG_NOTIF_ID, notif)
        }
    }

    private fun wakeUpScreenAndSoundAlarm() {
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
            @Suppress("DEPRECATION")
            val wl = pm.newWakeLock(android.os.PowerManager.FULL_WAKE_LOCK or android.os.PowerManager.ACQUIRE_CAUSES_WAKEUP or android.os.PowerManager.ON_AFTER_RELEASE, "parkadvisor:UrgentWakeLock")
            wl.acquire(15_000L)
        } catch (_: Exception) {}
        startUrgentAlertSound(totalDurationMs = 8_000L, isDepartureCountdown = false)
    }

    private fun stopAlarmRingtone() {
        urgentDelayedStartRunnable?.let { handler.removeCallbacks(it) }
        urgentDelayedStartRunnable = null
        ringtoneStopRunnable?.let { handler.removeCallbacks(it) }
        ringtoneStopRunnable = null
        cancelStrongVibration()
        try { activeRingtone?.stop(); activeRingtone = null } catch (_: Exception) {}
        try {
            val mp = urgentAlertMediaPlayer
            urgentAlertMediaPlayer = null
            if (mp != null) {
                try { if (mp.isPlaying) mp.stop() } catch (_: Exception) {}
                try { mp.reset() } catch (_: Exception) {}
                try { mp.release() } catch (_: Exception) {}
            }
        } catch (_: Exception) {}
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val req = urgentAlertFocusReq
                urgentAlertFocusReq = null
                if (req != null) {
                    (getSystemService(Context.AUDIO_SERVICE) as? android.media.AudioManager)?.abandonAudioFocusRequest(req)
                }
            }
        } catch (_: Exception) {}
    }

    private fun shouldRunCoTravelChecks(): Boolean = hasSecondaryCarConfigured() || prefs.getBoolean("co_travel_has_shared_partners", false)
    private fun bestAvailableCoTravelLocation(): Location? { val p = lastPassiveCarLocation; val k = lastKnownUserLocation; return if (p != null && k != null) (if (p.time >= k.time) p else k) else (p ?: k) }
    private fun hashWifiSsid(ssid: String?): String? { val c = ssid?.replace("\"", "")?.trim()?.takeIf { it.isNotEmpty() } ?: return null; return try { java.security.MessageDigest.getInstance("SHA-256").digest(c.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }.take(24) } catch (_: Exception) { null } }
    private fun coTravelPostJsonSync(path: String, body: JSONObject, timeoutMs: Int = 1500): JSONObject? = try {
        val conn = (URL("https://parknow-api.onrender.com$path").openConnection() as HttpURLConnection).apply { requestMethod = "POST"; connectTimeout = timeoutMs; readTimeout = timeoutMs; doOutput = true; setRequestProperty("Content-Type", "application/json") }
        conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
        val txt = if (conn.responseCode in 200..299) conn.inputStream.bufferedReader().readText() else ""; conn.disconnect(); if (txt.isNotBlank()) JSONObject(txt) else null
    } catch (_: Exception) { null }
    private fun refreshCoTravelStatusAsync() {
        val uid = resolveActiveUserId(); if (uid.isBlank()) return
        Thread { try {
            val conn = (URL("https://parknow-api.onrender.com/api/cotravel/status?userId=$uid").openConnection() as HttpURLConnection).apply { requestMethod = "GET"; connectTimeout = 2500; readTimeout = 2500 }
            val txt = if (conn.responseCode in 200..299) conn.inputStream.bufferedReader().readText() else ""; conn.disconnect()
            if (txt.isNotBlank()) {
                val obj = JSONObject(txt); prefs.edit().putBoolean("co_travel_has_shared_partners", obj.optBoolean("hasSharedPartners", false)).apply()
                val role = obj.optString("role", "NONE"); val st = obj.optString("coState", "NONE")
                if (role == "DORMANT" && (st == "CO_MOVING" || st == "CO_PARKED_TOGETHER")) handler.post { if (userActivityState != STATE_CO_MOVING && !isOnFixedWifi()) enterCoMovingState(obj.optString("leaderName", "Utente"), obj.optString("leaderUserId", ""), obj.optLong("leaderInCarAtMs", 0L)) }
                else if (role != "DORMANT") handler.post { if (userActivityState == STATE_CO_MOVING) detachCoTravel("SERVER_SESSION_ENDED", resumeStandard = true, notifyServer = false) }
            }
        } catch (_: Exception) {} }.start()
    }
    private fun sendCoTravelPingAsync(event: String, loc: Location?) {
        val uid = resolveActiveUserId(); if (uid.isBlank()) return
        val body = JSONObject().apply { put("userId", uid); put("event", event); put("activityState", userActivityState); put("onFixedWifi", isOnFixedWifi()); put("speedKmh", currentSpeedKmh.toDouble()); hashWifiSsid(currentConnectedWifiSsid)?.let { put("wifiSsidHash", it) }; if (loc != null) { put("lat", loc.latitude); put("lon", loc.longitude); put("accuracyM", loc.accuracy.toDouble()) } }
        Thread { val res = coTravelPostJsonSync("/api/cotravel/ping", body, 2200) ?: return@Thread; if (res.has("hasSharedPartners")) prefs.edit().putBoolean("co_travel_has_shared_partners", res.optBoolean("hasSharedPartners", false)).apply(); if (res.optBoolean("coMoving", false)) handler.post { if (userActivityState != STATE_CO_MOVING && !isOnFixedWifi()) enterCoMovingState(res.optString("leaderName", "Utente"), res.optString("leaderUserId", ""), res.optLong("leaderInCarAtMs", 0L)) } }.start()
    }
    private fun runCoTravelPrecheckAsync(promptType: String, onResult: (Boolean, String, String, Long) -> Unit) {
        val uid = resolveActiveUserId(); if (uid.isBlank()) { onResult(false, "", "", 0L); return }
        val loc = bestAvailableCoTravelLocation()
        val body = JSONObject().apply { put("userId", uid); put("promptType", promptType); put("activityState", userActivityState); put("onFixedWifi", isOnFixedWifi()); put("speedKmh", currentSpeedKmh.toDouble()); hashWifiSsid(currentConnectedWifiSsid)?.let { put("wifiSsidHash", it) }; if (loc != null) { put("lat", loc.latitude); put("lon", loc.longitude); put("accuracyM", loc.accuracy.toDouble()) } }
        Thread { val res = coTravelPostJsonSync("/api/cotravel/precheck", body, 1500); handler.post { onResult(res?.optBoolean("suppressNotification", false) == true, res?.optString("leaderName", "Utente") ?: "Utente", res?.optString("leaderUserId", "") ?: "", res?.optLong("leaderInCarAtMs", 0L) ?: 0L) } }.start()
    }
    private fun enterCoMovingState(leaderName: String, leaderUid: String, leaderInCarAtMs: Long) {
        coTravelLeaderName = leaderName.trim().ifEmpty { "Utente" }; coTravelLeaderUserId = leaderUid.trim().ifEmpty { null }
        coTravelAttachedAtMs = System.currentTimeMillis(); coTravelStepsSinceCheck = 0
        prefs.edit().putString("co_travel_leader_name", coTravelLeaderName).putString("co_travel_leader_user_id", coTravelLeaderUserId ?: "").putBoolean("prompt_release", false).apply()
        stopDepartureCountdown(clearNotif = true); cancelPromptNotification(); cancelReleasePromptNotification(); cancelPendingUnknownWifiPrompt(dismissNotification = true); clearCabinBoardingWindow()
        stopNoStepGpsWindow(); stopMovingVerifyGps(); stopGeofenceApproachMonitor(); stopPassiveInCarLocation(); stopParkingCaptureSession(); stopCoTravelLeaderHeartbeat(); cancelCoTravelWifiDetach()
        isWalking = false; recentWindowSteps = 0; boutStepsSinceStationary = 0; resetAnchoredStepsCounter()
        transitionUserState(STATE_CO_MOVING); updateDynamicAccelerometerRegistration(shouldListen = true)
        scheduleCoTravelPlus45SpotCheck(leaderInCarAtMs); startCoTravelDormantPoll()
        if (isCarBtConnected && !btDeniedUntilDisconnect) scheduleCoTravelBtVerifyCheck()
        persistAndBroadcastState(forceNotification = true)
    }
    private fun startCoTravelDormantPoll() { stopCoTravelDormantPoll(); coTravelDormantPollRunnable = object : Runnable { override fun run() { if (userActivityState != STATE_CO_MOVING) return; refreshCoTravelStatusAsync(); handler.postDelayed(this, 30_000L) } }; handler.postDelayed(coTravelDormantPollRunnable!!, 30_000L) }
    private fun stopCoTravelDormantPoll() { coTravelDormantPollRunnable?.let { handler.removeCallbacks(it) }; coTravelDormantPollRunnable = null }
    private fun scheduleCoTravelBtVerifyCheck() { if (coTravelBtVerifyRunnable != null) return; coTravelBtVerifyRunnable = Runnable { coTravelBtVerifyRunnable = null; if (userActivityState == STATE_CO_MOVING && isCarBtConnected && !btDeniedUntilDisconnect) startCoTravelSpotCheckGps("BT_SEPARATION_CHECK") }; handler.postDelayed(coTravelBtVerifyRunnable!!, 25_000L) }
    private fun scheduleCoTravelPlus45SpotCheck(leaderInCarAtMs: Long) { coTravelPlus45Runnable?.let { handler.removeCallbacks(it) }; val el = if (leaderInCarAtMs > 0L) (System.currentTimeMillis() - leaderInCarAtMs).coerceAtLeast(0L) else 0L; coTravelPlus45Runnable = Runnable { coTravelPlus45Runnable = null; if (userActivityState == STATE_CO_MOVING) startCoTravelSpotCheckGps("PLUS_45S") }; handler.postDelayed(coTravelPlus45Runnable!!, (45_000L - el).coerceIn(10_000L, 45_000L)) }
    private fun startCoTravelSpotCheckGps(reason: String) {
        if (coTravelSpotCheckActive || userActivityState != STATE_CO_MOVING) return
        if (!hasLocationPermissionForParking()) { submitCoTravelSpotCheckAsync(reason, bestAvailableCoTravelLocation(), currentSpeedKmh); return }
        coTravelSpotCheckActive = true; coTravelSpotCheckReason = reason
        try { fusedLocationClient.requestLocationUpdates(LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 1_000L).setMinUpdateIntervalMillis(500L).build(), coTravelSpotCheckLocationCallback, Looper.getMainLooper()) } catch (_: Exception) { coTravelSpotCheckActive = false; return }
        coTravelSpotCheckTimeoutRunnable?.let { handler.removeCallbacks(it) }; coTravelSpotCheckTimeoutRunnable = Runnable { val r = coTravelSpotCheckReason; stopCoTravelSpotCheckGps(); submitCoTravelSpotCheckAsync(r, bestAvailableCoTravelLocation(), currentSpeedKmh) }; handler.postDelayed(coTravelSpotCheckTimeoutRunnable!!, 10_000L)
    }
    private fun stopCoTravelSpotCheckGps() { coTravelSpotCheckTimeoutRunnable?.let { handler.removeCallbacks(it) }; coTravelSpotCheckTimeoutRunnable = null; if (!coTravelSpotCheckActive) return; coTravelSpotCheckActive = false; try { fusedLocationClient.removeLocationUpdates(coTravelSpotCheckLocationCallback) } catch (_: Exception) {} }
    private fun submitCoTravelSpotCheckAsync(reason: String, loc: Location?, speedKmh: Float) {
        val uid = resolveActiveUserId(); if (uid.isBlank()) return
        val body = JSONObject().apply { put("userId", uid); put("reason", reason); put("speedKmh", speedKmh.toDouble()); put("activityState", userActivityState); if (loc != null) { put("lat", loc.latitude); put("lon", loc.longitude); put("accuracyM", loc.accuracy.toDouble()) } }
        Thread { val res = coTravelPostJsonSync("/api/cotravel/spot-check", body, 2500) ?: return@Thread; if (res.optBoolean("shouldDetach", false)) { val dr = res.optString("detachReason", "DISTANCE_EXCEEDED"); val hasBt = isCarBtConnected && !btDeniedUntilDisconnect; val goCar = hasBt || ((reason == "PLUS_45S" || reason == "BT_SEPARATION_CHECK") && speedKmh >= 10.0f); handler.post { if (userActivityState == STATE_CO_MOVING) { detachCoTravel(dr, resumeStandard = !goCar, notifyServer = false); if (goCar) enterInCarWithDepartureCountdown(if (hasBt) "bt" else "gps", bypassCoTravelPrecheck = true) } } } }.start()
    }
    private fun scheduleCoTravelWifiDetach(targetState: String) { if (coTravelWifiDetachRunnable != null) return; coTravelWifiDetachRunnable = Runnable { coTravelWifiDetachRunnable = null; val ssid = if (isWifiTransportConnected()) detectActiveWifiSsid() else null; if (userActivityState == STATE_CO_MOVING && (isHomeWifi(ssid) || isWorkWifi(ssid))) detachCoTravel("FIXED_WIFI_20S", resumeStandard = false, targetFixedState = if (isHomeWifi(ssid)) STATE_AT_HOME else STATE_AT_WORK) else activeWifiIsFixed = false }; handler.postDelayed(coTravelWifiDetachRunnable!!, 20_000L) }
    private fun cancelCoTravelWifiDetach() { coTravelWifiDetachRunnable?.let { handler.removeCallbacks(it) }; coTravelWifiDetachRunnable = null }
    private fun startCoTravelLeaderHeartbeat() { stopCoTravelLeaderHeartbeat(); coTravelLeaderHeartbeatRunnable = object : Runnable { override fun run() { if (userActivityState != STATE_IN_CAR) return; if (shouldRunCoTravelChecks()) sendCoTravelPingAsync("HEARTBEAT", bestAvailableCoTravelLocation()); handler.postDelayed(this, 25_000L) } }; handler.postDelayed(coTravelLeaderHeartbeatRunnable!!, 25_000L) }
    private fun stopCoTravelLeaderHeartbeat() { coTravelLeaderHeartbeatRunnable?.let { handler.removeCallbacks(it) }; coTravelLeaderHeartbeatRunnable = null }
    private fun cleanupCoTravelTimersAndGps() { cancelCoTravelWifiDetach(); coTravelPlus45Runnable?.let { handler.removeCallbacks(it) }; coTravelPlus45Runnable = null; coTravelBtVerifyRunnable?.let { handler.removeCallbacks(it) }; coTravelBtVerifyRunnable = null; stopCoTravelDormantPoll(); stopCoTravelLeaderHeartbeat(); stopCoTravelSpotCheckGps() }
    private fun detachCoTravel(reason: String, resumeStandard: Boolean, targetFixedState: String? = null, notifyServer: Boolean = true) {
        cleanupCoTravelTimersAndGps(); coTravelLeaderName = null; coTravelLeaderUserId = null; coTravelAttachedAtMs = 0L; coTravelStepsSinceCheck = 0
        prefs.edit().remove("co_travel_leader_name").remove("co_travel_leader_user_id").apply()
        val uid = resolveActiveUserId(); if (notifyServer && uid.isNotBlank()) Thread { coTravelPostJsonSync("/api/cotravel/detach", JSONObject().apply { put("userId", uid); put("reason", reason) }, 2000) }.start()
        stopParkingCaptureSession(); recentWindowSteps = 0; boutStepsSinceStationary = 0; isWalking = false; resetAnchoredStepsCounter(); resetGnssMotionBuffer(requireWarmup = true); scheduleGracePeriodRearm(initiallyInsideGeofence = true); syncNativeGeofenceWithActiveParking()
        if (targetFixedState != null) { transitionUserState(targetFixedState); evaluateConnectedWifiState() } else { transitionUserState(STATE_STILL); if (resumeStandard && !isOnFixedWifi()) evaluateNoFixedWifiAlgorithm() }
        persistAndBroadcastState(forceNotification = true)
    }
    private fun showReleasePromptNotification(isHomeExit: Boolean = false, bypassCoTravelPrecheck: Boolean = false) {
        if (prefs.getInt("user_level", 3).coerceIn(1, 3) < 3) return
        if (isDenyReleaseMuteActive() || isReleasePromptDeniedForSession()) return
        if (!isHomeExit && isPreReleaseGeofenceBlocked()) return
        if (userActivityState == STATE_CO_MOVING || userActivityState == STATE_IN_CAR || (isCarBtConnected && !btDeniedUntilDisconnect) || (isDeviceCharging && !chargingIgnoredUntilUnplug)) return
        if (!bypassCoTravelPrecheck && shouldRunCoTravelChecks()) { runCoTravelPrecheckAsync(if (isHomeExit) "HOME_EXIT_PROMPT" else "GEOFENCE_PROMPT") { suppress, leaderName, leaderUid, leaderInCarAtMs -> if (suppress) enterCoMovingState(leaderName, leaderUid, leaderInCarAtMs) else showReleasePromptNotification(isHomeExit, bypassCoTravelPrecheck = true) }; return }
        val retryInfo = if (!isHomeExit) registerGeofencePromptDisplayedAndScheduleRetry() else Pair(0, 0)
        prefs.edit().putBoolean("prompt_release", true).apply(); cancelPromptNotification(); persistAndBroadcastState(forceNotification = true)
        logDeviceTrace(
            "DEV_PROMPT_SHOWN",
            if (isHomeExit) "HOME_EXIT_WIFI_STEPS" else "GEOFENCE_APPROACH",
            mapOf(
                "geofenceAttempt" to retryInfo.first,
                "nextRetryMin" to retryInfo.second,
                "state" to userActivityState,
                "anchored" to (anchoredStationaryState ?: "NONE"),
                "wifiConnected" to isWifiTransportConnected(),
                "fixedWifi" to isOnFixedWifi(),
                "ssid" to currentConnectedWifiSsid,
                "slot" to getEffectiveActiveSlot(),
                "hasP2" to (getParkedLatLonForSlot(2) != null && !prefs.getBoolean("p2_hidden_by_privacy", false)),
                "distM" to (lastDistanceFromCarMeters?.toInt() ?: -1),
                "accM" to (lastKnownUserLocation?.accuracy?.toInt() ?: -1),
                "gpsMode" to approachMonitorMode
            ),
            flushNow = true
        )
        val openPi = PendingIntent.getActivity(this, 20, Intent(this, MainActivity::class.java), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

        val confirmPi = PendingIntent.getBroadcast(
            this, 21,
            Intent(ACTION_CONFIRM_RELEASE).setPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val denyPi = PendingIntent.getBroadcast(
            this, 22,
            Intent(ACTION_DENY_RELEASE).setPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val dismissPi = PendingIntent.getBroadcast(
            this, 23,
            Intent(ACTION_DISMISS_RELEASE_NOTIF).setPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val confirmP2Pi = PendingIntent.getBroadcast(
            this, 24,
            Intent(ACTION_CONFIRM_RELEASE_P2).setPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val p1Eligible = isSlotEligibleInMacroGeofence(1, isHomeExit)
        val p2Eligible = isSlotEligibleInMacroGeofence(2, isHomeExit)
        val bothCarsEligible = p1Eligible && p2Eligible
        val nearP2Geofence = !isHomeExit && activeTargetVehicleSlot == 2 && getParkedLatLonForSlot(2) != null && !prefs.getBoolean("p2_hidden_by_privacy", false)
        val onlyP2Target = !bothCarsEligible && (p2Eligible || (!p1Eligible && nearP2Geofence) || (getParkedLatLonForSlot(1) == null && getParkedLatLonForSlot(2) != null))
        android.util.Log.d("FixedWifiMonitor", "slotEligibility p1=$p1Eligible p2=$p2Eligible both=$bothCarsEligible homeExit=$isHomeExit bt=$isCarBtConnected/$connectedCarBtSlot active=$activeTargetVehicleSlot")
        val p1Label = (prefs.getString("car_p1_label", "Auto P1") ?: "Auto P1").ifBlank { "Auto P1" }
        val p2Label = (prefs.getString("car_p2_label", "Auto P2") ?: "Auto P2").ifBlank { "Auto P2" }

        val nKey = if (isHomeExit) "home_exit_release" else "geofence_release"
        val defTitle = if (isHomeExit) "Stai andando a prendere l'auto?" else "Stai lasciando il parcheggio?"
        val defBody = if (isHomeExit) {
            "Hai appena lasciato casa o lavoro. Conferma se stai per liberare il tuo parcheggio."
        } else {
            "Ti stai avvicinando alla tua auto. Conferma per segnalare lo stallo in rilascio."
        }
        val baseTitle = getNotifText(nKey, "title", defTitle)
        val baseBody = getNotifText(nKey, "body", defBody)
        val title = when {
            bothCarsEligible && nearP2Geofence -> "$baseTitle (vicino a P2: $p2Label)"
            bothCarsEligible -> "$baseTitle (P1 o P2)"
            onlyP2Target -> "$baseTitle (P2: $p2Label)"
            else -> baseTitle
        }
        val body = when {
            bothCarsEligible && nearP2Geofence -> "Sei vicino a $p2Label (P2), con $p1Label (P1) attiva in zona. Scegli 'Libera P2' o 'Libera P1'."
            bothCarsEligible -> "$baseBody Auto in zona: P1 ($p1Label) e P2 ($p2Label). Scegli 'Libera P1' o 'Libera P2'."
            onlyP2Target -> "$baseBody Auto rilevata in zona: $p2Label (P2)."
            else -> baseBody
        }

        val builder = NotificationCompat.Builder(this, CHANNEL_ALERT)
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setVibrate(longArrayOf(0, 700, 250, 700, 250, 900))
            .setAutoCancel(true)
            .setFullScreenIntent(openPi, true)
            .setContentIntent(openPi)
            .setDeleteIntent(dismissPi)

        if (bothCarsEligible) {
            if (nearP2Geofence) {
                builder
                    .addAction(android.R.drawable.ic_menu_directions, "Libera P2", confirmP2Pi)
                    .addAction(android.R.drawable.ic_menu_send, "Libera P1", confirmPi)
                    .addAction(android.R.drawable.ic_menu_close_clear_cancel, "No", denyPi)
            } else {
                builder
                    .addAction(android.R.drawable.ic_menu_send, "Libera P1", confirmPi)
                    .addAction(android.R.drawable.ic_menu_directions, "Libera P2", confirmP2Pi)
                    .addAction(android.R.drawable.ic_menu_close_clear_cancel, "No", denyPi)
            }
        } else if (onlyP2Target) {
            activeTargetVehicleSlot = 2
            builder
                .addAction(android.R.drawable.ic_menu_directions, "Libera P2", confirmP2Pi)
                .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Rifiuta / Non parto", denyPi)
        } else {
            builder
                .addAction(android.R.drawable.ic_menu_send, "Conferma Rilascio", confirmPi)
                .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Rifiuta / Non parto", denyPi)
        }
        val notif = builder.build()

        wakeUpScreenAndSoundAlarm()
        (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(PROMPT_NOTIF_ID, notif)
    }

    private fun showBetaAutoLeavingNotification(etaMin: Int) {
        val openPi = PendingIntent.getActivity(this, 20, Intent(this, MainActivity::class.java), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val cancelPi = PendingIntent.getBroadcast(
            this, 22,
            Intent(ACTION_DENY_RELEASE).setPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val title = "Pre-rilascio automatico attivo"
        val body = "Avvicinamento confermato (ETA ~$etaMin min). Tocca Annulla se non stai partendo."
        val notif = NotificationCompat.Builder(this, CHANNEL_FG)
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setSilent(true)
            .setAutoCancel(true)
            .setContentIntent(openPi)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Annulla", cancelPi)
            .build()
        (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(PROMPT_NOTIF_ID, notif)
    }

    private fun cancelReleasePromptNotification() {
        cancelPromptNotification()
    }

    private fun cancelPromptNotification() {
        stopAlarmRingtone()
        (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(PROMPT_NOTIF_ID)
    }

    private fun showDepartureReleasedNotification() {
        val openPi = PendingIntent.getActivity(this, 25, Intent(this, MainActivity::class.java), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val title = getNotifText("departure_released", "title", "Parcheggio liberato")
        val body = getNotifText("departure_released", "body", "Segnaposto P attivato sulla mappa: stallo segnalato come libero.")
        val notif = NotificationCompat.Builder(this, CHANNEL_SILENT)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setSilent(true)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setContentIntent(openPi)
            .build()
        (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(RELEASED_NOTIF_ID, notif)
    }
}
