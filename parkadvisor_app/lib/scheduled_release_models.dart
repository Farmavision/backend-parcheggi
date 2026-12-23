import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class ScheduledReleaseAdminConfig {
  final int finRilascioMin;
  final int rGeofenceRilascioProgrammatoM;
  final int schedPreNotifyMin;
  final int schedPostponeStepMin;
  final String schedPreNotifyTimeoutMode;
  final int schedMaxEtaCancelMin;
  final int schedEtaAlertDeltaMin;
  final int rewardSchedToday;
  final int rewardSchedRecurring;
  final String labelSchedMain;
  final String labelSchedFindCar;
  final String labelSchedToday;
  final String labelSchedRecurring;
  final String schedPreNotifyTitle;
  final String schedPreNotifyBody;
  final String schedPreNotifyBtnConfirm;
  final String schedPreNotifyBtnPostpone;
  final String schedPreNotifyBtnCancel;
  final List<String> customHolidays;

  const ScheduledReleaseAdminConfig({
    this.finRilascioMin = 30,
    this.rGeofenceRilascioProgrammatoM = 1000,
    this.schedPreNotifyMin = 15,
    this.schedPostponeStepMin = 15,
    this.schedPreNotifyTimeoutMode = 'EXIT_ONLY_FALLBACK',
    this.schedMaxEtaCancelMin = 20,
    this.schedEtaAlertDeltaMin = 4,
    this.rewardSchedToday = 5,
    this.rewardSchedRecurring = 5,
    this.labelSchedMain = 'Rilascio programmato',
    this.labelSchedFindCar = 'Rilascio parcheggio programmato',
    this.labelSchedToday = 'Programma rilascio parcheggio oggi',
    this.labelSchedRecurring = 'Programma rilascio parcheggio ricorrente',
    this.schedPreNotifyTitle = 'Rilascio parcheggio programmato',
    this.schedPreNotifyBody = 'Confermi che stai per liberare il parcheggio nella fascia {window_start}–{window_end}?',
    this.schedPreNotifyBtnConfirm = 'Conferma',
    this.schedPreNotifyBtnPostpone = 'Posticipa +{postpone_min}m',
    this.schedPreNotifyBtnCancel = 'Annulla',
    this.customHolidays = const [],
  });

  static int _clamp(dynamic v, int lo, int hi, int def) {
    final p = v is int ? v : (v is num ? v.round() : int.tryParse(v?.toString() ?? ''));
    return p == null ? def : p.clamp(lo, hi);
  }

  static String _str(dynamic v, int maxL, String def) {
    final s = (v?.toString() ?? '').trim();
    if (s.isEmpty) return def;
    return s.length <= maxL ? s : s.substring(0, maxL).trim();
  }

  factory ScheduledReleaseAdminConfig.fromMap(Map<String, dynamic> map) {
    final texts = <String, dynamic>{};
    if (map['sched_texts'] is Map) texts.addAll(Map<String, dynamic>.from(map['sched_texts'] as Map));
    String? pick(String k) => (map[k] ?? texts[k])?.toString();
    final pMin = _clamp(map['sched_postpone_step_min'], 5, 60, 15);
    var pBtn = _str(pick('sched_pre_notify_btn_postpone'), 32, 'Posticipa +{postpone_min}m');
    if (pBtn.replaceAll('{postpone_min}', '$pMin').length > 16) pBtn = '+${pMin}m';
    final rawMode = (pick('sched_pre_notify_timeout_mode') ?? '').trim().toUpperCase();
    final mode = (rawMode == 'PROCEED_WINDOW' || rawMode == 'SKIP_TODAY') ? rawMode : 'EXIT_ONLY_FALLBACK';
    final holidays = <String>[];
    final rh = map['custom_holidays'] ?? texts['custom_holidays'];
    if (rh is List) {
      for (final x in rh) { final s = x?.toString().trim() ?? ''; if (s.isNotEmpty) holidays.add(s); }
    } else if (rh is String && rh.trim().isNotEmpty) {
      for (final p in rh.split(',')) { final s = p.trim(); if (s.isNotEmpty) holidays.add(s); }
    }
    return ScheduledReleaseAdminConfig(
      finRilascioMin: _clamp(map['fin_rilascio_min'], 5, 180, 30),
      rGeofenceRilascioProgrammatoM: _clamp(map['r_geofence_rilascioprogrammato_m'], 200, 3000, 1000),
      schedPreNotifyMin: _clamp(map['sched_pre_notify_min'], 5, 60, 15),
      schedPostponeStepMin: pMin,
      schedPreNotifyTimeoutMode: mode,
      schedMaxEtaCancelMin: _clamp(map['sched_max_eta_cancel_min'], 5, 60, 20),
      schedEtaAlertDeltaMin: _clamp(map['sched_eta_alert_delta_min'], 2, 15, 4),
      rewardSchedToday: _clamp(map['reward_sched_today'], 0, 100, 5),
      rewardSchedRecurring: _clamp(map['reward_sched_recurring'], 0, 100, 5),
      labelSchedMain: _str(pick('label_sched_main'), 36, 'Rilascio programmato'),
      labelSchedFindCar: _str(pick('label_sched_find_car'), 42, 'Rilascio parcheggio programmato'),
      labelSchedToday: _str(pick('label_sched_today'), 48, 'Programma rilascio parcheggio oggi'),
      labelSchedRecurring: _str(pick('label_sched_recurring'), 48, 'Programma rilascio parcheggio ricorrente'),
      schedPreNotifyTitle: _str(pick('sched_pre_notify_title'), 40, 'Rilascio parcheggio programmato'),
      schedPreNotifyBody: _str(pick('sched_pre_notify_body'), 180, 'Confermi che stai per liberare il parcheggio nella fascia {window_start}–{window_end}?'),
      schedPreNotifyBtnConfirm: _str(pick('sched_pre_notify_btn_confirm'), 16, 'Conferma'),
      schedPreNotifyBtnPostpone: pBtn,
      schedPreNotifyBtnCancel: _str(pick('sched_pre_notify_btn_cancel'), 16, 'Annulla'),
      customHolidays: holidays,
    );
  }

  Map<String, dynamic> toMap() => {
    'fin_rilascio_min': finRilascioMin,
    'r_geofence_rilascioprogrammato_m': rGeofenceRilascioProgrammatoM,
    'sched_pre_notify_min': schedPreNotifyMin,
    'sched_postpone_step_min': schedPostponeStepMin,
    'sched_pre_notify_timeout_mode': schedPreNotifyTimeoutMode,
    'sched_max_eta_cancel_min': schedMaxEtaCancelMin,
    'sched_eta_alert_delta_min': schedEtaAlertDeltaMin,
    'reward_sched_today': rewardSchedToday,
    'reward_sched_recurring': rewardSchedRecurring,
    'label_sched_main': labelSchedMain,
    'label_sched_find_car': labelSchedFindCar,
    'label_sched_today': labelSchedToday,
    'label_sched_recurring': labelSchedRecurring,
    'sched_pre_notify_title': schedPreNotifyTitle,
    'sched_pre_notify_body': schedPreNotifyBody,
    'sched_pre_notify_btn_confirm': schedPreNotifyBtnConfirm,
    'sched_pre_notify_btn_postpone': schedPreNotifyBtnPostpone,
    'sched_pre_notify_btn_cancel': schedPreNotifyBtnCancel,
    'custom_holidays': customHolidays,
  };
}

class ItalianHolidayCalendar {
  static const Set<String> _fixed = {'01-01','01-06','04-25','05-01','06-02','08-15','10-04','11-01','12-08','12-25','12-26'};
  static DateTime easterSunday(int y) {
    final a = y % 19, b = y ~/ 100, c = y % 100, d = b ~/ 4, e = b % 4;
    final f = (b + 8) ~/ 25, g = (b - f + 1) ~/ 3, h = (19 * a + b - d - g + 15) % 30;
    final i = c ~/ 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7;
    final m = (a + 11 * h + 22 * l) ~/ 451;
    return DateTime(y, (h + l - 7 * m + 114) ~/ 31, ((h + l - 7 * m + 114) % 31) + 1);
  }
  static String formatIsoDate(DateTime dt) => '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  static bool isNationalHoliday(DateTime dt, {Iterable<String> customHolidays = const []}) {
    final mmDd = '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    if (_fixed.contains(mmDd)) return true;
    final iso = formatIsoDate(dt);
    if (customHolidays.any((c) => c.trim() == mmDd || c.trim() == iso)) return true;
    final e = easterSunday(dt.year), em = DateTime(e.year, e.month, e.day + 1);
    return (dt.month == e.month && dt.day == e.day) || (dt.month == em.month && dt.day == em.day);
  }
  static bool matchesRecurringRule({required DateTime date, required List<int> daysOfWeek, required String dayTypePolicy, Iterable<String> customHolidays = const []}) {
    if (!daysOfWeek.contains(date.weekday)) return false;
    final hol = isNationalHoliday(date, customHolidays: customHolidays) || date.weekday == DateTime.sunday;
    if (dayTypePolicy == 'WORKDAYS_NON_HOLIDAY') return !hol;
    if (dayTypePolicy == 'HOLIDAYS_ONLY') return hol;
    return true;
  }
}

int _asInt(dynamic v, int def) => v is int ? v : (int.tryParse(v?.toString() ?? '') ?? def);
String _normPolicy(String? r) {
  final v = (r ?? '').trim().toUpperCase();
  return (v == 'WORKDAYS_NON_HOLIDAY' || v == 'HOLIDAYS_ONLY') ? v : 'SELECTED_DAYS_ALL';
}

class TodayRule {
  final String id, validForDate, label, startTime;
  final bool enabled;
  final int createdAtEpochMs;
  final int vehicleSlot;
  const TodayRule({required this.id, required this.enabled, required this.validForDate, required this.label, required this.startTime, required this.createdAtEpochMs, this.vehicleSlot = 1});
  TodayRule copyWith({bool? enabled, String? label, String? startTime, int? vehicleSlot}) => TodayRule(id: id, enabled: enabled ?? this.enabled, validForDate: validForDate, label: label ?? this.label, startTime: startTime ?? this.startTime, createdAtEpochMs: createdAtEpochMs, vehicleSlot: vehicleSlot ?? this.vehicleSlot);
  factory TodayRule.fromJson(Map<String, dynamic> j) => TodayRule(id: j['id']?.toString() ?? '', enabled: j['enabled'] == true, validForDate: j['validForDate']?.toString() ?? '', label: (j['label']?.toString() ?? '').trim(), startTime: j['startTime']?.toString() ?? '08:00', createdAtEpochMs: _asInt(j['createdAtEpochMs'], 0), vehicleSlot: _asInt(j['vehicleSlot'], 1) == 2 ? 2 : 1);
  Map<String, dynamic> toJson() => {'id': id, 'enabled': enabled, 'validForDate': validForDate, 'label': label.length <= 24 ? label : label.substring(0, 24), 'startTime': startTime, 'createdAtEpochMs': createdAtEpochMs, 'vehicleSlot': vehicleSlot == 2 ? 2 : 1};
}

class RecurringRule {
  final String id, label, startTime, dayTypePolicy;
  final bool enabled;
  final List<int> daysOfWeek;
  final int createdAtEpochMs;
  final int vehicleSlot;
  const RecurringRule({required this.id, required this.enabled, required this.label, required this.startTime, required this.daysOfWeek, required this.dayTypePolicy, required this.createdAtEpochMs, this.vehicleSlot = 1});
  RecurringRule copyWith({bool? enabled, int? vehicleSlot}) => RecurringRule(id: id, enabled: enabled ?? this.enabled, label: label, startTime: startTime, daysOfWeek: daysOfWeek, dayTypePolicy: dayTypePolicy, createdAtEpochMs: createdAtEpochMs, vehicleSlot: vehicleSlot ?? this.vehicleSlot);
  factory RecurringRule.fromJson(Map<String, dynamic> j) {
    final d = ((j['daysOfWeek'] is List) ? (j['daysOfWeek'] as List) : const []).map((e) => _asInt(e, 0)).where((x) => x >= 1 && x <= 7).toSet().toList()..sort();
    return RecurringRule(id: j['id']?.toString() ?? '', enabled: j['enabled'] == true, label: (j['label']?.toString() ?? '').trim(), startTime: j['startTime']?.toString() ?? '08:00', daysOfWeek: d.isEmpty ? [1,2,3,4,5] : d, dayTypePolicy: _normPolicy(j['dayTypePolicy']?.toString()), createdAtEpochMs: _asInt(j['createdAtEpochMs'], 0), vehicleSlot: _asInt(j['vehicleSlot'], 1) == 2 ? 2 : 1);
  }
  Map<String, dynamic> toJson() => {'id': id, 'enabled': enabled, 'label': label.length <= 24 ? label : label.substring(0, 24), 'startTime': startTime, 'daysOfWeek': daysOfWeek, 'dayTypePolicy': dayTypePolicy, 'createdAtEpochMs': createdAtEpochMs, 'vehicleSlot': vehicleSlot == 2 ? 2 : 1};
}

class DailyOccurrence {
  final String occurrenceKey, ruleId, ruleType, occurrenceDate, baseStartTime, state;
  final int effectiveStartEpochMs, effectiveEndEpochMs, lockedDurationMin, postponeCount;
  final int? confirmedAtEpochMs, consumedAtEpochMs, completedAtEpochMs;
  const DailyOccurrence({required this.occurrenceKey, required this.ruleId, required this.ruleType, required this.occurrenceDate, required this.baseStartTime, required this.effectiveStartEpochMs, required this.effectiveEndEpochMs, required this.lockedDurationMin, required this.postponeCount, required this.state, this.confirmedAtEpochMs, this.consumedAtEpochMs, this.completedAtEpochMs});
  DailyOccurrence copyWith({int? effectiveStartEpochMs, int? effectiveEndEpochMs, int? lockedDurationMin, String? state, int? completedAtEpochMs}) => DailyOccurrence(occurrenceKey: occurrenceKey, ruleId: ruleId, ruleType: ruleType, occurrenceDate: occurrenceDate, baseStartTime: baseStartTime, effectiveStartEpochMs: effectiveStartEpochMs ?? this.effectiveStartEpochMs, effectiveEndEpochMs: effectiveEndEpochMs ?? this.effectiveEndEpochMs, lockedDurationMin: lockedDurationMin ?? this.lockedDurationMin, postponeCount: postponeCount, state: state ?? this.state, confirmedAtEpochMs: confirmedAtEpochMs, consumedAtEpochMs: consumedAtEpochMs, completedAtEpochMs: completedAtEpochMs ?? this.completedAtEpochMs);
  factory DailyOccurrence.fromJson(Map<String, dynamic> j) => DailyOccurrence(occurrenceKey: j['occurrenceKey']?.toString() ?? '', ruleId: j['ruleId']?.toString() ?? '', ruleType: j['ruleType']?.toString() == 'TODAY' ? 'TODAY' : 'RECURRING', occurrenceDate: j['occurrenceDate']?.toString() ?? '', baseStartTime: j['baseStartTime']?.toString() ?? '08:00', effectiveStartEpochMs: _asInt(j['effectiveStartEpochMs'], 0), effectiveEndEpochMs: _asInt(j['effectiveEndEpochMs'], 0), lockedDurationMin: _asInt(j['lockedDurationMin'], 30), postponeCount: _asInt(j['postponeCount'], 0), state: j['state']?.toString() ?? 'PENDING', confirmedAtEpochMs: j['confirmedAtEpochMs'] == null ? null : _asInt(j['confirmedAtEpochMs'], 0), consumedAtEpochMs: j['consumedAtEpochMs'] == null ? null : _asInt(j['consumedAtEpochMs'], 0), completedAtEpochMs: j['completedAtEpochMs'] == null ? null : _asInt(j['completedAtEpochMs'], 0));
  Map<String, dynamic> toJson() => {'occurrenceKey': occurrenceKey, 'ruleId': ruleId, 'ruleType': ruleType, 'occurrenceDate': occurrenceDate, 'baseStartTime': baseStartTime, 'effectiveStartEpochMs': effectiveStartEpochMs, 'effectiveEndEpochMs': effectiveEndEpochMs, 'lockedDurationMin': lockedDurationMin, 'postponeCount': postponeCount, 'state': state, 'confirmedAtEpochMs': confirmedAtEpochMs, 'consumedAtEpochMs': consumedAtEpochMs, 'completedAtEpochMs': completedAtEpochMs};
}

class ScheduledReleaseStore {
  final int schemaVersion, updatedAtEpochMs;
  final List<TodayRule> todayRules;
  final List<RecurringRule> recurringRules;
  final List<DailyOccurrence> dailyOccurrences;
  const ScheduledReleaseStore({this.schemaVersion = 1, required this.updatedAtEpochMs, this.todayRules = const [], this.recurringRules = const [], this.dailyOccurrences = const []});
  factory ScheduledReleaseStore.empty() => ScheduledReleaseStore(updatedAtEpochMs: DateTime.now().millisecondsSinceEpoch);
  factory ScheduledReleaseStore.fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return ScheduledReleaseStore.empty();
    try {
      final m = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      return ScheduledReleaseStore(
        schemaVersion: _asInt(m['schemaVersion'], 1),
        updatedAtEpochMs: _asInt(m['updatedAtEpochMs'], DateTime.now().millisecondsSinceEpoch),
        todayRules: ((m['todayRules'] as List?) ?? const []).whereType().map((e) => TodayRule.fromJson(Map<String, dynamic>.from(e))).where((r) => r.id.isNotEmpty).toList(),
        recurringRules: ((m['recurringRules'] as List?) ?? const []).whereType().map((e) => RecurringRule.fromJson(Map<String, dynamic>.from(e))).where((r) => r.id.isNotEmpty).toList(),
        dailyOccurrences: ((m['dailyOccurrences'] as List?) ?? const []).whereType().map((e) => DailyOccurrence.fromJson(Map<String, dynamic>.from(e))).where((o) => o.occurrenceKey.isNotEmpty).toList(),
      );
    } catch (_) { return ScheduledReleaseStore.empty(); }
  }
  String toJsonString() => jsonEncode({'schemaVersion': schemaVersion, 'updatedAtEpochMs': updatedAtEpochMs, 'todayRules': todayRules.map((e) => e.toJson()).toList(), 'recurringRules': recurringRules.map((e) => e.toJson()).toList(), 'dailyOccurrences': dailyOccurrences.map((e) => e.toJson()).toList()});

  static DateTime computeStartDateTime(String iso, String hhMm) {
    final dp = iso.split('-'), tp = hhMm.split(':');
    return DateTime(_asInt(dp[0], 2026), _asInt(dp.length > 1 ? dp[1] : 1, 1), _asInt(dp.length > 2 ? dp[2] : 1, 1), _asInt(tp[0], 8), _asInt(tp.length > 1 ? tp[1] : 0, 0));
  }
  static String formatWindowEnd(String hhMm, int durMin) {
    final tp = hhMm.split(':'), tot = _asInt(tp[0], 0) * 60 + _asInt(tp.length > 1 ? tp[1] : 0, 0) + durMin;
    final rem = tot % 1440, s = '${(rem ~/ 60).toString().padLeft(2, '0')}:${(rem % 60).toString().padLeft(2, '0')}';
    return (tot ~/ 1440) > 0 ? '$s (+1g)' : s;
  }

  static bool _isTodayTerminalState(String st) =>
      st == 'CONSUMED' || st == 'EXPIRED' || st == 'EXPIRED_NO_DEPARTURE' || st == 'SKIPPED_TODAY';

  ScheduledReleaseStore reconcileForNow(ScheduledReleaseAdminConfig cfg, {String? forceResetRuleId, String? activeReleaseRuleId}) {
    final now = DateTime.now(), nowMs = now.millisecondsSinceEpoch, todayIso = ItalianHolidayCalendar.formatIsoDate(now);
    const keepMs = 60 * 60 * 1000;
    final candidateToday = todayRules.where((r) => r.validForDate == todayIso).toList();
    final occMap = <String, DailyOccurrence>{for (final o in dailyOccurrences) if ((nowMs - o.effectiveEndEpochMs) <= keepMs || o.occurrenceDate == todayIso) o.occurrenceKey: o};
    final activeT = <String>{}, activeR = <String>{};
    for (final tr in candidateToday) {
      final k = '${todayIso}_${tr.id}';
      if (!tr.enabled) {
        final curSt = occMap[k]?.state ?? '';
        if (!_isTodayTerminalState(curSt)) occMap.remove(k);
        continue;
      }
      activeT.add(tr.id);
      final stMs = computeStartDateTime(todayIso, tr.startTime).millisecondsSinceEpoch, dur = cfg.finRilascioMin, prev = occMap[k];
      final fast = (stMs - nowMs) <= 2 * 60000;
      if (prev == null || forceResetRuleId == tr.id || prev.baseStartTime != tr.startTime) {
        if (stMs + dur * 60000 > nowMs) {
          occMap[k] = DailyOccurrence(occurrenceKey: k, ruleId: tr.id, ruleType: 'TODAY', occurrenceDate: todayIso, baseStartTime: tr.startTime, effectiveStartEpochMs: stMs, effectiveEndEpochMs: stMs + dur * 60000, lockedDurationMin: dur, postponeCount: 0, state: fast ? 'CONFIRMED' : 'PENDING', confirmedAtEpochMs: fast ? nowMs : null);
        }
      }
    }
    for (final rr in recurringRules) {
      final k = '${todayIso}_${rr.id}';
      final ok = rr.enabled && ItalianHolidayCalendar.matchesRecurringRule(date: now, daysOfWeek: rr.daysOfWeek, dayTypePolicy: rr.dayTypePolicy, customHolidays: cfg.customHolidays);
      if (!ok) { if (occMap[k]?.state != 'CONSUMED') occMap.remove(k); continue; }
      activeR.add(rr.id);
      final stMs = computeStartDateTime(todayIso, rr.startTime).millisecondsSinceEpoch, dur = cfg.finRilascioMin, prev = occMap[k];
      if (prev == null || forceResetRuleId == rr.id || prev.baseStartTime != rr.startTime) {
        if (stMs + dur * 60000 > nowMs) occMap[k] = DailyOccurrence(occurrenceKey: k, ruleId: rr.id, ruleType: 'RECURRING', occurrenceDate: todayIso, baseStartTime: rr.startTime, effectiveStartEpochMs: stMs, effectiveEndEpochMs: stMs + dur * 60000, lockedDurationMin: dur, postponeCount: 0, state: 'PENDING');
      } else if (prev.state == 'PENDING') {
        occMap[k] = prev.copyWith(effectiveStartEpochMs: stMs, effectiveEndEpochMs: stMs + dur * 60000, lockedDurationMin: dur);
      }
    }
    occMap.removeWhere((_, o) => o.occurrenceDate == todayIso && (o.ruleType == 'TODAY' ? (!_isTodayTerminalState(o.state) && !activeT.contains(o.ruleId)) : (o.state != 'CONSUMED' && !activeR.contains(o.ruleId))));
    final keptToday = candidateToday.where((tr) {
      final occ = occMap['${todayIso}_${tr.id}'];
      if (occ != null) {
        final closedConsumed = occ.state == 'CONSUMED' &&
            ((occ.completedAtEpochMs != null && occ.completedAtEpochMs! > 0) ||
             (activeReleaseRuleId != null && activeReleaseRuleId != tr.id));
        if (nowMs >= occ.effectiveEndEpochMs ||
            occ.state == 'EXPIRED' ||
            occ.state == 'EXPIRED_NO_DEPARTURE' ||
            occ.state == 'SKIPPED_TODAY' ||
            closedConsumed) {
          return false;
        }
        return true;
      }
      final fallbackEndMs = computeStartDateTime(todayIso, tr.startTime).millisecondsSinceEpoch + cfg.finRilascioMin * 60000;
      return nowMs < fallbackEndMs;
    }).toList();
    return ScheduledReleaseStore(updatedAtEpochMs: nowMs, todayRules: [...keptToday]..sort((a, b) => a.startTime.compareTo(b.startTime)), recurringRules: [...recurringRules]..sort((a, b) => a.startTime.compareTo(b.startTime)), dailyOccurrences: occMap.values.toList()..sort((a, b) => a.effectiveStartEpochMs.compareTo(b.effectiveStartEpochMs)));
  }
}

class ScheduledReleaseRepository {
  static const storePrefsKey = 'parknow_sched_store_v1', adminConfigCacheKey = 'parknow_sched_admin_cfg_v1';
  static const _apiBase = 'https://parknow-api.onrender.com';
  static const _bgChannel = MethodChannel('parknow/bg_service');
  static String generateRuleId(String p) => '${p}_${DateTime.now().microsecondsSinceEpoch.toRadixString(36).toUpperCase()}';

  static Future<ScheduledReleaseAdminConfig> loadAdminConfig({bool refreshRemote = true}) async {
    final prefs = await SharedPreferences.getInstance();
    var cached = <String, dynamic>{};
    final rc = prefs.getString(adminConfigCacheKey);
    if (rc != null && rc.isNotEmpty) { try { cached = Map<String, dynamic>.from(jsonDecode(rc) as Map); } catch (_) {} }
    if (refreshRemote) {
      try {
        final r = await http.get(Uri.parse('$_apiBase/api/admin/settings')).timeout(const Duration(seconds: 5));
        if (r.statusCode >= 200 && r.statusCode < 300) {
          final rm = jsonDecode(r.body);
          if (rm is Map) { cached.addAll(Map<String, dynamic>.from(rm)); final cfg = ScheduledReleaseAdminConfig.fromMap(cached); await prefs.setString(adminConfigCacheKey, jsonEncode(cfg.toMap())); return cfg; }
        }
      } catch (_) {}
    }
    return ScheduledReleaseAdminConfig.fromMap(cached);
  }

  static Future<ScheduledReleaseStore> loadStore(ScheduledReleaseAdminConfig cfg) async {
    final prefs = await SharedPreferences.getInstance();
    var raw = prefs.getString(storePrefsKey);
    String? activeRelId;
    try {
      final snap = await _bgChannel.invokeMethod('getNativeStateSnapshot');
      if (snap is Map) {
        activeRelId = (snap['schedActiveReleaseId'] as String?) ?? '';
        if (snap['schedStoreJson'] is String && (snap['schedStoreJson'] as String).trim().isNotEmpty) {
          final nRaw = snap['schedStoreJson'] as String;
          if (ScheduledReleaseStore.fromJsonString(nRaw).updatedAtEpochMs >= ScheduledReleaseStore.fromJsonString(raw).updatedAtEpochMs) {
            raw = nRaw;
            await prefs.setString(storePrefsKey, nRaw);
          }
        }
      }
    } catch (_) {}
    return ScheduledReleaseStore.fromJsonString(raw).reconcileForNow(cfg, activeReleaseRuleId: activeRelId);
  }

  static Future<ScheduledReleaseStore> saveAndReschedule(ScheduledReleaseStore next, ScheduledReleaseAdminConfig cfg, {String? forceResetRuleId}) async {
    String? activeRelId;
    var mergedOccs = List<DailyOccurrence>.from(next.dailyOccurrences);
    try {
      final snap = await _bgChannel.invokeMethod('getNativeStateSnapshot');
      if (snap is Map) {
        activeRelId = (snap['schedActiveReleaseId'] as String?) ?? '';
        final nRaw = snap['schedStoreJson'] as String?;
        if (nRaw != null && nRaw.trim().isNotEmpty) {
          final nStore = ScheduledReleaseStore.fromJsonString(nRaw);
          final byKey = <String, DailyOccurrence>{for (final o in mergedOccs) o.occurrenceKey: o};
          for (final no in nStore.dailyOccurrences) {
            if (no.ruleId != forceResetRuleId) {
              byKey[no.occurrenceKey] = no;
            }
          }
          mergedOccs = byKey.values.toList();
        }
      }
    } catch (_) {}
    final mergedStore = ScheduledReleaseStore(
      schemaVersion: next.schemaVersion,
      updatedAtEpochMs: next.updatedAtEpochMs,
      todayRules: next.todayRules,
      recurringRules: next.recurringRules,
      dailyOccurrences: mergedOccs,
    );
    final rec = mergedStore.reconcileForNow(cfg, forceResetRuleId: forceResetRuleId, activeReleaseRuleId: activeRelId);
    final js = rec.toJsonString();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(storePrefsKey, js);
    try {
      final res = await _bgChannel.invokeMethod('syncConfigToNative', {'schedStoreJson': js, 'schedAdminConfigJson': jsonEncode(cfg.toMap()), 'rescheduleScheduledRules': true});
      if (res is Map && res['schedStoreJson'] is String && (res['schedStoreJson'] as String).trim().isNotEmpty) {
        final nRaw = res['schedStoreJson'] as String;
        final nAct = (res['schedActiveReleaseId'] as String?) ?? activeRelId;
        await prefs.setString(storePrefsKey, nRaw);
        return ScheduledReleaseStore.fromJsonString(nRaw).reconcileForNow(cfg, activeReleaseRuleId: nAct);
      }
    } catch (_) {}
    return rec;
  }
}
