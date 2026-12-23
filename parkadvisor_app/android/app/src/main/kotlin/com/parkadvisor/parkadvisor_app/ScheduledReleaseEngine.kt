package com.parkadvisor.parkadvisor_app

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

object ScheduledReleaseEngine {
    const val STORE_KEY = "parknow_sched_store_v1"
    const val CFG_KEY = "parknow_sched_admin_cfg_v1"
    const val ACTIVE_REL_ID_KEY = "sched_active_release_id"
    const val ACTIVE_RULE_TYPE_KEY = "sched_active_rule_type"
    const val ACTIVE_OCC_KEY = "sched_active_occ_key"
    const val CHANNEL_SCHED = "parknow_sched_pre_v3"
    const val NOTIF_ID_SCHED_PRE = 4409

    const val ACTION_ALARM = "com.parkadvisor.ACTION_SCHED_ALARM"
    const val ACTION_CONFIRM = "com.parkadvisor.ACTION_SCHED_CONFIRM"
    const val ACTION_POSTPONE = "com.parkadvisor.ACTION_SCHED_POSTPONE"
    const val ACTION_CANCEL = "com.parkadvisor.ACTION_SCHED_CANCEL"

    data class ConsumedHit(
        val occurrenceKey: String,
        val ruleId: String,
        val ruleType: String,
        val effectiveEndEpochMs: Long,
        val isConfirmed: Boolean = true
    )

    private val FIXED_HOLIDAYS = setOf(
        "01-01", "01-06", "04-25", "05-01", "06-02",
        "08-15", "10-04", "11-01", "12-08", "12-25", "12-26"
    )

    fun loadCfg(prefs: SharedPreferences): JSONObject {
        val raw = prefs.getString(CFG_KEY, null)
        return try { if (!raw.isNullOrBlank()) JSONObject(raw) else JSONObject() } catch (_: Exception) { JSONObject() }
    }

    fun getFinRilascioMin(prefs: SharedPreferences): Int =
        prefs.getInt("fin_rilascio_min", loadCfg(prefs).optInt("fin_rilascio_min", 30)).coerceIn(5, 180)

    fun getMacroRadiusM(prefs: SharedPreferences): Float =
        prefs.getInt("r_geofence_rilascioprogrammato_m", loadCfg(prefs).optInt("r_geofence_rilascioprogrammato_m", 1000)).coerceIn(200, 3000).toFloat()

    fun getPreNotifyMin(prefs: SharedPreferences): Int =
        prefs.getInt("sched_pre_notify_min", loadCfg(prefs).optInt("sched_pre_notify_min", 15)).coerceIn(5, 60)

    fun getPostponeStepMin(prefs: SharedPreferences): Int =
        prefs.getInt("sched_postpone_step_min", loadCfg(prefs).optInt("sched_postpone_step_min", 15)).coerceIn(5, 60)

    fun getMaxEtaCancelMin(prefs: SharedPreferences): Int =
        prefs.getInt("sched_max_eta_cancel_min", loadCfg(prefs).optInt("sched_max_eta_cancel_min", 20)).coerceIn(5, 60)

    fun getTimeoutMode(prefs: SharedPreferences): String {
        val m = loadCfg(prefs).optString("sched_pre_notify_timeout_mode", "EXIT_ONLY_FALLBACK").trim().uppercase()
        return if (m == "PROCEED_WINDOW" || m == "SKIP_TODAY") m else "EXIT_ONLY_FALLBACK"
    }

    private fun easterMonthDay(year: Int): Pair<Int, Int> {
        val a = year % 19; val b = year / 100; val c = year % 100
        val d = b / 4; val e = b % 4; val f = (b + 8) / 25
        val g = (b - f + 1) / 3; val h = (19 * a + b - d - g + 15) % 30
        val i = c / 4; val k = c % 4; val l = (32 + 2 * e + 2 * i - h - k) % 7
        val m = (a + 11 * h + 22 * l) / 451
        return Pair((h + l - 7 * m + 114) / 31, ((h + l - 7 * m + 114) % 31) + 1)
    }

    private fun isNationalHoliday(cal: Calendar): Boolean {
        val y = cal.get(Calendar.YEAR)
        val mo = cal.get(Calendar.MONTH) + 1
        val d = cal.get(Calendar.DAY_OF_MONTH)
        val mmDd = "%02d-%02d".format(mo, d)
        if (FIXED_HOLIDAYS.contains(mmDd)) return true
        val (em, ed) = easterMonthDay(y)
        if (mo == em && d == ed) return true
        val eCal = Calendar.getInstance().apply { set(y, em - 1, ed, 12, 0, 0); add(Calendar.DAY_OF_MONTH, 1) }
        return mo == (eCal.get(Calendar.MONTH) + 1) && d == eCal.get(Calendar.DAY_OF_MONTH)
    }

    private fun todayIso(cal: Calendar): String =
        "%04d-%02d-%02d".format(cal.get(Calendar.YEAR), cal.get(Calendar.MONTH) + 1, cal.get(Calendar.DAY_OF_MONTH))

    private fun computeStartMs(dateIso: String, hhMm: String): Long {
        val dp = dateIso.split("-"); val tp = hhMm.split(":")
        val c = Calendar.getInstance()
        c.set(
            dp.getOrNull(0)?.toIntOrNull() ?: 2026,
            (dp.getOrNull(1)?.toIntOrNull() ?: 1) - 1,
            dp.getOrNull(2)?.toIntOrNull() ?: 1,
            tp.getOrNull(0)?.toIntOrNull() ?: 8,
            tp.getOrNull(1)?.toIntOrNull() ?: 0,
            0
        )
        c.set(Calendar.MILLISECOND, 0)
        return c.timeInMillis
    }

    private fun fmtHhMm(epochMs: Long): String {
        val c = Calendar.getInstance().apply { timeInMillis = epochMs }
        return "%02d:%02d".format(c.get(Calendar.HOUR_OF_DAY), c.get(Calendar.MINUTE))
    }

    private fun findRuleLabel(root: JSONObject, ruleId: String): String {
        for (arrName in listOf("todayRules", "recurringRules")) {
            val arr = root.optJSONArray(arrName) ?: continue
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                if (obj.optString("id") == ruleId) {
                    val raw = obj.optString("label", "").trim()
                    return if (raw.length <= 18) raw else raw.take(18) + "…"
                }
            }
        }
        return ""
    }

    fun findRuleVehicleSlot(prefs: SharedPreferences, ruleId: String): Int {
        val raw = prefs.getString(STORE_KEY, null) ?: return 1
        val root = try { JSONObject(raw) } catch (_: Exception) { return 1 }
        for (arrName in listOf("todayRules", "recurringRules")) {
            val arr = root.optJSONArray(arrName) ?: continue
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                if (obj.optString("id") == ruleId) {
                    return if (obj.optInt("vehicleSlot", 1) == 2) 2 else 1
                }
            }
        }
        return 1
    }

    @Synchronized
    fun reconcileAndSchedule(ctx: Context, prefs: SharedPreferences = FixedWifiMonitorService.getPrefs(ctx)) {
        val raw = prefs.getString(STORE_KEY, null)
        if (raw.isNullOrBlank()) return
        val root: JSONObject = try { JSONObject(raw) } catch (_: Exception) { return }
        val nowCal = Calendar.getInstance()
        val nowMs = nowCal.timeInMillis
        val iso = todayIso(nowCal)
        val dow = nowCal.get(Calendar.DAY_OF_WEEK)
        val isoDow = if (dow == Calendar.SUNDAY) 7 else dow - 1
        val isHolOrSun = isNationalHoliday(nowCal) || isoDow == 7
        val finMin = getFinRilascioMin(prefs)
        val preMin = getPreNotifyMin(prefs)
        val keepMs = 60 * 60_000L

        val activeSpecsToday = mutableMapOf<String, String>()
        val tArrScan = root.optJSONArray("todayRules") ?: JSONArray()
        for (i in 0 until tArrScan.length()) {
            val r = tArrScan.optJSONObject(i) ?: continue
            if (r.optString("validForDate") == iso && r.optBoolean("enabled", false)) {
                activeSpecsToday["${iso}_${r.optString("id")}"] = r.optString("startTime", "08:00")
            }
        }
        val rArrScan = root.optJSONArray("recurringRules") ?: JSONArray()
        for (i in 0 until rArrScan.length()) {
            val r = rArrScan.optJSONObject(i) ?: continue
            if (!r.optBoolean("enabled", false)) continue
            val days = r.optJSONArray("daysOfWeek") ?: JSONArray()
            var dMatch = false
            for (j in 0 until days.length()) if (days.optInt(j) == isoDow) dMatch = true
            val pol = r.optString("dayTypePolicy", "SELECTED_DAYS_ALL")
            val pOk = when (pol) {
                "WORKDAYS_NON_HOLIDAY" -> !isHolOrSun
                "HOLIDAYS_ONLY" -> isHolOrSun
                else -> true
            }
            if (dMatch && pOk) activeSpecsToday["${iso}_${r.optString("id")}"] = r.optString("startTime", "08:00")
        }

        val occMap = linkedMapOf<String, JSONObject>()
        val oldOccs = root.optJSONArray("dailyOccurrences") ?: JSONArray()
        for (i in 0 until oldOccs.length()) {
            val o = oldOccs.optJSONObject(i) ?: continue
            val k = o.optString("occurrenceKey")
            if (k.isEmpty()) continue
            val oDate = o.optString("occurrenceDate")
            val oState = o.optString("state", "PENDING")
            if (oDate == iso) {
                val curStart = activeSpecsToday[k]
                val isTodayTerminal = o.optString("ruleType") == "TODAY" &&
                    (oState == "CONSUMED" || oState == "EXPIRED" || oState == "EXPIRED_NO_DEPARTURE" || oState == "SKIPPED_TODAY")
                if (curStart == null && oState != "CONSUMED" && !isTodayTerminal) {
                    if (oState == "PRE_NOTIFIED") cancelPreNotification(ctx)
                    continue
                }
                if (curStart != null && curStart != o.optString("baseStartTime") && (oState != "CONSUMED" || computeStartMs(iso, curStart) > nowMs)) {
                    if (oState == "PRE_NOTIFIED") cancelPreNotification(ctx)
                    continue
                }
                occMap[k] = o
            } else if ((nowMs - o.optLong("effectiveEndEpochMs", 0L)) <= keepMs) {
                occMap[k] = o
            }
        }

        val tArr = root.optJSONArray("todayRules") ?: JSONArray()
        for (i in 0 until tArr.length()) {
            val r = tArr.optJSONObject(i) ?: continue
            if (r.optString("validForDate") != iso || !r.optBoolean("enabled", false)) continue
            val id = r.optString("id"); val k = "${iso}_$id"
            if (!occMap.containsKey(k)) {
                val stMs = computeStartMs(iso, r.optString("startTime", "08:00"))
                val fast = (stMs - nowMs) <= 2 * 60_000L
                occMap[k] = JSONObject().apply {
                    put("occurrenceKey", k); put("ruleId", id); put("ruleType", "TODAY")
                    put("occurrenceDate", iso); put("baseStartTime", r.optString("startTime", "08:00"))
                    put("effectiveStartEpochMs", stMs); put("effectiveEndEpochMs", stMs + finMin * 60_000L)
                    put("lockedDurationMin", finMin); put("postponeCount", 0)
                    put("state", if (fast) "CONFIRMED" else "PENDING")
                    if (fast) put("confirmedAtEpochMs", nowMs)
                }
            }
        }

        val rArr = root.optJSONArray("recurringRules") ?: JSONArray()
        for (i in 0 until rArr.length()) {
            val r = rArr.optJSONObject(i) ?: continue
            if (!r.optBoolean("enabled", false)) continue
            val days = r.optJSONArray("daysOfWeek") ?: JSONArray()
            var dayMatch = false
            for (j in 0 until days.length()) if (days.optInt(j) == isoDow) dayMatch = true
            val pol = r.optString("dayTypePolicy", "SELECTED_DAYS_ALL")
            val polOk = when (pol) {
                "WORKDAYS_NON_HOLIDAY" -> !isHolOrSun
                "HOLIDAYS_ONLY" -> isHolOrSun
                else -> true
            }
            if (!dayMatch || !polOk) continue
            val id = r.optString("id"); val k = "${iso}_$id"
            if (!occMap.containsKey(k)) {
                val stMs = computeStartMs(iso, r.optString("startTime", "08:00"))
                if (stMs + finMin * 60_000L > nowMs) {
                    occMap[k] = JSONObject().apply {
                        put("occurrenceKey", k); put("ruleId", id); put("ruleType", "RECURRING")
                        put("occurrenceDate", iso); put("baseStartTime", r.optString("startTime", "08:00"))
                        put("effectiveStartEpochMs", stMs); put("effectiveEndEpochMs", stMs + finMin * 60_000L)
                        put("lockedDurationMin", finMin); put("postponeCount", 0); put("state", "PENDING")
                    }
                }
            }
        }

        var nextAlarmMs = Long.MAX_VALUE
        val timeoutMode = getTimeoutMode(prefs)
        val outOccs = JSONArray()
        for (o in occMap.values.sortedBy { it.optLong("effectiveStartEpochMs") }) {
            var st = o.optString("state", "PENDING")
            val sMs = o.optLong("effectiveStartEpochMs")
            val eMs = o.optLong("effectiveEndEpochMs")
            val preMs = sMs - preMin * 60_000L
            val effPreMs = if (st == "POSTPONED") kotlin.math.max(preMs, o.optLong("postponedAtEpochMs", 0L) + 3 * 60_000L) else preMs

            if (nowMs >= eMs && st != "CONSUMED" && st != "SKIPPED_TODAY" && st != "EXPIRED" && st != "EXPIRED_NO_DEPARTURE") {
                val wasConf = (st == "CONFIRMED" || st == "WINDOW_ACTIVE" || o.optLong("confirmedAtEpochMs", 0L) > 0L)
                st = if (wasConf) "EXPIRED_NO_DEPARTURE" else "EXPIRED"
                o.put("state", st)
                cancelPreNotification(ctx)
            } else if ((st == "PENDING" || st == "POSTPONED") && effPreMs < sMs && nowMs in effPreMs until sMs) {
                val hasFallbackParking = (prefs.getString("parked_lat", null) != null) ||
                    (prefs.getString("parked_lat_p2", null) != null && !prefs.getBoolean("p2_hidden_by_privacy", false))
                val canNotify = FixedWifiMonitorService.instance?.isEligibleLocationForPreNotify(getMacroRadiusM(prefs))
                    ?: hasFallbackParking
                if (canNotify) {
                    val prevRetries = o.optInt("preNotifRetryCount", 0)
                    st = "PRE_NOTIFIED"
                    o.put("state", st); o.put("lockedDurationMin", finMin)
                    o.put("effectiveEndEpochMs", sMs + finMin * 60_000L)
                    o.remove("preNotifNextRetryMs")
                    o.remove("latePreNotifGraceUntilMs")
                    showPreNotification(ctx, prefs, root, o)
                    if (prevRetries > 0) {
                        FixedWifiMonitorService.instance?.traceScheduledEvent(
                            "DEV_SCHED_PRENOTIF_RECOVERED",
                            "RETRY_IN_PRE_WINDOW",
                            mapOf(
                                "occKey" to o.optString("occurrenceKey"),
                                "retries" to prevRetries,
                                "secToStart" to ((sMs - nowMs) / 1000L)
                            ),
                            flushNow = true
                        )
                    }
                } else {
                    val retries = o.optInt("preNotifRetryCount", 0) + 1
                    val retryIntervalMs = 120_000L
                    val minBeforeStartMs = 30_000L
                    val nextRetryMs = if (sMs - nowMs > minBeforeStartMs) {
                        kotlin.math.min(nowMs + retryIntervalMs, sMs - 15_000L)
                    } else {
                        sMs
                    }
                    o.put("preNotifRetryCount", retries)
                    o.put("preNotifLastRetryAtMs", nowMs)
                    o.put("preNotifNextRetryMs", nextRetryMs)
                    if (retries == 1) {
                        FixedWifiMonitorService.instance?.traceScheduledEvent(
                            "DEV_SCHED_PRENOTIF_RETRY",
                            "INELIGIBLE_AT_PRENOTIF",
                            mapOf(
                                "occKey" to o.optString("occurrenceKey"),
                                "secToStart" to ((sMs - nowMs) / 1000L),
                                "svcAlive" to (FixedWifiMonitorService.instance != null)
                            ),
                            flushNow = true
                        )
                    }
                }
            } else if (nowMs in sMs until eMs && (st == "PENDING" || st == "POSTPONED" || st == "PRE_NOTIFIED")) {
                o.remove("preNotifNextRetryMs")
                val canAttemptLateDozeRecovery = (st == "PENDING" || st == "POSTPONED") &&
                    effPreMs < sMs &&
                    o.optLong("latePreNotifRecoveredAtMs", 0L) <= 0L &&
                    (eMs - nowMs) >= 180_000L
                val hasFallbackParking = (prefs.getString("parked_lat", null) != null) ||
                    (prefs.getString("parked_lat_p2", null) != null && !prefs.getBoolean("p2_hidden_by_privacy", false))
                val canNotifyLate = canAttemptLateDozeRecovery && (
                    FixedWifiMonitorService.instance?.isEligibleLocationForPreNotify(getMacroRadiusM(prefs))
                        ?: hasFallbackParking
                )
                if (canNotifyLate) {
                    val effEndMs = sMs + finMin * 60_000L
                    val graceSpanMs = (preMin * 60_000L).coerceIn(120_000L, 300_000L)
                    val lateGraceUntilMs = kotlin.math.min(effEndMs - 30_000L, nowMs + graceSpanMs)
                        .coerceAtLeast(nowMs + 60_000L)
                        .coerceAtMost(effEndMs)
                    st = "PRE_NOTIFIED"
                    o.put("state", st); o.put("lockedDurationMin", finMin)
                    o.put("effectiveEndEpochMs", effEndMs)
                    o.put("latePreNotifRecoveredAtMs", nowMs)
                    o.put("latePreNotifGraceUntilMs", lateGraceUntilMs)
                    showPreNotification(ctx, prefs, root, o)
                    FixedWifiMonitorService.instance?.traceScheduledEvent(
                        "DEV_SCHED_PRENOTIF_DOZE_RECOVERED",
                        "LATE_WAKE_IN_WINDOW",
                        mapOf(
                            "occKey" to o.optString("occurrenceKey"),
                            "delayPastStartSec" to ((nowMs - sMs) / 1000L),
                            "retriesBefore" to o.optInt("preNotifRetryCount", 0),
                            "graceSec" to ((lateGraceUntilMs - nowMs) / 1000L)
                        ),
                        flushNow = true
                    )
                } else {
                    val lateGraceUntilMs = o.optLong("latePreNotifGraceUntilMs", 0L)
                    if (st != "PRE_NOTIFIED" || nowMs >= lateGraceUntilMs) {
                        o.remove("latePreNotifGraceUntilMs")
                        if (timeoutMode == "SKIP_TODAY") {
                            st = "SKIPPED_TODAY"; o.put("state", st); cancelPreNotification(ctx)
                        } else {
                            st = "WINDOW_UNCONFIRMED"; o.put("state", st)
                        }
                    }
                }
            }

            val curEndMs = o.optLong("effectiveEndEpochMs", eMs)
            if (st == "PENDING" || st == "POSTPONED") {
                if (effPreMs < sMs && effPreMs > nowMs && effPreMs < nextAlarmMs) nextAlarmMs = effPreMs
                if (effPreMs < sMs && nowMs in effPreMs until sMs) {
                    val retryMs = o.optLong("preNotifNextRetryMs", 0L)
                    val candidateRetryMs = if (retryMs > nowMs && retryMs < sMs) retryMs else kotlin.math.min(nowMs + 120_000L, sMs)
                    if (candidateRetryMs > nowMs && candidateRetryMs < nextAlarmMs) nextAlarmMs = candidateRetryMs
                }
                if (sMs > nowMs && sMs < nextAlarmMs) nextAlarmMs = sMs
            } else if (st == "PRE_NOTIFIED" || st == "CONFIRMED" || st == "WINDOW_ACTIVE" || st == "WINDOW_UNCONFIRMED") {
                if (st == "CONFIRMED" && nowMs in sMs until curEndMs) {
                    st = "WINDOW_ACTIVE"; o.put("state", st); cancelPreNotification(ctx)
                } else if (nowMs >= curEndMs) {
                    st = "EXPIRED_NO_DEPARTURE"; o.put("state", st); cancelPreNotification(ctx)
                }
                val lateGraceUntilMs = o.optLong("latePreNotifGraceUntilMs", 0L)
                if (st == "PRE_NOTIFIED" && lateGraceUntilMs > nowMs && lateGraceUntilMs <= curEndMs && lateGraceUntilMs < nextAlarmMs) {
                    nextAlarmMs = lateGraceUntilMs
                }
                if (sMs > nowMs && sMs < nextAlarmMs) nextAlarmMs = sMs
                val endWakeMs = curEndMs + 1_000L
                if (nowMs < curEndMs && endWakeMs < nextAlarmMs) nextAlarmMs = endWakeMs
            }
            outOccs.put(o)
        }

        val activeRelIdNow = prefs.getString(ACTIVE_REL_ID_KEY, null)
        val prunedToday = JSONArray()
        val rawTodayArr = root.optJSONArray("todayRules") ?: JSONArray()
        var todayPrunedChanged = false
        for (ti in 0 until rawTodayArr.length()) {
            val tr = rawTodayArr.optJSONObject(ti) ?: continue
            if (tr.optString("validForDate") != iso) {
                todayPrunedChanged = true
                continue
            }
            val trId = tr.optString("id")
            val trOcc = occMap["${iso}_$trId"]
            if (trOcc != null) {
                val trSt = trOcc.optString("state", "PENDING")
                val trEnd = trOcc.optLong("effectiveEndEpochMs", 0L)
                val isClosedConsumed = (trSt == "CONSUMED") &&
                    (trOcc.optLong("completedAtEpochMs", 0L) > 0L || activeRelIdNow != trId)
                val isDead = (nowMs >= trEnd) ||
                    trSt == "EXPIRED" ||
                    trSt == "EXPIRED_NO_DEPARTURE" ||
                    trSt == "SKIPPED_TODAY" ||
                    isClosedConsumed
                if (isDead) {
                    todayPrunedChanged = true
                    continue
                }
            } else {
                val fallbackEnd = computeStartMs(iso, tr.optString("startTime", "08:00")) + finMin * 60_000L
                if (nowMs >= fallbackEnd) {
                    todayPrunedChanged = true
                    continue
                }
            }
            prunedToday.put(tr)
        }
        root.put("todayRules", prunedToday)
        if (todayPrunedChanged) {
            root.put("updatedAtEpochMs", nowMs)
        }

        // Pianifica risveglio per la mezzanotte successiva se ci sono regole ricorrenti
        if (nextAlarmMs == Long.MAX_VALUE && rArr.length() > 0) {
            val mid = Calendar.getInstance().apply { add(Calendar.DAY_OF_MONTH, 1); set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 5); set(Calendar.SECOND, 0) }
            nextAlarmMs = mid.timeInMillis
        }

        root.put("dailyOccurrences", outOccs)
        root.put("updatedAtEpochMs", nowMs)
        prefs.edit().putString(STORE_KEY, root.toString()).apply()
        scheduleNextAlarm(ctx, nextAlarmMs)
    }

    private fun scheduleNextAlarm(ctx: Context, triggerAtMs: Long) {
        val am = ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val pi = PendingIntent.getBroadcast(
            ctx, 4410,
            Intent(ctx, ScheduledReleaseReceiver::class.java).setAction(ACTION_ALARM),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        FixedWifiMonitorService.instance?.scheduleServiceWakeTick(triggerAtMs)
        if (triggerAtMs == Long.MAX_VALUE) { am.cancel(pi); return }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !am.canScheduleExactAlarms()) {
                am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMs, pi)
            } else {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMs, pi)
            }
        } catch (_: SecurityException) {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMs, pi)
        }
    }

    private var schedPreMediaPlayer: android.media.MediaPlayer? = null
    private var schedPreFocusReq: android.media.AudioFocusRequest? = null
    private val schedAudioHandler = android.os.Handler(android.os.Looper.getMainLooper())
    private var schedDelayedToneRunnable: Runnable? = null
    private var schedStopToneRunnable: Runnable? = null

    private fun buildBestAlertAudioAttributes(ctx: Context): android.media.AudioAttributes {
        val am = ctx.getSystemService(Context.AUDIO_SERVICE) as? android.media.AudioManager
        val alarmVol = try { am?.getStreamVolume(android.media.AudioManager.STREAM_ALARM) ?: 1 } catch (_: Exception) { 1 }
        val notifVol = try { am?.getStreamVolume(android.media.AudioManager.STREAM_NOTIFICATION) ?: 0 } catch (_: Exception) { 0 }
        val usage = if (alarmVol > 0 || notifVol <= 0) {
            android.media.AudioAttributes.USAGE_ALARM
        } else {
            android.media.AudioAttributes.USAGE_NOTIFICATION
        }
        return android.media.AudioAttributes.Builder()
            .setUsage(usage)
            .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
    }

    private fun playScheduledPreAlertSound(ctx: Context) {
        stopScheduledPreAlertSound(ctx)
        val appCtx = ctx.applicationContext
        val startDelayMs = if (FixedWifiMonitorService.isAppInForeground) 0L else 1_850L
        val playRun = Runnable {
            try {
                val attrs = buildBestAlertAudioAttributes(appCtx)
                val am = appCtx.getSystemService(Context.AUDIO_SERVICE) as? android.media.AudioManager
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && am != null) {
                    val req = android.media.AudioFocusRequest.Builder(android.media.AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                        .setAudioAttributes(attrs)
                        .build()
                    am.requestAudioFocus(req)
                    schedPreFocusReq = req
                }
                val afd = appCtx.resources.openRawResourceFd(R.raw.parknow_sched_chime) ?: return@Runnable
                val mp = android.media.MediaPlayer()
                mp.setAudioAttributes(attrs)
                mp.setDataSource(afd.fileDescriptor, afd.startOffset, afd.length)
                afd.close()
                mp.isLooping = FixedWifiMonitorService.isAppInForeground
                mp.prepare()
                mp.start()
                schedPreMediaPlayer = mp
                val stopRun = Runnable { stopScheduledPreAlertSound(appCtx) }
                schedStopToneRunnable = stopRun
                schedAudioHandler.postDelayed(stopRun, if (FixedWifiMonitorService.isAppInForeground) 3_550L else 1_900L)
            } catch (_: Exception) {}
        }
        schedDelayedToneRunnable = playRun
        if (startDelayMs <= 0L) {
            schedAudioHandler.post(playRun)
        } else {
            schedAudioHandler.postDelayed(playRun, startDelayMs)
        }
    }

    private fun stopScheduledPreAlertSound(ctx: Context) {
        schedDelayedToneRunnable?.let { schedAudioHandler.removeCallbacks(it) }
        schedDelayedToneRunnable = null
        schedStopToneRunnable?.let { schedAudioHandler.removeCallbacks(it) }
        schedStopToneRunnable = null
        try {
            val mp = schedPreMediaPlayer
            schedPreMediaPlayer = null
            if (mp != null) {
                try { if (mp.isPlaying) mp.stop() } catch (_: Exception) {}
                try { mp.reset() } catch (_: Exception) {}
                try { mp.release() } catch (_: Exception) {}
            }
        } catch (_: Exception) {}
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val req = schedPreFocusReq
                schedPreFocusReq = null
                if (req != null) {
                    (ctx.getSystemService(Context.AUDIO_SERVICE) as? android.media.AudioManager)?.abandonAudioFocusRequest(req)
                }
            }
        } catch (_: Exception) {}
    }

    private fun getVibrator(ctx: Context): android.os.Vibrator? {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                (ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? android.os.VibratorManager)?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                ctx.getSystemService(Context.VIBRATOR_SERVICE) as? android.os.Vibrator
            }
        } catch (_: Exception) { null }
    }

    private fun triggerScheduledStrongVibration(ctx: Context) {
        try {
            val vib = getVibrator(ctx) ?: return
            if (!vib.hasVibrator()) return
            val timings = longArrayOf(0L, 380L, 130L, 380L, 130L, 700L)
            val amps = intArrayOf(0, 255, 0, 255, 0, 255)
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
                val aAttrs = android.media.AudioAttributes.Builder()
                    .setUsage(android.media.AudioAttributes.USAGE_ALARM)
                    .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                @Suppress("DEPRECATION")
                vib.vibrate(effect, aAttrs)
            } else {
                @Suppress("DEPRECATION")
                vib.vibrate(timings, -1)
            }
        } catch (_: Exception) {}
    }

    private fun ensureChannel(ctx: Context) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            try { nm.deleteNotificationChannel("parknow_sched_pre_v1") } catch (_: Exception) {}
            try { nm.deleteNotificationChannel("parknow_sched_pre_v2") } catch (_: Exception) {}
            if (nm.getNotificationChannel(CHANNEL_SCHED) == null) {
                val soundUri = android.net.Uri.parse("android.resource://${ctx.packageName}/raw/parknow_sched_chime")
                val attrs = android.media.AudioAttributes.Builder()
                    .setUsage(android.media.AudioAttributes.USAGE_ALARM)
                    .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                val ch = NotificationChannel(CHANNEL_SCHED, "Rilascio Programmato", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Pre-notifiche per rilascio parcheggio programmato (Oggi e Settimanali)"
                    lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
                    enableVibration(true)
                    vibrationPattern = longArrayOf(0L, 380L, 130L, 380L, 130L, 700L)
                    setSound(soundUri, attrs)
                }
                nm.createNotificationChannel(ch)
            }
        }
    }

    private fun showPreNotification(ctx: Context, prefs: SharedPreferences, root: JSONObject, occ: JSONObject) {
        ensureChannel(ctx)
        val cfg = loadCfg(prefs)
        val occKey = occ.optString("occurrenceKey")
        val ruleLbl = findRuleLabel(root, occ.optString("ruleId"))
        val wStart = fmtHhMm(occ.optLong("effectiveStartEpochMs"))
        val wEnd = fmtHhMm(occ.optLong("effectiveEndEpochMs"))
        val pMin = getPostponeStepMin(prefs)

        val title = cfg.optString("sched_pre_notify_title", "Rilascio parcheggio programmato")
            .replace("{rule_label}", ruleLbl).trim().ifEmpty { "Rilascio parcheggio programmato" }
        val body = cfg.optString("sched_pre_notify_body", "Confermi che stai per liberare il parcheggio nella fascia {window_start}–{window_end}?")
            .replace("{window_start}", wStart).replace("{window_end}", wEnd).replace("{rule_label}", ruleLbl)
        val bConfirm = cfg.optString("sched_pre_notify_btn_confirm", "Conferma").take(16).ifEmpty { "Conferma" }
        val bPostRaw = cfg.optString("sched_pre_notify_btn_postpone", "Posticipa +{postpone_min}m").replace("{postpone_min}", pMin.toString())
        val bPost = if (bPostRaw.length <= 16) bPostRaw else "+${pMin}m"
        val bCancel = cfg.optString("sched_pre_notify_btn_cancel", "Annulla").take(16).ifEmpty { "Annulla" }

        fun actionPi(act: String, code: Int) = PendingIntent.getBroadcast(
            ctx, code,
            Intent(ctx, ScheduledReleaseReceiver::class.java).setAction(act).putExtra("occ_key", occKey),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val openPi = PendingIntent.getActivity(ctx, 4414, Intent(ctx, MainActivity::class.java), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

        val notif = NotificationCompat.Builder(ctx, CHANNEL_SCHED)
            .setSmallIcon(android.R.drawable.ic_menu_recent_history)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(false)
            .setContentIntent(openPi)
            .addAction(0, bConfirm, actionPi(ACTION_CONFIRM, 4411))
            .addAction(0, bPost, actionPi(ACTION_POSTPONE, 4412))
            .addAction(0, bCancel, actionPi(ACTION_CANCEL, 4413))
            .build()
        val appCtx = ctx.applicationContext
        (ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(NOTIF_ID_SCHED_PRE, notif)
        schedAudioHandler.postDelayed({ triggerScheduledStrongVibration(appCtx) }, 90L)
        playScheduledPreAlertSound(ctx)
    }

    fun cancelPreNotification(ctx: Context) {
        stopScheduledPreAlertSound(ctx)
        try { getVibrator(ctx)?.cancel() } catch (_: Exception) {}
        try { (ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(NOTIF_ID_SCHED_PRE) } catch (_: Exception) {}
    }

    @Synchronized
    fun getActiveWindowOccurrence(ctx: Context, prefs: SharedPreferences): ConsumedHit? {
        reconcileAndSchedule(ctx, prefs)
        val raw = prefs.getString(STORE_KEY, null) ?: return null
        val root = try { JSONObject(raw) } catch (_: Exception) { return null }
        val arr = root.optJSONArray("dailyOccurrences") ?: return null
        val nowMs = System.currentTimeMillis()
        var mutated = false
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val st = o.optString("state")
            val sMs = o.optLong("effectiveStartEpochMs")
            val eMs = o.optLong("effectiveEndEpochMs")
            val isConfirmedPreWindow = (st == "CONFIRMED" && nowMs < eMs && o.optLong("confirmedAtEpochMs", 0L) > 0L)
            if (((st == "WINDOW_ACTIVE" || st == "CONFIRMED" || st == "WINDOW_UNCONFIRMED") && nowMs in sMs until eMs) || isConfirmedPreWindow) {
                val confirmed = (st == "WINDOW_ACTIVE" || st == "CONFIRMED" || o.optLong("confirmedAtEpochMs", 0L) > 0L)
                if (st == "CONFIRMED" && nowMs in sMs until eMs) {
                    o.put("state", "WINDOW_ACTIVE")
                    mutated = true
                }
                if (mutated) {
                    root.put("updatedAtEpochMs", nowMs)
                    prefs.edit().putString(STORE_KEY, root.toString()).apply()
                }
                return ConsumedHit(
                    occurrenceKey = o.optString("occurrenceKey"),
                    ruleId = o.optString("ruleId"),
                    ruleType = o.optString("ruleType", "RECURRING"),
                    effectiveEndEpochMs = eMs,
                    isConfirmed = confirmed
                )
            }
        }
        return null
    }

    @Synchronized
    fun consumeActiveWindowForManualRelease(ctx: Context, prefs: SharedPreferences) {
        val raw = prefs.getString(STORE_KEY, null) ?: return
        val root = try { JSONObject(raw) } catch (_: Exception) { return }
        val arr = root.optJSONArray("dailyOccurrences") ?: return
        val nowMs = System.currentTimeMillis()
        val iso = todayIso(Calendar.getInstance())
        val preLeadMs = (getPreNotifyMin(prefs) + 2) * 60_000L
        val actOcc = prefs.getString(ACTIVE_OCC_KEY, null)
        val actRelId = prefs.getString(ACTIVE_REL_ID_KEY, null)
        var changed = false
        val closedTodayIds = mutableSetOf<String>()
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val st = o.optString("state")
            val oKey = o.optString("occurrenceKey")
            val rId = o.optString("ruleId")
            val rType = o.optString("ruleType", "RECURRING")
            if (st == "SKIPPED_TODAY" || st == "EXPIRED" || st == "EXPIRED_NO_DEPARTURE") continue
            if (st == "CONSUMED") {
                if (o.optString("occurrenceDate") == iso && o.optLong("completedAtEpochMs", 0L) <= 0L) {
                    o.put("completedAtEpochMs", nowMs)
                    if (rType == "TODAY") closedTodayIds.add(rId)
                    changed = true
                } else if (rType == "TODAY") {
                    closedTodayIds.add(rId)
                }
                continue
            }
            val sMs = o.optLong("effectiveStartEpochMs")
            val eMs = o.optLong("effectiveEndEpochMs")
            val inActiveOrPre = (nowMs in (sMs - preLeadMs)..eMs) ||
                ((st == "WINDOW_ACTIVE" || st == "CONFIRMED" || st == "PRE_NOTIFIED" || st == "NOTIFIED") && nowMs <= eMs && nowMs >= (sMs - 45 * 60_000L)) ||
                (!actOcc.isNullOrBlank() && oKey == actOcc) ||
                (!actRelId.isNullOrBlank() && rId == actRelId)
            if (inActiveOrPre) {
                o.put("state", "CONSUMED")
                o.put("consumedAtEpochMs", nowMs)
                o.put("completedAtEpochMs", nowMs)
                if (rType == "TODAY") closedTodayIds.add(rId)
                changed = true
            }
        }
        if (closedTodayIds.isNotEmpty()) {
            val tArr = root.optJSONArray("todayRules") ?: JSONArray()
            val nextToday = JSONArray()
            for (i in 0 until tArr.length()) {
                val r = tArr.optJSONObject(i) ?: continue
                if (closedTodayIds.contains(r.optString("id"))) {
                    changed = true
                    continue
                }
                nextToday.put(r)
            }
            root.put("todayRules", nextToday)
        }
        if (changed) {
            root.put("updatedAtEpochMs", nowMs)
            prefs.edit()
                .putString(STORE_KEY, root.toString())
                .remove(ACTIVE_REL_ID_KEY)
                .remove(ACTIVE_RULE_TYPE_KEY)
                .remove(ACTIVE_OCC_KEY)
                .apply()
            cancelPreNotification(ctx)
            reconcileAndSchedule(ctx, prefs)
        }
    }

    @Synchronized
    fun cancelActiveWindowForToday(ctx: Context, prefs: SharedPreferences) {
        val raw = prefs.getString(STORE_KEY, null) ?: return
        val root = try { JSONObject(raw) } catch (_: Exception) { return }
        val arr = root.optJSONArray("dailyOccurrences") ?: return
        val nowMs = System.currentTimeMillis()
        val iso = todayIso(Calendar.getInstance())
        val preLeadMs = (getPreNotifyMin(prefs) + 2) * 60_000L
        val actOcc = prefs.getString(ACTIVE_OCC_KEY, null)
        val actRelId = prefs.getString(ACTIVE_REL_ID_KEY, null)
        var changed = false
        val skippedTodayIds = mutableSetOf<String>()
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            if (o.optString("occurrenceDate") != iso) continue
            val st = o.optString("state")
            if (st == "SKIPPED_TODAY" || st == "EXPIRED" || st == "EXPIRED_NO_DEPARTURE") continue
            if (st == "CONSUMED" && o.optLong("completedAtEpochMs", 0L) > 0L) continue
            val oKey = o.optString("occurrenceKey")
            val rId = o.optString("ruleId")
            val rType = o.optString("ruleType", "RECURRING")
            val sMs = o.optLong("effectiveStartEpochMs")
            val eMs = o.optLong("effectiveEndEpochMs")
            val matchesActive = (!actOcc.isNullOrBlank() && oKey == actOcc) ||
                (!actRelId.isNullOrBlank() && rId == actRelId) ||
                (st == "CONSUMED" && o.optLong("completedAtEpochMs", 0L) <= 0L) ||
                (nowMs in (sMs - preLeadMs)..eMs) ||
                ((st == "WINDOW_ACTIVE" || st == "CONFIRMED" || st == "PRE_NOTIFIED" || st == "NOTIFIED") && nowMs <= eMs && nowMs >= (sMs - 45 * 60_000L))
            if (matchesActive) {
                o.put("state", "SKIPPED_TODAY")
                if (rType == "TODAY") skippedTodayIds.add(rId)
                changed = true
            }
        }
        if (skippedTodayIds.isNotEmpty()) {
            val tArr = root.optJSONArray("todayRules") ?: JSONArray()
            val nextToday = JSONArray()
            for (i in 0 until tArr.length()) {
                val r = tArr.optJSONObject(i) ?: continue
                if (skippedTodayIds.contains(r.optString("id"))) {
                    changed = true
                    continue
                }
                nextToday.put(r)
            }
            root.put("todayRules", nextToday)
        }
        if (changed) {
            root.put("updatedAtEpochMs", nowMs)
            prefs.edit()
                .putString(STORE_KEY, root.toString())
                .remove(ACTIVE_REL_ID_KEY)
                .remove(ACTIVE_RULE_TYPE_KEY)
                .remove(ACTIVE_OCC_KEY)
                .apply()
            cancelPreNotification(ctx)
            reconcileAndSchedule(ctx, prefs)
        }
    }

    private fun notifyServiceStateChanged(ctx: Context, prefs: SharedPreferences) {
        val svc = FixedWifiMonitorService.instance
        if (svc != null) {
            svc.onScheduledStateChanged()
        } else if (prefs.contains("parked_lat") && prefs.contains("parked_lon")) {
            try {
                androidx.core.content.ContextCompat.startForegroundService(
                    ctx,
                    Intent(ctx, FixedWifiMonitorService::class.java).apply { action = "com.parkadvisor.ACTION_SCHED_SYNC" }
                )
            } catch (_: Exception) {}
        }
    }

    @Synchronized
    fun handleReceiverIntent(ctx: Context, intent: Intent) {
        val prefs = FixedWifiMonitorService.getPrefs(ctx)
        val act = intent.action ?: return
        if (act == ACTION_ALARM) {
            reconcileAndSchedule(ctx, prefs)
            notifyServiceStateChanged(ctx, prefs)
            return
        }
        val occKey = intent.getStringExtra("occ_key") ?: ""
        val raw = prefs.getString(STORE_KEY, null) ?: return
        val root: JSONObject = try { JSONObject(raw) } catch (_: Exception) { return }
        val arr = root.optJSONArray("dailyOccurrences") ?: return
        val nowMs = System.currentTimeMillis()
        val stepMs = getPostponeStepMin(prefs) * 60_000L

        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            if (o.optString("occurrenceKey") != occKey) continue
            when (act) {
                ACTION_CONFIRM -> {
                    val sMs = o.optLong("effectiveStartEpochMs")
                    val eMs = o.optLong("effectiveEndEpochMs")
                    o.put("state", if (nowMs in sMs..eMs) "WINDOW_ACTIVE" else "CONFIRMED")
                    o.put("confirmedAtEpochMs", nowMs)
                    cancelPreNotification(ctx)
                }
                ACTION_POSTPONE -> {
                    var ns = o.optLong("effectiveStartEpochMs") + stepMs
                    while (ns <= nowMs + 60_000L) ns += stepMs
                    val dur = o.optInt("lockedDurationMin", getFinRilascioMin(prefs))
                    o.put("effectiveStartEpochMs", ns)
                    o.put("effectiveEndEpochMs", ns + dur * 60_000L)
                    o.put("postponeCount", o.optInt("postponeCount", 0) + 1)
                    o.put("postponedAtEpochMs", nowMs)
                    o.put("state", "POSTPONED")
                    cancelPreNotification(ctx)
                }
                ACTION_CANCEL -> {
                    o.put("state", "SKIPPED_TODAY")
                    cancelPreNotification(ctx)
                }
            }
            break
        }
        root.put("updatedAtEpochMs", nowMs)
        prefs.edit().putString(STORE_KEY, root.toString()).apply()
        reconcileAndSchedule(ctx, prefs)
        notifyServiceStateChanged(ctx, prefs)
    }

    private fun isOccurrenceUnlockableAt(o: JSONObject, nowMs: Long, preMin: Int, timeoutMode: String): Boolean {
        val st = o.optString("state")
        if (st == "CONSUMED" || st == "SKIPPED_TODAY" || st == "EXPIRED" || st == "EXPIRED_NO_DEPARTURE") return false
        val sMs = o.optLong("effectiveStartEpochMs")
        val eMs = o.optLong("effectiveEndEpochMs")
        if (nowMs >= eMs) return false
        if (st == "WINDOW_ACTIVE" || st == "CONFIRMED") return true
        if (nowMs < sMs) return false
        if (timeoutMode == "SKIP_TODAY") return false
        return true
    }

    @Synchronized
    fun hasEligibleOccurrence(ctx: Context, prefs: SharedPreferences): Boolean {
        val raw = prefs.getString(STORE_KEY, null) ?: return false
        val root = try { JSONObject(raw) } catch (_: Exception) { return false }
        val arr = root.optJSONArray("dailyOccurrences") ?: return false
        val nowMs = System.currentTimeMillis()
        val preMin = getPreNotifyMin(prefs); val tMode = getTimeoutMode(prefs)
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            if (isOccurrenceUnlockableAt(o, nowMs, preMin, tMode)) return true
        }
        return false
    }

    @Synchronized
    fun hasImminentOrActiveOccurrence(ctx: Context, prefs: SharedPreferences): Boolean {
        val raw = prefs.getString(STORE_KEY, null) ?: return false
        val root = try { JSONObject(raw) } catch (_: Exception) { return false }
        val arr = root.optJSONArray("dailyOccurrences") ?: return false
        val nowMs = System.currentTimeMillis()
        val preMin = getPreNotifyMin(prefs)
        val tMode = getTimeoutMode(prefs)
        val leadMs = (preMin + 1) * 60_000L
        val maxPostponeLeadMs = 45 * 60_000L
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            if (isOccurrenceUnlockableAt(o, nowMs, preMin, tMode)) return true
            val st = o.optString("state")
            if (st == "CONSUMED" || st == "SKIPPED_TODAY" || st == "EXPIRED" || st == "EXPIRED_NO_DEPARTURE") continue
            val sMs = o.optLong("effectiveStartEpochMs")
            val eMs = o.optLong("effectiveEndEpochMs")
            if (nowMs < sMs && nowMs <= eMs) {
                if (nowMs >= (sMs - leadMs)) return true
                if ((st == "CONFIRMED" || st == "NOTIFIED" || st == "POSTPONED") && nowMs >= (sMs - maxPostponeLeadMs)) return true
            }
        }
        return false
    }

    @Synchronized
    fun getNextWindowStartDelayMs(ctx: Context, prefs: SharedPreferences): Long? {
        val raw = prefs.getString(STORE_KEY, null) ?: return null
        val root = try { JSONObject(raw) } catch (_: Exception) { return null }
        val arr = root.optJSONArray("dailyOccurrences") ?: return null
        val nowMs = System.currentTimeMillis()
        var minDelay: Long? = null
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val st = o.optString("state")
            if (st == "CONSUMED" || st == "SKIPPED_TODAY" || st == "EXPIRED" || st == "EXPIRED_NO_DEPARTURE") continue
            val sMs = o.optLong("effectiveStartEpochMs")
            val eMs = o.optLong("effectiveEndEpochMs")
            if (sMs > nowMs) {
                val d = sMs - nowMs
                if (minDelay == null || d < minDelay) minDelay = d
            }
            if (eMs > nowMs) {
                val de = (eMs - nowMs) + 500L
                if (minDelay == null || de < minDelay) minDelay = de
            }
        }
        return minDelay
    }

    @Synchronized
    fun tryConsumeEligibleOccurrence(ctx: Context, prefs: SharedPreferences): ConsumedHit? {
        reconcileAndSchedule(ctx, prefs)
        val raw = prefs.getString(STORE_KEY, null) ?: return null
        val root = try { JSONObject(raw) } catch (_: Exception) { return null }
        val arr = root.optJSONArray("dailyOccurrences") ?: return null
        val nowMs = System.currentTimeMillis()
        val preMin = getPreNotifyMin(prefs); val tMode = getTimeoutMode(prefs)

        var bestIdx = -1
        var bestIsToday = false
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            if (!isOccurrenceUnlockableAt(o, nowMs, preMin, tMode)) continue
            val isT = o.optString("ruleType") == "TODAY"
            if (bestIdx == -1 || (isT && !bestIsToday)) {
                bestIdx = i; bestIsToday = isT
            }
        }
        if (bestIdx == -1) return null
        val chosen = arr.getJSONObject(bestIdx)
        chosen.put("state", "CONSUMED")
        chosen.put("consumedAtEpochMs", nowMs)
        root.put("updatedAtEpochMs", nowMs)
        val occKey = chosen.optString("occurrenceKey")
        val ruleId = chosen.optString("ruleId")
        val ruleType = chosen.optString("ruleType", "RECURRING")
        val endMs = chosen.optLong("effectiveEndEpochMs", nowMs + 30 * 60_000L)

        prefs.edit()
            .putString(STORE_KEY, root.toString())
            .putString(ACTIVE_REL_ID_KEY, ruleId)
            .putString(ACTIVE_RULE_TYPE_KEY, ruleType)
            .putString(ACTIVE_OCC_KEY, occKey)
            .apply()
        cancelPreNotification(ctx)
        return ConsumedHit(occKey, ruleId, ruleType, endMs)
    }
}
