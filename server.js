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
  sched_pin_soon_msg: "Il parcheggio sarà liberato a breve",
  user_level_1_name: "Beginner",
  user_level_2_name: "Tester",
  user_level_3_name: "Pioneer",
  p2_privacy_banner_compact: "Parcheggio P2 registrato ma non visibile per privacy dell'altro utente (oltre {raggio} m di distanza).",
  p2_privacy_banner_title: "Parcheggio P2 registrato ma non visibile per privacy dell'altro utente",
  p2_privacy_banner_body: "La posizione apparirà automaticamente sulla mappa quando sarai entro {raggio} m dall'auto.",
  sos_button_label: "SOS Parcheggio",
  sos_notif_title: "SOS Parcheggio nella tua zona",
  sos_notif_body: "Un automobilista cerca posto entro {raggio} m dalla tua auto. Parti a breve? Rispondi e guadagna +{crediti} crediti!"
};
const activeScheduledReleases = new Map();
const rewardedScheduledOccurrences = new Set();
const activeSosRequests = new Map();
const activeSosSpotEstimates = new Map();
const sosRequesterCooldowns = new Map();
const sosDeclinedMutes = new Map();
let _sosPruneInFlight = null;

function getActiveSosEstimate(spotId, nowMs = Date.now()) {
  const est = activeSosSpotEstimates.get(String(spotId));
  if (!est) return null;
  if (est.rewardExpiresAtMs <= nowMs) return null;
  if (!est.verifiedMovement && est.noShowDeadlineMs <= nowMs) return null;
  return est;
}

function getActiveUserSosRequest(userId, nowMs = Date.now()) {
  const uid = String(userId || '').trim();
  if (!uid) return null;
  let latest = null;
  for (const reqObj of activeSosRequests.values()) {
    if (reqObj.requesterUserId === uid && reqObj.expiresAtMs > nowMs) {
      if (!latest || reqObj.createdAtMs > latest.createdAtMs) latest = reqObj;
    }
  }
  return latest;
}

async function pruneExpiredSosState() {
  if (_sosPruneInFlight) return _sosPruneInFlight;
  _sosPruneInFlight = (async () => {
    try {
      const nowMs = Date.now();
      for (const [reqId, reqObj] of activeSosRequests.entries()) {
        if (reqObj.expiresAtMs <= nowMs) activeSosRequests.delete(reqId);
      }
      for (const [muteKey, untilMs] of sosDeclinedMutes.entries()) {
        if (untilMs <= nowMs) sosDeclinedMutes.delete(muteKey);
      }
      for (const [uid, lastMs] of sosRequesterCooldowns.entries()) {
        if (nowMs - lastMs > 2 * 3600 * 1000) sosRequesterCooldowns.delete(uid);
      }

      const toVerifyNoShow = [];
      for (const [spotKey, est] of activeSosSpotEstimates.entries()) {
        if (est.rewardExpiresAtMs <= nowMs) {
          activeSosSpotEstimates.delete(spotKey);
          continue;
        }
        if (pendingCountdownReleases.has(spotKey)) {
          est.verifiedMovement = true;
          continue;
        }
        if (!est.verifiedMovement && est.noShowDeadlineMs <= nowMs && !est.processingExpiry) {
          est.processingExpiry = true;
          toVerifyNoShow.push([spotKey, est]);
        }
      }

      if (toVerifyNoShow.length > 0 && useSupabase) {
        const settings = await getSystemSettings();
        const penalty = Math.max(0, Math.trunc(Number(settings.penalty_false_release ?? 15)));
        const ids = toVerifyNoShow.map(([, e]) => e.spotId);
        const { data: sRows } = await supabase
          .from('parking_spots')
          .select('id, status, available_in_minutes, verification_deadline')
          .in('id', ids);
        const rowById = new Map((sRows || []).map(r => [String(r.id), r]));

        for (const [spotKey, est] of toVerifyNoShow) {
          const row = rowById.get(spotKey);
          if (!row || row.status === 'FREE' || row.status === 'RESERVED') {
            activeSosSpotEstimates.delete(spotKey);
            continue;
          }
          const movedOrPhase2 = pendingCountdownReleases.has(spotKey)
            || row.available_in_minutes != null
            || row.verification_deadline != null;
          if (movedOrPhase2) {
            est.verifiedMovement = true;
            est.processingExpiry = false;
            continue;
          }
          activeSosSpotEstimates.delete(spotKey);
          if (row.status === 'LEAVING_SOON' && row.available_in_minutes == null) {
            await supabase
              .from('parking_spots')
              .update({ status: 'OCCUPIED', confirmed_at: null, updated_at: new Date(nowMs).toISOString() })
              .eq('id', est.spotId)
              .eq('status', 'LEAVING_SOON')
              .is('available_in_minutes', null);
          }
          if (penalty > 0 && !est.penalized) {
            est.penalized = true;
            const newBal = await ensureAndAdjustUserCredits(est.responderUserId, -penalty, 'PENALTY_SOS_FALSE_PROMISE', est.spotId);
            await logCreditLedger(est.responderUserId, -penalty, newBal, 'PENALTY_SOS_FALSE_PROMISE', {
              spotId: est.spotId,
              note: `Penalità mancato rilascio dopo conferma SOS (${est.estimateMinutes} min)`,
            });
            await logAuditEvent(est.responderUserId, 'SOS_NO_SHOW_PENALTY', {
              triggerSource: 'SYSTEM_EXPIRY',
              spotId: est.spotId,
              meta: { requestId: est.requestId, estimateMinutes: est.estimateMinutes, penalty, newBalance: newBal },
            });
          }
        }
      } else if (toVerifyNoShow.length > 0) {
        for (const [spotKey] of toVerifyNoShow) activeSosSpotEstimates.delete(spotKey);
      }
    } catch (_) {
    } finally {
      _sosPruneInFlight = null;
    }
  })();
  return _sosPruneInFlight;
}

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
  const maxLens = { sched_pre_notify_timeout_mode: 24, label_sched_main: 36, label_sched_find_car: 42, label_sched_today: 48, label_sched_recurring: 48, sched_pre_notify_title: 40, sched_pre_notify_body: 180, sched_pre_notify_btn_confirm: 16, sched_pre_notify_btn_postpone: 32, sched_pre_notify_btn_cancel: 16, sched_pin_unconfirmed_msg: 140, sched_pin_soon_msg: 140, user_level_1_name: 28, user_level_2_name: 28, user_level_3_name: 28, p2_privacy_banner_compact: 220, p2_privacy_banner_title: 140, p2_privacy_banner_body: 240, sos_button_label: 28, sos_notif_title: 60, sos_notif_body: 200};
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

const DELETED_USERS_SYSTEM_ID = '__SYSTEM_ADMIN_DELETED_USERS__';
let deletedUsersCache = new Set();
let deletedUsersLoadedAtMs = 0;

function normDeletedUid(raw) {
  return String(raw || '').trim().toUpperCase();
}

async function refreshDeletedUsersCache(force = false) {
  const now = Date.now();
  if (!force && deletedUsersLoadedAtMs > 0 && (now - deletedUsersLoadedAtMs) < 30000) {
    return deletedUsersCache;
  }
  if (!useSupabase) {
    deletedUsersLoadedAtMs = now;
    return deletedUsersCache;
  }
  try {
    const { data } = await supabase
      .from('users')
      .select('car_model, home_wifi_ssid')
      .eq('external_user_id', DELETED_USERS_SYSTEM_ID)
      .maybeSingle();
    const rawJson = (data && (data.home_wifi_ssid || data.car_model)) || null;
    if (rawJson) {
      const parsed = JSON.parse(rawJson);
      if (Array.isArray(parsed)) {
        deletedUsersCache = new Set(parsed.map(normDeletedUid).filter(Boolean));
      }
    }
    deletedUsersLoadedAtMs = now;
  } catch (_) {}
  return deletedUsersCache;
}

async function isUserDeleted(externalUserId) {
  const uid = normDeletedUid(externalUserId);
  if (!uid || uid.startsWith('__SYSTEM_ADMIN_')) return false;
  const set = await refreshDeletedUsersCache(false);
  return set.has(uid);
}

async function markUserDeleted(externalUserId) {
  const uid = normDeletedUid(externalUserId);
  if (!uid || uid.startsWith('__SYSTEM_ADMIN_')) return;
  const set = await refreshDeletedUsersCache(true);
  set.add(uid);
  deletedUsersCache = set;
  deletedUsersLoadedAtMs = Date.now();
  if (!useSupabase) return;
  const serialized = JSON.stringify(Array.from(set).slice(-5000));
  const nowIso = new Date().toISOString();
  const { error: upErr } = await supabase.from('users').upsert(
    {
      external_user_id: DELETED_USERS_SYSTEM_ID,
      car_brand: 'SYSTEM_CONFIG',
      home_wifi_ssid: serialized,
      car_model: serialized.length <= 240 ? serialized : 'SEE_HOME_WIFI_SSID',
      updated_at: nowIso,
    },
    { onConflict: 'external_user_id' }
  );
  if (upErr) {
    const { error: fbErr } = await supabase.from('users').upsert(
      {
        external_user_id: DELETED_USERS_SYSTEM_ID,
        home_wifi_ssid: serialized,
        updated_at: nowIso,
      },
      { onConflict: 'external_user_id' }
    );
    if (fbErr) throw fbErr;
  }
}

function purgeDeletedUserRuntimeState(externalUserId, spotIds = []) {
  const rawUid = String(externalUserId || '').trim();
  try {
    if (typeof activeScheduledReleases !== 'undefined' && activeScheduledReleases) {
      activeScheduledReleases.delete(rawUid);
      for (const sid of spotIds) activeScheduledReleases.delete(sid);
    }
  } catch (_) {}
  try {
    if (typeof activeApproachTracker !== 'undefined' && activeApproachTracker) {
      activeApproachTracker.delete(rawUid);
      for (const sid of spotIds) activeApproachTracker.delete(sid);
    }
  } catch (_) {}
  try {
    if (typeof finalGraceGrantedSpots !== 'undefined' && finalGraceGrantedSpots) {
      for (const sid of spotIds) {
        finalGraceGrantedSpots.delete(sid);
        betaAutoLeavingSpots.delete(String(sid));
        pendingCountdownReleases.delete(String(sid));
      }
    }
  } catch (_) {}
}

let _sysSettingsCache = null;
let _sysSettingsCachedAtMs = 0;
const SYS_SETTINGS_CACHE_TTL_MS = 10000;

function invalidateSystemSettingsCache() {
  _sysSettingsCache = null;
  _sysSettingsCachedAtMs = 0;
}

function cloneSystemSettings(src) {
  return {
    ...src,
    parking_texts: src.parking_texts ? { ...src.parking_texts } : {},
    sched_texts: src.sched_texts ? { ...src.sched_texts } : {},
    notifications: src.notifications ? JSON.parse(JSON.stringify(src.notifications)) : {},
  };
}

async function getSystemSettings(opts = {}) {
  const forceRefresh = Boolean(opts && opts.forceRefresh);
  const nowCacheMs = Date.now();
  if (!forceRefresh && _sysSettingsCache && (nowCacheMs - _sysSettingsCachedAtMs) < SYS_SETTINGS_CACHE_TTL_MS) {
    return cloneSystemSettings(_sysSettingsCache);
  }
  // [K_RETRO_PARKING_V1]
  const defaults = { reward_release: 10, reward_booking: 10, fee_search: 5, penalty_false_release: 15, wifi_exit_timeout_sec: 35, gps_idle_timeout_min: 12, release_delta_minutes: 5, auto_release_delay_s: 60, t_grazia_min: 5, t_countdown_sec: 30, dt_countdown_min: 5, d_sgancio_m: 80, t_stallo_libero_sec: 60, t_stallo_forselibero_sec: 120, k_retro_proiezione_parcheggio: 1.0, v_min_ripartenza_kmh: 10.0, n_misure_ripartenza: 3, d_min_ripartenza_m: 25, r_prossimita_stallo_m: 30, t_imbarco_auto_sec: 180 }; // [GPS_SOLO_DEPARTURE_V9]
  Object.assign(defaults, { fin_rilascio_min: 30, r_geofence_rilascioprogrammato_m: 1000, sched_pre_notify_min: 15, sched_postpone_step_min: 15, sched_max_eta_cancel_min: 20, sched_eta_alert_delta_min: 4, reward_sched_today: 5, reward_sched_recurring: 5, monthly_credits_primary_car: 0, monthly_credits_secondary_car: 10, p_errata_auto: 10, sos_enabled: 1, sos_request_cost_credits: 2, sos_response_reward_credits: 3, sos_ttl_minutes: 5, sos_cooldown_minutes: 10 });
  Object.assign(defaults, {
    initial_credits: 50,
    search_radius_meters: 500,
    self_booking_block_enabled: 1,
    free_spot_ttl_minutes: 15,
    geofence_enabled: 0,
  });
  const DEFAULT_PARKING_TEXTS = {
    parking_cds_disclaimer_text: 'Le indicazioni di parcheggio sono fornite dalla community e vanno sempre verificate sul posto nel rispetto del Codice della Strada e della segnaletica vigente.',
    parking_size_warning_yellow: 'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto (spazio al limite).',
    parking_size_warning_red: 'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto (stallo stretto per il tuo mezzo).',
    parking_size_warning_text: 'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto.',
  };
  const parkingTexts = { ...DEFAULT_PARKING_TEXTS };
  if (useSupabase) {
    const { data: sRows } = await supabase.from('system_settings').select('setting_key, setting_value');
    if (sRows) sRows.forEach(r => { defaults[r.setting_key] = Number(r.setting_value); });
    try {
      const { data: aRows } = await supabase.from('app_settings').select('key, value');
      if (Array.isArray(aRows)) {
        for (const row of aRows) {
          if (row && row.key && typeof row.value === 'string' && row.value.trim()) {
            parkingTexts[row.key] = row.value.trim();
          }
        }
      }
    } catch (_) {}
  }
  Object.assign(defaults, parkingTexts);
  defaults.parking_texts = parkingTexts;
  if (defaults.fee_search !== undefined) defaults.search_fee = Number(defaults.fee_search);
  if (defaults.reward_release !== undefined) defaults.release_reward = Number(defaults.reward_release);
  if (defaults.penalty_false_release !== undefined) defaults.cancellation_penalty = Number(defaults.penalty_false_release);
  const notifAll = await getNotificationTemplates();
  const schedTexts = { ...DEFAULT_SCHED_TEXTS, ...(notifAll._sched_texts || {}) };
  delete notifAll._sched_texts;
  defaults.notifications = notifAll;
  defaults.sched_texts = schedTexts;
  Object.assign(defaults, schedTexts);
  _sysSettingsCache = defaults;
  _sysSettingsCachedAtMs = Date.now();
  return cloneSystemSettings(defaults);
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

async function resolveVehicleLengthBand(vehicleId, externalUserId) {
  if (!useSupabase) return null;
  try {
    if (vehicleId) {
      const { data } = await supabase.from('vehicles').select('length_band').eq('id', vehicleId).limit(1);
      const b = data && data[0] && data[0].length_band != null ? Math.trunc(Number(data[0].length_band)) : null;
      if (b && b >= 1 && b <= 5) return b;
    }
    if (externalUserId) {
      const { data } = await supabase.from('vehicles').select('length_band').eq('owner_user_id', externalUserId).limit(1);
      const b = data && data[0] && data[0].length_band != null ? Math.trunc(Number(data[0].length_band)) : null;
      if (b && b >= 1 && b <= 5) return b;
      if (vehiclesManager && typeof vehiclesManager.resolveVehicleForAction === 'function') {
        const resVeh = await vehiclesManager.resolveVehicleForAction(externalUserId, {});
        const sb = resVeh && resVeh.vehicle && resVeh.vehicle.length_band != null ? Math.trunc(Number(resVeh.vehicle.length_band)) : null;
        if (sb && sb >= 1 && sb <= 5) return sb;
      }
    }
  } catch (_) {}
  return null;
}

async function logAuditEvent(externalUserId, eventType, opts = {}) {
  if (!useSupabase || !externalUserId) return;
  try {
    const cleanBand = (opts.vacatedLengthBand != null && Number.isInteger(Number(opts.vacatedLengthBand)) && Number(opts.vacatedLengthBand) >= 1 && Number(opts.vacatedLengthBand) <= 5)
      ? Math.trunc(Number(opts.vacatedLengthBand))
      : null;
    await supabase.from('user_audit_logs').insert({
      user_id: externalUserId,
      event_type: String(eventType || 'EVENT'),
      trigger_source: opts.triggerSource || null,
      distance_m: opts.distanceM != null ? Number(opts.distanceM) : null,
      accuracy_m: opts.accuracyM != null ? Number(opts.accuracyM) : null,
      lat: opts.lat != null ? Number(opts.lat) : null,
      lon: opts.lon != null ? Number(opts.lon) : null,
      spot_id: opts.spotId || null,
      vacated_length_band: cleanBand,
      meta: opts.meta || {},
    });
  } catch (_) {}
}

async function ensureAndAdjustUserCredits(externalUserId, deltaAmount, transactionType, spotId = null) {
  if (!useSupabase || !externalUserId) return null;
  if (await isUserDeleted(externalUserId)) return null;
  let { data: user } = await supabase.from('users').select('*').eq('external_user_id', externalUserId).maybeSingle();
  if (!user) {
    const { data: created } = await supabase.from('users')
      .insert({ external_user_id: externalUserId, credits_balance: Math.max(0, Math.trunc(Number((await getSystemSettings()).initial_credits ?? 50))), auto_share_enabled: false, user_level: 1, search_radius_m: Math.max(100, Math.trunc(Number((await getSystemSettings()).search_radius_meters ?? 500))), is_beta_tester: false })
      .select().single();
    user = created;
  }
  if (!user) return null;

  // 1. Beta Tester: i costi (delta negativo) sono annullati.
  let amountToApply = deltaAmount;
  if (user.is_beta_tester && deltaAmount < 0 && !['PENALTY_FALSE_RELEASE', 'PENALTY_CANCEL_RESERVED', 'PENALTY_WRONG_CAR', 'MONTHLY_CAR_PRIMARY', 'MONTHLY_CAR_SECONDARY'].includes(transactionType)) { 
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
const betaAutoLeavingSpots = new Set();
const pendingCountdownReleases = new Map();
const pendingApproachingReleases = new Map();
const lastCancelledCountdownSeqByUser = new Map();
function pruneExpiredPendingCountdownReleases(nowMs = Date.now()) {
  for (const [sid, info] of pendingCountdownReleases.entries()) {
    if (!info || info.expiresAtMs <= nowMs) pendingCountdownReleases.delete(sid);
  }
  for (const [sid, info] of pendingApproachingReleases.entries()) {
    if (!info || info.expiresAtMs <= nowMs) pendingApproachingReleases.delete(sid);
  }
  for (const [uid, entry] of lastCancelledCountdownSeqByUser.entries()) {
    if (!entry || (nowMs - entry.atMs) > 180000) lastCancelledCountdownSeqByUser.delete(uid);
  }
}
function clearPendingApproachingForUser(userId, vehicleSlot = null) {
  let cleared = 0;
  if (!userId) return cleared;
  for (const [sid, info] of pendingApproachingReleases.entries()) {
    if (info && String(info.userId) === String(userId) && (vehicleSlot == null || Number(info.vehicleSlot) === Number(vehicleSlot))) {
      pendingApproachingReleases.delete(sid);
      cleared++;
    }
  }
  return cleared;
}
function clearPendingCountdownForUser(userId, vehicleSlot = null) {
  clearPendingApproachingForUser(userId, vehicleSlot);
  let cleared = 0;
  if (!userId) return cleared;
  for (const [sid, info] of pendingCountdownReleases.entries()) {
    if (info && String(info.userId) === String(userId) && (vehicleSlot == null || Number(info.vehicleSlot) === Number(vehicleSlot))) {
      pendingCountdownReleases.delete(sid);
      cleared++;
    }
  }
  return cleared;
}

// [CARBON_AUDIT_410_GUARD] Blocco centralizzato anti-resurrezione su tutte le API utente/auto/parcheggio
app.use(['/api/parking', '/api/user', '/api/vehicles', '/api/beta'], async (req, res, next) => {
  try {
    const candidateUid = req.query?.userId || req.body?.userId || req.body?.ownerUserId;
    if (candidateUid && (await isUserDeleted(String(candidateUid).trim()))) {
      return res.status(410).json({
        error: "Questo profilo è stato eliminato dall'amministratore.",
        accountDeleted: true,
        spot: null,
        spotP1: null,
        spotP2: null,
      });
    }
  } catch (_) {}
  next();
});

const vehiclesManager = require('./vehicles_routes')(app, {
  useSupabase,
  supabase,
  getSystemSettings,
  getDistanceMeters,
  ensureAndAdjustUserCredits,
  logCreditLedger,
  logAuditEvent,
  isUserDeleted,
});
app.locals.vehiclesManager = vehiclesManager;
require('./account_recovery_routes')(app, { useSupabase, supabase, logAuditEvent });

function parseDbUtcMs(ts) {
  if (!ts) return Date.now();
  const s = String(ts).trim();
  const norm = (s.endsWith('Z') || /[+-]\d{2}:?\d{2}$/.test(s)) ? s : (s.replace(' ', 'T') + 'Z');
  const ms = new Date(norm).getTime();
  if (!Number.isNaN(ms)) return ms;
  const fallback = new Date(s).getTime();
  return Number.isNaN(fallback) ? Date.now() : fallback;
}

let _expiryVerificationsInFlight = null;
async function processExpiredReleaseVerifications() {
  if (!useSupabase) return;
  if (_expiryVerificationsInFlight) return _expiryVerificationsInFlight;
  _expiryVerificationsInFlight = (async () => {
  try {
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
      activeScheduledReleases.delete(spot.id);
      activeApproachTracker.delete(spot.id);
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
      const { data: extRows } = await supabase.from('parking_spots').update({
        verification_deadline: graceDeadlineIso
      }).eq('id', spot.id).in('status', ['LEAVING_SOON', 'RESERVED']).lt('verification_deadline', nowIso).select('id');
      if (extRows && extRows.length > 0) {
        await logAuditEvent(spot.user_id, 'ANTIFRAUD_GRACE_EXTENDED', {
          triggerSource: 'NEAR_CAR_FINAL_GRACE',
          spotId: spot.id,
          meta: { availableInMinutes: spotEtaNum, newDeadline: graceDeadlineIso, addedMinutes: 3 }
        });
      }
      continue;
    }

    finalGraceGrantedSpots.delete(spot.id);
    pendingCountdownReleases.delete(String(spot.id));
    const wasBetaAuto = betaAutoLeavingSpots.has(String(spot.id));
    betaAutoLeavingSpots.delete(String(spot.id));
    const penaltyTargetUser = spot.releasing_user_id || spot.user_id;
    activeScheduledReleases.delete(spot.id);
    activeScheduledReleases.delete(penaltyTargetUser);
    activeApproachTracker.delete(spot.id);
    activeApproachTracker.delete(penaltyTargetUser);
    const revertFields = {
      status: 'OCCUPIED', available_in_minutes: 0, confirmed_at: null, verification_deadline: null, updated_at: nowIso
    };
    if ('releasing_user_id' in spot) revertFields.releasing_user_id = null;
    const { data: claimedExpired, error: claimErr } = await supabase
      .from('parking_spots')
      .update(revertFields)
      .eq('id', spot.id)
      .in('status', ['LEAVING_SOON', 'RESERVED'])
      .lt('verification_deadline', nowIso)
      .select('id');
    if (claimErr || !claimedExpired || claimedExpired.length === 0) {
      continue;
    }
    if (wasBetaAuto && penaltyTargetUser) {
      await logAuditEvent(penaltyTargetUser, 'RELEASE_CANCELLED', {
        triggerSource: 'BETA_AUTO_VERIFICATION_EXPIRED',
        spotId: spot.id,
        meta: { reverted: true, penaltyApplied: 0, lastEta: spot.available_in_minutes, vehicleId: spot.vehicle_id || null }
      });
    } else if (spot.available_in_minutes !== null && penaltyTargetUser) {
      const newBal = await ensureAndAdjustUserCredits(penaltyTargetUser, -penalty, 'PENALTY_FALSE_RELEASE', spot.id);
      await logCreditLedger(penaltyTargetUser, -penalty, newBal, 'PENALTY_FALSE_RELEASE', {
        spotId: spot.id,
        note: 'Penalità mancato rilascio entro scadenza verifica'
      });
      await logAuditEvent(penaltyTargetUser, 'PENALTY_APPLIED', {
        triggerSource: 'VERIFICATION_DEADLINE_EXPIRED',
        spotId: spot.id,
        meta: { penalty: -penalty, newBalance: newBal, lastEta: spot.available_in_minutes, vehicleId: spot.vehicle_id || null }
      });
    }
  }
  await vehiclesManager.processMonthlyVehicleBilling(null);
  await pruneExpiredSosState();
  } finally {
    _expiryVerificationsInFlight = null;
  }
  })();
  return _expiryVerificationsInFlight;
}
setInterval(() => processExpiredReleaseVerifications().catch(() => {}), 30000);

app.locals.getActiveSosEstimate = getActiveSosEstimate;

app.get('/', async (req, res) => {
  await processExpiredReleaseVerifications();
  res.json({ status: 'ok', service: 'ParkNow! API', storage: useSupabase ? 'supabase' : 'sqlite' });
});

app.get('/api/parking/my-spot', async (req, res) => {
  if (global.__coTravelManager && req.query?.userId) global.__coTravelManager.recordPassiveLocation(req.query.userId, req.query.lat, req.query.lon);
  try {
    await processExpiredReleaseVerifications();
    const { userId, lat, lon } = req.query;
    if (!userId) return res.status(400).json({ error: 'userId richiesto' });
    if (!useSupabase) return res.json({ spot: null, spotP1: null, spotP2: null });
    const multi = await vehiclesManager.getUserVehicleSpotsWithPrivacy(String(userId).trim(), lat, lon);
    let pendingSos = null;
    if (activeSosRequests.size > 0) {
      try {
        const uid = String(userId).trim();
        const nowMs = Date.now();
        const candidateSpots = [];
        if (multi.spotP1 && multi.spotP1.status === 'OCCUPIED' && !pendingCountdownReleases.has(String(multi.spotP1.id))) {
          candidateSpots.push({ slot: 1, spot: multi.spotP1, lengthBand: multi.primaryVehicle?.length_band ?? multi.spotP1.vacated_length_band ?? null });
        }
        if (multi.spotP2 && multi.spotP2.status === 'OCCUPIED' && !(multi.p2Privacy && multi.p2Privacy.hidden) && !pendingCountdownReleases.has(String(multi.spotP2.id))) {
          candidateSpots.push({ slot: 2, spot: multi.spotP2, lengthBand: multi.secondaryVehicle?.length_band ?? multi.spotP2.vacated_length_band ?? null });
        }
        if (candidateSpots.length > 0) {
          const reqList = Array.from(activeSosRequests.values()).sort((a, b) => b.createdAtMs - a.createdAtMs);
          let matchedReq = null;
          let matchedCand = null;
          let matchedDistM = 0;
          for (const reqObj of reqList) {
            if (reqObj.expiresAtMs <= nowMs) continue;
            if (reqObj.requesterUserId === uid) continue;
            if (reqObj.responses.has(uid)) continue;
            if (reqObj.positiveCount >= 3) continue;
            if (!reqObj.notifiedUsers.has(uid) && reqObj.notifiedUsers.size >= 12) continue;
            for (const cand of candidateSpots) {
              const sId = String(cand.spot.id);
              if (getActiveSosEstimate(sId, nowMs)) continue;
              const muteUntil = sosDeclinedMutes.get(`${uid}_${sId}`) || 0;
              if (muteUntil > nowMs) continue;
              const sLat = Number(cand.spot.latitude);
              const sLon = Number(cand.spot.longitude);
              if (!Number.isFinite(sLat) || !Number.isFinite(sLon)) continue;
              const distM = getDistanceMeters(reqObj.lat, reqObj.lon, sLat, sLon);
              if (distM > reqObj.radiusM) continue;
              if (reqObj.userLengthBand && cand.lengthBand && (reqObj.userLengthBand - Number(cand.lengthBand)) >= 2) continue;
              matchedReq = reqObj;
              matchedCand = cand;
              matchedDistM = distM;
              break;
            }
            if (matchedReq) break;
          }
          if (matchedReq && matchedCand) {
            const { data: uLvlRow } = await supabase.from('users').select('user_level').eq('external_user_id', uid).maybeSingle();
            const userLvl = Number(uLvlRow?.user_level ?? 1);
            if (userLvl >= 2) {
              matchedReq.notifiedUsers.add(uid);
              const settings = await getSystemSettings();
              const schedTxt = (settings && settings.sched_texts) ? settings.sched_texts : DEFAULT_SCHED_TEXTS;
              const rawTitle = String(schedTxt.sos_notif_title || DEFAULT_SCHED_TEXTS.sos_notif_title);
              const rawBody = String(schedTxt.sos_notif_body || DEFAULT_SCHED_TEXTS.sos_notif_body);
              const fillVars = (str) => str
                .replace(/\{raggio\}/gi, String(Math.round(matchedReq.radiusM)))
                .replace(/\{crediti\}/gi, String(matchedReq.rewardCredits));
              pendingSos = {
                requestId: matchedReq.id,
                spotId: matchedCand.spot.id,
                slot: matchedCand.slot,
                radiusM: Math.round(matchedReq.radiusM),
                distanceM: Math.round(matchedDistM),
                rewardCredits: matchedReq.rewardCredits,
                title: fillVars(rawTitle),
                body: fillVars(rawBody),
                expiresAt: new Date(matchedReq.expiresAtMs).toISOString(),
              };
            }
          }
        }
      } catch (_) {}
    }
    res.json({
      spot: multi.spotP1 || null,
      spotP1: multi.spotP1 || null,
      spotP2: multi.spotP2 || null,
      p2Privacy: multi.p2Privacy,
      primaryVehicle: multi.primaryVehicle,
      secondaryVehicle: multi.secondaryVehicle,
      fees: multi.fees,
      creditsBalance: multi.creditsBalance,
      pendingSos,
    });
  } catch (err) {
    res.status(500).json({ error: 'Errore controllo stallo utente' });
  }
});


app.post('/api/parking/sos-request', async (req, res) => {
  try {
    await pruneExpiredSosState();
    const { userId, lat, lon, radiusM = 500, userLengthBand = null } = req.body || {};
    const uid = String(userId || '').trim();
    const nLat = Number(lat);
    const nLon = Number(lon);
    const nRad = Math.max(100, Math.min(2500, Math.round(Number(radiusM) || 500)));
    if (!uid || !Number.isFinite(nLat) || !Number.isFinite(nLon)) {
      return res.status(400).json({ error: 'userId, lat e lon richiesti' });
    }
    const settings = await getSystemSettings();
    const enabled = Number(settings.sos_enabled ?? 1) !== 0;
    if (!enabled) {
      return res.status(403).json({ error: 'Funzione SOS Parcheggio temporaneamente disattivata' });
    }
    const nowMs = Date.now();
    const existingReq = getActiveUserSosRequest(uid, nowMs);
    if (existingReq) {
      return res.status(429).json({
        error: 'Hai già una richiesta SOS attiva in zona',
        requestId: existingReq.id,
        activeRequestExpiresInSec: Math.ceil((existingReq.expiresAtMs - nowMs) / 1000),
      });
    }
    const cooldownMin = Math.max(1, Math.min(60, Math.round(Number(settings.sos_cooldown_minutes ?? 10))));
    const ttlMin = Math.max(1, Math.min(30, Math.round(Number(settings.sos_ttl_minutes ?? 5))));
    const lastSentMs = sosRequesterCooldowns.get(uid) || 0;
    const elapsedMs = nowMs - lastSentMs;
    const cooldownMs = cooldownMin * 60000;
    if (lastSentMs > 0 && elapsedMs < cooldownMs) {
      const remainingSec = Math.ceil((cooldownMs - elapsedMs) / 1000);
      return res.status(429).json({
        error: `Puoi inviare un nuovo SOS tra ${Math.ceil(remainingSec / 60)} min`,
        cooldownRemainingSec: remainingSec,
      });
    }
    const costCredits = Math.max(0, Math.min(100, Math.trunc(Number(settings.sos_request_cost_credits ?? 2))));
    const rewardCredits = Math.max(0, Math.min(100, Math.trunc(Number(settings.sos_response_reward_credits ?? 3))));
    let newBalance = null;
    if (useSupabase) {
      const { data: uRow } = await supabase.from('users').select('id, credits_balance').eq('external_user_id', uid).maybeSingle();
      const curBal = Number(uRow?.credits_balance ?? 0);
      if (costCredits > 0 && curBal < costCredits) {
        return res.status(402).json({
          error: `Crediti insufficienti (servono ${costCredits} crediti, saldo attuale ${curBal})`,
          requiredCredits: costCredits,
          currentBalance: curBal,
        });
      }
      if (costCredits > 0) {
        newBalance = await ensureAndAdjustUserCredits(uid, -costCredits, 'SOS_REQUEST_FEE', null);
        await logCreditLedger(uid, -costCredits, newBalance, 'SOS_REQUEST_FEE', {
          note: `Richiesta SOS Parcheggio entro ${nRad}m`,
        });
      } else {
        newBalance = curBal;
      }
    }
    const requestId = `sos_${nowMs}_${Math.random().toString(36).slice(2, 8)}`;
    const expiresAtMs = nowMs + ttlMin * 60000;
    const cleanBand = (userLengthBand != null && Number(userLengthBand) >= 1 && Number(userLengthBand) <= 5)
      ? Math.trunc(Number(userLengthBand))
      : null;
    activeSosRequests.set(requestId, {
      id: requestId,
      requesterUserId: uid,
      lat: nLat,
      lon: nLon,
      radiusM: nRad,
      userLengthBand: cleanBand,
      costCredits,
      rewardCredits,
      createdAtMs: nowMs,
      expiresAtMs,
      positiveCount: 0,
      notifiedUsers: new Set(),
      responses: new Map(),
    });
    sosRequesterCooldowns.set(uid, nowMs);
    await logAuditEvent(uid, 'SOS_REQUEST_SENT', {
      triggerSource: 'SEARCH_SCREEN',
      meta: { requestId, lat: nLat, lon: nLon, radiusM: nRad, costCredits, rewardCredits, ttlMin, newBalance },
    });
    res.json({
      success: true,
      requestId,
      costCharged: costCredits,
      newBalance,
      ttlSeconds: ttlMin * 60,
      cooldownRemainingSec: cooldownMin * 60,
      expiresAt: new Date(expiresAtMs).toISOString(),
    });
  } catch (err) {
    res.status(500).json({ error: 'Errore invio richiesta SOS' });
  }
});

app.post('/api/parking/sos-respond', async (req, res) => {
  try {
    await pruneExpiredSosState();
    const { userId, requestId, spotId, action } = req.body || {};
    const uid = String(userId || '').trim();
    const reqId = String(requestId || '').trim();
    const act = String(action || '').trim().toUpperCase();
    if (!uid || !reqId || !['ETA_5', 'ETA_15', 'DECLINE'].includes(act)) {
      return res.status(400).json({ error: 'Parametri sos-respond non validi' });
    }
    const nowMs = Date.now();
    const reqObj = activeSosRequests.get(reqId);
    if (!reqObj || reqObj.expiresAtMs <= nowMs) {
      return res.json({ success: true, expired: true, message: 'Richiesta SOS già conclusa, grazie!' });
    }
    if (reqObj.responses.has(uid)) {
      return res.json({ success: true, alreadyResponded: true, action: reqObj.responses.get(uid) });
    }

    let ownedSpots = [];
    if (useSupabase) {
      const multi = await vehiclesManager.getUserVehicleSpotsWithPrivacy(uid, null, null);
      if (multi.spotP1) ownedSpots.push(multi.spotP1);
      if (multi.spotP2) ownedSpots.push(multi.spotP2);
    }

    if (act === 'DECLINE') {
      reqObj.responses.set(uid, 'DECLINE');
      const matchedDecline = spotId != null
        ? ownedSpots.find(s => String(s.id) === String(spotId))
        : ownedSpots[0];
      const muteSpotId = matchedDecline ? matchedDecline.id : spotId;
      if (muteSpotId != null && !getActiveSosEstimate(muteSpotId, nowMs)) {
        sosDeclinedMutes.set(`${uid}_${String(muteSpotId)}`, nowMs + 60 * 60000);
      }
      await logAuditEvent(uid, 'SOS_RESPONSE_DECLINED', {
        triggerSource: 'NOTIF_ACTION',
        spotId: muteSpotId ?? null,
        meta: { requestId: reqId },
      });
      return res.json({ success: true, action: 'DECLINE', mutedMinutes: 60 });
    }

    const estMin = act === 'ETA_5' ? 5 : 15;
    let targetSpot = null;
    if (spotId != null) {
      targetSpot = ownedSpots.find(s => String(s.id) === String(spotId)) || null;
    } else {
      targetSpot = ownedSpots.find(s => s.status === 'OCCUPIED' && getDistanceMeters(reqObj.lat, reqObj.lon, Number(s.latitude), Number(s.longitude)) <= reqObj.radiusM)
        || ownedSpots.find(s => s.status === 'OCCUPIED')
        || null;
    }
    if (!targetSpot) {
      return res.status(404).json({ error: 'Nessuno stallo associato trovato per questo utente' });
    }
    if (targetSpot.status !== 'OCCUPIED' || getActiveSosEstimate(targetSpot.id, nowMs)) {
      return res.status(409).json({ error: 'Stallo già in rilascio o non più occupato', alreadyActive: true });
    }

    const targetSpotId = targetSpot.id;
    if (useSupabase) {
      const { data: updRows, error: updErr } = await supabase
        .from('parking_spots')
        .update({
          status: 'LEAVING_SOON',
          available_in_minutes: null,
          confirmed_at: new Date(nowMs).toISOString(),
          updated_at: new Date(nowMs).toISOString(),
        })
        .eq('id', targetSpotId)
        .eq('status', 'OCCUPIED')
        .select('id');
      if (updErr || !updRows || updRows.length === 0) {
        return res.status(409).json({ error: 'Stallo non più in stato occupato', alreadyActive: true });
      }
    }

    reqObj.responses.set(uid, act);
    reqObj.positiveCount = (reqObj.positiveCount || 0) + 1;
    const noShowDeadlineMs = nowMs + (estMin + 5) * 60000;
    const rewardExpiresAtMs = nowMs + (estMin + 25) * 60000;
    activeSosSpotEstimates.set(String(targetSpotId), {
      requestId: reqId,
      responderUserId: uid,
      spotId: targetSpotId,
      estimateMinutes: estMin,
      rewardCredits: reqObj.rewardCredits,
      createdAtMs: nowMs,
      noShowDeadlineMs,
      rewardExpiresAtMs,
      verifiedMovement: false,
      processingExpiry: false,
      rewarded: false,
      penalized: false,
    });
    await logAuditEvent(uid, 'SOS_RESPONSE_ESTIMATE', {
      triggerSource: 'NOTIF_ACTION',
      spotId: targetSpotId,
      meta: { requestId: reqId, estimateMinutes: estMin, rewardCredits: reqObj.rewardCredits, noShowDeadlineMin: estMin + 5 },
    });
    res.json({
      success: true,
      action: act,
      spotId: targetSpotId,
      estimateMinutes: estMin,
      pendingRewardCredits: reqObj.rewardCredits,
      expiresAt: new Date(noShowDeadlineMs).toISOString(),
    });
  } catch (err) {
    res.status(500).json({ error: 'Errore risposta SOS' });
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
    pruneExpiredPendingCountdownReleases();
    const pendingIds = [...new Set([...pendingCountdownReleases.keys(), ...pendingApproachingReleases.keys()])];
    let rows = [];
    if (useSupabase) {
      const expireIso = new Date(Date.now() - totalFreeWindowMs).toISOString();
      await supabase.from('parking_spots').delete().eq('status', 'FREE').lt('updated_at', expireIso);
      const { data, error } = await supabase.from('parking_spots').select('*').in('status', ['LEAVING_SOON', 'FREE']);
      if (error) throw error;
      rows = data || [];
      if (pendingIds.length > 0) {
        const existingIdSet = new Set(rows.map(r => String(r.id)));
        const missingPending = pendingIds.filter(id => !existingIdSet.has(id));
        if (missingPending.length > 0) {
          const { data: pRows } = await supabase.from('parking_spots').select('*').in('id', missingPending).eq('status', 'OCCUPIED');
          if (Array.isArray(pRows) && pRows.length > 0) rows = rows.concat(pRows);
        }
      }
    } else {
      rows = db.prepare("SELECT * FROM parking_spots WHERE status IN ('LEAVING_SOON', 'FREE')").all();
      if (pendingIds.length > 0) {
        const existingIdSet = new Set(rows.map(r => String(r.id)));
        const occRows = db.prepare("SELECT * FROM parking_spots WHERE status = 'OCCUPIED'").all();
        for (const r of occRows) {
          if ((pendingCountdownReleases.has(String(r.id)) || pendingApproachingReleases.has(String(r.id))) && !existingIdSet.has(String(r.id))) rows.push(r);
        }
      }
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
      if (r.status !== 'FREE') return true;
      const refTs = r.released_at || r.updated_at;
      if (!refTs) return true;
      return Math.max(0, nowMs - parseUtcMs(refTs)) < totalFreeWindowMs;
    });
    const _schedTxt = (settings && settings.sched_texts) ? settings.sched_texts : DEFAULT_SCHED_TEXTS;
    const _maxWinGhostMs = ((settings.fin_rilascio_min || 30) + 5) * 60000;
    const _staleWinIds = activeRows.filter(r => r.status === 'LEAVING_SOON' && r.available_in_minutes == null && !getActiveSosEstimate(r.id, nowMs) && r.updated_at && (nowMs - parseUtcMs(r.updated_at)) > _maxWinGhostMs).map(r => r.id);
    if (_staleWinIds.length > 0 && useSupabase) {
      supabase.from('parking_spots').update({ status: 'OCCUPIED', confirmed_at: null, verification_deadline: null, updated_at: new Date().toISOString() }).in('id', _staleWinIds).then(() => {}).catch(() => {});
    }
    const cleanRows = _staleWinIds.length > 0 ? activeRows.filter(r => !_staleWinIds.includes(r.id) || pendingCountdownReleases.has(String(r.id))) : activeRows;
    const betaOwnerSet = new Set();
    const level1OwnerSet = new Set();
    if (useSupabase && cleanRows.length > 0) {
      try {
        const ownerIds = [...new Set(cleanRows.map(r => r.user_id).filter(Boolean))];
        if (ownerIds.length > 0) {
          const { data: uRows } = await supabase.from('users').select('external_user_id, is_beta_tester, user_level').in('external_user_id', ownerIds);
          if (Array.isArray(uRows)) {
            for (const u of uRows) {
              if (u && u.is_beta_tester && u.external_user_id) betaOwnerSet.add(u.external_user_id);
              if (u && u.external_user_id && Number(u.user_level) === 1) level1OwnerSet.add(u.external_user_id);
            }
          }
        }
      } catch (_) {}
    }
    const visibleRows = cleanRows.filter(r => !(r.user_id && level1OwnerSet.has(r.user_id)));
    const fallbackBandBySpotId = new Map();
    if (useSupabase && visibleRows.length > 0) {
      const missingBandRows = visibleRows.filter(r => r.vacated_length_band == null);
      if (missingBandRows.length > 0) {
        try {
          const vIds = [...new Set(missingBandRows.map(r => r.vehicle_id).filter(Boolean))];
          const uIds = [...new Set(missingBandRows.filter(r => !r.vehicle_id).map(r => r.user_id).filter(Boolean))];
          const bandByVeh = new Map();
          const bandByOwner = new Map();
          if (vIds.length > 0) {
            const { data: vRows } = await supabase.from('vehicles').select('id, length_band').in('id', vIds);
            for (const v of (vRows || [])) {
              const b = v && v.length_band != null ? Math.trunc(Number(v.length_band)) : null;
              if (b >= 1 && b <= 5) bandByVeh.set(v.id, b);
            }
          }
          if (uIds.length > 0) {
            const { data: oRows } = await supabase.from('vehicles').select('owner_user_id, length_band').in('owner_user_id', uIds);
            for (const v of (oRows || [])) {
              const b = v && v.length_band != null ? Math.trunc(Number(v.length_band)) : null;
              if (b >= 1 && b <= 5 && !bandByOwner.has(v.owner_user_id)) bandByOwner.set(v.owner_user_id, b);
            }
          }
          for (const r of missingBandRows) {
            const rb = (r.vehicle_id && bandByVeh.get(r.vehicle_id)) || (r.user_id && bandByOwner.get(r.user_id)) || null;
            if (rb) fallbackBandBySpotId.set(r.id, rb);
          }
        } catch (_) {}
      }
    }
    const formatted = visibleRows.map(r => {
      const pInfo = (r.status === 'OCCUPIED' || r.status === 'LEAVING_SOON') ? pendingCountdownReleases.get(String(r.id)) : null;
      const isCountdownReleasing = Boolean(pInfo && pInfo.expiresAtMs > nowMs);
      const aInfo = (r.status === 'OCCUPIED') ? pendingApproachingReleases.get(String(r.id)) : null;
      const isApproaching = Boolean(!isCountdownReleasing && aInfo && aInfo.expiresAtMs > nowMs);
      const sosEst = getActiveSosEstimate(r.id, nowMs);
      if (sosEst && (isCountdownReleasing || r.available_in_minutes != null)) sosEst.verifiedMovement = true;
      const isSosEstimate = Boolean(!isCountdownReleasing && !isApproaching && sosEst && r.status === 'LEAVING_SOON' && r.available_in_minutes == null);
      const effStatus = isCountdownReleasing ? 'RELEASING' : (isApproaching ? 'APPROACHING' : r.status);
      return {
        id: r.id, userId: r.user_id, latitude: r.latitude, longitude: r.longitude,
        status: effStatus,
        bookable: !isCountdownReleasing && !isApproaching && !isSosEstimate && (r.status === 'FREE' || (r.status === 'LEAVING_SOON' && r.available_in_minutes != null && Number(r.available_in_minutes) > 0)),
        releasingTtlSec: isCountdownReleasing ? Math.max(5, Math.ceil((pInfo.expiresAtMs - nowMs) / 1000)) : (isApproaching ? Math.max(5, Math.ceil((aInfo.expiresAtMs - nowMs) / 1000)) : null),
        isBetaTester: betaOwnerSet.has(r.user_id),
        isApproaching,
        isSosEstimate,
        sosEstimateMinutes: isSosEstimate ? sosEst.estimateMinutes : null,
        windowConfirmed: effStatus === 'LEAVING_SOON' ? (r.available_in_minutes != null || r.confirmed_at != null) : !isApproaching,
        pinBannerMsg: isApproaching
          ? "In aggiornamento: l'utente si sta avvicinando al parcheggio"
          : (isSosEstimate
            ? `In aggiornamento: l'utente stima libero in ${sosEst.estimateMinutes} minuti`
            : ((effStatus === 'LEAVING_SOON' && r.available_in_minutes == null) ? (r.confirmed_at != null ? _schedTxt.sched_pin_soon_msg : _schedTxt.sched_pin_unconfirmed_msg) : null)),
        availableInMinutes: effStatus === 'LEAVING_SOON' ? (r.available_in_minutes == null ? null : Math.max(1, Number(r.available_in_minutes))) : (effStatus === 'RELEASING' ? 0 : r.available_in_minutes),
        vacatedLengthBand: r.vacated_length_band != null ? Number(r.vacated_length_band) : (fallbackBandBySpotId.get(r.id) ?? null),
        releasedAt: r.released_at || (effStatus === 'FREE' ? r.updated_at : null),
        elapsedFreeSec: effStatus === 'FREE' && (r.released_at || r.updated_at) ? Math.max(0, Math.floor((nowMs - parseUtcMs(r.released_at || r.updated_at)) / 1000)) : 0,
        updatedAt: r.updated_at,
        distanceMeters: (lat && lon) ? Math.round(getDistanceMeters(parseFloat(lat), parseFloat(lon), r.latitude, r.longitude)) : null
      };
    });
    const result = (lat && lon)
      ? formatted.filter(s => s.distanceMeters <= parseFloat(radius)).sort((a, b) => a.distanceMeters - b.distanceMeters)
      : formatted;
    // [GEOFENCE_SOLID_V4]
    const feeSearch = Number(settings.fee_search ?? settings.search_fee ?? 5);
    const parkingTexts = settings.parking_texts || {};
    const sosCooldownMin = Math.max(1, Math.min(60, Math.round(Number(settings.sos_cooldown_minutes ?? 10))));
    const reqUid = req.query?.userId ? String(req.query.userId).trim() : '';
    const lastSosMs = reqUid ? (sosRequesterCooldowns.get(reqUid) || 0) : 0;
    const sosCooldownRemainingSec = lastSosMs > 0 ? Math.max(0, Math.ceil((lastSosMs + sosCooldownMin * 60000 - nowMs) / 1000)) : 0;
    const activeUserSos = reqUid ? getActiveUserSosRequest(reqUid, nowMs) : null;
    const sosConfig = {
      enabled: Number(settings.sos_enabled ?? 1) !== 0,
      buttonLabel: String(_schedTxt.sos_button_label || DEFAULT_SCHED_TEXTS.sos_button_label),
      costCredits: Math.max(0, Math.min(100, Math.trunc(Number(settings.sos_request_cost_credits ?? 2)))),
      rewardCredits: Math.max(0, Math.min(100, Math.trunc(Number(settings.sos_response_reward_credits ?? 3)))),
      ttlMinutes: Math.max(1, Math.min(30, Math.round(Number(settings.sos_ttl_minutes ?? 5)))),
      cooldownMinutes: sosCooldownMin,
      cooldownRemainingSec: sosCooldownRemainingSec,
      activeRequestExpiresInSec: activeUserSos ? Math.max(0, Math.ceil((activeUserSos.expiresAtMs - nowMs) / 1000)) : 0,
    };
    res.json({ count: result.length, appliedRadius: Number(radius), feeSearch, tStalloLiberoSec, tStalloForseLiberoSec, parkingTexts, sosConfig, spots: result });
  } catch (err) {
    res.status(500).json({ error: 'Errore interno del database' });
  }
});

app.post('/api/parking/park', async (req, res) => {
  if (global.__coTravelManager && req.body?.userId && global.__coTravelManager.isDormantCoMoving(req.body.userId)) return res.status(409).json({ error: 'Profilo agganciato in Co-Movimento: parcheggio sospeso.' });
  try {
    const { userId, latitude, longitude, detectionMethod = 'SENSOR_FUSION', accuracyM = null, telemetry = null, vehicleId = null, vehicleSlot = 1 } = req.body;
    if (!userId || latitude == null || longitude == null) return res.status(400).json({ error: 'Parametri mancanti' });
    if (useSupabase) {
      const { data: uLvlRow } = await supabase.from('users').select('user_level').eq('external_user_id', userId).maybeSingle();
      if (uLvlRow && Number(uLvlRow.user_level) === 1) {
        return res.status(200).json({ success: true, privateLocalOnly: true, vehicleSlot: 1, status: 'PRIVATE_LOCAL' });
      }
    }
    const resolved = await vehiclesManager.resolveVehicleForAction(userId, { vehicleId, vehicleSlot });
    if (!resolved.allowed) return res.status(403).json({ error: resolved.error || 'Veicolo non autorizzato' });
    const effVehId = resolved.vehicleId || null;
    const effSlot = resolved.slot || 1;
    const spotId = `SPOT-${userId}-S${effSlot}-${Date.now()}`;
    const nowIso = new Date().toISOString();
    if (useSupabase) {
      const rawParkedBand = (resolved.vehicle && resolved.vehicle.length_band != null)
        ? Math.trunc(Number(resolved.vehicle.length_band))
        : null;
      const parkedBand = (rawParkedBand >= 1 && rawParkedBand <= 5)
        ? rawParkedBand
        : await resolveVehicleLengthBand(effVehId, userId);
      if (resolved.schemaReady && effVehId) {
        await supabase.from('parking_spots').delete().eq('vehicle_id', effVehId);
        const ownerUid = (resolved.vehicle && resolved.vehicle.owner_user_id) ? resolved.vehicle.owner_user_id : userId;
        await supabase.from('parking_spots').delete().in('user_id', [...new Set([userId, ownerUid])]).is('vehicle_id', null);
        const { error } = await supabase.from('parking_spots').insert({
          id: spotId, user_id: userId, vehicle_id: effVehId, latitude, longitude, status: 'OCCUPIED',
          available_in_minutes: 0, vacated_length_band: parkedBand, released_at: null,
          detection_method: detectionMethod, created_at: nowIso, updated_at: nowIso
        });
        if (error) throw error;
      } else {
        await supabase.from('parking_spots').delete().eq('user_id', userId);
        const { error } = await supabase.from('parking_spots').insert({
          id: spotId, user_id: userId, latitude, longitude, status: 'OCCUPIED',
          available_in_minutes: 0, vacated_length_band: parkedBand, released_at: null,
          detection_method: detectionMethod, created_at: nowIso, updated_at: nowIso
        });
        if (error) throw error;
      }
    }
    const cleanMeta = (telemetry && typeof telemetry === 'object') ? { ...telemetry } : {};
    if (effVehId) cleanMeta.vehicleId = effVehId;
    cleanMeta.vehicleSlot = effSlot;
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
    res.status(201).json({ success: true, spotId, vehicleId: effVehId, vehicleSlot: effSlot, status: 'OCCUPIED' });
  } catch (err) {
    res.status(500).json({ error: 'Errore registrazione parcheggio' });
  }
});

app.post('/api/parking/cancel-park', async (req, res) => {
  try {
    const { userId, vehicleId = null, vehicleSlot = 1 } = req.body || {};
    if (!userId) return res.status(400).json({ error: 'userId richiesto' });
    const resolved = await vehiclesManager.resolveVehicleForAction(userId, { vehicleId, vehicleSlot });
    if (!resolved.allowed) return res.status(403).json({ error: resolved.error || 'Veicolo non autorizzato' });
    const effVehId = resolved.vehicleId || null;
    const effSlot = resolved.slot || 1;
    clearPendingCountdownForUser(userId, effSlot);
    if (useSupabase) {
      if (resolved.schemaReady && effVehId) {
        await supabase.from('parking_spots').delete().eq('vehicle_id', effVehId);
      } else {
        await supabase.from('parking_spots').delete().eq('user_id', userId);
      }
    }
    await logAuditEvent(userId, 'PARK_CANCELLED', {
      triggerSource: 'MANUAL_CANCEL_PARK',
      meta: { vehicleId: effVehId, vehicleSlot: effSlot },
    });
    res.status(200).json({ success: true, vehicleId: effVehId, vehicleSlot: effSlot, status: 'CANCELLED' });
  } catch (err) {
    res.status(500).json({ error: 'Errore annullamento parcheggio' });
  }
});

app.post('/api/parking/confirm-release', async (req, res) => {
  try {
    const {
      userId,
      triggerSource = 'USER_CONFIRM',
      ruleId = null,
      ruleType = null,
      occurrenceKey = null,
      idempotencyKey = null,
      windowRemainingMinutes = null,
      vehicleId = null,
      vehicleSlot = 1,
    } = req.body;
    if (!userId) return res.status(400).json({ error: 'userId richiesto' });
    const resolved = await vehiclesManager.resolveVehicleForAction(userId, { vehicleId, vehicleSlot });
    if (!resolved.allowed) return res.status(403).json({ error: resolved.error || 'Veicolo non autorizzato' });
    const effVehId = resolved.vehicleId || null;
    const effSlot = resolved.slot || 1;
    if (global.__coTravelManager) {
      if (global.__coTravelManager.isDormantCoMoving(userId)) return res.status(409).json({ error: 'Profilo agganciato in Co-Movimento: rilascio sospeso.' });
      if (triggerSource !== 'SCHEDULED_WINDOW_UNCONFIRMED') global.__coTravelManager.onLeaderReleaseEvent({ userId, triggerType: String(triggerSource || 'USER_CONFIRM'), vehicleId: effVehId, lat: req.body?.lat ?? null, lon: req.body?.lon ?? null, isScheduled: String(triggerSource || '').startsWith('SCHEDULED_') });
    }

    const settings = await getSystemSettings();
    const baseDelta = settings.release_delta_minutes || 5;
    const isSched = String(triggerSource || '').startsWith('SCHEDULED_');
    const isUnconfirmedWindow = (triggerSource === 'SCHEDULED_WINDOW_UNCONFIRMED');
    if (!isUnconfirmedWindow) clearPendingApproachingForUser(userId, null);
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

    let targetSpotId = null;
    if (useSupabase) {
      const curSpot = await vehiclesManager.findActiveSpotForVehicleOrUser(userId, effVehId, effSlot, ['OCCUPIED', 'LEAVING_SOON', 'RESERVED']);
      if (!curSpot) return res.status(404).json({ error: 'Nessuna auto parcheggiata' });
      targetSpotId = curSpot.id;

      if (curSpot.status === 'RESERVED') {
        if (availableInMinutes != null) {
          await supabase.from('parking_spots').update({ available_in_minutes: availableInMinutes, updated_at: now.toISOString() }).eq('id', curSpot.id);
        }
        return res.json({ success: true, spotId: curSpot.id, vehicleId: effVehId, vehicleSlot: effSlot, status: 'RESERVED', deltaMinutes, verificationDeadline: deadline });
      }
      if (isWindowOpenOnly) {
        if (curSpot.status === 'LEAVING_SOON' && curSpot.available_in_minutes != null) {
          return res.json({ success: true, spotId: curSpot.id, status: 'LEAVING_SOON', keptDynamicEta: true });
        }
        if (isUnconfirmedWindow && curSpot.status === 'LEAVING_SOON' && curSpot.confirmed_at != null) {
          return res.json({ success: true, spotId: curSpot.id, status: 'LEAVING_SOON', keptConfirmedWindow: true });
        }
      }
      const leavingBand = await resolveVehicleLengthBand(effVehId || curSpot.vehicle_id, userId);
      const updFields = {
        status: 'LEAVING_SOON',
        available_in_minutes: availableInMinutes,
        confirmed_at: isUnconfirmedWindow ? null : now.toISOString(),
        verification_deadline: deadline,
        updated_at: now.toISOString(),
      };
      if (leavingBand != null) updFields.vacated_length_band = leavingBand;
      if (resolved.schemaReady) updFields.releasing_user_id = userId;
      const { error } = await supabase.from('parking_spots').update(updFields).eq('id', curSpot.id);
      if (error) throw error;
    }

    if (targetSpotId) {
      if (triggerSource === 'BETA_AUTO_GEOFENCE') betaAutoLeavingSpots.add(String(targetSpotId));
      else betaAutoLeavingSpots.delete(String(targetSpotId));
    }
    const trackKey = targetSpotId || userId;
    if (isSched) {
      const schedEntry = {
        ruleType: ruleType === 'TODAY' ? 'TODAY' : 'RECURRING',
        ruleId,
        occurrenceKey: occurrenceKey || idempotencyKey || `${new Date().toISOString().slice(0, 10)}_${ruleId || 'sched'}`,
        triggerSource,
      };
      activeScheduledReleases.set(trackKey, schedEntry);
      activeScheduledReleases.set(userId, schedEntry);
    } else {
      activeScheduledReleases.delete(trackKey);
      if (effSlot === 1) activeScheduledReleases.delete(userId);
    }
    if (isWindowOpenOnly || availableInMinutes === null) {
      activeApproachTracker.delete(trackKey);
    } else {
      activeApproachTracker.set(trackKey, {
        startedAtMs: now.getTime(),
        minEtaSeen: availableInMinutes,
        isSched,
        extensionsCount: 0,
      });
    }
    await logAuditEvent(userId, 'PROMPT_ACCEPTED', {
      triggerSource,
      spotId: targetSpotId,
      meta: { availableInMinutes, deltaMinutes, ruleId, ruleType, occurrenceKey, vehicleId: effVehId, vehicleSlot: effSlot },
    });
    res.json({ success: true, spotId: targetSpotId, vehicleId: effVehId, vehicleSlot: effSlot, status: 'LEAVING_SOON', deltaMinutes, verificationDeadline: deadline });
  } catch (err) {
    res.status(500).json({ error: 'Errore conferma rilascio' });
  }
});

app.post('/api/parking/cancel-release', async (req, res) => {
  if (global.__coTravelManager && req.body?.userId) global.__coTravelManager.onLeaderCancelEvent(req.body.userId, 'CANCEL_RELEASE');
  try {
    const { userId, cancelReason, vehicleId = null, vehicleSlot = null, spotId: reqSpotId = null } = req.body;
    const triggerSource = cancelReason || req.body.triggerSource || 'BETA_AUTO_REVOKE';
    if (!userId) return res.status(400).json({ error: 'userId richiesto' });

    const resolved = (vehicleId || vehicleSlot)
      ? await vehiclesManager.resolveVehicleForAction(userId, { vehicleId, vehicleSlot })
      : { schemaReady: await vehiclesManager.isMultiCarSchemaReady(), vehicleId: null, slot: 1, allowed: true };

    let reverted = false;
    let wasReserved = false;
    let penaltyApplied = 0;
    let newBalance = null;
    let spotId = null;

    if (useSupabase) {
      let prevRows = [];
      if (reqSpotId) {
        const { data } = await supabase.from('parking_spots').select('*').eq('id', reqSpotId).in('status', ['LEAVING_SOON', 'RESERVED']);
        prevRows = data || [];
      } else if (resolved.vehicleId) {
        const { data } = await supabase.from('parking_spots').select('*').eq('vehicle_id', resolved.vehicleId).in('status', ['LEAVING_SOON', 'RESERVED']);
        prevRows = data || [];
      } else if (resolved.schemaReady) {
        const { data } = await supabase.from('parking_spots').select('*').or(`releasing_user_id.eq.${userId},user_id.eq.${userId}`).in('status', ['LEAVING_SOON', 'RESERVED']).order('updated_at', { ascending: false });
        prevRows = data || [];
      } else {
        const { data } = await supabase.from('parking_spots').select('*').eq('user_id', userId).in('status', ['LEAVING_SOON', 'RESERVED']).order('updated_at', { ascending: false });
        prevRows = data || [];
      }

      if (triggerSource === 'SCHEDULED_WINDOW_EXPIRED_NO_MOVEMENT' && (!prevRows || prevRows.length === 0)) {
        return res.json({ success: true, reverted: false, alreadyExpiredStageOne: true, penaltyApplied: 0 });
      }

      // Protezione multi-utente famiglia: un rifiuto passivo locale non annulla il rilascio avviato da un altro familiare
      const passiveCancel = ['USER_DENY', 'BETA_AUTO_REVOKE'].includes(triggerSource);
      const filteredRows = (prevRows || []).filter((r) => {
        if (passiveCancel && r.releasing_user_id && String(r.releasing_user_id) !== String(userId)) {
          return false;
        }
        return true;
      });

      if (filteredRows.length > 0) {
        wasReserved = filteredRows.some((r) => r.status === 'RESERVED');
        const ids = filteredRows.map((r) => r.id);
        ids.forEach((id) => { activeScheduledReleases.delete(id); activeApproachTracker.delete(id); });
        activeScheduledReleases.delete(userId);
        activeApproachTracker.delete(userId);

        const updFields = {
          status: 'OCCUPIED',
          available_in_minutes: null,
          confirmed_at: null,
          verification_deadline: null,
          updated_at: new Date().toISOString(),
        };
        if (resolved.schemaReady) updFields.releasing_user_id = null;
        const { data, error } = await supabase.from('parking_spots').update(updFields).in('id', ids).select();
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
        note: 'Penalità annullamento rilascio già prenotato',
      });
    }
    if (reverted) {
      await logAuditEvent(userId, 'RELEASE_CANCELLED', {
        triggerSource,
        spotId,
        meta: { reverted: true, wasReserved, penaltyApplied, newBalance },
      });
    }
    res.json({ success: true, status: 'OCCUPIED', reverted, wasReserved, penaltyApplied, newBalance });
  } catch (err) {
    res.status(500).json({ error: 'Errore revoca rilascio' });
  }
});

app.post('/api/parking/leaving', async (req, res) => {
  try {
    const { userId, vehicleId = null, vehicleSlot = null, spotId: reqSpotId = null } = req.body;
    if (useSupabase && userId) {
      const { data: uLvlRow } = await supabase.from('users').select('user_level').eq('external_user_id', userId).maybeSingle();
      if (uLvlRow && Number(uLvlRow.user_level) === 1) {
        const sLvl = await getSystemSettings();
        return res.status(403).json({ error: `La segnalazione di rilascio è disponibile dal livello ${sLvl.user_level_2_name || 'Tester'} in poi.` });
      }
    }
    const cleanEta = Math.max(1, Math.round(Number(req.body?.availableInMinutes) || 2));
    let deadlineExtended = false;
    let effectiveDeadline = null;
    if (userId) {
      const now = new Date();
      const nowMs = now.getTime();
      const nowIso = now.toISOString();
      if (useSupabase) {
        let spot = null;
        const schemaReady = await vehiclesManager.isMultiCarSchemaReady();
        if (reqSpotId) {
          const { data } = await supabase.from('parking_spots').select('*').eq('id', reqSpotId).in('status', ['LEAVING_SOON', 'RESERVED']).limit(1);
          spot = data && data[0];
        } else if (vehicleId || vehicleSlot) {
          const resolved = await vehiclesManager.resolveVehicleForAction(userId, { vehicleId, vehicleSlot });
          spot = await vehiclesManager.findActiveSpotForVehicleOrUser(userId, resolved.vehicleId, resolved.slot, ['LEAVING_SOON', 'RESERVED']);
        } else if (schemaReady) {
          const { data } = await supabase.from('parking_spots').select('*').or(`releasing_user_id.eq.${userId},user_id.eq.${userId}`).in('status', ['LEAVING_SOON', 'RESERVED']).order('updated_at', { ascending: false }).limit(1);
          spot = data && data[0];
        } else {
          const { data } = await supabase.from('parking_spots').select('*').eq('user_id', userId).in('status', ['LEAVING_SOON', 'RESERVED']).order('updated_at', { ascending: false }).limit(1);
          spot = data && data[0];
        }
        if (spot) {
          clearPendingApproachingForUser(userId, null);
          const trackKey = spot.id;
          const prevEta = spot.available_in_minutes != null ? Number(spot.available_in_minutes) : null;
          const isSched = activeScheduledReleases.has(trackKey) || activeScheduledReleases.has(userId);
          let tracker = activeApproachTracker.get(trackKey) || activeApproachTracker.get(userId);
          if (!tracker) {
            tracker = {
              startedAtMs: spot.confirmed_at ? parseDbUtcMs(spot.confirmed_at) : nowMs,
              minEtaSeen: (prevEta != null && prevEta > 0) ? prevEta : cleanEta,
              isSched,
              extensionsCount: 0,
            };
            activeApproachTracker.set(trackKey, tracker);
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
              meta: { prevEta, newEta: cleanEta, verificationDeadline: effectiveDeadline, extensionsCount: tracker.extensionsCount },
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

app.locals.pendingCountdownReleases = pendingCountdownReleases;
app.locals.pendingApproachingReleases = pendingApproachingReleases;

app.post('/api/parking/approaching', async (req, res) => {
  try {
    const { userId, vehicleId = null, vehicleSlot = 1, ttlSec = 120 } = req.body || {};
    if (!userId) return res.status(400).json({ error: 'userId richiesto' });
    if (global.__coTravelManager && global.__coTravelManager.isDormantCoMoving(userId)) {
      clearPendingApproachingForUser(userId, null);
      return res.status(409).json({ error: 'Co-Movimento attivo' });
    }
    const resolved = await vehiclesManager.resolveVehicleForAction(userId, { vehicleId, vehicleSlot });
    if (!resolved.allowed) return res.status(403).json({ error: resolved.error || 'Veicolo non autorizzato' });
    const effVehId = resolved.vehicleId || null;
    const effSlot = resolved.slot || 1;
    let spotRow = null;
    if (useSupabase) {
      if (effSlot === 2) {
        const multi = await vehiclesManager.getUserVehicleSpotsWithPrivacy(userId, null, null);
        if (multi && multi.p2Privacy && multi.p2Privacy.hidden) {
          clearPendingApproachingForUser(userId, 2);
          return res.status(200).json({ success: false, reason: 'P2_PRIVACY_HIDDEN' });
        }
      }
      spotRow = await vehiclesManager.findActiveSpotForVehicleOrUser(userId, effVehId, effSlot, ['OCCUPIED']);
    } else {
      spotRow = db.prepare("SELECT id, status FROM parking_spots WHERE user_id = ? AND status = 'OCCUPIED' ORDER BY id DESC LIMIT 1").get(userId);
    }
    if (!spotRow || !spotRow.id) {
      return res.status(200).json({ success: false, reason: 'NO_OCCUPIED_SPOT' });
    }
    const safeTtlSec = Math.max(60, Math.min(300, Math.round(Number(ttlSec || 120))));
    pendingApproachingReleases.set(String(spotRow.id), {
      userId: String(userId),
      vehicleSlot: effSlot,
      expiresAtMs: Date.now() + safeTtlSec * 1000,
    });
    return res.status(200).json({ success: true, spotId: spotRow.id, vehicleSlot: effSlot, ttlSec: safeTtlSec, status: 'APPROACHING' });
  } catch (err) {
    return res.status(500).json({ error: 'Errore stato approaching' });
  }
});

app.post('/api/parking/approaching-cancel', async (req, res) => {
  try {
    const { userId, vehicleSlot = null } = req.body || {};
    if (!userId) return res.status(400).json({ error: 'userId richiesto' });
    const cleared = clearPendingApproachingForUser(userId, vehicleSlot);
    return res.status(200).json({ success: true, cleared });
  } catch (err) {
    return res.status(500).json({ error: 'Errore annullamento approaching' });
  }
});

app.post('/api/parking/countdown-start', async (req, res) => {
  try {
    const { userId, vehicleId = null, vehicleSlot = 1, countdownSec = 10, triggerSource = 'GPS', clientSeq = 0 } = req.body || {};
    if (!userId) return res.status(400).json({ error: 'userId richiesto' });
    if (global.__coTravelManager && global.__coTravelManager.isDormantCoMoving(userId)) {
      return res.status(409).json({ error: 'Co-Movimento attivo' });
    }
    pruneExpiredPendingCountdownReleases();
    const seqNum = Number(clientSeq) || 0;
    const lastCancel = lastCancelledCountdownSeqByUser.get(String(userId));
    if (seqNum > 0 && lastCancel && lastCancel.seq >= seqNum) {
      return res.json({ success: false, ignoredLateStart: true });
    }
    const resolved = await vehiclesManager.resolveVehicleForAction(userId, { vehicleId, vehicleSlot });
    const effVehId = resolved.vehicleId || null;
    const effSlot = resolved.slot || 1;
    let curSpot = null;
    if (useSupabase) {
      curSpot = await vehiclesManager.findActiveSpotForVehicleOrUser(userId, effVehId, effSlot, ['OCCUPIED', 'LEAVING_SOON']);
    } else {
      curSpot = db.prepare("SELECT * FROM parking_spots WHERE user_id = ? AND status IN ('OCCUPIED', 'LEAVING_SOON') ORDER BY id DESC LIMIT 1").get(userId);
    }
    if (!curSpot) return res.json({ success: false, ignored: true });
    if (resolved.schemaReady && effVehId && curSpot.vehicle_id && String(curSpot.vehicle_id) !== String(effVehId)) {
      return res.json({ success: false, ignoredWrongVehicle: true });
    }
    const nowMs = Date.now();
    const ttlSec = Math.max(15, Math.min(120, (Number(countdownSec) || 10) + 12));
    clearPendingApproachingForUser(userId, null);
    pendingCountdownReleases.set(String(curSpot.id), {
      startedAtMs: nowMs,
      expiresAtMs: nowMs + ttlSec * 1000,
      userId: String(userId),
      vehicleSlot: effSlot,
      seq: seqNum,
      source: String(triggerSource || 'GPS').toUpperCase()
    });
    return res.json({ success: true, spotId: curSpot.id, status: 'RELEASING', ttlSec });
  } catch (err) {
    return res.status(500).json({ error: 'Errore avvio pre-rilascio countdown' });
  }
});

app.post('/api/parking/countdown-cancel', async (req, res) => {
  try {
    const { userId, vehicleId = null, vehicleSlot = null, clientSeq = 0 } = req.body || {};
    if (!userId) return res.status(400).json({ error: 'userId richiesto' });
    const nowMs = Date.now();
    const seqNum = Number(clientSeq) || 0;
    const prevCancel = lastCancelledCountdownSeqByUser.get(String(userId));
    const effCancelSeq = Math.max(seqNum, prevCancel ? prevCancel.seq : 0);
    if (effCancelSeq > 0) {
      lastCancelledCountdownSeqByUser.set(String(userId), { seq: effCancelSeq, atMs: nowMs });
    }
    let cleared = clearPendingCountdownForUser(userId, vehicleSlot);
    if (cleared === 0) {
      try {
        const resolved = await vehiclesManager.resolveVehicleForAction(userId, { vehicleId, vehicleSlot: vehicleSlot || 1 });
        const effVehId = resolved.vehicleId || null;
        const effSlot = resolved.slot || 1;
        if (useSupabase) {
          const curSpot = await vehiclesManager.findActiveSpotForVehicleOrUser(userId, effVehId, effSlot, ['OCCUPIED', 'LEAVING_SOON', 'RESERVED']);
          if (curSpot && pendingCountdownReleases.delete(String(curSpot.id))) cleared++;
        }
      } catch (_) {}
    }
    if (cleared === 0 && vehicleSlot == null) {
      cleared += clearPendingCountdownForUser(userId, null);
    }
    return res.json({ success: true, cleared });
  } catch (err) {
    return res.status(500).json({ error: 'Errore annullamento pre-rilascio countdown' });
  }
});

app.post('/api/parking/release', async (req, res) => {
  try {
    await processExpiredReleaseVerifications();
    const {
      userId,
      vehicleId = null,
      vehicleSlot = 1,
      declaredVehicleId = null,
      declaredVehicleSlot = null,
      wrongCarTaken = false,
    } = req.body;
    if (!userId) return res.status(400).json({ error: 'userId richiesto' });
    const settings = await getSystemSettings();
    const reward = Math.max(0, Math.trunc(Number(settings.reward_release ?? 10)));
    const bookingRewardCfg = Math.max(0, Math.trunc(Number(settings.reward_booking ?? 10)));
    const wrongCarPenalty = Math.abs(Number(settings.p_errata_auto ?? 10));
    const nowIso = new Date().toISOString();

    if (global.__coTravelManager && global.__coTravelManager.isDormantCoMoving(userId)) return res.status(409).json({ error: 'Profilo agganciato in Co-Movimento: rilascio sospeso.' });
    const resolvedActual = await vehiclesManager.resolveVehicleForAction(userId, { vehicleId, vehicleSlot });
    const actualVehId = resolvedActual.vehicleId || null;
    const actualSlot = resolvedActual.slot || 1;
    clearPendingCountdownForUser(userId, actualSlot);
    clearPendingApproachingForUser(userId, null);
    if (global.__coTravelManager) global.__coTravelManager.onLeaderReleaseEvent({ userId, triggerType: 'FINAL_RELEASE', vehicleId: actualVehId, lat: req.body?.lat ?? null, lon: req.body?.lon ?? null, isScheduled: false });

    let isWrongCar = Boolean(wrongCarTaken);
    let revertedDeclaredSpotId = null;

    if (useSupabase && resolvedActual.schemaReady) {
      let declVehId = declaredVehicleId ? String(declaredVehicleId).trim() : null;
      if (!declVehId && declaredVehicleSlot && Number(declaredVehicleSlot) !== actualSlot) {
        const resDecl = await vehiclesManager.resolveVehicleForAction(userId, { vehicleSlot: Number(declaredVehicleSlot) });
        declVehId = resDecl.vehicleId || null;
      }
      // Rilevamento automatico lato server: se l'utente aveva confermato il rilascio su un'ALTRA auto (releasing_user_id = userId)
      if (!declVehId && actualVehId) {
        const { data: otherLeaving } = await supabase
          .from('parking_spots')
          .select('id, vehicle_id, status, available_in_minutes')
          .eq('releasing_user_id', userId)
          .in('status', ['LEAVING_SOON', 'RESERVED'])
          .neq('vehicle_id', actualVehId)
          .limit(1);
        const oth = otherLeaving && otherLeaving[0];
        if (oth && oth.vehicle_id) {
          if (oth.status === 'LEAVING_SOON' && oth.available_in_minutes == null && !wrongCarTaken) {
            await supabase.from('parking_spots').update({
              status: 'OCCUPIED', available_in_minutes: null, confirmed_at: null,
              verification_deadline: null, releasing_user_id: null, updated_at: nowIso
            }).eq('id', oth.id);
            activeScheduledReleases.delete(oth.id);
            activeApproachTracker.delete(oth.id);
          } else {
            declVehId = oth.vehicle_id;
            isWrongCar = true;
          }
        }
      } else if (declVehId && actualVehId && declVehId !== actualVehId) {
        isWrongCar = true;
      }

      if (isWrongCar && declVehId) {
        const { data: revRows } = await supabase
          .from('parking_spots')
          .update({
            status: 'OCCUPIED',
            available_in_minutes: 0,
            confirmed_at: null,
            verification_deadline: null,
            releasing_user_id: null,
            updated_at: nowIso,
          })
          .eq('vehicle_id', declVehId)
          .in('status', ['LEAVING_SOON', 'RESERVED'])
          .select('id');
        if (revRows && revRows[0]) {
          revertedDeclaredSpotId = revRows[0].id;
          activeScheduledReleases.delete(revertedDeclaredSpotId);
          activeApproachTracker.delete(revertedDeclaredSpotId);
          finalGraceGrantedSpots.delete(revertedDeclaredSpotId);
          betaAutoLeavingSpots.delete(String(revertedDeclaredSpotId));
          pendingCountdownReleases.delete(String(revertedDeclaredSpotId));
        }
      }
    }

    let spotId = null;
    let vacatedLengthBand = null;
    let wasReservedBeforeRelease = false;
    if (useSupabase) {
      const targetSpot = await vehiclesManager.findActiveSpotForVehicleOrUser(
        userId,
        actualVehId,
        actualSlot,
        ['OCCUPIED', 'LEAVING_SOON', 'RESERVED']
      );
      if (targetSpot) {
        wasReservedBeforeRelease = targetSpot.status === 'RESERVED';
        vacatedLengthBand = await resolveVehicleLengthBand(actualVehId || targetSpot.vehicle_id, userId);
        if (vacatedLengthBand == null && targetSpot.vacated_length_band != null) {
          vacatedLengthBand = Number(targetSpot.vacated_length_band);
        }
        const freeFields = {
          status: 'FREE',
          available_in_minutes: 0,
          confirmed_at: null,
          verification_deadline: null,
          vacated_length_band: vacatedLengthBand,
          released_at: nowIso,
          updated_at: nowIso,
        };
        if (resolvedActual.schemaReady) freeFields.releasing_user_id = null;
        const { data, error } = await supabase
          .from('parking_spots')
          .update(freeFields)
          .eq('id', targetSpot.id)
          .in('status', ['OCCUPIED', 'LEAVING_SOON', 'RESERVED'])
          .select();
        if (error) throw error;
        if (data && data[0]) spotId = data[0].id;
      }
      if (!spotId && !isWrongCar) {
        const { data: uRow } = await supabase.from('users').select('credits_balance').eq('external_user_id', userId).maybeSingle();
        return res.json({ success: true, status: 'FREE', alreadyFree: true, creditsAwarded: 0, newBalance: uRow ? uRow.credits_balance : null });
      }
    }

    if (isWrongCar) {
      activeScheduledReleases.delete(userId);
      activeApproachTracker.delete(userId);
      for (const sid of [spotId, revertedDeclaredSpotId]) {
          if (!sid) continue;
          activeScheduledReleases.delete(sid);
          activeApproachTracker.delete(sid);
          finalGraceGrantedSpots.delete(sid);
          betaAutoLeavingSpots.delete(String(sid));
          pendingCountdownReleases.delete(String(sid));
        }
      let newBalance = null;
      if (wrongCarPenalty > 0) {
        newBalance = await ensureAndAdjustUserCredits(userId, -wrongCarPenalty, 'PENALTY_WRONG_CAR', spotId || revertedDeclaredSpotId);
        await logCreditLedger(userId, -wrongCarPenalty, newBalance, 'PENALTY_WRONG_CAR', {
          spotId: spotId || revertedDeclaredSpotId,
          note: 'Penalità ripartenza con auto diversa da quella dichiarata in rilascio',
        });
      }
      await logAuditEvent(userId, 'PENALTY_WRONG_CAR', {
        triggerSource: req.body?.triggerSource || 'WRONG_CAR_DEPARTURE',
        spotId: spotId || revertedDeclaredSpotId,
        meta: {
          wrongCarPenaltyApplied: wrongCarPenalty,
          revertedDeclaredSpotId,
          releasedActualSpotId: spotId,
          actualVehicleId: actualVehId,
          actualSlot,
          newBalance,
        },
      });
      return res.json({
        success: true,
        status: 'FREE',
        wrongCarDetected: true,
        wrongCarPenaltyApplied: wrongCarPenalty,
        revertedDeclaredSpotId,
        creditsAwarded: 0,
        newBalance,
      });
    }

    let newBalance = await ensureAndAdjustUserCredits(userId, reward, 'RELEASE_REWARD', spotId);
    if (reward > 0) {
      await logCreditLedger(userId, reward, newBalance, 'RELEASE_REWARD', {
        spotId,
        note: 'Premio base rilascio stallo',
      });
    }
    let bookingBonus = 0;
    const isSelfBooked = Boolean(spotId && app.locals.selfBookedSpots && app.locals.selfBookedSpots.has(String(spotId)));
    if (spotId && app.locals.selfBookedSpots) app.locals.selfBookedSpots.delete(String(spotId));
    if (useSupabase && wasReservedBeforeRelease && !isSelfBooked && bookingRewardCfg > 0 && spotId) {
      try {
        const { data: alreadyBookingRew } = await supabase
          .from('credit_transactions')
          .select('id')
          .eq('spot_id', spotId)
          .eq('transaction_type', 'REWARD_BOOKING')
          .limit(1);
        if (!alreadyBookingRew || alreadyBookingRew.length === 0) {
          bookingBonus = bookingRewardCfg;
          newBalance = await ensureAndAdjustUserCredits(userId, bookingBonus, 'REWARD_BOOKING', spotId);
          await logCreditLedger(userId, bookingBonus, newBalance, 'REWARD_BOOKING', {
            spotId,
            note: 'Premio prenotazione stallo (rilascio completato)',
          });
        }
      } catch (bRewErr) {
        console.error('Errore accredito reward_booking in release:', bRewErr);
      }
    }
    let schedBonus = 0;
    let schedRuleType = null;
    const schedInfo = (spotId && activeScheduledReleases.get(spotId))
      || activeScheduledReleases.get(userId)
      || (String(req.body?.triggerSource || '').startsWith('SCHEDULED_')
        ? { ruleType: req.body?.ruleType === 'TODAY' ? 'TODAY' : 'RECURRING', occurrenceKey: req.body?.occurrenceKey || spotId }
        : null);
    if (spotId) {
      activeScheduledReleases.delete(spotId);
      activeApproachTracker.delete(spotId);
      finalGraceGrantedSpots.delete(spotId); betaAutoLeavingSpots.delete(String(spotId)); pendingCountdownReleases.delete(String(spotId));
    }
    activeScheduledReleases.delete(userId);
    activeApproachTracker.delete(userId);

    if (schedInfo) {
      const dedupK = `${userId}_${schedInfo.occurrenceKey || spotId}`;
      if (!rewardedScheduledOccurrences.has(dedupK)) {
        rewardedScheduledOccurrences.add(dedupK);
        schedRuleType = schedInfo.ruleType === 'TODAY' ? 'TODAY' : 'RECURRING';
        schedBonus = Math.max(0, Math.trunc(Number(schedRuleType === 'TODAY' ? (settings.reward_sched_today ?? 5) : (settings.reward_sched_recurring ?? 5)) || 0));
        if (schedBonus > 0) {
          const reasonCode = schedRuleType === 'TODAY' ? 'REWARD_SCHED_TODAY' : 'REWARD_SCHED_RECURRING';
          newBalance = await ensureAndAdjustUserCredits(userId, schedBonus, reasonCode, spotId);
          await logCreditLedger(userId, schedBonus, newBalance, reasonCode, {
            spotId,
            note: schedRuleType === 'TODAY' ? 'Premio Rilascio Programmato Oggi' : 'Premio Rilascio Programmato Ricorrente',
          });
        }
      }
    }
    let sosBonus = 0;
    const sosEst = activeSosSpotEstimates.get(String(spotId));
    if (sosEst) {
      activeSosSpotEstimates.delete(String(spotId));
      if (!sosEst.rewarded && sosEst.rewardExpiresAtMs > Date.now()) {
        sosEst.rewarded = true;
        const rawSosBonus = Math.max(0, Math.trunc(Number(sosEst.rewardCredits || 0)));
        if (rawSosBonus > 0) {
          const responderId = String(sosEst.responderUserId);
          const respBal = await ensureAndAdjustUserCredits(responderId, rawSosBonus, 'REWARD_SOS_RESPONSE', spotId);
          await logCreditLedger(responderId, rawSosBonus, respBal, 'REWARD_SOS_RESPONSE', {
            spotId,
            note: `Premio risposta SOS Parcheggio (${sosEst.estimateMinutes} min)`,
          });
          if (responderId === String(userId)) {
            sosBonus = rawSosBonus;
            newBalance = respBal;
          }
        }
      }
    }
    for (const mk of Array.from(sosDeclinedMutes.keys())) {
      if (mk.endsWith(`_${String(spotId)}`)) sosDeclinedMutes.delete(mk);
    }
    await logAuditEvent(userId, 'SPOT_RELEASED', {
      triggerSource: req.body?.triggerSource || 'APP_RELEASE',
      spotId,
      vacatedLengthBand,
      meta: { reward, bookingBonus, schedBonus, sosBonus, wasReservedBeforeRelease, schedRuleType, newBalance, vehicleId: actualVehId, vehicleSlot: actualSlot, vacatedLengthBand },
    });
    res.json({ success: true, status: 'FREE', spotId, vehicleId: actualVehId, vehicleSlot: actualSlot, creditsAwarded: reward + bookingBonus + schedBonus + sosBonus, bookingBonusAwarded: bookingBonus, schedBonusAwarded: schedBonus, sosBonusAwarded: sosBonus, schedRuleType, newBalance });
  } catch (err) {
    res.status(500).json({ error: 'Errore rilascio stallo' });
  }
});

app.get('/api/user/credits/summary', async (req, res) => {
  try {
    const userId = String(req.query.userId || '').trim();
    if (!userId) return res.status(400).json({ error: 'userId richiesto' });
    const s = await getSystemSettings();
    const criteria = {
      initial_credits: Math.max(0, Math.trunc(Number(s.initial_credits ?? 50))),
      reward_release: Math.max(0, Math.trunc(Number(s.reward_release ?? 10))),
      reward_booking: Math.max(0, Math.trunc(Number(s.reward_booking ?? 10))),
      reward_sched_today: Math.max(0, Math.trunc(Number(s.reward_sched_today ?? 0))),
      reward_sched_recurring: Math.max(0, Math.trunc(Number(s.reward_sched_recurring ?? 0))),
      sos_enabled: Number(s.sos_enabled ?? 1) ? 1 : 0,
      sos_response_reward_credits: Math.max(0, Math.trunc(Number(s.sos_response_reward_credits ?? 3))),
      fee_search: Math.max(0, Math.trunc(Number(s.fee_search ?? 5))),
      sos_request_cost_credits: Math.max(0, Math.trunc(Number(s.sos_request_cost_credits ?? 2))),
      monthly_credits_primary_car: Math.max(0, Math.trunc(Number(s.monthly_credits_primary_car ?? 0))),
      monthly_credits_secondary_car: Math.max(0, Math.trunc(Number(s.monthly_credits_secondary_car ?? 10))),
      penalty_false_release: Math.max(0, Math.trunc(Number(s.penalty_false_release ?? 15))),
      p_errata_auto: Math.max(0, Math.trunc(Number(s.p_errata_auto ?? 10))),
    };
    const sinceIso = new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString();
    if (!useSupabase) {
      return res.json({
        success: true,
        userId,
        creditsBalance: criteria.initial_credits,
        isBetaTester: false,
        since: sinceIso,
        criteria,
        history24h: [],
      });
    }

    const { data: user } = await supabase
      .from('users')
      .select('id, external_user_id, credits_balance, is_beta_tester')
      .eq('external_user_id', userId)
      .maybeSingle();

    const creditsBalance = user ? Math.trunc(Number(user.credits_balance ?? criteria.initial_credits)) : criteria.initial_credits;
    const isBetaTester = Boolean(user && user.is_beta_tester);

    let history24h = [];
    try {
      const { data: lRows } = await supabase
        .from('user_credit_ledger')
        .select('*')
        .eq('user_id', userId)
        .gte('created_at', sinceIso)
        .order('created_at', { ascending: false })
        .limit(100);
      if (Array.isArray(lRows)) history24h = lRows.slice();
    } catch (_) {}

    if (user && user.id) {
      try {
        const { data: txRows } = await supabase
          .from('credit_transactions')
          .select('*')
          .eq('user_id', user.id)
          .gte('created_at', sinceIso)
          .order('created_at', { ascending: false })
          .limit(100);
        if (Array.isArray(txRows) && txRows.length > 0) {
          const existingTs = new Set(history24h.map((x) => String(x.created_at || '').slice(0, 19)));
          const existingSem = new Set(history24h.map((x) => `${x.reason_code || ''}|${x.spot_id || ''}|${Number(x.delta || 0)}`));
          for (const tx of txRows) {
            const key = String(tx.created_at || '').slice(0, 19);
            const sem = `${tx.transaction_type || ''}|${tx.spot_id || ''}|${Number(tx.amount || 0)}`;
            if (!existingTs.has(key) && !existingSem.has(sem)) {
              history24h.push({
                id: `tx_${tx.id}`,
                user_id: userId,
                delta: Number(tx.amount || 0),
                balance_after: null,
                reason_code: tx.transaction_type || 'LEGACY_TX',
                note: null,
                spot_id: tx.spot_id || null,
                created_at: tx.created_at,
              });
            }
          }
          history24h.sort((a, b) => String(b.created_at || '').localeCompare(String(a.created_at || '')));
        }
      } catch (_) {}
    }

    res.json({
      success: true,
      userId,
      creditsBalance,
      isBetaTester,
      since: sinceIso,
      criteria,
      history24h,
    });
  } catch (err) {
    console.error('Errore /api/user/credits/summary:', err);
    res.status(500).json({ error: 'Errore caricamento riepilogo crediti' });
  }
});

app.get('/api/user/profile', async (req, res) => {
  try {
    await processExpiredReleaseVerifications();
    const { userId } = req.query;
    if (!userId) return res.status(400).json({ error: 'userId richiesto' });
    const _lvlCfg = await getSystemSettings();
    const user_level_names = {
      '1': _lvlCfg.user_level_1_name || 'Beginner',
      '2': _lvlCfg.user_level_2_name || 'Tester',
      '3': _lvlCfg.user_level_3_name || 'Pioneer',
    };
    if (!useSupabase) { const sc = await getSystemSettings(); return res.json({ external_user_id: userId, credits_balance: Math.max(0, Math.trunc(Number(sc.initial_credits ?? 50))), auto_share_enabled: false, user_level: 1, user_level_names, search_radius_m: Math.max(100, Math.trunc(Number(sc.search_radius_meters ?? 500))), is_beta_tester: false }); }
    let { data: user } = await supabase.from('users').select('*').eq('external_user_id', userId).maybeSingle();
    if (!user) {
      const { data: created } = await supabase.from('users')
        .insert({ external_user_id: userId, credits_balance: Math.max(0, Math.trunc(Number((await getSystemSettings()).initial_credits ?? 50))), auto_share_enabled: false, user_level: 1, search_radius_m: Math.max(100, Math.trunc(Number((await getSystemSettings()).search_radius_meters ?? 500))), is_beta_tester: false }).select().single();
      user = created;
    }
    const cleanUserLevel = [1, 2, 3].includes(Number(user?.user_level)) ? Number(user.user_level) : 3;
    res.json({ ...(user || {}), user_level: cleanUserLevel, user_level_names });
  } catch (err) {
    res.status(500).json({ error: 'Errore profilo' });
  }
});

app.post('/api/user/profile', async (req, res) => {
  try {
    const { userId, email, phoneNumber, carBrand, carModel, carColor, carPlate, autoShareEnabled = true, isBetaTester = false, userLevel, searchRadiusM = 500, homeWifiSsid, carBluetoothMac } = req.body;
    const parsedUserLevel = (userLevel !== undefined && [1, 2, 3].includes(Number(userLevel))) ? Number(userLevel) : null;
    const effectiveAutoShare = parsedUserLevel !== null ? (parsedUserLevel === 3) : Boolean(autoShareEnabled);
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
      auto_share_enabled: effectiveAutoShare,
      ...(parsedUserLevel !== null ? { user_level: parsedUserLevel } : {}),
      search_radius_m: [100, 300, 500, 1000].includes(Number(searchRadiusM)) ? Number(searchRadiusM) : 500,
      home_wifi_ssid: homeWifiSsid || null, car_bluetooth_mac: carBluetoothMac || null,
      updated_at: new Date().toISOString()
    };
    const normalizedEmail = email !== undefined ? String(email || '').trim().toLowerCase() : '';
    let existingEmail = '';
    if (email !== undefined) {
      const { data: curUser } = await supabase
        .from('users')
        .select('email, email_verified')
        .eq('external_user_id', userId)
        .maybeSingle();
      existingEmail = String(curUser?.email || '').trim().toLowerCase();
    }
    if (normalizedEmail) {
      if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(normalizedEmail)) {
        return res.status(400).json({ error: 'Formato email non valido.' });
      }
      const { data: mailOwners } = await supabase
        .from('users')
        .select('external_user_id, email, email_verified')
        .neq('external_user_id', userId)
        .eq('email', normalizedEmail)
        .limit(5);
      const taken = (mailOwners || []).find(
        (u) =>
          u.external_user_id &&
          !String(u.external_user_id).startsWith('__SYSTEM_ADMIN_') &&
          String(u.email || '').trim().toLowerCase() === normalizedEmail
      );
      if (taken) {
        return res.status(409).json({
          code: 'EMAIL_ALREADY_IN_USE_RECOVERY',
          error: "Questa email è già associata a un altro account ParkNow!. Usa 'Recupera un account esistente' per collegare questo dispositivo.",
        });
      }
    }
    let emailPatch = {};
    if (email !== undefined) {
      if (!normalizedEmail) {
        emailPatch = { email: null, email_verified: false, email_verified_at: null };
      } else if (normalizedEmail !== existingEmail) {
        emailPatch = { email: normalizedEmail, email_verified: false, email_verified_at: null };
      } else {
        emailPatch = { email: normalizedEmail };
      }
    }
    const fullPayload = { ...basePayload, ...emailPatch };
    let { data, error } = await supabase.from('users').upsert(fullPayload, { onConflict: 'external_user_id' }).select().single();
    if (error && error.code === '23505') {
      return res.status(409).json({
        code: 'EMAIL_ALREADY_IN_USE_RECOVERY',
        error: "Questa email è già verificata su un altro account ParkNow!. Usa 'Recupera un account esistente'.",
      });
    }
    if (error && email !== undefined) {
      const retry = await supabase.from('users').upsert(basePayload, { onConflict: 'external_user_id' }).select().single();
      data = retry.data;
      error = retry.error;
    }
    if (error) throw error;
    try {
      if (cleanPlate && cleanPlate.replace(/[^A-Z0-9]/g, '').length >= 4) {
        await vehiclesManager.syncPrimaryVehicleFromLegacyProfile(userId, { brand: carBrand, model: carModel, color: carColor, plate: cleanPlate, btMac: carBluetoothMac });
      }
    } catch (_) {}
    res.json({ success: true, profile: data });
  } catch (err) {
    res.status(500).json({ error: 'Errore salvataggio profilo' });
  }
});

app.get('/api/app-config', async (req, res) => {
  try {
    const s = await getSystemSettings();
    res.json({
      parking_cds_disclaimer_text: s.parking_cds_disclaimer_text,
      parking_size_warning_yellow: s.parking_size_warning_yellow,
      parking_size_warning_red: s.parking_size_warning_red,
      parking_size_warning_text: s.parking_size_warning_text,
      parking_texts: s.parking_texts || {},
    });
  } catch (err) {
    res.status(500).json({ error: 'Errore caricamento configurazione app' });
  }
});

app.get('/api/admin/settings', async (req, res) => res.json(await getSystemSettings({ forceRefresh: true })));
app.post('/api/admin/settings', async (req, res) => {
  try {
    const bodyIn = { ...(req.body || {}) };
    const parkingTextKeys = [
      'parking_cds_disclaimer_text',
      'parking_size_warning_yellow',
      'parking_size_warning_red',
      'parking_size_warning_text',
    ];
    if (useSupabase) {
      const mergedParkingTexts = { ...(bodyIn.parking_texts && typeof bodyIn.parking_texts === 'object' ? bodyIn.parking_texts : {}) };
      for (const pk of parkingTextKeys) {
        if (typeof bodyIn[pk] === 'string') mergedParkingTexts[pk] = bodyIn[pk];
      }
      for (const pk of parkingTextKeys) {
        if (typeof mergedParkingTexts[pk] === 'string' && mergedParkingTexts[pk].trim().length > 0) {
          await supabase
            .from('app_settings')
            .upsert({ key: pk, value: mergedParkingTexts[pk].trim(), updated_at: new Date().toISOString() }, { onConflict: 'key' });
        }
      }
    }
    if (bodyIn.search_fee !== undefined && bodyIn.fee_search === undefined) bodyIn.fee_search = bodyIn.search_fee;
    if (bodyIn.release_reward !== undefined && bodyIn.reward_release === undefined) bodyIn.reward_release = bodyIn.release_reward;
    if (bodyIn.cancellation_penalty !== undefined && bodyIn.penalty_false_release === undefined) bodyIn.penalty_false_release = bodyIn.cancellation_penalty;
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
      for (const [k, v] of Object.entries(bodyIn)) {
        if (k === 'notifications' || k === 'sched_texts' || k === 'parking_texts' || k === 'custom_holidays' || schedKeys.includes(k) || parkingTextKeys.includes(k) || typeof v === 'object' || (typeof v === 'string' && v.trim() === '')) continue;
        const rawNum = typeof v === 'string' ? Number(v.replace(',', '.')) : Number(v);
        if (!Number.isFinite(rawNum)) continue;
        let cleanVal = rawNum;
        if (k === 'k_retro_proiezione_parcheggio') cleanVal = Math.round(Math.max(0, Math.min(2.5, rawNum)) * 1000) / 1000;
        else if (k === 'v_min_ripartenza_kmh') cleanVal = Math.round(Math.max(6, Math.min(25, rawNum)) * 10) / 10;
        else if (k === 'n_misure_ripartenza') cleanVal = Math.round(Math.max(2, Math.min(8, rawNum)));
        else if (k === 'd_min_ripartenza_m') cleanVal = Math.round(Math.max(10, Math.min(100, rawNum)));
        else if (k === 'r_prossimita_stallo_m') cleanVal = Math.round(Math.max(10, Math.min(80, rawNum)));
        else if (k === 't_imbarco_auto_sec') cleanVal = Math.round(Math.max(30, Math.min(600, rawNum)));
        else if (k === 'dt_countdown_min') cleanVal = Math.round(Math.max(1, Math.min(60, rawNum)));
        else if (k === 'd_sgancio_m') cleanVal = Math.round(Math.max(40, Math.min(300, rawNum)));
        else if (k === 'fin_rilascio_min') cleanVal = Math.round(Math.max(5, Math.min(180, rawNum)));
        else if (k === 'r_geofence_rilascioprogrammato_m') cleanVal = Math.round(Math.max(200, Math.min(3000, rawNum)));
        else if (k === 'sched_pre_notify_min' || k === 'sched_postpone_step_min' || k === 'sched_max_eta_cancel_min') cleanVal = Math.round(Math.max(5, Math.min(60, rawNum)));
        else if (k === 'sched_eta_alert_delta_min') cleanVal = Math.round(Math.max(2, Math.min(15, rawNum)));
        else if (k === 'reward_release' || k === 'reward_booking') cleanVal = Math.round(Math.max(0, Math.min(200, rawNum)));
        else if (k === 'reward_sched_today' || k === 'reward_sched_recurring') cleanVal = Math.round(Math.max(0, Math.min(100, rawNum)));
        else if (k === 'monthly_credits_primary_car' || k === 'monthly_credits_secondary_car') cleanVal = Math.round(Math.max(0, Math.min(500, rawNum)));
        else if (k === 'p_errata_auto') cleanVal = Math.round(Math.max(0, Math.min(200, rawNum)));
        else if (k === 'sos_enabled') cleanVal = rawNum ? 1 : 0;
        else if (k === 'sos_request_cost_credits' || k === 'sos_response_reward_credits') cleanVal = Math.round(Math.max(0, Math.min(100, rawNum)));
        else if (k === 'sos_ttl_minutes') cleanVal = Math.round(Math.max(1, Math.min(30, rawNum)));
        else if (k === 'sos_cooldown_minutes') cleanVal = Math.round(Math.max(1, Math.min(60, rawNum)));
        await supabase.from('system_settings').upsert({ setting_key: k, setting_value: cleanVal }, { onConflict: 'setting_key' });
      }
    }
    invalidateSystemSettingsCache();
    res.json({ success: true, settings: await getSystemSettings({ forceRefresh: true }) });
  } catch (err) {
    res.status(500).json({ error: 'Errore impostazioni admin' });
  }
});

// [CARBON_AUDIT_FIX_V2] Deduplica atomica su POST /api/parking/release (anti doppio accredito Kotlin + Flutter / retry)
const recentReleasePromises = new Map();
app.use('/api/parking/release', (req, res, next) => {
  if (req.method !== 'POST') return next();
  const rawUid = String((req.body && req.body.userId) || '').trim();
  if (!rawUid) return next();
  const uid = `${rawUid}_${(req.body && (req.body.vehicleId || req.body.vehicleSlot)) || '1'}`;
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
      userId: userId || "",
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

app.post('/api/telemetry/device-trace', async (req, res) => {
  try {
    const userId = String(req.body?.userId || '').trim();
    const events = Array.isArray(req.body?.events) ? req.body.events.slice(0, 60) : [];
    if (!userId || events.length === 0) {
      return res.json({ success: true, inserted: 0 });
    }
    if (!useSupabase || (await isUserDeleted(userId))) {
      return res.json({ success: true, inserted: 0 });
    }
    const nowMs = Date.now();
    const rows = events.map((ev, idx) => {
      const rawType = String(ev?.eventType || 'DEV_EVENT').trim().toUpperCase().slice(0, 64);
      const eventType = rawType.startsWith('DEV_') ? rawType : `DEV_${rawType}`;
      const triggerSource = ev?.triggerSource ? String(ev.triggerSource).trim().slice(0, 64) : 'DEVICE';
      const tsNum = Number(ev?.tsMs);
      const validTs = Number.isFinite(tsNum) && Math.abs(nowMs - tsNum) <= 24 * 3600 * 1000 ? tsNum : (nowMs + idx);
      const meta = ev?.meta && typeof ev.meta === 'object' ? ev.meta : {};
      return {
        user_id: userId,
        event_type: eventType,
        trigger_source: triggerSource,
        meta,
        created_at: new Date(validTs).toISOString(),
      };
    });
    const { error } = await supabase.from('user_audit_logs').insert(rows);
    if (error) return res.status(500).json({ error: error.message });
    return res.json({ success: true, inserted: rows.length });
  } catch (err) {
    return res.status(500).json({ error: err.message });
  }
});

require('./admin_backoffice')(app, { useSupabase, supabase, getSystemSettings, processExpiredReleaseVerifications, logAuditEvent, logCreditLedger, betaFeedbacks, markUserDeleted, isUserDeleted, purgeDeletedUserRuntimeState });

const registerAdminRoutes = require('./admin_routes');
registerAdminRoutes(app, {
  useSupabase,
  supabase,
  db: typeof db !== 'undefined' ? db : null,
  getSystemSettings,
});

require('./cotravel_routes')(app, { useSupabase, supabase, getSystemSettings, logAuditEvent });

app.listen(PORT, '0.0.0.0', () => console.log(`Server ParkNow! attivo sulla porta ${PORT}`));