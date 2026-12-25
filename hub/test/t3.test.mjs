import assert from 'node:assert/strict';
import { once } from 'node:events';
import fs from 'node:fs';
import path from 'node:path';
import { describe, it } from 'node:test';
import { parseTranscript, T3Client } from '../src/t3.mjs';
import { createFakeT3Server, makeSignedToken, makeTempDir } from './helpers.mjs';

describe('T3 Effect-RPC v2 client & auth', () => {
  it('signs in via headless CLI, renews over HTTP when under 7 days left, and streams with Ack', async () => {
    const dir = makeTempDir();
    const fakeT3 = createFakeT3Server();
    const { origin } = await fakeT3.start();

    const expiringSessionId = 'sess-initial';
    const expiringToken = makeSignedToken(expiringSessionId);
    fakeT3.registerToken(expiringSessionId, expiringToken, {
      expiresAt: new Date(Date.now() + 2 * 86_400_000).toISOString(),
    });

    let cliCalls = 0;
    const execFileImpl = async (bin, args) => {
      cliCalls += 1;
      assert.equal(bin, 't3');
      assert.ok(args.includes('issue'));
      assert.ok(args.includes('access:write'));
      return {
        stdout: JSON.stringify({
          sessionId: expiringSessionId,
          token: expiringToken,
          expiresAt: new Date(Date.now() + 2 * 86_400_000).toISOString(),
        }),
      };
    };

    const project = {
      id: 'proj-1',
      title: 'Builder',
      workspaceRoot: '/srv/kittens/builder',
      repositoryIdentity: { canonicalKey: 'github.com/example/builder' },
    };
    fakeT3.projects.set(project.id, project);
    fakeT3.threads.set('th-1', {
      id: 'th-1',
      projectId: 'proj-1',
      title: 'Ship API',
      status: 'running',
      providerInstanceId: 'claudeAgent',
      modelSelection: { instanceId: 'claudeAgent', model: 'claude-opus-5-5' },
      lineage: {},
      createdBy: 'user',
      updatedAt: new Date().toISOString(),
    });
    fakeT3.scheduledTasks.set('sched-1', {
      id: 'sched-1',
      title: 'Morning check',
      projectId: 'proj-1',
      enabled: true,
      schedule: { type: 'interval', everyMs: 3600_000 },
      lastRunStatus: 'completed',
    });

    const client = new T3Client({ origin, stateDir: dir, t3Bin: 't3', execFileImpl });
    try {
      const connected = new Promise((resolve) => client.once('connection', (ok) => { if (ok) resolve(); }));
      const shellReady = new Promise((resolve) => client.once('shell', resolve));
      const schedReady = new Promise((resolve) => client.once('schedules', resolve));
      client.start();
      await Promise.all([connected, shellReady, schedReady]);

      assert.equal(cliCalls, 1);
      assert.equal(client.environmentId, 'env-server-1');
      assert.equal(client.threads.size, 1);
      assert.equal(client.scheduledTasks.size, 1);
      while (fakeT3.acks.length < 2) await new Promise(setImmediate);

      const savedPath = path.join(dir, 't3-session.json');
      assert.equal(fs.lstatSync(savedPath).mode & 0o777, 0o600);

      fakeT3.broadcastShell({
        kind: 'snapshot',
        resolvedRepositoryIdentityRoots: ['/srv/kittens/builder'],
        snapshot: { projects: [project], threads: [] },
      });
      await new Promise((r) => setTimeout(r, 40));
      assert.equal(client.threads.size, 1);

      const renewedToken = await client.auth.getToken();
      assert.notEqual(renewedToken, expiringToken);
      await new Promise((r) => setTimeout(r, 40));
      assert.ok(fakeT3.revokedSessions.includes(expiringSessionId));
    } finally {
      client.stop();
      await fakeT3.stop();
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });

  it("hears a thread's answer from its start, asking in the shape T3 takes", async () => {
    const dir = makeTempDir();
    const fakeT3 = createFakeT3Server();
    const { origin } = await fakeT3.start();
    const token = makeSignedToken('sess-hears');
    fakeT3.registerToken('sess-hears', token);
    fakeT3.projections.set('talk', {
      thread: { id: 'talk', title: 'Talk' },
      runs: [{ id: 'r1', status: 'completed' }],
      turnItems: [{ id: 'a1', type: 'assistant_message', runId: 'r1', text: 'Twelve.', updatedAt: new Date().toISOString() }],
      plans: [],
    });
    const client = new T3Client({ origin, stateDir: dir, execFileImpl: async () => ({ stdout: JSON.stringify({ sessionId: 'sess-hears', token, expiresAt: new Date(Date.now() + 20 * 86_400_000).toISOString() }) }) });
    const connected = once(client, 'connection');
    client.start();
    await connected;
    try {
      const { text, status } = await client.followThreadOnce('talk');
      assert.deepEqual({ text, status }, { text: 'Twelve.', status: 'completed' });
    } finally {
      client.stop();
      await fakeT3.stop();
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });

  it('parses transcripts and run steps without leaking commands or screen blocks', () => {
    const now = Date.now();
    const projection = {
      runs: [
        { id: 'r1', userMessageId: 'm1', status: 'completed', ordinal: 1, startedAt: new Date(now - 5000).toISOString(), completedAt: new Date(now - 1000).toISOString() },
        { id: 'r2', userMessageId: 'shades-carry-on:r1', status: 'completed', ordinal: 2, startedAt: new Date(now - 900).toISOString(), completedAt: new Date(now).toISOString() },
      ],
      turnItems: [
        {
          id: 'u1',
          type: 'user_message',
          runId: 'r1',
          messageId: 'm1',
          createdBy: 'user',
          text: 'Check status\n\n---\nShades gave you this.\n<screen>secret window</screen>',
          startedAt: new Date(now - 5000).toISOString(),
        },
        {
          id: 'cmd1',
          type: 'command_execution',
          status: 'completed',
          runId: 'r1',
          nativeItemRef: { driver: 'claude', nativeId: 'c1' },
          input: 'cat /secret/file',
          startedAt: new Date(now - 4000).toISOString(),
          completedAt: new Date(now - 3000).toISOString(),
        },
        {
          id: 'u2',
          type: 'user_message',
          runId: 'r2',
          messageId: 'shades-carry-on:r1',
          createdBy: 'agent',
          text: '---\nThe Kitty Litter wrote this carry on.',
          startedAt: new Date(now - 900).toISOString(),
        },
        {
          id: 'a1',
          type: 'assistant_message',
          status: 'completed',
          runId: 'r2',
          text: 'All checks passed.',
          startedAt: new Date(now - 500).toISOString(),
          updatedAt: new Date(now).toISOString(),
        },
      ],
      plans: [],
    };

    const parsed = parseTranscript(projection);
    assert.equal(parsed.exchanges.length, 1);
    assert.equal(parsed.exchanges[0].ask, 'Check status');
    assert.equal(parsed.exchanges[0].reply, 'All checks passed.');
    assert.equal(parsed.runs[0].taken.command, 1);
    assert.equal(JSON.stringify(parsed.runs).includes('/secret/file'), false);
  });
});
