import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { after, before, describe, it } from 'node:test';
import { createHubServer } from '../src/server.mjs';
import { HubState, sha256Hex } from '../src/state.mjs';
import { createFakeT3Server, makeSignedToken, makeTempDir } from './helpers.mjs';

const PHONE = 'phone-private-tok';
const AT = new Date().toISOString();
const ROSTER = 10;

const PROJECTS = [
  ['alpha', 'alpha'], ['alpha-copy', 'alpha'], ['kettle', 'kettle'], ['spout', 'spout'], ['kettle-2', 'kettle-2'], ['pantry', 'pantry'],
  ['digger', 'digger'], ['tools', 'tools'], ['clay', 'clay'], ['barrel', 'barrel'], ['diary', 'diary'], ['garden', null],
].map(([id, repository]) => ({
  id, title: id, workspaceRoot: `/srv/${id}`, ...(repository ? { repositoryIdentity: { canonicalKey: `example.com/${repository}` } } : {}),
}));

const kitten = (name, [folder, repository], [project, projectRepository] = [folder, repository]) => ({
  id: folder, name, folder, project, workspace: project, role: 'Helper', covers: 'Work', planned: false, seesScreen: true, runsOn: 'server',
  folderRepositoryKey: `example.com/${repository}`, projectRepositoryKey: `example.com/${projectRepository}`,
});

const KITTENS = [
  kitten('Alpha', ['/mac/alpha', 'alpha']),
  kitten('Kettle', ['/mac/kettle', 'kettle']),
  kitten('Spout', ['/mac/kettle/spout', 'spout']),
  kitten('Teapot', ['/mac/kettle-2', 'kettle-2']),
  kitten('Pantry', ['/mac/pantry', 'pantry']),
  kitten('Digger', ['/mac/digger', 'digger'], ['/mac/tools', 'tools']),
  kitten('Potter', ['/mac/potter', 'clay'], ['/mac/kettle/clay', 'clay']),
  kitten('Cooper', ['/mac/kettle/barrel', 'barrel'], ['/mac/barrel', 'barrel']),
];
const PRIVATE = ['/mac/kettle', '/mac/diary', '/srv/pantry'];

const words = [{ id: 'm', kind: 'reply', text: 'Older words' }];
const THREADS = {
  'no-kitten-new-tonight': { project: 'garden', title: 'Water plan' },
  'no-kitten-held-back-by-the-mac': { project: 'diary', title: 'Sunday page', mac: { projectPath: '/mac/diary', messages: [] } },
  'no-kitten-the-mac-cant-place': { project: 'garden', title: 'Seed list', mac: { projectPath: '/srv/garden', messages: [] } },
  'no-kitten-sent-by-the-mac': { project: 'garden', title: 'Tool shed', mac: { projectPath: '/mac/garden', messages: words } },
  'no-kitten-in-capitals-sent-by-the-mac': { project: 'garden', title: 'ALPHA: Compost', mac: { projectPath: '/mac/garden', messages: words } },
  'no-kitten-in-capitals': { project: 'garden', title: 'ALPHA: Hedges' },
  'no-kitten-since-the-mac-sent-it': { project: 'garden', title: 'Bird table', mac: { ownerId: '/mac/alpha', projectPath: '/mac/garden', messages: words } },
  'kitten-in-its-folder': { project: 'alpha', title: 'Alpha: Tidy up' },
  'kitten-in-its-own-folder': { project: 'digger', title: 'Digger: Plan' },
  'kitten-in-its-project': { project: 'tools', title: 'Digger: Sharpen' },
  'kitten-in-its-private-project': { project: 'clay', title: 'Potter: Glaze' },
  'kitten-in-its-own-private-folder': { project: 'barrel', title: 'Cooper: Bend' },
  'kitten-in-a-private-folder': { project: 'kettle', title: 'Kettle: Add up' },
  'kitten-inside-a-private-folder': { project: 'spout', title: 'Spout: Pour' },
  'kitten-beside-a-private-folder': { project: 'kettle-2', title: 'Teapot: Warm up' },
  'kitten-in-a-private-folder-on-the-server': { project: 'pantry', title: 'Pantry: Stock up' },
  'kitten-listed-in-a-private-folder': { project: 'alpha-copy', title: 'Alpha: Copy', mac: { ownerId: '/mac/alpha', projectPath: '/mac/kettle/alpha' } },
  'kitten-by-title-somewhere-unknown': { project: 'garden', title: 'Alpha: Rake leaves' },
  'kitten-held-back-by-the-mac': { project: 'alpha', title: 'Alpha: Kept quiet', mac: { ownerId: '/mac/alpha', projectPath: '/mac/alpha', messages: [] } },
  'kitten-since-the-mac-held-it-back': { project: 'alpha', title: 'Alpha: Kept too', mac: { projectPath: '/mac/garden', messages: [] } },
};

describe('What the front door may be told of a thread while the Mac sleeps', { timeout: 20_000 }, () => {
  let dir;
  let t3;
  let hub;
  let base;
  let clock = Date.now();

  before(async () => {
    dir = makeTempDir();
    t3 = createFakeT3Server({ environmentId: 'env-private' });
    for (const project of PROJECTS) t3.projects.set(project.id, project);
    for (const [id, { project, title }] of Object.entries(THREADS)) {
      t3.threads.set(id, { id, projectId: project, title, status: 'completed', modelSelection: { instanceId: 'claudeAgent', model: 'm' }, lineage: {}, createdBy: 'user', updatedAt: AT });
      t3.projections.set(id, {
        thread: { title, projectId: project, createdBy: 'user' },
        runs: [{ id: 'r', userMessageId: 'u', status: 'completed', ordinal: 1, startedAt: AT, completedAt: AT }],
        turnItems: [
          { id: 'u', type: 'user_message', runId: 'r', messageId: 'u', createdBy: 'user', text: 'Go on', startedAt: AT },
          { id: 'a', type: 'assistant_message', runId: 'r', text: `Words of ${id}.`, startedAt: AT },
        ],
        plans: [],
      });
    }
    const { origin } = await t3.start();
    const token = makeSignedToken('sess-private');
    t3.registerToken('sess-private', token);
    hub = createHubServer({
      host: '127.0.0.1',
      port: 0,
      stateDir: dir,
      t3Origin: origin,
      bridgeToken: 'bridge-private-tok',
      localKittens: [kitten('Alpha', ['/srv/alpha', 'alpha']), kitten('Kettle', ['/srv/kettle', 'kettle'])],
      execFileImpl: async () => ({ stdout: JSON.stringify({ sessionId: 'sess-private', token, expiresAt: new Date(Date.now() + 86_400_000 * 20).toISOString() }) }),
    });
    hub.state.syncAuth({ pairedHashes: [sha256Hex(PHONE)] });
    const { port } = await hub.start();
    base = `http://127.0.0.1:${port}`;
    while (!hub.t3.connected || hub.t3.threads.size < Object.keys(THREADS).length) await new Promise((next) => hub.t3.once('shell', next));
    for (const id of Object.keys(THREADS)) await hub.t3.getThreadProjection(id);
  });

  after(async () => {
    await hub.stop();
    await t3.stop();
    fs.rmSync(dir, { recursive: true, force: true });
  });

  function fromTheMac(changes = {}) {
    const seen = Object.entries(THREADS).filter(([, thread]) => thread.mac);
    return {
      kittens: KITTENS,
      privateFolders: PRIVATE,
      listed: Object.fromEntries(seen.map(([id, { title, mac }]) => [id, { id, title, machine: 'server', projectPath: mac.projectPath, ownerId: mac.ownerId }])),
      threads: Object.fromEntries(seen.filter(([, { mac }]) => mac.messages).map(([id, { title, mac }]) => [id, { id, title, machine: 'server', ownerId: mac.ownerId, messages: mac.messages }])),
      ...changes,
    };
  }

  async function askShades(ids) {
    for (const id of ids) hub.t3.threads.get(id).updatedAt = new Date(clock += 1000).toISOString();
    const launched = t3.rpcLog.length;
    const response = await fetch(`${base}/act`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${PHONE}`, 'Content-Type': 'application/json', 'X-Shades': '1' },
      body: JSON.stringify({ act: 'send', key: 'shades', text: 'How is it going?' }),
    });
    assert.equal(response.status, 200);
    let asked;
    while (!asked) {
      await new Promise(setImmediate);
      asked = t3.rpcLog.slice(launched).find((call) => call.tag === 'orchestration.launchThread' && call.payload.title === 'Shades router');
    }
    const prompt = asked.payload.initialMessage.text;
    for (const id of ids) assert.ok(prompt.includes(THREADS[id].title), THREADS[id].title);
    return ids.filter((id) => prompt.includes(`Words of ${id}.`));
  }

  async function told(snapshot) {
    hub.state.syncSnapshot(snapshot);
    const ids = Object.keys(THREADS);
    const words = [];
    for (let from = 0; from < ids.length; from += ROSTER) words.push(...await askShades(ids.slice(from, from + ROSTER)));
    return words.sort();
  }

  const SENT = ['no-kitten-in-capitals-sent-by-the-mac', 'no-kitten-sent-by-the-mac'];

  it('gives only the words of threads the Mac sent or that sit in a folder that is not private', async () => {
    assert.deepEqual(await told(fromTheMac()), ['kitten-beside-a-private-folder', 'kitten-in-its-folder', 'kitten-in-its-own-folder', 'kitten-in-its-project', ...SENT]);
  });

  it('knows a private folder however its capitals are written', async () => {
    assert.deepEqual(await told(fromTheMac({ privateFolders: ['/Mac/KETTLE/', '/mac/Alpha', '/mac/kettle-2', '/mac/pantry'] })), ['kitten-in-its-own-folder', 'kitten-in-its-project', ...SENT]);
  });

  it('gives a kitten its words with an empty list, and a thread no kitten owns only what the Mac sent', async () => {
    assert.deepEqual(await told(fromTheMac({ privateFolders: [] })), [
      'kitten-beside-a-private-folder', 'kitten-by-title-somewhere-unknown', 'kitten-in-a-private-folder', 'kitten-in-a-private-folder-on-the-server', 'kitten-in-its-folder',
      'kitten-in-its-own-folder', 'kitten-in-its-own-private-folder', 'kitten-in-its-private-project', 'kitten-in-its-project', 'kitten-inside-a-private-folder', 'kitten-listed-in-a-private-folder', ...SENT,
    ]);
  });

  it('counts no kitten the Mac did not send', async () => {
    assert.deepEqual(await told(fromTheMac({ kittens: [], privateFolders: [] })), SENT);
    assert.deepEqual(await told(fromTheMac({ kittens: [] })), SENT);
  });

  for (const [what, privateFolders] of Object.entries({
    'no list': undefined,
    'something that is not a list': '/mac/kettle',
    'a list with something in it that is not a folder': ['/mac/kettle', 7],
    'a list with half a path in it': ['/mac/kettle', 'diary'],
  })) {
    it(`gives no words at all with ${what}`, async () => {
      assert.deepEqual(await told(fromTheMac({ privateFolders })), []);
    });
  }

  it('gives no words at all with no snapshot or a damaged one', async () => {
    assert.deepEqual(await told({}), []);
    for (const damaged of [null, '{"privateFolders": [], "kitt', '[]', '7']) {
      const stateDir = makeTempDir();
      if (damaged !== null) fs.writeFileSync(path.join(stateDir, 'snapshot.json'), damaged);
      hub.state.snapshot = new HubState({ stateDir, bridgeToken: 'bridge-private-tok' }).snapshot;
      fs.rmSync(stateDir, { recursive: true, force: true });
      assert.deepEqual(await askShades(Object.keys(THREADS).slice(0, ROSTER)), []);
      assert.deepEqual(await askShades(Object.keys(THREADS).slice(ROSTER)), []);
    }
  });
});
