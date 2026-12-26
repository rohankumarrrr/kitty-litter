import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { describe, it } from 'node:test';
import { takeSnapshotDelta } from '../src/delta.mjs';
import { mayReadThread } from '../src/router.mjs';
import { SNAPSHOT_SAVE_EVERY_MS, sanitizeSnapshot } from '../src/state.mjs';
import { Hub, contents, markersIn, withHub } from './hub-on-disk.mjs';
import { leftBehind } from './left-behind.mjs';
import { MacFrames } from './mac-frames.mjs';
import { LESS, TOLD, deltaFrame, recorded, scenes, wholeFrame } from './recorded-frames.mjs';

const NEVER_SENT = ['SCREEN-WORDS', 'shot-1'];
const NEVER_CUT_OFF = { heartbeatTimeoutMs: Number.MAX_SAFE_INTEGER };

function whatAWholeOneGives(scene) {
  return contents(sanitizeSnapshot(wholeFrame(scene).snapshot));
}

const FERRY = {
  id: 'ferry',
  title: 'Mochi: Ferry',
  machine: 'server',
  projectPath: '/made-up/server/ferry',
  serverFolder: { path: '/made-up/server/ferry', repositories: ['example.com/ferry'], otherFolders: [] },
};
const SOMEWHERE_NEW = { ...FERRY, id: 'never-heard-of' };

function mayRead(hub, thread = FERRY) {
  const { snapshot } = hub.state;
  return mayReadThread(thread, { kitten: snapshot.kittens.find((kitten) => kitten.name === 'Mochi'), snapshot });
}

function settledIn(scene) {
  return wholeFrame(scene).snapshot.waiting.settled;
}

function hasDealtWith(hub, requests) {
  const { requests: handled } = hub.state.handled();
  return requests.every((request) => handled.has(request));
}

function holdsNoWords(hub, when) {
  const { threads, listed, waiting: { reports, questions, approvals, ideas } } = hub.state.snapshot;
  assert.deepEqual([threads, listed, reports, questions, approvals, ideas], [{}, {}, [], [], [], []], when);
  assert.deepEqual([markersIn(hub.memory), markersIn(hub.disk)], [[], []], when);
  assert.equal(hub.disk, hub.memory, when);
}

const NOTHING = { type: 'snapshot_delta', epoch: 'recorded', base: 0, revision: 1, syncedAt: 1, set: {}, unset: [], listed: { set: {}, gone: [] }, threads: { set: {}, gone: [] } };

describe('What the Mac sends once the hub holds a whole snapshot', () => {
  it('says on every pong that it takes deltas', () => withHub((hub) => {
    const mac = hub.connect();
    mac.says({ type: 'ping', ts: 'snapshot-1' });
    assert.deepEqual(mac.heard, [{ type: 'pong', ts: 'snapshot-1', accepts: ['snapshot_delta'] }]);
  }));

  it('holds exactly what a whole snapshot would have given, for every pair of recorded scenes', () => withHub((hub) => {
    assert.equal(recorded.deltas.length, scenes.length * (scenes.length - 1));
    for (const { from, to, frame } of recorded.deltas) {
      const mac = hub.connect();
      mac.says(wholeFrame(from));
      mac.says(frame);
      assert.equal(hub.memory, whatAWholeOneGives(to), `${from}, then ${to}`);
      assert.deepEqual(hub.leftOnDisk, [], `still on the disk after ${from}, then ${to}`);
      for (const words of NEVER_SENT) assert.ok(!JSON.stringify(frame).includes(words), `${words} was sent`);
      assert.equal(mac.heard.length, 0);
    }
  }));

  it('hears from the stand-in Mac in the hub\'s other tests just what this Mac sends', () => {
    for (const { from, to, frame } of recorded.deltas) {
      const mac = new MacFrames();
      const whole = mac.next(wholeFrame(from).snapshot);
      assert.deepEqual(whole, { ...wholeFrame(from), epoch: whole.epoch });
      assert.deepEqual(mac.next(wholeFrame(to).snapshot), { ...frame, epoch: whole.epoch }, `${from}, then ${to}`);
      assert.equal(mac.next({ ...wholeFrame(to).snapshot, syncedAt: 9 }), null, 'and nothing when nothing changed');
    }
  });

  it('still takes whole snapshots from a Mac that knows nothing of deltas', () => withHub((hub) => {
    const mac = hub.connect();
    for (const scene of scenes) {
      const { epoch, revision, ...old } = wholeFrame(scene);
      mac.says(old);
      assert.equal(hub.memory, whatAWholeOneGives(scene));
      assert.equal(hub.disk, hub.memory);
    }
    mac.says(deltaFrame('quiet', 'working'));
    holdsNoWords(hub, 'a delta on top of a whole one with no epoch');
    assert.deepEqual(mac.heard, [{ type: 'snapshot_wanted', epoch: 'recorded' }]);
  }));

  it('uses no part of a delta that doesn\'t fit, forgets every word and asks for a whole one', () => withHub((hub) => {
    const good = deltaFrame('quiet', 'answered');
    const threadID = 'chores';
    const thread = good.threads.set[threadID];
    const held = wholeFrame('quiet').snapshot.threads[threadID].messages.length;
    assert.equal(held, 4);
    const withThread = (change) => ({ ...good, threads: { ...good.threads, set: { ...good.threads.set, [threadID]: { ...thread, ...change } } } });
    const withParts = (...parts) => withThread({ messages: { of: held, parts } });
    const mac = hub.connect();
    mac.says(wholeFrame('quiet'));
    mac.says(withParts([0, 1], { id: 'new' }, [1, 3]));
    assert.deepEqual(mac.heard, [], 'the same shape with ranges that fit is taken');
    const wrong = {
      'another epoch': { ...good, epoch: 'another' },
      'a revision missed': { ...good, base: 1, revision: 2 },
      'a revision skipped': { ...good, revision: 2 },
      'no set': { ...good, set: undefined },
      'no unset': { ...good, unset: null },
      'threads slipped into set': { ...good, set: { threads: {} } },
      'listed slipped into unset': { ...good, unset: ['listed'] },
      'no listed': { ...good, listed: undefined },
      'gone isn\'t a list': { ...good, threads: { ...good.threads, gone: 'notes' } },
      'a thread without its row': withThread({ row: null }),
      'other messages held': withThread({ messages: { ...thread.messages, of: 99 } }),
      'no parts': withThread({ messages: { of: held } }),
      'parts that aren\'t a list': withThread({ messages: { of: held, parts: 'all' } }),
      'messages past the end': withParts([1, held]),
      'messages before the start': withParts([-1, 1]),
      'no messages at all': withParts([0, 0]),
      'half a message': withParts([0, 0.5]),
      'a start between messages': withParts([0.5, 1]),
      'a part that is nothing': withParts(null),
      'a part that is words': withParts('01'),
      'a range sent twice': withParts([0, held], [0, held]),
      'ranges that overlap': withParts([0, 2], [1, 2]),
      'ranges that go backwards': withParts([2, 1], [0, 1]),
      'more messages than a thread holds': withParts(...Array.from({ length: 201 }, (_, index) => ({ id: `m${index}` }))),
      'more messages than a thread holds, ending in a range': withParts(...Array.from({ length: 199 }, (_, index) => ({ id: `m${index}` })), [0, 2]),
      'a part no hub knows yet': { ...good, moved: { [threadID]: 'elsewhere' } },
      'a kind of row change no hub knows yet': { ...good, listed: { ...good.listed, hidden: [threadID] } },
      'a kind of thread change no hub knows yet': withThread({ title: 'Less' }),
      'a kind of message change no hub knows yet': withThread({ messages: { ...thread.messages, cut: [1] } }),
      'words with no thread to put them in': { ...good, threads: { set: { nobody: { row: { id: 'nobody' } } }, gone: [] } },
    };
    for (const [name, frame] of Object.entries(wrong)) {
      const mac = hub.connect();
      mac.says(wholeFrame('quiet'));
      const at = { epoch: 'recorded', revision: 0, snapshot: hub.state.snapshot };
      assert.equal(takeSnapshotDelta(at, frame), null, `${name} is refused without throwing`);
      mac.says(frame);
      holdsNoWords(hub, name);
      assert.deepEqual(hub.state.snapshot.kittens, sanitizeSnapshot(wholeFrame('quiet').snapshot).kittens, name);
      assert.deepEqual(mac.heard, [{ type: 'snapshot_wanted', epoch: frame.epoch }], name);
      mac.says(deltaFrame('quiet', 'answered'));
      assert.equal(mac.heard.length, 2, `${name}: nothing is taken until a whole one lands`);
      mac.says(wholeFrame('answered', 'next'));
      assert.equal(hub.memory, whatAWholeOneGives('answered'), name);
    }
  }));

  it('refuses a delta that breaks it, and goes on', () => withHub((hub) => {
    const mac = hub.connect();
    mac.says(wholeFrame(TOLD));
    const [route] = wholeFrame(TOLD).snapshot.shadesRoutes;
    const frame = { ...NOTHING, set: { shadesRoutes: [{ ...route, answer: 'DEEP' }] } };
    const depth = 50_000;
    mac.saysText(JSON.stringify(frame).replace('"DEEP"', `${'['.repeat(depth)}1${']'.repeat(depth)}`));
    assert.deepEqual(mac.heard, [{ type: 'snapshot_wanted', epoch: 'recorded' }]);
    holdsNoWords(hub, 'once it was refused');
    mac.says(wholeFrame(LESS));
    assert.equal(hub.memory, whatAWholeOneGives(LESS));
  }));

  it('asks for a whole one once the deltas since the last add up to more than one frame may hold', () => {
    const next = ['working', 'answered', 'quiet'];
    const sizes = next.map((to, index) => JSON.stringify(deltaFrame(index ? next[index - 1] : 'quiet', to, 'recorded', index)).length);
    const isTaken = (mostDeltaBytes) => withHub((hub) => {
      const mac = hub.connect();
      const goesThrough = () => next.map((to, index) => {
        mac.heard = [];
        mac.says(deltaFrame(index ? next[index - 1] : 'quiet', to, 'recorded', index));
        return mac.heard.length === 0;
      });
      mac.says(wholeFrame('quiet'));
      const first = goesThrough();
      if (first.includes(false)) holdsNoWords(hub, `past ${mostDeltaBytes}`);
      mac.says(wholeFrame('quiet'));
      assert.deepEqual(goesThrough(), first, 'a whole one starts the count again');
      return first;
    }, { mostDeltaBytes });
    const [one, two, three] = sizes;
    assert.deepEqual(isTaken(one + two + three), [true, true, true]);
    assert.deepEqual(isTaken(one + two + three - 1), [true, true, false]);
    assert.deepEqual(isTaken(one + two - 1), [true, false, false]);
    assert.deepEqual(isTaken(one - 1), [false, false, false]);
  });

  it('takes a thread at the most the Mac sends as its oldest messages slide off', () => withHub((hub) => {
    const mac = hub.connect();
    const whole = wholeFrame(TOLD);
    const { messages: _, ...row } = whole.snapshot.threads.chores;
    const messages = Array.from({ length: 80 }, (_, index) => ({ id: `m${index}`, text: 'words' }));
    whole.snapshot = { ...whole.snapshot, threads: { chores: { ...row, messages } } };
    mac.says(whole);
    for (let base = 0; base < 100; base += 1) {
      const parts = [[2, 78], { id: `n${base}` }, { id: `o${base}` }];
      mac.says({ type: 'snapshot_delta', epoch: 'recorded', base, revision: base + 1, set: {}, unset: [], listed: { set: {}, gone: [] }, threads: { set: { chores: { row, messages: { of: 80, parts } } }, gone: [] } });
    }
    assert.deepEqual(mac.heard, []);
    assert.equal(hub.state.snapshot.threads.chores.messages.length, 80);
  }));

  it('runs its own sanitizing on what a delta leaves', () => withHub((hub) => {
    const mac = hub.connect();
    mac.says(wholeFrame('quiet'));
    mac.says({ ...deltaFrame('quiet', 'working'), set: { you: 7, notifyFinished: null, unheardOf: 'words', usage: { limits: [], sessions: ['words'] } } });
    assert.equal(hub.state.snapshot.you, null);
    assert.equal(hub.state.snapshot.notifyFinished, 'off');
    assert.equal(hub.state.snapshot.unheardOf, undefined);
    assert.equal(hub.state.snapshot.usage.sessions, undefined);
    assert.ok(!hub.memory.includes('words'));
  }));

  it('never takes a delta as the Mac waking', () => withHub((hub) => {
    const mac = hub.connect();
    mac.says(wholeFrame('quiet'));
    mac.says({ type: 'mac_sleeping' });
    mac.says(deltaFrame('quiet', 'working'));
    assert.equal(hub.bridge.macAwake, false);
    assert.equal(hub.memory, whatAWholeOneGives('working'));
    assert.equal(hub.disk, hub.memory);
  }));

  it('moves the time it says it last heard, and drops the standby overlay, as a whole one does', () => withHub((hub) => {
    const mac = hub.connect();
    mac.says(wholeFrame('quiet'));
    hub.state.localReadThreads.add('notes');
    mac.says(deltaFrame('quiet', 'working'));
    assert.equal(hub.state.snapshot.syncedAt, wholeFrame('working').snapshot.syncedAt);
    assert.equal(hub.state.localReadThreads.size, 0);
  }));
});

describe('When the hub writes what it holds to its disk', () => {
  function countingWrites(hub) {
    let last = fs.statSync(hub.state.snapshotPath).ino;
    return () => {
      const now = fs.statSync(hub.state.snapshotPath).ino;
      const wrote = now !== last;
      last = now;
      return wrote;
    };
  }

  it('waits for the clock when words were only added, and writes at once when any were taken away', (t) => {
    t.mock.timers.enable({ apis: ['setTimeout', 'setInterval', 'Date'] });
    withHub((hub) => {
      const mac = hub.connect();
      mac.says(wholeFrame('quiet'));
      const wrote = countingWrites(hub);
      mac.says(deltaFrame('quiet', 'working'));
      assert.equal(wrote(), false, 'a reply on its way waits');
      assert.equal(hub.disk, whatAWholeOneGives('quiet'));
      t.mock.timers.tick(SNAPSHOT_SAVE_EVERY_MS);
      assert.equal(wrote(), true, 'and is written when the clock is up');
      assert.equal(hub.disk, whatAWholeOneGives('working'));
      mac.says(deltaFrame('working', 'answered', 'recorded', 1));
      assert.equal(wrote(), true, 'a message that slid off the list is written at once');
      mac.says(deltaFrame('answered', 'plans turn private', 'recorded', 2));
      assert.equal(wrote(), true, 'and so is a thread turning private');
      assert.ok(!hub.disk.includes('PLANS-'));
      t.mock.timers.tick(SNAPSHOT_SAVE_EVERY_MS * 3);
      assert.equal(wrote(), false, 'with nothing new, the clock writes nothing');
    }, NEVER_CUT_OFF);
  });

  function told() {
    const whole = structuredClone(wholeFrame(TOLD));
    whole.snapshot.waiting.approvals = [{ id: 'a1', threadID: 'notes', summary: 'Run the made-up check' }];
    whole.snapshot.waiting.ideas = [{ id: 'i1', threadID: 'notes', idea: { idea: 'Label the shelves', why: 'Easier', size: 'An hour' } }];
    whole.snapshot.waiting.sendingIdeas = ['i1'];
    whole.snapshot.threads.notes.messages.push({
      id: 'n3:reply', kind: 'reply', isStillGoing: true, at: 3, text: 'Looking for the ladder', failure: 'The shed was locked', files: [{ name: 'shed.png' }], workspaceFiles: [{ path: 'shed.md' }],
    });
    return whole;
  }

  function changing(name) {
    const { snapshot } = told();
    const waiting = (change) => ({ ...NOTHING, set: { waiting: { ...snapshot.waiting, ...change } } });
    const listed = (id, change) => ({ ...NOTHING, listed: { set: { [id]: { ...snapshot.listed[id], ...change } }, gone: [] } });
    const thread = (id, change, messages) => {
      const { messages: _, ...row } = snapshot.threads[id];
      return { ...NOTHING, threads: { set: { [id]: { row: { ...row, ...change }, ...messages } }, gone: [] } };
    };
    const message = (id, at, change) => {
      const held = snapshot.threads[id].messages;
      const parts = held.map((one, index) => (index === at ? { ...one, ...change } : [index, 1]));
      return thread(id, {}, { messages: { of: held.length, parts } });
    };
    const added = (id, ...rows) => thread(id, {}, { messages: { of: snapshot.threads[id].messages.length, parts: [[0, snapshot.threads[id].messages.length], ...rows] } });
    const first = (rows, change) => [{ ...rows[0], ...change }];
    return name({ snapshot, waiting, listed, thread, message, added, first });
  }

  const AT_ONCE = {
    'an Allow taken back': ({ snapshot, waiting, first }) => waiting({ reports: first(snapshot.waiting.reports, { ask: undefined }) }),
    'a report\'s words': ({ snapshot, waiting, first }) => waiting({ reports: first(snapshot.waiting.reports, { text: 'Less' }) }),
    'the proof of what a card showed': ({ snapshot, waiting, first }) => waiting({ reports: first(snapshot.waiting.reports, { shown: 'another card' }) }),
    'a question\'s words': ({ snapshot, waiting, first }) => waiting({ questions: first(snapshot.waiting.questions, { text: 'Less' }) }),
    'an approval\'s words': ({ snapshot, waiting, first }) => waiting({ approvals: first(snapshot.waiting.approvals, { summary: 'Less' }) }),
    'an idea\'s words': ({ snapshot, waiting, first }) => waiting({ ideas: first(snapshot.waiting.ideas, { idea: {} }) }),
    'an idea no longer being sent': ({ waiting }) => waiting({ sendingIdeas: [] }),
    'lockdown lifted': ({ waiting }) => waiting({ lockdown: undefined }),
    'lockdown moved to a thread': ({ snapshot, waiting }) => waiting({ lockdown: { ...snapshot.waiting.lockdown, thread: 'notes' } }),
    'a request dealt with on the Mac': ({ snapshot, waiting }) => waiting({ settled: [...snapshot.waiting.settled, 'ferry-4'] }),
    'a yes to reading a thread taken back': ({ listed }) => listed('ferry', { mayBeRead: false }),
    'no answer to whether a thread may be read': ({ listed }) => listed('ferry', { mayBeRead: undefined }),
    'a folder on the server that may not be read': () => ({ ...NOTHING, set: { readableServerFolders: [] } }),
    'a private folder more': ({ snapshot }) => ({ ...NOTHING, set: { privateFolders: [...snapshot.privateFolders, '/made-up/mochi'] } }),
    'a list of private folders that can\'t be read': () => ({ ...NOTHING, unset: ['privateFolders', 'readableServerFolders'] }),
    'the run the Mac has heard of on the server': ({ listed }) => listed('ferry', { lastRunID: 'ferry-run-4' }),
    'the active run the Mac has heard of on the server': ({ listed }) => listed('ferry', { activeRunID: 'ferry-run-5' }),
    'a run on the server that\'s under way': ({ listed }) => listed('ferry', { isWorking: true }),
    'a thread on the server the Mac has just heard of': ({ snapshot }) => ({ ...NOTHING, listed: { set: { boat: { ...snapshot.listed.ferry, id: 'boat' } }, gone: [] } }),
    'everything waiting unset': () => ({ ...NOTHING, unset: ['waiting'] }),
    'a report gone': ({ waiting }) => waiting({ reports: [] }),
    'a question gone': ({ waiting }) => waiting({ questions: [] }),
    'an approval gone': ({ waiting }) => waiting({ approvals: [] }),
    'an idea gone': ({ waiting }) => waiting({ ideas: [] }),
    'something new waiting': ({ snapshot, waiting }) => waiting(Object.fromEntries(['approvals', 'questions', 'reports', 'ideas'].map((rows) => [rows, [...snapshot.waiting[rows], { id: `new ${rows}` }]]))),
    'a route\'s answer': ({ snapshot, first }) => ({ ...NOTHING, set: { shadesRoutes: first(snapshot.shadesRoutes, { answer: undefined }) } }),
    'a route gone': () => ({ ...NOTHING, set: { shadesRoutes: [] } }),
    'a routine\'s title': ({ snapshot, first }) => ({ ...NOTHING, set: { schedules: first(snapshot.schedules, { title: 'Less' }) } }),
    'a routine gone': () => ({ ...NOTHING, set: { schedules: [] } }),
    'a backlog': () => ({ ...NOTHING, set: { priorities: { backlogs: {} } } }),
    'the private folders': () => ({ ...NOTHING, set: { privateFolders: ['/made-up/another'] } }),
    'no private folders': () => ({ ...NOTHING, unset: ['privateFolders'] }),
    'a kitten': ({ snapshot }) => ({ ...NOTHING, set: { kittens: snapshot.kittens.slice(1) } }),
    'a key nobody has heard of': () => ({ ...NOTHING, set: { talks: ['notes'] } }),
    'usage gone': () => ({ ...NOTHING, unset: ['usage'] }),
    'the usage line gone': () => ({ ...NOTHING, unset: ['usageLine'] }),
    'a title in the list': ({ listed }) => listed('notes', { title: 'Less' }),
    'whose thread it is': ({ listed }) => listed('notes', { ownerId: undefined }),
    'a thread\'s title': ({ thread }) => thread('notes', { title: 'Less' }),
    'a finished reply\'s words': ({ message }) => message('chores', 1, { text: 'Less' }),
    'a finished reply\'s failure': ({ message }) => message('chores', 1, { failure: undefined }),
    'a file\'s name': ({ message }) => message('chores', 0, { files: [{ name: 'less.txt' }] }),
    'what you wrote': ({ message }) => message('chores', 0, { text: 'Less' }),
    'a reply being written that lost its words': ({ message }) => message('notes', 4, { text: undefined }),
    'what went wrong, cleared from a reply being written': ({ message }) => message('notes', 4, { text: 'Found the key', failure: undefined }),
    'what went wrong in a reply being written': ({ message }) => message('notes', 4, { failure: 'The key broke' }),
    'a picture\'s name on a reply being written': ({ message }) => message('notes', 4, { files: [{ name: 'less.png' }] }),
    'a picture gone from a reply as it finished': ({ message }) => message('notes', 4, { text: 'All done', isStillGoing: false, files: undefined }),
    'something no hub knows yet about a reply being written': ({ message }) => message('notes', 4, { mood: 'curious' }),
    'a message gone': ({ snapshot, thread }) => thread('chores', {}, { messages: { of: snapshot.threads.chores.messages.length, parts: [[1, 1]] } }),
    'a thread gone': () => ({ ...NOTHING, threads: { set: {}, gone: ['chores'] } }),
    'a row gone from the list': () => ({ ...NOTHING, listed: { set: {}, gone: ['chores'] } }),
  };

  const CAN_WAIT = {
    'how a thread is doing': ({ listed }) => listed('notes', {
      status: 'running', isWorking: true, turnEnded: true, stoppedByUsageLimit: true, updatedAt: 9, hasYourWords: true, lastRunID: 'x', activeRunID: 'x', lastRunEndedAt: 9, pullRequest: { number: 1, state: 'open', watched: true },
    }),
    'when a thread moved': ({ thread }) => thread('notes', { updatedAt: 9, hasYou: false }),
    'a reply still being written': ({ message }) => message('notes', 4, { text: 'Found the ladder', earlierNotes: 2, at: 4 }),
    'that reply finished': ({ message }) => message('notes', 4, { text: 'All done', isStillGoing: false, workspaceFiles: [{ path: 'shelf.md' }] }),
    'usage moving': () => ({ ...NOTHING, set: { usage: { meter: '44% left' }, usageLine: '46% used' } }),
    'which threads are unread': () => ({ ...NOTHING, set: { unreadThreads: ['notes'] } }),
    'a new message': ({ added }) => added('chores', { id: 'c9:ask', text: 'Another' }),
    'a new thread': ({ snapshot }) => ({ ...NOTHING, listed: { set: { fresh: { ...snapshot.listed.notes, id: 'fresh' } }, gone: [] }, threads: { set: { fresh: { row: { id: 'fresh', title: 'Fresh' }, messages: { of: 0, parts: [{ id: 'f1', text: 'Hello' }] } } }, gone: [] } }),
    'how a thread on the server is doing, in a run the Mac had heard of': ({ listed }) => listed('ferry', { status: 'failed', turnEnded: true, updatedAt: 9, lastRunEndedAt: 9 }),
    'a new routine and a new route': ({ snapshot }) => ({ ...NOTHING, set: { schedules: [...snapshot.schedules, { id: 'w2' }], shadesRoutes: [...snapshot.shadesRoutes, { id: 's2' }] } }),
  };

  it('writes at once when a row, a title, a finished message or an answer goes or changes, whether or not it keeps its id, and whenever what waits on you does', () => {
    for (const [name, change] of Object.entries(AT_ONCE)) {
      withHub((hub) => {
        const mac = hub.connect();
        mac.says(told());
        const before = hub.memory;
        mac.says(changing(change));
        assert.deepEqual(mac.heard, [], name);
        assert.notEqual(hub.memory, before, name);
        assert.equal(hub.disk, hub.memory, `${name} is still on the disk`);
      });
    }
  });

  it('lets only what no words are lost by wait for the clock', (t) => {
    t.mock.timers.enable({ apis: ['setTimeout', 'setInterval', 'Date'] });
    for (const [name, change] of Object.entries(CAN_WAIT)) {
      withHub((hub) => {
        const mac = hub.connect();
        mac.says(told());
        const before = hub.memory;
        mac.says(changing(change));
        assert.deepEqual(mac.heard, [], name);
        assert.notEqual(hub.memory, before, name);
        assert.equal(hub.disk, before, `${name} didn't wait`);
        assert.deepEqual(hub.leftOnDisk, [], name);
        t.mock.timers.tick(SNAPSHOT_SAVE_EVERY_MS);
        assert.equal(hub.disk, hub.memory, name);
      }, NEVER_CUT_OFF);
    }
  });

  it('never offers an Allow the Mac took back, even after a crash with the Mac asleep', () => withHub((hub) => {
    const mac = hub.connect();
    mac.says(told());
    assert.ok(hub.state.snapshot.waiting.reports[0].ask);
    mac.says(changing(AT_ONCE['an Allow taken back']));
    hub.start();
    assert.equal(hub.state.snapshot.waiting.reports[0].id, 'r-notes');
    assert.equal(hub.state.snapshot.waiting.reports[0].ask, undefined);
  }));

  it('writes when the Mac sleeps, drops or the hub stops', () => {
    const ways = {
      sleeps: (_hub, mac) => mac.says({ type: 'mac_sleeping' }),
      drops: (_hub, mac) => mac.drops(),
      stops: (hub) => hub.bridge.stop(),
    };
    for (const [name, way] of Object.entries(ways)) {
      withHub((hub) => {
        const mac = hub.connect();
        mac.says(wholeFrame('quiet'));
        mac.says(deltaFrame('quiet', 'working'));
        assert.equal(hub.disk, whatAWholeOneGives('quiet'));
        way(hub, mac);
        assert.equal(hub.disk, whatAWholeOneGives('working'), name);
      });
    }
  });

  it('removes the old file when it can\'t write the one without the words, and tries again', (t) => {
    t.mock.timers.enable({ apis: ['setTimeout', 'setInterval', 'Date'] });
    withHub((hub) => {
      const mac = hub.connect();
      mac.says(wholeFrame('answered'));
      const full = t.mock.method(fs, 'renameSync', () => { throw new Error('ENOSPC'); });
      mac.says(deltaFrame('answered', 'plans turn private'));
      assert.equal(hub.memory, whatAWholeOneGives('plans turn private'));
      assert.equal(hub.disk, '');
      assert.deepEqual(fs.readdirSync(hub.dir).filter((name) => name.endsWith('.tmp')), []);
      full.mock.restore();
      t.mock.timers.tick(SNAPSHOT_SAVE_EVERY_MS);
      assert.equal(hub.leftOnDisk.length, 0);
      assert.equal(mac.isOpen, true);
      assert.equal(hub.disk, hub.memory);
    }, NEVER_CUT_OFF);
  });

  it('goes on, and removes the words later, when the disk won\'t even let go of the old file', (t) => {
    t.mock.timers.enable({ apis: ['setTimeout', 'setInterval', 'Date'] });
    withHub((hub) => {
      const mac = hub.connect();
      mac.says(wholeFrame('answered'));
      const renames = t.mock.method(fs, 'renameSync', () => { throw new Error('EROFS'); });
      const removes = t.mock.method(fs, 'rmSync', () => { throw new Error('EROFS'); });
      mac.says(deltaFrame('answered', 'plans turn private'));
      assert.deepEqual(mac.heard, []);
      assert.equal(hub.memory, whatAWholeOneGives('plans turn private'));
      removes.mock.restore();
      t.mock.timers.tick(SNAPSHOT_SAVE_EVERY_MS);
      assert.equal(hub.disk, '', 'still can\'t write, so the old file goes');
      renames.mock.restore();
      t.mock.timers.tick(SNAPSHOT_SAVE_EVERY_MS);
      assert.equal(hub.disk, hub.memory);
    }, NEVER_CUT_OFF);
  });

  it('clears a half-written snapshot a crash left behind', () => withHub((hub) => {
    const left = path.join(hub.dir, '.snapshot.json.99.abcdef.tmp');
    fs.writeFileSync(left, 'PLANS-ASK-1');
    hub.start();
    assert.equal(fs.existsSync(left), false);
  }));

  it('holds no word from a delta that didn\'t fit until the Mac answers, whether the Mac goes first or the hub crashes', () => {
    const ways = {
      'the Mac sleeps': (_hub, mac) => mac.says({ type: 'mac_sleeping' }),
      'the Mac drops': (_hub, mac) => mac.drops(),
      'the hub crashes': (hub) => hub.start(),
    };
    for (const [name, way] of Object.entries(ways)) {
      withHub((hub) => {
        const mac = hub.connect();
        mac.says(wholeFrame('answered'));
        assert.ok(hub.memory.includes('PLANS-REPLY-1'));
        mac.says(deltaFrame('answered', 'plans turn private', 'another'));
        way(hub, mac);
        holdsNoWords(hub, name);
        assert.equal(hub.state.snapshot.kittens.length, 2, name);
      });
    }
  });

  it('forgets no Lockdown and no request you dealt with, and lets a model read nothing, until the Mac is back', () => withHub((hub) => {
    const leaves = (mac, frame) => {
      mac.says(frame);
      mac.drops();
    };
    const mac = hub.connect();
    mac.says(wholeFrame(TOLD));
    assert.deepEqual([mayRead(hub), mayRead(hub, SOMEWHERE_NEW)], [true, true]);
    mac.says(deltaFrame(TOLD, LESS, 'another'));
    const { lockdown } = wholeFrame(TOLD).snapshot.waiting;
    assert.deepEqual(settledIn(TOLD), ['ferry-1', 'ferry-3']);
    const holds = (when) => {
      assert.deepEqual(markersIn(hub.memory), [], when);
      assert.deepEqual(hub.state.snapshot.waiting.lockdown, lockdown, when);
      assert.ok(hasDealtWith(hub, settledIn(TOLD)), when);
      assert.equal(hub.state.snapshot.waiting.settled, null, `${when}, with no answer to press until the Mac has said what it dealt with`);
      assert.deepEqual([mayRead(hub), mayRead(hub, SOMEWHERE_NEW)], [false, false], when);
    };
    holds('once it has forgotten');
    mac.drops();
    holds('once the Mac has gone');
    hub.start();
    holds('after a restart');
    leaves(hub.connect(), deltaFrame(TOLD, LESS));
    holds('having forgotten twice');
    hub.connect().says(wholeFrame(LESS));
    assert.equal(hub.memory, whatAWholeOneGives(LESS));
  }));

  it('keeps every word when the Mac did answer for one before it went', () => {
    for (const leave of [(mac) => mac.says({ type: 'mac_sleeping' }), (mac) => mac.drops()]) {
      withHub((hub) => {
        const mac = hub.connect();
        mac.says(wholeFrame('quiet'));
        mac.says(deltaFrame('quiet', 'answered', 'another'));
        mac.says(wholeFrame('answered', 'next'));
        leave(mac);
        assert.equal(Object.keys(hub.state.snapshot.threads).length, 4);
        assert.equal(hub.memory, whatAWholeOneGives('answered'));
        assert.equal(hub.disk, hub.memory);
      });
    }
  });
});

describe('What a model may read, and what you\'ve dealt with', () => {
  it('stops a model reading a thread the moment the Mac says so or gives no answer, and a crash never brings the old yes back', () => {
    const { listed: { ferry } } = wholeFrame(TOLD).snapshot;
    const rows = (row) => ({ ...NOTHING, listed: { set: { ferry: row }, gone: [] } });
    const { mayBeRead, ...withNoAnswer } = ferry;
    assert.equal(mayBeRead, true);
    const ways = {
      'a no': rows({ ...ferry, mayBeRead: false }),
      'no answer': rows(withNoAnswer),
      'its folder not among those that may be read': { ...NOTHING, set: { readableServerFolders: [] } },
      'a list that can\'t be read': { ...NOTHING, unset: ['privateFolders', 'readableServerFolders'] },
    };
    for (const [name, frame] of Object.entries(ways)) {
      withHub((hub) => {
        const mac = hub.connect();
        mac.says(wholeFrame(TOLD));
        assert.equal(mayRead(hub), true);
        mac.says(frame);
        assert.equal(mayRead(hub), false, name);
        mac.says({ ...NOTHING, base: 1, revision: 2, set: { unreadThreads: ['notes'] } });
        assert.deepEqual(mac.heard, []);
        assert.equal(mayRead(hub), false, `${name}, then a change to something else`);
        hub.start();
        assert.equal(mayRead(hub), false, `${name}, then a crash`);
      });
    }
  });

  it('answers for every thread as the newest scene does, whichever came before it', () => withHub((hub) => {
    let lost = 0;
    let newlyDealtWith = 0;
    for (const { from, to, frame } of recorded.deltas) {
      const mac = hub.connect();
      mac.says(wholeFrame(from));
      const before = mayRead(hub);
      mac.says(frame);
      const { ferry } = wholeFrame(to).snapshot.listed;
      assert.equal(hub.state.snapshot.listed.ferry?.mayBeRead, ferry?.mayBeRead, `${from}, then ${to}`);
      if (ferry?.mayBeRead !== true) assert.equal(mayRead(hub), false, `${from}, then ${to}`);
      if (before && !mayRead(hub)) lost += 1;
      assert.ok(hasDealtWith(hub, settledIn(to)), `${from}, then ${to}`);
      if (settledIn(to).some((request) => !settledIn(from).includes(request))) newlyDealtWith += 1;
    }
    assert.ok(lost > 10, `only ${lost} lost their yes`);
    assert.ok(newlyDealtWith > 10, `only ${newlyDealtWith} had a request you'd just dealt with`);
  }));

  it('never forgets a request you dealt with on your Mac, however soon it crashes', () => withHub((hub) => {
    const mac = hub.connect();
    const frames = new MacFrames();
    const { snapshot } = wholeFrame(TOLD);
    const having = (settled) => frames.next({ ...snapshot, waiting: { ...snapshot.waiting, settled } });
    mac.says(having([]));
    mac.says(having(['one']));
    mac.says(having(['one', 'two']));
    mac.says(frames.next({ ...snapshot, unreadThreads: ['notes'], waiting: { ...snapshot.waiting, settled: ['one', 'two'] } }));
    assert.deepEqual(mac.heard, []);
    assert.ok(hasDealtWith(hub, ['one', 'two']));
    hub.start();
    assert.ok(hasDealtWith(hub, ['one', 'two']));
  }));

  it('still knows what you answered on your phone if it crashes once the Mac has taken it', () => withHub((hub) => {
    const { id } = hub.state.recordReconcileAction({ kind: 'ignoreAsk', request: 'from the phone', value: 'ignore' });
    const mac = hub.connect();
    mac.says(wholeFrame('quiet'));
    mac.says(deltaFrame('quiet', 'working'));
    assert.equal(hub.disk, whatAWholeOneGives('quiet'), 'the disk is behind');
    mac.says({ type: 'reconcile_ack', ids: [id] });
    assert.deepEqual(hub.state.pendingReconcileActions(), []);
    assert.ok(hasDealtWith(hub, ['from the phone']));
    hub.start();
    assert.ok(hasDealtWith(hub, ['from the phone']));
  }));

  it('lets go of an answer the Mac took once the Mac next says what it has, in a delta as in a whole one, and never before that\'s on its disk', (t) => {
    const afterTheMacTookIt = (name, holds, says) => withHub((hub) => {
      const mac = hub.connect();
      mac.says(wholeFrame('quiet'));
      const { id } = hub.state.recordReconcileAction({ kind: 'ignoreAsk', request: 'from the phone', value: 'ignore' });
      mac.says({ type: 'reconcile_ack', ids: [id] });
      assert.ok(hasDealtWith(hub, ['from the phone']), name);
      says(mac);
      assert.equal(hasDealtWith(hub, ['from the phone']), holds, name);
      if (!holds) assert.equal(hub.disk, hub.memory, name);
      hub.start();
      assert.equal(hasDealtWith(hub, ['from the phone']), holds, `${name}, then a crash`);
    });
    afterTheMacTookIt('a whole one', false, (mac) => mac.says(wholeFrame('working')));
    afterTheMacTookIt('a delta that could have waited', false, (mac) => mac.says(deltaFrame('quiet', 'working')));
    afterTheMacTookIt('a delta that couldn\'t', false, (mac) => mac.says(deltaFrame('quiet', 'answered')));
    afterTheMacTookIt('a delta that didn\'t fit', true, (mac) => mac.says(deltaFrame('quiet', 'answered', 'another')));
    afterTheMacTookIt('a delta that didn\'t fit, and the Mac gone', true, (mac) => {
      mac.says(deltaFrame('quiet', 'answered', 'another'));
      mac.drops();
    });
    afterTheMacTookIt('a delta the disk had no room for', true, (mac) => {
      const { renameSync } = fs;
      const full = t.mock.method(fs, 'renameSync', (from, to) => {
        if (to.endsWith('snapshot.json')) throw new Error('ENOSPC');
        renameSync(from, to);
      });
      mac.says(deltaFrame('quiet', 'working'));
      full.mock.restore();
    });
  });

  it('tells the rest of the hub the Mac spoke, for a delta as for a whole one', () => withHub((hub) => {
    let spoke = 0;
    hub.bridge.on('snapshotSync', () => { spoke += 1; });
    const mac = hub.connect();
    mac.says(wholeFrame('quiet'));
    mac.says(deltaFrame('quiet', 'working'));
    assert.equal(spoke, 2);
  }));
});

describe('Every order of changes, lost frames, drops, restarts and sleep', () => {
  const STEPS = {
    ...Object.fromEntries(['working', 'plans turn private', TOLD, LESS].map((to) => [`the Mac has: ${to}`, {
      when: (world) => world.scene !== to,
      go: (world) => world.change(to),
    }])),
    'a delta is lost': { when: (world) => !world.losesNext, go: (world) => { world.losesNext = true; } },
    'the Mac answers what the hub asked for': { when: (world) => world.isLinked && world.isAsked, go: (world) => world.sendWhole() },
    'the clock saves': { when: (world) => world.hub.state.isSnapshotUnsaved, go: (world) => world.hub.state.saveSnapshot() },
    'the link drops': { when: (world) => world.mac?.isOpen, go: (world) => world.drop() },
    'the hub crashes': { when: () => true, go: (world) => world.crash() },
    'the Mac sleeps': { when: (world) => !world.isAsleep, go: (world) => world.sleep() },
    'the Mac connects': { when: (world) => !world.isLinked, go: (world) => world.connect() },
  };

  class World {
    constructor() {
      this.hub = new Hub();
      this.scene = 'working';
      this.epochs = 0;
      this.losesNext = false;
      this.missedOne = false;
      this.isAsked = false;
      this.isForgotten = false;
      this.mayBeOlder = false;
      this.isAsleep = false;
      this.connect();
    }

    get isLinked() {
      return Boolean(this.mac?.isOpen) && !this.isAsleep;
    }

    connect() {
      this.isAsleep = false;
      this.mac = this.hub.connect();
      this.sendWhole();
    }

    sendWhole() {
      this.epochs += 1;
      this.revision = 0;
      this.sent = this.scene;
      this.mac.heard = [];
      this.mac.says(wholeFrame(this.scene, `epoch ${this.epochs}`));
      this.hubHas = this.scene;
      this.missedOne = false;
      this.isAsked = false;
      this.isForgotten = false;
      this.mayBeOlder = false;
    }

    change(to) {
      this.scene = to;
      if (!this.isLinked || this.isAsked) return;
      const frame = deltaFrame(this.sent, to, `epoch ${this.epochs}`, this.revision);
      this.revision += 1;
      this.sent = to;
      if (this.losesNext) {
        this.losesNext = false;
        this.missedOne = true;
        return;
      }
      this.mac.says(frame);
      if (this.missedOne) {
        assert.deepEqual(this.mac.heard, [{ type: 'snapshot_wanted', epoch: `epoch ${this.epochs}` }]);
        this.isAsked = true;
        this.isForgotten = true;
        return;
      }
      this.hubHas = to;
    }

    leave() {
      this.missedOne = false;
      this.isAsked = false;
    }

    drop() {
      this.leave();
      this.mac.drops();
    }

    sleep() {
      this.leave();
      if (this.isLinked) this.mac.says({ type: 'mac_sleeping' });
      this.isAsleep = true;
    }

    crash() {
      if (this.isLinked) this.mayBeOlder = true;
      this.mac = null;
      this.missedOne = false;
      this.isAsked = false;
      this.hub.start();
    }

    get state() {
      const { scene, sent, hubHas, losesNext, missedOne, isAsked, isForgotten, mayBeOlder, isAsleep, isLinked, hub } = this;
      const { isSnapshotUnsaved, oldSnapshotMustGo } = hub.state;
      const { macAwake } = hub.bridge;
      return JSON.stringify([
        scene, sent, hubHas, losesNext, missedOne, isAsked, isForgotten, mayBeOlder, isAsleep, isLinked,
        isSnapshotUnsaved, oldSnapshotMustGo, macAwake, hub.memory, hub.disk,
      ]);
    }

    check() {
      const { hub, hubHas } = this;
      const whole = whatAWholeOneGives(hubHas);
      assert.equal(hub.bridge.macAwake, this.isLinked);
      const { waiting } = sanitizeSnapshot(wholeFrame(hubHas).snapshot);
      assert.deepEqual(hub.state.snapshot.waiting.lockdown, waiting.lockdown);
      assert.ok(hasDealtWith(hub, waiting.settled), 'a request you dealt with is forgotten');
      if (this.isForgotten || wholeFrame(hubHas).snapshot.listed.ferry.mayBeRead !== true) assert.equal(mayRead(hub), false);
      if (this.isForgotten) {
        assert.deepEqual([hub.state.snapshot.threads, hub.state.snapshot.listed, markersIn(hub.memory)], [{}, {}, []]);
      } else if (!this.mayBeOlder) {
        assert.equal(hub.memory, whole, `the hub should hold ${hubHas}`);
      }
      if (!this.isLinked) assert.equal(hub.disk, hub.memory, 'with the Mac away, the disk has all the hub holds');
      const held = this.isForgotten ? hub.state.snapshot : sanitizeSnapshot(wholeFrame(hubHas).snapshot);
      assert.deepEqual(leftBehind(hub.saved, held), [], 'left on the disk');
    }
  }

  it('always holds what the newest whole snapshot would give, and never a word it shouldn\'t', (t) => {
    t.mock.timers.enable({ apis: ['setTimeout', 'setInterval', 'Date'] });
    const seen = new Set();
    let frontier = [[]];
    let isFinished = false;
    for (let length = 0; length < 20 && !isFinished; length += 1) {
      const next = [];
      for (const path of frontier) {
        const world = after(path);
        const { state } = world;
        if (!seen.has(state)) {
          seen.add(state);
          for (const [step, { when }] of Object.entries(STEPS)) if (when(world)) next.push([...path, step]);
        }
        world.hub.end();
      }
      frontier = next;
      isFinished = next.length === 0;
    }
    assert.equal(isFinished, true, 'every order was tried');
    assert.ok(seen.size > 300, `only ${seen.size} states were seen`);
  });

  function after(path) {
    const world = new World();
    path.forEach((name, index) => {
      STEPS[name].go(world);
      if (index < path.length - 1) return;
      try {
        world.check();
      } catch (error) {
        error.message = `${path.map((step, at) => `${at + 1}. ${step}`).join('\n')}\nThen: ${error.message}`;
        throw error;
      }
    });
    return world;
  }
});
