import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { describe, it } from 'node:test';
import { ServerRouter, mayReadThread } from '../src/router.mjs';
import { sanitizeSnapshot, sha256Hex } from '../src/state.mjs';
import { contents, markersIn, withHub } from './hub-on-disk.mjs';
import { MacFrames } from './mac-frames.mjs';
import { TOLD, deltaFrame, wholeFrame } from './recorded-frames.mjs';
import { startStandby, until } from './standby.mjs';

const MINE = sha256Hex('made-up phone');
const OLD_ONE = sha256Hex('made-up old phone');
const MY_ADDRESS = { endpoint: 'https://push.example.com/mine', p256dh: 'made-up', auth: 'made-up' };
const OLD_ADDRESS = { endpoint: 'https://push.example.com/old', p256dh: 'made-up', auth: 'made-up' };
const TYPED = 'TYPED-ON-THE-PHONE';
const THE_PAGES_KEY = 'made-up-page-key';
const PICTURED = 'SENT-FROM-THE-PHONE';
const NEVER_LEFT = [MINE, OLD_ONE, MY_ADDRESS.endpoint, OLD_ADDRESS.endpoint, THE_PAGES_KEY, TYPED, PICTURED];

const withPhones = (pairedHashes, pushSubscriptions) => ({ type: 'auth_sync', pairedHashes, pushSubscriptions, vapidPrivateKey: THE_PAGES_KEY, vapidPublicKey: 'made-up' });
const BOTH = withPhones([MINE, OLD_ONE], [MY_ADDRESS, OLD_ADDRESS]);
const FORGET = { type: 'auth_sync', pairedHashes: [], pushSubscriptions: [], forgetEverything: true };
const PAGE_OFF = [{ type: 'snapshot_sync', snapshot: {} }, FORGET];

function everyFileIn(dir) {
  return fs.readdirSync(dir, { recursive: true, withFileTypes: true })
    .filter((entry) => entry.isFile())
    .map((entry) => fs.readFileSync(path.join(entry.parentPath, entry.name), 'utf8'))
    .join('\n');
}

function everythingHeld({ auth, reconcile, snapshot, localRoutes, uploadedFiles }) {
  return JSON.stringify([auth, reconcile, snapshot, localRoutes, [...uploadedFiles.values()].map((file) => String(file.data))]);
}

function heldOf(text) {
  return [...markersIn(text), ...NEVER_LEFT.filter((words) => text.includes(words))];
}

function holdsNothing(hub, when, but = []) {
  assert.deepEqual(heldOf(everythingHeld(hub.state)), but, `in memory, ${when}`);
  assert.deepEqual(heldOf(everyFileIn(hub.dir)), but, `on disk, ${when}`);
}

function usedByAPhone(hub) {
  const mac = hub.connect();
  mac.says(BOTH);
  mac.says(wholeFrame(TOLD));
  mac.says({ type: 'mac_sleeping' });
  hub.state.recordReconcileAction({ kind: 'pushSubscribe', subscription: MY_ADDRESS });
  hub.state.recordReconcileAction({ kind: 'route', route: { words: TYPED } });
  hub.state.localRoutes.push({ id: 'made-up', words: TYPED });
  hub.state.keepUploadedFile(Buffer.from(PICTURED), 'shed.png', 'image/png');
  for (const words of NEVER_LEFT) assert.ok(everythingHeld(hub.state).includes(words), words);
  for (const words of NEVER_LEFT) assert.equal(everyFileIn(hub.dir).includes(words), words !== PICTURED, words);
  assert.ok(markersIn(everythingHeld(hub.state)).length > 0);
  assert.ok(markersIn(everyFileIn(hub.dir)).length > 0);
  return mac;
}

function asks(mac, frames, ts = 'made-up') {
  mac.heard = [];
  for (const frame of frames) mac.says(frame);
  mac.says({ type: 'ping', ts });
  return mac.heard.filter((frame) => frame.type === 'pong' && frame.ts === ts).map((frame) => frame.forgotten);
}

function whatAWholeOneGives(scene) {
  return contents(sanitizeSnapshot(wholeFrame(scene).snapshot));
}

describe('What the hub forgets when the phone page is turned off', () => {
  it('forgets everything it was told, in memory and on its disk, and says so', () => withHub((hub) => {
    const mac = usedByAPhone(hub);
    assert.deepEqual(asks(mac, PAGE_OFF), [true]);
    holdsNothing(hub, 'once it has said so');
    mac.drops();
    holdsNothing(hub, 'once the Mac has gone');
    hub.start();
    holdsNothing(hub, 'after a restart');
  }));

  it('forgets as much for the ask alone, and whether or not it heard anything since it started', () => withHub((hub) => {
    usedByAPhone(hub).drops();
    hub.start();
    assert.ok(heldOf(everythingHeld(hub.state)).length > 0);
    assert.deepEqual(asks(hub.connect(), [FORGET]), [true]);
    holdsNothing(hub, 'once it has said so');
    hub.start();
    holdsNothing(hub, 'after a restart');
  }));

  it('takes no delta as following from what it has forgotten', () => withHub((hub) => {
    const mac = hub.connect();
    mac.says(wholeFrame('quiet'));
    assert.deepEqual(asks(mac, [FORGET]), [true]);
    mac.heard = [];
    mac.says({
      type: 'snapshot_delta', epoch: 'recorded', base: 0, revision: 1, syncedAt: 1, set: {}, unset: [],
      listed: { set: {}, gone: [] },
      threads: { set: { late: { row: { id: 'late' }, messages: { of: 0, parts: [{ id: 'late:1', text: TYPED }] } } }, gone: [] },
    });
    assert.deepEqual(mac.heard, [{ type: 'snapshot_wanted', epoch: 'recorded' }]);
    holdsNothing(hub, 'after a late delta');
  }));

  it('is asked to forget by the ask, never by an empty list of phones', () => withHub((hub) => {
    const mac = hub.connect();
    mac.says(wholeFrame(TOLD));
    assert.deepEqual(asks(mac, [withPhones([], [])]), [undefined]);
    assert.equal(hub.memory, whatAWholeOneGives(TOLD));
    assert.equal(hub.disk, hub.memory);
  }));

  it('keeps paired phones and whole snapshots from an earlier Mac across a restart, and clears keys on its off ask', () => withHub((hub) => {
    const mac = hub.connect();
    const { epoch, revision, ...oldWhole } = wholeFrame(TOLD);
    mac.says(BOTH);
    mac.says(oldWhole);
    assert.deepEqual(asks(mac, [], 'keep-going'), [undefined]);
    assert.equal(hub.state.hasPairedHash(MINE), true);
    assert.deepEqual(hub.state.snapshot.waiting.settled, oldWhole.snapshot.waiting.settled);
    mac.drops();
    hub.start();
    assert.equal(hub.state.hasPairedHash(MINE), true);
    assert.equal(hub.memory, whatAWholeOneGives(TOLD));
    assert.deepEqual(hub.state.snapshot.waiting.settled, oldWhole.snapshot.waiting.settled);
    const offMac = hub.connect();
    assert.deepEqual(asks(offMac, [{ type: 'auth_sync', pairedHashes: [], pushSubscriptions: [] }], 'old-off'), [undefined]);
    assert.equal(hub.state.hasPhones, false);
    assert.deepEqual(hub.state.auth.pushSubscriptions, []);
  }));

  it('holds just what a whole snapshot gives once the page is on again', () => withHub((hub) => {
    const mac = usedByAPhone(hub);
    asks(mac, PAGE_OFF);
    mac.drops();
    const again = hub.connect();
    assert.deepEqual(asks(again, [withPhones([MINE], [MY_ADDRESS]), wholeFrame('quiet')]), [undefined]);
    assert.equal(hub.memory, whatAWholeOneGives('quiet'));
    again.says(deltaFrame('quiet', 'answered'));
    assert.equal(hub.memory, whatAWholeOneGives('answered'));
    assert.equal(hub.disk, hub.memory);
    assert.deepEqual([hub.state.hasPairedHash(MINE), hub.state.hasPairedHash(OLD_ONE)], [true, false]);
  }));

  it("says it hasn't while its disk won't let go, and does once asked again when it will", (t) => withHub((hub) => {
    const mac = usedByAPhone(hub);
    const writes = t.mock.method(fs, 'renameSync', () => { throw new Error('EROFS'); });
    const removes = t.mock.method(fs, 'rmSync', () => { throw new Error('EROFS'); });
    assert.deepEqual(asks(mac, PAGE_OFF), [false]);
    assert.deepEqual(heldOf(everythingHeld(hub.state)), []);
    removes.mock.restore();
    assert.deepEqual(asks(mac, PAGE_OFF), [true], 'a full disk still lets go of a file');
    writes.mock.restore();
    holdsNothing(hub, 'once it has said so');
    hub.start();
    holdsNothing(hub, 'after a restart');
  }));
});

describe('What the hub forgets when a phone is removed', () => {
  it('forgets the key and the push address of one of two, and nothing the other needs', () => withHub((hub) => {
    const mac = hub.connect();
    mac.says(BOTH);
    mac.says(wholeFrame(TOLD));
    mac.says(withPhones([MINE], [MY_ADDRESS]));
    const holds = (when) => {
      assert.equal(hub.memory, whatAWholeOneGives(TOLD), when);
      assert.equal(hub.disk, hub.memory, when);
      assert.deepEqual([hub.state.hasPairedHash(MINE), hub.state.hasPairedHash(OLD_ONE)], [true, false], when);
      assert.deepEqual(hub.state.auth.pushSubscriptions, [MY_ADDRESS], when);
      assert.deepEqual([OLD_ONE, OLD_ADDRESS.endpoint].filter((old) => everyFileIn(hub.dir).includes(old)), [], when);
    };
    holds('once it was removed');
    hub.start();
    holds('after a restart');
  }));

  it("holds no thread's words once the last is, and everything again once one pairs", () => withHub((hub) => {
    const mac = hub.connect();
    const frames = new MacFrames();
    const { snapshot } = wholeFrame(TOLD);
    const { kittens, frontierMode, privateFolders, waiting: { lockdown, settled } } = snapshot;
    mac.says(BOTH);
    mac.says(frames.next(snapshot));
    mac.says(withPhones([], []));
    mac.says(frames.next({ syncedAt: 2, kittens, frontierMode, privateFolders, waiting: { lockdown, settled } }));
    assert.deepEqual(mac.heard, []);
    holdsNothing(hub, 'once the last was removed', [THE_PAGES_KEY]);
    assert.deepEqual(hub.state.snapshot.waiting.lockdown, lockdown);
    hub.start();
    holdsNothing(hub, 'after a restart', [THE_PAGES_KEY]);
    const next = hub.connect();
    frames.connected();
    next.says(frames.next({ syncedAt: 3, kittens, waiting: { lockdown, settled } }));
    next.says(withPhones([MINE], [MY_ADDRESS]));
    next.says(frames.next(snapshot));
    assert.equal(hub.memory, whatAWholeOneGives(TOLD));
  }));
});

describe("What a disk that won't write never loses", () => {
  const RULES = { waiting: { lockdown: { kitten: '/made-up/mochi' } }, doNotDisturb: true, channelNotifications: { 'c:/made-up/mochi': 'off' }, notifyFinished: 'on', frontierMode: 'approval-required' };
  const rulesIn = ({ waiting: { lockdown }, doNotDisturb, channelNotifications, notifyFinished, frontierMode }) => ({ waiting: { lockdown }, doNotDisturb, channelNotifications, notifyFinished, frontierMode });
  const told = (hub) => {
    const mac = hub.connect();
    const frames = new MacFrames();
    const { snapshot } = wholeFrame('answered');
    const withRules = (from) => ({ ...from, ...RULES, waiting: { ...from.waiting, ...RULES.waiting } });
    mac.says(frames.next(withRules(snapshot)));
    return { mac, less: frames.next(withRules(wholeFrame('plans turn private').snapshot)) };
  };

  it('keeps Lockdown, Do Not Disturb, what you muted and how agents run when it has no room for the rest', (t) => {
    const isWhole = (file) => file.endsWith('.tmp') && fs.readFileSync(file, 'utf8').includes('"messages"');
    withHub((hub) => {
      const { mac, less } = told(hub);
      const rename = fs.renameSync;
      t.mock.method(fs, 'renameSync', (from, to) => {
        if (isWhole(from)) throw new Error('ENOSPC');
        rename(from, to);
      });
      mac.says(less);
      t.mock.restoreAll();
      assert.deepEqual(markersIn(hub.disk), []);
      hub.start();
      assert.deepEqual(rulesIn(hub.state.snapshot), RULES);
      assert.deepEqual(hub.state.snapshot.threads, {});
    });
  });

  it('writes the whole of it at once when letting go of the old file made the room', (t) => {
    withHub((hub) => {
      const { mac, less } = told(hub);
      const rename = fs.renameSync;
      t.mock.method(fs, 'renameSync', (from, to) => {
        if (fs.existsSync(to)) throw new Error('ENOSPC');
        rename(from, to);
      });
      mac.says(less);
      t.mock.restoreAll();
      hub.start();
      assert.deepEqual(rulesIn(hub.state.snapshot), RULES);
      assert.ok(!hub.disk.includes('PLANS-REPLY-1'));
    });
  });

  it('goes on when it can\'t write a key, an answer or a part of the page, and brings no removed key back', (t) => withHub((hub) => {
    const mac = hub.connect();
    mac.says(BOTH);
    mac.says(wholeFrame('quiet'));
    const { key } = hub.state.recordReconcileAction({ kind: 'read', threadId: 'notes' });
    t.mock.method(fs, 'renameSync', () => { throw new Error('ENOSPC'); });
    mac.says(withPhones([MINE], [MY_ADDRESS]));
    mac.says({ type: 'reconcile_ack', ids: [key] });
    mac.says({ type: 'assets_sync', assets: [{ path: '/made-up.js', type: 'text/javascript', body: 'made up' }] });
    assert.deepEqual([hub.state.hasPairedHash(MINE), hub.state.hasPairedHash(OLD_ONE)], [true, false]);
    assert.deepEqual(hub.state.pendingReconcileActions(), []);
    assert.equal(String(hub.state.getAsset('/made-up.js').body), 'made up');
    hub.start();
    assert.equal(hub.state.hasPairedHash(OLD_ONE), false);
    assert.ok(!everyFileIn(hub.dir).includes(OLD_ADDRESS.endpoint));
  }));

  it('has agents ask first when it doesn\'t know how you want them to run', () => withHub((hub) => {
    const router = new ServerRouter({ state: hub.state, t3: {}, stateDir: hub.dir });
    const mac = hub.connect();
    const modeAfter = (frontierMode) => {
      const { snapshot } = wholeFrame('quiet');
      mac.says({ type: 'snapshot_sync', snapshot: { ...snapshot, frontierMode } });
      return router.frontierChoiceForKitten(hub.state.snapshot.kittens[0], hub.state.snapshot.kittens).runtimeMode;
    };
    assert.deepEqual(['full-access', 'auto', 'approval-required'].map(modeAfter), ['full-access', 'auto', 'approval-required']);
    assert.deepEqual([undefined, null, 'made up'].map(modeAfter), ['approval-required', 'approval-required', 'approval-required']);
  }));
});

describe('What the hub reads from T3 itself', () => {
  const words = { stays: 'The shed is painted', goes: 'The gate is painted' };
  const row = (id, more = {}) => ({ id, title: `Alpha: ${id}`, machine: 'server', owner: '/kittens/alpha', home: 'c:/kittens/alpha', mayBeRead: true, ...more });
  const listing = (rows) => ({
    listed: Object.fromEntries(rows.map((one) => [one.id, one])),
    threads: Object.fromEntries(rows.filter((one) => one.mayBeRead).map(({ id, title }) => [id, { id, title, machine: 'server', messages: [{ id: `${id}:1`, kind: 'reply', speaker: 'agent', at: 1, text: `Before that: ${words[id]}` }] }])),
    waiting: { ideas: rows.filter((one) => one.mayBeRead).map(({ id }) => ({ id: `idea-${id}`, threadID: id, idea: words[id] })) },
    unreadThreads: rows.map(({ id }) => id),
  });

  async function withBothRead(work) {
    const night = await startStandby();
    try {
      for (const id of Object.keys(words)) {
        const thread = night.thread(id, `Alpha: ${id}`);
        thread.start(`run-${id}`, 'Paint it');
        thread.say(words[id]);
        thread.end();
      }
      await night.startHub();
      const mac = await night.wake();
      const both = night.snapshot(listing([row('stays'), row('goes')]));
      await work({ night, mac, both, read: () => Promise.all(Object.keys(words).map((id) => night.hub.t3.getThreadProjection(id))) });
    } finally {
      await night.stop();
    }
  }

  const held = ({ hub, stateDir }) => {
    const text = [JSON.stringify([...hub.t3.projections, ...(hub.t3.cardProjections || [])]), JSON.stringify(hub.state.snapshot), everyFileIn(stateDir)];
    return Object.fromEntries(Object.entries(words).map(([id, said]) => [id, text.map((where) => where.includes(said))]));
  };
  const EVERYWHERE = [true, true, true];
  const NOWHERE = [false, false, false];

  for (const [how, change] of Object.entries({
    archived: { kind: 'thread.updated', location: 'archive', thread: { id: 'goes', title: 'Alpha: goes' } },
    removed: { kind: 'thread.removed', threadId: 'goes' },
  })) {
    it(`goes, with what the Mac sent, once a thread is ${how} while the Mac sleeps, and nothing else does`, () => withBothRead(async ({ night, mac, both, read }) => {
      await night.sleep(mac, both);
      await read();
      assert.deepEqual(held(night), { stays: EVERYWHERE, goes: EVERYWHERE });
      night.t3.threads.delete('goes');
      night.t3.broadcastShell(change);
      await until('the hub hears it has gone', () => !night.hub.t3.threads.has('goes'));
      assert.deepEqual(held(night), { stays: EVERYWHERE, goes: NOWHERE });
      assert.deepEqual([Object.keys(night.hub.state.snapshot.listed), night.hub.state.snapshot.unreadThreads], [['stays'], ['stays']]);
      await night.hub.t3.getThreadProjection('goes').catch(() => {});
      assert.deepEqual(held(night).goes, NOWHERE, 'nor from a read that lands late');
    }));
  }

  it('goes once the Mac sleeps when T3 said so just before, and never while the Mac is there to say it', () => withBothRead(async ({ night, mac, both }) => {
    mac.ws.sendJson({ type: 'snapshot_sync', snapshot: both });
    await until('the hub has both', () => night.hub.state.snapshot.threads.goes);
    night.t3.threads.delete('goes');
    night.t3.broadcastShell({ kind: 'thread.updated', location: 'archive', thread: { id: 'goes' } });
    await until('the hub hears it has gone', () => !night.hub.t3.threads.has('goes'));
    assert.ok(night.hub.state.snapshot.threads.goes);
    mac.ws.sendJson({ type: 'mac_sleeping' });
    await until('the hub sees the Mac sleep', () => !night.hub.bridge.macAwake);
    assert.deepEqual([held(night).goes, Object.keys(night.hub.state.snapshot.threads)], [NOWHERE, ['stays']]);
  }));

  it("stays for a thread that only fell off T3's list, which is what an old settled one does", () => withBothRead(async ({ night, mac, both, read }) => {
    await night.sleep(mac, both);
    await read();
    night.t3.threads.delete('goes');
    night.t3.broadcastShell({ kind: 'snapshot', snapshot: { projects: [...night.t3.projects.values()], threads: [...night.t3.threads.values()] } });
    await until('the hub has the new list', () => !night.hub.t3.threads.has('goes'));
    assert.ok(night.hub.state.snapshot.threads.goes);
  }));

  it('goes once the Mac says a thread is private', () => withBothRead(async ({ night, mac, both, read }) => {
    await night.sleep(mac, both);
    await read();
    const back = await night.wake();
    back.ws.sendJson({ type: 'snapshot_sync', snapshot: night.snapshot(listing([row('stays'), row('goes', { mayBeRead: false })])) });
    await until('the hub has let it go', () => !night.hub.t3.projections.has('goes'));
    assert.deepEqual(held(night), { stays: EVERYWHERE, goes: NOWHERE });
    const { snapshot } = night.hub.state;
    assert.equal(mayReadThread({ id: 'goes', title: 'Alpha: goes' }, { kitten: snapshot.kittens[0], snapshot }), false);
  }));

  it('goes once no phone is paired, and a read that lands late goes too', () => withBothRead(async ({ night, mac, both, read }) => {
    await night.sleep(mac, both);
    await read();
    const back = await night.wake();
    back.ws.sendJson({ type: 'auth_sync', pairedHashes: [], pushSubscriptions: [], forgetEverything: true });
    await until('the hub has let go of both', () => night.hub.t3.projections.size === 0);
    await read();
    assert.deepEqual(held(night), { stays: NOWHERE, goes: NOWHERE });
  }));

  it('reads no thread to tell nobody it finished', () => withBothRead(async ({ night, mac }) => {
    const { t3 } = night.hub;
    const finishes = async (runId) => {
      const from = night.t3.rpcLog.length;
      Object.assign(night.t3.threads.get('stays'), { status: 'completed', latestRunId: runId, activeRunId: null });
      night.t3.broadcastShell({ kind: 'thread.updated', location: 'active', thread: { ...night.t3.threads.get('stays') } });
      await until('the hub hears it finished', () => t3.threads.get('stays').latestRunId === runId);
      await t3.searchThreads('made up');
      return night.t3.rpcLog.slice(from).filter(({ tag }) => tag === 'orchestration.getThreadProjection').length;
    };
    await night.sleep(mac, night.snapshot());
    assert.equal(await finishes('run-2'), 1);
    night.hub.state.syncAuth({ pairedHashes: [], pushSubscriptions: [] });
    assert.equal(await finishes('run-3'), 0);
  }));
});
