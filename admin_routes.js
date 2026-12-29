const fs = require('fs');
const path = require('path');

const LOCAL_ZONES_FILE = path.join(__dirname, 'service_zones.json');

const PARAM_DEFAULTS = {
  initial_credits: 50,
  fee_search: 5,
  search_fee: 5,
  reward_release: 10,
  release_reward: 10,
  reward_booking: 10,
  penalty_false_release: 15,
  cancellation_penalty: 15,
  monthly_credits_primary_car: 0,
  monthly_credits_secondary_car: 10,
  p_errata_auto: 10,
  self_booking_block_enabled: 1,
  geofence_enabled: 0,
  search_radius_meters: 500,
  release_delta_minutes: 5,
  free_spot_ttl_minutes: 15,
  n_passi: 50,
  t0_passi_sec: 30,
  geofence_radius_m: 100,
  delta_gps_m: 150,
  t_grazia_min: 5,
  auto_release_delay_s: 60,
  t_countdown_sec: 30,
  dt_countdown_min: 5,
  d_sgancio_m: 80,
  k_retro_proiezione_parcheggio: 1.0,
  r_prossimita_stallo_m: 30,
  t_imbarco_auto_sec: 180,
  v_min_ripartenza_kmh: 10.0,
  n_misure_ripartenza: 3,
  d_min_ripartenza_m: 25,
  t_stallo_libero_sec: 60,
  t_stallo_forselibero_sec: 120,
  fin_rilascio_min: 30,
  r_geofence_rilascioprogrammato_m: 1000,
  sched_pre_notify_min: 15,
  sched_postpone_step_min: 15,
  sched_max_eta_cancel_min: 20,
  sched_eta_alert_delta_min: 4,
  reward_sched_today: 5,
  reward_sched_recurring: 5,
  sos_enabled: 1,
  sos_request_cost_credits: 2,
  sos_response_reward_credits: 3,
  sos_ttl_minutes: 5,
  sos_cooldown_minutes: 10,
};

function haversineKm(lat1, lon1, lat2, lon2) {
  const toRad = (v) => (v * Math.PI) / 180;
  const R = 6371;
  const dLat = toRad(lat2 - lat1);
  const dLon = toRad(lon2 - lon1);
  const a =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLon / 2) ** 2;
  return R * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

module.exports = function registerAdminRoutes(app, { useSupabase, supabase, db, getSystemSettings }) {
  const getAdminPin = () => String(process.env.ADMIN_PIN || '2026').trim();

  async function loadZones() {
    if (useSupabase) {
      try {
        const { data } = await supabase
          .from('users')
          .select('car_model')
          .eq('external_user_id', '__SYSTEM_ADMIN_ZONES__')
          .maybeSingle();
        if (data && data.car_model) {
          const parsed = JSON.parse(data.car_model);
          if (Array.isArray(parsed)) return parsed;
        }
      } catch (_) {}
    }
    try {
      if (fs.existsSync(LOCAL_ZONES_FILE)) {
        const parsed = JSON.parse(fs.readFileSync(LOCAL_ZONES_FILE, 'utf8'));
        if (Array.isArray(parsed)) return parsed;
      }
    } catch (_) {}
    return [];
  }

  async function saveZones(zones) {
    const clean = (Array.isArray(zones) ? zones : [])
      .map((z, idx) => ({
        id: String(z.id || `zone_${Date.now()}_${idx}`),
        name: String(z.name || `Zona ${idx + 1}`).trim(),
        lat: Number(z.lat),
        lon: Number(z.lon),
        radius_km: Math.max(0.1, Number(z.radius_km || 1.5)),
        active: Boolean(z.active),
      }))
      .filter((z) => Number.isFinite(z.lat) && Number.isFinite(z.lon));

    try {
      fs.writeFileSync(LOCAL_ZONES_FILE, JSON.stringify(clean, null, 2), 'utf8');
    } catch (_) {}

    if (useSupabase) {
      await supabase.from('users').upsert(
        {
          external_user_id: '__SYSTEM_ADMIN_ZONES__',
          car_brand: 'SYSTEM_CONFIG',
          car_model: JSON.stringify(clean),
        },
        { onConflict: 'external_user_id' }
      );
    }
    return clean;
  }

  async function getFullConfig() {
    const raw = await getSystemSettings();
    const params = { ...PARAM_DEFAULTS, ...raw };
    if (raw.fee_search !== undefined) { params.fee_search = Number(raw.fee_search); params.search_fee = Number(raw.fee_search); }
    if (raw.reward_release !== undefined) { params.reward_release = Number(raw.reward_release); params.release_reward = Number(raw.reward_release); }
    if (raw.penalty_false_release !== undefined) { params.penalty_false_release = Number(raw.penalty_false_release); params.cancellation_penalty = Number(raw.penalty_false_release); }
    const zones = await loadZones();
    return { params, zones };
  }

  async function isPointAllowed(lat, lon) {
    const cfg = await getFullConfig();
    if (Number(cfg.params.geofence_enabled) !== 1) return { allowed: true, zones: cfg.zones };
    const activeZones = cfg.zones.filter((z) => z.active);
    if (activeZones.length === 0) return { allowed: false, zones: [] };
    const inside = activeZones.some((z) => haversineKm(lat, lon, z.lat, z.lon) <= z.radius_km);
    return { allowed: inside, zones: activeZones };
  }

  app.locals.adminConfig = { getFullConfig, isPointAllowed };

  function requirePin(req, res, next) {
    const pin = String(req.headers['x-admin-pin'] || req.body?.pin || '').trim();
    if (!pin || pin !== getAdminPin()) {
      return res.status(401).json({ error: 'PIN Amministratore non valido' });
    }
    next();
  }

  // Controllo geografico automatico sulle rotte operative parcheggio
  app.use('/api/parking', async (req, res, next) => {
    try {
      const src = { ...(req.query || {}), ...(req.body || {}) };
      const lat = Number(src.lat ?? src.latitude);
      const lon = Number(src.lon ?? src.longitude);
      if (Number.isFinite(lat) && Number.isFinite(lon)) {
        const check = await isPointAllowed(lat, lon);
        if (!check.allowed) {
          return res.status(403).json({
            error: 'ParkNow! non è ancora attivo in questa zona geografica.',
            code: 'OUT_OF_SERVICE_ZONE',
            activeZones: check.zones.map((z) => ({ name: z.name, lat: z.lat, lon: z.lon, radius_km: z.radius_km })),
          });
        }
      }
      next();
    } catch (_) {
      next();
    }
  });

  app.get('/api/config/public', async (req, res) => {
    try {
      const cfg = await getFullConfig();
      res.json({
        geofence_enabled: Number(cfg.params.geofence_enabled) === 1,
        search_fee: Number(cfg.params.search_fee),
        release_reward: Number(cfg.params.release_reward),
        release_delta_minutes: Number(cfg.params.release_delta_minutes),
        search_radius_meters: Number(cfg.params.search_radius_meters),
        polling_interval_seconds: Number(cfg.params.polling_interval_seconds),
        geofence_radius_m: Number(cfg.params.geofence_radius_m || 100),
        delta_gps_m: Number(cfg.params.delta_gps_m || 150),
        activeZones: cfg.zones.filter((z) => z.active),
      });
    } catch (_) {
      res.status(500).json({ error: 'Errore lettura configurazione pubblica' });
    }
  });

  app.post('/api/admin/verify-pin', (req, res) => {
    const pin = String(req.body?.pin || '').trim();
    if (pin && pin === getAdminPin()) return res.json({ valid: true });
    return res.status(401).json({ valid: false, error: 'PIN errato' });
  });

  app.get('/api/admin/config', async (req, res) => {
    try {
      res.json(await getFullConfig());
    } catch (err) {
      res.status(500).json({ error: 'Errore lettura parametri amministratore' });
    }
  });

  app.post('/api/admin/config', requirePin, async (req, res) => {
    try {
      const { params, zones } = req.body || {};
      if (params && typeof params === 'object') {
        const merged = { ...params };
        if (merged.fee_search !== undefined) merged.search_fee = Number(merged.fee_search);
        else if (merged.search_fee !== undefined) merged.fee_search = Number(merged.search_fee);
        if (merged.reward_release !== undefined) merged.release_reward = Number(merged.reward_release);
        else if (merged.release_reward !== undefined) merged.reward_release = Number(merged.reward_release);
        if (merged.penalty_false_release !== undefined) merged.cancellation_penalty = Number(merged.penalty_false_release);
        else if (merged.cancellation_penalty !== undefined) merged.penalty_false_release = Number(merged.cancellation_penalty);
        for (const [k, v] of Object.entries(merged)) {
          const num = Number(v);
          if (!Number.isFinite(num)) continue;
          if (useSupabase) {
            await supabase
              .from('system_settings')
              .upsert({ setting_key: k, setting_value: num }, { onConflict: 'setting_key' });
          } else if (db) {
            try {
              db.prepare(
                'INSERT INTO system_settings (setting_key, setting_value) VALUES (?, ?) ON CONFLICT(setting_key) DO UPDATE SET setting_value = excluded.setting_value'
              ).run(k, num);
            } catch (_) {}
          }
        }
      }
      if (Array.isArray(zones)) {
        await saveZones(zones);
      }
      res.json({ success: true, ...(await getFullConfig()) });
    } catch (err) {
      console.error('Errore POST /api/admin/config:', err);
      res.status(500).json({ error: 'Errore salvataggio configurazione amministratore' });
    }
  });

  app.get('/admin', (req, res) => {
    res.type('html').send(`<!doctype html><html lang="it"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>ParkNow! Hub Admin</title>
<style>
body{font-family:system-ui,sans-serif;max-width:1040px;margin:20px auto;padding:0 16px;background:#f4f6f8;color:#1b2430}
.card{background:#fff;border-radius:12px;padding:18px;margin-bottom:16px;box-shadow:0 2px 8px rgba(0,0,0,.06)}
h1,h2,h3{margin-top:0;color:#1b5e20}h3{font-size:15px;margin-bottom:8px}
label{display:block;font-size:13px;font-weight:600;margin:8px 0 4px}
input[type=text],input[type=number],input[type=password],select{width:100%;padding:9px;border:1px solid #ccd3db;border-radius:8px;box-sizing:border-box}
.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(240px,1fr));gap:12px}
.kpis{display:grid;grid-template-columns:repeat(4,1fr);gap:10px;margin-bottom:12px}
.kpi{background:#f8fafc;border:1px solid #e2e8f0;border-radius:10px;padding:12px;text-align:center}
.kpi b{display:block;font-size:24px;margin-bottom:2px}
.bar{display:flex;height:12px;border-radius:8px;overflow:hidden;background:#e2e8f0;margin-bottom:14px}
.tabs{display:flex;gap:8px;margin-bottom:16px;flex-wrap:wrap}
.tab{background:#e2e8f0;color:#1e293b;border:0;padding:10px 16px;border-radius:8px;font-weight:700;cursor:pointer}
.tab.active{background:#1b5e20;color:#fff}
button{background:#1b5e20;color:#fff;border:0;padding:10px 15px;border-radius:8px;font-weight:700;cursor:pointer}
button.sec{background:#1565c0}button.warn{background:#ef6c00}button.del{background:#c62828;padding:6px 10px;font-size:12px}
button.sm{padding:6px 10px;font-size:12px}
.zone{border:1px solid #e0e6ed;padding:10px;border-radius:8px;margin-top:8px;display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap}
table{width:100%;border-collapse:collapse;font-size:13px;margin-top:8px}
th,td{border-bottom:1px solid #e2e8f0;padding:8px 6px;text-align:left;vertical-align:top}
th{background:#f8fafc;font-weight:700}
.badge{display:inline-block;padding:2px 8px;border-radius:12px;font-size:11px;font-weight:700;color:#fff}
.b-occ{background:#455a64}.b-leav{background:#ef6c00}.b-free{background:#2e7d32}.b-susp{background:#c62828}.b-beta{background:#1565c0}
.pos{color:#2e7d32;font-weight:700}.neg{color:#c62828;font-weight:700}
.mono{font-family:ui-monospace,monospace;font-size:12px;color:#475569;word-break:break-word}
textarea{width:100%;padding:9px;border:1px solid #ccd3db;border-radius:8px;box-sizing:border-box;font-family:inherit;font-size:13px}
.jump-nav{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:14px;padding:10px 12px;background:#f8fafc;border:1px solid #e2e8f0;border-radius:12px}
.jump-pill{background:#fff;color:#0f172a;border:1px solid #cbd5e1;padding:6px 11px;border-radius:999px;font-size:12px;font-weight:700;text-decoration:none;cursor:pointer}
.jump-pill:hover{background:#e2e8f0}
.sec-card{background:#fff;border:1px solid #dbe3ec;border-radius:14px;padding:18px;margin-bottom:16px;box-shadow:0 1px 3px rgba(15,23,42,0.04)}
.sec-head{display:flex;justify-content:space-between;align-items:flex-start;gap:12px;padding-bottom:10px;margin-bottom:12px;border-bottom:2px solid #e2e8f0;flex-wrap:wrap}
.sec-title{margin:0;font-size:17px;font-weight:800;color:#0f172a}
.sec-sub{margin:4px 0 0;font-size:12.5px;color:#475569;line-height:1.4}
.sec-tag{font-size:11px;font-weight:800;padding:4px 10px;border-radius:999px;text-transform:uppercase;letter-spacing:0.4px}
.sub-sec{margin:16px 0 10px;padding:6px 10px;background:#f1f5f9;border-left:4px solid #334155;border-radius:6px;font-size:13px;font-weight:800;color:#1e293b}
.param-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(310px,1fr));gap:12px}
.param-box{background:#f8fafc;border:1px solid #e2e8f0;border-radius:10px;padding:12px;display:flex;flex-direction:column;justify-content:space-between}
.param-head{display:flex;justify-content:space-between;align-items:flex-start;gap:8px;margin-bottom:6px}
.param-title{font-size:13.5px;font-weight:700;color:#0f172a}
.param-meta{font-size:11px;font-weight:700;color:#1565c0;background:#e3f2fd;padding:2px 7px;border-radius:10px;white-space:nowrap}
.param-desc{font-size:12px;line-height:1.45;color:#475569;margin:0 0 10px}
.notif-card{background:#f8fafc;border:1px solid #e2e8f0;border-radius:10px;padding:12px;margin-bottom:10px}
.sticky-save{position:sticky;bottom:12px;z-index:20;background:rgba(15,23,42,0.94);color:#fff;padding:12px 16px;border-radius:14px;display:flex;justify-content:space-between;align-items:center;gap:12px;box-shadow:0 8px 20px rgba(15,23,42,0.22);flex-wrap:wrap}
@media(max-width:640px){.kpis{grid-template-columns:repeat(2,1fr)}}
</style></head><body>
<h1>ParkNow! — Hub Amministratore Web</h1>
<div class="card" id="loginCard">
  <label>PIN Amministratore</label>
  <input id="pinInput" type="password" placeholder="Inserisci PIN (default: 2026)" onkeydown="if(event.key==='Enter')unlock()">
  <br><br><button onclick="unlock()">Accedi</button>
</div>

<div id="panel" style="display:none">
  <div class="tabs">
    <button class="tab active" id="btn_tab_users" onclick="showTab('users')">Log Utenti &amp; Crediti</button>
    <button class="tab" id="btn_tab_spots" onclick="showTab('spots')">Stalli Real-Time</button>
    <button class="tab" id="btn_tab_params" onclick="showTab('params')">Parametri &amp; Zone</button>
  </div>

  <!-- TAB 1: LOG UTENTI -->
  <div id="tab_users">
    <div class="card">
      <div style="display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap">
        <h2 style="margin:0">Utenti Registrati</h2>
        <div style="display:flex;gap:8px;flex:1;max-width:420px">
          <input id="userSearch" type="text" placeholder="Cerca per ID, email, telefono, targa..." onkeydown="if(event.key==='Enter')loadUsers()">
          <button class="sec" onclick="loadUsers()">Cerca</button>
        </div>
      </div>
      <div id="usersTableWrap" style="overflow-x:auto;margin-top:10px">Caricamento...</div>
    </div>

    <div class="card" id="userDetailCard" style="display:none">
      <div style="display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:8px">
        <h2 style="margin:0" id="udTitle">Dettaglio Utente</h2>
        <div style="display:flex;gap:8px">
          <button class="sec sm" onclick="loadUserDetail(ACTIVE_UID)">Aggiorna</button>
          <button class="del sm" onclick="deleteUserPrompt(ACTIVE_UID)">Elimina Profilo</button>
          <button class="sec sm" onclick="document.getElementById('userDetailCard').style.display='none'">Chiudi</button>
        </div>
      </div>
      <div id="udSummary" style="margin:10px 0"></div>

      <div class="grid" style="margin-top:12px">
        <div style="border:1px solid #e2e8f0;border-radius:10px;padding:12px">
          <h3>Modifica Profilo &amp; Stato</h3>
          <label>Email</label><input id="udEmail" type="text">
          <label>Telefono</label><input id="udPhone" type="text">
          <label>Livello Partecipazione</label>
          <select id="udLevel" style="width:100%;margin-bottom:8px;padding:7px;border:1px solid #cbd5e1;border-radius:6px">
            <option value="1">1 - Beginner</option>
            <option value="2">2 - Tester</option>
            <option value="3">3 - Pioneer</option>
          </select>
          <label><input type="checkbox" id="udBeta"> Beta Tester</label>
          <label><input type="checkbox" id="udSusp"> Account Sospeso</label>
          <br><button class="sec" onclick="saveUserProfile()">Salva Utente</button>
        </div>
        <div style="border:1px solid #e2e8f0;border-radius:10px;padding:12px">
          <h3>Rettifica Crediti</h3>
          <label>Importo (+/-)</label><input id="adjDelta" type="number" placeholder="Es. 20 oppure -10">
          <label>Causale</label>
          <select id="adjReason">
            <option value="ADMIN_ADJUSTMENT">ADMIN_ADJUSTMENT</option>
            <option value="BETA_BONUS">BETA_BONUS</option>
            <option value="REFUND">REFUND</option>
            <option value="PENALTY_CORRECTION">PENALTY_CORRECTION</option>
          </select>
          <label>Nota obbligatoria (min 3 car.)</label><input id="adjNote" type="text" placeholder="Motivazione rettifica">
          <br><br><button onclick="adjustUserCredits()">Applica Rettifica</button>
        </div>
      </div>

      <div style="margin-top:18px">
        <h3>Storico Ledger Crediti (<span id="ledgerCount">0</span>)</h3>
        <div id="udLedgerWrap" style="overflow-x:auto"></div>
      </div>

      <div style="margin-top:18px">
        <h3>Log Eventi &amp; Audit (<span id="auditCount">0</span>)</h3>
        <div id="udAuditWrap" style="overflow-x:auto"></div>
      </div>
    </div>
  </div>

  <!-- TAB 2: STALLI REAL-TIME -->
  <div id="tab_spots" style="display:none">
    <div class="card">
      <div style="display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:8px;margin-bottom:12px">
        <h2 style="margin:0">Stalli Real-Time</h2>
        <button class="sec sm" onclick="loadSpots()">Aggiorna ora</button>
      </div>
      <div class="kpis">
        <div class="kpi"><b id="kTotal">0</b>Totale</div>
        <div class="kpi"><b id="kOcc" style="color:#455a64">0</b>Occupati</div>
        <div class="kpi"><b id="kLeav" style="color:#ef6c00">0</b>In Rilascio</div>
        <div class="kpi"><b id="kFree" style="color:#2e7d32">0</b>Liberi</div>
      </div>
      <div class="bar" id="spotsBar"></div>
      <div id="spotsTableWrap" style="overflow-x:auto">Caricamento...</div>
    </div>
  </div>

  <!-- TAB 3: PARAMETRI & ZONE (8 SEZIONI RIORGANIZZATE) -->
  <div id="tab_params" style="display:none">
    <div class="jump-nav">
      <a class="jump-pill" href="#sec_1">1. Geofence &amp; Casa</a>
      <a class="jump-pill" href="#sec_2">2. Ripartenza &amp; In Auto</a>
      <a class="jump-pill" href="#sec_3">3. Mappa &amp; Ricerca</a>
      <a class="jump-pill" href="#sec_4">4. Rilascio Programmato</a>
      <a class="jump-pill" href="#sec_5">5. Crediti &amp; Multi-Auto</a>
      <a class="jump-pill" href="#sec_6">6. Livelli &amp; Privacy P2</a>
      <a class="jump-pill" href="#sec_7">7. Notifiche Live</a>
      <a class="jump-pill" href="#sec_8">8. Zone di Servizio</a>
    </div>

    <div id="paramsGrid"></div>

    <div class="sec-card" id="sec_8">
      <div class="sec-head">
        <div>
          <h2 class="sec-title">8. Zone Geografiche di Servizio</h2>
          <p class="sec-sub">Limita opzionalmente l’operatività di ParkNow! a specifici quartieri o comuni durante le fasi di rollout.</p>
        </div>
        <span class="sec-tag" style="background:#e0f2fe;color:#0369a1">Copertura Territoriale</span>
      </div>
      <label style="display:flex;align-items:center;gap:8px;font-weight:700;color:#0f172a;margin-bottom:10px">
        <input type="checkbox" id="geofence_enabled" style="width:18px;height:18px">
        Limita operatività del servizio SOLO alle Zone Geografiche attive nell’elenco sottostante
      </label>
      <div id="zonesList"></div>
      <hr style="border:0;border-top:1px solid #e2e8f0;margin:14px 0">
      <div class="grid">
        <div><label style="font-size:12px;font-weight:700">Nome Zona</label><input id="zName" type="text" placeholder="Es. Roma - Centro / Prati"></div>
        <div><label style="font-size:12px;font-weight:700">Raggio copertura (km)</label><input id="zRad" type="number" step="0.1" min="0.1" value="1.5"></div>
        <div><label style="font-size:12px;font-weight:700">Latitudine centro</label><input id="zLat" type="number" step="0.00001"></div>
        <div><label style="font-size:12px;font-weight:700">Longitudine centro</label><input id="zLon" type="number" step="0.00001"></div>
      </div>
      <div style="margin-top:10px"><button class="sec" type="button" onclick="addZone()">+ Aggiungi Zona</button></div>
    </div>

    <div class="sticky-save">
      <div>
        <b style="font-size:14px">Salvataggio Unificato Cloud</b>
        <div id="saveStatusMsg" style="font-size:12px;color:#cbd5e1">Salva in un clic parametri algoritmo, rilascio programmato, banner privacy P2, notifiche live e zone.</div>
      </div>
      <button type="button" onclick="saveAll()" style="background:#22c55e;color:#052e16;font-size:15px;padding:11px 22px">Salva Tutte le Impostazioni</button>
    </div>
  </div>
</div>

<script>
let PIN='', CFG={params:{},zones:[]}, SETTINGS={}, ACTIVE_UID='';

const ADMIN_SECTIONS = [
  {
    id: 'sec_1',
    title: '1. Uscita Casa/Lavoro & Geofence Avvicinamento (A Piedi)',
    tag: 'Trigger 1 & Trigger 2',
    tagBg: '#dcfce7', tagFg: '#166534',
    sub: 'Governa il rilevamento a piedi quando l’utente lascia un Wi-Fi fisso (Casa/Lavoro) o si avvicina allo stallo parcheggiato, inclusa la finestra di grazia e il silenzio post-NEGA.',
    groups: [
      {
        label: 'Sblocco Wi-Fi Casa/Lavoro & Avvicinamento Auto',
        items: [
          {k:'n_passi', type:'int', min:5, max:500, def:50, title:'Npassi — Soglia passi uscita Casa/Lavoro', meta:'Default: 50 | 5–500', desc:'Passi consecutivi necessari dopo lo sgancio del Wi-Fi Casa/Lavoro per passare a In Movimento e inviare la richiesta di rilascio (Trigger 1).'},
          {k:'t0_passi_sec', type:'int', min:5, max:300, def:30, title:'T0passi — Reset contatore passi per pausa (s)', meta:'Default: 30s | 5–300s', desc:'Secondi di sosta oltre i quali il contatore dei passi ancorati a Casa/Lavoro viene azzerato per evitare falsi inneschi.'},
          {k:'geofence_radius_m', type:'int', min:20, max:2000, def:100, title:'Rgeofence — Raggio Geofence auto (m)', meta:'Default: 100m | 20–2000m', desc:'Raggio attorno all’auto parcheggiata entro cui scatta la richiesta di conferma rilascio in avvicinamento (Trigger 2).'},
          {k:'delta_gps_m', type:'int', min:50, max:500, def:150, title:'DeltaGps — Fascia pre-attivazione GPS 1Hz (m)', meta:'Default: 150m | 50–500m', desc:'Margine esterno (Rgeofence + DeltaGps) entro cui il telefono passa dal monitoraggio celle/Wi-Fi al GPS ad alta precisione.'},
          {k:'t_grazia_min', type:'int', min:1, max:60, def:5, title:'Tgrazia — Grazia post-sosta & Escalation avvisi ignorati (min)', meta:'Default: 5m | 1–60m', desc:'Strategia ibrida preavvisi: (1) grazia post-parcheggio Tgrazia×1 (con riarmo oltre Rgeofence+50m); (2) se la notifica Geofence viene ignorata, invia max 3 avvisi totali (1×, poi dopo 3× e 6× Tgrazia, poi stop); (3) tap su Rifiuta/No sospende ogni ulteriore preavviso fino alla ripartenza reale.'},
          {k:'auto_release_delay_s', type:'int', min:5, max:600, def:60, title:'Timer Silenzio-Assenso in prossimità (s)', meta:'Default: 60s | 5–600s', desc:'Secondi di attesa dopo la notifica in prossimità dello stallo prima dell’attivazione in silenzio-assenso (utenti abilitati).'}
        ]
      }
    ]
  },
  {
    id: 'sec_2',
    title: '2. Ripartenza, Stato In Auto & Punto di Parcheggio',
    tag: 'Sensori Veicolo & GNSS',
    tagBg: '#dbeafe', tagFg: '#1e40af',
    sub: 'Parametri dedicati esclusivamente al riconoscimento della partenza in veicolo (Bluetooth, Ricarica o Solo-GPS), al Co-Movimento familiare e alla precisione del punto di sosta.',
    groups: [
      {
        label: 'A. Countdown Ripartenza, Co-Movimento & Fissaggio Stallo',
        items: [
          {k:'t_countdown_sec', type:'int', min:5, max:120, def:30, title:'Tcountdown — Conto alla rovescia ripartenza In Auto (s)', meta:'Default: 30s | 5–120s', desc:'Durata dell’avviso full-screen con solo tasto NEGA all’ingresso nello stato In Auto. Allo scadere libera automaticamente lo stallo in FREE.'},
          {k:'dt_countdown_min', type:'int', min:1, max:60, def:5, title:'DTcountdown — Pausa rilevamento GPS post-NEGA In Auto (min)', meta:'Default: 5m | 1–60m', desc:'Minuti di blocco del rilevamento In Auto Solo-GPS dopo aver premuto NEGA sul countdown (es. passeggero su bus/taxi; si sblocca prima se fai 20 passi a piedi o agganci il BT auto).'},
          {k:'d_sgancio_m', type:'int', min:40, max:300, def:80, title:'Dsgancio — Distanza sgancio Co-Movimento (m)', meta:'Default: 80m | 40–300m', desc:'Distanza massima tra due utenti con targa condivisa per restare nello stato "In movimento con [X]" prima dello sgancio automatico.'},
          {k:'k_retro_proiezione_parcheggio', type:'float', step:'0.05', min:0, max:2.5, def:1.0, title:'K_retro — Fattore retro-proiezione punto parcheggio', meta:'Default: 1.0 | 0.0–2.5', desc:'Corregge il ritardo tra arresto dell’auto e conferma a piedi riproiettando indietro la coordinata dello stallo (0 = disattivato, 1.0 = nominale).'}
        ]
      },
      {
        label: 'B. Catena Ripartenza Solo-GPS (Auto senza Bluetooth né Ricarica)',
        items: [
          {k:'r_prossimita_stallo_m', type:'int', min:10, max:80, def:30, title:'R_prossimita_stallo — Raggio imbarco e Precision Gate P1/P2 (m)', meta:'Default: 30m | 10–80m', desc:'Distanza entro cui certifica l’arrivo vicino a P1 o P2, attiva il Precision Gate, arma la finestra GPS da fermo a bordo e disattiva il filtro anti-camminata Solo-GPS (oltre questo raggio, se non si è appena passati dallo stallo entro T_imbarco_auto, i passi a piedi bloccano i falsi picchi GPS sotto i 22 km/h).'},
          {k:'t_imbarco_auto_sec', type:'int', min:30, max:600, def:180, title:'T_imbarco_auto — Tenuta GPS a bordo & moratoria post-PARKED (s)', meta:'Default: 180s | 30–600s', desc:'Secondi di tenuta del GPS caldo in abitacolo prima della marcia e durata della moratoria post-PARKED: dopo un parcheggio automatico registrato, per questo intervallo vengono bloccati i falsi countdown Solo-GPS da drift/camminata (restano immediati Bluetooth e Sto per uscire).'},
          {k:'v_min_ripartenza_kmh', type:'float', step:'0.5', min:6, max:25, def:10.0, title:'Vmin_ripartenza — Velocità minima conferma marcia (km/h)', meta:'Default: 10.0 | 6–25 km/h', desc:'Soglia Doppler minima per aprire la sequenza di conferma In Auto quando non sono presenti Bluetooth o cavo di ricarica.'},
          {k:'n_misure_ripartenza', type:'int', min:2, max:8, def:3, title:'Nmisure_ripartenza — Fix GPS consecutivi sopra Vmin', meta:'Default: 3 fix | 2–8', desc:'Numero di campioni GPS consecutivi sopra Vmin_ripartenza richiesti per certificare che il veicolo è realmente in marcia.'},
          {k:'d_min_ripartenza_m', type:'int', min:10, max:100, def:25, title:'Dmin_ripartenza — Allontanamento minimo dallo stallo (m)', meta:'Default: 25m | 10–100m', desc:'Spostamento reale minimo dal punto di sosta richiesto per confermare la liberazione dello stallo.'}
        ]
      }
    ]
  },
  {
    id: 'sec_3',
    title: '3. Ciclo Icone Mappa, Ricerca & Verifiche Stallo',
    tag: 'Mappa & Scadenze',
    tagBg: '#e0e7ff', tagFg: '#3730a3',
    sub: 'Controlla la durata delle icone degli stalli appena liberati sulla mappa, il raggio predefinito di ricerca e le finestre di verifica e pulizia lato server.',
    groups: [
      {
        label: 'Visibilità Stalli Liberati & Parametri Ricerca',
        items: [
          {k:'t_stallo_libero_sec', type:'int', min:10, max:600, def:60, title:'Tstallo_libero — Durata icona P verde lampeggiante (s)', meta:'Default: 60s | 10–600s', desc:'Secondi in cui uno stallo appena liberato (FREE) lampeggia in verde sulla mappa ad alta probabilità di disponibilità.'},
          {k:'t_stallo_forselibero_sec', type:'int', min:10, max:900, def:120, title:'Tstallo_forselibero — Durata icona rossa con "?" (s)', meta:'Default: 120s | 10–900s', desc:'Secondi successivi al verde in cui il pin diventa rosso con "?" prima di scomparire definitivamente dalla mappa.'},
          {k:'release_delta_minutes', type:'int', min:1, max:60, def:5, title:'Finestra verifica rilascio LEAVING_SOON (min)', meta:'Default: 5m | 1–60m', desc:'Tempo massimo concesso dopo la conferma di uscita perché l’auto lasci effettivamente lo stallo prima della scadenza verifica.'},
          {k:'search_radius_meters', type:'int', min:100, max:5000, def:500, title:'Raggio ricerca parcheggi predefinito (m)', meta:'Default: 500m | 100–5000m', desc:'Raggio iniziale assegnato ai profili per la ricerca di stalli liberi o in rilascio in "Trova parcheggio".'},
          {k:'free_spot_ttl_minutes', type:'int', min:2, max:120, def:15, title:'TTL pulizia backoffice stalli FREE residui (min)', meta:'Default: 15m | 2–120m', desc:'Soglia di sicurezza usata dal server per ripulire dal database eventuali record FREE orfani.'}
        ]
      }
    ]
  },
  {
    id: 'sec_4',
    title: '4. Rilascio Programmato (Finestre Orarie, Premi & Testi)',
    tag: 'Pianificazione Oraria',
    tagBg: '#ffedd5', tagFg: '#9a3412',
    sub: 'Sezione dedicata unicamente alle regole di uscita programmata (Oggi / Ricorrente), alla pre-notifica di conferma e ai messaggi sui pin arancioni.',
    groups: [
      {
        label: 'A. Finestra Oraria, Macro-Geofence & Soglie ETA',
        items: [
          {k:'fin_rilascio_min', type:'int', min:5, max:180, def:30, title:'Fin_rilascio — Ampiezza finestra programmata (min)', meta:'Default: 30m | 5–180m', desc:'Durata della fascia oraria entro cui l’utente programma l’uscita dallo stallo.'},
          {k:'r_geofence_rilascioprogrammato_m', type:'int', min:200, max:3000, def:1000, title:'Rgeofence_rilascioprogrammato & Raggio Privacy P2 (m)', meta:'Default: 1000m | 200–3000m', desc:'Raggio macro-geofence usato sia per validare la presenza in zona nel Rilascio Programmato sia come distanza massima entro cui è visibile sulla mappa la posizione dell’auto secondaria P2.'},
          {k:'sched_pre_notify_min', type:'int', min:5, max:60, def:15, title:'Anticipo invio Pre-notifica (min)', meta:'Default: 15m | 5–60m', desc:'Minuti prima dell’inizio finestra in cui viene mostrata la pre-notifica con i tasti Conferma / Posticipa / Annulla.'},
          {k:'sched_postpone_step_min', type:'int', min:5, max:60, def:15, title:'Step tasto Posticipa (min)', meta:'Default: 15m | 5–60m', desc:'Minuti aggiunti all’orario programmato ogni volta che l’utente tocca Posticipa sulla pre-notifica.'},
          {k:'sched_pre_notify_timeout_mode', type:'select', def:'EXIT_ONLY_FALLBACK', options:[
            {v:'EXIT_ONLY_FALLBACK', l:'EXIT_ONLY_FALLBACK — Attiva solo se rileva uscita reale Casa/Geofence'},
            {v:'PROCEED_WINDOW', l:'PROCEED_WINDOW — Attiva comunque la finestra con avviso non confermato (?)'},
            {v:'SKIP_TODAY', l:'SKIP_TODAY — Ignora e salta la finestra odierna se non confermata'}
          ], title:'Comportamento se l’utente ignora la Pre-notifica', meta:'Modalità Timeout', desc:'Definisce cosa accade se l’utente non risponde alla pre-notifica entro l’inizio della fascia programmata.'},
          {k:'sched_max_eta_cancel_min', type:'int', min:5, max:60, def:20, title:'Soglia Max ETA per rollback automatico (min)', meta:'Default: 20m | 5–60m', desc:'Se la distanza stimata a piedi dall’auto supera questa soglia durante la finestra attiva, annulla l’annuncio evitando attese inutili.'},
          {k:'sched_eta_alert_delta_min', type:'int', min:2, max:15, def:4, title:'Delta avviso ritardo ETA (min)', meta:'Default: 4m | 2–15m', desc:'Scostamento in minuti oltre il quale aggiorna l’avviso di ritardo sullo stallo programmato.'}
        ]
      },
      {
        label: 'B. Premi Crediti Dedicati al Rilascio Programmato',
        items: [
          {k:'reward_sched_today', type:'int', min:0, max:100, def:5, title:'Premio rilascio programmato OGGI (crediti)', meta:'Default: 5 cr | 0–100', desc:'Bonus crediti aggiuntivo riconosciuto quando viene rispettato un rilascio programmato singolo giornaliero.'},
          {k:'reward_sched_recurring', type:'int', min:0, max:100, def:5, title:'Premio rilascio programmato RICORRENTE (crediti)', meta:'Default: 5 cr | 0–100', desc:'Bonus crediti riconosciuto quando viene rispettata una regola settimanale ricorrente.'}
        ]
      },
      {
        label: 'C. Testi Pre-notifica, Bottoni, Etichette UI & Banner Pin Mappa',
        items: [
          {k:'sched_pre_notify_title', type:'text', maxLen:40, def:'Rilascio parcheggio programmato', title:'Pre-notifica — Titolo', meta:'Max 40 car.', desc:'Titolo della notifica anticipata prima della finestra oraria.'},
          {k:'sched_pre_notify_body', type:'textarea', maxLen:200, def:'Confermi che stai per liberare il parcheggio nella fascia {window_start}–{window_end}?', title:'Pre-notifica — Testo', meta:'Usa {window_start}, {window_end}', desc:'Corpo della pre-notifica con orario inizio e fine fascia.'},
          {k:'sched_pre_notify_btn_confirm', type:'text', maxLen:16, def:'Conferma', title:'Testo bottone Conferma', meta:'Max 16 car.', desc:'Azione rapida di conferma sulla pre-notifica.'},
          {k:'sched_pre_notify_btn_postpone', type:'text', maxLen:32, def:'Posticipa +{postpone_min}m', title:'Testo bottone Posticipa', meta:'Usa {postpone_min}', desc:'Azione rapida per slittare l’uscita dello step configurato.'},
          {k:'sched_pre_notify_btn_cancel', type:'text', maxLen:16, def:'Annulla', title:'Testo bottone Annulla', meta:'Max 16 car.', desc:'Azione rapida per disattivare l’uscita programmata del giorno.'},
          {k:'label_sched_main', type:'text', maxLen:36, def:'Rilascio programmato', title:'Etichetta pulsante schermata principale', meta:'Max 36 car.', desc:'Testo mostrato sul pulsante di accesso rapido al Rilascio Programmato.'},
          {k:'label_sched_find_car', type:'text', maxLen:42, def:'Rilascio parcheggio programmato', title:'Etichetta pulsante in Trova la mia auto', meta:'Max 42 car.', desc:'Testo del comando mostrato nella vista mappa dell’auto parcheggiata.'},
          {k:'label_sched_today', type:'text', maxLen:48, def:'Programma rilascio parcheggio oggi', title:'Titolo Scheda 1 (Oggi)', meta:'Max 48 car.', desc:'Intestazione della scheda per la programmazione singola giornaliera.'},
          {k:'label_sched_recurring', type:'text', maxLen:48, def:'Programma rilascio parcheggio ricorrente', title:'Titolo Scheda 2 (Ricorrente)', meta:'Max 48 car.', desc:'Intestazione della scheda per la programmazione settimanale.'},
          {k:'sched_pin_unconfirmed_msg', type:'text', maxLen:140, def:'Aggiornamento: rilascio parcheggio non confermato', title:'Messaggio banner PIN con "?" (non confermato)', meta:'Max 140 car.', desc:'Avviso mostrato in mappa a chi osserva uno stallo programmato non confermato esplicitamente.'},
          {k:'sched_pin_soon_msg', type:'text', maxLen:140, def:'Il parcheggio sarà liberato a breve', title:'Messaggio banner PIN arancione in rilascio', meta:'Max 140 car.', desc:'Avviso mostrato sul dettaglio dello stallo programmato confermato.'}
        ]
      }
    ]
  },
  {
    id: 'sec_5',
    title: '5. Economia, Crediti, Multi-Auto (P1 / P2) & Antifrode',
    tag: 'Crediti & Regole',
    tagBg: '#fef9c3', tagFg: '#854d0e',
    sub: 'Gestisce saldo iniziale, premi, costi ricerca, penali per mancato rilascio o auto errata e canoni mensili per auto principale (P1) e condivisa (P2).',
    groups: [
      {
        label: 'Parametri Crediti, Canoni Veicoli & Blocchi Antifrode',
        items: [
          {k:'initial_credits', type:'int', min:0, max:1000, def:50, title:'Crediti iniziali nuovo utente', meta:'Default: 50 cr', desc:'Saldo di benvenuto assegnato automaticamente alla creazione di un nuovo profilo utente.'},
          {k:'reward_release', type:'int', min:0, max:200, def:10, title:'Premio rilascio stallo completato (crediti)', meta:'Default: 10 cr', desc:'Crediti accreditati all’utente quando libera effettivamente il posto auto (transizione a FREE verificata).'},
          {k:'reward_booking', type:'int', min:0, max:200, def:10, title:'Premio prenotazione stallo (crediti)', meta:'Default: 10 cr', desc:'Crediti accreditati al proprietario dello stallo solo quando un altro utente prenota effettivamente il posto liberato.'},
          {k:'fee_search', type:'int', min:0, max:200, def:5, title:'Costo prenotazione / ricerca stallo (crediti)', meta:'Default: 5 cr', desc:'Crediti scalati per la ricerca/prenotazione (gratuito per profili con flag Beta Tester).'},
          {k:'penalty_false_release', type:'int', min:0, max:200, def:15, title:'Penale falso rilascio / scadenza verifica (crediti)', meta:'Default: 15 cr', desc:'Crediti detratti se un rilascio confermato manualmente scade senza che l’auto lasci lo stallo (0 per auto-attivazioni Beta revocate).'},
          {k:'p_errata_auto', type:'int', min:0, max:200, def:10, title:'Perrata_auto — Penale partenza con auto diversa (crediti)', meta:'Default: 10 cr', desc:'Penale applicata se l’utente annuncia il rilascio di un’auto (es. P1) ma riparte effettivamente con l’altra (P2).'},
          {k:'monthly_credits_primary_car', type:'int', min:0, max:500, def:0, title:'Canone mensile Auto Principale P1 (cr/mese)', meta:'Default: 0 cr/mese', desc:'Costo ricorrente ogni 30 giorni per il mantenimento dell’auto principale P1.'},
          {k:'monthly_credits_secondary_car', type:'int', min:0, max:500, def:10, title:'Canone mensile Auto Secondaria P2 (cr/mese)', meta:'Default: 10 cr/mese', desc:'Costo ricorrente ogni 30 giorni a carico dell’utente ospite dopo l’approvazione della 2ª targa P2.'},
          {k:'self_booking_block_enabled', type:'select', def:1, isNumSelect:true, options:[
            {v:'1', l:'1 — Attivo (Impedisce di prenotare il proprio stallo)'},
            {v:'0', l:'0 — Disattivato (Consenti per test su singolo telefono)'}
          ], title:'Blocco auto-prenotazione antifrode', meta:'Default: Attivo (1)', desc:'Impedisce a uno stesso utente di prenotare il proprio stallo in rilascio per generare movimenti fittizi.'}
        ]
      }
    ]
  },
  {
    id: 'sec_6',
    title: '6. Livelli Utente & Privacy Auto Secondaria (Banner P2)',
    tag: 'UX & Privacy P2',
    tagBg: '#f3e8ff', tagFg: '#6b21a8',
    sub: 'Personalizza i nomi commerciali dei 3 livelli di partecipazione e i messaggi mostrati in "Trova la mia auto" quando P2 è parcheggiata fuori dal raggio privacy.',
    groups: [
      {
        label: 'A. Nomi Parametrici Livelli di Partecipazione',
        items: [
          {k:'user_level_1_name', type:'text', maxLen:28, def:'Beginner', title:'Nome Livello 1 (Solo P1 ad uso privato)', meta:'Default: Beginner', desc:'Mostrato nel Profilo e nei messaggi informativi per chi usa solo il promemoria privato della propria auto P1.'},
          {k:'user_level_2_name', type:'text', maxLen:28, def:'Tester', title:'Nome Livello 2 (P1/P2 manuale)', meta:'Default: Tester', desc:'Livello intermedio con supporto 2ª auto P2 e segnalazioni manuali.'},
          {k:'user_level_3_name', type:'text', maxLen:28, def:'Pioneer', title:'Nome Livello 3 (P1/P2 automatismi completi)', meta:'Default: Pioneer', desc:'Livello completo con rilevamento automatico parcheggio, geofence e rilascio.'}
        ]
      },
      {
        label: 'B. Testi Banner Privacy Auto Secondaria P2 in "Trova la mia auto" (segnaposto {raggio})',
        items: [
          {k:'p2_privacy_banner_compact', type:'textarea', maxLen:220, def:"Parcheggio P2 registrato ma non visibile per privacy dell'altro utente (oltre {raggio} m di distanza).", title:'Banner compatto P2 (visibile già sulla vista iniziale P1)', meta:'Usa {raggio}', desc:'Compare sotto l’indicatore di P1 quando anche P2 ha un parcheggio registrato ma l’utente si trova oltre il raggio macro-geofence (es. 1000 m).'},
          {k:'p2_privacy_banner_title', type:'text', maxLen:140, def:"Parcheggio P2 registrato ma non visibile per privacy dell'altro utente", title:'Card estesa scheda P2 — Titolo in grassetto', meta:'Usa {raggio} opz.', desc:'Titolo dell’avviso giallo mostrato selezionando il selettore P2 quando lo stallo è protetto per privacy.'},
          {k:'p2_privacy_banner_body', type:'textarea', maxLen:240, def:"La posizione apparirà automaticamente sulla mappa quando sarai entro {raggio} m dall'auto.", title:'Card estesa scheda P2 — Testo esplicativo', meta:'Usa {raggio}', desc:'Sottotitolo esplicativo sotto il titolo nella scheda P2; {raggio} viene sostituito automaticamente coi metri di Rgeofence_rilascioprogrammato.'}
        ]
      },
      {
        label: 'C. Compatibilità Dimensioni Auto & Disclaimer Codice della Strada (app_settings)',
        items: [
          {k:'parking_cds_disclaimer_text', type:'textarea', maxLen:320, def:'Le indicazioni di parcheggio sono fornite dalla community e vanno sempre verificate sul posto nel rispetto del Codice della Strada e della segnaletica vigente.', title:'Disclaimer Codice della Strada (sempre visibile al tap)', meta:'app_settings', desc:'Mostrato nella scheda di dettaglio/prenotazione di ogni stallo (Verde, Giallo, Arancione/Rosso e Grigio).'},
          {k:'parking_size_warning_yellow', type:'textarea', maxLen:240, def:'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto (spazio al limite).', title:'Avviso dimensioni — PIN Giallo (delta = +1)', meta:'app_settings', desc:"Mostrato al tap quando l'auto dell'utente è di 1 fascia più lunga rispetto all'auto uscente."},
          {k:'parking_size_warning_red', type:'textarea', maxLen:240, def:'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto (stallo stretto per il tuo mezzo).', title:'Avviso dimensioni — PIN Arancione/Rosso (delta >= +2)', meta:'app_settings', desc:"Mostrato al tap quando l'auto dell'utente è di 2 o più fasce più lunga rispetto all'auto uscente."},
          {k:'parking_size_warning_text', type:'textarea', maxLen:240, def:'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto.', title:'Avviso dimensioni — Testo fallback generico', meta:'app_settings', desc:'Testo di riserva usato se i testi specifici Giallo o Rosso non sono valorizzati.'}
        ]
      },
      {
        label: 'D. SOS Parcheggio — Richiesta Urgente Community (Crediti, Tasto e Notifica)',
        items: [
          {k:'sos_enabled', type:'int', min:0, max:1, def:1, title:'Attiva funzione SOS Parcheggio (1 = Attivo, 0 = Disattivo)', meta:'Default: 1 | 0–1', desc:'Mostra o nasconde il pulsante SOS Parcheggio nella scheda Trova parcheggio.'},
          {k:'sos_request_cost_credits', type:'int', min:0, max:100, def:2, title:'Addebito crediti per chi lancia SOS Parcheggio', meta:'Default: 2 cr | 0–100', desc:'Crediti scalati subito al lancio della richiesta urgente (addebito fisso).'},
          {k:'sos_response_reward_credits', type:'int', min:0, max:100, def:3, title:'Incentivo crediti per chi risponde all’SOS', meta:'Default: 3 cr | 0–100', desc:'Crediti bonus riconosciuti all’utente che risponde 5 o 15 min e completa il rilascio dello stallo (se non libera lo stallo scatta la penalità falso rilascio).'},
          {k:'sos_button_label', type:'text', maxLen:28, def:'SOS Parcheggio', title:'Nome del tasto SOS Parcheggio', meta:'Max 28 car.', desc:'Etichetta mostrata sul pulsante nella scheda Trova parcheggio.'},
          {k:'sos_notif_title', type:'text', maxLen:60, def:'SOS Parcheggio nella tua zona', title:'Titolo della notifica SOS (per utente parcheggiato)', meta:'Usa {raggio} / {crediti} opz.', desc:'Titolo mostrato nella notifica ricevuta dagli utenti con auto parcheggiata in zona.'},
          {k:'sos_notif_body', type:'textarea', maxLen:200, def:'Un automobilista cerca posto entro {raggio} m dalla tua auto. Parti a breve? Rispondi e guadagna +{crediti} crediti!', title:'Testo della notifica SOS (segnaposto {raggio} e {crediti})', meta:'Usa {raggio} e {crediti}', desc:'Corpo della notifica inviata agli utenti parcheggiati; {raggio} e {crediti} vengono sostituiti automaticamente.'},
          {k:'sos_ttl_minutes', type:'int', min:1, max:30, def:5, title:'Durata validità richiesta SOS (minuti)', meta:'Default: 5 min | 1–30', desc:'Finestra temporale in cui la richiesta SOS resta attiva per le risposte della community.'},
          {k:'sos_cooldown_minutes', type:'int', min:1, max:60, def:10, title:'Cooldown anti-spam tra due SOS dello stesso utente (minuti)', meta:'Default: 10 min | 1–60', desc:'Tempo minimo di attesa prima che lo stesso utente possa lanciare un altro SOS.'}
        ]
      }
    ]
  }
];

const LIVE_NOTIF_SPECS = [
  { key: 'home_exit_release', label: '1. Uscita da Casa / Lavoro (Trigger 1 dopo Npassi)', meta: 'Richiesta conferma', hint: 'Inviata quando l’utente lascia il Wi-Fi Casa/Lavoro e supera Npassi consecutivi.', defTitle: "Stai andando a prendere l'auto?", defBody: "Hai appena lasciato casa o lavoro. Conferma se stai per liberare il tuo parcheggio." },
  { key: 'geofence_release', label: '2. Avvicinamento Auto (Trigger 2 Geofence)', meta: 'Rete di sicurezza', hint: 'Inviata entrando a piedi entro Rgeofence dall’auto parcheggiata.', defTitle: "Stai lasciando il parcheggio?", defBody: "Ti stai avvicinando alla tua auto. Conferma per segnalare lo stallo in rilascio." },
  { key: 'departure_countdown', label: '3. Ripartenza Rilevata In Auto (Countdown)', meta: 'Supporta {sec}', hint: 'Mostrata durante Tcountdown all’ingresso nello stato In Auto. {sec} mostra i secondi residui.', defTitle: "Il sistema ha rilevato la ripartenza", defBody: "Conferma automatica tra {sec}s • Premi NEGA se non sei in auto." },
  { key: 'unknown_wifi', label: '4. Nuova Rete Wi-Fi Stazionaria Rilevata', meta: 'Supporta {ssid}', hint: 'Chiede se classificare una nuova rete Wi-Fi stabile come Casa o Lavoro.', defTitle: "Nuova rete Wi-Fi: {ssid}", defBody: "È Casa o Lavoro?" },
  { key: 'departure_released', label: '5. Conferma Parcheggio Liberato (Silenziosa)', meta: 'Senza suono/vibrazione', hint: 'Notifica discreta emessa a liberazione completata (passaggio stallo a FREE).', defTitle: "Parcheggio liberato", defBody: "Segnaposto P attivato sulla mappa: stallo segnalato come libero." }
];

function esc(v){return String(v??'').replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;').replace(/'/g,'&#39;');}
function fmtDate(iso){if(!iso)return '-';try{return new Date(iso).toLocaleString('it-IT');}catch(_){return String(iso);}}
function statusBadge(st){const s=String(st||'').toUpperCase();if(s==='OCCUPIED')return '<span class="badge b-occ">OCCUPATO</span>';if(s==='LEAVING_SOON')return '<span class="badge b-leav">IN RILASCIO</span>';if(s==='FREE')return '<span class="badge b-free">LIBERO</span>';return '<span class="badge b-occ">'+esc(s)+'</span>';}

function showTab(name){
  ['users','spots','params'].forEach(t=>{
    document.getElementById('tab_'+t).style.display=(t===name)?'block':'none';
    document.getElementById('btn_tab_'+t).classList.toggle('active',t===name);
  });
  if(name==='users')loadUsers();
  if(name==='spots')loadSpots();
  if(name==='params')loadConfig();
}

async function unlock(){
  PIN=document.getElementById('pinInput').value.trim();
  const r=await fetch('/api/admin/verify-pin',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({pin:PIN})});
  if(!r.ok)return alert('PIN errato');
  document.getElementById('loginCard').style.display='none';
  document.getElementById('panel').style.display='block';
  loadConfig();
  loadUsers();
}

function resolveFieldVal(it){
  if(SETTINGS && SETTINGS[it.k] !== undefined && SETTINGS[it.k] !== null) return SETTINGS[it.k];
  if(CFG.params && CFG.params[it.k] !== undefined && CFG.params[it.k] !== null) return CFG.params[it.k];
  return it.def;
}

async function loadConfig(){
  const [rCfg, rSet] = await Promise.all([
    fetch('/api/admin/config', {headers:{'x-admin-pin':PIN}}),
    fetch('/api/admin/settings', {headers:{'x-admin-pin':PIN}})
  ]);
  CFG = await rCfg.json();
  SETTINGS = await rSet.json();
  document.getElementById('geofence_enabled').checked = Number(CFG.params.geofence_enabled) === 1;

  const g = document.getElementById('paramsGrid');
  let html = '';

  for (const sec of ADMIN_SECTIONS) {
    html += '<div class="sec-card" id="'+esc(sec.id)+'">';
    html += '<div class="sec-head"><div><h2 class="sec-title">'+esc(sec.title)+'</h2><p class="sec-sub">'+esc(sec.sub)+'</p></div>';
    html += '<span class="sec-tag" style="background:'+sec.tagBg+';color:'+sec.tagFg+'">'+esc(sec.tag)+'</span></div>';

    for (const grp of sec.groups) {
      if (sec.groups.length > 1 || grp.label) {
        html += '<div class="sub-sec">'+esc(grp.label)+'</div>';
      }
      html += '<div class="param-grid">';
      for (const it of grp.items) {
        const val = resolveFieldVal(it);
        html += '<div class="param-box"><div><div class="param-head"><span class="param-title">'+esc(it.title)+'</span><span class="param-meta">'+esc(it.meta)+'</span></div><p class="param-desc">'+esc(it.desc)+'</p></div>';
        if (it.type === 'select') {
          html += '<select id="p_'+esc(it.k)+'">';
          for (const opt of it.options) {
            const sel = String(val) === String(opt.v) ? ' selected' : '';
            html += '<option value="'+esc(opt.v)+'"'+sel+'>'+esc(opt.l)+'</option>';
          }
          html += '</select>';
        } else if (it.type === 'textarea') {
          html += '<textarea id="p_'+esc(it.k)+'" rows="2" maxlength="'+(it.maxLen||240)+'">'+esc(val)+'</textarea>';
        } else if (it.type === 'text') {
          html += '<input type="text" id="p_'+esc(it.k)+'" maxlength="'+(it.maxLen||120)+'" value="'+esc(val)+'">';
        } else {
          const stepAttr = it.step ? ' step="'+esc(it.step)+'"' : ' step="1"';
          const minAttr = it.min !== undefined ? ' min="'+it.min+'"' : '';
          const maxAttr = it.max !== undefined ? ' max="'+it.max+'"' : '';
          html += '<input type="number" id="p_'+esc(it.k)+'"'+stepAttr+minAttr+maxAttr+' value="'+esc(val)+'">';
        }
        html += '</div>';
      }
      html += '</div>';
    }
    html += '</div>';
  }

  const notifs = (SETTINGS && SETTINGS.notifications) || {};
  html += '<div class="sec-card" id="sec_7">';
  html += '<div class="sec-head"><div><h2 class="sec-title">7. Notifiche di Sistema (Modificabili Live)</h2>';
  html += '<p class="sec-sub">I testi si aggiornano automaticamente sui telefoni Android/iOS senza rilasciare un nuovo APK. Segnaposto dinamici: <b>{sec}</b> (countdown), <b>{ssid}</b> (nome rete Wi-Fi).</p></div>';
  html += '<span class="sec-tag" style="background:#fce7f3;color:#9d174d">Live Push &amp; Avvisi</span></div>';
  for (const n of LIVE_NOTIF_SPECS) {
    const cur = notifs[n.key] || {};
    const tVal = (cur.title && String(cur.title).trim()) ? cur.title : n.defTitle;
    const bVal = (cur.body && String(cur.body).trim()) ? cur.body : n.defBody;
    html += '<div class="notif-card"><div class="param-head"><span class="param-title">'+esc(n.label)+'</span><span class="param-meta">'+esc(n.meta)+'</span></div>';
    html += '<p class="param-desc">'+esc(n.hint)+'</p>';
    html += '<div class="grid"><div><label style="font-size:11.5px;font-weight:700;color:#334155">Titolo notifica</label><input type="text" id="notif_'+esc(n.key)+'_title" maxlength="120" value="'+esc(tVal)+'"></div>';
    html += '<div><label style="font-size:11.5px;font-weight:700;color:#334155">Messaggio notifica</label><textarea id="notif_'+esc(n.key)+'_body" rows="2" maxlength="280">'+esc(bVal)+'</textarea></div></div></div>';
  }
  html += '</div>';

  g.innerHTML = html;
  renderZones();
}

function renderZones(){
  const el=document.getElementById('zonesList');el.innerHTML='';
  if(!CFG.zones || !CFG.zones.length){
    el.innerHTML='<p style="font-size:12.5px;color:#64748b;margin:4px 0">Nessuna zona configurata.</p>';
    return;
  }
  CFG.zones.forEach((z,i)=>{
    el.innerHTML+='<div class="zone"><div><input type="checkbox" '+(z.active?'checked':'')+' onchange="CFG.zones['+i+'].active=this.checked"> <b>'+esc(z.name)+'</b> ('+z.lat+', '+z.lon+' · '+z.radius_km+' km)</div><button class="del" type="button" onclick="CFG.zones.splice('+i+',1);renderZones()">Elimina</button></div>';
  });
}

function addZone(){
  const name=document.getElementById('zName').value.trim(),lat=parseFloat(document.getElementById('zLat').value),lon=parseFloat(document.getElementById('zLon').value),radius_km=parseFloat(document.getElementById('zRad').value)||1.5;
  if(!name||!isFinite(lat)||!isFinite(lon))return alert('Compila nome e coordinate della zona');
  CFG.zones.push({id:'z_'+Date.now(),name,lat,lon,radius_km,active:true});
  document.getElementById('zName').value='';
  renderZones();
}

async function saveAll(){
  const statusEl = document.getElementById('saveStatusMsg');
  statusEl.textContent = 'Salvataggio in corso...';
  statusEl.style.color = '#fde047';

  const settingsPayload = {};
  const numericParamsForConfig = {
    geofence_enabled: document.getElementById('geofence_enabled').checked ? 1 : 0
  };
  settingsPayload.geofence_enabled = numericParamsForConfig.geofence_enabled;

  for (const sec of ADMIN_SECTIONS) {
    for (const grp of sec.groups) {
      for (const it of grp.items) {
        const el = document.getElementById('p_' + it.k);
        if (!el) continue;
        if (it.type === 'int') {
          let n = parseInt(el.value, 10);
          if (!isFinite(n)) n = it.def;
          if (it.min !== undefined) n = Math.max(it.min, n);
          if (it.max !== undefined) n = Math.min(it.max, n);
          settingsPayload[it.k] = n;
          numericParamsForConfig[it.k] = n;
        } else if (it.type === 'float') {
          let n = parseFloat(String(el.value).replace(',', '.'));
          if (!isFinite(n)) n = it.def;
          if (it.min !== undefined) n = Math.max(it.min, n);
          if (it.max !== undefined) n = Math.min(it.max, n);
          n = Math.round(n * 1000) / 1000;
          settingsPayload[it.k] = n;
          numericParamsForConfig[it.k] = n;
        } else if (it.type === 'select' && it.isNumSelect) {
          const n = parseInt(el.value, 10) || 0;
          settingsPayload[it.k] = n;
          numericParamsForConfig[it.k] = n;
        } else {
          const s = el.value.trim() || String(it.def);
          settingsPayload[it.k] = s;
        }
      }
    }
  }

  const notifications = {};
  for (const n of LIVE_NOTIF_SPECS) {
    const tEl = document.getElementById('notif_' + n.key + '_title');
    const bEl = document.getElementById('notif_' + n.key + '_body');
    notifications[n.key] = {
      title: (tEl && tEl.value.trim()) ? tEl.value.trim() : n.defTitle,
      body: (bEl && bEl.value.trim()) ? bEl.value.trim() : n.defBody
    };
  }
  settingsPayload.notifications = notifications;

  const [r1, r2] = await Promise.all([
    fetch('/api/admin/settings', {
      method: 'POST',
      headers: {'Content-Type':'application/json', 'x-admin-pin': PIN},
      body: JSON.stringify(settingsPayload)
    }),
    fetch('/api/admin/config', {
      method: 'POST',
      headers: {'Content-Type':'application/json', 'x-admin-pin': PIN},
      body: JSON.stringify({ params: numericParamsForConfig, zones: CFG.zones })
    })
  ]);

  if (r1.ok && r2.ok) {
    statusEl.textContent = 'Tutte le impostazioni, notifiche, testi P2 e zone sono state salvate con successo!';
    statusEl.style.color = '#86efac';
    await loadConfig();
  } else {
    statusEl.textContent = 'Errore durante il salvataggio. Verifica il PIN o la connessione.';
    statusEl.style.color = '#fca5a5';
    alert('Errore salvataggio configurazione');
  }
}

async function loadSpots(){
  const wrap=document.getElementById('spotsTableWrap');
  wrap.innerHTML='Caricamento stalli...';
  const r=await fetch('/api/admin/spots-summary',{headers:{'x-admin-pin':PIN}});
  if(!r.ok){wrap.innerHTML='Errore caricamento stalli';return;}
  const d=await r.json();
  const c=d.counts||{total:0,occupied:0,leavingSoon:0,free:0};
  document.getElementById('kTotal').textContent=c.total;
  document.getElementById('kOcc').textContent=c.occupied;
  document.getElementById('kLeav').textContent=c.leavingSoon;
  document.getElementById('kFree').textContent=c.free;
  const tot=c.total||1;
  document.getElementById('spotsBar').innerHTML=
    '<div style="width:'+(c.occupied*100/tot)+'%;background:#455a64"></div>'+
    '<div style="width:'+(c.leavingSoon*100/tot)+'%;background:#ef6c00"></div>'+
    '<div style="width:'+(c.free*100/tot)+'%;background:#2e7d32"></div>';
  const list=d.spots||[];
  if(!list.length){wrap.innerHTML='<p>Nessuno stallo presente nel database.</p>';return;}
  let html='<table><thead><tr><th>Utente</th><th>Stato</th><th>Coordinate</th><th>ETA</th><th>Aggiornato</th><th>Azioni</th></tr></thead><tbody>';
  for(const s of list){
    const sid=esc(s.id);
    html+='<tr><td><b>'+esc(s.user_id)+'</b><div class="mono">'+sid+'</div></td>'+
      '<td>'+statusBadge(s.status)+'</td>'+
      '<td class="mono">'+Number(s.latitude||0).toFixed(5)+', '+Number(s.longitude||0).toFixed(5)+'</td>'+
      '<td>'+(s.available_in_minutes??0)+' min</td>'+
      '<td>'+fmtDate(s.updated_at)+'</td>'+
      '<td style="white-space:nowrap"><button class="warn sm" onclick="forceSpot(\\''+sid+'\\',false)">Libera</button> <button class="del sm" onclick="forceSpot(\\''+sid+'\\',true)">Elimina</button></td></tr>';
  }
  html+='</tbody></table>';
  wrap.innerHTML=html;
}

async function forceSpot(spotId, removeSpot){
  if(!confirm(removeSpot?'Eliminare definitivamente questo stallo?':'Forzare questo stallo in stato LIBERO?'))return;
  const r=await fetch('/api/admin/spots/force-release',{method:'POST',headers:{'Content-Type':'application/json','x-admin-pin':PIN},body:JSON.stringify({spotId,removeSpot})});
  if(r.ok)loadSpots();else alert('Errore operazione stallo');
}

async function loadUsers(){
  const wrap=document.getElementById('usersTableWrap');
  const q=encodeURIComponent(document.getElementById('userSearch').value.trim());
  wrap.innerHTML='Caricamento utenti...';
  const r=await fetch('/api/admin/users?q='+q,{headers:{'x-admin-pin':PIN}});
  if(!r.ok){wrap.innerHTML='Errore caricamento utenti';return;}
  const d=await r.json();
  const list=d.users||[];
  const lvlNames=d.levelNames||{'1':'Beginner','2':'Tester','3':'Pioneer'};
  if(!list.length){wrap.innerHTML='<p>Nessun utente trovato.</p>';return;}
  let html='<table><thead><tr><th>Utente</th><th>Email / Tel</th><th>Crediti</th><th>Auto</th><th>Stallo Attivo</th><th>Azioni</th></tr></thead><tbody>';
  for(const u of list){
    const uid=esc(u.external_user_id);
    const ul=[1,2,3].includes(Number(u.user_level))?Number(u.user_level):3;
    const lvlStyle=ul===3?'background:#dcfce7;color:#166534':(ul===2?'background:#dbeafe;color:#1e40af':'background:#f1f5f9;color:#334155');
    const lvlBadge=' <span class="badge" style="'+lvlStyle+'">L'+ul+' '+esc(lvlNames[String(ul)]||'')+'</span>';
    const flags=lvlBadge+(u.is_beta_tester?' <span class="badge b-beta">BETA</span>':'')+(u.is_suspended?' <span class="badge b-susp">SOSPESO</span>':'')+(u.is_orphan_vehicle?' <span class="badge b-leav">ORFANO</span>':'');
    const car=[u.car_brand,u.car_model,u.car_plate_visible?('**'+u.car_plate_visible):''].filter(Boolean).join(' ');
    html+='<tr><td><b>'+uid+'</b>'+flags+'</td>'+
      '<td>'+esc(u.email||'-')+'<div class="mono">'+esc(u.phone_number||'')+'</div></td>'+
      '<td><b>'+u.credits_balance+' cr</b></td>'+
      '<td>'+esc(car||'-')+'</td>'+
      '<td>'+(u.active_spot?statusBadge(u.active_spot.status):'-')+'</td>'+
      '<td style="white-space:nowrap"><button class="sec sm" data-uid="'+uid+'" onclick="loadUserDetail(this.dataset.uid)">Apri Log</button> <button class="del sm" data-uid="'+uid+'" onclick="deleteUserPrompt(this.dataset.uid)">Elimina</button></td></tr>';
  }
  html+='</tbody></table>';
  wrap.innerHTML=html;
}

async function loadUserDetail(uid){
  ACTIVE_UID=uid;
  const card=document.getElementById('userDetailCard');
  card.style.display='block';
  document.getElementById('udTitle').textContent='Log & Dettaglio: '+uid;
  document.getElementById('udLedgerWrap').innerHTML='Caricamento...';
  document.getElementById('udAuditWrap').innerHTML='Caricamento...';
  const r=await fetch('/api/admin/users/'+encodeURIComponent(uid)+'/detail',{headers:{'x-admin-pin':PIN}});
  if(!r.ok){document.getElementById('udSummary').innerHTML='Errore caricamento dettaglio';return;}
  const d=await r.json();
  const u=d.user||{};
  document.getElementById('udEmail').value=u.email||'';
  document.getElementById('udPhone').value=u.phone_number||'';
  const ln=d.levelNames||{'1':'Beginner','2':'Tester','3':'Pioneer'};
  const selLvl=document.getElementById('udLevel');
  if(selLvl){
    selLvl.innerHTML='<option value="1">1 - '+esc(ln['1']||'Beginner')+'</option><option value="2">2 - '+esc(ln['2']||'Tester')+'</option><option value="3">3 - '+esc(ln['3']||'Pioneer')+'</option>';
    selLvl.value=String([1,2,3].includes(Number(u.user_level))?Number(u.user_level):3);
  }
  document.getElementById('udBeta').checked=Boolean(u.is_beta_tester);
  document.getElementById('udSusp').checked=Boolean(u.is_suspended);
  document.getElementById('udSummary').innerHTML=
    'Saldo attuale: <b>'+(u.credits_balance??0)+' crediti</b> · Stallo attivo: '+(d.activeSpot?statusBadge(d.activeSpot.status):'Nessuno')+' · Ultimo aggiornamento: '+fmtDate(u.updated_at);

  const ledger=d.ledger||[];
  document.getElementById('ledgerCount').textContent=ledger.length;
  if(!ledger.length){document.getElementById('udLedgerWrap').innerHTML='<p>Nessun movimento crediti.</p>';}
  else{
    let lh='<table><thead><tr><th>Data</th><th>Delta</th><th>Saldo</th><th>Causale</th><th>Nota</th><th>Attore</th></tr></thead><tbody>';
    for(const l of ledger){
      const dl=Number(l.delta||0);
      lh+='<tr><td>'+fmtDate(l.created_at)+'</td><td class="'+(dl>=0?'pos':'neg')+'">'+(dl>=0?'+':'')+dl+'</td><td>'+(l.balance_after??'-')+'</td><td><b>'+esc(l.reason_code)+'</b></td><td>'+esc(l.note||'-')+'</td><td>'+esc(l.actor||'-')+'</td></tr>';
    }
    lh+='</tbody></table>';
    document.getElementById('udLedgerWrap').innerHTML=lh;
  }

  const logs=d.auditLogs||[];
  document.getElementById('auditCount').textContent=logs.length;
  if(!logs.length){document.getElementById('udAuditWrap').innerHTML='<p>Nessun evento registrato.</p>';}
  else{
    let ah='<table><thead><tr><th>Data</th><th>Evento</th><th>Sorgente</th><th>Dettagli</th></tr></thead><tbody>';
    for(const a of logs){
      const meta=a.meta?JSON.stringify(a.meta):'';
      ah+='<tr><td>'+fmtDate(a.created_at)+'</td><td><b>'+esc(a.event_type)+'</b></td><td>'+esc(a.trigger_source||'-')+'</td><td class="mono">'+esc(meta)+'</td></tr>';
    }
    ah+='</tbody></table>';
    document.getElementById('udAuditWrap').innerHTML=ah;
  }
  card.scrollIntoView({behavior:'smooth'});
}

async function saveUserProfile(){
  if(!ACTIVE_UID)return;
  const body={
    email:document.getElementById('udEmail').value.trim(),
    phoneNumber:document.getElementById('udPhone').value.trim(),
    userLevel:Number((document.getElementById('udLevel')||{}).value)||3,
    isBetaTester:document.getElementById('udBeta').checked,
    isSuspended:document.getElementById('udSusp').checked
  };
  const r=await fetch('/api/admin/users/'+encodeURIComponent(ACTIVE_UID)+'/update',{method:'POST',headers:{'Content-Type':'application/json','x-admin-pin':PIN},body:JSON.stringify(body)});
  const d=await r.json();
  if(!r.ok)return alert(d.error||'Errore salvataggio utente');
  if(d.schemaWarning)alert(d.schemaWarning);else alert('Utente aggiornato!');
  loadUsers();loadUserDetail(ACTIVE_UID);
}

async function adjustUserCredits(){
  if(!ACTIVE_UID)return;
  const delta=Number(document.getElementById('adjDelta').value);
  const reasonCode=document.getElementById('adjReason').value;
  const note=document.getElementById('adjNote').value.trim();
  const r=await fetch('/api/admin/users/'+encodeURIComponent(ACTIVE_UID)+'/adjust-credits',{method:'POST',headers:{'Content-Type':'application/json','x-admin-pin':PIN},body:JSON.stringify({delta,reasonCode,note})});
  const d=await r.json();
  if(!r.ok)return alert(d.error||'Errore rettifica crediti');
  document.getElementById('adjDelta').value='';
  document.getElementById('adjNote').value='';
  alert('Rettifica applicata! Nuovo saldo: '+d.newBalance+' crediti');
  loadUsers();loadUserDetail(ACTIVE_UID);
}

async function deleteUserPrompt(uid){
  if(!uid)return;
  const typed=prompt(['ELIMINAZIONE DEFINITIVA PROFILO','','Stai per eliminare '+uid+', liberare le sue targhe, rimuovere eventuali condivisioni P2 e bloccare la ricreazione automatica del vecchio ID.','','Per confermare digita esattamente: '+uid].join(String.fromCharCode(10)));
  if(typed===null)return;
  if(typed.trim()!==uid)return alert('ID non corrispondente: eliminazione annullata.');
  const r=await fetch('/api/admin/users/'+encodeURIComponent(uid),{method:'DELETE',headers:{'x-admin-pin':PIN}});
  let d={};
  try{d=await r.json();}catch(_){}
  if(!r.ok)return alert(d.error||('Errore eliminazione profilo (HTTP '+r.status+')'));
  const del=d.deleted||{};
  if(ACTIVE_UID===uid){
    ACTIVE_UID='';
    document.getElementById('userDetailCard').style.display='none';
  }
  alert('Profilo '+uid+' eliminato definitivamente!'+String.fromCharCode(10)+'Veicoli/targhe liberate: '+(del.vehicles||0)+' · Condivisioni P2 rimosse: '+(del.shares||0)+' · Stalli rimossi: '+(del.spots||0)+(del.preservedFamilySpots?(' · Stalli familiari preservati: '+del.preservedFamilySpots):''));
  loadUsers();
}
</script>

</body></html>`);
  });
};
