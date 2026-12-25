import crypto from 'node:crypto';
import { EventEmitter } from 'node:events';
import http from 'node:http';
import https from 'node:https';

const WS_GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
export const DEFAULT_MAX_FRAME_BYTES = 80 * 1024 * 1024;
const MAX_HEADER_BYTES = 14;
const SMALL_PIECE_BYTES = 16 * 1024;

function acceptDigest(key) {
  return crypto.createHash('sha1').update(`${key}${WS_GUID}`).digest('base64');
}

function encodeFrame(opcode, payloadBuf, mask) {
  const payload = Buffer.isBuffer(payloadBuf) ? payloadBuf : Buffer.from(payloadBuf);
  const length = payload.length;
  let headerLength = 2;
  if (length >= 126 && length < 65536) headerLength += 2;
  else if (length >= 65536) headerLength += 8;
  const maskLength = mask ? 4 : 0;
  const frame = Buffer.allocUnsafe(headerLength + maskLength + length);
  frame[0] = 0x80 | (opcode & 0x0f);
  const maskBit = mask ? 0x80 : 0x00;
  let offset = 2;
  if (length < 126) {
    frame[1] = maskBit | length;
  } else if (length < 65536) {
    frame[1] = maskBit | 126;
    frame.writeUInt16BE(length, 2);
    offset = 4;
  } else {
    frame[1] = maskBit | 127;
    frame.writeBigUInt64BE(BigInt(length), 2);
    offset = 10;
  }
  if (mask) {
    const maskKey = crypto.randomBytes(4);
    maskKey.copy(frame, offset);
    offset += 4;
    for (let i = 0; i < length; i += 1) {
      frame[offset + i] = payload[i] ^ maskKey[i & 3];
    }
  } else {
    payload.copy(frame, offset);
  }
  return frame;
}

function unmask(payload, maskKey) {
  const words = new Uint32Array(payload.buffer, payload.byteOffset, payload.length >>> 2);
  const [maskWord] = new Uint32Array(Uint8Array.from(maskKey).buffer);
  for (let i = 0; i < words.length; i += 1) words[i] ^= maskWord;
  for (let i = words.length * 4; i < payload.length; i += 1) payload[i] ^= maskKey[i & 3];
}

function addPiece(pieces, piece) {
  let firstMerged = pieces.length;
  let mergedBytes = piece.length;
  while (firstMerged > 0 && mergedBytes < SMALL_PIECE_BYTES && pieces[firstMerged - 1].length <= mergedBytes) {
    firstMerged -= 1;
    mergedBytes += pieces[firstMerged].length;
  }
  const smaller = pieces.splice(firstMerged);
  pieces.push(smaller.length === 0 ? piece : Buffer.concat([...smaller, piece], mergedBytes));
}

export class WebSocketConnection extends EventEmitter {
  constructor(socket, { isClient, maxFrameBytes = DEFAULT_MAX_FRAME_BYTES, initialBuffer = null } = {}) {
    super();
    this.socket = socket;
    this.isClient = Boolean(isClient);
    this.maxFrameBytes = maxFrameBytes;
    this.closed = false;
    this.arrived = [];
    this.arrivedBytes = 0;
    this.neededBytes = 0;
    this.fragments = [];
    this.fragmentOpcode = null;
    this.fragmentBytes = 0;
    this.pendingMessages = [];

    this.on('newListener', (event) => {
      if (event === 'message' && this.pendingMessages.length > 0) {
        queueMicrotask(() => this.#flushPendingMessages());
      }
    });

    socket.setNoDelay(true);
    socket.on('data', (chunk) => this.#onData(chunk));
    socket.on('error', (error) => {
      if (!this.closed) this.emit('error', error);
      this.#finish(1006, '');
    });
    socket.on('close', () => this.#finish(1006, ''));
    socket.on('end', () => this.#finish(1000, ''));

    if (initialBuffer && initialBuffer.length > 0) {
      this.#keep(Buffer.from(initialBuffer));
      queueMicrotask(() => this.#drain());
    }
  }

  get isOpen() {
    return !this.closed && !this.socket.destroyed && this.socket.writable;
  }

  sendText(text) {
    if (!this.isOpen) return false;
    this.socket.write(encodeFrame(0x1, Buffer.from(String(text), 'utf8'), this.isClient));
    return true;
  }

  sendJson(value) {
    return this.sendText(JSON.stringify(value));
  }

  sendBinary(data) {
    if (!this.isOpen) return false;
    this.socket.write(encodeFrame(0x2, data, this.isClient));
    return true;
  }

  ping(payload = Buffer.alloc(0)) {
    if (!this.isOpen) return false;
    this.socket.write(encodeFrame(0x9, payload, this.isClient));
    return true;
  }

  pong(payload = Buffer.alloc(0)) {
    if (!this.isOpen) return false;
    this.socket.write(encodeFrame(0xa, payload, this.isClient));
    return true;
  }

  close(code = 1000, reason = '') {
    if (this.closed) return;
    if (this.socket.writable && !this.socket.destroyed) {
      const reasonBuf = Buffer.from(reason, 'utf8').subarray(0, 123);
      const body = Buffer.allocUnsafe(2 + reasonBuf.length);
      body.writeUInt16BE(code, 0);
      reasonBuf.copy(body, 2);
      try {
        this.socket.write(encodeFrame(0x8, body, this.isClient));
      } catch {
      }
      this.socket.end();
    }
    this.#finish(code, reason);
  }

  terminate() {
    if (this.closed) return;
    this.socket.destroy();
    this.#finish(1006, '');
  }

  #onData(chunk) {
    if (this.closed) return;
    this.emit('received');
    this.#keep(chunk);
    if (this.arrivedBytes >= this.neededBytes) this.#drain();
  }

  #keep(chunk) {
    addPiece(this.arrived, chunk);
    this.arrivedBytes += chunk.length;
  }

  #isShortOf(bytes) {
    this.neededBytes = bytes;
    return this.arrivedBytes < bytes;
  }

  #peekHeader() {
    const [first] = this.arrived;
    if (first.length >= MAX_HEADER_BYTES) return first;
    return Buffer.concat(this.arrived, Math.min(MAX_HEADER_BYTES, this.arrivedBytes));
  }

  #take(count) {
    const taken = Buffer.allocUnsafeSlow(count);
    let filled = 0;
    let emptied = 0;
    while (filled < count) {
      const piece = this.arrived[emptied];
      const copied = piece.copy(taken, filled);
      filled += copied;
      if (copied === piece.length) emptied += 1;
      else this.arrived[emptied] = piece.subarray(copied);
    }
    this.arrived.splice(0, emptied);
    this.arrivedBytes -= count;
    this.neededBytes = 0;
    return taken;
  }

  #drain() {
    while (!this.closed && !this.#isShortOf(2)) {
      const header = this.#peekHeader();
      const b0 = header[0];
      const b1 = header[1];
      const fin = (b0 & 0x80) !== 0;
      const rsv = b0 & 0x70;
      const opcode = b0 & 0x0f;
      const masked = (b1 & 0x80) !== 0;
      let length = b1 & 0x7f;
      let offset = 2;

      if (rsv !== 0) {
        this.close(1002, 'protocol');
        return;
      }
      if (!this.isClient && !masked) {
        this.close(1002, 'mask-required');
        return;
      }
      if (this.isClient && masked) {
        this.close(1002, 'unexpected-mask');
        return;
      }

      if (length === 126) {
        if (this.#isShortOf(4)) return;
        length = header.readUInt16BE(2);
        offset = 4;
      } else if (length === 127) {
        if (this.#isShortOf(10)) return;
        const big = header.readBigUInt64BE(2);
        if (big > BigInt(this.maxFrameBytes)) {
          this.close(1009, 'too-big');
          return;
        }
        length = Number(big);
        offset = 10;
      }

      if (length > this.maxFrameBytes) {
        this.close(1009, 'too-big');
        return;
      }

      const headerLength = offset + (masked ? 4 : 0);
      if (this.#isShortOf(headerLength + length)) return;

      const maskKey = this.#take(headerLength).subarray(offset);
      const payload = this.#take(length);
      if (masked) unmask(payload, maskKey);

      if (opcode >= 0x8) {
        if (!fin || length > 125) {
          this.close(1002, 'control');
          return;
        }
        if (opcode === 0x8) {
          const code = payload.length >= 2 ? payload.readUInt16BE(0) : 1000;
          const reason = payload.length > 2 ? payload.subarray(2).toString('utf8') : '';
          this.close(code, reason);
          return;
        }
        if (opcode === 0x9) {
          this.pong(payload);
          this.emit('ping', payload);
          continue;
        }
        if (opcode === 0xa) {
          this.emit('pong', payload);
          continue;
        }
        this.close(1002, 'opcode');
        return;
      }

      if (opcode === 0x0) {
        if (this.fragmentOpcode === null) {
          this.close(1002, 'continuation');
          return;
        }
        this.fragmentBytes += payload.length;
        if (this.fragmentBytes > this.maxFrameBytes) {
          this.close(1009, 'too-big');
          return;
        }
        addPiece(this.fragments, payload);
        if (fin) {
          const full = Buffer.concat(this.fragments);
          const kind = this.fragmentOpcode;
          this.fragments = [];
          this.fragmentOpcode = null;
          this.fragmentBytes = 0;
          this.#emitData(kind, full);
        }
        continue;
      }

      if (opcode !== 0x1 && opcode !== 0x2) {
        this.close(1002, 'opcode');
        return;
      }

      if (this.fragmentOpcode !== null) {
        this.close(1002, 'interleaved');
        return;
      }

      if (!fin) {
        this.fragmentOpcode = opcode;
        this.fragments = [payload];
        this.fragmentBytes = payload.length;
        continue;
      }

      this.#emitData(opcode, payload);
    }
  }

  #emitData(opcode, payload) {
    const isBinary = opcode !== 0x1;
    const data = isBinary ? payload : payload.toString('utf8');
    if (this.listenerCount('message') === 0) {
      this.pendingMessages.push({ data, isBinary });
      return;
    }
    this.emit('message', data, isBinary);
  }

  #flushPendingMessages() {
    while (this.pendingMessages.length > 0 && this.listenerCount('message') > 0) {
      const next = this.pendingMessages.shift();
      this.emit('message', next.data, next.isBinary);
    }
  }

  #finish(code, reason) {
    if (this.closed) return;
    this.closed = true;
    this.emit('close', code, reason);
  }
}

export function rejectUpgrade(socket, status = 401, message = 'Unauthorized') {
  if (!socket.destroyed && socket.writable) {
    socket.write(`HTTP/1.1 ${status} ${message}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
    socket.end();
  }
  socket.destroy();
}

export function acceptWebSocket(req, socket, head, options = {}) {
  const key = req.headers['sec-websocket-key'];
  const upgrade = String(req.headers.upgrade || '').toLowerCase();
  if (!key || upgrade !== 'websocket') {
    rejectUpgrade(socket, 400, 'Bad Request');
    return null;
  }
  const accept = acceptDigest(key);
  socket.write(
    'HTTP/1.1 101 Switching Protocols\r\n'
      + 'Upgrade: websocket\r\n'
      + 'Connection: Upgrade\r\n'
      + `Sec-WebSocket-Accept: ${accept}\r\n\r\n`,
  );
  return new WebSocketConnection(socket, {
    isClient: false,
    maxFrameBytes: options.maxFrameBytes || DEFAULT_MAX_FRAME_BYTES,
    initialBuffer: head,
  });
}

export function connectWebSocket(urlString, { headers = {}, timeoutMs = 10000, maxFrameBytes = DEFAULT_MAX_FRAME_BYTES } = {}) {
  return new Promise((resolve, reject) => {
    const target = new URL(urlString);
    const isSecure = target.protocol === 'wss:' || target.protocol === 'https:';
    const transport = isSecure ? https : http;
    const key = crypto.randomBytes(16).toString('base64');
    const expectedAccept = acceptDigest(key);
    let settled = false;

    const req = transport.request({
      protocol: isSecure ? 'https:' : 'http:',
      hostname: target.hostname,
      port: target.port || (isSecure ? 443 : 80),
      path: `${target.pathname}${target.search}`,
      method: 'GET',
      headers: {
        ...headers,
        Connection: 'Upgrade',
        Upgrade: 'websocket',
        'Sec-WebSocket-Version': '13',
        'Sec-WebSocket-Key': key,
      },
    });

    const timer = setTimeout(() => {
      if (settled) return;
      settled = true;
      req.destroy();
      const err = new Error('WebSocket handshake timed out');
      err.code = 'ETIMEDOUT';
      reject(err);
    }, timeoutMs);

    req.on('upgrade', (res, socket, head) => {
      if (settled) {
        socket.destroy();
        return;
      }
      clearTimeout(timer);
      if (res.headers['sec-websocket-accept'] !== expectedAccept) {
        settled = true;
        socket.destroy();
        reject(new Error('Invalid Sec-WebSocket-Accept'));
        return;
      }
      settled = true;
      resolve(new WebSocketConnection(socket, { isClient: true, maxFrameBytes, initialBuffer: head }));
    });

    req.on('response', (res) => {
      if (settled) return;
      clearTimeout(timer);
      settled = true;
      res.resume();
      const err = new Error(`WebSocket upgrade failed with HTTP ${res.statusCode}`);
      err.statusCode = res.statusCode;
      reject(err);
    });

    req.on('error', (error) => {
      if (settled) return;
      clearTimeout(timer);
      settled = true;
      reject(error);
    });

    req.end();
  });
}
