import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'user_identity.dart';

class CreditsScreen extends StatefulWidget {
  final int initialBalance;
  final bool isBetaTester;
  final String backendBaseUrl;

  const CreditsScreen({
    super.key,
    required this.initialBalance,
    this.isBetaTester = false,
    this.backendBaseUrl = 'https://parknow-api.onrender.com',
  });

  @override
  State<CreditsScreen> createState() => _CreditsScreenState();
}

class _CreditsScreenState extends State<CreditsScreen> {
  final String _userId = UserIdentity.currentUserId;
  late int _balance;
  late bool _isBetaTester;
  bool _isLoading = true;
  String? _error;
  Map<String, dynamic>? _summary;

  @override
  void initState() {
    super.initState();
    _balance = widget.initialBalance;
    _isBetaTester = widget.isBetaTester;
    _loadSummary();
  }

  Future<Map<String, dynamic>?> _fetchSummary() async {
    final uri = Uri.parse(
      '${widget.backendBaseUrl}/api/user/credits/summary?userId=${Uri.encodeComponent(_userId)}',
    );
    final res = await http
        .get(uri, headers: {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      throw Exception('HTTP ${res.statusCode}');
    }
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<void> _loadSummary() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }
    try {
      final data = await _fetchSummary();
      if (data == null) return;
      final remoteBal = (data['creditsBalance'] as num?)?.toInt();
      final remoteBeta = data['isBetaTester'] == true;
      if (remoteBal != null) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt('credits_balance', remoteBal);
      }
      if (!mounted) return;
      setState(() {
        _summary = data;
        if (remoteBal != null) _balance = remoteBal;
        _isBetaTester = remoteBeta;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = 'Impossibile aggiornare i dati crediti dal server.';
      });
    }
  }

  int get _historyCount {
    final list = _summary?['history24h'];
    return list is List ? list.length : 0;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Crediti'),
        backgroundColor: Colors.indigo,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Aggiorna',
            onPressed: _loadSummary,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadSummary,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              color: Colors.indigo.shade50,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 26,
                      backgroundColor: Colors.indigo.shade100,
                      child: Icon(
                        Icons.account_balance_wallet,
                        color: Colors.indigo.shade800,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Saldo disponibile',
                            style: TextStyle(color: Colors.indigo.shade900, fontSize: 13),
                          ),
                          Text(
                            '$_balance crediti',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                              color: Colors.indigo.shade900,
                            ),
                          ),
                          if (_isBetaTester)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'Account Beta Tester • Costi esenti (penali escluse)',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.amber.shade900,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_isLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.orange.shade200),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.wifi_off, size: 18, color: Colors.orange.shade900),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _error!,
                          style: TextStyle(fontSize: 12, color: Colors.orange.shade900),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 16),
            _SubCardTile(
              icon: Icons.list_alt,
              iconColor: Colors.green.shade700,
              iconBg: Colors.green.shade50,
              title: 'Criteri di accredito/addebito',
              subtitle: 'Riepilogo di tutti i premi, costi, canoni e penali previsti',
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CreditCriteriaScreen(
                      initialSummary: _summary,
                      fetchSummary: _fetchSummary,
                      isBetaTester: _isBetaTester,
                    ),
                  ),
                );
                _loadSummary();
              },
            ),
            const SizedBox(height: 10),
            _SubCardTile(
              icon: Icons.history,
              iconColor: Colors.blue.shade700,
              iconBg: Colors.blue.shade50,
              title: 'Storico crediti (ultime 24h)',
              subtitle: _isLoading && _summary == null
                  ? 'Caricamento movimenti recenti...'
                  : '$_historyCount moviment${_historyCount == 1 ? 'o' : 'i'} nelle ultime 24 ore',
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CreditHistory24hScreen(
                      initialSummary: _summary,
                      fetchSummary: _fetchSummary,
                    ),
                  ),
                );
                _loadSummary();
              },
            ),
            const SizedBox(height: 10),
            _SubCardTile(
              icon: Icons.credit_card,
              iconColor: Colors.purple.shade700,
              iconBg: Colors.purple.shade50,
              title: 'Ricarica crediti e Abbonamenti',
              subtitle: 'Sezione in fase di sviluppo',
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const CreditTopUpPlaceholderScreen(),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _SubCardTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _SubCardTile({
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 1,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        leading: CircleAvatar(
          backgroundColor: iconBg,
          child: Icon(icon, color: iconColor),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(subtitle),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 1. CRITERI DI ACCREDITO / ADDEBITO
// ---------------------------------------------------------------------------
class CreditCriteriaScreen extends StatefulWidget {
  final Map<String, dynamic>? initialSummary;
  final Future<Map<String, dynamic>?> Function() fetchSummary;
  final bool isBetaTester;

  const CreditCriteriaScreen({
    super.key,
    required this.initialSummary,
    required this.fetchSummary,
    required this.isBetaTester,
  });

  @override
  State<CreditCriteriaScreen> createState() => _CreditCriteriaScreenState();
}

class _CreditCriteriaScreenState extends State<CreditCriteriaScreen> {
  Map<String, dynamic>? _summary;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _summary = widget.initialSummary;
    if (_summary == null) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.fetchSummary();
      if (!mounted) return;
      setState(() {
        _summary = data;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Errore durante il caricamento dei criteri aggiornati.';
      });
    }
  }

  int _val(Map<String, dynamic> c, String key, int fallback) {
    final v = c[key];
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? fallback;
  }

  @override
  Widget build(BuildContext context) {
    final criteria = (_summary?['criteria'] as Map<String, dynamic>?) ?? const {};
    final hasLive = criteria.isNotEmpty;
    final isBeta = _summary != null ? (_summary!['isBetaTester'] == true) : widget.isBetaTester;

    final initialCredits = _val(criteria, 'initial_credits', 50);
    final rewardRelease = _val(criteria, 'reward_release', 1);
    final rewardBooking = _val(criteria, 'reward_booking', 10);
    final rewardSchedToday = _val(criteria, 'reward_sched_today', 0);
    final rewardSchedRec = _val(criteria, 'reward_sched_recurring', 0);
    final sosEnabled = _val(criteria, 'sos_enabled', 1) == 1;
    final sosReward = _val(criteria, 'sos_response_reward_credits', 3);

    final feeSearch = _val(criteria, 'fee_search', 5);
    final sosCost = _val(criteria, 'sos_request_cost_credits', 2);
    final feeP1 = _val(criteria, 'monthly_credits_primary_car', 0);
    final feeP2 = _val(criteria, 'monthly_credits_secondary_car', 10);

    final penFalse = _val(criteria, 'penalty_false_release', 15);
    final penWrongCar = _val(criteria, 'p_errata_auto', 10);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Criteri di accredito/addebito'),
        backgroundColor: Colors.indigo,
        foregroundColor: Colors.white,
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _refresh),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            if (_loading) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(_error!, style: TextStyle(color: Colors.red.shade700)),
              ),
            if (!hasLive && !_loading)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    'Valori indicativi: trascina verso il basso per ricaricare i parametri aggiornati dal server.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ),
            if (isBeta)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.amber.shade300),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.science, color: Colors.amber.shade900),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Il tuo account è Beta Tester: i costi e i canoni sono esenti. Le penali anti-frode restano attive.',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            _sectionHeader('Accrediti e Premi', Icons.add_circle_outline, Colors.green.shade800),
            _criteriaCard(
              title: 'Benvenuto nuovo profilo',
              desc: 'Saldo iniziale accreditato una sola volta alla creazione dell\'account.',
              badge: '+$initialCredits cr',
              badgeBg: Colors.green.shade50,
              badgeFg: Colors.green.shade800,
              icon: Icons.card_giftcard,
            ),
            _criteriaCard(
              title: 'Rilascio stallo completato (base)',
              desc: 'Accreditato quando lo stallo passa effettivamente allo stato libero (FREE).',
              badge: rewardRelease > 0 ? '+$rewardRelease cr' : '0 cr',
              badgeBg: Colors.green.shade50,
              badgeFg: Colors.green.shade800,
              icon: Icons.local_parking,
            ),
            _criteriaCard(
              title: 'Premio prenotazione stallo',
              desc: 'Accreditato in aggiunta solo se un altro utente prenota lo stallo. Se era in uscita (LEAVING_SOON), matura solo a rilascio effettivo completato.',
              badge: rewardBooking > 0 ? '+$rewardBooking cr' : 'Disattivo',
              badgeBg: rewardBooking > 0 ? Colors.green.shade50 : Colors.grey.shade200,
              badgeFg: rewardBooking > 0 ? Colors.green.shade800 : Colors.grey.shade700,
              icon: Icons.check_circle_outline,
            ),
            _criteriaCard(
              title: 'Bonus rilascio programmato (Oggi)',
              desc: 'Bonus aggiuntivo previsto al completamento di un rilascio programmato singolo.',
              badge: rewardSchedToday > 0 ? '+$rewardSchedToday cr' : 'Disattivo (0 cr)',
              badgeBg: rewardSchedToday > 0 ? Colors.green.shade50 : Colors.grey.shade200,
              badgeFg: rewardSchedToday > 0 ? Colors.green.shade800 : Colors.grey.shade700,
              icon: Icons.today,
            ),
            _criteriaCard(
              title: 'Bonus rilascio programmato (Ricorrente)',
              desc: 'Bonus aggiuntivo previsto al completamento di un rilascio programmato ricorrente.',
              badge: rewardSchedRec > 0 ? '+$rewardSchedRec cr' : 'Disattivo (0 cr)',
              badgeBg: rewardSchedRec > 0 ? Colors.green.shade50 : Colors.grey.shade200,
              badgeFg: rewardSchedRec > 0 ? Colors.green.shade800 : Colors.grey.shade700,
              icon: Icons.repeat,
            ),
            _criteriaCard(
              title: 'Premio risposta SOS Parcheggio',
              desc: 'Accreditato a chi risponde a un SOS indicando l\'uscita, al completamento effettivo del rilascio.',
              badge: (sosEnabled && sosReward > 0) ? '+$sosReward cr' : 'Disattivo',
              badgeBg: (sosEnabled && sosReward > 0) ? Colors.green.shade50 : Colors.grey.shade200,
              badgeFg: (sosEnabled && sosReward > 0) ? Colors.green.shade800 : Colors.grey.shade700,
              icon: Icons.notifications_active_outlined,
            ),
            const SizedBox(height: 16),
            _sectionHeader('Costi e Canoni (esenti Beta Tester)', Icons.remove_circle_outline, Colors.blue.shade800),
            _criteriaCard(
              title: 'Ricerca / Prenotazione stallo',
              desc: 'Scalato quando confermi la prenotazione di un parcheggio libero o in liberazione.',
              badge: feeSearch > 0 ? '-$feeSearch cr' : 'Gratis',
              badgeBg: Colors.blue.shade50,
              badgeFg: Colors.blue.shade900,
              icon: Icons.search,
            ),
            _criteriaCard(
              title: 'Richiesta SOS Parcheggio',
              desc: 'Scalato quando invii una richiesta SOS per cercare stalli in zona.',
              badge: (sosEnabled && sosCost > 0) ? '-$sosCost cr' : 'Disattivo / Gratis',
              badgeBg: (sosEnabled && sosCost > 0) ? Colors.blue.shade50 : Colors.grey.shade200,
              badgeFg: (sosEnabled && sosCost > 0) ? Colors.blue.shade900 : Colors.grey.shade700,
              icon: Icons.campaign_outlined,
            ),
            _criteriaCard(
              title: 'Canone mensile Auto Principale (P1)',
              desc: 'Eventuale addebito ricorrente ogni 30 giorni per il mantenimento dell\'auto principale.',
              badge: feeP1 > 0 ? '-$feeP1 cr/mese' : 'Gratis',
              badgeBg: feeP1 > 0 ? Colors.blue.shade50 : Colors.green.shade50,
              badgeFg: feeP1 > 0 ? Colors.blue.shade900 : Colors.green.shade800,
              icon: Icons.directions_car,
            ),
            _criteriaCard(
              title: 'Canone mensile Auto Secondaria (P2)',
              desc: 'Addebito ricorrente ogni 30 giorni a carico dell\'utente ospite dopo l\'approvazione della 2ª auto.',
              badge: feeP2 > 0 ? '-$feeP2 cr/mese' : 'Gratis',
              badgeBg: feeP2 > 0 ? Colors.blue.shade50 : Colors.green.shade50,
              badgeFg: feeP2 > 0 ? Colors.blue.shade900 : Colors.green.shade800,
              icon: Icons.group_outlined,
            ),
            const SizedBox(height: 16),
            _sectionHeader('Penali Anti-frode', Icons.warning_amber_rounded, Colors.red.shade800),
            _criteriaCard(
              title: 'Falso rilascio / scadenza verifica',
              desc: 'Applicata se un rilascio confermato scade senza che l\'auto lasci effettivamente lo stallo.',
              badge: '-$penFalse cr',
              badgeBg: Colors.red.shade50,
              badgeFg: Colors.red.shade800,
              icon: Icons.timer_off_outlined,
            ),
            _criteriaCard(
              title: 'Annullamento rilascio già prenotato',
              desc: 'Applicata se annulli un rilascio quando un altro utente ha già prenotato lo stallo.',
              badge: '-$penFalse cr',
              badgeBg: Colors.red.shade50,
              badgeFg: Colors.red.shade800,
              icon: Icons.cancel_outlined,
            ),
            _criteriaCard(
              title: 'Partenza con auto diversa',
              desc: 'Applicata se annunci l\'uscita con un\'auto (es. P1) ma lasci il parcheggio con l\'altra (P2).',
              badge: '-$penWrongCar cr',
              badgeBg: Colors.red.shade50,
              badgeFg: Colors.red.shade800,
              icon: Icons.swap_horiz,
            ),
            _criteriaCard(
              title: 'Promessa SOS non mantenuta',
              desc: 'Applicata se dichiari un\'uscita in risposta a un SOS e lo stallo non viene liberato nei tempi previsti.',
              badge: '-$penFalse cr',
              badgeBg: Colors.red.shade50,
              badgeFg: Colors.red.shade800,
              icon: Icons.warning_amber_rounded,
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Regole di validità', style: TextStyle(fontWeight: FontWeight.bold)),
                  SizedBox(height: 4),
                  Text('• Nessun premio prenotazione per auto-prenotazioni o veicoli condivisi in famiglia.', style: TextStyle(fontSize: 12)),
                  SizedBox(height: 2),
                  Text('• Il premio prenotazione viene erogato una sola volta per singolo stallo.', style: TextStyle(fontSize: 12)),
                  SizedBox(height: 2),
                  Text('• I valori mostrati riflettono in tempo reale la configurazione attiva.', style: TextStyle(fontSize: 12)),
                ],
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(String title, IconData icon, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(icon, size: 19, color: color),
          const SizedBox(width: 6),
          Text(
            title,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: color),
          ),
        ],
      ),
    );
  }

  Widget _criteriaCard({
    required String title,
    required String desc,
    required String badge,
    required Color badgeBg,
    required Color badgeFg,
    required IconData icon,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 22, color: Colors.black54),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 3),
                  Text(desc, style: const TextStyle(fontSize: 12, color: Colors.black54)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                badge,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: badgeFg),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 2. STORICO CREDITI (ULTIME 24H)
// ---------------------------------------------------------------------------
class CreditHistory24hScreen extends StatefulWidget {
  final Map<String, dynamic>? initialSummary;
  final Future<Map<String, dynamic>?> Function() fetchSummary;

  const CreditHistory24hScreen({
    super.key,
    required this.initialSummary,
    required this.fetchSummary,
  });

  @override
  State<CreditHistory24hScreen> createState() => _CreditHistory24hScreenState();
}

class _CreditHistory24hScreenState extends State<CreditHistory24hScreen> {
  Map<String, dynamic>? _summary;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _summary = widget.initialSummary;
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.fetchSummary();
      if (!mounted) return;
      setState(() {
        _summary = data;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Impossibile caricare lo storico delle ultime 24 ore.';
      });
    }
  }

  String _reasonLabel(String code, String? note) {
    switch (code) {
      case 'RELEASE_REWARD':
        return 'Premio base rilascio stallo';
      case 'REWARD_BOOKING':
        return 'Premio prenotazione stallo';
      case 'REWARD_SCHED_TODAY':
        return 'Bonus rilascio programmato (Oggi)';
      case 'REWARD_SCHED_RECURRING':
        return 'Bonus rilascio programmato (Ricorrente)';
      case 'REWARD_SOS_RESPONSE':
        return 'Premio risposta SOS Parcheggio';
      case 'BOOKING_FEE':
        return 'Costo prenotazione parcheggio';
      case 'SOS_REQUEST_FEE':
        return 'Costo richiesta SOS Parcheggio';
      case 'MONTHLY_CAR_PRIMARY':
        return 'Canone mensile Auto P1';
      case 'MONTHLY_CAR_SECONDARY':
        return 'Canone mensile Auto P2';
      case 'PENALTY_FALSE_RELEASE':
        return 'Penale falso rilascio';
      case 'PENALTY_CANCEL_RESERVED':
        return 'Penale annullamento stallo prenotato';
      case 'PENALTY_WRONG_CAR':
        return 'Penale partenza con auto diversa';
      case 'PENALTY_SOS_FALSE_PROMISE':
        return 'Penale promessa SOS non mantenuta';
      default:
        if (note != null &&
            note.trim().isNotEmpty &&
            note.trim() != 'Storico transazioni precedente') {
          return note.trim();
        }
        if (code.startsWith('ADMIN')) return 'Rettifica amministratore';
        return code.isEmpty ? 'Movimento crediti' : code;
    }
  }

  String _formatTs(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt == null) return raw;
    String two(int n) => n.toString().padLeft(2, '0');
    final now = DateTime.now();
    final sameDay = dt.year == now.year && dt.month == now.month && dt.day == now.day;
    final dayLabel = sameDay ? 'Oggi' : '${two(dt.day)}/${two(dt.month)}';
    return '$dayLabel ${two(dt.hour)}:${two(dt.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final rawList = (_summary?['history24h'] as List<dynamic>?) ?? const [];
    int totalIn = 0;
    int totalOut = 0;
    for (final item in rawList) {
      if (item is Map) {
        final d = (item['delta'] as num?)?.toInt() ?? int.tryParse('${item['delta'] ?? 0}') ?? 0;
        if (d > 0) {
          totalIn += d;
        } else if (d < 0) {
          totalOut += d;
        }
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Storico crediti (24h)'),
        backgroundColor: Colors.indigo,
        foregroundColor: Colors.white,
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _refresh),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            if (_loading) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(_error!, style: TextStyle(color: Colors.red.shade700)),
              ),
            Row(
              children: [
                Expanded(
                  child: _kpiBox('Entrate 24h', '+$totalIn cr', Colors.green.shade50, Colors.green.shade800),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _kpiBox('Uscite 24h', '$totalOut cr', Colors.red.shade50, Colors.red.shade800),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (!_loading && rawList.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: Column(
                  children: [
                    Icon(Icons.history, size: 52, color: Colors.grey.shade400),
                    const SizedBox(height: 12),
                    const Text(
                      'Nessun movimento crediti nelle ultime 24 ore.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.black54),
                    ),
                  ],
                ),
              )
            else
              ...rawList.map((entry) {
                final m = entry is Map ? entry : <String, dynamic>{};
                final code = (m['reason_code'] ?? '').toString();
                final note = m['note']?.toString();
                final delta = (m['delta'] as num?)?.toInt() ?? int.tryParse('${m['delta'] ?? 0}') ?? 0;
                final balAfter = (m['balance_after'] as num?)?.toInt();
                final ts = _formatTs(m['created_at']?.toString());
                final isPos = delta >= 0;
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: isPos ? Colors.green.shade50 : Colors.red.shade50,
                      child: Icon(
                        isPos ? Icons.arrow_downward : Icons.arrow_upward,
                        color: isPos ? Colors.green.shade800 : Colors.red.shade800,
                      ),
                    ),
                    title: Text(
                      _reasonLabel(code, note),
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    subtitle: Text(
                      [
                        if (ts.isNotEmpty) ts,
                        if (balAfter != null) 'Saldo: $balAfter cr',
                      ].join(' • '),
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: Text(
                      '${delta > 0 ? '+' : ''}$delta cr',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                        color: isPos ? Colors.green.shade800 : Colors.red.shade800,
                      ),
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _kpiBox(String label, String value, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: fg)),
          const SizedBox(height: 2),
          Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: fg)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 3. RICARICA CREDITI E ABBONAMENTI (SCHEDA VUOTA DA SVILUPPARE)
// ---------------------------------------------------------------------------
class CreditTopUpPlaceholderScreen extends StatelessWidget {
  const CreditTopUpPlaceholderScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ricarica crediti e Abbonamenti'),
        backgroundColor: Colors.indigo,
        foregroundColor: Colors.white,
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.credit_card, size: 64, color: Colors.indigo.shade200),
              const SizedBox(height: 16),
              const Text(
                'Sezione in sviluppo',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'Questa scheda è predisposta per la futura gestione di ricariche crediti e abbonamenti.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.black54),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
