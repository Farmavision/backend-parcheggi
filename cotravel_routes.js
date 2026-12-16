const crypto = require('crypto');

function haversineMeters(lat1, lon1, lat2, lon2) {
  const toRad = (d) => (d * Math.PI) / 180;
  const dLat = toRad(lat2 - lat1), dLon = toRad(lon2 - lon1);
  const a = Math.sin(dLat / 2) ** 2 + Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLon / 2) ** 2;
  return 2 * 6371000 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}
const pairKey = (u1, u2) => [String(u1), String(u2)].sort().join('::');
const parseCoord = (v) => {
  if (v === null || v === undefined || v === '') return null;
  const n = Number(v);
  return Number.isFinite(n) && Math.abs(n) <= 180 && n !== 0 ? n : null;
};

module.exports = function registerCoTravelRoutes(app, deps) {
  const { useSupabase, supabase, getSystemSettings, logAuditEvent } = deps;
  const userTelemetry = new Map(), sessions = new Map(), manualDetachCooldown = new Map();
  const partnersCache = new Map(), userNameCache = new Map();

  async function getDSgancioM() {
    try {
      const cfg = await getSystemSettings();
      const raw = Number(cfg && cfg.d_sgancio_m);
      if (Number.isFinite(raw)) return Math.round(Math.max(40, Math.min(300, raw)));
    } catch (_) {}
    return 80;
  }

  async function resolveUserDisplayName(userId, fallbackHint = null) {
    const uid = String(userId || '').trim();
    if (!uid) return 'Utente';
    const now = Date.now(), cached = userNameCache.get(uid);
    if (cached && (now - cached.fetchedAtMs) < 300_000) return cached.name;
    let label = (fallbackHint && String(fallbackHint).trim()) || '';
    if (useSupabase && supabase) {
      try {
        const { data } = await supabase.from('users').select('*').eq('external_user_id', uid).maybeSingle();
        if (data) {
          const full = [data.first_name, data.last_name].filter(Boolean).join(' ').trim();
          const cand = data.display_name || data.full_name || full || data.name || data.nickname || (data.email ? String(data.email).split('@')[0] : '');
          if (cand && String(cand).trim()) label = String(cand).trim();
        }
      } catch (_) {}
    }
    if (!label) label = uid.length > 14 ? `Utente ${uid.slice(0, 6)}` : uid;
    userNameCache.set(uid, { fetchedAtMs: now, name: label });
    return label;
  }

  async function getSharedPartners(userId) {
    const uid = String(userId || '').trim();
    if (!uid || !useSupabase || !supabase) return [];
    const now = Date.now(), cached = partnersCache.get(uid);
    if (cached && (now - cached.fetchedAtMs) < 30_000) return cached.partners;
    try {
      const { data, error } = await supabase
        .from('vehicle_shares')
        .select('vehicle_id, owner_user_id, guest_user_id, guest_display_name, status')
        .eq('status', 'ACTIVE')
        .or(`owner_user_id.eq.${uid},guest_user_id.eq.${uid}`);
      if (error || !Array.isArray(data)) return [];
      const seen = new Map();
      for (const r of data) {
        const isOwner = String(r.owner_user_id) === uid;
        const pid = isOwner ? String(r.guest_user_id || '') : String(r.owner_user_id || '');
        if (!pid || pid === uid || seen.has(pid)) continue;
        seen.set(pid, { partnerUserId: pid, vehicleId: r.vehicle_id || null, partnerHintName: isOwner ? (r.guest_display_name || null) : null });
      }
      const list = Array.from(seen.values());
      partnersCache.set(uid, { fetchedAtMs: now, partners: list });
      return list;
    } catch (_) { return []; }
  }

  function updateTelemetry(userId, p = {}) {
    const uid = String(userId || '').trim();
    if (!uid) return null;
    const now = Date.now(), prev = userTelemetry.get(uid) || {};
    const lat = parseCoord(p.lat), lon = parseCoord(p.lon), hasC = lat !== null && lon !== null;
    const next = {
      lat: hasC ? lat : (prev.lat ?? null), lon: hasC ? lon : (prev.lon ?? null),
      coordsUpdatedAtMs: hasC ? now : (prev.coordsUpdatedAtMs ?? 0),
      accuracyM: Number.isFinite(Number(p.accuracyM)) ? Number(p.accuracyM) : (prev.accuracyM ?? 999),
      speedKmh: Number.isFinite(Number(p.speedKmh)) ? Number(p.speedKmh) : (prev.speedKmh ?? 0),
      activityState: p.activityState ? String(p.activityState) : (prev.activityState ?? 'still'),
      onFixedWifi: typeof p.onFixedWifi === 'boolean' ? p.onFixedWifi : Boolean(prev.onFixedWifi),
      wifiSsidHash: p.wifiSsidHash ? String(p.wifiSsidHash) : (prev.wifiSsidHash ?? null),
      updatedAtMs: now,
    };
    userTelemetry.set(uid, next);
    return next;
  }

  function recordPassiveLocation(userId, lat, lon) {
    const pLat = parseCoord(lat), pLon = parseCoord(lon);
    if (pLat !== null && pLon !== null) updateTelemetry(userId, { lat: pLat, lon: pLon });
  }

  function pruneExpiredSessions() {
    const now = Date.now();
    for (const [k, s] of sessions.entries()) {
      const ttl = s.mode === 'CO_WATCH' ? (s.isScheduled ? 3_600_000 : 1_500_000) : 21_600_000;
      if ((now - s.updatedAtMs) > ttl) sessions.delete(k);
    }
    for (const [k, until] of manualDetachCooldown.entries()) if (now >= until) manualDetachCooldown.delete(k);
  }

  function findActiveSessionForDormant(userId) {
    pruneExpiredSessions();
    const uid = String(userId || '').trim();
    for (const s of sessions.values()) if (s.dormantUserId === uid) return s;
    return null;
  }
  const isDormantCoMoving = (uid) => {
    const s = findActiveSessionForDormant(uid);
    return Boolean(s && (s.mode === 'CO_MOVING' || s.mode === 'CO_PARKED_TOGETHER'));
  };
  function findActiveSessionsForLeader(userId) {
    pruneExpiredSessions();
    const uid = String(userId || '').trim();
    return Array.from(sessions.values()).filter((s) => s.leaderUserId === uid);
  }
  function onLeaderCancelEvent(userId, reason = 'LEADER_CANCEL') {
    pruneExpiredSessions();
    const uid = String(userId || '').trim();
    for (const [k, s] of sessions.entries()) {
      if (s.leaderUserId === uid) {
        sessions.delete(k);
        if (typeof logAuditEvent === 'function' && s.mode !== 'CO_WATCH') {
          logAuditEvent(s.dormantUserId, 'COTRAVEL_RELEASED_BY_LEADER_CANCEL', { meta: { sessionId: s.sessionId, leaderUserId: uid, reason } }).catch(() => {});
        }
      }
    }
  }
  function computePairDistanceM(u1, u2, maxAgeMs = 300_000) {
    const now = Date.now(), t1 = userTelemetry.get(String(u1)), t2 = userTelemetry.get(String(u2));
    if (!t1 || !t2 || t1.lat == null || t2.lat == null) return null;
    if ((now - (t1.coordsUpdatedAtMs || 0)) > maxAgeMs || (now - (t2.coordsUpdatedAtMs || 0)) > maxAgeMs) return null;
    return haversineMeters(t1.lat, t1.lon, t2.lat, t2.lon);
  }
  function evaluateCanPromote(sess, dSgancioM) {
    const now = Date.now(), tX = userTelemetry.get(sess.leaderUserId), tY = userTelemetry.get(sess.dormantUserId);
    if (!tY) return { canPromote: false, distanceM: null };
    if (tY.onFixedWifi) return { canPromote: false, distanceM: null };
    const dist = computePairDistanceM(sess.leaderUserId, sess.dormantUserId, 300_000);
    if (dist !== null) return { canPromote: dist <= dSgancioM, distanceM: Math.round(dist) };
    if (tX && tX.wifiSsidHash && tY.wifiSsidHash && tX.wifiSsidHash === tY.wifiSsidHash && Math.abs((tX.updatedAtMs || now) - (tY.updatedAtMs || now)) <= 150_000) {
      return { canPromote: true, distanceM: null };
    }
    return { canPromote: false, distanceM: null };
  }

  async function onLeaderReleaseEvent({ userId, triggerType = 'RELEASE_CONFIRM', vehicleId = null, lat = null, lon = null, isScheduled = false }) {
    try {
      pruneExpiredSessions();
      const leaderId = String(userId || '').trim();
      if (!leaderId || isDormantCoMoving(leaderId)) return;
      if (lat != null && lon != null) recordPassiveLocation(leaderId, lat, lon);
      const partners = await getSharedPartners(leaderId);
      if (!partners.length) return;
      const dSgancioM = await getDSgancioM(), leaderName = await resolveUserDisplayName(leaderId), now = Date.now();
      const isInCar = triggerType === 'IN_CAR' || triggerType === 'FINAL_RELEASE';
      for (const p of partners) {
        const dormantId = p.partnerUserId, pk = pairKey(leaderId, dormantId);
        if (now < (manualDetachCooldown.get(pk) || 0)) continue;
        let sess = sessions.get(pk);
        if (sess && sess.leaderUserId !== leaderId && (sess.mode === 'CO_MOVING' || sess.mode === 'CO_PARKED_TOGETHER')) continue;
        if (!sess) {
          sess = {
            sessionId: `CT-${now.toString(36)}-${crypto.randomBytes(3).toString('hex')}`,
            leaderUserId: leaderId, leaderName, dormantUserId: dormantId, vehicleId: vehicleId || p.vehicleId || null,
            mode: 'CO_WATCH', triggerType, isScheduled: Boolean(isScheduled),
            leaderConfirmedAtMs: now, leaderInCarAtMs: isInCar ? now : 0, leaderLastHeartbeatMs: now, dormantAttachedAtMs: 0, updatedAtMs: now,
          };
          sessions.set(pk, sess);
        } else {
          Object.assign(sess, { leaderUserId: leaderId, leaderName, dormantUserId: dormantId, triggerType, isScheduled: Boolean(isScheduled) && !isInCar, leaderLastHeartbeatMs: now, updatedAtMs: now });
          if (isInCar && !sess.leaderInCarAtMs) sess.leaderInCarAtMs = now;
        }
        const tDormant = userTelemetry.get(dormantId);
        const dormantInCar = Boolean(tDormant && tDormant.activityState === 'inCar' && (now - (tDormant.updatedAtMs || 0)) <= 180_000);
        const leaderInCar = Boolean(isInCar || (sess.leaderInCarAtMs && sess.leaderInCarAtMs > 0));
        if (sess.mode === 'CO_WATCH' && !dormantInCar && leaderInCar && (!sess.isScheduled || isInCar)) {
          const ev = evaluateCanPromote(sess, dSgancioM);
          if (ev.canPromote) {
            sess.mode = 'CO_MOVING'; sess.dormantAttachedAtMs = now; sess.updatedAtMs = now;
            if (typeof logAuditEvent === 'function') logAuditEvent(dormantId, 'COTRAVEL_ATTACHED', { meta: { sessionId: sess.sessionId, leaderUserId: leaderId, triggerType, distanceM: ev.distanceM } }).catch(() => {});
          }
        }
      }
    } catch (err) { console.warn('[CoTravel] warn:', err.message); }
  }

  app.get('/api/cotravel/status', async (req, res) => {
    try {
      pruneExpiredSessions();
      const uid = String(req.query.userId || '').trim();
      if (!uid) return res.status(400).json({ error: 'userId richiesto' });
      const [partners, dSgancioM] = await Promise.all([getSharedPartners(uid), getDSgancioM()]);
      const d = findActiveSessionForDormant(uid);
      if (d) return res.json({ success: true, hasSharedPartners: partners.length > 0, dSgancioM, role: 'DORMANT', coState: d.mode, sessionId: d.sessionId, leaderUserId: d.leaderUserId, leaderName: d.leaderName, leaderInCarAtMs: d.leaderInCarAtMs || 0 });
      const ls = findActiveSessionsForLeader(uid);
      if (ls.length) return res.json({ success: true, hasSharedPartners: partners.length > 0, dSgancioM, role: 'LEADER', coState: ls[0].mode, sessionId: ls[0].sessionId, leaderUserId: ls[0].leaderUserId, leaderName: ls[0].leaderName });
      return res.json({ success: true, hasSharedPartners: partners.length > 0, dSgancioM, role: 'NONE', coState: 'NONE' });
    } catch (e) { return res.status(500).json({ error: e.message }); }
  });

  app.post('/api/cotravel/ping', async (req, res) => {
    try {
      pruneExpiredSessions();
      const b = req.body || {}, uid = String(b.userId || '').trim(), event = String(b.event || 'HEARTBEAT');
      if (!uid) return res.status(400).json({ error: 'userId richiesto' });
      updateTelemetry(uid, b);
      if (event === 'LEADER_CANCEL') { onLeaderCancelEvent(uid, 'LEADER_PING_CANCEL'); return res.json({ success: true, cancelled: true }); }
      if (event === 'LEADER_CONFIRM') await onLeaderReleaseEvent({ userId: uid, triggerType: 'LEADER_CONFIRM', vehicleId: b.vehicleId || null, lat: b.lat, lon: b.lon, isScheduled: false });
      const dSgancioM = await getDSgancioM(), now = Date.now(), ls = findActiveSessionsForLeader(uid);
      if (ls.length) {
        for (const s of ls) {
          s.leaderLastHeartbeatMs = now; s.updatedAtMs = now;
          if (event === 'IN_CAR' || b.activityState === 'inCar') {
            s.leaderStillSinceMs = 0;
            if (!s.leaderInCarAtMs) s.leaderInCarAtMs = now;
            s.isScheduled = false;
            if ((s.mode === 'CO_WATCH' || s.mode === 'CO_PARKED_TOGETHER') && evaluateCanPromote(s, dSgancioM).canPromote) {
              s.mode = 'CO_MOVING'; if (!s.dormantAttachedAtMs) s.dormantAttachedAtMs = now;
            }
          } else if (event === 'PARKED') {
            if (s.mode === 'CO_MOVING') s.mode = 'CO_PARKED_TOGETHER';
            else if (s.mode === 'CO_WATCH') sessions.delete(pairKey(s.leaderUserId, s.dormantUserId));
          } else if (b.activityState === 'still' && s.mode === 'CO_MOVING') {
            if (!s.leaderStillSinceMs) s.leaderStillSinceMs = now;
            if ((now - s.leaderStillSinceMs) > 60_000) sessions.delete(pairKey(s.leaderUserId, s.dormantUserId));
          }
        }
      }
      const d = findActiveSessionForDormant(uid);
      if (d) {
        const tLead = userTelemetry.get(d.leaderUserId);
        const leadStuckStill = d.mode === 'CO_MOVING' && ((tLead && tLead.activityState === 'still' && (now - (d.leaderLastHeartbeatMs || 0)) > 60_000) || (now - (d.leaderLastHeartbeatMs || 0)) > 180_000);
        if (leadStuckStill) { sessions.delete(pairKey(d.leaderUserId, uid)); return res.json({ success: true, dSgancioM, role: 'NONE', coState: 'NONE', coMoving: false }); }
        if (d.mode === 'CO_WATCH' && !b.onFixedWifi && b.activityState !== 'inCar' && (d.leaderInCarAtMs || 0) > 0 && evaluateCanPromote(d, dSgancioM).canPromote) { d.mode = 'CO_MOVING'; d.dormantAttachedAtMs = now; d.updatedAtMs = now; }
        return res.json({ success: true, dSgancioM, role: 'DORMANT', coState: d.mode, coMoving: d.mode === 'CO_MOVING' || d.mode === 'CO_PARKED_TOGETHER', leaderUserId: d.leaderUserId, leaderName: d.leaderName, leaderInCarAtMs: d.leaderInCarAtMs || 0 });
      }
      const partners = await getSharedPartners(uid);
      return res.json({ success: true, hasSharedPartners: partners.length > 0, dSgancioM, role: ls.length ? 'LEADER' : 'NONE', coState: ls.length ? ls[0].mode : 'NONE', coMoving: false });
    } catch (e) { return res.status(500).json({ error: e.message }); }
  });

  app.post('/api/cotravel/precheck', async (req, res) => {
    try {
      pruneExpiredSessions();
      const b = req.body || {}, uid = String(b.userId || '').trim();
      if (!uid) return res.status(400).json({ error: 'userId richiesto' });
      updateTelemetry(uid, b);
      const dSgancioM = await getDSgancioM(), now = Date.now(), s = findActiveSessionForDormant(uid);
      if (!s) return res.json({ success: true, suppressNotification: false, coMoving: false, coState: 'NONE', dSgancioM });
      if (s.mode === 'CO_MOVING' || s.mode === 'CO_PARKED_TOGETHER') {
        const dist = computePairDistanceM(s.leaderUserId, uid, 300_000);
        if (dist !== null && dist > dSgancioM) { sessions.delete(pairKey(s.leaderUserId, uid)); return res.json({ success: true, suppressNotification: false, coMoving: false, coState: 'NONE', dSgancioM }); }
        return res.json({ success: true, suppressNotification: true, coMoving: true, coState: s.mode, leaderUserId: s.leaderUserId, leaderName: s.leaderName, leaderInCarAtMs: s.leaderInCarAtMs || 0, dSgancioM });
      }
      const ev = evaluateCanPromote(s, dSgancioM);
      if (ev.canPromote) {
        s.mode = 'CO_MOVING'; s.dormantAttachedAtMs = now; s.updatedAtMs = now;
        if (typeof logAuditEvent === 'function') logAuditEvent(uid, 'COTRAVEL_SUPPRESSED_NOTIF', { meta: { sessionId: s.sessionId, leaderUserId: s.leaderUserId, promptType: b.promptType || 'UNKNOWN', distanceM: ev.distanceM } }).catch(() => {});
        return res.json({ success: true, suppressNotification: true, coMoving: true, coState: 'CO_MOVING', leaderUserId: s.leaderUserId, leaderName: s.leaderName, leaderInCarAtMs: s.leaderInCarAtMs || 0, dSgancioM });
      }
      return res.json({ success: true, suppressNotification: false, coMoving: false, coState: s.mode, dSgancioM });
    } catch (e) { return res.status(500).json({ error: e.message }); }
  });

  app.post('/api/cotravel/spot-check', async (req, res) => {
    try {
      pruneExpiredSessions();
      const b = req.body || {}, uid = String(b.userId || '').trim(), reason = String(b.reason || 'NPASSI');
      if (!uid) return res.status(400).json({ error: 'userId richiesto' });
      updateTelemetry(uid, { ...b, onFixedWifi: false });
      const dSgancioM = await getDSgancioM(), now = Date.now(), s = findActiveSessionForDormant(uid);
      if (!s) return res.json({ success: true, shouldDetach: true, detachReason: 'NO_ACTIVE_SESSION', dSgancioM });
      const pk = pairKey(s.leaderUserId, uid);
      if (reason === 'NPASSI' && (now - (s.leaderLastHeartbeatMs || 0)) > 1_200_000) { sessions.delete(pk); return res.json({ success: true, shouldDetach: true, detachReason: 'LEADER_OFFLINE', dSgancioM }); }
      const tX = userTelemetry.get(s.leaderUserId), dist = computePairDistanceM(s.leaderUserId, uid, 300_000);
      if (dist !== null && dist > dSgancioM) { sessions.delete(pk); return res.json({ success: true, shouldDetach: true, detachReason: 'DISTANCE_EXCEEDED', distanceM: Math.round(dist), dSgancioM }); }
      if (reason === 'NPASSI' && Number(b.speedKmh || 0) < 8.0 && tX && (now - (tX.updatedAtMs || 0)) <= 120_000 && tX.activityState === 'inCar' && Number(tX.speedKmh || 0) > 10.0) {
        sessions.delete(pk); return res.json({ success: true, shouldDetach: true, detachReason: 'LEADER_DROPOFF_MOVING', dSgancioM });
      }
      s.updatedAtMs = now;
      return res.json({ success: true, shouldDetach: false, coMoving: true, coState: s.mode, leaderUserId: s.leaderUserId, leaderName: s.leaderName, dSgancioM });
    } catch (e) { return res.status(500).json({ error: e.message }); }
  });

  app.post('/api/cotravel/detach', async (req, res) => {
    try {
      pruneExpiredSessions();
      const uid = String(req.body?.userId || '').trim(), reason = String(req.body?.reason || 'MANUAL_USER');
      if (!uid) return res.status(400).json({ error: 'userId richiesto' });
      const s = findActiveSessionForDormant(uid);
      if (s) {
        const pk = pairKey(s.leaderUserId, uid);
        sessions.delete(pk);
        if (reason === 'MANUAL_USER') manualDetachCooldown.set(pk, Date.now() + 90_000);
      }
      return res.json({ success: true, detached: Boolean(s), reason });
    } catch (e) { return res.status(500).json({ error: e.message }); }
  });

  const api = { onLeaderReleaseEvent, onLeaderCancelEvent, recordPassiveLocation, isDormantCoMoving };
  global.__coTravelManager = api;
  return api;
};
