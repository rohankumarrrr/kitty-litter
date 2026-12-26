import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { acceptWebSocket, connectWebSocket, rejectUpgrade } from '../src/ws.mjs';

export function makeTempDir(prefix = 'shades-hub-test-') {
  return fs.mkdtempSync(path.join(os.tmpdir(), prefix));
}

export function makeSignedToken(sessionId) {
  const claims = Buffer.from(JSON.stringify({ sid: sessionId, kind: 'session' }), 'utf8').toString('base64url');
  return `${claims}.fakesig`;
}

export function fakeCliSession(sessionId, token) {
  return async () => ({
    stdout: JSON.stringify({ sessionId, token, expiresAt: new Date(Date.now() + 20 * 86_400_000).toISOString() }),
  });
}

export function waitForT3(hub, ready = () => hub.t3.projects.size > 0) {
  return new Promise((resolve) => {
    const check = () => {
      if (hub.t3.connected && ready()) {
        hub.t3.off('shell', check);
        hub.t3.off('schedules', check);
        resolve();
      }
    };
    hub.t3.on('shell', check);
    hub.t3.on('schedules', check);
    check();
  });
}

export function makeActPost(base, phoneToken) {
  return (payload) => fetch(`${base}/act`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${phoneToken}`, 'Content-Type': 'application/json', 'X-Shades': '1' },
    body: JSON.stringify(payload),
  });
}

const ROWS_IN_A_READ = 75;

// Outside the repo: T3 adds to a short read each stop request, and each question and approval still waiting, however old.
function comesHoweverOld(item, projection) {
  if (item.type === 'run_interrupt_request') return true;
  return ['user_input_request', 'approval_request'].includes(item.type) && (projection.runtimeRequests || []).some(({ id, status }) => id === item.requestId && status === 'pending');
}

// Outside the repo: a short read leaves out what you took back and what still waits in line. The whole thread has both.
function isLeftOut(item, projection) {
  const run = (projection.runs || []).find(({ id }) => id === item.runId);
  return run?.status === 'rolled_back' || (run?.status === 'queued' && item.type === 'user_message' && item.inputIntent === 'queued_turn');
}

export function numbered(projection) {
  const turnItems = (projection.turnItems || []).map((item, ordinal) => ({ ordinal, ...item }));
  return { ...projection, turnItems: turnItems.sort((a, b) => a.ordinal - b.ordinal) };
}

// Outside the repo: T3 sends all of this with every whole thread, and names a thread's latest run only in its list.
export function asT3SendsIt({ thread, turnItems, ...rest }) {
  const items = turnItems.map((item) => ({ parentItemId: null, ...(item.type === 'assistant_message' ? { messageId: `m-${item.id}`, streaming: false } : {}), ...item }));
  const messages = items.filter(({ messageId }) => messageId)
    .map(({ messageId, runId = null, type, text }) => ({ id: messageId, runId, role: type === 'user_message' ? 'user' : 'assistant', text }));
  return { thread, messages, turnItems: items, ...rest };
}

export function latestRowsOf(whole, count = ROWS_IN_A_READ) {
  const projection = numbered(whole);
  const rows = projection.turnItems.filter((item) => !isLeftOut(item, projection));
  const older = rows.slice(0, -count).filter((item) => comesHoweverOld(item, projection));
  const turnItems = [...older, ...rows.slice(-count)];
  const isAtWork = ({ status }) => ['queued', 'running'].includes(status);
  const runs = (projection.runs || []).filter((run) => isAtWork(run) || turnItems.some((item) => item.runId === run.id));
  const messages = (projection.messages || []).filter(({ runId }) => !runId || runs.some(({ id }) => id === runId));
  return { ...projection, runs, messages, turnItems };
}

export function createFakeT3Server({ environmentId = 'env-server-1', serverVersion = '0.1.14' } = {}) {
  const validTokens = new Map();
  const revokedSessions = [];
  const projects = new Map();
  const threads = new Map();
  const projections = new Map();
  const turnItems = new Map();
  const scheduledTasks = new Map();
  const workspaceFiles = new Map();
  const uploadedBlobs = new Map();
  const rpcLog = [];
  const acks = [];
  const sockets = new Set();
  const connections = new Set();
  const shellSubs = new Map();
  const scheduleSubs = new Map();
  const threadSubs = new Map();
  let nextRouterReply = 'Here is a quick answer.';
  let rejectSteerReason = null;
  let troubleWith = () => null;
  const receipts = new Map();
  const messageTakers = new Map();
  const mishaps = [];
  const held = new Map();
  const tooLongToReadWhole = new Set();
  let rowsInARead = ROWS_IN_A_READ;

  const unlessHeld = (tag, answer) => {
    if (held.has(tag)) held.get(tag).push(answer);
    else answer();
  };

  const registerToken = (sessionId, token, { expiresAt = new Date(Date.now() + 20 * 86_400_000).toISOString(), scopes } = {}) => {
    validTokens.set(token, {
      sessionId,
      expiresAt,
      permissions: scopes || ['orchestration:read', 'orchestration:operate', 'filesystem:read', 'access:write'],
    });
  };

  const broadcastShell = (item) => {
    for (const [subKey, info] of shellSubs.entries()) {
      if (!info.ws.isOpen) {
        shellSubs.delete(subKey);
        continue;
      }
      info.ws.sendJson({ _tag: 'Chunk', requestId: info.requestId, values: [item] });
    }
  };

  const broadcastSchedules = () => {
    const tasks = [...scheduledTasks.values()];
    for (const [subKey, info] of scheduleSubs.entries()) {
      if (!info.ws.isOpen) {
        scheduleSubs.delete(subKey);
        continue;
      }
      info.ws.sendJson({ _tag: 'Chunk', requestId: info.requestId, values: [{ tasks }] });
    }
  };

  const httpServer = http.createServer(async (req, res) => {
    const parsed = new URL(req.url || '/', 'http://127.0.0.1');
    const pathname = parsed.pathname;
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    const body = Buffer.concat(chunks);

    if (req.method === 'GET' && pathname === '/.well-known/t3/environment') {
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ environmentId, serverVersion, orchestrationProtocolVersion: 2 }));
      return;
    }

    if (req.method === 'GET' && pathname === '/api/auth/session') {
      const auth = String(req.headers.authorization || '');
      const token = auth.startsWith('Bearer ') ? auth.slice(7) : '';
      const session = validTokens.get(token);
      if (!session) {
        res.writeHead(401);
        res.end();
        return;
      }
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ authenticated: true, permissions: session.permissions, expiresAt: session.expiresAt }));
      return;
    }

    if (req.method === 'POST' && pathname === '/api/auth/pairing-token') {
      const auth = String(req.headers.authorization || '');
      const token = auth.startsWith('Bearer ') ? auth.slice(7) : '';
      if (!validTokens.has(token)) {
        res.writeHead(401);
        res.end();
        return;
      }
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ credential: 'pair-cred-1' }));
      return;
    }

    if (req.method === 'POST' && pathname === '/oauth/token') {
      const newSessionId = `sess-${crypto.randomBytes(4).toString('hex')}`;
      const newToken = makeSignedToken(newSessionId);
      registerToken(newSessionId, newToken);
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ access_token: newToken, expires_in: 30 * 86400 }));
      return;
    }

    if (req.method === 'POST' && pathname === '/api/auth/clients/revoke') {
      const data = JSON.parse(body.toString('utf8'));
      revokedSessions.push(data.sessionId);
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ ok: true }));
      return;
    }

    if (req.method === 'POST' && pathname.startsWith('/upload/')) {
      const id = pathname.slice('/upload/'.length);
      uploadedBlobs.set(id, body);
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ ok: true }));
      return;
    }

    res.writeHead(404);
    res.end();
  });

  httpServer.on('connection', (socket) => {
    connections.add(socket);
    socket.on('close', () => connections.delete(socket));
  });

  httpServer.on('upgrade', (req, socket, head) => {
    const parsed = new URL(req.url || '/', 'http://127.0.0.1');
    if (parsed.pathname !== '/ws') return rejectUpgrade(socket, 404, 'Not Found');
    if (parsed.searchParams.get('orchestrationProtocol') !== '2') return rejectUpgrade(socket, 426, 'Upgrade Required');
    const auth = String(req.headers.authorization || '');
    const token = auth.startsWith('Bearer ') ? auth.slice(7) : '';
    if (!validTokens.has(token)) return rejectUpgrade(socket, 401, 'Unauthorized');

    const ws = acceptWebSocket(req, socket, head);
    if (!ws) return;
    sockets.add(ws);
    ws.on('close', () => sockets.delete(ws));
    ws.on('error', () => {});

    ws.on('message', (raw) => {
      const frame = JSON.parse(String(raw));
      if (frame._tag === 'Ping') {
        ws.sendJson({ _tag: 'Pong' });
        return;
      }
      if (frame._tag === 'Ack') {
        acks.push(frame.requestId);
        return;
      }
      if (frame._tag === 'Interrupt') {
        shellSubs.delete(frame.requestId);
        scheduleSubs.delete(frame.requestId);
        threadSubs.delete(frame.requestId);
        return;
      }
      if (frame._tag !== 'Request') return;

      const { id, tag, payload } = frame;
      rpcLog.push({ id, tag, payload });

      const replySuccess = (value) => {
        ws.sendJson({ _tag: 'Exit', requestId: id, exit: { _tag: 'Success', value } });
      };
      const replyFailure = (message) => {
        ws.sendJson({
          _tag: 'Exit',
          requestId: id,
          exit: { _tag: 'Failure', cause: [{ _tag: 'Fail', error: { message } }] },
        });
      };

      const trouble = troubleWith(tag, payload);
      if (trouble === 'refused') return replyFailure('Not today.');

      if (tag === 'orchestration.subscribeShell') {
        shellSubs.set(id, { ws, requestId: id });
        unlessHeld(tag, () => ws.sendJson({
          _tag: 'Chunk',
          requestId: id,
          values: [
            {
              kind: 'snapshot',
              snapshot: {
                projects: [...projects.values()],
                threads: [...threads.values()],
              },
            },
          ],
        }));
        return;
      }

      if (tag === 'scheduledTasks.subscribe') {
        scheduleSubs.set(id, { ws, requestId: id });
        ws.sendJson({
          _tag: 'Chunk',
          requestId: id,
          values: [{ tasks: [...scheduledTasks.values()] }],
        });
        return;
      }

      if (tag === 'server.getConfig') {
        replySuccess({ providers: [] });
        return;
      }

      if (tag === 'projects.ensureScratch') {
        const scratch = { id: 'proj-scratch', title: 'No project', workspaceRoot: '/tmp/scratch' };
        projects.set(scratch.id, scratch);
        replySuccess({ projectId: scratch.id });
        return;
      }

      if (tag === 'projects.mutate') {
        const proj = { id: payload.projectId, title: payload.title, workspaceRoot: payload.workspaceRoot };
        projects.set(proj.id, proj);
        broadcastShell({ kind: 'project.updated', project: proj });
        replySuccess({ id: proj.id });
        return;
      }

      if (tag === 'orchestration.launchThread') {
        const nowIso = new Date().toISOString();
        const runId = `run-${crypto.randomBytes(4).toString('hex')}`;
        const proj = projects.get(payload.projectId);
        const isRouter = proj?.title === 'Shades router';
        const shell = {
          id: payload.threadId,
          projectId: payload.projectId,
          title: payload.title || payload.initialMessage.text.slice(0, 40),
          status: isRouter ? 'completed' : 'running',
          providerInstanceId: payload.modelSelection.instanceId,
          runtimeMode: payload.runtimeMode,
          modelSelection: payload.modelSelection,
          lineage: {},
          latestRunId: runId,
          activeRunId: isRouter ? null : runId,
          createdBy: 'user',
          updatedAt: nowIso,
        };
        const items = [
          {
            id: `turn-item:message:${payload.initialMessage.messageId}`,
            type: 'user_message',
            status: 'completed',
            runId,
            messageId: payload.initialMessage.messageId,
            text: payload.initialMessage.text,
            attachments: payload.initialMessage.attachments || [],
            createdBy: 'user',
            startedAt: nowIso,
          },
        ];
        if (isRouter) {
          items.push({
            id: `turn-item:assistant:${runId}`,
            type: 'assistant_message',
            status: 'completed',
            runId,
            text: nextRouterReply,
            startedAt: nowIso,
            updatedAt: nowIso,
          });
        }
        const projection = {
          thread: {
            title: shell.title,
            runtimeMode: shell.runtimeMode,
            projectId: shell.projectId,
            createdBy: 'user',
            modelSelection: shell.modelSelection,
            latestRunId: runId,
          },
          runs: [{ id: runId, userMessageId: payload.initialMessage.messageId, status: isRouter ? 'completed' : 'running', ordinal: 1, startedAt: nowIso }],
          turnItems: items,
          plans: [],
        };
        threads.set(shell.id, shell);
        projections.set(shell.id, projection);
        unlessHeld('thread.updated', () => broadcastShell({ kind: 'thread.updated', location: 'active', thread: shell }));
        unlessHeld(tag, () => (trouble === 'answer lost' ? ws.terminate() : replySuccess({ threadId: shell.id, projection, sequence: 1 })));
        return;
      }

      if (tag === 'orchestration.subscribeThread') {
        // Outside the repo: T3 takes a number for afterSequence or no key at all, and turns null down.
        if ('afterSequence' in payload && !Number.isInteger(payload.afterSequence)) return replyFailure('Expected a number at afterSequence');
        if (tooLongToReadWhole.has(payload.threadId)) return replyFailure('Too long');
        threadSubs.set(id, { ws, requestId: id, threadId: payload.threadId });
        const projection = projections.has(payload.threadId) && numbered(projections.get(payload.threadId));
        if (projection) {
          ws.sendJson({
            _tag: 'Chunk',
            requestId: id,
            values: [{ kind: 'snapshot', snapshotSequence: 1, projection }],
          });
        }
        return;
      }

      if (tag === 'orchestration.getThreadProjection') {
        const projection = projections.get(payload.threadId);
        if (!projection) return replyFailure('Thread not found');
        replySuccess(latestRowsOf(projection, rowsInARead));
        return;
      }

      if (tag === 'orchestration.getTurnItem') {
        const item = turnItems.get(`${payload.threadId}:${payload.itemId}`) || null;
        unlessHeld(tag, () => replySuccess({ item }));
        return;
      }

      if (tag === 'orchestration.searchThreads') {
        const q = String(payload.query || '').toLowerCase();
        const matches = [...threads.values()]
          .filter((t) => (t.title || '').toLowerCase().includes(q))
          .map((t) => ({ threadId: t.id }));
        replySuccess({ matches });
        return;
      }

      if (tag === 'orchestration.dispatchCommand') {
        const receipt = receipts.get(payload.commandId);
        if (receipt?.refused) return replyFailure(receipt.refused);
        if (receipt) return replySuccess({ sequence: receipt.sequence, replayed: true });
        const refuse = (reason) => {
          receipts.set(payload.commandId, { refused: reason });
          replyFailure(reason);
        };
        const t = threads.get(payload.threadId);
        const mishap = payload.type === 'message.dispatch' ? mishaps.shift() : null;
        if (mishap === 'message lost') return ws.terminate();
        if (mishap === 'refused') return refuse('That thread takes nothing right now.');
        if (payload.type === 'message.dispatch' && rejectSteerReason && payload.deliveryIntent === 'steer') {
          return refuse(rejectSteerReason);
        }
        if (payload.type === 'runtime-request.respond' && t?.pendingRuntimeRequest?.id !== payload.requestId) {
          return refuse('That request is no longer waiting.');
        }
        receipts.set(payload.commandId, { sequence: receipts.size + 2 });
        if (payload.type === 'message.dispatch') {
          messageTakers.get(payload.threadId)?.(payload);
        } else if (payload.type === 'run.interrupt') {
          if (t) {
            t.status = 'interrupted';
            t.activeRunId = null;
            broadcastShell({ kind: 'thread.updated', location: 'active', thread: t });
          }
        } else if (payload.type === 'runtime-request.respond') {
          t.pendingRuntimeRequest = null;
          t.status = 'running';
          broadcastShell({ kind: 'thread.updated', location: 'active', thread: t });
        } else if (payload.type === 'thread.archive') {
          threads.delete(payload.threadId);
          broadcastShell({ kind: 'thread.removed', threadId: payload.threadId });
        }
        if (mishap === 'reply lost') return ws.terminate();
        if (mishap === 'reply says it failed') return replyFailure('Something went wrong.');
        if (mishap === 'stopped partway') return ws.sendJson({ _tag: 'Exit', requestId: id, exit: { _tag: 'Failure', cause: [{ _tag: 'Interrupt', fiberId: 1 }] } });
        return replySuccess({ sequence: receipts.get(payload.commandId).sequence });
      }

      if (tag === 'scheduledTasks.setEnabled') {
        const task = scheduledTasks.get(payload.id);
        if (!task) return replyFailure('Task not found');
        task.enabled = payload.enabled;
        broadcastSchedules();
        replySuccess({ task });
        return;
      }

      if (tag === 'scheduledTasks.runNow') {
        const task = scheduledTasks.get(payload.id);
        if (!task) return replyFailure('Task not found');
        task.lastRunStatus = 'running';
        broadcastSchedules();
        replySuccess({ task });
        return;
      }

      if (tag === 'attachments.createUploadUrl') {
        const attachmentId = `att-${crypto.randomBytes(4).toString('hex')}`;
        replySuccess({ attachmentId, relativeUrl: `/upload/${attachmentId}` });
        return;
      }

      if (tag === 'projects.readFile') {
        const content = workspaceFiles.get(`${payload.cwd}:${payload.relativePath}`);
        if (content === undefined) {
          replySuccess({ relativePath: payload.relativePath, contents: '', byteLength: 0, truncated: false, exists: false });
          return;
        }
        const text = Buffer.isBuffer(content) ? content.toString('utf8') : String(content);
        replySuccess({ relativePath: payload.relativePath, contents: text, byteLength: Buffer.byteLength(text), truncated: false, exists: true });
        return;
      }

      replyFailure(`Unknown request tag: ${tag}`);
    });
  });

  return {
    projects,
    threads,
    projections,
    turnItems,
    scheduledTasks,
    workspaceFiles,
    uploadedBlobs,
    rpcLog,
    acks,
    tooLongToReadWhole,
    setRowsInARead(count) {
      rowsInARead = count;
    },
    revokedSessions,
    receipts,
    messageTakers,
    mishaps,
    registerToken,
    broadcastShell,
    setNextRouterReply(text) {
      nextRouterReply = text;
    },
    setRejectSteer(reason) {
      rejectSteerReason = reason;
    },
    setTrouble(trouble) {
      troubleWith = trouble;
    },
    hold(tag) {
      held.set(tag, []);
      return () => {
        const answers = held.get(tag);
        held.delete(tag);
        for (const answer of answers) answer();
      };
    },
    hangUp() {
      for (const ws of sockets) ws.terminate();
    },
    async start() {
      await new Promise((resolve) => httpServer.listen(0, '127.0.0.1', resolve));
      const { port } = httpServer.address();
      return { port, origin: `http://127.0.0.1:${port}` };
    },
    async stop() {
      for (const connection of connections) connection.destroy();
      await new Promise((resolve) => httpServer.close(resolve));
    },
  };
}

export async function connectFakeMacBridge(hubPort, bridgeToken, handlers = {}) {
  const ws = await connectWebSocket(`ws://127.0.0.1:${hubPort}/bridge`, {
    headers: { Authorization: `Bearer ${bridgeToken}` },
  });
  const received = [];
  ws.on('error', () => {});

  ws.on('message', async (raw) => {
    const msg = JSON.parse(String(raw));
    received.push(msg);
    if (msg.type === 'ping') {
      ws.sendJson({ type: 'pong', ts: msg.ts });
    } else if (msg.type === 'http_req' && handlers.onHttp) {
      const response = await handlers.onHttp(msg);
      ws.sendJson({
        type: 'http_res',
        id: msg.id,
        status: response.status,
        headers: response.headers || {},
        bodyBase64: response.body ? Buffer.from(response.body).toString('base64') : '',
      });
    } else if (msg.type === 'sse_open') {
      if (handlers.onSseOpen) handlers.onSseOpen(msg, ws);
    } else if (msg.type === 'reconcile' && handlers.onReconcile) {
      handlers.onReconcile(msg, ws);
    }
  });

  return { ws, received };
}
