const crypto = require('crypto');

const recoveryOtpStore = new Map();
const ipRateStore = new Map();

const OTP_TTL_MS = 10 * 60 * 1000;
const RESEND_COOLDOWN_MS = 45 * 1000;
const MAX_ATTEMPTS = 5;
const IP_WINDOW_MS = 15 * 60 * 1000;
const IP_MAX_REQUESTS = 8;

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

function cleanupExpiredStores() {
  const now = Date.now();
  for (const [k, v] of recoveryOtpStore.entries()) {
    if (now > v.expiresAtMs) recoveryOtpStore.delete(k);
  }
  for (const [ip, rec] of ipRateStore.entries()) {
    if (now - rec.windowStartMs > IP_WINDOW_MS) ipRateStore.delete(ip);
  }
}

function checkIpRateLimit(req) {
  cleanupExpiredStores();
  const xff = String(req.headers['x-forwarded-for'] || '').split(',')[0].trim();
  const ip = xff || req.ip || 'unknown';
  const now = Date.now();
  const rec = ipRateStore.get(ip);
  if (!rec || (now - rec.windowStartMs) > IP_WINDOW_MS) {
    ipRateStore.set(ip, { windowStartMs: now, count: 1 });
    return true;
  }
  if (rec.count >= IP_MAX_REQUESTS) return false;
  rec.count += 1;
  return true;
}

async function sendRecoveryOtpEmail(toEmail, code, userId) {
  const subject = 'ParkNow! - Codice di recupero account';
  const textBody =
    `Ciao,\n\n` +
    `hai richiesto il recupero del tuo account ParkNow! (ID: ${userId}).\n\n` +
    `Il tuo codice di verifica è: ${code}\n\n` +
    `Il codice scade tra 10 minuti. Se non hai richiesto tu il recupero, ignora questa email.\n\n` +
    `Team ParkNow!`;

  const htmlBody =
    `<div style="font-family:system-ui,-apple-system,sans-serif;max-width:480px;margin:0 auto;padding:20px;border:1px solid #e2e8f0;border-radius:12px;">` +
    `<h2 style="color:#1e3a8a;margin-top:0;">Recupero Account ParkNow!</h2>` +
    `<p>Hai richiesto di collegare il tuo account <strong>${userId}</strong> a questo dispositivo.</p>` +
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
      body: JSON.stringify({ secret, to: toEmail, subject, text: textBody, html: htmlBody, userId }),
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

  async function findUserByIdentifier(rawIdentifier) {
    if (!useSupabase || !supabase) return null;
    const clean = String(rawIdentifier || '').trim();
    if (clean.length < 3 || clean.length > 120) return null;
    if (/[%*\\]/.test(clean) || clean.toUpperCase().startsWith('__SYSTEM_ADMIN_')) return null;

    if (clean.includes('@')) {
      if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(clean)) return null;
      const escaped = escapeIlike(clean);
      const { data } = await supabase
        .from('users')
        .select('id, external_user_id, email, car_plate_encrypted')
        .ilike('email', escaped)
        .limit(10);
      const exactMatches = (data || []).filter(
        (u) =>
          u.external_user_id &&
          !String(u.external_user_id).startsWith('__SYSTEM_ADMIN_') &&
          String(u.email || '').trim().toLowerCase() === clean.toLowerCase()
      );
      if (exactMatches.length === 0) return null;
      exactMatches.sort((a, b) => {
        const aHasCar = a.car_plate_encrypted ? 0 : 1;
        const bHasCar = b.car_plate_encrypted ? 0 : 1;
        if (aHasCar !== bHasCar) return aHasCar - bHasCar;
        return (Number(a.id) || 0) - (Number(b.id) || 0);
      });
      return exactMatches[0];
    }

    if (!/^[A-Za-z0-9_-]{3,40}$/.test(clean)) return null;
    const escapedId = escapeIlike(clean);
    const { data } = await supabase
      .from('users')
      .select('id, external_user_id, email')
      .ilike('external_user_id', escapedId)
      .limit(5);
    const match = (data || []).find(
      (u) =>
        u.external_user_id &&
        !String(u.external_user_id).startsWith('__SYSTEM_ADMIN_') &&
        String(u.external_user_id).trim().toLowerCase() === clean.toLowerCase()
    );
    return match || null;
  }

  app.post('/api/auth/recovery/request', async (req, res) => {
    try {
      if (!checkIpRateLimit(req)) {
        return res.status(429).json({ error: 'Troppe richieste ravvicinate. Riprova tra qualche minuto.' });
      }
      const identifier = String(req.body?.identifier || '').trim();
      if (identifier.length < 3) {
        return res.status(400).json({ error: 'Inserisci il tuo ID utente oppure la tua email registrata.' });
      }
      const user = await findUserByIdentifier(identifier);
      if (!user || !user.external_user_id) {
        return res.status(404).json({ error: 'Account non trovato. Controlla l\'ID utente o l\'email inserita.' });
      }
      const email = String(user.email || '').trim();
      if (!email || !email.includes('@')) {
        return res.status(400).json({
          error: 'Questo account non ha un indirizzo email salvato nel profilo: impossibile inviare il codice.',
        });
      }

      const now = Date.now();
      const prev = recoveryOtpStore.get(user.external_user_id);
      if (prev && (now - prev.sentAtMs) < RESEND_COOLDOWN_MS) {
        const waitSec = Math.ceil((RESEND_COOLDOWN_MS - (now - prev.sentAtMs)) / 1000);
        return res.status(429).json({ error: `Attendi ancora ${waitSec} secondi prima di richiedere un nuovo codice.` });
      }

      const code = String(crypto.randomInt(100000, 1000000));
      const sendRes = await sendRecoveryOtpEmail(email, code, user.external_user_id);
      if (!sendRes.provider) {
        return res.status(503).json({
          error: 'Invio email non ancora configurato su Render (imposta BREVO_API_KEY + MAIL_FROM_EMAIL, RESEND_API_KEY oppure MAIL_WEBHOOK_URL).',
        });
      }

      recoveryOtpStore.set(user.external_user_id, {
        userId: user.external_user_id,
        email,
        codeHash: hashOtp(code),
        sentAtMs: now,
        expiresAtMs: now + OTP_TTL_MS,
        attempts: 0,
      });

      if (typeof logAuditEvent === 'function') {
        await logAuditEvent(user.external_user_id, 'ACCOUNT_RECOVERY_OTP_SENT', {
          meta: { provider: sendRes.provider, maskedEmail: maskEmail(email) },
        });
      }

      res.json({
        success: true,
        maskedEmail: maskEmail(email),
        expiresInSec: Math.round(OTP_TTL_MS / 1000),
      });
    } catch (err) {
      res.status(500).json({ error: err.message || 'Errore durante l\'invio del codice di recupero.' });
    }
  });

  app.post('/api/auth/recovery/verify', async (req, res) => {
    try {
      cleanupExpiredStores();
      const identifier = String(req.body?.identifier || '').trim();
      const code = String(req.body?.code || '').trim();
      if (!identifier || !/^\d{6}$/.test(code)) {
        return res.status(400).json({ error: 'Inserisci il codice numerico di 6 cifre ricevuto via email.' });
      }
      const user = await findUserByIdentifier(identifier);
      if (!user || !user.external_user_id) {
        return res.status(404).json({ error: 'Account non trovato.' });
      }

      const rec = recoveryOtpStore.get(user.external_user_id);
      if (!rec) {
        return res.status(400).json({ error: 'Nessun codice attivo o codice già usato. Richiedine uno nuovo.' });
      }
      if (Date.now() > rec.expiresAtMs) {
        recoveryOtpStore.delete(user.external_user_id);
        return res.status(400).json({ error: 'Codice scaduto. Richiedi un nuovo codice.' });
      }
      if (rec.attempts >= MAX_ATTEMPTS) {
        recoveryOtpStore.delete(user.external_user_id);
        return res.status(429).json({ error: 'Troppi tentativi errati. Richiedi un nuovo codice.' });
      }
      if (!safeEqualHex(rec.codeHash, hashOtp(code))) {
        rec.attempts += 1;
        return res.status(400).json({ error: `Codice errato. Tentativi rimasti: ${Math.max(0, MAX_ATTEMPTS - rec.attempts)}.` });
      }

      recoveryOtpStore.delete(user.external_user_id);
      if (typeof logAuditEvent === 'function') {
        await logAuditEvent(rec.userId, 'ACCOUNT_RECOVERY_VERIFIED', {
          meta: { maskedEmail: maskEmail(rec.email) },
        });
      }

      res.json({ success: true, userId: rec.userId, email: rec.email });
    } catch (err) {
      res.status(500).json({ error: 'Errore verifica codice di recupero.' });
    }
  });
};
