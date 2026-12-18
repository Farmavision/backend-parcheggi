const fs = require('fs');
const path = require('path');

const LOCAL_ZONES_FILE = path.join(__dirname, 'service_zones.json');

const PARAM_DEFAULTS = {
  initial_credits: 50,
  search_fee: 5,
  release_reward: 4,
  cancellation_penalty: 2,
  release_delta_minutes: 5,
  reservation_hold_minutes: 10,
  free_spot_ttl_minutes: 15,
  polling_interval_seconds: 5,
  search_radius_meters: 500,
  arrival_verification_meters: 25,
  self_booking_block_enabled: 0,
  geofence_enabled: 0,
  geofence_radius_m: 100,
  delta_gps_m: 150,
  t_grazia_min: 5,
  t_countdown_sec: 30,
  dt_countdown_min: 5,
  d_sgancio_m: 80,
  t_stallo_libero_sec: 60,
  t_stallo_forselibero_sec: 120,
  n_passi: 50,
  t0_passi_sec: 30,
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
    if (raw.fee_search !== undefined && raw.search_fee === undefined) params.search_fee = Number(raw.fee_search);
    if (raw.reward_release !== undefined && raw.release_reward === undefined) params.release_reward = Number(raw.reward_release);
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
        if (merged.search_fee !== undefined) merged.fee_search = Number(merged.search_fee);
        if (merged.release_reward !== undefined) merged.reward_release = Number(merged.release_reward);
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
.param-sec{margin-top:18px;margin-bottom:10px;padding-bottom:6px;border-bottom:2px solid #e2e8f0;color:#1b5e20;font-size:16px;font-weight:800}
.param-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(320px,1fr));gap:12px}
.param-box{background:#f8fafc;border:1px solid #e2e8f0;border-radius:10px;padding:12px;display:flex;flex-direction:column;justify-content:space-between}
.param-head{display:flex;justify-content:space-between;align-items:baseline;gap:8px;margin-bottom:6px}
.param-title{font-size:14px;font-weight:700;color:#0f172a}
.param-meta{font-size:11px;font-weight:700;color:#1565c0;background:#e3f2fd;padding:2px 7px;border-radius:10px;white-space:nowrap}
.param-desc{font-size:12px;line-height:1.45;color:#475569;margin:0 0 10px}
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

  <!-- TAB 3: PARAMETRI & ZONE -->
  <div id="tab_params" style="display:none">
    <div class="card"><h2>Limitazione Zone Geografiche</h2><label><input type="checkbox" id="geofence_enabled"> Attiva funzionamento SOLO nelle zone abilitate</label>
    <div id="zonesList"></div><hr><div class="grid"><div><label>Nome Zona</label><input id="zName" type="text" placeholder="Es. Roma - Tuscolano"></div><div><label>Raggio (km)</label><input id="zRad" type="number" step="0.1" value="1.5"></div><div><label>Latitudine</label><input id="zLat" type="number" step="0.00001"></div><div><label>Longitudine</label><input id="zLon" type="number" step="0.00001"></div></div><br><button class="sec" onclick="addZone()">+ Aggiungi Zona</button></div>
    <div class="card"><h2>Parametri Operativi &amp; Algoritmo</h2><p style="margin-top:0;font-size:13px;color:#475569">Ogni modifica viene salvata su database e applicata al backend e all\'app. I badge blu indicano default e range consigliato.</p><div id="paramsGrid"></div></div>
    <button onclick="saveAll()" style="width:100%;font-size:16px">Salva Tutte le Impostazioni</button>
  </div>
</div>

<script>
let PIN='', CFG={params:{},zones:[]}, ACTIVE_UID='';
const PARAM_SECTIONS=[
  {
    title:'1. Algoritmo Rilascio, Geofence & Stato In Auto',
    items:[
      {k:'n_passi',title:'Npassi — Soglia passi uscita Casa/Lavoro',meta:'Default: 50 | Range: 5–500',desc:'Numero di passi consecutivi necessari, quando il Wi-Fi Casa/Lavoro è scollegato, per sbloccare lo stato stazionario in "In Movimento" e attivare il Trigger 1 di richiesta rilascio.'},
      {k:'t0_passi_sec',title:'T0passi — Reset contatore passi ancorati (s)',meta:'Default: 30s | Range: 5–300s',desc:'Tempo di inattività dopo il quale il contatore dei passi ancorati a Casa/Lavoro (Npassi) si azzera automaticamente se l’utente smette di camminare.'},
      {k:'geofence_radius_m',title:'Rgeofence — Raggio Geofence auto (m)',meta:'Default: 100m | Range: 20–2000m',desc:'Raggio circolare attorno allo stallo parcheggiato entro cui scatta il Trigger 2 di richiesta rilascio (e rete di sicurezza se la 1ª notifica da Casa è stata ignorata).'},
      {k:'delta_gps_m',title:'DeltaGps — Fascia radar GPS alta precisione (m)',meta:'Default: 150m | Range: 50–500m',desc:'Margine esterno al Geofence (Rgeofence + DeltaGps) entro cui il servizio passa dal GPS a risparmio energetico al GPS ad alta precisione (Mode 2) per rilevare l’ingresso e aggiornare i minuti live.'},
      {k:'t_grazia_min',title:'Tgrazia — Grazia post-sosta & Silenzio post-NEGA (min)',meta:'Default: 5m | Range: 1–60m',desc:'Duplice utilizzo: (1) Post-parcheggio: sospende Trigger 2 e Precision Gate vicino allo stallo appena registrato, con riarmo anticipato uscendo oltre Rgeofence + 50m o rientrando sotto Wi-Fi fisso per 30s; (2) Post-rifiuto ("Nega / Non parto"): attiva un silenzio temporale assoluto di Tgrazia minuti su tutte le notifiche di rilascio e sul Precision Gate (P1/P2), ignorando il riarmo spaziale mentre cammini vicino alle auto (resta sempre attivo il rilevamento di ripartenza reale via Bluetooth, Ricarica o GPS).'},
      {k:'t_countdown_sec',title:'Tcountdown — Countdown ripartenza In Auto (s)',meta:'Default: 30s | Range: 5–120s',desc:'Durata dell’avviso full-screen "Il sistema ha rilevato la ripartenza" (solo tasto NEGA) quando entra lo stato In Auto (Bluetooth, Ricarica USB/Qi/12V o GPS). A 0 conferma e libera lo stallo in FREE.'},
      {k:'dt_countdown_min',title:'DTcountdown — Pausa post-NEGA e sonda GPS (min)',meta:'Default: 5m | Range: 1–60m',desc:'Pausa del rilevamento Solo-GPS dopo aver premuto NEGA sul countdown ripartenza. Allo scadere avvia una sonda GPS ad alta precisione (max 60s): al primo fix > 10 km/h spegne il GPS, resta in MOVING e rinnova DTcountdown; altrimenti riarma il sistema.'},
      {k:'d_sgancio_m',title:'Dsgancio — Distanza sgancio Co-Movimento (m)',meta:'Default: 80m | Range: 40–300m',desc:'Distanza massima tra due utenti con targa condivisa per mantenere lo stato agganciato "In movimento con [X]". Se uno spot-check GPS supera Dsgancio, il profilo dormiente si sgancia.'}
    ]
  },
  {
    title:'2. Ciclo Icone Mappa (Stallo Liberato FREE)',
    items:[
      {k:'t_stallo_libero_sec',title:'Tstallo_libero — Durata P verde lampeggiante (s)',meta:'Default: 60s | Range: 10–600s',desc:'Secondi durante i quali lo stallo appena liberato (FREE) appare sulla mappa come segnaposto "P" verde lampeggiante (alta probabilità che sia ancora disponibile).'},
      {k:'t_stallo_forselibero_sec',title:'Tstallo_forselibero — Durata icona rossa ? (s)',meta:'Default: 120s | Range: 10–900s',desc:'Secondi successivi a Tstallo_libero in cui lo stallo passa a icona rossa con "?" (forse occupato da terzi non iscritti). Scaduta la somma dei due tempi, lo stallo viene rimosso dalla mappa.'}
    ]
  },
  {
    title:'3. Ricerca, Prenotazione & Verifiche Server',
    items:[
      {k:'search_radius_meters',title:'Raggio ricerca parcheggi (m)',meta:'Default: 500m',desc:'Distanza massima predefinita attorno alla posizione dell’utente usata da "Cerca Parcheggio" per mostrare stalli in rilascio o liberi.'},
      {k:'release_delta_minutes',title:'Preavviso uscita / Verifica rilascio (min)',meta:'Default: 5m',desc:'Finestra massima (verification_deadline) concessa allo stallo in stato LEAVING_SOON prima che il sistema consideri scaduto il mancato rilascio.'},
      {k:'reservation_hold_minutes',title:'Max attesa prenotazione (min)',meta:'Default: 10m',desc:'Tempo massimo in cui una prenotazione stallo rimane bloccata a favore dell’utente che ha prenotato prima di decadere automaticamente.'},
      {k:'arrival_verification_meters',title:'Tolleranza GPS arrivo allo stallo (m)',meta:'Default: 35m',desc:'Distanza GPS entro la quale il sistema considera confermato l’arrivo dell’utente prenotante sul posto auto.'},
      {k:'polling_interval_seconds',title:'Intervallo polling stato (s)',meta:'Default: 15s',desc:'Frequenza di aggiornamento periodico dello stato stalli tra app e backend.'},
      {k:'free_spot_ttl_minutes',title:'TTL pulizia stalli liberi backoffice (min)',meta:'Default: 15m',desc:'Soglia di sicurezza usata dalla pulizia periodica del database per rimuovere eventuali record FREE residui.'}
    ]
  },
  {
    title:'4. Economia, Crediti & Regole Antifrode',
    items:[
      {k:'initial_credits',title:'Crediti iniziali nuovo utente',meta:'Default: 50 cr',desc:'Saldo crediti assegnato automaticamente alla prima creazione del profilo di un nuovo utente.'},
      {k:'search_fee',title:'Costo prenotazione stallo (crediti)',meta:'Default: 5 cr',desc:'Crediti scalati all’utente quando conferma la prenotazione di un parcheggio su "Cerca Parcheggio".'},
      {k:'release_reward',title:'Premio rilascio stallo (crediti)',meta:'Default: 4–10 cr',desc:'Crediti accreditati all’utente che libera effettivamente lo stallo (passaggio a FREE confermato).'},
      {k:'cancellation_penalty',title:'Penale annullamento / falso rilascio (crediti)',meta:'Default: 15 cr',desc:'Crediti detratti in caso di annullamento tardivo o mancata liberazione dello stallo oltre la scadenza di verifica.'},
      {k:'self_booking_block_enabled',title:'Blocco auto-prenotazione (1 = Sì, 0 = No)',meta:'Default: 1',desc:'Se impostato a 1 impedisce a un utente di prenotare il proprio stesso stallo; impostare a 0 solo durante i test con un singolo dispositivo.'}
    ]
  }
];
const ALL_PARAM_KEYS=PARAM_SECTIONS.flatMap(sec=>sec.items.map(it=>it.k));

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

async function loadConfig(){
  const r=await fetch('/api/admin/config');
  CFG=await r.json();
  document.getElementById('geofence_enabled').checked=Number(CFG.params.geofence_enabled)===1;
  const g=document.getElementById('paramsGrid');g.innerHTML='';
  for(const sec of PARAM_SECTIONS){
    let h='<div class="param-sec">'+esc(sec.title)+'</div><div class="param-grid">';
    for(const it of sec.items){
      const val=(CFG.params[it.k]??0);
      h+='<div class="param-box"><div><div class="param-head"><span class="param-title">'+esc(it.title)+'</span><span class="param-meta">'+esc(it.meta)+'</span></div><p class="param-desc">'+esc(it.desc)+'</p></div><input type="number" id="p_'+it.k+'" value="'+val+'"></div>';
    }
    h+='</div>';
    g.innerHTML+=h;
  }
  renderZones();
}
function renderZones(){
  const el=document.getElementById('zonesList');el.innerHTML='';
  CFG.zones.forEach((z,i)=>{
    el.innerHTML+='<div class="zone"><div><input type="checkbox" '+(z.active?'checked':'')+' onchange="CFG.zones['+i+'].active=this.checked"> <b>'+esc(z.name)+'</b> ('+z.lat+', '+z.lon+' · '+z.radius_km+' km)</div><button class="del" onclick="CFG.zones.splice('+i+',1);renderZones()">Elimina</button></div>';
  });
}
function addZone(){
  const name=document.getElementById('zName').value.trim(),lat=parseFloat(document.getElementById('zLat').value),lon=parseFloat(document.getElementById('zLon').value),radius_km=parseFloat(document.getElementById('zRad').value)||1.5;
  if(!name||!isFinite(lat)||!isFinite(lon))return alert('Compila nome e coordinate');
  CFG.zones.push({id:'z_'+Date.now(),name,lat,lon,radius_km,active:true});renderZones();
}
async function saveAll(){
  CFG.params.geofence_enabled=document.getElementById('geofence_enabled').checked?1:0;
  for(const k of ALL_PARAM_KEYS){CFG.params[k]=Number(document.getElementById('p_'+k).value);}
  const r=await fetch('/api/admin/config',{method:'POST',headers:{'Content-Type':'application/json','x-admin-pin':PIN},body:JSON.stringify(CFG)});
  if(r.ok)alert('Configurazione salvata!');else alert('Errore salvataggio');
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
<script id="kretro-web-admin-v1">
(function(){
  function parseKRetro(v){
    var n = parseFloat(String(v == null ? '1' : v).replace(',', '.'));
    if (isNaN(n)) n = 1.0;
    return Math.round(Math.max(0, Math.min(2.5, n)) * 1000) / 1000;
  }
  function ensureKRetroInput(){
    var existing = document.querySelector('[name="k_retro_proiezione_parcheggio"], #k_retro_proiezione_parcheggio, [data-key="k_retro_proiezione_parcheggio"], [data-setting="k_retro_proiezione_parcheggio"]');
    if (existing) {
      existing.setAttribute('step', '0.05');
      existing.setAttribute('min', '0');
      existing.setAttribute('max', '2.5');
      return existing;
    }
    var anchor = document.querySelector('[name="t_countdown_sec"], #t_countdown_sec, [data-key="t_countdown_sec"], [data-setting="t_countdown_sec"], [name="auto_release_delay_s"], #auto_release_delay_s, [data-key="auto_release_delay_s"], [name="reward_release"], #reward_release');
    if (!anchor) {
      var inputs = Array.from(document.querySelectorAll('input[type="number"]'));
      anchor = inputs.length ? inputs[inputs.length - 1] : null;
    }
    if (!anchor) return null;
    var wrap = anchor.closest('.form-group, .field, .param-item, .setting-row, tr, div') || anchor.parentElement;
    if (!wrap || !wrap.parentElement) return null;
    var clone = wrap.cloneNode(true);
    var inp = clone.querySelector('input');
    if (!inp) return null;
    inp.id = 'k_retro_proiezione_parcheggio';
    inp.name = 'k_retro_proiezione_parcheggio';
    inp.setAttribute('data-key', 'k_retro_proiezione_parcheggio');
    inp.setAttribute('data-setting', 'k_retro_proiezione_parcheggio');
    inp.setAttribute('type', 'number');
    inp.setAttribute('step', '0.05');
    inp.setAttribute('min', '0');
    inp.setAttribute('max', '2.5');
    inp.value = window.__kRetroCachedVal != null ? String(window.__kRetroCachedVal) : '1';
    var lbl = clone.querySelector('label, th, td:first-child, .label, strong, span');
    if (lbl && lbl !== inp) {
      lbl.textContent = 'K retro proiezione parcheggio (default 1.0, 0-2.5)';
    }
    var small = clone.querySelector('small, .hint, .desc, p');
    if (small && small !== lbl) {
      small.textContent = 'Fattore sperimentale amplificazione retro-proiezione punto parcheggio (0 = disattivato, 1 = 1:1).';
    }
    wrap.parentElement.insertBefore(clone, wrap.nextSibling);
    return inp;
  }
  var origFetch = window.fetch;
  if (origFetch) {
    window.fetch = function(input, init){
      var url = typeof input === 'string' ? input : (input && input.url ? input.url : '');
      if (url.indexOf('/api/admin/settings') !== -1 && init && String(init.method || 'GET').toUpperCase() === 'POST' && init.body) {
        try {
          var el = ensureKRetroInput();
          var bodyObj = JSON.parse(init.body);
          if (el) bodyObj.k_retro_proiezione_parcheggio = parseKRetro(el.value);
          else if (bodyObj.k_retro_proiezione_parcheggio != null) bodyObj.k_retro_proiezione_parcheggio = parseKRetro(bodyObj.k_retro_proiezione_parcheggio);
          init = Object.assign({}, init, { body: JSON.stringify(bodyObj) });
        } catch (_e) {}
      }
      var p = origFetch.apply(this, [input, init]);
      if (url.indexOf('/api/admin/settings') !== -1 && (!init || String(init.method || 'GET').toUpperCase() === 'GET')) {
        p.then(function(r){ return r.clone().json(); }).then(function(d){
          var src = (d && d.settings) ? d.settings : d;
          if (src && src.k_retro_proiezione_parcheggio != null) {
            window.__kRetroCachedVal = src.k_retro_proiezione_parcheggio;
            var el = ensureKRetroInput();
            if (el) el.value = String(src.k_retro_proiezione_parcheggio);
          } else {
            ensureKRetroInput();
          }
        }).catch(function(){});
      }
      return p;
    };
  }
  document.addEventListener('DOMContentLoaded', function(){ setTimeout(ensureKRetroInput, 350); });
  setInterval(ensureKRetroInput, 2000);
})();
</script>

<script id="live-notifs-web-admin-v1">
(function(){
  var NOTIF_SPECS = [
    { key: 'home_exit_release', label: '1. Uscita da Casa/Lavoro (dopo Npassi)', hint: 'Avviso prioritario all’uscita da casa o lavoro.', defTitle: "Stai andando a prendere l’auto?", defBody: "Hai appena lasciato casa o lavoro. Conferma se stai per liberare il tuo parcheggio." },
    { key: 'geofence_release', label: '2. Avvicinamento Auto (Geofence)', hint: 'Rete di sicurezza quando entri entro Rgeofence dall’auto.', defTitle: "Stai lasciando il parcheggio?", defBody: "Ti stai avvicinando alla tua auto. Conferma per segnalare lo stallo in rilascio." },
    { key: 'departure_countdown', label: '3. Ripartenza In Auto (Tcountdown + Full-Screen)', hint: 'Supporta il segnaposto {sec} per i secondi residui.', defTitle: "Il sistema ha rilevato la ripartenza", defBody: "Conferma automatica tra {sec}s • Premi NEGA se non sei in auto." },
    { key: 'unknown_wifi', label: '4. Nuova Rete Wi-Fi Sconosciuta', hint: 'Supporta il segnaposto {ssid} per il nome della rete.', defTitle: "Nuova rete Wi-Fi: {ssid}", defBody: "È Casa o Lavoro?" },
    { key: 'departure_released', label: '5. Conferma Parcheggio Liberato (Silenziosa)', hint: 'Notifica silenziosa (senza suono né vibrazione) a rilascio completato.', defTitle: "Parcheggio liberato", defBody: "Segnaposto P attivato sulla mappa: stallo segnalato come libero." }
  ];

  function ensureNotifPanel(){
    var panel = document.getElementById('live-notifications-panel');
    if (panel) return panel;
    var saveBtn = document.querySelector('button[onclick*="saveAll"]');
    if (!saveBtn || !saveBtn.parentElement) return null;
    panel = document.createElement('div');
    panel.id = 'live-notifications-panel';
    panel.style.cssText = 'margin:18px 0;padding:16px;border:1px solid #cbd5e1;border-radius:10px;background:#f8fafc;';
    var html = '<h3 style="margin:0 0 6px 0;font-size:16px;color:#0f172a;">Notifiche di Sistema (Modificabili Live)</h3>' +
      '<p style="margin:0 0 14px 0;font-size:12px;color:#475569;">Le modifiche vengono applicate automaticamente sui telefoni entro 45s senza rigenerare l’APK.</p>';
    NOTIF_SPECS.forEach(function(s){
      var cached = (window.__liveNotifsCache && window.__liveNotifsCache[s.key]) || {};
      var tVal = (cached.title || s.defTitle).replace(/"/g, '&quot;');
      var bVal = (cached.body || s.defBody).replace(/</g, '&lt;').replace(/>/g, '&gt;');
      html += '<div style="margin-bottom:12px;padding:10px;background:#fff;border:1px solid #e2e8f0;border-radius:8px;">' +
        '<div style="font-weight:700;font-size:13px;color:#1e293b;margin-bottom:2px;">' + s.label + '</div>' +
        '<div style="font-size:11px;color:#64748b;margin-bottom:8px;">' + s.hint + '</div>' +
        '<label style="display:block;font-size:11px;font-weight:600;margin-bottom:2px;">Titolo</label>' +
        '<input type="text" id="notif_' + s.key + '_title" value="' + tVal + '" style="width:100%;box-sizing:border-box;padding:7px 9px;margin-bottom:6px;border:1px solid #cbd5e1;border-radius:6px;" />' +
        '<label style="display:block;font-size:11px;font-weight:600;margin-bottom:2px;">Testo</label>' +
        '<textarea id="notif_' + s.key + '_body" rows="2" style="width:100%;box-sizing:border-box;padding:7px 9px;border:1px solid #cbd5e1;border-radius:6px;font-family:inherit;">' + bVal + '</textarea>' +
      '</div>';
    });
    panel.innerHTML = html;
    saveBtn.parentElement.insertBefore(panel, saveBtn);
    return panel;
  }

  function applyNotifsToInputs(notifs){
    if (!notifs || typeof notifs !== 'object') return;
    window.__liveNotifsCache = notifs;
    ensureNotifPanel();
    NOTIF_SPECS.forEach(function(s){
      var item = notifs[s.key];
      if (!item) return;
      var tEl = document.getElementById('notif_' + s.key + '_title');
      var bEl = document.getElementById('notif_' + s.key + '_body');
      if (tEl && item.title) tEl.value = item.title;
      if (bEl && item.body) bEl.value = item.body;
    });
  }

  function collectNotifsFromInputs(){
    var panel = ensureNotifPanel();
    if (!panel) return null;
    var out = {};
    NOTIF_SPECS.forEach(function(s){
      var tEl = document.getElementById('notif_' + s.key + '_title');
      var bEl = document.getElementById('notif_' + s.key + '_body');
      out[s.key] = {
        title: (tEl && tEl.value.trim()) ? tEl.value.trim() : s.defTitle,
        body: (bEl && bEl.value.trim()) ? bEl.value.trim() : s.defBody
      };
    });
    return out;
  }

  var prevFetch = window.fetch;
  if (prevFetch) {
    window.fetch = function(input, init){
      var url = typeof input === 'string' ? input : (input && input.url ? input.url : '');
      if (url.indexOf('/api/admin/settings') !== -1 && init && String(init.method || 'GET').toUpperCase() === 'POST' && init.body) {
        try {
          var bodyObj = JSON.parse(init.body);
          var collected = collectNotifsFromInputs();
          if (collected) bodyObj.notifications = collected;
          init = Object.assign({}, init, { body: JSON.stringify(bodyObj) });
        } catch (_e) {}
      }
      var p = prevFetch.apply(this, [input, init]);
      if (url.indexOf('/api/admin/settings') !== -1 && (!init || String(init.method || 'GET').toUpperCase() === 'GET')) {
        p.then(function(r){ return r.clone().json(); }).then(function(d){
          var src = (d && d.settings) ? d.settings : d;
          if (src && src.notifications) applyNotifsToInputs(src.notifications);
          else ensureNotifPanel();
        }).catch(function(){});
      }
      return p;
    };
  }
  document.addEventListener('DOMContentLoaded', function(){ setTimeout(ensureNotifPanel, 450); });
  setInterval(ensureNotifPanel, 2500);
})();
</script>

<script id="gps-departure-web-admin-v1">
(function(){
  function clampNum(v, minV, maxV, defV, dec){
    var n = parseFloat(String(v == null ? defV : v).replace(',', '.'));
    if (isNaN(n)) n = defV;
    n = Math.max(minV, Math.min(maxV, n));
    var f = Math.pow(10, dec || 0);
    return Math.round(n * f) / f;
  }
  function ensureGpsDepPanel(){
    var panel = document.getElementById('gps-departure-params-panel');
    if (panel) return panel;
    var anchor = document.getElementById('live-notifications-panel') || document.querySelector('button[onclick*="saveAll"]');
    if (!anchor || !anchor.parentElement) return null;
    var c = window.__gpsDepCache || {};
    var vMin = c.v_min_ripartenza_kmh != null ? c.v_min_ripartenza_kmh : 10;
    var nMis = c.n_misure_ripartenza != null ? c.n_misure_ripartenza : 3;
    var dMin = c.d_min_ripartenza_m != null ? c.d_min_ripartenza_m : 25;
    var rPros = c.r_prossimita_stallo_m != null ? c.r_prossimita_stallo_m : 30;
    var tImb = c.t_imbarco_auto_sec != null ? c.t_imbarco_auto_sec : 180;
    panel = document.createElement('div');
    panel.id = 'gps-departure-params-panel';
    panel.style.cssText = 'margin:18px 0;padding:16px;border:1px solid #93c5fd;border-radius:10px;background:#eff6ff;';
    panel.innerHTML =
      '<h3 style="margin:0 0 6px 0;font-size:16px;color:#1e3a8a;">Prontezza Ripartenza Solo-GPS (Senza BT / Ricarica)</h3>' +
      '<p style="margin:0 0 12px 0;font-size:12px;color:#334155;">Attivi solo quando mancano Bluetooth Auto e cavo di ricarica: avvia la verifica a Vmin e conferma dopo N misurazioni consecutive e Dmin metri.</p>' +
      '<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(210px,1fr));gap:10px;">' +
        '<div style="background:#fff;padding:10px;border:1px solid #bfdbfe;border-radius:8px;">' +
          '<label style="display:block;font-size:12px;font-weight:700;color:#1e293b;margin-bottom:4px;">Velocità minima analisi (km/h)</label>' +
          '<input type="number" id="param_v_min_ripartenza_kmh" min="6" max="25" step="0.5" value="' + vMin + '" style="width:100%;box-sizing:border-box;padding:7px;border:1px solid #cbd5e1;border-radius:6px;" />' +
          '<small style="display:block;margin-top:4px;font-size:11px;color:#64748b;">Default: 10 km/h (6-25). Soglia Doppler di aggancio.</small>' +
        '</div>' +
        '<div style="background:#fff;padding:10px;border:1px solid #bfdbfe;border-radius:8px;">' +
          '<label style="display:block;font-size:12px;font-weight:700;color:#1e293b;margin-bottom:4px;">Misurazioni consecutive conferma</label>' +
          '<input type="number" id="param_n_misure_ripartenza" min="2" max="8" step="1" value="' + nMis + '" style="width:100%;box-sizing:border-box;padding:7px;border:1px solid #cbd5e1;border-radius:6px;" />' +
          '<small style="display:block;margin-top:4px;font-size:11px;color:#64748b;">Default: 3 fix consecutivi (2 = rapido, 4-5 = prudente).</small>' +
        '</div>' +
        '<div style="background:#fff;padding:10px;border:1px solid #bfdbfe;border-radius:8px;">' +
          '<label style="display:block;font-size:12px;font-weight:700;color:#1e293b;margin-bottom:4px;">Spostamento minimo conferma (m)</label>' +
          '<input type="number" id="param_d_min_ripartenza_m" min="10" max="100" step="5" value="' + dMin + '" style="width:100%;box-sizing:border-box;padding:7px;border:1px solid #cbd5e1;border-radius:6px;" />' +
          '<small style="display:block;margin-top:4px;font-size:11px;color:#64748b;">Default: 25 m (10-100). Distanza netta dallo stallo/sosta.</small>' +
        '</div>' +
        '<div style="background:#fff;padding:10px;border:1px solid #bfdbfe;border-radius:8px;">' +
          '<label style="display:block;font-size:12px;font-weight:700;color:#1e293b;margin-bottom:4px;">Raggio prossimità stallo P1/P2 (m)</label>' +
          '<input type="number" id="param_r_prossimita_stallo_m" min="10" max="80" step="5" value="' + rPros + '" style="width:100%;box-sizing:border-box;padding:7px;border:1px solid #cbd5e1;border-radius:6px;" />' +
          '<small style="display:block;margin-top:4px;font-size:11px;color:#64748b;">Default: 30 m (10-80). Certifica arrivo all&#39;auto e arma imbarco.</small>' +
        '</div>' +
        '<div style="background:#fff;padding:10px;border:1px solid #bfdbfe;border-radius:8px;">' +
          '<label style="display:block;font-size:12px;font-weight:700;color:#1e293b;margin-bottom:4px;">Finestra imbarco cruscotto (sec)</label>' +
          '<input type="number" id="param_t_imbarco_auto_sec" min="30" max="600" step="15" value="' + tImb + '" style="width:100%;box-sizing:border-box;padding:7px;border:1px solid #cbd5e1;border-radius:6px;" />' +
          '<small style="display:block;margin-top:4px;font-size:11px;color:#64748b;">Default: 180 s (30-600). Mantiene caldo il GPS da fermo in auto.</small>' +
        '</div>' +
      '</div>';
    anchor.parentElement.insertBefore(panel, anchor);
    return panel;
  }
  function applyGpsDepValues(src){
    if (!src || typeof src !== 'object') return;
    window.__gpsDepCache = src;
    ensureGpsDepPanel();
    var elV = document.getElementById('param_v_min_ripartenza_kmh');
    var elN = document.getElementById('param_n_misure_ripartenza');
    var elD = document.getElementById('param_d_min_ripartenza_m');
    var elR = document.getElementById('param_r_prossimita_stallo_m');
    var elT = document.getElementById('param_t_imbarco_auto_sec');
    if (elV && src.v_min_ripartenza_kmh != null) elV.value = String(src.v_min_ripartenza_kmh);
    if (elN && src.n_misure_ripartenza != null) elN.value = String(src.n_misure_ripartenza);
    if (elD && src.d_min_ripartenza_m != null) elD.value = String(src.d_min_ripartenza_m);
    if (elR && src.r_prossimita_stallo_m != null) elR.value = String(src.r_prossimita_stallo_m);
    if (elT && src.t_imbarco_auto_sec != null) elT.value = String(src.t_imbarco_auto_sec);
  }
  var prevFetch = window.fetch;
  if (prevFetch) {
    window.fetch = function(input, init){
      var url = typeof input === 'string' ? input : (input && input.url ? input.url : '');
      if (url.indexOf('/api/admin/settings') !== -1 && init && String(init.method || 'GET').toUpperCase() === 'POST' && init.body) {
        try {
          ensureGpsDepPanel();
          var bodyObj = JSON.parse(init.body);
          var elV = document.getElementById('param_v_min_ripartenza_kmh');
          var elN = document.getElementById('param_n_misure_ripartenza');
          var elD = document.getElementById('param_d_min_ripartenza_m');
          var elR = document.getElementById('param_r_prossimita_stallo_m');
          var elT = document.getElementById('param_t_imbarco_auto_sec');
          if (elV) bodyObj.v_min_ripartenza_kmh = clampNum(elV.value, 6, 25, 10, 1);
          if (elN) bodyObj.n_misure_ripartenza = clampNum(elN.value, 2, 8, 3, 0);
          if (elD) bodyObj.d_min_ripartenza_m = clampNum(elD.value, 10, 100, 25, 0);
          if (elR) bodyObj.r_prossimita_stallo_m = clampNum(elR.value, 10, 80, 30, 0);
          if (elT) bodyObj.t_imbarco_auto_sec = clampNum(elT.value, 30, 600, 180, 0);
          init = Object.assign({}, init, { body: JSON.stringify(bodyObj) });
        } catch (_e) {}
      }
      var p = prevFetch.apply(this, [input, init]);
      if (url.indexOf('/api/admin/settings') !== -1 && (!init || String(init.method || 'GET').toUpperCase() === 'GET')) {
        p.then(function(r){ return r.clone().json(); }).then(function(d){
          var src = (d && d.settings) ? d.settings : d;
          applyGpsDepValues(src);
        }).catch(function(){});
      }
      return p;
    };
  }
  document.addEventListener('DOMContentLoaded', function(){ setTimeout(ensureGpsDepPanel, 500); });
  setInterval(ensureGpsDepPanel, 2500);
})();
</script>
<script>
(function(){
  if (window.__schedAdminInjectedV2) return;
  window.__schedAdminInjectedV2 = true;
  var NUM_FIELDS = [
    ['fin_rilascio_min','Fin_rilascio — Ampiezza finestra (min)',5,180,30],
    ['r_geofence_rilascioprogrammato_m','Rgeofence_rilascioprogrammato (m)',200,3000,1000],
    ['reward_sched_today','Premio crediti OGGI',0,100,5],
    ['reward_sched_recurring','Premio crediti RICORRENTE',0,100,5],
    ['sched_pre_notify_min','Anticipo pre-notifica (min)',5,60,15],
    ['sched_postpone_step_min','Step Posticipa (min)',5,60,15],
    ['sched_max_eta_cancel_min','Soglia Max ETA rollback (min)',5,60,20],
    ['sched_eta_alert_delta_min','Delta avviso ritardo ETA (min)',2,15,4]
  ];
  var STR_FIELDS = [
    ['label_sched_main','Etichetta Tasto Pagina Utente','Rilascio programmato',36],
    ['label_sched_find_car','Etichetta Tasto Trova la mia auto','Rilascio parcheggio programmato',42],
    ['label_sched_today','Etichetta Scheda 1 (Oggi)','Programma rilascio parcheggio oggi',48],
    ['label_sched_recurring','Etichetta Scheda 2 (Ricorrente)','Programma rilascio parcheggio ricorrente',48],
    ['sched_pre_notify_title','Pre-notifica — Titolo','Rilascio parcheggio programmato',40],
    ['sched_pre_notify_body','Pre-notifica — Testo ({window_start}, {window_end})','Confermi che stai per liberare il parcheggio nella fascia {window_start}–{window_end}?',180],
    ['sched_pre_notify_btn_confirm','Bottone Conferma (max 16)','Conferma',16],
    ['sched_pre_notify_btn_postpone','Bottone Posticipa ({postpone_min})','Posticipa +{postpone_min}m',32],
    ['sched_pre_notify_btn_cancel','Bottone Annulla (max 16)','Annulla',16],
    ['sched_pin_unconfirmed_msg','Banner PIN "?" (rilascio non confermato)','Aggiornamento: rilascio parcheggio non confermato',140],
    ['sched_pin_soon_msg','Banner PIN arancione vuoto (liberato a breve)','Il parcheggio sarà liberato a breve',140]
  ];
  var cache = {};
  var fetchedOnce = false;
  function clampInt(v, lo, hi, def) {
    var n = parseInt(v, 10);
    return isNaN(n) ? def : Math.max(lo, Math.min(hi, n));
  }
  function collectPayload(obj) {
    NUM_FIELDS.forEach(function(f){
      var el = document.getElementById('sched_' + f[0]);
      if (el) obj[f[0]] = clampInt(el.value, f[2], f[3], f[4]);
    });
    var sel = document.getElementById('sched_timeout_mode');
    if (sel) obj.sched_pre_notify_timeout_mode = sel.value;
    STR_FIELDS.forEach(function(f){
      var el = document.getElementById('sched_' + f[0]);
      if (el && el.value.trim()) obj[f[0]] = el.value.trim().slice(0, f[3]);
    });
    return obj;
  }
  function fillInputs(src) {
    if (!src || typeof src !== 'object') return;
    cache = Object.assign({}, cache, src);
    NUM_FIELDS.forEach(function(f){
      var el = document.getElementById('sched_' + f[0]);
      if (el && src[f[0]] != null) el.value = String(src[f[0]]);
    });
    var sel = document.getElementById('sched_timeout_mode');
    if (sel && src.sched_pre_notify_timeout_mode) sel.value = String(src.sched_pre_notify_timeout_mode);
    STR_FIELDS.forEach(function(f){
      var el = document.getElementById('sched_' + f[0]);
      if (el && src[f[0]] != null) el.value = String(src[f[0]]);
    });
  }
  function buildCard() {
    var box = document.createElement('div');
    box.id = 'sched_release_admin_card';
    box.style.cssText = 'margin:18px 0;padding:16px;border:2px solid #fb923c;border-radius:10px;background:#fff7ed;';
    var html = '<h3 style="margin:0 0 12px 0;color:#9a3412;font-size:16px;">Rilascio Programmato — Parametri, Premi Crediti, Notifiche &amp; Tasti</h3>';
    html += '<div style="font-size:12px;font-weight:700;color:#7c2d12;margin-bottom:8px;text-transform:uppercase;">Parametri Operativi &amp; Premi Crediti</div>';
    html += '<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(200px,1fr));gap:10px;">';
    NUM_FIELDS.forEach(function(f){
      html += '<div><label style="display:block;font-size:12px;font-weight:600;margin-bottom:4px;color:#1e293b;">' + f[1] + '</label>' +
              '<input type="number" id="sched_' + f[0] + '" min="' + f[2] + '" max="' + f[3] + '" value="' + f[4] + '" style="width:100%;box-sizing:border-box;padding:7px;border:1px solid #cbd5e1;border-radius:6px;background:#fff;" /></div>';
    });
    html += '<div><label style="display:block;font-size:12px;font-weight:600;margin-bottom:4px;color:#1e293b;">Timeout Pre-notifica</label>' +
            '<select id="sched_timeout_mode" style="width:100%;box-sizing:border-box;padding:7px;border:1px solid #cbd5e1;border-radius:6px;background:#fff;">' +
            '<option value="EXIT_ONLY_FALLBACK">EXIT_ONLY_FALLBACK</option><option value="PROCEED_WINDOW">PROCEED_WINDOW</option><option value="SKIP_TODAY">SKIP_TODAY</option></select></div>';
    html += '</div><div style="font-size:12px;font-weight:700;color:#7c2d12;margin:14px 0 8px 0;text-transform:uppercase;">Etichette Tasti App &amp; Testi Pre-Notifica</div>';
    html += '<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(250px,1fr));gap:10px;">';
    STR_FIELDS.forEach(function(f){
      html += '<div><label style="display:block;font-size:12px;font-weight:600;margin-bottom:4px;color:#1e293b;">' + f[1] + '</label>' +
              '<input type="text" id="sched_' + f[0] + '" maxlength="' + f[3] + '" value="' + f[2].replace(/"/g,'&quot;') + '" style="width:100%;box-sizing:border-box;padding:7px;border:1px solid #cbd5e1;border-radius:6px;background:#fff;" /></div>';
    });
    html += '</div><div style="margin-top:14px;display:flex;align-items:center;gap:12px;flex-wrap:wrap;">' +
            '<button type="button" id="btn_save_sched_only" style="padding:9px 16px;background:#ea580c;color:#fff;border:none;border-radius:6px;font-weight:700;cursor:pointer;">Salva Rilascio Programmato, Notifiche &amp; Tasti</button>' +
            '<span id="sched_save_msg" style="font-size:12px;font-weight:600;color:#166534;"></span></div>';
    box.innerHTML = html;
    box.querySelector('#btn_save_sched_only').addEventListener('click', function(){
      var msg = document.getElementById('sched_save_msg');
      msg.style.color = '#166534';
      msg.textContent = 'Salvataggio in corso...';
      fetch('/api/admin/settings', { method:'POST', headers:{'Content-Type':'application/json'}, body: JSON.stringify(collectPayload({})) })
        .then(function(r){ return r.json(); })
        .then(function(d){ if (d && d.settings) fillInputs(d.settings); msg.textContent = 'Salvato sul server!'; })
        .catch(function(){ msg.style.color='#b91c1c'; msg.textContent = 'Errore salvataggio'; });
    });
    return box;
  }
  function placeCardInParamsTab() {
    var tabParams = document.getElementById('tab_params');
    if (!tabParams) return;
    var box = document.getElementById('sched_release_admin_card') || buildCard();
    var ref = document.getElementById('param_v_min_ripartenza_kmh');
    var refBox = ref ? (ref.closest('div[style*="border"]') || ref.parentElement) : null;
    var notifPanel = document.getElementById('live-notifications-panel');
    if (refBox && tabParams.contains(refBox) && refBox.parentElement) {
      if (box.previousElementSibling !== refBox) refBox.insertAdjacentElement('afterend', box);
    } else if (notifPanel && tabParams.contains(notifPanel) && notifPanel.parentElement) {
      if (box.previousElementSibling !== notifPanel) notifPanel.insertAdjacentElement('afterend', box);
    } else if (!tabParams.contains(box)) {
      tabParams.appendChild(box);
    }
    fillInputs(cache);
    if (!fetchedOnce) {
      fetchedOnce = true;
      fetch('/api/admin/settings').then(function(r){ return r.json(); }).then(function(d){
        fillInputs(d && d.settings ? d.settings : d);
      }).catch(function(){});
    }
  }
  var origFetch = window.fetch;
  window.fetch = function(input, init) {
    var url = typeof input === 'string' ? input : (input && input.url ? input.url : '');
    if (url.indexOf('/api/admin/settings') !== -1 && init && String(init.method || 'GET').toUpperCase() === 'POST' && typeof init.body === 'string') {
      try {
        var bodyObj = JSON.parse(init.body);
        init = Object.assign({}, init, { body: JSON.stringify(collectPayload(bodyObj)) });
      } catch (_) {}
    }
    var p = origFetch.call(this, input, init);
    if (url.indexOf('/api/admin/settings') !== -1 && (!init || String(init.method || 'GET').toUpperCase() === 'GET')) {
      p.then(function(res){
        try { res.clone().json().then(function(d){ fillInputs(d && d.settings ? d.settings : d); placeCardInParamsTab(); }); } catch (_) {}
      });
    }
    return p;
  };
  document.addEventListener('DOMContentLoaded', placeCardInParamsTab);
  document.addEventListener('click', function(){ setTimeout(placeCardInParamsTab, 120); }, true);
  setTimeout(placeCardInParamsTab, 300);
  var obs = new MutationObserver(function(){ placeCardInParamsTab(); });
  var root = document.getElementById('tab_params') || document.body;
  if (root) obs.observe(root, { childList: true, subtree: true });
})();
</script>
<script>
(function(){
  if (window.__multiCarAdminInjectedV1) return;
  window.__multiCarAdminInjectedV1 = true;
  var MC_FIELDS = [
    ['monthly_credits_primary_car', 'Canone Mensile Auto Principale P1 (crediti/mese)', 0, 500, 0],
    ['monthly_credits_secondary_car', 'Canone Mensile Auto Aggiuntiva P2 (crediti/mese)', 0, 500, 10],
    ['p_errata_auto', 'Penalità Perrata_auto — ripartenza con auto diversa (crediti)', 0, 200, 10]
  ];
  var latestVals = { monthly_credits_primary_car: 0, monthly_credits_secondary_car: 10, p_errata_auto: 10 };

  function clampVal(v, min, max, def) {
    var n = parseInt(String(v == null ? def : v), 10);
    if (isNaN(n)) n = def;
    return Math.max(min, Math.min(max, n));
  }

  function applyValuesToDom() {
    MC_FIELDS.forEach(function(f) {
      var el = document.getElementById('mc_' + f[0]);
      if (el && document.activeElement !== el) {
        el.value = String(latestVals[f[0]]);
      }
    });
  }

  function readValuesFromDom() {
    var out = {};
    MC_FIELDS.forEach(function(f) {
      var el = document.getElementById('mc_' + f[0]);
      var v = el ? clampVal(el.value, f[2], f[3], f[4]) : latestVals[f[0]];
      latestVals[f[0]] = v;
      out[f[0]] = v;
    });
    return out;
  }

  var origFetch = window.fetch ? window.fetch.bind(window) : null;
  if (origFetch) {
    window.fetch = function(input, init) {
      var url = typeof input === 'string' ? input : (input && input.url ? input.url : '');
      var method = ((init && init.method) ? init.method : 'GET').toUpperCase();
      if (method === 'POST' && (url.indexOf('/api/admin/config') !== -1 || url.indexOf('/api/admin/settings') !== -1) && init && typeof init.body === 'string') {
        try {
          var parsed = JSON.parse(init.body);
          var mc = readValuesFromDom();
          if (parsed && typeof parsed === 'object') {
            if (parsed.params && typeof parsed.params === 'object') {
              Object.assign(parsed.params, mc);
            } else {
              Object.assign(parsed, mc);
            }
            init = Object.assign({}, init, { body: JSON.stringify(parsed) });
          }
        } catch (_) {}
      }
      return origFetch(input, init).then(function(res) {
        if (method === 'GET' && (url.indexOf('/api/admin/config') !== -1 || url.indexOf('/api/admin/settings') !== -1)) {
          res.clone().json().then(function(data) {
            var src = (data && data.params) ? data.params : (data || {});
            MC_FIELDS.forEach(function(f) {
              if (src[f[0]] !== undefined && src[f[0]] !== null) {
                latestVals[f[0]] = clampVal(src[f[0]], f[2], f[3], f[4]);
              }
            });
            ensureMultiCarAdminCard();
            applyValuesToDom();
          }).catch(function(){});
        }
        return res;
      });
    };
  }

  function ensureMultiCarAdminCard() {
    if (document.getElementById('parknow-multicar-admin-card')) return;
    var anchor = document.getElementById('gps-departure-params-panel')
      || document.getElementById('live-notifications-panel')
      || document.querySelector('button[onclick*="saveAll"]');
    if (!anchor || !anchor.parentElement) return;

    var card = document.createElement('div');
    card.id = 'parknow-multicar-admin-card';
    card.style.cssText = 'background:#fff;border:1px solid #e2e8f0;border-radius:14px;padding:18px;margin:16px 0;box-shadow:0 2px 8px rgba(15,23,42,0.05);font-family:system-ui,-apple-system,sans-serif;';
    var html = '<h3 style="margin:0 0 6px 0;font-size:17px;color:#0f172a;">Gestione 2 Auto (Famiglia P1 / P2) & Penalità Errata Auto</h3>' +
      '<p style="margin:0 0 14px 0;font-size:13px;color:#64748b;">Canone mensile in crediti per Auto Principale (P1) e Auto Aggiuntiva (P2) + penalità Perrata_auto.</p>' +
      '<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(230px,1fr));gap:12px;">';
    MC_FIELDS.forEach(function(f) {
      html += '<div><label style="display:block;font-size:12px;font-weight:600;color:#334155;margin-bottom:4px;">' + f[1] + '</label>' +
        '<input type="number" id="mc_' + f[0] + '" name="' + f[0] + '" data-key="' + f[0] + '" min="' + f[2] + '" max="' + f[3] + '" value="' + latestVals[f[0]] + '" ' +
        'style="width:100%;box-sizing:border-box;padding:8px 10px;border:1px solid #cbd5e1;border-radius:8px;font-size:14px;" /></div>';
    });
    html += '</div><div style="margin-top:12px;display:flex;align-items:center;gap:12px;">' +
      '<button type="button" id="mc_save_btn" style="background:#1e3a8a;color:#fff;border:none;border-radius:8px;padding:8px 16px;font-weight:600;cursor:pointer;">Salva Parametri 2 Auto</button>' +
      '<span id="mc_save_status" style="font-size:13px;color:#15803d;"></span></div>';
    card.innerHTML = html;
    anchor.parentElement.insertBefore(card, anchor);

    fetch('/api/admin/settings').then(function(r){ return r.json(); }).then(function(d){
      MC_FIELDS.forEach(function(f){
        if (d && d[f[0]] !== undefined) latestVals[f[0]] = clampVal(d[f[0]], f[2], f[3], f[4]);
      });
      applyValuesToDom();
    }).catch(function(){});

    var btn = document.getElementById('mc_save_btn');
    if (btn) {
      btn.addEventListener('click', function() {
        var payload = readValuesFromDom();
        var st = document.getElementById('mc_save_status');
        if (st) { st.style.color = '#475569'; st.textContent = 'Salvataggio...'; }
        fetch('/api/admin/settings', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(payload)
        }).then(function(r){
          if (!r.ok) throw new Error('HTTP ' + r.status);
          if (st) { st.style.color = '#15803d'; st.textContent = 'Salvato!'; setTimeout(function(){ st.textContent = ''; }, 3000); }
        }).catch(function(){
          if (st) { st.style.color = '#b91c1c'; st.textContent = 'Errore salvataggio'; }
        });
      });
    }
  }

  document.addEventListener('DOMContentLoaded', function(){ setTimeout(ensureMultiCarAdminCard, 600); });
  setInterval(ensureMultiCarAdminCard, 2500);
})();
</script>
<script id="user-levels-admin-v1">
(function(){
  if (window.__userLevelsAdminInjectedV1) return;
  window.__userLevelsAdminInjectedV1 = true;
  var LVL_FIELDS = [
    ['user_level_1_name', 'Nome Livello 1 (solo P1 + auto-fix privato)', 'Beginner'],
    ['user_level_2_name', 'Nome Livello 2 (P1/P2 + fix/rilascio manuale)', 'Tester'],
    ['user_level_3_name', 'Nome Livello 3 (P1/P2 + automatismi completi)', 'Pioneer']
  ];
  var lvlVals = { user_level_1_name: 'Beginner', user_level_2_name: 'Tester', user_level_3_name: 'Pioneer' };
  function cleanName(v, def){ var s = String(v == null ? '' : v).trim().slice(0, 28); return s || def; }
  function applyLvlToDom(){
    LVL_FIELDS.forEach(function(f){
      var el = document.getElementById('ul_' + f[0]);
      if (el && document.activeElement !== el) el.value = lvlVals[f[0]];
    });
  }
  function readLvlFromDom(){
    var out = {};
    LVL_FIELDS.forEach(function(f){
      var el = document.getElementById('ul_' + f[0]);
      var v = el ? cleanName(el.value, f[2]) : lvlVals[f[0]];
      lvlVals[f[0]] = v;
      out[f[0]] = v;
    });
    return out;
  }
  var origF = window.fetch ? window.fetch.bind(window) : null;
  if (origF) {
    window.fetch = function(input, init) {
      var url = typeof input === 'string' ? input : (input && input.url ? input.url : '');
      var method = ((init && init.method) ? init.method : 'GET').toUpperCase();
      if (method === 'POST' && (url.indexOf('/api/admin/config') !== -1 || url.indexOf('/api/admin/settings') !== -1) && init && typeof init.body === 'string') {
        try {
          var parsed = JSON.parse(init.body);
          var lv = readLvlFromDom();
          if (parsed && typeof parsed === 'object') {
            if (parsed.params && typeof parsed.params === 'object') Object.assign(parsed.params, lv);
            else Object.assign(parsed, lv);
            init = Object.assign({}, init, { body: JSON.stringify(parsed) });
          }
        } catch (_) {}
      }
      return origF(input, init).then(function(res){
        if (method === 'GET' && (url.indexOf('/api/admin/config') !== -1 || url.indexOf('/api/admin/settings') !== -1)) {
          res.clone().json().then(function(data){
            var src = (data && data.params) ? data.params : (data || {});
            LVL_FIELDS.forEach(function(f){ if (src[f[0]]) lvlVals[f[0]] = cleanName(src[f[0]], f[2]); });
            ensureUserLevelsCard();
            applyLvlToDom();
          }).catch(function(){});
        }
        return res;
      });
    };
  }
  function ensureUserLevelsCard(){
    if (document.getElementById('parknow-userlevels-admin-card')) return;
    var anchor = document.getElementById('parknow-multicar-admin-card') || document.getElementById('gps-departure-params-panel') || document.querySelector('button[onclick*="saveAll"]');
    if (!anchor || !anchor.parentElement) return;
    var card = document.createElement('div');
    card.id = 'parknow-userlevels-admin-card';
    card.style.cssText = 'background:#fff;border:1px solid #e2e8f0;border-radius:14px;padding:18px;margin:16px 0;box-shadow:0 2px 8px rgba(15,23,42,0.05);font-family:system-ui,-apple-system,sans-serif;';
    var html = '<h3 style="margin:0 0 6px 0;font-size:17px;color:#0f172a;">Livelli di Partecipazione Utente (Nomi Parametrici)</h3>' +
      '<p style="margin:0 0 14px 0;font-size:13px;color:#64748b;">Personalizza i nomi mostrati nell\'app e nel backoffice per i 3 livelli additivi di partecipazione.</p>' +
      '<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(220px,1fr));gap:12px;">';
    LVL_FIELDS.forEach(function(f){
      html += '<div><label style="display:block;font-size:12px;font-weight:600;color:#334155;margin-bottom:4px;">' + f[1] + '</label>' +
        '<input type="text" maxlength="28" id="ul_' + f[0] + '" value="' + lvlVals[f[0]] + '" style="width:100%;box-sizing:border-box;padding:8px 10px;border:1px solid #cbd5e1;border-radius:8px;font-size:14px;" /></div>';
    });
    html += '</div><div style="margin-top:12px;display:flex;align-items:center;gap:12px;">' +
      '<button type="button" id="ul_save_btn" style="background:#0f766e;color:#fff;border:none;border-radius:8px;padding:8px 16px;font-weight:600;cursor:pointer;">Salva Nomi Livelli</button>' +
      '<span id="ul_save_status" style="font-size:13px;color:#15803d;"></span></div>';
    card.innerHTML = html;
    anchor.parentElement.insertBefore(card, anchor);
    fetch('/api/admin/settings').then(function(r){ return r.json(); }).then(function(d){
      LVL_FIELDS.forEach(function(f){ if (d && d[f[0]]) lvlVals[f[0]] = cleanName(d[f[0]], f[2]); });
      applyLvlToDom();
    }).catch(function(){});
    var btn = document.getElementById('ul_save_btn');
    if (btn) {
      btn.addEventListener('click', function(){
        var payload = readLvlFromDom();
        var st = document.getElementById('ul_save_status');
        if (st) { st.style.color = '#475569'; st.textContent = 'Salvataggio...'; }
        fetch('/api/admin/settings', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload) })
          .then(function(r){ if (!r.ok) throw new Error('HTTP ' + r.status); if (st) { st.style.color = '#15803d'; st.textContent = 'Salvato!'; setTimeout(function(){ st.textContent = ''; }, 3000); } })
          .catch(function(){ if (st) { st.style.color = '#b91c1c'; st.textContent = 'Errore salvataggio'; } });
      });
    }
  }
  document.addEventListener('DOMContentLoaded', function(){ setTimeout(ensureUserLevelsCard, 700); });
  setInterval(ensureUserLevelsCard, 2500);
})();
</script>
</body></html>`);
  });
};
