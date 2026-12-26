import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import fs from 'node:fs';
import path from 'node:path';
import { createInterface } from 'node:readline';
import { describe, it } from 'node:test';
import { setTimeout as nextTry } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { answerIdOf, markOfCard } from '../src/answers.mjs';
import { sha256Hex } from '../src/state.mjs';
import { connectFakeMacBridge, createFakeT3Server, makeSignedToken, makeTempDir } from './helpers.mjs';
import { MacFrames } from './mac-frames.mjs';
import { TOLD, deltaFrame, wholeFrame } from './recorded-frames.mjs';
import { StandInThread } from './standby.mjs';

const HUB = path.join(path.dirname(fileURLToPath(import.meta.url)), '../bin/shades-hub.mjs');
const BRIDGE_TOKEN = 'made-up-bridge-token';
const PHONE_KEY = 'made-up-phone-key';

class RunningHub {
  constructor(t3Origin) {
    this.dir = makeTempDir();
    this.t3Origin = t3Origin;
    fs.writeFileSync(path.join(this.dir, 'bridge-token'), `${BRIDGE_TOKEN}\n`);
    this.t3Bin = path.join(this.dir, 't3');
    const signIn = JSON.stringify({ sessionId: 'sess-hub', token: makeSignedToken('sess-hub'), expiresAt: new Date(Date.now() + 86_400_000 * 20) });
    fs.writeFileSync(this.t3Bin, `#!${process.execPath}\nconsole.log(${JSON.stringify(signIn)});\n`, { mode: 0o700 });
  }

  async start() {
    this.process = spawn(process.execPath, [
      HUB,
      '--host', '127.0.0.1',
      '--port', '0',
      '--state-dir', this.dir,
      '--t3-origin', this.t3Origin,
      '--t3-bin', this.t3Bin,
      '--kittens-dir', path.join(this.dir, 'no-kittens'),
    ], { stdio: ['ignore', 'pipe', 'inherit'] });
    const [listening] = await once(createInterface({ input: this.process.stdout }), 'line');
    this.port = Number(listening.match(/:(\d+)$/)[1]);
    while (!(await this.health()).t3Connected) await nextTry(20);
  }

  async crash() {
    const gone = once(this.process, 'exit');
    this.process.kill('SIGKILL');
    await gone;
  }

  async end() {
    if (this.process?.exitCode === null && this.process.signalCode === null) await this.crash();
    fs.rmSync(this.dir, { recursive: true, force: true });
  }

  get saved() {
    const file = path.join(this.dir, 'snapshot.json');
    const { ino, mtimeNs } = fs.statSync(file, { bigint: true });
    return { words: fs.readFileSync(file, 'utf8'), write: `${ino} ${mtimeNs}` };
  }

  async health() {
    return (await fetch(`http://127.0.0.1:${this.port}/healthz`)).json();
  }

  allow({ id, shown }) {
    return fetch(`http://127.0.0.1:${this.port}/act`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${PHONE_KEY}`, 'Content-Type': 'application/json', 'X-Shades': '1' },
      body: JSON.stringify({ act: 'ask', id, shown, value: 'accept' }),
    });
  }
}

class RunningMac {
  static async connect(hub) {
    const mac = new RunningMac();
    mac.bridge = await connectFakeMacBridge(hub.port, BRIDGE_TOKEN);
    mac.pings = 0;
    return mac;
  }

  async says(...frames) {
    for (const frame of frames) this.bridge.ws.sendJson(frame);
    this.pings += 1;
    const ts = `snapshot-${this.pings}`;
    const answered = new Promise((resolve) => {
      this.bridge.ws.on('message', (raw) => {
        const heard = JSON.parse(String(raw));
        if (heard.type === 'pong' && heard.ts === ts) resolve(heard);
      });
    });
    this.bridge.ws.sendJson({ type: 'ping', ts });
    return answered;
  }

  get asked() {
    return this.bridge.received.filter((heard) => heard.type === 'snapshot_wanted').length;
  }
}

async function withHub(work, setUp = () => {}) {
  const t3 = createFakeT3Server();
  setUp(t3);
  const { origin } = await t3.start();
  t3.registerToken('sess-hub', makeSignedToken('sess-hub'));
  const hub = new RunningHub(origin);
  try {
    await hub.start();
    await work(hub, t3);
  } finally {
    await hub.end();
    await t3.stop();
  }
}

const ASK = 'Send the made-up timetable';
const RUN = 'ferry-run-3';

function ferryAsking(t3) {
  t3.projects.set('proj-alpha', { id: 'proj-alpha', title: 'Ferry', workspaceRoot: '/made-up/server/ferry', repositoryIdentity: { canonicalKey: 'example.com/ferry' } });
  const ferry = new StandInThread(t3, 'ferry', 'Mochi: Ferry');
  t3.messageTakers.set('ferry', (message) => {
    ferry.start(`run-${ferry.runs.length + 1}`, message.text);
    ferry.runs.at(-1).userMessageId = message.messageId;
    ferry.items.at(-1).messageId = message.messageId;
    ferry.save();
  });
  ferry.start(RUN, 'Write the timetable');
  ferry.say(`It's ready.\n\n\`\`\`shades-request\n${JSON.stringify({ ask: ASK, why: 'Ready to go.' })}\n\`\`\``);
  ferry.end();
}

function onTheMac({ reports, settled }) {
  const { snapshot } = wholeFrame(TOLD);
  assert.equal(snapshot.listed.ferry.lastRunID, RUN);
  return { ...snapshot, waiting: { ...snapshot.waiting, reports, settled } };
}

describe('A real hub process, killed and started again', { timeout: 60_000 }, () => {
  it('writes only when words go, and has none of them after a crash', () => withHub(async (hub) => {
    const mac = await RunningMac.connect(hub);
    const pong = await mac.says(wholeFrame('quiet'));
    assert.deepEqual(pong.accepts, ['snapshot_delta']);
    const first = hub.saved;
    assert.ok(first.words.includes('PLANS-REPLY-1'));

    await mac.says(deltaFrame('quiet', 'working', 'recorded', 0));
    assert.equal(hub.saved.write, first.write, 'more of a reply being written waits');

    await mac.says(deltaFrame('working', 'plans turn private', 'recorded', 1));
    const second = hub.saved;
    assert.notEqual(second.write, first.write, 'a thread turning private does not');
    assert.equal(mac.asked, 0);

    await hub.crash();
    assert.equal(hub.saved.write, second.write);
    for (const words of ['PLANS-ASK-1', 'PLANS-REPLY-1', 'PLANS-REPORT']) assert.ok(!second.words.includes(words), words);

    await hub.start();
    const health = await hub.health();
    assert.equal(health.ok, true);
    assert.equal(health.macAwake, false);
    assert.equal(health.cachedSnapshotAt, JSON.parse(second.words).syncedAt);
  }));

  it('lives through a delta it can\'t use, asks once and takes the whole one', () => withHub(async (hub) => {
    const mac = await RunningMac.connect(hub);
    await mac.says(wholeFrame('quiet'));
    const wrong = deltaFrame('quiet', 'answered');
    const held = wholeFrame('quiet').snapshot.threads.chores.messages.length;
    const chores = { ...wrong.threads.set.chores, messages: { of: held, parts: [[0, held], [0, held]] } };
    wrong.threads = { set: { chores }, gone: [] };
    await mac.says(wrong);
    assert.equal(mac.asked, 1);
    await mac.says(wholeFrame('answered', 'next'));
    await mac.says(deltaFrame('answered', 'chores are gone', 'next'));
    assert.equal(mac.asked, 1);
    assert.ok(!hub.saved.words.includes('CHORES-3'));
    assert.equal((await hub.health()).ok, true);
  }));

  it('takes an Allow while the Mac offers one, and never one the Mac took back or you dealt with there just before a crash', () => withHub(async (hub, t3) => {
    const pairs = { type: 'auth_sync', pairedHashes: [sha256Hex(PHONE_KEY)] };
    const sent = () => t3.rpcLog.filter((call) => call.payload?.type === 'message.dispatch').length;
    const ask = { ask: ASK, why: 'Ready to go.', readFromWords: false };
    const request = answerIdOf(RUN, markOfCard('ferry', { ask }));
    const report = { id: 'r-ferry', request, threadID: 'ferry', threadTitle: 'Ferry', kind: 'decision', text: 'It\'s ready', at: 1, machine: 'server' };
    const card = { ...report, ask, shown: 'the card with an Allow' };
    const offered = onTheMac({ reports: [card], settled: [] });
    const since = {
      'took it back': onTheMac({ reports: [{ ...report, shown: 'the card without one' }], settled: [] }),
      'heard you deal with it': onTheMac({ reports: [], settled: [request] }),
    };
    for (const [what, after] of Object.entries(since)) {
      const mac = await RunningMac.connect(hub);
      const frames = new MacFrames(what);
      await mac.says(pairs, frames.next(offered), frames.next(after));
      assert.equal(mac.asked, 0);
      await hub.crash();
      await hub.start();
      assert.equal((await hub.allow(card)).status, 409, `the Mac ${what}`);
      assert.equal(sent(), 0, `the Mac ${what}`);
    }

    const mac = await RunningMac.connect(hub);
    await mac.says(new MacFrames('offered').next(offered));
    await hub.crash();
    await hub.start();
    assert.equal((await hub.allow(card)).status, 200, 'one the Mac still offers is sent');
    assert.equal(sent(), 1);
  }, ferryAsking));
});
