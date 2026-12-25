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
import { asT3SendsIt, latestRowsOf, makeTempDir } from './helpers.mjs';
import { MacFrames } from './mac-frames.mjs';

const THREAD = 'th-1';
const ASK = 'Merge the tidy-up';
const REPOSITORY = 'github.com/example/alpha';
const ROWS_IN_A_READ = 3;
const MARK = markOf({ threadId: THREAD, kind: 'ask', words: [ASK] });
const SAYS = { accept: 'pressed Allow', decline: 'pressed Deny' };
const TRIES_IN_A_PRESS = 2;
const REASONS = ['Its tests pass.', 'Two of its tests fail.'];
const START_OF_TIME = 1_700_000_000_000;
const CLOCKS = {
  'no time passes': () => () => START_OF_TIME,
  'every look at the clock is later than the last': () => {
    let looks = 0;
    return () => START_OF_TIME + (looks += 1);
  },
};

class StandInT3 {
  constructor(now) {
    this.now = now;
    this.runs = [];
    this.items = [];
    this.story = [];
    this.askings = [];
    this.receipts = new Map();
    this.mishap = null;
    this.turnedDown = 0;
    this.problem = null;
    this.ask();
  }

  get asking() { return this.askings.at(-1); }

  get askedIn() { return this.asking.run; }

  get working() { return this.runs.some((run) => run.status === 'running'); }

  time() { return new Date(this.now()).toISOString(); }

  start(messageId, text) {
    const id = `run-${this.runs.length + 1}`;
    this.runs.push({ id, userMessageId: messageId, status: 'running', ordinal: this.runs.length + 1 });
    this.say({ type: 'user_message', messageId, createdBy: 'user', text }, id);
  }

  say(item, runId = this.runs.at(-1).id) {
    this.items.push({ id: `item-${this.items.length}`, ordinal: this.items.length, runId, startedAt: this.time(), ...item });
  }

  report(request) {
    if (!this.working) this.start(`note-${this.runs.length}`, 'Go on.');
    this.say({ type: 'assistant_message', text: `Well.\n\n\`\`\`shades-request\n${JSON.stringify(request)}\n\`\`\`` });
    this.runs.at(-1).status = 'completed';
  }

  ask(why = REASONS[0]) {
    this.report({ ask: ASK, why });
    this.askings.push({ run: this.runs.at(-1).id, why, isTakenBack: false });
    this.story.push('asked');
  }

  takeBack() {
    this.report({ withdraw: ASK });
    this.asking.isTakenBack = true;
  }

  workOn() {
    if (!this.working) this.start(`note-${this.runs.length}`, 'And tidy the rest.');
    for (let row = 0; row < ROWS_IN_A_READ; row += 1) this.say({ type: 'command_execution', status: 'completed' });
    this.stopWithoutAReply();
  }

  stopWithoutAReply() { this.runs.at(-1).status = 'interrupted'; }

  shell() {
    const last = this.runs.at(-1);
    return {
      id: THREAD, projectId: 'p', title: 'Alpha: Tidy', status: last.status, latestRunId: last.id, activeRunId: this.working ? last.id : null, createdBy: 'user', lineage: {}, updatedAt: this.time(),
    };
  }

  projection() {
    return asT3SendsIt({ thread: { id: THREAD, title: 'Alpha: Tidy', projectId: 'p' }, runs: this.runs.map((run) => ({ ...run })), turnItems: this.items, plans: [] });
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
    const asked = readAnswerId(payload.messageId).run;
    if (asked !== this.askedIn) this.problem = `An answer to ${asked} went once ${this.askedIn} had asked again`;
    if (this.asking.isTakenBack) this.problem = 'An answer went to a request the thread took back';
    const said = Object.keys(SAYS).find((value) => payload.text.includes(SAYS[value]));
    if (this.working) this.say({ type: 'user_message', messageId: payload.messageId, createdBy: 'agent', text: payload.text });
    else this.start(payload.messageId, payload.text);
    this.story.push(said);
    if (mishap === 'reply lost') throw new Error('T3 Code closed the connection');
    if (mishap === 'reply says it failed') throw Object.assign(new Error('Something went wrong.'), { rejected: true });
    return { sequence: 1 };
  }

  answersTo(run) {
    const since = this.story.join(' ').split('asked').slice(1 + this.askings.findIndex((asking) => asking.run === run)).join('');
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
    this.frames = new MacFrames();
  }

  hearOfRuns() {
    this.listed = { isWorking: this.world.t3.working, lastRunID: this.world.t3.runs.at(-1).id };
  }

  readT3() {
    this.hearOfRuns();
    const requests = new ThreadRequests(THREAD, this.world.t3.projection());
    for (const id of requests.answers.keys()) this.settle(id);
    for (const report of requests.reports) {
      if (this.filed.has(report.run)) continue;
      this.filed.add(report.run);
      if (report.takenBack.includes(ASK) && this.card) this.settle(this.card.request);
      if (!report.requests.has(MARK)) continue;
      const request = answerIdOf(report.run, MARK);
      const { ask } = report.requests.get(MARK);
      this.entries += 1;
      const id = `change-${this.entries}`;
      this.card = this.settled.has(request) ? null : { id, request, ask, shown: `the Mac's ${id}, for: ${ask.why}` };
    }
  }

  settle(request) {
    this.settled.add(request);
    if (this.card?.request === request) this.card = null;
  }

  hear() {
    for (const actions of this.heard.splice(0)) {
      for (const action of actions) {
        if (this.card?.id === action.id && this.card.shown === action.shown) this.settle(this.card.request);
        if (action.request) this.settle(action.request);
      }
      this.link.emit('message', JSON.stringify({ type: 'reconcile_ack', ids: actions.map((action) => action.key) }));
    }
  }

  snapshot() {
    return {
      syncedAt: this.world.now(),
      kittens: [{ id: '/k/alpha', name: 'Alpha', folder: '/k/alpha', seesScreen: true, runsOn: 'server', folderRepositoryKey: REPOSITORY }],
      listed: { [THREAD]: { machine: 'server', title: 'Alpha: Tidy', ...this.listed } },
      unreadThreads: this.world.synced % 2 ? [THREAD] : [],
      waiting: {
        reports: this.card ? [{ ...this.card, ask: { ...this.card.ask, readFromWords: false }, threadID: THREAD, threadTitle: 'Alpha: Tidy', kind: 'decision', text: ASK, at: 1, machine: 'server' }] : [],
        settled: [...this.settled],
      },
    };
  }

  tellHub() {
    const frame = this.frames.next(this.snapshot());
    if (frame) this.link.emit('message', JSON.stringify(frame));
    const { askedIn } = this.world.t3;
    if (this.settled.has(answerIdOf(askedIn, MARK))) this.world.runsTheHubHeardOf.add(askedIn);
  }

  wake() {
    this.heard = [];
    this.frames.connected();
    this.link = Object.assign(new EventEmitter(), {
      isOpen: true,
      sendJson: (message) => {
        if (message.type === 'reconcile') this.heard.push(message.actions);
        if (message.type === 'snapshot_wanted') this.world.problem = 'The hub couldn\'t use what your Mac said had changed';
      },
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

  async press({ id, shown }, value) {
    if (this.card?.id !== id || this.card.shown !== shown) return 409;
    const { request, ask } = this.card;
    const { run, mark } = readAnswerId(request);
    const taken = () => new ThreadRequests(THREAD, this.world.t3.projection()).answerTo(run, mark);
    const text = `They ${SAYS[value]} on it.`;
    const first = (this.refused[request] || 0) + 1;
    const requests = new ThreadRequests(THREAD, this.world.t3.projection());
    const newest = requests.newest({ ask });
    if (!taken() && (newest.run !== run || newest.request.ask.why !== ask.why || requests.isTakenBack(run, { ask }))) return 409;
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
  constructor(dir, now) {
    this.dir = dir;
    this.now = now;
    for (const name of fs.readdirSync(dir)) if (name.endsWith('.json')) fs.rmSync(path.join(dir, name));
    this.t3 = new StandInT3(now);
    this.settledRuns = new Set();
    this.runsTheHubHeardOf = new Set();
    this.problem = null;
    this.mac = new StandInMac(this);
    this.startHub();
    this.mac.wake();
    this.mac.tellHub();
    this.mac.sleep();
  }

  startHub() {
    const { now } = this;
    const state = new HubState({ stateDir: this.dir, bridgeToken: 'b', now });
    const client = new T3Client({ origin: 'http://127.0.0.1:1', stateDir: this.dir, now });
    client.projects.set('p', { id: 'p', title: 'Alpha', workspaceRoot: '/srv/alpha', repositoryIdentity: { canonicalKey: REPOSITORY } });
    client.connected = true;
    client.call = async (method, payload) => {
      if (!client.connected) throw new Error('T3 Code is not connected');
      if (method === 'orchestration.getThreadProjection') return latestRowsOf(this.t3.projection(), ROWS_IN_A_READ);
      await this.duringSend?.();
      try {
        return this.t3.dispatch(payload);
      } catch (error) {
        if (!error.rejected) {
          client.connected = false;
          client.shellFresh = false;
        }
        throw error;
      }
    };
    client.subscribe = (method, payload, { onChunk }) => {
      const { duringRead } = this;
      this.duringRead = null;
      const during = duringRead?.();
      const projection = this.t3.projection();
      Promise.resolve(during?.()).then(() => onChunk([{ kind: 'snapshot', projection }]));
    };
    const actions = new StandbyActions({ state, t3: client, router: null, now });
    this.hub = { state, client, actions, bridge: new MacBridge({ state, now }) };
    this.hearShell();
  }

  crashHub() {
    clearInterval(this.hub.bridge.heartbeatTimer);
    clearTimeout(this.hub.state.snapshotSaveTimer);
    this.mac.link = null;
    this.mac.heard = [];
    this.startHub();
  }

  hearShell() {
    if (this.hub.client.connected) {
      this.hub.client.threads.set(THREAD, this.t3.shell());
      this.hub.client.shellFresh = true;
    }
  }

  cards() {
    const { state, client } = this.hub;
    return buildStandbyPhoneView({ key: 'activity', state, t3: client, nowMs: this.now() }).rows.filter((row) => row.kind === 'ask');
  }

  look() {
    [this.seen = this.seen] = this.cards().map(({ id, shown }) => ({ id, shown }));
    this.first ??= this.seen;
  }

  async press(value, card = this.hub.bridge.macAwake ? this.mac.card : this.seen) {
    const { bridge, actions, state } = this.hub;
    const isOnMac = bridge.macAwake;
    const onMac = isOnMac && this.mac.card;
    const { status, json } = isOnMac
      ? { status: await this.mac.press(card, value) }
      : await actions.perform({ act: 'ask', ...card, value });
    const stood = json?.stood;
    if (stood && (stood === value || !this.t3.story.includes(stood))) this.problem = `A press on ${value} was told ${stood} stands, but T3 was told ${this.t3.story.join(', ')}`;
    if (status !== 200) return status;
    const recorded = [...state.reconcile.takenSince, ...state.reconcile.actions];
    const settled = onMac ? onMac.request : recorded.findLast((action) => action.pressed === card.shown)?.request;
    if (!settled) {
      this.problem = 'An answer on your phone left nothing for your Mac to know it by';
      return status;
    }
    const { run } = readAnswerId(settled);
    this.settledRuns.add(run);
    if (!onMac) this.runsTheHubHeardOf.add(run);
    const [held] = this.t3.answersTo(run);
    if (value !== 'ignore' && held !== value) this.problem = `A press on ${value} was told it worked, but T3 holds ${held}`;
    return status;
  }

  check() {
    if (this.problem || this.t3.problem) return this.problem || this.t3.problem;
    const { isTakenBack } = this.t3.asking;
    const answers = this.t3.answersTo(this.t3.askedIn);
    if (answers.length > 1) return `T3 took ${answers.join(' then ')} for one request`;
    const isSettled = this.settledRuns.has(this.t3.askedIn);
    const { bridge, client } = this.hub;
    const shown = this.cards().length;
    const hasReadTheThread = client.projections.get(THREAD)?.turnItems.length === this.t3.items.length;
    if (shown > 1) return 'The phone shows one request twice';
    if (!bridge.macAwake && isSettled && shown && (this.runsTheHubHeardOf.has(this.t3.askedIn) || hasReadTheThread)) return 'A card you answered is back on your phone';
    if (this.mac.link && this.macIsUpToDate && isSettled && this.mac.card) return 'A card you answered is back on your Mac';
    if (!bridge.macAwake && answers.length && hasReadTheThread && shown) return 'The hub has read your answer and still shows the card';
    if (!bridge.macAwake && isTakenBack && hasReadTheThread && shown) return 'A request the thread took back is still on your phone';
    if (this.mac.link && this.macIsUpToDate && isTakenBack && this.mac.card) return 'A request the thread took back is still on your Mac';
    const isOpen = !isSettled && !isTakenBack && answers.length === 0 && !this.t3.working;
    const { isWorking, lastRunID } = this.hub.state.snapshot.listed[THREAD];
    const waitsForTheMac = !isWorking && lastRunID === this.t3.runs.at(-1).id && !this.hub.state.snapshot.waiting.reports.length;
    if (isOpen && !bridge.macAwake && hasReadTheThread && !shown && !waitsForTheMac) return 'A card nobody answered is gone from your phone';
    if (isOpen && this.macIsUpToDate && !this.mac.card) return 'A card nobody answered is gone from your Mac';
    return null;
  }

  key() {
    const { state, client, bridge } = this.hub;
    return JSON.stringify([
      this.t3.story, this.t3.runs.map((run) => run.status), [...this.t3.receipts], this.t3.mishap, this.t3.askings, this.t3.items.length, this.seen, this.first, [...this.settledRuns].sort(), [...this.runsTheHubHeardOf].sort(), this.macIsUpToDate,
      state.reconcile.actions.map((action) => [action.id, action.request, action.shown]), [...state.handled().requests].sort(), state.snapshot.waiting.reports.map((card) => [card.id, card.request, card.shown]),
      client.connected, client.threads.get(THREAD)?.status, client.projections.get(THREAD)?.turnItems.length, state.reconcile.refused, this.mac.refused, this.t3.turnedDown,
      bridge.macAwake, state.isSnapshotUnsaved, state.snapshot.listed[THREAD], this.mac.listed, client.startOfRead(client.projections.get(THREAD)).isWhole, this.mac.card, [...this.mac.settled].sort(), [...this.mac.filed], this.mac.heard.length, Boolean(this.mac.link),
    ]);
  }

  pressesUntilHeard() {
    return 1 + [...this.t3.receipts.values()].filter((receipt) => receipt === 'refused').length;
  }

  async pressEverythingLeft() {
    const { bridge, client } = this.hub;
    if (asleep(this) && client.connected && this.t3.working) {
      this.t3.stopWithoutAReply();
      this.hearShell();
    }
    if (asleep(this) && client.connected && !this.t3.mishap && this.cards().length) {
      this.look();
      let status = 409;
      for (let presses = 0; presses < this.pressesUntilHeard() && status === 409 && this.cards()[0]?.shown === this.seen.shown; presses += 1) status = await this.press('accept');
      if (status === 503) return 'A card on your phone can never be answered';
      if (status === 409 && this.cards()[0]?.shown === this.seen.shown) return 'A card on your phone turns every answer away';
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
        if (world.mac.card) await world.mac.press(world.mac.card, 'decline');
      };
      await world.press('accept');
      world.duringSend = null;
    },
  },
  'you press Allow on the first card you saw': { can: (world) => world.first && world.first !== world.seen && asleep(world), run: (world) => world.press('accept', world.first) },
  'you press Allow on what your phone still shows': { can: (world) => world.seen && !asleep(world), run: (world) => world.press('accept', world.seen) },
  'you press Deny while the hub reads the end of the thread': {
    can: (world) => world.seen && asleep(world),
    run: async (world) => {
      world.duringRead = () => () => world.hub.client.getThreadProjection(THREAD);
      await world.press('decline');
      world.duringRead = null;
    },
  },
  'it takes it back as you press Allow': {
    can: (world) => world.seen && asleep(world) && !world.t3.asking.isTakenBack,
    run: async (world) => {
      world.duringRead = () => world.t3.takeBack();
      await world.press('accept');
      world.duringRead = null;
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
  'the hub crashes while your Mac is awake': {
    can: (world) => world.mac.link,
    run: (world) => { world.crashHub(); world.macIsUpToDate = false; },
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
  'it asks the same again': { can: (world) => world.t3.askings.length < 2, run: (world) => { world.t3.ask(); world.macIsUpToDate = false; } },
  'it asks the same for another reason': { can: (world) => world.t3.askings.length < 2, run: (world) => { world.t3.ask(REASONS[1]); world.macIsUpToDate = false; } },
  'it takes it back': { can: (world) => !world.t3.asking.isTakenBack, run: (world) => { world.t3.takeBack(); world.macIsUpToDate = false; } },
  'it works on something long': { can: (world) => world.t3.items.length < 9, run: (world) => { world.t3.workOn(); world.macIsUpToDate = false; } },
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

async function play(dir, steps, now) {
  const world = new World(dir, now);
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
  ['you press Ignore on your phone', 'your Mac wakes', 'your Mac tells the hub', 'your Mac tells the hub'],
  ['T3 refuses to steer', 'you press Allow', 'it asks the same again'],
  ['T3 refuses the next press for good', 'you press Allow', 'the hub restarts'],
  ['your Mac wakes', 'your Mac reads T3 and the hub', 'your Mac tells the hub', 'you press Allow', 'it works on something long', 'your Mac sleeps'],
  ['your Mac wakes', 'your Mac reads T3 and the hub', 'your Mac tells the hub', 'it asks the same again', 'your Mac reads T3 and the hub', 'you press Deny', 'it works on something long', 'your Mac sleeps'],
];

const deepest = Number(process.env.ANSWER_ORDERS_DEPTH || 3);

for (const [clock, startClock] of Object.entries(CLOCKS)) STARTS.forEach((start, index) => it(`takes one answer to one request and never brings it back while ${clock}, in every order after: ${start.join(', ') || 'your Mac sleeps'}`, async () => {
  const dir = makeTempDir();
  const seen = new Set();
  let orders = [start];
  try {
    for (let depth = 0; depth <= deepest; depth += 1) {
      const next = [];
      for (const steps of orders) {
        const world = await play(dir, steps, startClock());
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
  console.log(`start ${index}, ${clock}: ${seen.size} states`);
}));
