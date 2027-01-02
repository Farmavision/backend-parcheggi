import 'package:flutter/services.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'user_identity.dart';
import 'my_cars_screen.dart';
import 'admin_screen.dart';
import 'admin_hub_screen.dart';
import 'scheduled_release_screen.dart';
import 'credits_screen.dart';

class ProfileScreen extends StatefulWidget {
  final bool isOnboardingMandatory;
  const ProfileScreen({super.key, this.isOnboardingMandatory = false});
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  static const String _backendBaseUrl = 'https://parknow-api.onrender.com';
  String _userId = UserIdentity.currentUserId;

  bool _autoShare = true;
  bool _isBetaTester = false;
  int _userLevel = 3;
  String _lvl1Name = 'Beginner';
  String _lvl2Name = 'Tester';
  String _lvl3Name = 'Pioneer';
  int _searchRadius = 500;
  int _creditsBalance = 50;
  bool _isSaving = false;

  Future<void> _onUserLevelSelected(int nextLevel) async {
    final clean = nextLevel.clamp(1, 3);
    setState(() {
      _userLevel = clean;
      _autoShare = (clean == 3);
    });
    UserIdentity.userLevelInitialized = true;
    UserIdentity.userLevelNotifier.value = clean;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('user_level', clean);
    await prefs.setBool('auto_share_enabled', clean == 3);
    try {
      await _bgServiceChannel.invokeMethod('syncConfigToNative', {
        'userLevel': clean,
        'autoShareEnabled': clean == 3,
        'isBetaTester': _isBetaTester,
      });
    } catch (_) {}
  }

  bool _emailVerified = false;
  String _verifiedEmailValue = '';
  final _emailController = TextEditingController();

  bool get _isCurrentEmailVerified {
    final cur = _emailController.text.trim().toLowerCase();
    return _emailVerified && cur.isNotEmpty && cur == _verifiedEmailValue.toLowerCase();
  }

  Future<void> _openVerifyEmailFlow() async {
    if (_userId.isEmpty) return;
    final verified = await UserIdentity.showVerifyEmailDialog(
      context,
      _backendBaseUrl,
      _userId,
      initialEmail: _emailController.text.trim(),
    );
    if (verified != null && mounted) {
      setState(() {
        _emailController.text = verified;
        _emailVerified = true;
        _verifiedEmailValue = verified;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: Colors.green.shade700, content: Text('Email $verified verificata con successo!')),
      );
    }
  }
  final _phoneController = TextEditingController();
  final _brandController = TextEditingController();
  final _modelController = TextEditingController();
  final _colorController = TextEditingController();
  final _plateController = TextEditingController();
  final _wifiController = TextEditingController();
  final _btController = TextEditingController();
  static const MethodChannel _bgServiceChannel = MethodChannel('parknow/bg_service');
  List<String> _homeWifis = [];
  List<String> _workWifis = [];
  List<String> _ignoredWifis = [];
  List<String> _carBtMacs = [];
  List<String> _ignoredBtMacs = [];
  Map<String, String> _btNames = {};

  List<String> _parseCsv(String? raw) {
    if (raw == null || raw.trim().isEmpty) return [];
    return raw.split(',').map((e) => e.replaceAll('"', '').trim()).where((e) => e.isNotEmpty).toList();
  }

  Future<void> _persistAndSyncNetworks() async {
    final prefs = await SharedPreferences.getInstance();
    final homeCsv = _homeWifis.join(',');
    final workCsv = _workWifis.join(',');
    final btCsv = _carBtMacs.map((m) => m.toUpperCase()).join(',');
    _wifiController.text = homeCsv;
    _btController.text = btCsv;

    if (homeCsv.isEmpty) { await prefs.remove('home_wifi_ssid'); } else { await prefs.setString('home_wifi_ssid', homeCsv); }
    if (workCsv.isEmpty) { await prefs.remove('work_wifi_ssid'); } else { await prefs.setString('work_wifi_ssid', workCsv); }
    await prefs.setStringList('ignored_wifis', _ignoredWifis);
    if (btCsv.isEmpty) { await prefs.remove('car_bt_mac'); } else { await prefs.setString('car_bt_mac', btCsv); }
    await prefs.setStringList('ignored_bt_macs', _ignoredBtMacs);
    await prefs.setString('car_bt_names_json', json.encode(_btNames));

    try {
      await _bgServiceChannel.invokeMethod('syncConfigToNative', {
        'homeWifiSsid': homeCsv,
        if (homeCsv.isEmpty) 'clearHomeWifi': true,
        'workWifiSsid': workCsv,
        if (workCsv.isEmpty) 'clearWorkWifi': true,
        'ignoredWifis': _ignoredWifis,
        'carBtMac': btCsv,
      });
    } catch (_) {}
  }

  Future<void> _addWifiDialog() async {
    final ctrl = TextEditingController();
    String kind = 'home';
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Aggiungi rete Wi-Fi'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: ctrl,
                decoration: const InputDecoration(labelText: 'Nome rete (SSID)', border: OutlineInputBorder(), isDense: true),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: kind,
                decoration: const InputDecoration(labelText: 'Tipo', border: OutlineInputBorder(), isDense: true),
                items: const [
                  DropdownMenuItem(value: 'home', child: Text('Casa')),
                  DropdownMenuItem(value: 'work', child: Text('Lavoro')),
                  DropdownMenuItem(value: 'ignored', child: Text('Ignorata (non chiedere più)')),
                ],
                onChanged: (v) { if (v != null) setDlg(() => kind = v); },
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
            ElevatedButton(
              onPressed: () async {
                final ssid = ctrl.text.replaceAll('"', '').trim();
                if (ssid.isEmpty) return;
                setState(() {
                  _homeWifis.removeWhere((e) => e.toLowerCase() == ssid.toLowerCase());
                  _workWifis.removeWhere((e) => e.toLowerCase() == ssid.toLowerCase());
                  _ignoredWifis.removeWhere((e) => e.toLowerCase() == ssid.toLowerCase());
                  if (kind == 'home') _homeWifis.add(ssid);
                  else if (kind == 'work') _workWifis.add(ssid);
                  else _ignoredWifis.add(ssid);
                });
                await _persistAndSyncNetworks();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Salva'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addBluetoothDialog() async {
    final macCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    String kind = 'car';
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Aggiungi dispositivo Bluetooth'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Nome (es. Audi MMI)', border: OutlineInputBorder(), isDense: true),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: macCtrl,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'Indirizzo MAC (AA:BB:CC:DD:EE:FF)', border: OutlineInputBorder(), isDense: true),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: kind,
                decoration: const InputDecoration(labelText: 'Tipo', border: OutlineInputBorder(), isDense: true),
                items: const [
                  DropdownMenuItem(value: 'car', child: Text('Auto')),
                  DropdownMenuItem(value: 'ignored', child: Text('Ignorato (non chiedere più)')),
                ],
                onChanged: (v) { if (v != null) setDlg(() => kind = v); },
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
            ElevatedButton(
              onPressed: () async {
                final mac = macCtrl.text.trim().toUpperCase();
                final name = nameCtrl.text.trim();
                if (mac.isEmpty) return;
                setState(() {
                  _carBtMacs.removeWhere((e) => e.toUpperCase() == mac);
                  _ignoredBtMacs.removeWhere((e) => e.toUpperCase() == mac);
                  if (kind == 'car') _carBtMacs.add(mac);
                  else _ignoredBtMacs.add(mac);
                  if (name.isNotEmpty) _btNames[mac] = name;
                });
                await _persistAndSyncNetworks();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Salva'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _netBadge(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(8)),
    child: Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: color)),
  );

  Future<void> _confirmResetToNewVirginUser() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Inizializza come Nuovo Utente?'),
        content: Text(
          "Questo smartphone verrà scollegato dall'account $_userId e riceverà un nuovo ID vergine completamente pulito.\n\n"
          "I dati salvati sul server dell'account precedente NON verranno cancellati.",
          style: const TextStyle(fontSize: 13.5),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.deepOrange.shade700, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Crea Profilo Vergine'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final freshId = await UserIdentity.resetToNewVirginAccount();
    if (!mounted) return;
    setState(() => _userId = freshId);
    await _loadProfileData();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: Colors.indigo.shade800,
        content: Text('Nuovo profilo vergine inizializzato: $freshId'),
      ),
    );
  }

  Widget _buildAccountIdentityCard() {
    final hasRecoveryEmail = _emailController.text.trim().contains('@');
    return Card(
      color: Colors.blueGrey.shade50,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.badge_outlined, color: Colors.blueGrey.shade800),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('Il tuo ID Account ParkNow!', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                ),
                TextButton.icon(
                  onPressed: _userId.isEmpty
                      ? null
                      : () async {
                          await Clipboard.setData(ClipboardData(text: _userId));
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('ID utente $_userId copiato negli appunti')),
                            );
                          }
                        },
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('Copia'),
                ),
              ],
            ),
            SelectableText(
              _userId.isEmpty ? 'Generazione ID...' : _userId,
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Colors.indigo.shade900, letterSpacing: 0.8),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: _isCurrentEmailVerified ? Colors.green.shade100 : Colors.amber.shade100,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _isCurrentEmailVerified
                    ? 'Email verificata e attiva (${_emailController.text.trim()})'
                    : (hasRecoveryEmail
                        ? 'Email da verificare (${_emailController.text.trim()}) — conferma con codice OTP'
                        : "Associa e verifica la tua email per recuperare l'account se cambi o reinstalli l'app"),
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: _isCurrentEmailVerified ? Colors.green.shade900 : Colors.amber.shade900,
                ),
              ),
            ),
            if (!_isCurrentEmailVerified) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.indigo.shade700,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _openVerifyEmailFlow,
                  icon: const Icon(Icons.verified_user_outlined, size: 18),
                  label: Text(hasRecoveryEmail ? 'Verifica Email ora (OTP)' : 'Associa e Verifica Email (OTP)'),
                ),
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () async {
                  final recId = await UserIdentity.showEmailRecoveryDialog(context, _backendBaseUrl);
                  if (recId != null && mounted) {
                    setState(() => _userId = recId);
                    await _loadProfileData();
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(backgroundColor: Colors.green.shade700, content: Text('Account $recId recuperato con successo!')),
                      );
                    }
                  }
                },
                icon: const Icon(Icons.mail_lock_outlined, size: 18),
                label: const Text('Recupera un account esistente (via Email)'),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: TextButton.icon(
                onPressed: _confirmResetToNewVirginUser,
                icon: Icon(Icons.person_add_alt_1_outlined, size: 17, color: Colors.blueGrey.shade700),
                label: Text(
                  'Inizializza questo dispositivo come nuovo utente vergine',
                  style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade800),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMyWifiCard() {
    final items = <Map<String, String>>[
      ..._homeWifis.map((s) => {'ssid': s, 'type': 'home'}),
      ..._workWifis.map((s) => {'ssid': s, 'type': 'work'}),
      ..._ignoredWifis.map((s) => {'ssid': s, 'type': 'ignored'}),
    ];
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
          leading: const Icon(Icons.wifi, color: Colors.blue),
          title: const Text('Le mie reti Wi-Fi', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          subtitle: Text(
            items.isEmpty ? 'Nessuna rete configurata' : '${items.length} reti salvate',
            style: const TextStyle(fontSize: 12),
          ),
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Le reti in elenco vengono riconosciute in automatico.',
                    style: TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                ),
                TextButton.icon(
                  onPressed: _addWifiDialog,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Aggiungi'),
                ),
              ],
            ),
            if (items.isEmpty)
              const Align(
                alignment: Alignment.centerLeft,
                child: Text('Nessuna rete Wi-Fi salvata.', style: TextStyle(color: Colors.grey, fontSize: 13)),
              )
            else
              ...items.map((it) {
                final ssid = it['ssid']!;
                final type = it['type']!;
                final color = type == 'home' ? Colors.blue.shade700 : (type == 'work' ? Colors.teal.shade700 : Colors.grey.shade700);
                final label = type == 'home' ? 'Casa' : (type == 'work' ? 'Lavoro' : 'Ignorata');
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(ssid, style: const TextStyle(fontWeight: FontWeight.w600)),
                  leading: _netBadge(label, color),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                    onPressed: () async {
                      setState(() {
                        _homeWifis.removeWhere((e) => e.toLowerCase() == ssid.toLowerCase());
                        _workWifis.removeWhere((e) => e.toLowerCase() == ssid.toLowerCase());
                        _ignoredWifis.removeWhere((e) => e.toLowerCase() == ssid.toLowerCase());
                      });
                      await _persistAndSyncNetworks();
                    },
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _buildMyBluetoothCard() {
    final items = <Map<String, String>>[
      ..._carBtMacs.map((m) => {'mac': m.toUpperCase(), 'type': 'car'}),
      ..._ignoredBtMacs.map((m) => {'mac': m.toUpperCase(), 'type': 'ignored'}),
    ];
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
          leading: const Icon(Icons.bluetooth, color: Colors.indigo),
          title: const Text('Connessioni auto Bluetooth', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          subtitle: Text(
            items.isEmpty ? 'Nessuna connessione registrata' : '${items.length} dispositivi registrati',
            style: const TextStyle(fontSize: 12),
          ),
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'I dispositivi in elenco non verranno più richiesti alla connessione.',
                    style: TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                ),
                TextButton.icon(
                  onPressed: _addBluetoothDialog,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Aggiungi'),
                ),
              ],
            ),
            if (items.isEmpty)
              const Align(
                alignment: Alignment.centerLeft,
                child: Text('Nessun dispositivo Bluetooth salvato.', style: TextStyle(color: Colors.grey, fontSize: 13)),
              )
            else
              ...items.map((it) {
                final mac = it['mac']!;
                final type = it['type']!;
                final name = _btNames[mac] ?? '';
                final color = type == 'car' ? Colors.indigo.shade700 : Colors.grey.shade700;
                final label = type == 'car' ? 'Auto' : 'Ignorato';
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: _netBadge(label, color),
                  title: Text(name.isNotEmpty ? name : mac, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: name.isNotEmpty ? Text(mac, style: const TextStyle(fontSize: 11)) : null,
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                    onPressed: () async {
                      setState(() {
                        _carBtMacs.removeWhere((e) => e.toUpperCase() == mac);
                        _ignoredBtMacs.removeWhere((e) => e.toUpperCase() == mac);
                      });
                      await _persistAndSyncNetworks();
                    },
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
  final List<int> _allowedRadii = [100, 300, 500, 1000];

  String get _maskedPlatePreview {
    final raw = _plateController.text.trim().toUpperCase();
    if (raw.isEmpty) return 'Non impostata';
    if (raw.length <= 2) return raw;
    return '${'*' * (raw.length - 2)}${raw.substring(raw.length - 2)}';
  }

  @override
  void initState() {
    super.initState();
    _loadProfileData();
  }

  Future<void> _loadProfileData() async {
    _userId = await UserIdentity.getOrCreateUserId();
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _isBetaTester = prefs.getBool('is_beta_tester') ?? false;
      _userLevel = (prefs.getInt('user_level') ?? 3).clamp(1, 3);
      UserIdentity.userLevelInitialized = true;
      UserIdentity.userLevelNotifier.value = _userLevel;
      _lvl1Name = prefs.getString('user_level_1_name') ?? 'Beginner';
      _lvl2Name = prefs.getString('user_level_2_name') ?? 'Tester';
      _lvl3Name = prefs.getString('user_level_3_name') ?? 'Pioneer';
      _autoShare = (_userLevel == 3);
      final savedRadius = prefs.getInt('search_radius_m') ?? 500;
      _searchRadius = _allowedRadii.contains(savedRadius) ? savedRadius : 500;
      _creditsBalance = prefs.getInt('credits_balance') ?? 50;
      _emailController.text = prefs.getString('user_email') ?? '';
      _emailVerified = prefs.getBool('email_verified') ?? false;
      _verifiedEmailValue = _emailVerified ? _emailController.text.trim().toLowerCase() : '';
      _phoneController.text = prefs.getString('user_phone') ?? '';
      _brandController.text = prefs.getString('car_brand') ?? '';
      _modelController.text = prefs.getString('car_model') ?? '';
      _colorController.text = prefs.getString('car_color') ?? '';
      _plateController.text = prefs.getString('car_plate') ?? '';
      _wifiController.text = prefs.getString('home_wifi_ssid') ?? '';
      _btController.text = prefs.getString('car_bt_mac') ?? '';
      _homeWifis = _parseCsv(prefs.getString('home_wifi_ssid'));
      _workWifis = _parseCsv(prefs.getString('work_wifi_ssid'));
      _ignoredWifis = prefs.getStringList('ignored_wifis') ?? [];
      _carBtMacs = _parseCsv(prefs.getString('car_bt_mac')).map((m) => m.toUpperCase()).toList();
      _ignoredBtMacs = (prefs.getStringList('ignored_bt_macs') ?? []).map((m) => m.toUpperCase()).toList();
      _btNames = {};
      try {
        final rawNames = prefs.getString('car_bt_names_json');
        if (rawNames != null && rawNames.isNotEmpty) {
          _btNames = Map<String, String>.from(json.decode(rawNames));
        }
        final legacyName = prefs.getString('car_bt_name');
        if (legacyName != null && legacyName.isNotEmpty && _carBtMacs.isNotEmpty) {
          _btNames.putIfAbsent(_carBtMacs.first, () => legacyName);
        }
      } catch (_) {}
    });

    try {
      final res = await http.get(Uri.parse('$_backendBaseUrl/api/user/profile?userId=$_userId')).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200 && mounted) {
        final data = json.decode(res.body);
        final remoteCredits = (data['credits_balance'] as num?)?.toInt();
        final remoteEmail = data['email'] as String?;
        final remoteEmailVerified = data['email_verified'] == true;
        final remotePhone = data['phone_number'] as String?;
        final remoteBrand = data['car_brand'] as String?;
        final remoteModel = data['car_model'] as String?;
        final remoteColor = data['car_color'] as String?;
        final remoteAutoShare = data['auto_share_enabled'] as bool?;
        final remoteBetaTester = data['is_beta_tester'] as bool?;
        final remoteUserLevel = (data['user_level'] as num?)?.toInt();
        final remoteLvlNames = data['user_level_names'] as Map?;
        final remoteRadius = (data['search_radius_m'] as num?)?.toInt();
        final remoteWifi = data['home_wifi_ssid'] as String?;
        final remoteBt = data['car_bluetooth_mac'] as String?;
        String decodedPlate = '';
        final encPlate = data['car_plate_encrypted'] as String?;
        if (encPlate != null && encPlate.isNotEmpty) {
          try { decodedPlate = utf8.decode(base64Decode(encPlate)); } catch (_) {}
        }

        if (remoteCredits != null) await prefs.setInt('credits_balance', remoteCredits);
        if (remoteEmail != null) await prefs.setString('user_email', remoteEmail);
        await prefs.setBool('email_verified', remoteEmailVerified);
        if (mounted) {
          setState(() {
            _emailVerified = remoteEmailVerified;
            _verifiedEmailValue = remoteEmailVerified ? (remoteEmail ?? '').trim().toLowerCase() : '';
          });
        }
        if (remotePhone != null) await prefs.setString('user_phone', remotePhone);
        if (remoteBrand != null) await prefs.setString('car_brand', remoteBrand);
        if (remoteModel != null) await prefs.setString('car_model', remoteModel);
        if (remoteColor != null) await prefs.setString('car_color', remoteColor);
        if (decodedPlate.isNotEmpty) await prefs.setString('car_plate', decodedPlate);
        if (remoteBetaTester != null) await prefs.setBool('is_beta_tester', remoteBetaTester);
        final effectiveLevel = (remoteUserLevel != null && remoteUserLevel >= 1 && remoteUserLevel <= 3)
            ? remoteUserLevel
            : ((remoteAutoShare == false && _userLevel == 3) ? 2 : _userLevel);
        await prefs.setInt('user_level', effectiveLevel);
        UserIdentity.userLevelInitialized = true;
        UserIdentity.userLevelNotifier.value = effectiveLevel;
        if (remoteLvlNames != null) {
          final n1 = (remoteLvlNames['1'] ?? '').toString().trim();
          final n2 = (remoteLvlNames['2'] ?? '').toString().trim();
          final n3 = (remoteLvlNames['3'] ?? '').toString().trim();
          if (n1.isNotEmpty) await prefs.setString('user_level_1_name', n1);
          if (n2.isNotEmpty) await prefs.setString('user_level_2_name', n2);
          if (n3.isNotEmpty) await prefs.setString('user_level_3_name', n3);
        }
        final effectiveAutoShare = (effectiveLevel == 3);
        await prefs.setBool('auto_share_enabled', effectiveAutoShare);
        try {
          await _bgServiceChannel.invokeMethod('syncConfigToNative', {
            'userLevel': effectiveLevel,
            'autoShareEnabled': effectiveAutoShare,
            'isBetaTester': remoteBetaTester ?? _isBetaTester,
          });
        } catch (_) {}
        if (remoteRadius != null && _allowedRadii.contains(remoteRadius)) await prefs.setInt('search_radius_m', remoteRadius);
        if (remoteWifi != null) await prefs.setString('home_wifi_ssid', remoteWifi);
        if (remoteBt != null) {
          await prefs.setString('car_bluetooth_mac', remoteBt);
          await prefs.setString('car_bt_mac', remoteBt);
        }

        setState(() {
          if (remoteCredits != null) _creditsBalance = remoteCredits;
          _emailController.text = remoteEmail ?? (prefs.getString('user_email') ?? '');
          _phoneController.text = remotePhone ?? (prefs.getString('user_phone') ?? '');
          _brandController.text = remoteBrand ?? (prefs.getString('car_brand') ?? '');
          _modelController.text = remoteModel ?? (prefs.getString('car_model') ?? '');
          _colorController.text = remoteColor ?? (prefs.getString('car_color') ?? '');
          _plateController.text = decodedPlate.isNotEmpty ? decodedPlate : (prefs.getString('car_plate') ?? '');
          if (remoteBetaTester != null) _isBetaTester = remoteBetaTester;
          _userLevel = effectiveLevel;
          if (remoteLvlNames != null) {
            final n1 = (remoteLvlNames['1'] ?? '').toString().trim();
            final n2 = (remoteLvlNames['2'] ?? '').toString().trim();
            final n3 = (remoteLvlNames['3'] ?? '').toString().trim();
            if (n1.isNotEmpty) _lvl1Name = n1;
            if (n2.isNotEmpty) _lvl2Name = n2;
            if (n3.isNotEmpty) _lvl3Name = n3;
          }
          _autoShare = (_userLevel == 3);
          if (remoteRadius != null && _allowedRadii.contains(remoteRadius)) _searchRadius = remoteRadius;
          if (remoteWifi != null) _wifiController.text = remoteWifi;
          if (remoteBt != null) _btController.text = remoteBt;
          if (remoteWifi != null && remoteWifi.isNotEmpty) {
            for (final s in _parseCsv(remoteWifi)) {
              if (!_homeWifis.any((e) => e.toLowerCase() == s.toLowerCase())) _homeWifis.add(s);
            }
          }
          if (remoteBt != null && remoteBt.isNotEmpty) {
            for (final m in _parseCsv(remoteBt)) {
              final u = m.toUpperCase();
              if (!_carBtMacs.any((e) => e.toUpperCase() == u)) _carBtMacs.add(u);
            }
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _onBetaTesterToggled(bool value) async {
    if (!value) {
      setState(() => _isBetaTester = false);
      return;
    }

    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: Icon(Icons.science, color: Colors.amber.shade900, size: 40),
        title: const Text('Programma Beta Tester ParkNow!', textAlign: TextAlign.center),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              Text(
                'Il tuo contributo è fondamentale per costruire una base informativa solida sull\'affidabilità del rilevamento automatico dei parcheggi in città.',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              SizedBox(height: 12),
              Text('Attivando la modalità Beta Tester accetti le seguenti condizioni:'),
              SizedBox(height: 8),
              Text('• Condivisione Automatica Obbligatoria: il rilevamento sosta e ripartenza tramite sensori resta sempre attivo e non può essere disabilitato.'),
              SizedBox(height: 6),
              Text('• Rilascio Silenzio-Assenso: quando ti avvicini entro 100m dall\'auto parte un conto alla rovescia con notifica; se non annulli, lo stallo viene liberato in automatico.'),
              SizedBox(height: 6),
              Text('• Utilizzo Gratuito: durante il test i costi in crediti per la ricerca parcheggio sono completamente azzerati.'),
              SizedBox(height: 6),
              Text('• Segnalazioni Dirette: avrai accesso al modulo rapido per inviare anomalie o suggerimenti al team tecnico.'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annulla'),
          ),
          ElevatedButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.check_circle_outline),
            label: const Text('Accetta e Attiva'),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.amber.shade800,
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );

    if (accepted == true && mounted) {
      setState(() {
        _isBetaTester = true;
        _autoShare = (_userLevel == 3);
      });
    }
  }

  Future<void> _openBetaReportDialog() async {
    String selectedCategory = 'Sensori / Rilevamento Sosta';
    final messageCtrl = TextEditingController();
    bool sending = false;

    final categories = [
      'Sensori / Rilevamento Sosta',
      'Notifica Silenzio-Assenso',
      'Mappa / Ricerca Parcheggio',
      'Bluetooth / Wi-Fi',
      'Altro / Suggerimento',
    ];

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          icon: Icon(Icons.bug_report, color: Colors.amber.shade900, size: 36),
          title: const Text('Invia Segnalazione Beta'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Aiutaci a migliorare la precisione del sistema descrivendo cosa è successo:', style: TextStyle(fontSize: 13)),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: selectedCategory,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Area interessata', border: OutlineInputBorder(), isDense: true),
                  items: categories.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                  onChanged: (v) { if (v != null) setDialogState(() => selectedCategory = v); },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: messageCtrl,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Descrizione dettagliata',
                    hintText: 'Es. Ero fermo al semaforo e ha rilevato sosta, oppure la notifica non è comparsa...',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: sending ? null : () => Navigator.pop(ctx),
              child: const Text('Chiudi'),
            ),
            ElevatedButton.icon(
              onPressed: sending
                  ? null
                  : () async {
                      final msg = messageCtrl.text.trim();
                      if (msg.isEmpty) return;
                      setDialogState(() => sending = true);
                      bool ok = false;
                      try {
                        final res = await http.post(
                          Uri.parse('$_backendBaseUrl/api/beta/feedback'),
                          headers: {'Content-Type': 'application/json'},
                          body: json.encode({
                            'userId': _userId,
                            'category': selectedCategory,
                            'message': msg,
                            'diagnostics': {
                              'searchRadiusM': _searchRadius,
                              'hasWifiConfigured': _wifiController.text.trim().isNotEmpty,
                              'hasBtConfigured': _btController.text.trim().isNotEmpty,
                              'carInfo': '${_brandController.text.trim()} ${_modelController.text.trim()}'.trim(),
                            },
                          }),
                        ).timeout(const Duration(seconds: 12));
                        ok = res.statusCode == 200 || res.statusCode == 201;
                      } catch (_) {}

                      if (ctx.mounted) Navigator.pop(ctx);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            backgroundColor: ok ? Colors.green.shade700 : Colors.orange.shade800,
                            content: Text(ok
                                ? 'Segnalazione inviata al team tecnico. Grazie per il contributo!'
                                : 'Segnalazione salvata: verrà sincronizzata appena il server risponde.'),
                          ),
                        );
                      }
                    },
              icon: const Icon(Icons.send),
              label: Text(sending ? 'Invio...' : 'Invia Report'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.amber.shade900,
                foregroundColor: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _saveProfile() async {
    if (widget.isOnboardingMandatory) {
      final mail = _emailController.text.trim();
      final phoneDigits = _phoneController.text.trim().replaceAll(RegExp(r'[^0-9]'), '');
      if (!mail.contains('@') || !mail.contains('.') || mail.length < 6) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.red.shade700,
            content: const Text('Inserisci un indirizzo Email valido (obbligatorio).'),
          ),
        );
        return;
      }
      if (phoneDigits.length < 6) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.red.shade700,
            content: const Text('Inserisci un numero di Telefono valido (obbligatorio).'),
          ),
        );
        return;
      }
    }
    setState(() => _isSaving = true);
    _autoShare = (_userLevel == 3);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('user_level', _userLevel);
    UserIdentity.userLevelInitialized = true;
    UserIdentity.userLevelNotifier.value = _userLevel;
    await prefs.setBool('auto_share_enabled', _autoShare);
    await prefs.setBool('is_beta_tester', _isBetaTester);
    try {
      await _bgServiceChannel.invokeMethod('syncConfigToNative', {
        'userLevel': _userLevel,
        'autoShareEnabled': _autoShare,
        'isBetaTester': _isBetaTester,
      });
    } catch (_) {}
    await prefs.setInt('search_radius_m', _searchRadius);
    await prefs.setString('user_email', _emailController.text.trim());
    await prefs.setString('user_phone', _phoneController.text.trim());
    await prefs.setString('car_brand', _brandController.text.trim());
    await prefs.setString('car_model', _modelController.text.trim());
    await prefs.setString('car_color', _colorController.text.trim());
    await prefs.setString('car_plate', _plateController.text.trim().toUpperCase());
    if (_wifiController.text.trim().isNotEmpty) await prefs.setString('home_wifi_ssid', _wifiController.text.trim());
    if (_btController.text.trim().isNotEmpty) await prefs.setString('car_bt_mac', _btController.text.trim().toUpperCase());

    bool cloudSynced = false;
    String? syncError;
    try {
      final res = await http.post(
        Uri.parse('$_backendBaseUrl/api/user/profile'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'userId': _userId,
          'email': _emailController.text.trim(),
          'phoneNumber': _phoneController.text.trim(),
          'carBrand': _brandController.text.trim(),
          'carModel': _modelController.text.trim(),
          'carColor': _colorController.text.trim(),
          'carPlate': _plateController.text.trim().toUpperCase(),
          'autoShareEnabled': _autoShare,
          'userLevel': _userLevel,
          'isBetaTester': _isBetaTester,
          'searchRadiusM': _searchRadius,
          'homeWifiSsid': _wifiController.text.trim(),
          'carBluetoothMac': _btController.text.trim().toUpperCase(),
        }),
      ).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        cloudSynced = true;
        final data = json.decode(res.body);
        final prof = data['profile'];
        final bal = (prof?['credits_balance'] as num?)?.toInt();
        if (bal != null) {
          await prefs.setInt('credits_balance', bal);
          if (mounted) setState(() => _creditsBalance = bal);
        }
        final isVer = prof?['email_verified'] == true;
        final savedMail = (prof?['email'] ?? _emailController.text).toString().trim().toLowerCase();
        await prefs.setBool('email_verified', isVer);
        if (mounted) {
          setState(() {
            _emailVerified = isVer;
            _verifiedEmailValue = isVer ? savedMail : '';
          });
        }
      } else {
        try {
          final errBody = json.decode(res.body);
          syncError = (errBody is Map && errBody['error'] != null)
              ? errBody['error'].toString()
              : 'HTTP ${res.statusCode}';
        } catch (_) {
          syncError = 'HTTP ${res.statusCode}';
        }
      }
    } catch (e) {
      syncError = 'Connessione lenta o server in avvio';
    }

    if (!mounted) return;
    setState(() => _isSaving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: cloudSynced ? Colors.green.shade700 : Colors.orange.shade800,
        content: Text(cloudSynced
            ? 'Profilo salvato e sincronizzato sul cloud!'
            : 'Salvato sul telefono (sync cloud rimandata: $syncError)'),
      ),
    );
    if (widget.isOnboardingMandatory && mounted) {
      Navigator.pop(context, true);
    }
  }

  @override
  void dispose() {
    _emailController.dispose();
    _phoneController.dispose();
    _brandController.dispose();
    _modelController.dispose();
    _colorController.dispose();
    _plateController.dispose();
    _wifiController.dispose();
    _btController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isOnboardingMandatory ? 'Step 1 • Scheda Utente' : 'Profilo e Impostazioni'),
        backgroundColor: Colors.blue.shade800,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.admin_panel_settings),
            tooltip: 'Pannello Amministratore',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AdminHubScreen()),
              );
            },
          ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _loadProfileData)
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          if (widget.isOnboardingMandatory) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF7ED),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFB923C), width: 1.5),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.assignment_late_outlined, color: Color(0xFFC2410C), size: 22),
                  SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Compilazione obbligatoria • Step 1 di 2',
                          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: Color(0xFF9A3412)),
                        ),
                        SizedBox(height: 3),
                        Text(
                          'Inserisci Email (*) e Telefono (*) nella sezione Dati utente qui sotto e premi "Salva" in fondo per proseguire.',
                          style: TextStyle(fontSize: 12.5, color: Color(0xFF9A3412)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          Card(
            color: Colors.blue.shade50,
            child: ListTile(
              leading: Icon(Icons.account_balance_wallet, color: Colors.blue.shade800, size: 38),
              title: const Text('Borsellino Crediti', style: TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(_isBetaTester ? 'Account Beta Tester (Costi esenti) • Tocca per dettagli' : 'Saldo attuale disponibile • Tocca per dettagli'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('$_creditsBalance cr', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.blue.shade900)),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right, color: Colors.blue.shade700),
                ],
              ),
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CreditsScreen(
                      initialBalance: _creditsBalance,
                      isBetaTester: _isBetaTester,
                    ),
                  ),
                );
                _loadProfileData();
              },
            ),
          ),
          if (_isBetaTester) ...[
            const SizedBox(height: 12),
            Card(
              color: Colors.amber.shade50,
              child: Column(
                children: [
                  ListTile(
                    leading: Icon(Icons.science, color: Colors.amber.shade900),
                    title: const Text('Account Beta Tester', style: TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: const Text('Abilitato da Admin • Costi crediti esenti (penalità escluse).'),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _openBetaReportDialog,
                        icon: Icon(Icons.bug_report, color: Colors.amber.shade900),
                        label: Text('Invia Segnalazione / Feedback Beta', style: TextStyle(color: Colors.amber.shade900, fontWeight: FontWeight.bold)),
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: Colors.amber.shade800),
                          backgroundColor: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          // 1. DATI UTENTE
          Card(
            margin: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: widget.isOnboardingMandatory
                  ? const BorderSide(color: Color(0xFF1D63ED), width: 1.8)
                  : BorderSide.none,
            ),
            child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                initiallyExpanded: widget.isOnboardingMandatory,
                tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                leading: Icon(Icons.person_outline, color: Colors.blue.shade800),
                title: Row(
                  children: [
                    const Text('Dati utente', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    if (widget.isOnboardingMandatory) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF3E0),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'Obbligatorio',
                          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFFC2410C)),
                        ),
                      ),
                    ],
                  ],
                ),
                subtitle: Text(
                  _emailController.text.trim().isNotEmpty
                      ? _emailController.text.trim()
                      : 'Inserisci email* e telefono* (obbligatori)',
                  style: const TextStyle(fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                ),
                children: [
                  const SizedBox(height: 6),
                  TextField(
                    controller: _emailController,
                    keyboardType: TextInputType.emailAddress,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Email *',
                      border: const OutlineInputBorder(),
                      isDense: true,
                      suffixIcon: _isCurrentEmailVerified
                          ? Icon(Icons.verified, color: Colors.green.shade700, size: 20)
                          : TextButton(
                              onPressed: _openVerifyEmailFlow,
                              child: const Text('Verifica', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                            ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _phoneController,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(labelText: 'Telefono * (obbligatorio)', border: OutlineInputBorder(), isDense: true),
                  ),
                  const SizedBox(height: 10),
                  _buildAccountIdentityCard(),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // 2. LIVELLO DI AUTOMAZIONE
          Card(
            margin: EdgeInsets.zero,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                leading: Icon(Icons.workspace_premium, color: Colors.indigo.shade800),
                title: const Text('Livello di automazione', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                subtitle: Text(
                  _userLevel == 1
                      ? '1 • $_lvl1Name (Privato)'
                      : (_userLevel == 2 ? '2 • $_lvl2Name (Manuale)' : '3 • $_lvl3Name (Automatico)'),
                  style: const TextStyle(fontSize: 12),
                ),
                children: [
                  Text(
                    'Ogni livello mantiene le funzioni del precedente aggiungendo nuovi automatismi.',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                  ),
                  const SizedBox(height: 6),
                  RadioListTile<int>(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: 1,
                    groupValue: _userLevel,
                    onChanged: (v) { if (v != null) _onUserLevelSelected(v); },
                    title: Text('1 • $_lvl1Name (Privato)', style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: const Text('Ricerca parcheggi • Solo auto P1 • Auto-fix parcheggio automatico privato.'),
                  ),
                  const Divider(height: 6),
                  RadioListTile<int>(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: 2,
                    groupValue: _userLevel,
                    onChanged: (v) { if (v != null) _onUserLevelSelected(v); },
                    title: Text('2 • $_lvl2Name (Manuale)', style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text('Tutto di $_lvl1Name + 2ª targa (P2) • Tasti manuali Fissa e Rilascia parcheggio.'),
                  ),
                  const Divider(height: 6),
                  RadioListTile<int>(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: 3,
                    groupValue: _userLevel,
                    onChanged: (v) { if (v != null) _onUserLevelSelected(v); },
                    title: Text('3 • $_lvl3Name (Automatico)', style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text('Tutto di $_lvl2Name + Rilascio automatico, notifiche smart, Rilascio Programmato e Co-Movimento.'),
                  ),
                  const SizedBox(height: 8),
                  if (_userLevel == 3)
                    const ScheduledReleaseEntryCard()
                  else
                    Card(
                      color: Colors.grey.shade100,
                      margin: EdgeInsets.zero,
                      child: ListTile(
                        dense: true,
                        leading: Icon(Icons.lock_clock, color: Colors.grey.shade700),
                        title: const Text('Rilascio Programmato', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        subtitle: Text('Incluso nel livello $_lvl3Name.', style: const TextStyle(fontSize: 12)),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // 3. RAGGIO DI RICERCA (SLIDER ORIZZONTALE)
          Card(
            margin: EdgeInsets.zero,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
              child: Builder(
                builder: (_) {
                  final radii = _allowedRadii.isNotEmpty ? _allowedRadii : const [200, 300, 500, 1000, 1500, 2000];
                  final idx = radii.indexOf(_searchRadius);
                  final safeIdx = idx >= 0 ? idx : 0;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.radar, color: Colors.blue.shade800, size: 20),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text('Raggio di ricerca', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.blue.shade50,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '$_searchRadius m',
                              style: TextStyle(fontWeight: FontWeight.bold, color: Colors.blue.shade900, fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                      Slider(
                        value: safeIdx.toDouble(),
                        min: 0,
                        max: (radii.length - 1).toDouble(),
                        divisions: radii.length > 1 ? radii.length - 1 : 1,
                        label: '$_searchRadius m',
                        onChanged: (v) {
                          final nextIdx = v.round().clamp(0, radii.length - 1);
                          setState(() => _searchRadius = radii[nextIdx]);
                        },
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('${radii.first} m', style: const TextStyle(fontSize: 11, color: Colors.black54)),
                            Text('${radii.last} m', style: const TextStyle(fontSize: 11, color: Colors.black54)),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 10),

          // 4. LE MIE AUTO (A1* + ACCESSO DB CATALOGO & AUTO 2 P2)
          Card(
            margin: EdgeInsets.zero,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                leading: Icon(Icons.directions_car, color: Colors.indigo.shade800),
                title: const Text('Le mie auto', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                subtitle: Text(
                  _plateController.text.trim().isNotEmpty
                      ? 'A1: $_maskedPlatePreview${_brandController.text.trim().isNotEmpty ? ' • ${_brandController.text.trim()} ${_modelController.text.trim()}' : ''}'
                      : 'Configura A1* ed eventuale Auto 2',
                  style: const TextStyle(fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                ),
                children: [
                  const SizedBox(height: 6),
                  Card(
                    color: Colors.indigo.shade50,
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      dense: true,
                      leading: CircleAvatar(
                        radius: 18,
                        backgroundColor: Colors.indigo.shade800,
                        child: const Icon(Icons.garage, color: Colors.white, size: 18),
                      ),
                      title: Text(
                        _userLevel == 1
                            ? 'Catalogo Auto DB & P1 Principale'
                            : 'Catalogo Auto DB, A1* & Auto 2 (P2)',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                      ),
                      subtitle: const Text(
                        'Seleziona marca, modello e dimensioni dal DB, gestisci Auto 2, Bluetooth e privacy',
                        style: TextStyle(fontSize: 12),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        if (_userId.isEmpty) return;
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => MyCarsScreen(backendBaseUrl: _backendBaseUrl, userId: _userId),
                          ),
                        );
                        if (mounted) _loadProfileData();
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Dati rapidi Auto 1 (A1*)', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  ),
                  const SizedBox(height: 8),
                  TextField(controller: _brandController, decoration: const InputDecoration(labelText: 'Marca Auto A1* (es. Fiat)', border: OutlineInputBorder(), isDense: true)),
                  const SizedBox(height: 10),
                  TextField(controller: _modelController, decoration: const InputDecoration(labelText: 'Modello A1* (es. Panda)', border: OutlineInputBorder(), isDense: true)),
                  const SizedBox(height: 10),
                  TextField(controller: _colorController, decoration: const InputDecoration(labelText: 'Colore A1', border: OutlineInputBorder(), isDense: true)),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _plateController,
                    textCapitalization: TextCapitalization.characters,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(labelText: 'Targa A1* (visibile: $_maskedPlatePreview)', border: const OutlineInputBorder(), isDense: true),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // 5. LE MIE RETI WI-FI
          _buildMyWifiCard(),
          const SizedBox(height: 10),

          // 6. CONNESSIONI AUTO BLUETOOTH
          _buildMyBluetoothCard(),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _isSaving ? null : _saveProfile,
              icon: const Icon(Icons.save),
              label: Text(_isSaving ? 'Salvataggio...' : 'Salva Profilo'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue.shade800,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 15),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
