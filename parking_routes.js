const https = require('https');

function fetchBuffer(url, headers = {}) {
  return new Promise((resolve, reject) => {
    const req = https.get(url, { headers, timeout: 6000 }, (res) => {
      if (res.statusCode >= 300 && res.statusCode < 400 && res.headers.location) {
        return resolve(fetchBuffer(res.headers.location, headers));
      }
      if (res.statusCode !== 200) return reject(new Error('HTTP ' + res.statusCode));
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => {
        resolve({ buffer: Buffer.concat(chunks), type: res.headers['content-type'] || 'image/jpeg' });
      });
    });
    req.on('error', reject);
    req.on('timeout', () => { req.destroy(); reject(new Error('timeout')); });
  });
}

const geocodeCache = new Map();

function formatOsmAddressParts(addr, fallbackDisplay) {
  if (addr && typeof addr === 'object') {
    const street = addr.road || addr.pedestrian || addr.residential || addr.living_street ||
      addr.square || addr.footway || addr.path || addr.cycleway || addr.place || addr.neighbourhood || '';
    const house = addr.house_number ? `, ${addr.house_number}` : '';
    const area = addr.suburb || addr.quarter || addr.city_district || '';
    const city = addr.city || addr.town || addr.village || addr.municipality || '';
    const postcode = addr.postcode ? `${addr.postcode} ` : '';
    const cityBlock = (postcode + city).trim();
    const parts = [];
    if (street) parts.push(`${street}${house}`);
    else if (area) parts.push(area);
    if (area && street && !street.toLowerCase().includes(area.toLowerCase())) parts.push(area);
    if (cityBlock) parts.push(cityBlock);
    const joined = parts.filter(Boolean).join(' - ').trim();
    if (joined) return joined;
  }
  if (fallbackDisplay && typeof fallbackDisplay === 'string') {
    const clean = fallbackDisplay.split(',').slice(0, 3).join(',').trim();
    if (clean && !/^\s*-?\d+(\.\d+)?\s*,\s*-?\d+(\.\d+)?\s*$/.test(clean)) return clean;
  }
  return '';
}

async function reverseGeocode(lat, lon) {
  const nLat = Number(lat);
  const nLon = Number(lon);
  if (!Number.isFinite(nLat) || !Number.isFinite(nLon)) return '';
  const cacheKey = `${nLat.toFixed(5)},${nLon.toFixed(5)}`;
  if (geocodeCache.has(cacheKey)) return geocodeCache.get(cacheKey);

  const saveAndReturn = (val) => {
    if (geocodeCache.size > 500) geocodeCache.clear();
    geocodeCache.set(cacheKey, val);
    return val;
  };

  const gKey = process.env.GOOGLE_MAPS_API_KEY;
  if (gKey) {
    try {
      const gUrl = `https://maps.googleapis.com/maps/api/geocode/json?latlng=${nLat},${nLon}&language=it&key=${gKey}`;
      const { buffer } = await fetchBuffer(gUrl, { 'User-Agent': 'ParkNowAdvisor/9.4' });
      const gData = JSON.parse(buffer.toString('utf8'));
      if (gData && Array.isArray(gData.results) && gData.results.length > 0) {
        const best = gData.results.find(r => Array.isArray(r.types) && r.types.includes('street_address')) || gData.results[0];
        if (best && best.formatted_address && !best.formatted_address.includes('+')) {
          const cleanG = best.formatted_address.replace(/,\s*Italia$/i, '').trim();
          if (cleanG) return saveAndReturn(cleanG);
        }
      }
    } catch (_) {}
  }

  try {
    const pUrl = `https://photon.komoot.io/reverse?lat=${nLat}&lon=${nLon}&lang=it`;
    const { buffer } = await fetchBuffer(pUrl, { 'User-Agent': 'ParkNowAdvisor/9.4 (+https://parknow-api.onrender.com)' });
    const pData = JSON.parse(buffer.toString('utf8'));
    const feat = pData && Array.isArray(pData.features) ? pData.features[0] : null;
    const p = feat && feat.properties ? feat.properties : null;
    if (p) {
      const street = p.street || p.name || '';
      const house = p.housenumber ? `, ${p.housenumber}` : '';
      const city = [p.postcode || '', p.city || p.town || p.locality || p.district || ''].filter(Boolean).join(' ').trim();
      const built = [street ? `${street}${house}` : (p.district || ''), city].filter(Boolean).join(' - ').trim();
      if (built) return saveAndReturn(built);
    }
  } catch (_) {}

  try {
    const nUrl = `https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat=${nLat}&lon=${nLon}&zoom=18&addressdetails=1&accept-language=it`;
    const { buffer } = await fetchBuffer(nUrl, {
      'User-Agent': 'ParkNowAdvisor/9.4 (+https://parknow-api.onrender.com)',
      'Accept-Language': 'it-IT,it;q=0.9'
    });
    const nData = JSON.parse(buffer.toString('utf8'));
    const formatted = formatOsmAddressParts(nData && nData.address, nData && nData.display_name);
    if (formatted) return saveAndReturn(formatted);
  } catch (_) {}

  try {
    const bUrl = `https://api.bigdatacloud.net/data/reverse-geocode-client?latitude=${nLat}&longitude=${nLon}&localityLanguage=it`;
    const { buffer } = await fetchBuffer(bUrl, { 'User-Agent': 'ParkNowAdvisor/9.4' });
    const bData = JSON.parse(buffer.toString('utf8'));
    if (bData) {
      const loc = [bData.locality || '', bData.city || bData.principalSubdivision || '']
        .filter((v, i, a) => v && a.indexOf(v) === i)
        .join(' - ')
        .trim();
      if (loc) return saveAndReturn(loc);
    }
  } catch (_) {}

  return '';
}

function computeWait(spot) {
  if (!spot || spot.status === 'FREE') return { isFreeNow: true, rem: 0 };
  if (spot.status === 'LEAVING_SOON' && (spot.available_in_minutes == null || Number(spot.available_in_minutes) <= 0)) {
    return { isFreeNow: false, rem: null };
  }
  const baseMin = Math.max(1, Number(spot.available_in_minutes || 1));
  return { isFreeNow: false, rem: baseMin };
}

module.exports = function registerParkingRoutes(app, { useSupabase, supabase, db, getSystemSettings }) {
  async function findUser(uid) {
    if (!uid) return null;
    if (useSupabase) {
      for (const col of ['external_user_id', 'id', 'user_id']) {
        const r = await supabase.from('users').select('*').eq(col, uid).maybeSingle();
        if (r.data) return { row: r.data, keyCol: col };
      }
      return null;
    }
    try {
      const row = db.prepare('SELECT * FROM users WHERE external_user_id = ? OR id = ?').get(uid, uid);
      return row ? { row, keyCol: 'id' } : null;
    } catch (_) { return null; }
  }

  app.post('/api/parking/reserve', async (req, res) => {
    try {
      const { userId, spotId } = req.body || {};
      if (!userId || !spotId) return res.status(400).json({ error: 'Dati mancanti' });

      const spot = useSupabase
        ? (await supabase.from('parking_spots').select('*').eq('id', spotId).maybeSingle()).data
        : db.prepare('SELECT * FROM parking_spots WHERE id = ?').get(spotId);

      if (!spot) return res.status(404).json({ error: 'Stallo non trovato' });
      const wasFreeBeforeReserve = spot.status === 'FREE';
      const vm = app.locals.vehiclesManager;
      const isSameFamilyVehicle = Boolean(spot.vehicle_id && vm && (await vm.userOwnsOrSharesVehicle(userId, spot.vehicle_id)));
      const isSelfOrFamilyBooking = String(spot.user_id) === String(userId) || isSameFamilyVehicle;
      if (app.locals.adminConfig) {
        const cfg = await app.locals.adminConfig.getFullConfig();
        if (Number(cfg.params.self_booking_block_enabled) === 1 && isSelfOrFamilyBooking) {
          return res.status(400).json({ error: 'Non puoi prenotare il tuo stesso stallo o un veicolo condiviso con te' });
        }
        const geo = await app.locals.adminConfig.isPointAllowed(Number(spot.latitude), Number(spot.longitude));
        if (!geo.allowed) {
          return res.status(403).json({ error: 'Servizio non ancora attivo in questa zona' });
        }
      }
      const pendingMap = app.locals.pendingCountdownReleases;
      if (pendingMap && pendingMap.has(String(spot.id))) {
        const pInfo = pendingMap.get(String(spot.id));
        if (pInfo && pInfo.expiresAtMs > Date.now()) {
          return res.status(409).json({ error: 'Stallo in fase di liberazione: attendi la P verde lampeggiante.', notBookableYet: true });
        }
        pendingMap.delete(String(spot.id));
      }
      if (spot.status !== 'FREE' && spot.status !== 'LEAVING_SOON') {
        return res.status(409).json({ error: 'Stallo non più disponibile' });
      }

      const settings = await getSystemSettings();
      if (spot.status === 'LEAVING_SOON' && (spot.available_in_minutes == null || Number(spot.available_in_minutes) <= 0)) {
        const sosEst = typeof app.locals.getActiveSosEstimate === 'function' ? app.locals.getActiveSosEstimate(spot.id) : null;
        const msg = sosEst
          ? `In aggiornamento: l'utente stima libero in ${sosEst.estimateMinutes} minuti`
          : (spot.confirmed_at
              ? (settings.sched_pin_soon_msg || 'Il parcheggio sarà liberato a breve')
              : (settings.sched_pin_unconfirmed_msg || 'Aggiornamento: rilascio parcheggio non confermato'));
        return res.status(409).json({ error: msg, notBookableYet: true });
      }
      const fee = Math.max(0, Math.trunc(Number(settings.fee_search ?? settings.search_fee ?? 5)));
      const foundUser = await findUser(userId);
      const user = foundUser ? foundUser.row : null;
      const isBetaUser = Boolean(user && user.is_beta_tester);
      const effFee = isBetaUser ? 0 : fee;
      const curBal = user ? Number(user.credits_balance ?? user.credits ?? 50) : 50;
      if (curBal < effFee) return res.status(400).json({ error: 'Crediti insufficienti' });
      const newBalance = curBal - effFee;

      if (useSupabase) {
        if (user && effFee > 0) {
          const balCol = 'credits_balance' in user ? 'credits_balance' : 'credits';
          const kCol = foundUser.keyCol;
          await supabase.from('users').update({ [balCol]: newBalance }).eq(kCol, user[kCol]);
          try {
            await supabase.from('credit_transactions').insert({
              user_id: user.id,
              amount: -effFee,
              transaction_type: 'BOOKING_FEE',
              spot_id: spot.id,
            });
          } catch (_) {}
          try {
            await supabase.from('user_credit_ledger').insert({
              user_id: String(user.external_user_id || userId),
              delta: -effFee,
              balance_after: newBalance,
              reason_code: 'BOOKING_FEE',
              note: 'Costo prenotazione parcheggio',
              spot_id: spot.id,
              actor: 'SYSTEM',
            });
          } catch (_) {}
        }
        await supabase.from('parking_spots')
          .update({ status: 'RESERVED', updated_at: new Date().toISOString() })
          .eq('id', spotId);
      } else {
        db.prepare("UPDATE parking_spots SET status = 'RESERVED', updated_at = CURRENT_TIMESTAMP WHERE id = ?")
          .run(spotId);
      }

      let vehRow = null;
      if (useSupabase && spot.vehicle_id) {
        try {
          const { data: vRows } = await supabase.from('vehicles').select('*').eq('id', spot.vehicle_id).limit(1);
          vehRow = vRows && vRows[0];
        } catch (_) {}
      }
      const foundOwner = await findUser(spot.user_id);
      const owner = foundOwner ? foundOwner.row : null;

      // Traccia eventuale auto-prenotazione (se blocco disabilitato in test) per non premiarla al rilascio
      if (isSelfOrFamilyBooking) {
        if (!app.locals.selfBookedSpots) app.locals.selfBookedSpots = new Set();
        app.locals.selfBookedSpots.add(String(spot.id));
      }

      // Accredito immediato premio prenotazione solo se lo stallo è già FREE (se LEAVING_SOON matura al rilascio effettivo)
      const bookingReward = Math.max(0, Math.trunc(Number(settings.reward_booking ?? 10)));
      if (useSupabase && wasFreeBeforeReserve && owner && bookingReward > 0 && !isSelfOrFamilyBooking) {
        try {
          const { data: alreadyRewarded } = await supabase
            .from('credit_transactions')
            .select('id')
            .eq('spot_id', spot.id)
            .eq('transaction_type', 'REWARD_BOOKING')
            .limit(1);
          if (!alreadyRewarded || alreadyRewarded.length === 0) {
            const ownerBalCol = 'credits_balance' in owner ? 'credits_balance' : 'credits';
            const ownerNewBal = Math.trunc(Number(owner[ownerBalCol] ?? 0) + bookingReward);
            await supabase
              .from('users')
              .update({ [ownerBalCol]: ownerNewBal, updated_at: new Date().toISOString() })
              .eq(foundOwner.keyCol, owner[foundOwner.keyCol]);
            await supabase.from('credit_transactions').insert({
              user_id: owner.id,
              amount: bookingReward,
              transaction_type: 'REWARD_BOOKING',
              spot_id: spot.id,
            });
            try {
              await supabase.from('user_credit_ledger').insert({
                user_id: String(owner.external_user_id || spot.user_id),
                delta: bookingReward,
                balance_after: ownerNewBal,
                reason_code: 'REWARD_BOOKING',
                note: 'Premio prenotazione stallo da altro utente',
                spot_id: spot.id,
                actor: 'SYSTEM',
              });
            } catch (_) {}
          }
        } catch (rewErr) {
          console.error('Errore accredito reward_booking:', rewErr);
        }
      }
      const visRaw = String(vehRow?.plate_visible || owner?.car_plate_visible || owner?.license_plate || owner?.plate || '')
        .replace(/\*/g, '')
        .replace(/\s+/g, '');
      const { isFreeNow, rem } = computeWait(spot);
      const address = await reverseGeocode(spot.latitude, spot.longitude);

      res.json({
        success: true,
        newBalance,
        spot: {
          id: spot.id,
          latitude: Number(spot.latitude),
          longitude: Number(spot.longitude),
          isFreeNow,
          availableInMinutes: rem,
          address,
          ownerCar: {
            brand: String(vehRow?.brand || owner?.car_brand || owner?.brand || ''),
            model: String(vehRow?.model || owner?.car_model || owner?.model || ''),
            color: String(vehRow?.color || owner?.car_color || owner?.color || ''),
            plateVisible: visRaw.length >= 2 ? visRaw.slice(-2) : visRaw,
          },
        },
      });
    } catch (err) {
      console.error('Errore /api/parking/reserve:', err);
      res.status(500).json({ error: 'Errore interno prenotazione' });
    }
  });

  app.get('/api/parking/reverse-geocode', async (req, res) => {
    try {
      const lat = Number(req.query.lat);
      const lon = Number(req.query.lon);
      if (!Number.isFinite(lat) || !Number.isFinite(lon)) return res.status(400).json({ address: '' });
      const address = await reverseGeocode(lat, lon);
      res.json({ address: address || '' });
    } catch (_) {
      res.json({ address: '' });
    }
  });

  app.get('/api/parking/spot/:spotId', async (req, res) => {
    try {
      const { spotId } = req.params;
      const spot = useSupabase
        ? (await supabase.from('parking_spots').select('*').eq('id', spotId).maybeSingle()).data
        : db.prepare('SELECT * FROM parking_spots WHERE id = ?').get(spotId);
      if (!spot) return res.json({ isFreeNow: false, isCancelled: true, availableInMinutes: 0 });
      const { isFreeNow, rem } = computeWait(spot);
      res.json({ isFreeNow, isCancelled: spot.status === 'CANCELLED' || spot.status === 'OCCUPIED', availableInMinutes: rem });
    } catch (_) {
      res.status(500).json({ error: 'Errore stato stallo' });
    }
  });

  app.get('/api/parking/streetview', async (req, res) => {
    const lat = Number(req.query.lat);
    const lon = Number(req.query.lon);
    if (!Number.isFinite(lat) || !Number.isFinite(lon)) return res.status(400).end();

    const key = process.env.GOOGLE_MAPS_API_KEY;
    if (key) {
      try {
        const gUrl = `https://maps.googleapis.com/maps/api/streetview?size=640x360&location=${lat},${lon}&fov=90&pitch=0&source=outdoor&key=${key}`;
        const { buffer, type } = await fetchBuffer(gUrl);
        res.set('Content-Type', type);
        return res.send(buffer);
      } catch (_) {}
    }

    try {
      const dLat = 0.00055;
      const dLon = 0.00095 / Math.max(0.2, Math.cos((lat * Math.PI) / 180));
      const bbox = `${lon - dLon},${lat - dLat},${lon + dLon},${lat + dLat}`;
      const arcUrl = `https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/export?bbox=${bbox}&bboxSR=4326&imageSR=4326&size=640,360&format=jpg&f=image`;
      const { buffer, type } = await fetchBuffer(arcUrl, { 'User-Agent': 'ParkNowApp/1.0' });
      if (type.startsWith('image/')) {
        res.set('Content-Type', type);
        return res.send(buffer);
      }
    } catch (_) {}

    try {
      const z = 18;
      const n = Math.pow(2, z);
      const x = Math.floor(((lon + 180) / 360) * n);
      const rad = (lat * Math.PI) / 180;
      const y = Math.floor(((1 - Math.log(Math.tan(rad) + 1 / Math.cos(rad)) / Math.PI) / 2) * n);
      const tileUrl = `https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/${z}/${y}/${x}`;
      const { buffer, type } = await fetchBuffer(tileUrl, { 'User-Agent': 'ParkNowApp/1.0' });
      res.set('Content-Type', type);
      return res.send(buffer);
    } catch (_) {
      return res.status(404).end();
    }
  });
};
