import crypto from 'node:crypto';
import { EventEmitter } from 'node:events';
import { DEFAULT_MAX_FRAME_BYTES } from './ws.mjs';

const HEARTBEAT_INTERVAL_MS = 10_000;
const HEARTBEAT_TIMEOUT_MS = 25_000;
const PROXY_TIMEOUT_MS = 30_000;
const ACCEPTS = ['snapshot_delta'];

export class MacBridge extends EventEmitter {
  constructor({ state, heartbeatIntervalMs = HEARTBEAT_INTERVAL_MS, heartbeatTimeoutMs = HEARTBEAT_TIMEOUT_MS, proxyTimeoutMs = PROXY_TIMEOUT_MS, mostDeltaBytes = DEFAULT_MAX_FRAME_BYTES, now = () => Date.now() }) {
    super();
    this.state = state;
    this.heartbeatIntervalMs = heartbeatIntervalMs;
    this.heartbeatTimeoutMs = heartbeatTimeoutMs;
    this.proxyTimeoutMs = proxyTimeoutMs;
    this.mostDeltaBytes = mostDeltaBytes;
    this.now = now;

    this.ws = null;
    this.macAwake = false;
    this.lastHeardAt = 0;
    this.snapshotAt = null;
    this.deltaBytes = 0;
    this.saysItForgot = {};
    this.heartbeatTimer = null;
    this.pendingHttp = new Map();
    this.sseStreams = new Map();
    state.onRecorded = (action) => this.pushPendingReconcile([action]);
  }

  attach(ws) {
    if (this.ws && this.ws !== ws) {
      const previous = this.ws;
      this.ws = null;
      previous.close(1000, 'replaced');
    }
    this.#clearHeartbeat();
    this.ws = ws;
    this.macAwake = true;
    this.lastHeardAt = this.now();
    this.snapshotAt = null;
    this.saysItForgot = {};

    ws.on('received', () => {
      if (this.ws === ws) this.lastHeardAt = this.now();
    });
    ws.on('message', (raw) => this.#onMessage(ws, raw));
    ws.on('error', () => {});
    ws.on('close', () => this.#onDisconnect(ws));

    this.#startHeartbeat(ws);
    this.pushPendingReconcile();
    this.emit('macState', true);
  }

  stop() {
    this.#clearHeartbeat();
    if (this.ws) {
      const active = this.ws;
      this.ws = null;
      active.close(1000, 'shutdown');
    }
    this.#transitionToAsleep();
  }

  pushPendingReconcile(actions = this.state.pendingReconcileActions()) {
    if (!this.macAwake || !this.ws || !this.ws.isOpen) return;
    if (actions.length === 0) return;
    this.ws.sendJson({ type: 'reconcile', actions });
  }

  forgetThreadsGoneWhileTheMacIsAway(threadIds) {
    if (!this.macAwake && this.state.forgetThreads(threadIds)) this.snapshotAt = null;
  }

  proxyHttp({ method, path, query, headers, body }) {
    return new Promise((resolve, reject) => {
      if (!this.macAwake || !this.ws || !this.ws.isOpen) {
        reject(new Error('Mac bridge unavailable'));
        return;
      }
      const id = crypto.randomUUID();
      const timer = setTimeout(() => {
        this.pendingHttp.delete(id);
        reject(new Error('Mac bridge HTTP proxy timed out'));
      }, this.proxyTimeoutMs);

      this.pendingHttp.set(id, { resolve, reject, timer });
      const forwardedHeaders = {};
      for (const [k, v] of Object.entries(headers || {})) {
        if (typeof v === 'string') forwardedHeaders[k.toLowerCase()] = v;
      }
      this.ws.sendJson({
        type: 'http_req',
        id,
        method,
        path,
        query: query || {},
        headers: forwardedHeaders,
        bodyBase64: body && body.length > 0 ? Buffer.from(body).toString('base64') : '',
      });
    });
  }

  openSse({ key, page, sendsProof = true, onEvent, onEnd }) {
    if (!this.macAwake || !this.ws || !this.ws.isOpen) return null;
    const id = crypto.randomUUID();
    this.sseStreams.set(id, { onEvent, onEnd });
    this.ws.sendJson({ type: 'sse_open', id, key, page: page || null, proof: sendsProof });
    return id;
  }

  closeSse(id) {
    if (!id) return;
    const had = this.sseStreams.delete(id);
    if (had && this.ws && this.ws.isOpen) {
      this.ws.sendJson({ type: 'sse_close', id });
    }
  }

  #startHeartbeat(ws) {
    this.#clearHeartbeat();
    this.heartbeatTimer = setInterval(() => {
      if (this.ws !== ws || !ws.isOpen) return;
      if (this.now() - this.lastHeardAt > this.heartbeatTimeoutMs) {
        ws.terminate();
        return;
      }
      ws.sendJson({ type: 'ping', ts: this.now() });
    }, this.heartbeatIntervalMs);
  }

  #clearHeartbeat() {
    if (this.heartbeatTimer) {
      clearInterval(this.heartbeatTimer);
      this.heartbeatTimer = null;
    }
  }

  #clearStandbyOnceReconciled() {
    if (this.state.pendingReconcileActions().length === 0) this.state.clearStandbyOverlay();
  }

  #onMessage(ws, raw) {
    if (this.ws !== ws) return;
    const text = Buffer.isBuffer(raw) ? raw.toString('utf8') : String(raw);
    let msg;
    try {
      msg = JSON.parse(text);
    } catch {
      return;
    }
    if (!msg || typeof msg !== 'object') return;

    switch (msg.type) {
      case 'ping':
        ws.sendJson({ type: 'pong', ts: msg.ts ?? this.now(), accepts: ACCEPTS, ...this.saysItForgot });
        break;
      case 'pong':
        break;
      case 'assets_sync':
        this.state.syncAssets(msg.assets);
        this.emit('assetsSync');
        break;
      case 'auth_sync':
        if (msg.forgetEverything === true) {
          this.snapshotAt = null;
          this.saysItForgot = { forgotten: this.state.forgetEverything() };
        } else {
          this.state.syncAuth(msg);
        }
        this.emit('authSync');
        break;
      case 'snapshot_sync': {
        this.state.syncSnapshot(msg.snapshot || msg);
        this.snapshotAt = typeof msg.epoch === 'string' ? { epoch: msg.epoch, revision: msg.revision } : null;
        this.deltaBytes = 0;
        this.saysItForgot = {};
        this.#clearStandbyOnceReconciled();
        if (!this.macAwake) {
          this.macAwake = true;
          this.pushPendingReconcile();
          this.emit('macState', true);
        }
        this.emit('snapshotSync');
        break;
      }
      case 'snapshot_delta': {
        this.deltaBytes += Buffer.byteLength(text);
        const mayFit = this.snapshotAt && this.deltaBytes <= this.mostDeltaBytes;
        this.snapshotAt = mayFit ? this.state.takeSnapshotDelta(this.snapshotAt, msg) : null;
        if (this.snapshotAt) {
          this.#clearStandbyOnceReconciled();
        } else {
          this.state.forgetWords();
          ws.sendJson({ type: 'snapshot_wanted', epoch: msg.epoch });
        }
        if (!this.macAwake) this.state.saveSnapshot();
        this.emit('snapshotSync');
        break;
      }
      case 'mac_awake':
        if (!this.macAwake) {
          this.macAwake = true;
          this.pushPendingReconcile();
          this.emit('macState', true);
        }
        break;
      case 'mac_sleeping':
        this.#transitionToAsleep();
        break;
      case 'reconcile_ack':
        this.state.ackReconcileActions(msg.ids);
        this.#clearStandbyOnceReconciled();
        break;
      case 'http_res': {
        const pending = this.pendingHttp.get(msg.id);
        if (!pending) break;
        this.pendingHttp.delete(msg.id);
        clearTimeout(pending.timer);
        pending.resolve({
          status: typeof msg.status === 'number' ? msg.status : 500,
          headers: msg.headers && typeof msg.headers === 'object' ? msg.headers : {},
          body: typeof msg.bodyBase64 === 'string' && msg.bodyBase64.length > 0
            ? Buffer.from(msg.bodyBase64, 'base64')
            : Buffer.alloc(0),
        });
        break;
      }
      case 'sse_event': {
        const stream = this.sseStreams.get(msg.id);
        if (stream && typeof msg.data === 'string') {
          stream.onEvent(msg.data);
        }
        break;
      }
      case 'sse_end': {
        const stream = this.sseStreams.get(msg.id);
        if (stream) {
          this.sseStreams.delete(msg.id);
          if (stream.onEnd) stream.onEnd();
        }
        break;
      }
      default:
        break;
    }
  }

  #onDisconnect(ws) {
    if (this.ws !== ws) return;
    this.ws = null;
    this.#clearHeartbeat();
    this.#transitionToAsleep();
  }

  #transitionToAsleep() {
    const wasAwake = this.macAwake;
    this.macAwake = false;
    this.state.saveSnapshot();
    for (const [id, pending] of this.pendingHttp) {
      clearTimeout(pending.timer);
      pending.reject(new Error('Mac went to sleep'));
      this.pendingHttp.delete(id);
    }
    this.sseStreams.clear();
    if (wasAwake) {
      this.emit('macState', false);
    }
  }
}
