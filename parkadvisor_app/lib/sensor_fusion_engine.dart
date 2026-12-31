import 'dart:convert';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'user_identity.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'auto_release_manager.dart';

enum VehicleState { stayAtHome, driving, stopping, parked, leavingSoon }

enum UserActivityState {
  atHome,      // "A casa"
  atWork,      // "Al lavoro"
  still,       // "Attualmente fermo"
  moving,      // "In Movimento"
  inCar,       // "In Auto"
  coMoving,    // "In movimento con [Nome X]"
}

class SensorFusionEngine extends ChangeNotifier {
  bool _isScheduledWindowPinActive = false;
  bool get isScheduledWindowPinActive => _isScheduledWindowPinActive;
  bool _isScheduledWindowPinConfirmed = true;
  bool get isScheduledWindowPinConfirmed => _isScheduledWindowPinConfirmed;
  static final Completer<void> initialPermissionsCompleter = Completer<void>();
  static const MethodChannel _classicBtChannel = MethodChannel('com.parknow.app/classic_bt');
  static const MethodChannel _bgServiceChannel = MethodChannel('parknow/bg_service');

  VehicleState currentState = VehicleState.driving;
  UserActivityState userActivityState = UserActivityState.still;

  double? currentUserLat;
  double? currentUserLon;
  double? parkedLat;
  double? parkedLon;
  double? parkedLatP2;
  double? parkedLonP2;
  bool isP2LeavingSoon = false;
  int? p2EtaMinutes;
  bool p2HiddenByPrivacy = false;
  String? p2PrivacyReason;
  String primaryCarLabel = 'Auto 1 (P1)';
  String secondaryCarLabel = 'Auto 2 (P2)';
  int activeCarSlot = 1;
  int manualReleaseSlot = 1;
  int simulationTargetSlot = 1;
  int get effectiveSimulationSlot => (hasSecondaryCarConfigured && simulationTargetSlot == 2) ? 2 : 1;
  void setSimulationTargetSlot(int slot) {
    final next = (hasSecondaryCarConfigured && slot == 2) ? 2 : 1;
    if (simulationTargetSlot == next) return;
    simulationTargetSlot = next;
    notifyListeners();
  }
  double? distanceFromCarMeters;

  bool autoShareEnabled = true;
  int userLevel = 3;
  String? targetCarBluetoothMac;
  String? targetCarBluetoothName;
  String? secondaryCarBluetoothMac;

  String get _allMonitoredCarBtMacs => [targetCarBluetoothMac, userLevel >= 2 ? secondaryCarBluetoothMac : null]
      .whereType<String>()
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .join(',');
  String? homeWifiSsid;
  String? workWifiSsid;
  String? currentConnectedWifiSsid;

  List<String> _ignoredWifis = [];
  List<String> _ignoredBtMacs = [];
  String? _lastPromptedWifi;
  String? _pendingWifiConfirmationSsid;
  String? _lastPromptedBtMac;

  double currentSpeedKmh = 0.0;
  int sessionSteps = 0;
  bool isCarBtConnected = false;

  int tGpsNoStepSec = 30;
  int nPassi = 50;
  int t0PassiSec = 30;
  int deltaGpsMeters = 150;
  int tGraziaMin = 5;
  int tCountdownSec = 30;
  int dtCountdownMin = 5;
  int dSgancioM = 80;
  String? coTravelLeaderName;
  String? coTravelLeaderUserId;
  bool get isCoMoving => userActivityState == UserActivityState.coMoving;
  // [K_RETRO_PARKING_V1]
  double kRetroProiezioneParcheggio = 1.0;
  // [GPS_SOLO_DEPARTURE_V9]
  double vMinRipartenzaKmh = 10.0;
  int nMisureRipartenza = 3;
  int dMinRipartenzaM = 25;
  int rProssimitaStalloM = 30;
  int tImbarcoAutoSec = 180;
  // [LIVE_NOTIFICATIONS_V1]
  String departureCountdownTitle = 'Il sistema ha rilevato la ripartenza';
  String departureCountdownBody = 'Conferma automatica tra {sec}s • Premi NEGA se non sei in auto.';
  // [GEOFENCE_SOLID_V4]
  String releasePromptTitle = 'Stai lasciando il parcheggio?';
  String releasePromptBody = 'Ti stai avvicinando alla tua auto. Conferma per segnalare lo stallo in rilascio.';
  bool nativeGraceRearmActive = false;
  int _lastHandledNativeReleaseMs = 0;
  bool _wasBleCarConnected = false;
  bool isDeviceCharging = false;
  bool departureCountdownActive = false;
  int departureCountdownSec = 0;
  String departureTriggerSource = '';
  String departurePromptMode = 'L3_COUNTDOWN';
  int anchoredPendingSteps = 0;
  bool isHighAccuracyGpsActive = false;
  int gpsWindowRemainingSec = 0;
  int _noStepGpsCycleCount = 0;
  bool _inCarPromptDeliveredInUi = false;
  bool _releasePromptDeliveredInUi = false;
  bool _nativeOnFixedWifi = false;
  bool _isAppInForeground = true;

  final Future<void> Function(double lat, double lon, String method, {int vehicleSlot}) onCarParked;
  final Future<void> Function(int estimatedMinutes) onApproachingCar100m;
  final Future<void> Function(int estimatedMinutes)? onManualReleaseConfirmed;
  final Future<void> Function(int estimatedMinutes)? onEtaUpdated;
  final Future<void> Function({int vehicleSlot, int? declaredVehicleSlot, bool wrongCarTaken}) onCarReleased;
  final Future<void> Function({required bool isNativeAutoRelease})? onNativeParkingCleared;
  final void Function(String reason)? onAutoShareSkipped;
  final void Function(String ssid)? onUnknownWifiDetected;
  final void Function(String mac, String name)? onUnknownBluetoothDetected;
  final VoidCallback? onPromptAreYouInCar;

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  Timer? _btCheckTimer;
  Timer? _nativeSyncFallbackTimer;

  double geofenceRadiusMeters = 100.0;
  bool _manualReleaseConfirmed = false;
  bool _autoShareSkippedNotified = false;

  late AutoReleaseManager _autoReleaseManager;
  int _lastLocalReleaseConfirmMs = 0;
  int _remoteSpotOverrideUntilMs = 0;
  bool _nativeHasPendingParkS1 = false;
  int _nativeLastLocalParkP1Ms = 0;
  int nativeActiveTargetSlot = 1;
  bool hasSecondaryCarConfigured = false;

  bool get hasRecentPendingLocalPark =>
      _nativeHasPendingParkS1 ||
      (DateTime.now().millisecondsSinceEpoch - _nativeLastLocalParkP1Ms) < 25000;

  bool get canResetExpiredLeavingSoon =>
      (DateTime.now().millisecondsSinceEpoch - _lastLocalReleaseConfirmMs) > 12000;

  double? _approxMetersBetween(double? lat1, double? lon1, double? lat2, double? lon2) {
    if (lat1 == null || lon1 == null || lat2 == null || lon2 == null) return null;
    final double midLatRad = ((lat1 + lat2) * 0.5) * 0.017453292519943295;
    final double r2 = midLatRad * midLatRad;
    final double cosLat = 1.0 - (r2 * 0.5) + (r2 * r2 / 24.0);
    final double dx = (lon2 - lon1) * 111320.0 * cosLat;
    final double dy = (lat2 - lat1) * 110574.0;
    final double d2 = dx * dx + dy * dy;
    if (d2 <= 0.0) return 0.0;
    double g = d2 > 1.0 ? d2 * 0.5 : 1.0;
    for (int i = 0; i < 10; i++) {
      g = 0.5 * (g + d2 / g);
    }
    return g;
  }

  int estimatedMinutesForSlot(int slot) {
    final double? tLat = slot == 2 ? parkedLatP2 : parkedLat;
    final double? tLon = slot == 2 ? parkedLonP2 : parkedLon;
    final double? dist = _approxMetersBetween(currentUserLat, currentUserLon, tLat, tLon);
    if (dist != null) {
      if (dist <= 3.0) return 1;
      return (dist / 75.0).ceil().clamp(1, 99) + 1;
    }
    return estimatedMinutesToRelease;
  }

  Future<void> requestImmediateRemoteSpotSync() async {
    try {
      await _bgServiceChannel.invokeMethod('syncConfigToNative', {'syncRemoteSpot': true});
    } catch (_) {}
  }

  Future<void> applyAuthoritativeRemoteSpots({
    required bool hasSpotP1Key,
    double? p1Lat,
    double? p1Lon,
    required bool p1Leaving,
    double? p2Lat,
    double? p2Lon,
    required bool p2Leaving,
    required bool p2PrivacyHidden,
    bool? secondaryConfigured,
    String? p1Label,
    String? p2Label,
  }) async {
    _remoteSpotOverrideUntilMs = DateTime.now().millisecondsSinceEpoch + 8000;
    p2HiddenByPrivacy = p2PrivacyHidden;
    isP2LeavingSoon = p2Leaving;
    if (secondaryConfigured != null) hasSecondaryCarConfigured = secondaryConfigured;
    if (p1Label != null && p1Label.isNotEmpty) primaryCarLabel = p1Label;
    if (p2Label != null && p2Label.isNotEmpty) secondaryCarLabel = p2Label;

    if (!hasRecentPendingLocalPark) {
      if (p1Lat != null && p1Lon != null) {
        parkedLat = p1Lat;
        parkedLon = p1Lon;
        SharedPreferences.getInstance().then((p) {
          p.setDouble('parked_lat', p1Lat);
          p.setDouble('parked_lon', p1Lon);
        });
      } else if (hasSpotP1Key && (autoShareEnabled || userLevel == 2)) {
        parkedLat = null;
        parkedLon = null;
        SharedPreferences.getInstance().then((p) {
          p.remove('parked_lat');
          p.remove('parked_lon');
        });
      }
    }

    final bool validP2 = p2Lat != null && p2Lon != null && !p2PrivacyHidden;
    if (validP2) {
      parkedLatP2 = p2Lat;
      parkedLonP2 = p2Lon;
      SharedPreferences.getInstance().then((p) {
        p.setDouble('parked_lat_p2', p2Lat!);
        p.setDouble('parked_lon_p2', p2Lon!);
        p.setBool('p2_hidden_by_privacy', p2PrivacyHidden);
      });
    } else {
      parkedLatP2 = null;
      parkedLonP2 = null;
      SharedPreferences.getInstance().then((p) {
        p.remove('parked_lat_p2');
        p.remove('parked_lon_p2');
        p.setBool('p2_hidden_by_privacy', p2PrivacyHidden);
      });
    }

    if (canResetExpiredLeavingSoon) {
      if (p1Leaving) {
        _manualReleaseConfirmed = true;
        manualReleaseSlot = 1;
        activeCarSlot = 1;
        currentState = VehicleState.leavingSoon;
      } else if (p2Leaving) {
        _manualReleaseConfirmed = true;
        manualReleaseSlot = 2;
        activeCarSlot = 2;
        currentState = isCarParked ? VehicleState.parked : VehicleState.leavingSoon;
      } else {
        if (_manualReleaseConfirmed) {
          _manualReleaseConfirmed = false;
          manualReleaseSlot = 1;
          if (isCarParked || !isP2CarParked) activeCarSlot = 1;
        }
        currentState = isCarParked ? VehicleState.parked : (isOnKnownPrivateWifi ? VehicleState.stayAtHome : VehicleState.driving);
      }
    }

    try {
      await _bgServiceChannel.invokeMethod('syncConfigToNative', {
        'syncRemoteP2FromUi': true,
        'hasSecondaryCarConfigured': hasSecondaryCarConfigured,
        'p2HiddenByPrivacy': p2PrivacyHidden,
        'p2LeavingSoon': p2Leaving,
        if (p1Label != null && p1Label.isNotEmpty) 'carP1Label': p1Label,
        if (p2Label != null && p2Label.isNotEmpty) 'carP2Label': p2Label,
        if (validP2) 'parkedLatP2': p2Lat,
        if (validP2) 'parkedLonP2': p2Lon,
        if (!validP2) 'clearParkedP2': true,
        'syncRemoteSpot': true,
      });
    } catch (_) {}
  }

  bool get isCarParked => parkedLat != null && parkedLon != null;
  bool get isP2CarParked => parkedLatP2 != null && parkedLonP2 != null;
  bool get hasAnyCarParked => isCarParked || isP2CarParked;
  int get releasingOrActiveCarSlot {
    if (_manualReleaseConfirmed) return manualReleaseSlot;
    if (isP2LeavingSoon && currentState != VehicleState.leavingSoon) return 2;
    final bool p1 = isCarParked;
    final bool p2 = isP2CarParked && !p2HiddenByPrivacy;
    if (p1 && !p2) return 1;
    if (!p1 && p2) return 2;
    return nativeActiveTargetSlot == 2 ? 2 : 1;
  }
  bool isSlotLeavingSoon(int slot) => slot == 2
      ? (isP2LeavingSoon || (_manualReleaseConfirmed && manualReleaseSlot == 2))
      : ((_manualReleaseConfirmed && manualReleaseSlot == 1) || (currentState == VehicleState.leavingSoon && manualReleaseSlot == 1));

  Future<void> resetForAccountSwitch(String newUserId) async {
    _autoReleaseManager.cancelCountdown();
    parkedLat = null;
    parkedLon = null;
    parkedLatP2 = null;
    parkedLonP2 = null;
    distanceFromCarMeters = null;
    p2HiddenByPrivacy = false;
    isP2LeavingSoon = false;
    _manualReleaseConfirmed = false;
    _isScheduledWindowPinActive = false;
    _isScheduledWindowPinConfirmed = true;
    manualReleaseSlot = 1;
    activeCarSlot = 1;
    simulationTargetSlot = 1;
    primaryCarLabel = 'Auto 1 (P1)';
    secondaryCarLabel = 'Auto 2 (P2)';
    targetCarBluetoothMac = null;
    targetCarBluetoothName = null;
    secondaryCarBluetoothMac = null;
    homeWifiSsid = null;
    workWifiSsid = null;
    _ignoredWifis = [];
    _ignoredBtMacs = [];
    currentState = VehicleState.driving;
    notifyListeners();
    await syncFromNativeBackgroundService();
  }

  void selectActiveCarSlot(int slot) {
    final nextSlot = slot == 2 ? 2 : 1;
    if (activeCarSlot == nextSlot) return;
    activeCarSlot = nextSlot;
    notifyListeners();
  }
  bool get isManualReleaseConfirmed => _manualReleaseConfirmed;

  String get userActivityLabel {
    switch (userActivityState) {
      case UserActivityState.atHome:
        return 'A casa';
      case UserActivityState.atWork:
        return 'Al lavoro';
      case UserActivityState.still:
        return 'Attualmente fermo';
      case UserActivityState.moving:
        return 'In Movimento';
      case UserActivityState.inCar:
        return 'In Auto';
      case UserActivityState.coMoving:
        final leader = (coTravelLeaderName ?? '').trim();
        return leader.isNotEmpty ? 'In movimento con $leader' : 'In movimento (condiviso)';
    }
  }

  String get gpsPowerStateLabel {
    if (isHighAccuracyGpsActive) {
      if (gpsWindowRemainingSec <= 0) return 'GPS alta precisione (radar ${geofenceRadiusMeters.round()}+${deltaGpsMeters}m)';
      final cycleText = _noStepGpsCycleCount > 0 ? 'conferma' : 'analisi';
      return 'GPS alta precisione ($cycleText ${gpsWindowRemainingSec}s)';
    }
    return 'GPS in risparmio';
  }

  String get statusMessage {
    final segments = <String>[gpsPowerStateLabel];
    final activelyOnFixedWifi = _nativeOnFixedWifi || isOnKnownPrivateWifi;
    if (!activelyOnFixedWifi) {
      final isAnchoredPlace = userActivityState == UserActivityState.atHome || userActivityState == UserActivityState.atWork;
      final stepText = isAnchoredPlace
          ? 'Passi: $anchoredPendingSteps/$nPassi'
          : 'Passi: $sessionSteps';
      segments.add('Vel: ${currentSpeedKmh.toStringAsFixed(1)} km/h | $stepText');
    }
    if (isCarParked) {
      final dist = distanceFromCarMeters != null ? ' (${distanceFromCarMeters!.round()}m)' : '';
      segments.add('Parcheggio attivo$dist');
    } else {
      segments.add('Nessun parcheggio attivo');
    }
    return segments.join(' • ');
  }

  int get estimatedMinutesToRelease {
    final d = distanceFromCarMeters ?? 0.0;
    return (d <= 3.0 ? 0 : (d / 75.0).ceil()) + 1;
  }

  SensorFusionEngine({
    required this.onCarParked,
    required this.onApproachingCar100m,
    required this.onCarReleased,
    this.onNativeParkingCleared,
    this.onManualReleaseConfirmed,
    this.onEtaUpdated,
    this.onAutoShareSkipped,
    this.onUnknownWifiDetected,
    this.onUnknownBluetoothDetected,
    this.onPromptAreYouInCar,
  }) {
    _autoReleaseManager = AutoReleaseManager(
      onTriggerAutoRelease: () async {
        await _triggerCarReleased();
      },
    );
  }

  List<String> _splitCsv(String? raw) {
    if (raw == null || raw.trim().isEmpty) return [];
    return raw.split(',').map((e) => e.replaceAll('"', '').trim()).where((e) => e.isNotEmpty).toList();
  }

  bool _csvContains(String? raw, String item) {
    final target = item.replaceAll('"', '').trim().toLowerCase();
    if (target.isEmpty) return false;
    return _splitCsv(raw).any((e) => e.toLowerCase() == target);
  }

  String _csvAdd(String? raw, String item) {
    final clean = item.replaceAll('"', '').trim();
    final list = _splitCsv(raw);
    if (clean.isNotEmpty && !list.any((e) => e.toLowerCase() == clean.toLowerCase())) {
      list.add(clean);
    }
    return list.join(',');
  }

  String _csvRemove(String? raw, String item) {
    final target = item.replaceAll('"', '').trim().toLowerCase();
    return _splitCsv(raw).where((e) => e.toLowerCase() != target).join(',');
  }

  bool get isOnKnownPrivateWifi {
    if (currentConnectedWifiSsid == null || currentConnectedWifiSsid!.isEmpty) return false;
    final clean = currentConnectedWifiSsid!.replaceAll('"', '').trim();
    return _csvContains(homeWifiSsid, clean) || _csvContains(workWifiSsid, clean);
  }

  UserActivityState _parseNativeState(String? code) {
    switch (code) {
      case 'atHome':
        return UserActivityState.atHome;
      case 'atWork':
        return UserActivityState.atWork;
      case 'moving':
        return UserActivityState.moving;
      case 'inCar':
        return UserActivityState.inCar;
      case 'coMoving':
        return UserActivityState.coMoving;
      case 'still':
      default:
        return UserActivityState.still;
    }
  }

  void setAppForegroundState(bool inForeground) {
    _isAppInForeground = inForeground;
    if (inForeground) {
      _startFallbackSyncTimer();
      requestImmediateRemoteSpotSync();
      syncFromNativeBackgroundService();
    } else {
      _nativeSyncFallbackTimer?.cancel();
      _nativeSyncFallbackTimer = null;
    }
  }

  void _startFallbackSyncTimer() {
    _nativeSyncFallbackTimer?.cancel();
    _nativeSyncFallbackTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_isAppInForeground) {
        syncFromNativeBackgroundService();
      }
    });
  }

  void _applyNativeSnapshotMap(Map<String, dynamic> snap) {
    final nativeHome = (snap['homeWifiSsid'] as String?)?.trim() ?? '';
    if (nativeHome.isNotEmpty && homeWifiSsid != nativeHome) {
      homeWifiSsid = nativeHome;
      SharedPreferences.getInstance().then((p) => p.setString('home_wifi_ssid', nativeHome));
    }
    final nativeWork = (snap['workWifiSsid'] as String?)?.trim() ?? '';
    if (nativeWork.isNotEmpty && workWifiSsid != nativeWork) {
      workWifiSsid = nativeWork;
      SharedPreferences.getInstance().then((p) => p.setString('work_wifi_ssid', nativeWork));
    }

    if (snap.containsKey('onFixedWifi')) {
      _nativeOnFixedWifi = snap['onFixedWifi'] == true;
    }
    final nativeConnectedWifi = (snap['connectedWifiSsid'] as String?)?.trim() ?? '';
    if (nativeConnectedWifi.isNotEmpty) {
      currentConnectedWifiSsid = nativeConnectedWifi;
    } else if (snap.containsKey('onFixedWifi') && !_nativeOnFixedWifi) {
      currentConnectedWifiSsid = null;
    }

    final nativeState = snap['userActivityState'] as String?;
    isHighAccuracyGpsActive = snap['gpsActive'] == true;
    gpsWindowRemainingSec = (snap['gpsRemainingSec'] as num?)?.toInt() ?? 0;
    _noStepGpsCycleCount = (snap['gpsCycle'] as num?)?.toInt() ?? 0;
    currentSpeedKmh = (snap['speedKmh'] as num?)?.toDouble() ?? 0.0;
    sessionSteps = (snap['sessionSteps'] as num?)?.toInt() ?? 0;
    anchoredPendingSteps = (snap['anchoredSteps'] as num?)?.toInt() ?? 0;
    // [DEPARTURE_SYNC_FIX_V1]
    if (snap['tGpsNoStepSec'] != null) tGpsNoStepSec = (snap['tGpsNoStepSec'] as num).toInt();
    if (snap['nPassi'] != null) nPassi = (snap['nPassi'] as num).toInt();
    if (snap['t0PassiSec'] != null) t0PassiSec = (snap['t0PassiSec'] as num).toInt();
    if (snap['geofenceRadiusM'] != null) geofenceRadiusMeters = (snap['geofenceRadiusM'] as num).toDouble();
    if (snap['deltaGpsM'] != null) deltaGpsMeters = (snap['deltaGpsM'] as num).toInt();
    if (snap['tGraziaMin'] != null) tGraziaMin = (snap['tGraziaMin'] as num).toInt();
    if (snap['tCountdownSec'] != null) {
      final newTc = (snap['tCountdownSec'] as num).toInt();
      if (tCountdownSec != newTc) {
        tCountdownSec = newTc;
        SharedPreferences.getInstance().then((p) => p.setInt('t_countdown_sec', newTc));
      }
    }
    if (snap['dtCountdownMin'] != null) {
      final newDt = (snap['dtCountdownMin'] as num).toInt();
      if (dtCountdownMin != newDt) {
        dtCountdownMin = newDt;
        SharedPreferences.getInstance().then((p) => p.setInt('dt_countdown_min', newDt));
      }
    }
    if (snap['dSgancioM'] != null) {
      final newDs = (snap['dSgancioM'] as num).toInt();
      if (dSgancioM != newDs) {
        dSgancioM = newDs;
        SharedPreferences.getInstance().then((p) => p.setInt('d_sgancio_m', newDs));
      }
    }
    if (snap.containsKey('coTravelLeaderName')) {
      final rl = (snap['coTravelLeaderName'] as String?)?.trim() ?? '';
      coTravelLeaderName = rl.isNotEmpty ? rl : null;
    }
    if (snap.containsKey('coTravelLeaderUserId')) {
      final ru = (snap['coTravelLeaderUserId'] as String?)?.trim() ?? '';
      coTravelLeaderUserId = ru.isNotEmpty ? ru : null;
    }
    if (snap['kRetroProiezioneParcheggio'] != null) {
      final newKr = (snap['kRetroProiezioneParcheggio'] as num).toDouble();
      if (kRetroProiezioneParcheggio != newKr) {
        kRetroProiezioneParcheggio = newKr;
        SharedPreferences.getInstance().then((p) => p.setDouble('k_retro_proiezione_parcheggio', newKr));
      }
    }
    if (snap['vMinRipartenzaKmh'] != null) {
      final newVm = (snap['vMinRipartenzaKmh'] as num).toDouble();
      if (vMinRipartenzaKmh != newVm) {
        vMinRipartenzaKmh = newVm;
        SharedPreferences.getInstance().then((p) => p.setDouble('v_min_ripartenza_kmh', newVm));
      }
    }
    if (snap['nMisureRipartenza'] != null) {
      final newNm = (snap['nMisureRipartenza'] as num).toInt();
      if (nMisureRipartenza != newNm) {
        nMisureRipartenza = newNm;
        SharedPreferences.getInstance().then((p) => p.setInt('n_misure_ripartenza', newNm));
      }
    }
    if (snap['dMinRipartenzaM'] != null) {
      final newDm = (snap['dMinRipartenzaM'] as num).toInt();
      if (dMinRipartenzaM != newDm) {
        dMinRipartenzaM = newDm;
        SharedPreferences.getInstance().then((p) => p.setInt('d_min_ripartenza_m', newDm));
      }
    }
    if (snap['rProssimitaStalloM'] != null) {
      final newRp = (snap['rProssimitaStalloM'] as num).toInt();
      if (rProssimitaStalloM != newRp) {
        rProssimitaStalloM = newRp;
        SharedPreferences.getInstance().then((p) => p.setInt('r_prossimita_stallo_m', newRp));
      }
    }
    if (snap['tImbarcoAutoSec'] != null) {
      final newTi = (snap['tImbarcoAutoSec'] as num).toInt();
      if (tImbarcoAutoSec != newTi) {
        tImbarcoAutoSec = newTi;
        SharedPreferences.getInstance().then((p) => p.setInt('t_imbarco_auto_sec', newTi));
      }
    }
    if (snap['autoReleaseDelaySec'] != null) {
      final newAr = (snap['autoReleaseDelaySec'] as num).toInt();
      SharedPreferences.getInstance().then((p) => p.setInt('auto_release_delay_s', newAr));
    }
    if (snap['notifDepartureTitle'] is String && (snap['notifDepartureTitle'] as String).trim().isNotEmpty) {
      departureCountdownTitle = (snap['notifDepartureTitle'] as String).trim();
    }
    if (snap['notifDepartureBody'] is String && (snap['notifDepartureBody'] as String).trim().isNotEmpty) {
      departureCountdownBody = (snap['notifDepartureBody'] as String).trim();
    }
    if (snap['notifReleaseTitle'] is String && (snap['notifReleaseTitle'] as String).trim().isNotEmpty) {
      releasePromptTitle = (snap['notifReleaseTitle'] as String).trim();
    }
    if (snap['notifReleaseBody'] is String && (snap['notifReleaseBody'] as String).trim().isNotEmpty) {
      releasePromptBody = (snap['notifReleaseBody'] as String).trim();
    }
    nativeGraceRearmActive = snap['graceRearmActive'] == true;
    if (snap['isCharging'] != null) isDeviceCharging = snap['isCharging'] == true;
    departureCountdownActive = snap['departureCountdownActive'] == true;
    departureCountdownSec = (snap['departureCountdownSec'] as num?)?.toInt() ?? 0;
    departureTriggerSource = (snap['departureTriggerSource'] as String?) ?? '';
    departurePromptMode = (snap['departurePromptMode'] as String?) ?? 'L3_COUNTDOWN';
    final nativeDist = (snap['distanceFromCarM'] as num?)?.toDouble();
    if (nativeDist != null) distanceFromCarMeters = nativeDist;
    else if (snap['hasParked'] == false) distanceFromCarMeters = null;
    final uLat = (snap['userLat'] as num?)?.toDouble();
    final uLon = (snap['userLon'] as num?)?.toDouble();
    if (uLat != null && uLon != null) { currentUserLat = uLat; currentUserLon = uLon; }
    if (snap['carBtConnected'] != null) {
      isCarBtConnected = snap['carBtConnected'] == true;
    }

    if (_nativeOnFixedWifi && isOnKnownPrivateWifi) {
      final clean = currentConnectedWifiSsid!.replaceAll('"', '').trim();
      final isHome = _csvContains(homeWifiSsid, clean);
      userActivityState = isHome ? UserActivityState.atHome : UserActivityState.atWork;
      isHighAccuracyGpsActive = false;
      gpsWindowRemainingSec = 0;
    } else if (nativeState != null) {
      userActivityState = _parseNativeState(nativeState);
    }

    if (snap['accountDeletedRemotely'] == true && UserIdentity.currentUserId.isNotEmpty) {
      unawaited(UserIdentity.handleRemoteAccountDeleted(UserIdentity.currentUserId));
    }
    _nativeHasPendingParkS1 = snap['pendingParkUploadS1'] == true;
    _nativeLastLocalParkP1Ms = (snap['lastLocalParkP1Ms'] as num?)?.toInt() ?? 0;
    nativeActiveTargetSlot = ((snap['activeTargetVehicleSlot'] as num?)?.toInt() == 2) ? 2 : 1;
    if (snap.containsKey('hasSecondaryCarConfigured')) {
      hasSecondaryCarConfigured = snap['hasSecondaryCarConfigured'] == true;
      if (!hasSecondaryCarConfigured && simulationTargetSlot != 1) {
        simulationTargetSlot = 1;
      }
    }
    final bool remoteOverrideActive = !hasRecentPendingLocalPark &&
        (DateTime.now().millisecondsSinceEpoch < _remoteSpotOverrideUntilMs);

    if (snap.containsKey('hasParkedP2') && !remoteOverrideActive) {
      final hasP2 = snap['hasParkedP2'] == true;
      p2HiddenByPrivacy = snap['p2HiddenByPrivacy'] == true;
      isP2LeavingSoon = snap['p2LeavingSoon'] == true;
      final lbl1 = (snap['primaryCarLabel'] as String?)?.trim();
      final lbl2 = (snap['secondaryCarLabel'] as String?)?.trim();
      if (lbl1 != null && lbl1.isNotEmpty) primaryCarLabel = lbl1;
      if (lbl2 != null && lbl2.isNotEmpty) secondaryCarLabel = lbl2;
      if (hasP2) {
        final newLat2 = (snap['parkedLatP2'] as num?)?.toDouble();
        final newLon2 = (snap['parkedLonP2'] as num?)?.toDouble();
        if (newLat2 != null && newLon2 != null && (parkedLatP2 != newLat2 || parkedLonP2 != newLon2)) {
          parkedLatP2 = newLat2;
          parkedLonP2 = newLon2;
          SharedPreferences.getInstance().then((p) {
            p.setDouble('parked_lat_p2', newLat2);
            p.setDouble('parked_lon_p2', newLon2);
            p.setBool('p2_hidden_by_privacy', p2HiddenByPrivacy);
          });
        }
      } else if (parkedLatP2 != null || parkedLonP2 != null) {
        parkedLatP2 = null;
        parkedLonP2 = null;
        SharedPreferences.getInstance().then((p) {
          p.remove('parked_lat_p2');
          p.remove('parked_lon_p2');
          p.setBool('p2_hidden_by_privacy', p2HiddenByPrivacy);
        });
      }
    }

    final declSlot = (snap['declaredLeavingSlot'] as num?)?.toInt() ?? 0;
    if (!remoteOverrideActive) {
      if (declSlot == 1 || declSlot == 2) {
        manualReleaseSlot = declSlot;
        if (declSlot == 2 && (isP2LeavingSoon || snap['isLeavingSoon'] == true)) {
          activeCarSlot = 2;
        } else if (declSlot == 1 && snap['isLeavingSoon'] == true) {
          activeCarSlot = 1;
        }
      } else if (snap['isLeavingSoon'] != true && !isP2LeavingSoon && canResetExpiredLeavingSoon) {
        manualReleaseSlot = 1;
        if (isCarParked || !isP2CarParked) activeCarSlot = 1;
      }
    }
    if (snap['hasParked'] == true) {
      final p2RelMs = (snap['lastNativeServerReleaseMs'] as num?)?.toInt() ?? 0;
      if (p2RelMs > 0 && p2RelMs != _lastHandledNativeReleaseMs) {
        _lastHandledNativeReleaseMs = p2RelMs;
        if (manualReleaseSlot == 2) {
          _manualReleaseConfirmed = false;
          isP2LeavingSoon = false;
          manualReleaseSlot = 1;
          activeCarSlot = 1;
        }
        if (onNativeParkingCleared != null) {
          unawaited(onNativeParkingCleared!(isNativeAutoRelease: true));
        }
      }
    }

    final hasParked = snap['hasParked'] == true;
    if (remoteOverrideActive) {
      // Mantiene le coordinate appena sincronizzate da remoto mentre Kotlin completa il riallineamento
    } else if (hasParked) {
      final newLat = (snap['parkedLat'] as num?)?.toDouble();
      final newLon = (snap['parkedLon'] as num?)?.toDouble();
      final changedCoords = newLat != null && newLon != null && (parkedLat != newLat || parkedLon != newLon);
      parkedLat = newLat ?? parkedLat;
      parkedLon = newLon ?? parkedLon;
      if (changedCoords) {
        SharedPreferences.getInstance().then((p) {
          p.setDouble('parked_lat', newLat);
          p.setDouble('parked_lon', newLon);
        });
      }
      final bool nativeP2Leaving = isP2LeavingSoon || (snap['isLeavingSoon'] == true && manualReleaseSlot == 2);
      final bool nativeP1Leaving = snap['isLeavingSoon'] == true && manualReleaseSlot != 2;
      if (nativeP1Leaving) {
        _manualReleaseConfirmed = true;
        manualReleaseSlot = 1;
        currentState = VehicleState.leavingSoon;
      } else if (nativeP2Leaving) {
        _manualReleaseConfirmed = true;
        manualReleaseSlot = 2;
        isP2LeavingSoon = true;
        currentState = VehicleState.parked;
      } else if (canResetExpiredLeavingSoon) {
        _manualReleaseConfirmed = false;
        currentState = VehicleState.parked;
      } else if (currentState != VehicleState.leavingSoon) {
        currentState = VehicleState.parked;
      }
    } else if (snap.containsKey('hasParked')) {
      final nativeRelMs = (snap['lastNativeServerReleaseMs'] as num?)?.toInt() ?? 0;
      final isNewNativeAutoRel = nativeRelMs > 0 && nativeRelMs != _lastHandledNativeReleaseMs;
      if (nativeRelMs > 0) _lastHandledNativeReleaseMs = nativeRelMs;

      final keepP2Leaving = manualReleaseSlot == 2 && (isP2LeavingSoon || snap['isLeavingSoon'] == true);
      final hadLocalParked = parkedLat != null || parkedLon != null || (_manualReleaseConfirmed && !keepP2Leaving);
      parkedLat = null;
      parkedLon = null;
      if (!keepP2Leaving) distanceFromCarMeters = null;
      _manualReleaseConfirmed = keepP2Leaving;
      if (hadLocalParked) {
        SharedPreferences.getInstance().then((p) {
          p.remove('parked_lat');
          p.remove('parked_lon');
        });
      }
      if (!keepP2Leaving && (hadLocalParked || isNewNativeAutoRel || currentState == VehicleState.parked || currentState == VehicleState.leavingSoon)) {
        currentState = isOnKnownPrivateWifi ? VehicleState.stayAtHome : VehicleState.driving;
        if (onNativeParkingCleared != null) {
          unawaited(onNativeParkingCleared!(isNativeAutoRelease: isNewNativeAutoRel));
        }
      }
    }

    final pendingInCar = snap['promptInCar'] == true;
    if (pendingInCar && !_inCarPromptDeliveredInUi) {
      _inCarPromptDeliveredInUi = true;
      _bgServiceChannel.invokeMethod('syncConfigToNative', {'clearPromptInCar': true});
      onPromptAreYouInCar?.call();
    } else if (!pendingInCar) {
      _inCarPromptDeliveredInUi = false;
    }

    _isScheduledWindowPinActive = snap['isScheduledWindowPinActive'] == true;
    _isScheduledWindowPinConfirmed = snap['isScheduledWindowPinConfirmed'] != false;
    final hasSchedActive = (snap['schedActiveReleaseId']?.toString() ?? '').isNotEmpty ||
        snap['hasScheduledImminent'] == true ||
        _isScheduledWindowPinActive;
    final pendingRelease = snap['promptRelease'] == true && !hasSchedActive;
    if (pendingRelease && !_releasePromptDeliveredInUi) {
      _releasePromptDeliveredInUi = true;
      _bgServiceChannel.invokeMethod('syncConfigToNative', {'clearPromptRelease': true});
      onApproachingCar100m(estimatedMinutesToRelease);
    } else if (!pendingRelease) {
      _releasePromptDeliveredInUi = false;
    }
  }

  Future<void> _pushConfigToNative({
    String? forceUserState,
    bool isSimulation = false,
    bool skipRemoteSync = false,
    bool clearParking = false,
    int? vehicleSlot,
    double? simLat,
    double? simLon,
    bool simulateApproach = false,
    double? simulateDistanceM,
  }) async {
    try {
      final int effSlot = vehicleSlot == 2 ? 2 : 1;
      final double? latToSend = simLat ?? (effSlot == 2 ? parkedLatP2 : parkedLat);
      final double? lonToSend = simLon ?? (effSlot == 2 ? parkedLonP2 : parkedLon);
      final rawRes = await _bgServiceChannel.invokeMethod('syncConfigToNative', {
        if (UserIdentity.currentUserId.isNotEmpty) 'userId': UserIdentity.currentUserId,
        'homeWifiSsid': homeWifiSsid ?? '',
        'workWifiSsid': workWifiSsid ?? '',
        'uiDetectedWifiSsid': currentConnectedWifiSsid ?? '',
        'carBtMac': targetCarBluetoothMac ?? '',
        'autoShareEnabled': autoShareEnabled,
        'userLevel': userLevel,
        'ignoredWifis': _ignoredWifis,
        if (vehicleSlot != null) 'vehicleSlot': effSlot,
        // [CARBON_AUDIT_FIX_V3] Allinea slot P1/P2 tra Dart, Kotlin e Backend
        if (clearParking) 'clearParking': true,
        if (!clearParking && isSimulation && latToSend != null && lonToSend != null) 'parkedLat': latToSend,
        if (!clearParking && isSimulation && latToSend != null && lonToSend != null) 'parkedLon': lonToSend,
        if (isSimulation) 'isSimulation': true,
        if (simulateApproach) 'simulateApproach': true,
        if (simulateDistanceM != null) 'simulateDistanceM': simulateDistanceM,
        if (!isSimulation && !skipRemoteSync && !simulateApproach) 'syncRemoteSpot': true,
        if (forceUserState != null) 'forceUserState': forceUserState,
      });
      if (rawRes is Map) {
        _applyNativeSnapshotMap(Map<String, dynamic>.from(rawRes));
      }
    } catch (_) {}
  }

  Future<void> syncFromNativeBackgroundService() async {
    try {
      await _checkCurrentWifi(promptIfUnknown: false);
      final rawSnap = await _bgServiceChannel.invokeMethod('getNativeStateSnapshot');
      if (rawSnap is Map) {
        _applyNativeSnapshotMap(Map<String, dynamic>.from(rawSnap));
      } else if (isOnKnownPrivateWifi) {
        final clean = currentConnectedWifiSsid!.replaceAll('"', '').trim();
        final isWork = workWifiSsid != null && workWifiSsid!.isNotEmpty && clean.toLowerCase() == workWifiSsid!.toLowerCase();
        userActivityState = isWork ? UserActivityState.atWork : UserActivityState.atHome;
        isHighAccuracyGpsActive = false;
        gpsWindowRemainingSec = 0;
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> initialize() async {
    _bgServiceChannel.setMethodCallHandler((call) async {
      if (call.method == 'onNativeStateUpdated') {
        if (call.arguments is Map) {
          _applyNativeSnapshotMap(Map<String, dynamic>.from(call.arguments as Map));
          notifyListeners();
        } else {
          await syncFromNativeBackgroundService();
        }
      }
    });

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      parkedLat = prefs.getDouble('parked_lat');
      parkedLon = prefs.getDouble('parked_lon');
      parkedLatP2 = prefs.getDouble('parked_lat_p2');
      parkedLonP2 = prefs.getDouble('parked_lon_p2');
      p2HiddenByPrivacy = prefs.getBool('p2_hidden_by_privacy') ?? false;
      primaryCarLabel = prefs.getString('car_p1_label') ?? 'Auto 1 (P1)';
      secondaryCarLabel = prefs.getString('car_p2_label') ?? 'Auto 2 (P2)';
      userLevel = (prefs.getInt('user_level') ?? 3).clamp(1, 3);
      autoShareEnabled = prefs.getBool('auto_share_enabled') ?? (userLevel == 3);
      final p1Macs = [prefs.getString('car_bt_mac'), prefs.getString('car_bt_mac_p1')].whereType<String>().map((s) => s.trim()).where((s) => s.isNotEmpty).join(',');
      targetCarBluetoothMac = p1Macs.isEmpty ? null : p1Macs;
      final p2Macs = (prefs.getString('car_bt_mac_p2') ?? '').trim();
      secondaryCarBluetoothMac = p2Macs.isEmpty ? null : p2Macs;
      targetCarBluetoothName = prefs.getString('car_bt_name');
      final savedHome = prefs.getString('home_wifi_ssid');
      if (savedHome != null && savedHome.isNotEmpty) homeWifiSsid = savedHome;
      final savedWork = prefs.getString('work_wifi_ssid');
      if (savedWork != null && savedWork.isNotEmpty) workWifiSsid = savedWork;
      tGpsNoStepSec = (prefs.getInt('tgps_senzapasso_sec') ?? 30).clamp(10, 180);
      nPassi = (prefs.getInt('n_passi') ?? 50).clamp(5, 500);
      t0PassiSec = (prefs.getInt('t0_passi_sec') ?? 30).clamp(5, 300);
      geofenceRadiusMeters = (prefs.getInt('geofence_radius_m') ?? 100).toDouble();
      deltaGpsMeters = (prefs.getInt('delta_gps_m') ?? 150).clamp(50, 500);
      tGraziaMin = (prefs.getInt('t_grazia_min') ?? 5).clamp(1, 60);
      tCountdownSec = (prefs.getInt('t_countdown_sec') ?? 30).clamp(5, 120);
      dtCountdownMin = (prefs.getInt('dt_countdown_min') ?? 5).clamp(1, 60);
      dSgancioM = (prefs.getInt('d_sgancio_m') ?? 80).clamp(40, 300);
      kRetroProiezioneParcheggio = (prefs.getDouble('k_retro_proiezione_parcheggio') ?? 1.0).clamp(0.0, 2.5);
      _ignoredWifis = prefs.getStringList('ignored_wifis') ?? [];
      _ignoredBtMacs = prefs.getStringList('ignored_bt_macs') ?? [];
      if (parkedLat != null && parkedLon != null) currentState = VehicleState.parked;
    } catch (_) {}

    _setupClassicBluetoothListener();
    _startBleBluetoothMonitor();
    _startWifiMonitor();
    _startFallbackSyncTimer();

    for (final perm in [
      Permission.locationWhenInUse,
      Permission.activityRecognition,
      Permission.bluetoothConnect,
      Permission.notification,
    ]) {
      try {
        await perm.request();
      } catch (_) {}
    }

    try {
      await _bgServiceChannel.invokeMethod('startMonitorService');
    } catch (_) {}

    await _checkCurrentWifi(promptIfUnknown: true);
    await syncFromNativeBackgroundService();
    await _pushConfigToNative();

    if (!initialPermissionsCompleter.isCompleted) {
      initialPermissionsCompleter.complete();
    }
    notifyListeners();
  }

  Future<void> reloadUserPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    userLevel = (prefs.getInt('user_level') ?? 3).clamp(1, 3);
    autoShareEnabled = prefs.getBool('auto_share_enabled') ?? (userLevel == 3);
    _autoShareSkippedNotified = false;
    final mergedP1Bt = [prefs.getString('car_bt_mac'), prefs.getString('car_bt_mac_p1')].whereType<String>().map((s) => s.trim().toUpperCase()).where((s) => s.isNotEmpty).join(',');
    targetCarBluetoothMac = mergedP1Bt.isEmpty ? null : mergedP1Bt;
    final p2Bt = (prefs.getString('car_bt_mac_p2') ?? '').trim().toUpperCase();
    secondaryCarBluetoothMac = p2Bt.isEmpty ? null : p2Bt;
    final homeWifi = prefs.getString('home_wifi_ssid');
    if (homeWifi != null && homeWifi.isNotEmpty) homeWifiSsid = homeWifi;
    final workWifi = prefs.getString('work_wifi_ssid');
    if (workWifi != null && workWifi.isNotEmpty) workWifiSsid = workWifi;
    tGpsNoStepSec = (prefs.getInt('tgps_senzapasso_sec') ?? 30).clamp(10, 180);
    nPassi = (prefs.getInt('n_passi') ?? 50).clamp(5, 500);
    t0PassiSec = (prefs.getInt('t0_passi_sec') ?? 30).clamp(5, 300);
    geofenceRadiusMeters = (prefs.getInt('geofence_radius_m') ?? 100).toDouble();
    deltaGpsMeters = (prefs.getInt('delta_gps_m') ?? 150).clamp(50, 500);
    tGraziaMin = (prefs.getInt('t_grazia_min') ?? 5).clamp(1, 60);
    tCountdownSec = (prefs.getInt('t_countdown_sec') ?? 30).clamp(5, 120);
    dtCountdownMin = (prefs.getInt('dt_countdown_min') ?? 5).clamp(1, 60);
    dSgancioM = (prefs.getInt('d_sgancio_m') ?? 80).clamp(40, 300);
    kRetroProiezioneParcheggio = (prefs.getDouble('k_retro_proiezione_parcheggio') ?? 1.0).clamp(0.0, 2.5);
    await _pushConfigToNative();
    await syncFromNativeBackgroundService();
  }

  Future<void> detachCoTravelManually() async {
    try { await _bgServiceChannel.invokeMethod('detachCoTravel'); } catch (_) {}
    coTravelLeaderName = null;
    coTravelLeaderUserId = null;
    if (userActivityState == UserActivityState.coMoving) userActivityState = UserActivityState.still;
    notifyListeners();
    await syncFromNativeBackgroundService();
  }

  Future<void> confirmUserInCarFromPrompt() async {
    userActivityState = UserActivityState.inCar;
    isHighAccuracyGpsActive = false;
    try {
      await _bgServiceChannel.invokeMethod('confirmInCar');
      await _pushConfigToNative(forceUserState: 'inCar');
    } catch (_) {}
    notifyListeners();
  }

  Future<void> dismissUserInCarPrompt() async {
    try {
      await _bgServiceChannel.invokeMethod('denyInCar');
    } catch (_) {}
  }

  Future<void> confirmParkingLeftFromPrompt() async {
    final hadParking = hasAnyCarParked || _manualReleaseConfirmed || currentState == VehicleState.leavingSoon || isP2LeavingSoon;
    userActivityState = UserActivityState.inCar;
    isHighAccuracyGpsActive = false;
    if (hadParking) {
      await _triggerCarReleased(forceUserState: 'inCar', slot: releasingOrActiveCarSlot);
    } else {
      await confirmUserInCarFromPrompt();
    }
  }

  Future<void> confirmManualReleaseIntent([int? slotOverride]) => confirmManualRelease(null, slotOverride);

  Future<void> confirmManualRelease([int? customMinutes, int? slotOverride]) async {
    _autoReleaseManager.cancelCountdown();
    final int targetSlot;
    if (slotOverride == 2 && isP2CarParked) {
      targetSlot = 2;
    } else if (slotOverride == 1 && isCarParked) {
      targetSlot = 1;
    } else if (nativeActiveTargetSlot == 2 && isP2CarParked) {
      targetSlot = 2;
    } else if (!isCarParked && isP2CarParked) {
      targetSlot = 2;
    } else {
      targetSlot = 1;
    }
    activeCarSlot = targetSlot;
    manualReleaseSlot = targetSlot;
    _manualReleaseConfirmed = true;
    _lastLocalReleaseConfirmMs = DateTime.now().millisecondsSinceEpoch;
    if (targetSlot == 2) {
      isP2LeavingSoon = true;
      currentState = isCarParked ? VehicleState.parked : VehicleState.leavingSoon;
    } else {
      isP2LeavingSoon = false;
      currentState = VehicleState.leavingSoon;
    }
    final int eta = customMinutes ?? estimatedMinutesForSlot(targetSlot);
    try {
      await _bgServiceChannel.invokeMethod('syncConfigToNative', {
        'confirmLeavingSoon': true,
        'manualReleaseConfirmed': true,
        'vehicleSlot': manualReleaseSlot,
        'etaMinutes': eta,
      });
    } catch (_) {}
    if (onManualReleaseConfirmed != null) await onManualReleaseConfirmed!(eta);
    notifyListeners();
  }

  Future<void> cancelManualReleaseLocal() async {
    _manualReleaseConfirmed = false;
    isP2LeavingSoon = false;
    manualReleaseSlot = 1;
    if (isCarParked || !isP2CarParked) activeCarSlot = 1;
    _isScheduledWindowPinActive = false;
    _isScheduledWindowPinConfirmed = false;
    currentState = isCarParked ? VehicleState.parked : VehicleState.driving;
    try {
      await _bgServiceChannel.invokeMethod('syncConfigToNative', {
        'cancelLeavingSoon': true,
      });
    } catch (_) {}
    notifyListeners();
  }

  Future<void> denyDepartureCountdown() async {
    departureCountdownActive = false;
    departureCountdownSec = 0;
    notifyListeners();
    try {
      await _bgServiceChannel.invokeMethod('denyInCar');
    } catch (_) {}
    await syncFromNativeBackgroundService();
    notifyListeners();
  }

  void cancelAutoRelease() {
    _autoReleaseManager.cancelCountdown();
    _bgServiceChannel.invokeMethod('syncConfigToNative', {'dismissReleaseNotif': true});
    notifyListeners();
  }

  void silenceReleaseAlarmOnly() {
    _bgServiceChannel.invokeMethod('syncConfigToNative', {'silenceReleaseAlarm': true});
  }

  void resetExpiredReleaseConfirmation() {
    _lastLocalReleaseConfirmMs = 0;
    _remoteSpotOverrideUntilMs = 0;
    _manualReleaseConfirmed = false;
    isP2LeavingSoon = false;
    manualReleaseSlot = 1;
    _isScheduledWindowPinActive = false;
    _isScheduledWindowPinConfirmed = false;
    currentState = isCarParked ? VehicleState.parked : VehicleState.driving;
    try {
      _bgServiceChannel.invokeMethod('syncConfigToNative', {
        'cancelLeavingSoon': true,
      });
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setCarBluetoothDevice(String mac, String name) async {
    final upper = mac.trim().toUpperCase();
    targetCarBluetoothMac = _csvAdd(targetCarBluetoothMac, upper);
    targetCarBluetoothName = name;
    _ignoredBtMacs.removeWhere((m) => m.toUpperCase() == upper);
    isCarBtConnected = true;
    userActivityState = UserActivityState.inCar;
    isHighAccuracyGpsActive = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('car_bt_mac', targetCarBluetoothMac!);
    await prefs.setString('car_bt_name', name);
    await prefs.setStringList('ignored_bt_macs', _ignoredBtMacs);
    try {
      final rawMap = prefs.getString('car_bt_names_json');
      final Map<String, dynamic> names = rawMap != null ? Map<String, dynamic>.from(json.decode(rawMap)) : {};
      if (name.trim().isNotEmpty) names[upper] = name.trim();
      await prefs.setString('car_bt_names_json', json.encode(names));
    } catch (_) {}
    try {
      final rawRes = await _bgServiceChannel.invokeMethod('syncConfigToNative', {
        'carBtMac': targetCarBluetoothMac ?? '',
        'triggerCarBtConnected': true,
      });
      if (rawRes is Map) {
        _applyNativeSnapshotMap(Map<String, dynamic>.from(rawRes));
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> ignoreBluetoothDevice(String mac) async {
    final upper = mac.toUpperCase();
    if (!_ignoredBtMacs.contains(upper)) {
      _ignoredBtMacs.add(upper);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('ignored_bt_macs', _ignoredBtMacs);
    }
  }

  Future<void> saveWifiAsHome(String ssid) async {
    final clean = ssid.replaceAll('"', '').trim();
    homeWifiSsid = _csvAdd(homeWifiSsid, clean);
    final updatedWork = _csvRemove(workWifiSsid, clean);
    workWifiSsid = updatedWork.isEmpty ? null : updatedWork;
    _ignoredWifis.removeWhere((w) => w.toLowerCase() == clean.toLowerCase());
    currentConnectedWifiSsid = clean;
    _nativeOnFixedWifi = true;
    userActivityState = UserActivityState.atHome;
    isHighAccuracyGpsActive = false;
    gpsWindowRemainingSec = 0;
    _pendingWifiConfirmationSsid = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('home_wifi_ssid', homeWifiSsid!);
    if (workWifiSsid == null) { await prefs.remove('work_wifi_ssid'); } else { await prefs.setString('work_wifi_ssid', workWifiSsid!); }
    await prefs.setStringList('ignored_wifis', _ignoredWifis);
    await _bgServiceChannel.invokeMethod('syncConfigToNative', {
      'homeWifiSsid': homeWifiSsid ?? '',
      'workWifiSsid': workWifiSsid ?? '',
      'ignoredWifis': _ignoredWifis,
      if (workWifiSsid == null) 'clearWorkWifi': true,
      'forceUserState': 'atHome',
    });
    await syncFromNativeBackgroundService();
    notifyListeners();
  }

  Future<void> saveWifiAsWork(String ssid) async {
    final clean = ssid.replaceAll('"', '').trim();
    workWifiSsid = _csvAdd(workWifiSsid, clean);
    final updatedHome = _csvRemove(homeWifiSsid, clean);
    homeWifiSsid = updatedHome.isEmpty ? null : updatedHome;
    _ignoredWifis.removeWhere((w) => w.toLowerCase() == clean.toLowerCase());
    currentConnectedWifiSsid = clean;
    _nativeOnFixedWifi = true;
    userActivityState = UserActivityState.atWork;
    isHighAccuracyGpsActive = false;
    gpsWindowRemainingSec = 0;
    _pendingWifiConfirmationSsid = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('work_wifi_ssid', workWifiSsid!);
    if (homeWifiSsid == null) { await prefs.remove('home_wifi_ssid'); } else { await prefs.setString('home_wifi_ssid', homeWifiSsid!); }
    await prefs.setStringList('ignored_wifis', _ignoredWifis);
    await _bgServiceChannel.invokeMethod('syncConfigToNative', {
      'workWifiSsid': workWifiSsid ?? '',
      'homeWifiSsid': homeWifiSsid ?? '',
      'ignoredWifis': _ignoredWifis,
      if (homeWifiSsid == null) 'clearHomeWifi': true,
      'forceUserState': 'atWork',
    });
    await syncFromNativeBackgroundService();
    notifyListeners();
  }

  Future<void> ignoreWifi(String ssid) async {
    final clean = ssid.replaceAll('"', '').trim();
    if (clean.isEmpty) return;
    if (!_ignoredWifis.any((w) => w.toLowerCase() == clean.toLowerCase())) {
      _ignoredWifis.add(clean);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('ignored_wifis', _ignoredWifis);
      _pendingWifiConfirmationSsid = null;
      try {
        await _bgServiceChannel.invokeMethod('syncConfigToNative', {'ignoredWifis': _ignoredWifis});
      } catch (_) {}
    }
  }

  void _setupClassicBluetoothListener() {
    _classicBtChannel.setMethodCallHandler((call) async {
      if (call.method == 'onBluetoothDeviceChanged') {
        final args = Map<String, dynamic>.from(call.arguments ?? {});
        final mac = (args['mac'] as String?)?.toUpperCase() ?? '';
        final name = (args['name'] as String?) ?? 'Dispositivo BT';
        final connected = args['connected'] == true;
        final allBt = _allMonitoredCarBtMacs;
        if (allBt.isNotEmpty && _csvContains(allBt, mac)) {
          isCarBtConnected = connected;
          await syncFromNativeBackgroundService();
          notifyListeners();
        } else if (connected && mac.isNotEmpty && !_ignoredBtMacs.contains(mac) && _lastPromptedBtMac != mac) {
          _lastPromptedBtMac = mac;
          onUnknownBluetoothDetected?.call(mac, name);
        }
      }
    });
  }

  Future<void> _checkCurrentWifi({bool promptIfUnknown = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final savedHome = prefs.getString('home_wifi_ssid');
      if (savedHome != null && savedHome.isNotEmpty) homeWifiSsid = savedHome;
      final savedWork = prefs.getString('work_wifi_ssid');
      if (savedWork != null && savedWork.isNotEmpty) workWifiSsid = savedWork;

      final info = NetworkInfo();
      final ssid = await info.getWifiName();
      if (ssid != null && ssid.isNotEmpty && ssid != '<unknown ssid>') {
        final clean = ssid.replaceAll('"', '').trim();
        final changed = currentConnectedWifiSsid != clean;
        currentConnectedWifiSsid = clean;
        if (changed) {
          await _bgServiceChannel.invokeMethod('syncConfigToNative', {'uiDetectedWifiSsid': clean});
        }
        if (isOnKnownPrivateWifi) {
          _pendingWifiConfirmationSsid = null;
          _autoReleaseManager.cancelCountdown();
        } else if (promptIfUnknown && !_ignoredWifis.contains(clean) && _lastPromptedWifi != clean) {
          _lastPromptedWifi = clean;
          _pendingWifiConfirmationSsid = clean;
          onUnknownWifiDetected?.call(clean);
        }
      } else {
        final results = await Connectivity().checkConnectivity();
        if (!results.contains(ConnectivityResult.wifi)) {
          currentConnectedWifiSsid = null;
          _pendingWifiConfirmationSsid = null;
        }
      }
    } catch (_) {}
  }

  void _startWifiMonitor() {
    _connectivitySub?.cancel();
    _connectivitySub = Connectivity().onConnectivityChanged.listen((_) async {
      await _checkCurrentWifi(promptIfUnknown: true);
      await _pushConfigToNative();
      await syncFromNativeBackgroundService();
    });
  }

  // [BLE_COUNTDOWN_FIX_V1]
  void _startBleBluetoothMonitor() {
    _btCheckTimer?.cancel();
    _btCheckTimer = Timer.periodic(const Duration(seconds: 12), (_) async {
      try {
        final connected = FlutterBluePlus.connectedDevices;
        final allBt = _allMonitoredCarBtMacs;
        if (allBt.isNotEmpty) {
          String? matchedBleMac;
          for (final d in connected) {
            final dMac = d.remoteId.str;
            if (_csvContains(allBt, dMac)) {
              matchedBleMac = dMac.toUpperCase();
              break;
            }
          }
          final found = matchedBleMac != null;
          if (matchedBleMac != null && !_wasBleCarConnected) {
            _wasBleCarConnected = true;
            isCarBtConnected = true;
            final rawRes = await _bgServiceChannel.invokeMethod('syncConfigToNative', {
              'connectedCarBtMac': matchedBleMac,
              'triggerCarBtConnected': true,
            });
            if (rawRes is Map) {
              _applyNativeSnapshotMap(Map<String, dynamic>.from(rawRes));
            }
            notifyListeners();
          } else if (!found && _wasBleCarConnected) {
            _wasBleCarConnected = false;
            isCarBtConnected = false;
            final rawRes = await _bgServiceChannel.invokeMethod('syncConfigToNative', {
              'triggerCarBtDisconnected': true,
            });
            if (rawRes is Map) {
              _applyNativeSnapshotMap(Map<String, dynamic>.from(rawRes));
            }
            notifyListeners();
          }
        }
      } catch (_) {}
    });
  }

  Future<void> _recordParkingSpot(String method, {int slot = 1}) async {
    if (!autoShareEnabled) {
      if (!_autoShareSkippedNotified) {
        _autoShareSkippedNotified = true;
        onAutoShareSkipped?.call('Condivisione automatica disattivata');
      }
      return;
    }
    if (isOnKnownPrivateWifi && method != 'SIMULATION') return;
    final int effSlot = (slot == 2 && hasSecondaryCarConfigured) ? 2 : 1;
    if (currentUserLat == null || currentUserLon == null) {
      try {
        final pos = (method == 'SIMULATION' || isOnKnownPrivateWifi)
            ? (await Geolocator.getLastKnownPosition() ??
                await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.low)
                    .timeout(const Duration(seconds: 2)))
            : await Geolocator.getCurrentPosition()
                .timeout(const Duration(seconds: 4));
        currentUserLat = pos.latitude;
        currentUserLon = pos.longitude;
      } catch (_) {
        currentUserLat ??= 40.8518;
        currentUserLon ??= 14.2681;
      }
    }
    final double targetLat = currentUserLat!;
    final double targetLon = currentUserLon!;
    final prefs = await SharedPreferences.getInstance();
    if (effSlot == 2) {
      parkedLatP2 = targetLat;
      parkedLonP2 = targetLon;
      p2HiddenByPrivacy = false;
      isP2LeavingSoon = false;
      if (_manualReleaseConfirmed && manualReleaseSlot == 2) {
        _manualReleaseConfirmed = false;
        manualReleaseSlot = 1;
      }
      await prefs.setDouble('parked_lat_p2', targetLat);
      await prefs.setDouble('parked_lon_p2', targetLon);
      await prefs.setBool('p2_hidden_by_privacy', false);
    } else {
      parkedLat = targetLat;
      parkedLon = targetLon;
      currentState = VehicleState.parked;
      if (_manualReleaseConfirmed && manualReleaseSlot == 1) {
        _manualReleaseConfirmed = false;
      }
      await prefs.setDouble('parked_lat', targetLat);
      await prefs.setDouble('parked_lon', targetLon);
    }
    activeCarSlot = effSlot;
    nativeActiveTargetSlot = effSlot;
    distanceFromCarMeters = 0.0;
    _releasePromptDeliveredInUi = false;
    await _pushConfigToNative(
      isSimulation: method == 'SIMULATION',
      vehicleSlot: effSlot,
      simLat: targetLat,
      simLon: targetLon,
    );
    notifyListeners();
    if (userLevel != 1 || method == 'SIMULATION') {
      await onCarParked(targetLat, targetLon, method, vehicleSlot: effSlot);
    }
    notifyListeners();
  }

  Future<void> _triggerCarReleased({String? forceUserState, int? slot}) async {
    _autoReleaseManager.cancelCountdown();
    final bool hadManualConfirm = _manualReleaseConfirmed;
    final int prevDeclaredSlot = manualReleaseSlot;
    final int effSlot = (slot == 1 || slot == 2) ? slot! : releasingOrActiveCarSlot;
    final bool otherSlotHasSpot = effSlot == 2 ? isCarParked : (isP2CarParked && !p2HiddenByPrivacy);
    final bool wrongCar = hadManualConfirm && prevDeclaredSlot != effSlot && otherSlotHasSpot;

    if (effSlot == 2) {
      parkedLatP2 = null;
      parkedLonP2 = null;
      isP2LeavingSoon = false;
    } else {
      parkedLat = null;
      parkedLon = null;
    }
    if (!isCarParked && !(isP2CarParked && !p2HiddenByPrivacy)) {
      distanceFromCarMeters = null;
    }
    _manualReleaseConfirmed = false;
    manualReleaseSlot = 1;
    if (!wrongCar) {
      isP2LeavingSoon = false;
    }
    if (isCarParked || !isP2CarParked) {
      activeCarSlot = 1;
    }
    currentState = isCarParked
        ? VehicleState.parked
        : (isOnKnownPrivateWifi ? VehicleState.stayAtHome : VehicleState.driving);
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    if (effSlot == 2) {
      await prefs.remove('parked_lat_p2');
      await prefs.remove('parked_lon_p2');
    } else {
      await prefs.remove('parked_lat');
      await prefs.remove('parked_lon');
    }
    await _pushConfigToNative(
      forceUserState: forceUserState,
      skipRemoteSync: true,
      clearParking: true,
      vehicleSlot: effSlot,
    );
    await onCarReleased(
      vehicleSlot: effSlot,
      declaredVehicleSlot: wrongCar ? prevDeclaredSlot : null,
      wrongCarTaken: wrongCar,
    );
    notifyListeners();
  }

  Future<void> clearLocalParkingOnly(int slot) async {
    final int effSlot = (slot == 2 && hasSecondaryCarConfigured) ? 2 : 1;
    final prefs = await SharedPreferences.getInstance();
    if (effSlot == 2) {
      parkedLatP2 = null;
      parkedLonP2 = null;
      isP2LeavingSoon = false;
      await prefs.remove('parked_lat_p2');
      await prefs.remove('parked_lon_p2');
    } else {
      parkedLat = null;
      parkedLon = null;
      distanceFromCarMeters = null;
      await prefs.remove('parked_lat');
      await prefs.remove('parked_lon');
    }
    await _pushConfigToNative(
      skipRemoteSync: true,
      clearParking: true,
      vehicleSlot: effSlot,
    );
    notifyListeners();
  }

  Future<void> simulateParkHere({int? slot}) async {
    final int effSlot = ((slot ?? effectiveSimulationSlot) == 2 && hasSecondaryCarConfigured) ? 2 : 1;
    await _recordParkingSpot('SIMULATION', slot: effSlot);
  }

  Future<void> manualParkHere({int? slot}) async {
    final int effSlot = ((slot ?? effectiveSimulationSlot) == 2 && hasSecondaryCarConfigured) ? 2 : 1;
    await _recordParkingSpot('MANUAL_FIX', slot: effSlot);
  }

  Future<void> simulateApproach100m({int? slot}) async {
    final int effSlot = ((slot ?? effectiveSimulationSlot) == 2 && hasSecondaryCarConfigured) ? 2 : 1;
    final bool slotHasPark = effSlot == 2 ? (isP2CarParked && !p2HiddenByPrivacy) : isCarParked;
    if (!slotHasPark) {
      await simulateParkHere(slot: effSlot);
    }
    nativeActiveTargetSlot = effSlot;
    nativeGraceRearmActive = false;
    distanceFromCarMeters = 45.0;
    await _pushConfigToNative(
      skipRemoteSync: true,
      vehicleSlot: effSlot,
      simulateApproach: true,
      simulateDistanceM: 45.0,
    );
    nativeActiveTargetSlot = effSlot;
    nativeGraceRearmActive = false;
    distanceFromCarMeters = 45.0;
    final int eta = estimatedMinutesForSlot(effSlot);
    await onApproachingCar100m(eta);
    notifyListeners();
  }

  Future<void> simulateDeparture({int? slot}) async {
    final int effSlot = ((slot ?? effectiveSimulationSlot) == 2 && hasSecondaryCarConfigured) ? 2 : 1;
    await _triggerCarReleased(slot: effSlot);
  }

  @override
  void dispose() {
    _nativeSyncFallbackTimer?.cancel();
    _connectivitySub?.cancel();
    _btCheckTimer?.cancel();
    _autoReleaseManager.dispose();
    super.dispose();
  }
}
