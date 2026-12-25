import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import { describe, it } from 'node:test';
import {
  buildPushRequest,
  decryptPayload,
  encryptPayload,
  generateVapidKeyPair,
  isValidSubscription,
  PushDispatcher,
  toBase64Url,
  vapidHeader,
  vapidPublicKeyFromRaw,
} from '../src/push.mjs';
import { HubState } from '../src/state.mjs';
import { makeTempDir } from './helpers.mjs';

function claimsSignedBy(publicKey, header) {
  const match = /^vapid t=([^.]+)\.([^.]+)\.([^,]+), k=([A-Za-z0-9_-]+)$/.exec(header);
  assert.ok(match);
  const [, hB64, bB64, sigB64, kB64] = match;
  assert.equal(kB64, publicKey);
  const rawPub = Buffer.from(kB64, 'base64url');
  const pubKey = crypto.createPublicKey({
    key: {
      kty: 'EC',
      crv: 'P-256',
      x: rawPub.subarray(1, 33).toString('base64url'),
      y: rawPub.subarray(33, 65).toString('base64url'),
    },
    format: 'jwk',
  });
  const verified = crypto.verify(
    'sha256',
    Buffer.from(`${hB64}.${bB64}`, 'utf8'),
    { key: pubKey, dsaEncoding: 'ieee-p1363' },
    Buffer.from(sigB64, 'base64url'),
  );
  assert.equal(verified, true);
  return JSON.parse(Buffer.from(bB64, 'base64url').toString('utf8'));
}

describe('Web Push RFC 8291 & RFC 8292', () => {
  it('encrypts and decrypts aes128gcm payloads across padding boundaries', () => {
    const phone = crypto.createECDH('prime256v1');
    phone.generateKeys();
    const auth = crypto.randomBytes(16);
    const plaintext = JSON.stringify({
      title: 'Builder finished',
      tag: 'alert-42',
      key: 't:thread-1@threads',
    });

    const encrypted = encryptPayload(plaintext, toBase64Url(phone.getPublicKey()), toBase64Url(auth));
    assert.ok(encrypted.length > 21 + 65 + 16);
    assert.equal(encrypted.readUInt32BE(16), 4096);
    assert.equal(encrypted[20], 65);

    const decrypted = decryptPayload(encrypted, toBase64Url(phone.getPrivateKey()), toBase64Url(auth));
    assert.equal(decrypted.toString('utf8'), plaintext);

    const tampered = Buffer.from(encrypted);
    tampered[tampered.length - 1] ^= 0xff;
    assert.throws(() => decryptPayload(tampered, toBase64Url(phone.getPrivateKey()), toBase64Url(auth)));
  });

  it('signs valid ES256 VAPID JWT headers verifiable with P-256 public key', () => {
    const keys = generateVapidKeyPair();
    assert.equal(vapidPublicKeyFromRaw(keys.privateKey), keys.publicKey);
    const nowMs = Date.UTC(2026, 11, 6, 12, 0, 0);
    const header = vapidHeader('https://web.push.apple.com/QABCD123', keys.privateKey, nowMs);
    const claims = claimsSignedBy(keys.publicKey, header);
    assert.equal(claims.aud, 'https://web.push.apple.com');
    assert.equal(claims.exp, Math.floor(nowMs / 1000) + 12 * 3600);
    assert.equal(claims.sub, 'https://github.com/rohankumarrrr/kitty-litter');
  });

  for (const zeros of [1, 2]) {
    it(`signs and sends with a key it makes that starts with ${zeros} zero byte${zeros > 1 ? 's' : ''}`, async (t) => {
      const dir = makeTempDir();
      try {
        const made = Buffer.concat([Buffer.alloc(zeros), Buffer.alloc(32 - zeros, 7)]);
        const { createECDH } = crypto;
        t.mock.method(crypto, 'createECDH', (curve) => {
          const ecdh = createECDH(curve);
          ecdh.generateKeys = () => ecdh.setPrivateKey(made);
          return ecdh;
        }, { times: 1 });
        const keys = generateVapidKeyPair();

        const phone = crypto.createECDH('prime256v1');
        phone.generateKeys();
        const state = new HubState({ stateDir: dir, bridgeToken: 'bridge-secret-token-1234' });
        state.syncAuth({
          pairedHashes: [],
          vapidPrivateKey: keys.privateKey,
          vapidPublicKey: keys.publicKey,
          pushSubscriptions: [{ endpoint: 'https://web.push.apple.com/sub1', p256dh: toBase64Url(phone.getPublicKey()), auth: toBase64Url(crypto.randomBytes(16)) }],
        });
        state.syncSnapshot({ notifyFinished: 'on', doNotDisturb: false });
        const requests = [];
        const dispatcher = new PushDispatcher({ state, sendHttp: async (request) => { requests.push(request); return 201; } });
        const { sent } = await dispatcher.notify({ alertId: 'a1', kitten: { name: 'Builder' }, kind: 'approval', openKey: 'activity' });

        assert.equal(sent, 1, `the push was never sent, with a private key of ${Buffer.from(keys.privateKey, 'base64url').length} bytes`);
        assert.equal(keys.privateKey, toBase64Url(made));
        assert.equal(claimsSignedBy(keys.publicKey, requests[0].headers.Authorization).aud, 'https://web.push.apple.com');
      } finally {
        fs.rmSync(dir, { recursive: true, force: true });
      }
    });
  }

  it('validates push subscriptions strictly against allowed push services', () => {
    const phone = crypto.createECDH('prime256v1');
    phone.generateKeys();
    const valid = {
      endpoint: 'https://fcm.googleapis.com/fcm/send/abc',
      p256dh: toBase64Url(phone.getPublicKey()),
      auth: toBase64Url(crypto.randomBytes(16)),
    };
    assert.equal(isValidSubscription(valid), true);
    assert.equal(isValidSubscription({ ...valid, endpoint: 'http://fcm.googleapis.com/fcm/send/abc' }), false);
    assert.equal(isValidSubscription({ ...valid, endpoint: 'https://evil.example.com/push' }), false);
    assert.equal(isValidSubscription({ ...valid, endpoint: 'https://fcm.googleapis.com:8443/send' }), false);
    assert.equal(isValidSubscription({ ...valid, auth: toBase64Url(crypto.randomBytes(8)) }), false);
    assert.equal(isValidSubscription({ ...valid, p256dh: 'not-a-key' }), false);
  });

  it('dispatches pushes, deduplicates alerts, respects preferences, and prunes 410 subscriptions', async () => {
    const dir = makeTempDir();
    try {
      const state = new HubState({ stateDir: dir, bridgeToken: 'bridge-secret-token-1234' });
      const vapid = generateVapidKeyPair();
      const phone = crypto.createECDH('prime256v1');
      phone.generateKeys();
      const auth = toBase64Url(crypto.randomBytes(16));
      const sub1 = { endpoint: 'https://web.push.apple.com/sub1', p256dh: toBase64Url(phone.getPublicKey()), auth };
      const sub2 = { endpoint: 'https://fcm.googleapis.com/fcm/send/sub2', p256dh: toBase64Url(phone.getPublicKey()), auth };
      state.syncAuth({
        pairedHashes: [],
        vapidPrivateKey: vapid.privateKey,
        vapidPublicKey: vapid.publicKey,
        pushSubscriptions: [sub1, sub2],
      });
      state.syncSnapshot({ notifyFinished: 'on', doNotDisturb: false, channelNotifications: {} });

      const sentRequests = [];
      const dispatcher = new PushDispatcher({
        state,
        sendHttp: async (req) => {
          sentRequests.push(req);
          return req.url.includes('sub2') ? 410 : 201;
        },
      });

      const first = await dispatcher.notify({ alertId: 'a1', kitten: { name: 'Builder' }, kind: 'approval', openKey: 'activity' });
      assert.equal(first.sent, 1);
      assert.equal(sentRequests.length, 2);
      assert.equal(state.auth.pushSubscriptions.length, 1);
      assert.equal(state.auth.pushSubscriptions[0].endpoint, sub1.endpoint);

      const decrypted = JSON.parse(decryptPayload(sentRequests[0].body, toBase64Url(phone.getPrivateKey()), auth).toString('utf8'));
      assert.equal(decrypted.title, 'Builder needs an approval');
      assert.equal(decrypted.tag, 'a1');
      assert.equal(decrypted.key, 'activity');

      const dup = await dispatcher.notify({ alertId: 'a1', kitten: { name: 'Builder' }, kind: 'approval', openKey: 'activity' });
      assert.equal(dup.skipped, 'duplicate');

      state.syncSnapshot({ notifyFinished: 'off', doNotDisturb: false, channelNotifications: {} });
      const blockedFinished = await dispatcher.notify({ alertId: 'a2', kitten: { name: 'Builder' }, kind: 'finished', openKey: 'threads' });
      assert.equal(blockedFinished.skipped, 'prefs');

      const built = buildPushRequest({ title: 'hi', tag: 't1', key: 'home' }, sub1, vapid.privateKey);
      assert.equal(built.headers['Content-Encoding'], 'aes128gcm');
    } finally {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });
});
