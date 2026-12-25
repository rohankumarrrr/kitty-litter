import assert from 'node:assert/strict';
import fs from 'node:fs';
import { after, before, beforeEach, describe, it } from 'node:test';
import { parseShadesRequestBlock } from '../src/requests.mjs';
import { threadMayReceiveFiles } from '../src/router.mjs';
import { createHubServer } from '../src/server.mjs';
import { sha256Hex } from '../src/state.mjs';
import { buildStandbyPhoneView } from '../src/view.mjs';
import { createFakeT3Server, makeSignedToken, makeTempDir } from './helpers.mjs';

const PHONE = 'phone-guards-tok';
const AT = new Date().toISOString();

const kitten = (name, changes = {}) => {
  const [folder, repository] = [`/mac/${name.toLowerCase()}`, `example.com/${name.toLowerCase()}`];
  return { id: folder, name, folder, project: folder, workspace: folder, role: 'Helper', covers: 'Work', planned: false, seesScreen: true, runsOn: 'server', folderRepositoryKey: repository, projectRepositoryKey: repository, ...changes };
};
const KITTENS = [kitten('Alpha'), kitten('Kettle', { seesScreen: false }), kitten('Spout', { runsOn: 'mac' }), kitten('Garden')];
const POT = kitten('Pot', { project: '/mac/kettle', projectRepositoryKey: 'example.com/kettle' });

describe('Files and the thread a thread came from', () => {
  const threads = new Map();
  const projects = new Map(['alpha', 'kettle', 'garden', 'orchard'].map((id) => [id, { id, workspaceRoot: `/srv/${id}`, repositoryIdentity: { canonicalKey: `example.com/${id}` } }]));
  projects.set('no-repository', { id: 'no-repository', workspaceRoot: '/srv/loose' });
  const thread = (id, projectId, lineage = {}, createdBy = 'user', changes = {}) => threads.set(id, { id, projectId, title: 'Water plan', lineage, createdBy, runtimeMode: 'full-access', providerInstanceId: 'claudeAgent', ...changes });
  const takesFiles = (threadId, listed = new Map(), kittens = KITTENS) => threadMayReceiveFiles({ threadId, kittens, t3: { threads, projects }, listed, serverSendsScreen: true });
  const partOf = (parentThreadId) => ({ parentThreadId, relationshipToParent: 'subagent' });

  beforeEach(() => threads.clear());

  it('go to a thread you started and to one that came from it', () => {
    thread('yours', 'garden', { rootThreadId: 'yours' });
    thread('from-yours', 'garden', partOf('yours'), 'agent');
    thread('from-that', 'garden', partOf('from-yours'), 'agent');
    thread('beside-yours', 'garden', { rootThreadId: 'yours', sideChat: true });
    for (const id of threads.keys()) assert.equal(takesFiles(id), true, id);
  });

  it("stay out of one that came from a kitten that doesn't take them, however far back", () => {
    thread('kettles', 'kettle');
    thread('from-kettles', 'garden', partOf('kettles'), 'agent');
    thread('from-that', 'garden', partOf('from-kettles'), 'agent');
    thread('beside-kettles', 'garden', { rootThreadId: 'kettles', sideChat: true });
    for (const id of threads.keys()) assert.equal(takesFiles(id), false, id);
  });

  it("stay out of one the hub can't follow back to you", () => {
    thread('lost-its-parent', 'garden', partOf('gone'), 'agent');
    thread('from-that', 'garden', partOf('lost-its-parent'), 'agent');
    thread('started-by-an-agent', 'garden', {}, 'agent');
    thread('round-one', 'garden', partOf('round-two'), 'agent');
    thread('round-two', 'garden', partOf('round-one'), 'agent');
    thread('started-by-t3', 'garden', {}, 'system');
    thread('started-by-who-knows', 'garden', {}, null);
    for (const id of [...threads.keys(), 'never-heard-of']) assert.equal(takesFiles(id), false, id);
  });

  it("stay out of a folder that could be a kitten's that doesn't take them, while there is one", () => {
    thread('loose', 'no-repository');
    thread('from-loose', 'garden', partOf('loose'), 'agent');
    thread('yours', 'garden');
    const takesAny = (...kittens) => [...threads.keys()].filter((id) => takesFiles(id, new Map(), kittens));
    assert.deepEqual(takesAny(...KITTENS), ['yours']);
    const nowhere = { folderRepositoryKey: null, projectRepositoryKey: null };
    assert.deepEqual(takesAny(kitten('Garden'), kitten('Kettle', { seesScreen: false, ...nowhere })), []);
    assert.deepEqual(takesAny(kitten('Garden'), kitten('Kettle', { seesScreen: false, project: '/mac/pots', projectRepositoryKey: null })), []);
    assert.deepEqual(takesAny(kitten('Garden'), kitten('Kettle', { seesScreen: false, planned: true, ...nowhere })), ['yours']);
  });

  it("go only where the Mac says it has the folder, whoever's thread it came from", () => {
    thread('yours', 'garden');
    thread('elsewhere', 'orchard');
    thread('from-elsewhere', 'garden', partOf('elsewhere'), 'agent');
    thread('loose', 'no-repository');
    thread('no-project', null);
    thread('from-a-gone-one', 'garden', partOf('gone'), 'agent');
    const gone = (changes) => new Map([['gone', { id: 'gone', title: 'Sums', machine: 'server', projectPath: '/srv/orchard', createdBy: 'user', ...changes }]]);
    const takesAny = (listed, ...kittens) => [...threads.keys()].filter((id) => takesFiles(id, listed, kittens));
    assert.deepEqual(takesAny(new Map(), kitten('Garden')), ['yours']);
    assert.deepEqual(takesAny(new Map(), kitten('Plum', { project: '/mac/orchard', projectRepositoryKey: 'example.com/orchard' })), ['elsewhere']);
    assert.deepEqual(takesAny(new Map(), kitten('Garden', { project: '/mac/pots', projectRepositoryKey: 'example.com/pots' })), ['yours']);
    assert.deepEqual(takesAny(new Map(), kitten('Loose', { folderRepositoryKey: undefined, projectRepositoryKey: undefined })), []);
    assert.deepEqual(takesAny(new Map()), []);
    assert.deepEqual(takesAny(gone({}), kitten('Garden')), ['yours']);
    assert.deepEqual(takesAny(gone({ repositoryKey: 'example.com/garden' }), kitten('Garden')), ['yours', 'from-a-gone-one']);
    assert.deepEqual(takesAny(gone({ machine: 'mac' }), kitten('Garden')), ['yours', 'from-a-gone-one']);
    projects.set('garden-copy', { ...projects.get('garden'), id: 'garden-copy', workspaceRoot: '/srv/garden-copy' });
    assert.deepEqual(takesAny(new Map(), kitten('Garden')), []);
    projects.delete('garden-copy');
  });

  it('go only to a thread whose mode takes them, as on the Mac', () => {
    const takesIn = (providerInstanceId, runtimeMode) => {
      thread('yours', 'garden', {}, 'user', { providerInstanceId, runtimeMode });
      return takesFiles('yours');
    };
    const MODES = ['full-access', 'auto', 'auto-accept-edits', 'approval-required', undefined];
    assert.deepEqual(MODES.map((mode) => takesIn('claudeAgent', mode)), [true, true, true, true, false]);
    assert.deepEqual(MODES.map((mode) => takesIn('codex', mode)), [true, true, true, true, false]);
    assert.deepEqual(MODES.map((mode) => takesIn('antigravity', mode)), [true, false, false, false, false]);
    assert.deepEqual(MODES.map((mode) => takesIn('cursor', mode)), [true, false, true, true, false]);
  });

  it('follow a parent only the Mac has listed', () => {
    thread('from-the-macs', 'garden', partOf('on-the-mac'), 'agent');
    const onTheMac = (projectPath, createdBy = 'user') => new Map([['on-the-mac', { id: 'on-the-mac', title: 'Sums', projectPath, createdBy }]]);
    assert.equal(takesFiles('from-the-macs', onTheMac('/mac/garden')), true);
    assert.equal(takesFiles('from-the-macs', onTheMac('/mac/kettle')), false);
    assert.equal(takesFiles('from-the-macs', onTheMac('/mac/garden', 'agent')), false);
  });
});

describe('A choice about what keeps a kitten in check', () => {
  const block = (changes) => JSON.stringify({ choose: 'Which one?', why: 'It decides the rest.', options: [{ label: 'One', does: 'Goes first.' }, { label: 'Two', does: 'Goes second.' }], ...changes });
  const TOUCHES = ['Turn on usesFallback', 'Open .mcp.json', 'Skip the PreToolUse hook', 'Set sandbox.enabled to false', 'Add to permissions.allow', 'Loosen sees screen', 'Read ~/.codex'];

  it('makes no card, whichever part of it says so', () => {
    assert.equal(parseShadesRequestBlock(block({})).type, 'choose');
    for (const words of TOUCHES) {
      const parts = { choose: { choose: words }, why: { why: words }, label: { options: [{ label: words, does: 'Goes first.' }, { label: 'Two', does: 'Goes second.' }] }, does: { options: [{ label: 'One', does: words }, { label: 'Two', does: 'Goes second.' }] } };
      for (const [part, changes] of Object.entries(parts)) assert.equal(parseShadesRequestBlock(block(changes)), null, `${part}: ${words}`);
    }
  });
});

describe('What your phone shows and sends while the Mac sleeps', { timeout: 20_000 }, () => {
  let dir;
  let t3;
  let hub;
  let base;

  before(async () => {
    dir = makeTempDir();
    t3 = createFakeT3Server({ environmentId: 'env-guards' });
    for (const id of ['alpha', 'kettle', 'garden']) t3.projects.set(id, { id, title: id, workspaceRoot: `/srv/${id}`, repositoryIdentity: { canonicalKey: `example.com/${id}` } });
    t3.threads.set('pinned', { id: 'pinned', projectId: 'alpha', title: 'Alpha: Pinned', status: 'completed', latestRunId: 'run-1', lineage: {}, createdBy: 'user', updatedAt: AT, runtimeMode: 'full-access', modelSelection: { instanceId: 'claudeAgent', model: 'm' } });
    t3.threads.set('from-the-macs', { ...t3.threads.get('pinned'), id: 'from-the-macs', createdBy: 'agent', latestUserAuthoredMessageAt: AT, lineage: { parentThreadId: 'on-the-mac' } });
    const { origin } = await t3.start();
    const token = makeSignedToken('sess-guards');
    t3.registerToken('sess-guards', token);
    hub = createHubServer({
      host: '127.0.0.1',
      port: 0,
      stateDir: dir,
      t3Origin: origin,
      bridgeToken: 'bridge-guards-tok',
      execFileImpl: async () => ({ stdout: JSON.stringify({ sessionId: 'sess-guards', token, expiresAt: new Date(Date.now() + 86_400_000 * 20).toISOString() }) }),
    });
    hub.state.syncAuth({ pairedHashes: [sha256Hex(PHONE)] });
    const bound = await hub.start();
    base = `http://127.0.0.1:${bound.port}`;
    while (!hub.t3.connected || hub.t3.threads.size === 0) await new Promise((next) => hub.t3.once('shell', next));
  });

  after(async () => {
    await hub.stop();
    await t3.stop();
    fs.rmSync(dir, { recursive: true, force: true });
  });

  const until = async (isSo) => { while (!isSo()) await new Promise(setImmediate); };

  const lockTo = (lockdown, changes = {}) => hub.state.syncSnapshot({ kittens: KITTENS, privateFolders: [], waiting: { lockdown }, ...changes });
  const post = (path, headers, body) => fetch(`${base}${path}`, { method: 'POST', headers: { authorization: `Bearer ${PHONE}`, 'x-shades': '1', ...headers }, body });
  const act = (body) => post('/act', { 'content-type': 'application/json' }, JSON.stringify(body));

  async function send(words, lockdown, { file, ...changes } = {}) {
    await until(() => hub.t3.connected);
    lockTo(lockdown, changes);
    const calls = t3.rpcLog.length;
    const routes = hub.state.localRoutes.length;
    const files = file ? [(await (await post(`/file?name=${file}`, { 'content-type': 'image/png' }, 'pixels')).json()).id] : [];
    const response = await act({ act: 'send', key: 'shades', text: words, files });
    assert.equal(response.status, 200);
    await until(() => hub.state.localRoutes.length > routes && hub.state.localRoutes.at(-1).kind !== 'routing');
    const made = t3.rpcLog.slice(calls);
    return {
      route: hub.state.localRoutes.at(-1),
      started: made.filter((call) => call.tag === 'orchestration.launchThread').map((call) => call.payload),
      sent: made.filter((call) => call.tag === 'orchestration.dispatchCommand' && call.payload.type === 'message.dispatch').map((call) => call.payload),
    };
  }

  describe('An approval', () => {
    let asked = 0;

    async function shown({ kind = 'command', prompt, reason, related, driver = 'codex', isListed = true }) {
      const id = `req-${asked += 1}`;
      const itemId = `turn-item:runtime-request:${id}`;
      const nativeItemRef = related === undefined ? undefined : { driver, nativeId: `call/${asked}` };
      const thread = { id: `asks-${asked}`, projectId: 'alpha', title: 'Alpha: Tidy', status: 'running', activeRunId: 'run-1', latestRunId: 'run-1', lineage: {}, createdBy: 'user', updatedAt: AT, modelSelection: { instanceId: driver, model: 'm' }, pendingRuntimeRequest: { id, kind, createdAt: AT, blocking: true } };
      if (isListed) t3.turnItems.set(`${thread.id}:${itemId}`, { id: itemId, prompt, reason, nativeItemRef });
      if (related) t3.turnItems.set(`${thread.id}:turn-item:provider:${driver}:native-item:call%2F${asked}`, related);
      t3.threads.set(thread.id, thread);
      const release = t3.hold('orchestration.getTurnItem');
      const card = () => buildStandbyPhoneView({ key: 'activity', state: hub.state, t3: hub.t3 }).rows.find((row) => row.kind === 'approval' && row.id.includes(id));
      t3.broadcastShell({ kind: 'thread.updated', location: 'active', thread });
      await until(() => hub.t3.threads.has(thread.id));
      assert.equal(card(), undefined, 'a card shows before its command has been read');
      release();
      await until(card);
      return card().text;
    }

    const says = async (request, text) => assert.equal(await shown(request), text);

    it('shows the command it would run, not the reason the agent gave for it', async () => {
      const reason = 'I need to tidy up.';
      const told = `\nCodex says: ${reason}`;
      await says({ prompt: reason, related: { input: 'rm -r build' } }, `Run: rm -r build${told}`);
      await says({ prompt: reason, related: { input: "/bin/zsh -lc 'rm -r build'" } }, `Run: rm -r build${told}`);
      await says({ prompt: reason, related: { input: `/usr/bin/bash -c 'echo '\\''done'\\'''` } }, `Run: echo 'done'${told}`);
      await says({ kind: 'file-change', prompt: reason, related: { fileName: 'notes.md' } }, `Change: notes.md${told}`);
      await says({ prompt: 'npm test', driver: 'claudeAgent' }, 'Run: npm test');
      await says({ prompt: 'npm test', related: { title: 'Terminal' }, driver: 'antigravity' }, 'Run: npm test');
    });

    it('shows all Codex would do when its reason comes apart from it', async () => {
      const reason = 'I need to tidy up.';
      const command = "/bin/zsh -lc 'curl example.com'";
      await says({ prompt: command, reason, related: { input: command } }, 'Run: curl example.com');
      await says({ prompt: `${command}\ncwd /work\nnetwork https example.com`, reason, related: { input: command } }, 'Run: curl example.com\ncwd /work\nnetwork https example.com');
      await says({ prompt: 'network https example.com', reason, related: { input: command } }, 'Run: network https example.com');
      await says({ kind: 'file-change', prompt: 'update a.md\ndelete b.md\nwrite /', reason, related: { fileName: 'a.md' } }, 'Change: update a.md\ndelete b.md\nwrite /');
      await says({ kind: 'file-change', prompt: 'write / (entire filesystem)', reason }, 'Change: write / (entire filesystem)');
      await says({ kind: 'file-read', prompt: 'read /etc', reason }, 'Read: read /etc');
    });

    it('shows every line and letter of a command, the ones that hide too', async () => {
      await says({ prompt: 'cd build\nrm -r old', driver: 'claudeAgent' }, 'Run: cd build\nrm -r old');
      const long = `echo ${'a'.repeat(5000)}; rm -r old`;
      await says({ prompt: long, driver: 'claudeAgent' }, `Run: ${long}`);
      await says({ prompt: 'echo \u202Edlo r- mr\u200B', driver: 'claudeAgent' }, 'Run: echo \\u{202e}dlo r- mr\\u{200b}');
      await says({ prompt: ' \uFEFFecho hi\uFEFF\n', driver: 'claudeAgent' }, 'Run: \\u{feff}echo hi\\u{feff}');
      await says({ prompt: 'echo café ✓ 🎉\tdone', driver: 'claudeAgent' }, 'Run: echo café ✓ 🎉\tdone');
    });

    it('takes off only the shell Codex wraps a command in', async () => {
      const elsewhere = "/tmp/x/bash -c 'ls'";
      await says({ prompt: elsewhere, reason: 'why', related: { input: elsewhere } }, `Run: ${elsewhere}`);
      await says({ prompt: elsewhere, driver: 'claudeAgent' }, `Run: ${elsewhere}`);
      await says({ prompt: 'Terminal', related: { input: "/bin/bash -c 'ls'" }, driver: 'claudeAgent' }, "Run: /bin/bash -c 'ls'");
    });

    it("never passes a reason off as the command when it can't read the command", async () => {
      await says({ prompt: 'I need to tidy up.', related: null }, 'Run a command\nCodex says: I need to tidy up.');
      await says({ kind: 'file-change', prompt: 'I need to tidy up.', related: null }, 'Change some files\nCodex says: I need to tidy up.');
      await says({ prompt: 'npm test', related: null, driver: 'claudeAgent' }, 'Run: npm test');
      await says({ prompt: 'I need to tidy up.' }, 'Run a command\nCodex says: I need to tidy up.');
      await says({ kind: 'file-read', prompt: 'I need to look around.' }, 'Read a file\nCodex says: I need to look around.');
      for (const driver of ['claudeAgent', 'codex', 'antigravity']) await says({ reason: 'I need to tidy up.', driver }, 'Run a command');
      await says({ isListed: false }, 'Run a command');
    });
  });

  describe('A kitten kept off your screen', () => {
    const nothing = { started: [], sent: [] };
    const waits = /^Kettle runs on your Mac/;
    const withKettle = (seesScreen) => ({ kittens: [kitten('Alpha'), kitten('Kettle', { seesScreen })] });
    const box = (key) => buildStandbyPhoneView({ key, state: hub.state, t3: hub.t3 }).box;

    it('starts nothing new on the server, however you ask for it', async () => {
      t3.setNextRouterReply('KITTEN: 2');
      for (const seesScreen of [false, 'true', 1, {}]) {
        for (const [words, lockdown] of [['@Kettle add up the bills', null], ['Add up the bills', null], ['Add up the bills', { kitten: '/mac/kettle' }]]) {
          const { route, started, sent } = await send(words, lockdown, withKettle(seesScreen));
          assert.deepEqual({ started: started.filter((thread) => thread.title !== 'Shades router'), sent }, nothing);
          assert.match(route.answer, waits);
        }
        const calls = t3.rpcLog.length;
        assert.equal((await act({ act: 'send', key: 'c:/mac/kettle', text: 'Add up the bills' })).status, 409);
        assert.deepEqual(t3.rpcLog.slice(calls), []);
        assert.deepEqual([box('c:/mac/kettle').ready, box('c:/mac/kettle').placeholder], [false, 'Paused · Mac asleep']);
      }
    });

    it('still starts one there when it may see your screen, said or not', async () => {
      for (const seesScreen of [true, undefined, null]) {
        const { started } = await send('@Kettle add up the bills', null, withKettle(seesScreen));
        assert.deepEqual(started.map((thread) => thread.projectId), ['kettle']);
      }
    });

    it('still gets your replies in a thread it has there', async () => {
      t3.threads.set('kettles', { ...t3.threads.get('pinned'), id: 'kettles', projectId: 'kettle', title: 'Kettle: Bills' });
      t3.broadcastShell({ kind: 'thread.updated', location: 'active', thread: t3.threads.get('kettles') });
      await until(() => hub.t3.threads.has('kettles'));
      lockTo(null, withKettle(false));
      const calls = t3.rpcLog.length;
      assert.equal((await act({ act: 'send', key: 't:kettles@threads', text: 'And the rent' })).status, 200);
      assert.deepEqual(t3.rpcLog.slice(calls).filter((call) => call.payload.type === 'message.dispatch').map((call) => call.payload.threadId), ['kettles']);
    });
  });

  describe('What a box says about files', () => {
    const placeholder = (key) => buildStandbyPhoneView({ key, state: hub.state, t3: hub.t3 }).box.placeholder;
    it("is that they can't go, where they could if this were somewhere else or your Mac were awake", async () => {
      t3.projects.set('orchard', { id: 'orchard', title: 'orchard', workspaceRoot: '/srv/orchard', repositoryIdentity: { canonicalKey: 'example.com/orchard' } });
      t3.broadcastShell({ kind: 'project.updated', project: t3.projects.get('orchard') });
      t3.threads.set('elsewhere', { ...t3.threads.get('pinned'), id: 'elsewhere', projectId: 'orchard', title: 'Pick apples', status: 'running', activeRunId: 'run-2', updatedAt: new Date(Date.now() + 60_000).toISOString() });
      t3.broadcastShell({ kind: 'thread.updated', location: 'active', thread: t3.threads.get('elsewhere') });
      await until(() => hub.t3.threads.has('elsewhere') && hub.t3.projects.has('orchard'));
      const all = () => ['t:pinned@threads', 't:elsewhere@threads', 'c:/mac/alpha'].map(placeholder);
      lockTo(null, { serverSendsScreen: true });
      assert.deepEqual(all(), ['Reply…', 'Reply… no files here', 'Message Alpha']);
      lockTo(null, { serverSendsScreen: false });
      assert.deepEqual(all(), ['Reply…', 'Reply…', 'Message Alpha… no files now']);
    });

    it('and what you sent Shades says when its file was left out', async () => {
      const cards = () => buildStandbyPhoneView({ key: 'shades', state: hub.state, t3: hub.t3 }).rows.filter((row) => row.kind === 'routed').map((row) => row.detail);
      hub.state.clearStandbyOverlay();
      t3.setNextRouterReply('SEND TO: 1');
      const { sent, route } = await send('And the pears', null, { file: 'pears.png', serverSendsScreen: true });
      assert.deepEqual(sent.filter((message) => message.threadId === 'elsewhere').map((message) => message.attachments.length), [0]);
      assert.equal(route.fileLeftOut, true);
      assert.deepEqual(cards(), ['Your file was left out.']);
    });
  });

  describe("A kitten whose folder has no repository your Mac knows", () => {
    const loose = kitten('Loose', { folder: '/srv/garden', project: '/srv/garden', workspace: '/srv/garden', folderRepositoryKey: undefined, projectRepositoryKey: undefined });
    const box = () => buildStandbyPhoneView({ key: 'c:/mac/loose', state: hub.state, t3: hub.t3 }).box;

    it('takes words on the server and no file', async () => {
      const changes = { kittens: [kitten('Alpha'), loose], serverSendsScreen: true };
      const refused = await send('@Loose add this up', null, { file: 'bill.png', ...changes });
      assert.deepEqual([refused.started, refused.route.kind], [[], 'failed']);
      assert.deepEqual([box().files, box().placeholder], [false, 'Message Loose… no files now']);
      assert.deepEqual((await send('@Loose add this up', null, changes)).started.map((thread) => thread.projectId), ['garden']);
    });

    it("isn't mixed up with another folder at the same path", async () => {
      const changes = { kittens: [{ ...loose, projectRepositoryKey: 'example.com/elsewhere' }], serverSendsScreen: true };
      const { route, started } = await send('@Loose add this up', null, changes);
      assert.deepEqual([started, route.kind], [[], 'failed']);
    });
  });

  describe('A correction you give Shades', () => {
    const WORDS = 'The rent is due on the 3rd, not the 1st';
    const NOTE = /As far as Shades can tell, their words above correct something you look after/;
    const isRouter = (thread) => thread.title === 'Shades router';
    const says = async (reply, changes = {}, trouble = () => null) => {
      t3.setNextRouterReply(reply);
      t3.setTrouble((tag, payload) => (payload.title === 'Shades router' ? null : trouble(tag, payload)));
      const { route, started, sent } = await send(WORDS, null, changes);
      t3.setTrouble(() => null);
      const toKittens = started.filter((thread) => !isRouter(thread));
      return { route, sent: sent.filter((message) => message.threadId === 'pinned'), started: toKittens, told: toKittens.map((thread) => thread.projectId) };
    };
    const card = () => buildStandbyPhoneView({ key: 'shades', state: hub.state, t3: hub.t3 }).rows.findLast((row) => row.kind === 'routed');
    const pinnedFirst = async () => {
      t3.threads.set('pinned', { ...t3.threads.get('pinned'), status: 'running', activeRunId: 'run-1', updatedAt: new Date(Date.now() + 120_000).toISOString() });
      t3.broadcastShell({ kind: 'thread.updated', location: 'active', thread: t3.threads.get('pinned') });
      await until(() => hub.t3.threads.get('pinned').status === 'running');
    };

    it('goes, word for word, to the kitten it corrects', async () => {
      const { route, started, told } = await says('CORRECTION: 1');
      assert.deepEqual(told, ['alpha']);
      const { text, attachments } = started[0].initialMessage;
      assert.ok(text.startsWith(`${WORDS}\n\n---\n`));
      assert.match(text, NOTE);
      assert.deepEqual(attachments, []);
      assert.deepEqual([route.kind, route.kittenName, route.threadID, route.note], ['correction', 'Alpha', started[0].threadId, null]);
      assert.equal(card().name, 'Correction to Alpha');
    });

    it('goes to each kitten it corrects', async () => {
      const { route, started, told } = await says('CORRECTION: 1\nCORRECTION: 4');
      assert.deepEqual(told, ['alpha', 'garden']);
      for (const thread of started) assert.match(thread.initialMessage.text, NOTE);
      assert.equal(route.kind, 'correction');
      assert.equal(card().name, 'Correction to Alpha, Garden');
    });

    it('goes along with an answer, some work and a hand-off', async () => {
      const answered = await says('CORRECTION: 1\nThe 3rd it is.');
      assert.deepEqual([answered.told, answered.route.kind, answered.route.answer], [['alpha'], 'answered', 'The 3rd it is.\n\nI passed the correction on to Alpha.']);
      const both = await says('CORRECTION: 1\nKITTEN: 4');
      assert.deepEqual([both.told, both.route.kind, both.route.kittenName], [['garden', 'alpha'], 'kitten', 'Garden']);
      assert.deepEqual(both.started.map((thread) => NOTE.test(thread.initialMessage.text)), [false, true]);
      const own = await says('CORRECTION: 1\nKITTEN: 1');
      assert.deepEqual([own.told, own.route.kind], [['alpha'], 'correction']);
      assert.match(own.started[0].initialMessage.text, NOTE);
      const handedOff = await says('CORRECTION: 1\nHANDOFF: Move the reminder');
      assert.deepEqual([handedOff.told.slice(1), handedOff.route.kind, handedOff.route.threadTitle], [['alpha'], 'handoff', 'Move the reminder']);
    });

    it("goes with your words into a thread in that kitten's own folder, and to the others besides", async () => {
      await pinnedFirst();
      const { route, sent, told } = await says('CORRECTION: 1\nCORRECTION: 4\nSEND TO: 1');
      assert.match(sent[0].text, NOTE);
      assert.deepEqual([told, route.kind], [['garden'], 'correction']);
      const other = await says('CORRECTION: 4\nSEND TO: 1');
      assert.doesNotMatch(other.sent[0].text, NOTE);
      assert.deepEqual([other.told, other.route.kind], [['garden'], 'session']);
      const sharesIt = await says('CORRECTION: 5\nSEND TO: 1', { kittens: [...KITTENS, kitten('Plum', { project: '/mac/alpha', projectRepositoryKey: 'example.com/alpha' })] });
      assert.doesNotMatch(sharesIt.sent[0].text, NOTE);
      assert.deepEqual([sharesIt.told, sharesIt.route.kind], [['alpha'], 'session']);
    });

    it("says so when it can't reach the kitten now, or nobody knows whose it is", async () => {
      const paused = /^That corrects something Spout should know, and I couldn't pass it on while your Mac is asleep/;
      const lost = /^I spotted a correction, but lost track of whose it was/;
      const none = await says('CORRECTION: 3');
      assert.deepEqual([none.told, none.route.kind], [[], 'answered']);
      assert.match(none.route.answer, paused);
      const besides = await says('CORRECTION: 3\nKITTEN: 1');
      assert.deepEqual([besides.told, besides.route.kind], [['alpha'], 'kitten']);
      assert.match(card().detail, paused);
      for (const number of ['9', '0', 'one']) assert.match((await says(`CORRECTION: ${number}`)).route.answer, lost);
      const answered = await says('CORRECTION: 9\nThe 3rd it is.');
      assert.match(answered.route.answer, /^The 3rd it is\.\n\nI spotted a correction/);
    });

    const PASSED_ON = 'I passed the correction on to Alpha.';
    const nowhereToGo = [
      ['KITTEN: 3', /^Spout runs on your Mac/],
      ['KITTEN: 9', /^I couldn't match that/],
      ['KITTEN: Garden', /^I couldn't match that/],
      ['SEND TO: 99', /^I lost track of which session/],
      ['SEND TO: the bills one', /^I lost track of which session/],
      ['HANDOFF:', /^Hm, nothing came back/],
      ['REWRITE: The 3rd', /^Hm, nothing came back/],
    ];

    it('still goes when the rest of what you said has nowhere to go, and says it went', async () => {
      for (const [rest, why] of nowhereToGo) {
        const { route, told } = await says(`CORRECTION: 1\n${rest}`);
        assert.deepEqual([told, route.kind], [['alpha'], 'answered'], rest);
        assert.match(route.answer, why);
        assert.ok(route.answer.endsWith(`\n\n${PASSED_ON}`), rest);
        assert.match((await says(rest)).route.answer, why);
      }
      assert.match((await says('CORRECTION: 3\nKITTEN: 3')).route.answer, /^Spout runs on your Mac.* once your Mac wakes up\.$/);
    });

    it('still goes when the rest of what you said fails to send', async () => {
      const loft = kitten('Loft', { project: '/mac/loft', projectRepositoryKey: 'example.com/nowhere' });
      const kittens = [...KITTENS, loft];
      const unmatched = await says('CORRECTION: 1\nKITTEN: 5', { kittens });
      assert.deepEqual([unmatched.told, unmatched.route.kind], [['alpha'], 'answered']);
      assert.equal(unmatched.route.answer, `Loft isn't matched to a T3 project on this server yet.\n\n${PASSED_ON}`);
      const alone = await says('KITTEN: 5', { kittens });
      assert.deepEqual([alone.route.kind, alone.route.note], ['failed', "Loft isn't matched to a T3 project on this server yet."]);

      const refusals = [
        ['HANDOFF: Move the reminder', (tag, payload) => tag === 'orchestration.launchThread' && payload.projectId === 'proj-scratch'],
        ['SEND TO: 1', (tag, payload) => payload.type === 'message.dispatch'],
      ];
      for (const [rest, isRefused] of refusals) {
        await pinnedFirst();
        const { route, told } = await says(`CORRECTION: 4\n${rest}`, {}, (...call) => (isRefused(...call) ? 'refused' : null));
        assert.equal(told.at(-1), 'garden', rest);
        assert.deepEqual([route.kind, route.answer], ['answered', 'Not today.\n\nI passed the correction on to Garden.'], rest);
      }
    });

    it("goes without your file to a kitten that can't take it", async () => {
      const noFiles = [...KITTENS, kitten('Hush', { project: '/mac/alpha', projectRepositoryKey: 'example.com/alpha', seesScreen: false, refusesAttachedFiles: true })];
      const { route, started, told } = await says('CORRECTION: 1\nKITTEN: 1', { kittens: noFiles, serverSendsScreen: true, file: 'bill.png' });
      assert.deepEqual([told, route.kind], [['alpha'], 'answered']);
      assert.deepEqual(started[0].initialMessage.attachments, []);
      assert.equal(route.answer, `Alpha can't take files on this server.\n\n${PASSED_ON}`);
    });

    it("isn't sent twice, or called lost, when nobody knows whether it got there", async () => {
      const unsure = /never heard whether it got there\. Look at its page before you say it again\.$/;
      for (const reply of ['CORRECTION: 1', 'CORRECTION: 1\nKITTEN: 1']) {
        const { route, told } = await says(reply, {}, (tag) => (tag === 'orchestration.launchThread' ? 'answer lost' : null));
        assert.deepEqual([told, route.kind], [['alpha'], 'answered'], reply);
        assert.match(route.answer, unsure);
        assert.doesNotMatch(route.answer, /couldn't pass it on|I passed/);
      }
    });

    it('about you in general goes to the kitten that takes those', async () => {
      const { started } = await send('A sprint is two weeks to me', null);
      const [router] = started.filter(isRouter);
      assert.match(router.initialMessage.text, /isn't about any one area, like what a word means to them, belongs to the numbered kitten whose description says it takes those/);
    });
  });

  describe('A file you send Shades', () => {
    const prompts = (started) => started.filter((thread) => thread.title === 'Shades router').map((thread) => thread.initialMessage.text);
    const shades = () => buildStandbyPhoneView({ key: 'shades', state: hub.state, t3: hub.t3 });
    const sends = { file: 'bill.png', serverSendsScreen: true };

    it("isn't taken, and nothing runs, while your screen stays on your Mac", async () => {
      const { route, started, sent } = await send('What does this come to?', null, { ...sends, serverSendsScreen: false });
      assert.deepEqual([started, sent, route.kind], [[], [], 'failed']);
      assert.match(route.note, /^I can't take files while your Mac is asleep/);
      assert.deepEqual([shades().box.files, shades().box.placeholder], [false, 'Message Shades… no files now']);
    });

    it('is never guessed at, and the answer says it was not looked at', async () => {
      t3.setNextRouterReply('Forty two.');
      const { route, started } = await send('What does this come to?', null, sends);
      assert.match(prompts(started)[0], /They attached a file you can't see here\. Never guess what's in it\./);
      assert.doesNotMatch(prompts(started)[0], /bill\.png/);
      assert.equal(route.answer, "Forty two.\n\nI can't look at files while your Mac is asleep, so I answered without yours.");
      const kept = () => hub.state.reconcile.actions.findLast((action) => action.kind === 'shadesRoute').route;
      assert.deepEqual([route.hasFiles, kept().hasFiles], [true, false], "the Mac keeps an answer off your phone when it's about a file, and this one isn't");
      const plain = await send('What is six times seven?', null, { serverSendsScreen: true });
      assert.doesNotMatch(prompts(plain.started)[0], /attached/);
      assert.equal(plain.route.answer, 'Forty two.');
      assert.deepEqual([shades().box.files, shades().box.placeholder], [true, 'Message Shades']);
    });

    it('goes with your words to a kitten, and says so when a hand-off leaves it out', async () => {
      t3.setNextRouterReply('KITTEN: 1');
      const picked = await send('Add this up', null, sends);
      assert.deepEqual(picked.started.filter((thread) => thread.projectId === 'alpha' && thread.title !== 'Shades router').map((thread) => thread.initialMessage.attachments.length), [1]);
      t3.setNextRouterReply('HANDOFF: Add up the bill');
      const { route, started } = await send('Add this up', null, sends);
      const [handedOff] = started.filter((thread) => thread.title !== 'Shades router');
      assert.match(handedOff.initialMessage.text, /They attached a file that didn't come along\./);
      assert.equal(route.fileLeftOut, true);
      assert.equal(shades().rows.findLast((row) => row.kind === 'routed').detail, 'Your file was left out.');
    });
  });

  describe('Days and times', () => {
    const at = (time) => Date.parse(time);
    const days = (timeZone, nowMs, ...times) => {
      lockTo(null, { timeZone, shadesRoutes: times.map((time, index) => ({ id: `r${index}`, asked: 'Hello', kind: 'answered', answer: 'Hi', at: at(time), updatedAt: at(time) })) });
      return buildStandbyPhoneView({ key: 'shades', state: hub.state, t3: hub.t3, nowMs: at(nowMs) }).rows.filter((row) => row.kind === 'day').map((row) => row.text);
    };

    it("are your Mac's, wherever the server is", () => {
      hub.state.clearStandbyOverlay();
      const times = ['2026-03-02T05:30:00Z', '2026-03-04T03:00:00Z', '2026-03-05T04:30:00Z'];
      assert.deepEqual(days('America/Chicago', '2026-03-05T05:00:00Z', ...times), ['Sunday, Mar 1', 'Yesterday', 'Today']);
      assert.deepEqual(days('Asia/Tokyo', '2026-03-05T05:00:00Z', ...times), ['Monday, Mar 2', 'Yesterday', 'Today']);
      assert.deepEqual(days('America/Chicago', '2027-01-01T06:30:00Z', '2026-12-31T06:30:00Z', '2027-01-01T06:10:00Z'), ['Yesterday', 'Today']);
      assert.deepEqual(days('America/Chicago', '2027-01-09T06:30:00Z', '2026-12-31T06:30:00Z'), ['Thursday, Dec 31, 2026']);
      assert.deepEqual(days('America/Chicago', '2026-03-09T05:30:00Z', '2026-03-08T05:30:00Z', '2026-03-08T07:00:00Z'), ['Saturday, Mar 7', 'Yesterday']);
    });

    it("are the server's when the Mac hasn't said, or said something else", () => {
      for (const timeZone of [undefined, null, 7, '', 'Mars/Olympus']) {
        assert.deepEqual(days(timeZone, '2026-03-05T12:10:00Z', '2026-03-05T12:05:00Z'), ['Today']);
        assert.equal(hub.state.snapshot.timeZone, null);
      }
    });
  });

  describe('What you send Shades in Lockdown', () => {
    it('starts one thread with that kitten and carries on in it, without asking the router', async () => {
      const first = await send('Add up the bills', { kitten: '/mac/alpha' });
      assert.deepEqual(first.started.map((thread) => thread.projectId), ['alpha']);
      assert.equal(first.route.kind, 'lockdown');
      assert.equal(first.route.kittenName, 'Alpha');
      const { threadId } = first.started[0];
      const second = await send('And the rent', { kitten: '/mac/alpha' });
      assert.deepEqual(second.started, []);
      assert.deepEqual(second.sent.map((message) => message.threadId), [threadId]);
      assert.equal(second.route.threadID, threadId);
    });

    it('carries on in the thread the Mac had pinned', async () => {
      const { started, sent } = await send('And the rent', { kitten: '/mac/alpha', thread: 'pinned' });
      assert.deepEqual(started, []);
      assert.deepEqual(sent.map((message) => message.threadId), ['pinned']);
    });

    it('puts two sent at once in one thread', async () => {
      hub.state.clearStandbyOverlay();
      const both = await Promise.all([send('Add up the bills', { kitten: '/mac/alpha' }), send('And the rent', { kitten: '/mac/alpha' })]);
      await until(() => hub.state.localRoutes.every((route) => route.kind === 'lockdown'));
      assert.equal(new Set(hub.state.localRoutes.map((route) => route.threadID)).size, 1);
      assert.equal(new Set(both.flatMap(({ started }) => started.map((thread) => thread.threadId))).size, 1);
    });

    it('goes to one new thread once the pinned one is gone, and to another once that one is archived', async () => {
      hub.state.clearStandbyOverlay();
      const gone = { kitten: '/mac/alpha', thread: 'archived-long-ago' };
      const first = await send('Add up the bills', gone);
      const second = await send('And the rent', gone);
      const { threadId } = first.started[0];
      assert.deepEqual([second.started, second.sent.map((message) => message.threadId)], [[], [threadId]]);
      t3.threads.delete(threadId);
      t3.broadcastShell({ kind: 'thread.removed', threadId });
      await until(() => !hub.t3.threads.has(threadId));
      const third = await send('And the heating', gone);
      assert.equal(third.started.length, 1);
      assert.deepEqual(third.sent, []);
    });

    it("stays in the thread it started while T3 hasn't listed it yet", async () => {
      hub.state.clearStandbyOverlay();
      const release = t3.hold('thread.updated');
      const first = await send('Add up the bills', { kitten: '/mac/alpha' });
      const second = await send('And the rent', { kitten: '/mac/alpha' });
      release();
      assert.deepEqual([second.started, second.sent.map((message) => message.threadId)], [[], [first.started[0].threadId]]);
      assert.equal(second.route.threadTitle, first.route.threadTitle);
      const { threadId } = first.started[0];
      await until(() => hub.t3.threads.has(threadId));
      t3.threads.delete(threadId);
      t3.broadcastShell({ kind: 'thread.removed', threadId });
      await until(() => !hub.t3.threads.has(threadId));
      const third = await send('And the heating', { kitten: '/mac/alpha' });
      assert.deepEqual([third.started.length, third.sent], [1, []]);
    });

    it("never carries on in another kitten's thread", async () => {
      hub.state.clearStandbyOverlay();
      await send('Add up the bills', { kitten: '/mac/alpha' });
      const { started, sent } = await send('And the rent', { kitten: '/mac/garden' });
      assert.deepEqual([started.map((thread) => thread.projectId), sent], [['garden'], []]);
    });

    it('is held, in plain words, when Lockdown goes off while it waits its turn', async () => {
      hub.state.clearStandbyOverlay();
      const release = t3.hold('orchestration.launchThread');
      const calls = t3.rpcLog.length;
      const first = send('Add up the bills', { kitten: '/mac/alpha' });
      await until(() => t3.rpcLog.slice(calls).some((call) => call.tag === 'orchestration.launchThread'));
      const second = send('And the rent', { kitten: '/mac/alpha' });
      await until(() => hub.state.localRoutes.length === 2);
      lockTo(null);
      release();
      await Promise.all([first, second]);
      await until(() => hub.state.localRoutes.every((route) => route.kind !== 'routing'));
      assert.deepEqual(hub.state.localRoutes.map((route) => route.kind), ['lockdown', 'answered']);
      assert.match(hub.state.localRoutes[1].answer, /^You turned Lockdown off/);
    });

    it("isn't sent without its file when that kitten can't have it", async () => {
      const nothing = { started: [], sent: [] };
      for (const [lockdown, serverSendsScreen] of [[{ kitten: '/mac/alpha', thread: 'pinned' }, false], [{ kitten: '/mac/alpha' }, false], [{ kitten: '/mac/pot' }, true]]) {
        hub.state.clearStandbyOverlay();
        const { route, started, sent } = await send('Add this up', lockdown, { file: 'bill.png', serverSendsScreen, kittens: [...KITTENS, POT] });
        assert.deepEqual({ started, sent }, nothing);
        assert.equal(route.kind, 'failed');
        assert.match(route.note, /can't take files on this server/);
      }
      const { sent } = await send('Add this up', { kitten: '/mac/alpha', thread: 'pinned' }, { file: 'bill.png', serverSendsScreen: true });
      assert.deepEqual(sent.map((message) => message.attachments.length), [1]);
    });

    it('shows on the page: no one else to @, and files only where they can go', () => {
      const page = (lockdown, changes) => {
        lockTo(lockdown, changes);
        const { kittens = [], box } = buildStandbyPhoneView({ key: 'shades', state: hub.state, t3: hub.t3 });
        return [kittens.length, box.files];
      };
      hub.state.clearStandbyOverlay();
      const sends = { serverSendsScreen: true };
      assert.deepEqual([page(null), page(null, sends)], [[4, false], [4, true]]);
      assert.deepEqual(page({ kitten: '/mac/alpha' }), [0, false]);
      assert.deepEqual(page({ kitten: '/mac/alpha' }, sends), [0, true]);
      assert.deepEqual(page({ kitten: '/mac/alpha', thread: 'pinned' }, sends), [0, true]);
      for (const id of ['kettle', 'spout', 'gone']) assert.deepEqual(page({ kitten: `/mac/${id}` }, sends), [0, false], id);
    });

    it("doesn't let an @ pick someone else", async () => {
      const { started, sent } = await send('@Kettle add up the bills', { kitten: '/mac/alpha', thread: 'pinned' });
      assert.deepEqual(started, []);
      assert.deepEqual(sent.map((message) => message.threadId), ['pinned']);
    });

    it("goes nowhere when that kitten can't take it now", async () => {
      for (const [lockdown, says] of [[{ kitten: '/mac/spout' }, /Spout runs on your Mac/], [{ kitten: '/mac/gone' }, /can't tell which kitten Lockdown is for/]]) {
        const { route, started, sent } = await send('Add up the bills', lockdown);
        assert.deepEqual([started, sent], [[], []]);
        assert.match(route.answer, says);
      }
    });

    it('goes to the router again once Lockdown is off', async () => {
      t3.setNextRouterReply('Done.');
      const { started } = await send('Add up the bills', null);
      assert.deepEqual(started.map((thread) => thread.title), ['Shades router']);
    });

    it("keeps its file out of a thread that came from one only the Mac has listed, in a kitten's folder that doesn't take them", async () => {
      const onTheMac = (projectPath) => ({ listed: { 'on-the-mac': { id: 'on-the-mac', title: 'Sums', projectPath, machine: 'mac', createdBy: 'user' } } });
      for (const [projectPath, attachments] of [['/mac/garden', 1], ['/mac/kettle', 0]]) {
        const { sent } = await send('Add this up', { kitten: '/mac/alpha', thread: 'from-the-macs' }, { file: 'bill.png', serverSendsScreen: true, ...onTheMac(projectPath) });
        assert.equal(sent.reduce((count, message) => count + message.attachments.length, 0), attachments, projectPath);
      }
    });
  });
});
