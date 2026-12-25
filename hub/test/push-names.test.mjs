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

const PARTS = {
  'a-subagent': { project: 'garden', title: 'Marmalade label check', lineage: { parentThreadId: 'in-a-kittens-folder', relationshipToParent: 'subagent' } },
  'a-subagents-subagent': { project: 'garden', title: 'Marmalade spelling', lineage: { parentThreadId: 'a-subagent', relationshipToParent: 'subagent' } },
  'a-side-chat': { project: 'garden', title: 'Marmalade aside', lineage: { rootThreadId: 'in-a-kittens-folder', sideChat: true } },
};
const HELPERS = {
  'a-helper': { project: 'alpha', title: 'Alpha: Marmalade helper', createdBy: 'agent' },
  'thread:delegated-task:helper': { project: 'alpha', title: 'Alpha: Marmalade errand', createdBy: 'agent' },
};
const OTHERS = {
  'the-front-door': { project: 'router', title: 'Shades router' },
  'a-helper-you-wrote-to': { project: 'alpha', title: 'Alpha: Marmalade chat', createdBy: 'agent', latestUserAuthoredMessageAt: AT },
  'with-shades': { project: 'garden', title: 'Marmalade errands' },
  'lost-its-parent': { project: 'alpha', title: 'Marmalade orphan', lineage: { parentThreadId: 'gone', relationshipToParent: 'subagent' } },
  'its-own-parent': { project: 'alpha', title: 'Marmalade loop', lineage: { parentThreadId: 'its-own-parent', relationshipToParent: 'subagent' } },
};
const EVERY_THREAD = { ...THREADS, ...PARTS, ...HELPERS, ...OTHERS };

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
    for (const id of ['alpha', 'kettle', 'garden', 'router']) {
      t3.projects.set(id, { id, title: id === 'router' ? 'Shades router' : id, workspaceRoot: `/srv/${id}`, repositoryIdentity: { canonicalKey: `example.com/${id}` } });
    }
    for (const [id, { project, ...shell }] of Object.entries(EVERY_THREAD)) {
      t3.threads.set(id, { id, projectId: project, status: 'running', latestRunId: 'run-1', activeRunId: 'run-1', modelSelection: { instanceId: 'claudeAgent', model: 'm' }, lineage: {}, createdBy: 'user', updatedAt: AT, ...shell });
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
    fromTheMac();
    await hub.start();
    while (!hub.t3.connected || hub.t3.threads.size < Object.keys(EVERY_THREAD).length) await new Promise((next) => hub.t3.once('shell', next));
  });

  after(async () => {
    await hub.stop();
    await t3.stop();
    fs.rmSync(dir, { recursive: true, force: true });
  });

  function fromTheMac(changes = {}) {
    hub.state.syncSnapshot({
      notifyFinished: 'on',
      privateFolders: ['/mac/kettle'],
      kittens: ['Alpha', 'Kettle'].map((name) => {
        const [folder, repository] = [`/mac/${name.toLowerCase()}`, `example.com/${name.toLowerCase()}`];
        return { id: folder, name, folder, project: folder, workspace: folder, planned: false, seesScreen: true, runsOn: 'server', folderRepositoryKey: repository, projectRepositoryKey: repository };
      }),
      listed: { 'with-shades': { id: 'with-shades', title: 'Marmalade errands', machine: 'server', home: 'shades' } },
      ...changes,
    });
  }

  let runs = 1;
  const CHANGES = {
    approval: (run) => ({ pendingRuntimeRequest: { id: `req-${run}`, kind: 'command', createdAt: AT, blocking: true } }),
    question: (run) => ({ pendingRuntimeRequest: { id: `ask-${run}`, kind: 'user_input', createdAt: AT, blocking: true } }),
    finish: () => ({ status: 'completed', activeRunId: null, pendingRuntimeRequest: null }),
    working: () => ({ status: 'running', pendingRuntimeRequest: null }),
  };

  function tellHub(id, change) {
    const run = `run-${runs += 1}`;
    Object.assign(t3.threads.get(id), { activeRunId: run }, CHANGES[change](run), { latestRunId: run });
    t3.broadcastShell({ kind: 'thread.updated', location: 'active', thread: { ...t3.threads.get(id) } });
    return run;
  }

  async function pushesFrom(id, changes, settings = {}) {
    pushes.length = 0;
    fromTheMac(settings);
    let run;
    for (const change of changes) {
      tellHub(id, 'working');
      run = tellHub(id, change);
    }
    while (hub.t3.threads.get(id).latestRunId !== run) await new Promise(setImmediate);
    fromTheMac();
    tellHub('no-kittens', 'working');
    tellHub('no-kittens', 'question');
    const isTheLastOne = (push) => JSON.parse(push).title === 'An agent has a question' && push.includes('hub:no-kittens:');
    while (!pushes.some(isTheLastOne)) await new Promise(setImmediate);
    const said = pushes.filter((push) => !isTheLastOne(push));
    for (const push of said) assert.ok(!push.includes('Marmalade'), `a push says what a thread is called: ${push}`);
    return said.map((push) => JSON.parse(push));
  }

  const EVERY_CHANGE = ['approval', 'question', 'finish'];
  const titles = (said) => said.map((push) => push.title);

  for (const [id, { pushes: expected }] of Object.entries(THREADS)) {
    it(`names only the kitten, never the thread: ${id}`, async () => {
      pushes.length = 0;
      for (const [index, change] of EVERY_CHANGE.entries()) {
        tellHub(id, 'working');
        tellHub(id, change);
        while (pushes.length <= index) await new Promise(setImmediate);
      }
      assert.deepEqual(pushes.map((push) => JSON.parse(push).title), expected);
      for (const push of pushes) assert.ok(!push.includes('Marmalade'), `a push says what a thread is called: ${push}`);
    });
  }

  for (const id of Object.keys(PARTS)) {
    it(`names the kitten whose thread it's part of, and stays quiet when only the part finishes: ${id}`, async () => {
      assert.deepEqual(titles(await pushesFrom(id, EVERY_CHANGE)), ['Alpha needs an approval', 'Alpha has a question']);
    });
  }

  for (const id of Object.keys(HELPERS)) {
    it(`says when a helper needs you and not when it finishes, since it reports to the agent that started it: ${id}`, async () => {
      assert.deepEqual(titles(await pushesFrom(id, EVERY_CHANGE)), ['Alpha needs an approval', 'Alpha has a question']);
    });
  }

  it("says when a helper you've written to finishes", async () => {
    assert.deepEqual(titles(await pushesFrom('a-helper-you-wrote-to', ['finish'])), ['Alpha finished']);
  });

  it('never pushes about the thread that runs the front door', async () => {
    assert.deepEqual(await pushesFrom('the-front-door', EVERY_CHANGE), []);
  });

  it('still says someone needs you when it has lost track of whose part it is', async () => {
    for (const id of ['lost-its-parent', 'its-own-parent']) {
      assert.deepEqual(titles(await pushesFrom(id, EVERY_CHANGE)), ['An agent needs an approval', 'An agent has a question'], id);
    }
  });

  it('opens Activity for what needs you and the thread for what finished', async () => {
    assert.deepEqual((await pushesFrom('in-a-kittens-folder', EVERY_CHANGE)).map((push) => push.key), ['activity', 'activity', 't:in-a-kittens-folder@threads']);
  });

  it("keeps to each channel's own setting", async () => {
    const saidWith = async (channelNotifications, id) => {
      return titles(await pushesFrom(id, EVERY_CHANGE, { channelNotifications })).map((title) => title.replace(/^(Alpha|Kettle|An agent) /, ''));
    };
    const all = ['needs an approval', 'has a question', 'finished'];
    const alpha = (changes) => ({ 'kitten:/mac/alpha': { mac: 'everything', phone: 'everything', muted: false, ...changes } });
    assert.deepEqual(await saidWith(alpha({ muted: true }), 'in-a-kittens-folder'), []);
    assert.deepEqual(await saidWith(alpha({ muted: true }), 'a-subagent'), []);
    assert.deepEqual(await saidWith(alpha({ phone: 'nothing' }), 'in-a-kittens-folder'), []);
    assert.deepEqual(await saidWith(alpha({ phone: 'needsYou' }), 'in-a-kittens-folder'), all.slice(0, 2));
    assert.deepEqual(await saidWith(alpha({ mac: 'nothing' }), 'in-a-kittens-folder'), all);
    assert.deepEqual(await saidWith(alpha({ muted: true }), 'in-a-private-kittens-folder'), all);
    assert.deepEqual(await saidWith({ shades: { mac: 'everything', phone: 'everything', muted: true } }, 'with-shades'), []);
    assert.deepEqual(await saidWith({ shades: { mac: 'everything', phone: 'everything', muted: true } }, 'in-a-kittens-folder'), all);
  });

  it('lets only the kitten you locked to through in Lockdown', async () => {
    const saidIn = async (lockdown, id) => titles(await pushesFrom(id, EVERY_CHANGE, { waiting: { lockdown } }));
    const alphas = ['Alpha needs an approval', 'Alpha has a question', 'Alpha finished'];
    const locked = { kitten: '/mac/alpha' };
    assert.deepEqual(await saidIn(locked, 'in-a-kittens-folder'), alphas);
    assert.deepEqual(await saidIn(locked, 'a-subagent'), alphas.slice(0, 2));
    for (const id of ['in-a-private-kittens-folder', 'with-shades', 'lost-its-parent']) assert.deepEqual(await saidIn(locked, id), [], id);
    assert.deepEqual(await saidIn({ kitten: '/mac/alpha', thread: 'with-shades' }, 'with-shades'), ['An agent needs an approval', 'An agent has a question', 'An agent finished']);
    assert.deepEqual(await saidIn({ kitten: '/mac/gone' }, 'in-a-kittens-folder'), []);
  });
});
