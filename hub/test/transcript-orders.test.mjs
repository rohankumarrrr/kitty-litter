import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import fs from 'node:fs';
import path from 'node:path';
import { it, mock } from 'node:test';
import { createHubServer } from '../src/server.mjs';
import { sha256Hex } from '../src/state.mjs';
import { parseTranscript, T3Client } from '../src/t3.mjs';
import { latestRowsOf, makeTempDir } from './helpers.mjs';
import { MacFrames } from './mac-frames.mjs';

const THREAD = 'th-1';
const PHONE = 'phone-token';
const REREAD_MS = 5_000;
const ROWS_IN_A_READ = 3;
const LONGEST_WAIT_HERE_MS = 40_000;
const BEGINNING = Date.UTC(2026, 0, 1);
const REPOSITORY = 'github.com/example/alpha';

const wordsOf = (number) => `words ${number} end`;
const numbersIn = (shown) => [...new Set([...JSON.stringify(shown).matchAll(/words (\d+) end/g)].map((match) => Number(match[1])))].sort((a, b) => a - b);

function link(sendJson) {
  return Object.assign(new EventEmitter(), {
    isOpen: true,
    sendJson,
    close() { this.isOpen = false; },
    terminate() { this.isOpen = false; },
  });
}

class StandInT3 {
  constructor() {
    this.items = [];
    this.runs = [];
    this.said = 0;
    this.held = [];
    this.isUp = true;
    this.socket = null;
    this.asks = 0;
    this.start();
    this.say();
    this.end('completed');
  }

  get isWorking() { return this.runs.at(-1).status === 'running'; }

  now() { return new Date(Date.now()).toISOString(); }

  add(type, fields = {}, isQuiet = false) {
    this.said += 1;
    this.store({ id: `item-${this.said}`, type, runId: this.runs.at(-1).id, text: wordsOf(this.said), startedAt: this.now(), updatedAt: this.now(), ...fields });
    if (!isQuiet) this.tell();
  }

  store(item) { this.items.push({ ordinal: this.items.length, ...item }); }

  start() {
    const id = `run-${this.runs.length + 1}`;
    this.runs.push({ id, userMessageId: `message-${id}`, status: 'running', ordinal: this.runs.length + 1, startedAt: this.now() });
    this.add('user_message', { messageId: `message-${id}`, createdBy: 'user' });
  }

  say(isQuiet = false) { this.add('assistant_message', {}, isQuiet); }

  hearWhileItWrites() {
    const [reply, message] = [this.said + 1, this.said + 2].map(wordsOf);
    this.add('user_message', { messageId: 'message-written-over', createdBy: 'user', text: message }, true);
    this.add('assistant_message', { text: reply, startedAt: new Date(Date.now() - 1).toISOString() });
  }

  get wasHeardWhileItWrote() { return this.items.some((item) => item.messageId === 'message-written-over'); }

  work() {
    for (let row = 0; row < ROWS_IN_A_READ; row += 1) {
      this.store({ id: `item-${this.said}-${this.items.length}`, type: 'command_execution', nativeItemRef: {}, runId: this.runs.at(-1).id, status: 'completed', startedAt: this.now(), updatedAt: this.now() });
    }
    this.tell();
  }

  ask() {
    this.store({ id: 'question', type: 'user_input_request', requestId: 'question', runId: this.runs.at(-1).id, status: 'pending', startedAt: this.now(), updatedAt: this.now() });
    this.tell();
  }

  get hasAsked() { return this.items.some((item) => item.type === 'user_input_request'); }

  get latest() { return this.items.findLast((item) => !item.type.endsWith('_request')).type; }

  end(status) {
    if (status === 'interrupted') this.store({ id: `stop-${this.runs.length}`, type: 'run_interrupt_request', runId: this.runs.at(-1).id, status: 'completed', startedAt: this.now(), updatedAt: this.now() });
    Object.assign(this.runs.at(-1), { status, completedAt: this.now() });
    this.tell();
  }

  shell() {
    const last = this.runs.at(-1);
    return {
      id: THREAD, projectId: 'p', title: 'Alpha: Tidy', status: last.status, latestRunId: last.id, activeRunId: this.isWorking ? last.id : null, createdBy: 'user', lineage: {}, updatedAt: this.now(),
    };
  }

  projection() {
    return { thread: { id: THREAD, title: 'Alpha: Tidy', projectId: 'p', latestRunId: this.runs.at(-1).id }, runs: this.runs.map((run) => ({ ...run })), turnItems: [...this.items], runtimeRequests: this.isWorking && this.hasAsked ? [{ id: 'question', status: 'pending' }] : [], plans: [] };
  }

  tell() {
    this.send(this.shellRequest, [{ kind: 'thread.updated', location: 'active', thread: this.shell() }]);
  }

  send(requestId, values) {
    if (this.socket?.isOpen && requestId) this.socket.emit('message', JSON.stringify({ _tag: 'Chunk', requestId, values }));
  }

  connect() {
    if (!this.isUp) throw new Error('T3 Code is down');
    this.socket = link((frame) => this.hear(frame));
    return this.socket;
  }

  hear({ _tag, id, tag }) {
    if (_tag === 'Ping') setImmediate(() => this.socket.emit('message', JSON.stringify({ _tag: 'Pong' })));
    if (_tag !== 'Request') return;
    if (tag === 'orchestration.subscribeShell') {
      this.shellRequest = id;
      const projects = [{ id: 'p', title: 'Alpha', workspaceRoot: '/srv/alpha', repositoryIdentity: { canonicalKey: REPOSITORY } }];
      setImmediate(() => this.send(id, [{ kind: 'snapshot', snapshot: { projects, threads: [this.shell()] } }]));
    } else if (tag === 'orchestration.getThreadProjection') {
      this.hold({ id, isWhole: false, projection: latestRowsOf(this.projection(), ROWS_IN_A_READ) });
    } else if (tag === 'orchestration.subscribeThread') {
      this.hold({ id, isWhole: true, projection: this.projection() });
    }
  }

  hold(read) {
    this.held.push({ ...read, said: this.said, shell: this.shellTheHubHas() });
    this.onRead(read.isWhole);
  }

  answer(index, isFine) {
    const [{ id, isWhole, projection }] = this.held.splice(index, 1);
    if (isWhole && isFine) return this.send(id, [{ kind: 'snapshot', projection }]);
    const exit = isFine ? { _tag: 'Success', value: projection } : { _tag: 'Failure', cause: [{ error: { message: 'No.' } }] };
    this.socket.emit('message', JSON.stringify({ _tag: 'Exit', requestId: id, exit }));
  }

  drop() {
    this.isUp = false;
    this.held = [];
    this.shellRequest = null;
    this.socket.isOpen = false;
    this.socket.emit('close');
  }
}

class Page {
  constructor(hub, key) {
    this.view = null;
    this.shows = 0;
    this.words = [];
    this.shown = new Set();
    this.request = Object.assign(new EventEmitter(), { method: 'GET', url: `/events?key=${encodeURIComponent(key)}&page=${encodeURIComponent(key)}`, headers: { authorization: `Bearer ${PHONE}` } });
    const page = this;
    hub.httpServer.emit('request', this.request, {
      writableEnded: false,
      writeHead() {},
      write(text) { page.hear(text); },
      end() { this.writableEnded = true; },
    });
  }

  hear(text) {
    if (!text.startsWith('data: ')) return;
    const view = JSON.parse(text.slice('data: '.length));
    const before = this.view?.rows || [];
    view.rows = view.rows.map((row) => (row.kind === 'same' ? before.find((old) => old.id === row.id) : row));
    this.view = view;
    const saysOnlyThatItsWorking = view.rows.some((row) => row.reply?.text === '');
    this.words = numbersIn(view.rows);
    this.shows = saysOnlyThatItsWorking ? null : Math.max(0, ...this.words);
  }

  close() { this.request.emit('close'); }
}

class World {
  constructor(dir) {
    for (const name of fs.readdirSync(dir)) if (name.endsWith('.json')) fs.rmSync(path.join(dir, name));
    this.t3 = new StandInT3();
    this.t3.onRead = (isWhole) => this.reads.push({ isWhole, isForAPush: this.isForAPush(), at: Date.now(), ran: this.ran(), isAsleep: this.isAsleep, slept: this.slept, isWanted: this.isOpen || !this.client.threads.get(THREAD).activeRunId });
    this.t3.shellTheHubHas = () => this.client.threads.get(THREAD);
    this.reads = [];
    this.frames = new MacFrames();
    this.slept = 0;
    this.macKnows = this.t3.said;
    this.oldest = 0;
    this.client = new T3Client({ origin: 'http://127.0.0.1:1', stateDir: dir, connectWsImpl: async () => this.t3.connect() });
    this.client.auth.getToken = async () => 'token';
    this.hub = createHubServer({ stateDir: dir, bridgeToken: 'b', localKittens: [], t3Client: this.client, autoConnectT3: false });
    this.hub.state.syncAuth({ pairedHashes: [sha256Hex(PHONE)] });
  }

  async begin() {
    this.client.start();
    await this.settle();
    this.wake();
    this.tellHub();
    this.sleep();
    this.list = new Page(this.hub, 'threads');
    await this.settle();
  }

  get isAsleep() { return !this.hub.bridge.macAwake; }

  ran() {
    const { latestRunId, activeRunId } = this.client.threads.get(THREAD);
    return `${latestRunId}|${activeRunId}`;
  }

  isForAPush() {
    const { latestRunId, activeRunId } = this.client.threads.get(THREAD);
    return this.hub.transcripts.tries.get(THREAD)?.ran !== `${latestRunId}|${!activeRunId}`;
  }

  async settle() { for (let turn = 0; turn < 3; turn += 1) await new Promise((resolve) => { setImmediate(resolve); }); }

  wake() {
    this.frames.connected();
    this.mac = link(({ type }) => assert.notEqual(type, 'snapshot_wanted'));
    this.hub.bridge.attach(this.mac);
  }

  tellHub() {
    const { runs, turnItems } = this.t3.projection();
    const messages = parseTranscript({ runs, turnItems: turnItems.filter((item) => item.text && numbersIn(item.text)[0] <= this.macKnows) }).exchanges.flatMap(({ id, ask, askedAt, reply, repliedAt }) => [
      { id: `${id}:ask`, exchangeID: id, kind: 'ask', speaker: 'you', text: ask, at: askedAt },
      ...(reply ? [{ id: `${id}:reply`, exchangeID: id, kind: 'reply', speaker: 'kitten:/k/alpha', text: reply, at: repliedAt }] : []),
    ]);
    const thread = { id: THREAD, title: 'Alpha: Tidy', machine: 'server', ownerId: '/k/alpha', hasYou: true, updatedAt: messages.at(-1).at };
    const frame = this.frames.next({
      kittens: [{ id: '/k/alpha', name: 'Alpha', folder: '/k/alpha', seesScreen: true, runsOn: 'server', folderRepositoryKey: REPOSITORY }],
      listed: { [THREAD]: thread },
      threads: { [THREAD]: { ...thread, messages } },
    });
    if (frame) this.mac.emit('message', JSON.stringify(frame));
    this.told = this.macKnows;
    this.oldest = Math.max(this.oldest, this.told);
  }

  sleep() {
    this.slept += 1;
    this.mac.emit('message', JSON.stringify({ type: 'mac_sleeping' }));
    this.mac = null;
  }

  check() {
    if (this.isAsleep) {
      for (const page of [this.list, this.open]) {
        if (!page || page.shows === null) continue;
        if (page.shows < this.oldest) return `The phone went back from words ${this.oldest} to ${page.shows}`;
        this.oldest = page.shows;
      }
      const lost = this.wordsLostFrom(this.list, (number) => number === 1) ?? this.wordsLostFrom(this.open, () => true);
      if (lost) return `The phone lost words ${lost}, which it had shown`;
    }
    if (this.t3.held.some((read, index) => this.t3.held.slice(0, index).some((other) => other.shell === read.shell && other.isWhole === read.isWhole))) return 'The hub has two reads of one thread under way for one change';
    for (const read of this.reads) {
      if (!read.isAsleep) return 'The hub read a thread your Mac was already showing';
      if (!read.isWanted) return 'The hub read a thread nobody has open while it works';
    }
    const toKeepItFresh = this.reads.filter((read) => !read.isForAPush);
    for (const [index, read] of toKeepItFresh.entries()) {
      const before = toKeepItFresh[index - 2];
      if (before && before.slept === read.slept && before.ran === read.ran && read.at - before.at < REREAD_MS) return 'The hub reads one thread over and over';
    }
    return null;
  }

  wordsLostFrom(page, isAlwaysThere) {
    if (!page?.view) return null;
    const still = numbersIn(parseTranscript(this.t3.projection()).exchanges).filter(isAlwaysThere);
    const lost = still.find((number) => page.shown.has(number) && !page.words.includes(number));
    for (const number of page.words) page.shown.add(number);
    return lost ?? null;
  }

  async letTimePass(ms = REREAD_MS) {
    mock.timers.tick(ms);
    await this.settle();
  }

  async waitForTheNewest() {
    if (!this.isAsleep) this.sleep();
    this.t3.isUp = true;
    for (let wait = 0; wait < 12 && !(this.client.connected && this.client.threads.size); wait += 1) await this.letTimePass(1000);
    const wasOpened = this.open || this.wasOpened;
    for (let round = 0; round < 4; round += 1) {
      while (this.t3.held.length) {
        this.t3.answer(0, true);
        await this.settle();
      }
      const problem = this.check();
      if (problem) return problem;
      for (let wait = 0; round < 3 && wait < LONGEST_WAIT_HERE_MS; wait += REREAD_MS) await this.letTimePass();
    }
    const reads = this.reads.length;
    if (this.open && this.open.shows !== this.t3.said) return `The open thread is stuck on words ${this.open.shows} of ${this.t3.said}`;
    const missing = this.open && numbersIn(parseTranscript(this.t3.projection()).exchanges).find((number) => !this.open.words.includes(number));
    if (missing) return `The open thread has words ${this.t3.said}, but not words ${missing}`;
    const isNewestInARead = numbersIn(latestRowsOf(this.t3.projection(), ROWS_IN_A_READ)).includes(this.t3.said);
    if (wasOpened && isNewestInARead && !this.t3.isWorking && this.list.shows !== this.t3.said) return `The list of threads is stuck on words ${this.list.shows} of ${this.t3.said}`;
    if (!this.t3.isWorking) {
      await this.letTimePass();
      if (this.reads.length > reads) return 'The hub goes on reading a thread nothing is happening in';
    }
    return null;
  }

  key() {
    const { client } = this;
    const since = (at) => Math.min(Date.now() - at, REREAD_MS);
    const read = client.projections.get(THREAD);
    const shell = client.threads.get(THREAD);
    const last = this.reads.at(-1);
    return JSON.stringify([
      this.t3.said, this.t3.runs.map((run) => run.status), this.t3.isUp, this.t3.held.map((each) => each.said), client.connected, shell && [shell.latestRunId, shell.status, Date.parse(shell.updatedAt) - Date.now()],
      this.t3.items.map((item) => item.type), read && [read.turnItems.map((item) => item.id), client.startOfRead(read).isWhole, client.startOfRead(read).order > this.toldAfterReads], last && [last.isWhole, last.ran, last.slept === this.slept, since(last.at)],
      this.isAsleep, this.macKnows, this.told, this.oldest, Boolean(this.open), this.wasOpened, this.list.shows, this.open?.shows, this.open?.words,
    ]);
  }

  end() {
    clearInterval(this.hub.bridge.heartbeatTimer);
    this.hub.bridge.stop();
    return this.hub.stop();
  }
}

const STEPS = {
  'a run starts': { can: ({ t3 }) => !t3.isWorking && t3.runs.length < 3, run: ({ t3 }) => t3.start() },
  'it says more': { can: ({ t3 }) => t3.isWorking && t3.latest !== 'assistant_message', run: ({ t3 }) => t3.say() },
  'it says more, and T3 mentions nothing new': { can: ({ t3 }) => t3.isWorking && t3.latest === 'user_message', run: ({ t3 }) => t3.say(true) },
  'you write while it replies': { can: ({ t3 }) => t3.isWorking && t3.latest === 'user_message' && !t3.wasHeardWhileItWrote, run: ({ t3 }) => t3.hearWhileItWrites() },
  'words come in after the run is over': { can: ({ t3 }) => !t3.isWorking && t3.latest === 'user_message', run: ({ t3 }) => t3.say() },
  'it asks you something': { can: ({ t3 }) => t3.isWorking && !t3.hasAsked, run: ({ t3 }) => t3.ask() },
  'it works on without a word': { can: ({ t3 }) => t3.isWorking && t3.latest !== 'command_execution', run: ({ t3 }) => t3.work() },
  'the run ends': { can: ({ t3 }) => t3.isWorking, run: ({ t3 }) => t3.end('completed') },
  'you stop the run': { can: ({ t3 }) => t3.isWorking, run: ({ t3 }) => t3.end('interrupted') },
  'a read lands': { can: ({ t3 }) => t3.held.length > 0, run: ({ t3 }) => t3.answer(0, true) },
  'the latest read lands first': { can: ({ t3 }) => t3.held.length > 1, run: ({ t3 }) => t3.answer(t3.held.length - 1, true) },
  'a read fails': { can: ({ t3 }) => t3.held.length > 0, run: ({ t3 }) => t3.answer(0, false) },
  'T3 drops': { can: ({ client }) => client.connected, run: ({ t3 }) => t3.drop() },
  'T3 comes back': {
    can: ({ t3 }) => !t3.isUp,
    run: async (world) => {
      world.t3.isUp = true;
      for (let wait = 0; wait < 12 && !world.client.connected; wait += 1) await world.letTimePass(1000);
    },
  },
  'five seconds pass': { can: () => true, run: (world) => world.letTimePass() },
  'you open the thread': { can: (world) => !world.open, run: (world) => { world.isOpen = true; world.wasOpened ||= world.isAsleep; world.open = new Page(world.hub, `t:${THREAD}@threads`); } },
  'you close the thread': { can: (world) => world.open, run: (world) => { world.open.close(); world.open = null; world.isOpen = false; } },
  'your Mac wakes': { can: (world) => !world.mac, run: (world) => world.wake() },
  'your Mac hears T3': { can: (world) => world.mac && world.macKnows < world.t3.said, run: (world) => { world.macKnows = world.t3.said; } },
  'your Mac tells the hub': { can: (world) => world.mac, run: (world) => world.tellHub() },
  'your Mac sleeps': { can: (world) => world.mac, run: (world) => world.sleep() },
};

async function play(dir, steps) {
  mock.timers.setTime(BEGINNING);
  const world = new World(dir);
  await world.begin();
  let problem = null;
  for (const name of steps) {
    mock.timers.tick(1);
    if (!STEPS[name].can(world)) return { world, problem: `Nothing let this happen: ${name}` };
    if (name === 'your Mac tells the hub') world.toldAfterReads = world.client.readsStarted;
    await STEPS[name].run(world);
    await world.settle();
    problem ||= world.check();
  }
  return { world, problem };
}

const STARTS = [
  [],
  ['you open the thread', 'a read lands'],
  ['you open the thread', 'a read lands', 'a run starts', 'a read lands', 'it says more'],
  ['you open the thread', 'a read lands', 'a run starts', 'a read lands', 'it asks you something', 'it says more', 'five seconds pass', 'a read lands'],
  ['you open the thread', 'a read lands', 'a run starts', 'your Mac wakes'],
  ['you open the thread', 'a run starts', 'your Mac wakes', 'your Mac hears T3', 'your Mac tells the hub'],
  ['you open the thread', 'a run starts', 'the run ends'],
  ['you open the thread', 'a read fails', 'you close the thread', 'a run starts'],
  ['you open the thread', 'a read lands', 'a run starts', 'a read fails', 'it works on without a word', 'it says more'],
  ['you open the thread', 'a read lands', 'a run starts', 'a read lands', 'you write while it replies', 'the run ends', 'a run starts'],
  ['you open the thread', 'T3 drops', 'T3 comes back', 'T3 drops', 'T3 comes back', 'T3 drops', 'T3 comes back'],
];

const deepest = Number(process.env.TRANSCRIPT_ORDERS_DEPTH || 2);

STARTS.forEach((start) => it(`never goes back to older words, and always gets to the newest, in every order after: ${start.join(', ') || 'your Mac sleeps'}`, async (test) => {
  const dir = makeTempDir();
  mock.timers.enable({ apis: ['setTimeout', 'setInterval', 'Date'], now: BEGINNING });
  const seen = new Set();
  let orders = [start];
  try {
    for (let depth = 0; depth <= deepest; depth += 1) {
      const next = [];
      for (const steps of orders) {
        const { world, problem } = await play(dir, steps);
        const key = world.key();
        const isNew = !seen.has(key);
        const possible = Object.keys(STEPS).filter((name) => STEPS[name].can(world));
        const found = problem || (isNew ? await world.waitForTheNewest() : null);
        await world.end();
        assert.equal(found, null, `${found}, after: ${steps.join(', ')}`);
        if (!isNew) continue;
        seen.add(key);
        next.push(...possible.map((name) => [...steps, name]));
      }
      orders = next;
    }
  } finally {
    mock.timers.reset();
    fs.rmSync(dir, { recursive: true, force: true });
  }
  test.diagnostic(`${seen.size} states`);
}));
