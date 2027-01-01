import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import { describe, it } from 'node:test';
import { generateVapidKeyPair, PushDispatcher, toBase64Url } from '../src/push.mjs';
import { createHubServer } from '../src/server.mjs';
import { HubState, sha256Hex } from '../src/state.mjs';
import { T3AuthClient } from '../src/t3.mjs';
import { buildStandbyPhoneView } from '../src/view.mjs';
import { connectFakeMacBridge, createFakeT3Server, fakeCliSession, makeActPost, makeSignedToken, makeTempDir, waitForT3 } from './helpers.mjs';

async function uploadFile(base, phoneToken, name, bytes) {
  const res = await fetch(`${base}/file`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${phoneToken}`,
      'X-Shades': '1',
      'X-Name': encodeURIComponent(name),
      'Content-Type': 'image/png',
    },
    body: bytes,
  });
  assert.equal(res.status, 200);
  return (await res.json()).id;
}

describe('Interrogate guardrail regression tests', () => {
  it('enforces serverSendsScreen, computed refusesAttachedFiles, conservative union ownership, lineage, router SEND TO, privateFolders, user-facing roster, and shared waitsForClaude', async () => {
    const dir = makeTempDir();
    const fakeT3 = createFakeT3Server({ environmentId: 'env-guard' });
    const { origin: t3Origin } = await fakeT3.start();
    const t3Token = makeSignedToken('sess-guard');
    fakeT3.registerToken('sess-guard', t3Token);

    const alphaProj = {
      id: 'proj-alpha',
      title: 'Alpha',
      workspaceRoot: '/srv/kittens/alpha',
      repositoryIdentity: { canonicalKey: 'github.com/example/alpha' },
    };
    const quietProj = {
      id: 'proj-quiet',
      title: 'Quiet',
      workspaceRoot: '/srv/kittens/quiet',
      repositoryIdentity: { canonicalKey: 'github.com/example/quiet' },
    };
    const moneyProj = {
      id: 'proj-money',
      title: 'Money',
      workspaceRoot: '/srv/money',
    };
    fakeT3.projects.set(alphaProj.id, alphaProj);
    fakeT3.projects.set(quietProj.id, quietProj);
    fakeT3.projects.set(moneyProj.id, moneyProj);

    const nowIso = new Date().toISOString();
    fakeT3.threads.set('th-alpha', {
      id: 'th-alpha',
      projectId: alphaProj.id,
      title: 'Alpha: Normal work',
      status: 'completed',
      providerInstanceId: 'claudeAgent',
      modelSelection: { instanceId: 'claudeAgent', model: 'claude-opus-5-5' },
      lineage: {},
      createdBy: 'user',
      updatedAt: nowIso,
    });
    fakeT3.threads.set('th-quiet-titled', {
      id: 'th-quiet-titled',
      projectId: alphaProj.id,
      title: 'Quiet: In alpha folder',
      status: 'completed',
      providerInstanceId: 'claudeAgent',
      modelSelection: { instanceId: 'claudeAgent', model: 'claude-opus-5-5' },
      lineage: {},
      createdBy: 'user',
      updatedAt: nowIso,
    });
    fakeT3.threads.set('th-alpha-in-quiet', {
      id: 'th-alpha-in-quiet',
      projectId: quietProj.id,
      title: 'Alpha: In quiet folder',
      status: 'completed',
      providerInstanceId: 'claudeAgent',
      modelSelection: { instanceId: 'claudeAgent', model: 'claude-opus-5-5' },
      lineage: {},
      createdBy: 'user',
      updatedAt: nowIso,
    });
    fakeT3.threads.set('th-child-of-quiet', {
      id: 'th-child-of-quiet',
      projectId: alphaProj.id,
      title: 'Alpha: Child of quiet',
      status: 'completed',
      providerInstanceId: 'claudeAgent',
      modelSelection: { instanceId: 'claudeAgent', model: 'claude-opus-5-5' },
      lineage: { parentThreadId: 'th-alpha-in-quiet' },
      createdBy: 'user',
      updatedAt: nowIso,
    });
    fakeT3.threads.set('th-money', {
      id: 'th-money',
      projectId: moneyProj.id,
      title: 'Check account',
      status: 'completed',
      providerInstanceId: 'claudeAgent',
      modelSelection: { instanceId: 'claudeAgent', model: 'claude-opus-5-5' },
      lineage: {},
      createdBy: 'user',
      updatedAt: nowIso,
    });
    fakeT3.projections.set('th-money', {
      thread: { id: 'th-money', title: 'Check account', projectId: moneyProj.id, createdBy: 'user' },
      runs: [{ id: 'r-m', userMessageId: 'u-m', status: 'completed', ordinal: 1, startedAt: nowIso }],
      turnItems: [
        { id: 'u-m', type: 'user_message', runId: 'r-m', messageId: 'u-m', createdBy: 'user', text: 'balance', startedAt: nowIso },
        { id: 'a-m', type: 'assistant_message', runId: 'r-m', text: 'Your checking balance is 12,345.67.', startedAt: nowIso },
      ],
      plans: [],
    });
    fakeT3.threads.set('thread:delegated-task:helper-1', {
      id: 'thread:delegated-task:helper-1',
      projectId: alphaProj.id,
      title: 'Internal delegated helper',
      status: 'running',
      providerInstanceId: 'claudeAgent',
      modelSelection: { instanceId: 'claudeAgent', model: 'claude-opus-5-5' },
      lineage: {},
      createdBy: 'agent',
      updatedAt: nowIso,
    });

    const phoneToken = 'phone-guard-tok';
    const hub = createHubServer({
      host: '127.0.0.1',
      port: 0,
      stateDir: dir,
      t3Origin,
      bridgeToken: 'bridge-guard-tok',
      execFileImpl: fakeCliSession('sess-guard', t3Token),
    });
    hub.state.syncAuth({ pairedHashes: [sha256Hex(phoneToken)] });
    hub.state.syncSnapshot({
      serverSendsScreen: false,
      privateFolders: ['/srv/money'],
      kittens: [
        {
          id: '/srv/kittens/alpha',
          name: 'Alpha',
          role: 'Server worker',
          covers: 'Server tasks',
          folder: '/srv/kittens/alpha',
          project: '/srv/kittens/alpha',
          workspace: '/srv/kittens/alpha',
          planned: false,
          seesScreen: true,
          runsOn: 'server',
          projectRepositoryKey: 'github.com/example/alpha',
        },
        {
          id: '/srv/kittens/quiet',
          name: 'Quiet',
          role: 'Screenless worker',
          covers: 'System rules',
          folder: '/srv/kittens/quiet',
          project: '/srv/kittens/quiet',
          workspace: '/srv/kittens/quiet',
          planned: false,
          seesScreen: false,
          runsOn: 'server',
          projectRepositoryKey: 'github.com/example/quiet',
        },
        {
          id: '/srv/kittens/shared',
          name: 'Shared',
          role: 'Shares quiet folder',
          covers: 'Shared work',
          folder: '/srv/kittens/shared',
          project: '/srv/kittens/quiet',
          workspace: '/srv/kittens/quiet',
          planned: false,
          seesScreen: true,
          runsOn: 'server',
          projectRepositoryKey: 'github.com/example/quiet',
        },
      ],
    });

    const { port } = await hub.start();
    const base = `http://127.0.0.1:${port}`;
    try {
      await waitForT3(hub);
      await hub.t3.getThreadProjection('th-money');

      const actPost = makeActPost(base, phoneToken);

      const viewOff = buildStandbyPhoneView({ key: 'c:/srv/kittens/alpha', state: hub.state, t3: hub.t3 });
      assert.equal(viewOff.box.files, false);
      const fid1 = await uploadFile(base, phoneToken, 'pic.png', Buffer.from('img-bytes'));
      assert.equal((await actPost({ act: 'send', key: 't:th-alpha@threads', text: 'see', files: [fid1] })).status, 409);
      assert.equal(fakeT3.uploadedBlobs.size, 0);

      hub.state.snapshot.serverSendsScreen = true;

      const fid2 = await uploadFile(base, phoneToken, 'screen.png', Buffer.from('secret-bytes'));
      assert.equal((await actPost({ act: 'send', key: 'c:/srv/kittens/quiet', text: 'check', files: [fid2] })).status, 409);

      const fid3 = await uploadFile(base, phoneToken, 'screen.png', Buffer.from('secret-bytes'));
      assert.equal((await actPost({ act: 'send', key: 't:th-quiet-titled@threads', text: 'check', files: [fid3] })).status, 409);

      const fid4 = await uploadFile(base, phoneToken, 'screen.png', Buffer.from('secret-bytes'));
      assert.equal((await actPost({ act: 'send', key: 't:th-alpha-in-quiet@threads', text: 'check', files: [fid4] })).status, 409);

      const fid5 = await uploadFile(base, phoneToken, 'screen.png', Buffer.from('secret-bytes'));
      assert.equal((await actPost({ act: 'send', key: 't:th-child-of-quiet@threads', text: 'check', files: [fid5] })).status, 409);
      assert.equal(fakeT3.uploadedBlobs.size, 0);

      fakeT3.setNextRouterReply('SEND TO: 3');
      const fid6 = await uploadFile(base, phoneToken, 'bank.png', Buffer.from('bank-secret'));
      assert.equal((await actPost({ act: 'send', key: 'shades', text: 'forward this', files: [fid6] })).status, 200);
      while (hub.state.localRoutes.at(-1).kind === 'routing') await new Promise(setImmediate);

      const routerCall = fakeT3.rpcLog.find((r) => r.tag === 'orchestration.launchThread' && r.payload.title === 'Shades router');
      assert.ok(routerCall);
      const promptText = routerCall.payload.initialMessage.text;
      assert.equal(promptText.includes('12,345.67'), false);
      assert.equal(promptText.includes('Internal delegated helper'), false);
      assert.equal(fakeT3.uploadedBlobs.size, 0);

      hub.state.snapshot.claudeFallback = { resetAt: Date.now() + 3600_000 };
      assert.equal((await actPost({ act: 'send', key: 'c:/srv/kittens/shared', text: 'launch on fallback' })).status, 409);
    } finally {
      await hub.stop();
      await fakeT3.stop();
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });

  it('takes nothing more from phones once the Mac says there are none, one partway through sending included', async () => {
    const dir = makeTempDir();
    const fakeT3 = createFakeT3Server({ environmentId: 'env-unpair' });
    const { origin: t3Origin } = await fakeT3.start();
    const phoneToken = 'phone-unpair-tok';
    const hub = createHubServer({
      host: '127.0.0.1',
      port: 0,
      stateDir: dir,
      t3Origin,
      bridgeToken: 'bridge-unpair-tok',
      execFileImpl: fakeCliSession('s', makeSignedToken('s')),
    });
    const { port } = await hub.start();
    const phone = crypto.createECDH('prime256v1');
    phone.generateKeys();
    const address = (name) => JSON.stringify({ endpoint: `https://web.push.apple.com/${name}`, p256dh: toBase64Url(phone.getPublicKey()), auth: toBase64Url(crypto.randomBytes(16)) });
    const pushSubscribe = async (body, partway = async () => {}) => {
      const isPaired = hub.state.hasPairedHash.bind(hub.state);
      const admitted = new Promise((resolve) => {
        hub.state.hasPairedHash = (hash) => {
          resolve();
          return isPaired(hash);
        };
      });
      const answer = new Promise((resolve, reject) => {
        const req = http.request({
          host: '127.0.0.1', port, path: '/push', method: 'POST',
          headers: { Authorization: `Bearer ${phoneToken}`, 'X-Shades': '1', 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(body) },
        }, (res) => { res.resume(); resolve(res.statusCode); });
        req.on('error', reject);
        req.write(body.slice(0, 5));
        admitted.then(partway).then(() => req.end(body.slice(5)));
      });
      const status = await answer;
      hub.state.hasPairedHash = isPaired;
      return status;
    };
    const waiting = () => hub.state.pendingReconcileActions().map((action) => action.kind);
    try {
      hub.state.syncAuth({ pairedHashes: [sha256Hex(phoneToken)] });
      hub.state.recordReconcileAction({ kind: 'seen', threadId: 'th-1' });
      assert.equal(await pushSubscribe(address('first')), 204);
      assert.deepEqual(waiting(), ['seen', 'pushSubscribe']);

      hub.state.syncAuth({ pairedHashes: [], pushSubscriptions: [] });
      assert.deepEqual(waiting(), ['seen'], 'a push address left for the Mac goes with the phone it came from, and nothing else does');
      assert.deepEqual(new HubState({ stateDir: dir, bridgeToken: 'bridge-unpair-tok' }).pendingReconcileActions().map((action) => action.kind), ['seen'], 'after a restart too');

      hub.state.syncAuth({ pairedHashes: [sha256Hex(phoneToken)] });
      const status = await pushSubscribe(address('second'), async () => hub.state.syncAuth({ pairedHashes: [], pushSubscriptions: [] }));
      assert.equal(status, 401);
      assert.deepEqual(waiting(), ['seen']);
      assert.deepEqual(hub.state.auth.pushSubscriptions, []);
    } finally {
      await hub.stop();
      await fakeT3.stop();
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });

  it('prevents double-execution on Mac sleep/timeout, enforces carryOn eligibility & idempotency, handles fresh pairing /events and revocation, and recovers cancelled sleep without wiping unacked reconcile', async () => {
    const dir = makeTempDir();
    const fakeT3 = createFakeT3Server({ environmentId: 'env-proto' });
    const { origin: t3Origin } = await fakeT3.start();
    const t3Token = makeSignedToken('sess-proto');
    fakeT3.registerToken('sess-proto', t3Token);

    const proj = { id: 'p1', title: 'Alpha', workspaceRoot: '/srv/alpha' };
    fakeT3.projects.set(proj.id, proj);
    fakeT3.threads.set('th-running', {
      id: 'th-running',
      projectId: 'p1',
      title: 'Running',
      status: 'running',
      latestRunId: 'run-r1',
      activeRunId: 'run-r1',
      modelSelection: { instanceId: 'claudeAgent', model: 'claude-opus-5-5' },
      lineage: {},
      createdBy: 'user',
      updatedAt: new Date().toISOString(),
    });
    fakeT3.threads.set('th-int', {
      id: 'th-int',
      projectId: 'p1',
      title: 'Interrupted',
      status: 'interrupted',
      latestRunId: 'run-i1',
      modelSelection: { instanceId: 'claudeAgent', model: 'claude-opus-5-5' },
      lineage: {},
      createdBy: 'user',
      updatedAt: new Date().toISOString(),
    });

    const phoneToken = 'phone-existing';
    const bridgeToken = 'bridge-proto-tok';
    const hub = createHubServer({
      host: '127.0.0.1',
      port: 0,
      stateDir: dir,
      t3Origin,
      bridgeToken,
      bridgeProxyTimeoutMs: 120,
      execFileImpl: fakeCliSession('sess-proto', t3Token),
    });
    hub.state.syncAuth({ pairedHashes: [sha256Hex(phoneToken)] });
    hub.state.syncSnapshot({ unreadThreads: ['th-int'] });

    const { port } = await hub.start();
    const base = `http://127.0.0.1:${port}`;
    try {
      await waitForT3(hub);

      const newPhoneKey = 'phone-just-paired-999';
      let macReceivedAct = 0;
      const mac = await connectFakeMacBridge(port, bridgeToken, {
        onHttp: async (req) => {
          if (req.path === '/pair') {
            return { status: 200, headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ key: newPhoneKey }) };
          }
          if (req.path === '/hello') {
            const ok = req.headers.authorization === `Bearer ${newPhoneKey}` || req.headers.authorization === `Bearer ${phoneToken}`;
            return { status: ok ? 204 : 401 };
          }
          if (req.path === '/act') {
            macReceivedAct += 1;
            await new Promise((r) => setTimeout(r, 250));
            return { status: 200, body: '{}' };
          }
          return { status: 404 };
        },
        onSseOpen: (msg, ws) => {
          ws.sendJson({ type: 'sse_event', id: msg.id, data: JSON.stringify({ key: msg.key, title: 'Mac Live', places: [], rows: [] }) });
        },
      });

      const pairRes = await fetch(`${base}/pair`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'X-Shades': '1' },
        body: JSON.stringify({ code: 'ABCD1234' }),
      });
      assert.equal(pairRes.status, 200);
      assert.equal((await pairRes.json()).key, newPhoneKey);

      const sseController = new AbortController();
      const eventsRes = await fetch(`${base}/events?key=home&page=fresh`, {
        headers: { Authorization: `Bearer ${newPhoneKey}` },
        signal: sseController.signal,
      });
      assert.equal(eventsRes.status, 200);
      const sseReader = eventsRes.body.getReader();

      mac.ws.sendJson({ type: 'auth_sync', pairedHashes: [sha256Hex(phoneToken)] });
      const closedPromise = (async () => {
        for (;;) {
          const { done } = await sseReader.read();
          if (done) return true;
        }
      })();
      assert.equal(await closedPromise, true);
      sseController.abort();

      const beforeDispatches = fakeT3.rpcLog.filter((r) => r.tag === 'orchestration.dispatchCommand').length;
      const slowAct = await fetch(`${base}/act`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${phoneToken}`, 'Content-Type': 'application/json', 'X-Shades': '1' },
        body: JSON.stringify({ act: 'send', key: 't:th-int@threads', text: 'ship once' }),
      });
      assert.equal(slowAct.status, 503);
      assert.equal(macReceivedAct, 1);
      assert.equal(fakeT3.rpcLog.filter((r) => r.tag === 'orchestration.dispatchCommand').length, beforeDispatches);

      mac.ws.sendJson({ type: 'mac_sleeping' });
      await new Promise((r) => setTimeout(r, 40));
      assert.equal(hub.bridge.macAwake, false);

      const actPost = makeActPost(base, phoneToken);

      assert.equal((await actPost({ act: 'carryOn', id: 'th-running' })).status, 409);
      assert.equal((await actPost({ act: 'carryOn', id: 'th-int' })).status, 200);
      assert.equal((await actPost({ act: 'carryOn', id: 'th-int' })).status, 409);

      assert.equal((await actPost({ act: 'seen', key: 't:th-int@threads' })).status, 200);
      assert.equal(hub.state.localReadThreads.has('th-int'), true);

      mac.ws.sendJson({ type: 'snapshot_sync', snapshot: { kittens: [null], unreadThreads: 5, waiting: { approvals: 'bad' } } });
      await new Promise((r) => setTimeout(r, 40));
      assert.equal(hub.bridge.macAwake, true);
      assert.equal(hub.state.localReadThreads.has('th-int'), true);

      mac.ws.sendJson({ type: 'mac_sleeping' });
      await new Promise((r) => setTimeout(r, 40));
      const safeView = buildStandbyPhoneView({ key: 'home', state: hub.state, t3: hub.t3 });
      assert.equal(safeView.macAsleep, true);

      mac.ws.close();
    } finally {
      await hub.stop();
      await fakeT3.stop();
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });

  it('refuses truncated workspace files, aborts oversized PDFs, revokes replaced CLI T3 sessions, and retries Web Push after transient 503', async () => {
    const dir = makeTempDir();
    const fakeT3 = createFakeT3Server({ environmentId: 'env-bound' });
    const { origin } = await fakeT3.start();
    const tok1 = makeSignedToken('sess-old-cli');
    const tok2 = makeSignedToken('sess-new-cli');
    fakeT3.registerToken('sess-old-cli', tok1);
    fakeT3.registerToken('sess-new-cli', tok2);

    let issueCount = 0;
    const auth = new T3AuthClient({
      origin,
      stateDir: dir,
      execFileImpl: async () => {
        issueCount += 1;
        const sid = issueCount === 1 ? 'sess-old-cli' : 'sess-new-cli';
        const token = issueCount === 1 ? tok1 : tok2;
        return { stdout: JSON.stringify({ sessionId: sid, token, expiresAt: new Date(Date.now() + 20 * 86_400_000).toISOString() }) };
      },
    });
    try {
      await auth.getToken();
      await auth.getToken({ forceNew: true });
      await new Promise((r) => setTimeout(r, 40));
      assert.ok(fakeT3.revokedSessions.includes('sess-old-cli'));

      const state = new HubState({ stateDir: dir, bridgeToken: 'bridge-push-retry' });
      const vapid = generateVapidKeyPair();
      const phone = crypto.createECDH('prime256v1');
      phone.generateKeys();
      const pushAuth = toBase64Url(crypto.randomBytes(16));
      state.syncAuth({
        pairedHashes: [],
        vapidPrivateKey: vapid.privateKey,
        vapidPublicKey: vapid.publicKey,
        pushSubscriptions: [
          { endpoint: 'https://web.push.apple.com/retry-test', p256dh: toBase64Url(phone.getPublicKey()), auth: pushAuth },
        ],
      });
      state.syncSnapshot({ notifyFinished: 'on', doNotDisturb: false });

      let attempts = 0;
      let lastBodyLen = 0;
      const dispatcher = new PushDispatcher({
        state,
        sendHttp: async (req) => {
          attempts += 1;
          lastBodyLen = req.body.length;
          return attempts === 1 ? 503 : 201;
        },
      });
      const longTitle = 'A'.repeat(5000);
      const r1 = await dispatcher.notify({ alertId: 'retry-1', kitten: { name: longTitle }, kind: 'finished', openKey: 'threads' });
      assert.equal(r1.sent, 0);
      const r2 = await dispatcher.notify({ alertId: 'retry-1', kitten: { name: longTitle }, kind: 'finished', openKey: 'threads' });
      assert.equal(r2.sent, 1);
      assert.equal(attempts, 2);
      assert.ok(lastBodyLen <= 4096);

      const { T3Client } = await import('../src/t3.mjs');
      const { validateWorkspaceFile } = await import('../src/requests.mjs');
      const t3 = new T3Client({
        origin,
        stateDir: dir,
        fetchImpl: async (url) => {
          if (String(url).includes('/asset/')) {
            return {
              status: 200,
              headers: new Headers({ 'content-length': String(30 * 1024 * 1024) }),
              body: { cancel: async () => {} },
            };
          }
          return fetch(url);
        },
        execFileImpl: async () => ({
          stdout: JSON.stringify({ sessionId: 'sess-new-cli', token: tok2, expiresAt: new Date(Date.now() + 20 * 86_400_000).toISOString() }),
        }),
      });
      t3.projects.set('p-trunc', { id: 'p-trunc', title: 'T', workspaceRoot: '/srv/t' });
      t3.threads.set('th-trunc', { id: 'th-trunc', projectId: 'p-trunc' });
      t3.call = async (method) => {
        if (method === 'projects.readFile') {
          return { relativePath: 'big.json', contents: '{"partial":', byteLength: 11, truncated: true, exists: true };
        }
        if (method === 'assets.createUrl') {
          return { relativeUrl: '/asset/huge.pdf' };
        }
        return {};
      };
      const truncResult = await t3.readWorkspaceFile('th-trunc', validateWorkspaceFile('big.json'));
      assert.equal(truncResult, null);
      const hugePdfResult = await t3.readWorkspaceFile('th-trunc', validateWorkspaceFile('huge.pdf'));
      assert.equal(hugePdfResult, null);

      const refusedCases = [
        { path: 'page.pdf', mime: 'text/html; charset=utf-8' },
        { path: 'page.pdf', mime: 'application/xhtml+xml' },
        { path: 'vector.png', mime: 'image/svg+xml' },
        { path: 'photo.png', mime: 'application/octet-stream' },
        { path: 'doc.pdf', mime: 'text/plain' },
      ];
      for (const { path: relPath, mime } of refusedCases) {
        let cancelled = 0;
        const client = new T3Client({
          origin,
          stateDir: dir,
          fetchImpl: async (url) => {
            if (String(url).includes('/asset/')) {
              return {
                status: 200,
                headers: new Headers({ 'content-type': mime, 'content-length': '64' }),
                body: { cancel: async () => { cancelled += 1; } },
              };
            }
            return fetch(url);
          },
          execFileImpl: async () => ({
            stdout: JSON.stringify({ sessionId: 'sess-new-cli', token: tok2, expiresAt: new Date(Date.now() + 20 * 86_400_000).toISOString() }),
          }),
        });
        client.call = async (method) => (method === 'assets.createUrl' ? { relativeUrl: `/asset/${relPath}` } : {});
        const got = await client.fetchWorkspaceAsset('th-trunc', validateWorkspaceFile(relPath));
        assert.equal(got, null, `${relPath} (${mime}) must be refused`);
        assert.equal(cancelled, 1, `${relPath} (${mime}) must cancel response body`);
      }

      const validBytes = Buffer.from([0x89, 0x50, 0x4e, 0x47]);
      const okClient = new T3Client({
        origin,
        stateDir: dir,
        fetchImpl: async (url) => {
          if (String(url).includes('/asset/')) {
            return {
              status: 200,
              headers: new Headers({ 'content-type': 'image/png', 'content-length': String(validBytes.length) }),
              arrayBuffer: async () => validBytes,
            };
          }
          return fetch(url);
        },
        execFileImpl: async () => ({
          stdout: JSON.stringify({ sessionId: 'sess-new-cli', token: tok2, expiresAt: new Date(Date.now() + 20 * 86_400_000).toISOString() }),
        }),
      });
      okClient.call = async (method) => (method === 'assets.createUrl' ? { relativeUrl: '/asset/ok.png' } : {});
      const okGot = await okClient.fetchWorkspaceAsset('th-trunc', validateWorkspaceFile('ok.png'));
      assert.deepEqual(okGot, validBytes);
    } finally {
      await fakeT3.stop();
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });
});
