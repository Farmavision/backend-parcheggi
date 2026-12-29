import 'package:flutter/services.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class AdminScreen extends StatefulWidget {
  final String? initialPin;
  const AdminScreen({super.key, this.initialPin});
  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  static const String _backendBaseUrl = 'https://parknow-api.onrender.com';
  final _pinCtrl = TextEditingController();
  bool _unlocked = false;
  bool _loading = false;
  String _adminPin = '';

  @override
  void initState() {
    super.initState();
    if (widget.initialPin != null && widget.initialPin!.isNotEmpty) {
      _adminPin = widget.initialPin!;
      _unlocked = true;
      _loadConfig();
    }
  }

  final List<Map<String, dynamic>> _zones = [];
  bool _geofenceZonesEnabled = false;
  bool _selfBookingBlockEnabled = true;
  bool _expandAll = false;
  int _tileRebuildSeed = 0;

  // Sezione 1 — Uscita Casa/Lavoro & Geofence Avvicinamento (A Piedi)
  final _nPassiCtrl = TextEditingController(text: '50');
  final _t0PassiSecCtrl = TextEditingController(text: '30');
  final _geofenceRadiusMCtrl = TextEditingController(text: '100');
  final _deltaGpsMCtrl = TextEditingController(text: '150');
  final _tGraziaMinCtrl = TextEditingController(text: '5');
  final _autoReleaseDelayCtrl = TextEditingController(text: '60');

  // Sezione 2 — Ripartenza, Stato In Auto & Punto di Parcheggio
  final _tCountdownSecCtrl = TextEditingController(text: '30');
  final _dtCountdownMinCtrl = TextEditingController(text: '5');
  final _dSgancioMCtrl = TextEditingController(text: '80');
  final _kRetroProiezioneCtrl = TextEditingController(text: '1.0');
  final _rProssimitaStalloCtrl = TextEditingController(text: '30');
  final _tImbarcoAutoSecCtrl = TextEditingController(text: '180');
  final _vMinRipartenzaCtrl = TextEditingController(text: '10.0');
  final _nMisureRipartenzaCtrl = TextEditingController(text: '3');
  final _dMinRipartenzaCtrl = TextEditingController(text: '25');

  // Sezione 3 — Ciclo Icone Mappa, Ricerca & Verifiche Stallo
  final _tStalloLiberoSecCtrl = TextEditingController(text: '60');
  final _tStalloForseLiberoSecCtrl = TextEditingController(text: '120');
  final _deltaCtrl = TextEditingController(text: '5');
  final _searchRadiusMCtrl = TextEditingController(text: '500');
  final _freeSpotTtlMinCtrl = TextEditingController(text: '15');

  // Sezione 4 — Rilascio Programmato
  final _finRilascioMinCtrl = TextEditingController(text: '30');
  final _rGeofenceSchedMCtrl = TextEditingController(text: '1000');
  final _schedPreNotifyMinCtrl = TextEditingController(text: '15');
  final _schedPostponeMinCtrl = TextEditingController(text: '15');
  final _schedMaxEtaCancelCtrl = TextEditingController(text: '20');
  final _schedEtaDeltaCtrl = TextEditingController(text: '4');
  final _rewardSchedTodayCtrl = TextEditingController(text: '5');
  final _rewardSchedRecurringCtrl = TextEditingController(text: '5');
  String _schedTimeoutMode = 'EXIT_ONLY_FALLBACK';
  final _schedPreTitleCtrl = TextEditingController(text: 'Rilascio parcheggio programmato');
  final _schedPreBodyCtrl = TextEditingController(text: 'Confermi che stai per liberare il parcheggio nella fascia {window_start}–{window_end}?');
  final _schedBtnConfirmCtrl = TextEditingController(text: 'Conferma');
  final _schedBtnPostponeCtrl = TextEditingController(text: 'Posticipa +{postpone_min}m');
  final _schedBtnCancelCtrl = TextEditingController(text: 'Annulla');
  final _lblSchedMainCtrl = TextEditingController(text: 'Rilascio programmato');
  final _lblSchedFindCarCtrl = TextEditingController(text: 'Rilascio parcheggio programmato');
  final _lblSchedTodayCtrl = TextEditingController(text: 'Programma rilascio parcheggio oggi');
  final _lblSchedRecurringCtrl = TextEditingController(text: 'Programma rilascio parcheggio ricorrente');
  final _schedPinUnconfirmedMsgCtrl = TextEditingController(text: 'Aggiornamento: rilascio parcheggio non confermato');
  final _schedPinSoonMsgCtrl = TextEditingController(text: 'Il parcheggio sarà liberato a breve');

  // Sezione 5 — Economia, Crediti, Multi-Auto (P1/P2) & Antifrode
  final _initialCreditsCtrl = TextEditingController(text: '50');
  final _rewardCtrl = TextEditingController(text: '10');
  final _rewardBookingCtrl = TextEditingController(text: '10');
  final _feeCtrl = TextEditingController(text: '5');
  final _penaltyCtrl = TextEditingController(text: '15');
  final _pErrataAutoCtrl = TextEditingController(text: '10');
  final _monthlyPrimaryCarCtrl = TextEditingController(text: '0');
  final _monthlySecondaryCarCtrl = TextEditingController(text: '10');

  // Sezione 6 — Livelli Utente & Banner Privacy Auto Secondaria P2
  final _lvl1NameCtrl = TextEditingController(text: 'Beginner');
  final _lvl2NameCtrl = TextEditingController(text: 'Tester');
  final _lvl3NameCtrl = TextEditingController(text: 'Pioneer');
  final _p2PrivacyCompactCtrl = TextEditingController(
    text: "Parcheggio P2 registrato ma non visibile per privacy dell'altro utente (oltre {raggio} m di distanza).",
  );
  final _p2PrivacyTitleCtrl = TextEditingController(
    text: "Parcheggio P2 registrato ma non visibile per privacy dell'altro utente",
  );
  final _p2PrivacyBodyCtrl = TextEditingController(
    text: "La posizione apparirà automaticamente sulla mappa quando sarai entro {raggio} m dall'auto.",
  );
  final _parkingCdsDisclaimerCtrl = TextEditingController(
    text: 'Le indicazioni di parcheggio sono fornite dalla community e vanno sempre verificate sul posto nel rispetto del Codice della Strada e della segnaletica vigente.',
  );
  final _parkingSizeWarnYellowCtrl = TextEditingController(
    text: 'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto (spazio al limite).',
  );
  final _parkingSizeWarnRedCtrl = TextEditingController(
    text: 'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto (stallo stretto per il tuo mezzo).',
  );
  final _parkingSizeWarnFallbackCtrl = TextEditingController(
    text: 'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto.',
  );

  // Sezione 7 — Notifiche di Sistema (Modificabili Live)
  final _nHomeExitTitleCtrl = TextEditingController(text: "Stai andando a prendere l'auto?");
  final _nHomeExitBodyCtrl = TextEditingController(text: "Hai appena lasciato casa o lavoro. Conferma se stai per liberare il tuo parcheggio.");
  final _nGeofenceTitleCtrl = TextEditingController(text: "Stai lasciando il parcheggio?");
  final _nGeofenceBodyCtrl = TextEditingController(text: "Ti stai avvicinando alla tua auto. Conferma per segnalare lo stallo in rilascio.");
  final _nCountdownTitleCtrl = TextEditingController(text: "Il sistema ha rilevato la ripartenza");
  final _nCountdownBodyCtrl = TextEditingController(text: "Conferma automatica tra {sec}s • Premi NEGA se non sei in auto.");
  final _nWifiTitleCtrl = TextEditingController(text: "Nuova rete Wi-Fi: {ssid}");
  final _nWifiBodyCtrl = TextEditingController(text: "È Casa o Lavoro?");
  final _nReleasedTitleCtrl = TextEditingController(text: "Parcheggio liberato");
  final _nReleasedBodyCtrl = TextEditingController(text: "Segnaposto P attivato sulla mappa: stallo segnalato come libero.");

  // Sezione 9 — SOS Parcheggio (Richiesta Urgente Community)
  bool _sosEnabled = true;
  final _sosCostCreditsCtrl = TextEditingController(text: '2');
  final _sosRewardCreditsCtrl = TextEditingController(text: '3');
  final _sosTtlMinCtrl = TextEditingController(text: '5');
  final _sosCooldownMinCtrl = TextEditingController(text: '10');
  final _sosButtonLabelCtrl = TextEditingController(text: 'SOS Parcheggio');
  final _sosNotifTitleCtrl = TextEditingController(text: 'SOS Parcheggio nella tua zona');
  final _sosNotifBodyCtrl = TextEditingController(
    text: 'Un automobilista cerca posto entro {raggio} m dalla tua auto. Parti a breve? Rispondi e guadagna +{crediti} crediti!',
  );

  List<TextEditingController> get _allManagedControllers => [
        _nPassiCtrl, _t0PassiSecCtrl, _geofenceRadiusMCtrl, _deltaGpsMCtrl, _tGraziaMinCtrl, _autoReleaseDelayCtrl,
        _tCountdownSecCtrl, _dtCountdownMinCtrl, _dSgancioMCtrl, _kRetroProiezioneCtrl,
        _rProssimitaStalloCtrl, _tImbarcoAutoSecCtrl, _vMinRipartenzaCtrl, _nMisureRipartenzaCtrl, _dMinRipartenzaCtrl,
        _tStalloLiberoSecCtrl, _tStalloForseLiberoSecCtrl, _deltaCtrl, _searchRadiusMCtrl, _freeSpotTtlMinCtrl,
        _finRilascioMinCtrl, _rGeofenceSchedMCtrl, _schedPreNotifyMinCtrl, _schedPostponeMinCtrl,
        _schedMaxEtaCancelCtrl, _schedEtaDeltaCtrl, _rewardSchedTodayCtrl, _rewardSchedRecurringCtrl,
        _schedPreTitleCtrl, _schedPreBodyCtrl, _schedBtnConfirmCtrl, _schedBtnPostponeCtrl, _schedBtnCancelCtrl,
        _lblSchedMainCtrl, _lblSchedFindCarCtrl, _lblSchedTodayCtrl, _lblSchedRecurringCtrl,
        _schedPinUnconfirmedMsgCtrl, _schedPinSoonMsgCtrl,
        _initialCreditsCtrl, _rewardCtrl, _rewardBookingCtrl, _feeCtrl, _penaltyCtrl, _pErrataAutoCtrl, _monthlyPrimaryCarCtrl, _monthlySecondaryCarCtrl,
        _lvl1NameCtrl, _lvl2NameCtrl, _lvl3NameCtrl, _p2PrivacyCompactCtrl, _p2PrivacyTitleCtrl, _p2PrivacyBodyCtrl,
        _parkingCdsDisclaimerCtrl, _parkingSizeWarnYellowCtrl, _parkingSizeWarnRedCtrl, _parkingSizeWarnFallbackCtrl,
        _nHomeExitTitleCtrl, _nHomeExitBodyCtrl, _nGeofenceTitleCtrl, _nGeofenceBodyCtrl,
        _nCountdownTitleCtrl, _nCountdownBodyCtrl, _nWifiTitleCtrl, _nWifiBodyCtrl, _nReleasedTitleCtrl, _nReleasedBodyCtrl,
        _sosCostCreditsCtrl, _sosRewardCreditsCtrl, _sosTtlMinCtrl, _sosCooldownMinCtrl,
        _sosButtonLabelCtrl, _sosNotifTitleCtrl, _sosNotifBodyCtrl,
      ];

  @override
  void dispose() {
    _pinCtrl.dispose();
    for (final c in _allManagedControllers) {
      c.dispose();
    }
    super.dispose();
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: isError ? Colors.red.shade700 : Colors.green.shade700),
    );
  }

  Future<Map<String, dynamic>> _apiCall(String method, String path, {Map<String, dynamic>? body, String? pin}) async {
    final uri = Uri.parse('$_backendBaseUrl$path');
    final headers = {'Content-Type': 'application/json', 'x-admin-pin': pin ?? _adminPin};
    http.Response res;
    if (method == 'POST') {
      res = await http.post(uri, headers: headers, body: json.encode(body ?? {})).timeout(const Duration(seconds: 12));
    } else if (method == 'DELETE') {
      res = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 12));
    } else {
      res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 12));
    }
    final dynamic decoded = res.body.isNotEmpty ? json.decode(res.body) : {};
    return {'status': res.statusCode, 'data': decoded is Map<String, dynamic> ? decoded : <String, dynamic>{}};
  }

  Future<void> _unlockWithPin() async {
    final entered = _pinCtrl.text.trim();
    if (entered.isEmpty) return;
    setState(() => _loading = true);
    try {
      final r = await _apiCall('POST', '/api/admin/verify-pin', body: {'pin': entered}, pin: entered);
      if (r['status'] == 200) {
        _adminPin = entered;
        _unlocked = true;
        await _loadConfig();
      } else {
        _showSnack('PIN errato', isError: true);
      }
    } catch (_) {
      _showSnack('Errore connessione server', isError: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadConfig() async {
    try {
      final results = await Future.wait([
        _apiCall('GET', '/api/admin/settings'),
        _apiCall('GET', '/api/admin/config'),
      ]);
      final r = results[0];
      final rCfg = results[1];
      if (r['status'] == 200) {
        final data = r['data'] as Map<String, dynamic>;
        final cfgData = rCfg['status'] == 200 ? (rCfg['data'] as Map<String, dynamic>) : <String, dynamic>{};
        final cfgParams = (cfgData['params'] is Map) ? Map<String, dynamic>.from(cfgData['params'] as Map) : <String, dynamic>{};
        final rawZones = cfgData['zones'];
        final spLoad = await SharedPreferences.getInstance();

        if (!mounted) return;
        setState(() {
          // Sezione 1
          _nPassiCtrl.text = (data['n_passi'] ?? spLoad.getInt('n_passi') ?? 50).toString();
          _t0PassiSecCtrl.text = (data['t0_passi_sec'] ?? spLoad.getInt('t0_passi_sec') ?? 30).toString();
          _geofenceRadiusMCtrl.text = (data['geofence_radius_m'] ?? spLoad.getInt('geofence_radius_m') ?? 100).toString();
          _deltaGpsMCtrl.text = (data['delta_gps_m'] ?? spLoad.getInt('delta_gps_m') ?? 150).toString();
          _tGraziaMinCtrl.text = (data['t_grazia_min'] ?? spLoad.getInt('t_grazia_min') ?? 5).toString();
          _autoReleaseDelayCtrl.text = (data['auto_release_delay_s'] ?? spLoad.getInt('auto_release_delay_s') ?? 60).toString();

          // Sezione 2
          _tCountdownSecCtrl.text = (data['t_countdown_sec'] ?? spLoad.getInt('t_countdown_sec') ?? 30).toString();
          _dtCountdownMinCtrl.text = (data['dt_countdown_min'] ?? spLoad.getInt('dt_countdown_min') ?? 5).toString();
          _dSgancioMCtrl.text = (data['d_sgancio_m'] ?? spLoad.getInt('d_sgancio_m') ?? 80).toString();
          final rawKRetro = data['k_retro_proiezione_parcheggio'] ?? spLoad.getDouble('k_retro_proiezione_parcheggio') ?? 1.0;
          final parsedKRetro = (double.tryParse(rawKRetro.toString().replaceAll(',', '.')) ?? 1.0).clamp(0.0, 2.5);
          _kRetroProiezioneCtrl.text = parsedKRetro.toString();

          final parsedRPros = (int.tryParse((data['r_prossimita_stallo_m'] ?? spLoad.getInt('r_prossimita_stallo_m') ?? 30).toString()) ?? 30).clamp(10, 80);
          _rProssimitaStalloCtrl.text = parsedRPros.toString();
          final parsedTImb = (int.tryParse((data['t_imbarco_auto_sec'] ?? spLoad.getInt('t_imbarco_auto_sec') ?? 180).toString()) ?? 180).clamp(30, 600);
          _tImbarcoAutoSecCtrl.text = parsedTImb.toString();
          final rawVMin = data['v_min_ripartenza_kmh'] ?? spLoad.getDouble('v_min_ripartenza_kmh') ?? 10.0;
          final parsedVMin = (double.tryParse(rawVMin.toString().replaceAll(',', '.')) ?? 10.0).clamp(6.0, 25.0);
          _vMinRipartenzaCtrl.text = parsedVMin.toString();
          final parsedNMis = (int.tryParse((data['n_misure_ripartenza'] ?? spLoad.getInt('n_misure_ripartenza') ?? 3).toString()) ?? 3).clamp(2, 8);
          _nMisureRipartenzaCtrl.text = parsedNMis.toString();
          final parsedDMin = (int.tryParse((data['d_min_ripartenza_m'] ?? spLoad.getInt('d_min_ripartenza_m') ?? 25).toString()) ?? 25).clamp(10, 100);
          _dMinRipartenzaCtrl.text = parsedDMin.toString();

          // Sezione 3
          _tStalloLiberoSecCtrl.text = (data['t_stallo_libero_sec'] ?? spLoad.getInt('t_stallo_libero_sec') ?? 60).toString();
          _tStalloForseLiberoSecCtrl.text = (data['t_stallo_forselibero_sec'] ?? spLoad.getInt('t_stallo_forselibero_sec') ?? 120).toString();
          _deltaCtrl.text = (data['release_delta_minutes'] ?? cfgParams['release_delta_minutes'] ?? 5).toString();
          _searchRadiusMCtrl.text = (data['search_radius_meters'] ?? cfgParams['search_radius_meters'] ?? 500).toString();
          _freeSpotTtlMinCtrl.text = (data['free_spot_ttl_minutes'] ?? cfgParams['free_spot_ttl_minutes'] ?? 15).toString();

          // Sezione 4
          _finRilascioMinCtrl.text = (data['fin_rilascio_min'] ?? 30).toString();
          _rGeofenceSchedMCtrl.text = (data['r_geofence_rilascioprogrammato_m'] ?? 1000).toString();
          _schedPreNotifyMinCtrl.text = (data['sched_pre_notify_min'] ?? 15).toString();
          _schedPostponeMinCtrl.text = (data['sched_postpone_step_min'] ?? 15).toString();
          _schedMaxEtaCancelCtrl.text = (data['sched_max_eta_cancel_min'] ?? 20).toString();
          _schedEtaDeltaCtrl.text = (data['sched_eta_alert_delta_min'] ?? 4).toString();
          _rewardSchedTodayCtrl.text = (data['reward_sched_today'] ?? 5).toString();
          _rewardSchedRecurringCtrl.text = (data['reward_sched_recurring'] ?? 5).toString();
          final rawTm = data['sched_pre_notify_timeout_mode']?.toString() ?? 'EXIT_ONLY_FALLBACK';
          if (const ['EXIT_ONLY_FALLBACK', 'PROCEED_WINDOW', 'SKIP_TODAY'].contains(rawTm)) {
            _schedTimeoutMode = rawTm;
          }
          void setStrIfNonEmpty(dynamic src, TextEditingController ctrl) {
            final s = src?.toString().trim() ?? '';
            if (s.isNotEmpty) ctrl.text = s;
          }
          setStrIfNonEmpty(data['sched_pre_notify_title'], _schedPreTitleCtrl);
          setStrIfNonEmpty(data['sched_pre_notify_body'], _schedPreBodyCtrl);
          setStrIfNonEmpty(data['sched_pre_notify_btn_confirm'], _schedBtnConfirmCtrl);
          setStrIfNonEmpty(data['sched_pre_notify_btn_postpone'], _schedBtnPostponeCtrl);
          setStrIfNonEmpty(data['sched_pre_notify_btn_cancel'], _schedBtnCancelCtrl);
          setStrIfNonEmpty(data['label_sched_main'], _lblSchedMainCtrl);
          setStrIfNonEmpty(data['label_sched_find_car'], _lblSchedFindCarCtrl);
          setStrIfNonEmpty(data['label_sched_today'], _lblSchedTodayCtrl);
          setStrIfNonEmpty(data['label_sched_recurring'], _lblSchedRecurringCtrl);
          setStrIfNonEmpty(data['sched_pin_unconfirmed_msg'], _schedPinUnconfirmedMsgCtrl);
          setStrIfNonEmpty(data['sched_pin_soon_msg'], _schedPinSoonMsgCtrl);

          // Sezione 5
          _initialCreditsCtrl.text = (data['initial_credits'] ?? cfgParams['initial_credits'] ?? 50).toString();
          _rewardCtrl.text = (data['reward_release'] ?? cfgParams['release_reward'] ?? 10).toString();
          _rewardBookingCtrl.text = (data['reward_booking'] ?? cfgParams['reward_booking'] ?? 10).toString();
          _feeCtrl.text = (data['fee_search'] ?? cfgParams['search_fee'] ?? 5).toString();
          _penaltyCtrl.text = (data['penalty_false_release'] ?? cfgParams['cancellation_penalty'] ?? 15).toString();
          _pErrataAutoCtrl.text = (data['p_errata_auto'] ?? 10).toString();
          _monthlyPrimaryCarCtrl.text = (data['monthly_credits_primary_car'] ?? 0).toString();
          _monthlySecondaryCarCtrl.text = (data['monthly_credits_secondary_car'] ?? 10).toString();
          final sbRaw = data['self_booking_block_enabled'] ?? cfgParams['self_booking_block_enabled'] ?? 1;
          _selfBookingBlockEnabled = (int.tryParse(sbRaw.toString()) ?? 1) != 0;

          // Sezione 6
          setStrIfNonEmpty(data['user_level_1_name'], _lvl1NameCtrl);
          setStrIfNonEmpty(data['user_level_2_name'], _lvl2NameCtrl);
          setStrIfNonEmpty(data['user_level_3_name'], _lvl3NameCtrl);
          setStrIfNonEmpty(data['p2_privacy_banner_compact'], _p2PrivacyCompactCtrl);
          setStrIfNonEmpty(data['p2_privacy_banner_title'], _p2PrivacyTitleCtrl);
          setStrIfNonEmpty(data['p2_privacy_banner_body'], _p2PrivacyBodyCtrl);
          setStrIfNonEmpty(data['parking_cds_disclaimer_text'], _parkingCdsDisclaimerCtrl);
          setStrIfNonEmpty(data['parking_size_warning_yellow'], _parkingSizeWarnYellowCtrl);
          setStrIfNonEmpty(data['parking_size_warning_red'], _parkingSizeWarnRedCtrl);
          setStrIfNonEmpty(data['parking_size_warning_text'], _parkingSizeWarnFallbackCtrl);

          // Sezione 9 — SOS Parcheggio
          final sosEnRaw = data['sos_enabled'] ?? cfgParams['sos_enabled'] ?? 1;
          _sosEnabled = (int.tryParse(sosEnRaw.toString()) ?? 1) != 0;
          _sosCostCreditsCtrl.text = (data['sos_request_cost_credits'] ?? cfgParams['sos_request_cost_credits'] ?? 2).toString();
          _sosRewardCreditsCtrl.text = (data['sos_response_reward_credits'] ?? cfgParams['sos_response_reward_credits'] ?? 3).toString();
          _sosTtlMinCtrl.text = (data['sos_ttl_minutes'] ?? cfgParams['sos_ttl_minutes'] ?? 5).toString();
          _sosCooldownMinCtrl.text = (data['sos_cooldown_minutes'] ?? cfgParams['sos_cooldown_minutes'] ?? 10).toString();
          setStrIfNonEmpty(data['sos_button_label'], _sosButtonLabelCtrl);
          setStrIfNonEmpty(data['sos_notif_title'], _sosNotifTitleCtrl);
          setStrIfNonEmpty(data['sos_notif_body'], _sosNotifBodyCtrl);

          // Sezione 7
          final notifs = data['notifications'];
          if (notifs is Map) {
            void fillN(String k, TextEditingController tCtrl, TextEditingController bCtrl) {
              final item = notifs[k];
              if (item is Map) {
                setStrIfNonEmpty(item['title'], tCtrl);
                setStrIfNonEmpty(item['body'], bCtrl);
              }
            }
            fillN('home_exit_release', _nHomeExitTitleCtrl, _nHomeExitBodyCtrl);
            fillN('geofence_release', _nGeofenceTitleCtrl, _nGeofenceBodyCtrl);
            fillN('departure_countdown', _nCountdownTitleCtrl, _nCountdownBodyCtrl);
            fillN('unknown_wifi', _nWifiTitleCtrl, _nWifiBodyCtrl);
            fillN('departure_released', _nReleasedTitleCtrl, _nReleasedBodyCtrl);
          }

          // Sezione 8
          final gfRaw = cfgParams['geofence_enabled'] ?? data['geofence_enabled'] ?? 0;
          _geofenceZonesEnabled = (int.tryParse(gfRaw.toString()) ?? 0) == 1;
          _zones.clear();
          if (rawZones is List) {
            for (final z in rawZones) {
              if (z is Map) _zones.add(Map<String, dynamic>.from(z));
            }
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _saveConfig() async {
    setState(() => _loading = true);
    try {
      final prefs = await SharedPreferences.getInstance();

      final nPassiVal = (int.tryParse(_nPassiCtrl.text.trim()) ?? 50).clamp(5, 500);
      final t0PassiVal = (int.tryParse(_t0PassiSecCtrl.text.trim()) ?? 30).clamp(5, 300);
      final geoRadVal = (int.tryParse(_geofenceRadiusMCtrl.text.trim()) ?? 100).clamp(20, 2000);
      final deltaGpsVal = (int.tryParse(_deltaGpsMCtrl.text.trim()) ?? 150).clamp(50, 500);
      final tGraziaVal = (int.tryParse(_tGraziaMinCtrl.text.trim()) ?? 5).clamp(1, 60);
      final delayVal = (int.tryParse(_autoReleaseDelayCtrl.text.trim()) ?? 60).clamp(5, 600);

      final tCountdownVal = (int.tryParse(_tCountdownSecCtrl.text.trim()) ?? 30).clamp(5, 120);
      final dtCountdownVal = (int.tryParse(_dtCountdownMinCtrl.text.trim()) ?? 5).clamp(1, 60);
      final dSgancioVal = (int.tryParse(_dSgancioMCtrl.text.trim()) ?? 80).clamp(40, 300);
      final kRetroVal = ((double.tryParse(_kRetroProiezioneCtrl.text.trim().replaceAll(',', '.')) ?? 1.0).clamp(0.0, 2.5) * 1000).round() / 1000.0;
      final rProsStalloVal = (int.tryParse(_rProssimitaStalloCtrl.text.trim()) ?? 30).clamp(10, 80);
      final tImbarcoVal = (int.tryParse(_tImbarcoAutoSecCtrl.text.trim()) ?? 180).clamp(30, 600);
      final vMinRipVal = ((double.tryParse(_vMinRipartenzaCtrl.text.trim().replaceAll(',', '.')) ?? 10.0).clamp(6.0, 25.0) * 10).round() / 10.0;
      final nMisureRipVal = (int.tryParse(_nMisureRipartenzaCtrl.text.trim()) ?? 3).clamp(2, 8);
      final dMinRipVal = (int.tryParse(_dMinRipartenzaCtrl.text.trim()) ?? 25).clamp(10, 100);

      final tStalloLiberoVal = (int.tryParse(_tStalloLiberoSecCtrl.text.trim()) ?? 60).clamp(10, 600);
      final tStalloForseLiberoVal = (int.tryParse(_tStalloForseLiberoSecCtrl.text.trim()) ?? 120).clamp(10, 900);
      final releaseDeltaVal = (int.tryParse(_deltaCtrl.text.trim()) ?? 5).clamp(1, 60);
      final searchRadVal = (int.tryParse(_searchRadiusMCtrl.text.trim()) ?? 500).clamp(100, 5000);
      final freeTtlVal = (int.tryParse(_freeSpotTtlMinCtrl.text.trim()) ?? 15).clamp(2, 120);

      final finRilVal = (int.tryParse(_finRilascioMinCtrl.text.trim()) ?? 30).clamp(5, 180);
      final rMacroVal = (int.tryParse(_rGeofenceSchedMCtrl.text.trim()) ?? 1000).clamp(200, 3000);
      final preMinVal = (int.tryParse(_schedPreNotifyMinCtrl.text.trim()) ?? 15).clamp(5, 60);
      final postStepVal = (int.tryParse(_schedPostponeMinCtrl.text.trim()) ?? 15).clamp(5, 60);
      final maxEtaCancelVal = (int.tryParse(_schedMaxEtaCancelCtrl.text.trim()) ?? 20).clamp(5, 60);
      final etaDeltaVal = (int.tryParse(_schedEtaDeltaCtrl.text.trim()) ?? 4).clamp(2, 15);
      final rewTodayVal = (int.tryParse(_rewardSchedTodayCtrl.text.trim()) ?? 5).clamp(0, 100);
      final rewRecVal = (int.tryParse(_rewardSchedRecurringCtrl.text.trim()) ?? 5).clamp(0, 100);

      final initCreditsVal = (int.tryParse(_initialCreditsCtrl.text.trim()) ?? 50).clamp(0, 1000);
      final rewardVal = (int.tryParse(_rewardCtrl.text.trim()) ?? 10).clamp(0, 200);
      final rewardBookingVal = (int.tryParse(_rewardBookingCtrl.text.trim()) ?? 10).clamp(0, 200);
      final feeVal = (int.tryParse(_feeCtrl.text.trim()) ?? 5).clamp(0, 200);
      final penaltyVal = (int.tryParse(_penaltyCtrl.text.trim()) ?? 15).clamp(0, 200);
      final pErrataVal = (int.tryParse(_pErrataAutoCtrl.text.trim()) ?? 10).clamp(0, 200);
      final mP1Val = (int.tryParse(_monthlyPrimaryCarCtrl.text.trim()) ?? 0).clamp(0, 500);
      final mP2Val = (int.tryParse(_monthlySecondaryCarCtrl.text.trim()) ?? 10).clamp(0, 500);
      final selfBlockInt = _selfBookingBlockEnabled ? 1 : 0;
      final gfZonesInt = _geofenceZonesEnabled ? 1 : 0;

      final p2Compact = _p2PrivacyCompactCtrl.text.trim().isEmpty
          ? "Parcheggio P2 registrato ma non visibile per privacy dell'altro utente (oltre {raggio} m di distanza)."
          : _p2PrivacyCompactCtrl.text.trim();
      final p2Title = _p2PrivacyTitleCtrl.text.trim().isEmpty
          ? "Parcheggio P2 registrato ma non visibile per privacy dell'altro utente"
          : _p2PrivacyTitleCtrl.text.trim();
      final p2Body = _p2PrivacyBodyCtrl.text.trim().isEmpty
          ? "La posizione apparirà automaticamente sulla mappa quando sarai entro {raggio} m dall'auto."
          : _p2PrivacyBodyCtrl.text.trim();
      final parkingCdsText = _parkingCdsDisclaimerCtrl.text.trim().isEmpty
          ? 'Le indicazioni di parcheggio sono fornite dalla community e vanno sempre verificate sul posto nel rispetto del Codice della Strada e della segnaletica vigente.'
          : _parkingCdsDisclaimerCtrl.text.trim();
      final parkingWarnYellow = _parkingSizeWarnYellowCtrl.text.trim().isEmpty
          ? 'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto (spazio al limite).'
          : _parkingSizeWarnYellowCtrl.text.trim();
      final parkingWarnRed = _parkingSizeWarnRedCtrl.text.trim().isEmpty
          ? 'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto (stallo stretto per il tuo mezzo).'
          : _parkingSizeWarnRedCtrl.text.trim();
      final parkingWarnFallback = _parkingSizeWarnFallbackCtrl.text.trim().isEmpty
          ? 'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto.'
          : _parkingSizeWarnFallbackCtrl.text.trim();
      final sosEnabledInt = _sosEnabled ? 1 : 0;
      final sosCostVal = (int.tryParse(_sosCostCreditsCtrl.text.trim()) ?? 2).clamp(0, 100);
      final sosRewardVal = (int.tryParse(_sosRewardCreditsCtrl.text.trim()) ?? 3).clamp(0, 100);
      final sosTtlVal = (int.tryParse(_sosTtlMinCtrl.text.trim()) ?? 5).clamp(1, 30);
      final sosCooldownVal = (int.tryParse(_sosCooldownMinCtrl.text.trim()) ?? 10).clamp(1, 60);
      final sosBtnLabel = _sosButtonLabelCtrl.text.trim().isEmpty
          ? 'SOS Parcheggio'
          : _sosButtonLabelCtrl.text.trim();
      final sosNotifTitle = _sosNotifTitleCtrl.text.trim().isEmpty
          ? 'SOS Parcheggio nella tua zona'
          : _sosNotifTitleCtrl.text.trim();
      final sosNotifBody = _sosNotifBodyCtrl.text.trim().isEmpty
          ? 'Un automobilista cerca posto entro {raggio} m dalla tua auto. Parti a breve? Rispondi e guadagna +{crediti} crediti!'
          : _sosNotifBodyCtrl.text.trim();

      await prefs.setInt('n_passi', nPassiVal);
      await prefs.setInt('t0_passi_sec', t0PassiVal);
      await prefs.setInt('geofence_radius_m', geoRadVal);
      await prefs.setInt('delta_gps_m', deltaGpsVal);
      await prefs.setInt('t_grazia_min', tGraziaVal);
      await prefs.setInt('auto_release_delay_s', delayVal);
      await prefs.setInt('t_countdown_sec', tCountdownVal);
      await prefs.setInt('dt_countdown_min', dtCountdownVal);
      await prefs.setInt('d_sgancio_m', dSgancioVal);
      await prefs.setDouble('k_retro_proiezione_parcheggio', kRetroVal);
      await prefs.setInt('r_prossimita_stallo_m', rProsStalloVal);
      await prefs.setInt('t_imbarco_auto_sec', tImbarcoVal);
      await prefs.setDouble('v_min_ripartenza_kmh', vMinRipVal);
      await prefs.setInt('n_misure_ripartenza', nMisureRipVal);
      await prefs.setInt('d_min_ripartenza_m', dMinRipVal);
      await prefs.setInt('t_stallo_libero_sec', tStalloLiberoVal);
      await prefs.setInt('t_stallo_forselibero_sec', tStalloForseLiberoVal);
      await prefs.setInt('r_geofence_rilascioprogrammato_m', rMacroVal);
      await prefs.setString('p2_privacy_banner_compact', p2Compact);
      await prefs.setString('p2_privacy_banner_title', p2Title);
      await prefs.setString('p2_privacy_banner_body', p2Body);
      await prefs.setBool('sos_enabled', _sosEnabled);
      await prefs.setInt('sos_request_cost_credits', sosCostVal);
      await prefs.setInt('sos_response_reward_credits', sosRewardVal);
      await prefs.setString('sos_button_label', sosBtnLabel);

      final notifsMap = {
        'home_exit_release': {'title': _nHomeExitTitleCtrl.text.trim(), 'body': _nHomeExitBodyCtrl.text.trim()},
        'geofence_release': {'title': _nGeofenceTitleCtrl.text.trim(), 'body': _nGeofenceBodyCtrl.text.trim()},
        'departure_countdown': {'title': _nCountdownTitleCtrl.text.trim(), 'body': _nCountdownBodyCtrl.text.trim()},
        'unknown_wifi': {'title': _nWifiTitleCtrl.text.trim(), 'body': _nWifiBodyCtrl.text.trim()},
        'departure_released': {'title': _nReleasedTitleCtrl.text.trim(), 'body': _nReleasedBodyCtrl.text.trim()},
      };

      try {
        await const MethodChannel('parknow/bg_service').invokeMethod('syncConfigToNative', {
          'nPassi': nPassiVal,
          't0PassiSec': t0PassiVal,
          'geofenceRadiusM': geoRadVal,
          'deltaGpsM': deltaGpsVal,
          'tGraziaMin': tGraziaVal,
          'tCountdownSec': tCountdownVal,
          'dtCountdownMin': dtCountdownVal,
          'dSgancioM': dSgancioVal,
          'kRetroProiezioneParcheggio': kRetroVal,
          'vMinRipartenzaKmh': vMinRipVal,
          'nMisureRipartenza': nMisureRipVal,
          'dMinRipartenzaM': dMinRipVal,
          'rProssimitaStalloM': rProsStalloVal,
          'tImbarcoAutoSec': tImbarcoVal,
          'notifications': notifsMap,
        });
      } catch (_) {}

      final settingsBody = {
        'n_passi': nPassiVal,
        't0_passi_sec': t0PassiVal,
        'geofence_radius_m': geoRadVal,
        'delta_gps_m': deltaGpsVal,
        't_grazia_min': tGraziaVal,
        'auto_release_delay_s': delayVal,
        't_countdown_sec': tCountdownVal,
        'dt_countdown_min': dtCountdownVal,
        'd_sgancio_m': dSgancioVal,
        'k_retro_proiezione_parcheggio': kRetroVal,
        'r_prossimita_stallo_m': rProsStalloVal,
        't_imbarco_auto_sec': tImbarcoVal,
        'v_min_ripartenza_kmh': vMinRipVal,
        'n_misure_ripartenza': nMisureRipVal,
        'd_min_ripartenza_m': dMinRipVal,
        't_stallo_libero_sec': tStalloLiberoVal,
        't_stallo_forselibero_sec': tStalloForseLiberoVal,
        'release_delta_minutes': releaseDeltaVal,
        'search_radius_meters': searchRadVal,
        'free_spot_ttl_minutes': freeTtlVal,
        'fin_rilascio_min': finRilVal,
        'r_geofence_rilascioprogrammato_m': rMacroVal,
        'sched_pre_notify_min': preMinVal,
        'sched_postpone_step_min': postStepVal,
        'sched_max_eta_cancel_min': maxEtaCancelVal,
        'sched_eta_alert_delta_min': etaDeltaVal,
        'reward_sched_today': rewTodayVal,
        'reward_sched_recurring': rewRecVal,
        'sched_pre_notify_timeout_mode': _schedTimeoutMode,
        'sched_pre_notify_title': _schedPreTitleCtrl.text.trim(),
        'sched_pre_notify_body': _schedPreBodyCtrl.text.trim(),
        'sched_pre_notify_btn_confirm': _schedBtnConfirmCtrl.text.trim(),
        'sched_pre_notify_btn_postpone': _schedBtnPostponeCtrl.text.trim(),
        'sched_pre_notify_btn_cancel': _schedBtnCancelCtrl.text.trim(),
        'label_sched_main': _lblSchedMainCtrl.text.trim(),
        'label_sched_find_car': _lblSchedFindCarCtrl.text.trim(),
        'label_sched_today': _lblSchedTodayCtrl.text.trim(),
        'label_sched_recurring': _lblSchedRecurringCtrl.text.trim(),
        'sched_pin_unconfirmed_msg': _schedPinUnconfirmedMsgCtrl.text.trim(),
        'sched_pin_soon_msg': _schedPinSoonMsgCtrl.text.trim(),
        'initial_credits': initCreditsVal,
        'reward_release': rewardVal,
        'reward_booking': rewardBookingVal,
        'fee_search': feeVal,
        'penalty_false_release': penaltyVal,
        'p_errata_auto': pErrataVal,
        'monthly_credits_primary_car': mP1Val,
        'monthly_credits_secondary_car': mP2Val,
        'self_booking_block_enabled': selfBlockInt,
        'geofence_enabled': gfZonesInt,
        'user_level_1_name': _lvl1NameCtrl.text.trim().isEmpty ? 'Beginner' : _lvl1NameCtrl.text.trim(),
        'user_level_2_name': _lvl2NameCtrl.text.trim().isEmpty ? 'Tester' : _lvl2NameCtrl.text.trim(),
        'user_level_3_name': _lvl3NameCtrl.text.trim().isEmpty ? 'Pioneer' : _lvl3NameCtrl.text.trim(),
        'p2_privacy_banner_compact': p2Compact,
        'p2_privacy_banner_title': p2Title,
        'p2_privacy_banner_body': p2Body,
        'parking_cds_disclaimer_text': parkingCdsText,
        'parking_size_warning_yellow': parkingWarnYellow,
        'parking_size_warning_red': parkingWarnRed,
        'parking_size_warning_text': parkingWarnFallback,
        'sos_enabled': sosEnabledInt,
        'sos_request_cost_credits': sosCostVal,
        'sos_response_reward_credits': sosRewardVal,
        'sos_ttl_minutes': sosTtlVal,
        'sos_cooldown_minutes': sosCooldownVal,
        'sos_button_label': sosBtnLabel,
        'sos_notif_title': sosNotifTitle,
        'sos_notif_body': sosNotifBody,
        'notifications': notifsMap,
      };

      final responses = await Future.wait([
        _apiCall('POST', '/api/admin/settings', body: settingsBody),
        _apiCall('POST', '/api/admin/config', body: {
          'params': {
            'geofence_enabled': gfZonesInt,
            'self_booking_block_enabled': selfBlockInt,
            'initial_credits': initCreditsVal,
            'fee_search': feeVal,
            'reward_release': rewardVal,
            'reward_booking': rewardBookingVal,
            'penalty_false_release': penaltyVal,
            'search_radius_meters': searchRadVal,
            'release_delta_minutes': releaseDeltaVal,
            'free_spot_ttl_minutes': freeTtlVal,
          },
          'zones': _zones,
        }),
      ]);

      if (responses[0]['status'] == 200 && responses[1]['status'] == 200) {
        _showSnack('Configurazione completa salvata su cloud e sincronizzata!');
      } else {
        _showSnack('Errore salvataggio (${responses[0]['status']} / ${responses[1]['status']})', isError: true);
      }
    } catch (_) {
      _showSnack('Errore connessione server', isError: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openAddZoneDialog() async {
    final nameCtrl = TextEditingController();
    final latCtrl = TextEditingController();
    final lonCtrl = TextEditingController();
    final radCtrl = TextEditingController(text: '1.5');
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nuova Zona di Servizio'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Nome Zona (es. Roma - Prati)')),
              const SizedBox(height: 8),
              TextField(controller: radCtrl, decoration: const InputDecoration(labelText: 'Raggio (km)'), keyboardType: const TextInputType.numberWithOptions(decimal: true)),
              const SizedBox(height: 8),
              TextField(controller: latCtrl, decoration: const InputDecoration(labelText: 'Latitudine centro'), keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true)),
              const SizedBox(height: 8),
              TextField(controller: lonCtrl, decoration: const InputDecoration(labelText: 'Longitudine centro'), keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true)),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          ElevatedButton(
            onPressed: () {
              final name = nameCtrl.text.trim();
              final lat = double.tryParse(latCtrl.text.trim().replaceAll(',', '.'));
              final lon = double.tryParse(lonCtrl.text.trim().replaceAll(',', '.'));
              final rad = double.tryParse(radCtrl.text.trim().replaceAll(',', '.')) ?? 1.5;
              if (name.isEmpty || lat == null || lon == null) return;
              setState(() {
                _zones.add({
                  'id': 'zone_${DateTime.now().millisecondsSinceEpoch}',
                  'name': name,
                  'lat': lat,
                  'lon': lon,
                  'radius_km': rad.clamp(0.1, 100.0),
                  'active': true,
                });
              });
              Navigator.pop(ctx);
            },
            child: const Text('Aggiungi'),
          ),
        ],
      ),
    );
  }

  Widget _numField(TextEditingController ctrl, String label, String helper, {bool decimal = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: ctrl,
        keyboardType: TextInputType.numberWithOptions(decimal: decimal),
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          helperMaxLines: 4,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  Widget _txtField(TextEditingController ctrl, String label, {String? helper, int maxLines = 1}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: ctrl,
        maxLines: maxLines,
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          helperMaxLines: 3,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  Widget _subHeader(String title, Color color) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 6, bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border(left: BorderSide(color: color, width: 3.5)),
      ),
      child: Text(title, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: color)),
    );
  }

  Widget _notifBox(String title, String hint, TextEditingController tCtrl, TextEditingController bCtrl) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
          const SizedBox(height: 2),
          Text(hint, style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700)),
          const SizedBox(height: 10),
          _txtField(tCtrl, 'Titolo notifica'),
          _txtField(bCtrl, 'Testo notifica', maxLines: 2),
        ],
      ),
    );
  }

  Widget _sectionCard({
    required int index,
    required IconData icon,
    required Color accent,
    required String title,
    required String subtitle,
    required List<Widget> children,
    bool initiallyExpanded = false,
  }) {
    return Card(
      key: ValueKey('sec_${index}_$_tileRebuildSeed'),
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 1.5,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: accent.withOpacity(0.28)),
      ),
      child: ExpansionTile(
        initiallyExpanded: _expandAll || initiallyExpanded,
        leading: CircleAvatar(
          radius: 18,
          backgroundColor: accent.withOpacity(0.12),
          child: Icon(icon, color: accent, size: 20),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
        subtitle: Text(subtitle, style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700)),
        childrenPadding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
        children: children,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Parametri & Notifiche Admin'),
        backgroundColor: Colors.indigo.shade900,
        foregroundColor: Colors.white,
        actions: _unlocked
            ? [
                IconButton(
                  tooltip: _expandAll ? 'Comprimi sezioni' : 'Espandi tutte le sezioni',
                  icon: Icon(_expandAll ? Icons.unfold_less : Icons.unfold_more),
                  onPressed: () => setState(() {
                    _expandAll = !_expandAll;
                    _tileRebuildSeed++;
                  }),
                ),
                IconButton(
                  tooltip: 'Ricarica da server',
                  icon: const Icon(Icons.refresh),
                  onPressed: _loading ? null : _loadConfig,
                ),
              ]
            : null,
      ),
      bottomNavigationBar: _unlocked
          ? SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 8, offset: Offset(0, -2))],
                  border: Border(top: BorderSide(color: Colors.grey.shade200)),
                ),
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green.shade700,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: _loading ? null : _saveConfig,
                    icon: _loading
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.cloud_upload_rounded),
                    label: Text(_loading ? 'Salvataggio in corso...' : 'Salva Configurazione', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  ),
                ),
              ),
            )
          : null,
      body: !_unlocked
          ? Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.admin_panel_settings, size: 54, color: Colors.indigo),
                  const SizedBox(height: 12),
                  const Text('Area Riservata Amministratore', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _pinCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'Inserisci PIN Admin', border: OutlineInputBorder()),
                    onSubmitted: (_) => _unlockWithPin(),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton(
                      onPressed: _loading ? null : _unlockWithPin,
                      child: Text(_loading ? 'Verifica in corso...' : 'Sblocca Pannello'),
                    ),
                  ),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
              children: [
                _sectionCard(
                  index: 1,
                  initiallyExpanded: true,
                  icon: Icons.directions_walk_rounded,
                  accent: Colors.green.shade700,
                  title: '1. Uscita Casa/Lavoro & Geofence (A Piedi)',
                  subtitle: 'Npassi, T0passi, Rgeofence, DeltaGps, Tgrazia e Silenzio-Assenso',
                  children: [
                    _numField(_nPassiCtrl, 'Npassi — Soglia passi uscita Casa/Lavoro', 'Default: 50 passi (5–500). Passi consecutivi dopo sgancio Wi-Fi fisso per attivare il Trigger 1.'),
                    _numField(_t0PassiSecCtrl, 'T0passi — Reset contatore passi per pausa (sec)', 'Default: 30s (5–300s). Azzera i passi ancorati se l\'utente si ferma.'),
                    _numField(_geofenceRadiusMCtrl, 'Rgeofence — Raggio Geofence auto (metri)', 'Default: 100m (20–2000m). Raggio intorno allo stallo per la richiesta rilascio (Trigger 2).'),
                    _numField(_deltaGpsMCtrl, 'DeltaGps — Fascia pre-attivazione GPS 1Hz (metri)', 'Default: 150m (50–500m). Accende il GPS rapido entrando in Rgeofence + DeltaGps.'),
                    _numField(_tGraziaMinCtrl, 'Tgrazia — Grazia post-sosta & Escalation ignorati (min)', 'Default: 5m (1–60m). Grazia post-sosta (1x); se la notifica Geofence è ignorata riprova a 3x e 6x Tgrazia (max 3 avvisi poi stop). Tap su Rifiuta sospende i preavvisi fino alla ripartenza.'),
                    _numField(_autoReleaseDelayCtrl, 'Timer Silenzio-Assenso in prossimità (sec)', 'Default: 60s (5–600s). Attesa dopo la notifica in prossimità prima del rilascio automatico.'),
                  ],
                ),

                _sectionCard(
                  index: 2,
                  icon: Icons.directions_car_filled_rounded,
                  accent: Colors.blue.shade800,
                  title: '2. Ripartenza, Stato In Auto & Parcheggio',
                  subtitle: 'Tcountdown, DTcountdown, Co-Movimento, K retro e catena Solo-GPS',
                  children: [
                    _subHeader('A. Countdown Ripartenza, Co-Movimento & Punto Sosta', Colors.blue.shade800),
                    _numField(_tCountdownSecCtrl, 'Tcountdown — Countdown ripartenza In Auto (sec)', 'Default: 30s (5–120s). Avviso full-screen con solo tasto NEGA prima della liberazione automatica.'),
                    _numField(_dtCountdownMinCtrl, 'DTcountdown — Pausa rilevamento GPS post-NEGA (min)', 'Default: 5m (1–60m). Sospende l\'innesco Solo-GPS dopo NEGA sul countdown (es. bus/taxi; si riattiva prima con 20 passi a piedi o BT auto).'),
                    _numField(_dSgancioMCtrl, 'Dsgancio — Distanza sgancio Co-Movimento (metri)', 'Default: 80m (40–300m). Distanza oltre cui il profilo ospite si sgancia da "In movimento con [X]".'),
                    _numField(_kRetroProiezioneCtrl, 'K_retro — Fattore retro-proiezione parcheggio', 'Default: 1.0 (0.0–2.5). Arretra la coordinata dello stallo per compensare i secondi tra arresto e conferma a piedi (0 = spento).', decimal: true),
                    _subHeader('B. Catena Ripartenza Solo-GPS (Senza Bluetooth / Ricarica)', Colors.indigo.shade700),
                    _numField(_rProssimitaStalloCtrl, 'R_prossimita_stallo — Raggio imbarco P1/P2 (metri)', 'Default: 30m (10–80m). Certifica arrivo vicino a P1/P2, Precision Gate, finestra d\'imbarco ed esenzione filtro anti-camminata Solo-GPS (oltre questo raggio i passi bloccano i falsi picchi GPS < 22 km/h).'),
                    _numField(_tImbarcoAutoSecCtrl, 'T_imbarco_auto — Tenuta GPS a bordo / Moratoria post-PARKED (sec)', 'Default: 180s (30–600s). Mantiene pronto il GPS in abitacolo e applica la moratoria post-PARKED sui falsi countdown Solo-GPS (Bluetooth e Sto per uscire restano immediati).'),
                    _numField(_vMinRipartenzaCtrl, 'Vmin_ripartenza — Velocità minima marcia (km/h)', 'Default: 10.0 km/h (6–25). Soglia Doppler che apre la catena di conferma Solo-GPS.', decimal: true),
                    _numField(_nMisureRipartenzaCtrl, 'Nmisure_ripartenza — Fix GPS consecutivi sopra Vmin', 'Default: 3 fix (2–8). Campioni consecutivi richiesti per confermare lo stato In Auto.'),
                    _numField(_dMinRipartenzaCtrl, 'Dmin_ripartenza — Spostamento minimo dallo stallo (m)', 'Default: 25m (10–100m). Allontanamento reale dal punto di sosta per confermare la partenza.'),
                  ],
                ),

                _sectionCard(
                  index: 3,
                  icon: Icons.map_rounded,
                  accent: Colors.indigo.shade600,
                  title: '3. Ciclo Icone Mappa, Ricerca & Verifiche',
                  subtitle: 'Durata pin P verde / ? rosso, raggio ricerca e finestra verifica',
                  children: [
                    _numField(_tStalloLiberoSecCtrl, 'Tstallo_libero — Durata pin P verde lampeggiante (sec)', 'Default: 60s (10–600s). Tempo di alta probabilità stallo libero appena rilasciato.'),
                    _numField(_tStalloForseLiberoSecCtrl, 'Tstallo_forselibero — Durata icona rossa "?" (sec)', 'Default: 120s (10–900s). Fase successiva di incertezza prima della rimozione dalla mappa.'),
                    _numField(_deltaCtrl, 'Finestra Verifica Rilascio LEAVING_SOON (min)', 'Default: 5m (1–60m). Tempo massimo concesso dopo la conferma per liberare effettivamente lo stallo.'),
                    _numField(_searchRadiusMCtrl, 'Raggio ricerca parcheggi predefinito (metri)', 'Default: 500m (100–5000m). Raggio iniziale assegnato ai nuovi utenti in Trova parcheggio.'),
                    _numField(_freeSpotTtlMinCtrl, 'TTL pulizia backoffice stalli FREE residui (min)', 'Default: 15m (2–120m). Soglia server di pulizia sicurezza per eventuali record FREE residui.'),
                  ],
                ),

                _sectionCard(
                  index: 4,
                  icon: Icons.schedule_rounded,
                  accent: Colors.deepOrange.shade700,
                  title: '4. Rilascio Programmato',
                  subtitle: 'Finestra oraria, macro-geofence, premi dedicati, pre-notifica ed etichette',
                  children: [
                    _subHeader('A. Finestra Oraria, Macro-Geofence & Soglie ETA', Colors.deepOrange.shade700),
                    _numField(_finRilascioMinCtrl, 'Fin_rilascio — Ampiezza finestra programmata (min)', 'Default: 30m (5–180m). Durata della fascia oraria programmata.'),
                    _numField(_rGeofenceSchedMCtrl, 'Rgeofence_rilascioprogrammato & Raggio Privacy P2 (m)', 'Default: 1000m (200–3000m). Raggio macro-geofence sia per il Rilascio Programmato sia per la visibilità privacy dell\'auto secondaria P2.'),
                    Row(
                      children: [
                        Expanded(child: _numField(_schedPreNotifyMinCtrl, 'Anticipo pre-notifica (min)', 'Default: 15m (5–60m).')),
                        const SizedBox(width: 10),
                        Expanded(child: _numField(_schedPostponeMinCtrl, 'Step Posticipa (min)', 'Default: 15m (5–60m).')),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: DropdownButtonFormField<String>(
                        value: _schedTimeoutMode,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Comportamento a Timeout Pre-notifica',
                          helperText: 'Azione se l\'utente non risponde alla pre-notifica prima della finestra.',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: const [
                          DropdownMenuItem(value: 'EXIT_ONLY_FALLBACK', child: Text('EXIT_ONLY_FALLBACK (Solo su uscita reale)', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'PROCEED_WINDOW', child: Text('PROCEED_WINDOW (Attiva con pin "?")', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'SKIP_TODAY', child: Text('SKIP_TODAY (Salta finestra odierna)', overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _schedTimeoutMode = v);
                        },
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(child: _numField(_schedMaxEtaCancelCtrl, 'Max ETA rollback (min)', 'Default: 20m (5–60m).')),
                        const SizedBox(width: 10),
                        Expanded(child: _numField(_schedEtaDeltaCtrl, 'Delta avviso ETA (min)', 'Default: 4m (2–15m).')),
                      ],
                    ),
                    _subHeader('B. Premi Crediti Rilascio Programmato', Colors.deepOrange.shade700),
                    Row(
                      children: [
                        Expanded(child: _numField(_rewardSchedTodayCtrl, 'Premio OGGI (crediti)', 'Default: 5 cr (0–100).')),
                        const SizedBox(width: 10),
                        Expanded(child: _numField(_rewardSchedRecurringCtrl, 'Premio RICORRENTE (cr)', 'Default: 5 cr (0–100).')),
                      ],
                    ),
                    _subHeader('C. Testi Pre-notifica, Bottoni & Messaggi UI / Pin', Colors.deepOrange.shade700),
                    _txtField(_schedPreTitleCtrl, 'Pre-notifica — Titolo'),
                    _txtField(_schedPreBodyCtrl, 'Pre-notifica — Testo ({window_start}, {window_end})', maxLines: 2),
                    Row(
                      children: [
                        Expanded(child: _txtField(_schedBtnConfirmCtrl, 'Bottone Conferma')),
                        const SizedBox(width: 10),
                        Expanded(child: _txtField(_schedBtnCancelCtrl, 'Bottone Annulla')),
                      ],
                    ),
                    _txtField(_schedBtnPostponeCtrl, 'Bottone Posticipa (usa {postpone_min})'),
                    _txtField(_lblSchedMainCtrl, 'Etichetta pulsante schermata principale'),
                    _txtField(_lblSchedFindCarCtrl, 'Etichetta pulsante in Trova la mia auto'),
                    _txtField(_lblSchedTodayCtrl, 'Titolo Scheda 1 (Oggi)'),
                    _txtField(_lblSchedRecurringCtrl, 'Titolo Scheda 2 (Ricorrente)'),
                    _txtField(_schedPinUnconfirmedMsgCtrl, 'Banner PIN "?" (rilascio non confermato)'),
                    _txtField(_schedPinSoonMsgCtrl, 'Banner PIN arancione (liberato a breve)'),
                  ],
                ),

                _sectionCard(
                  index: 5,
                  icon: Icons.account_balance_wallet_rounded,
                  accent: Colors.amber.shade900,
                  title: '5. Economia, Crediti, Multi-Auto & Antifrode',
                  subtitle: 'Saldo iniziale, premi, costi ricerca, penali e canoni P1 / P2',
                  children: [
                    _numField(_initialCreditsCtrl, 'Crediti iniziali nuovo utente', 'Default: 50 cr. Saldo assegnato alla creazione di un nuovo profilo.'),
                    _numField(_rewardCtrl, 'Premio Rilascio Stallo completato (crediti)', 'Default: 10 cr. Accreditati quando lo stallo passa effettivamente a FREE.'),
                    _numField(_rewardBookingCtrl, 'Premio Prenotazione Stallo (crediti)', 'Default: 10 cr. Accreditati al proprietario solo quando un altro utente prenota lo stallo.'),
                    _numField(_feeCtrl, 'Costo Ricerca / Prenotazione Parcheggio (crediti)', 'Default: 5 cr. Scalati alla prenotazione (esenti i Beta Tester).'),
                    _numField(_penaltyCtrl, 'Penale Falso Rilascio / Scadenza (crediti)', 'Default: 15 cr. Detratta se lo stallo confermato non viene liberato entro la scadenza.'),
                    _numField(_pErrataAutoCtrl, 'Perrata_auto — Penale partenza con auto diversa (cr)', 'Default: 10 cr. Applicata se si dichiara uscita con P1 ma si parte con P2 (o viceversa).'),
                    Row(
                      children: [
                        Expanded(child: _numField(_monthlyPrimaryCarCtrl, 'Canone P1 (cr/mese)', 'Default: 0 cr/mese.')),
                        const SizedBox(width: 10),
                        Expanded(child: _numField(_monthlySecondaryCarCtrl, 'Canone P2 (cr/mese)', 'Default: 10 cr/mese.')),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Blocco auto-prenotazione antifrode', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                      subtitle: const Text('Impedisce a un utente di prenotare il proprio stesso stallo (disattivare solo per test su singolo telefono).', style: TextStyle(fontSize: 12)),
                      value: _selfBookingBlockEnabled,
                      onChanged: (v) => setState(() => _selfBookingBlockEnabled = v),
                    ),
                  ],
                ),

                _sectionCard(
                  index: 6,
                  icon: Icons.privacy_tip_rounded,
                  accent: Colors.purple.shade700,
                  title: '6. Livelli Utente & Privacy Auto P2',
                  subtitle: 'Nomi livelli 1/2/3 e testi parametrici banner privacy P2 ({raggio})',
                  children: [
                    _subHeader('A. Nomi Parametrici Livelli di Partecipazione', Colors.purple.shade700),
                    _txtField(_lvl1NameCtrl, 'Livello 1 (Solo P1 ad uso privato)', helper: 'Default: Beginner'),
                    _txtField(_lvl2NameCtrl, 'Livello 2 (P1 / P2 manuale)', helper: 'Default: Tester'),
                    _txtField(_lvl3NameCtrl, 'Livello 3 (P1 / P2 automatismi completi)', helper: 'Default: Pioneer'),
                    _subHeader('B. Banner Privacy Auto Secondaria P2 in "Trova la mia auto"', Colors.purple.shade700),
                    _txtField(
                      _p2PrivacyCompactCtrl,
                      'Banner compatto P2 (visibile sulla vista iniziale P1)',
                      helper: 'Usa {raggio} per inserire in automatico i metri di Rgeofence_rilascioprogrammato (es. 1000).',
                      maxLines: 2,
                    ),
                    _txtField(
                      _p2PrivacyTitleCtrl,
                      'Scheda P2 — Titolo avviso privacy',
                      helper: 'Intestazione mostrata selezionando P2 quando lo stallo è fuori dal raggio privacy.',
                    ),
                    _txtField(
                      _p2PrivacyBodyCtrl,
                      'Scheda P2 — Testo esplicativo avviso privacy',
                      helper: 'Sottotitolo della card P2; supporta il segnaposto {raggio}.',
                      maxLines: 2,
                    ),
                    const Divider(height: 24),
                    _txtField(
                      _parkingCdsDisclaimerCtrl,
                      'Disclaimer Codice della Strada (scheda stallo)',
                      helper: 'Sempre visibile al tap su qualsiasi PIN parcheggio.',
                      maxLines: 3,
                    ),
                    _txtField(
                      _parkingSizeWarnYellowCtrl,
                      'Avviso dimensioni — PIN Giallo (delta +1)',
                      helper: 'Mostrato quando la tua auto è di 1 fascia più lunga di quella uscente.',
                      maxLines: 2,
                    ),
                    _txtField(
                      _parkingSizeWarnRedCtrl,
                      'Avviso dimensioni — PIN Arancione/Rosso (delta >= +2)',
                      helper: 'Mostrato quando la tua auto è di 2+ fasce più lunga di quella uscente.',
                      maxLines: 2,
                    ),
                    _txtField(
                      _parkingSizeWarnFallbackCtrl,
                      'Avviso dimensioni — Fallback generico',
                      helper: 'Usato come riserva se uno dei due avvisi specifici è vuoto.',
                      maxLines: 2,
                    ),
                  ],
                ),

                _sectionCard(
                  index: 7,
                  icon: Icons.notifications_active_rounded,
                  accent: Colors.pink.shade700,
                  title: '7. Notifiche di Sistema (Live)',
                  subtitle: '5 template push/locali aggiornabili senza nuovo APK ({sec}, {ssid})',
                  children: [
                    _notifBox('1. Uscita Casa / Lavoro (Trigger 1)', 'Inviata dopo lo sgancio del Wi-Fi fisso al superamento di Npassi.', _nHomeExitTitleCtrl, _nHomeExitBodyCtrl),
                    _notifBox('2. Avvicinamento Auto (Trigger 2 Geofence)', 'Inviata entrando a piedi entro Rgeofence dallo stallo.', _nGeofenceTitleCtrl, _nGeofenceBodyCtrl),
                    _notifBox('3. Ripartenza In Auto (Countdown)', 'Supporta il segnaposto {sec} per i secondi rimanenti.', _nCountdownTitleCtrl, _nCountdownBodyCtrl),
                    _notifBox('4. Nuova Rete Wi-Fi Sconosciuta', 'Supporta il segnaposto {ssid} per il nome della rete.', _nWifiTitleCtrl, _nWifiBodyCtrl),
                    _notifBox('5. Parcheggio Liberato (Silenziosa)', 'Notifica senza suono/vibrazione a liberazione avvenuta.', _nReleasedTitleCtrl, _nReleasedBodyCtrl),
                  ],
                ),

                _sectionCard(
                  index: 8,
                  icon: Icons.public_rounded,
                  accent: Colors.teal.shade700,
                  title: '8. Zone Geografiche di Servizio',
                  subtitle: 'Filtro territoriale opzionale per quartieri o città abilitate',
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Limita operatività alle sole Zone Attive', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                      subtitle: const Text('Se disattivato, il servizio funziona ovunque senza restrizioni geografiche.', style: TextStyle(fontSize: 12)),
                      value: _geofenceZonesEnabled,
                      onChanged: (v) => setState(() => _geofenceZonesEnabled = v),
                    ),
                    const Divider(),
                    if (_zones.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text('Nessuna zona configurata.', style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600)),
                      )
                    else
                      ..._zones.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final z = entry.value;
                        final active = z['active'] == true;
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          leading: Switch(
                            value: active,
                            onChanged: (v) => setState(() => _zones[idx]['active'] = v),
                          ),
                          title: Text('${z['name'] ?? 'Zona'} (${z['radius_km'] ?? 1.5} km)', style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text('${z['lat']}, ${z['lon']}'),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, color: Colors.red),
                            onPressed: () => setState(() => _zones.removeAt(idx)),
                          ),
                        );
                      }),
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: _openAddZoneDialog,
                        icon: const Icon(Icons.add_location_alt_outlined),
                        label: const Text('Aggiungi Zona'),
                      ),
                    ),
                  ],
                ),

                  _sectionCard(
                    index: 9,
                    icon: Icons.campaign_rounded,
                    accent: Colors.deepOrange.shade700,
                    title: '9. SOS Parcheggio (Richiesta Urgente Community)',
                    subtitle: 'Addebito lancio, incentivo risposta, nome tasto e testo notifica',
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Attiva funzione SOS Parcheggio', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                        subtitle: const Text('Mostra il pulsante di richiesta urgente nella scheda Trova parcheggio.', style: TextStyle(fontSize: 12)),
                        value: _sosEnabled,
                        onChanged: (v) => setState(() => _sosEnabled = v),
                      ),
                      const Divider(),
                      _subHeader('Economia Crediti & Tempistiche Anti-Spam', Colors.deepOrange.shade800),
                      _numField(_sosCostCreditsCtrl, 'Addebito crediti per chi lancia l\'SOS (0–100)', 'Crediti scalati subito al lancio della richiesta (default: 2)'),
                      _numField(_sosRewardCreditsCtrl, 'Incentivo crediti per chi risponde (0–100)', 'Bonus accreditato al rilascio effettivo dopo risposta 5/15 min (default: 3)'),
                      _numField(_sosTtlMinCtrl, 'Durata validità richiesta SOS (minuti, 1–30)', 'Finestra entro cui gli utenti in zona possono rispondere (default: 5)'),
                      _numField(_sosCooldownMinCtrl, 'Cooldown tra due SOS dello stesso utente (minuti, 1–60)', 'Attesa minima anti-spam prima di un nuovo invio (default: 10)'),
                      const SizedBox(height: 8),
                      _subHeader('Pulsante Mappa & Testo Notifica', Colors.deepOrange.shade800),
                      _txtField(_sosButtonLabelCtrl, 'Nome del tasto SOS Parcheggio (max 28 car.)', helper: 'Etichetta mostrata sul pulsante in Trova parcheggio'),
                      _notifBox(
                        'Notifica SOS Parcheggio (per utenti parcheggiati in zona)',
                        'Supporta i segnaposto {raggio} (metri) e {crediti} (incentivo risposta).',
                        _sosNotifTitleCtrl,
                        _sosNotifBodyCtrl,
                      ),
                    ],
                  ),

              ],
            ),
    );
  }
}
