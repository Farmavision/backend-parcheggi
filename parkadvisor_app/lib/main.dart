import 'package:geolocator/geolocator.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'vehicle_avatar.dart';
import 'mandatory_onboarding_screen.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'map_modes_screen.dart';
import 'profile_screen.dart';
import 'my_cars_screen.dart';
import 'credits_screen.dart';
import 'sensor_fusion_engine.dart';
import 'notification_service.dart';
import 'user_identity.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await UserIdentity.getOrCreateUserId();
  await NotificationService().init();
  runApp(const ParkNowApp());
}

class ParkNowApp extends StatelessWidget {
  const ParkNowApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ParkNow!',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo), useMaterial3: true),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const String _backendBaseUrl = 'https://parknow-api.onrender.com';
  String _userId = UserIdentity.currentUserId;

  late SensorFusionEngine _sensorEngine;
  int _searchRadiusM = 500;
  int _creditsBalance = 50;
  Timer? _antiFraudWatchTimer;
  bool _onboardingCheckDone = false;
  bool _isOnboardingComplete = false;
  bool _sensorInitialized = false;
  OnboardingStatus _onboardingStatus = const OnboardingStatus();

  Map<String, String> get _headers => {'Content-Type': 'application/json', 'Accept': 'application/json'};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _sensorEngine = SensorFusionEngine(
      onCarParked: _handleCarParked,
      onApproachingCar100m: _handleApproachingCar100m,
      onManualReleaseConfirmed: _handleManualReleaseConfirmed,
      onEtaUpdated: _handleEtaUpdated,
      onCarReleased: _handleCarReleased,
      onNativeParkingCleared: _handleNativeParkingCleared,
      onAutoShareSkipped: _handleAutoShareSkipped,
      onUnknownWifiDetected: _promptSaveUnknownWifi,
      onUnknownBluetoothDetected: _promptSaveUnknownBluetooth,
      onPromptAreYouInCar: _promptAreYouInCar,
    );
    _sensorEngine.addListener(() {
      if (!mounted) return;
      setState(() {});
      _syncDepartureFullScreenAlert();
      _syncReleaseAlertDismissal();
    });
    UserIdentity.notifier.addListener(_onIdentityChanged);
    UserIdentity.remoteDeletedToastNotifier.addListener(_onRemoteDeletedToast);
    _initApp();
    _antiFraudWatchTimer = Timer.periodic(const Duration(seconds: 15), (_) => _checkPendingReleaseExpiration());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _sensorEngine.setAppForegroundState(true);
      _syncDepartureFullScreenAlert();
      unawaited(_loadLocalAndRemoteUser());
    } else if (state == AppLifecycleState.paused) {
      _sensorEngine.setAppForegroundState(false);
    }
  }

  void _onRemoteDeletedToast() {
    final freshId = UserIdentity.remoteDeletedToastNotifier.value;
    if (freshId == null || freshId.isEmpty || !mounted) return;
    UserIdentity.remoteDeletedToastNotifier.value = null;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: Colors.orange.shade900,
        duration: const Duration(seconds: 5),
        content: Text('Profilo precedente rimosso da Admin. Creato nuovo account pulito: $freshId'),
      ),
    );
  }

  Future<void> _onIdentityChanged() async {
    final nextId = UserIdentity.notifier.value;
    if (nextId.isNotEmpty && nextId != _userId && mounted) {
      setState(() {
        _userId = nextId;
        _creditsBalance = 50;
        _onboardingCheckDone = false;
        _isOnboardingComplete = false;
      });
      await _sensorEngine.resetForAccountSwitch(nextId);
      await _refreshOnboardingGate(syncSensorsIfReady: true);
    }
  }

  Future<void> _showFirstLaunchWelcomeIfNeeded() async {
    if (!UserIdentity.needsFirstLaunchChoice || !mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
        icon: Icon(Icons.directions_car_filled, color: Colors.indigo.shade800, size: 38),
        title: const Text('Benvenuto su ParkNow!'),
        content: Text(
          "Questo dispositivo è stato inizializzato con il nuovo ID personale:\n\n$_userId\n\n"
          "Vuoi iniziare come nuovo utente oppure recuperare un account già registrato tramite la tua email?",
          style: const TextStyle(fontSize: 13.5),
        ),
        actions: [
          OutlinedButton.icon(
            onPressed: () async {
              Navigator.pop(ctx);
              if (!mounted) return;
              final rec = await UserIdentity.showEmailRecoveryDialog(context, _backendBaseUrl);
              if (rec == null) {
                await UserIdentity.confirmStartAsNewUser();
                await _loadLocalAndRemoteUser();
              }
            },
            icon: const Icon(Icons.mail_lock_outlined, size: 18),
            label: const Text('Recupera Account via Email'),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await UserIdentity.confirmStartAsNewUser();
              await _loadLocalAndRemoteUser();
            },
            child: const Text('Inizia come Nuovo Utente'),
          ),
        ],
      ),
      ),
    );
  }

  Future<void> _loadLocalAndRemoteUser() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _searchRadiusM = prefs.getInt('search_radius_m') ?? 500;
        _creditsBalance = prefs.getInt('credits_balance') ?? 50;
      });
    }
    if (UserIdentity.needsFirstLaunchChoice || _userId.isEmpty) return;
    try {
      final res = await http
          .get(Uri.parse('$_backendBaseUrl/api/user/profile?userId=$_userId'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 410 && mounted) {
        final deletedId = _userId;
        if (_sensorInitialized && !SensorFusionEngine.initialPermissionsCompleter.isCompleted) {
          await SensorFusionEngine.initialPermissionsCompleter.future.timeout(const Duration(seconds: 4), onTimeout: () {});
        }
        await UserIdentity.handleRemoteAccountDeleted(deletedId);
        return;
      }
      if (res.statusCode == 200 && mounted) {
        final data = json.decode(res.body);
        final remoteBal = (data['credits_balance'] as num?)?.toInt();
        final remoteRad = (data['search_radius_m'] as num?)?.toInt();
        final remoteLvl = (data['user_level'] as num?)?.toInt();
        final remoteLvlNames = data['user_level_names'] as Map?;
        final remoteEmail = (data['email'] ?? '').toString().trim();
        final remotePhone = (data['phone_number'] ?? '').toString().trim();
        final remoteBrand = (data['car_brand'] ?? '').toString().trim();
        final remoteModel = (data['car_model'] ?? '').toString().trim();
        final remoteColor = (data['car_color'] ?? '').toString().trim();
        final encPlate = (data['car_plate_encrypted'] ?? '').toString().trim();
        String decodedPlate = '';
        if (encPlate.isNotEmpty) {
          try {
            decodedPlate = utf8.decode(base64Decode(encPlate)).trim().toUpperCase();
          } catch (_) {}
        }

        if (remoteEmail.isNotEmpty) await prefs.setString('user_email', remoteEmail);
        if (data.containsKey('email_verified')) {
          await prefs.setBool('email_verified', data['email_verified'] == true);
        }
        if (remotePhone.isNotEmpty) await prefs.setString('user_phone', remotePhone);
        if (remoteBrand.isNotEmpty) await prefs.setString('car_brand', remoteBrand);
        if (remoteModel.isNotEmpty) await prefs.setString('car_model', remoteModel);
        if (remoteColor.isNotEmpty) await prefs.setString('car_color', remoteColor);
        if (decodedPlate.isNotEmpty) await prefs.setString('car_plate', decodedPlate);

        if (remoteBal != null) {
          await prefs.setInt('credits_balance', remoteBal);
          setState(() => _creditsBalance = remoteBal);
        }
        if (remoteRad != null) {
          await prefs.setInt('search_radius_m', remoteRad);
          setState(() => _searchRadiusM = remoteRad);
        }
        if (remoteLvl != null && remoteLvl >= 1 && remoteLvl <= 3) {
          await prefs.setInt('user_level', remoteLvl);
          await prefs.setBool('auto_share_enabled', remoteLvl == 3);
        }
        if (remoteLvlNames != null) {
          for (final k in const ['1', '2', '3']) {
            final val = (remoteLvlNames[k] ?? '').toString().trim();
            if (val.isNotEmpty) await prefs.setString('user_level_${k}_name', val);
          }
        }
        if (remoteLvl != null && remoteLvl >= 1 && remoteLvl <= 3) {
          try {
            await const MethodChannel('parknow/bg_service').invokeMethod('syncConfigToNative', {
              'userLevel': remoteLvl,
              'autoShareEnabled': remoteLvl == 3,
            });
          } catch (_) {}
        }
      }
    } catch (_) {}

    try {
      final vRes = await http
          .get(Uri.parse('$_backendBaseUrl/api/vehicles/my?userId=${Uri.encodeComponent(_userId)}'))
          .timeout(const Duration(seconds: 8));
      if (vRes.statusCode == 200) {
        final vData = json.decode(vRes.body);
        if (vData is Map) {
          final dynamic rawPri = vData['primaryVehicle'] ?? vData['primaryCar'] ?? vData['primary'];
          if (rawPri is Map) {
            final b = (rawPri['brand'] ?? rawPri['carBrand'] ?? '').toString().trim();
            final m = (rawPri['model'] ?? rawPri['carModel'] ?? '').toString().trim();
            final cust = (rawPri['customMakeModel'] ?? rawPri['custom_make_model'] ?? '').toString().trim();
            final p = (rawPri['plate'] ?? rawPri['carPlate'] ?? '').toString().trim().toUpperCase();
            final dynamic rawLb = rawPri['lengthBand'] ?? rawPri['length_band'];
            final int? lb = rawLb is num ? rawLb.toInt() : int.tryParse(rawLb?.toString() ?? '');
            if (b.isNotEmpty) await prefs.setString('car_brand', b);
            if (m.isNotEmpty) await prefs.setString('car_model', m);
            if (cust.isNotEmpty) await prefs.setString('car_custom_make_model', cust);
            if (p.isNotEmpty) await prefs.setString('car_plate', p);
            if (lb != null && lb >= 1 && lb <= 5) await prefs.setInt('car_length_band', lb);
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _ensureSensorEngineStarted() async {
    if (_sensorInitialized) return;
    _sensorInitialized = true;
    await _sensorEngine.initialize();
    if (mounted) {
      _syncDepartureFullScreenAlert();
    }
    try {
      await Future.delayed(const Duration(milliseconds: 500));
      if (!_sensorEngine.departureCountdownActive) {
        await const MethodChannel('parknow/bg_service').invokeMethod('requestFullScreenIntentPermission');
      }
    } catch (_) {}
  }

  Future<void> _refreshOnboardingGate({bool syncSensorsIfReady = false}) async {
    await _loadLocalAndRemoteUser();
    final st = await OnboardingStatus.fromPrefs();
    final bool ready = st.isComplete && !UserIdentity.needsFirstLaunchChoice;
    if (mounted) {
      setState(() {
        _onboardingStatus = st;
        _isOnboardingComplete = ready;
        _onboardingCheckDone = true;
      });
    }
    if (ready && syncSensorsIfReady) {
      if (_sensorInitialized) {
        await _sensorEngine.reloadUserPreferences();
      } else {
        await _ensureSensorEngineStarted();
      }
    }
  }

  Future<void> _initApp() async {
    final localStatus = await OnboardingStatus.fromPrefs();
    if (localStatus.isComplete && !UserIdentity.needsFirstLaunchChoice) {
      if (mounted) {
        setState(() {
          _onboardingStatus = localStatus;
          _isOnboardingComplete = true;
          _onboardingCheckDone = true;
        });
      }
      unawaited(_loadLocalAndRemoteUser());
      await _ensureSensorEngineStarted();
      return;
    }

    if (UserIdentity.needsFirstLaunchChoice && mounted) {
      await Future<void>.delayed(const Duration(milliseconds: 80));
      if (mounted) {
        await _showFirstLaunchWelcomeIfNeeded();
      }
    }
    await _refreshOnboardingGate(syncSensorsIfReady: true);
  }

  Future<void> _checkPendingReleaseExpiration() async {
    if (!mounted || !_sensorEngine.isManualReleaseConfirmed || _sensorEngine.isScheduledWindowPinActive) return;
    if (!_sensorEngine.canResetExpiredLeavingSoon) return;
    try {
      final relSlot = _sensorEngine.manualReleaseSlot;
      final uLat = _sensorEngine.currentUserLat;
      final uLon = _sensorEngine.currentUserLon;
      final locQ = (uLat != null && uLon != null) ? '&lat=$uLat&lon=$uLon' : '';
      final res = await http
          .get(Uri.parse('$_backendBaseUrl/api/parking/my-spot?userId=$_userId$locQ'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200 && mounted) {
        final decoded = json.decode(res.body);
        if (relSlot == 2 && decoded['p2Privacy'] is Map && decoded['p2Privacy']['reason'] == 'LOCATION_REQUIRED') return;
        final spot = relSlot == 2 ? decoded['spotP2'] : (decoded['spotP1'] ?? decoded['spot']);
        if (spot == null) {
          _sensorEngine.resetExpiredReleaseConfirmation();
          await _loadLocalAndRemoteUser();
        } else if (spot['status'] == 'OCCUPIED') {
          final prevBalance = _creditsBalance;
          _sensorEngine.resetExpiredReleaseConfirmation();
          await _loadLocalAndRemoteUser();
          if (mounted && _creditsBalance < prevBalance) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                backgroundColor: Colors.red.shade700,
                content: Text('Anti-frode: stallo non liberato entro il limite. Penalità applicata (Saldo: $_creditsBalance).'),
              ),
            );
          }
        }
      }
    } catch (_) {}
  }

  void _promptSaveUnknownWifi(String ssid) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.wifi, color: Colors.indigo, size: 32),
        title: const Text('Nuova rete Wi-Fi rilevata'),
        content: Text('Sei connesso a "$ssid". Vuoi registrarla come Casa o Lavoro?'),
        actions: [
          TextButton(onPressed: () { _sensorEngine.ignoreWifi(ssid); Navigator.pop(ctx); }, child: const Text('Ignora')),
          OutlinedButton(onPressed: () async { await _sensorEngine.saveWifiAsWork(ssid); if (ctx.mounted) Navigator.pop(ctx); }, child: const Text('Lavoro')),
          ElevatedButton(onPressed: () async { await _sensorEngine.saveWifiAsHome(ssid); if (ctx.mounted) Navigator.pop(ctx); }, child: const Text('Casa')),
        ],
      ),
    );
  }

  void _promptSaveUnknownBluetooth(String mac, String name) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.directions_car, color: Colors.indigo, size: 32),
        title: const Text('Nuovo dispositivo Bluetooth'),
        content: Text('Collegato a "$name" ($mac). È la tua auto?'),
        actions: [
          TextButton(onPressed: () { _sensorEngine.ignoreBluetoothDevice(mac); Navigator.pop(ctx); }, child: const Text('Ignora')),
          ElevatedButton(onPressed: () async { await _sensorEngine.setCarBluetoothDevice(mac, name); if (ctx.mounted) Navigator.pop(ctx); }, child: const Text('Sì, è la mia auto')),
        ],
      ),
    );
  }

  bool _isDepartureAlertOpen = false;
  BuildContext? _departureAlertCtx;

  String _departureSourceLabel(String src) {
    switch (src) {
      case 'bt':
        return 'Connessione Bluetooth Auto rilevata';
      case 'charging':
        return 'Ricarica in auto (USB / Induttiva) rilevata';
      case 'gps':
        return 'Movimento veicolare GPS rilevato';
      default:
        return 'Ingresso in auto rilevato';
    }
  }

  void _syncDepartureFullScreenAlert() {
    if (!mounted) return;
    if (_sensorEngine.departureCountdownActive && !_isDepartureAlertOpen) {
      _isDepartureAlertOpen = true;
      HapticFeedback.heavyImpact();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_sensorEngine.departureCountdownActive) {
          _isDepartureAlertOpen = false;
          return;
        }
        showGeneralDialog(
          context: context,
          useRootNavigator: true,
          barrierDismissible: false,
          barrierColor: const Color(0xF2121629),
          transitionDuration: const Duration(milliseconds: 220),
          pageBuilder: (dlgCtx, _, __) {
            _departureAlertCtx = dlgCtx;
            return PopScope(
              canPop: false,
              child: Scaffold(
                backgroundColor: const Color(0xFF121629),
                body: SafeArea(
                  child: AnimatedBuilder(
                    animation: _sensorEngine,
                    builder: (context, _) {
                      final total = _sensorEngine.tCountdownSec > 0 ? _sensorEngine.tCountdownSec : 30;
                      final rem = _sensorEngine.departureCountdownSec.clamp(0, total);
                      final progress = total > 0 ? rem / total : 0.0;
                      final srcLabel = _departureSourceLabel(_sensorEngine.departureTriggerSource);
                      final isL2OptIn = _sensorEngine.departurePromptMode == 'L2_OPT_IN_YES_ONLY';
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: Colors.indigoAccent.withOpacity(0.22),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(color: Colors.indigoAccent.withOpacity(0.6)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.directions_car_filled, color: Colors.amberAccent, size: 18),
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: Text(
                                          srcLabel,
                                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                                          textAlign: TextAlign.center,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 28),
                                // [LIVE_NOTIFICATIONS_V1]
                                Text(
                                  _sensorEngine.departureCountdownTitle.replaceAll('{sec}', '$rem'),
                                  style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.bold, height: 1.2),
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  _sensorEngine.departureCountdownBody.replaceAll('{sec}', '$rem'),
                                  style: const TextStyle(color: Colors.white70, fontSize: 15, height: 1.4),
                                  textAlign: TextAlign.center,
                                ),
                              ],
                            ),
                            SizedBox(
                              width: 190,
                              height: 190,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  SizedBox(
                                    width: 190,
                                    height: 190,
                                    child: CircularProgressIndicator(
                                      value: progress,
                                      strokeWidth: 12,
                                      backgroundColor: Colors.white12,
                                      valueColor: AlwaysStoppedAnimation<Color>(
                                        rem <= 10 ? Colors.redAccent : Colors.amberAccent,
                                      ),
                                    ),
                                  ),
                                  if (isL2OptIn)
                                    SizedBox(
                                      width: 156,
                                      height: 156,
                                      child: ElevatedButton(
                                        style: ElevatedButton.styleFrom(
                                          shape: const CircleBorder(),
                                          backgroundColor: Colors.green.shade600,
                                          foregroundColor: Colors.white,
                                          elevation: 8,
                                        ),
                                        onPressed: () async {
                                          await _sensorEngine.confirmUserInCarFromPrompt();
                                        },
                                        child: Column(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            const Text('SÌ', style: TextStyle(fontSize: 38, fontWeight: FontWeight.w900)),
                                            Text('${rem}s', style: const TextStyle(fontSize: 14, color: Colors.white70)),
                                          ],
                                        ),
                                      ),
                                    )
                                  else
                                    Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '$rem',
                                          style: const TextStyle(color: Colors.white, fontSize: 64, fontWeight: FontWeight.w900),
                                        ),
                                        const Text(
                                          'secondi',
                                          style: TextStyle(color: Colors.white60, fontSize: 15, letterSpacing: 1.1),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                            if (!isL2OptIn)
                              Column(
                                children: [
                                  const Text(
                                    'Non sei in auto? Premi il tasto qui sotto per annullare:',
                                  style: TextStyle(color: Colors.white60, fontSize: 13),
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 14),
                                SizedBox(
                                  width: double.infinity,
                                  height: 62,
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.red.shade600,
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                      elevation: 6,
                                    ),
                                    onPressed: () async {
                                      await _sensorEngine.denyDepartureCountdown();
                                    },
                                    icon: const Icon(Icons.close_rounded, size: 28),
                                    label: const Text(
                                      'NEGA',
                                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: 1.5),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            );
          },
        ).whenComplete(() {
          _isDepartureAlertOpen = false;
          _departureAlertCtx = null;
        });
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    } else if (!_sensorEngine.departureCountdownActive && _isDepartureAlertOpen) {
      final ctx = _departureAlertCtx;
      _departureAlertCtx = null;
      _isDepartureAlertOpen = false;
      if (ctx != null && ctx.mounted) {
        Navigator.of(ctx).pop();
      }
    }
  }

  void _promptAreYouInCar() {
    if (!mounted) return;
    SystemSound.play(SystemSoundType.alert);
    HapticFeedback.mediumImpact();
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.directions_car, color: Colors.deepPurple, size: 34),
        title: const Text('Sei in auto?'),
        content: const Text('Rilevato spostamento superiore a 10 km/h senza Bluetooth auto collegato.'),
        actions: [
          TextButton(
            onPressed: () {
              _sensorEngine.dismissUserInCarPrompt();
              Navigator.pop(ctx);
            },
            child: const Text('No'),
          ),
          ElevatedButton(
            onPressed: () async {
              await _sensorEngine.confirmUserInCarFromPrompt();
              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) _promptDidYouLeaveParking();
            },
            child: const Text('Sì, sono in auto'),
          ),
        ],
      ),
    );
  }

  void _promptDidYouLeaveParking() {
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.local_parking, color: Colors.orange, size: 34),
        title: const Text('Hai appena lasciato il parcheggio?'),
        content: const Text('Confermi di aver lasciato lo stallo così da avviare la segnalazione di rilascio?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('No'),
          ),
          ElevatedButton(
            onPressed: () async {
              if (ctx.mounted) Navigator.pop(ctx);
              await _sensorEngine.confirmParkingLeftFromPrompt();
            },
            child: const Text('Sì, libera parcheggio'),
          ),
        ],
      ),
    );
  }

  Future<void> _handleCarParked(double lat, double lon, String method, {int vehicleSlot = 1}) async {
    try {
      final int effSlot = vehicleSlot == 2 ? 2 : 1;
      final res = await http
          .post(
            Uri.parse('$_backendBaseUrl/api/parking/park'),
            headers: _headers,
            body: json.encode({
              'userId': _userId,
              'vehicleSlot': effSlot,
              'latitude': lat,
              'longitude': lon,
              'detectionMethod': method,
            }),
          )
          .timeout(const Duration(seconds: 6));
      if (res.statusCode >= 400 && mounted) {
        final msg = (json.decode(res.body)['error'] ?? 'Errore registrazione parcheggio').toString();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: Colors.red.shade700, content: Text(msg)),
        );
      }
    } catch (_) {}
  }

  Future<void> _manualFixParkingForSlot(int slot) async {
    final int effSlot = (slot == 2 && _sensorEngine.hasSecondaryCarConfigured) ? 2 : 1;
    final String carLbl = effSlot == 2 ? _sensorEngine.secondaryCarLabel : _sensorEngine.primaryCarLabel;
    if (_sensorEngine.isCoMoving) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bloccato: sei in Co-Movimento. Sgancia prima il co-movimento.')),
        );
      }
      return;
    }
    await _sensorEngine.manualParkHere(slot: effSlot);
    _loadLocalAndRemoteUser();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF0F9D73),
          content: Text('Fix parcheggio salvato per P$effSlot • $carLbl.'),
        ),
      );
    }
  }

  Future<void> _confirmAndCancelParkingForSlot(int slot) async {
    final int effSlot = (slot == 2 && _sensorEngine.hasSecondaryCarConfigured) ? 2 : 1;
    final String carLbl = effSlot == 2 ? _sensorEngine.secondaryCarLabel : _sensorEngine.primaryCarLabel;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text('Cancella parcheggio (P$effSlot)'),
        content: Text(
          'Vuoi rimuovere il pin del parcheggio per P$effSlot • $carLbl?\n\n'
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
            child: const Text('Cancella parcheggio'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final res = await http
          .post(
            Uri.parse('$_backendBaseUrl/api/parking/cancel-park'),
            headers: _headers,
            body: json.encode({
              'userId': _userId,
              'vehicleSlot': effSlot,
            }),
          )
          .timeout(const Duration(seconds: 6));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        await _sensorEngine.clearLocalParkingOnly(effSlot);
        _loadLocalAndRemoteUser();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Parcheggio P$effSlot • $carLbl cancellato.')),
          );
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Impossibile cancellare il parcheggio (HTTP ${res.statusCode}).')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Errore di rete durante la cancellazione del parcheggio.')),
        );
      }
    }
  }

  // [GEOFENCE_SOLID_V4]
  BuildContext? _releaseAlertCtx;
  bool _isReleaseAlertOpen = false;

  void _syncReleaseAlertDismissal() {
    if (!_isReleaseAlertOpen) return;
    if (!_sensorEngine.hasAnyCarParked ||
        _sensorEngine.isManualReleaseConfirmed ||
        _sensorEngine.departureCountdownActive ||
        _sensorEngine.nativeGraceRearmActive) {
      final ctx = _releaseAlertCtx;
      _releaseAlertCtx = null;
      _isReleaseAlertOpen = false;
      if (ctx != null && ctx.mounted) {
        Navigator.of(ctx).pop();
      }
    }
  }

  Future<void> _handleApproachingCar100m(int estimatedMinutes) async {
    if (!mounted) return;
    if (_isReleaseAlertOpen && _releaseAlertCtx != null && _releaseAlertCtx!.mounted) {
      Navigator.of(_releaseAlertCtx!).pop();
    }
    _isReleaseAlertOpen = true;
    bool actionChosen = false;
    SystemSound.play(SystemSoundType.alert);
    HapticFeedback.heavyImpact();
    final minLabel = estimatedMinutes == 1 ? '1 minuto' : '$estimatedMinutes minuti';
    final liveTitle = _sensorEngine.releasePromptTitle;
    final liveBody = _sensorEngine.releasePromptBody;
    final bool p1Available = _sensorEngine.isCarParked;
    final bool p2Available = _sensorEngine.userLevel >= 2 && _sensorEngine.isP2CarParked && !_sensorEngine.p2HiddenByPrivacy;
    bool bothCarsAvailable = p1Available && p2Available;
    if (bothCarsAvailable &&
        _sensorEngine.parkedLat != null &&
        _sensorEngine.parkedLon != null &&
        _sensorEngine.parkedLatP2 != null &&
        _sensorEngine.parkedLonP2 != null) {
      final double carsDistM = Geolocator.distanceBetween(
        _sensorEngine.parkedLat!,
        _sensorEngine.parkedLon!,
        _sensorEngine.parkedLatP2!,
        _sensorEngine.parkedLonP2!,
      );
      if (carsDistM > 220.0) {
        bothCarsAvailable = false;
      }
    }
    final bool targetIsP2 = _sensorEngine.nativeActiveTargetSlot == 2 && p2Available;
    final String p1Name = _sensorEngine.primaryCarLabel;
    final String p2Name = _sensorEngine.secondaryCarLabel;
    final int etaP1 = _sensorEngine.estimatedMinutesForSlot(1);
    final int etaP2 = _sensorEngine.estimatedMinutesForSlot(2);
    showDialog(
      context: context,
      builder: (ctx) {
        _releaseAlertCtx = ctx;
        return AlertDialog(
          icon: const Icon(Icons.notifications_active, color: Colors.orange, size: 34),
          title: Text(
            bothCarsAvailable
                ? (targetIsP2 ? '$liveTitle (vicino a P2)' : '$liveTitle (P1 o P2)')
                : ((!p1Available && p2Available) || targetIsP2 ? '$liveTitle (P2)' : liveTitle),
          ),
          content: Text(
            bothCarsAvailable
                ? '$liveBody\n\nAuto parcheggiate in zona:\n• P1: $p1Name (~$etaP1 min)\n• P2: $p2Name (~$etaP2 min)${targetIsP2 ? "\n\nSei entrato nell'area di P2." : ""}\nQuale parcheggio stai andando a liberare?'
                : '$liveBody\n\nArrivo stimato all\'auto: $minLabel.',
          ),
          actions: bothCarsAvailable
              ? [
                  TextButton(
                    onPressed: () {
                      actionChosen = true;
                      _sensorEngine.cancelAutoRelease();
                      Navigator.pop(ctx);
                    },
                    child: const Text('No / Non parto'),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.teal.shade700,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () {
                      actionChosen = true;
                      _sensorEngine.confirmManualRelease(etaP2, 2);
                      Navigator.pop(ctx);
                    },
                    icon: const Icon(Icons.directions_car_filled, size: 17),
                    label: const Text('Libera P2'),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.indigo.shade700,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () {
                      actionChosen = true;
                      _sensorEngine.confirmManualRelease(etaP1, 1);
                      Navigator.pop(ctx);
                    },
                    icon: const Icon(Icons.directions_car, size: 17),
                    label: const Text('Libera P1'),
                  ),
                ]
              : [
                  TextButton(
                    onPressed: () {
                      actionChosen = true;
                      _sensorEngine.cancelAutoRelease();
                      Navigator.pop(ctx);
                    },
                    child: const Text('Rifiuta / Non parto'),
                  ),
                  ElevatedButton(
                    style: ((!p1Available && p2Available) || targetIsP2)
                        ? ElevatedButton.styleFrom(backgroundColor: Colors.teal.shade700, foregroundColor: Colors.white)
                        : null,
                    onPressed: () {
                      actionChosen = true;
                      final int chosenSlot = ((!p1Available && p2Available) || targetIsP2) ? 2 : 1;
                      final int chosenEta = chosenSlot == 2 ? etaP2 : etaP1;
                      _sensorEngine.confirmManualRelease(chosenEta, chosenSlot);
                      Navigator.pop(ctx);
                    },
                    child: Text(((!p1Available && p2Available) || targetIsP2) ? 'Libera P2' : 'Conferma Rilascio'),
                  ),
                ],
        );
      },
    ).whenComplete(() {
      _isReleaseAlertOpen = false;
      _releaseAlertCtx = null;
      if (!actionChosen) {
        _sensorEngine.silenceReleaseAlarmOnly();
      }
    });
  }

  Future<void> _handleManualReleaseConfirmed(int minutes) async {
    try {
      await http.post(
        Uri.parse('$_backendBaseUrl/api/parking/confirm-release'),
        headers: _headers,
        body: json.encode({'userId': _userId, 'vehicleSlot': _sensorEngine.releasingOrActiveCarSlot, 'availableInMinutes': minutes}),
      );
    } catch (_) {}
  }

  Future<void> _handleEtaUpdated(int minutes) async {
    try {
      await http.post(
        Uri.parse('$_backendBaseUrl/api/parking/leaving'),
        headers: _headers,
        body: json.encode({'userId': _userId, 'vehicleSlot': _sensorEngine.releasingOrActiveCarSlot, 'availableInMinutes': minutes}),
      );
    } catch (_) {}
  }

  Future<void> _handleNativeParkingCleared({required bool isNativeAutoRelease}) async {
    Future.delayed(const Duration(milliseconds: 1400), () {
      if (mounted) _loadLocalAndRemoteUser();
    });
    Future.delayed(const Duration(milliseconds: 4500), () {
      if (mounted) _loadLocalAndRemoteUser();
    });
    if (isNativeAutoRelease && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.green.shade700,
          content: const Text('Ripartenza confermata: parcheggio liberato sulla mappa.'),
        ),
      );
    }
  
    if (isNativeAutoRelease) {
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) _loadLocalAndRemoteUser();
      });
    }
  }

  Future<void> _handleCarReleased({int vehicleSlot = 1, int? declaredVehicleSlot, bool wrongCarTaken = false}) async {
    try {
      final int effSlot = vehicleSlot == 2 ? 2 : 1;
      final Map<String, dynamic> payload = {
        'userId': _userId,
        'vehicleSlot': effSlot,
        if (declaredVehicleSlot != null) 'declaredVehicleSlot': declaredVehicleSlot,
        if (wrongCarTaken) 'wrongCarTaken': true,
        if (wrongCarTaken) 'triggerSource': 'WRONG_CAR_DEPARTURE',
      };
      final res = await http
          .post(
            Uri.parse('$_backendBaseUrl/api/parking/release'),
            headers: _headers,
            body: json.encode(payload),
          )
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200 && mounted) {
        final data = json.decode(res.body);
        final newBal = (data['newBalance'] as num?)?.toInt();
        final alreadyFree = data['alreadyFree'] == true;
        final isWrong = data['wrongCarTaken'] == true || wrongCarTaken;
        final penalty = (data['penaltyApplied'] as num?)?.toInt() ?? 0;
        final awarded = (data['creditsAwarded'] as num?)?.toInt() ?? (alreadyFree || isWrong ? 0 : 10);
        if (newBal != null) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setInt('credits_balance', newBal);
          setState(() => _creditsBalance = newBal);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: isWrong ? Colors.deepOrange.shade800 : Colors.green.shade700,
            content: Text(
              isWrong
                  ? 'Errata auto rilevata: stallo P$effSlot liberato, auto dichiarata rimasta occupata${penalty > 0 ? " (-$penalty crediti)" : ""}.'
                  : (awarded > 0
                      ? 'Stallo P$effSlot liberato con successo! +$awarded crediti guadagnati.'
                      : 'Stallo P$effSlot liberato sulla mappa! Saldo crediti aggiornato.'),
            ),
          ),
        );
      }
    } catch (_) {}
  }

  void _handleAutoShareSkipped(String reason) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Auto-condivisione saltata: $reason')),
    );
  }

  @override
  void dispose() {
    _antiFraudWatchTimer?.cancel();
    _sensorEngine.dispose();
    UserIdentity.notifier.removeListener(_onIdentityChanged);
    UserIdentity.remoteDeletedToastNotifier.removeListener(_onRemoteDeletedToast);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_onboardingCheckDone) {
      return const Scaffold(
        backgroundColor: Color(0xFFF4F7FB),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: Color(0xFF1D63ED)),
              SizedBox(height: 16),
              Text(
                'Verifica configurazione ParkNow!...',
                style: TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF334155)),
              ),
            ],
          ),
        ),
      );
    }
    if (!_isOnboardingComplete) {
      return MandatoryOnboardingScreen(
        status: _onboardingStatus,
        userId: _userId,
        backendBaseUrl: _backendBaseUrl,
        onOpenProfile: () async {
          if (UserIdentity.needsFirstLaunchChoice) {
            await UserIdentity.confirmStartAsNewUser();
          }
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const ProfileScreen(isOnboardingMandatory: true)),
          );
          await _refreshOnboardingGate(syncSensorsIfReady: true);
        },
        onOpenVehicles: () async {
          if (UserIdentity.needsFirstLaunchChoice) {
            await UserIdentity.confirmStartAsNewUser();
          }
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => MyCarsScreen(
                backendBaseUrl: _backendBaseUrl,
                userId: _userId,
                isOnboardingMandatory: true,
              ),
            ),
          );
          await _refreshOnboardingGate(syncSensorsIfReady: true);
        },
        onRecoverAccount: () async {
          final rec = await UserIdentity.showEmailRecoveryDialog(context, _backendBaseUrl);
          if (rec != null && mounted) {
            await _refreshOnboardingGate(syncSensorsIfReady: true);
          }
        },
        onRetrySync: () => _refreshOnboardingGate(syncSensorsIfReady: true),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('ParkNow!', style: TextStyle(fontWeight: FontWeight.w700)),
        backgroundColor: const Color(0xFF1D63ED),
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Material(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => CreditsScreen(initialBalance: _creditsBalance),
                      ),
                    );
                    _loadLocalAndRemoteUser();
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.account_balance_wallet, size: 15, color: Colors.white),
                        const SizedBox(width: 5),
                        Text('$_creditsBalance cr', style: const TextStyle(fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Colors.grey.shade200)),
        ),
        child: SafeArea(
          top: false,
          child: BottomNavigationBar(
            currentIndex: 0,
            type: BottomNavigationBarType.fixed,
            backgroundColor: Colors.white,
            selectedItemColor: const Color(0xFF1D63ED),
            unselectedItemColor: Colors.grey.shade600,
            selectedFontSize: 12,
            unselectedFontSize: 12,
            elevation: 0,
            onTap: (index) async {
              if (index == 0) return;
              if (index == 1) {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CreditsScreen(initialBalance: _creditsBalance),
                  ),
                );
                if (mounted) _loadLocalAndRemoteUser();
              } else if (index == 2) {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => MyCarsScreen(
                      backendBaseUrl: _backendBaseUrl,
                      userId: _userId,
                    ),
                  ),
                );
                await _sensorEngine.reloadUserPreferences();
                if (mounted) _loadLocalAndRemoteUser();
              } else if (index == 3) {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ProfileScreen()),
                );
                await _sensorEngine.reloadUserPreferences();
                if (mounted) _loadLocalAndRemoteUser();
              }
            },
            items: const [
              BottomNavigationBarItem(
                icon: Icon(Icons.home_outlined),
                activeIcon: Icon(Icons.home),
                label: 'Home',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.account_balance_wallet_outlined),
                activeIcon: Icon(Icons.account_balance_wallet),
                label: 'Crediti',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.directions_car_outlined),
                activeIcon: Icon(Icons.directions_car),
                label: 'Veicoli',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.person_outline),
                activeIcon: Icon(Icons.person),
                label: 'Profilo',
              ),
            ],
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: () {
              switch (_sensorEngine.userActivityState) {
                case UserActivityState.atHome:
                case UserActivityState.atWork:
                  return Colors.indigo.shade50;
                case UserActivityState.still:
                  return Colors.amber.shade50;
                case UserActivityState.moving:
                  return Colors.green.shade50;
                case UserActivityState.inCar:
                  return Colors.deepPurple.shade50;
                case UserActivityState.coMoving:
                  return Colors.cyan.shade50;
              }
            }(),
            child: ListTile(
              leading: Icon(
                () {
                  switch (_sensorEngine.userActivityState) {
                    case UserActivityState.atHome:
                      return Icons.home;
                    case UserActivityState.atWork:
                      return Icons.work;
                    case UserActivityState.still:
                      return Icons.person_pin_circle;
                    case UserActivityState.moving:
                      return Icons.directions_walk;
                    case UserActivityState.inCar:
                      return Icons.directions_car;
                    case UserActivityState.coMoving:
                      return Icons.people_alt;
                  }
                }(),
                color: () {
                  switch (_sensorEngine.userActivityState) {
                    case UserActivityState.atHome:
                    case UserActivityState.atWork:
                      return Colors.indigo.shade800;
                    case UserActivityState.still:
                      return Colors.amber.shade900;
                    case UserActivityState.moving:
                      return Colors.green.shade800;
                    case UserActivityState.inCar:
                      return Colors.deepPurple.shade800;
                    case UserActivityState.coMoving:
                      return Colors.cyan.shade800;
                  }
                }(),
                size: 36,
              ),
              title: Text('Stato utente: ${_sensorEngine.userActivityLabel}', style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(_sensorEngine.isCoMoving ? 'Notifiche, parcheggio e rilascio sospesi (targa condivisa)' : _sensorEngine.statusMessage),
            ),
          ),
          if (_sensorEngine.isCoMoving) ...[
            const SizedBox(height: 12),
            Card(
              color: Colors.cyan.shade50,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: Colors.cyan.shade400, width: 1.5)),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      Icon(Icons.link, color: Colors.cyan.shade800),
                      const SizedBox(width: 8),
                      Expanded(child: Text(_sensorEngine.userActivityLabel, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.cyan.shade900))),
                    ]),
                    const SizedBox(height: 6),
                    const Text('Profilo agganciato allo spostamento condiviso: notifiche sospese, parcheggio e rilascio bloccati fino allo sgancio.', style: TextStyle(fontSize: 13)),
                    const SizedBox(height: 10),
                    ElevatedButton.icon(
                      onPressed: () async {
                        final leader = (_sensorEngine.coTravelLeaderName ?? '').trim().isNotEmpty ? _sensorEngine.coTravelLeaderName!.trim() : 'questo utente';
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: Text('Sgancia da $leader?'),
                            content: const Text('Confermi di non essere in auto con questo utente? Riprenderà subito la logica standard.'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
                              ElevatedButton(onPressed: () => Navigator.pop(ctx, true), style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade700, foregroundColor: Colors.white), child: const Text('Sgancia ora')),
                            ],
                          ),
                        );
                        if (ok == true) {
                          await _sensorEngine.detachCoTravelManually();
                          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profilo sganciato. Logica standard ripristinata.')));
                        }
                      },
                      icon: const Icon(Icons.link_off),
                      label: Text('Non sono con ${(_sensorEngine.coTravelLeaderName ?? '').trim().isNotEmpty ? _sensorEngine.coTravelLeaderName!.trim() : 'partner'} — Sgancia'),
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.cyan.shade800, foregroundColor: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Builder(
            builder: (context) {
              final int selSlot = _sensorEngine.effectiveSimulationSlot;
              final bool hasP2 = _sensorEngine.hasSecondaryCarConfigured;
              final String selLabel = (selSlot == 2 && hasP2)
                  ? _sensorEngine.secondaryCarLabel
                  : _sensorEngine.primaryCarLabel;
              final bool p1Parked = _sensorEngine.isCarParked;
              final bool p2Parked = _sensorEngine.isP2CarParked && !_sensorEngine.p2HiddenByPrivacy;
              final bool selParked = selSlot == 2 ? p2Parked : p1Parked;
              final String findCarSub = selParked
                  ? 'Ultima sosta: ${_sensorEngine.userActivityLabel}'
                  : 'Nessuna sosta attiva (P$selSlot)';

              Widget buildVehicleCard({
                required int slot,
                required String label,
                required bool isSelected,
                required bool isParked,
              }) {
                return SizedBox(
                  width: 196,
                  child: Material(
                    color: isSelected ? const Color(0xFFF2F7FF) : Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () {
                        _sensorEngine.setSimulationTargetSlot(slot);
                        _sensorEngine.selectActiveCarSlot(slot);
                      },
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isSelected ? const Color(0xFF1D63ED) : const Color(0xFFDDE3EC),
                            width: isSelected ? 2.0 : 1.0,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                VehicleAvatarWidget(
                                  label: label,
                                  slot: slot,
                                  width: 72,
                                  height: 40,
                                  isActive: isSelected,
                                ),
                                if (isSelected)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF0F9D73),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: const Text(
                                      'Active',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  )
                                else if (isParked)
                                  Container(
                                    width: 9,
                                    height: 9,
                                    margin: const EdgeInsets.only(top: 4),
                                    decoration: const BoxDecoration(
                                      color: Color(0xFF0F9D73),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                              ],
                            ),
                            Text(
                              'P$slot • $label',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 116,
                          child: Material(
                            color: const Color(0xFF009B72),
                            borderRadius: BorderRadius.circular(16),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(16),
                              onTap: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => FindMyCarScreen(
                                      sensorEngine: _sensorEngine,
                                      backendBaseUrl: _backendBaseUrl,
                                      userId: _userId,
                                    ),
                                  ),
                                );
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Row(
                                      children: [
                                        Icon(Icons.location_on, color: Colors.white, size: 28),
                                        SizedBox(width: 2),
                                        Icon(Icons.directions_car_filled, color: Colors.white, size: 20),
                                      ],
                                    ),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'Trova la mia auto',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          findCarSub,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Color(0xFFD9F7EE),
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: SizedBox(
                          height: 116,
                          child: Material(
                            color: const Color(0xFF1D63ED),
                            borderRadius: BorderRadius.circular(16),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(16),
                              onTap: () async {
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => SearchParkingScreen(
                                      sensorEngine: _sensorEngine,
                                      backendBaseUrl: _backendBaseUrl,
                                      userId: _userId,
                                      searchRadiusM: _searchRadiusM,
                                    ),
                                  ),
                                );
                                _loadLocalAndRemoteUser();
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Container(
                                      width: 28,
                                      height: 28,
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      alignment: Alignment.center,
                                      child: const Text(
                                        'P',
                                        style: TextStyle(
                                          color: Color(0xFF1D63ED),
                                          fontWeight: FontWeight.w900,
                                          fontSize: 16,
                                        ),
                                      ),
                                    ),
                                    const Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Trova parcheggio',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        SizedBox(height: 2),
                                        Text(
                                          'Cerca parcheggi vicini',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: Color(0xFFDBE8FF),
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'I tuoi veicoli',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF0F172A)),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 102,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        buildVehicleCard(
                          slot: 1,
                          label: _sensorEngine.primaryCarLabel,
                          isSelected: selSlot == 1,
                          isParked: p1Parked,
                        ),
                        if (hasP2) ...[
                          const SizedBox(width: 10),
                          buildVehicleCard(
                            slot: 2,
                            label: _sensorEngine.secondaryCarLabel,
                            isSelected: selSlot == 2,
                            isParked: p2Parked,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Card(
                    elevation: 0,
                    color: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: const BorderSide(color: Color(0xFFDDE3EC)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Sosta Attiva • $selLabel',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF0F172A)),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Icon(
                                selParked ? Icons.check_circle : Icons.info_outline,
                                size: 16,
                                color: selParked ? const Color(0xFF0F9D73) : Colors.grey.shade600,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  selParked
                                      ? '${_sensorEngine.userActivityLabel} (P$selSlot) • Sosta registrata'
                                      : '${_sensorEngine.userActivityLabel} (P$selSlot) • Nessuna sosta attiva',
                                  style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF0F172A),
                              side: const BorderSide(color: Color(0xFFCBD5E1)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => FindMyCarScreen(
                                    sensorEngine: _sensorEngine,
                                    backendBaseUrl: _backendBaseUrl,
                                    userId: _userId,
                                  ),
                                ),
                              );
                            },
                            child: const Text(
                              'Gestisci / Termina sosta',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Card(
                    elevation: 0,
                    color: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: const BorderSide(color: Color(0xFFDDE3EC)),
                    ),
                    child: Theme(
                      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                      child: ExpansionTile(
                        leading: const Icon(Icons.tune, color: Color(0xFF1E293B)),
                        title: const Text(
                          'Calibrazione manuale',
                          style: TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                        ),
                        subtitle: Text(
                          'Auto selezionata: P$selSlot • $selLabel',
                          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF1D63ED),
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                                  ),
                                  onPressed: () => _manualFixParkingForSlot(selSlot),
                                  icon: const Icon(Icons.my_location, size: 18),
                                  label: const Text('Fix parcheggio', textAlign: TextAlign.center),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: const Color(0xFFB91C1C),
                                    side: const BorderSide(color: Color(0xFFFCA5A5)),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                                  ),
                                  onPressed: () => _confirmAndCancelParkingForSlot(selSlot),
                                  icon: const Icon(Icons.delete_outline, size: 18),
                                  label: const Text('Cancella parcheggio', textAlign: TextAlign.center),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: () async {
                                await Navigator.push(context, MaterialPageRoute(builder: (_) => const ProfileScreen()));
                                await _sensorEngine.reloadUserPreferences();
                                _loadLocalAndRemoteUser();
                              },
                              icon: const Icon(Icons.settings_outlined, size: 16),
                              label: const Text('Impostazioni profilo e sensori'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 24),
          const Text('Pannello Collaudo & Simulazione', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 8),
          if (_sensorEngine.hasSecondaryCarConfigured) ...[
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('Target test:', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                ChoiceChip(
                  label: Text('P1 • ${_sensorEngine.primaryCarLabel}'),
                  selected: _sensorEngine.effectiveSimulationSlot == 1,
                  selectedColor: Colors.indigo.shade100,
                  onSelected: (_) => _sensorEngine.setSimulationTargetSlot(1),
                ),
                ChoiceChip(
                  label: Text('P2 • ${_sensorEngine.secondaryCarLabel}'),
                  selected: _sensorEngine.effectiveSimulationSlot == 2,
                  selectedColor: Colors.teal.shade100,
                  onSelected: (_) => _sensorEngine.setSimulationTargetSlot(2),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          Builder(
            builder: (context) {
              final int simSlot = _sensorEngine.effectiveSimulationSlot;
              final String slotTag = _sensorEngine.hasSecondaryCarConfigured ? ' (P$simSlot)' : '';
              final bool simParked = simSlot == 2
                  ? (_sensorEngine.isP2CarParked && !_sensorEngine.p2HiddenByPrivacy)
                  : _sensorEngine.isCarParked;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      if (_sensorEngine.isCoMoving) {
                        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bloccato: sei agganciato in Co-Movimento. Sgancia prima.')));
                        return;
                      }
                      await _sensorEngine.simulateParkHere(slot: simSlot);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            duration: const Duration(seconds: 2),
                            content: Text('Parcheggio P$simSlot simulato attivo! Fai 3+ passi fuori Wi-Fi per testare il rilascio.'),
                          ),
                        );
                      }
                    },
                    icon: Icon(
                      simParked ? Icons.check_circle : Icons.pin_drop,
                      color: simParked ? (simSlot == 2 ? Colors.teal.shade700 : Colors.indigo.shade700) : null,
                    ),
                    label: Text(simParked ? '1. Parcheggio Attivo$slotTag (Riarma)' : '1. Simula Parcheggio$slotTag'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _sensorEngine.simulateApproach100m(slot: simSlot),
                    icon: const Icon(Icons.radar),
                    label: Text('2. Simula Avvicinamento 100m$slotTag'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _sensorEngine.simulateDeparture(slot: simSlot),
                    icon: const Icon(Icons.exit_to_app),
                    label: Text('3. Simula Ripartenza$slotTag'),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
