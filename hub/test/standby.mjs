import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import { decryptPayload, generateVapidKeyPair, toBase64Url } from '../src/push.mjs';
import { createHubServer } from '../src/server.mjs';
import { sha256Hex } from '../src/state.mjs';
import { connectFakeMacBridge, createFakeT3Server, makeSignedToken, makeTempDir } from './helpers.mjs';

const PHONE = 'phone-standby-token';
const BRIDGE = 'bridge-standby-token';
const REPOSITORY = 'github.com/example/alpha';

export async function until(what, check, limitMs = 5000) {
  const deadline = Date.now() + limitMs;
  for (;;) {
    const found = await check();
    if (found) return found;
    if (Date.now() > deadline) throw new Error(`Never happened: ${what}`);
    await new Promise((resolve) => { setTimeout(resolve, 5); });
  }
}

export class StandInThread {
  constructor(t3, id, title) {
    this.t3 = t3;
    this.runs = [];
    this.items = [];
    this.stored = 0;
    this.clock = Date.now() - 3_600_000;
    this.shell = {
      id,
      projectId: 'proj-alpha',
      title,
      status: 'completed',
      providerInstanceId: 'claudeAgent',
      modelSelection: { instanceId: 'claudeAgent', model: 'claude-opus-5-6' },
      lineage: {},
      latestRunId: null,
      activeRunId: null,
      createdBy: 'user',
      updatedAt: this.tick(),
    };
    t3.threads.set(id, this.shell);
    this.save();
  }

  tick() {
    this.clock += 1000;
    return new Date(this.clock).toISOString();
  }

  store(item) {
    this.items.push({ ordinal: this.stored, ...item });
    this.stored += 1;
  }

  save() {
    const { id, title, projectId, latestRunId, pendingRuntimeRequest } = this.shell;
    this.t3.projections.set(id, {
      thread: { title, projectId, createdBy: 'user', latestRunId },
      runs: this.runs.map((run) => ({ ...run })),
      turnItems: [...this.items],
      runtimeRequests: pendingRuntimeRequest ? [{ id: pendingRuntimeRequest.id, status: 'pending' }] : [],
      plans: [],
    });
  }

  tell(changes) {
    Object.assign(this.shell, changes, { updatedAt: this.tick() });
    this.save();
    this.t3.broadcastShell({ kind: 'thread.updated', location: 'active', thread: { ...this.shell } });
  }

  start(runId, asked) {
    const at = this.tick();
    this.runs.push({ id: runId, userMessageId: `m-${runId}`, status: 'running', ordinal: this.runs.length + 1, startedAt: at });
    this.store({ id: `u-${runId}`, type: 'user_message', runId, messageId: `m-${runId}`, createdBy: 'user', text: asked, startedAt: at });
    this.tell({ status: 'running', latestRunId: runId, activeRunId: runId, pendingRuntimeRequest: null });
  }

  hear(text) {
    const id = `u-${this.items.length}`;
    this.store({ id, type: 'user_message', runId: this.shell.latestRunId, messageId: `m-${id}`, createdBy: 'user', text, startedAt: this.tick() });
    this.tell({});
  }

  say(text, { began = null } = {}) {
    const at = this.tick();
    const runId = this.shell.latestRunId;
    this.store({ id: `a-${runId}-${this.items.length}`, type: 'assistant_message', runId, text, startedAt: began || at, updatedAt: at });
    this.tell({});
  }

  work(steps, type = 'command_execution', fields = {}) {
    const runId = this.shell.latestRunId;
    for (let count = 0; count < steps; count += 1) {
      const at = this.tick();
      this.store({ id: `c-${runId}-${this.items.length}`, type, nativeItemRef: { driver: 'claudeAgent', nativeId: at }, runId, status: 'completed', input: 'made up', startedAt: at, updatedAt: at, ...fields });
    }
    this.tell({});
  }

  asks(type, fields = {}) {
    const at = this.tick();
    this.store({ id: `r-${this.items.length}`, type, runId: this.shell.latestRunId, status: 'pending', startedAt: at, updatedAt: at, ...fields });
  }

  needs(requestId, kind = 'command') {
    const item = `${this.shell.id}:turn-item:runtime-request:${requestId}`;
    if (requestId) this.asks(kind === 'user_input' ? 'user_input_request' : 'approval_request', { requestId });
    if (requestId && !this.t3.turnItems.has(item)) this.t3.turnItems.set(item, { id: 'item', prompt: 'make tidy' });
    this.tell({ pendingRuntimeRequest: requestId && { id: requestId, kind, createdAt: this.tick(), blocking: true } });
  }

  end(status = 'completed') {
    if (status === 'interrupted') this.asks('run_interrupt_request');
    const run = this.runs[this.runs.length - 1];
    run.status = status;
    run.completedAt = this.tick();
    this.tell({ status, activeRunId: null, pendingRuntimeRequest: null });
  }

  takeBack() {
    const run = this.runs.findLast(({ status }) => status !== 'rolled_back');
    run.status = 'rolled_back';
    this.tell({ status: 'completed', latestRunId: this.runs.findLast(({ status }) => status !== 'rolled_back')?.id || null, activeRunId: null, pendingRuntimeRequest: null });
  }
}

export async function startStandby(hubOptions = {}) {
  const t3 = createFakeT3Server();
  const { origin } = await t3.start();
  const token = makeSignedToken('sess-standby');
  t3.registerToken('sess-standby', token);
  t3.projects.set('proj-alpha', {
    id: 'proj-alpha', title: 'Alpha', workspaceRoot: '/srv/kittens/alpha', repositoryIdentity: { canonicalKey: REPOSITORY },
  });

  const stateDir = makeTempDir();
  const vapid = generateVapidKeyPair();
  const phoneKeys = crypto.createECDH('prime256v1');
  phoneKeys.generateKeys();
  const phoneAuth = toBase64Url(crypto.randomBytes(16));
  const pushes = [];
  const open = new Set();
  const drawn = new Map();
  let hub = null;
  let port = null;

  const startHub = async () => {
    hub = createHubServer({
      host: '127.0.0.1',
      port: 0,
      stateDir,
      t3Origin: origin,
      bridgeToken: BRIDGE,
      localKittens: [],
      execFileImpl: async () => ({
        stdout: JSON.stringify({ sessionId: 'sess-standby', token, expiresAt: new Date(Date.now() + 20 * 86_400_000).toISOString() }),
      }),
      pushSendHttp: async (request) => {
        pushes.push(JSON.parse(decryptPayload(request.body, toBase64Url(phoneKeys.getPrivateKey()), phoneAuth).toString('utf8')));
        return 201;
      },
      ...hubOptions,
    });
    ({ port } = await hub.start());
    await until('the hub reads T3', () => hub.t3.connected && hub.t3.threads.size === t3.threads.size);
  };

  const snapshot = (changes = {}) => ({
    notifyFinished: 'on',
    kittens: [{
      id: '/kittens/alpha',
      name: 'Alpha',
      folder: '/kittens/alpha',
      project: '/kittens/alpha',
      planned: false,
      seesScreen: true,
      runsOn: 'server',
      projectRepositoryKey: REPOSITORY,
      folderRepositoryKey: REPOSITORY,
    }],
    threads: {},
    listed: {},
    ...changes,
    waiting: { approvals: [], questions: [], reports: [], ideas: [], settled: [], ...changes.waiting },
  });

  const night = {
    t3,
    pushes,
    stateDir,
    snapshot,
    startHub,
    get hub() { return hub; },
    thread: (id, title) => new StandInThread(t3, id, title),

    async wake(handlers = {}) {
      const mac = await connectFakeMacBridge(port, BRIDGE, handlers);
      await until('the hub sees the Mac', () => hub.bridge.macAwake);
      return mac;
    },

    async sleep(mac, last = snapshot()) {
      mac.ws.sendJson({
        type: 'auth_sync',
        pairedHashes: [sha256Hex(PHONE)],
        vapidPrivateKey: vapid.privateKey,
        vapidPublicKey: vapid.publicKey,
        pushSubscriptions: [{ endpoint: 'https://web.push.apple.com/standby', p256dh: toBase64Url(phoneKeys.getPublicKey()), auth: phoneAuth }],
      });
      mac.ws.sendJson({ type: 'snapshot_sync', snapshot: last });
      mac.ws.sendJson({ type: 'mac_sleeping' });
      await until('the hub sees the Mac sleep', () => !hub.bridge.macAwake);
      mac.ws.close();
    },

    look(key, page = key, { sendsProof = true } = {}) {
      const views = [];
      const request = http.request({
        hostname: '127.0.0.1', port, path: `/events?key=${encodeURIComponent(key)}&page=${encodeURIComponent(page)}${sendsProof ? '&proof=1' : ''}`, headers: { Authorization: `Bearer ${PHONE}` },
      }, (response) => {
        let text = '';
        response.setEncoding('utf8');
        response.on('error', () => {});
        response.on('data', (chunk) => {
          const blocks = (text + chunk).split('\n\n');
          text = blocks.pop();
          for (const block of blocks) {
            if (!block.startsWith('data: ')) continue;
            const view = JSON.parse(block.slice('data: '.length));
            const before = views[views.length - 1]?.rows || [];
            view.rows = view.rows.map((row) => (row.kind === 'same' ? before.find((old) => old.id === row.id) : row));
            views.push(view);
            for (const row of view.rows) if (row.shown) drawn.set(row.id, row.shown);
          }
        });
      });
      request.on('error', () => {});
      request.end();
      const place = {
        get rows() { return views[views.length - 1]?.rows || []; },
        shows: (words) => JSON.stringify(place.rows).includes(words),
        lost: (...words) => words.filter((said) => {
          const shown = views.map(({ rows }) => JSON.stringify(rows).includes(said));
          return !shown.includes(true) || shown.lastIndexOf(false) > shown.indexOf(true);
        }),
        everShown: (words) => views.some(({ rows }) => JSON.stringify(rows).includes(words)),
        until: (what, check) => until(what, () => views.length > 0 && check(place)),
        close: () => { open.delete(place); request.destroy(); },
      };
      open.add(place);
      return place;
    },

    shownOn: (id) => drawn.get(id),

    async press(ask) {
      const response = await fetch(`http://127.0.0.1:${port}/act`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${PHONE}`, 'Content-Type': 'application/json', 'X-Shades': '1' },
        body: JSON.stringify({ shown: drawn.get(ask.id), ...ask }),
      });
      const said = await response.json().catch(() => null);
      return { status: response.status, stood: said?.stood };
    },

    act: async (ask) => (await night.press(ask)).status,

    async stop() {
      for (const place of [...open]) place.close();
      await hub.stop();
      await t3.stop();
      fs.rmSync(stateDir, { recursive: true, force: true });
    },
  };
  return night;
}
