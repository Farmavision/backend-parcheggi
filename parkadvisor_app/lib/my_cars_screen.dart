import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'parking_compatibility.dart';

typedef _JsonMap = Map<String, dynamic>;

class MyCarsScreen extends StatefulWidget {
  final String backendBaseUrl;
  final String userId;
  final bool isOnboardingMandatory;
  const MyCarsScreen({
    super.key,
    required this.backendBaseUrl,
    required this.userId,
    this.isOnboardingMandatory = false,
  });

  @override
  State<MyCarsScreen> createState() => _MyCarsScreenState();
}

class _MyCarsScreenState extends State<MyCarsScreen> {
  static const MethodChannel _bgChannel = MethodChannel('parknow/bg_service');

  bool _loading = true;
  bool _savingP1 = false;
  bool _submittingP2 = false;
  bool _busyAction = false;
  String? _errorMsg;

  int _creditsBalance = 50;
  int _userLevel = 3;
  String _lvl1Name = 'Beginner';
  String _lvl2Name = 'Tester';
  String _lvl3Name = 'Pioneer';
  int _feeP1 = 0;
  int _feeP2 = 10;
  int _wrongCarPenalty = 10;
  int _macroRadiusM = 1000;

  final _p1BrandCtrl = TextEditingController();
  final _p1ModelCtrl = TextEditingController();
  final _p1CustomMakeModelCtrl = TextEditingController();
  final _p1CustomFocusNode = FocusNode();
  String? _p1CatalogId;
  int? _p1LengthBand;
  final _p1ColorCtrl = TextEditingController();
  final _p1PlateCtrl = TextEditingController();
  final _p1BtMacCtrl = TextEditingController();
  final _p1BtNameCtrl = TextEditingController();
  bool _p1UseCharging = true;
  String _p1BillingStatus = 'ACTIVE';
  String? _p1NextBillingAt;
  List<_JsonMap> _pendingRequests = [];
  List<_JsonMap> _sharedWith = [];

  Map<String, dynamic>? _secondaryCar;
  final _p2PlateCtrl = TextEditingController();
  final _p2BtMacCtrl = TextEditingController();
  final _p2BtNameCtrl = TextEditingController();
  bool _p2UseCharging = true;
  Map<String, String> _knownBtDevices = {};

  @override
  void initState() {
    super.initState();
    _loadLocalBtCache();
    _fetchVehiclesState();
  }

  @override
  void dispose() {
    _p1BrandCtrl.dispose();
    _p1ModelCtrl.dispose();
    _p1CustomMakeModelCtrl.dispose();
    _p1CustomFocusNode.dispose();
    _p1ColorCtrl.dispose();
    _p1PlateCtrl.dispose();
    _p1BtMacCtrl.dispose();
    _p1BtNameCtrl.dispose();
    _p2PlateCtrl.dispose();
    _p2BtMacCtrl.dispose();
    _p2BtNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadLocalBtCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final namesJson = prefs.getString('car_bt_names_json');
      final Map<String, String> map = {};
      if (namesJson != null && namesJson.isNotEmpty) {
        final decoded = json.decode(namesJson);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (k.toString().trim().isNotEmpty) {
              map[k.toString().trim().toUpperCase()] = v.toString().trim();
            }
          });
        }
      }
      final csvMacs = (prefs.getString('car_bt_mac') ?? '')
          .split(',')
          .map((e) => e.trim().toUpperCase())
          .where((e) => e.isNotEmpty);
      for (final m in csvMacs) {
        map.putIfAbsent(m, () => m);
      }
      if (mounted) setState(() => _knownBtDevices = map);
    } catch (_) {}
  }

  void _snack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.red.shade700 : Colors.green.shade700,
      ),
    );
  }

  void _applyBackendPayload(Map<String, dynamic> data) {
    final fees = (data['fees'] as Map?) ?? {};
    _creditsBalance = (data['creditsBalance'] as num?)?.toInt() ?? _creditsBalance;
    _feeP1 = (fees['primaryMonthlyCredits'] as num?)?.toInt() ?? _feeP1;
    _feeP2 = (fees['secondaryMonthlyCredits'] as num?)?.toInt() ?? _feeP2;
    _wrongCarPenalty = (fees['wrongCarPenaltyCredits'] as num?)?.toInt() ?? _wrongCarPenalty;
    _macroRadiusM = (fees['macroRadiusM'] as num?)?.toInt() ?? _macroRadiusM;

    final p1 = data['primaryVehicle'] as Map?;
    if (p1 != null) {
      _p1BrandCtrl.text = (p1['brand'] ?? '').toString();
      _p1ModelCtrl.text = (p1['model'] ?? '').toString();
      _p1CatalogId = (p1['makeModelCatalogId']?.toString().trim().isNotEmpty == true)
          ? p1['makeModelCatalogId'].toString().trim()
          : null;
      _p1CustomMakeModelCtrl.text = (p1['customMakeModel'] ?? '').toString();
      final lb = (p1['lengthBand'] as num?)?.toInt();
      if (lb != null && lb >= 1 && lb <= 5) {
        _p1LengthBand = lb;
      } else {
        final inferred = matchVehicleInCatalog(_p1BrandCtrl.text, _p1ModelCtrl.text);
        if (inferred != null) {
          _p1CatalogId ??= inferred.id;
          _p1LengthBand = inferred.defaultBand.code;
        }
      }
      _p1ColorCtrl.text = (p1['color'] ?? '').toString();
      final plate = (p1['plate'] ?? '').toString();
      if (plate.isNotEmpty) _p1PlateCtrl.text = plate;
      _p1BtMacCtrl.text = (p1['btMac'] ?? '').toString();
      _p1BtNameCtrl.text = (p1['btName'] ?? '').toString();
      _p1UseCharging = p1['useCharging'] != false;
      _p1BillingStatus = (p1['billingStatus'] ?? 'ACTIVE').toString();
      _p1NextBillingAt = p1['nextBillingAt']?.toString();
      _pendingRequests = ((p1['pendingRequests'] as List?) ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      _sharedWith = ((p1['sharedWith'] as List?) ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    } else {
      _pendingRequests = [];
      _sharedWith = [];
    }

    final p2 = data['secondaryVehicle'] as Map?;
    if (p2 != null) {
      _secondaryCar = Map<String, dynamic>.from(p2);
      _p2BtMacCtrl.text = (p2['btMac'] ?? '').toString();
      _p2BtNameCtrl.text = (p2['btName'] ?? '').toString();
      _p2UseCharging = p2['useCharging'] != false;
    } else {
      _secondaryCar = null;
    }
  }

  Future<void> _fetchVehiclesState() async {
    setState(() {
      _loading = true;
      _errorMsg = null;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      _creditsBalance = prefs.getInt('credits_balance') ?? _creditsBalance;
      _userLevel = (prefs.getInt('user_level') ?? 3).clamp(1, 3);
      _lvl1Name = prefs.getString('user_level_1_name') ?? 'Beginner';
      _lvl2Name = prefs.getString('user_level_2_name') ?? 'Tester';
      _lvl3Name = prefs.getString('user_level_3_name') ?? 'Pioneer';
      if (_p1PlateCtrl.text.trim().isEmpty) {
        _p1PlateCtrl.text = (prefs.getString('car_plate') ?? '').trim().toUpperCase();
      }
      if (_p1BrandCtrl.text.trim().isEmpty) {
        _p1BrandCtrl.text = (prefs.getString('car_brand') ?? '').trim();
      }
      if (_p1ModelCtrl.text.trim().isEmpty) {
        _p1ModelCtrl.text = (prefs.getString('car_model') ?? '').trim();
      }
      if (_p1CustomMakeModelCtrl.text.trim().isEmpty) {
        _p1CustomMakeModelCtrl.text = (prefs.getString('car_custom_make_model') ?? '').trim();
      }
      _p1CatalogId ??= prefs.getString('car_catalog_id');
      final savedBand = prefs.getInt('car_length_band');
      if (_p1LengthBand == null && savedBand != null && savedBand >= 1 && savedBand <= 5) {
        _p1LengthBand = savedBand;
      }
      if (_p1ColorCtrl.text.trim().isEmpty) {
        _p1ColorCtrl.text = (prefs.getString('car_color') ?? '').trim();
      }
      if (_p1BtMacCtrl.text.trim().isEmpty) {
        _p1BtMacCtrl.text = (prefs.getString('car_bt_mac') ?? '').split(',').first.trim().toUpperCase();
      }

      final uri = Uri.parse('${widget.backendBaseUrl}/api/vehicles/my?userId=${Uri.encodeComponent(widget.userId)}');
      final res = await http.get(uri).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final decoded = json.decode(res.body);
        if (decoded is Map<String, dynamic> && mounted) {
          setState(() {
            _applyBackendPayload(decoded);
            if (decoded['schemaReady'] == false) {
              _errorMsg = 'Schema multi-auto in attesa di esecuzione SQL su Supabase.';
            }
          });
          await _syncLocalPrefsAndNative();
        }
      } else if (mounted) {
        setState(() => _errorMsg = 'Impossibile caricare le auto dal server (${res.statusCode}).');
      }
    } catch (e) {
      if (mounted) setState(() => _errorMsg = 'Errore di connessione: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _syncLocalPrefsAndNative() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('credits_balance', _creditsBalance);
      final p1Mac = _p1BtMacCtrl.text.trim().toUpperCase();
      final p2Mac = (_secondaryCar != null ? (_secondaryCar!['btMac'] ?? _p2BtMacCtrl.text) : '').toString().trim().toUpperCase();

      if (_p1BrandCtrl.text.trim().isNotEmpty) await prefs.setString('car_brand', _p1BrandCtrl.text.trim());
      if (_p1ModelCtrl.text.trim().isNotEmpty) await prefs.setString('car_model', _p1ModelCtrl.text.trim());
      if (_p1CustomMakeModelCtrl.text.trim().isNotEmpty) {
        await prefs.setString('car_custom_make_model', _p1CustomMakeModelCtrl.text.trim());
      } else {
        await prefs.remove('car_custom_make_model');
      }
      if (_p1CatalogId != null && _p1CatalogId!.isNotEmpty) {
        await prefs.setString('car_catalog_id', _p1CatalogId!);
      } else {
        await prefs.remove('car_catalog_id');
      }
      if (_p1LengthBand != null && _p1LengthBand! >= 1 && _p1LengthBand! <= 5) {
        await prefs.setInt('car_length_band', _p1LengthBand!);
      }
      final p2Lb = (_secondaryCar != null) ? (_secondaryCar!['lengthBand'] as num?)?.toInt() : null;
      if (p2Lb != null && p2Lb >= 1 && p2Lb <= 5) {
        await prefs.setInt('car_p2_length_band', p2Lb);
      } else {
        await prefs.remove('car_p2_length_band');
      }
      if (_p1ColorCtrl.text.trim().isNotEmpty) await prefs.setString('car_color', _p1ColorCtrl.text.trim());
      if (_p1PlateCtrl.text.trim().isNotEmpty) await prefs.setString('car_plate', _p1PlateCtrl.text.trim().toUpperCase());
      await prefs.setBool('car_p1_use_charging', _p1UseCharging);

      final allMacs = <String>[];
      if (p1Mac.isNotEmpty) allMacs.add(p1Mac);
      if (p2Mac.isNotEmpty && !allMacs.contains(p2Mac)) allMacs.add(p2Mac);
      if (allMacs.isNotEmpty) {
        await prefs.setString('car_bt_mac', allMacs.join(','));
      }
      if (p1Mac.isNotEmpty) {
        await prefs.setString('car_bt_mac_p1', p1Mac);
      } else {
        await prefs.remove('car_bt_mac_p1');
      }
      if (p2Mac.isNotEmpty) {
        await prefs.setString('car_bt_mac_p2', p2Mac);
        await prefs.setBool('car_p2_use_charging', _p2UseCharging);
      } else {
        await prefs.remove('car_bt_mac_p2');
      }

      await _bgChannel.invokeMethod('syncConfigToNative', {
        if (allMacs.isNotEmpty) 'carBtMac': allMacs.join(','),
        'carBtMacP1': p1Mac,
        'carBtMacP2': p2Mac,
        'p1UseCharging': _p1UseCharging,
        'p2UseCharging': _p2UseCharging,
      });
    } catch (_) {}
  }

  Future<void> _openCatalogPicker() async {
    String query = '';
    int? bandFilter;
    bool choseManualFallback = false;
    final picked = await showModalBottomSheet<VehicleCatalogEntry>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final filtered = searchVehicleCatalog(query, bandFilter: bandFilter);
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
              child: SizedBox(
                height: MediaQuery.of(ctx).size.height * 0.76,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                      child: TextField(
                        autofocus: true,
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: 'Cerca marca o modello (es. Citroen C3, VW Golf, Panda...)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (v) => setSheetState(() => query = v),
                      ),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      child: Row(
                        children: [
                          ChoiceChip(
                            label: const Text('Tutte'),
                            selected: bandFilter == null,
                            onSelected: (_) => setSheetState(() => bandFilter = null),
                          ),
                          const SizedBox(width: 6),
                          ...VehicleLengthBand.values.map((b) => Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: Text('${b.code}·${b.shortLabel.split(" ").first}'),
                                  selected: bandFilter == b.code,
                                  onSelected: (sel) => setSheetState(() => bandFilter = sel ? b.code : null),
                                ),
                              )),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text('Nessun modello trovato nel catalogo.', textAlign: TextAlign.center),
                                    const SizedBox(height: 12),
                                    ElevatedButton.icon(
                                      onPressed: () {
                                        choseManualFallback = true;
                                        Navigator.pop(ctx);
                                      },
                                      icon: const Icon(Icons.edit_note),
                                      label: const Text('Inserisci modello manualmente'),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (c, idx) => const Divider(height: 1),
                              itemBuilder: (c, i) {
                                final item = filtered[i];
                                return ListTile(
                                  dense: true,
                                  title: Text(item.displayName, style: const TextStyle(fontWeight: FontWeight.w600)),
                                  subtitle: Text('~${item.lengthMeters.toStringAsFixed(2)} m · ${item.defaultBand.fullLabel}'),
                                  trailing: const Icon(Icons.chevron_right),
                                  onTap: () => Navigator.pop(ctx, item),
                                );
                              },
                            ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: TextButton.icon(
                        onPressed: () {
                          choseManualFallback = true;
                          Navigator.pop(ctx);
                        },
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('Non trovi il tuo modello? Inseriscilo come testo libero'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (!mounted) return;
    if (picked != null) {
      setState(() {
        _p1CatalogId = picked.id;
        _p1BrandCtrl.text = picked.brand;
        _p1ModelCtrl.text = picked.model;
        _p1CustomMakeModelCtrl.clear();
        _p1LengthBand = picked.defaultBand.code;
      });
    } else if (choseManualFallback) {
      setState(() {
        _p1CatalogId = null;
        if (query.trim().isNotEmpty && _p1CustomMakeModelCtrl.text.trim().isEmpty) {
          _p1CustomMakeModelCtrl.text = query.trim();
        }
      });
      _p1CustomFocusNode.requestFocus();
    }
  }

  Future<void> _savePrimaryCar() async {
    final plate = _p1PlateCtrl.text.trim().toUpperCase();
    if (plate.replaceAll(RegExp(r'[^A-Z0-9]'), '').length < 4) {
      _snack('Inserisci una targa valida per l\'auto principale.', isError: true);
      return;
    }
    if (_p1LengthBand == null || _p1LengthBand! < 1 || _p1LengthBand! > 5) {
      _snack('Seleziona la fascia di lunghezza della tua auto (obbligatoria).', isError: true);
      return;
    }
    final hasVehicleName = _p1BrandCtrl.text.trim().isNotEmpty ||
        _p1ModelCtrl.text.trim().isNotEmpty ||
        _p1CustomMakeModelCtrl.text.trim().isNotEmpty;
    if (!hasVehicleName) {
      _snack('Inserisci marca/modello (dal catalogo o testo libero) per l\'auto principale.', isError: true);
      return;
    }
    setState(() => _savingP1 = true);
    try {
      final res = await http.post(
        Uri.parse('${widget.backendBaseUrl}/api/vehicles/primary'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'userId': widget.userId,
          'brand': _p1BrandCtrl.text.trim(),
          'model': _p1ModelCtrl.text.trim(),
          'makeModelCatalogId': _p1CatalogId,
          'customMakeModel': _p1CustomMakeModelCtrl.text.trim(),
          'lengthBand': _p1LengthBand,
          'color': _p1ColorCtrl.text.trim(),
          'plate': plate,
          'btMac': _p1BtMacCtrl.text.trim().toUpperCase(),
          'btName': _p1BtNameCtrl.text.trim(),
          'useCharging': _p1UseCharging,
        }),
      ).timeout(const Duration(seconds: 12));
      final data = json.decode(res.body);
      if (res.statusCode == 200 && data is Map<String, dynamic>) {
        setState(() => _applyBackendPayload(data));
        await _syncLocalPrefsAndNative();
        final revokedCount = (data['revokedSharesOnPlateChange'] as num?)?.toInt() ?? 0;
        _snack(
          revokedCount > 0
              ? 'Auto principale salvata. Targa modificata: $revokedCount condivisione/i revocata/e per sicurezza.'
              : 'Auto principale (P1) salvata con successo!',
        );
        if (widget.isOnboardingMandatory && mounted) {
          Navigator.pop(context, true);
        }
      } else {
        _snack((data is Map ? data['error'] : null)?.toString() ?? 'Errore salvataggio auto principale', isError: true);
      }
    } catch (e) {
      _snack('Errore di rete: $e', isError: true);
    } finally {
      if (mounted) setState(() => _savingP1 = false);
    }
  }

  Future<void> _requestSecondaryCar() async {
    final plate = _p2PlateCtrl.text.trim().toUpperCase();
    if (plate.replaceAll(RegExp(r'[^A-Z0-9]'), '').length < 4) {
      _snack('Inserisci la targa completa dell\'auto aggiuntiva.', isError: true);
      return;
    }
    setState(() => _submittingP2 = true);
    try {
      final res = await http.post(
        Uri.parse('${widget.backendBaseUrl}/api/vehicles/secondary/request'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'userId': widget.userId,
          'plate': plate,
          'btMac': _p2BtMacCtrl.text.trim().toUpperCase(),
          'btName': _p2BtNameCtrl.text.trim(),
          'useCharging': _p2UseCharging,
        }),
      ).timeout(const Duration(seconds: 12));
      final data = json.decode(res.body);
      if (res.statusCode == 200 && data is Map<String, dynamic>) {
        _p2PlateCtrl.clear();
        setState(() => _applyBackendPayload(data));
        await _syncLocalPrefsAndNative();
        _snack(data['message']?.toString() ?? 'Richiesta condivisione inviata al proprietario.');
      } else {
        _snack((data is Map ? data['error'] : null)?.toString() ?? 'Impossibile aggiungere auto aggiuntiva', isError: true);
      }
    } catch (e) {
      _snack('Errore di rete: $e', isError: true);
    } finally {
      if (mounted) setState(() => _submittingP2 = false);
    }
  }

  Future<void> _respondShareRequest(String shareId, String action) async {
    setState(() => _busyAction = true);
    try {
      final res = await http.post(
        Uri.parse('${widget.backendBaseUrl}/api/vehicles/secondary/respond'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'ownerUserId': widget.userId,
          'shareId': shareId,
          'action': action,
        }),
      ).timeout(const Duration(seconds: 10));
      final data = json.decode(res.body);
      if (res.statusCode == 200 && data is Map<String, dynamic>) {
        setState(() => _applyBackendPayload(data));
        _snack(action == 'APPROVE' ? 'Condivisione approvata!' : 'Richiesta rifiutata.');
      } else {
        _snack((data is Map ? data['error'] : null)?.toString() ?? 'Errore risposta richiesta', isError: true);
      }
    } catch (e) {
      _snack('Errore di rete: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _saveSecondaryHardware() async {
    if (_secondaryCar == null) return;
    setState(() => _busyAction = true);
    try {
      final res = await http.post(
        Uri.parse('${widget.backendBaseUrl}/api/vehicles/secondary/update-hardware'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'userId': widget.userId,
          'shareId': _secondaryCar!['shareId'],
          'btMac': _p2BtMacCtrl.text.trim().toUpperCase(),
          'btName': _p2BtNameCtrl.text.trim(),
          'useCharging': _p2UseCharging,
        }),
      ).timeout(const Duration(seconds: 10));
      final data = json.decode(res.body);
      if (res.statusCode == 200 && data is Map<String, dynamic>) {
        setState(() => _applyBackendPayload(data));
        await _syncLocalPrefsAndNative();
        _snack('Bluetooth e ricarica dell\'auto P2 aggiornati.');
      }
    } catch (e) {
      _snack('Errore salvataggio: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _revokeShare({String? shareId, bool isGuestLeaving = false}) async {
    setState(() => _busyAction = true);
    try {
      final res = await http.post(
        Uri.parse('${widget.backendBaseUrl}/api/vehicles/secondary/revoke'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'userId': widget.userId,
          if (shareId != null) 'shareId': shareId,
        }),
      ).timeout(const Duration(seconds: 10));
      final data = json.decode(res.body);
      if (res.statusCode == 200 && data is Map<String, dynamic>) {
        if (isGuestLeaving) {
          _p2BtMacCtrl.clear();
          _p2BtNameCtrl.clear();
        }
        setState(() => _applyBackendPayload(data));
        await _syncLocalPrefsAndNative();
        _snack(isGuestLeaving ? 'Auto aggiuntiva rimossa.' : 'Condivisione revocata.');
      }
    } catch (e) {
      _snack('Errore revoca: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _reactivateSecondaryBilling() async {
    setState(() => _busyAction = true);
    try {
      final res = await http.post(
        Uri.parse('${widget.backendBaseUrl}/api/vehicles/reactivate-billing'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'userId': widget.userId}),
      ).timeout(const Duration(seconds: 10));
      final data = json.decode(res.body);
      if (res.statusCode == 200 && data is Map<String, dynamic>) {
        setState(() => _applyBackendPayload(data));
        await _syncLocalPrefsAndNative();
        final status = (_secondaryCar?['status'] ?? '').toString();
        _snack(
          status == 'ACTIVE'
              ? 'Auto aggiuntiva (P2) riattivata!'
              : 'Crediti ancora insufficienti per riattivare P2 ($_feeP2 crediti/mese).',
          isError: status != 'ACTIVE',
        );
      }
    } catch (e) {
      _snack('Errore riattivazione: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Widget _buildBtPickerRow(TextEditingController macCtrl, TextEditingController nameCtrl) {
    if (_knownBtDevices.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DropdownButtonFormField<String>(
        value: _knownBtDevices.containsKey(macCtrl.text.trim().toUpperCase())
            ? macCtrl.text.trim().toUpperCase()
            : null,
        decoration: const InputDecoration(
          labelText: 'Seleziona da Bluetooth salvati (opzionale)',
          border: OutlineInputBorder(),
          isDense: true,
        ),
        items: _knownBtDevices.entries
            .map((e) => DropdownMenuItem(value: e.key, child: Text('${e.value} (${e.key})', overflow: TextOverflow.ellipsis)))
            .toList(),
        onChanged: (val) {
          if (val != null) {
            setState(() {
              macCtrl.text = val;
              if (nameCtrl.text.trim().isEmpty && _knownBtDevices[val] != val) {
                nameCtrl.text = _knownBtDevices[val]!;
              }
            });
          }
        },
      ),
    );
  }

  Widget _buildPrimaryCarCard() {
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: Colors.indigo.shade50,
                  child: Icon(Icons.directions_car, color: Colors.indigo.shade800),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Auto Principale (P1)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                      Text('Canone: $_feeP1 crediti/mese • Stato: $_p1BillingStatus', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                    ],
                  ),
                ),
              ],
            ),
            if (_p1NextBillingAt != null && _feeP1 > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Prossimo rinnovo: $_p1NextBillingAt', style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
              ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _openCatalogPicker,
              icon: const Icon(Icons.directions_car_outlined, size: 18),
              label: Text(
                _p1CatalogId != null
                    ? 'Catalogo: ${findCatalogEntryById(_p1CatalogId)?.displayName ?? _p1CatalogId} (cambia)'
                    : 'Scegli marca/modello dal catalogo',
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _p1BrandCtrl,
                    decoration: const InputDecoration(labelText: 'Marca * (es. Fiat)', border: OutlineInputBorder(), isDense: true),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _p1ModelCtrl,
                    decoration: const InputDecoration(labelText: 'Modello * (es. Panda)', border: OutlineInputBorder(), isDense: true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _p1CustomMakeModelCtrl,
              focusNode: _p1CustomFocusNode,
              decoration: const InputDecoration(
                labelText: 'Oppure testo libero (se non in catalogo)',
                hintText: 'Es. Fiat Panda 4x4 2019',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (v) {
                if (v.trim().isNotEmpty && _p1CatalogId != null) {
                  setState(() => _p1CatalogId = null);
                }
              },
            ),
            const SizedBox(height: 10),
            InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Fascia lunghezza auto * (obbligatoria)',
                border: OutlineInputBorder(),
                isDense: true,
                contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<int>(
                  value: _p1LengthBand,
                  isExpanded: true,
                  isDense: true,
                  hint: const Text('Seleziona fascia (1–5)'),
                  items: VehicleLengthBand.values
                      .map((b) => DropdownMenuItem<int>(
                            value: b.code,
                            child: Text('${b.code}. ${b.fullLabel}', overflow: TextOverflow.ellipsis),
                          ))
                      .toList(),
                  onChanged: (val) => setState(() => _p1LengthBand = val),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: TextField(controller: _p1ColorCtrl, decoration: const InputDecoration(labelText: 'Colore', border: OutlineInputBorder(), isDense: true))),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _p1PlateCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(labelText: 'Targa * (obbligatoria)', border: OutlineInputBorder(), isDense: true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text('Bluetooth & Ricarica (P1)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            const SizedBox(height: 6),
            _buildBtPickerRow(_p1BtMacCtrl, _p1BtNameCtrl),
            TextField(
              controller: _p1BtMacCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'MAC Bluetooth Auto P1 (es. AA:BB:CC:DD:EE:FF)', border: OutlineInputBorder(), isDense: true),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _p1BtNameCtrl,
              decoration: const InputDecoration(labelText: 'Nome Bluetooth P1 (opzionale)', border: OutlineInputBorder(), isDense: true),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Usa rilevamento ricarica per P1', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              value: _p1UseCharging,
              onChanged: (v) => setState(() => _p1UseCharging = v),
            ),
            if (_pendingRequests.isNotEmpty) ...[
              const Divider(),
              const Text('Richieste di condivisione in attesa', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.deepOrange)),
              const SizedBox(height: 6),
              ..._pendingRequests.map((req) {
                final sid = req['shareId'].toString();
                final name = req['guestDisplayName'].toString();
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: Colors.orange.shade50, borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.orange.shade200)),
                  child: Row(
                    children: [
                      Expanded(child: Text('$name chiede di aggiungere la tua auto come P2', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
                      TextButton(
                        onPressed: _busyAction ? null : () => _respondShareRequest(sid, 'REJECT'),
                        child: const Text('Rifiuta', style: TextStyle(color: Colors.red)),
                      ),
                      const SizedBox(width: 4),
                      ElevatedButton(
                        onPressed: _busyAction ? null : () => _respondShareRequest(sid, 'APPROVE'),
                        child: const Text('Accetta'),
                      ),
                    ],
                  ),
                );
              }),
            ],
            if (_sharedWith.isNotEmpty) ...[
              const Divider(),
              const Text('Condivisioni attive su P1', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              const SizedBox(height: 6),
              ..._sharedWith.map((sh) {
                final sid = sh['shareId'].toString();
                final name = sh['guestDisplayName'].toString();
                final st = sh['status'].toString();
                return Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(color: Colors.indigo.shade50, borderRadius: BorderRadius.circular(10)),
                  child: Row(
                    children: [
                      Icon(Icons.family_restroom, size: 18, color: Colors.indigo.shade800),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Attualmente condivisa con $name${st == 'SUSPENDED' ? ' (in pausa crediti)' : ''}',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      TextButton(
                        onPressed: _busyAction ? null : () => _revokeShare(shareId: sid, isGuestLeaving: false),
                        child: const Text('Revoca', style: TextStyle(color: Colors.red)),
                      ),
                    ],
                  ),
                );
              }),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _savingP1 ? null : _savePrimaryCar,
                icon: const Icon(Icons.save),
                label: Text(_savingP1 ? 'Salvataggio P1...' : 'Salva Auto Principale (P1)'),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo.shade800, foregroundColor: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSecondaryCarCard() {
    if (_userLevel == 1) {
      return Card(
        elevation: 1,
        color: Colors.grey.shade100,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(backgroundColor: Colors.indigo.shade50, child: Icon(Icons.lock_outline, color: Colors.indigo.shade800)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Auto Aggiuntiva (P2) • Dal livello $_lvl2Name', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    const SizedBox(height: 4),
                    Text(
                      'Il livello $_lvl1Name gestisce l\'auto principale (P1) con salvataggio automatico privato del parcheggio. Passa a $_lvl2Name o $_lvl3Name dal Profilo per aggiungere una 2ª targa condivisa.',
                      style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (_secondaryCar != null) {
      final status = (_secondaryCar!['status'] ?? 'PENDING').toString();
      final ownerName = (_secondaryCar!['ownerDisplayName'] ?? '').toString();
      final brand = (_secondaryCar!['brand'] ?? '').toString();
      final model = (_secondaryCar!['model'] ?? '').toString();
      final plateMasked = (_secondaryCar!['plateMasked'] ?? '').toString();
      final titleText = [brand, model].where((e) => e.trim().isNotEmpty).join(' ');
      final isPending = status == 'PENDING';
      final isSuspended = status == 'SUSPENDED';

      return Card(
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: isSuspended ? Colors.amber.shade100 : Colors.teal.shade50,
                    child: Icon(Icons.directions_car_filled, color: isSuspended ? Colors.amber.shade900 : Colors.teal.shade800),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(titleText.isNotEmpty ? '$titleText (P2)' : 'Auto Aggiuntiva (P2)', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                        Text('Targa: $plateMasked • Proprietario: $ownerName', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                      ],
                    ),
                  ),
                  Chip(
                    label: Text(status, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                    backgroundColor: isPending ? Colors.orange.shade100 : (isSuspended ? Colors.amber.shade100 : Colors.green.shade100),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Privacy P2: posizione visibile solo entro $_macroRadiusM m (macro-geofence). Canone: $_feeP2 cr/mese • Penalità errata auto: $_wrongCarPenalty cr.',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
              ),
              if (isPending)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('In attesa di conferma da $ownerName. I $_feeP2 crediti mensili verranno scalati all\'accettazione.', style: TextStyle(fontSize: 12, color: Colors.orange.shade800, fontWeight: FontWeight.w600)),
                ),
              if (isSuspended) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: Colors.amber.shade50, borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.amber.shade300)),
                  child: Row(
                    children: [
                      const Expanded(child: Text('Condivisione in pausa per crediti insufficienti. Ricarica o guadagna crediti e riattiva P2.', style: TextStyle(fontSize: 12))),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: _busyAction ? null : _reactivateSecondaryBilling,
                        child: const Text('Riattiva'),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              const Text('Bluetooth & Ricarica dedicati per P2', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              const SizedBox(height: 6),
              _buildBtPickerRow(_p2BtMacCtrl, _p2BtNameCtrl),
              TextField(
                controller: _p2BtMacCtrl,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'MAC Bluetooth Auto P2', border: OutlineInputBorder(), isDense: true),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _p2BtNameCtrl,
                decoration: const InputDecoration(labelText: 'Nome Bluetooth P2 (opzionale)', border: OutlineInputBorder(), isDense: true),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Usa rilevamento ricarica per P2', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                value: _p2UseCharging,
                onChanged: (v) => setState(() => _p2UseCharging = v),
              ),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busyAction ? null : _saveSecondaryHardware,
                      icon: const Icon(Icons.bluetooth_connected, size: 18),
                      label: const Text('Salva BT / Ricarica'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  TextButton.icon(
                    onPressed: _busyAction ? null : () => _revokeShare(shareId: _secondaryCar!['shareId']?.toString(), isGuestLeaving: true),
                    icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                    label: const Text('Rimuovi P2', style: TextStyle(color: Colors.red)),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(backgroundColor: Colors.teal.shade50, child: Icon(Icons.add_road, color: Colors.teal.shade800)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Auto Aggiuntiva (P2)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                      Text('Canone: $_feeP2 crediti/mese • Max 1 auto aggiuntiva', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Per tutelare la privacy, la targa deve essere già registrata come auto principale di un altro utente, che dovrà approvare la condivisione. La posizione di P2 sarà visibile solo entro $_macroRadiusM m.',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _p2PlateCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Targa Auto Aggiuntiva (es. AB123CD)', border: OutlineInputBorder(), isDense: true),
            ),
            const SizedBox(height: 10),
            _buildBtPickerRow(_p2BtMacCtrl, _p2BtNameCtrl),
            TextField(
              controller: _p2BtMacCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'MAC Bluetooth Auto P2 (opzionale)', border: OutlineInputBorder(), isDense: true),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Usa rilevamento ricarica per P2', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              value: _p2UseCharging,
              onChanged: (v) => setState(() => _p2UseCharging = v),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _submittingP2 ? null : _requestSecondaryCar,
                icon: const Icon(Icons.send),
                label: Text(_submittingP2 ? 'Invio richiesta...' : 'Richiedi Abbinamento Auto Aggiuntiva'),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.teal.shade700, foregroundColor: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isOnboardingMandatory ? 'Step 2 • Scheda Veicolo (P1)' : 'Le mie Auto (P1 / P2)'),
        backgroundColor: Colors.indigo.shade800,
        foregroundColor: Colors.white,
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _loading ? null : _fetchVehiclesState),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _fetchVehiclesState,
              child: ListView(
                padding: const EdgeInsets.all(14),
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
                          Icon(Icons.directions_car_filled_outlined, color: Color(0xFFC2410C), size: 22),
                          SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Compilazione obbligatoria • Step 2 di 2',
                                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: Color(0xFF9A3412)),
                                ),
                                SizedBox(height: 3),
                                Text(
                                  'Compila Marca/Modello (*), Fascia lunghezza (*) e Targa (*) della tua auto principale (P1), poi premi "Salva Auto Principale".',
                                  style: TextStyle(fontSize: 12.5, color: Color(0xFF9A3412)),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(color: Colors.indigo.shade50, borderRadius: BorderRadius.circular(12)),
                    child: Row(
                      children: [
                        Icon(Icons.account_balance_wallet, color: Colors.indigo.shade800, size: 20),
                        const SizedBox(width: 8),
                        Text('Saldo crediti: $_creditsBalance', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.indigo.shade900)),
                        const Spacer(),
                        Text('P1: $_feeP1/m • P2: $_feeP2/m', style: TextStyle(fontSize: 12, color: Colors.indigo.shade700, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  if (_errorMsg != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: Colors.amber.shade50, borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.amber.shade300)),
                      child: Text(_errorMsg!, style: TextStyle(fontSize: 12.5, color: Colors.amber.shade900)),
                    ),
                  ],
                  const SizedBox(height: 12),
                  _buildPrimaryCarCard(),
                  const SizedBox(height: 14),
                  _buildSecondaryCarCard(),
                  const SizedBox(height: 24),
                ],
              ),
            ),
    );
  }
}
