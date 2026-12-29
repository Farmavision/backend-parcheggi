import 'scheduled_release_screen.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart' hide Path;
import 'package:shared_preferences/shared_preferences.dart';
import 'sensor_fusion_engine.dart';

import 'user_identity.dart';
import 'parking_compatibility.dart';
Widget buildMapSpotBadge(Color color, {int? mins, bool showP = false, String? customSymbol, bool emptyBadge = false}) {
  return Container(
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 2.5),
      boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
    ),
    alignment: Alignment.center,
    child: mins != null
        ? Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('$mins', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15, height: 1.0)),
              const Text('min', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 9, height: 1.0)),
            ],
          )
        : emptyBadge
            ? const Icon(Icons.schedule_rounded, color: Colors.white, size: 22)
            : customSymbol != null
                ? Text(customSymbol, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 22, height: 1.0))
                : showP
                    ? const Text('P', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 20, height: 1.0))
                    : const Icon(Icons.directions_car, color: Colors.white, size: 22),
  );
}

class _SyncingSpotBadge extends StatefulWidget {
  final Color color;
  final int? estimateMinutes;
  const _SyncingSpotBadge({super.key, required this.color, this.estimateMinutes});
  @override
  State<_SyncingSpotBadge> createState() => _SyncingSpotBadgeState();
}

class _SyncingSpotBadgeState extends State<_SyncingSpotBadge> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _turns;
  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();
    _turns = Tween<double>(begin: 1.0, end: 0.0).animate(_ctrl);
  }
  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: widget.color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2.5),
        boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
      ),
      alignment: Alignment.center,
      child: Stack(
        alignment: Alignment.center,
        children: [
          RotationTransition(
            turns: _turns,
            child: Icon(Icons.sync, color: Colors.white, size: widget.estimateMinutes != null ? 32 : 22),
          ),
          if (widget.estimateMinutes != null)
            Text(
              '${widget.estimateMinutes}',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
                fontSize: 12,
                height: 1.0,
              ),
            ),
        ],
      ),
    );
  }
}

class SearchParkingScreen extends StatefulWidget {
  final SensorFusionEngine sensorEngine;
  final String backendBaseUrl;
  final String userId;
  final int searchRadiusM;
  const SearchParkingScreen({super.key, required this.sensorEngine, required this.backendBaseUrl, required this.userId, required this.searchRadiusM});
  @override
  State<SearchParkingScreen> createState() => _SearchParkingScreenState();
}

class _SearchParkingScreenState extends State<SearchParkingScreen> {
  final MapController _mapController = MapController();
  LatLng _center = const LatLng(41.85784, 12.55860);
  List<dynamic> _spots = [];
  int _feeSearch = 5;
  String _statusText = 'Ricerca stalli in corso...';
  bool _isLoading = false;
  bool _isReserving = false;
  Timer? _pollingTimer;
  Timer? _visualTickTimer;
  int _tStalloLiberoSec = 60;
  int _tStalloForseLiberoSec = 120;
  DateTime _spotsFetchedAt = DateTime.now();
  StreamSubscription<Position>? _searchPosSub;
  int? _userLengthBand;
  ParkingCompatibilityConfig _parkingConfig = const ParkingCompatibilityConfig();
  int _compatFilterMode = 0; // 0 = tutti (default), 1 = verde+giallo, 2 = solo verde
  bool _blinkAltPhase = false;
  static const MethodChannel _ttsChannel = MethodChannel('parknow/bg_service');
  final Set<String> _knownSpotIds = <String>{};
  bool _hasCompletedInitialSpotLoad = false;
  DateTime? _lastVoiceAlertAt;
  bool _sosEnabled = true;
  String _sosButtonLabel = 'SOS Parcheggio';
  int _sosCostCredits = 2;
  int _sosRewardCredits = 3;
  int _sosCooldownRemainingSec = 0;
  int _sosActiveExpiresInSec = 0;
  bool _isSendingSos = false;
  Timer? _sosCountdownTimer;

  Future<void> _announceNewSpotAvailable() async {
    try {
      await _ttsChannel.invokeMethod('speakAnnouncement', {
        'text': 'Nuovo parcheggio disponibile!',
      });
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    final uLat = widget.sensorEngine.currentUserLat;
    final uLon = widget.sensorEngine.currentUserLon;
    if (uLat != null && uLon != null) _center = LatLng(uLat, uLon);
    widget.sensorEngine.addListener(_onEngineUpdate);
    _refreshLocationAndSpots();
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      final savedBand = p.getInt('car_length_band') ?? p.getInt('car_p2_length_band');
      setState(() {
        _tStalloLiberoSec = (p.getInt('t_stallo_libero_sec') ?? 60).clamp(10, 600);
        _tStalloForseLiberoSec = (p.getInt('t_stallo_forselibero_sec') ?? 120).clamp(10, 900);
        if (savedBand != null && savedBand >= 1 && savedBand <= 5) {
          _userLengthBand = savedBand;
        }
      });
    });
    _initCompatibilityContext();
    _pollingTimer = Timer.periodic(const Duration(seconds: 5), (_) => _fetchSpots(silent: true));
    _sosCountdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_sosCooldownRemainingSec > 0 || _sosActiveExpiresInSec > 0) {
        setState(() {
          if (_sosCooldownRemainingSec > 0) _sosCooldownRemainingSec--;
          if (_sosActiveExpiresInSec > 0) _sosActiveExpiresInSec--;
        });
      }
    });
    _visualTickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final shouldBlinkSos = _sosEnabled &&
          !_isLoading &&
          _spots.isEmpty &&
          !_isSendingSos &&
          _sosCooldownRemainingSec == 0 &&
          _sosActiveExpiresInSec == 0;
      if (mounted && (_spots.isNotEmpty || shouldBlinkSos)) {
        setState(() => _blinkAltPhase = !_blinkAltPhase);
      }
    });
  }

  Future<void> _initCompatibilityContext() async {
    final cached = await ParkingCompatibilityConfig.loadCached();
    if (mounted) setState(() => _parkingConfig = cached);
    try {
      final cfgRes = await http
          .get(Uri.parse('${widget.backendBaseUrl}/api/app-config'), headers: {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 6));
      if (cfgRes.statusCode == 200) {
        final decoded = json.decode(cfgRes.body);
        if (decoded is Map) {
          final updated = await ParkingCompatibilityConfig.cacheFromMap(Map<String, dynamic>.from(decoded));
          if (mounted) setState(() => _parkingConfig = updated);
        }
      }
    } catch (_) {}
    if (_userLengthBand == null) {
      try {
        final vRes = await http
            .get(
              Uri.parse('${widget.backendBaseUrl}/api/vehicles/my?userId=${Uri.encodeComponent(widget.userId)}'),
              headers: {'Accept': 'application/json'},
            )
            .timeout(const Duration(seconds: 6));
        if (vRes.statusCode == 200) {
          final decoded = json.decode(vRes.body);
          final p1 = decoded is Map ? decoded['primaryVehicle'] : null;
          final p2 = decoded is Map ? decoded['secondaryVehicle'] : null;
          final p1Lb = (p1 is Map) ? (p1['lengthBand'] as num?)?.toInt() : null;
          final p2Lb = (p2 is Map) ? (p2['lengthBand'] as num?)?.toInt() : null;
          final lb = (p1Lb != null && p1Lb >= 1 && p1Lb <= 5) ? p1Lb : p2Lb;
          if (lb != null && lb >= 1 && lb <= 5) {
            final prefs = await SharedPreferences.getInstance();
            if (p1Lb != null && p1Lb >= 1 && p1Lb <= 5) {
              await prefs.setInt('car_length_band', p1Lb);
            } else if (p2Lb != null && p2Lb >= 1 && p2Lb <= 5) {
              await prefs.setInt('car_p2_length_band', p2Lb);
            }
            if (mounted) setState(() => _userLengthBand = lb);
          }
        }
      } catch (_) {}
    }
  }

  void _onEngineUpdate() {
    if (!mounted) return;
    final uLat = widget.sensorEngine.currentUserLat;
    final uLon = widget.sensorEngine.currentUserLon;
    if (uLat != null && uLon != null) _center = LatLng(uLat, uLon);
    setState(() {});
  }

  Future<void> _refreshLocationAndSpots() async {
    final initialFetch = _fetchSpots();
    bool gotFreshPos = false;
    try {
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 4),
      );
      if (!mounted) return;
      setState(() => _center = LatLng(pos.latitude, pos.longitude));
      gotFreshPos = true;
      try { _mapController.move(_center, 17.0); } catch (_) {}
    } catch (_) {
      try {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null && mounted) {
          setState(() => _center = LatLng(last.latitude, last.longitude));
          gotFreshPos = true;
          try { _mapController.move(_center, 17.0); } catch (_) {}
        }
      } catch (_) {}
    }
    _searchPosSub ??= Geolocator.getPositionStream(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 5),
    ).listen((pos) {
      if (!mounted) return;
      setState(() => _center = LatLng(pos.latitude, pos.longitude));
    });
    await initialFetch;
    if (gotFreshPos && mounted) {
      await _fetchSpots(silent: true);
    }
  }

  Future<void> _fetchSpots({bool silent = false}) async {
    if (!silent && mounted) {
      setState(() { _isLoading = true; _statusText = 'Ricerca entro ${widget.searchRadiusM}m...'; });
    }
    try {
      final url = Uri.parse('${widget.backendBaseUrl}/api/parking/nearby?lat=${_center.latitude}&lon=${_center.longitude}&radius=${widget.searchRadiusM}&userId=${Uri.encodeComponent(widget.userId)}');
      final res = await http.get(url, headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 10));
      if (res.statusCode == 410 && mounted) {
        await UserIdentity.handleRemoteAccountDeleted(widget.userId);
        if (mounted) Navigator.of(context).maybePop();
        return;
      }
      if (res.statusCode == 200 && mounted) {
        final body = json.decode(res.body);
        if (body is Map && body['tStalloLiberoSec'] != null) {
          _tStalloLiberoSec = (body['tStalloLiberoSec'] as num).toInt().clamp(10, 600);
        }
        if (body is Map && body['tStalloForseLiberoSec'] != null) {
          _tStalloForseLiberoSec = (body['tStalloForseLiberoSec'] as num).toInt().clamp(10, 900);
        }
        if (body is Map && body['parkingTexts'] is Map) {
          ParkingCompatibilityConfig.cacheFromMap(Map<String, dynamic>.from(body['parkingTexts'] as Map)).then((cfg) {
            if (mounted) setState(() => _parkingConfig = cfg);
          });
        }
        final sosCfg = body['sosConfig'];
        if (sosCfg is Map) {
          _sosEnabled = sosCfg['enabled'] != false;
          final lbl = sosCfg['buttonLabel']?.toString().trim() ?? '';
          if (lbl.isNotEmpty) _sosButtonLabel = lbl;
          _sosCostCredits = (sosCfg['costCredits'] as num?)?.toInt() ?? _sosCostCredits;
          _sosRewardCredits = (sosCfg['rewardCredits'] as num?)?.toInt() ?? _sosRewardCredits;
          final cd = (sosCfg['cooldownRemainingSec'] as num?)?.toInt() ?? 0;
          final exp = (sosCfg['activeRequestExpiresInSec'] as num?)?.toInt() ?? 0;
          if (cd > _sosCooldownRemainingSec || _sosCooldownRemainingSec == 0) _sosCooldownRemainingSec = cd;
          if (exp > _sosActiveExpiresInSec || _sosActiveExpiresInSec == 0) _sosActiveExpiresInSec = exp;
        }
        final spots = body['spots'] as List<dynamic>? ?? [];
        final incomingIds = <String>{};
        for (final raw in spots) {
          if (raw is Map) {
            final idStr = raw['id']?.toString().trim() ?? '';
            if (idStr.isNotEmpty) {
              incomingIds.add(idStr);
            } else if (raw['latitude'] != null && raw['longitude'] != null) {
              incomingIds.add('${raw['latitude']}_${raw['longitude']}');
            }
          }
        }
        bool hasNewSpot = false;
        if (!_hasCompletedInitialSpotLoad) {
          _knownSpotIds.addAll(incomingIds);
          _hasCompletedInitialSpotLoad = true;
        } else {
          for (final id in incomingIds) {
            if (!_knownSpotIds.contains(id)) {
              hasNewSpot = true;
              break;
            }
          }
          _knownSpotIds.addAll(incomingIds);
        }
        if (hasNewSpot) {
          final now = DateTime.now();
          if (_lastVoiceAlertAt == null || now.difference(_lastVoiceAlertAt!).inSeconds >= 6) {
            _lastVoiceAlertAt = now;
            _announceNewSpotAvailable();
          }
        }
        setState(() {
          _spotsFetchedAt = DateTime.now();
          _spots = spots;
          _feeSearch = (body['feeSearch'] as num?)?.toInt() ?? 5;
          _statusText = spots.isEmpty ? 'Nessuno stallo entro ${widget.searchRadiusM}m' : '${spots.length == 1 ? "1 stallo" : "${spots.length} stalli"} entro ${widget.searchRadiusM}m';
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() { _statusText = 'Errore connessione server'; _isLoading = false; });
    }
  }

  Future<void> _sendParkingSos() async {
    if (_isSendingSos || !_sosEnabled || _sosCooldownRemainingSec > 0) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(Icons.campaign_rounded, color: Colors.deepOrange.shade700, size: 34),
        title: Text(_sosButtonLabel),
        content: Text(
          'Invia una richiesta urgente agli utenti ParkAdvisor entro ${widget.searchRadiusM} m.\n\n'
          '• Costo fisso al lancio: $_sosCostCredits crediti\n'
          '• Chi risponde 5 o 15 min riceve +$_sosRewardCredits crediti al rilascio (penalità se non libera).',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.deepOrange.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Invia ($_sosCostCredits cr)'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _isSendingSos = true);
    try {
      final res = await http.post(
        Uri.parse('${widget.backendBaseUrl}/api/parking/sos-request'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'userId': widget.userId,
          'lat': _center.latitude,
          'lon': _center.longitude,
          'radiusM': widget.searchRadiusM,
          'userLengthBand': _userLengthBand,
        }),
      ).timeout(const Duration(seconds: 10));
      final data = json.decode(res.body);
      if (!mounted) return;
      if (res.statusCode == 200 && data is Map && data['success'] == true) {
        setState(() {
          _sosCooldownRemainingSec = (data['cooldownRemainingSec'] as num?)?.toInt() ?? 600;
          _sosActiveExpiresInSec = (data['ttlSeconds'] as num?)?.toInt() ?? 300;
        });
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Richiesta $_sosButtonLabel inviata in zona (addebitati $_sosCostCredits crediti).'),
            backgroundColor: Colors.deepOrange.shade700,
          ),
        );
      } else {
        final errMsg = (data is Map ? data['error']?.toString() : null) ?? 'Impossibile inviare SOS';
        if (data is Map && data['cooldownRemainingSec'] != null) {
          setState(() => _sosCooldownRemainingSec = (data['cooldownRemainingSec'] as num).toInt());
        }
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(errMsg), backgroundColor: Colors.red.shade700),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Errore connessione durante invio SOS')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSendingSos = false);
    }
  }

  void _showScheduledPinBanner(bool isConfirmedWindow, String? serverMsg) {
    final String fallback = isConfirmedWindow
        ? 'Il parcheggio sarà liberato a breve'
        : 'Aggiornamento: rilascio parcheggio non confermato';
    final String msg = (serverMsg != null && serverMsg.trim().isNotEmpty) ? serverMsg.trim() : fallback;
    final IconData ic = isConfirmedWindow ? Icons.schedule_rounded : Icons.help_outline_rounded;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        backgroundColor: const Color(0xFF1E293B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        duration: const Duration(seconds: 4),
        content: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: Colors.orange.shade600, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: Icon(ic, color: Colors.white, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(msg, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14))),
          ],
        ),
      ),
    );
  }

  void _showConfirmDialog(String spotId) {
    Map<String, dynamic>? targetSpot;
    for (final raw in _spots) {
      if (raw is Map<String, dynamic> && raw['id']?.toString() == spotId) {
        targetSpot = raw;
        if (raw['status'] == 'RELEASING') {
          return;
        }
        if (raw['status'] == 'APPROACHING' || raw['isApproaching'] == true) {
          _showScheduledPinBanner(false, raw['pinBannerMsg']?.toString() ?? "In aggiornamento: l'utente si sta avvicinando al parcheggio");
          return;
        }
        if (raw['status'] == 'LEAVING_SOON') {
          final bool isSosEst = raw['isSosEstimate'] == true;
          final int? rEta = (raw['availableInMinutes'] as num?)?.toInt();
          if (isSosEst || rEta == null || rEta <= 0) {
            final int? sosMin = (raw['sosEstimateMinutes'] as num?)?.toInt();
            final fallbackSosMsg = sosMin != null ? "In aggiornamento: l'utente stima libero in $sosMin minuti" : null;
            _showScheduledPinBanner(raw['windowConfirmed'] != false, raw['pinBannerMsg']?.toString() ?? fallbackSosMsg);
            return;
          }
        }
        break;
      }
    }
    final bool isBetaSpot = targetSpot?['isBetaTester'] == true;
    final int? vacatedBand = (targetSpot?['vacatedLengthBand'] as num?)?.toInt();
    final comp = evaluateParkingCompatibility(
      userLengthBand: _userLengthBand,
      vacatedLengthBand: vacatedBand,
    );
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(Icons.local_parking, color: comp.color, size: 36),
        title: const Text('Dettaglio e prenotazione'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Confermi di voler prenotare questo parcheggio?', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              Chip(
                avatar: const Icon(Icons.account_balance_wallet, color: Colors.amber),
                label: Text('Costo: $_feeSearch crediti', style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
              const SizedBox(height: 12),
              ParkingDisclaimersBox(
                config: _parkingConfig,
                compatibility: comp,
                vacatedLengthBand: vacatedBand,
                userLengthBand: _userLengthBand,
              ),
              if (isBetaSpot) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.amber.shade400),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.science_outlined, color: Colors.orange.shade800, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Segnalazione da utente Beta Tester con automatismi evoluti di rilascio, potenzialmente soggetti a errore.',
                          style: TextStyle(fontSize: 12, height: 1.3, color: Colors.orange.shade900, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.green.shade700, foregroundColor: Colors.white),
            onPressed: () { Navigator.pop(ctx); _executeReservation(spotId); },
            child: const Text('Conferma'),
          ),
        ],
      ),
    );
  }

  Future<void> _executeReservation(String spotId) async {
    if (_isReserving) return;
    setState(() => _isReserving = true);
    try {
      final res = await http.post(
        Uri.parse('${widget.backendBaseUrl}/api/parking/reserve'),
        headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: json.encode({'userId': widget.userId, 'spotId': spotId}),
      ).timeout(const Duration(seconds: 12));
      if (!mounted) return;
      setState(() => _isReserving = false);
      if (res.statusCode == 200) {
        final data = json.decode(res.body);
        final newBal = (data['newBalance'] as num?)?.toInt();
        if (newBal != null) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setInt('credits_balance', newBal);
        }
        if (!mounted) return;
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => SpotReservationScreen(backendBaseUrl: widget.backendBaseUrl, spotData: data['spot'] as Map<String, dynamic>),
        ));
        await _fetchSpots();
      } else {
        final err = json.decode(res.body)['error'] ?? 'Stallo non disponibile';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: Colors.red.shade700, content: Text(err.toString())));
        await _fetchSpots();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isReserving = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Errore di connessione')));
      }
    }
  }

  @override
  void dispose() {
    _searchPosSub?.cancel();
    _pollingTimer?.cancel();
    _sosCountdownTimer?.cancel();
    _visualTickTimer?.cancel();
    widget.sensorEngine.removeListener(_onEngineUpdate);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final List<Marker> phase3Markers = [];
    final List<Marker> phase1Markers = [];
    final List<Marker> phase2Markers = [];
    for (final rawSpot in _spots) {
      final spot = rawSpot as Map<String, dynamic>;
      final double sLat = (spot['latitude'] as num).toDouble();
      final double sLon = (spot['longitude'] as num).toDouble();
      final pLat = widget.sensorEngine.parkedLat;
      final pLon = widget.sensorEngine.parkedLon;
      if (pLat != null && pLon != null && Geolocator.distanceBetween(sLat, sLon, pLat, pLon) < -1.0) continue;
      final bool isReleasing = spot['status'] == 'RELEASING';
      if (isReleasing) {
        final int ttlSec = (spot['releasingTtlSec'] as num?)?.toInt() ?? 25;
        if (DateTime.now().difference(_spotsFetchedAt).inSeconds > ttlSec) {
          continue;
        }
      }
      final int? vacatedBand = (spot['vacatedLengthBand'] as num?)?.toInt();
      final comp = evaluateParkingCompatibility(
        userLengthBand: _userLengthBand,
        vacatedLengthBand: vacatedBand,
      );
      if (_compatFilterMode == 2 && comp.tone != CompatibilityTone.green) {
        continue;
      }
      if (_compatFilterMode == 1 && comp.tone == CompatibilityTone.orangeRed) {
        continue;
      }

      final bool isApproaching = spot['status'] == 'APPROACHING' || spot['isApproaching'] == true;
      final bool isLeaving = spot['status'] == 'LEAVING_SOON';
      final int? rawEta = (spot['availableInMinutes'] as num?)?.toInt();
      final bool isSosEst = spot['isSosEstimate'] == true;
        final int? sosEstMin = (spot['sosEstimateMinutes'] as num?)?.toInt();
        final int? etaMin = (!isSosEst && isLeaving && rawEta != null && rawEta > 0) ? rawEta : null;
      Widget spotBadge;
      int zBucket = 1; // 0 = Fase 3 (sotto), 1 = Fase 1, 2 = Fase 2 (sopra)
      final bool winConfirmed = spot['windowConfirmed'] != false;
      if (isReleasing) {
        spotBadge = _SyncingSpotBadge(key: ValueKey('sync_${spot['id']}'), color: comp.color);
        zBucket = 1;
      } else if (isApproaching) {
        spotBadge = _SyncingSpotBadge(key: ValueKey('appr_${spot['id']}'), color: comp.color);
        zBucket = 1;
      } else if (isLeaving && isSosEst) {
          spotBadge = _SyncingSpotBadge(key: ValueKey('sos_${spot['id']}'), color: comp.color, estimateMinutes: sosEstMin);
          zBucket = 1;
        } else if (isLeaving) {
        zBucket = 1;
        if (etaMin != null) {
          spotBadge = DynamicParkingPin(
            key: ValueKey('dyn_pin_${spot['id']}'),
            phase: ParkingPinPhase.incomingEta,
            etaMinutes: etaMin,
            compatibility: comp,
            size: 44,
          );
        } else if (!winConfirmed) {
          spotBadge = DynamicParkingPin(
            key: ValueKey('dyn_pin_${spot['id']}'),
            phase: ParkingPinPhase.incomingEta,
            customSymbol: '?',
            compatibility: comp,
            size: 44,
          );
        } else {
          spotBadge = DynamicParkingPin(
            key: ValueKey('dyn_pin_${spot['id']}'),
            phase: ParkingPinPhase.incomingEta,
            showScheduleIcon: true,
            compatibility: comp,
            size: 44,
          );
        }
      } else {
        int elapsedSec = 0;
        final localDeltaSec = DateTime.now().difference(_spotsFetchedAt).inSeconds;
        if (spot['elapsedFreeSec'] != null) {
          elapsedSec = (spot['elapsedFreeSec'] as num).toInt() + (localDeltaSec > 0 ? localDeltaSec : 0);
        } else {
          final rawUpdated = (spot['releasedAt'] ?? spot['updatedAt'])?.toString().trim();
          if (rawUpdated != null && rawUpdated.isNotEmpty) {
            final norm = (rawUpdated.endsWith('Z') || RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(rawUpdated))
                ? rawUpdated
                : '${rawUpdated.replaceFirst(' ', 'T')}Z';
            final parsed = DateTime.tryParse(norm) ?? DateTime.tryParse(rawUpdated);
            if (parsed != null) {
              elapsedSec = DateTime.now().toUtc().difference(parsed.toUtc()).inSeconds;
              if (elapsedSec < 0) elapsedSec = 0;
            }
          }
        }
        if (elapsedSec >= _tStalloLiberoSec + _tStalloForseLiberoSec) {
          continue;
        } else if (elapsedSec < _tStalloLiberoSec) {
          zBucket = 2;
          spotBadge = DynamicParkingPin(
            key: ValueKey('dyn_pin_${spot['id']}'),
            phase: ParkingPinPhase.justReleasedBlink,
            blinkShowCompatEmpty: _blinkAltPhase,
            compatibility: comp,
            size: 44,
          );
        } else {
          zBucket = 0;
          spotBadge = DynamicParkingPin(
            key: ValueKey('dyn_pin_${spot['id']}'),
            phase: ParkingPinPhase.postReleaseQuestion,
            compatibility: comp,
            size: 42,
          );
        }
      }
      final marker = Marker(
        point: LatLng(sLat, sLon),
        width: 46,
        height: 46,
        child: GestureDetector(
          onTap: () {
            if (isReleasing) {
              ScaffoldMessenger.of(context).hideCurrentSnackBar();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: const Text('Stallo in fase di liberazione: attendi la P lampeggiante per prenotare.'),
                  backgroundColor: Colors.green.shade700,
                  duration: const Duration(seconds: 3),
                ),
              );
              return;
            }
            _showConfirmDialog(spot['id'].toString());
          },
          child: spotBadge,
        ),
      );
      if (zBucket == 0) {
        phase3Markers.add(marker);
      } else if (zBucket == 2) {
        phase2Markers.add(marker);
      } else {
        phase1Markers.add(marker);
      }
    }
    final List<Marker> markers = [
      ...phase3Markers,
      Marker(point: _center, width: 36, height: 36, child: const Icon(Icons.my_location, color: Colors.blue, size: 26)),
      ...phase1Markers,
      ...phase2Markers,
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cerca Parcheggio'),
        backgroundColor: Colors.green.shade800,
        foregroundColor: Colors.white,
        actions: [
          PopupMenuButton<int>(
            tooltip: 'Filtro dimensioni auto (opzionale)',
            icon: Icon(_compatFilterMode == 0 ? Icons.filter_list : Icons.filter_alt),
            onSelected: (v) => setState(() => _compatFilterMode = v),
            itemBuilder: (_) => [
              CheckedPopupMenuItem<int>(
                value: 0,
                checked: _compatFilterMode == 0,
                child: const Text('Tutti gli stalli (default)'),
              ),
              CheckedPopupMenuItem<int>(
                value: 1,
                checked: _compatFilterMode == 1,
                child: const Text('Compatibili + al limite'),
              ),
              CheckedPopupMenuItem<int>(
                value: 2,
                checked: _compatFilterMode == 2,
                child: const Text('Solo compatibili (Verde)'),
              ),
            ],
          ),
          IconButton(icon: const Icon(Icons.my_location), onPressed: _refreshLocationAndSpots),
        ],
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(initialCenter: _center, initialZoom: 17.0),
            children: [
              TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.example.parkadvisor_app'),
              MarkerLayer(markers: markers),
            ],
          ),
          Positioned(
            top: 12, left: 12, right: 12,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    Icon(_isLoading || _isReserving ? Icons.sync : Icons.local_parking, color: Colors.green.shade700),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_statusText, style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text(
                            _userLengthBand != null
                                ? 'Auto: ${VehicleLengthBand.fromCode(_userLengthBand)?.shortLabel ?? ''} · Tocca un PIN per dettagli'
                                : 'Imposta la fascia auto in "Le mie auto" per i colori compatibilità',
                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                        ],
                      ),
                    ),
                    IconButton(icon: const Icon(Icons.refresh), onPressed: () => _fetchSpots()),
                  ],
                ),
              ),
            ),
          ),
            if (_sosEnabled && !_isLoading && _spots.isEmpty)
              Positioned(
                left: 16,
                right: 16,
                bottom: MediaQuery.of(context).viewPadding.bottom + 72,
                child: Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 450),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(26),
                      boxShadow: (!_isSendingSos && _sosCooldownRemainingSec == 0 && _sosActiveExpiresInSec == 0 && _blinkAltPhase)
                          ? [
                              BoxShadow(
                                color: Colors.deepOrangeAccent.withValues(alpha: 0.75),
                                blurRadius: 16,
                                spreadRadius: 2,
                              ),
                            ]
                          : [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.25),
                                blurRadius: 6,
                                offset: const Offset(0, 3),
                              ),
                            ],
                    ),
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: _sosCooldownRemainingSec > 0
                            ? Colors.grey.shade700
                            : ((!_isSendingSos && _sosActiveExpiresInSec == 0 && _blinkAltPhase)
                                ? Colors.redAccent.shade700
                                : Colors.deepOrange.shade700),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
                        elevation: 0,
                      ),
                      onPressed: (_isSendingSos || _sosCooldownRemainingSec > 0) ? null : _sendParkingSos,
                      icon: _isSendingSos
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.campaign_rounded),
                      label: Text(
                        _sosActiveExpiresInSec > 0
                            ? '$_sosButtonLabel · attivo ${(_sosActiveExpiresInSec ~/ 60)}:${(_sosActiveExpiresInSec % 60).toString().padLeft(2, '0')}'
                            : (_sosCooldownRemainingSec > 0
                                ? '$_sosButtonLabel · ${(_sosCooldownRemainingSec / 60).ceil()} min'
                                : '$_sosButtonLabel · $_sosCostCredits cr'),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

class SpotReservationScreen extends StatefulWidget {
  final String backendBaseUrl;
  final Map<String, dynamic> spotData;
  const SpotReservationScreen({super.key, required this.backendBaseUrl, required this.spotData});
  @override
  State<SpotReservationScreen> createState() => _SpotReservationScreenState();
}

class _SpotReservationScreenState extends State<SpotReservationScreen> {
  late bool _isFreeNow;
  late int _remainingMinutes;
  bool _isCancelled = false;
  String _resolvedAddress = '';
  bool _resolvingAddress = false;
  Timer? _statusTimer;

  static final RegExp _coordPattern = RegExp(r'^\s*-?\d+(\.\d+)?\s*,\s*-?\d+(\.\d+)?\s*$');

  bool _isValidStreetAddress(String raw) {
    final s = raw.trim();
    return s.isNotEmpty && !_coordPattern.hasMatch(s);
  }

  @override
  void initState() {
    super.initState();
    _isFreeNow = widget.spotData['isFreeNow'] == true;
    _remainingMinutes = (widget.spotData['availableInMinutes'] as num?)?.toInt() ?? 0;
    final initialAddr = (widget.spotData['address'] ?? '').toString().trim();
    if (_isValidStreetAddress(initialAddr)) {
      _resolvedAddress = initialAddr;
    } else {
      _resolveExactAddress();
    }
    _statusTimer = Timer.periodic(const Duration(seconds: 15), (_) => _pollSpotStatus());
  }

  Future<void> _resolveExactAddress() async {
    if (_resolvingAddress) return;
    setState(() => _resolvingAddress = true);
    final double lat = (widget.spotData['latitude'] as num).toDouble();
    final double lon = (widget.spotData['longitude'] as num).toDouble();
    String found = '';

    try {
      final bRes = await http.get(
        Uri.parse('${widget.backendBaseUrl}/api/parking/reverse-geocode?lat=$lat&lon=$lon'),
        headers: {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 5));
      if (bRes.statusCode == 200) {
        final bJson = json.decode(bRes.body);
        final cand = (bJson is Map ? (bJson['address'] ?? '') : '').toString().trim();
        if (_isValidStreetAddress(cand)) found = cand;
      }
    } catch (_) {}

    if (found.isEmpty) {
      try {
        final osmRes = await http.get(
          Uri.parse('https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat=$lat&lon=$lon&zoom=18&addressdetails=1&accept-language=it'),
          headers: {
            'User-Agent': 'ParkNowAdvisorMobile/9.4',
            'Accept-Language': 'it-IT,it;q=0.9',
          },
        ).timeout(const Duration(seconds: 6));
        if (osmRes.statusCode == 200) {
          final oJson = json.decode(osmRes.body);
          if (oJson is Map) {
            final addr = oJson['address'];
            if (addr is Map) {
              final street = (addr['road'] ?? addr['pedestrian'] ?? addr['residential'] ?? addr['living_street'] ?? addr['square'] ?? addr['footway'] ?? addr['neighbourhood'] ?? '').toString().trim();
              final house = (addr['house_number'] ?? '').toString().trim();
              final suburb = (addr['suburb'] ?? addr['quarter'] ?? addr['city_district'] ?? '').toString().trim();
              final postcode = (addr['postcode'] ?? '').toString().trim();
              final city = (addr['city'] ?? addr['town'] ?? addr['village'] ?? addr['municipality'] ?? '').toString().trim();
              final parts = <String>[];
              if (street.isNotEmpty) {
                parts.add(house.isNotEmpty ? '$street, $house' : street);
              } else if (suburb.isNotEmpty) {
                parts.add(suburb);
              }
              if (suburb.isNotEmpty && street.isNotEmpty && !street.toLowerCase().contains(suburb.toLowerCase())) {
                parts.add(suburb);
              }
              final cityFull = [if (postcode.isNotEmpty) postcode, if (city.isNotEmpty) city].join(' ').trim();
              if (cityFull.isNotEmpty) parts.add(cityFull);
              final candidate = parts.join(' - ').trim();
              if (_isValidStreetAddress(candidate)) found = candidate;
            }
            if (found.isEmpty && oJson['display_name'] is String) {
              final disp = (oJson['display_name'] as String).split(',').take(3).join(',').trim();
              if (_isValidStreetAddress(disp)) found = disp;
            }
          }
        }
      } catch (_) {}
    }

    if (!mounted) return;
    setState(() {
      _resolvingAddress = false;
      if (found.isNotEmpty) {
        _resolvedAddress = found;
        widget.spotData['address'] = found;
      }
    });
  }

  Future<void> _pollSpotStatus() async {
    final spotId = widget.spotData['id'];
    if (spotId == null) return;
    try {
      final res = await http.get(Uri.parse('${widget.backendBaseUrl}/api/parking/spot/$spotId')).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200 && mounted) {
        final data = json.decode(res.body);
        setState(() {
          _isFreeNow = data['isFreeNow'] == true;
          _isCancelled = data['isCancelled'] == true;
          _remainingMinutes = (data['availableInMinutes'] as num?)?.toInt() ?? 0;
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double lat = (widget.spotData['latitude'] as num).toDouble();
    final double lon = (widget.spotData['longitude'] as num).toDouble();
    final String displayAddress = _resolvedAddress.isNotEmpty
        ? _resolvedAddress
        : (_resolvingAddress ? 'Rilevamento indirizzo esatto...' : 'Indirizzo stradale non disponibile');
    final ownerCar = (widget.spotData['ownerCar'] as Map<String, dynamic>?) ?? {};
    final String carFullName = [(ownerCar['brand'] ?? '').toString().trim(), (ownerCar['model'] ?? '').toString().trim()].where((e) => e.isNotEmpty).join(' ');
    final String color = (ownerCar['color'] ?? '').toString().trim();
    final String plateVisible = (ownerCar['plateVisible'] ?? '').toString().trim();
    final String waitTitle = _isCancelled
        ? 'Prenotazione annullata'
        : _isFreeNow
            ? 'Libero ora'
            : 'Libero tra $_remainingMinutes ${_remainingMinutes == 1 ? "minuto" : "minuti"}';

    return Scaffold(
      appBar: AppBar(title: const Text('Stallo Prenotato'), backgroundColor: Colors.green.shade800, foregroundColor: Colors.white),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              height: 185,
              width: double.infinity,
              child: Image.network(
                '${widget.backendBaseUrl}/api/parking/streetview?lat=$lat&lon=$lon',
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(
                  color: Colors.blueGrey.shade100,
                  alignment: Alignment.center,
                  child: const Icon(Icons.streetview, size: 48, color: Colors.blueGrey),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              leading: Icon(Icons.location_on, color: Colors.red.shade700),
              title: const Text('Posizione esatta dello stallo', style: TextStyle(fontSize: 12, color: Colors.grey)),
              subtitle: Text(displayAddress, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.black87)),
              trailing: _resolvedAddress.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.copy),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _resolvedAddress));
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Indirizzo copiato')));
                      },
                    )
                  : (_resolvingAddress
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : IconButton(icon: const Icon(Icons.refresh), onPressed: _resolveExactAddress)),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            color: _isCancelled ? Colors.red.shade50 : Colors.green.shade50,
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: _isCancelled ? Colors.red.shade700 : Colors.green.shade700,
                child: Icon(_isCancelled ? Icons.cancel : (_isFreeNow ? Icons.local_parking : Icons.timer), color: Colors.white),
              ),
              title: Text(waitTitle, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: _isCancelled ? Colors.red.shade900 : Colors.green.shade900)),
              subtitle: Text(_isCancelled ? 'Rilascio annullato o veicolo non partito entro il limite.' : (_isFreeNow ? 'Pronto per essere occupato.' : 'Conducente in uscita dallo stallo.')),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: Icon(Icons.directions_car, color: Colors.indigo.shade800),
              title: Text(carFullName.isNotEmpty ? carFullName : 'Veicolo registrato', style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(color.isNotEmpty ? 'Colore: $color' : 'Auto in uscita'),
              trailing: plateVisible.isNotEmpty ? Chip(label: Text('*****$plateVisible', style: const TextStyle(fontWeight: FontWeight.bold))) : null,
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo.shade800, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 15)),
            icon: const Icon(Icons.navigation),
            label: const Text('AVVIA NAVIGAZIONE ALLO STALLO', style: TextStyle(fontWeight: FontWeight.bold)),
            onPressed: _isCancelled
                ? null
                : () => Navigator.push(context, MaterialPageRoute(
                      builder: (_) => NavigateToSpotScreen(backendBaseUrl: widget.backendBaseUrl, spotData: widget.spotData, initialIsFreeNow: _isFreeNow, initialRemainingMinutes: _remainingMinutes),
                    )),
          ),
        ),
      ),
    );
  }
}

class NavigateToSpotScreen extends StatefulWidget {
  final String backendBaseUrl;
  final Map<String, dynamic> spotData;
  final bool initialIsFreeNow;
  final int initialRemainingMinutes;
  const NavigateToSpotScreen({super.key, required this.backendBaseUrl, required this.spotData, required this.initialIsFreeNow, required this.initialRemainingMinutes});
  @override
  State<NavigateToSpotScreen> createState() => _NavigateToSpotScreenState();
}

class _NavigateToSpotScreenState extends State<NavigateToSpotScreen> {
  final MapController _mapController = MapController();
  late LatLng _destPos;
  LatLng? _userPos;
  bool _followUser = true;
  late bool _isFreeNow;
  late int _remainingMinutes;
  StreamSubscription<Position>? _navPosSub;
  Timer? _statusTimer;

  @override
  void initState() {
    super.initState();
    _destPos = LatLng((widget.spotData['latitude'] as num).toDouble(), (widget.spotData['longitude'] as num).toDouble());
    _isFreeNow = widget.initialIsFreeNow;
    _remainingMinutes = widget.initialRemainingMinutes;
    _startNavigationStream();
    _statusTimer = Timer.periodic(const Duration(seconds: 15), (_) => _pollSpotStatus());
  }

  Future<void> _startNavigationStream() async {
    try {
      final pos = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high);
      if (mounted) {
        setState(() => _userPos = LatLng(pos.latitude, pos.longitude));
        if (_followUser) _mapController.move(_userPos!, 17.5);
      }
    } catch (_) {}
    _navPosSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.bestForNavigation, distanceFilter: 3),
    ).listen((pos) {
      if (!mounted) return;
      final newPos = LatLng(pos.latitude, pos.longitude);
      setState(() => _userPos = newPos);
      if (_followUser) _mapController.move(newPos, 17.5);
    });
  }

  Future<void> _pollSpotStatus() async {
    final spotId = widget.spotData['id'];
    if (spotId == null) return;
    try {
      final res = await http.get(Uri.parse('${widget.backendBaseUrl}/api/parking/spot/$spotId')).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200 && mounted) {
        final data = json.decode(res.body);
        if (data['isCancelled'] == true) {
          _statusTimer?.cancel();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(backgroundColor: Colors.red.shade700, content: const Text('Prenotazione annullata: lo stallo non è più disponibile.')),
          );
          Navigator.pop(context);
          return;
        }
        setState(() {
          _isFreeNow = data['isFreeNow'] == true;
          _remainingMinutes = (data['availableInMinutes'] as num?)?.toInt() ?? 0;
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _navPosSub?.cancel();
    _statusTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String rawNavAddr = (widget.spotData['address'] ?? '').toString().trim();
    final String address = (rawNavAddr.isNotEmpty && !RegExp(r'^\s*-?\d+(\.\d+)?\s*,\s*-?\d+(\.\d+)?\s*$').hasMatch(rawNavAddr))
        ? rawNavAddr
        : 'Destinazione stallo prenotato';
    final double? distMeters = _userPos != null ? Geolocator.distanceBetween(_userPos!.latitude, _userPos!.longitude, _destPos.latitude, _destPos.longitude) : null;
    final String distLabel = distMeters == null ? 'Calcolo...' : (distMeters >= 1000 ? '${(distMeters / 1000).toStringAsFixed(1)} km' : '${distMeters.round()} m');
    final String etaLabel = _isFreeNow ? 'Libero ora' : 'Libero tra $_remainingMinutes ${_remainingMinutes == 1 ? "minuto" : "minuti"}';
    return Scaffold(
      appBar: AppBar(title: const Text('Navigazione allo stallo'), backgroundColor: Colors.indigo.shade800, foregroundColor: Colors.white),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _userPos ?? _destPos,
              initialZoom: 17.5,
              onPositionChanged: (_, g) { if (g && _followUser) setState(() => _followUser = false); },
            ),
            children: [
              TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.example.parkadvisor_app'),
              if (_userPos != null) PolylineLayer(polylines: [Polyline(points: [_userPos!, _destPos], strokeWidth: 5.5, color: Colors.indigo.shade700)]),
              MarkerLayer(markers: [
                Marker(point: _destPos, width: 48, height: 48, child: buildMapSpotBadge(Colors.green.shade700, mins: _isFreeNow ? null : _remainingMinutes, showP: _isFreeNow)),
                if (_userPos != null) Marker(point: _userPos!, width: 40, height: 40, child: Container(decoration: BoxDecoration(color: Colors.indigo.shade800, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2.5)), child: const Icon(Icons.navigation, color: Colors.white, size: 20))),
              ]),
            ],
          ),
          Positioned(
            top: 12, left: 12, right: 12,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(address, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15), maxLines: 2, overflow: TextOverflow.ellipsis),
                    const Divider(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Distanza: $distLabel', style: const TextStyle(fontWeight: FontWeight.bold)),
                        Chip(backgroundColor: Colors.green.shade100, label: Text(etaLabel, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.green.shade900))),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
          child: Row(
            children: [
              Expanded(child: OutlinedButton.icon(icon: Icon(_followUser ? Icons.gps_fixed : Icons.gps_not_fixed), label: Text(_followUser ? 'Centrato' : 'Ricentra'), onPressed: () { setState(() => _followUser = true); if (_userPos != null) _mapController.move(_userPos!, 17.5); })),
              const SizedBox(width: 10),
              Expanded(child: ElevatedButton.icon(style: ElevatedButton.styleFrom(backgroundColor: Colors.green.shade700, foregroundColor: Colors.white), icon: const Icon(Icons.check_circle), label: const Text('Arrivato'), onPressed: () => Navigator.popUntil(context, (r) => r.isFirst))),
            ],
          ),
        ),
      ),
    );
  }
}

class FindMyCarScreen extends StatefulWidget {
  final SensorFusionEngine sensorEngine;
  final String backendBaseUrl;
  final String userId;
  const FindMyCarScreen({super.key, required this.sensorEngine, required this.backendBaseUrl, required this.userId});
  @override
  State<FindMyCarScreen> createState() => _FindMyCarScreenState();
}

class _FindMyCarScreenState extends State<FindMyCarScreen> {
  final MapController _mapController = MapController();
  LatLng? _carPos;
  LatLng? _carPosP1;
  LatLng? _carPosP2;
  LatLng? _userPos;
  bool _loadingRemote = false;
  bool _hasSecondaryCar = false;
  bool _carPosFromSlot2 = false;
  int _userLevel = 3;
  bool get _allowP2 => _userLevel >= 2;
  bool get _allowManualRelease => _userLevel >= 2;
  bool get _allowScheduledRelease => _userLevel == 3;
  bool _p2PrivacyHidden = false;
  int _p2PrivacyMacroRadiusM = 1000;
  String _p2PrivacyCompactTxt = "Parcheggio P2 registrato ma non visibile per privacy dell'altro utente (oltre {raggio} m di distanza).";
  String _p2PrivacyTitleTxt = "Parcheggio P2 registrato ma non visibile per privacy dell'altro utente";
  String _p2PrivacyBodyTxt = "La posizione apparirà automaticamente sulla mappa quando sarai entro {raggio} m dall'auto.";

  String _renderP2PrivacyText(String tpl) =>
      tpl.replaceAll('{raggio}', _p2PrivacyMacroRadiusM.toString()).replaceAll('{RAGGIO}', _p2PrivacyMacroRadiusM.toString());
  String _p1Label = 'P1';
  String _p2Label = 'P2';
  int _selectedSlot = 1;
  bool _p1LeavingSoon = false;
  int? _p1EtaMin;
  bool _p2LeavingSoon = false;
  int? _p2EtaMin;
  StreamSubscription<Position>? _findCarPosSub;
  Timer? _remotePollTimer;
  bool _initialRemoteCentered = false;

  LatLng? get _activeSlotCarPos {
    if (_allowP2 && _selectedSlot == 2 && _hasSecondaryCar) return _carPosP2;
    if (_carPosP1 != null) return _carPosP1;
    return _carPosFromSlot2 ? null : _carPos;
  }

  void _syncActiveCarPos() {
    if (_allowP2 && _selectedSlot == 2 && _hasSecondaryCar) {
      _carPos = _carPosP2;
      _carPosFromSlot2 = true;
    } else {
      _carPos = _carPosP1 ?? (_carPosFromSlot2 ? null : _carPos);
      _carPosFromSlot2 = false;
    }
  }

  void _applyUserLevel(int nextLvl, {bool triggerFetchIfUpgraded = false}) {
    final clean = nextLvl.clamp(1, 3);
    final prevLvl = _userLevel;
    _userLevel = clean;
    widget.sensorEngine.userLevel = clean;
    widget.sensorEngine.autoShareEnabled = (clean == 3);
    if (clean == 1 && widget.sensorEngine.activeCarSlot != 1) {
      widget.sensorEngine.selectActiveCarSlot(1);
    }
    if (!mounted) return;
    setState(() {
      if (!_allowP2) {
        _hasSecondaryCar = false;
        _carPosP2 = null;
        _p2LeavingSoon = false;
        _p2EtaMin = null;
        _p2PrivacyHidden = false;
        _selectedSlot = 1;
      } else {
        final lat2 = widget.sensorEngine.parkedLatP2;
        final lon2 = widget.sensorEngine.parkedLonP2;
        if (_carPosP2 == null && lat2 != null && lon2 != null) {
          _carPosP2 = LatLng(lat2, lon2);
        }
        _p2PrivacyHidden = widget.sensorEngine.p2HiddenByPrivacy;
      }
      _syncActiveCarPos();
    });
    if (triggerFetchIfUpgraded && prevLvl == 1 && clean >= 2) {
      _fetchMultiSpots(showSpinner: false);
    }
  }

  void _onNotifiedUserLevelChanged() {
    _applyUserLevel(UserIdentity.userLevelNotifier.value, triggerFetchIfUpgraded: true);
  }

  @override
  void initState() {
    super.initState();
    _userLevel = (UserIdentity.userLevelInitialized
            ? UserIdentity.userLevelNotifier.value
            : widget.sensorEngine.userLevel)
        .clamp(1, 3);
    widget.sensorEngine.userLevel = _userLevel;
    widget.sensorEngine.autoShareEnabled = (_userLevel == 3);
    final pLat = widget.sensorEngine.parkedLat;
    final pLon = widget.sensorEngine.parkedLon;
    _carPosP1 = (pLat != null && pLon != null) ? LatLng(pLat, pLon) : null;
    final p2Lat = widget.sensorEngine.parkedLatP2;
    final p2Lon = widget.sensorEngine.parkedLonP2;
    _carPosP2 = (_allowP2 && p2Lat != null && p2Lon != null) ? LatLng(p2Lat, p2Lon) : null;
    _p2PrivacyHidden = _allowP2 && widget.sensorEngine.p2HiddenByPrivacy;
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      final savedLvl = (p.getInt('user_level') ?? _userLevel).clamp(1, 3);
      UserIdentity.userLevelInitialized = true;
      UserIdentity.userLevelNotifier.value = savedLvl;
      setState(() {
        _p2PrivacyMacroRadiusM = p.getInt('r_geofence_rilascioprogrammato_m') ?? 1000;
        final c = p.getString('p2_privacy_banner_compact');
        final t = p.getString('p2_privacy_banner_title');
        final b = p.getString('p2_privacy_banner_body');
        if (c != null && c.trim().isNotEmpty) _p2PrivacyCompactTxt = c.trim();
        if (t != null && t.trim().isNotEmpty) _p2PrivacyTitleTxt = t.trim();
        if (b != null && b.trim().isNotEmpty) _p2PrivacyBodyTxt = b.trim();
      });
      _applyUserLevel(savedLvl);
    });
    _p1Label = widget.sensorEngine.primaryCarLabel;
    _p2Label = widget.sensorEngine.secondaryCarLabel;
    _selectedSlot = _allowP2
        ? ((widget.sensorEngine.isSlotLeavingSoon(2) && !widget.sensorEngine.isSlotLeavingSoon(1))
            ? 2
            : widget.sensorEngine.activeCarSlot)
        : 1;
    if (!_allowP2 && widget.sensorEngine.activeCarSlot != 1) {
      widget.sensorEngine.selectActiveCarSlot(1);
    }
    _syncActiveCarPos();
    final uLat = widget.sensorEngine.currentUserLat;
    final uLon = widget.sensorEngine.currentUserLon;
    if (uLat != null && uLon != null) _userPos = LatLng(uLat, uLon);
    UserIdentity.userLevelNotifier.addListener(_onNotifiedUserLevelChanged);
    widget.sensorEngine.addListener(_onEngineUpdate);
    widget.sensorEngine.requestImmediateRemoteSpotSync();
    _fetchMultiSpots(showSpinner: false);
    _remotePollTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted) _fetchMultiSpots(showSpinner: false);
    });
    _initPositions();
  }

  void _onEngineUpdate() {
    if (!mounted) return;
    final pLat = widget.sensorEngine.parkedLat;
    final pLon = widget.sensorEngine.parkedLon;
    _carPosP1 = (pLat != null && pLon != null) ? LatLng(pLat, pLon) : null;
    if (UserIdentity.userLevelInitialized) {
      _userLevel = UserIdentity.userLevelNotifier.value.clamp(1, 3);
      widget.sensorEngine.userLevel = _userLevel;
      widget.sensorEngine.autoShareEnabled = (_userLevel == 3);
    } else {
      _userLevel = widget.sensorEngine.userLevel.clamp(1, 3);
    }
    final p2Lat = widget.sensorEngine.parkedLatP2;
    final p2Lon = widget.sensorEngine.parkedLonP2;
    if (_allowP2) {
      _carPosP2 = (p2Lat != null && p2Lon != null) ? LatLng(p2Lat, p2Lon) : null;
      _p2PrivacyHidden = widget.sensorEngine.p2HiddenByPrivacy;
    } else {
      _hasSecondaryCar = false;
      _carPosP2 = null;
      _p2LeavingSoon = false;
      _p2EtaMin = null;
      _p2PrivacyHidden = false;
      _selectedSlot = 1;
    }
    _syncActiveCarPos();
    final uLat = widget.sensorEngine.currentUserLat;
    final uLon = widget.sensorEngine.currentUserLon;
    if (uLat != null && uLon != null) _userPos = LatLng(uLat, uLon);
    setState(() {});
  }

  Future<void> _fetchMultiSpots({double? lat, double? lon, bool showSpinner = false}) async {
    if (showSpinner && mounted) setState(() => _loadingRemote = true);
    try {
      final prefsForLvl = await SharedPreferences.getInstance();
      final int preHttpLvl = (prefsForLvl.getInt('user_level') ?? _userLevel).clamp(1, 3);
      UserIdentity.userLevelInitialized = true;
      if (UserIdentity.userLevelNotifier.value != preHttpLvl) {
        UserIdentity.userLevelNotifier.value = preHttpLvl;
      }
      if (mounted && _userLevel != preHttpLvl) {
        _applyUserLevel(preHttpLvl);
      }
      final qLat = lat ?? _userPos?.latitude;
      final qLon = lon ?? _userPos?.longitude;
      final locQuery = (qLat != null && qLon != null) ? '&lat=$qLat&lon=$qLon' : '';
      final res = await http.get(
        Uri.parse('${widget.backendBaseUrl}/api/parking/my-spot?userId=${Uri.encodeComponent(widget.userId)}$locQuery'),
      ).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200 && mounted) {
        final decoded = json.decode(res.body);
        if (decoded is Map) {
          final s1 = decoded['spotP1'] ?? decoded['spot'];
          final s2 = decoded['spotP2'];
          final sec = decoded['secondaryVehicle'] as Map?;
          final pri = decoded['primaryVehicle'] as Map?;
          final priv = decoded['p2Privacy'] as Map?;

          LatLng? nextP1;
          bool nextP1Leaving = false;
          int? nextP1Eta;
          if (s1 is Map && s1['latitude'] != null && s1['longitude'] != null) {
            final st1 = (s1['status'] ?? '').toString().toUpperCase();
            if (st1 == 'OCCUPIED' || st1 == 'LEAVING_SOON') {
              nextP1 = LatLng((s1['latitude'] as num).toDouble(), (s1['longitude'] as num).toDouble());
              nextP1Leaving = st1 == 'LEAVING_SOON';
              nextP1Eta = (s1['available_in_minutes'] as num?)?.toInt();
            }
          }

          LatLng? nextP2;
          bool nextP2Leaving = false;
          int? nextP2Eta;
          if (s2 is Map && s2['latitude'] != null && s2['longitude'] != null) {
            final st2 = (s2['status'] ?? '').toString().toUpperCase();
            if (st2 == 'OCCUPIED' || st2 == 'LEAVING_SOON') {
              nextP2 = LatLng((s2['latitude'] as num).toDouble(), (s2['longitude'] as num).toDouble());
              nextP2Leaving = st2 == 'LEAVING_SOON';
              nextP2Eta = (s2['available_in_minutes'] as num?)?.toInt();
            }
          }

          final LatLng? prevActivePos = _carPos;
          final bool keepPendingLocalP1 = widget.sensorEngine.hasRecentPendingLocalPark &&
              widget.sensorEngine.parkedLat != null &&
              widget.sensorEngine.parkedLon != null;
          final bool nextPrivacyHidden = priv != null && priv['reason'] == 'OUTSIDE_MACRO';
          final bool nextHasSec = sec != null && (sec['status'] == 'ACTIVE' || sec['status'] == 'SUSPENDED');

          final Map<dynamic, dynamic>? rawSp1 = (decoded['spotP1'] ?? decoded['spot']) is Map ? (decoded['spotP1'] ?? decoded['spot']) as Map : null;
          final Map<dynamic, dynamic>? rawSp2 = decoded['spotP2'] is Map ? decoded['spotP2'] as Map : null;
          final String curUidLower = (widget.userId.trim().isNotEmpty ? widget.userId : UserIdentity.currentUserId).trim().toLowerCase();
          final String relUid1 = (rawSp1?['releasing_user_id'] ?? '').toString().trim().toLowerCase();
          final String relUid2 = (rawSp2?['releasing_user_id'] ?? '').toString().trim().toLowerCase();
          final bool nextP1LeavingByMe = nextP1Leaving && (relUid1.isEmpty || relUid1 == curUidLower);
          final bool nextP2LeavingByMe = nextP2Leaving && (relUid2.isEmpty || relUid2 == curUidLower);

          if (!nextP1LeavingByMe && widget.sensorEngine.isSlotLeavingSoon(1) && widget.sensorEngine.canResetExpiredLeavingSoon) {
            widget.sensorEngine.resetExpiredReleaseConfirmation();
          } else if (!nextP2LeavingByMe && widget.sensorEngine.isSlotLeavingSoon(2) && widget.sensorEngine.canResetExpiredLeavingSoon) {
            widget.sensorEngine.resetExpiredReleaseConfirmation();
          }

          setState(() {
            if (keepPendingLocalP1) {
              _carPosP1 = LatLng(widget.sensorEngine.parkedLat!, widget.sensorEngine.parkedLon!);
            } else if (nextP1 != null) {
              _carPosP1 = nextP1;
            } else if (decoded.containsKey('spotP1') && widget.sensorEngine.autoShareEnabled) {
              _carPosP1 = null;
            }
            _p1LeavingSoon = nextP1Leaving;
            _p1EtaMin = nextP1Leaving ? nextP1Eta : null;

            final int effectiveLvl = (prefsForLvl.getInt('user_level') ?? UserIdentity.userLevelNotifier.value).clamp(1, 3);
            _userLevel = effectiveLvl;
            widget.sensorEngine.userLevel = effectiveLvl;
            widget.sensorEngine.autoShareEnabled = (effectiveLvl == 3);
            _hasSecondaryCar = _allowP2 && nextHasSec;
            _carPosP2 = _allowP2 ? nextP2 : null;
            _p2LeavingSoon = _allowP2 && nextP2Leaving;
            _p2EtaMin = (_allowP2 && nextP2Leaving) ? nextP2Eta : null;
            _p2PrivacyHidden = _allowP2 && nextPrivacyHidden;
            if (priv != null) {
              final mr = (priv['macroRadiusM'] as num?)?.toInt();
              if (mr != null && mr >= 100) _p2PrivacyMacroRadiusM = mr;
              final bc = priv['bannerCompact']?.toString().trim();
              final bt = priv['bannerTitle']?.toString().trim();
              final bb = priv['bannerBody']?.toString().trim();
              if (bc != null && bc.isNotEmpty) _p2PrivacyCompactTxt = bc;
              if (bt != null && bt.isNotEmpty) _p2PrivacyTitleTxt = bt;
              if (bb != null && bb.isNotEmpty) _p2PrivacyBodyTxt = bb;
              SharedPreferences.getInstance().then((p) {
                p.setInt('r_geofence_rilascioprogrammato_m', _p2PrivacyMacroRadiusM);
                p.setString('p2_privacy_banner_compact', _p2PrivacyCompactTxt);
                p.setString('p2_privacy_banner_title', _p2PrivacyTitleTxt);
                p.setString('p2_privacy_banner_body', _p2PrivacyBodyTxt);
              });
            }

            if (pri != null) {
              final b = (pri['brand'] ?? '').toString().trim();
              final m = (pri['model'] ?? '').toString().trim();
              _p1Label = [b, m].where((e) => e.isNotEmpty).join(' ');
              if (_p1Label.isEmpty) _p1Label = 'Auto P1';
            }
            if (sec != null) {
              final b2 = (sec['brand'] ?? '').toString().trim();
              final m2 = (sec['model'] ?? '').toString().trim();
              _p2Label = [b2, m2].where((e) => e.isNotEmpty).join(' ');
              if (_p2Label.isEmpty) _p2Label = 'Auto P2';
            }
            if (!_hasSecondaryCar && _selectedSlot == 2) {
              _selectedSlot = 1;
              widget.sensorEngine.selectActiveCarSlot(1);
            } else if (_hasSecondaryCar && nextP2LeavingByMe && !nextP1LeavingByMe && !_initialRemoteCentered) {
              _selectedSlot = 2;
              widget.sensorEngine.selectActiveCarSlot(2);
            }
            _syncActiveCarPos();
          });

          widget.sensorEngine.applyAuthoritativeRemoteSpots(
            hasSpotP1Key: decoded.containsKey('spotP1'),
            p1Lat: _carPosP1?.latitude,
            p1Lon: _carPosP1?.longitude,
            p1Leaving: nextP1LeavingByMe,
            p2Lat: nextP2?.latitude,
            p2Lon: nextP2?.longitude,
            p2Leaving: nextP2LeavingByMe,
            p2PrivacyHidden: nextPrivacyHidden,
            secondaryConfigured: sec != null && sec['status'] == 'ACTIVE',
            p1Label: _p1Label,
            p2Label: _p2Label,
          );

          final LatLng? updatedActivePos = _carPos;
          if (updatedActivePos != null) {
            final bool movedSignificantly = prevActivePos == null ||
                Geolocator.distanceBetween(
                      prevActivePos.latitude,
                      prevActivePos.longitude,
                      updatedActivePos.latitude,
                      updatedActivePos.longitude,
                    ) > 5.0;
            if (!_initialRemoteCentered || movedSignificantly) {
              _initialRemoteCentered = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted || _carPos == null) return;
                try {
                  _mapController.move(_carPos!, 17.5);
                } catch (_) {}
              });
            }
          }
        }
      }
    } catch (_) {}
    if (showSpinner && mounted) setState(() => _loadingRemote = false);
  }

  Future<void> _initPositions() async {
    try {
      final pos = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high);
      if (mounted) setState(() => _userPos = LatLng(pos.latitude, pos.longitude));
    } catch (_) {}
    _findCarPosSub ??= Geolocator.getPositionStream(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 15),
    ).listen((pos) {
      if (!mounted) return;
      setState(() => _userPos = LatLng(pos.latitude, pos.longitude));
      if (_hasSecondaryCar) {
        _fetchMultiSpots(lat: pos.latitude, lon: pos.longitude, showSpinner: false);
      }
    });
    await _fetchMultiSpots(lat: _userPos?.latitude, lon: _userPos?.longitude, showSpinner: _carPos == null);
    if (_carPos != null && mounted) {
      Future.delayed(const Duration(milliseconds: 200), () {
        if (mounted && _carPos != null) _mapController.move(_carPos!, 17.5);
      });
    }
  }

  bool _navMode = false;
  static const MethodChannel _navChannel = MethodChannel('parknow/bg_service');

  void _fitRouteOnMap() {
    if (_carPos == null) return;
    if (_userPos == null) { _mapController.move(_carPos!, 18.0); return; }
    final dist = Geolocator.distanceBetween(_userPos!.latitude, _userPos!.longitude, _carPos!.latitude, _carPos!.longitude);
    final mid = LatLng((_userPos!.latitude + _carPos!.latitude) / 2.0, (_userPos!.longitude + _carPos!.longitude) / 2.0);
    final double zoom = dist < 120 ? 18.0 : (dist < 300 ? 17.0 : (dist < 700 ? 16.0 : (dist < 1500 ? 15.0 : 14.0)));
    _mapController.move(mid, zoom);
  }

  Future<void> _launchExternalNav(String app) async {
    if (_carPos == null) return;
    try {
      await _navChannel.invokeMethod('openExternalNavigation', {
        'lat': _carPos!.latitude, 'lon': _carPos!.longitude, 'app': app,
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Impossibile aprire il navigatore esterno')));
      }
    }
  }

  void _openNavigationSheet(BuildContext context) {
    if (_carPos == null) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(child: Container(width: 40, height: 4, margin: const EdgeInsets.only(bottom: 16), decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
              const Text('Naviga al posto auto', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
              const SizedBox(height: 4),
              Text('Scegli se seguire il percorso in mappa o aprire un navigatore', style: TextStyle(fontSize: 13, color: Colors.grey.shade600)),
              const SizedBox(height: 16),
              _buildMeterActionTile(
                icon: Icons.route_rounded, iconColor: Colors.blue.shade700, bgColor: Colors.blue.shade50,
                title: _navMode ? 'Disattiva percorso in-app' : 'Percorso in-app',
                subtitle: _navMode ? 'Chiudi la linea blu sulla mappa ParkNow!' : 'Mostra linea blu, distanza e minuti a piedi qui',
                onTap: () { Navigator.pop(ctx); setState(() => _navMode = !_navMode); if (_navMode) { _fitRouteOnMap(); } else { _mapController.move(_carPos!, 17.5); } },
              ),
              const SizedBox(height: 10),
              _buildMeterActionTile(
                icon: Icons.map_rounded, iconColor: Colors.green.shade700, bgColor: Colors.green.shade50,
                title: 'Google Maps (a piedi)', subtitle: 'Avvia la guida pedonale verso la tua auto',
                onTap: () { Navigator.pop(ctx); _launchExternalNav('gmaps'); },
              ),
              const SizedBox(height: 10),
              _buildMeterActionTile(
                icon: Icons.near_me_rounded, iconColor: Colors.cyan.shade800, bgColor: Colors.cyan.shade50,
                title: 'Waze / Altro navigatore', subtitle: 'Apri su Waze o scegli un navigatore installato',
                onTap: () { Navigator.pop(ctx); _launchExternalNav('waze'); },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _shareParkingLocation(String target) async {
    if (_carPos == null) return;
    final latStr = _carPos!.latitude.toStringAsFixed(6);
    final lonStr = _carPos!.longitude.toStringAsFixed(6);
    final mapsUrl = 'https://maps.google.com/?q=$latStr,$lonStr';
    final shareText = 'Ecco la posizione del mio parcheggio (ParkNow!):\n$mapsUrl\nCoordinate: $latStr, $lonStr';
    if (target == 'copy') {
      await Clipboard.setData(ClipboardData(text: shareText));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.indigo.shade700,
            content: const Text('Posizione parcheggio copiata negli appunti'),
          ),
        );
      }
      return;
    }
    try {
      await const MethodChannel('parknow/bg_service').invokeMethod('shareParkingLocation', {
        'text': shareText,
        'subject': 'Posizione parcheggio ParkNow!',
        'target': target,
      });
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: shareText));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Impossibile aprire la condivisione: posizione copiata negli appunti.')),
        );
      }
    }
  }

  Future<void> _rectifyReleaseToOtherSlot(int targetSlot) async {
    final int currentSlot = _selectedSlot == 2 ? 2 : 1;
    if (targetSlot == currentSlot) return;
    final String fromLbl = currentSlot == 2 ? 'P2' : 'P1';
    final String toLbl = targetSlot == 2 ? 'P2' : 'P1';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text('Rettificare rilascio su $toLbl?'),
        content: Text(
          'Il rilascio attivo su $fromLbl verrà annullato e trasferito subito su $toLbl.\n\n'
          'Nota: se $fromLbl era già prenotato, potrebbe applicarsi la penalità anti-frode.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Annulla'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.deepOrange.shade600),
            onPressed: () => Navigator.pop(dCtx, true),
            child: Text('Sposta su $toLbl'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final res = await http.post(
        Uri.parse('${widget.backendBaseUrl}/api/parking/cancel-release'),
        headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: json.encode({
          'userId': widget.userId,
          'vehicleSlot': currentSlot,
          'cancelReason': 'USER_SLOT_RECTIFY',
        }),
      ).timeout(const Duration(seconds: 10));
      if (!mounted) return;
      if (res.statusCode == 200) {
        final body = json.decode(res.body);
        final bool wasReserved = body is Map && body['wasReserved'] == true;
        final int penalty = (body is Map && body['penaltyApplied'] is num)
            ? (body['penaltyApplied'] as num).toInt()
            : 0;
        await widget.sensorEngine.cancelManualReleaseLocal();
        if (!mounted) return;
        setState(() {
          if (currentSlot == 2) {
            _p2LeavingSoon = false;
            _p2EtaMin = null;
          } else {
            _p1LeavingSoon = false;
            _p1EtaMin = null;
          }
          _selectedSlot = targetSlot;
          widget.sensorEngine.selectActiveCarSlot(targetSlot);
          _syncActiveCarPos();
        });
        await widget.sensorEngine.confirmManualReleaseIntent(targetSlot);
        if (_carPos != null) {
          _mapController.move(_carPos!, 17.5);
        }
        await _fetchMultiSpots(showSpinner: false);
        if (!mounted) return;
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: wasReserved ? Colors.orange.shade800 : Colors.teal.shade700,
            content: Text(
              wasReserved && penalty > 0
                  ? 'Rilascio rettificato su $toLbl (penalità -$penalty crediti su $fromLbl già prenotato).'
                  : 'Rilascio rettificato: annullato su $fromLbl e attivato su $toLbl.',
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Impossibile rettificare il rilascio (HTTP ${res.statusCode}).')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Errore di rete durante la rettifica del rilascio.')),
        );
      }
    }
  }

  Future<void> _confirmAndCancelParking() async {
    final int slot = _selectedSlot;
    final String lbl = slot == 2 ? 'P2' : 'P1';
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text('Annulla parcheggio ($lbl)'),
        content: Text(
          'Vuoi rimuovere il pin del parcheggio $lbl?\n\n'
          'La posizione verrà cancellata senza condividere lo stallo con la community.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Mantieni'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Annulla parcheggio'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final res = await http.post(
        Uri.parse('${widget.backendBaseUrl}/api/parking/cancel-park'),
        headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: json.encode({
          'userId': widget.userId,
          'vehicleSlot': slot,
        }),
      );
      if (res.statusCode >= 200 && res.statusCode < 300) {
        await widget.sensorEngine.clearLocalParkingOnly(slot);
        if (!mounted) return;
        setState(() {
          if (slot == 2) {
            _carPosP2 = null;
            _p2LeavingSoon = false;
            _p2EtaMin = null;
          } else {
            _carPosP1 = null;
            _p1LeavingSoon = false;
            _p1EtaMin = null;
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Parcheggio $lbl annullato.')),
        );
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Impossibile annullare il parcheggio (HTTP ${res.statusCode}).')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Errore di rete durante l\'annullamento del parcheggio.')),
        );
      }
    }
  }

  void _openParkingPinSheet(BuildContext context) {
    if (_carPos == null) return;
    final latStr = _carPos!.latitude.toStringAsFixed(5);
    final lonStr = _carPos!.longitude.toStringAsFixed(5);
    final bool isActiveLeavingSoon = widget.sensorEngine.isSlotLeavingSoon(_selectedSlot) || (_selectedSlot == 2 ? _p2LeavingSoon : _p1LeavingSoon);
    final int otherSlot = _selectedSlot == 2 ? 1 : 2;
    final bool otherSlotAvailable = otherSlot == 2
        ? (_allowP2 && _carPosP2 != null && !_p2PrivacyHidden)
        : (_carPosP1 != null);
    final String currentLbl = _selectedSlot == 2 ? 'P2' : 'P1';
    final String otherLbl = otherSlot == 2 ? 'P2' : 'P1';
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(child: Container(width: 40, height: 4, margin: const EdgeInsets.only(bottom: 16), decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
                Text(
                  isActiveLeavingSoon ? 'Rilascio attivo ($currentLbl)' : 'Posizione parcheggio ($currentLbl)',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                ),
                const SizedBox(height: 4),
                Text('Coordinate: $latStr, $lonStr', style: TextStyle(fontSize: 13, color: Colors.grey.shade600)),
                const SizedBox(height: 16),
                if (_allowManualRelease && isActiveLeavingSoon) ...[
                  _buildMeterActionTile(
                    icon: Icons.cancel_outlined,
                    iconColor: Colors.red.shade700,
                    bgColor: Colors.red.shade50,
                    title: 'Annulla rilascio ($currentLbl)',
                    subtitle: 'Riporta lo stallo $currentLbl a occupato',
                    onTap: () { Navigator.pop(ctx); _confirmAndCancelRelease(); },
                  ),
                  if (otherSlotAvailable) ...[
                    const SizedBox(height: 10),
                    _buildMeterActionTile(
                      icon: Icons.swap_horiz_rounded,
                      iconColor: Colors.deepOrange.shade700,
                      bgColor: Colors.orange.shade50,
                      title: 'Rettifica rilascio su $otherLbl',
                      subtitle: 'Annulla su $currentLbl e attiva subito il rilascio su $otherLbl',
                      onTap: () { Navigator.pop(ctx); _rectifyReleaseToOtherSlot(otherSlot); },
                    ),
                  ],
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Divider(height: 1),
                  ),
                ] else ...[
                  _buildMeterActionTile(
                    icon: Icons.delete_outline_rounded,
                    iconColor: Colors.red.shade700,
                    bgColor: Colors.red.shade50,
                    title: 'Annulla parcheggio ($currentLbl)',
                    subtitle: 'Rimuovi il pin di sosta $currentLbl senza condividerlo',
                    onTap: () { Navigator.pop(ctx); _confirmAndCancelParking(); },
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Divider(height: 1),
                  ),
                ],
              _buildMeterActionTile(
                icon: Icons.share_rounded, iconColor: Colors.indigo.shade700, bgColor: Colors.indigo.shade50,
                title: 'Condividi posizione parcheggio',
                subtitle: 'WhatsApp, Telegram, Messaggi, Email e altre app',
                onTap: () { Navigator.pop(ctx); _shareParkingLocation('chooser'); },
              ),
              const SizedBox(height: 10),
              _buildMeterActionTile(
                icon: Icons.chat_rounded, iconColor: Colors.green.shade700, bgColor: Colors.green.shade50,
                title: 'Invia su WhatsApp',
                subtitle: 'Condividi subito il link Google Maps su WhatsApp',
                onTap: () { Navigator.pop(ctx); _shareParkingLocation('whatsapp'); },
              ),
              const SizedBox(height: 10),
              _buildMeterActionTile(
                icon: Icons.send_rounded, iconColor: Colors.lightBlue.shade700, bgColor: Colors.lightBlue.shade50,
                title: 'Invia su Telegram',
                subtitle: 'Condividi subito il link Google Maps su Telegram',
                onTap: () { Navigator.pop(ctx); _shareParkingLocation('telegram'); },
              ),
              const SizedBox(height: 10),
              _buildMeterActionTile(
                icon: Icons.copy_rounded, iconColor: Colors.blueGrey.shade700, bgColor: Colors.blueGrey.shade50,
                title: 'Copia link posizione',
                subtitle: 'Copia link Google Maps e coordinate negli appunti',
                onTap: () { Navigator.pop(ctx); _shareParkingLocation('copy'); },
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  void _openParkingMeterSheet(BuildContext context, bool showMins, bool isWindowPin, bool isWindowConfirmed) {
    if (!_allowManualRelease) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 2),
            content: Text('Gestione rilascio disattivata nel livello Beginner (solo promemoria privato P1).'),
          ),
        );
      return;
    }
    final bool hasActiveRelease = showMins || isWindowPin;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(child: Container(width: 40, height: 4, margin: const EdgeInsets.only(bottom: 16), decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
              const Text('Gestione parcheggio', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
              const SizedBox(height: 4),
              Text(
                showMins ? 'Rilascio in corso con ETA dinamico attivo' : (isWindowPin ? (isWindowConfirmed ? 'Finestra di rilascio confermata attiva' : 'Finestra programmata attiva (in attesa di conferma/uscita)') : 'Scegli come gestire il rilascio del tuo stallo'),
                style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 16),
              _buildMeterActionTile(
                icon: hasActiveRelease ? Icons.cancel_outlined : Icons.directions_car_filled_rounded,
                iconColor: hasActiveRelease ? Colors.red.shade700 : Colors.deepOrange.shade600,
                bgColor: hasActiveRelease ? Colors.red.shade50 : Colors.orange.shade50,
                title: hasActiveRelease ? 'Annulla rilascio in corso' : 'Libera parcheggio ora',
                subtitle: hasActiveRelease ? 'Riporta lo stallo a occupato (penalità se già prenotato)' : 'Segnala subito che stai per lasciare lo stallo',
                enabled: true,
                onTap: () async {
                  Navigator.pop(ctx);
                  if (hasActiveRelease) {
                    await _confirmAndCancelRelease();
                  } else {
                    await widget.sensorEngine.confirmManualReleaseIntent(_selectedSlot);
                    await _fetchMultiSpots(showSpinner: false);
                  }
                },
              ),
              const SizedBox(height: 10),
              _buildMeterActionTile(
                icon: Icons.schedule_rounded, iconColor: Colors.indigo.shade700, bgColor: Colors.indigo.shade50,
                title: 'Programma rilascio oggi',
                subtitle: !_allowScheduledRelease ? 'Funzionalità inclusa nel livello Pioneer' : (_selectedSlot == 1 ? 'Imposta un orario di partenza valido per oggi' : 'Disponibile solo su auto principale (P1)'),
                enabled: _allowScheduledRelease && _selectedSlot == 1,
                onTap: () { Navigator.pop(ctx); Navigator.push(context, MaterialPageRoute(builder: (_) => const ScheduledReleaseScreen(initialTabIndex: 0))); },
              ),
              const SizedBox(height: 10),
              _buildMeterActionTile(
                icon: Icons.event_repeat_rounded, iconColor: Colors.teal.shade700, bgColor: Colors.teal.shade50,
                title: 'Programmazione rilascio ricorrente',
                subtitle: !_allowScheduledRelease ? 'Funzionalità inclusa nel livello Pioneer' : (_selectedSlot == 1 ? 'Configura giorni e orari abituali della settimana' : 'Disponibile solo su auto principale (P1)'),
                enabled: _allowScheduledRelease && _selectedSlot == 1,
                onTap: () { Navigator.pop(ctx); Navigator.push(context, MaterialPageRoute(builder: (_) => const ScheduledReleaseScreen(initialTabIndex: 1))); },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmAndCancelRelease() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Annullare il rilascio?'),
        content: const Text(
          'Il tuo stallo tornerà occupato e non sarà più visibile sulla mappa.\n\n'
          'Attenzione: se un altro utente ha già prenotato questo stallo, verrà applicata la penalità anti-frode.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Mantieni rilascio'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Annulla rilascio'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final res = await http.post(
        Uri.parse('${widget.backendBaseUrl}/api/parking/cancel-release'),
        headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: json.encode({
          'userId': widget.userId,
          'vehicleSlot': _selectedSlot,
          'cancelReason': 'USER_MANUAL_CANCEL',
        }),
      ).timeout(const Duration(seconds: 10));
      if (!mounted) return;
      if (res.statusCode == 200) {
        final body = json.decode(res.body);
        final bool wasReserved = body is Map && body['wasReserved'] == true;
        final int penalty = (body is Map && body['penaltyApplied'] is num)
            ? (body['penaltyApplied'] as num).toInt()
            : 0;
        final int? newBal = (body is Map && body['newBalance'] is num)
            ? (body['newBalance'] as num).toInt()
            : null;
        await widget.sensorEngine.cancelManualReleaseLocal();
        if (!mounted) return;
        setState(() {
          if (_selectedSlot == 2) {
            _p2LeavingSoon = false;
            _p2EtaMin = null;
          } else {
            _p1LeavingSoon = false;
            _p1EtaMin = null;
          }
        });
        _fetchMultiSpots(showSpinner: false);
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: wasReserved ? Colors.red.shade700 : const Color(0xFF1E293B),
            content: Text(
              wasReserved && penalty > 0
                  ? 'Rilascio annullato. Stallo già prenotato: applicata penalità di -$penalty crediti${newBal != null ? " (Saldo: $newBal)" : ""}.'
                  : 'Rilascio annullato. Il tuo stallo è tornato occupato senza penalità.',
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Impossibile annullare il rilascio. Riprova.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Errore di connessione durante l\'annullamento.')),
        );
      }
    }
  }

  Widget _buildMeterActionTile({required IconData icon, required Color iconColor, required Color bgColor, required String title, required String subtitle, bool enabled = true, required VoidCallback onTap}) {
    return Material(
      color: enabled ? const Color(0xFFF8FAFC) : Colors.grey.shade100,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: enabled ? onTap : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.grey.shade200)),
          child: Row(
            children: [
              Container(width: 44, height: 44, decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(12)), child: Icon(icon, color: iconColor, size: 24)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: enabled ? const Color(0xFF0F172A) : Colors.grey.shade600)),
                    const SizedBox(height: 2),
                    Text(subtitle, style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: enabled ? Colors.grey.shade500 : Colors.grey.shade300),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _remotePollTimer?.cancel();
    _findCarPosSub?.cancel();
    UserIdentity.userLevelNotifier.removeListener(_onNotifiedUserLevelChanged);
    widget.sensorEngine.removeListener(_onEngineUpdate);
    super.dispose();
  }

  Widget _buildSlotPinWidget(int slot, LatLng pos) {
    final bool isP1 = slot == 1;
    final bool engLeaving = widget.sensorEngine.isSlotLeavingSoon(slot);
    final bool leaving = engLeaving || (isP1 ? _p1LeavingSoon : _p2LeavingSoon);
    final int? mins = engLeaving ? widget.sensorEngine.estimatedMinutesToRelease : (isP1 ? _p1EtaMin : _p2EtaMin);
    final bool isWindowPin = isP1 && (_allowScheduledRelease && widget.sensorEngine.isScheduledWindowPinActive);
    final bool isWindowConfirmed = isP1 && (_allowScheduledRelease && widget.sensorEngine.isScheduledWindowPinConfirmed);
    final bool isSelected = _selectedSlot == slot;

    Widget badge;
    if (leaving) {
      badge = buildMapSpotBadge(Colors.orange.shade600, mins: mins);
    } else if (isWindowPin && !isWindowConfirmed) {
      badge = buildMapSpotBadge(Colors.orange.shade600, customSymbol: '?');
    } else if (isWindowPin) {
      badge = buildMapSpotBadge(Colors.orange.shade600, emptyBadge: true);
    } else {
      badge = buildMapSpotBadge(
        isP1 ? Colors.indigo.shade700 : Colors.teal.shade700,
        customSymbol: _hasSecondaryCar ? (isP1 ? 'P1' : 'P2') : 'P',
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_hasSecondaryCar && _selectedSlot != slot) {
          setState(() {
            _selectedSlot = slot;
            widget.sensorEngine.selectActiveCarSlot(slot);
            _syncActiveCarPos();
          });
          _mapController.move(pos, 17.5);
          if (leaving) {
            _openParkingPinSheet(context);
          }
        } else {
          _openParkingPinSheet(context);
        }
      },
      child: Transform.scale(
        scale: isSelected ? 1.06 : 0.94,
        child: Tooltip(
          message: _hasSecondaryCar ? 'Auto ${isP1 ? "P1" : "P2"}: tocca per selezionare o condividere' : 'Tocca per condividere la posizione del parcheggio',
          child: badge,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final double? distMeters = (_carPos != null && _userPos != null)
        ? Geolocator.distanceBetween(_userPos!.latitude, _userPos!.longitude, _carPos!.latitude, _carPos!.longitude)
        : (_selectedSlot == 1 ? widget.sensorEngine.distanceFromCarMeters : null);
    final bool showMins = _allowManualRelease && (widget.sensorEngine.isSlotLeavingSoon(_selectedSlot) || (_selectedSlot == 1 ? _p1LeavingSoon : _p2LeavingSoon));
    final bool isWindowPin = _selectedSlot == 1 && (_allowScheduledRelease && widget.sensorEngine.isScheduledWindowPinActive);
    final bool isWindowConfirmed = _selectedSlot == 1 && (_allowScheduledRelease && widget.sensorEngine.isScheduledWindowPinConfirmed);
    final int? walkMin = distMeters != null ? (distMeters / 75.0).ceil().clamp(1, 99) : null;

    final LatLng? fallbackCenter = _carPos ?? _carPosP1 ?? (_allowP2 ? _carPosP2 : null);
    final bool p2PrivacyNoticeVisible = _allowP2 && _hasSecondaryCar && _carPosP2 == null && _p2PrivacyHidden;
    final bool showPrivacyBanner = p2PrivacyNoticeVisible && _selectedSlot == 2;

    return Scaffold(
      appBar: AppBar(
        title: Text(_hasSecondaryCar ? 'Trova le mie auto (P1 / P2)' : 'Trova la mia auto'),
        backgroundColor: Colors.indigo.shade800,
        foregroundColor: Colors.white,
      ),
      body: _loadingRemote
          ? const Center(child: CircularProgressIndicator())
          : (fallbackCenter == null && !p2PrivacyNoticeVisible)
              ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('Nessun parcheggio attivo', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                          if (_userLevel == 2) ...[
                            const SizedBox(height: 14),
                            ElevatedButton.icon(
                              onPressed: () async {
                                await widget.sensorEngine.simulateParkHere(slot: _selectedSlot);
                                await _fetchMultiSpots(showSpinner: false);
                              },
                              icon: const Icon(Icons.add_location_alt),
                              label: const Text('Fissa parcheggio qui'),
                            ),
                          ],
                        ],
                      ),
                    )
              : Stack(
                  children: [
                    if (fallbackCenter != null)
                      FlutterMap(
                        mapController: _mapController,
                        options: MapOptions(initialCenter: fallbackCenter, initialZoom: 17.5),
                        children: [
                          TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.example.parkadvisor_app'),
                          if (_navMode && _userPos != null && _carPos != null)
                            PolylineLayer(polylines: [Polyline(points: [_userPos!, _carPos!], color: (_hasSecondaryCar && _selectedSlot == 2) ? Colors.teal.shade600 : Colors.indigo.shade600, strokeWidth: 4.5)]),
                          MarkerLayer(markers: [
                            if (_userPos != null) Marker(point: _userPos!, width: 36, height: 36, child: const Icon(Icons.my_location, color: Colors.blue, size: 26)),
                            if (_carPosP1 != null)
                              Marker(
                                point: _carPosP1!,
                                width: 54,
                                height: 54,
                                child: _buildSlotPinWidget(1, _carPosP1!),
                              ),
                            if (_allowP2 && _carPosP2 != null)
                              Marker(
                                point: _carPosP2!,
                                width: 54,
                                height: 54,
                                child: _buildSlotPinWidget(2, _carPosP2!),
                              ),
                            if (_carPosP1 == null && (!_allowP2 || _carPosP2 == null) && _carPos != null)
                              Marker(
                                point: _carPos!,
                                width: 54,
                                height: 54,
                                child: _buildSlotPinWidget(_selectedSlot, _carPos!),
                              ),
                          ]),
                        ],
                      ),
                    Positioned(
                      top: 12, left: 14, right: 14,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_hasSecondaryCar)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: SegmentedButton<int>(
                                segments: [
                                  ButtonSegment<int>(value: 1, label: Text('P1 • $_p1Label', overflow: TextOverflow.ellipsis), icon: const Icon(Icons.directions_car, size: 16)),
                                  ButtonSegment<int>(value: 2, label: Text('P2 • $_p2Label', overflow: TextOverflow.ellipsis), icon: const Icon(Icons.directions_car_filled, size: 16)),
                                ],
                                selected: {_selectedSlot},
                                onSelectionChanged: (sel) {
                                  final next = sel.first;
                                  setState(() {
                                    _selectedSlot = next;
                                    widget.sensorEngine.selectActiveCarSlot(next);
                                    _syncActiveCarPos();
                                  });
                                  if (_carPos != null) _mapController.move(_carPos!, 17.5);
                                },
                              ),
                            ),
                          if (showPrivacyBanner)
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: Colors.amber.shade50,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: Colors.amber.shade400),
                                boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 6, offset: Offset(0, 2))],
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(Icons.lock_outline_rounded, size: 20, color: Colors.amber.shade900),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          _renderP2PrivacyText(_p2PrivacyTitleTxt),
                                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.amber.shade900),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          _renderP2PrivacyText(_p2PrivacyBodyTxt),
                                          style: TextStyle(fontSize: 12, color: Colors.amber.shade900),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else
                            Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                decoration: BoxDecoration(color: _navMode ? Colors.blue.shade700 : Colors.white.withOpacity(0.95), borderRadius: BorderRadius.circular(24), boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 8, offset: Offset(0, 2))]),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(_navMode ? Icons.directions_walk_rounded : Icons.directions_car_rounded, size: 18, color: _navMode ? Colors.white : ((_hasSecondaryCar && _selectedSlot == 2) ? Colors.teal.shade700 : Colors.indigo.shade700)),
                                    const SizedBox(width: 8),
                                    Text(
                                      _carPos == null
                                          ? 'Nessun parcheggio attivo su ${_selectedSlot == 2 ? "P2" : "P1"}'
                                          : (distMeters != null
                                              ? (_navMode
                                                  ? "${_hasSecondaryCar ? 'Verso P$_selectedSlot' : "Verso l'auto"}: ${distMeters.round()} m (~$walkMin min)"
                                                  : "${_hasSecondaryCar ? 'Distanza da P$_selectedSlot' : "Distanza dall'auto"}: ${distMeters.round()} m")
                                              : (_hasSecondaryCar ? 'Posizione P$_selectedSlot registrata' : 'Posizione auto registrata')),
                                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: _navMode ? Colors.white : const Color(0xFF0F172A)),
                                    ),
                                    if (_navMode) ...[
                                      const SizedBox(width: 10),
                                      GestureDetector(onTap: () => _launchExternalNav('gmaps'), child: const Icon(Icons.open_in_new_rounded, size: 18, color: Colors.white)),
                                      const SizedBox(width: 8),
                                      GestureDetector(onTap: () => setState(() => _navMode = false), child: const Icon(Icons.close_rounded, size: 18, color: Colors.white)),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          if (p2PrivacyNoticeVisible && !showPrivacyBanner) ...[
                            const SizedBox(height: 8),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: Colors.amber.shade50,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: Colors.amber.shade400),
                                boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 6, offset: Offset(0, 2))],
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.lock_outline_rounded, size: 18, color: Colors.amber.shade900),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _renderP2PrivacyText(_p2PrivacyCompactTxt),
                                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.amber.shade900),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Positioned(
                      left: 16, right: 16, bottom: MediaQuery.of(context).padding.bottom + 16,
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 320),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(color: Colors.white.withOpacity(0.97), borderRadius: BorderRadius.circular(22), border: Border.all(color: Colors.grey.shade200), boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 14, offset: Offset(0, 4))]),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SizedBox(
                                        width: double.infinity, height: 46,
                                        child: Tooltip(
                                          message: 'Naviga al posto auto',
                                          child: Material(
                                            color: _navMode ? Colors.blue.shade600 : const Color(0xFFE0ECFF),
                                            borderRadius: BorderRadius.circular(12),
                                            child: InkWell(
                                              borderRadius: BorderRadius.circular(12),
                                              onTap: () => _openNavigationSheet(context),
                                              child: Container(
                                                decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: _navMode ? Colors.blue.shade700 : Colors.blue.shade200)),
                                                child: Icon(Icons.navigation_rounded, color: _navMode ? Colors.white : Colors.blue.shade700, size: 26),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      SizedBox(
                                        width: double.infinity, height: 46,
                                        child: Tooltip(
                                          message: 'Centra auto',
                                          child: Material(
                                            color: const Color(0xFFE8EEF7),
                                            borderRadius: BorderRadius.circular(12),
                                            child: InkWell(
                                              borderRadius: BorderRadius.circular(12),
                                              onTap: () { if (_navMode) setState(() => _navMode = false); if (_carPos != null) _mapController.move(_carPos!, 18.0); },
                                              child: Container(
                                                decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.blueGrey.shade200)),
                                                child: const Icon(Icons.my_location_rounded, color: Color(0xFF0F172A), size: 24),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 14),
                                SizedBox(
                                  width: 102, height: 102,
                                  child: Tooltip(
                                    message: _allowManualRelease
                                        ? 'Gestione rilascio parcheggio'
                                        : 'Disattivato nel livello Beginner (solo promemoria privato P1)',
                                    child: Material(
                                      color: !_allowManualRelease
                                          ? Colors.grey.shade100
                                          : ((showMins || isWindowPin) ? Colors.orange.shade50 : Colors.white),
                                      borderRadius: BorderRadius.circular(18),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(18),
                                        splashFactory: !_allowManualRelease ? NoSplash.splashFactory : null,
                                        highlightColor: !_allowManualRelease ? Colors.transparent : null,
                                        onTap: () => _openParkingMeterSheet(context, showMins, isWindowPin, isWindowConfirmed),
                                        child: Stack(
                                          children: [
                                            Container(
                                              decoration: BoxDecoration(
                                                borderRadius: BorderRadius.circular(18),
                                                border: Border.all(
                                                  color: !_allowManualRelease
                                                      ? Colors.grey.shade400
                                                      : ((showMins || isWindowPin) ? Colors.orange.shade600 : const Color(0xFF1E293B)),
                                                  width: 2,
                                                ),
                                              ),
                                              alignment: Alignment.center,
                                              child: _ParkingMeterIcon(
                                                size: 68,
                                                color: !_allowManualRelease
                                                    ? Colors.grey.shade400
                                                    : ((showMins || isWindowPin) ? Colors.orange.shade800 : const Color(0xFF0F172A)),
                                              ),
                                            ),
                                            if (!_allowManualRelease)
                                              Positioned(
                                                top: 6,
                                                right: 6,
                                                child: Container(
                                                  padding: const EdgeInsets.all(3),
                                                  decoration: BoxDecoration(
                                                    color: Colors.grey.shade600,
                                                    shape: BoxShape.circle,
                                                    border: Border.all(color: Colors.white, width: 1.5),
                                                  ),
                                                  child: const Icon(Icons.lock_rounded, size: 12, color: Colors.white),
                                                ),
                                              )
                                            else if (showMins || isWindowPin)
                                              Positioned(
                                                top: 8, right: 8,
                                                child: Container(width: 11, height: 11, decoration: BoxDecoration(color: Colors.orange.shade700, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 1.5))),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }
}

class _ParkingMeterIcon extends StatelessWidget {
  final double size;
  final Color color;
  const _ParkingMeterIcon({this.size = 64, this.color = const Color(0xFF0F172A)});
  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _ParkingMeterPainter(color));
}

class _ParkingMeterPainter extends CustomPainter {
  final Color color;
  const _ParkingMeterPainter(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final fill = Paint()..color = color..style = PaintingStyle.fill;
    final body = Path()
      ..moveTo(w * 0.22, h * 0.14)..quadraticBezierTo(w * 0.50, h * 0.06, w * 0.78, h * 0.14)
      ..quadraticBezierTo(w * 0.86, h * 0.17, w * 0.85, h * 0.28)..lineTo(w * 0.76, h * 0.68)
      ..quadraticBezierTo(w * 0.74, h * 0.76, w * 0.64, h * 0.76)..lineTo(w * 0.36, h * 0.76)
      ..quadraticBezierTo(w * 0.26, h * 0.76, w * 0.24, h * 0.68)..lineTo(w * 0.15, h * 0.28)
      ..quadraticBezierTo(w * 0.14, h * 0.17, w * 0.22, h * 0.14)..close();
    canvas.drawPath(body, fill);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.43, h * 0.78, w * 0.14, h * 0.16), Radius.circular(w * 0.04)), fill);
    final dial = Path()
      ..moveTo(w * 0.25, h * 0.34)..quadraticBezierTo(w * 0.50, h * 0.20, w * 0.75, h * 0.34)
      ..lineTo(w * 0.70, h * 0.47)..quadraticBezierTo(w * 0.50, h * 0.37, w * 0.30, h * 0.47)..close();
    canvas.drawPath(dial, Paint()..color = Colors.white..style = PaintingStyle.fill);
    final tick = Paint()..color = color..strokeWidth = w * 0.032..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.36, h * 0.34), Offset(w * 0.38, h * 0.40), tick);
    canvas.drawLine(Offset(w * 0.64, h * 0.34), Offset(w * 0.62, h * 0.40), tick);
    canvas.drawLine(Offset(w * 0.50, h * 0.30), Offset(w * 0.50, h * 0.40), tick);
    canvas.drawLine(Offset(w * 0.56, h * 0.60), Offset(w * 0.68, h * 0.60), Paint()..color = Colors.white..strokeWidth = w * 0.042..strokeCap = StrokeCap.round);
  }
  @override
  bool shouldRepaint(covariant _ParkingMeterPainter oldDelegate) => oldDelegate.color != color;
}
