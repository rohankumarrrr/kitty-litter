import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import fs from 'node:fs';
import path from 'node:path';
import { it } from 'node:test';
import { answerIdOf, markOf, readAnswerId, ThreadRequests } from '../src/answers.mjs';
import { StandbyActions } from '../src/actions.mjs';
import { MacBridge } from '../src/bridge.mjs';
import { HubState } from '../src/state.mjs';
import { T3Client } from '../src/t3.mjs';
import { buildStandbyPhoneView } from '../src/view.mjs';
import { latestRowsOf, makeTempDir } from './helpers.mjs';

const THREAD = 'th-1';
const ASK = 'Merge the tidy-up';
const REPOSITORY = 'github.com/example/alpha';
const ROWS_IN_A_READ = 3;
const MARK = markOf({ threadId: THREAD, kind: 'ask', words: [ASK] });
const SAYS = { accept: 'pressed Allow', decline: 'pressed Deny' };
const TRIES_IN_A_PRESS = 2;

class StandInT3 {
  constructor() {
    this.runs = [];
    this.items = [];
    this.story = [];
    this.askings = [];
    this.receipts = new Map();
    this.mishap = null;
    this.turnedDown = 0;
    this.ask();
  }

  get askedIn() { return this.askings.at(-1); }

  get working() { return this.runs.some((run) => run.status === 'running'); }

  start(messageId, text) {
    const id = `run-${this.runs.length + 1}`;
    this.runs.push({ id, userMessageId: messageId, status: 'running', ordinal: this.runs.length + 1 });
    this.say({ type: 'user_message', messageId, createdBy: 'user', text }, id);
  }

  say(item, runId = this.runs.at(-1).id) {
    const at = new Date(1_700_000_000_000 + this.items.length * 1000).toISOString();
    this.items.push({ id: `item-${this.items.length}`, ordinal: this.items.length, runId, startedAt: at, ...item });
  }

  ask() {
    if (!this.working) this.start(`note-${this.runs.length}`, 'Go on.');
    this.say({ type: 'assistant_message', text: `May I?\n\n\`\`\`shades-request\n${JSON.stringify({ ask: ASK })}\n\`\`\`` });
    this.runs.at(-1).status = 'completed';
    this.askings.push(this.runs.at(-1).id);
    this.story.push('asked');
  }

  stopWithoutAReply() { this.runs.at(-1).status = 'interrupted'; }

  shell() {
    const last = this.runs.at(-1);
    return {
      id: THREAD, projectId: 'p', title: 'Alpha: Tidy', status: last.status, latestRunId: last.id, activeRunId: this.working ? last.id : null, createdBy: 'user', lineage: {}, updatedAt: '2026-01-01T00:00:00.000Z',
    };
  }

  projection() {
    return { thread: { title: 'Alpha: Tidy', projectId: 'p', latestRunId: this.runs.at(-1).id }, runs: this.runs.map((run) => ({ ...run })), turnItems: [...this.items], plans: [] };
  }

  dispatch(payload) {
    const receipt = this.receipts.get(payload.commandId);
    if (receipt) {
      if (receipt === 'refused') throw Object.assign(new Error('Refused before.'), { rejected: true });
      return { sequence: 1 };
    }
    const mishap = this.mishap;
    this.mishap = null;
    if (mishap === 'message lost') throw new Error('T3 Code closed the connection');
    if (mishap === 'press refused') {
      this.turnedDown = (this.turnedDown + 1) % TRIES_IN_A_PRESS;
      if (this.turnedDown) this.mishap = mishap;
      this.receipts.set(payload.commandId, 'refused');
      throw Object.assign(new Error('That thread takes nothing right now.'), { rejected: true });
    }
    if (mishap?.startsWith('steer refused') && payload.deliveryIntent === 'steer') {
      if (mishap === 'steer refused') this.receipts.set(payload.commandId, 'refused');
      throw Object.assign(new Error('That run cannot be steered.'), { rejected: true });
    }
    this.receipts.set(payload.commandId, 'taken');
    const said = Object.keys(SAYS).find((value) => payload.text.includes(SAYS[value]));
    if (this.working) this.say({ type: 'user_message', messageId: payload.messageId, createdBy: 'agent', text: payload.text });
    else this.start(payload.messageId, payload.text);
    this.story.push(said);
    if (mishap === 'reply lost') throw new Error('T3 Code closed the connection');
    if (mishap === 'reply says it failed') throw Object.assign(new Error('Something went wrong.'), { rejected: true });
    return { sequence: 1 };
  }

  answersTo(run) {
    const since = this.story.join(' ').split('asked').slice(1 + this.askings.indexOf(run)).join('');
    return since.split(' ').filter(Boolean);
  }
}

class StandInMac {
  constructor(world) {
    this.world = world;
    this.entries = 0;
    this.card = null;
    this.settled = new Set();
    this.filed = new Set();
    this.listed = {};
    this.heard = [];
    this.link = null;
    this.refused = {};
  }

  hearOfRuns() {
    this.listed = { isWorking: this.world.t3.working, lastRunID: this.world.t3.runs.at(-1).id };
  }

  readT3() {
    this.hearOfRuns();
    const requests = new ThreadRequests(THREAD, this.world.t3.projection());
    for (const id of requests.answers.keys()) this.settle(id);
    for (const report of requests.reports) {
      if (this.filed.has(report.run) || !report.requests.has(MARK)) continue;
      this.filed.add(report.run);
      const request = answerIdOf(report.run, MARK);
      this.entries += 1;
      this.card = this.settled.has(request) ? null : { id: `change-${this.entries}`, request };
    }
  }

  settle(request) {
    this.settled.add(request);
    if (this.card?.request === request) this.card = null;
  }

  hear() {
    for (const actions of this.heard.splice(0)) {
      for (const action of actions) {
        if (this.card?.id === action.id) this.settle(this.card.request);
        if (action.request) this.settle(action.request);
      }
      this.link.emit('message', JSON.stringify({ type: 'reconcile_ack', ids: actions.map((action) => action.id) }));
    }
  }

  snapshot() {
    this.world.synced += 1;
    return {
      syncedAt: this.world.synced,
      kittens: [{ id: '/k/alpha', name: 'Alpha', folder: '/k/alpha', seesScreen: true, runsOn: 'server', folderRepositoryKey: REPOSITORY }],
      listed: { [THREAD]: { machine: 'server', title: 'Alpha: Tidy', ...this.listed } },
      waiting: {
        reports: this.card ? [{ id: this.card.id, request: this.card.request, threadID: THREAD, threadTitle: 'Alpha: Tidy', kind: 'decision', text: ASK, ask: { ask: ASK, readFromWords: false }, at: 1, machine: 'server' }] : [],
        settled: [...this.settled],
      },
    };
  }

  tellHub() {
    this.link.emit('message', JSON.stringify({ type: 'snapshot_sync', snapshot: this.snapshot() }));
    const { askedIn } = this.world.t3;
    if (this.settled.has(answerIdOf(askedIn, MARK))) this.world.hubHeardOf = askedIn;
  }

  wake() {
    this.heard = [];
    this.link = Object.assign(new EventEmitter(), {
      isOpen: true,
      sendJson: (message) => { if (message.type === 'reconcile') this.heard.push(message.actions); },
      close() { this.isOpen = false; },
      terminate() { this.isOpen = false; },
    });
    this.world.hub.bridge.attach(this.link);
  }

  sleep() {
    const { link } = this;
    this.link = null;
    this.heard = [];
    link.isOpen = false;
    link.emit('close');
  }

  async press(id, value) {
    if (this.card?.id !== id) return 409;
    const { request } = this.card;
    const { run, mark } = readAnswerId(request);
    const taken = () => new ThreadRequests(THREAD, this.world.t3.projection()).answerTo(run, mark);
    const text = `They ${SAYS[value]} on it.`;
    const first = (this.refused[request] || 0) + 1;
    for (const [number, deliveryIntent] of taken() ? [] : [[first, 'steer'], [first, null], [first + 1, null]]) {
      try {
        this.world.t3.dispatch({ commandId: number === 1 ? request : `${request}:${number}`, messageId: request, text, deliveryIntent });
        break;
      } catch (error) {
        if (!error.rejected) {
          if (taken()) break;
          return 503;
        }
        if (!deliveryIntent) this.refused[request] = number;
      }
    }
    if (!taken()) return 409;
    this.settle(request);
    return taken().text === text ? 200 : 409;
  }
}

class World {
  constructor(dir) {
    this.dir = dir;
    for (const name of fs.readdirSync(dir)) if (name.endsWith('.json')) fs.rmSync(path.join(dir, name));
    this.t3 = new StandInT3();
    this.synced = 0;
    this.settledRun = null;
    this.problem = null;
    this.mac = new StandInMac(this);
    this.startHub();
    this.mac.wake();
    this.mac.tellHub();
    this.mac.sleep();
  }

  startHub() {
    const state = new HubState({ stateDir: this.dir, bridgeToken: 'b' });
    const client = new T3Client({ origin: 'http://127.0.0.1:1', stateDir: this.dir });
    client.projects.set('p', { id: 'p', title: 'Alpha', workspaceRoot: '/srv/alpha', repositoryIdentity: { canonicalKey: REPOSITORY } });
    client.connected = true;
    client.call = async (method, payload) => {
      if (!client.connected) throw new Error('T3 Code is not connected');
      if (method === 'orchestration.getThreadProjection') return latestRowsOf(this.t3.projection(), ROWS_IN_A_READ);
      await this.duringSend?.();
      try {
        return this.t3.dispatch(payload);
      } catch (error) {
        if (!error.rejected) client.connected = false;
        throw error;
      }
    };
    client.subscribe = (method, payload, { onChunk }) => onChunk([{ kind: 'snapshot', projection: this.t3.projection() }]);
    const actions = new StandbyActions({ state, t3: client, router: null });
    this.hub = { state, client, actions, bridge: new MacBridge({ state }) };
    this.hearShell();
  }

  hearShell() { if (this.hub.client.connected) this.hub.client.threads.set(THREAD, this.t3.shell()); }

  cards() {
    const { state, client } = this.hub;
    return buildStandbyPhoneView({ key: 'activity', state, t3: client, nowMs: 1_800_000_000_000 }).rows.filter((row) => row.kind === 'ask');
  }

  look() { [this.seen = this.seen] = this.cards().map((card) => card.id); }

  async press(value) {
    const { bridge, actions, state } = this.hub;
    const onMac = bridge.macAwake && this.mac.card;
    const { status, json } = onMac
      ? { status: await this.mac.press(onMac.id, value) }
      : await actions.perform({ act: 'ask', id: this.seen, value });
    const stood = json?.stood;
    if (stood && (stood === value || !this.t3.story.includes(stood))) this.problem = `A press on ${value} was told ${stood} stands, but T3 was told ${this.t3.story.join(', ')}`;
    if (status !== 200) return status;
    const recorded = [...(state.reconcile.takenSince?.actions || []), ...state.reconcile.actions];
    const settled = onMac ? onMac.request : recorded.at(-1)?.request;
    if (!settled) {
      this.problem = 'An answer on your phone left nothing for your Mac to know it by';
      return status;
    }
    this.settledRun = readAnswerId(settled).run;
    if (!onMac) this.hubHeardOf = this.settledRun;
    const [held] = this.t3.answersTo(this.settledRun);
    if (value !== 'ignore' && held !== value) this.problem = `A press on ${value} was told it worked, but T3 holds ${held}`;
    return status;
  }

  check() {
    if (this.problem) return this.problem;
    const answers = this.t3.answersTo(this.t3.askedIn);
    if (answers.length > 1) return `T3 took ${answers.join(' then ')} for one request`;
    const isSettled = this.settledRun === this.t3.askedIn;
    const { bridge, client } = this.hub;
    const shown = this.cards().length;
    const hasReadTheThread = client.projections.get(THREAD)?.turnItems.length === this.t3.items.length;
    if (shown > 1) return 'The phone shows one request twice';
    if (!bridge.macAwake && isSettled && shown && (this.hubHeardOf === this.t3.askedIn || hasReadTheThread)) return 'A card you answered is back on your phone';
    if (this.mac.link && this.macIsUpToDate && isSettled && this.mac.card) return 'A card you answered is back on your Mac';
    if (!bridge.macAwake && answers.length && hasReadTheThread && shown) return 'The hub has read your answer and still shows the card';
    const isOpen = !isSettled && answers.length === 0 && !this.t3.working;
    const { isWorking, lastRunID } = this.hub.state.snapshot.listed[THREAD];
    const waitsForTheMac = !isWorking && lastRunID === this.t3.runs.at(-1).id && !this.hub.state.snapshot.waiting.reports.length;
    if (isOpen && !bridge.macAwake && hasReadTheThread && !shown && !waitsForTheMac) return 'A card nobody answered is gone from your phone';
    if (isOpen && this.macIsUpToDate && !this.mac.card) return 'A card nobody answered is gone from your Mac';
    return null;
  }

  key() {
    const { state, client, bridge } = this.hub;
    return JSON.stringify([
      this.t3.story, this.t3.runs.map((run) => run.status), [...this.t3.receipts], this.t3.mishap, this.seen, this.settledRun, this.hubHeardOf, this.macIsUpToDate,
      state.reconcile.actions.map((action) => [action.id, action.request]), [...state.handled().requests].sort(), state.snapshot.waiting.reports.map((card) => [card.id, card.request]),
      client.connected, client.threads.get(THREAD)?.status, client.projections.get(THREAD)?.turnItems.length, state.reconcile.refused, this.mac.refused, this.t3.turnedDown,
      bridge.macAwake, state.snapshot.listed[THREAD], this.mac.listed, client.startOfRead(client.projections.get(THREAD)).isWhole, this.mac.card, [...this.mac.settled].sort(), [...this.mac.filed], this.mac.heard.length, Boolean(this.mac.link),
    ]);
  }

  pressesUntilHeard() {
    return 1 + [...this.t3.receipts.values()].filter((receipt) => receipt === 'refused').length;
  }

  async pressEverythingLeft() {
    const { bridge, client } = this.hub;
    if (asleep(this) && client.connected && !this.t3.mishap && this.cards().length) {
      this.look();
      let status = 409;
      for (let presses = 0; presses < this.pressesUntilHeard() && status === 409 && this.cards()[0]?.id === this.seen; presses += 1) status = await this.press('accept');
      if (status === 503) return 'A card on your phone can never be answered';
      if (status === 409 && this.cards().length && this.cards()[0].id === this.seen) return 'A card on your phone turns every answer away';
    }
    this.t3.mishap = null;
    if (!bridge.macAwake) this.mac.wake();
    this.mac.readT3();
    this.mac.hear();
    for (let presses = 0; presses < this.pressesUntilHeard() && this.mac.card; presses += 1) await this.press('decline');
    return this.mac.card ? 'A card on your Mac turns every answer away' : null;
  }

  end() { this.hub.bridge.stop(); }

}

const asleep = (world) => !world.hub.bridge.macAwake;
const press = (value) => ({ can: (world) => world.seen && (asleep(world) || world.mac.card), run: (world) => world.press(value) });
const mishap = (kind) => ({ can: (world) => !world.t3.mishap && world.t3.answersTo(world.t3.askedIn).length === 0, run: (world) => { world.t3.mishap = kind; } });

const STEPS = {
  'you press Allow': press('accept'),
  'you press Deny': press('decline'),
  'you press Ignore on your phone': { can: (world) => world.seen && asleep(world), run: (world) => world.press('ignore') },
  'you press Allow and Deny at once': { can: (world) => world.seen && asleep(world), run: (world) => Promise.all([world.press('accept'), world.press('decline')]) },
  'your Mac wakes while an Allow is on its way': {
    can: (world) => world.seen && asleep(world),
    run: async (world) => {
      world.duringSend = () => { world.duringSend = null; world.mac.wake(); world.macIsUpToDate = false; };
      await world.press('accept');
      world.duringSend = null;
    },
  },
  'you press Deny on your Mac while an Allow is on its way': {
    can: (world) => world.seen && asleep(world),
    run: async (world) => {
      world.duringSend = async () => {
        world.duringSend = null;
        world.mac.wake();
        world.mac.readT3();
        world.macIsUpToDate = false;
        await world.mac.press(world.mac.card?.id, 'decline');
      };
      await world.press('accept');
      world.duringSend = null;
    },
  },
  'the next message is lost': mishap('message lost'),
  'the next message arrives and its reply is lost': mishap('reply lost'),
  'T3 takes the next message and says it failed': mishap('reply says it failed'),
  'T3 refuses to steer': mishap('steer refused'),
  'T3 refuses to steer and forgets it did': mishap('steer refused and forgotten'),
  'T3 refuses the next press for good': mishap('press refused'),
  'the hub reaches T3 again': {
    can: (world) => !world.hub.client.connected,
    run: async (world) => {
      world.hub.client.connected = true;
      world.hearShell();
      world.hub.client.emit('connection', true);
      await new Promise(setImmediate);
    },
  },
  'the hub restarts': {
    can: asleep,
    run: (world) => { world.hub.bridge.stop(); world.startHub(); },
  },
  'you open the thread': {
    can: (world) => asleep(world) && world.hub.client.connected,
    run: (world) => world.hub.client.getWholeThread(THREAD),
  },
  'the hub reads the end of the thread': {
    can: (world) => asleep(world) && world.hub.client.connected,
    run: (world) => world.hub.client.getThreadProjection(THREAD),
  },
  'the run ends without a reply': { can: (world) => world.t3.working, run: (world) => world.t3.stopWithoutAReply() },
  'it asks the same again': { can: (world) => world.t3.story.filter((event) => event === 'asked').length < 2, run: (world) => { world.t3.ask(); world.macIsUpToDate = false; } },
  'your Mac wakes': { can: (world) => !world.mac.link, run: (world) => { world.mac.wake(); world.macIsUpToDate = false; } },
  'your Mac reads T3 and the hub': {
    can: (world) => world.mac.link && !world.macIsUpToDate,
    run: (world) => { world.mac.readT3(); world.mac.hear(); world.macIsUpToDate = true; },
  },
  'your Mac hears of a run and tells the hub before it reads it': {
    can: (world) => world.mac.link && world.mac.listed.lastRunID !== world.t3.runs.at(-1).id,
    run: (world) => { world.mac.hearOfRuns(); world.mac.tellHub(); },
  },
  'your Mac hears the hub before T3': { can: (world) => world.mac.heard.length > 0, run: (world) => world.mac.hear() },
  'your Mac tells the hub': { can: (world) => world.mac.link, run: (world) => world.mac.tellHub() },
  'your Mac sleeps': { can: (world) => world.mac.link, run: (world) => { world.mac.sleep(); world.macIsUpToDate = false; } },
};

async function play(dir, steps) {
  const world = new World(dir);
  await STEPS['you open the thread'].run(world);
  world.look();
  for (const name of steps) {
    await STEPS[name].run(world);
    world.hearShell();
    if (asleep(world)) world.look();
  }
  return world;
}

const STARTS = [
  [],
  ['your Mac wakes', 'your Mac reads T3 and the hub'],
  ['your Mac wakes', 'your Mac reads T3 and the hub', 'it asks the same again'],
  ['your Mac wakes', 'your Mac reads T3 and the hub', 'you press Allow', 'your Mac tells the hub'],
  ['your Mac wakes', 'your Mac reads T3 and the hub', 'your Mac tells the hub', 'you press Allow', 'your Mac sleeps'],
  ['you press Ignore on your phone', 'your Mac wakes', 'your Mac reads T3 and the hub'],
  ['T3 refuses to steer', 'you press Allow', 'it asks the same again'],
  ['T3 refuses the next press for good', 'you press Allow', 'the hub restarts'],
];

const deepest = Number(process.env.ANSWER_ORDERS_DEPTH || 3);

STARTS.forEach((start, index) => it(`takes one answer to one request and never brings it back, in every order after: ${start.join(', ') || 'your Mac sleeps'}`, async () => {
  const dir = makeTempDir();
  const seen = new Set();
  let orders = [start];
  try {
    for (let depth = 0; depth <= deepest; depth += 1) {
      const next = [];
      for (const steps of orders) {
        const world = await play(dir, steps);
        const key = world.key();
        const possible = Object.keys(STEPS).filter((name) => STEPS[name].can(world));
        const problem = world.check() || (seen.has(key) ? null : await world.pressEverythingLeft() || world.check());
        world.end();
        assert.equal(problem, null, `${problem}, after: ${steps.join(', ')}`);
        if (seen.has(key)) continue;
        seen.add(key);
        next.push(...possible.map((name) => [...steps, name]));
      }
      orders = next;
    }
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
  console.log(`start ${index}: ${seen.size} states`);
}));
