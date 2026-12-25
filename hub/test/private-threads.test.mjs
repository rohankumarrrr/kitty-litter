import assert from 'node:assert/strict';
import fs from 'node:fs';
import { after, before, describe, it } from 'node:test';
import { createHubServer } from '../src/server.mjs';
import { sha256Hex } from '../src/state.mjs';
import { createFakeT3Server, makeSignedToken, makeTempDir } from './helpers.mjs';

const PHONE = 'phone-private-tok';
const AT = new Date().toISOString();

const PROJECTS = [
  { id: 'alpha', title: 'Alpha', workspaceRoot: '/srv/alpha', repositoryIdentity: { canonicalKey: 'example.com/alpha' } },
  { id: 'kettle', title: 'Kettle', workspaceRoot: '/srv/kettle', repositoryIdentity: { canonicalKey: 'example.com/kettle' } },
  { id: 'diary', title: 'Diary', workspaceRoot: '/srv/diary', repositoryIdentity: { canonicalKey: 'example.com/diary' } },
  { id: 'garden', title: 'Garden', workspaceRoot: '/srv/garden' },
];

const KITTENS = [
  { id: '/mac/alpha', name: 'Alpha', folder: '/mac/alpha', project: '/mac/alpha', workspace: '/mac/alpha', folderRepositoryKey: 'example.com/alpha', projectRepositoryKey: 'example.com/alpha' },
  { id: '/mac/kettle', name: 'Kettle', folder: '/mac/kettle', project: '/mac/kettle', workspace: '/mac/kettle', folderRepositoryKey: 'example.com/kettle', projectRepositoryKey: 'example.com/kettle' },
].map((kitten) => ({ role: 'Helper', covers: 'Work', planned: false, seesScreen: true, runsOn: 'server', ...kitten }));

const THREADS = {
  'no-kitten-new-tonight': { project: 'garden', title: 'Water plan' },
  'no-kitten-held-back-by-the-mac': { project: 'diary', title: 'Sunday page', mac: { projectPath: '/mac/diary', messages: [] } },
  'no-kitten-the-mac-cant-place': { project: 'garden', title: 'Seed list', mac: { projectPath: '/srv/garden', messages: [] } },
  'no-kitten-sent-by-the-mac': { project: 'garden', title: 'Tool shed', mac: { projectPath: '/mac/garden', messages: [{ id: 'm', kind: 'reply', text: 'Older words' }] } },
  'kitten-in-its-folder': { project: 'alpha', title: 'Alpha: Tidy up' },
  'kitten-in-a-private-folder': { project: 'kettle', title: 'Kettle: Add up' },
  'kitten-by-title-somewhere-unknown': { project: 'garden', title: 'Alpha: Rake leaves' },
  'kitten-held-back-by-the-mac': { project: 'alpha', title: 'Alpha: Kept quiet', mac: { ownerId: '/mac/alpha', projectPath: '/mac/alpha', messages: [] } },
};

describe('What the front door may be told of a thread while the Mac sleeps', { timeout: 20_000 }, () => {
  let dir;
  let t3;
  let hub;
  let base;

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

  async function told(privateFolders) {
    const seen = Object.entries(THREADS).filter(([, thread]) => thread.mac);
    hub.state.syncSnapshot({
      kittens: KITTENS,
      ...(privateFolders ? { privateFolders } : {}),
      listed: Object.fromEntries(seen.map(([id, { title, mac }]) => [id, { id, title, machine: 'server', projectPath: mac.projectPath, ownerId: mac.ownerId }])),
      threads: Object.fromEntries(seen.map(([id, { title, mac }]) => [id, { id, title, machine: 'server', ownerId: mac.ownerId, messages: mac.messages }])),
    });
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
    for (const { title } of Object.values(THREADS)) assert.ok(prompt.includes(title.replace(/^\w+: /, '')), title);
    return Object.keys(THREADS).filter((id) => prompt.includes(`Words of ${id}.`)).sort();
  }

  it('gives the words of no thread the Mac held back, never saw or has in a private folder', async () => {
    assert.deepEqual(await told(['/mac/kettle', '/mac/diary']), ['kitten-in-its-folder', 'no-kitten-sent-by-the-mac']);
  });

  it('knows a private folder however its capitals are written', async () => {
    assert.deepEqual(await told(['/Mac/KETTLE/', '/mac/Alpha']), ['no-kitten-sent-by-the-mac']);
  });

  it('gives nothing for a thread no kitten owns with no list, and with an empty one only what the Mac read itself', async () => {
    const kittens = ['kitten-by-title-somewhere-unknown', 'kitten-in-a-private-folder', 'kitten-in-its-folder'];
    assert.deepEqual(await told([]), [...kittens, 'no-kitten-sent-by-the-mac']);
    assert.deepEqual(await told(null), kittens);
  });
});
