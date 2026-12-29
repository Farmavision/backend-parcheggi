module.exports = function registerAdminBackoffice(app, { useSupabase, supabase, getSystemSettings, processExpiredReleaseVerifications, logAuditEvent, logCreditLedger, betaFeedbacks, markUserDeleted, isUserDeleted, purgeDeletedUserRuntimeState }) {
  const getAdminPin = () => String(process.env.ADMIN_PIN || '2026').trim();

  function checkPin(req) {
    const provided = String(
      req.headers['x-admin-pin'] ||
      (req.query && req.query.pin) ||
      (req.body && req.body.pin) ||
      ''
    ).trim();
    return provided.length > 0 && provided === getAdminPin();
  }

  function requireAdminPin(req, res, next) {
    if (!checkPin(req)) {
      return res.status(401).json({ error: 'PIN amministratore non valido' });
    }
    next();
  }

  app.post('/api/admin/verify-pin', (req, res) => {
    if (!checkPin(req)) {
      return res.status(401).json({ ok: false, error: 'PIN errato' });
    }
    return res.json({ ok: true });
  });

  app.get('/api/admin/spots-summary', requireAdminPin, async (req, res) => {
    try {
      if (!useSupabase) {
        return res.json({
          timestamp: new Date().toISOString(),
          counts: { total: 0, occupied: 0, leavingSoon: 0, free: 0 },
          spots: [],
        });
      }
      if (typeof processExpiredReleaseVerifications === 'function') {
        try { await processExpiredReleaseVerifications(); } catch (_) {}
      }
      const settings = typeof getSystemSettings === 'function' ? await getSystemSettings() : {};
      const ttlMin = Number(settings.free_spot_ttl_minutes || 15);
      const cutoffIso = new Date(Date.now() - ttlMin * 60 * 1000).toISOString();
      try {
        await supabase.from('parking_spots').delete().eq('status', 'FREE').lt('updated_at', cutoffIso);
      } catch (_) {}

      const { data: spots, error } = await supabase
        .from('parking_spots')
        .select('*')
        .order('updated_at', { ascending: false });
      if (error) throw error;

      const list = Array.isArray(spots) ? spots : [];
      let occupied = 0, leavingSoon = 0, free = 0;
      for (const s of list) {
        const st = String(s.status || '').toUpperCase();
        if (st === 'OCCUPIED') occupied++;
        else if (st === 'LEAVING_SOON') leavingSoon++;
        else if (st === 'FREE') free++;
      }

      return res.json({
        timestamp: new Date().toISOString(),
        counts: { total: list.length, occupied, leavingSoon, free },
        spots: list,
      });
    } catch (err) {
      return res.status(500).json({ error: 'Errore lettura stalli live', details: err.message });
    }
  });

  app.post('/api/admin/spots/force-release', requireAdminPin, async (req, res) => {
    try {
      if (!useSupabase) return res.json({ success: true });
      const { spotId, userId, removeSpot = false } = req.body || {};
      if (!spotId && !userId) {
        return res.status(400).json({ error: 'spotId o userId richiesto' });
      }
      const nowIso = new Date().toISOString();
      let targetUserId = userId || null;
      let targetSpotId = spotId || null;

      if (removeSpot) {
        let q = supabase.from('parking_spots').delete();
        q = spotId ? q.eq('id', spotId) : q.eq('user_id', userId);
        await q;
      } else {
        let q = supabase.from('parking_spots').update({
          status: 'FREE',
          available_in_minutes: 0,
          confirmed_at: null,
          verification_deadline: null,
          updated_at: nowIso,
        });
        q = spotId ? q.eq('id', spotId) : q.eq('user_id', userId);
        const { data } = await q.select();
        if (Array.isArray(data) && data.length > 0) {
          targetUserId = targetUserId || data[0].user_id;
          targetSpotId = targetSpotId || data[0].id;
        }
      }

      if (targetUserId && typeof logAuditEvent === 'function') {
        await logAuditEvent(targetUserId, 'ADMIN_FORCE_RELEASE', {
          triggerSource: 'ADMIN_BACKOFFICE',
          spotId: targetSpotId,
          meta: { removeSpot: Boolean(removeSpot) },
        });
      }
      return res.json({ success: true, spotId: targetSpotId, userId: targetUserId });
    } catch (err) {
      return res.status(500).json({ error: 'Errore sblocco forzato stallo', details: err.message });
    }
  });

  app.get('/api/admin/users', requireAdminPin, async (req, res) => {
    try {
      if (!useSupabase) return res.json({ users: [] });
      const qRaw = String(req.query.q || '').trim().toLowerCase();

      const { data: usersData, error: uErr } = await supabase
        .from('users')
        .select('*')
        .order('updated_at', { ascending: false });
      if (uErr) throw uErr;

      const cleanUsers = (usersData || []).filter(
        (u) => u && u.external_user_id && !String(u.external_user_id).startsWith('__SYSTEM_ADMIN_')
      );

      let vehiclesByOwner = {};
      try {
        const { data: vehRows } = await supabase
          .from('vehicles')
          .select('id, owner_user_id, brand, model, color, plate_visible, billing_status, updated_at');
        for (const v of (vehRows || [])) {
          if (v && v.owner_user_id && !String(v.owner_user_id).startsWith('__SYSTEM_ADMIN_')) {
            vehiclesByOwner[v.owner_user_id] = v;
          }
        }
      } catch (_) {}

      const { data: activeSpots } = await supabase
        .from('parking_spots')
        .select('*')
        .in('status', ['OCCUPIED', 'LEAVING_SOON', 'RESERVED']);

      const spotByUser = {};
      const spotByVehicle = {};
      for (const sp of (activeSpots || [])) {
        if (sp.user_id && !spotByUser[sp.user_id]) spotByUser[sp.user_id] = sp;
        if (sp.vehicle_id && !spotByVehicle[sp.vehicle_id]) spotByVehicle[sp.vehicle_id] = sp;
      }

      const seenUserIds = new Set();
      let result = cleanUsers.map((u) => {
        seenUserIds.add(u.external_user_id);
        const pv = vehiclesByOwner[u.external_user_id] || null;
        return {
          id: u.id,
          external_user_id: u.external_user_id,
          email: u.email || '',
          phone_number: u.phone_number || '',
          credits_balance: Number(u.credits_balance ?? 0),
          is_beta_tester: Boolean(u.is_beta_tester),
          is_suspended: Boolean(u.is_suspended),
          is_orphan_vehicle: false,
          user_level: [1, 2, 3].includes(Number(u.user_level)) ? Number(u.user_level) : 3,
          auto_share_enabled: Boolean(u.auto_share_enabled),
          car_brand: u.car_brand || pv?.brand || '',
          car_model: u.car_model || pv?.model || '',
          car_color: u.car_color || pv?.color || '',
          car_plate_visible: u.car_plate_visible || pv?.plate_visible || '',
          search_radius_m: Number(u.search_radius_m || 500),
          updated_at: u.updated_at || u.created_at || pv?.updated_at || null,
          active_spot: spotByUser[u.external_user_id] || (pv ? spotByVehicle[pv.id] : null) || null,
        };
      });

      // Espone anche eventuali record orfani rimasti in vehicles senza riga users (che bloccherebbero la targa con 409)
      for (const [ownerUid, pv] of Object.entries(vehiclesByOwner)) {
        if (!seenUserIds.has(ownerUid)) {
          result.push({
            id: null,
            external_user_id: ownerUid,
            email: '[Veicolo orfano — targa occupata]',
            phone_number: '',
            credits_balance: 0,
            is_beta_tester: false,
            is_suspended: false,
            is_orphan_vehicle: true,
            user_level: 1,
            auto_share_enabled: false,
            car_brand: pv.brand || '',
            car_model: pv.model || '',
            car_color: pv.color || '',
            car_plate_visible: pv.plate_visible || '',
            search_radius_m: 500,
            updated_at: pv.updated_at || null,
            active_spot: spotByUser[ownerUid] || spotByVehicle[pv.id] || null,
          });
        }
      }

      if (qRaw) {
        result = result.filter((u) =>
          String(u.external_user_id || '').toLowerCase().includes(qRaw) ||
          String(u.email || '').toLowerCase().includes(qRaw) ||
          String(u.phone_number || '').toLowerCase().includes(qRaw) ||
          String(u.car_plate_visible || '').toLowerCase().includes(qRaw) ||
          String(u.car_brand || '').toLowerCase().includes(qRaw) ||
          String(u.car_model || '').toLowerCase().includes(qRaw)
        );
      }

      const _lvlCfg = typeof getSystemSettings === 'function' ? await getSystemSettings() : {};
      const levelNames = { '1': _lvlCfg.user_level_1_name || 'Beginner', '2': _lvlCfg.user_level_2_name || 'Tester', '3': _lvlCfg.user_level_3_name || 'Pioneer' };
      return res.json({ users: result, levelNames });
    } catch (err) {
      return res.status(500).json({ error: 'Errore caricamento utenti', details: err.message });
    }
  });

  app.get('/api/admin/users/:userId/detail', requireAdminPin, async (req, res) => {
    try {
      const externalUserId = String(req.params.userId || '').trim();
      if (!externalUserId) return res.status(400).json({ error: 'userId mancante' });
      if (!useSupabase) {
        return res.json({ user: null, activeSpot: null, ledger: [], auditLogs: [], schemaReady: false });
      }

      const { data: user, error: uErr } = await supabase
        .from('users')
        .select('*')
        .eq('external_user_id', externalUserId)
        .maybeSingle();
      if (uErr) throw uErr;
      if (!user) return res.status(404).json({ error: 'Utente non trovato' });

      const { data: activeSpot } = await supabase
        .from('parking_spots')
        .select('*')
        .eq('user_id', externalUserId)
        .in('status', ['OCCUPIED', 'LEAVING_SOON'])
        .order('updated_at', { ascending: false })
        .limit(1)
        .maybeSingle();

      let schemaReady = true;
      let ledger = [];
      try {
        const { data: lData, error: lErr } = await supabase
          .from('user_credit_ledger')
          .select('*')
          .eq('user_id', externalUserId)
          .order('created_at', { ascending: false })
          .limit(100);
        if (lErr) schemaReady = false;
        else ledger = lData || [];
      } catch (_) {
        schemaReady = false;
      }

      try {
        const { data: txData } = await supabase
          .from('credit_transactions')
          .select('*')
          .eq('user_id', user.id)
          .order('created_at', { ascending: false })
          .limit(50);
        if (Array.isArray(txData) && txData.length > 0) {
          const existingTs = new Set(ledger.map((x) => String(x.created_at || '').slice(0, 19)));
          const existingSemantic = new Set(ledger.map((x) => `${x.reason_code || ''}|${x.spot_id || ''}|${Number(x.delta || 0)}`));
          for (const tx of txData) {
            const key = String(tx.created_at || '').slice(0, 19);
            const semKey = `${tx.transaction_type || ''}|${tx.spot_id || ''}|${Number(tx.amount || 0)}`;
            if (!existingTs.has(key) && !existingSemantic.has(semKey)) {
              ledger.push({
                id: `tx_${tx.id}`,
                user_id: externalUserId,
                delta: Number(tx.amount || 0),
                balance_after: null,
                reason_code: tx.transaction_type || 'LEGACY_TX',
                note: 'Storico transazioni precedente',
                spot_id: tx.spot_id || null,
                actor: 'SYSTEM',
                created_at: tx.created_at,
              });
            }
          }
          ledger.sort((a, b) => String(b.created_at || '').localeCompare(String(a.created_at || '')));
        }
      } catch (_) {}

      let auditLogs = [];
      try {
        const { data: aData, error: aErr } = await supabase
          .from('user_audit_logs')
          .select('*')
          .eq('user_id', externalUserId)
          .order('created_at', { ascending: false })
          .limit(250);
        if (aErr) schemaReady = false;
        else auditLogs = aData || [];
      } catch (_) {
        schemaReady = false;
      }

      if (Array.isArray(betaFeedbacks)) {
        for (const fb of betaFeedbacks) {
          if (fb.userId === externalUserId) {
            auditLogs.push({
              id: `fb_${fb.id}`,
              user_id: externalUserId,
              event_type: 'BETA_FEEDBACK',
              trigger_source: fb.category || 'APP',
              meta: { message: fb.message, diagnostics: fb.diagnostics },
              created_at: fb.createdAt,
            });
          }
        }
        auditLogs.sort((a, b) => String(b.created_at || '').localeCompare(String(a.created_at || '')));
      }

      const _lvlCfg = typeof getSystemSettings === 'function' ? await getSystemSettings() : {};
      const levelNames = { '1': _lvlCfg.user_level_1_name || 'Beginner', '2': _lvlCfg.user_level_2_name || 'Tester', '3': _lvlCfg.user_level_3_name || 'Pioneer' };
      const cleanUserLevel = [1, 2, 3].includes(Number(user.user_level)) ? Number(user.user_level) : 3;
      return res.json({
        user: { ...user, email: user.email || '', user_level: cleanUserLevel, is_suspended: Boolean(user.is_suspended) },
        levelNames,
        activeSpot: activeSpot || null,
        ledger,
        auditLogs,
        schemaReady,
      });
    } catch (err) {
      return res.status(500).json({ error: 'Errore dettaglio utente', details: err.message });
    }
  });

  app.post('/api/admin/users/:userId/update', requireAdminPin, async (req, res) => {
    try {
      const externalUserId = String(req.params.userId || '').trim();
      if (!externalUserId) return res.status(400).json({ error: 'userId mancante' });
      if (!useSupabase) return res.json({ success: true });

      const { email, phoneNumber, isBetaTester, isSuspended, userLevel } = req.body || {};
      const nowIso = new Date().toISOString();

      const fullPayload = { updated_at: nowIso };
      if (email !== undefined) fullPayload.email = String(email).trim() || null;
      if (phoneNumber !== undefined) fullPayload.phone_number = String(phoneNumber).trim() || null;
      if (isBetaTester !== undefined) fullPayload.is_beta_tester = Boolean(isBetaTester);
      if (isSuspended !== undefined) fullPayload.is_suspended = Boolean(isSuspended);
      if (userLevel !== undefined && [1, 2, 3].includes(Number(userLevel))) {
        fullPayload.user_level = Number(userLevel);
        fullPayload.auto_share_enabled = (Number(userLevel) === 3);
      }

      let schemaWarning = null;
      let { data, error } = await supabase
        .from('users')
        .update(fullPayload)
        .eq('external_user_id', externalUserId)
        .select()
        .maybeSingle();

      if (error) {
        const fallbackPayload = { updated_at: nowIso };
        if (phoneNumber !== undefined) fallbackPayload.phone_number = String(phoneNumber).trim() || null;
        if (isBetaTester !== undefined) fallbackPayload.is_beta_tester = Boolean(isBetaTester);
        const retry = await supabase
          .from('users')
          .update(fallbackPayload)
          .eq('external_user_id', externalUserId)
          .select()
          .maybeSingle();
        if (retry.error) throw retry.error;
        data = retry.data;
        schemaWarning = 'Esegui lo script SQL su Supabase per abilitare le colonne email e is_suspended.';
      }

      if (typeof logAuditEvent === 'function') {
        await logAuditEvent(externalUserId, 'ADMIN_USER_UPDATE', {
          triggerSource: 'ADMIN_BACKOFFICE',
          meta: { email: fullPayload.email, is_beta_tester: fullPayload.is_beta_tester, is_suspended: fullPayload.is_suspended, user_level: fullPayload.user_level },
        });
      }

      return res.json({ success: true, user: data, schemaWarning });
    } catch (err) {
      return res.status(500).json({ error: 'Errore aggiornamento utente', details: err.message });
    }
  });

  app.post('/api/admin/users/:userId/adjust-credits', requireAdminPin, async (req, res) => {
    try {
      const externalUserId = String(req.params.userId || '').trim();
      const delta = Number(req.body?.delta);
      const reasonCode = String(req.body?.reasonCode || 'ADMIN_ADJUSTMENT').trim().toUpperCase();
      const note = String(req.body?.note || '').trim();
      const spotId = req.body?.spotId ? String(req.body.spotId).trim() : null;

      if (!externalUserId) return res.status(400).json({ error: 'userId mancante' });
      if (!Number.isFinite(delta) || delta === 0) {
        return res.status(400).json({ error: 'Inserisci un importo crediti diverso da zero' });
      }
      if (note.length < 3) {
        return res.status(400).json({ error: 'Inserisci una nota/motivazione (min. 3 caratteri)' });
      }
      if (!useSupabase) return res.json({ success: true, newBalance: 50 + delta });

      let { data: user } = await supabase
        .from('users')
        .select('*')
        .eq('external_user_id', externalUserId)
        .maybeSingle();
      if (!user) return res.status(404).json({ error: 'Utente non trovato' });

      const newBalance = Number(user.credits_balance || 0) + Math.trunc(delta);
      const { error: upErr } = await supabase
        .from('users')
        .update({ credits_balance: newBalance, updated_at: new Date().toISOString() })
        .eq('id', user.id);
      if (upErr) throw upErr;

      try {
        await supabase.from('credit_transactions').insert({
          user_id: user.id,
          amount: Math.trunc(delta),
          transaction_type: reasonCode,
          spot_id: spotId,
        });
      } catch (_) {}

      if (typeof logCreditLedger === 'function') {
        await logCreditLedger(externalUserId, Math.trunc(delta), newBalance, reasonCode, {
          note,
          spotId,
          actor: 'ADMIN',
        });
      }
      if (typeof logAuditEvent === 'function') {
        await logAuditEvent(externalUserId, 'ADMIN_CREDIT_ADJUST', {
          triggerSource: 'ADMIN_BACKOFFICE',
          spotId,
          meta: { delta: Math.trunc(delta), newBalance, reasonCode, note },
        });
      }

      return res.json({ success: true, newBalance, delta: Math.trunc(delta) });
    } catch (err) {
      return res.status(500).json({ error: 'Errore rettifica crediti', details: err.message });
    }
  });

  app.delete('/api/admin/users/:userId', requireAdminPin, async (req, res) => {
    try {
      const externalUserId = String(req.params.userId || '').trim();
      if (!externalUserId) return res.status(400).json({ error: 'userId mancante' });
      if (externalUserId.toUpperCase().startsWith('__SYSTEM_ADMIN_')) {
        return res.status(403).json({ error: 'Impossibile eliminare un record di sistema' });
      }
      if (!useSupabase) {
        if (typeof purgeDeletedUserRuntimeState === 'function') purgeDeletedUserRuntimeState(externalUserId, []);
        if (typeof markUserDeleted === 'function') await markUserDeleted(externalUserId);
        return res.json({
          success: true,
          userId: externalUserId,
          deleted: { vehicles: 0, shares: 0, spots: 0, preservedFamilySpots: 0 },
          antiResurrectionEnabled: true,
        });
      }

      const nowIso = new Date().toISOString();
      const { data: userRow } = await supabase
        .from('users')
        .select('*')
        .eq('external_user_id', externalUserId)
        .maybeSingle();

      let ownedVehicleIds = [];
      try {
        const { data: vRows } = await supabase.from('vehicles').select('id').eq('owner_user_id', externalUserId);
        ownedVehicleIds = (vRows || []).map((v) => v.id).filter(Boolean);
      } catch (_) {}
      const ownedSet = new Set(ownedVehicleIds);

      // 1. Pulizia condivisioni P2 (sia come owner sia come guest) con conteggio deduplicato
      const removedShareIds = new Set();
      try {
        const { data: s1 } = await supabase.from('vehicle_shares').delete().eq('owner_user_id', externalUserId).select('id');
        (s1 || []).forEach((r) => r?.id && removedShareIds.add(r.id));
      } catch (_) {}
      try {
        const { data: s2 } = await supabase.from('vehicle_shares').delete().eq('guest_user_id', externalUserId).select('id');
        (s2 || []).forEach((r) => r?.id && removedShareIds.add(r.id));
      } catch (_) {}
      if (ownedVehicleIds.length > 0) {
        try {
          const { data: s3 } = await supabase.from('vehicle_shares').delete().in('vehicle_id', ownedVehicleIds).select('id');
          (s3 || []).forEach((r) => r?.id && removedShareIds.add(r.id));
        } catch (_) {}
      }

      // 2. Protezione stalli condivisi appartenenti ad ALTRI familiari superstiti (evita perdita pin e false penali)
      const touchedSpotIds = new Set();
      const removedSpotIds = new Set();
      let preservedFamilySpots = 0;

      let relatedSpots = [];
      try {
        const { data: spByUser } = await supabase.from('parking_spots').select('*').eq('user_id', externalUserId);
        relatedSpots.push(...(spByUser || []));
      } catch (_) {}
      try {
        const { data: spByRel } = await supabase.from('parking_spots').select('*').eq('releasing_user_id', externalUserId);
        relatedSpots.push(...(spByRel || []));
      } catch (_) {}

      const uniqueRelated = new Map();
      for (const sp of relatedSpots) {
        if (sp && sp.id) uniqueRelated.set(sp.id, sp);
      }

      const foreignVehIds = [...new Set(
        Array.from(uniqueRelated.values())
          .map((sp) => sp.vehicle_id)
          .filter((vid) => vid && !ownedSet.has(vid))
      )];
      const foreignOwnerByVeh = new Map();
      if (foreignVehIds.length > 0) {
        try {
          const { data: fVehs } = await supabase.from('vehicles').select('id, owner_user_id').in('id', foreignVehIds);
          for (const fv of (fVehs || [])) {
            if (fv && fv.id && fv.owner_user_id && fv.owner_user_id !== externalUserId) {
              foreignOwnerByVeh.set(fv.id, fv.owner_user_id);
            }
          }
        } catch (_) {}
      }

      const spotIdsToDelete = [];
      for (const sp of uniqueRelated.values()) {
        touchedSpotIds.add(sp.id);
        const survivingOwner = sp.vehicle_id ? foreignOwnerByVeh.get(sp.vehicle_id) : null;
        if (survivingOwner) {
          // Lo stallo appartiene all'auto di un altro utente attivo: riassegna al proprietario e annulla eventuale LEAVING_SOON dell'eliminato
          const upd = { updated_at: nowIso };
          if (sp.user_id === externalUserId) upd.user_id = survivingOwner;
          const releaseStartedByDeleted =
            sp.releasing_user_id === externalUserId ||
            (sp.user_id === externalUserId && ['LEAVING_SOON', 'RESERVED'].includes(String(sp.status || '').toUpperCase()));
          if (releaseStartedByDeleted) {
            upd.status = 'OCCUPIED';
            upd.available_in_minutes = 0;
            upd.confirmed_at = null;
            upd.verification_deadline = null;
            upd.releasing_user_id = null;
          } else if (sp.releasing_user_id === externalUserId) {
            upd.releasing_user_id = null;
          }
          await supabase.from('parking_spots').update(upd).eq('id', sp.id);
          preservedFamilySpots += 1;
        } else {
          spotIdsToDelete.push(sp.id);
        }
      }

      if (ownedVehicleIds.length > 0) {
        try {
          const { data: pOwned } = await supabase.from('parking_spots').delete().in('vehicle_id', ownedVehicleIds).select('id');
          (pOwned || []).forEach((r) => {
            if (r?.id) {
              removedSpotIds.add(r.id);
              touchedSpotIds.add(r.id);
            }
          });
        } catch (_) {}
      }
      if (spotIdsToDelete.length > 0) {
        try {
          const { data: pDel } = await supabase.from('parking_spots').delete().in('id', spotIdsToDelete).select('id');
          (pDel || []).forEach((r) => r?.id && removedSpotIds.add(r.id));
        } catch (_) {}
      }

      // 3. Eliminazione veicoli di proprietà (sblocco immediato targhe P1)
      let deletedVehicles = 0;
      try {
        const { data: dv } = await supabase.from('vehicles').delete().eq('owner_user_id', externalUserId).select('id');
        deletedVehicles = (dv || []).length;
      } catch (_) {}

      // 4. Pulizia movimenti crediti, audit dell'utente e riga users
      if (userRow && userRow.id != null) {
        try {
          await supabase.from('credit_transactions').delete().eq('user_id', userRow.id);
        } catch (_) {}
      }
      try {
        await supabase.from('user_credit_ledger').delete().eq('user_id', externalUserId);
      } catch (_) {}
      try {
        await supabase.from('user_audit_logs').delete().eq('user_id', externalUserId);
      } catch (_) {}

      const { error: delUserErr } = await supabase
        .from('users')
        .delete()
        .eq('external_user_id', externalUserId);
      if (delUserErr) throw delUserErr;

      // 5. Pulizia mappe runtime e blocco anti-resurrezione
      if (typeof purgeDeletedUserRuntimeState === 'function') {
        purgeDeletedUserRuntimeState(externalUserId, Array.from(touchedSpotIds));
      }
      if (typeof markUserDeleted === 'function') {
        await markUserDeleted(externalUserId);
      }
      if (typeof logAuditEvent === 'function') {
        try {
          await logAuditEvent('__ADMIN_SYSTEM__', 'ADMIN_USER_DELETED', {
            triggerSource: 'ADMIN_BACKOFFICE',
            meta: {
              deletedUserId: externalUserId,
              deletedVehicles,
              deletedShares: removedShareIds.size,
              deletedSpots: removedSpotIds.size,
              preservedFamilySpots,
            },
          });
        } catch (_) {}
      }

      return res.json({
        success: true,
        userId: externalUserId,
        deleted: {
          vehicles: deletedVehicles,
          shares: removedShareIds.size,
          spots: removedSpotIds.size,
          preservedFamilySpots,
        },
        antiResurrectionEnabled: true,
      });
    } catch (err) {
      return res.status(500).json({ error: 'Errore eliminazione profilo utente', details: err.message });
    }
  });
};
