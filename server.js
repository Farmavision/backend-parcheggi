require('dotenv').config();
const express = require('express');
const cors = require('cors');
const path = require('path');

const app = express();
const PORT = process.env.PORT || 3000;
app.use(cors());
app.use(express.json());
const useSupabase = Boolean(process.env.SUPABASE_URL && process.env.SUPABASE_KEY);
let supabase = null;
let db = null;

if (useSupabase) {
  const { createClient } = require('@supabase/supabase-js');
  supabase = createClient(process.env.SUPABASE_URL, process.env.SUPABASE_KEY);
} else {
  const Database = require('better-sqlite3');
  db = new Database(path.join(__dirname, 'parkadvisor.db'));
  db.exec(`CREATE TABLE IF NOT EXISTS parking_spots (
    id TEXT PRIMARY KEY, user_id TEXT NOT NULL, latitude REAL NOT NULL, longitude REAL NOT NULL,
    status TEXT NOT NULL DEFAULT 'OCCUPIED', available_in_minutes INTEGER DEFAULT 0,
    detection_method TEXT, confirmed_at TEXT, verification_deadline TEXT,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP, updated_at DATETIME DEFAULT CURRENT_TIMESTAMP
  )`);
}

function getDistanceMeters(lat1, lon1, lat2, lon2) {
  const R = 6371e3;
  const p1 = lat1 * Math.PI / 180, p2 = lat2 * Math.PI / 180;
  const dp = (lat2 - lat1) * Math.PI / 180, dl = (lon2 - lon1) * Math.PI / 180;
  const a = Math.sin(dp / 2) ** 2 + Math.cos(p1) * Math.cos(p2) * Math.sin(dl / 2) ** 2;
  return R * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

// [LIVE_NOTIFICATIONS_V1]
const DEFAULT_NOTIFICATION_TEMPLATES = {
  home_exit_release: {
    title: "Stai andando a prendere l'auto?",
    body: "Hai appena lasciato casa o lavoro. Conferma se stai per liberare il tuo parcheggio."
  },
  geofence_release: {
    title: "Stai lasciando il parcheggio?",
    body: "Ti stai avvicinando alla tua auto. Conferma per segnalare lo stallo in rilascio."
  },
  departure_countdown: {
    title: "Il sistema ha rilevato la ripartenza",
    body: "Conferma automatica tra {sec}s • Premi NEGA se non sei in auto."
  },
  unknown_wifi: {
    title: "Nuova rete Wi-Fi: {ssid}",
    body: "È Casa o Lavoro?"
  },
  departure_released: {
    title: "Parcheggio liberato",
    body: "Segnaposto P attivato sulla mappa: stallo segnalato come libero."
  }
};

const DEFAULT_SCHED_TEXTS = {
  sched_pre_notify_timeout_mode: "EXIT_ONLY_FALLBACK",
  label_sched_main: "Rilascio programmato",
  label_sched_find_car: "Rilascio parcheggio programmato",
  label_sched_today: "Programma rilascio parcheggio oggi",
  label_sched_recurring: "Programma rilascio parcheggio ricorrente",
  sched_pre_notify_title: "Rilascio parcheggio programmato",
  sched_pre_notify_body: "Confermi che stai per liberare il parcheggio nella fascia {window_start}–{window_end}?",
  sched_pre_notify_btn_confirm: "Conferma",
  sched_pre_notify_btn_postpone: "Posticipa +{postpone_min}m",
  sched_pre_notify_btn_cancel: "Annulla",
  sched_pin_unconfirmed_msg: "Aggiornamento: rilascio parcheggio non confermato",
  sched_pin_soon_msg: "Il parcheggio sarà liberato a breve"
};
const activeScheduledReleases = new Map();
const rewardedScheduledOccurrences = new Set();

let memoryNotificationTemplates = JSON.parse(JSON.stringify(DEFAULT_NOTIFICATION_TEMPLATES));

function sanitizeNotificationTemplates(raw) {
  const out = JSON.parse(JSON.stringify(DEFAULT_NOTIFICATION_TEMPLATES));
  if (!raw || typeof raw !== 'object') return out;
  for (const key of Object.keys(DEFAULT_NOTIFICATION_TEMPLATES)) {
    const item = raw[key];
    if (item && typeof item === 'object') {
      const t = typeof item.title === 'string' ? item.title.trim().slice(0, 120) : '';
      const b = typeof item.body === 'string' ? item.body.trim().slice(0, 280) : '';
      if (t) out[key].title = t;
      if (b) out[key].body = b;
    }
  }
  const rawSched = (raw && typeof raw._sched_texts === 'object' && raw._sched_texts) ? raw._sched_texts : {};
  const cleanSched = { ...DEFAULT_SCHED_TEXTS };
  const maxLens = { sched_pre_notify_timeout_mode: 24, label_sched_main: 36, label_sched_find_car: 42, label_sched_today: 48, label_sched_recurring: 48, sched_pre_notify_title: 40, sched_pre_notify_body: 180, sched_pre_notify_btn_confirm: 16, sched_pre_notify_btn_postpone: 32, sched_pre_notify_btn_cancel: 16, sched_pin_unconfirmed_msg: 140, sched_pin_soon_msg: 140 };
  for (const [k, maxL] of Object.entries(maxLens)) {
    if (typeof rawSched[k] === 'string' && rawSched[k].trim()) cleanSched[k] = rawSched[k].trim().slice(0, maxL);
  }
  if (!['PROCEED_WINDOW', 'EXIT_ONLY_FALLBACK', 'SKIP_TODAY'].includes(cleanSched.sched_pre_notify_timeout_mode)) {
    cleanSched.sched_pre_notify_timeout_mode = 'EXIT_ONLY_FALLBACK';
  }
  out._sched_texts = cleanSched;
  return out;
}

async function getNotificationTemplates() {
  if (!useSupabase) return JSON.parse(JSON.stringify(memoryNotificationTemplates));
  try {
    const { data } = await supabase
      .from('users')
      .select('home_wifi_ssid')
      .eq('external_user_id', '__SYSTEM_ADMIN_NOTIFICATIONS__')
      .maybeSingle();
    if (data && data.home_wifi_ssid) {
      const parsed = JSON.parse(data.home_wifi_ssid);
      memoryNotificationTemplates = sanitizeNotificationTemplates(parsed);
      return JSON.parse(JSON.stringify(memoryNotificationTemplates));
    }
  } catch (_) {}
  return JSON.parse(JSON.stringify(memoryNotificationTemplates));
}

async function saveNotificationTemplates(raw) {
  const clean = sanitizeNotificationTemplates(raw);
  memoryNotificationTemplates = clean;
  if (!useSupabase) return clean;
  await supabase.from('users').upsert({
    external_user_id: '__SYSTEM_ADMIN_NOTIFICATIONS__',
    home_wifi_ssid: JSON.stringify(clean),
    updated_at: new Date().toISOString()
  }, { onConflict: 'external_user_id' });
  return clean;
}

async function getSystemSettings() {
  // [K_RETRO_PARKING_V1]
  const defaults = { reward_release: 10, fee_search: 5, penalty_false_release: 15, wifi_exit_timeout_sec: 35, gps_idle_timeout_min: 12, release_delta_minutes: 5, auto_release_delay_s: 60, t_grazia_min: 5, t_countdown_sec: 30, t_stallo_libero_sec: 60, t_stallo_forselibero_sec: 120, k_retro_proiezione_parcheggio: 1.0, v_min_ripartenza_kmh: 10.0, n_misure_ripartenza: 3, d_min_ripartenza_m: 25 }; // [GPS_SOLO_DEPARTURE_V9]
  Object.assign(defaults, { fin_rilascio_min: 30, r_geofence_rilascioprogrammato_m: 1000, sched_pre_notify_min: 15, sched_postpone_step_min: 15, sched_max_eta_cancel_min: 20, sched_eta_alert_delta_min: 4, reward_sched_today: 5, reward_sched_recurring: 5 });
  if (useSupabase) {
    const { data: sRows } = await supabase.from('system_settings').select('setting_key, setting_value');
    if (sRows) sRows.forEach(r => { defaults[r.setting_key] = Number(r.setting_value); });
  }
  const notifAll = await getNotificationTemplates();
  const schedTexts = { ...DEFAULT_SCHED_TEXTS, ...(notifAll._sched_texts || {}) };
  delete notifAll._sched_texts;
  defaults.notifications = notifAll;
  defaults.sched_texts = schedTexts;
  Object.assign(defaults, schedTexts);
  return defaults;
}

async function logCreditLedger(externalUserId, delta, balanceAfter, reasonCode, opts = {}) {
  if (!useSupabase || !externalUserId) return;
  try {
    await supabase.from('user_credit_ledger').insert({
      user_id: externalUserId,
      delta: Math.trunc(Number(delta) || 0),
      balance_after: Math.trunc(Number(balanceAfter) || 0),
      reason_code: String(reasonCode || 'SYSTEM'),
      note: opts.note || null,
      spot_id: opts.spotId || null,
      actor: opts.actor || 'SYSTEM',
    });
  } catch (_) {}
}

async function logAuditEvent(externalUserId, eventType, opts = {}) {
  if (!useSupabase || !externalUserId) return;
  try {
    await supabase.from('user_audit_logs').insert({
      user_id: externalUserId,
      event_type: String(eventType || 'EVENT'),
      trigger_source: opts.triggerSource || null,
      distance_m: opts.distanceM != null ? Number(opts.distanceM) : null,
      accuracy_m: opts.accuracyM != null ? Number(opts.accuracyM) : null,
      lat: opts.lat != null ? Number(opts.lat) : null,
      lon: opts.lon != null ? Number(opts.lon) : null,
      spot_id: opts.spotId || null,
      meta: opts.meta || {},
    });
  } catch (_) {}
}

async function ensureAndAdjustUserCredits(externalUserId, deltaAmount, transactionType, spotId = null) {
  if (!useSupabase || !externalUserId) return null;
  let { data: user } = await supabase.from('users').select('*').eq('external_user_id', externalUserId).maybeSingle();
  if (!user) {
    const { data: created } = await supabase.from('users')
      .insert({ external_user_id: externalUserId, credits_balance: 50, auto_share_enabled: true, search_radius_m: 500, is_beta_tester: false })
      .select().single();
    user = created;
  }
  if (!user) return null;

  // 1. Beta Tester: i costi (delta negativo) sono annullati.
  let amountToApply = deltaAmount;
  if (user.is_beta_tester && deltaAmount < 0 && transactionType !== 'PENALTY_FALSE_RELEASE' && transactionType !== 'PENALTY_CANCEL_RESERVED') { 
    // Opzionale: puoi lasciare le penalità ai beta tester se vuoi. Se invece vuoi abbonarli a tutto, togli `&& transactionType !== 'PENALTY_FALSE_RELEASE'`
     amountToApply = 0; 
  }

  const newBalance = (user.credits_balance || 0) + amountToApply;
  await supabase.from('users').update({ credits_balance: newBalance, updated_at: new Date().toISOString() }).eq('id', user.id);
  if (amountToApply !== 0) {
    await supabase.from('credit_transactions').insert({ user_id: user.id, amount: amountToApply, transaction_type: transactionType, spot_id: spotId });
  }
  return newBalance;
}

const activeApproachTracker = new Map();
const finalGraceGrantedSpots = new Set();

function parseDbUtcMs(ts) {
  if (!ts) return Date.now();
  const s = String(ts).trim();
  const norm = (s.endsWith('Z') || /[+-]\d{2}:?\d{2}$/.test(s)) ? s : (s.replace(' ', 'T') + 'Z');
  const ms = new Date(norm).getTime();
  if (!Number.isNaN(ms)) return ms;
  const fallback = new Date(s).getTime();
  return Number.isNaN(fallback) ? Date.now() : fallback;
}

async function processExpiredReleaseVerifications() {
  if (!useSupabase) return;
  const now = new Date();
  const nowMs = now.getTime();
  const nowIso = now.toISOString();
  const { data: expired } = await supabase.from('parking_spots').select('*')
    .in('status', ['LEAVING_SOON', 'RESERVED']).not('verification_deadline', 'is', null).lt('verification_deadline', nowIso);
  if (!expired || expired.length === 0) return;

  const settings = await getSystemSettings();
  const penalty = Math.abs(settings.penalty_false_release || 15);
  for (const spot of expired) {
    // [STAGE1_EXPIRED_ZERO_PENALTY] Chiusura puntuale PIN arancione fine finestra senza movimento (0 penalita)
    if (spot.status === 'LEAVING_SOON' && spot.available_in_minutes == null) {
      const { data: revStage1 } = await supabase.from('parking_spots').update({
        status: 'OCCUPIED',
        available_in_minutes: null,
        confirmed_at: null,
        verification_deadline: null,
        updated_at: nowIso
      }).eq('id', spot.id).eq('status', 'LEAVING_SOON').is('available_in_minutes', null).select('id');
      if (spot.user_id) {
        activeScheduledReleases.delete(spot.user_id);
        activeApproachTracker.delete(spot.user_id);
      }
      if (revStage1 && revStage1.length > 0) {
        await logAuditEvent(spot.user_id, 'RELEASE_CANCELLED', {
          triggerSource: 'SCHEDULED_WINDOW_EXPIRED_NO_MOVEMENT',
          spotId: spot.id,
          meta: { reverted: true, newBalance: null, wasReserved: false, penaltyApplied: 0 }
        });
      }
      continue;
    }
    const spotEtaNum = spot.available_in_minutes != null ? Number(spot.available_in_minutes) : null;
    const updMs = spot.updated_at ? parseDbUtcMs(spot.updated_at) : 0;
    const confMs = spot.confirmed_at ? parseDbUtcMs(spot.confirmed_at) : 0;
    const recentlyApproachingNearCar = spotEtaNum !== null && spotEtaNum > 0 && spotEtaNum <= 2 &&
      updMs > 0 && (nowMs - updMs) <= 120000 &&
      ((confMs > 0 && (updMs - confMs) >= 15000) || activeScheduledReleases.has(spot.user_id));

    if (recentlyApproachingNearCar && !finalGraceGrantedSpots.has(spot.id)) {
      finalGraceGrantedSpots.add(spot.id);
      const graceDeadlineIso = new Date(nowMs + 3 * 60 * 1000).toISOString();
      await supabase.from('parking_spots').update({
        verification_deadline: graceDeadlineIso
      }).eq('id', spot.id);
      await logAuditEvent(spot.user_id, 'ANTIFRAUD_GRACE_EXTENDED', {
        triggerSource: 'NEAR_CAR_FINAL_GRACE',
        spotId: spot.id,
        meta: { availableInMinutes: spotEtaNum, newDeadline: graceDeadlineIso, addedMinutes: 3 }
      });
      continue;
    }

    finalGraceGrantedSpots.delete(spot.id);
    activeScheduledReleases.delete(spot.user_id);
    activeApproachTracker.delete(spot.user_id);
    await supabase.from('parking_spots').update({
      status: 'OCCUPIED', available_in_minutes: 0, confirmed_at: null, verification_deadline: null, updated_at: nowIso
    }).eq('id', spot.id);
    if (spot.available_in_minutes !== null) {
      const newBal = await ensureAndAdjustUserCredits(spot.user_id, -penalty, 'PENALTY_FALSE_RELEASE', spot.id);
      await logCreditLedger(spot.user_id, -penalty, newBal, 'PENALTY_FALSE_RELEASE', {
        spotId: spot.id,
        note: 'Penalità mancato rilascio entro scadenza verifica'
      });
      await logAuditEvent(spot.user_id, 'PENALTY_APPLIED', {
        triggerSource: 'VERIFICATION_DEADLINE_EXPIRED',
        spotId: spot.id,
        meta: { penalty: -penalty, newBalance: newBal, lastEta: spot.available_in_minutes }
      });
    }
  }
}
setInterval(() => processExpiredReleaseVerifications().catch(() => {}), 30000);

app.get('/', async (req, res) => {
  await processExpiredReleaseVerifications();
  res.json({ status: 'ok', service: 'ParkNow! API', storage: useSupabase ? 'supabase' : 'sqlite' });
});

app.get('/api/parking/my-spot', async (req, res) => {
  try {
    await processExpiredReleaseVerifications();
    const { userId } = req.query;
    if (!userId) return res.status(400).json({ error: 'userId richiesto' });
    if (!useSupabase) return res.json({ spot: null });
    const { data } = await supabase.from('parking_spots').select('*').eq('user_id', userId).in('status', ['OCCUPIED', 'LEAVING_SOON', 'RESERVED']).order('updated_at', { ascending: false }).limit(1).maybeSingle();
    res.json({ spot: data || null });
  } catch (err) {
    res.status(500).json({ error: 'Errore controllo stallo utente' });
  }
});

app.get('/api/parking/nearby', async (req, res) => {
  try {
    await processExpiredReleaseVerifications();
    const settings = await getSystemSettings();
    const tStalloLiberoSec = Math.max(10, Math.min(600, Number(settings.t_stallo_libero_sec || 60)));
    const tStalloForseLiberoSec = Math.max(10, Math.min(900, Number(settings.t_stallo_forselibero_sec || 120)));
    const totalFreeWindowMs = (tStalloLiberoSec + tStalloForseLiberoSec) * 1000;
    const { lat, lon, radius = 500 } = req.query;
    let rows = [];
    if (useSupabase) {
      const expireIso = new Date(Date.now() - totalFreeWindowMs).toISOString();
      await supabase.from('parking_spots').delete().eq('status', 'FREE').lt('updated_at', expireIso);
      const { data, error } = await supabase.from('parking_spots').select('*').in('status', ['LEAVING_SOON', 'FREE']);
      if (error) throw error;
      rows = data || [];
    } else {
      rows = db.prepare("SELECT * FROM parking_spots WHERE status IN ('LEAVING_SOON', 'FREE')").all();
    }
    const parseUtcMs = (ts) => {
      if (!ts) return Date.now();
      const s = String(ts).trim();
      const norm = (s.endsWith('Z') || /[+-]\d{2}:?\d{2}$/.test(s)) ? s : (s.replace(' ', 'T') + 'Z');
      const ms = new Date(norm).getTime();
      return Number.isNaN(ms) ? new Date(s).getTime() : ms;
    };
    const nowMs = Date.now();
    const activeRows = rows.filter(r => {
      if (r.status !== 'FREE' || !r.updated_at) return true;
      return Math.max(0, nowMs - parseUtcMs(r.updated_at)) < totalFreeWindowMs;
    });
    const _spotTpl = await getNotificationTemplates();
    const _schedTxt = (_spotTpl && _spotTpl._sched_texts) ? _spotTpl._sched_texts : DEFAULT_SCHED_TEXTS;
    const _ghostCfg = await getSystemSettings();
    const _maxWinGhostMs = ((_ghostCfg.fin_rilascio_min || 30) + 5) * 60000;
    const _staleWinIds = activeRows.filter(r => r.status === 'LEAVING_SOON' && r.available_in_minutes == null && r.updated_at && (nowMs - parseUtcMs(r.updated_at)) > _maxWinGhostMs).map(r => r.id);
    if (_staleWinIds.length > 0 && useSupabase) {
      supabase.from('parking_spots').update({ status: 'OCCUPIED', confirmed_at: null, verification_deadline: null, updated_at: new Date().toISOString() }).in('id', _staleWinIds).then(() => {}).catch(() => {});
    }
    const cleanRows = _staleWinIds.length > 0 ? activeRows.filter(r => !_staleWinIds.includes(r.id)) : activeRows;
    const betaOwnerSet = new Set();
    if (useSupabase && cleanRows.length > 0) {
      try {
        const ownerIds = [...new Set(cleanRows.map(r => r.user_id).filter(Boolean))];
        if (ownerIds.length > 0) {
          const { data: uRows } = await supabase.from('users').select('external_user_id, is_beta_tester').in('external_user_id', ownerIds);
          if (Array.isArray(uRows)) {
            for (const u of uRows) {
              if (u && u.is_beta_tester && u.external_user_id) betaOwnerSet.add(u.external_user_id);
            }
          }
        }
      } catch (_) {}
    }
    const formatted = cleanRows.map(r => ({
      id: r.id, userId: r.user_id, latitude: r.latitude, longitude: r.longitude,
      status: r.status,
      isBetaTester: betaOwnerSet.has(r.user_id),
      windowConfirmed: r.status === 'LEAVING_SOON' ? (r.available_in_minutes != null || r.confirmed_at != null) : true,
      pinBannerMsg: (r.status === 'LEAVING_SOON' && r.available_in_minutes == null) ? (r.confirmed_at != null ? _schedTxt.sched_pin_soon_msg : _schedTxt.sched_pin_unconfirmed_msg) : null,
      availableInMinutes: r.status === 'LEAVING_SOON' ? (r.available_in_minutes == null ? null : Math.max(1, Number(r.available_in_minutes))) : r.available_in_minutes,
      elapsedFreeSec: r.status === 'FREE' && r.updated_at ? Math.max(0, Math.floor((nowMs - parseUtcMs(r.updated_at)) / 1000)) : 0,
      updatedAt: r.updated_at,
      distanceMeters: (lat && lon) ? Math.round(getDistanceMeters(parseFloat(lat), parseFloat(lon), r.latitude, r.longitude)) : null
    }));
    const result = (lat && lon)
      ? formatted.filter(s => s.distanceMeters <= parseFloat(radius)).sort((a, b) => a.distanceMeters - b.distanceMeters)
      : formatted;
    // [GEOFENCE_SOLID_V4]
    const feeSearch = Number(settings.fee_search ?? settings.search_fee ?? 5);
    res.json({ count: result.length, appliedRadius: Number(radius), feeSearch, tStalloLiberoSec, tStalloForseLiberoSec, spots: result });
  } catch (err) {
    res.status(500).json({ error: 'Errore interno del database' });
  }
});

app.post('/api/parking/park', async (req, res) => {
  try {
    const { userId, latitude, longitude, detectionMethod = 'SENSOR_FUSION', accuracyM = null, telemetry = null } = req.body;
    if (!userId || latitude == null || longitude == null) return res.status(400).json({ error: 'Parametri mancanti' });
    const spotId = `SPOT-${userId}-${Date.now()}`;
    const nowIso = new Date().toISOString();
    if (useSupabase) {
      await supabase.from('parking_spots').delete().eq('user_id', userId);
      const { error } = await supabase.from('parking_spots').insert({
        id: spotId, user_id: userId, latitude, longitude, status: 'OCCUPIED',
        available_in_minutes: 0, detection_method: detectionMethod, created_at: nowIso, updated_at: nowIso
      });
      if (error) throw error;
    }
    const cleanMeta = (telemetry && typeof telemetry === 'object') ? telemetry : {};
    const resolvedAcc = accuracyM != null ? Number(accuracyM) : (cleanMeta.accuracy_m != null ? Number(cleanMeta.accuracy_m) : null);
    const resolvedDist = cleanMeta.d_back_m != null ? Number(cleanMeta.d_back_m) : null;
    await logAuditEvent(userId, 'PARKED', {
      triggerSource: detectionMethod,
      lat: latitude,
      lon: longitude,
      accuracyM: resolvedAcc,
      distanceM: resolvedDist,
      spotId,
      meta: cleanMeta,
    });
    res.status(201).json({ success: true, spotId, status: 'OCCUPIED' });
  } catch (err) {
    res.status(500).json({ error: 'Errore registrazione parcheggio' });
  }
});

app.post('/api/parking/confirm-release', async (req, res) => {
  try {
    const { userId, triggerSource = 'USER_CONFIRM', ruleId = null, ruleType = null, occurrenceKey = null, idempotencyKey = null, windowRemainingMinutes = null } = req.body;
    if (!userId) return res.status(400).json({ error: 'userId richiesto' });
    const settings = await getSystemSettings();
    const baseDelta = settings.release_delta_minutes || 5;
    const isSched = String(triggerSource || '').startsWith('SCHEDULED_');
    const isUnconfirmedWindow = (triggerSource === 'SCHEDULED_WINDOW_UNCONFIRMED');
    const isWindowOpenOnly = (triggerSource === 'SCHEDULED_WINDOW_OPEN' || isUnconfirmedWindow || req.body.availableInMinutes === null);
    const availableInMinutes = isWindowOpenOnly ? null : (Number(req.body.availableInMinutes) > 0 ? Math.round(Number(req.body.availableInMinutes)) : 2);
    const winRem = Number(windowRemainingMinutes) > 0 ? Math.ceil(Number(windowRemainingMinutes)) : (settings.fin_rilascio_min || 30);
    const now = new Date();
    const rawWinEndMs = Number(req.body.windowEndEpochMs);
    const stageOneEndMs = (Number.isFinite(rawWinEndMs) && rawWinEndMs > now.getTime())
      ? rawWinEndMs
      : (now.getTime() + winRem * 60 * 1000);
    const deltaMinutes = isWindowOpenOnly
      ? Math.max(1, Math.ceil((stageOneEndMs - now.getTime()) / 60000))
      : (isSched ? Math.max(baseDelta + 3, availableInMinutes + 7) : Math.max(baseDelta, availableInMinutes + 3));
    const deadline = isWindowOpenOnly
      ? new Date(stageOneEndMs).toISOString()
      : new Date(now.getTime() + deltaMinutes * 60 * 1000).toISOString();
    if (useSupabase) {
      if (isWindowOpenOnly) {
        const { data: curSpots } = await supabase.from('parking_spots')
          .select('id, status, available_in_minutes, confirmed_at')
          .eq('user_id', userId).in('status', ['OCCUPIED', 'LEAVING_SOON'])
          .order('updated_at', { ascending: false }).limit(1);
        const curSpot = curSpots && curSpots[0];
        if (!curSpot) return res.status(404).json({ error: 'Nessuna auto parcheggiata' });
        if (curSpot.status === 'LEAVING_SOON' && curSpot.available_in_minutes != null) {
          return res.json({ success: true, status: 'LEAVING_SOON', keptDynamicEta: true });
        }
        if (isUnconfirmedWindow && curSpot.status === 'LEAVING_SOON' && curSpot.confirmed_at != null) {
          return res.json({ success: true, status: 'LEAVING_SOON', keptConfirmedWindow: true });
        }
      }
      const { data, error } = await supabase.from('parking_spots').update({
        status: 'LEAVING_SOON', available_in_minutes: availableInMinutes,
        confirmed_at: isUnconfirmedWindow ? null : now.toISOString(), verification_deadline: deadline, updated_at: now.toISOString()
      }).eq('user_id', userId).in('status', ['OCCUPIED', 'LEAVING_SOON']).select();
      if (error) throw error;
      if (!data || data.length === 0) {
        const { data: resSpot } = await supabase.from('parking_spots').select('id').eq('user_id', userId).eq('status', 'RESERVED').limit(1);
        if (resSpot && resSpot.length > 0) {
          if (availableInMinutes != null) {
            await supabase.from('parking_spots').update({ available_in_minutes: availableInMinutes, updated_at: now.toISOString() }).eq('id', resSpot[0].id);
          }
          return res.json({ success: true, status: 'RESERVED', deltaMinutes, verificationDeadline: deadline });
        }
        return res.status(404).json({ error: 'Nessuna auto parcheggiata' });
      }
    }
    if (isSched) {
      activeScheduledReleases.set(userId, {
        ruleType: ruleType === 'TODAY' ? 'TODAY' : 'RECURRING',
        ruleId,
        occurrenceKey: occurrenceKey || idempotencyKey || `${new Date().toISOString().slice(0, 10)}_${ruleId || 'sched'}`,
        triggerSource
      });
    } else {
      activeScheduledReleases.delete(userId);
    }
    if (isWindowOpenOnly || availableInMinutes === null) {
      activeApproachTracker.delete(userId);
    } else {
      activeApproachTracker.set(userId, {
        startedAtMs: now.getTime(),
        minEtaSeen: availableInMinutes,
        isSched,
        extensionsCount: 0
      });
    }
    await logAuditEvent(userId, 'PROMPT_ACCEPTED', { triggerSource, meta: { availableInMinutes, deltaMinutes, ruleId, ruleType, occurrenceKey } });
    res.json({ success: true, status: 'LEAVING_SOON', deltaMinutes, verificationDeadline: deadline });
  } catch (err) {
    res.status(500).json({ error: 'Errore conferma rilascio' });
  }
});

app.post('/api/parking/cancel-release', async (req, res) => {
  try {
    const { userId, cancelReason } = req.body;
    const triggerSource = cancelReason || req.body.triggerSource || 'BETA_AUTO_REVOKE';
    if (userId) { activeScheduledReleases.delete(userId); activeApproachTracker.delete(userId); }
    if (useSupabase && userId && triggerSource === 'SCHEDULED_WINDOW_EXPIRED_NO_MOVEMENT') {
      const { data: stillActive } = await supabase.from('parking_spots')
        .select('id').eq('user_id', userId).in('status', ['LEAVING_SOON', 'RESERVED']).limit(1);
      if (!stillActive || stillActive.length === 0) {
        return res.json({ success: true, reverted: false, alreadyExpiredStageOne: true, penaltyApplied: 0 });
      }
    }
    if (!userId) return res.status(400).json({ error: 'userId richiesto' });
    let reverted = false;
    let wasReserved = false;
    let penaltyApplied = 0;
    let newBalance = null;
    let spotId = null;
    if (useSupabase) {
      const { data: prevRows, error: prevErr } = await supabase.from('parking_spots')
        .select('id, status')
        .eq('user_id', userId)
        .in('status', ['LEAVING_SOON', 'RESERVED'])
        .order('updated_at', { ascending: false });
      if (prevErr) throw prevErr;
      if (prevRows && prevRows.length > 0) {
        wasReserved = prevRows.some(r => r.status === 'RESERVED');
        const ids = prevRows.map(r => r.id);
        const { data, error } = await supabase.from('parking_spots').update({
          status: 'OCCUPIED',
          available_in_minutes: null,
          confirmed_at: null,
          verification_deadline: null,
          updated_at: new Date().toISOString()
        }).in('id', ids).select();
        if (error) throw error;
        if (data && data.length > 0) {
          reverted = true;
          spotId = data[0].id;
        }
      }
    }
    if (reverted && wasReserved) {
      const settings = await getSystemSettings();
      penaltyApplied = Math.abs(settings.penalty_false_release || 15);
      newBalance = await ensureAndAdjustUserCredits(userId, -penaltyApplied, 'PENALTY_CANCEL_RESERVED', spotId);
      await logCreditLedger(userId, -penaltyApplied, newBalance, 'PENALTY_CANCEL_RESERVED', {
        spotId,
        note: 'Penalità annullamento rilascio già prenotato'
      });
    }
    if (reverted) {
      await logAuditEvent(userId, 'RELEASE_CANCELLED', {
        triggerSource,
        spotId,
        meta: { reverted: true, wasReserved, penaltyApplied, newBalance }
      });
    }
    res.json({ success: true, status: 'OCCUPIED', reverted, wasReserved, penaltyApplied, newBalance });
  } catch (err) {
    res.status(500).json({ error: 'Errore revoca rilascio' });
  }
});

app.post('/api/parking/leaving', async (req, res) => {
  try {
    const { userId } = req.body;
    const cleanEta = Math.max(1, Math.round(Number(req.body?.availableInMinutes) || 2));
    let deadlineExtended = false;
    let effectiveDeadline = null;
    if (userId) {
      const now = new Date();
      const nowMs = now.getTime();
      const nowIso = now.toISOString();
      if (useSupabase) {
        const { data: spots } = await supabase.from('parking_spots')
          .select('id, status, available_in_minutes, confirmed_at, verification_deadline')
          .eq('user_id', userId).in('status', ['LEAVING_SOON', 'RESERVED'])
          .order('updated_at', { ascending: false }).limit(1);
        const spot = spots && spots[0];
        if (spot) {
          const prevEta = spot.available_in_minutes != null ? Number(spot.available_in_minutes) : null;
          const isSched = activeScheduledReleases.has(userId);
          let tracker = activeApproachTracker.get(userId);
          if (!tracker) {
            tracker = {
              startedAtMs: spot.confirmed_at ? parseDbUtcMs(spot.confirmed_at) : nowMs,
              minEtaSeen: (prevEta != null && prevEta > 0) ? prevEta : cleanEta,
              isSched,
              extensionsCount: 0
            };
            activeApproachTracker.set(userId, tracker);
          }
          const updatePayload = { available_in_minutes: cleanEta, updated_at: nowIso };
          effectiveDeadline = spot.verification_deadline;

          const progressedCloser = (cleanEta < tracker.minEtaSeen) || (prevEta === null);
          if (progressedCloser && spot.verification_deadline) {
            tracker.minEtaSeen = Math.min(tracker.minEtaSeen, cleanEta);
            const curDeadlineMs = parseDbUtcMs(spot.verification_deadline);
            const baseStartMs = spot.confirmed_at ? parseDbUtcMs(spot.confirmed_at) : tracker.startedAtMs;
            const graceBufferMin = (isSched || tracker.isSched) ? 6 : 5;
            const maxCapMin = (isSched || tracker.isSched) ? 22 : 18;
            const desiredMs = nowMs + (cleanEta + graceBufferMin) * 60 * 1000;
            const maxAllowedMs = baseStartMs + maxCapMin * 60 * 1000;
            const nextDeadlineMs = Math.min(maxAllowedMs, Math.max(curDeadlineMs, desiredMs));
            if (nextDeadlineMs > curDeadlineMs + 15000) {
              tracker.extensionsCount = (tracker.extensionsCount || 0) + 1;
              effectiveDeadline = new Date(nextDeadlineMs).toISOString();
              updatePayload.verification_deadline = effectiveDeadline;
              deadlineExtended = true;
            }
          }
          await supabase.from('parking_spots').update(updatePayload).eq('id', spot.id);
          if (deadlineExtended) {
            await logAuditEvent(userId, 'APPROACH_DEADLINE_EXTENDED', {
              triggerSource: (isSched || tracker.isSched) ? 'SCHEDULED_GPS_APPROACH' : 'GPS_APPROACH',
              spotId: spot.id,
              meta: { prevEta, newEta: cleanEta, verificationDeadline: effectiveDeadline, extensionsCount: tracker.extensionsCount }
            });
          }
        }
      } else if (typeof db !== 'undefined' && db) {
        db.prepare("UPDATE parking_spots SET available_in_minutes = ?, updated_at = CURRENT_TIMESTAMP WHERE user_id = ? AND status IN ('LEAVING_SOON', 'RESERVED')").run(cleanEta, userId);
      }
    }
    res.json({ success: true, status: 'LEAVING_SOON', availableInMinutes: cleanEta, deadlineExtended, verificationDeadline: effectiveDeadline });
  } catch (err) {
    res.status(500).json({ error: 'Errore leaving' });
  }
});

app.post('/api/parking/release', async (req, res) => {
  try {
    await processExpiredReleaseVerifications();
    const { userId } = req.body;
    if (!userId) return res.status(400).json({ error: 'userId richiesto' });
    const settings = await getSystemSettings();
    const reward = Math.abs(settings.reward_release || 10);
    let spotId = null;
    if (useSupabase) {
      const { data, error } = await supabase.from('parking_spots').update({
        status: 'FREE', available_in_minutes: 0, confirmed_at: null, verification_deadline: null, updated_at: new Date().toISOString()
      }).eq('user_id', userId).in('status', ['OCCUPIED', 'LEAVING_SOON', 'RESERVED']).select();
      if (error) throw error;
      if (!data || data.length === 0) {
        const { data: uRow } = await supabase.from('users').select('credits_balance').eq('external_user_id', userId).maybeSingle();
        return res.json({ success: true, status: 'FREE', alreadyFree: true, creditsAwarded: 0, newBalance: uRow ? uRow.credits_balance : null });
      }
      spotId = data[0].id;
    }
    let newBalance = await ensureAndAdjustUserCredits(userId, reward, 'RELEASE_REWARD', spotId);
    let schedBonus = 0;
    let schedRuleType = null;
    const schedInfo = activeScheduledReleases.get(userId) || (String(req.body?.triggerSource || '').startsWith('SCHEDULED_') ? { ruleType: req.body?.ruleType === 'TODAY' ? 'TODAY' : 'RECURRING', occurrenceKey: req.body?.occurrenceKey || spotId } : null);
    activeScheduledReleases.delete(userId);
    activeApproachTracker.delete(userId);
    if (spotId) finalGraceGrantedSpots.delete(spotId);
    if (schedInfo) {
      const dedupK = `${userId}_${schedInfo.occurrenceKey || spotId}`;
      if (!rewardedScheduledOccurrences.has(dedupK)) {
        rewardedScheduledOccurrences.add(dedupK);
        schedRuleType = schedInfo.ruleType === 'TODAY' ? 'TODAY' : 'RECURRING';
        schedBonus = Math.max(0, Math.trunc(Number(schedRuleType === 'TODAY' ? (settings.reward_sched_today ?? 5) : (settings.reward_sched_recurring ?? 5)) || 0));
        if (schedBonus > 0) {
          const reasonCode = schedRuleType === 'TODAY' ? 'REWARD_SCHED_TODAY' : 'REWARD_SCHED_RECURRING';
          newBalance = await ensureAndAdjustUserCredits(userId, schedBonus, reasonCode, spotId);
          await logCreditLedger(userId, schedBonus, newBalance, reasonCode, { spotId, note: schedRuleType === 'TODAY' ? 'Premio Rilascio Programmato Oggi' : 'Premio Rilascio Programmato Ricorrente' });
        }
      }
    }
    await logAuditEvent(userId, 'SPOT_RELEASED', { triggerSource: req.body?.triggerSource || 'APP_RELEASE', spotId, meta: { reward, schedBonus, schedRuleType, newBalance } });
    res.json({ success: true, status: 'FREE', creditsAwarded: reward + schedBonus, schedBonusAwarded: schedBonus, schedRuleType, newBalance });
  } catch (err) {
    res.status(500).json({ error: 'Errore rilascio stallo' });
  }
});

app.get('/api/user/profile', async (req, res) => {
  try {
    await processExpiredReleaseVerifications();
    const { userId } = req.query;
    if (!userId) return res.status(400).json({ error: 'userId richiesto' });
    if (!useSupabase) return res.json({ external_user_id: userId, credits_balance: 50, auto_share_enabled: true, search_radius_m: 500, is_beta_tester: false });
    let { data: user } = await supabase.from('users').select('*').eq('external_user_id', userId).maybeSingle();
    if (!user) {
      const { data: created } = await supabase.from('users')
        .insert({ external_user_id: userId, credits_balance: 50, auto_share_enabled: true, search_radius_m: 500, is_beta_tester: false }).select().single();
      user = created;
    }
    res.json(user);
  } catch (err) {
    res.status(500).json({ error: 'Errore profilo' });
  }
});

app.post('/api/user/profile', async (req, res) => {
  try {
    const { userId, email, phoneNumber, carBrand, carModel, carColor, carPlate, autoShareEnabled = true, isBetaTester = false, searchRadiusM = 500, homeWifiSsid, carBluetoothMac } = req.body;
    if (!userId) return res.status(400).json({ error: 'userId richiesto' });
    const cleanPlate = (carPlate || '').trim().toUpperCase();
    const visiblePart = cleanPlate.length >= 2 ? cleanPlate.slice(-2) : cleanPlate;
    const encryptedPart = cleanPlate ? Buffer.from(cleanPlate).toString('base64') : null;
    if (!useSupabase) return res.json({ success: true });
    
    // Assicuriamoci che la colonna is_beta_tester esista o venga aggiornata
    const basePayload = {
      external_user_id: userId,
      phone_number: phoneNumber && phoneNumber.trim() !== '' ? phoneNumber.trim() : null,
      car_brand: carBrand || null, car_model: carModel || null, car_color: carColor || null,
      car_plate_encrypted: encryptedPart, car_plate_visible: visiblePart || null,
      auto_share_enabled: Boolean(autoShareEnabled),
      is_beta_tester: Boolean(isBetaTester),
      search_radius_m: [100, 300, 500, 1000].includes(Number(searchRadiusM)) ? Number(searchRadiusM) : 500,
      home_wifi_ssid: homeWifiSsid || null, car_bluetooth_mac: carBluetoothMac || null,
      updated_at: new Date().toISOString()
    };
    const fullPayload = email !== undefined ? { ...basePayload, email: String(email).trim() || null } : basePayload;
    let { data, error } = await supabase.from('users').upsert(fullPayload, { onConflict: 'external_user_id' }).select().single();
    if (error && email !== undefined) {
      const retry = await supabase.from('users').upsert(basePayload, { onConflict: 'external_user_id' }).select().single();
      data = retry.data;
      error = retry.error;
    }
    if (error) throw error;
    res.json({ success: true, profile: data });
  } catch (err) {
    res.status(500).json({ error: 'Errore salvataggio profilo' });
  }
});

app.get('/api/admin/settings', async (req, res) => res.json(await getSystemSettings()));
app.post('/api/admin/settings', async (req, res) => {
  try {
    const bodyIn = req.body || {};
    const schedKeys = Object.keys(DEFAULT_SCHED_TEXTS);
    const hasSchedText = schedKeys.some(k => typeof bodyIn[k] === 'string') || (bodyIn.sched_texts && typeof bodyIn.sched_texts === 'object');
    if ((bodyIn.notifications && typeof bodyIn.notifications === 'object') || hasSchedText) {
      const currentRaw = await getNotificationTemplates();
      const mergedNotifs = { ...currentRaw, ...(bodyIn.notifications || {}) };
      const mergedSched = { ...(currentRaw._sched_texts || DEFAULT_SCHED_TEXTS), ...(bodyIn.sched_texts || {}) };
      for (const sk of schedKeys) { if (typeof bodyIn[sk] === 'string') mergedSched[sk] = bodyIn[sk]; }
      const pStep = Number(bodyIn.sched_postpone_step_min ?? 15) || 15;
      if (String(mergedSched.sched_pre_notify_btn_postpone || '').replace('{postpone_min}', String(pStep)).length > 16) {
        mergedSched.sched_pre_notify_btn_postpone = `+${pStep}m`;
      }
      mergedNotifs._sched_texts = mergedSched;
      await saveNotificationTemplates(mergedNotifs);
    }
    if (useSupabase) {
      for (const [k, v] of Object.entries(req.body || {})) {
        if (k === 'notifications' || k === 'sched_texts' || k === 'custom_holidays' || schedKeys.includes(k) || typeof v === 'object' || (typeof v === 'string' && v.trim() === '')) continue;
        const rawNum = typeof v === 'string' ? Number(v.replace(',', '.')) : Number(v);
        if (!Number.isFinite(rawNum)) continue;
        let cleanVal = rawNum;
        if (k === 'k_retro_proiezione_parcheggio') cleanVal = Math.round(Math.max(0, Math.min(2.5, rawNum)) * 1000) / 1000;
        else if (k === 'v_min_ripartenza_kmh') cleanVal = Math.round(Math.max(6, Math.min(25, rawNum)) * 10) / 10;
        else if (k === 'n_misure_ripartenza') cleanVal = Math.round(Math.max(2, Math.min(8, rawNum)));
        else if (k === 'd_min_ripartenza_m') cleanVal = Math.round(Math.max(10, Math.min(100, rawNum)));
        else if (k === 'fin_rilascio_min') cleanVal = Math.round(Math.max(5, Math.min(180, rawNum)));
        else if (k === 'r_geofence_rilascioprogrammato_m') cleanVal = Math.round(Math.max(200, Math.min(3000, rawNum)));
        else if (k === 'sched_pre_notify_min' || k === 'sched_postpone_step_min' || k === 'sched_max_eta_cancel_min') cleanVal = Math.round(Math.max(5, Math.min(60, rawNum)));
        else if (k === 'sched_eta_alert_delta_min') cleanVal = Math.round(Math.max(2, Math.min(15, rawNum)));
        else if (k === 'reward_sched_today' || k === 'reward_sched_recurring') cleanVal = Math.round(Math.max(0, Math.min(100, rawNum)));
        await supabase.from('system_settings').upsert({ setting_key: k, setting_value: cleanVal }, { onConflict: 'setting_key' });
      }
    }
    res.json({ success: true, settings: await getSystemSettings() });
  } catch (err) {
    res.status(500).json({ error: 'Errore impostazioni admin' });
  }
});

// [CARBON_AUDIT_FIX_V2] Deduplica atomica su POST /api/parking/release (anti doppio accredito Kotlin + Flutter / retry)
const recentReleasePromises = new Map();
app.use('/api/parking/release', (req, res, next) => {
  if (req.method !== 'POST') return next();
  const uid = String((req.body && req.body.userId) || '').trim();
  if (!uid) return next();
  const now = Date.now();
  const prev = recentReleasePromises.get(uid);
  if (prev && (now - prev.ts) < 6000) {
    return prev.promise.then((cached) => res.status(cached.status).json(cached.body));
  }
  let resolveCache;
  const promise = new Promise((r) => { resolveCache = r; });
  recentReleasePromises.set(uid, { ts: now, promise });
  const origJson = res.json.bind(res);
  res.json = (body) => {
    resolveCache({ status: res.statusCode || 200, body });
    setTimeout(() => {
      const cur = recentReleasePromises.get(uid);
      if (cur && cur.promise === promise) recentReleasePromises.delete(uid);
    }, 6000);
    return origJson(body);
  };
  res.on('finish', () => resolveCache({ status: 200, body: { success: true, deduped: true } }));
  next();
});

require('./parking_routes')(app, { useSupabase, supabase, db, getSystemSettings });

// Il tuo require originale cercava admin_routes. 
// require('./admin_routes')(app, { useSupabase, supabase, db, getSystemSettings }); 


const betaFeedbacks = [];
app.post("/api/beta/feedback", async (req, res) => {
  try {
    const { userId, category, message, diagnostics } = req.body || {};
    if (!message) return res.status(400).json({ error: "Messaggio obbligatorio" });
    const entry = {
      id: Date.now(),
      userId: userId || "USER-001",
      category: category || "Generale",
      message,
      diagnostics: diagnostics || {},
      createdAt: new Date().toISOString(),
    };
    betaFeedbacks.unshift(entry);
    console.log("[BETA FEEDBACK]", JSON.stringify(entry));
    return res.json({ success: true, feedback: entry });
  } catch (err) {
    return res.status(500).json({ error: err.message });
  }
});

app.get("/api/beta/feedback", (req, res) => {
  return res.json({ feedbacks: betaFeedbacks });
});

require('./admin_backoffice')(app, { useSupabase, supabase, getSystemSettings, processExpiredReleaseVerifications, logAuditEvent, logCreditLedger, betaFeedbacks });

const registerAdminRoutes = require('./admin_routes');
registerAdminRoutes(app, {
  useSupabase,
  supabase,
  db: typeof db !== 'undefined' ? db : null,
  getSystemSettings,
});

app.listen(PORT, '0.0.0.0', () => console.log(`Server ParkNow! attivo sulla porta ${PORT}`));