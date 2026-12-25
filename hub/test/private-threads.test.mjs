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
  'on-the-mac': { title: 'Alpha: At home', runsOnMac: true, mac: { ownerId: '/mac/alpha', projectPath: '/mac/alpha' } },
  'on-the-mac-with-no-kitten': { title: 'Bird bath', runsOnMac: true, mac: { projectPath: '/mac/garden' } },
  'on-the-mac-in-a-private-folder': { title: 'Kettle: At home', runsOnMac: true, mac: { ownerId: '/mac/kettle', projectPath: '/mac/kettle/tea' } },
};
const ON_SERVER = Object.keys(THREADS).filter((id) => !THREADS[id].runsOnMac);
for (const [id, { runsOnMac, mac }] of Object.entries(THREADS)) if (runsOnMac) mac.messages = [{ id: 'm', kind: 'reply', text: `Words of ${id}.` }];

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
    for (const id of ON_SERVER) {
      const { project, title } = THREADS[id];
      t3.threads.set(id, { id, projectId: project, title, status: 'completed', modelSelection: { instanceId: 'claudeAgent', model: 'm' }, lineage: {}, createdBy: 'user', updatedAt: AT });
      t3.projections.set(id, {
        thread: { id, title, projectId: project, createdBy: 'user' },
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
    while (!hub.t3.connected || hub.t3.threads.size < ON_SERVER.length) await new Promise((next) => hub.t3.once('shell', next));
    for (const id of ON_SERVER) await hub.t3.getThreadProjection(id);
  });

  after(async () => {
    await hub.stop();
    await t3.stop();
    fs.rmSync(dir, { recursive: true, force: true });
  });

  function fromTheMac(changes = {}) {
    const seen = Object.entries(THREADS).filter(([, thread]) => thread.mac);
    const machine = (id) => (THREADS[id].runsOnMac ? 'mac' : 'server');
    return {
      kittens: KITTENS,
      privateFolders: PRIVATE,
      listed: Object.fromEntries(seen.map(([id, { title, mac }]) => [id, { id, title, machine: machine(id), projectPath: mac.projectPath, ownerId: mac.ownerId }])),
      threads: Object.fromEntries(seen.filter(([, { mac }]) => mac.messages).map(([id, { title, mac }]) => [id, { id, title, machine: machine(id), ownerId: mac.ownerId, messages: mac.messages }])),
      ...changes,
    };
  }

  const readable = (...ids) => ids.map((id) => {
    const project = PROJECTS.find((known) => known.id === id);
    return { path: project.workspaceRoot, repositories: project.repositoryIdentity ? [project.repositoryIdentity.canonicalKey] : [], otherFolders: [] };
  });

  function withAnswers(mayBeRead = {}, changes = {}) {
    const snapshot = fromTheMac({ readableServerFolders: readable('alpha', 'alpha-copy', 'kettle-2', 'digger', 'tools', 'garden'), ...changes });
    for (const [id, entry] of Object.entries(snapshot.listed)) entry.mayBeRead = id in mayBeRead ? mayBeRead[id] : true;
    return snapshot;
  }

  async function routerPrompt(ids) {
    for (const id of ids) {
      clock += 1000;
      if (hub.t3.threads.has(id)) hub.t3.threads.get(id).updatedAt = new Date(clock).toISOString();
      else if (hub.state.snapshot.listed[id]) hub.state.snapshot.listed[id].updatedAt = clock;
    }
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
    return asked.payload.initialMessage.text;
  }

  async function askShades(ids) {
    const prompt = await routerPrompt(ids);
    for (const id of ids) assert.ok(prompt.includes(THREADS[id].title), THREADS[id].title);
    return ids.filter((id) => prompt.includes(`Words of ${id}.`));
  }

  async function told(snapshot, ids = Object.keys(THREADS)) {
    hub.state.syncSnapshot(snapshot);
    const words = [];
    for (let from = 0; from < ids.length; from += ROSTER) words.push(...await askShades(ids.slice(from, from + ROSTER)));
    return words.sort();
  }

  const ON_MAC = ['on-the-mac', 'on-the-mac-with-no-kitten'];
  const SENT = ['no-kitten-in-capitals-sent-by-the-mac', 'no-kitten-sent-by-the-mac', ...ON_MAC];

  it('gives no words at all with folders in the list and no answers about its threads', async () => {
    assert.deepEqual(await told(fromTheMac()), []);
    assert.deepEqual(await told(fromTheMac({ privateFolders: ['/mac/somewhere-else'] })), []);
  });

  it('gives a kitten its words with an empty list, and a thread no kitten owns only what the Mac sent', async () => {
    assert.deepEqual(await told(fromTheMac({ privateFolders: [] })), [
      'kitten-beside-a-private-folder', 'kitten-by-title-somewhere-unknown', 'kitten-in-a-private-folder', 'kitten-in-a-private-folder-on-the-server', 'kitten-in-its-folder',
      'kitten-in-its-own-folder', 'kitten-in-its-own-private-folder', 'kitten-in-its-private-project', 'kitten-in-its-project', 'kitten-inside-a-private-folder', 'kitten-listed-in-a-private-folder',
      ...SENT, 'on-the-mac-in-a-private-folder',
    ].sort());
  });

  it('counts no kitten the Mac did not send', async () => {
    assert.deepEqual(await told(fromTheMac({ kittens: [], privateFolders: [] })), [...SENT, 'on-the-mac-in-a-private-folder'].sort());
    assert.deepEqual(await told(withAnswers({}, { kittens: [] })), [...SENT, 'no-kitten-since-the-mac-sent-it'].sort());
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
    for (const damaged of [null, '{"privateFolders": [], "kitt', '[]', '7']) {
      const stateDir = makeTempDir();
      if (damaged !== null) fs.writeFileSync(path.join(stateDir, 'snapshot.json'), damaged);
      hub.state.snapshot = new HubState({ stateDir, bridgeToken: 'bridge-private-tok' }).snapshot;
      fs.rmSync(stateDir, { recursive: true, force: true });
      for (let from = 0; from < ON_SERVER.length; from += ROSTER) assert.deepEqual(await askShades(ON_SERVER.slice(from, from + ROSTER)), []);
    }
  });

  const NEW_TONIGHT = ['kitten-beside-a-private-folder', 'kitten-by-title-somewhere-unknown', 'kitten-in-its-folder', 'kitten-in-its-own-folder', 'kitten-in-its-project'];
  const ANSWERED = [...NEW_TONIGHT, 'no-kitten-since-the-mac-sent-it', ...SENT].sort();

  it("goes by the Mac's own answers once it sends them", async () => {
    assert.deepEqual(await told(withAnswers()), ANSWERED);
  });

  it('takes any answer but yes as no, even for a thread whose words the Mac sent', async () => {
    for (const answer of [false, undefined, null, 'true', 1, {}]) {
      const no = Object.fromEntries(Object.keys(THREADS).map((id) => [id, answer]));
      assert.deepEqual(await told(withAnswers(no)), NEW_TONIGHT, String(answer));
    }
    const half = withAnswers();
    delete half.listed['no-kitten-sent-by-the-mac'];
    assert.deepEqual(await told(half), ANSWERED.filter((id) => id !== 'no-kitten-sent-by-the-mac'));
    const { listed, ...unlisted } = withAnswers();
    assert.deepEqual(await told(unlisted, ON_SERVER), []);
    assert.deepEqual(await told({ ...unlisted, listed: Object.fromEntries(Object.keys(listed).map((id) => [id, 7])) }, ON_SERVER), NEW_TONIGHT);
  });

  it('gives the words of a thread on the Mac only when the Mac says so', async () => {
    assert.deepEqual((await told(withAnswers())).filter((id) => THREADS[id].runsOnMac), ON_MAC);
    assert.deepEqual((await told(withAnswers({ 'on-the-mac': false }))).filter((id) => THREADS[id].runsOnMac), ['on-the-mac-with-no-kitten']);
    const nothingThere = withAnswers({}, { readableServerFolders: [] });
    assert.deepEqual(await told(nothingThere), ON_MAC, 'whatever the server has');
    nothingThere.threads['on-the-mac'].messages = [];
    assert.deepEqual(await told(nothingThere), ['on-the-mac-with-no-kitten'], 'and only what the Mac sent');
  });

  const onServer = (ids) => ids.filter((id) => !THREADS[id].runsOnMac);

  it('gives the words of a thread on the server only while its folder is one the Mac says may be read', async () => {
    for (const readableServerFolders of [[], undefined, null, 'yes', {}, [7, null, '/srv/alpha'], [{ path: 7 }, { repositories: ['example.com/alpha'], otherFolders: [] }]]) {
      assert.deepEqual(onServer(await told(withAnswers({}, { readableServerFolders }))), [], JSON.stringify(readableServerFolders));
    }
    const [alpha, garden] = readable('alpha', 'garden');
    assert.ok((await told(withAnswers({}, { readableServerFolders: [garden] }))).includes('kitten-by-title-somewhere-unknown'));
    for (const repositories of [undefined, null, '', 0, [null], [7], [''], ['example.com/alpha']]) {
      assert.deepEqual(onServer(await told(withAnswers({}, { readableServerFolders: [{ ...garden, repositories }] }))), [], JSON.stringify(repositories));
    }
    assert.deepEqual(onServer(await told(withAnswers({}, { readableServerFolders: [{ ...alpha, more: true }] }))), ['kitten-in-its-folder']);
    for (const changed of [{ repositories: ['example.com/kettle'] }, { repositories: undefined }, { repositories: [] }, { repositories: 'example.com/alpha' }, { repositories: ['example.com/alpha', 'example.com/kettle'] },
      { otherFolders: undefined }, { otherFolders: null }, { otherFolders: ['/srv/more'] }, { path: '/srv/alph' }, { path: '/srv/alpha/more' }]) {
      assert.deepEqual(onServer(await told(withAnswers({}, { readableServerFolders: [{ ...alpha, ...changed }] }))), [], JSON.stringify(changed));
    }
  });

  it('gives no words of a project on the server that is no longer as the Mac saw it', async () => {
    const project = hub.t3.projects.get('alpha');
    const { repositoryIdentity } = project;
    const more = [{ path: '/srv/more', name: 'More' }];
    const isTold = async (saw) => (await told(withAnswers({}, { readableServerFolders: [{ ...readable('alpha')[0], ...saw }] }))).includes('kitten-in-its-folder');
    const now = (changes) => {
      delete project.trackedFolders;
      Object.assign(project, { repositoryIdentity }, changes);
    };
    try {
      for (const trackedFolders of [undefined, null, []]) {
        now({ trackedFolders });
        assert.equal(await isTold({}), true, JSON.stringify(trackedFolders));
      }
      for (const changes of [
        { trackedFolders: more }, { trackedFolders: 7 }, { trackedFolders: [{ name: 'More' }] }, { repositoryIdentity: null }, { repositoryIdentity: { canonicalKey: 'example.com/other' } },
        { repositoryIdentity: { ...repositoryIdentity, origin: { canonicalKey: 'example.com/other' } } }, { workspaceRoot: '/srv/moved' },
      ]) {
        now(changes);
        assert.equal(await isTold({}), false, JSON.stringify(changes));
        project.workspaceRoot = '/srv/alpha';
      }
      now({ trackedFolders: 7 });
      assert.equal(await isTold({ otherFolders: null }), false, 'a list neither could read');
      hub.t3.projects.delete('alpha');
      assert.equal(await isTold({ path: undefined, repositories: [] }), false, 'no project at all');
      hub.t3.projects.set('alpha', project);
      now({ trackedFolders: [...more, { path: '/srv/alpha/inside', name: 'Inside', discovered: true }], repositoryIdentity: { ...repositoryIdentity, origin: { canonicalKey: 'example.com/fork' } } });
      const saw = { repositories: ['example.com/alpha', 'example.com/fork'], otherFolders: ['/srv/more', '/srv/alpha/inside'] };
      assert.equal(await isTold(saw), true, 'the Mac saw all of it');
      assert.equal(await isTold({ ...saw, otherFolders: ['/srv/more'] }), false, 'a folder added since');
      assert.equal(await isTold({ ...saw, repositories: ['example.com/alpha'] }), false, 'an origin of its own since');
    } finally {
      now({});
      hub.t3.projects.set('alpha', project);
    }
  });

  it("keeps the words of a private folder's thread whatever the Mac answers", async () => {
    const all = readable(...PROJECTS.map((project) => project.id));
    const kept = ['kitten-in-a-private-folder-on-the-server', 'kitten-listed-in-a-private-folder', 'no-kitten-held-back-by-the-mac', 'on-the-mac-in-a-private-folder'];
    for (const privateFolders of [PRIVATE, ['/Mac/KETTLE/', '/mac/Diary', '/SRV/Pantry']]) {
      const words = await told(withAnswers({}, { privateFolders, readableServerFolders: all }));
      for (const id of kept) assert.ok(!words.includes(id), id);
    }
    const accents = { privateFolders: ['/srv/cafe\u0301'], readableServerFolders: [{ ...readable('alpha')[0], path: '/srv/caf\u00e9' }] };
    const project = hub.t3.projects.get('alpha');
    project.workspaceRoot = '/srv/caf\u00e9';
    try {
      assert.deepEqual(onServer(await told(withAnswers({}, accents))), []);
      assert.deepEqual(onServer(await told(withAnswers({}, { ...accents, privateFolders: PRIVATE }))), ['kitten-in-its-folder']);
    } finally {
      project.workspaceRoot = '/srv/alpha';
    }
  });

  it('knows a private folder by its name in the path of a worktree', async () => {
    const shell = hub.t3.threads.get('kitten-in-its-folder');
    const privateFolders = [...PRIVATE, '/mac/root'];
    try {
      for (const [worktreePath, isTold] of [['/srv/worktrees/KETTLE/one', false], ['/srv/worktrees/alpha/diary', false], ['/srv/worktrees/kettle-notes/one', true],
        ['/home/kettle/worktrees/alpha/one', true], ['/Users/Kettle/alpha', true], ['/home/someone/kettle/one', false], ['/home/kettle/kettle', false], ['/root/kettle', false],
        ['/root/worktrees/alpha', true], ['/home/root/alpha', true], ['/root/root/alpha', false], ['/srv/root/alpha', false], [null, true]]) {
        shell.worktreePath = worktreePath;
        assert.equal((await told(withAnswers({}, { privateFolders }))).includes('kitten-in-its-folder'), isTold, String(worktreePath));
      }
    } finally {
      shell.worktreePath = null;
    }
  });

  it('says nothing of an archived thread, and goes by its folder again once it is brought back', async () => {
    const ids = ['kitten-in-its-folder', 'kitten-in-its-own-folder'];
    const snapshot = withAnswers({}, { readableServerFolders: readable('alpha') });
    hub.state.syncSnapshot(snapshot);
    for (const id of ids) hub.t3.threads.get(id).archivedAt = AT;
    try {
      const prompt = await routerPrompt(ids);
      for (const id of ids) assert.ok(!prompt.includes(`Words of ${id}.`) && !prompt.includes(THREADS[id].title), id);
    } finally {
      for (const id of ids) hub.t3.threads.get(id).archivedAt = null;
    }
    assert.deepEqual(await askShades(ids), ['kitten-in-its-folder']);
  });

  it('reads the same answers, or the same lack of them, after the hub restarts', async () => {
    for (const snapshot of [withAnswers(), withAnswers({ 'no-kitten-sent-by-the-mac': false }), fromTheMac(), fromTheMac({ privateFolders: [] })]) {
      const stateDir = makeTempDir();
      new HubState({ stateDir, bridgeToken: 'bridge-private-tok' }).syncSnapshot(snapshot);
      const restarted = new HubState({ stateDir, bridgeToken: 'bridge-private-tok' }).snapshot;
      fs.rmSync(stateDir, { recursive: true, force: true });
      assert.deepEqual(await told(restarted), await told(snapshot));
    }
  });
});
