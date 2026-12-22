const crypto = require('crypto');

function normalizePlate(raw) {
  return String(raw || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
}

function maskPlate(norm) {
  if (!norm) return '';
  if (norm.length <= 2) return norm;
  return '*'.repeat(norm.length - 2) + norm.slice(-2);
}

function visiblePlate(norm) {
  if (!norm) return '';
  return norm.length >= 2 ? norm.slice(-2) : norm;
}

function friendlyUserLabel(userRow, fallbackId = '') {
  if (!userRow) return fallbackId || 'Utente ParkNow';
  const email = String(userRow.email || '').trim();
  if (email) {
    const local = email.split('@')[0].trim();
    return local || email;
  }
  const phone = String(userRow.phone_number || '').trim();
  if (phone && phone.length >= 4) {
    return `Utente ***${phone.slice(-4)}`;
  }
  return String(userRow.external_user_id || fallbackId || 'Utente ParkNow');
}

module.exports = function registerVehiclesModule(app, deps) {
  const {
    useSupabase,
    supabase,
    getSystemSettings,
    getDistanceMeters,
    ensureAndAdjustUserCredits,
    logCreditLedger,
    logAuditEvent,
    isUserDeleted,
  } = deps;

  let cachedSchemaReady = false;
  let lastSchemaCheckMs = 0;
  let lastGlobalBillingRunMs = 0;
  let billingInFlight = false;

  async function isMultiCarSchemaReady(force = false) {
    if (!useSupabase || !supabase) return false;
    const now = Date.now();
    if (cachedSchemaReady && !force) return true;
    if (!force && (now - lastSchemaCheckMs) < 15000) return cachedSchemaReady;
    lastSchemaCheckMs = now;
    try {
      const [vCheck, sCheck, pCheck] = await Promise.all([
        supabase.from('vehicles').select('id').limit(1),
        supabase.from('vehicle_shares').select('id').limit(1),
        supabase.from('parking_spots').select('id, vehicle_id, releasing_user_id').limit(1),
      ]);
      cachedSchemaReady = !vCheck.error && !sCheck.error && !pCheck.error;
    } catch (_) {
      cachedSchemaReady = false;
    }
    return cachedSchemaReady;
  }

  async function getOrCreateUserRow(externalUserId) {
    if (!useSupabase || !externalUserId) return null;
    if (typeof isUserDeleted === 'function' && (await isUserDeleted(externalUserId))) return null;
    let { data: user } = await supabase
      .from('users')
      .select('*')
      .eq('external_user_id', externalUserId)
      .limit(1);
    let row = user && user[0];
    if (!row) {
      const { data: created } = await supabase
        .from('users')
        .insert({
          external_user_id: externalUserId,
          credits_balance: 50,
          auto_share_enabled: true,
          search_radius_m: 500,
          is_beta_tester: false,
        })
        .select('*');
      row = created && created[0];
    }
    return row || null;
  }

  async function ensurePrimaryVehicleForUser(externalUserId) {
    if (!useSupabase || !externalUserId) return null;
    if (!(await isMultiCarSchemaReady())) return null;

    const { data: existing } = await supabase
      .from('vehicles')
      .select('*')
      .eq('owner_user_id', externalUserId)
      .limit(1);
    if (existing && existing[0]) return existing[0];

    const userRow = await getOrCreateUserRow(externalUserId);
    if (!userRow || !userRow.car_plate_encrypted) return null;

    let decoded = '';
    try {
      decoded = Buffer.from(String(userRow.car_plate_encrypted), 'base64').toString('utf8');
    } catch (_) {}
    const norm = normalizePlate(decoded);
    if (norm.length < 4) return null;

    const { data: conflict } = await supabase
      .from('vehicles')
      .select('id, owner_user_id')
      .eq('plate_normalized', norm)
      .limit(1);
    if (conflict && conflict[0] && conflict[0].owner_user_id !== externalUserId) {
      return null;
    }

    const nowIso = new Date().toISOString();
    const vid = `VEH-${externalUserId}-${Date.now().toString(36)}`;
    const payload = {
      id: vid,
      owner_user_id: externalUserId,
      brand: userRow.car_brand || null,
      model: userRow.car_model || null,
      color: userRow.car_color || null,
      plate_normalized: norm,
      plate_encrypted: Buffer.from(norm).toString('base64'),
      plate_visible: visiblePlate(norm),
      owner_bt_mac: userRow.car_bluetooth_mac || null,
      owner_use_charging: true,
      billing_status: 'ACTIVE',
      created_at: nowIso,
      updated_at: nowIso,
    };
    const { data: inserted, error } = await supabase
      .from('vehicles')
      .insert(payload)
      .select('*');
    if (error || !inserted || !inserted[0]) return null;

    await supabase
      .from('parking_spots')
      .update({ vehicle_id: inserted[0].id })
      .eq('user_id', externalUserId)
      .is('vehicle_id', null);

    return inserted[0];
  }

  async function findPrimaryVehicleByPlateWithLegacyScan(plateNorm) {
    if (!useSupabase || !plateNorm) return null;
    const { data: direct } = await supabase
      .from('vehicles')
      .select('*')
      .eq('plate_normalized', plateNorm)
      .limit(1);
    if (direct && direct[0]) return direct[0];

    const { data: uRows } = await supabase
      .from('users')
      .select('external_user_id, car_plate_encrypted')
      .not('car_plate_encrypted', 'is', null);
    if (Array.isArray(uRows)) {
      for (const u of uRows) {
        if (!u || !u.external_user_id || !u.car_plate_encrypted) continue;
        let dec = '';
        try {
          dec = Buffer.from(String(u.car_plate_encrypted), 'base64').toString('utf8');
        } catch (_) {}
        if (normalizePlate(dec) === plateNorm) {
          return await ensurePrimaryVehicleForUser(u.external_user_id);
        }
      }
    }
    return null;
  }

  async function processMonthlyVehicleBilling(targetUserId = null) {
    if (!useSupabase || !(await isMultiCarSchemaReady())) return;
    const nowMs = Date.now();
    if (!targetUserId) {
      if (billingInFlight || (nowMs - lastGlobalBillingRunMs) < 60000) return;
      lastGlobalBillingRunMs = nowMs;
    }
    billingInFlight = true;
    try {
      const settings = await getSystemSettings();
      const feeP1 = Math.max(0, Math.trunc(Number(settings.monthly_credits_primary_car ?? 0)));
      const feeP2 = Math.max(0, Math.trunc(Number(settings.monthly_credits_secondary_car ?? 10)));
      const nowIso = new Date(nowMs).toISOString();
      const next30dIso = new Date(nowMs + 30 * 24 * 60 * 60 * 1000).toISOString();

      let p1Query = supabase.from('vehicles').select('*');
      if (targetUserId) p1Query = p1Query.eq('owner_user_id', targetUserId);
      const { data: p1Rows } = await p1Query;
      if (Array.isArray(p1Rows)) {
        for (const v of p1Rows) {
          if (feeP1 <= 0) {
            if (v.billing_status === 'SUSPENDED') {
              await supabase.from('vehicles').update({ billing_status: 'ACTIVE', updated_at: nowIso }).eq('id', v.id);
            }
            continue;
          }
          const due = !v.next_billing_at || new Date(v.next_billing_at).getTime() <= nowMs || v.billing_status === 'SUSPENDED';
          if (!due) continue;
          const uRow = await getOrCreateUserRow(v.owner_user_id);
          const bal = Number(uRow?.credits_balance ?? 0);
          if (bal >= feeP1) {
            let claimQ = supabase
              .from('vehicles')
              .update({ billing_status: 'ACTIVE', next_billing_at: next30dIso, last_billed_at: nowIso, updated_at: nowIso })
              .eq('id', v.id);
            claimQ = v.next_billing_at == null ? claimQ.is('next_billing_at', null) : claimQ.eq('next_billing_at', v.next_billing_at);
            const { data: claimed } = await claimQ.select('id');
            if (claimed && claimed.length > 0) {
              const newBal = await ensureAndAdjustUserCredits(v.owner_user_id, -feeP1, 'MONTHLY_CAR_PRIMARY', null);
              await logCreditLedger(v.owner_user_id, -feeP1, newBal, 'MONTHLY_CAR_PRIMARY', {
                note: `Canone mensile auto principale (${maskPlate(v.plate_normalized)})`,
              });
            }
          } else if (v.billing_status !== 'SUSPENDED') {
            await supabase.from('vehicles').update({ billing_status: 'SUSPENDED', updated_at: nowIso }).eq('id', v.id).eq('billing_status', 'ACTIVE');
          }
        }
      }

      let p2Query = supabase.from('vehicle_shares').select('*').in('status', ['ACTIVE', 'SUSPENDED']);
      if (targetUserId) p2Query = p2Query.eq('guest_user_id', targetUserId);
      const { data: p2Rows } = await p2Query;
      if (Array.isArray(p2Rows)) {
        for (const sh of p2Rows) {
          if (feeP2 <= 0) {
            if (sh.status === 'SUSPENDED') {
              await supabase
                .from('vehicle_shares')
                .update({ status: 'ACTIVE', next_billing_at: next30dIso, updated_at: nowIso })
                .eq('id', sh.id)
                .eq('status', 'SUSPENDED');
            }
            continue;
          }
          const isSuspended = sh.status === 'SUSPENDED';
          const isDue = isSuspended || !sh.next_billing_at || new Date(sh.next_billing_at).getTime() <= nowMs;
          if (!isDue) continue;

          const guestRow = await getOrCreateUserRow(sh.guest_user_id);
          const guestBal = Number(guestRow?.credits_balance ?? 0);
          if (guestBal >= feeP2) {
            let claimQ = supabase
              .from('vehicle_shares')
              .update({
                status: 'ACTIVE',
                next_billing_at: next30dIso,
                last_billed_at: nowIso,
                updated_at: nowIso,
              })
              .eq('id', sh.id)
              .eq('status', sh.status);
            if (!isSuspended) {
              claimQ = sh.next_billing_at == null ? claimQ.is('next_billing_at', null) : claimQ.eq('next_billing_at', sh.next_billing_at);
            }
            const { data: claimed } = await claimQ.select('id');
            if (claimed && claimed.length > 0) {
              const newBal = await ensureAndAdjustUserCredits(sh.guest_user_id, -feeP2, 'MONTHLY_CAR_SECONDARY', null);
              await logCreditLedger(sh.guest_user_id, -feeP2, newBal, 'MONTHLY_CAR_SECONDARY', {
                note: isSuspended ? 'Riattivazione mensile auto aggiuntiva (P2)' : 'Canone mensile auto aggiuntiva (P2)',
              });
              await logAuditEvent(sh.guest_user_id, isSuspended ? 'SECONDARY_CAR_REACTIVATED' : 'SECONDARY_CAR_BILLED', {
                meta: { shareId: sh.id, vehicleId: sh.vehicle_id, feeApplied: feeP2, newBalance: newBal },
              });
            }
          } else if (!isSuspended) {
            const { data: susp } = await supabase
              .from('vehicle_shares')
              .update({ status: 'SUSPENDED', updated_at: nowIso })
              .eq('id', sh.id)
              .eq('status', 'ACTIVE')
              .select('id');
            if (susp && susp.length > 0) {
              await logAuditEvent(sh.guest_user_id, 'SECONDARY_CAR_SUSPENDED_NO_CREDITS', {
                meta: { shareId: sh.id, vehicleId: sh.vehicle_id, requiredCredits: feeP2, currentBalance: guestBal },
              });
            }
          }
        }
      }
    } catch (_) {
    } finally {
      billingInFlight = false;
    }
  }

  async function getUserLevelForVehicles(uid) {
    if (!useSupabase || !uid) return 3;
    try {
      const { data } = await supabase.from('users').select('user_level').eq('external_user_id', uid).maybeSingle();
      return [1, 2, 3].includes(Number(data?.user_level)) ? Number(data.user_level) : 3;
    } catch (_) { return 3; }
  }

  async function resolveVehicleForAction(userId, opts = {}) {
    const reqVid = opts.vehicleId ? String(opts.vehicleId).trim() : '';
    const reqSlot = Number(opts.vehicleSlot) === 2 ? 2 : 1;
    if (!useSupabase || !userId || !(await isMultiCarSchemaReady())) {
      return { schemaReady: false, vehicleId: null, slot: 1, role: 'LEGACY', allowed: true };
    }

    await processMonthlyVehicleBilling(userId);

    if (reqVid) {
      const { data: vRows } = await supabase.from('vehicles').select('*').eq('id', reqVid).limit(1);
      const veh = vRows && vRows[0];
      if (!veh) return { schemaReady: true, vehicleId: null, slot: reqSlot, allowed: false, error: 'Veicolo non trovato' };
      if (veh.owner_user_id === userId) {
        if (veh.billing_status === 'SUSPENDED') {
          return { schemaReady: true, vehicleId: veh.id, slot: 1, allowed: false, error: 'Auto principale sospesa per crediti insufficienti' };
        }
        return { schemaReady: true, vehicleId: veh.id, vehicle: veh, slot: 1, role: 'OWNER', allowed: true };
      }
      if ((await getUserLevelForVehicles(userId)) === 1) {
        const sLvl = await getSystemSettings();
        return { schemaReady: true, vehicleId: veh.id, slot: 2, allowed: false, error: `La gestione della 2ª targa (P2) richiede almeno il livello ${sLvl.user_level_2_name || 'Tester'}.` };
      }
      const { data: shRows } = await supabase
        .from('vehicle_shares')
        .select('*')
        .eq('vehicle_id', veh.id)
        .eq('guest_user_id', userId)
        .eq('status', 'ACTIVE')
        .limit(1);
      if (shRows && shRows[0]) {
        return { schemaReady: true, vehicleId: veh.id, vehicle: veh, share: shRows[0], slot: 2, role: 'GUEST', allowed: true };
      }
      return { schemaReady: true, vehicleId: veh.id, slot: 2, allowed: false, error: 'Condivisione auto aggiuntiva non attiva' };
    }

    if (reqSlot === 2) {
      if ((await getUserLevelForVehicles(userId)) === 1) {
        const sLvl = await getSystemSettings();
        return { schemaReady: true, vehicleId: null, slot: 2, allowed: false, error: `La gestione della 2ª targa (P2) richiede almeno il livello ${sLvl.user_level_2_name || 'Tester'}.` };
      }
      const { data: shRows } = await supabase
        .from('vehicle_shares')
        .select('*')
        .eq('guest_user_id', userId)
        .eq('status', 'ACTIVE')
        .order('updated_at', { ascending: false })
        .limit(1);
      const sh = shRows && shRows[0];
      if (!sh) {
        return { schemaReady: true, vehicleId: null, slot: 2, allowed: false, error: 'Nessuna auto aggiuntiva (P2) attiva' };
      }
      const { data: vRows } = await supabase.from('vehicles').select('*').eq('id', sh.vehicle_id).limit(1);
      const veh = vRows && vRows[0];
      if (!veh) return { schemaReady: true, vehicleId: null, slot: 2, allowed: false, error: 'Auto aggiuntiva non disponibile' };
      return { schemaReady: true, vehicleId: veh.id, vehicle: veh, share: sh, slot: 2, role: 'GUEST', allowed: true };
    }

    const p1 = await ensurePrimaryVehicleForUser(userId);
    if (p1) {
      if (p1.billing_status === 'SUSPENDED') {
        return { schemaReady: true, vehicleId: p1.id, vehicle: p1, slot: 1, allowed: false, error: 'Auto principale sospesa per crediti insufficienti' };
      }
      return { schemaReady: true, vehicleId: p1.id, vehicle: p1, slot: 1, role: 'OWNER', allowed: true };
    }
    return { schemaReady: true, vehicleId: null, slot: 1, role: 'OWNER_UNREGISTERED', allowed: true };
  }

  async function findActiveSpotForVehicleOrUser(userId, vehicleId, slot = 1, statuses = ['OCCUPIED', 'LEAVING_SOON', 'RESERVED']) {
    if (!useSupabase) return null;
    if (vehicleId && (await isMultiCarSchemaReady())) {
      const { data: byVeh } = await supabase
        .from('parking_spots')
        .select('*')
        .eq('vehicle_id', vehicleId)
        .in('status', statuses)
        .order('updated_at', { ascending: false })
        .limit(1);
      if (byVeh && byVeh[0]) return byVeh[0];
    }
    if (slot === 1 && userId) {
      let q = supabase
        .from('parking_spots')
        .select('*')
        .eq('user_id', userId)
        .in('status', statuses)
        .order('updated_at', { ascending: false })
        .limit(1);
      if (vehicleId && (await isMultiCarSchemaReady())) {
        q = q.is('vehicle_id', null);
      }
      const { data: byUser } = await q;
      if (byUser && byUser[0]) return byUser[0];
    }
    return null;
  }

  async function getUserVehicleSpotsWithPrivacy(userId, rawUserLat, rawUserLon) {
    const settings = await getSystemSettings();
    const macroRadiusM = Math.max(200, Math.min(3000, Number(settings.r_geofence_rilascioprogrammato_m || 1000)));
    const fmtP2Banner = (val, fallback) =>
      String((typeof val === 'string' && val.trim()) ? val.trim() : fallback).replace(/\{raggio\}/gi, String(macroRadiusM));
    const p2BannerTexts = {
      bannerCompact: fmtP2Banner(
        settings.p2_privacy_banner_compact,
        "Parcheggio P2 registrato ma non visibile per privacy dell'altro utente (oltre {raggio} m di distanza)."
      ),
      bannerTitle: fmtP2Banner(
        settings.p2_privacy_banner_title,
        "Parcheggio P2 registrato ma non visibile per privacy dell'altro utente"
      ),
      bannerBody: fmtP2Banner(
        settings.p2_privacy_banner_body,
        "La posizione apparirà automaticamente sulla mappa quando sarai entro {raggio} m dall'auto."
      ),
    };
    const fees = {
      primaryMonthlyCredits: Math.max(0, Math.trunc(Number(settings.monthly_credits_primary_car ?? 0))),
      secondaryMonthlyCredits: Math.max(0, Math.trunc(Number(settings.monthly_credits_secondary_car ?? 10))),
      wrongCarPenaltyCredits: Math.max(0, Math.trunc(Number(settings.p_errata_auto ?? 10))),
      macroRadiusM,
    };

    const schemaReady = await isMultiCarSchemaReady();
    const userRow = await getOrCreateUserRow(userId);
    const creditsBalance = Number(userRow?.credits_balance ?? 50);

    if (!schemaReady) {
      const { data: legacySpots } = useSupabase
        ? await supabase
            .from('parking_spots')
            .select('*')
            .eq('user_id', userId)
            .in('status', ['OCCUPIED', 'LEAVING_SOON', 'RESERVED'])
            .order('updated_at', { ascending: false })
            .limit(1)
        : { data: [] };
      const sp = legacySpots && legacySpots[0] ? legacySpots[0] : null;
      return {
        schemaReady: false,
        creditsBalance,
        fees,
        primaryVehicle: null,
        secondaryVehicle: null,
        spotP1: sp,
        spotP2: null,
        p2Privacy: { allowed: false, reason: 'NO_SECONDARY_CAR', macroRadiusM, hasHiddenSpot: false, ...p2BannerTexts },
      };
    }

    await processMonthlyVehicleBilling(userId);
    const refreshedUser = await getOrCreateUserRow(userId);
    const updatedBalance = Number(refreshedUser?.credits_balance ?? creditsBalance);

    const p1 = await ensurePrimaryVehicleForUser(userId);
    let primaryVehiclePayload = null;
    let spotP1 = p1 ? null : await findActiveSpotForVehicleOrUser(userId, null, 1);

    if (p1) {
      spotP1 = await findActiveSpotForVehicleOrUser(userId, p1.id, 1);
      const { data: sharesOnP1 } = await supabase
        .from('vehicle_shares')
        .select('*')
        .eq('vehicle_id', p1.id)
        .in('status', ['PENDING', 'ACTIVE', 'SUSPENDED'])
        .order('created_at', { ascending: false });

      const guestIds = [...new Set((sharesOnP1 || []).map((s) => s.guest_user_id).filter(Boolean))];
      const guestMap = new Map();
      if (guestIds.length > 0) {
        const { data: gUsers } = await supabase
          .from('users')
          .select('external_user_id, email, phone_number')
          .in('external_user_id', guestIds);
        (gUsers || []).forEach((u) => guestMap.set(u.external_user_id, u));
      }

      const sharedWith = [];
      const pendingRequests = [];
      for (const s of sharesOnP1 || []) {
        const gLabel = (s.guest_display_name && s.guest_display_name.trim())
          ? s.guest_display_name.trim()
          : friendlyUserLabel(guestMap.get(s.guest_user_id), s.guest_user_id);
        if (s.status === 'PENDING') {
          pendingRequests.push({
            shareId: s.id,
            guestUserId: s.guest_user_id,
            guestDisplayName: gLabel,
            createdAt: s.created_at,
          });
        } else {
          sharedWith.push({
            shareId: s.id,
            guestUserId: s.guest_user_id,
            guestDisplayName: gLabel,
            status: s.status,
            approvedAt: s.approved_at,
          });
        }
      }

      primaryVehiclePayload = {
        id: p1.id,
        slot: 1,
        brand: p1.brand || '',
        model: p1.model || '',
        makeModelCatalogId: p1.make_model_catalog_id || null,
        customMakeModel: p1.custom_make_model || '',
        lengthBand: p1.length_band != null ? Number(p1.length_band) : null,
        color: p1.color || '',
        plate: p1.plate_normalized || '',
        plateMasked: maskPlate(p1.plate_normalized),
        plateVisible: p1.plate_visible || visiblePlate(p1.plate_normalized),
        btMac: p1.owner_bt_mac || '',
        btName: p1.owner_bt_name || '',
        useCharging: p1.owner_use_charging !== false,
        billingStatus: p1.billing_status || 'ACTIVE',
        nextBillingAt: p1.next_billing_at || null,
        sharedWith,
        pendingRequests,
        spot: p1.billing_status === 'SUSPENDED' ? null : spotP1,
      };
    } else {
      spotP1 = await findActiveSpotForVehicleOrUser(userId, null, 1);
    }

    const { data: myShares } = await supabase
      .from('vehicle_shares')
      .select('*')
      .eq('guest_user_id', userId)
      .in('status', ['PENDING', 'ACTIVE', 'SUSPENDED'])
      .order('updated_at', { ascending: false })
      .limit(1);

    let secondaryVehiclePayload = null;
    let spotP2 = null;
    let p2Privacy = { allowed: false, reason: 'NO_SECONDARY_CAR', macroRadiusM, hasHiddenSpot: false, distanceM: null, ...p2BannerTexts };

    if (myShares && myShares[0]) {
      const sh = myShares[0];
      const { data: v2Rows } = await supabase.from('vehicles').select('*').eq('id', sh.vehicle_id).limit(1);
      const v2 = v2Rows && v2Rows[0];
      if (v2) {
        const ownerRow = await getOrCreateUserRow(v2.owner_user_id);
        const ownerLabel = friendlyUserLabel(ownerRow, v2.owner_user_id);
        const rawSpotP2 = await findActiveSpotForVehicleOrUser(v2.owner_user_id, v2.id, 2);

        if (sh.status !== 'ACTIVE') {
          p2Privacy = {
            allowed: false,
            reason: sh.status === 'PENDING' ? 'PENDING_OWNER_APPROVAL' : 'SUSPENDED_NO_CREDITS',
            macroRadiusM,
            hasHiddenSpot: Boolean(rawSpotP2),
            distanceM: null,
          };
        } else if (!rawSpotP2) {
          p2Privacy = {
            allowed: true,
            reason: 'NO_ACTIVE_SPOT',
            macroRadiusM,
            hasHiddenSpot: false,
            distanceM: null,
          };
        } else {
          const uLat = rawUserLat != null && rawUserLat !== '' ? Number(rawUserLat) : NaN;
          const uLon = rawUserLon != null && rawUserLon !== '' ? Number(rawUserLon) : NaN;
          if (!Number.isFinite(uLat) || !Number.isFinite(uLon)) {
            p2Privacy = {
              allowed: false,
              reason: 'LOCATION_REQUIRED',
              macroRadiusM,
              hasHiddenSpot: true,
              distanceM: null,
            };
          } else {
            const distM = Math.round(getDistanceMeters(uLat, uLon, Number(rawSpotP2.latitude), Number(rawSpotP2.longitude)));
            if (distM <= macroRadiusM + 50) {
              spotP2 = rawSpotP2;
              p2Privacy = {
                allowed: true,
                reason: 'WITHIN_MACRO',
                macroRadiusM,
                hasHiddenSpot: false,
                distanceM: distM,
              };
            } else {
              spotP2 = null;
              p2Privacy = {
                allowed: false,
                reason: 'OUTSIDE_MACRO',
                macroRadiusM,
                hasHiddenSpot: true,
                distanceM: null,
              };
            }
          }
        }

        p2Privacy = { ...p2Privacy, ...p2BannerTexts };


        secondaryVehiclePayload = {
          shareId: sh.id,
          vehicleId: v2.id,
          slot: 2,
          status: sh.status,
          ownerUserId: v2.owner_user_id,
          ownerDisplayName: ownerLabel,
          brand: v2.brand || '',
          model: v2.model || '',
          makeModelCatalogId: v2.make_model_catalog_id || null,
          customMakeModel: v2.custom_make_model || '',
          lengthBand: v2.length_band != null ? Number(v2.length_band) : null,
          color: v2.color || '',
          plateMasked: maskPlate(v2.plate_normalized),
          plateVisible: v2.plate_visible || visiblePlate(v2.plate_normalized),
          btMac: sh.guest_bt_mac || (sh.status === 'ACTIVE' ? (v2.owner_bt_mac || '') : ''),
          btName: sh.guest_bt_name || (sh.status === 'ACTIVE' ? (v2.owner_bt_name || '') : ''),
          useCharging: sh.guest_use_charging !== false,
          nextBillingAt: sh.next_billing_at || null,
          approvedAt: sh.approved_at || null,
          privacy: p2Privacy,
          spot: spotP2,
        };
      }
    }

    return {
      schemaReady: true,
      creditsBalance: updatedBalance,
      fees,
      primaryVehicle: primaryVehiclePayload,
      secondaryVehicle: secondaryVehiclePayload,
      spotP1: primaryVehiclePayload ? primaryVehiclePayload.spot : spotP1,
      spotP2,
      p2Privacy,
    };
  }

  async function userOwnsOrSharesVehicle(userId, vehicleId) {
    if (!useSupabase || !userId || !vehicleId || !(await isMultiCarSchemaReady())) return false;
    const { data: vRows } = await supabase.from('vehicles').select('owner_user_id').eq('id', vehicleId).limit(1);
    if (vRows && vRows[0] && String(vRows[0].owner_user_id) === String(userId)) return true;
    const { data: sRows } = await supabase
      .from('vehicle_shares')
      .select('id')
      .eq('vehicle_id', vehicleId)
      .eq('guest_user_id', userId)
      .eq('status', 'ACTIVE')
      .limit(1);
    return Boolean(sRows && sRows[0]);
  }

  app.get('/api/vehicles/my', async (req, res) => {
    try {
      const userId = String(req.query.userId || '').trim();
      if (!userId) return res.status(400).json({ error: 'userId richiesto' });
      const payload = await getUserVehicleSpotsWithPrivacy(userId, req.query.lat, req.query.lon);
      res.json(payload);
    } catch (err) {
      res.status(500).json({ error: 'Errore caricamento veicoli utente', details: err.message });
    }
  });

  app.post('/api/vehicles/primary', async (req, res) => {
    try {
      const {
        userId,
        brand = '',
        model = '',
        makeModelCatalogId = null,
        make_model_catalog_id = null,
        customMakeModel = '',
        custom_make_model = '',
        lengthBand = null,
        length_band = null,
        color = '',
        plate = '',
        btMac = '',
        btName = '',
        useCharging = true,
      } = req.body || {};
      const rawBand = lengthBand ?? length_band;
      const parsedBand = rawBand != null && String(rawBand).trim() !== '' ? Math.trunc(Number(rawBand)) : null;
      if (parsedBand == null || !Number.isInteger(parsedBand) || parsedBand < 1 || parsedBand > 5) {
        return res.status(400).json({ error: 'Seleziona la fascia di lunghezza della tua auto (1–5).' });
      }
      const cleanCatalogId = String(makeModelCatalogId ?? make_model_catalog_id ?? '').trim() || null;
      const cleanCustomMakeModel = String(customMakeModel || custom_make_model || '').trim() || null;
      const uid = String(userId || '').trim();
      if (!uid) return res.status(400).json({ error: 'userId richiesto' });
      const normPlate = normalizePlate(plate);
      if (normPlate.length < 4) {
        return res.status(400).json({ error: 'Inserisci una targa valida (almeno 4 caratteri alfanumerici).' });
      }
      if (!(await isMultiCarSchemaReady(true))) {
        return res.status(503).json({ error: 'Tabella vehicles non ancora inizializzata su Supabase.' });
      }

      const { data: plateTaken } = await supabase
        .from('vehicles')
        .select('id, owner_user_id')
        .eq('plate_normalized', normPlate)
        .limit(1);
      if (plateTaken && plateTaken[0] && plateTaken[0].owner_user_id !== uid) {
        return res.status(409).json({
          error: "Questa targa è già registrata come auto principale di un altro utente. Se è un'auto di famiglia, inseriscila come Auto Aggiuntiva (P2).",
        });
      }

      const { data: existingRows } = await supabase
        .from('vehicles')
        .select('*')
        .eq('owner_user_id', uid)
        .limit(1);
      const existing = existingRows && existingRows[0];
      const nowMs = Date.now();
      const nowIso = new Date(nowMs).toISOString();
      const next30dIso = new Date(nowMs + 30 * 24 * 60 * 60 * 1000).toISOString();
      const settings = await getSystemSettings();
      const feeP1 = Math.max(0, Math.trunc(Number(settings.monthly_credits_primary_car ?? 0)));

      if (!existing && feeP1 > 0) {
        const uRow = await getOrCreateUserRow(uid);
        if (Number(uRow?.credits_balance ?? 0) < feeP1) {
          return res.status(400).json({ error: `Crediti insufficienti: servono ${feeP1} crediti per registrare l'auto principale.` });
        }
      }

      const encPlate = Buffer.from(normPlate).toString('base64');
      const visPlate = visiblePlate(normPlate);
      const cleanBtMac = String(btMac || '').trim().toUpperCase();
      const cleanBtName = String(btName || '').trim();
      let revokedSharesOnPlateChange = 0;

      if (existing) {
        const plateChanged = existing.plate_normalized !== normPlate;
        const { error: uErr } = await supabase
          .from('vehicles')
          .update({
            brand: String(brand || '').trim() || null,
            model: String(model || '').trim() || null,
            make_model_catalog_id: cleanCatalogId,
            custom_make_model: cleanCustomMakeModel,
            length_band: parsedBand,
            color: String(color || '').trim() || null,
            plate_normalized: normPlate,
            plate_encrypted: encPlate,
            plate_visible: visPlate,
            owner_bt_mac: cleanBtMac || null,
            owner_bt_name: cleanBtName || null,
            owner_use_charging: Boolean(useCharging),
            updated_at: nowIso,
          })
          .eq('id', existing.id);
        if (uErr) throw uErr;

        if (plateChanged) {
          const { data: rev } = await supabase
            .from('vehicle_shares')
            .update({ status: 'REVOKED', revoked_at: nowIso, next_billing_at: null, updated_at: nowIso })
            .eq('vehicle_id', existing.id)
            .in('status', ['PENDING', 'ACTIVE', 'SUSPENDED'])
            .select('id');
          revokedSharesOnPlateChange = (rev || []).length;
        }
      } else {
        const vid = `VEH-${uid}-${nowMs.toString(36)}`;
        const { error: iErr } = await supabase
          .from('vehicles')
          .insert({
            id: vid,
            owner_user_id: uid,
            brand: String(brand || '').trim() || null,
            model: String(model || '').trim() || null,
            make_model_catalog_id: cleanCatalogId,
            custom_make_model: cleanCustomMakeModel,
            length_band: parsedBand,
            color: String(color || '').trim() || null,
            plate_normalized: normPlate,
            plate_encrypted: encPlate,
            plate_visible: visPlate,
            owner_bt_mac: cleanBtMac || null,
            owner_bt_name: cleanBtName || null,
            owner_use_charging: Boolean(useCharging),
            billing_status: 'ACTIVE',
            next_billing_at: feeP1 > 0 ? next30dIso : null,
            last_billed_at: feeP1 > 0 ? nowIso : null,
            created_at: nowIso,
            updated_at: nowIso,
          });
        if (iErr) throw iErr;
        if (feeP1 > 0) {
          const newBal = await ensureAndAdjustUserCredits(uid, -feeP1, 'MONTHLY_CAR_PRIMARY', null);
          await logCreditLedger(uid, -feeP1, newBal, 'MONTHLY_CAR_PRIMARY', {
            note: `Attivazione auto principale (${maskPlate(normPlate)})`,
          });
        }
        await supabase
          .from('parking_spots')
          .update({ vehicle_id: vid })
          .eq('user_id', uid)
          .is('vehicle_id', null);
      }

      await getOrCreateUserRow(uid);
      await supabase
        .from('users')
        .update({
          car_brand: String(brand || '').trim() || null,
          car_model: String(model || '').trim() || null,
          car_color: String(color || '').trim() || null,
          car_plate_encrypted: encPlate,
          car_plate_visible: visPlate,
          car_bluetooth_mac: cleanBtMac || null,
          updated_at: nowIso,
        })
        .eq('external_user_id', uid);

      const fullState = await getUserVehicleSpotsWithPrivacy(uid, null, null);
      res.json({ success: true, revokedSharesOnPlateChange, ...fullState });
    } catch (err) {
      res.status(500).json({ error: 'Errore salvataggio auto principale', details: err.message });
    }
  });

  app.post('/api/vehicles/secondary/request', async (req, res) => {
    try {
      const {
        userId,
        plate = '',
        guestDisplayName = '',
        btMac = '',
        btName = '',
        useCharging = true,
      } = req.body || {};
      const uid = String(userId || '').trim();
      if (!uid) return res.status(400).json({ error: 'userId richiesto' });
      if ((await getUserLevelForVehicles(uid)) === 1) {
        const sLvl = await getSystemSettings();
        const l1 = sLvl.user_level_1_name || 'Beginner';
        const l2 = sLvl.user_level_2_name || 'Tester';
        const l3 = sLvl.user_level_3_name || 'Pioneer';
        return res.status(403).json({ error: `Il livello ${l1} consente solo l'auto principale (P1). Passa a ${l2} o ${l3} dal Profilo per aggiungere una 2ª targa.` });
      }
      const normPlate = normalizePlate(plate);
      if (normPlate.length < 4) {
        return res.status(400).json({ error: "Inserisci la targa completa dell'auto aggiuntiva." });
      }
      if (!(await isMultiCarSchemaReady(true))) {
        return res.status(503).json({ error: 'Tabella vehicle_shares non ancora inizializzata su Supabase.' });
      }

      const { data: existingP2 } = await supabase
        .from('vehicle_shares')
        .select('id, status')
        .eq('guest_user_id', uid)
        .in('status', ['PENDING', 'ACTIVE', 'SUSPENDED'])
        .limit(1);
      if (existingP2 && existingP2[0]) {
        return res.status(400).json({
          error: "Hai già un'auto aggiuntiva (P2) registrata o in attesa di conferma. Rimuovila prima di associarne un'altra.",
        });
      }

      const targetVeh = await findPrimaryVehicleByPlateWithLegacyScan(normPlate);
      if (!targetVeh) {
        return res.status(404).json({
          error: "Targa non presente nel sistema. Per tutelare la privacy, l'auto aggiuntiva deve essere già registrata come auto principale da un altro utente.",
        });
      }
      if (targetVeh.owner_user_id === uid) {
        return res.status(400).json({ error: 'Questa targa corrisponde già alla tua auto principale (P1).' });
      }

      const settings = await getSystemSettings();
      const feeP2 = Math.max(0, Math.trunc(Number(settings.monthly_credits_secondary_car ?? 10)));
      const guestRow = await getOrCreateUserRow(uid);
      const guestBal = Number(guestRow?.credits_balance ?? 0);
      if (feeP2 > 0 && guestBal < feeP2) {
        return res.status(400).json({
          error: `Saldo crediti insufficiente (${guestBal}). Servono almeno ${feeP2} crediti/mese per attivare l'auto aggiuntiva (l'addebito avverrà solo dopo la conferma del proprietario).`,
        });
      }

      const nowIso = new Date().toISOString();
      const shareId = `VSH-${Date.now().toString(36)}-${crypto.randomBytes(3).toString('hex')}`;
      const resolvedLabel = String(guestDisplayName || '').trim() || friendlyUserLabel(guestRow, uid);

      const { error: insErr } = await supabase.from('vehicle_shares').insert({
        id: shareId,
        vehicle_id: targetVeh.id,
        owner_user_id: targetVeh.owner_user_id,
        guest_user_id: uid,
        guest_display_name: resolvedLabel,
        status: 'PENDING',
        guest_bt_mac: String(btMac || '').trim().toUpperCase() || null,
        guest_bt_name: String(btName || '').trim() || null,
        guest_use_charging: Boolean(useCharging),
        created_at: nowIso,
        updated_at: nowIso,
      });
      if (insErr) throw insErr;

      await logAuditEvent(uid, 'SECONDARY_CAR_SHARE_REQUESTED', {
        meta: { shareId, vehicleId: targetVeh.id, ownerUserId: targetVeh.owner_user_id, feePreview: feeP2 },
      });

      const fullState = await getUserVehicleSpotsWithPrivacy(uid, null, null);
      res.json({
        success: true,
        message: "Richiesta inviata al proprietario dell'auto principale. I crediti mensili verranno scalati solo dopo la sua accettazione.",
        ...fullState,
      });
    } catch (err) {
      res.status(500).json({ error: 'Errore richiesta auto aggiuntiva', details: err.message });
    }
  });

  app.post('/api/vehicles/secondary/respond', async (req, res) => {
    try {
      const { ownerUserId, shareId, action } = req.body || {};
      const uid = String(ownerUserId || '').trim();
      const sid = String(shareId || '').trim();
      const act = String(action || '').trim().toUpperCase();
      if (!uid || !sid || !['APPROVE', 'REJECT'].includes(act)) {
        return res.status(400).json({ error: 'Parametri non validi' });
      }

      const { data: shRows } = await supabase
        .from('vehicle_shares')
        .select('*')
        .eq('id', sid)
        .eq('owner_user_id', uid)
        .limit(1);
      const sh = shRows && shRows[0];
      if (!sh) return res.status(404).json({ error: 'Richiesta di condivisione non trovata' });
      if (sh.status !== 'PENDING') {
        return res.status(409).json({ error: 'Questa richiesta è già stata gestita.' });
      }

      const nowMs = Date.now();
      const nowIso = new Date(nowMs).toISOString();
      const next30dIso = new Date(nowMs + 30 * 24 * 60 * 60 * 1000).toISOString();

      if (act === 'REJECT') {
        await supabase
          .from('vehicle_shares')
          .update({ status: 'REJECTED', revoked_at: nowIso, updated_at: nowIso })
          .eq('id', sid)
          .eq('status', 'PENDING');
        await logAuditEvent(uid, 'SECONDARY_CAR_SHARE_REJECTED', {
          meta: { shareId: sid, guestUserId: sh.guest_user_id, vehicleId: sh.vehicle_id },
        });
        const fullState = await getUserVehicleSpotsWithPrivacy(uid, null, null);
        return res.json({ success: true, status: 'REJECTED', ...fullState });
      }

      const settings = await getSystemSettings();
      const feeP2 = Math.max(0, Math.trunc(Number(settings.monthly_credits_secondary_car ?? 10)));
      const guestRow = await getOrCreateUserRow(sh.guest_user_id);
      const guestBal = Number(guestRow?.credits_balance ?? 0);
      const canChargeNow = feeP2 <= 0 || guestBal >= feeP2;
      const targetStatus = canChargeNow ? 'ACTIVE' : 'SUSPENDED';

      const { data: updated } = await supabase
        .from('vehicle_shares')
        .update({
          status: targetStatus,
          approved_at: nowIso,
          last_billed_at: canChargeNow && feeP2 > 0 ? nowIso : null,
          next_billing_at: canChargeNow && feeP2 > 0 ? next30dIso : null,
          updated_at: nowIso,
        })
        .eq('id', sid)
        .eq('status', 'PENDING')
        .select('*');

      if (updated && updated[0] && canChargeNow && feeP2 > 0) {
        const newGuestBal = await ensureAndAdjustUserCredits(sh.guest_user_id, -feeP2, 'MONTHLY_CAR_SECONDARY', null);
        await logCreditLedger(sh.guest_user_id, -feeP2, newGuestBal, 'MONTHLY_CAR_SECONDARY', {
          note: 'Attivazione mensile auto aggiuntiva (P2) dopo conferma proprietario',
        });
      }

      await logAuditEvent(uid, 'SECONDARY_CAR_SHARE_APPROVED', {
        meta: { shareId: sid, guestUserId: sh.guest_user_id, vehicleId: sh.vehicle_id, status: targetStatus, feeCharged: canChargeNow ? feeP2 : 0 },
      });

      const fullState = await getUserVehicleSpotsWithPrivacy(uid, null, null);
      res.json({ success: true, status: targetStatus, ...fullState });
    } catch (err) {
      res.status(500).json({ error: 'Errore gestione richiesta condivisione', details: err.message });
    }
  });

  app.post('/api/vehicles/secondary/update-hardware', async (req, res) => {
    try {
      const { userId, shareId, btMac = '', btName = '', useCharging = true } = req.body || {};
      const uid = String(userId || '').trim();
      if (!uid) return res.status(400).json({ error: 'userId richiesto' });
      let q = supabase
        .from('vehicle_shares')
        .update({
          guest_bt_mac: String(btMac || '').trim().toUpperCase() || null,
          guest_bt_name: String(btName || '').trim() || null,
          guest_use_charging: Boolean(useCharging),
          updated_at: new Date().toISOString(),
        })
        .eq('guest_user_id', uid)
        .in('status', ['PENDING', 'ACTIVE', 'SUSPENDED']);
      if (shareId) q = q.eq('id', String(shareId).trim());
      const { error } = await q;
      if (error) throw error;
      const fullState = await getUserVehicleSpotsWithPrivacy(uid, null, null);
      res.json({ success: true, ...fullState });
    } catch (err) {
      res.status(500).json({ error: 'Errore salvataggio Bluetooth/ricarica P2', details: err.message });
    }
  });

  app.post('/api/vehicles/secondary/revoke', async (req, res) => {
    try {
      const { userId, shareId } = req.body || {};
      const uid = String(userId || '').trim();
      const sid = String(shareId || '').trim();
      if (!uid) return res.status(400).json({ error: 'userId richiesto' });

      let q = supabase.from('vehicle_shares').select('*').in('status', ['PENDING', 'ACTIVE', 'SUSPENDED']);
      if (sid) q = q.eq('id', sid);
      else q = q.eq('guest_user_id', uid);
      const { data: rows } = await q.limit(1);
      const sh = rows && rows[0];
      if (!sh) return res.status(404).json({ error: 'Condivisione non trovata' });
      if (sh.owner_user_id !== uid && sh.guest_user_id !== uid) {
        return res.status(403).json({ error: 'Non autorizzato a revocare questa condivisione' });
      }

      const nowIso = new Date().toISOString();
      await supabase
        .from('vehicle_shares')
        .update({ status: 'REVOKED', revoked_at: nowIso, next_billing_at: null, updated_at: nowIso })
        .eq('id', sh.id);

      await logAuditEvent(uid, 'SECONDARY_CAR_SHARE_REVOKED', {
        meta: { shareId: sh.id, byOwner: sh.owner_user_id === uid, vehicleId: sh.vehicle_id },
      });

      const fullState = await getUserVehicleSpotsWithPrivacy(uid, null, null);
      res.json({ success: true, ...fullState });
    } catch (err) {
      res.status(500).json({ error: 'Errore revoca condivisione auto', details: err.message });
    }
  });

  app.post('/api/vehicles/reactivate-billing', async (req, res) => {
    try {
      const uid = String(req.body?.userId || '').trim();
      if (!uid) return res.status(400).json({ error: 'userId richiesto' });
      await processMonthlyVehicleBilling(uid);
      const fullState = await getUserVehicleSpotsWithPrivacy(uid, req.body?.lat, req.body?.lon);
      res.json({ success: true, ...fullState });
    } catch (err) {
      res.status(500).json({ error: 'Errore riattivazione abbonamento auto', details: err.message });
    }
  });

  app.post('/api/vehicles/assign-bluetooth', async (req, res) => {
    try {
      const { userId, vehicleSlot = 1, btMac = '', btName = '' } = req.body || {};
      const uid = String(userId || '').trim();
      const cleanMac = String(btMac || '').trim().toUpperCase();
      const cleanName = String(btName || '').trim();
      if (!uid || !cleanMac) {
        return res.status(400).json({ error: 'userId e btMac sono obbligatori.' });
      }
      const slot = Number(vehicleSlot) === 2 ? 2 : 1;
      if (!useSupabase || !(await isMultiCarSchemaReady())) {
        return res.json({ ok: true, localOnly: true, vehicleSlot: slot, btMac: cleanMac });
      }
      const nowIso = new Date().toISOString();
      if (slot === 2) {
        const { error: shErr } = await supabase
          .from('vehicle_shares')
          .update({
            guest_bt_mac: cleanMac,
            guest_bt_name: cleanName || null,
            updated_at: nowIso,
          })
          .eq('guest_user_id', uid)
          .in('status', ['ACTIVE', 'PENDING', 'SUSPENDED']);
        if (shErr) throw shErr;

        await supabase
          .from('vehicles')
          .update({ owner_bt_mac: null, updated_at: nowIso })
          .eq('owner_user_id', uid)
          .eq('owner_bt_mac', cleanMac);
      } else {
        const p1 = await ensurePrimaryVehicleForUser(uid);
        if (p1 && p1.id) {
          const { error: vErr } = await supabase
            .from('vehicles')
            .update({
              owner_bt_mac: cleanMac,
              owner_bt_name: cleanName || p1.owner_bt_name || null,
              updated_at: nowIso,
            })
            .eq('id', p1.id);
          if (vErr) throw vErr;
        }
        try {
          await supabase.from('users').update({ car_bluetooth_mac: cleanMac }).eq('id', uid);
        } catch (_) {}

        await supabase
          .from('vehicle_shares')
          .update({ guest_bt_mac: null, updated_at: nowIso })
          .eq('guest_user_id', uid)
          .eq('guest_bt_mac', cleanMac)
          .in('status', ['ACTIVE', 'PENDING', 'SUSPENDED']);
      }
      return res.json({ ok: true, vehicleSlot: slot, btMac: cleanMac, btName: cleanName });
    } catch (err) {
      console.error('[assign-bluetooth]', err);
      return res.status(500).json({ error: 'Errore salvataggio Bluetooth veicolo' });
    }
  });

  async function syncPrimaryVehicleFromLegacyProfile(externalUserId, fields = {}) {
    if (!useSupabase || !externalUserId || !(await isMultiCarSchemaReady())) return null;
    const norm = normalizePlate(fields.plate || '');
    if (norm.length < 4) return await ensurePrimaryVehicleForUser(externalUserId);
    const { data: conflict } = await supabase.from('vehicles').select('id, owner_user_id').eq('plate_normalized', norm).limit(1);
    if (conflict && conflict[0] && conflict[0].owner_user_id !== externalUserId) return null;
    const { data: existingRows } = await supabase.from('vehicles').select('*').eq('owner_user_id', externalUserId).limit(1);
    const existing = existingRows && existingRows[0];
    if (!existing) return await ensurePrimaryVehicleForUser(externalUserId);
    const nowIso = new Date().toISOString();
    const cleanBt = String(fields.btMac || '').trim().toUpperCase();
    const upd = {
      brand: String(fields.brand || '').trim() || existing.brand || null,
      model: String(fields.model || '').trim() || existing.model || null,
      color: String(fields.color || '').trim() || existing.color || null,
      plate_normalized: norm,
      plate_encrypted: Buffer.from(norm).toString('base64'),
      plate_visible: visiblePlate(norm),
      updated_at: nowIso,
    };
    if (cleanBt) upd.owner_bt_mac = cleanBt.split(',')[0].trim() || existing.owner_bt_mac || null;
    await supabase.from('vehicles').update(upd).eq('id', existing.id);
    if (existing.plate_normalized !== norm) {
      await supabase.from('vehicle_shares')
        .update({ status: 'REVOKED', revoked_at: nowIso, next_billing_at: null, updated_at: nowIso })
        .eq('vehicle_id', existing.id)
        .in('status', ['PENDING', 'ACTIVE', 'SUSPENDED']);
    }
    return existing;
  }

  return {
    normalizePlate,
    syncPrimaryVehicleFromLegacyProfile,
    maskPlate,
    visiblePlate,
    isMultiCarSchemaReady,
    ensurePrimaryVehicleForUser,
    processMonthlyVehicleBilling,
    resolveVehicleForAction,
    findActiveSpotForVehicleOrUser,
    getUserVehicleSpotsWithPrivacy,
    userOwnsOrSharesVehicle,
  };
};
