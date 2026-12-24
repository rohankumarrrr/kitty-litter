import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import fs from 'node:fs';
import { describe, it } from 'node:test';
import { MacBridge } from '../src/bridge.mjs';
import { HubState } from '../src/state.mjs';
import { WebSocketConnection } from '../src/ws.mjs';
import { makeTempDir } from './helpers.mjs';

const TEXT = 0x1;
const BINARY = 0x2;
const CONTINUATION = 0x0;
const CLOSE = 0x8;
const PING = 0x9;
const PONG = 0xa;

class FakeSocket extends EventEmitter {
  constructor() {
    super();
    this.writable = true;
    this.destroyed = false;
    this.written = [];
  }

  setNoDelay() {}

  write(bytes) {
    this.written.push(Buffer.from(bytes));
    return true;
  }

  end() {
    this.writable = false;
  }

  destroy() {
    this.destroyed = true;
    this.writable = false;
  }
}

function seededRandom(seed) {
  let state = seed >>> 0;
  return (below) => {
    state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
    return Math.floor((state / 2 ** 32) * below);
  };
}

function sizeBytes(length, form) {
  if (form === 7) return Buffer.from([length]);
  const bytes = Buffer.alloc(form === 16 ? 3 : 9);
  bytes[0] = form === 16 ? 126 : 127;
  if (form === 16) bytes.writeUInt16BE(length, 1);
  else bytes.writeBigUInt64BE(BigInt(length), 1);
  return bytes;
}

function shortestForm(length) {
  if (length < 126) return 7;
  return length < 65536 ? 16 : 64;
}

function frame(payload, { opcode = TEXT, fin = true, rsv = 0, maskKey = Buffer.from([0x1f, 0xe2, 0x73, 0x84]), form = shortestForm(payload.length), saysLength = payload.length } = {}) {
  const size = sizeBytes(saysLength, form);
  if (maskKey) size[0] |= 0x80;
  const body = Buffer.from(payload);
  if (maskKey) for (let i = 0; i < body.length; i += 1) body[i] ^= maskKey[i % 4];
  return Buffer.concat([Buffer.from([(fin ? 0x80 : 0) | rsv | opcode]), size, maskKey || Buffer.alloc(0), body]);
}

function open({ isClient = false, maxFrameBytes } = {}) {
  const socket = new FakeSocket();
  const ws = new WebSocketConnection(socket, { isClient, maxFrameBytes });
  const events = [];
  ws.on('message', (data, isBinary) => events.push(['message', isBinary ? data.toString('hex') : data, isBinary]));
  ws.on('ping', (payload) => events.push(['ping', payload.toString('hex')]));
  ws.on('pong', (payload) => events.push(['pong', payload.toString('hex')]));
  ws.on('close', (code, reason) => events.push(['close', code, reason]));
  return { socket, ws, events };
}

function referenceEvents(bytes, { isClient, maxFrameBytes }) {
  const events = [];
  let at = 0;
  let message = null;
  const closed = (code, reason) => [...events, ['close', code, reason]];
  while (bytes.length - at >= 2) {
    const fin = bytes[at] >= 0x80;
    const opcode = bytes[at] % 16;
    const masked = bytes[at + 1] >= 0x80;
    let length = bytes[at + 1] % 128;
    let bodyAt = at + 2;
    if (bytes[at] % 128 >= 16) return closed(1002, 'protocol');
    if (masked === isClient) return closed(1002, isClient ? 'unexpected-mask' : 'mask-required');
    if (length >= 126) {
      const digits = length === 126 ? 2 : 8;
      if (bytes.length < bodyAt + digits) return events;
      length = Number(BigInt(`0x${bytes.toString('hex', bodyAt, bodyAt + digits)}`));
      bodyAt += digits;
    }
    if (length > maxFrameBytes) return closed(1009, 'too-big');
    const maskKey = masked ? bytes.subarray(bodyAt, bodyAt + 4) : [0, 0, 0, 0];
    if (masked) bodyAt += 4;
    if (bytes.length < bodyAt + length) return events;
    const body = Buffer.from(bytes.subarray(bodyAt, bodyAt + length).map((byte, i) => byte ^ maskKey[i % 4]));
    at = bodyAt + length;

    if (opcode >= 8) {
      if (!fin || length > 125) return closed(1002, 'control');
      if (opcode === CLOSE) return length < 2 ? closed(1000, '') : closed(body.readUInt16BE(0), body.toString('utf8', 2));
      if (opcode > PONG) return closed(1002, 'opcode');
      events.push([opcode === PING ? 'ping' : 'pong', body.toString('hex')]);
      continue;
    }
    if (opcode > BINARY) return closed(1002, 'opcode');
    if (opcode === CONTINUATION && !message) return closed(1002, 'continuation');
    if (opcode !== CONTINUATION && message) return closed(1002, 'interleaved');
    if (!message) message = { opcode, body };
    else message.body = Buffer.concat([message.body, body]);
    if (message.body.length > maxFrameBytes) return closed(1009, 'too-big');
    if (fin) {
      const isBinary = message.opcode === BINARY;
      events.push(['message', message.body.toString(isBinary ? 'hex' : 'utf8'), isBinary]);
      message = null;
    }
  }
  return events;
}

function randomBytes(random, length) {
  return Buffer.from(Array.from({ length }, () => random(256)));
}

function randomFrames(random, { isClient, maxFrameBytes }) {
  const frames = [];
  let isInMessage = false;
  const count = 1 + random(12);
  for (let i = 0; i < count; i += 1) {
    const isControl = random(4) === 0;
    const longest = isControl ? 126 : [8, 130, maxFrameBytes + 1][random(3)];
    const payload = randomBytes(random, random(longest));
    const fits = [7, 16, 64].filter((form) => form >= shortestForm(payload.length));
    const options = {
      opcode: isControl ? [PING, PONG][random(2)] : isInMessage ? CONTINUATION : [TEXT, BINARY][random(2)],
      fin: isControl || random(2) === 0,
      maskKey: isClient ? null : randomBytes(random, 4),
      form: fits[random(fits.length)],
    };
    if (random(12) === 0) {
      Object.assign(options, [
        { rsv: 16 << random(3) },
        { maskKey: isClient ? randomBytes(random, 4) : null },
        { opcode: random(16) },
        { opcode: isInMessage ? TEXT : CONTINUATION },
        { fin: false },
        { opcode: CLOSE, fin: true },
        { form: 16, saysLength: maxFrameBytes + 1 + random(2) },
        { form: 64, saysLength: maxFrameBytes + random(2 ** 40) },
      ][random(8)]);
    }
    if (options.opcode < 8) isInMessage = !options.fin;
    frames.push(frame(payload, options));
  }
  return Buffer.concat(frames);
}

function countingCopiedBytes(work) {
  const { concat } = Buffer;
  const { copy } = Buffer.prototype;
  let copied = 0;
  Buffer.concat = (list, total) => {
    const joined = concat(list, total);
    copied += joined.length;
    return joined;
  };
  Buffer.prototype.copy = function countedCopy(...args) {
    const moved = copy.apply(this, args);
    copied += moved;
    return moved;
  };
  try {
    work();
  } finally {
    Buffer.concat = concat;
    Buffer.prototype.copy = copy;
  }
  return copied;
}

function deliver(socket, bytes, chunkBytes) {
  for (let at = 0; at < bytes.length; at += chunkBytes) {
    socket.emit('data', Buffer.from(bytes.subarray(at, at + chunkBytes)));
  }
}

describe('WebSocket frames arriving in pieces', () => {
  it('reads random good and bad frames, cut anywhere, exactly as a simple reader does after every chunk', () => {
    const closes = new Set();
    let messages = 0;
    for (let seed = 1; seed <= 800; seed += 1) {
      const random = seededRandom(seed);
      const limits = { isClient: random(2) === 0, maxFrameBytes: 300 };
      const bytes = randomFrames(random, limits);
      const { socket, events } = open(limits);
      const longestChunk = [1, 3, 20, 400, bytes.length][random(5)];
      for (let at = 0; at < bytes.length;) {
        const end = Math.min(bytes.length, at + 1 + random(longestChunk));
        socket.emit('data', Buffer.from(bytes.subarray(at, end)));
        at = end;
        assert.deepEqual(events, referenceEvents(bytes.subarray(0, at), limits), `seed ${seed}, ${at} of ${bytes.length} bytes in`);
      }
      for (const [kind, , reason] of events) {
        if (kind === 'message') messages += 1;
        if (kind === 'close') closes.add(reason);
      }
      const pings = events.filter(([kind]) => kind === 'ping').length;
      const wasClosed = events.some(([kind]) => kind === 'close');
      assert.equal(socket.written.length, pings + (wasClosed ? 1 : 0), `seed ${seed} answers each ping once and closes once`);
    }
    assert.ok(messages > 300);
    for (const reason of ['protocol', 'mask-required', 'unexpected-mask', 'too-big', 'control', 'opcode', 'continuation', 'interleaved']) {
      assert.ok(closes.has(reason), `no run closed with ${reason}`);
    }
  });

  it('reads a frame split in two at every byte, whichever way its length is written', () => {
    for (const length of [0, 1, 2, 3, 4, 5, 125, 126, 200, 65535, 65536, 65539]) {
      const text = 'kitten '.repeat(Math.ceil(length / 7)).slice(0, length);
      const bytes = frame(Buffer.from(text));
      for (let cut = 1; cut < bytes.length; cut += cut > 32 && cut < bytes.length - 32 && length > 1000 ? 997 : 1) {
        const { socket, events } = open();
        socket.emit('data', Buffer.from(bytes.subarray(0, cut)));
        assert.equal(events.length, 0, `${length} bytes cut at ${cut} said something early`);
        socket.emit('data', Buffer.from(bytes.subarray(cut)));
        assert.equal(events.length, 1);
        assert.ok(events[0][1] === text, `${length} bytes cut at ${cut} came out different`);
      }
    }
  });

  it('refuses a frame over the limit on the byte that says so, before its mask or body', () => {
    for (const [form, headerBytes] of [[16, 4], [64, 10]]) {
      const { socket, ws, events } = open({ maxFrameBytes: 1000 });
      const bytes = frame(Buffer.alloc(0), { form, saysLength: 1001 });
      deliver(socket, bytes.subarray(0, headerBytes - 1), 1);
      assert.equal(ws.closed, false);
      deliver(socket, bytes.subarray(headerBytes - 1, headerBytes), 1);
      assert.deepEqual(events, [['close', 1009, 'too-big']]);
    }
  });

  it('reads many small frames from one chunk, and the big one that starts at its end', () => {
    const { socket, events } = open();
    const small = Array.from({ length: 2000 }, (_, i) => `note ${i}`);
    const big = 'x'.repeat(200_000);
    const bytes = Buffer.concat([...small, big].map((text) => frame(Buffer.from(text))));
    const cut = bytes.length - 150_000;
    socket.emit('data', bytes.subarray(0, cut));
    assert.deepEqual(events.map(([, text]) => text), small);
    socket.emit('data', bytes.subarray(cut));
    assert.equal(events.length, small.length + 1);
    assert.ok(events.at(-1)[1] === big);
  });

  it('reads what came with the handshake before anything else', async () => {
    const socket = new FakeSocket();
    const bytes = frame(Buffer.from('early'));
    const ws = new WebSocketConnection(socket, { isClient: false, initialBuffer: bytes.subarray(0, 8) });
    const got = new Promise((resolve) => ws.on('message', resolve));
    await Promise.resolve();
    socket.emit('data', bytes.subarray(8));
    assert.equal(await got, 'early');
  });

  it('copies a big frame a few times over, not once for every chunk it came in', () => {
    const bytes = frame(Buffer.alloc(1024 * 1024, 'a'));
    for (const chunkBytes of [64 * 1024, 16 * 1024, 1024]) {
      const { socket, events } = open();
      const copied = countingCopiedBytes(() => deliver(socket, bytes, chunkBytes));
      assert.equal(events[0][1].length, 1024 * 1024);
      const times = copied / bytes.length;
      assert.ok(times >= 1, 'the count missed the copies');
      assert.ok(times < 8, `a frame in ${chunkBytes} byte chunks was copied ${times.toFixed(1)} times over`);
    }
  });

  it('stays cheap and small when a peer sends one byte at a time', () => {
    const bytes = frame(Buffer.alloc(64 * 1024, 'a'));
    const { socket, ws, events } = open();
    let mostPieces = 0;
    const copied = countingCopiedBytes(() => {
      for (const byte of bytes) {
        socket.emit('data', Buffer.from([byte]));
        mostPieces = Math.max(mostPieces, ws.arrived.length);
      }
    });
    assert.equal(events[0][1].length, 64 * 1024);
    assert.ok(copied / bytes.length < 20, `the frame was copied ${(copied / bytes.length).toFixed(1)} times over`);
    assert.ok(mostPieces < 40, `${mostPieces} pieces were held at once`);
  });

  it('holds few pieces of a message sent as thousands of tiny or empty fragments', () => {
    const { socket, ws, events } = open();
    socket.emit('data', frame(Buffer.from('a'), { fin: false }));
    for (let i = 0; i < 20_000; i += 1) {
      socket.emit('data', frame(Buffer.from(i % 2 ? 'b' : ''), { opcode: CONTINUATION, fin: false }));
      assert.ok(ws.fragments.length < 40, `${ws.fragments.length} fragments were held at once`);
    }
    socket.emit('data', frame(Buffer.from('c'), { opcode: CONTINUATION }));
    assert.equal(events[0][1], `a${'b'.repeat(10_000)}c`);
  });
});

describe('The hub\'s heartbeat while a snapshot arrives over a slow link', () => {
  const snapshotFrame = frame(Buffer.from(JSON.stringify({ type: 'snapshot_sync', snapshot: { syncedAt: 7, note: 'x'.repeat(90_000) } })));

  function attachMac(t) {
    t.mock.timers.enable({ apis: ['setInterval', 'Date'], now: 1_000_000 });
    const dir = makeTempDir();
    const state = new HubState({ stateDir: dir, bridgeToken: 'bridge' });
    const bridge = new MacBridge({ state });
    const { socket, ws } = open();
    bridge.attach(ws);
    t.after(() => {
      bridge.stop();
      fs.rmSync(dir, { recursive: true, force: true });
    });
    return { bridge, state, socket };
  }

  it('keeps the Mac while bytes still come, however long one frame takes', (t) => {
    const { bridge, state, socket } = attachMac(t);
    const bytesPerSecond = Math.ceil(snapshotFrame.length / 90);
    for (let second = 0; second < 90; second += 1) {
      socket.emit('data', snapshotFrame.subarray(second * bytesPerSecond, (second + 1) * bytesPerSecond));
      t.mock.timers.tick(1000);
      assert.equal(socket.destroyed, false, `the Mac was cut off ${second + 1} s into its frame`);
    }
    assert.equal(state.snapshot.syncedAt, 7);
    assert.equal(bridge.macAwake, true);
  });

  it('still lets go of a Mac that goes silent partway through a frame', (t) => {
    const { bridge, socket } = attachMac(t);
    socket.emit('data', snapshotFrame.subarray(0, 40_000));
    t.mock.timers.tick(20_000);
    assert.equal(bridge.macAwake, true);
    t.mock.timers.tick(10_000);
    assert.equal(socket.destroyed, true);
    assert.equal(bridge.macAwake, false);
  });
});
