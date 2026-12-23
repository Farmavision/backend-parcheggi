import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class UserIdentity {
  static bool userLevelInitialized = false;
  static final userLevelNotifier = ValueNotifier(3);
  static const MethodChannel _bgChannel = MethodChannel('parknow/bg_service');
  static final ValueNotifier<String> notifier = ValueNotifier<String>('');
  static String _cached = '';
  static bool needsFirstLaunchChoice = false;
  static bool _remoteDeleteResetInFlight = false;
  static final ValueNotifier<String?> remoteDeletedToastNotifier = ValueNotifier<String?>(null);

  static String get currentUserId => _cached;

  static const List<String> _accountScopedKeys = [
    'parked_lat',
    'parked_lon',
    'parked_lat_p2',
    'parked_lon_p2',
    'p2_hidden_by_privacy',
    'car_brand',
    'car_model',
    'car_color',
    'car_plate',
    'car_bt_mac',
    'car_bluetooth_mac',
    'car_bt_mac_p1',
    'car_bt_mac_p2',
    'car_bt_name',
    'car_bt_names_json',
    'car_p1_use_charging',
    'car_p2_use_charging',
    'car_p1_label',
    'car_p2_label',
    'user_email',
    'email',
    'email_verified',
    'user_phone',
    'phone_number',
    'home_wifi_ssid',
    'work_wifi_ssid',
    'ignored_wifis',
    'ignored_bt_macs',
    'credits_balance',
    'user_level',
    'is_beta_tester',
    'search_radius_m',
    'auto_share_enabled',
  ];

  static String _generateUniqueId() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rnd = Random.secure();
    String seg(int len) => List.generate(len, (_) => chars[rnd.nextInt(chars.length)]).join();
    return 'PN-${seg(4)}-${seg(4)}';
  }

  static Future<String> getOrCreateUserId() async {
    if (_cached.isNotEmpty) return _cached;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    var id = (prefs.getString('user_id') ?? '').trim();
    if (id.isEmpty) {
      final hasLegacyLocalData =
          (prefs.getString('car_plate') ?? '').trim().isNotEmpty ||
          (prefs.getString('home_wifi_ssid') ?? '').trim().isNotEmpty ||
          (prefs.getString('work_wifi_ssid') ?? '').trim().isNotEmpty ||
          (prefs.getString('car_bt_mac') ?? '').trim().isNotEmpty ||
          (prefs.getString('user_email') ?? '').trim().isNotEmpty;
      if (hasLegacyLocalData) {
        id = 'USER-001';
        await prefs.setBool('identity_onboarding_done', true);
        needsFirstLaunchChoice = false;
      } else {
        id = _generateUniqueId();
        await prefs.setBool('identity_onboarding_done', false);
        needsFirstLaunchChoice = true;
      }
      await prefs.setString('user_id', id);
    } else {
      needsFirstLaunchChoice = !(prefs.getBool('identity_onboarding_done') ?? true);
    }
    _cached = id;
    if (notifier.value != id) notifier.value = id;
    try {
      await _bgChannel.invokeMethod('syncConfigToNative', {'userId': id});
    } catch (_) {}
    return id;
  }

  static Future<void> confirmStartAsNewUser() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('identity_onboarding_done', true);
    needsFirstLaunchChoice = false;
  }

  static Future<void> _wipeScopedPrefs(SharedPreferences prefs) async {
    for (final k in _accountScopedKeys) {
      await prefs.remove(k);
    }
    for (final k in prefs.getKeys().toList()) {
      if (k.startsWith('sched_')) {
        await prefs.remove(k);
      }
    }
  }

  static Future<void> switchToRecoveredUserId(String newUserId) async {
    final clean = newUserId.trim();
    if (clean.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await _wipeScopedPrefs(prefs);
    await prefs.setString('user_id', clean);
    await prefs.setBool('identity_onboarding_done', true);
    needsFirstLaunchChoice = false;
    _cached = clean;
    notifier.value = clean;
    try {
      await _bgChannel.invokeMethod('syncConfigToNative', {
        'userId': clean,
        'resetAccountCache': true,
        'clearHomeWifi': true,
        'clearWorkWifi': true,
        'syncRemoteSpot': true,
      });
    } catch (_) {}
  }

  static Future<String?> handleRemoteAccountDeleted(String? deletedUserId) async {
    final target = (deletedUserId ?? '').trim().toUpperCase();
    final cur = _cached.trim().toUpperCase();
    if (_remoteDeleteResetInFlight) return null;
    if (target.isNotEmpty && cur.isNotEmpty && target != cur) return null;
    _remoteDeleteResetInFlight = true;
    try {
      final freshId = await resetToNewVirginAccount();
      remoteDeletedToastNotifier.value = freshId;
      return freshId;
    } finally {
      _remoteDeleteResetInFlight = false;
    }
  }

  static Future<String> resetToNewVirginAccount() async {
    final freshId = _generateUniqueId();
    final prefs = await SharedPreferences.getInstance();
    await _wipeScopedPrefs(prefs);
    await prefs.setString('user_id', freshId);
    await prefs.setBool('identity_onboarding_done', true);
    needsFirstLaunchChoice = false;
    _cached = freshId;
    notifier.value = freshId;
    try {
      await _bgChannel.invokeMethod('syncConfigToNative', {
        'userId': freshId,
        'resetAccountCache': true,
        'clearHomeWifi': true,
        'clearWorkWifi': true,
      });
    } catch (_) {}
    return freshId;
  }

  static Future<String?> showEmailRecoveryDialog(BuildContext context, String backendBaseUrl) async {
    final idCtrl = TextEditingController();
    final codeCtrl = TextEditingController();
    final tempIdBeforeSwitch = _cached;
    bool codeSent = false;
    bool busy = false;
    String? infoMsg;
    String? errMsg;
    String? recoveredIdResult;

    Future<void> requestOtp(StateSetter setDlg) async {
      final ident = idCtrl.text.trim();
      if (ident.length < 3) {
        setDlg(() => errMsg = 'Inserisci un ID utente o una email valida.');
        return;
      }
      setDlg(() { busy = true; errMsg = null; infoMsg = null; });
      try {
        final res = await http.post(
          Uri.parse('$backendBaseUrl/api/auth/recovery/request'),
          headers: {'Content-Type': 'application/json'},
          body: json.encode({'identifier': ident}),
        ).timeout(const Duration(seconds: 15));
        final body = json.decode(res.body);
        if (res.statusCode == 200 && body is Map && body['success'] == true) {
          setDlg(() {
            codeSent = true;
            codeCtrl.clear();
            infoMsg = "Codice inviato a ${body['maskedEmail'] ?? 'la tua email'}. Controlla anche Spam.";
          });
        } else {
          setDlg(() => errMsg = (body is Map ? body['error'] : null)?.toString() ?? 'Errore invio codice.');
        }
      } catch (e) {
        setDlg(() => errMsg = 'Errore di rete: $e');
      } finally {
        setDlg(() => busy = false);
      }
    }

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Recupera Account via Email'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  codeSent
                      ? 'Inserisci il codice a 6 cifre ricevuto via email per collegare questo dispositivo al tuo account.'
                      : 'Inserisci la tua email registrata oppure il tuo ID utente (es. PN-XXXX-XXXX). Ti invieremo un codice OTP di verifica.',
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: idCtrl,
                  enabled: !codeSent && !busy,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Email registrata o ID Utente',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                if (codeSent) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: codeCtrl,
                    enabled: !busy,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: const InputDecoration(
                      labelText: 'Codice OTP a 6 cifre',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => setDlg(() {
                                  codeSent = false;
                                  codeCtrl.clear();
                                  infoMsg = null;
                                  errMsg = null;
                                }),
                        child: const Text('Cambia email/ID', style: TextStyle(fontSize: 12)),
                      ),
                      TextButton(
                        onPressed: busy ? null : () => requestOtp(setDlg),
                        child: const Text('Reinvia codice', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ],
                if (infoMsg != null) ...[
                  const SizedBox(height: 8),
                  Text(infoMsg!, style: TextStyle(fontSize: 12.5, color: Colors.green.shade800, fontWeight: FontWeight.w600)),
                ],
                if (errMsg != null) ...[
                  const SizedBox(height: 8),
                  Text(errMsg!, style: TextStyle(fontSize: 12.5, color: Colors.red.shade700, fontWeight: FontWeight.w600)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(ctx),
              child: const Text('Annulla'),
            ),
            if (!codeSent)
              ElevatedButton(
                onPressed: busy ? null : () => requestOtp(setDlg),
                child: Text(busy ? 'Invio...' : 'Invia Codice'),
              )
            else
              ElevatedButton(
                onPressed: busy
                    ? null
                    : () async {
                        final code = codeCtrl.text.trim();
                        if (!RegExp(r'^\d{6}$').hasMatch(code)) {
                          setDlg(() => errMsg = 'Inserisci tutte e 6 le cifre del codice.');
                          return;
                        }
                        setDlg(() { busy = true; errMsg = null; });
                        try {
                          final res = await http.post(
                            Uri.parse('$backendBaseUrl/api/auth/recovery/verify'),
                            headers: {'Content-Type': 'application/json'},
                            body: json.encode({
                              'identifier': idCtrl.text.trim(),
                              'code': code,
                              'discardUserId': tempIdBeforeSwitch,
                            }),
                          ).timeout(const Duration(seconds: 15));
                          final body = json.decode(res.body);
                          if (res.statusCode == 200 && body is Map && body['success'] == true && body['userId'] != null) {
                            final recId = body['userId'].toString();
                            await switchToRecoveredUserId(recId);
                            if (body['email'] != null) {
                              final prefs = await SharedPreferences.getInstance();
                              await prefs.setString('user_email', body['email'].toString());
                              await prefs.setBool('email_verified', body['emailVerified'] == true);
                            }
                            recoveredIdResult = recId;
                            if (ctx.mounted) Navigator.pop(ctx);
                          } else {
                            setDlg(() => errMsg = (body is Map ? body['error'] : null)?.toString() ?? 'Codice non valido.');
                          }
                        } catch (e) {
                          setDlg(() => errMsg = 'Errore di rete: $e');
                        } finally {
                          setDlg(() => busy = false);
                        }
                      },
                child: Text(busy ? 'Verifica...' : 'Conferma e Recupera'),
              ),
          ],
        ),
      ),
    );
    return recoveredIdResult;
  }

  static Future<String?> showVerifyEmailDialog(
    BuildContext context,
    String backendBaseUrl,
    String userId, {
    String initialEmail = '',
  }) async {
    final mailCtrl = TextEditingController(text: initialEmail.trim());
    final codeCtrl = TextEditingController();
    bool codeSent = false;
    bool busy = false;
    String? infoMsg;
    String? errMsg;
    String? verifiedEmailResult;

    Future<void> requestOtp(StateSetter setDlg) async {
      final mail = mailCtrl.text.trim().toLowerCase();
      if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(mail)) {
        setDlg(() => errMsg = 'Inserisci un indirizzo email valido.');
        return;
      }
      setDlg(() { busy = true; errMsg = null; infoMsg = null; });
      try {
        final res = await http.post(
          Uri.parse('$backendBaseUrl/api/auth/email/bind/request'),
          headers: {'Content-Type': 'application/json'},
          body: json.encode({'userId': userId, 'email': mail}),
        ).timeout(const Duration(seconds: 15));
        final body = json.decode(res.body);
        if (res.statusCode == 200 && body is Map && body['success'] == true) {
          setDlg(() {
            codeSent = true;
            codeCtrl.clear();
            infoMsg = "Codice inviato a ${body['maskedEmail'] ?? mail}. Controlla anche Spam.";
          });
        } else {
          setDlg(() => errMsg = (body is Map ? body['error'] : null)?.toString() ?? 'Errore invio codice.');
        }
      } catch (e) {
        setDlg(() => errMsg = 'Errore di rete: $e');
      } finally {
        setDlg(() => busy = false);
      }
    }

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Verifica Email di Recupero'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  codeSent
                      ? 'Inserisci il codice a 6 cifre ricevuto via email per confermare e proteggere il tuo account.'
                      : 'Inserisci la tua email personale: ti invieremo un codice OTP a 6 cifre per associarla in modo sicuro a questo account.',
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: mailCtrl,
                  enabled: !codeSent && !busy,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'La tua email',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                if (codeSent) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: codeCtrl,
                    enabled: !busy,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: const InputDecoration(
                      labelText: 'Codice OTP a 6 cifre',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => setDlg(() {
                                  codeSent = false;
                                  codeCtrl.clear();
                                  infoMsg = null;
                                  errMsg = null;
                                }),
                        child: const Text('Cambia email', style: TextStyle(fontSize: 12)),
                      ),
                      TextButton(
                        onPressed: busy ? null : () => requestOtp(setDlg),
                        child: const Text('Reinvia codice', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ],
                if (infoMsg != null) ...[
                  const SizedBox(height: 8),
                  Text(infoMsg!, style: TextStyle(fontSize: 12.5, color: Colors.green.shade800, fontWeight: FontWeight.w600)),
                ],
                if (errMsg != null) ...[
                  const SizedBox(height: 8),
                  Text(errMsg!, style: TextStyle(fontSize: 12.5, color: Colors.red.shade700, fontWeight: FontWeight.w600)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(ctx),
              child: const Text('Annulla'),
            ),
            if (!codeSent)
              ElevatedButton(
                onPressed: busy ? null : () => requestOtp(setDlg),
                child: Text(busy ? 'Invio...' : 'Invia Codice OTP'),
              )
            else
              ElevatedButton(
                onPressed: busy
                    ? null
                    : () async {
                        final code = codeCtrl.text.trim();
                        final mail = mailCtrl.text.trim().toLowerCase();
                        if (!RegExp(r'^\d{6}$').hasMatch(code)) {
                          setDlg(() => errMsg = 'Inserisci tutte e 6 le cifre del codice.');
                          return;
                        }
                        setDlg(() { busy = true; errMsg = null; });
                        try {
                          final res = await http.post(
                            Uri.parse('$backendBaseUrl/api/auth/email/bind/verify'),
                            headers: {'Content-Type': 'application/json'},
                            body: json.encode({'userId': userId, 'email': mail, 'code': code}),
                          ).timeout(const Duration(seconds: 15));
                          final body = json.decode(res.body);
                          if (res.statusCode == 200 && body is Map && body['success'] == true) {
                            final confirmed = (body['email'] ?? mail).toString().trim().toLowerCase();
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setString('user_email', confirmed);
                            await prefs.setBool('email_verified', true);
                            verifiedEmailResult = confirmed;
                            if (ctx.mounted) Navigator.pop(ctx);
                          } else {
                            setDlg(() => errMsg = (body is Map ? body['error'] : null)?.toString() ?? 'Codice non valido.');
                          }
                        } catch (e) {
                          setDlg(() => errMsg = 'Errore di rete: $e');
                        } finally {
                          setDlg(() => busy = false);
                        }
                      },
                child: Text(busy ? 'Verifica...' : 'Conferma Email'),
              ),
          ],
        ),
      ),
    );
    return verifiedEmailResult;
  }
}
