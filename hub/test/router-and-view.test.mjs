import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { describe, it } from 'node:test';
import { promisify } from 'node:util';
import { loadLocalKittens, loadOrCreateBridgeToken, parseArgs } from '../src/config.mjs';
import { createHubServer } from '../src/server.mjs';
import { sha256Hex } from '../src/state.mjs';
import { buildStandbyPhoneView, diffPhoneView } from '../src/view.mjs';
import { asT3SendsIt, connectFakeMacBridge, createFakeT3Server, makeSignedToken, makeTempDir } from './helpers.mjs';

const execFileAsync = promisify(execFile);

describe('Hub config, router edge cases, view diffing, and bridge resilience', () => {
  it('parses CLI flags and env vars, auto-generates 0600 bridge token, and loads local kittens', () => {
    const dir = makeTempDir();
    try {
      const cfg = parseArgs(
        ['--host', '127.0.0.1', '--port', '4801', '--state-dir', dir, '--t3-origin', 'http://127.0.0.1:3773'],
        {},
      );
      assert.equal(cfg.port, 4801);
      assert.equal(cfg.stateDir, dir);

      const tok1 = loadOrCreateBridgeToken(cfg.bridgeTokenFile);
      const tok2 = loadOrCreateBridgeToken(cfg.bridgeTokenFile);
      assert.equal(tok1, tok2);
      assert.ok(tok1.length >= 32);
      assert.equal(fs.lstatSync(cfg.bridgeTokenFile).mode & 0o777, 0o600);

      const kittensRoot = path.join(dir, 'kittens');
      const alphaDir = path.join(kittensRoot, 'alpha');
      fs.mkdirSync(alphaDir, { recursive: true });
      fs.writeFileSync(
        path.join(alphaDir, 'kitten.json'),
        JSON.stringify({
          name: 'Alpha',
          role: 'Server worker',
          covers: 'Deployments',
          runsOn: 'server',
          usesFallback: false,
        }),
      );
      const loaded = loadLocalKittens(kittensRoot);
      assert.equal(loaded.length, 1);
      assert.deepEqual([loaded[0].runsOn, loaded[0].seesScreen, loaded[0].waitsForClaude, loaded[0].refusesAttachedFiles], ['server', true, false, false]);
      for (const [seesScreen, runsOn] of [[true, 'server'], [null, 'server'], [false, 'mac'], ['true', 'mac'], [1, 'mac']]) {
        fs.writeFileSync(path.join(alphaDir, 'kitten.json'), JSON.stringify({ name: 'Alpha', role: 'Worker', covers: 'Deployments', runsOn: 'server', seesScreen }));
        const [alpha] = loadLocalKittens(kittensRoot);
        const isKeptOff = runsOn === 'mac';
        assert.deepEqual([alpha.runsOn, alpha.seesScreen, alpha.waitsForClaude, alpha.refusesAttachedFiles], [runsOn, !isKeptOff, isKeptOff, isKeptOff]);
      }
    } finally {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });

  it('prints CLI help cleanly from bin/shades-hub.mjs', async () => {
    const binPath = path.resolve(import.meta.dirname, '..', 'bin', 'shades-hub.mjs');
    const { stdout } = await execFileAsync(process.execPath, [binPath, '--help']);
    assert.ok(stdout.includes('shades-hub'));
    assert.ok(stdout.includes('--bridge-token-file'));
  });

  it('diffs PhoneView rows with kind: same only for unchanged unique IDs', () => {
    const prev = {
      key: 'activity',
      rows: [
        { kind: 'section', title: 'Waiting on you' },
        { kind: 'report', id: 'r1', text: 'First' },
        { kind: 'report', id: 'r2', text: 'Second' },
      ],
    };
    const next = {
      key: 'activity',
      rows: [
        { kind: 'section', title: 'Waiting on you' },
        { kind: 'report', id: 'r1', text: 'First' },
        { kind: 'report', id: 'r2', text: 'Updated' },
      ],
    };
    const diffed = diffPhoneView(next, prev);
    assert.deepEqual(diffed.rows[1], { id: 'r1', kind: 'same' });
    assert.equal(diffed.rows[2].kind, 'report');
    assert.equal(diffed.rows[2].text, 'Updated');
  });

  it('handles @mentions, waitsForClaude guardrail, choose/ask/idea cards, stop/carryOn, and bridge heartbeat timeout', async () => {
    const dir = makeTempDir();
    const fakeT3 = createFakeT3Server({ environmentId: 'env-srv-2' });
    const { origin: t3Origin } = await fakeT3.start();
    const t3Token = makeSignedToken('sess-2');
    fakeT3.registerToken('sess-2', t3Token);

    const proj = {
      id: 'proj-strict',
      title: 'Strict',
      workspaceRoot: '/srv/kittens/strict',
      repositoryIdentity: { canonicalKey: 'github.com/example/strict' },
    };
    fakeT3.projects.set(proj.id, proj);
    fakeT3.threads.set('th-card', {
      id: 'th-card',
      projectId: proj.id,
      title: 'Strict: Review options',
      status: 'completed',
      providerInstanceId: 'claudeAgent',
      modelSelection: { instanceId: 'claudeAgent', model: 'claude-opus-5-5' },
      lineage: {},
      latestRunId: 'run-card-1',
      activeRunId: null,
      createdBy: 'user',
      updatedAt: new Date().toISOString(),
    });
    fakeT3.projections.set('th-card', asT3SendsIt({
      thread: { id: 'th-card', title: 'Strict: Review options', projectId: proj.id, createdBy: 'user' },
      runs: [{ id: 'run-card-1', userMessageId: 'u-1', status: 'completed', ordinal: 1, startedAt: new Date().toISOString() }],
      turnItems: [
        { id: 'u-1', type: 'user_message', runId: 'run-card-1', messageId: 'u-1', createdBy: 'user', text: 'Review', startedAt: new Date().toISOString() },
        {
          id: 'a-1',
          type: 'assistant_message',
          runId: 'run-card-1',
          text: [
            '```shades-request',
            JSON.stringify({ choose: 'Pick DB', why: 'Need engine', options: [{ label: 'SQLite', does: 'Local file' }, { label: 'Postgres', does: 'Network DB' }] }),
            '```',
            '```shades-request',
            JSON.stringify({ ask: 'Publish release v1', why: 'Tests pass' }),
            '```',
            '```shades-request',
            JSON.stringify({ idea: 'Add metrics endpoint', why: 'Track latency', size: 'Small' }),
            '```',
          ].join('\n'),
          startedAt: new Date().toISOString(),
          updatedAt: new Date().toISOString(),
        },
      ],
      plans: [],
    }));
    fakeT3.messageTakers.set('th-card', (message) => {
      const projection = fakeT3.projections.get('th-card');
      projection.messages.push({ id: message.messageId, runId: 'run-card-1', role: 'user', text: message.text });
      projection.turnItems.push({ id: `u-${projection.turnItems.length}`, type: 'user_message', runId: 'run-card-1', messageId: message.messageId, parentItemId: null, createdBy: 'user', text: message.text, startedAt: new Date().toISOString() });
    });

    const phoneToken = 'phone-tok-2';
    const bridgeToken = 'bridge-tok-2';
    const hub = createHubServer({
      host: '127.0.0.1',
      port: 0,
      stateDir: dir,
      t3Origin,
      bridgeToken,
      bridgeHeartbeatIntervalMs: 40,
      bridgeHeartbeatTimeoutMs: 90,
      execFileImpl: async () => ({
        stdout: JSON.stringify({ sessionId: 'sess-2', token: t3Token, expiresAt: new Date(Date.now() + 20 * 86_400_000).toISOString() }),
      }),
    });
    hub.state.syncAuth({ pairedHashes: [sha256Hex(phoneToken)] });
    hub.state.syncSnapshot({
      waiting: { settled: [] },
      claudeFallback: { resetAt: Date.now() + 3600_000 },
      kittens: [
        {
          id: '/srv/kittens/strict',
          name: 'Strict',
          role: 'Guarded worker',
          covers: 'Guarded work',
          folder: '/srv/kittens/strict',
          project: '/srv/kittens/strict',
          workspace: '/srv/kittens/strict',
          planned: false,
          seesScreen: false,
          usesFallback: false,
          waitsForClaude: true,
          refusesAttachedFiles: true,
          runsOn: 'server',
          projectRepositoryKey: 'github.com/example/strict',
        },
        {
          id: '/srv/kittens/pair',
          name: 'Pair',
          role: 'Shares a folder',
          covers: 'Shared work',
          folder: '/srv/kittens/pair',
          project: '/srv/kittens/strict',
          workspace: '/srv/kittens/strict',
          planned: false,
          seesScreen: true,
          runsOn: 'server',
          projectRepositoryKey: 'github.com/example/strict',
        },
      ],
    });

    const { port } = await hub.start();
    const base = `http://127.0.0.1:${port}`;
    try {
      await new Promise((resolve) => {
        if (hub.t3.connected && hub.t3.threads.size > 0) return resolve();
        const check = () => {
          if (hub.t3.connected && hub.t3.threads.size > 0) {
            hub.t3.off('shell', check);
            resolve();
          }
        };
        hub.t3.on('shell', check);
      });
      await hub.t3.getThreadProjection('th-card');

      const actPost = (payload) => fetch(`${base}/act`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${phoneToken}`, 'Content-Type': 'application/json', 'X-Shades': '1' },
        body: JSON.stringify(payload),
      });

      for (const id of ['strict', 'pair']) {
        assert.equal((await actPost({ act: 'send', key: `c:/srv/kittens/${id}`, text: 'Run while Claude out' })).status, 409, id);
      }
      assert.equal(fakeT3.rpcLog.some((r) => r.tag === 'orchestration.launchThread'), false);

      const actView = buildStandbyPhoneView({ key: 'activity', state: hub.state, t3: hub.t3 });
      const chooseRow = actView.rows.find((r) => r.kind === 'choose');
      const askRow = actView.rows.find((r) => r.kind === 'ask');
      const ideaRow = actView.rows.find((r) => r.kind === 'idea');
      assert.ok(chooseRow && askRow && ideaRow);

      assert.equal((await actPost({ act: 'choose', id: chooseRow.id, shown: chooseRow.shown, value: '1' })).status, 200);
      assert.equal((await actPost({ act: 'ask', id: askRow.id, shown: askRow.shown, value: 'accept' })).status, 200);
      assert.equal((await actPost({ act: 'idea', id: ideaRow.id, shown: ideaRow.shown, value: 'do' })).status, 200);

      const dispatches = fakeT3.rpcLog.filter((r) => r.tag === 'orchestration.dispatchCommand' && r.payload.type === 'message.dispatch');
      const chooseDispatch = dispatches.find((d) => d.payload.text.startsWith('---\n') && d.payload.text.includes('Postgres'));
      const askDispatch = dispatches.find((d) => d.payload.text.startsWith('---\n') && d.payload.text.includes('Publish release v1'));
      const ideaDispatch = dispatches.find((d) => d.payload.text.startsWith('---\n') && d.payload.text.includes('Add metrics endpoint'));
      assert.ok(chooseDispatch && askDispatch && ideaDispatch);
      assert.equal(chooseDispatch.payload.deliveryIntent, 'steer');
      assert.equal(askDispatch.payload.deliveryIntent, 'steer');
      assert.equal(ideaDispatch.payload.deliveryIntent, 'steer');

      fakeT3.threads.get('th-card').status = 'running';
      fakeT3.threads.get('th-card').activeRunId = 'run-card-2';
      fakeT3.broadcastShell({ kind: 'thread.updated', location: 'active', thread: fakeT3.threads.get('th-card') });
      await new Promise((r) => setTimeout(r, 40));

      assert.equal((await actPost({ act: 'stop', id: 'th-card' })).status, 200);
      await new Promise((r) => setTimeout(r, 40));
      assert.equal(fakeT3.threads.get('th-card').status, 'interrupted');

      assert.equal((await actPost({ act: 'carryOn', id: 'th-card' })).status, 200);
      assert.ok(fakeT3.rpcLog.some((r) => r.tag === 'orchestration.dispatchCommand' && r.payload.manualContinuationOfRunId === 'run-card-1'));

      const silentMac = await connectFakeMacBridge(port, bridgeToken, {});
      silentMac.ws.removeAllListeners('message');
      assert.equal(hub.bridge.macAwake, true);
      await new Promise((r) => setTimeout(r, 180));
      assert.equal(hub.bridge.macAwake, false);
      silentMac.ws.close();
    } finally {
      await hub.stop();
      await fakeT3.stop();
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });

  it('steers hub router forwards and cards by default, honors queue setting, and falls back when T3 rejects steer', async () => {
    const dir = makeTempDir();
    const fakeT3 = createFakeT3Server({ environmentId: 'env-srv-steer' });
    const { origin: t3Origin } = await fakeT3.start();
    const t3Token = makeSignedToken('sess-steer');
    fakeT3.registerToken('sess-steer', t3Token);

    const proj = {
      id: 'proj-alpha',
      title: 'Alpha',
      workspaceRoot: '/srv/kittens/alpha',
      repositoryIdentity: { canonicalKey: 'github.com/example/alpha' },
    };
    fakeT3.projects.set(proj.id, proj);
    fakeT3.threads.set('th-busy', {
      id: 'th-busy',
      projectId: proj.id,
      title: 'Alpha: Deploy API',
      status: 'running',
      activeRunId: 'run-busy-1',
      providerInstanceId: 'claudeAgent',
      runtimeMode: 'full-access',
      modelSelection: { instanceId: 'claudeAgent', model: 'claude-opus-5-5' },
      lineage: {},
      latestRunId: 'run-busy-1',
      createdBy: 'user',
      updatedAt: new Date().toISOString(),
    });
    fakeT3.projections.set('th-busy', {
      thread: { id: 'th-busy', title: 'Alpha: Deploy API', projectId: proj.id, createdBy: 'user', runtimeMode: 'full-access', latestRunId: 'run-busy-1' },
      runs: [{ id: 'run-busy-1', userMessageId: 'u-1', status: 'running', ordinal: 1, startedAt: new Date().toISOString() }],
      turnItems: [
        { id: 'u-1', type: 'user_message', runId: 'run-busy-1', messageId: 'u-1', createdBy: 'user', text: 'Deploy', startedAt: new Date().toISOString() },
      ],
      plans: [],
    });
    fakeT3.threads.set('th-ask', {
      id: 'th-ask',
      projectId: proj.id,
      title: 'Alpha: Tag release',
      status: 'completed',
      providerInstanceId: 'claudeAgent',
      runtimeMode: 'full-access',
      modelSelection: { instanceId: 'claudeAgent', model: 'claude-opus-5-5' },
      lineage: {},
      latestRunId: 'run-ask-1',
      activeRunId: null,
      createdBy: 'user',
      updatedAt: new Date().toISOString(),
    });
    fakeT3.projections.set('th-ask', asT3SendsIt({
      thread: { id: 'th-ask', title: 'Alpha: Tag release', projectId: proj.id, createdBy: 'user', runtimeMode: 'full-access' },
      runs: [{ id: 'run-ask-1', userMessageId: 'u-ask-1', status: 'completed', ordinal: 1, startedAt: new Date().toISOString() }],
      turnItems: [
        { id: 'u-ask-1', type: 'user_message', runId: 'run-ask-1', messageId: 'u-ask-1', createdBy: 'user', text: 'Prepare release', startedAt: new Date().toISOString() },
        {
          id: 'a-ask-1',
          type: 'assistant_message',
          runId: 'run-ask-1',
          text: ['```shades-request', JSON.stringify({ ask: 'Tag v2 release', why: 'Ready' }), '```'].join('\n'),
          startedAt: new Date().toISOString(),
          updatedAt: new Date().toISOString(),
        },
      ],
      plans: [],
    }));
    fakeT3.messageTakers.set('th-ask', (message) => {
      const projection = fakeT3.projections.get('th-ask');
      projection.messages.push({ id: message.messageId, runId: 'run-ask-1', role: 'user', text: message.text });
      projection.turnItems.push({ id: `u-${projection.turnItems.length}`, type: 'user_message', runId: 'run-ask-1', messageId: message.messageId, parentItemId: null, createdBy: 'user', text: message.text, startedAt: new Date().toISOString() });
    });

    const phoneToken = 'phone-tok-steer';
    const hub = createHubServer({
      host: '127.0.0.1',
      port: 0,
      stateDir: dir,
      t3Origin,
      bridgeToken: 'bridge-tok-steer',
      execFileImpl: async () => ({
        stdout: JSON.stringify({ sessionId: 'sess-steer', token: t3Token, expiresAt: new Date(Date.now() + 20 * 86_400_000).toISOString() }),
      }),
    });
    hub.state.syncAuth({ pairedHashes: [sha256Hex(phoneToken)] });
    const baseSnapshot = {
      waiting: { settled: [] },
      followUpBehavior: 'steer',
      kittens: [
        {
          id: '/srv/kittens/alpha',
          name: 'Alpha',
          role: 'Builder',
          covers: 'Deployments',
          folder: '/srv/kittens/alpha',
          project: '/srv/kittens/alpha',
          workspace: '/srv/kittens/alpha',
          planned: false,
          seesScreen: true,
          runsOn: 'server',
          projectRepositoryKey: 'github.com/example/alpha',
        },
      ],
    };
    hub.state.syncSnapshot(baseSnapshot);

    const { port } = await hub.start();
    const base = `http://127.0.0.1:${port}`;
    try {
      await new Promise((resolve) => {
        if (hub.t3.connected && hub.t3.threads.size > 0) return resolve();
        const check = () => {
          if (hub.t3.connected && hub.t3.threads.size > 0) {
            hub.t3.off('shell', check);
            resolve();
          }
        };
        hub.t3.on('shell', check);
      });
      await hub.t3.getThreadProjection('th-busy');
      await hub.t3.getThreadProjection('th-ask');

      const actPost = (payload) => fetch(`${base}/act`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${phoneToken}`, 'Content-Type': 'application/json', 'X-Shades': '1' },
        body: JSON.stringify(payload),
      });

      const waitForRoute = async (asked) => {
        for (let i = 0; i < 40; i += 1) {
          const found = [...hub.state.localRoutes.values()].find((r) => r.asked === asked && r.kind !== 'routing');
          if (found) return found;
          await new Promise((r) => setTimeout(r, 25));
        }
        throw new Error(`Route never settled for ${asked}`);
      };

      fakeT3.setNextRouterReply('SEND TO: 1');
      assert.equal((await actPost({ act: 'send', key: 'shades', text: 'Steer active session' })).status, 200);
      const steeredRoute = await waitForRoute('Steer active session');
      assert.equal(steeredRoute.kind, 'session');
      const steeredDispatch = fakeT3.rpcLog.filter((r) => r.tag === 'orchestration.dispatchCommand' && r.payload.type === 'message.dispatch').at(-1);
      assert.equal(steeredDispatch.payload.threadId, 'th-busy');
      assert.equal(steeredDispatch.payload.deliveryIntent, 'steer');

      fakeT3.setRejectSteer('Target run run-busy-1 is starting and cannot be steered.');
      fakeT3.setNextRouterReply('SEND TO: 1');
      const beforeFallback = fakeT3.rpcLog.length;
      assert.equal((await actPost({ act: 'send', key: 'shades', text: 'Fallback when starting' })).status, 200);
      const fallbackRoute = await waitForRoute('Fallback when starting');
      assert.equal(fallbackRoute.kind, 'session');
      const fallbackDispatches = fakeT3.rpcLog.slice(beforeFallback).filter((r) => r.tag === 'orchestration.dispatchCommand' && r.payload.type === 'message.dispatch');
      assert.equal(fallbackDispatches.length, 2);
      assert.equal(fallbackDispatches[0].payload.deliveryIntent, 'steer');
      assert.equal(fallbackDispatches[1].payload.deliveryIntent, undefined);

      fakeT3.setRejectSteer('Steer with attachments is not supported by this provider.');
      const beforeDirect = fakeT3.rpcLog.length;
      assert.equal((await actPost({ act: 'send', key: 't:th-busy@threads', text: 'Direct fallback' })).status, 200);
      const directDispatches = fakeT3.rpcLog.slice(beforeDirect).filter((r) => r.tag === 'orchestration.dispatchCommand' && r.payload.type === 'message.dispatch');
      assert.equal(directDispatches.length, 2);
      assert.equal(directDispatches[0].payload.deliveryIntent, 'steer');
      assert.equal(directDispatches[1].payload.deliveryIntent, undefined);

      fakeT3.setRejectSteer(null);
      hub.state.syncSnapshot({ ...baseSnapshot, followUpBehavior: 'queue' });
      fakeT3.setNextRouterReply('SEND TO: 1');
      const beforeQueue = fakeT3.rpcLog.length;
      assert.equal((await actPost({ act: 'send', key: 'shades', text: 'Queue active session' })).status, 200);
      const queuedRoute = await waitForRoute('Queue active session');
      assert.equal(queuedRoute.kind, 'busySession');
      const queuedDispatches = fakeT3.rpcLog.slice(beforeQueue).filter((r) => r.tag === 'orchestration.dispatchCommand' && r.payload.type === 'message.dispatch');
      assert.equal(queuedDispatches.length, 1);
      assert.equal(queuedDispatches[0].payload.deliveryIntent, undefined);

      const actView = buildStandbyPhoneView({ key: 'activity', state: hub.state, t3: hub.t3 });
      const askRow = actView.rows.find((r) => r.kind === 'ask');
      assert.ok(askRow);
      const beforeCard = fakeT3.rpcLog.length;
      assert.equal((await actPost({ act: 'ask', id: askRow.id, shown: askRow.shown, value: 'accept' })).status, 200);
      const cardDispatches = fakeT3.rpcLog.slice(beforeCard).filter((r) => r.tag === 'orchestration.dispatchCommand' && r.payload.type === 'message.dispatch');
      assert.equal(cardDispatches.length, 1);
      assert.equal(cardDispatches[0].payload.deliveryIntent, undefined);
    } finally {
      await hub.stop();
      await fakeT3.stop();
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });
});
