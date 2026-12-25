import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import { describe, it } from 'node:test';
import { generateVapidKeyPair, toBase64Url } from '../src/push.mjs';
import { OFF_CLAUDE_FRONT_DOOR_REMINDER } from '../src/router.mjs';
import { createHubServer } from '../src/server.mjs';
import { sha256Hex } from '../src/state.mjs';
import { buildStandbyPhoneView } from '../src/view.mjs';
import { connectFakeMacBridge, createFakeT3Server, makeSignedToken, makeTempDir } from './helpers.mjs';

async function openSseReader(url, token) {
  const controller = new AbortController();
  const res = await fetch(url, {
    headers: { Authorization: `Bearer ${token}` },
    signal: controller.signal,
  });
  assert.equal(res.status, 200);
  const reader = res.body.pipeThrough(new TextDecoderStream()).getReader();
  const events = [];
  let buffer = '';
  const waiters = [];

  const pump = (async () => {
    try {
      for (;;) {
        const { value, done } = await reader.read();
        if (done) break;
        buffer += value;
        let idx;
        while ((idx = buffer.indexOf('\n\n')) >= 0) {
          const block = buffer.slice(0, idx);
          buffer = buffer.slice(idx + 2);
          for (const line of block.split('\n')) {
            if (line.startsWith('data: ')) {
              const parsed = JSON.parse(line.slice(6));
              events.push(parsed);
              while (waiters.length > 0) {
                const w = waiters.shift();
                w();
              }
            }
          }
        }
      }
    } catch {
    }
  })();

  const waitForEvent = async (predicate, timeoutMs = 4000) => {
    const start = Date.now();
    for (;;) {
      const match = events.find(predicate);
      if (match) return match;
      if (Date.now() - start > timeoutMs) {
        throw new Error(`Timed out waiting for SSE event. Got ${events.length} events.`);
      }
      await new Promise((resolve) => {
        const t = setTimeout(resolve, 100);
        waiters.push(() => {
          clearTimeout(t);
          resolve();
        });
      });
    }
  };

  return {
    events,
    waitForEvent,
    close() {
      controller.abort();
      pump.catch(() => {});
    },
  };
}

describe('Always-On Mobile Hub end-to-end lifecycle', () => {
  it('proxies live while Mac is awake, fails over seamlessly on mac_sleeping, handles server kittens/routines/router/push, survives restart, and reconciles on wake', async () => {
    const dir = makeTempDir();
    const fakeT3 = createFakeT3Server({ environmentId: 'env-server-box' });
    const { origin: t3Origin } = await fakeT3.start();
    const t3Token = makeSignedToken('sess-live');
    fakeT3.registerToken('sess-live', t3Token);

    const serverProj = {
      id: 'proj-server-alpha',
      title: 'Alpha',
      workspaceRoot: '/srv/kittens/alpha',
      repositoryIdentity: { canonicalKey: 'github.com/example/alpha' },
    };
    fakeT3.projects.set(serverProj.id, serverProj);
    fakeT3.threads.set('th-srv-1', {
      id: 'th-srv-1',
      projectId: serverProj.id,
      title: 'Alpha: Deploy service',
      status: 'completed',
      providerInstanceId: 'claudeAgent',
      modelSelection: { instanceId: 'claudeAgent', model: 'claude-opus-5-5' },
      lineage: {},
      latestRunId: 'run-srv-1',
      createdBy: 'user',
      updatedAt: new Date().toISOString(),
      pendingRuntimeRequest: {
        id: 'req-approve-1',
        kind: 'command',
        createdAt: new Date().toISOString(),
        blocking: true,
      },
    });
    fakeT3.turnItems.set('th-srv-1:turn-item:runtime-request:req-approve-1', {
      id: 'turn-item:runtime-request:req-approve-1',
      type: 'approval_request',
      prompt: 'npm test',
    });
    fakeT3.projections.set('th-srv-1', {
      thread: { id: 'th-srv-1', title: 'Alpha: Deploy service', projectId: serverProj.id, createdBy: 'user', latestRunId: 'run-srv-1' },
      runs: [{ id: 'run-srv-1', userMessageId: 'm-srv-1', status: 'completed', ordinal: 1, startedAt: new Date().toISOString() }],
      turnItems: [
        { id: 'u-srv-1', type: 'user_message', runId: 'run-srv-1', messageId: 'm-srv-1', createdBy: 'user', text: 'Deploy it', startedAt: new Date().toISOString() },
        {
          id: 'a-srv-1',
          type: 'assistant_message',
          runId: 'run-srv-1',
          text: 'Wrote [summary](outputs/summary.md).\n\n```shades-request\n{"file":".claude/settings.json","replace":"a","with":"b","why":"test"}\n```',
          startedAt: new Date().toISOString(),
          updatedAt: new Date().toISOString(),
        },
      ],
      plans: [],
    });
    fakeT3.workspaceFiles.set('/srv/kittens/alpha:outputs/summary.md', '# Deploy Summary\nGreen.\n');
    fakeT3.scheduledTasks.set('task-srv-1', {
      id: 'task-srv-1',
      title: 'Alpha: Hourly health check',
      projectId: serverProj.id,
      enabled: true,
      schedule: { type: 'interval', everyMs: 3600_000 },
      nextRunAt: new Date(Date.now() + 900_000).toISOString(),
      lastRunStatus: 'completed',
    });

    const phoneToken = 'phone-live-token-123';
    const bridgeToken = 'bridge-live-token-456';
    const vapid = generateVapidKeyPair();
    const phoneKey = crypto.createECDH('prime256v1');
    phoneKey.generateKeys();
    const pushAuth = toBase64Url(crypto.randomBytes(16));
    const pushSub = {
      endpoint: 'https://web.push.apple.com/live-phone',
      p256dh: toBase64Url(phoneKey.getPublicKey()),
      auth: pushAuth,
    };

    const pushesSent = [];
    const execFileImpl = async () => ({
      stdout: JSON.stringify({ sessionId: 'sess-live', token: t3Token, expiresAt: new Date(Date.now() + 20 * 86_400_000).toISOString() }),
    });

    let hub = createHubServer({
      host: '127.0.0.1',
      port: 0,
      stateDir: dir,
      t3Origin,
      bridgeToken,
      execFileImpl,
      pushSendHttp: async (req) => {
        pushesSent.push(req);
        return 201;
      },
    });
    let { port } = await hub.start();
    let base = `http://127.0.0.1:${port}`;

    await new Promise((resolve) => {
      if (hub.t3.connected && hub.t3.threads.size > 0 && hub.t3.scheduledTasks.size > 0) return resolve();
      const check = () => {
        if (hub.t3.connected && hub.t3.threads.size > 0 && hub.t3.scheduledTasks.size > 0) {
          hub.t3.off('shell', check);
          hub.t3.off('schedules', check);
          resolve();
        }
      };
      hub.t3.on('shell', check);
      hub.t3.on('schedules', check);
    });

    const proxiedRequests = [];
    const mac = await connectFakeMacBridge(port, bridgeToken, {
      onHttp: async (req) => {
        proxiedRequests.push(req);
        if (req.path === '/voice') {
          return { status: 200, headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ text: 'transcribed on mac' }) };
        }
        return { status: 200, headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ open: null }) };
      },
      onSseOpen: (msg, ws) => {
        ws.sendJson({
          type: 'sse_event',
          id: msg.id,
          data: JSON.stringify({ key: msg.key, title: 'Live From Mac', places: [], rows: [], cantReachT3: false }),
        });
      },
    });

    const snapshotPayload = {
      macEnvironmentId: 'env-mac-laptop',
      notifyFinished: 'on',
      kittens: [
        {
          id: '/Users/example/kittens/alpha',
          name: 'Alpha',
          role: 'Server worker',
          covers: 'Server deployments and APIs',
          folder: '/Users/example/kittens/alpha',
          project: '/Users/example/kittens/alpha',
          workspace: '/Users/example/kittens/alpha',
          planned: false,
          color: '#7c5cff',
          seesScreen: true,
          runsOn: 'server',
          projectRepositoryKey: 'github.com/example/alpha',
          folderRepositoryKey: 'github.com/example/alpha',
        },
        {
          id: '/Users/example/kittens/beta',
          name: 'Beta',
          role: 'Desktop assistant',
          covers: 'Local Mac apps and desktop workflows',
          folder: '/Users/example/kittens/beta',
          project: '/Users/example/kittens/beta',
          workspace: '/Users/example/kittens/beta',
          planned: false,
          color: '#3dd68c',
          seesScreen: true,
          runsOn: 'mac',
        },
      ],
      listed: {
        'th-mac-1': {
          id: 'th-mac-1',
          title: 'Beta: Local checklist',
          status: 'completed',
          machine: 'mac',
          ownerId: '/Users/example/kittens/beta',
          updatedAt: Date.now() - 60_000,
        },
      },
      threads: {
        'th-mac-1': {
          id: 'th-mac-1',
          title: 'Beta: Local checklist',
          ownerId: '/Users/example/kittens/beta',
          machine: 'mac',
          hasYou: true,
          updatedAt: Date.now() - 60_000,
          messages: [
            { id: 'mac-m1', kind: 'ask', speaker: 'you', text: 'Check macbook battery report', at: Date.now() - 60_000 },
            { id: 'mac-m2', kind: 'reply', speaker: 'kitten:/Users/example/kittens/beta', text: 'Battery is healthy.', at: Date.now() - 50_000 },
          ],
        },
      },
      schedules: [
        {
          id: 'task-mac-1',
          title: 'Beta: Daily Mac sweep',
          projectPath: '/Users/example/kittens/beta',
          enabled: true,
          schedule: { type: 'fixed_time', timeOfDay: '09:00' },
          machine: 'mac',
        },
      ],
      waiting: {
        approvals: [],
        questions: [],
        reports: [
          {
            id: 'rep-mac-1',
            threadID: 'th-mac-1',
            threadTitle: 'Beta: Local checklist',
            kittenID: '/Users/example/kittens/beta',
            kind: 'decision',
            text: 'Cached decision from Mac',
            at: Date.now() - 40_000,
            machine: 'mac',
          },
        ],
        ideas: [],
      },
      shadesRoutes: [],
      priorities: { focus: 'Ship mobile hub', backlogs: {} },
      unreadThreads: ['th-mac-1'],
    };

    mac.ws.sendJson({
      type: 'assets_sync',
      assets: [{ path: '/', type: 'text/html; charset=utf-8', body: '<!doctype html><title>The Kitty Litter</title>' }],
    });
    mac.ws.sendJson({
      type: 'auth_sync',
      pairedHashes: [sha256Hex(phoneToken)],
      vapidPrivateKey: vapid.privateKey,
      vapidPublicKey: vapid.publicKey,
      pushSubscriptions: [pushSub],
    });
    mac.ws.sendJson({ type: 'snapshot_sync', snapshot: snapshotPayload });
    await new Promise((r) => setTimeout(r, 80));

    let sse = null;
    try {
      const voiceLive = await fetch(`${base}/voice`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${phoneToken}`, 'X-Shades': '1', 'Content-Type': 'audio/webm' },
        body: Buffer.from('fake-audio'),
      });
      assert.equal(voiceLive.status, 200);
      assert.equal((await voiceLive.json()).text, 'transcribed on mac');

      sse = await openSseReader(`${base}/events?key=routines&page=p1`, phoneToken);
      const liveEv = await sse.waitForEvent((e) => e.title === 'Live From Mac');
      assert.equal(liveEv.title, 'Live From Mac');

      mac.ws.sendJson({ type: 'mac_sleeping' });

      const standbyRoutines = await sse.waitForEvent((e) => e.macAsleep === true);
      assert.equal(standbyRoutines.macNotice, 'Mac asleep · server kittens active');
      const macRoutine = standbyRoutines.rows.find((r) => r.kind === 'routine' && r.id === 'mac:task-mac-1');
      assert.ok(macRoutine);
      assert.equal(macRoutine.text, 'offline');
      assert.equal(macRoutine.detail, 'Paused · Mac asleep · Mac');

      const srvRoutine = standbyRoutines.rows.find((r) => r.kind === 'routine' && r.id === 'server:task-srv-1');
      assert.ok(srvRoutine);
      assert.equal(srvRoutine.text, 'scheduled');
      assert.ok(srvRoutine.detail.includes('server'));

      const macKittenPlace = standbyRoutines.places.find((p) => p.title === 'Beta');
      assert.equal(macKittenPlace.state, 'Mac asleep');
      assert.equal(macKittenPlace.dot, 'offline');

      const srvKittenPlace = standbyRoutines.places.find((p) => p.title === 'Alpha');
      assert.notEqual(srvKittenPlace.state, 'Mac asleep');
      assert.notEqual(srvKittenPlace.dot, 'offline');

      sse.close();

      const macChannelSse = await openSseReader(
        `${base}/events?key=${encodeURIComponent('c:/Users/example/kittens/beta')}&page=p2`,
        phoneToken,
      );
      const macChannelView = await macChannelSse.waitForEvent((e) => e.macAsleep === true);
      assert.equal(macChannelView.box.ready, false);
      assert.equal(macChannelView.box.files, false);
      assert.equal(macChannelView.box.placeholder, 'Paused · Mac asleep');
      assert.equal(macChannelView.box.label, 'Paused · Mac asleep');
      assert.ok(macChannelView.rows.some((r) => r.kind === 'parent'));
      macChannelSse.close();

      const voiceAsleep = await fetch(`${base}/voice`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${phoneToken}`, 'X-Shades': '1', 'Content-Type': 'audio/webm' },
        body: Buffer.from('fake-audio'),
      });
      assert.equal(voiceAsleep.status, 503);
      assert.deepEqual(await voiceAsleep.json(), { error: 'unavailable' });

      const actPost = (payload) => fetch(`${base}/act`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${phoneToken}`, 'Content-Type': 'application/json', 'X-Shades': '1' },
        body: JSON.stringify(payload),
      });

      const sendToMacKitten = await actPost({ act: 'send', key: 'c:/Users/example/kittens/beta', text: 'hello' });
      assert.equal(sendToMacKitten.status, 409);

      const toggleMacRoutine = await actPost({ act: 'routineToggle', id: 'mac:task-mac-1', enabled: false });
      assert.equal(toggleMacRoutine.status, 409);

      const toggleSrvRoutine = await actPost({ act: 'routineToggle', id: 'server:task-srv-1', enabled: false });
      assert.equal(toggleSrvRoutine.status, 200);
      assert.equal(fakeT3.scheduledTasks.get('task-srv-1').enabled, false);

      const runSrvRoutine = await actPost({ act: 'routineRun', id: 'server:task-srv-1' });
      assert.equal(runSrvRoutine.status, 200);
      assert.equal(fakeT3.scheduledTasks.get('task-srv-1').lastRunStatus, 'running');

      const sendToServerKitten = await actPost({ act: 'send', key: 'c:/Users/example/kittens/alpha', text: 'Check logs' });
      assert.equal(sendToServerKitten.status, 200);
      const opened = await sendToServerKitten.json();
      assert.ok(opened.open.startsWith('t:'));

      const shownOn = (id) => buildStandbyPhoneView({ key: 'activity', state: hub.state, t3: hub.t3 }).rows.find((row) => row.id === id).shown;
      const allowApproval = await actPost({ act: 'approval', id: 'req-approve-1', shown: shownOn('req-approve-1'), value: 'accept' });
      assert.equal(allowApproval.status, 200);
      assert.ok(fakeT3.rpcLog.some((r) => r.tag === 'orchestration.dispatchCommand' && r.payload.type === 'runtime-request.respond' && r.payload.decision === 'accept'));

      fakeT3.threads.get('th-srv-1').status = 'completed';
      fakeT3.broadcastShell({ kind: 'thread.updated', location: 'active', thread: fakeT3.threads.get('th-srv-1') });
      await new Promise((r) => setTimeout(r, 40));

      await hub.t3.getThreadProjection('th-srv-1');
      const activity = buildStandbyPhoneView({ key: 'activity', state: hub.state, t3: hub.t3 });
      const change = activity.rows.find((row) => row.kind === 'change' && row.thread?.includes('th-srv-1'));
      const allowChange = await actPost({ act: 'ask', id: change.id, shown: change.shown, value: 'accept' });
      assert.equal(allowChange.status, 409);
      const ignoreChange = await actPost({ act: 'ask', id: change.id, shown: change.shown, value: 'ignore' });
      assert.equal(ignoreChange.status, 200);

      const markDone = await actPost({ act: 'done', id: 'rep-mac-1', shown: shownOn('rep-mac-1') });
      assert.equal(markDone.status, 200);

      const searchRes = await fetch(`${base}/search`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${phoneToken}`, 'Content-Type': 'application/json', 'X-Shades': '1' },
        body: JSON.stringify({ words: 'battery' }),
      });
      assert.equal(searchRes.status, 200);
      const found = await searchRes.json();
      assert.ok(found.found.some((item) => item.text.toLowerCase().includes('battery')));

      const wsFileRes = await fetch(`${base}/workspace-file`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${phoneToken}`, 'Content-Type': 'application/json', 'X-Shades': '1' },
        body: JSON.stringify({ thread: 'th-srv-1', path: 'outputs/summary.md' }),
      });
      assert.equal(wsFileRes.status, 200);
      assert.equal(wsFileRes.headers.get('content-security-policy'), "default-src 'none'; sandbox");
      assert.ok((await wsFileRes.text()).includes('Deploy Summary'));

      const blockedWsFile = await fetch(`${base}/workspace-file`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${phoneToken}`, 'Content-Type': 'application/json', 'X-Shades': '1' },
        body: JSON.stringify({ thread: 'th-srv-1', path: '../secrets.md' }),
      });
      assert.equal(blockedWsFile.status, 400);

      hub.state.snapshot.claudeFallback = { resetAt: Date.now() + 3600_000 };
      fakeT3.setNextRouterReply('KITTEN: 2');
      const routeToMacKitten = await actPost({ act: 'send', key: 'shades', text: 'Check my local Mac app' });
      assert.equal(routeToMacKitten.status, 200);
      await new Promise((r) => setTimeout(r, 120));
      const routerLaunch = fakeT3.rpcLog.find((r) => r.tag === 'orchestration.launchThread' && r.payload.title === 'Shades router');
      assert.ok(routerLaunch);
      assert.equal(routerLaunch.payload.runtimeMode, 'approval-required');
      assert.equal(routerLaunch.payload.modelSelection.instanceId, 'antigravity');
      assert.ok(routerLaunch.payload.initialMessage.text.includes(OFF_CLAUDE_FRONT_DOOR_REMINDER));
      assert.ok(hub.state.localRoutes.some((r) => r.kind === 'answered' && r.answer.includes('asleep')));

      fakeT3.broadcastShell({
        kind: 'thread.updated',
        location: 'active',
        thread: { ...fakeT3.threads.get('th-srv-1'), status: 'completed', pendingRuntimeRequest: null, latestRunId: 'run-srv-done' },
      });
      await new Promise((r) => setTimeout(r, 100));
      assert.ok(pushesSent.length >= 1);

      mac.ws.close();
      await hub.stop();

      hub = createHubServer({
        host: '127.0.0.1',
        port: 0,
        stateDir: dir,
        t3Origin,
        bridgeToken,
        execFileImpl,
      });
      ({ port } = await hub.start());
      base = `http://127.0.0.1:${port}`;

      const indexAfterRestart = await fetch(`${base}/`);
      assert.equal(indexAfterRestart.status, 200);
      assert.ok((await indexAfterRestart.text()).includes('The Kitty Litter'));

      const helloAfterRestart = await fetch(`${base}/hello`, { headers: { Authorization: `Bearer ${phoneToken}` } });
      assert.equal(helloAfterRestart.status, 204);

      const pendingBeforeWake = hub.state.pendingReconcileActions();
      assert.ok(pendingBeforeWake.some((a) => a.kind === 'doneReport' && a.id === 'rep-mac-1'));

      let reconciledBatch = null;
      const macWake = await connectFakeMacBridge(port, bridgeToken, {
        onReconcile: (msg, ws) => {
          reconciledBatch = msg.actions;
          ws.sendJson({ type: 'reconcile_ack', ids: msg.actions.map((a) => a.id) });
        },
      });
      await new Promise((r) => setTimeout(r, 100));
      assert.ok(Array.isArray(reconciledBatch) && reconciledBatch.length > 0);
      assert.equal(hub.state.pendingReconcileActions().length, 0);
      macWake.ws.close();
    } finally {
      if (sse) sse.close();
      await hub.stop();
      await fakeT3.stop();
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });
});
