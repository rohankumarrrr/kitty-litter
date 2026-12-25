import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import { after, before, describe, it } from 'node:test';
import { decryptPayload, generateVapidKeyPair, toBase64Url } from '../src/push.mjs';
import { createHubServer } from '../src/server.mjs';
import { createFakeT3Server, makeSignedToken, makeTempDir } from './helpers.mjs';

const AT = new Date().toISOString();
const THREADS = {
  'in-a-kittens-folder': { project: 'alpha', title: 'Alpha: Marmalade order', pushes: ['Alpha needs an approval', 'Alpha has a question', 'Alpha finished'] },
  'in-a-private-kittens-folder': { project: 'kettle', title: 'Marmalade sums', pushes: ['Kettle needs an approval', 'Kettle has a question', 'Kettle finished'] },
  'a-kittens-by-title': { project: 'garden', title: 'Alpha: Marmalade seeds', pushes: ['Alpha needs an approval', 'Alpha has a question', 'Alpha finished'] },
  'no-kittens': { project: 'garden', title: 'Marmalade diary', pushes: ['An agent needs an approval', 'An agent has a question', 'An agent finished'] },
};

describe('What a push says on the lock screen while the Mac sleeps', { timeout: 20_000 }, () => {
  let dir;
  let t3;
  let hub;
  let token;
  const pushes = [];
  const phone = crypto.createECDH('prime256v1');
  phone.generateKeys();
  const auth = toBase64Url(crypto.randomBytes(16));

  before(async () => {
    dir = makeTempDir();
    t3 = createFakeT3Server({ environmentId: 'env-push-names' });
    for (const id of ['alpha', 'kettle', 'garden']) {
      t3.projects.set(id, { id, title: id, workspaceRoot: `/srv/${id}`, repositoryIdentity: { canonicalKey: `example.com/${id}` } });
    }
    for (const [id, { project, title }] of Object.entries(THREADS)) {
      t3.threads.set(id, { id, projectId: project, title, status: 'running', latestRunId: 'run-1', activeRunId: 'run-1', modelSelection: { instanceId: 'claudeAgent', model: 'm' }, lineage: {}, createdBy: 'user', updatedAt: AT });
    }
    const { origin } = await t3.start();
    token = makeSignedToken('sess-push-names');
    t3.registerToken('sess-push-names', token);
    hub = createHubServer({
      host: '127.0.0.1',
      port: 0,
      stateDir: dir,
      t3Origin: origin,
      bridgeToken: 'bridge-push-names-tok',
      execFileImpl: async () => ({ stdout: JSON.stringify({ sessionId: 'sess-push-names', token, expiresAt: new Date(Date.now() + 86_400_000 * 20).toISOString() }) }),
      pushSendHttp: async (request) => {
        pushes.push(decryptPayload(request.body, toBase64Url(phone.getPrivateKey()), auth).toString('utf8'));
        return 201;
      },
    });
    const vapid = generateVapidKeyPair();
    hub.state.syncAuth({
      vapidPrivateKey: vapid.privateKey,
      vapidPublicKey: vapid.publicKey,
      pushSubscriptions: [{ endpoint: 'https://web.push.apple.com/names', p256dh: toBase64Url(phone.getPublicKey()), auth }],
    });
    hub.state.syncSnapshot({
      notifyFinished: 'on',
      privateFolders: ['/mac/kettle'],
      kittens: ['Alpha', 'Kettle'].map((name) => {
        const [folder, repository] = [`/mac/${name.toLowerCase()}`, `example.com/${name.toLowerCase()}`];
        return { id: folder, name, folder, project: folder, workspace: folder, planned: false, seesScreen: true, runsOn: 'server', folderRepositoryKey: repository, projectRepositoryKey: repository };
      }),
    });
    await hub.start();
    while (!hub.t3.connected || hub.t3.threads.size < Object.keys(THREADS).length) await new Promise((next) => hub.t3.once('shell', next));
  });

  after(async () => {
    await hub.stop();
    await t3.stop();
    fs.rmSync(dir, { recursive: true, force: true });
  });

  const asks = (id, kind) => ({ pendingRuntimeRequest: { id, kind, createdAt: AT, blocking: true } });
  const STEPS = [
    [asks('req-1', 'command'), 'run-1'],
    [asks('ask-1', 'user_input'), 'run-2'],
    [{ status: 'completed', activeRunId: null, pendingRuntimeRequest: null }, 'run-3'],
  ];

  for (const [id, { title, pushes: expected }] of Object.entries(THREADS)) {
    it(`names only the kitten, never the thread: ${id}`, async () => {
      pushes.length = 0;
      for (const [index, [changes, latestRunId]] of STEPS.entries()) {
        Object.assign(t3.threads.get(id), changes, { latestRunId });
        t3.broadcastShell({ kind: 'thread.updated', location: 'active', thread: { ...t3.threads.get(id) } });
        while (pushes.length <= index) await new Promise(setImmediate);
      }
      assert.deepEqual(pushes.map((push) => JSON.parse(push).title), expected);
      for (const push of pushes) assert.ok(!push.includes('Marmalade'), `the push for "${title}" says what it's called: ${push}`);
    });
  }
});
