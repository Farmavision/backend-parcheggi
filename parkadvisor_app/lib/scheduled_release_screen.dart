import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'scheduled_release_models.dart';

class ScheduledReleaseEntryCard extends StatefulWidget {
  const ScheduledReleaseEntryCard({super.key});
  @override
  State<ScheduledReleaseEntryCard> createState() => _ScheduledReleaseEntryCardState();
}

class _ScheduledReleaseEntryCardState extends State<ScheduledReleaseEntryCard> with WidgetsBindingObserver {
  ScheduledReleaseAdminConfig _cfg = const ScheduledReleaseAdminConfig();
  int _todayN = 0, _recN = 0;
  bool _loading = true;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh(remote: true);
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) => _refresh(remote: false));
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh(remote: false);
  }

  Future<void> _refresh({bool remote = false}) async {
    final cfg = await ScheduledReleaseRepository.loadAdminConfig(refreshRemote: remote);
    final st = await ScheduledReleaseRepository.loadStore(cfg);
    final iso = ItalianHolidayCalendar.formatIsoDate(DateTime.now());
    if (!mounted) return;
    setState(() {
      _cfg = cfg;
      _todayN = st.todayRules.where((r) => r.enabled && r.validForDate == iso).length;
      _recN = st.recurringRules.where((r) => r.enabled).length;
      _loading = false;
    });
  }

  Widget _slotBadge(int slot) {
    final isP2 = slot == 2;
    return Container(
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: isP2 ? Colors.teal.shade50 : Colors.blueGrey.shade50,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: isP2 ? Colors.teal.shade400 : Colors.blueGrey.shade300),
      ),
      child: Text(
        isP2 ? 'P2' : 'P1',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: isP2 ? Colors.teal.shade800 : Colors.blueGrey.shade800,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final maxB = _cfg.rewardSchedToday > _cfg.rewardSchedRecurring ? _cfg.rewardSchedToday : _cfg.rewardSchedRecurring;
    final sub = _loading
        ? 'Sincronizzazione finestre...'
        : (_todayN == 0 && _recN == 0)
            ? 'Rilascio automatico con ETA live (${_cfg.finRilascioMin}m)${maxB > 0 ? ' · Bonus fino a +$maxB crediti' : ''}'
            : '${_todayN > 0 ? '$_todayN oggi' : ''}${_todayN > 0 && _recN > 0 ? ' · ' : ''}${_recN > 0 ? '$_recN ricorrenti' : ''} · fascia ${_cfg.finRilascioMin} min';
    return Card(
      elevation: 1.5,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ListTile(
        leading: CircleAvatar(backgroundColor: Colors.deepOrange.shade50, foregroundColor: Colors.deepOrange.shade700, child: const Icon(Icons.schedule_send_rounded)),
        title: Text(_cfg.labelSchedMain, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
        subtitle: Text(sub, style: const TextStyle(fontSize: 12.5)),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () async {
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ScheduledReleaseScreen(initialConfig: _cfg)));
          _refresh(remote: false);
        },
      ),
    );
  }
}

class ScheduledReleaseFindCarButton extends StatefulWidget {
  const ScheduledReleaseFindCarButton({super.key});
  @override
  State<ScheduledReleaseFindCarButton> createState() => _ScheduledReleaseFindCarButtonState();
}

class _ScheduledReleaseFindCarButtonState extends State<ScheduledReleaseFindCarButton> with WidgetsBindingObserver {
  ScheduledReleaseAdminConfig _cfg = const ScheduledReleaseAdminConfig();
  String? _nextHhMm;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh(remote: true);
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) => _refresh(remote: false));
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh(remote: false);
  }

  Future<void> _refresh({bool remote = false}) async {
    final cfg = await ScheduledReleaseRepository.loadAdminConfig(refreshRemote: remote);
    final st = await ScheduledReleaseRepository.loadStore(cfg);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    String? badge;
    for (final o in st.dailyOccurrences) {
      if (o.effectiveEndEpochMs > nowMs && o.state != 'SKIPPED_TODAY' && o.state != 'CONSUMED' && o.state != 'EXPIRED' && o.state != 'EXPIRED_NO_DEPARTURE') {
        final dt = DateTime.fromMillisecondsSinceEpoch(o.effectiveStartEpochMs);
        badge = '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
        break;
      }
    }
    if (!mounted) return;
    setState(() { _cfg = cfg; _nextHhMm = badge; });
  }

  @override
  Widget build(BuildContext context) {
    final lbl = _nextHhMm != null ? '${_cfg.labelSchedFindCar} ($_nextHhMm)' : _cfg.labelSchedFindCar;
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(backgroundColor: Colors.deepOrange.shade600, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
        icon: const Icon(Icons.schedule_send_rounded, size: 18),
        label: Text(lbl, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
        onPressed: () async {
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ScheduledReleaseScreen(initialConfig: _cfg)));
          _refresh(remote: false);
        },
      ),
    );
  }
}

class ScheduledReleaseScreen extends StatefulWidget {
  final ScheduledReleaseAdminConfig? initialConfig;
  final int initialTabIndex;
  const ScheduledReleaseScreen({super.key, this.initialConfig, this.initialTabIndex = 0});
  @override
  State<ScheduledReleaseScreen> createState() => _ScheduledReleaseScreenState();
}

class _ScheduledReleaseScreenState extends State<ScheduledReleaseScreen> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late TabController _tabCtrl;
  late ScheduledReleaseAdminConfig _cfg;
  ScheduledReleaseStore _store = ScheduledReleaseStore.empty();
  bool _loading = true;
  Timer? _liveTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _cfg = widget.initialConfig ?? const ScheduledReleaseAdminConfig();
    _tabCtrl = TabController(length: 2, vsync: this, initialIndex: widget.initialTabIndex.clamp(0, 1))..addListener(() { if (mounted) setState(() {}); });
    _load(remote: true);
    _liveTimer = Timer.periodic(const Duration(seconds: 4), (_) => _load(remote: false));
  }
  @override
  void dispose() {
    _liveTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _tabCtrl.dispose();
    super.dispose();
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load(remote: false);
  }

  Future<void> _load({bool remote = true}) async {
    final cfg = await ScheduledReleaseRepository.loadAdminConfig(refreshRemote: remote);
    final st = await ScheduledReleaseRepository.loadStore(cfg);
    if (!mounted) return;
    if (_loading || st.toJsonString() != _store.toJsonString()) {
      setState(() { _cfg = cfg; _store = st; _loading = false; });
    }
  }

  Future<void> _persist(ScheduledReleaseStore next, {String? resetId}) async {
    final saved = await ScheduledReleaseRepository.saveAndReschedule(next, _cfg, forceResetRuleId: resetId);
    if (mounted) setState(() => _store = saved);
  }

  static TimeOfDay _parseT(String s) { final p = s.split(':'); return TimeOfDay(hour: (int.tryParse(p[0]) ?? 8).clamp(0, 23), minute: (p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0).clamp(0, 59)); }
  static String _fmtT(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Widget _rewardBanner(int cr, Color c) => cr <= 0 ? const SizedBox.shrink() : Container(
    margin: const EdgeInsets.only(top: 6, bottom: 6),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(color: c.withOpacity(0.1), borderRadius: BorderRadius.circular(20), border: Border.all(color: c.withOpacity(0.35))),
    child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.stars_rounded, size: 16, color: c), const SizedBox(width: 5), Flexible(child: Text('Premio rilascio completato: +$cr crediti bonus', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c)))]),
  );

  Widget _occBadge(String ruleId) {
    final key = '${ItalianHolidayCalendar.formatIsoDate(DateTime.now())}_$ruleId';
    final hit = _store.dailyOccurrences.where((o) => o.occurrenceKey == key).toList();
    if (hit.isEmpty) return const SizedBox.shrink();
    final o = hit.first;
    final isDone = o.state == 'CONSUMED' && o.completedAtEpochMs != null && o.completedAtEpochMs! > 0;
    final pDt = DateTime.fromMillisecondsSinceEpoch(o.effectiveStartEpochMs);
    final pHhMm = '${pDt.hour.toString().padLeft(2, '0')}:${pDt.minute.toString().padLeft(2, '0')}';
    final map = {
      'CONFIRMED': ('Confermata · in ascolto uscita / movimento', Colors.green.shade800),
      'PRE_NOTIFIED': ('Pre-notifica inviata · in attesa conferma', Colors.amber.shade900),
      'POSTPONED': ('Posticipata oggi alle $pHhMm', Colors.orange.shade900),
      'WINDOW_ACTIVE': ('Finestra attiva · pronta al rilascio', Colors.deepOrange.shade800),
      'WINDOW_UNCONFIRMED': ('Finestra attiva · in attesa conferma/uscita (PIN ?)', Colors.orange.shade800),
      'CONSUMED': isDone
          ? ('Rilascio completato · chiusa per oggi', Colors.green.shade800)
          : ('PIN rilascio con ETA dinamico attivato oggi', Colors.teal.shade800),
      'SKIPPED_TODAY': ('Saltata per oggi', Colors.grey.shade700),
      'EXPIRED': ('Finestra scaduta oggi', Colors.grey.shade600),
      'EXPIRED_NO_DEPARTURE': ('Scaduta senza uscita oggi', Colors.grey.shade600),
    };
    final pair = map[o.state] ?? ('Programmata oggi (pre-notifica -${_cfg.schedPreNotifyMin}m)', Colors.blue.shade800);
    return Padding(padding: const EdgeInsets.only(top: 5), child: Text(pair.$1, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: pair.$2)));
  }

  Future<int?> _resolveSlotForScheduledRule(BuildContext ctx, {int? initialSlot}) async {
    final prefs = await SharedPreferences.getInstance();
    final hasP1 = prefs.getDouble('parked_lat') != null && prefs.getDouble('parked_lon') != null;
    final p2Hidden = prefs.getBool('p2_hidden_by_privacy') ?? false;
    final hasP2 = !p2Hidden && prefs.getDouble('parked_lat_p2') != null && prefs.getDouble('parked_lon_p2') != null;

    if (!hasP1 && hasP2) return 2;
    if (!(hasP1 && hasP2)) return initialSlot == 2 ? 2 : 1;

    final p1Raw = (prefs.getString('car_p1_label') ?? 'Auto P1').trim();
    final p2Raw = (prefs.getString('car_p2_label') ?? 'Auto P2').trim();
    final p1Label = p1Raw.isEmpty ? 'Auto P1' : p1Raw;
    final p2Label = p2Raw.isEmpty ? 'Auto P2' : p2Raw;

    if (!ctx.mounted) return initialSlot == 2 ? 2 : 1;
    return showDialog<int>(
      context: ctx,
      builder: (dCtx) => AlertDialog(
        title: const Text('Quale auto vuoi rilasciare?'),
        content: const Text('Nella macrogeofence risultano registrati sia P1 che P2. Seleziona lo slot per questa finestra programmata.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dCtx, 1), child: Text('P1 · $p1Label')),
          ElevatedButton(onPressed: () => Navigator.pop(dCtx, 2), child: Text('P2 · $p2Label')),
        ],
      ),
    );
  }

  Future<void> _editToday({TodayRule? ex}) async {
    final def = DateTime.now().add(const Duration(minutes: 20));
    var sel = ex != null ? _parseT(ex.startTime) : TimeOfDay(hour: def.hour, minute: def.minute);
    final ctrl = TextEditingController(text: ex?.label ?? '');
    String? err;
    await showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
      final hhMm = _fmtT(sel), endS = ScheduledReleaseStore.formatWindowEnd(hhMm, _cfg.finRilascioMin);
      return Padding(
        padding: EdgeInsets.fromLTRB(18, 16, 18, MediaQuery.of(ctx).viewInsets.bottom + 18),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(ex == null ? _cfg.labelSchedToday : 'Modifica finestra di oggi', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          _rewardBanner(_cfg.rewardSchedToday, Colors.deepOrange.shade800),
          ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.access_time_filled, color: Colors.deepOrange), title: Text('Fascia attiva: $hhMm – $endS', style: const TextStyle(fontWeight: FontWeight.bold)), subtitle: Text('Durata ${_cfg.finRilascioMin} min · tocca per cambiare ora'), trailing: const Icon(Icons.edit), onTap: () async { final p = await showTimePicker(context: ctx, initialTime: sel); if (p != null) setS(() { sel = p; err = null; }); }),
          if (err != null) Text(err!, style: TextStyle(color: Colors.red.shade700, fontSize: 12.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          TextField(controller: ctrl, maxLength: 24, decoration: const InputDecoration(labelText: 'Nome opzionale (es. Calcetto, Rientro)', border: OutlineInputBorder(), isDense: true)),
          const SizedBox(height: 8),
          SizedBox(width: double.infinity, child: ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: Colors.deepOrange, foregroundColor: Colors.white), onPressed: () async {
            final now = DateTime.now(), iso = ItalianHolidayCalendar.formatIsoDate(now);
            if (!ScheduledReleaseStore.computeStartDateTime(iso, hhMm).isAfter(now)) { setS(() => err = 'Scegli un orario successivo alle ${_fmtT(TimeOfDay.fromDateTime(now))}.'); return; }
            final chosenSlot = await _resolveSlotForScheduledRule(ctx, initialSlot: ex?.vehicleSlot ?? 1);
            if (chosenSlot == null) return;
            final r = TodayRule(id: ex?.id ?? ScheduledReleaseRepository.generateRuleId('td'), enabled: true, validForDate: iso, label: ctrl.text.trim(), startTime: hhMm, createdAtEpochMs: now.millisecondsSinceEpoch, vehicleSlot: chosenSlot);
            if (ctx.mounted) Navigator.pop(ctx);
            await _persist(ScheduledReleaseStore(updatedAtEpochMs: now.millisecondsSinceEpoch, todayRules: [..._store.todayRules.where((x) => x.id != r.id), r], recurringRules: _store.recurringRules, dailyOccurrences: _store.dailyOccurrences), resetId: r.id);
          }, child: const Text('Salva finestra di oggi'))),
        ]),
      );
    }));
  }

  Future<void> _editRecurring({RecurringRule? ex}) async {
    var sel = ex != null ? _parseT(ex.startTime) : const TimeOfDay(hour: 8, minute: 0);
    final ctrl = TextEditingController(text: ex?.label ?? '');
    var days = ex != null ? ex.daysOfWeek.toSet() : {1, 2, 3, 4, 5};
    var pol = ex?.dayTypePolicy ?? 'WORKDAYS_NON_HOLIDAY';
    String? err;
    const dNames = {1: 'Lun', 2: 'Mar', 3: 'Mer', 4: 'Gio', 5: 'Ven', 6: 'Sab', 7: 'Dom'};
    await showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
      final hhMm = _fmtT(sel), endS = ScheduledReleaseStore.formatWindowEnd(hhMm, _cfg.finRilascioMin);
      return Padding(
        padding: EdgeInsets.fromLTRB(18, 16, 18, MediaQuery.of(ctx).viewInsets.bottom + 18),
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(ex == null ? _cfg.labelSchedRecurring : 'Modifica regola ricorrente', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          _rewardBanner(_cfg.rewardSchedRecurring, Colors.indigo.shade700),
          ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.repeat_rounded, color: Colors.indigo), title: Text('Fascia attiva: $hhMm – $endS', style: const TextStyle(fontWeight: FontWeight.bold)), subtitle: Text('Finestra ${_cfg.finRilascioMin}m · pre-notifica -${_cfg.schedPreNotifyMin}m'), trailing: const Icon(Icons.edit), onTap: () async { final p = await showTimePicker(context: ctx, initialTime: sel); if (p != null) setS(() => sel = p); }),
          TextField(controller: ctrl, maxLength: 24, decoration: const InputDecoration(labelText: 'Nome opzionale (es. Lavoro, Palestra)', border: OutlineInputBorder(), isDense: true)),
          Wrap(spacing: 6, children: [
            ActionChip(label: const Text('Lun–Ven', style: TextStyle(fontSize: 11.5)), onPressed: () => setS(() => days = {1,2,3,4,5})),
            ActionChip(label: const Text('Weekend', style: TextStyle(fontSize: 11.5)), onPressed: () => setS(() => days = {6,7})),
            ActionChip(label: const Text('Tutti', style: TextStyle(fontSize: 11.5)), onPressed: () => setS(() => days = {1,2,3,4,5,6,7})),
          ]),
          Wrap(spacing: 5, children: dNames.entries.map((e) => FilterChip(label: Text(e.value), selected: days.contains(e.key), onSelected: (v) => setS(() => v ? days.add(e.key) : days.remove(e.key)))).toList()),
          if (err != null) Text(err!, style: TextStyle(color: Colors.red.shade700, fontSize: 12.5)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, children: [
            ChoiceChip(label: const Text('Giorni scelti', style: TextStyle(fontSize: 12)), selected: pol == 'SELECTED_DAYS_ALL', onSelected: (_) => setS(() => pol = 'SELECTED_DAYS_ALL')),
            ChoiceChip(label: const Text('Escludi festivi IT', style: TextStyle(fontSize: 12)), selected: pol == 'WORKDAYS_NON_HOLIDAY', onSelected: (_) => setS(() => pol = 'WORKDAYS_NON_HOLIDAY')),
            ChoiceChip(label: const Text('Solo festivi/Dom', style: TextStyle(fontSize: 12)), selected: pol == 'HOLIDAYS_ONLY', onSelected: (_) => setS(() => pol = 'HOLIDAYS_ONLY')),
          ]),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, child: ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo, foregroundColor: Colors.white), onPressed: () async {
            if (days.isEmpty) { setS(() => err = 'Seleziona almeno un giorno.'); return; }
            final nowMs = DateTime.now().millisecondsSinceEpoch;
            final chosenSlot = await _resolveSlotForScheduledRule(ctx, initialSlot: ex?.vehicleSlot ?? 1);
            if (chosenSlot == null) return;
            final r = RecurringRule(id: ex?.id ?? ScheduledReleaseRepository.generateRuleId('rc'), enabled: ex?.enabled ?? true, label: ctrl.text.trim(), startTime: hhMm, daysOfWeek: days.toList()..sort(), dayTypePolicy: pol, createdAtEpochMs: ex?.createdAtEpochMs ?? nowMs, vehicleSlot: chosenSlot);
            if (ctx.mounted) Navigator.pop(ctx);
            await _persist(ScheduledReleaseStore(updatedAtEpochMs: nowMs, todayRules: _store.todayRules, recurringRules: [..._store.recurringRules.where((x) => x.id != r.id), r], dailyOccurrences: _store.dailyOccurrences), resetId: r.id);
          }, child: const Text('Salva regola ricorrente'))),
        ])),
      );
    }));
  }

  @override
  Widget build(BuildContext context) {
    final todayIso = ItalianHolidayCalendar.formatIsoDate(DateTime.now());
    final tRules = _store.todayRules.where((r) => r.validForDate == todayIso).toList();
    final rRules = _store.recurringRules;
    const dNames = {1: 'Lun', 2: 'Mar', 3: 'Mer', 4: 'Gio', 5: 'Ven', 6: 'Sab', 7: 'Dom'};
    final isToday = _tabCtrl.index == 0;
    return Scaffold(
      appBar: AppBar(title: Text(_cfg.labelSchedMain), bottom: TabBar(controller: _tabCtrl, tabs: [
        Tab(icon: const Icon(Icons.today_rounded), text: _cfg.rewardSchedToday > 0 ? '${_cfg.labelSchedToday} (+${_cfg.rewardSchedToday})' : _cfg.labelSchedToday),
        Tab(icon: const Icon(Icons.event_repeat_rounded), text: _cfg.rewardSchedRecurring > 0 ? '${_cfg.labelSchedRecurring} (+${_cfg.rewardSchedRecurring})' : _cfg.labelSchedRecurring),
      ])),
      body: _loading ? const Center(child: CircularProgressIndicator()) : TabBarView(controller: _tabCtrl, children: [
        ListView(padding: const EdgeInsets.fromLTRB(14, 12, 14, 88), children: [
          _rewardBanner(_cfg.rewardSchedToday, Colors.deepOrange.shade800),
          if (tRules.isEmpty) Padding(padding: const EdgeInsets.only(top: 40), child: Center(child: Text('Nessuna finestra per oggi (${_cfg.finRilascioMin}m · raggio ${_cfg.rGeofenceRilascioProgrammatoM}m)', textAlign: TextAlign.center))),
          ...tRules.map((r) => Card(child: ListTile(
            title: Row(children: [_slotBadge(r.vehicleSlot), Flexible(child: Text('${r.startTime} – ${ScheduledReleaseStore.formatWindowEnd(r.startTime, _cfg.finRilascioMin)}${r.label.isNotEmpty ? ' · ${r.label}' : ''}', style: const TextStyle(fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis))]),
            subtitle: _occBadge(r.id),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Switch(value: r.enabled, onChanged: (v) => _persist(ScheduledReleaseStore(updatedAtEpochMs: DateTime.now().millisecondsSinceEpoch, todayRules: _store.todayRules.map((x) => x.id == r.id ? x.copyWith(enabled: v) : x).toList(), recurringRules: rRules, dailyOccurrences: _store.dailyOccurrences))),
              IconButton(icon: const Icon(Icons.edit_outlined), onPressed: () => _editToday(ex: r)),
              IconButton(icon: Icon(Icons.delete_outline, color: Colors.red.shade700), onPressed: () => _persist(ScheduledReleaseStore(updatedAtEpochMs: DateTime.now().millisecondsSinceEpoch, todayRules: _store.todayRules.where((x) => x.id != r.id).toList(), recurringRules: rRules, dailyOccurrences: _store.dailyOccurrences))),
            ]),
          ))),
        ]),
        ListView(padding: const EdgeInsets.fromLTRB(14, 12, 14, 88), children: [
          _rewardBanner(_cfg.rewardSchedRecurring, Colors.indigo.shade700),
          if (rRules.isEmpty) const Padding(padding: EdgeInsets.only(top: 40), child: Center(child: Text('Nessuna regola ricorrente registrata', textAlign: TextAlign.center))),
          ...rRules.map((r) => Card(child: ListTile(
            title: Row(children: [_slotBadge(r.vehicleSlot), Flexible(child: Text('${r.startTime} – ${ScheduledReleaseStore.formatWindowEnd(r.startTime, _cfg.finRilascioMin)}${r.label.isNotEmpty ? ' · ${r.label}' : ''}', style: const TextStyle(fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis))]),
            subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(r.daysOfWeek.map((d) => dNames[d] ?? '').join(', '), style: const TextStyle(fontSize: 12)), _occBadge(r.id)]),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Switch(value: r.enabled, onChanged: (v) => _persist(ScheduledReleaseStore(updatedAtEpochMs: DateTime.now().millisecondsSinceEpoch, todayRules: _store.todayRules, recurringRules: rRules.map((x) => x.id == r.id ? x.copyWith(enabled: v) : x).toList(), dailyOccurrences: _store.dailyOccurrences))),
              IconButton(icon: const Icon(Icons.edit_outlined), onPressed: () => _editRecurring(ex: r)),
              IconButton(icon: Icon(Icons.delete_outline, color: Colors.red.shade700), onPressed: () => _persist(ScheduledReleaseStore(updatedAtEpochMs: DateTime.now().millisecondsSinceEpoch, todayRules: _store.todayRules, recurringRules: rRules.where((x) => x.id != r.id).toList(), dailyOccurrences: _store.dailyOccurrences))),
            ]),
          ))),
        ]),
      ]),
      floatingActionButton: FloatingActionButton.extended(backgroundColor: isToday ? Colors.deepOrange : Colors.indigo, foregroundColor: Colors.white, icon: const Icon(Icons.add), label: Text(isToday ? 'Aggiungi oggi' : 'Nuova ricorrenza'), onPressed: () => isToday ? _editToday() : _editRecurring()),
    );
  }
}
