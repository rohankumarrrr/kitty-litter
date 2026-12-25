import crypto from 'node:crypto';

const ALLOWED_PUSH_SERVICES = [
  'push.apple.com',
  'fcm.googleapis.com',
  'push.services.mozilla.com',
  'notify.windows.com',
];

const RECORD_SIZE = 4096;
const VAPID_SUBJECT = 'https://github.com/rohankumarrrr/kitty-litter';

export function fromBase64Url(text) {
  if (typeof text !== 'string' || text.length === 0) return null;
  if (!/^[A-Za-z0-9_-]+={0,2}$/.test(text)) return null;
  try {
    return Buffer.from(text, 'base64url');
  } catch {
    return null;
  }
}

export function toBase64Url(buf) {
  return Buffer.from(buf).toString('base64url');
}

export function isValidP256PublicKey(raw) {
  if (!Buffer.isBuffer(raw) || raw.length !== 65 || raw[0] !== 0x04) return false;
  try {
    const x = raw.subarray(1, 33).toString('base64url');
    const y = raw.subarray(33, 65).toString('base64url');
    crypto.createPublicKey({ key: { kty: 'EC', crv: 'P-256', x, y }, format: 'jwk' });
    return true;
  } catch {
    return false;
  }
}

export function isValidSubscription(subscription) {
  if (!subscription || typeof subscription !== 'object') return false;
  if (typeof subscription.endpoint !== 'string' || typeof subscription.p256dh !== 'string' || typeof subscription.auth !== 'string') {
    return false;
  }
  let parsed;
  try {
    parsed = new URL(subscription.endpoint);
  } catch {
    return false;
  }
  if (parsed.protocol !== 'https:') return false;
  if (parsed.port !== '' && parsed.port !== '443') return false;
  const host = parsed.hostname.toLowerCase();
  const allowedHost = ALLOWED_PUSH_SERVICES.some((svc) => host === svc || host.endsWith(`.${svc}`));
  if (!allowedHost) return false;
  const p256dh = fromBase64Url(subscription.p256dh);
  const auth = fromBase64Url(subscription.auth);
  if (!p256dh || !isValidP256PublicKey(p256dh)) return false;
  if (!auth || auth.length !== 16) return false;
  return true;
}

export function generateVapidKeyPair() {
  const ecdh = crypto.createECDH('prime256v1');
  ecdh.generateKeys();
  // Outside the repo: Node leaves out the zero bytes a private key starts with.
  const key = ecdh.getPrivateKey();
  return {
    privateKey: toBase64Url(Buffer.concat([Buffer.alloc(32 - key.length), key])),
    publicKey: toBase64Url(ecdh.getPublicKey()),
  };
}

export function vapidPublicKeyFromRaw(privateKeyB64Url) {
  const raw = fromBase64Url(privateKeyB64Url);
  if (!raw || raw.length !== 32) throw new Error('Invalid VAPID private key');
  const ecdh = crypto.createECDH('prime256v1');
  ecdh.setPrivateKey(raw);
  return toBase64Url(ecdh.getPublicKey());
}

function signingKeyFromRaw(privateKeyB64Url) {
  const raw = fromBase64Url(privateKeyB64Url);
  if (!raw || raw.length !== 32) throw new Error('Invalid VAPID private key');
  const ecdh = crypto.createECDH('prime256v1');
  ecdh.setPrivateKey(raw);
  const pub = ecdh.getPublicKey();
  const keyObject = crypto.createPrivateKey({
    key: {
      kty: 'EC',
      crv: 'P-256',
      x: pub.subarray(1, 33).toString('base64url'),
      y: pub.subarray(33, 65).toString('base64url'),
      d: raw.toString('base64url'),
    },
    format: 'jwk',
  });
  return { keyObject, publicKey: pub };
}

function deriveContentKeys(sharedSecret, auth, phonePublic, senderPublic, salt) {
  const info = Buffer.concat([Buffer.from('WebPush: info\0', 'utf8'), phonePublic, senderPublic]);
  const ikm = Buffer.from(crypto.hkdfSync('sha256', sharedSecret, auth, info, 32));
  const cek = Buffer.from(crypto.hkdfSync('sha256', ikm, salt, Buffer.from('Content-Encoding: aes128gcm\0', 'utf8'), 16));
  const nonce = Buffer.from(crypto.hkdfSync('sha256', ikm, salt, Buffer.from('Content-Encoding: nonce\0', 'utf8'), 12));
  return { cek, nonce };
}

export function encryptPayload(plaintextInput, phonePublicB64Url, authB64Url, options = {}) {
  const plaintext = Buffer.isBuffer(plaintextInput) ? plaintextInput : Buffer.from(String(plaintextInput), 'utf8');
  const phonePublic = Buffer.isBuffer(phonePublicB64Url) ? phonePublicB64Url : fromBase64Url(phonePublicB64Url);
  const auth = Buffer.isBuffer(authB64Url) ? authB64Url : fromBase64Url(authB64Url);
  if (!phonePublic || !isValidP256PublicKey(phonePublic)) throw new Error('Invalid receiver p256dh key');
  if (!auth || auth.length !== 16) throw new Error('Invalid receiver auth secret');

  const sender = crypto.createECDH('prime256v1');
  if (options.senderPrivateKey) {
    const rawSender = Buffer.isBuffer(options.senderPrivateKey)
      ? options.senderPrivateKey
      : fromBase64Url(options.senderPrivateKey);
    sender.setPrivateKey(rawSender);
  } else {
    sender.generateKeys();
  }
  const senderPublic = sender.getPublicKey();
  const salt = options.salt ? Buffer.from(options.salt) : crypto.randomBytes(16);
  const blocks = options.blocks || 512;

  const sharedSecret = sender.computeSecret(phonePublic);
  const { cek, nonce } = deriveContentKeys(sharedSecret, auth, phonePublic, senderPublic, salt);

  const paddedLength = (Math.floor(plaintext.length / blocks) + 1) * blocks;
  const padded = Buffer.alloc(paddedLength);
  plaintext.copy(padded, 0);
  padded[plaintext.length] = 2;

  const cipher = crypto.createCipheriv('aes-128-gcm', cek, nonce);
  const ciphertext = Buffer.concat([cipher.update(padded), cipher.final()]);
  const tag = cipher.getAuthTag();

  const header = Buffer.alloc(21);
  salt.copy(header, 0, 0, 16);
  header.writeUInt32BE(RECORD_SIZE, 16);
  header[20] = senderPublic.length;

  return Buffer.concat([header, senderPublic, ciphertext, tag]);
}

export function decryptPayload(bodyBuf, receiverPrivateKeyB64Url, authB64Url) {
  const body = Buffer.from(bodyBuf);
  if (body.length <= 21) throw new Error('Payload too short');
  const salt = body.subarray(0, 16);
  const idLength = body[20];
  if (body.length <= 21 + idLength + 16) throw new Error('Invalid record length');
  const senderPublic = body.subarray(21, 21 + idLength);
  const record = body.subarray(21 + idLength);
  const ciphertext = record.subarray(0, record.length - 16);
  const tag = record.subarray(record.length - 16);

  const receiver = crypto.createECDH('prime256v1');
  const rawPriv = Buffer.isBuffer(receiverPrivateKeyB64Url)
    ? receiverPrivateKeyB64Url
    : fromBase64Url(receiverPrivateKeyB64Url);
  receiver.setPrivateKey(rawPriv);
  const phonePublic = receiver.getPublicKey();
  const auth = Buffer.isBuffer(authB64Url) ? authB64Url : fromBase64Url(authB64Url);

  const sharedSecret = receiver.computeSecret(senderPublic);
  const { cek, nonce } = deriveContentKeys(sharedSecret, auth, phonePublic, senderPublic, salt);

  const decipher = crypto.createDecipheriv('aes-128-gcm', cek, nonce);
  decipher.setAuthTag(tag);
  const padded = Buffer.concat([decipher.update(ciphertext), decipher.final()]);

  let end = padded.length - 1;
  while (end >= 0 && padded[end] === 0) end -= 1;
  if (end < 0 || padded[end] !== 2) throw new Error('Invalid padding delimiter');
  return padded.subarray(0, end);
}

export function vapidHeader(endpointUrl, vapidPrivateKeyB64Url, nowMs = Date.now()) {
  const parsed = new URL(endpointUrl);
  const { keyObject, publicKey } = signingKeyFromRaw(vapidPrivateKeyB64Url);
  const header = toBase64Url(Buffer.from('{"typ":"JWT","alg":"ES256"}', 'utf8'));
  const claims = {
    aud: `${parsed.protocol}//${parsed.hostname}`,
    exp: Math.floor(nowMs / 1000) + 12 * 60 * 60,
    sub: VAPID_SUBJECT,
  };
  const body = toBase64Url(Buffer.from(JSON.stringify(claims), 'utf8'));
  const signingInput = Buffer.from(`${header}.${body}`, 'utf8');
  const signature = crypto.sign('sha256', signingInput, { key: keyObject, dsaEncoding: 'ieee-p1363' });
  return `vapid t=${header}.${body}.${toBase64Url(signature)}, k=${toBase64Url(publicKey)}`;
}

export function buildPushRequest(payloadObj, subscription, vapidPrivateKeyB64Url, nowMs = Date.now()) {
  if (!isValidSubscription(subscription)) throw new Error('Invalid push subscription');
  const payload = Buffer.isBuffer(payloadObj)
    ? payloadObj
    : Buffer.from(JSON.stringify(payloadObj), 'utf8');
  const encrypted = encryptPayload(payload, subscription.p256dh, subscription.auth);
  const authorization = vapidHeader(subscription.endpoint, vapidPrivateKeyB64Url, nowMs);
  return {
    url: subscription.endpoint,
    method: 'POST',
    headers: {
      Authorization: authorization,
      'Content-Encoding': 'aes128gcm',
      'Content-Type': 'application/octet-stream',
      TTL: '43200',
      Urgency: 'high',
    },
    body: encrypted,
  };
}

export function notificationTitle(who, kind) {
  const raw = String(who || 'An agent').trim();
  const actor = raw.length > 160 ? `${raw.slice(0, 159)}…` : (raw || 'An agent');
  switch (kind) {
    case 'approval': return `${actor} needs an approval`;
    case 'question': return `${actor} has a question`;
    case 'decision': return `${actor} needs a decision`;
    case 'finished': return `${actor} finished`;
    default: return `${actor} needs you`;
  }
}

export class PushDispatcher {
  constructor({ state, sendHttp = null, now = () => Date.now() }) {
    this.state = state;
    this.sendHttp = sendHttp || PushDispatcher.#defaultSend;
    this.now = now;
    this.sentAlerts = new Set();
  }

  static async #defaultSend(request) {
    const response = await fetch(request.url, {
      method: request.method,
      headers: request.headers,
      body: request.body,
      redirect: 'manual',
    });
    return response.status;
  }

  publicKey() {
    if (this.state.auth.vapidPublicKey) return this.state.auth.vapidPublicKey;
    if (this.state.auth.vapidPrivateKey) {
      return vapidPublicKeyFromRaw(this.state.auth.vapidPrivateKey);
    }
    return null;
  }

  allowsNotification({ channelKey, needsYou }) {
    const snap = this.state.snapshot;
    if (snap.doNotDisturb) return false;
    if (!needsYou && snap.notifyFinished === 'off') return false;
    const prefs = snap.channelNotifications && channelKey ? snap.channelNotifications[channelKey] : null;
    if (prefs) {
      if (prefs.muted) return false;
      const level = prefs.phone || 'everything';
      if (level === 'nothing') return false;
      if (level === 'needsYou' && !needsYou) return false;
    }
    return true;
  }

  async notify({ alertId, kitten = null, kind, openKey, channelKey }) {
    if (!alertId || this.sentAlerts.has(alertId)) return { sent: 0, skipped: 'duplicate' };
    const needsYou = kind !== 'finished';
    if (!this.allowsNotification({ channelKey, needsYou })) {
      return { sent: 0, skipped: 'prefs' };
    }
    const privateKey = this.state.auth.vapidPrivateKey;
    const subscriptions = this.state.auth.pushSubscriptions || [];
    if (!privateKey || subscriptions.length === 0) {
      return { sent: 0, skipped: 'no_subscriptions' };
    }

    const payload = {
      title: notificationTitle(kitten?.name, kind),
      tag: String(alertId).slice(0, 160),
      key: String(openKey || 'activity').slice(0, 200),
    };
    let sent = 0;
    let transientFailures = 0;
    for (const subscription of [...subscriptions]) {
      if (!isValidSubscription(subscription)) continue;
      try {
        const req = buildPushRequest(payload, subscription, privateKey, this.now());
        const status = await this.sendHttp(req);
        if (status === 404 || status === 410) {
          this.state.removePushSubscription(subscription.endpoint);
        } else if (status >= 200 && status < 300) {
          sent += 1;
        } else {
          transientFailures += 1;
        }
      } catch {
        transientFailures += 1;
      }
    }
    if (sent > 0 || transientFailures === 0) {
      this.sentAlerts.add(alertId);
      if (this.sentAlerts.size > 1000) {
        const first = this.sentAlerts.values().next().value;
        if (first !== undefined) this.sentAlerts.delete(first);
      }
    }
    return { sent };
  }
}
