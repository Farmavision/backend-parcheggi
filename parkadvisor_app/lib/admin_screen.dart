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
  final _rewardCtrl = TextEditingController(text: '10');
  final _feeCtrl = TextEditingController(text: '5');
  final _penaltyCtrl = TextEditingController(text: '15');
  final _monthlyPrimaryCarCtrl = TextEditingController(text: '0');
  final _monthlySecondaryCarCtrl = TextEditingController(text: '10');
  final _pErrataAutoCtrl = TextEditingController(text: '10');
  final _xtRitNotSecCtrl = TextEditingController(text: '15');
  final _xtGpsAttivoSecCtrl = TextEditingController(text: '10');
  final _xtGpsMaxAttivoMinCtrl = TextEditingController(text: '5');
  final _xtGpsDisattivoSecCtrl = TextEditingController(text: '15');
  final _tGpsSenzaPassoCtrl = TextEditingController(text: '30');
  final _nPassiCtrl = TextEditingController(text: '50');
  final _t0PassiSecCtrl = TextEditingController(text: '30');
  final _geofenceRadiusMCtrl = TextEditingController(text: '100');
  final _deltaGpsMCtrl = TextEditingController(text: '150');
  final _tGraziaMinCtrl = TextEditingController(text: '5');
  // [K_RETRO_PARKING_V1]
  final _tCountdownSecCtrl = TextEditingController(text: '30');
  final _dtCountdownMinCtrl = TextEditingController(text: '5');
  final _dSgancioMCtrl = TextEditingController(text: '80');
  final _kRetroProiezioneCtrl = TextEditingController(text: '1.0');
  // [GPS_SOLO_DEPARTURE_V9]
  final _vMinRipartenzaCtrl = TextEditingController(text: '10.0');
  final _nMisureRipartenzaCtrl = TextEditingController(text: '3');
  final _dMinRipartenzaCtrl = TextEditingController(text: '25');
  final _rProssimitaStalloCtrl = TextEditingController(text: '30');
  final _tImbarcoAutoSecCtrl = TextEditingController(text: '180');
  // [LIVE_NOTIFICATIONS_V1]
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
  final _tStalloLiberoSecCtrl = TextEditingController(text: '60');
  final _tStalloForseLiberoSecCtrl = TextEditingController(text: '120');
  final _deltaCtrl = TextEditingController(text: '5');
  final _autoReleaseDelayCtrl = TextEditingController(text: '60');
  final _finRilascioMinCtrl = TextEditingController(text: '30');
  final _rGeofenceSchedMCtrl = TextEditingController(text: '1000');
  final _schedPreNotifyMinCtrl = TextEditingController(text: '15');
  final _schedPostponeMinCtrl = TextEditingController(text: '15');
  final _schedMaxEtaCancelCtrl = TextEditingController(text: '20');
  final _rewardSchedTodayCtrl = TextEditingController(text: '5');
  final _rewardSchedRecurringCtrl = TextEditingController(text: '5');
  final _lblSchedMainCtrl = TextEditingController(text: 'Rilascio programmato');
  final _lblSchedFindCarCtrl = TextEditingController(text: 'Rilascio parcheggio programmato');
  final _lblSchedTodayCtrl = TextEditingController(text: 'Programma rilascio parcheggio oggi');
  final _lblSchedRecurringCtrl = TextEditingController(text: 'Programma rilascio parcheggio ricorrente');
  final _schedPreTitleCtrl = TextEditingController(text: 'Rilascio parcheggio programmato');
  final _schedPreBodyCtrl = TextEditingController(text: 'Confermi che stai per liberare il parcheggio nella fascia {window_start}–{window_end}?');
  final _schedEtaDeltaCtrl = TextEditingController(text: '4');
  final _schedBtnConfirmCtrl = TextEditingController(text: 'Conferma');
  final _schedBtnPostponeCtrl = TextEditingController(text: 'Posticipa +{postpone_min}m');
  final _schedBtnCancelCtrl = TextEditingController(text: 'Annulla');
  final TextEditingController _schedPinUnconfirmedMsgCtrl = TextEditingController(text: 'Aggiornamento: rilascio parcheggio non confermato');
  final TextEditingController _schedPinSoonMsgCtrl = TextEditingController(text: 'Il parcheggio sarà liberato a breve');
  final TextEditingController _lvl1NameCtrl = TextEditingController(text: 'Beginner');
  final TextEditingController _lvl2NameCtrl = TextEditingController(text: 'Tester');
  final TextEditingController _lvl3NameCtrl = TextEditingController(text: 'Pioneer');
  String _schedTimeoutMode = 'EXIT_ONLY_FALLBACK';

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
    Map<String, dynamic> decoded = {};
    try { decoded = json.decode(res.body); } catch (_) {}
    return {'status': res.statusCode, 'data': decoded};
  }

  Future<void> _verifyPin() async {
    final entered = _pinCtrl.text.trim();
    if (entered.isEmpty) return;
    setState(() => _loading = true);
    try {
      final r = await _apiCall('GET', '/api/admin/settings', pin: entered);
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
      final r = await _apiCall('GET', '/api/admin/settings');
      if (r['status'] == 200) {
        final data = r['data'] as Map<String, dynamic>;
        final prefs = await SharedPreferences.getInstance();
        setState(() {
          if (data['reward_release'] != null) _rewardCtrl.text = data['reward_release'].toString();
          if (data['fee_search'] != null) _feeCtrl.text = data['fee_search'].toString();
final ritNot = int.tryParse(_xtRitNotSecCtrl.text) ?? 15;
    final gpsAtt = int.tryParse(_xtGpsAttivoSecCtrl.text) ?? 10;
    final gpsMax = int.tryParse(_xtGpsMaxAttivoMinCtrl.text) ?? 5;
    final gpsDis = int.tryParse(_xtGpsDisattivoSecCtrl.text) ?? 15;
    final geoRad = (int.tryParse(_geofenceRadiusMCtrl.text) ?? 100).clamp(20, 2000);
    SharedPreferences.getInstance().then((s){s.setInt('xt_rit_not_sec',ritNot);s.setInt('xt_gps_attivo_sec',gpsAtt);s.setInt('xt_gps_max_attivo_min',gpsMax);s.setInt('xt_gps_disattivo_sec',gpsDis);s.setInt('tgps_senzapasso_sec',(int.tryParse(_tGpsSenzaPassoCtrl.text)??30).clamp(10,180));s.setInt('geofence_radius_m',geoRad);});
          if (data['penalty_false_release'] != null) _penaltyCtrl.text = data['penalty_false_release'].toString();
          _monthlyPrimaryCarCtrl.text = (data['monthly_credits_primary_car'] ?? 0).toString();
          _monthlySecondaryCarCtrl.text = (data['monthly_credits_secondary_car'] ?? 10).toString();
          _pErrataAutoCtrl.text = (data['p_errata_auto'] ?? 10).toString();
          if (data['release_delta_minutes'] != null) _deltaCtrl.text = data['release_delta_minutes'].toString();
      SharedPreferences.getInstance().then((spLoad) { _xtRitNotSecCtrl.text = (data['xt_rit_not_sec'] ?? spLoad.getInt('xt_rit_not_sec') ?? 15).toString(); _xtGpsAttivoSecCtrl.text = (data['xt_gps_attivo_sec'] ?? spLoad.getInt('xt_gps_attivo_sec') ?? 10).toString(); _xtGpsMaxAttivoMinCtrl.text = (data['xt_gps_max_attivo_min'] ?? spLoad.getInt('xt_gps_max_attivo_min') ?? 5).toString(); _xtGpsDisattivoSecCtrl.text = (data['xt_gps_disattivo_sec'] ?? spLoad.getInt('xt_gps_disattivo_sec') ?? 15).toString(); _tGpsSenzaPassoCtrl.text = (data['tgps_senzapasso_sec'] ?? spLoad.getInt('tgps_senzapasso_sec') ?? 30).toString();
          _nPassiCtrl.text = (data['n_passi'] ?? spLoad.getInt('n_passi') ?? 50).toString();
          _t0PassiSecCtrl.text = (data['t0_passi_sec'] ?? spLoad.getInt('t0_passi_sec') ?? 30).toString();
          _geofenceRadiusMCtrl.text = (data['geofence_radius_m'] ?? spLoad.getInt('geofence_radius_m') ?? 100).toString();
          _deltaGpsMCtrl.text = (data['delta_gps_m'] ?? spLoad.getInt('delta_gps_m') ?? 150).toString();
          _tGraziaMinCtrl.text = (data['t_grazia_min'] ?? spLoad.getInt('t_grazia_min') ?? 5).toString();
          _tCountdownSecCtrl.text = (data['t_countdown_sec'] ?? spLoad.getInt('t_countdown_sec') ?? 30).toString();
          _dtCountdownMinCtrl.text = (data['dt_countdown_min'] ?? spLoad.getInt('dt_countdown_min') ?? 5).toString();
          _dSgancioMCtrl.text = (data['d_sgancio_m'] ?? spLoad.getInt('d_sgancio_m') ?? 80).toString();
          final rawKRetro = data['k_retro_proiezione_parcheggio'] ?? spLoad.getDouble('k_retro_proiezione_parcheggio') ?? 1.0;
          final parsedKRetro = (double.tryParse(rawKRetro.toString().replaceAll(',', '.')) ?? 1.0).clamp(0.0, 2.5);
          _kRetroProiezioneCtrl.text = parsedKRetro.toString();
          spLoad.setDouble('k_retro_proiezione_parcheggio', parsedKRetro);
          final rawVMin = data['v_min_ripartenza_kmh'] ?? spLoad.getDouble('v_min_ripartenza_kmh') ?? 10.0;
          final parsedVMin = (double.tryParse(rawVMin.toString().replaceAll(',', '.')) ?? 10.0).clamp(6.0, 25.0);
          _vMinRipartenzaCtrl.text = parsedVMin.toString();
          spLoad.setDouble('v_min_ripartenza_kmh', parsedVMin);
          final parsedNMis = (int.tryParse((data['n_misure_ripartenza'] ?? spLoad.getInt('n_misure_ripartenza') ?? 3).toString()) ?? 3).clamp(2, 8);
          _nMisureRipartenzaCtrl.text = parsedNMis.toString();
          spLoad.setInt('n_misure_ripartenza', parsedNMis);
          final parsedDMin = (int.tryParse((data['d_min_ripartenza_m'] ?? spLoad.getInt('d_min_ripartenza_m') ?? 25).toString()) ?? 25).clamp(10, 100);
          _dMinRipartenzaCtrl.text = parsedDMin.toString();
          spLoad.setInt('d_min_ripartenza_m', parsedDMin);
          final parsedRPros = (int.tryParse((data['r_prossimita_stallo_m'] ?? spLoad.getInt('r_prossimita_stallo_m') ?? 30).toString()) ?? 30).clamp(10, 80);
          _rProssimitaStalloCtrl.text = parsedRPros.toString();
          spLoad.setInt('r_prossimita_stallo_m', parsedRPros);
          final parsedTImb = (int.tryParse((data['t_imbarco_auto_sec'] ?? spLoad.getInt('t_imbarco_auto_sec') ?? 180).toString()) ?? 180).clamp(30, 600);
          _tImbarcoAutoSecCtrl.text = parsedTImb.toString();
          spLoad.setInt('t_imbarco_auto_sec', parsedTImb);
          _tStalloLiberoSecCtrl.text = (data['t_stallo_libero_sec'] ?? spLoad.getInt('t_stallo_libero_sec') ?? 60).toString();
          _tStalloForseLiberoSecCtrl.text = (data['t_stallo_forselibero_sec'] ?? spLoad.getInt('t_stallo_forselibero_sec') ?? 120).toString();
          _finRilascioMinCtrl.text = (data['fin_rilascio_min'] ?? 30).toString();
          _rGeofenceSchedMCtrl.text = (data['r_geofence_rilascioprogrammato_m'] ?? 1000).toString();
          _schedPreNotifyMinCtrl.text = (data['sched_pre_notify_min'] ?? 15).toString();
          _schedPostponeMinCtrl.text = (data['sched_postpone_step_min'] ?? 15).toString();
          _schedMaxEtaCancelCtrl.text = (data['sched_max_eta_cancel_min'] ?? 20).toString();
          _rewardSchedTodayCtrl.text = (data['reward_sched_today'] ?? 5).toString();
          _rewardSchedRecurringCtrl.text = (data['reward_sched_recurring'] ?? 5).toString();
          if (data['label_sched_main'] != null) _lblSchedMainCtrl.text = data['label_sched_main'].toString();
          if (data['label_sched_find_car'] != null) _lblSchedFindCarCtrl.text = data['label_sched_find_car'].toString();
          if (data['label_sched_today'] != null) _lblSchedTodayCtrl.text = data['label_sched_today'].toString();
          if (data['label_sched_recurring'] != null) _lblSchedRecurringCtrl.text = data['label_sched_recurring'].toString();
          if (data['sched_pre_notify_title'] != null) _schedPreTitleCtrl.text = data['sched_pre_notify_title'].toString();
          if (data['sched_pre_notify_body'] != null) _schedPreBodyCtrl.text = data['sched_pre_notify_body'].toString();
          _schedEtaDeltaCtrl.text = (data['sched_eta_alert_delta_min'] ?? 4).toString();
          if (data['sched_pre_notify_btn_confirm'] != null) _schedBtnConfirmCtrl.text = data['sched_pre_notify_btn_confirm'].toString();
          if (data['sched_pre_notify_btn_postpone'] != null) _schedBtnPostponeCtrl.text = data['sched_pre_notify_btn_postpone'].toString();
          if (data['sched_pre_notify_btn_cancel'] != null) _schedBtnCancelCtrl.text = data['sched_pre_notify_btn_cancel'].toString();
          if (data['sched_pin_unconfirmed_msg'] != null) _schedPinUnconfirmedMsgCtrl.text = data['sched_pin_unconfirmed_msg'].toString();
          if (data['sched_pin_soon_msg'] != null) _schedPinSoonMsgCtrl.text = data['sched_pin_soon_msg'].toString();
          if (data['user_level_1_name'] != null && data['user_level_1_name'].toString().trim().isNotEmpty) { _lvl1NameCtrl.text = data['user_level_1_name'].toString().trim(); spLoad.setString('user_level_1_name', _lvl1NameCtrl.text); }
          if (data['user_level_2_name'] != null && data['user_level_2_name'].toString().trim().isNotEmpty) { _lvl2NameCtrl.text = data['user_level_2_name'].toString().trim(); spLoad.setString('user_level_2_name', _lvl2NameCtrl.text); }
          if (data['user_level_3_name'] != null && data['user_level_3_name'].toString().trim().isNotEmpty) { _lvl3NameCtrl.text = data['user_level_3_name'].toString().trim(); spLoad.setString('user_level_3_name', _lvl3NameCtrl.text); }
          final rawTm = data['sched_pre_notify_timeout_mode']?.toString() ?? 'EXIT_ONLY_FALLBACK';
          if (['EXIT_ONLY_FALLBACK', 'PROCEED_WINDOW', 'SKIP_TODAY'].contains(rawTm) && mounted) {
            setState(() => _schedTimeoutMode = rawTm);
          }
          final notifs = data['notifications'];
          if (notifs is Map) {
            void fillN(String k, TextEditingController tCtrl, TextEditingController bCtrl) {
              final item = notifs[k];
              if (item is Map) {
                if (item['title'] != null && item['title'].toString().trim().isNotEmpty) tCtrl.text = item['title'].toString();
                if (item['body'] != null && item['body'].toString().trim().isNotEmpty) bCtrl.text = item['body'].toString();
              }
            }
            fillN('home_exit_release', _nHomeExitTitleCtrl, _nHomeExitBodyCtrl);
            fillN('geofence_release', _nGeofenceTitleCtrl, _nGeofenceBodyCtrl);
            fillN('departure_countdown', _nCountdownTitleCtrl, _nCountdownBodyCtrl);
            fillN('unknown_wifi', _nWifiTitleCtrl, _nWifiBodyCtrl);
            fillN('departure_released', _nReleasedTitleCtrl, _nReleasedBodyCtrl);
          }
          if (mounted) setState(() {}); });
          if (data['auto_release_delay_s'] != null) {
            _autoReleaseDelayCtrl.text = data['auto_release_delay_s'].toString();
            final val = int.tryParse(_autoReleaseDelayCtrl.text);
            if (val != null) prefs.setInt('auto_release_delay_s', val);
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _saveConfig() async {
    setState(() => _loading = true);
    try {
      final delayVal = int.tryParse(_autoReleaseDelayCtrl.text) ?? 60;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('auto_release_delay_s', delayVal);
      final nPassiVal = (int.tryParse(_nPassiCtrl.text) ?? 50).clamp(5, 500);
      final t0PassiVal = (int.tryParse(_t0PassiSecCtrl.text) ?? 30).clamp(5, 300);
      final geoRadVal = (int.tryParse(_geofenceRadiusMCtrl.text) ?? 100).clamp(20, 2000);
      final deltaGpsVal = (int.tryParse(_deltaGpsMCtrl.text) ?? 150).clamp(50, 500);
      final tGraziaVal = (int.tryParse(_tGraziaMinCtrl.text) ?? 5).clamp(1, 60);
      final tCountdownVal = (int.tryParse(_tCountdownSecCtrl.text) ?? 30).clamp(5, 120);
      final dtCountdownVal = (int.tryParse(_dtCountdownMinCtrl.text) ?? 5).clamp(1, 60);
      final dSgancioVal = (int.tryParse(_dSgancioMCtrl.text) ?? 80).clamp(40, 300);
      final kRetroVal = ((double.tryParse(_kRetroProiezioneCtrl.text.trim().replaceAll(',', '.')) ?? 1.0).clamp(0.0, 2.5) * 1000).round() / 1000.0;
      final vMinRipVal = ((double.tryParse(_vMinRipartenzaCtrl.text.trim().replaceAll(',', '.')) ?? 10.0).clamp(6.0, 25.0) * 10).round() / 10.0;
      final nMisureRipVal = (int.tryParse(_nMisureRipartenzaCtrl.text.trim()) ?? 3).clamp(2, 8);
      final dMinRipVal = (int.tryParse(_dMinRipartenzaCtrl.text.trim()) ?? 25).clamp(10, 100);
      final rProsStalloVal = (int.tryParse(_rProssimitaStalloCtrl.text.trim()) ?? 30).clamp(10, 80);
      final tImbarcoVal = (int.tryParse(_tImbarcoAutoSecCtrl.text.trim()) ?? 180).clamp(30, 600);
      final tStalloLiberoVal = (int.tryParse(_tStalloLiberoSecCtrl.text) ?? 60).clamp(10, 600);
      final tStalloForseLiberoVal = (int.tryParse(_tStalloForseLiberoSecCtrl.text) ?? 120).clamp(10, 900);
      await prefs.setInt('tgps_senzapasso_sec', (int.tryParse(_tGpsSenzaPassoCtrl.text) ?? 30).clamp(10, 180));
      await prefs.setInt('n_passi', nPassiVal);
      await prefs.setInt('t0_passi_sec', t0PassiVal);
      await prefs.setInt('geofence_radius_m', geoRadVal);
      await prefs.setInt('delta_gps_m', deltaGpsVal);
      await prefs.setInt('t_grazia_min', tGraziaVal);
      await prefs.setInt('t_countdown_sec', tCountdownVal);
      await prefs.setInt('dt_countdown_min', dtCountdownVal);
      await prefs.setInt('d_sgancio_m', dSgancioVal);
      await prefs.setDouble('k_retro_proiezione_parcheggio', kRetroVal);
      await prefs.setDouble('v_min_ripartenza_kmh', vMinRipVal);
      await prefs.setInt('n_misure_ripartenza', nMisureRipVal);
      await prefs.setInt('d_min_ripartenza_m', dMinRipVal);
      await prefs.setInt('r_prossimita_stallo_m', rProsStalloVal);
      await prefs.setInt('t_imbarco_auto_sec', tImbarcoVal);
      await prefs.setInt('t_stallo_libero_sec', tStalloLiberoVal);
      await prefs.setInt('t_stallo_forselibero_sec', tStalloForseLiberoVal);
      try {
        await const MethodChannel('parknow/bg_service').invokeMethod('syncConfigToNative', {
          'tGpsNoStepSec': (int.tryParse(_tGpsSenzaPassoCtrl.text) ?? 30).clamp(10, 180),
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
          'notifications': {
            'home_exit_release': {'title': _nHomeExitTitleCtrl.text.trim(), 'body': _nHomeExitBodyCtrl.text.trim()},
            'geofence_release': {'title': _nGeofenceTitleCtrl.text.trim(), 'body': _nGeofenceBodyCtrl.text.trim()},
            'departure_countdown': {'title': _nCountdownTitleCtrl.text.trim(), 'body': _nCountdownBodyCtrl.text.trim()},
            'unknown_wifi': {'title': _nWifiTitleCtrl.text.trim(), 'body': _nWifiBodyCtrl.text.trim()},
            'departure_released': {'title': _nReleasedTitleCtrl.text.trim(), 'body': _nReleasedBodyCtrl.text.trim()},
          },
        });
      } catch (_) {}

      final r = await _apiCall('POST', '/api/admin/settings', body: {
        'reward_release': int.tryParse(_rewardCtrl.text) ?? 10,
        'fee_search': int.tryParse(_feeCtrl.text) ?? 5,
        'penalty_false_release': int.tryParse(_penaltyCtrl.text) ?? 15,
        'monthly_credits_primary_car': (int.tryParse(_monthlyPrimaryCarCtrl.text) ?? 0).clamp(0, 500),
        'monthly_credits_secondary_car': (int.tryParse(_monthlySecondaryCarCtrl.text) ?? 10).clamp(0, 500),
        'p_errata_auto': (int.tryParse(_pErrataAutoCtrl.text) ?? 10).clamp(0, 200),
        'wifi_exit_timeout_sec': int.tryParse(_xtRitNotSecCtrl.text) ?? 15,
      'gps_idle_timeout_min': int.tryParse(_xtGpsMaxAttivoMinCtrl.text) ?? 5,
      'xt_rit_not_sec': int.tryParse(_xtRitNotSecCtrl.text) ?? 15,
      'xt_gps_attivo_sec': int.tryParse(_xtGpsAttivoSecCtrl.text) ?? 10,
      'xt_gps_max_attivo_min': int.tryParse(_xtGpsMaxAttivoMinCtrl.text) ?? 5,
      'xt_gps_disattivo_sec': int.tryParse(_xtGpsDisattivoSecCtrl.text) ?? 15,
      'tgps_senzapasso_sec': (int.tryParse(_tGpsSenzaPassoCtrl.text) ?? 30).clamp(10, 180),
      'n_passi': nPassiVal,
      't0_passi_sec': t0PassiVal,
      'geofence_radius_m': geoRadVal,
      'delta_gps_m': deltaGpsVal,
      't_grazia_min': tGraziaVal,
      't_countdown_sec': tCountdownVal,
      'dt_countdown_min': dtCountdownVal,
      'd_sgancio_m': dSgancioVal,
      'k_retro_proiezione_parcheggio': kRetroVal,
      'v_min_ripartenza_kmh': vMinRipVal,
      'n_misure_ripartenza': nMisureRipVal,
      'd_min_ripartenza_m': dMinRipVal,
      'r_prossimita_stallo_m': rProsStalloVal,
      't_imbarco_auto_sec': tImbarcoVal,
      'fin_rilascio_min': (int.tryParse(_finRilascioMinCtrl.text) ?? 30).clamp(5, 180),
      'r_geofence_rilascioprogrammato_m': (int.tryParse(_rGeofenceSchedMCtrl.text) ?? 1000).clamp(200, 3000),
      'sched_pre_notify_min': (int.tryParse(_schedPreNotifyMinCtrl.text) ?? 15).clamp(5, 60),
      'sched_postpone_step_min': (int.tryParse(_schedPostponeMinCtrl.text) ?? 15).clamp(5, 60),
      'sched_max_eta_cancel_min': (int.tryParse(_schedMaxEtaCancelCtrl.text) ?? 20).clamp(5, 60),
      'reward_sched_today': (int.tryParse(_rewardSchedTodayCtrl.text) ?? 5).clamp(0, 100),
      'reward_sched_recurring': (int.tryParse(_rewardSchedRecurringCtrl.text) ?? 5).clamp(0, 100),
      'label_sched_main': _lblSchedMainCtrl.text.trim(),
      'label_sched_find_car': _lblSchedFindCarCtrl.text.trim(),
      'label_sched_today': _lblSchedTodayCtrl.text.trim(),
      'label_sched_recurring': _lblSchedRecurringCtrl.text.trim(),
      'sched_pre_notify_title': _schedPreTitleCtrl.text.trim(),
      'sched_pre_notify_body': _schedPreBodyCtrl.text.trim(),
      'sched_eta_alert_delta_min': (int.tryParse(_schedEtaDeltaCtrl.text) ?? 4).clamp(2, 15),
      'sched_pre_notify_timeout_mode': _schedTimeoutMode,
      'sched_pre_notify_btn_confirm': _schedBtnConfirmCtrl.text.trim(),
      'sched_pre_notify_btn_postpone': _schedBtnPostponeCtrl.text.trim(),
      'sched_pre_notify_btn_cancel': _schedBtnCancelCtrl.text.trim(),
      'sched_pin_unconfirmed_msg': _schedPinUnconfirmedMsgCtrl.text.trim(),
      'sched_pin_soon_msg': _schedPinSoonMsgCtrl.text.trim(),
      'user_level_1_name': _lvl1NameCtrl.text.trim().isEmpty ? 'Beginner' : _lvl1NameCtrl.text.trim(),
      'user_level_2_name': _lvl2NameCtrl.text.trim().isEmpty ? 'Tester' : _lvl2NameCtrl.text.trim(),
      'user_level_3_name': _lvl3NameCtrl.text.trim().isEmpty ? 'Pioneer' : _lvl3NameCtrl.text.trim(),
      'notifications': {
        'home_exit_release': {'title': _nHomeExitTitleCtrl.text.trim(), 'body': _nHomeExitBodyCtrl.text.trim()},
        'geofence_release': {'title': _nGeofenceTitleCtrl.text.trim(), 'body': _nGeofenceBodyCtrl.text.trim()},
        'departure_countdown': {'title': _nCountdownTitleCtrl.text.trim(), 'body': _nCountdownBodyCtrl.text.trim()},
        'unknown_wifi': {'title': _nWifiTitleCtrl.text.trim(), 'body': _nWifiBodyCtrl.text.trim()},
        'departure_released': {'title': _nReleasedTitleCtrl.text.trim(), 'body': _nReleasedBodyCtrl.text.trim()},
      },
      't_stallo_libero_sec': tStalloLiberoVal,
      't_stallo_forselibero_sec': tStalloForseLiberoVal,
      'release_delta_minutes': int.tryParse(_deltaCtrl.text) ?? 5,
        'auto_release_delay_s': delayVal,
      });
      if (r['status'] == 200) {
        _showSnack('Salvato su cloud!');
      } else {
        _showSnack('Errore (${r['status']})', isError: true);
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
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nuova Zona Tariffata'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Nome Zona (es. Centro Storico)')),
              TextField(controller: latCtrl, decoration: const InputDecoration(labelText: 'Latitudine'), keyboardType: TextInputType.number),
              TextField(controller: lonCtrl, decoration: const InputDecoration(labelText: 'Longitudine'), keyboardType: TextInputType.number),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          ElevatedButton(
            onPressed: () {
              if (nameCtrl.text.isNotEmpty) {
                setState(() => _zones.add({'name': nameCtrl.text, 'lat': latCtrl.text, 'lon': lonCtrl.text}));
              }
              Navigator.pop(ctx);
            },
            child: const Text('Aggiungi'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _pinCtrl.dispose();
    _rewardCtrl.dispose();
    _feeCtrl.dispose();
    _penaltyCtrl.dispose();
    _monthlyPrimaryCarCtrl.dispose();
    _monthlySecondaryCarCtrl.dispose();
    _pErrataAutoCtrl.dispose();
    _lvl1NameCtrl.dispose();
    _lvl2NameCtrl.dispose();
    _lvl3NameCtrl.dispose();
    _tGpsSenzaPassoCtrl.dispose();
    _nPassiCtrl.dispose();
    _t0PassiSecCtrl.dispose();
    _geofenceRadiusMCtrl.dispose();
    _deltaGpsMCtrl.dispose();
    _tGraziaMinCtrl.dispose();
    _tCountdownSecCtrl.dispose();
    _dtCountdownMinCtrl.dispose();
    _dSgancioMCtrl.dispose();
    _kRetroProiezioneCtrl.dispose();
    _vMinRipartenzaCtrl.dispose();
    _nMisureRipartenzaCtrl.dispose();
    _dMinRipartenzaCtrl.dispose();
    _rProssimitaStalloCtrl.dispose();
    _tImbarcoAutoSecCtrl.dispose();
    _nHomeExitTitleCtrl.dispose();
    _nHomeExitBodyCtrl.dispose();
    _nGeofenceTitleCtrl.dispose();
    _nGeofenceBodyCtrl.dispose();
    _nCountdownTitleCtrl.dispose();
    _nCountdownBodyCtrl.dispose();
    _nWifiTitleCtrl.dispose();
    _nWifiBodyCtrl.dispose();
    _nReleasedTitleCtrl.dispose();
    _nReleasedBodyCtrl.dispose();
    _tStalloLiberoSecCtrl.dispose();
    _tStalloForseLiberoSecCtrl.dispose();
    _deltaCtrl.dispose();
    _autoReleaseDelayCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Pannello Amministratore'),
        backgroundColor: Colors.blueGrey.shade900,
        foregroundColor: Colors.white,
        actions: _unlocked ? [IconButton(icon: const Icon(Icons.add_location_alt), onPressed: _openAddZoneDialog)] : null,
      ),
      body: !_unlocked
          ? Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.lock_outline, size: 64, color: Colors.blueGrey),
                  const SizedBox(height: 16),
                  const Text('Area Riservata Amministratore', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _pinCtrl,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Inserisci PIN Admin', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _loading ? null : _verifyPin,
                      child: Text(_loading ? 'Verifica in corso...' : 'Sblocca Pannello'),
                    ),
                  ),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text('Parametri Economici & Temporizzatori', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                TextField(
                  controller: _rewardCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Ricompensa Rilascio Stallo (crediti)',
                    helperText: 'Crediti accreditati all\'utente quando libera correttamente un posto.',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _feeCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Costo Ricerca Parcheggio (crediti)',
                    helperText: 'Crediti scalati per la ricerca (gratuito per i Beta Tester).',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _penaltyCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Penalità Falso Rilascio (crediti)',
                    helperText: 'Crediti detratti se l\'auto non lascia lo stallo entro il tempo limite.',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _pErrataAutoCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Penalità Errata Auto — Perrata_auto (crediti, default 10)',
                    helperText: 'Detratta se si dichiara il rilascio di un\'auto (es. P1) ma si riparte con l\'altra (P2).',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _monthlyPrimaryCarCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Canone Auto P1 (cr/mese)',
                          helperText: 'Default: 0 crediti/mese',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _monthlySecondaryCarCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Canone Auto P2 (cr/mese)',
                          helperText: 'Default: 10 crediti/mese',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Text('Livelli di Partecipazione Utente (Nomi Parametrici)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _lvl1NameCtrl, decoration: const InputDecoration(labelText: 'Livello 1 (P1 privato)', border: OutlineInputBorder(), isDense: true))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: _lvl2NameCtrl, decoration: const InputDecoration(labelText: 'Livello 2 (Manuale)', border: OutlineInputBorder(), isDense: true))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: _lvl3NameCtrl, decoration: const InputDecoration(labelText: 'Livello 3 (Auto)', border: OutlineInputBorder(), isDense: true))),
                  ],
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _deltaCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Finestra Verifica Rilascio (minuti)',
                    helperText: 'Tempo massimo concesso per liberare lo stallo dopo la conferma.',
                    border: OutlineInputBorder(),

                  ),
                ),
            const SizedBox(height: 12),
            TextField(
          controller: _xtRitNotSecCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Xt.rit.not — Ritardo notifica disconnessione Wi-Fi (sec)',
            helperText: 'Default: 15s. Verifica che il Wi-Fi resti scollegato prima della push.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _xtGpsAttivoSecCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Xt.gps.attivo — Attesa prima di attivare GPS alta precisione (sec)',
            helperText: 'Default: 10s (0-10s). Tempo per confermare/rifiutare la notifica.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _xtGpsMaxAttivoMinCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Xt.gps.max_attivo — Timeout massimo GPS alta precisione (min)',
            helperText: 'Default: 5 min. Limite massimo di sicurezza per analisi uscita.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _xtGpsDisattivoSecCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Xt.gps.disattivo — Ritardo rientro GPS risparmio energetico (sec)',
            helperText: 'Default: 15s. Stabilizzazione prima di riportare il GPS standard.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _tGpsSenzaPassoCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Tgps_senzapasso — Analisi GPS senza passo (sec)',
            helperText: 'Default: 30s. Finestra velocità media/istantanea senza Wi-Fi e senza passi.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _nPassiCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Npassi — Soglia passi uscita Casa/Lavoro senza Wi-Fi',
            helperText: 'Default: 50 passi (5-500). Evita falsi spostamenti dentro casa o ufficio.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _t0PassiSecCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'T0passi — Reset passi Casa/Lavoro per pausa (sec)',
            helperText: 'Default: 30s (5-300s). Azzera il conteggio se i passi si fermano.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _geofenceRadiusMCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Rgeofence — Raggio Geofence auto (metri)',
            helperText: 'Default: 100m (min 20m). Distanza attivazione rilevamento intorno allo stallo.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _deltaGpsMCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'DeltaGps — Margine GPS alta precisione (metri)',
            helperText: 'Default: 150m (50-500m). Accende il GPS rapido entro Rgeofence + DeltaGps.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _tGraziaMinCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Tgrazia — Grazia post-sosta e silenzio post-NEGA (minuti)',
            helperText: 'Default: 5 min (1-60m). Duplice utilizzo: 1) Post-parcheggio: sospende Trigger 2 e Precision Gate vicino allo stallo (riarmo anticipato oltre Rgeofence+50m o Wi-Fi fisso). 2) Post-NEGA: silenzia ogni notifica e pre-rilascio automatico (P1/P2) per tutti i Tgrazia minuti, senza riarmo spaziale.',
            helperMaxLines: 4,
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _tCountdownSecCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Tcountdown — Conto alla rovescia ripartenza In Auto (secondi)',
            helperText: 'Default: 30s (5-120s). Durata avviso a schermo intero (solo tasto Nega) prima della conferma automatica.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _dtCountdownMinCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'DTcountdown — Pausa post-NEGA e sonda GPS (minuti)',
            helperText: 'Default: 5 min (1-60m). Dopo NEGA attende DTcountdown, poi attiva sonda GPS (max 60s): se > 10 km/h resta in MOVING.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _dSgancioMCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Dsgancio — Distanza sgancio Co-Movimento (metri)',
            helperText: 'Default: 80m (40-300m). Distanza oltre cui il profilo dormiente si sgancia da "In movimento con [X]".',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _kRetroProiezioneCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'K retro proiezione parcheggio',
            helperText: 'Default: 1.0 (0.0-2.5, es. 1.15). Fattore sperimentale di amplificazione arretramento punto di parcheggio (0 = disattivato).',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _vMinRipartenzaCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Vmin_ripartenza — Velocità minima analisi solo-GPS (km/h)',
            helperText: 'Default: 10.0 km/h (6-25). Attiva solo senza BT/ricarica: soglia Doppler che apre la catena di conferma.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _nMisureRipartenzaCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Nmisure_ripartenza — Misurazioni GPS consecutive a conferma',
            helperText: 'Default: 3 fix consecutivi (2-8). Misurazioni successive sopra Vmin per confermare In Auto.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _dMinRipartenzaCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Dmin_ripartenza — Spostamento minimo di conferma (metri)',
            helperText: 'Default: 25 m (10-100). Percorso reale richiesto dal punto di sosta per confermare la ripartenza.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _rProssimitaStalloCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'R_prossimita_stallo — Raggio prossimità stallo P1/P2 (metri)',
            helperText: 'Default: 30 m (10-80). Certifica arrivo vicino a P1/P2 e arma la finestra di imbarco.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _tImbarcoAutoSecCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'T_imbarco_auto — Finestra GPS da fermo sul cruscotto (secondi)',
            helperText: 'Default: 180 s (30-600). Mantiene caldo il GPS mentre sei fermo in auto prima di partire.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _tStalloLiberoSecCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Tstallo_libero — Durata segnaposto P verde lampeggiante (secondi)',
            helperText: 'Default: 60s (10-600s). Tempo in cui lo stallo appena liberato lampeggia in verde sulla mappa.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _tStalloForseLiberoSecCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Tstallo_forselibero — Durata icona rossa ? (secondi)',
            helperText: 'Default: 120s (10-900s). Tempo successivo in cui lo stallo appare rosso con ? prima di sparire.',
            border: OutlineInputBorder(),
          ),
        ),
                const SizedBox(height: 14),
                TextField(
                  controller: _autoReleaseDelayCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Timer Silenzio-Assenso (sec)',
                    helperText: 'Secondi di attesa dopo la notifica entro 100m prima del rilascio automatico.',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 24),
                const Divider(),
                const SizedBox(height: 8),
                const Text('Notifiche di Sistema (Modificabili Live)', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                const Text('Le modifiche si aggiornano sui telefoni senza generare un nuovo APK. Segnaposto supportati: {sec}, {ssid}.', style: TextStyle(fontSize: 12, color: Colors.black54)),
                const SizedBox(height: 12),
                TextField(controller: _nHomeExitTitleCtrl, decoration: const InputDecoration(labelText: '1. Uscita Casa/Lavoro — Titolo', border: OutlineInputBorder())),
                const SizedBox(height: 8),
                TextField(controller: _nHomeExitBodyCtrl, maxLines: 2, decoration: const InputDecoration(labelText: '1. Uscita Casa/Lavoro — Testo', border: OutlineInputBorder())),
                const SizedBox(height: 14),
                TextField(controller: _nGeofenceTitleCtrl, decoration: const InputDecoration(labelText: '2. Avvicinamento Auto (Geofence) — Titolo', border: OutlineInputBorder())),
                const SizedBox(height: 8),
                TextField(controller: _nGeofenceBodyCtrl, maxLines: 2, decoration: const InputDecoration(labelText: '2. Avvicinamento Auto (Geofence) — Testo', border: OutlineInputBorder())),
                const SizedBox(height: 14),
                TextField(controller: _nCountdownTitleCtrl, decoration: const InputDecoration(labelText: '3. Ripartenza In Auto (Tcountdown) — Titolo', border: OutlineInputBorder())),
                const SizedBox(height: 8),
                TextField(controller: _nCountdownBodyCtrl, maxLines: 2, decoration: const InputDecoration(labelText: '3. Ripartenza In Auto — Testo (usa {sec})', border: OutlineInputBorder())),
                const SizedBox(height: 14),
                TextField(controller: _nWifiTitleCtrl, decoration: const InputDecoration(labelText: '4. Nuova Rete Wi-Fi — Titolo (usa {ssid})', border: OutlineInputBorder())),
                const SizedBox(height: 8),
                TextField(controller: _nWifiBodyCtrl, maxLines: 2, decoration: const InputDecoration(labelText: '4. Nuova Rete Wi-Fi — Testo', border: OutlineInputBorder())),
                const SizedBox(height: 14),
                TextField(controller: _nReleasedTitleCtrl, decoration: const InputDecoration(labelText: '5. Parcheggio Liberato (Silenziosa) — Titolo', border: OutlineInputBorder())),
                const SizedBox(height: 8),
                TextField(controller: _nReleasedBodyCtrl, maxLines: 2, decoration: const InputDecoration(labelText: '5. Parcheggio Liberato (Silenziosa) — Testo', border: OutlineInputBorder())),
                const SizedBox(height: 24),
                const Divider(),
                const SizedBox(height: 8),
                const Text('Rilascio Programmato & Premi Crediti', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                TextField(controller: _finRilascioMinCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Fin_rilascio — Ampiezza finestra (min, default 30)', border: OutlineInputBorder())),
                const SizedBox(height: 10),
                TextField(controller: _rGeofenceSchedMCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Rgeofence_rilascioprogrammato (m, default 1000)', border: OutlineInputBorder())),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: TextField(controller: _rewardSchedTodayCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Premio Crediti OGGI', border: OutlineInputBorder()))),
                  const SizedBox(width: 10),
                  Expanded(child: TextField(controller: _rewardSchedRecurringCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Premio Crediti RICORRENTE', border: OutlineInputBorder()))),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: TextField(controller: _schedPreNotifyMinCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Anticipo Pre-notifica (min)', border: OutlineInputBorder()))),
                  const SizedBox(width: 10),
                  Expanded(child: TextField(controller: _schedPostponeMinCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Step Posticipa (min)', border: OutlineInputBorder()))),
                ]),
                const SizedBox(height: 10),
                TextField(controller: _schedMaxEtaCancelCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Soglia Max ETA Rollback (min, default 20)', border: OutlineInputBorder())),
                const SizedBox(height: 10),
                TextField(controller: _lblSchedMainCtrl, decoration: const InputDecoration(labelText: 'Etichetta Tasto Pagina Utente', border: OutlineInputBorder())),
                const SizedBox(height: 10),
                TextField(controller: _lblSchedFindCarCtrl, decoration: const InputDecoration(labelText: 'Etichetta Tasto Trova la mia auto', border: OutlineInputBorder())),
                const SizedBox(height: 10),
                TextField(controller: _lblSchedTodayCtrl, decoration: const InputDecoration(labelText: 'Etichetta Scheda 1 (Oggi)', border: OutlineInputBorder())),
                const SizedBox(height: 10),
                TextField(controller: _lblSchedRecurringCtrl, decoration: const InputDecoration(labelText: 'Etichetta Scheda 2 (Ricorrente)', border: OutlineInputBorder())),
                const SizedBox(height: 10),
                TextField(controller: _schedPreTitleCtrl, decoration: const InputDecoration(labelText: 'Pre-notifica — Titolo', border: OutlineInputBorder())),
                const SizedBox(height: 8),
                TextField(controller: _schedPreBodyCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Pre-notifica — Testo ({window_start}, {window_end})', border: OutlineInputBorder())),
                const SizedBox(height: 10),
                TextField(controller: _schedPinUnconfirmedMsgCtrl, decoration: const InputDecoration(labelText: 'Banner PIN "?" (rilascio non confermato)', border: OutlineInputBorder(), isDense: true)),
                const SizedBox(height: 10),
                TextField(controller: _schedPinSoonMsgCtrl, decoration: const InputDecoration(labelText: 'Banner PIN arancione vuoto (liberato a breve)', border: OutlineInputBorder(), isDense: true)),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: TextField(controller: _schedEtaDeltaCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Delta avviso ritardo ETA (min)', border: OutlineInputBorder()))),
                  const SizedBox(width: 10),
                  Expanded(child: DropdownButtonFormField<String>(
                    value: _schedTimeoutMode,
                    decoration: const InputDecoration(labelText: 'Timeout Pre-notifica', border: OutlineInputBorder()),
                    items: const [
                      DropdownMenuItem(value: 'EXIT_ONLY_FALLBACK', child: Text('EXIT_ONLY_FALLBACK')),
                      DropdownMenuItem(value: 'PROCEED_WINDOW', child: Text('PROCEED_WINDOW')),
                      DropdownMenuItem(value: 'SKIP_TODAY', child: Text('SKIP_TODAY')),
                    ],
                    onChanged: (v) { if (v != null) setState(() => _schedTimeoutMode = v); },
                  )),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: TextField(controller: _schedBtnConfirmCtrl, decoration: const InputDecoration(labelText: 'Bottone Conferma', border: OutlineInputBorder()))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: _schedBtnCancelCtrl, decoration: const InputDecoration(labelText: 'Bottone Annulla', border: OutlineInputBorder()))),
                ]),
                const SizedBox(height: 10),
                TextField(controller: _schedBtnPostponeCtrl, decoration: const InputDecoration(labelText: 'Bottone Posticipa ({postpone_min})', border: OutlineInputBorder())),
                const SizedBox(height: 20),
                ElevatedButton.icon(
                  onPressed: _loading ? null : _saveConfig,
                  icon: const Icon(Icons.cloud_upload),
                  label: Text(_loading ? 'Salvataggio...' : 'Salva Configurazione'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blueGrey.shade900,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                  ),
                ),
              ],
            ),
    );
  }
}
