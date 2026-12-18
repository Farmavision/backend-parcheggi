const crypto = require('crypto');

const OTP_TTL_MS = 10 * 60 * 1000;
const RESEND_COOLDOWN_MS = 45 * 1000;
const MAX_ATTEMPTS = 5;
const IP_WINDOW_MS = 15 * 60 * 1000;
const IP_MAX_REQUESTS = 8;

function normalizeEmail(raw) {
  return String(raw || '').trim().toLowerCase();
}

function isValidEmail(email) {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email);
}

function hashOtp(code) {
  return crypto.createHash('sha256').update(String(code)).digest('hex');
}

function safeEqualHex(aHex, bHex) {
  const a = Buffer.from(String(aHex || ''), 'utf8');
  const b = Buffer.from(String(bHex || ''), 'utf8');
  if (a.length !== b.length) return false;
  return crypto.timingSafeEqual(a, b);
}

function escapeIlike(str) {
  return String(str || '').replace(/[\\%_]/g, (ch) => '\\' + ch);
}

function maskEmail(email) {
  const clean = String(email || '').trim();
  const at = clean.indexOf('@');
  if (at <= 1) return '***';
  const local = clean.slice(0, at);
  const domain = clean.slice(at + 1);
  const visible = local.length <= 2 ? local[0] : local.slice(0, 2);
  return `${visible}***@${domain}`;
}

function extractClientIp(req) {
  const xff = String(req.headers['x-forwarded-for'] || '').split(',')[0].trim();
  return (xff || req.ip || 'unknown').slice(0, 64);
}

async function sendOtpEmail({ toEmail, code, userId, purpose }) {
  const isBind = purpose === 'BIND_EMAIL';
  const subject = isBind
    ? 'ParkNow! - Conferma la tua email'
    : 'ParkNow! - Codice di recupero account';
  const heading = isBind ? 'Conferma Email ParkNow!' : 'Recupero Account ParkNow!';
  const introText = isBind
    ? `hai richiesto di associare e verificare questa email per il tuo account ParkNow! (ID: ${userId}).`
    : `hai richiesto il recupero del tuo account ParkNow! (ID: ${userId}).`;
  const introHtml = isBind
    ? `Hai richiesto di verificare questa email per il tuo account <strong>${userId}</strong>.`
    : `Hai richiesto di collegare il tuo account <strong>${userId}</strong> a questo dispositivo.`;

  const textBody =
    `Ciao,\n\n` +
    `${introText}\n\n` +
    `Il tuo codice di verifica è: ${code}\n\n` +
    `Il codice scade tra 10 minuti. Se non hai fatto tu questa richiesta, ignora questa email.\n\n` +
    `Team ParkNow!`;

  const htmlBody =
    `<div style="font-family:system-ui,-apple-system,sans-serif;max-width:480px;margin:0 auto;padding:20px;border:1px solid #e2e8f0;border-radius:12px;">` +
    `<h2 style="color:#1e3a8a;margin-top:0;">${heading}</h2>` +
    `<p>${introHtml}</p>` +
    `<div style="background:#eef2ff;border-radius:10px;padding:16px;text-align:center;margin:20px 0;">` +
    `<span style="font-size:30px;letter-spacing:6px;font-weight:800;color:#1e3a8a;">${code}</span>` +
    `</div>` +
    `<p style="font-size:13px;color:#475569;">Il codice scade tra 10 minuti. Se non hai fatto tu questa richiesta, ignora questa email.</p>` +
    `</div>`;

  const brevoKey = String(process.env.BREVO_API_KEY || '').trim();
  if (brevoKey) {
    const fromEmail = String(process.env.MAIL_FROM_EMAIL || process.env.MAIL_FROM || '').trim();
    if (!fromEmail) throw new Error('Configura MAIL_FROM_EMAIL su Render per inviare email con Brevo.');
    const fromName = String(process.env.MAIL_FROM_NAME || 'ParkNow!').trim();
    const resp = await fetch('https://api.brevo.com/v3/smtp/email', {
      method: 'POST',
      headers: { 'api-key': brevoKey, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        sender: { name: fromName, email: fromEmail },
        to: [{ email: toEmail }],
        subject,
        textContent: textBody,
        htmlContent: htmlBody,
      }),
    });
    if (!resp.ok) {
      const errTxt = await resp.text().catch(() => '');
      throw new Error(`Errore invio email Brevo (${resp.status}): ${errTxt.slice(0, 160)}`);
    }
    return { provider: 'brevo' };
  }

  const resendKey = String(process.env.RESEND_API_KEY || '').trim();
  if (resendKey) {
    const fromAddr = String(process.env.MAIL_FROM || 'ParkNow! <onboarding@resend.dev>').trim();
    const resp = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: { Authorization: `Bearer ${resendKey}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ from: fromAddr, to: [toEmail], subject, text: textBody, html: htmlBody }),
    });
    if (!resp.ok) {
      const errTxt = await resp.text().catch(() => '');
      if (resp.status === 403 && fromAddr.includes('onboarding@resend.dev')) {
        throw new Error('Resend in modalità sandbox invia solo al proprietario della chiave: verifica un dominio su Resend oppure usa BREVO_API_KEY / MAIL_WEBHOOK_URL.');
      }
      throw new Error(`Errore invio email Resend (${resp.status}): ${errTxt.slice(0, 160)}`);
    }
    return { provider: 'resend' };
  }

  const webhookUrl = String(process.env.MAIL_WEBHOOK_URL || '').trim();
  if (webhookUrl) {
    const secret = String(process.env.MAIL_WEBHOOK_SECRET || '').trim();
    const resp = await fetch(webhookUrl, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ secret, to: toEmail, subject, text: textBody, html: htmlBody, userId, purpose }),
    });
    if (!resp.ok) {
      throw new Error(`Errore webhook email (${resp.status}).`);
    }
    return { provider: 'webhook' };
  }

  return { provider: null };
}

module.exports = function registerAccountRecoveryRoutes(app, deps) {
  const { useSupabase, supabase, logAuditEvent } = deps;

  function maybePurgeOldOtps() {
    if (!useSupabase || !supabase || Math.random() > 0.05) return;
    const cutoffIso = new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString();
    supabase.from('email_otps').delete().lt('expires_at', cutoffIso).then(() => {}).catch(() => {});
  }

  async function checkIpRateLimit(ip) {
    if (!useSupabase || !supabase) return true;
    const sinceIso = new Date(Date.now() - IP_WINDOW_MS).toISOString();
    const { count, error } = await supabase
      .from('email_otps')
      .select('id', { count: 'exact', head: true })
      .eq('request_ip', ip)
      .gte('created_at', sinceIso);
    if (error) return true;
    return (count || 0) < IP_MAX_REQUESTS;
  }

  async function getResendWaitSec({ purpose, targetUserId, emailNorm }) {
    if (!useSupabase || !supabase) return 0;
    const { data: rows } = await supabase
      .from('email_otps')
      .select('created_at')
      .eq('purpose', purpose)
      .eq('target_user_id', targetUserId)
      .order('created_at', { ascending: false })
      .limit(1);
    let latestMs = rows && rows[0] ? new Date(rows[0].created_at).getTime() : 0;

    if (emailNorm) {
      const { data: mailRows } = await supabase
        .from('email_otps')
        .select('created_at')
        .eq('purpose', purpose)
        .eq('email_norm', emailNorm)
        .order('created_at', { ascending: false })
        .limit(1);
      const mailMs = mailRows && mailRows[0] ? new Date(mailRows[0].created_at).getTime() : 0;
      if (mailMs > latestMs) latestMs = mailMs;
    }

    const elapsed = Date.now() - latestMs;
    if (latestMs > 0 && elapsed < RESEND_COOLDOWN_MS) {
      return Math.ceil((RESEND_COOLDOWN_MS - elapsed) / 1000);
    }
    return 0;
  }

  async function storeOtpInDb({ purpose, targetUserId, emailNorm, codeHash, requestIp }) {
    const nowIso = new Date().toISOString();
    const expiresIso = new Date(Date.now() + OTP_TTL_MS).toISOString();
    await supabase
      .from('email_otps')
      .update({ consumed_at: nowIso })
      .eq('purpose', purpose)
      .eq('target_user_id', targetUserId)
      .is('consumed_at', null);

    const { error } = await supabase.from('email_otps').insert({
      purpose,
      target_user_id: targetUserId,
      email_norm: emailNorm,
      code_hash: codeHash,
      attempts: 0,
      max_attempts: MAX_ATTEMPTS,
      request_ip: requestIp,
      expires_at: expiresIso,
    });
    if (error) throw new Error('Errore salvataggio codice OTP.');
    maybePurgeOldOtps();
  }

  async function verifyAndConsumeOtp({ purpose, targetUserId, emailNorm, code }) {
    let q = supabase
      .from('email_otps')
      .select('id, target_user_id, email_norm, code_hash, attempts, max_attempts, expires_at')
      .eq('purpose', purpose)
      .eq('target_user_id', targetUserId)
      .is('consumed_at', null)
      .order('created_at', { ascending: false })
      .limit(1);
    if (emailNorm) q = q.eq('email_norm', emailNorm);

    const { data: rows, error } = await q;
    if (error) return { ok: false, status: 500, error: 'Errore verifica OTP.' };
    const rec = rows && rows[0];
    if (!rec) {
      return { ok: false, status: 400, error: 'Nessun codice attivo o codice già usato. Richiedine uno nuovo.' };
    }

    const nowIso = new Date().toISOString();
    if (Date.now() > new Date(rec.expires_at).getTime()) {
      await supabase.from('email_otps').update({ consumed_at: nowIso }).eq('id', rec.id);
      return { ok: false, status: 400, error: 'Codice scaduto. Richiedi un nuovo codice.' };
    }

    const maxAtt = Number(rec.max_attempts || MAX_ATTEMPTS);
    const curAtt = Number(rec.attempts || 0);
    if (curAtt >= maxAtt) {
      await supabase.from('email_otps').update({ consumed_at: nowIso }).eq('id', rec.id);
      return { ok: false, status: 429, error: 'Troppi tentativi errati. Richiedi un nuovo codice.' };
    }

    if (!safeEqualHex(rec.code_hash, hashOtp(code))) {
      const nextAtt = curAtt + 1;
      const upd = nextAtt >= maxAtt ? { attempts: nextAtt, consumed_at: nowIso } : { attempts: nextAtt };
      await supabase.from('email_otps').update(upd).eq('id', rec.id);
      return {
        ok: false,
        status: nextAtt >= maxAtt ? 429 : 400,
        error: nextAtt >= maxAtt
          ? 'Troppi tentativi errati. Richiedi un nuovo codice.'
          : `Codice errato. Tentativi rimasti: ${Math.max(0, maxAtt - nextAtt)}.`,
      };
    }

    const { data: consumed, error: consErr } = await supabase
      .from('email_otps')
      .update({ consumed_at: nowIso })
      .eq('id', rec.id)
      .is('consumed_at', null)
      .select('id')
      .maybeSingle();

    if (consErr || !consumed) {
      return { ok: false, status: 400, error: 'Codice già utilizzato. Richiedine uno nuovo.' };
    }

    return { ok: true, rec };
  }

  async function findUserByIdentifier(rawIdentifier) {
    if (!useSupabase || !supabase) return null;
    const clean = String(rawIdentifier || '').trim();
    if (clean.length < 3 || clean.length > 120) return null;
    if (/[%*\\]/.test(clean) || clean.toUpperCase().startsWith('__SYSTEM_ADMIN_')) return null;

    if (clean.includes('@')) {
      const cleanLower = normalizeEmail(clean);
      if (!isValidEmail(cleanLower)) return null;

      let { data } = await supabase
        .from('users')
        .select('id, external_user_id, email, email_verified, car_plate_encrypted')
        .eq('email', cleanLower)
        .limit(10);

      if (!data || data.length === 0) {
        const fb = await supabase
          .from('users')
          .select('id, external_user_id, email, email_verified, car_plate_encrypted')
          .ilike('email', escapeIlike(cleanLower))
          .limit(10);
        data = fb.data || [];
      }

      const exactMatches = (data || []).filter(
        (u) =>
          u.external_user_id &&
          !String(u.external_user_id).startsWith('__SYSTEM_ADMIN_') &&
          normalizeEmail(u.email) === cleanLower
      );
      if (exactMatches.length === 0) return null;

      exactMatches.sort((a, b) => {
        const aVer = a.email_verified ? 0 : 1;
        const bVer = b.email_verified ? 0 : 1;
        if (aVer !== bVer) return aVer - bVer;
        const aHasCar = a.car_plate_encrypted ? 0 : 1;
        const bHasCar = b.car_plate_encrypted ? 0 : 1;
        if (aHasCar !== bHasCar) return aHasCar - bHasCar;
        return (Number(a.id) || 0) - (Number(b.id) || 0);
      });
      return exactMatches[0];
    }

    if (!/^[A-Za-z0-9_-]{3,40}$/.test(clean)) return null;
    const upper = clean.toUpperCase();
    let { data } = await supabase
      .from('users')
      .select('id, external_user_id, email, email_verified')
      .in('external_user_id', upper === clean ? [clean] : [clean, upper])
      .limit(5);

    if (!data || data.length === 0) {
      const fb = await supabase
        .from('users')
        .select('id, external_user_id, email, email_verified')
        .ilike('external_user_id', escapeIlike(clean))
        .limit(5);
      data = fb.data || [];
    }

    return (data || []).find(
      (u) =>
        u.external_user_id &&
        !String(u.external_user_id).startsWith('__SYSTEM_ADMIN_') &&
        String(u.external_user_id).trim().toLowerCase() === clean.toLowerCase()
    ) || null;
  }

  async function findOtherVerifiedOwner(emailNorm, excludeUserId) {
    const { data } = await supabase
      .from('users')
      .select('external_user_id, email, email_verified')
      .eq('email', emailNorm)
      .eq('email_verified', true)
      .neq('external_user_id', excludeUserId)
      .limit(3);
    return (data || []).find(
      (u) => u.external_user_id && !String(u.external_user_id).startsWith('__SYSTEM_ADMIN_')
    ) || null;
  }

  async function discardTempUserIfStrictlyVirgin(discardUserId, recoveredUserId) {
    if (!useSupabase || !supabase) return false;
    const tempId = String(discardUserId || '').trim();
    if (!/^PN-[A-Z0-9]{4}-[A-Z0-9]{4}$/i.test(tempId)) return false;
    if (tempId.toUpperCase() === String(recoveredUserId || '').trim().toUpperCase()) return false;

    const { data: uRow, error: uErr } = await supabase
      .from('users')
      .select('id, external_user_id, email, email_verified, phone_number, car_plate_encrypted')
      .eq('external_user_id', tempId)
      .maybeSingle();
    if (uErr || !uRow) return false;

    const hasProfileData =
      Boolean(uRow.email_verified) ||
      Boolean(String(uRow.email || '').trim()) ||
      Boolean(String(uRow.phone_number || '').trim()) ||
      Boolean(String(uRow.car_plate_encrypted || '').trim());
    if (hasProfileData) return false;

    const checks = await Promise.all([
      supabase.from('vehicles').select('id', { count: 'exact', head: true }).eq('owner_user_id', tempId),
      supabase.from('vehicle_shares').select('id', { count: 'exact', head: true }).eq('owner_user_id', tempId),
      supabase.from('vehicle_shares').select('id', { count: 'exact', head: true }).eq('guest_user_id', tempId),
      supabase.from('parking_spots').select('id', { count: 'exact', head: true }).eq('user_id', tempId),
      supabase.from('parking_spots').select('id', { count: 'exact', head: true }).eq('releasing_user_id', tempId),
    ]);
    for (const c of checks) {
      if (c.error || (c.count || 0) > 0) return false;
    }

    const { error: delErr } = await supabase.from('users').delete().eq('external_user_id', tempId);
    if (delErr) return false;

    if (typeof logAuditEvent === 'function') {
      await logAuditEvent(recoveredUserId, 'ACCOUNT_RECOVERY_TEMP_DISCARDED', {
        meta: { discardedUserId: tempId },
      });
    }
    return true;
  }

  // ---------------------------------------------------------------------------
  // 1) ASSOCIAZIONE & VERIFICA EMAIL NEL PROFILO (BIND_EMAIL)
  // ---------------------------------------------------------------------------
  app.post('/api/auth/email/bind/request', async (req, res) => {
    try {
      if (!useSupabase || !supabase) {
        return res.status(503).json({ error: 'Database non disponibile.' });
      }
      const ip = extractClientIp(req);
      if (!(await checkIpRateLimit(ip))) {
        return res.status(429).json({ error: 'Troppe richieste ravvicinate. Riprova tra qualche minuto.' });
      }

      const userId = String(req.body?.userId || '').trim();
      const emailNorm = normalizeEmail(req.body?.email);
      if (!userId || userId.toUpperCase().startsWith('__SYSTEM_ADMIN_')) {
        return res.status(400).json({ error: 'ID utente non valido.' });
      }
      if (!isValidEmail(emailNorm)) {
        return res.status(400).json({ error: 'Inserisci un indirizzo email valido.' });
      }

      const otherVerified = await findOtherVerifiedOwner(emailNorm, userId);
      if (otherVerified) {
        return res.status(409).json({
          code: 'EMAIL_ALREADY_IN_USE_RECOVERY',
          error: "Questa email è già verificata su un altro account ParkNow!. Usa 'Recupera un account esistente' per collegare questo dispositivo.",
        });
      }

      const waitSec = await getResendWaitSec({ purpose: 'BIND_EMAIL', targetUserId: userId, emailNorm });
      if (waitSec > 0) {
        return res.status(429).json({ error: `Attendi ancora ${waitSec} secondi prima di richiedere un nuovo codice.` });
      }

      const code = String(crypto.randomInt(100000, 1000000));
      const sendRes = await sendOtpEmail({ toEmail: emailNorm, code, userId, purpose: 'BIND_EMAIL' });
      if (!sendRes.provider) {
        return res.status(503).json({
          error: 'Invio email non ancora configurato su Render (imposta BREVO_API_KEY + MAIL_FROM_EMAIL).',
        });
      }

      await storeOtpInDb({
        purpose: 'BIND_EMAIL',
        targetUserId: userId,
        emailNorm,
        codeHash: hashOtp(code),
        requestIp: ip,
      });

      if (typeof logAuditEvent === 'function') {
        await logAuditEvent(userId, 'ACCOUNT_EMAIL_BIND_OTP_SENT', {
          meta: { provider: sendRes.provider, maskedEmail: maskEmail(emailNorm) },
        });
      }

      res.json({
        success: true,
        maskedEmail: maskEmail(emailNorm),
        expiresInSec: Math.round(OTP_TTL_MS / 1000),
      });
    } catch (err) {
      res.status(500).json({ error: err.message || 'Errore invio codice di verifica email.' });
    }
  });

  app.post('/api/auth/email/bind/verify', async (req, res) => {
    try {
      if (!useSupabase || !supabase) {
        return res.status(503).json({ error: 'Database non disponibile.' });
      }
      const userId = String(req.body?.userId || '').trim();
      const emailNorm = normalizeEmail(req.body?.email);
      const code = String(req.body?.code || '').trim();
      if (!userId || !isValidEmail(emailNorm) || !/^\d{6}$/.test(code)) {
        return res.status(400).json({ error: 'Inserisci una email valida e il codice numerico di 6 cifre.' });
      }

      const otherVerified = await findOtherVerifiedOwner(emailNorm, userId);
      if (otherVerified) {
        return res.status(409).json({
          code: 'EMAIL_ALREADY_IN_USE_RECOVERY',
          error: "Questa email è già verificata su un altro account ParkNow!. Usa 'Recupera un account esistente'.",
        });
      }

      const check = await verifyAndConsumeOtp({ purpose: 'BIND_EMAIL', targetUserId: userId, emailNorm, code });
      if (!check.ok) {
        return res.status(check.status).json({ error: check.error });
      }

      const nowIso = new Date().toISOString();
      const { error: upErr } = await supabase
        .from('users')
        .upsert(
          {
            external_user_id: userId,
            email: emailNorm,
            email_verified: true,
            email_verified_at: nowIso,
            updated_at: nowIso,
          },
          { onConflict: 'external_user_id' }
        );

      if (upErr) {
        if (upErr.code === '23505') {
          return res.status(409).json({
            code: 'EMAIL_ALREADY_IN_USE_RECOVERY',
            error: "Questa email è già verificata su un altro account ParkNow!.",
          });
        }
        throw upErr;
      }

      if (typeof logAuditEvent === 'function') {
        await logAuditEvent(userId, 'ACCOUNT_EMAIL_VERIFIED', {
          meta: { maskedEmail: maskEmail(emailNorm) },
        });
      }

      res.json({ success: true, userId, email: emailNorm, emailVerified: true });
    } catch (err) {
      res.status(500).json({ error: 'Errore verifica email.' });
    }
  });

  // ---------------------------------------------------------------------------
  // 2) RECUPERO ACCOUNT ESISTENTE SU NUOVA INSTALLAZIONE (RECOVERY)
  // ---------------------------------------------------------------------------
  app.post('/api/auth/recovery/request', async (req, res) => {
    try {
      if (!useSupabase || !supabase) {
        return res.status(503).json({ error: 'Database non disponibile.' });
      }
      const ip = extractClientIp(req);
      if (!(await checkIpRateLimit(ip))) {
        return res.status(429).json({ error: 'Troppe richieste ravvicinate. Riprova tra qualche minuto.' });
      }
      const identifier = String(req.body?.identifier || '').trim();
      if (identifier.length < 3) {
        return res.status(400).json({ error: 'Inserisci il tuo ID utente oppure la tua email registrata.' });
      }
      const user = await findUserByIdentifier(identifier);
      if (!user || !user.external_user_id) {
        return res.status(404).json({ error: "Account non trovato. Controlla l'ID utente o l'email inserita." });
      }
      const emailNorm = normalizeEmail(user.email);
      if (!isValidEmail(emailNorm)) {
        return res.status(400).json({
          error: 'Questo account non ha un indirizzo email salvato nel profilo: impossibile inviare il codice.',
        });
      }

      const waitSec = await getResendWaitSec({ purpose: 'RECOVERY', targetUserId: user.external_user_id, emailNorm });
      if (waitSec > 0) {
        return res.status(429).json({ error: `Attendi ancora ${waitSec} secondi prima di richiedere un nuovo codice.` });
      }

      const code = String(crypto.randomInt(100000, 1000000));
      const sendRes = await sendOtpEmail({
        toEmail: emailNorm,
        code,
        userId: user.external_user_id,
        purpose: 'RECOVERY',
      });
      if (!sendRes.provider) {
        return res.status(503).json({
          error: 'Invio email non ancora configurato su Render (imposta BREVO_API_KEY + MAIL_FROM_EMAIL).',
        });
      }

      await storeOtpInDb({
        purpose: 'RECOVERY',
        targetUserId: user.external_user_id,
        emailNorm,
        codeHash: hashOtp(code),
        requestIp: ip,
      });

      if (typeof logAuditEvent === 'function') {
        await logAuditEvent(user.external_user_id, 'ACCOUNT_RECOVERY_OTP_SENT', {
          meta: { provider: sendRes.provider, maskedEmail: maskEmail(emailNorm) },
        });
      }

      res.json({
        success: true,
        maskedEmail: maskEmail(emailNorm),
        expiresInSec: Math.round(OTP_TTL_MS / 1000),
      });
    } catch (err) {
      res.status(500).json({ error: err.message || "Errore durante l'invio del codice di recupero." });
    }
  });

  app.post('/api/auth/recovery/verify', async (req, res) => {
    try {
      if (!useSupabase || !supabase) {
        return res.status(503).json({ error: 'Database non disponibile.' });
      }
      const identifier = String(req.body?.identifier || '').trim();
      const code = String(req.body?.code || '').trim();
      const discardUserId = String(req.body?.discardUserId || '').trim();
      if (!identifier || !/^\d{6}$/.test(code)) {
        return res.status(400).json({ error: 'Inserisci il codice numerico di 6 cifre ricevuto via email.' });
      }
      const user = await findUserByIdentifier(identifier);
      if (!user || !user.external_user_id) {
        return res.status(404).json({ error: 'Account non trovato.' });
      }

      const check = await verifyAndConsumeOtp({
        purpose: 'RECOVERY',
        targetUserId: user.external_user_id,
        code,
      });
      if (!check.ok) {
        return res.status(check.status).json({ error: check.error });
      }

      const rec = check.rec;
      if (!user.email_verified) {
        try {
          const nowIso = new Date().toISOString();
          await supabase
            .from('users')
            .update({ email: rec.email_norm, email_verified: true, email_verified_at: nowIso, updated_at: nowIso })
            .eq('external_user_id', rec.target_user_id);
        } catch (_) {}
      }

      const discardedTempUser = await discardTempUserIfStrictlyVirgin(discardUserId, rec.target_user_id);

      if (typeof logAuditEvent === 'function') {
        await logAuditEvent(rec.target_user_id, 'ACCOUNT_RECOVERY_VERIFIED', {
          meta: { maskedEmail: maskEmail(rec.email_norm), discardedTempUser },
        });
      }

      res.json({
        success: true,
        userId: rec.target_user_id,
        email: rec.email_norm,
        emailVerified: true,
        discardedTempUser,
      });
    } catch (err) {
      res.status(500).json({ error: 'Errore verifica codice di recupero.' });
    }
  });
};
