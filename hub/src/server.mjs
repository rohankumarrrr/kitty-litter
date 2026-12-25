import http from 'node:http';
import zlib from 'node:zlib';
import { StandbyActions } from './actions.mjs';
import { MacBridge } from './bridge.mjs';
import { HUB_VERSION, loadLocalKittens, loadOrCreateBridgeToken } from './config.mjs';
import { isValidSubscription, PushDispatcher } from './push.mjs';
import { ServerRouter } from './router.mjs';
import { HubState, MAX_FILE_BYTES, sha256Hex } from './state.mjs';
import { T3Client } from './t3.mjs';
import { buildMergedModel, buildStandbyPhoneView, diffPhoneView, parsePlaceKey, placeKeyOfThread } from './view.mjs';
import { acceptWebSocket, rejectUpgrade } from './ws.mjs';

const MAX_REQUEST_BYTES = 64 * 1024;
const MAX_VOICE_BYTES = 10 * 1024 * 1024;
const SSE_PING_MS = 10_000;
const STANDBY_REFRESH_MS = 60_000;

const CSP_HEADER = "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self' data:; media-src blob:; manifest-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";

const BASE_SECURITY_HEADERS = {
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'no-referrer',
  'X-Frame-Options': 'DENY',
};

const STATIC_SECURITY_HEADERS = {
  ...BASE_SECURITY_HEADERS,
  'Content-Security-Policy': CSP_HEADER,
  'Cache-Control': 'no-cache',
  Vary: 'Accept-Encoding',
};

const DYNAMIC_SECURITY_HEADERS = {
  ...BASE_SECURITY_HEADERS,
  'Content-Security-Policy': CSP_HEADER,
  'Cache-Control': 'no-store',
};

const KNOWN_PATHS = new Set([
  '/', '/app.js', '/app.css', '/manifest.json', '/sw.js', '/icon.png',
  '/hello', '/pair', '/events', '/act', '/file', '/voice', '/workspace-file', '/file-preview', '/attachment', '/search', '/push', '/healthz',
]);

function acceptsGzip(headerValue) {
  if (typeof headerValue !== 'string') return false;
  return headerValue.split(',').some((part) => {
    const tokens = part.split(';').map((t) => t.trim().toLowerCase());
    if (tokens[0] !== 'gzip') return false;
    return !tokens.slice(1).some((t) => t.startsWith('q=') && Number.parseFloat(t.slice(2)) === 0);
  });
}

function matchesETag(headerValue, etag) {
  if (typeof headerValue !== 'string' || !headerValue) return false;
  return headerValue.split(',').some((part) => {
    const trimmed = part.trim();
    return trimmed === '*' || trimmed === etag || trimmed === `W/${etag}`;
  });
}

function isFromPage(req) {
  return req.headers['x-shades'] === '1'
    && typeof req.headers['content-type'] === 'string'
    && req.headers['content-type'].toLowerCase().startsWith('application/json');
}

function readBody(req, limitBytes) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    let exceeded = false;
    req.on('data', (chunk) => {
      total += chunk.length;
      if (total > limitBytes) {
        if (!exceeded) {
          exceeded = true;
          const err = new Error('Payload too large');
          err.statusCode = 413;
          reject(err);
        }
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      if (!exceeded) resolve(Buffer.concat(chunks));
    });
    req.on('error', (err) => {
      if (!exceeded) reject(err);
    });
  });
}

function sendStatus(res, status) {
  res.writeHead(status, {
    ...DYNAMIC_SECURITY_HEADERS,
    'Content-Type': 'text/plain; charset=utf-8',
    'Content-Length': 0,
  });
  res.end();
}

function sendJson(res, value, status = 200) {
  const body = Buffer.from(JSON.stringify(value), 'utf8');
  res.writeHead(status, {
    ...DYNAMIC_SECURITY_HEADERS,
    'Content-Type': 'application/json',
    'Content-Length': body.length,
  });
  res.end(body);
}

function sendStaticAsset(req, res, asset) {
  if (matchesETag(req.headers['if-none-match'], asset.etag)) {
    res.writeHead(304, {
      ...STATIC_SECURITY_HEADERS,
      ETag: asset.etag,
    });
    res.end();
    return;
  }
  const useGzip = acceptsGzip(req.headers['accept-encoding']) && asset.gzipped;
  const body = useGzip ? asset.gzipped : asset.body;
  const headers = {
    ...STATIC_SECURITY_HEADERS,
    'Content-Type': asset.type,
    'Content-Length': body.length,
    ETag: asset.etag,
  };
  if (useGzip) headers['Content-Encoding'] = 'gzip';
  res.writeHead(200, headers);
  res.end(body);
}

export function createHubServer(options = {}) {
  const host = options.host || '127.0.0.1';
  const port = options.port ?? 4798;
  const stateDir = options.stateDir;
  const bridgeToken = options.bridgeToken || loadOrCreateBridgeToken(options.bridgeTokenFile);
  const now = options.now || (() => Date.now());
  const localKittens = options.localKittens || loadLocalKittens(options.kittensDir);

  const state = new HubState({ stateDir, bridgeToken, now });
  const t3 = options.t3Client || new T3Client({
    origin: options.t3Origin || 'http://127.0.0.1:3773',
    stateDir,
    t3Bin: options.t3Bin || 't3',
    fetchImpl: options.fetchImpl,
    execFileImpl: options.execFileImpl,
    connectWsImpl: options.connectWsImpl,
    now,
  });
  const push = new PushDispatcher({ state, sendHttp: options.pushSendHttp, now });
  const bridge = new MacBridge({
    state,
    heartbeatIntervalMs: options.bridgeHeartbeatIntervalMs,
    heartbeatTimeoutMs: options.bridgeHeartbeatTimeoutMs,
    proxyTimeoutMs: options.bridgeProxyTimeoutMs,
    now,
  });

  const watchers = new Set();

  const pushStandbyViews = () => {
    if (bridge.macAwake) return;
    for (const watcher of watchers) {
      sendStandbySnapshotToWatcher(watcher);
    }
  };

  const router = new ServerRouter({ state, t3, stateDir, onUpdate: pushStandbyViews, now });
  const actions = new StandbyActions({ state, t3, router, localKittens, onChange: pushStandbyViews, now });

  function writeSseChunk(watcher, text) {
    if (watcher.closed || watcher.res.writableEnded) return;
    if (watcher.gzipStream) {
      watcher.gzipStream.write(text);
      watcher.gzipStream.flush(zlib.constants.Z_SYNC_FLUSH);
    } else {
      watcher.res.write(text);
    }
  }

  function sendStandbySnapshotToWatcher(watcher) {
    if (watcher.closed || bridge.macAwake) return;
    const view = buildStandbyPhoneView({
      key: watcher.key,
      state,
      t3,
      localKittens,
      nowMs: now(),
    });
    const parsed = parsePlaceKey(watcher.key);
    if (parsed.kind === 'thread' && t3.connected && t3.threads.has(parsed.threadId) && !t3.projections.has(parsed.threadId)) {
      t3.getThreadProjection(parsed.threadId).catch(() => {});
    }
    const viewJson = JSON.stringify(view);
    if (watcher.lastStandbyJson === viewJson) return;
    const diffed = diffPhoneView(view, watcher.lastShownView);
    watcher.lastStandbyJson = viewJson;
    watcher.lastShownView = view;
    writeSseChunk(watcher, `data: ${JSON.stringify(diffed)}\n\n`);
  }

  function attachWatcherToMac(watcher) {
    if (watcher.closed || !bridge.macAwake) return;
    if (watcher.bridgeSseId) {
      bridge.closeSse(watcher.bridgeSseId);
      watcher.bridgeSseId = null;
    }
    watcher.lastShownView = null;
    watcher.lastStandbyJson = null;
    const sseId = bridge.openSse({
      key: watcher.key,
      page: watcher.page,
      onEvent: (data) => {
        if (!watcher.closed) writeSseChunk(watcher, `data: ${data}\n\n`);
      },
      onEnd: () => {
        watcher.bridgeSseId = null;
        if (!watcher.closed && !bridge.macAwake) {
          sendStandbySnapshotToWatcher(watcher);
        }
      },
    });
    watcher.bridgeSseId = sseId;
  }

  bridge.on('macState', (awake) => {
    if (awake) {
      for (const watcher of watchers) {
        attachWatcherToMac(watcher);
      }
    } else {
      for (const watcher of watchers) {
        watcher.bridgeSseId = null;
        watcher.lastShownView = null;
        watcher.lastStandbyJson = null;
        sendStandbySnapshotToWatcher(watcher);
      }
    }
  });

  bridge.on('snapshotSync', () => {
    if (!bridge.macAwake) pushStandbyViews();
  });

  bridge.on('authSync', () => {
    for (const watcher of [...watchers]) {
      if (watcher.tokenHash && !state.hasPairedHash(watcher.tokenHash)) {
        closeWatcher(watcher);
      }
    }
  });

  t3.on('shell', pushStandbyViews);
  t3.on('schedules', pushStandbyViews);
  t3.on('projection', pushStandbyViews);
  t3.on('connection', pushStandbyViews);

  t3.on('threadTransition', ({ thread, nextStatus }) => {
    if (bridge.macAwake) return;
    const isNeedsYou = nextStatus === 'waitingForApproval' || nextStatus === 'waitingForAnswer';
    const isDone = nextStatus === 'completed' || nextStatus === 'failed';
    if (!isNeedsYou && !isDone) return;
    const kind = nextStatus === 'waitingForApproval'
      ? 'approval'
      : nextStatus === 'waitingForAnswer'
        ? 'question'
        : 'finished';
    const alertId = `hub:${thread.id}:${thread.latestRunId || thread.pendingRuntimeRequest?.id || nextStatus}`;
    const openKey = isNeedsYou ? 'activity' : placeKeyOfThread(thread.id, 'threads');
    const model = buildMergedModel({ state, t3, localKittens, nowMs: now() });
    push.notify({
      alertId,
      kitten: model.kittenById.get(model.listed.get(thread.id)?.ownerId),
      kind,
      openKey,
      channelKey: thread.projectId || null,
    }).catch(() => {});
  });

  const standbyClock = setInterval(() => {
    if (!bridge.macAwake && watchers.size > 0) pushStandbyViews();
  }, STANDBY_REFRESH_MS);

  async function proxyOrFallback(req, res, { path: urlPath, query, body }) {
    try {
      const proxied = await bridge.proxyHttp({
        method: req.method,
        path: urlPath,
        query,
        headers: req.headers,
        body,
      });
      if (urlPath === '/pair' && req.method === 'POST' && proxied.status === 200) {
        try {
          const paired = JSON.parse(proxied.body.toString('utf8'));
          if (paired && typeof paired.key === 'string' && paired.key.length > 0) {
            state.addPairedHash(sha256Hex(paired.key));
          }
        } catch {
        }
      }
      if (urlPath === '/hello' && req.method === 'GET' && proxied.status === 204) {
        const hash = state.extractPhoneBearerHash(req.headers.authorization);
        if (hash) state.addPairedHash(hash);
      }
      const responseHeaders = { ...DYNAMIC_SECURITY_HEADERS };
      for (const [k, v] of Object.entries(proxied.headers || {})) {
        const lower = k.toLowerCase();
        if (lower === 'content-type' || lower === 'content-disposition' || lower === 'etag' || lower === 'cache-control') {
          responseHeaders[k] = v;
        }
      }
      if (urlPath === '/workspace-file' && proxied.status === 200) {
        responseHeaders['Content-Security-Policy'] = "default-src 'none'; sandbox";
      }
      responseHeaders['Content-Length'] = proxied.body.length;
      res.writeHead(proxied.status, responseHeaders);
      res.end(proxied.body);
      return true;
    } catch {
      return false;
    }
  }

  async function handleRequest(req, res) {
    let parsedUrl;
    try {
      parsedUrl = new URL(req.url || '/', 'http://127.0.0.1');
    } catch {
      sendStatus(res, 400);
      return;
    }
    const urlPath = parsedUrl.pathname;
    const query = Object.fromEntries(parsedUrl.searchParams.entries());
    const method = req.method || 'GET';

    if (method === 'GET' && urlPath === '/healthz') {
      sendJson(res, {
        ok: true,
        macAwake: bridge.macAwake,
        t3Connected: t3.connected,
        cachedSnapshotAt: state.snapshot.syncedAt || null,
        version: HUB_VERSION,
      });
      return;
    }

    if (method === 'GET' && (urlPath === '/' || urlPath === '/app.js' || urlPath === '/app.css' || urlPath === '/manifest.json' || urlPath === '/sw.js' || urlPath === '/icon.png' || urlPath.startsWith('/cat/'))) {
      const cached = state.getAsset(urlPath);
      if (cached) {
        sendStaticAsset(req, res, cached);
        return;
      }
      if (bridge.macAwake) {
        const handled = await proxyOrFallback(req, res, { path: urlPath, query, body: Buffer.alloc(0) });
        if (handled) return;
      }
      sendStatus(res, 404);
      return;
    }

    if (method === 'POST' && urlPath === '/pair') {
      if (!isFromPage(req)) {
        sendStatus(res, 400);
        return;
      }
      let body;
      try {
        body = await readBody(req, MAX_REQUEST_BYTES);
      } catch (err) {
        sendStatus(res, err.statusCode || 400);
        return;
      }
      if (!bridge.macAwake) {
        sendStatus(res, 503);
        return;
      }
      const handled = await proxyOrFallback(req, res, { path: urlPath, query, body });
      if (!handled) sendStatus(res, 503);
      return;
    }

    if (method === 'GET' && urlPath === '/hello') {
      if (!state.verifyPhoneBearer(req.headers.authorization)) {
        if (bridge.macAwake) {
          const handled = await proxyOrFallback(req, res, { path: urlPath, query, body: Buffer.alloc(0) });
          if (handled) return;
        }
        sendStatus(res, 401);
        return;
      }
      sendStatus(res, 204);
      return;
    }

    const requiresAuth = urlPath === '/events'
      || urlPath === '/act'
      || urlPath === '/file'
      || urlPath === '/voice'
      || urlPath === '/workspace-file'
      || urlPath === '/file-preview'
      || urlPath === '/attachment'
      || urlPath === '/search'
      || urlPath === '/push';

    if (requiresAuth) {
      const allowedMethods = urlPath === '/events'
        ? ['GET']
        : urlPath === '/push'
          ? ['GET', 'POST']
          : ['POST'];
      if (!allowedMethods.includes(method)) {
        sendStatus(res, 405);
        return;
      }

      const tokenHash = state.extractPhoneBearerHash(req.headers.authorization);
      let admitted = Boolean(tokenHash && state.hasPairedHash(tokenHash));
      if (!admitted) {
        if (bridge.macAwake && urlPath === '/events' && tokenHash) {
          try {
            const check = await bridge.proxyHttp({
              method: 'GET',
              path: '/hello',
              query: {},
              headers: { authorization: req.headers.authorization },
              body: Buffer.alloc(0),
            });
            if (check.status === 204) {
              state.addPairedHash(tokenHash);
              admitted = true;
            }
          } catch {
          }
        } else if (bridge.macAwake && urlPath !== '/events') {
          let body = Buffer.alloc(0);
          if (method === 'POST') {
            try {
              const limit = urlPath === '/file' ? MAX_FILE_BYTES : urlPath === '/voice' ? MAX_VOICE_BYTES : MAX_REQUEST_BYTES;
              body = await readBody(req, limit);
            } catch (err) {
              sendStatus(res, err.statusCode || 400);
              return;
            }
          }
          const handled = await proxyOrFallback(req, res, { path: urlPath, query, body });
          if (handled) return;
          sendStatus(res, 503);
          return;
        }
        if (!admitted) {
          sendStatus(res, 401);
          return;
        }
      }

      if (urlPath === '/events') {
        const key = query.key || 'home';
        const page = query.page || null;
        if (page) {
          for (const existing of [...watchers]) {
            if (existing.page === page) closeWatcher(existing);
          }
        }
        const useGzip = acceptsGzip(req.headers['accept-encoding']);
        const headers = {
          ...DYNAMIC_SECURITY_HEADERS,
          'Content-Type': 'text/event-stream',
        };
        if (useGzip) headers['Content-Encoding'] = 'gzip';
        res.writeHead(200, headers);
        const gzipStream = useGzip ? zlib.createGzip() : null;
        if (gzipStream) gzipStream.pipe(res);

        const watcher = {
          res,
          gzipStream,
          key,
          page,
          tokenHash,
          bridgeSseId: null,
          lastShownView: null,
          lastStandbyJson: null,
          closed: false,
          pingTimer: null,
        };
        watcher.pingTimer = setInterval(() => {
          writeSseChunk(watcher, ': ping\n\n');
        }, SSE_PING_MS);

        watchers.add(watcher);
        req.on('close', () => closeWatcher(watcher));

        if (bridge.macAwake) {
          attachWatcherToMac(watcher);
        } else {
          sendStandbySnapshotToWatcher(watcher);
        }
        return;
      }

      if (urlPath === '/push' && method === 'GET') {
        if (bridge.macAwake) {
          const handled = await proxyOrFallback(req, res, { path: urlPath, query, body: Buffer.alloc(0) });
          if (handled) return;
        }
        const publicKey = push.publicKey();
        if (!publicKey) {
          sendStatus(res, 503);
          return;
        }
        sendJson(res, { key: publicKey });
        return;
      }

      if (urlPath === '/push' && method === 'POST') {
        if (!isFromPage(req)) {
          sendStatus(res, 400);
          return;
        }
        let body;
        try {
          body = await readBody(req, MAX_REQUEST_BYTES);
        } catch (err) {
          sendStatus(res, err.statusCode || 400);
          return;
        }
        if (bridge.macAwake) {
          const handled = await proxyOrFallback(req, res, { path: urlPath, query, body });
          if (!handled) sendStatus(res, 503);
          return;
        }
        let subscription;
        try {
          subscription = JSON.parse(body.toString('utf8'));
        } catch {
          sendStatus(res, 400);
          return;
        }
        if (!isValidSubscription(subscription)) {
          sendStatus(res, 400);
          return;
        }
        state.addPushSubscription(subscription);
        state.recordReconcileAction({ kind: 'pushSubscribe', subscription });
        sendStatus(res, 204);
        return;
      }

      if (urlPath === '/voice') {
        if (req.headers['x-shades'] !== '1') {
          sendStatus(res, 400);
          return;
        }
        let body;
        try {
          body = await readBody(req, MAX_VOICE_BYTES);
        } catch (err) {
          sendStatus(res, err.statusCode || 400);
          return;
        }
        if (body.length === 0) {
          sendStatus(res, 400);
          return;
        }
        if (bridge.macAwake) {
          const handled = await proxyOrFallback(req, res, { path: urlPath, query, body });
          if (!handled) sendJson(res, { error: 'unavailable' }, 503);
          return;
        }
        sendJson(res, { error: 'unavailable' }, 503);
        return;
      }

      if (urlPath === '/file') {
        if (req.headers['x-shades'] !== '1') {
          sendStatus(res, 400);
          return;
        }
        let body;
        try {
          body = await readBody(req, MAX_FILE_BYTES);
        } catch (err) {
          sendStatus(res, err.statusCode || 400);
          return;
        }
        if (body.length === 0) {
          sendStatus(res, 400);
          return;
        }
        if (bridge.macAwake) {
          const handled = await proxyOrFallback(req, res, { path: urlPath, query, body });
          if (!handled) sendStatus(res, 503);
          return;
        }
        let decodedName = '';
        try {
          decodedName = decodeURIComponent(String(req.headers['x-name'] || '')).trim();
        } catch {
          decodedName = '';
        }
        const name = (decodedName || 'a file').slice(0, 120);
        const id = state.keepUploadedFile(body, name, req.headers['content-type'] || 'application/octet-stream');
        sendJson(res, { id });
        return;
      }

      if (!isFromPage(req)) {
        sendStatus(res, 400);
        return;
      }
      let body;
      try {
        body = await readBody(req, MAX_REQUEST_BYTES);
      } catch (err) {
        sendStatus(res, err.statusCode || 400);
        return;
      }

      if (bridge.macAwake) {
        const handled = await proxyOrFallback(req, res, { path: urlPath, query, body });
        if (handled) return;
        if (urlPath !== '/search') {
          sendStatus(res, 503);
          return;
        }
      }

      let parsedBody;
      try {
        parsedBody = JSON.parse(body.toString('utf8'));
      } catch {
        sendStatus(res, 400);
        return;
      }

      if (urlPath === '/act') {
        const result = await actions.perform(parsedBody);
        if (result.status === 204) {
          sendStatus(res, 204);
        } else if (result.json !== undefined) {
          sendJson(res, result.json, result.status);
        } else {
          sendStatus(res, result.status);
        }
        return;
      }

      if (urlPath === '/search') {
        if (typeof parsedBody?.words !== 'string') {
          sendStatus(res, 400);
          return;
        }
        const result = await actions.search(parsedBody.words);
        sendJson(res, result, 200);
        return;
      }

      if (urlPath === '/file-preview' || urlPath === '/attachment') {
        sendStatus(res, 503);
        return;
      }

      if (urlPath === '/workspace-file') {
        const result = await actions.workspaceFile(parsedBody || {});
        if (result.status !== 200) {
          sendStatus(res, result.status);
          return;
        }
        res.writeHead(200, {
          ...BASE_SECURITY_HEADERS,
          'Cache-Control': 'no-store',
          'Content-Type': result.contentType,
          'Content-Length': result.body.length,
          'Content-Disposition': `attachment; filename="${result.filename}"`,
          'Content-Security-Policy': "default-src 'none'; sandbox",
        });
        res.end(result.body);
        return;
      }
    }

    if (KNOWN_PATHS.has(urlPath)) {
      sendStatus(res, 405);
      return;
    }
    sendStatus(res, 404);
  }

  function closeWatcher(watcher) {
    if (watcher.closed) return;
    watcher.closed = true;
    watchers.delete(watcher);
    clearInterval(watcher.pingTimer);
    if (watcher.bridgeSseId) {
      bridge.closeSse(watcher.bridgeSseId);
      watcher.bridgeSseId = null;
    }
    if (watcher.gzipStream) {
      try {
        watcher.gzipStream.end();
      } catch {
      }
    } else if (!watcher.res.writableEnded) {
      try {
        watcher.res.end();
      } catch {
      }
    }
  }

  const httpServer = http.createServer((req, res) => {
    handleRequest(req, res).catch(() => {
      if (!res.headersSent) sendStatus(res, 500);
      else if (!res.writableEnded) res.end();
    });
  });

  httpServer.on('upgrade', (req, socket, head) => {
    let parsedUrl;
    try {
      parsedUrl = new URL(req.url || '/', 'http://127.0.0.1');
    } catch {
      rejectUpgrade(socket, 400, 'Bad Request');
      return;
    }
    if (parsedUrl.pathname !== '/bridge') {
      rejectUpgrade(socket, 404, 'Not Found');
      return;
    }
    if (!state.verifyBridgeBearer(req.headers.authorization)) {
      rejectUpgrade(socket, 401, 'Unauthorized');
      return;
    }
    const ws = acceptWebSocket(req, socket, head);
    if (ws) bridge.attach(ws);
  });

  return {
    httpServer,
    state,
    t3,
    bridge,
    push,
    router,
    actions,
    watchers,
    bridgeToken,
    async start() {
      if (options.autoConnectT3 !== false) t3.start();
      await new Promise((resolve, reject) => {
        httpServer.once('error', reject);
        httpServer.listen(port, host, () => {
          httpServer.off('error', reject);
          resolve();
        });
      });
      const address = httpServer.address();
      return {
        host: typeof address === 'object' && address ? address.address : host,
        port: typeof address === 'object' && address ? address.port : port,
      };
    },
    async stop() {
      clearInterval(standbyClock);
      for (const watcher of [...watchers]) closeWatcher(watcher);
      bridge.stop();
      t3.stop();
      await new Promise((resolve) => httpServer.close(() => resolve()));
    },
  };
}
