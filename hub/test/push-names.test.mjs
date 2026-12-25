import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import { after, before, describe, it } from 'node:test';
import { decryptPayload, generateVapidKeyPair, toBase64Url } from '../src/push.mjs';
import { createHubServer } from '../src/server.mjs';
import { sha256Hex } from '../src/state.mjs';
import { buildStandbyPhoneView } from '../src/view.mjs';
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
  'thread:delegated-task:by-who-knows': { project: 'alpha', title: 'Alpha: Marmalade lids', createdBy: null },
};
const OTHERS = {
  'the-last-one': { project: 'garden', title: 'Marmalade end' },
  'the-front-door': { project: 'router', title: 'Shades router' },
  'a-helper-you-wrote-to': { project: 'alpha', title: 'Alpha: Marmalade chat', createdBy: 'agent', latestUserAuthoredMessageAt: AT },
  'thread:delegated-task:you-wrote-to': { project: 'alpha', title: 'Alpha: Marmalade jars', createdBy: 'agent', latestUserAuthoredMessageAt: AT },
  'waiting-since-before': { project: 'alpha', title: 'Marmalade wait', pendingRuntimeRequest: { id: 'req-old', kind: 'command', createdAt: AT, blocking: true } },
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
  const everyPush = [];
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
        const push = decryptPayload(request.body, toBase64Url(phone.getPrivateKey()), auth).toString('utf8');
        pushes.push(push);
        everyPush.push(push);
        return 201;
      },
    });
    const vapid = generateVapidKeyPair();
    hub.state.syncAuth({
      pairedHashes: [sha256Hex('made-up phone')],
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
    fail: () => ({ status: 'failed', activeRunId: null, pendingRuntimeRequest: null }),
    working: () => ({ status: 'running', pendingRuntimeRequest: null }),
  };

  function tellHub(id, change) {
    const run = `run-${runs += 1}`;
    Object.assign(t3.threads.get(id), { activeRunId: run }, CHANGES[change](run), { latestRunId: run });
    t3.broadcastShell({ kind: 'thread.updated', location: 'active', thread: { ...t3.threads.get(id) } });
    return run;
  }

  const until = async (isSo) => { while (!isSo()) await new Promise(setImmediate); };

  async function pushesFrom(id, changes, settings = {}) {
    return pushesAfter(async () => {
      for (const change of changes) {
        tellHub(id, 'working');
        tellHub(id, change);
      }
    }, settings);
  }

  async function pushesAfter(happens, settings = {}) {
    pushes.length = 0;
    fromTheMac(settings);
    await happens();
    const run = tellHub('the-last-one', 'working');
    await until(() => hub.t3.threads.get('the-last-one').latestRunId === run);
    await hub.t3.call('server.getConfig');
    await new Promise(setImmediate);
    fromTheMac();
    tellHub('the-last-one', 'question');
    const isTheLastOne = (push) => push.includes('hub:the-last-one:');
    await until(() => pushes.some(isTheLastOne));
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
    for (const id of ['a-helper-you-wrote-to', 'thread:delegated-task:you-wrote-to']) {
      assert.deepEqual(titles(await pushesFrom(id, ['finish'])), ['Alpha finished'], id);
    }
  });

  it('says a kitten needs you when its run fails, as the Mac does', async () => {
    const needsYouOnly = { channelNotifications: { 'kitten:/mac/alpha': { mac: 'everything', phone: 'needsYou', muted: false } } };
    assert.deepEqual(titles(await pushesFrom('in-a-kittens-folder', ['fail'], needsYouOnly)), ['Alpha needs a decision']);
    assert.deepEqual(titles(await pushesFrom('no-kittens', ['fail'])), ['An agent finished']);
    for (const id of [...Object.keys(HELPERS), ...Object.keys(PARTS)]) assert.deepEqual(await pushesFrom(id, ['fail']), [], id);
  });

  describe('about a run whose last words ask you for something', () => {
    const asks = (block) => `All done.\n\n\`\`\`shades-request\n${JSON.stringify(block)}\n\`\`\``;
    const CARDS = {
      ask: { ask: 'Order the jars?', why: 'There are none left.' },
      choose: { choose: 'Which jars?', why: 'They cost the same.', options: [{ label: 'Tall', does: 'Orders tall ones.' }, { label: 'Short', does: 'Orders short ones.' }] },
    };
    const idea = { idea: 'Label the jars', why: 'They look the same.', size: 'An hour' };

    function saidLast(id, reply) {
      const { title, projectId, createdBy } = t3.threads.get(id);
      t3.projections.set(id, {
        thread: { id, title, projectId, createdBy, latestRunId: 'run-said' },
        runs: [{ id: 'run-said', userMessageId: 'm-1', status: 'completed', ordinal: 1, startedAt: AT, completedAt: AT }],
        turnItems: [
          { id: 'turn-item:message:m-1', type: 'user_message', status: 'completed', runId: 'run-said', messageId: 'm-1', text: 'Count the jars', attachments: [], createdBy: 'user', startedAt: AT },
          { id: 'turn-item:said', type: 'assistant_message', status: 'completed', runId: 'run-said', text: reply, startedAt: AT, updatedAt: AT },
        ],
        plans: [],
      });
    }

    async function pushesOnceSaid(id, reply, settings) {
      saidLast(id, reply);
      try {
        return await pushesFrom(id, ['finish'], settings);
      } finally {
        t3.projections.delete(id);
        hub.t3.projections.delete(id);
      }
    }

    for (const [kind, block] of Object.entries(CARDS)) {
      it(`says someone needs you, a helper too, and opens Activity: ${kind}`, async () => {
        for (const id of ['in-a-kittens-folder', ...Object.keys(HELPERS)]) {
          const said = await pushesOnceSaid(id, asks(block));
          assert.deepEqual(said.map(({ title, key }) => [title, key]), [['Alpha needs a decision', 'activity']], id);
        }
      });
    }

    it('says so in a channel set to only what needs you, and has the card there when you open it', async () => {
      const needsYouOnly = { channelNotifications: { 'kitten:/mac/alpha': { mac: 'everything', phone: 'needsYou', muted: false } } };
      saidLast('in-a-kittens-folder', asks(CARDS.ask));
      const said = await pushesFrom('in-a-kittens-folder', ['finish'], needsYouOnly);
      assert.deepEqual(titles(said), ['Alpha needs a decision']);
      const { rows } = buildStandbyPhoneView({ key: 'activity', state: hub.state, t3: hub.t3 });
      assert.ok(rows.some((row) => JSON.stringify(row).includes('Order the jars?')));
      t3.projections.delete('in-a-kittens-folder');
      hub.t3.projections.delete('in-a-kittens-folder');
    });

    it('is only a finish when it has an idea or nothing to ask', async () => {
      for (const reply of [asks(idea), 'All done.']) {
        assert.deepEqual(titles(await pushesOnceSaid('in-a-kittens-folder', reply)), ['Alpha finished']);
        saidLast('a-helper', reply);
        assert.deepEqual(await pushesFrom('a-helper', ['finish']), []);
        assert.equal(hub.t3.projections.has('a-helper'), false);
        t3.projections.delete('a-helper');
      }
    });

    it('is only a finish when the card was in an earlier reply', async () => {
      saidLast('in-a-kittens-folder', asks(CARDS.ask));
      const { runs, turnItems } = t3.projections.get('in-a-kittens-folder');
      runs.push({ ...runs[0], id: 'run-quiet', userMessageId: 'm-2', ordinal: 2 });
      turnItems.push({ ...turnItems[0], id: 'turn-item:message:m-2', runId: 'run-quiet', messageId: 'm-2', text: 'Thanks' });
      assert.deepEqual(titles(await pushesFrom('in-a-kittens-folder', ['finish'])), ['Alpha finished']);
      t3.projections.delete('in-a-kittens-folder');
    });

    it("says nothing for a subagent or when Lockdown is on another kitten's", async () => {
      assert.deepEqual(await pushesOnceSaid('a-subagent', asks(CARDS.ask)), []);
      assert.deepEqual(await pushesOnceSaid('in-a-kittens-folder', asks(CARDS.ask), { waiting: { lockdown: { kitten: '/mac/kettle' } } }), []);
    });
  });

  describe('about more than one thing in a run', () => {
    const wait = (id, request) => {
      Object.assign(t3.threads.get(id), { pendingRuntimeRequest: request && { kind: 'command', createdAt: AT, blocking: true, ...request } });
      t3.broadcastShell({ kind: 'thread.updated', location: 'active', thread: { ...t3.threads.get(id) } });
    };

    it('says each time it needs you, and again when it finishes', async () => {
      const said = await pushesAfter(() => {
        tellHub('in-a-kittens-folder', 'working');
        wait('in-a-kittens-folder', { id: 'req-a' });
        wait('in-a-kittens-folder', null);
        wait('in-a-kittens-folder', { id: 'req-b' });
        wait('in-a-kittens-folder', { id: 'req-c' });
        wait('in-a-kittens-folder', { id: 'ask-d', kind: 'user_input' });
        wait('in-a-kittens-folder', { id: 'ask-d', kind: 'user_input' });
        const thread = t3.threads.get('in-a-kittens-folder');
        Object.assign(thread, CHANGES.finish());
        t3.broadcastShell({ kind: 'thread.updated', location: 'active', thread: { ...thread } });
      });
      assert.deepEqual(titles(said), [...Array(3).fill('Alpha needs an approval'), 'Alpha has a question', 'Alpha finished']);
      assert.equal(new Set(said.map((push) => push.tag)).size, 5);
    });

    it('says so for a thread it first hears of when it needs you, and not for one that was over by then', async () => {
      const hears = (id, changes) => {
        const thread = { ...t3.threads.get('in-a-kittens-folder'), id, latestRunId: `run-${id}`, ...changes };
        t3.threads.set(id, thread);
        t3.broadcastShell({ kind: 'thread.updated', location: 'active', thread });
      };
      const said = await pushesAfter(() => {
        hears('new-and-waiting', { status: 'running', pendingRuntimeRequest: { id: 'req-new', kind: 'command', createdAt: AT, blocking: true } });
        hears('new-and-over', CHANGES.finish());
      });
      assert.deepEqual(titles(said), ['Alpha needs an approval']);
    });

    it('says what came up while T3 was out of reach, and nothing twice', async () => {
      const said = await pushesAfter(async () => {
        tellHub('in-a-kittens-folder', 'working');
        tellHub('in-a-private-kittens-folder', 'working');
        tellHub('no-kittens', 'approval');
        await until(() => pushes.length === 1);
        t3.hangUp();
        Object.assign(t3.threads.get('in-a-kittens-folder'), { pendingRuntimeRequest: { id: 'req-away', kind: 'command', createdAt: AT, blocking: true } });
        Object.assign(t3.threads.get('in-a-private-kittens-folder'), CHANGES.finish());
        await until(() => pushes.length === 3);
      });
      assert.deepEqual(titles(said).sort(), ['Alpha needs an approval', 'An agent needs an approval', 'Kettle finished']);
    });

    it('says nothing about what was already waiting when the hub started', () => {
      assert.ok(hub.t3.threads.get('waiting-since-before').pendingRuntimeRequest);
      assert.ok(!everyPush.some((push) => push.includes('waiting-since-before')));
    });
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

  it("lets the thread the hub started for that kitten through, by that kitten's name, in a folder another kitten shares", async () => {
    hub.state.localLockdownThread = { kittenID: '/mac/kettle', threadID: 'in-a-kittens-folder' };
    try {
      const said = await pushesFrom('in-a-kittens-folder', EVERY_CHANGE, { waiting: { lockdown: { kitten: '/mac/kettle' } } });
      assert.deepEqual(titles(said), ['Kettle needs an approval', 'Kettle has a question', 'Kettle finished']);
    } finally {
      hub.state.localLockdownThread = null;
    }
  });
});
