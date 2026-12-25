import assert from 'node:assert/strict';
import http from 'node:http';
import { Writable } from 'node:stream';
import { describe, it } from 'node:test';
import zlib from 'node:zlib';
import { PhoneStream } from '../src/phone-stream.mjs';
import { createHubServer } from '../src/server.mjs';
import { sha256Hex } from '../src/state.mjs';
import { connectFakeMacBridge, makeTempDir } from './helpers.mjs';

const phoneToken = 'phone-packing-token';
const bridgeToken = 'bridge-packing-token';
const alphaId = '/Users/example/kittens/alpha';
const threadKey = 't:th-packing@threads';
const words = 'Plum jam, seven jars, labelled for the winter market';
const gzipHeaderBytes = 10;
const flushMark = Buffer.from([0x00, 0x00, 0xff, 0xff]);
const upToHere = { finishFlush: zlib.constants.Z_SYNC_FLUSH };

function howOften(text) {
  return text.split(words).length - 1;
}

function piecesOf(packed) {
  const pieces = [];
  let from = gzipHeaderBytes;
  for (;;) {
    const mark = packed.indexOf(flushMark, from);
    if (mark < 0) return pieces;
    const bytes = packed.subarray(from, mark + flushMark.length);
    pieces.push({ bytes, text: zlib.inflateRawSync(bytes, upToHere).toString('utf8') });
    from = mark + flushMark.length;
  }
}

function unchunked(sent) {
  const chunks = [];
  for (let from = 0; from < sent.length;) {
    const start = sent.indexOf('\r\n', from) + 2;
    const end = start + Number.parseInt(sent.subarray(from, start).toString(), 16);
    chunks.push(sent.subarray(start, end));
    from = end + 2;
  }
  return Buffer.concat(chunks);
}

function openStream(port, key, encoding = 'gzip') {
  return new Promise((resolve, reject) => {
    const req = http.get({
      host: '127.0.0.1',
      port,
      path: `/events?key=${encodeURIComponent(key)}&page=p1`,
      headers: { Authorization: `Bearer ${phoneToken}`, 'Accept-Encoding': encoding },
    }, (res) => {
      let received = Buffer.alloc(0);
      const waiting = new Set();
      let isOver = false;
      const look = () => { for (const check of [...waiting]) check(); };
      res.on('data', (chunk) => {
        received = Buffer.concat([received, chunk]);
        look();
      });
      res.on('end', () => {
        isOver = true;
        look();
      });
      res.on('error', () => {});
      const read = () => {
        if (encoding !== 'gzip') return received.toString('utf8');
        return received.length > gzipHeaderBytes ? zlib.gunzipSync(received, upToHere).toString('utf8') : '';
      };
      const when = (isReady) => new Promise((done) => {
        const check = () => {
          if (!isReady()) return;
          waiting.delete(check);
          done();
        };
        waiting.add(check);
        check();
      });
      const views = () => read().split('\n\n').slice(0, -1)
        .filter((event) => event.startsWith('data: '))
        .map((event) => JSON.parse(event.slice('data: '.length)));
      resolve({
        headers: res.headers,
        packed: () => received,
        read,
        views,
        untilRead: (text, times = 1) => when(() => read().split(text).length - 1 >= times),
        untilViews: (count) => when(() => views().length >= count),
        untilOver: () => when(() => isOver),
        close: () => req.destroy(),
      });
    });
    req.on('error', reject);
  });
}

function snapshot(messages, { title = `Alpha: ${words}` } = {}) {
  const thread = { id: 'th-packing', title, ownerId: alphaId, machine: 'mac', hasYou: true, updatedAt: 1_765_000_000_000 };
  return {
    macEnvironmentId: 'env-mac',
    kittens: [{ id: alphaId, name: 'Alpha', role: 'Kitchen helper', folder: alphaId, project: alphaId, planned: false, color: '#7c5cff', runsOn: 'mac' }],
    listed: { [thread.id]: { ...thread, status: 'completed' } },
    threads: { [thread.id]: { ...thread, messages } },
    waiting: { approvals: [], questions: [], reports: [], ideas: [] },
  };
}

function said(id, speaker, text) {
  return { id, kind: speaker === 'you' ? 'ask' : 'reply', speaker, text, at: 1_765_000_000_000 };
}

const conversation = [
  said('m1', 'you', words),
  said('m2', `kitten:${alphaId}`, `You wrote: ${words}`),
  said('m3', 'you', words),
];

async function withHub(options, use) {
  const hub = createHubServer({ host: '127.0.0.1', port: 0, stateDir: makeTempDir(), bridgeToken, autoConnectT3: false, ...options });
  hub.state.syncAuth({ pairedHashes: [sha256Hex(phoneToken)] });
  const { port } = await hub.start();
  try {
    await use(hub, port);
  } finally {
    await hub.stop();
  }
}

function assertEachOnItsOwn(stream, expected) {
  const pieces = piecesOf(stream.packed());
  assert.equal(pieces.map((piece) => piece.text).join(''), stream.read(), 'every piece opens by itself, with nothing before it');
  assert.deepEqual(pieces.filter((piece) => howOften(piece.text) > 1).map((piece) => piece.text), [], 'no piece has the same words twice');
  assert.equal(pieces.filter((piece) => howOften(piece.text) === 1).length, expected);
}

describe('How the phone page\'s stream is packed', { timeout: 20_000 }, () => {
  it('packs each row and the thread\'s title on its own while the Mac is asleep', async () => {
    await withHub({}, async (hub, port) => {
      hub.state.syncSnapshot(snapshot(conversation));
      const stream = await openStream(port, threadKey);
      await stream.untilViews(1);
      const [view] = stream.views();
      assert.equal(view.title, `Alpha: ${words}`);
      assert.equal(howOften(JSON.stringify(view)), 4);
      assertEachOnItsOwn(stream, 4);
      stream.close();
    });
  });

  it('packs a thread\'s first words and the latest reply under them on their own in Threads', async () => {
    await withHub({}, async (hub, port) => {
      hub.state.syncSnapshot(snapshot(conversation.slice(0, 2)));
      const stream = await openStream(port, 'threads');
      await stream.untilViews(1);
      assert.equal(stream.views()[0].rows[0].reply.text, `You wrote: ${words}`);
      assertEachOnItsOwn(stream, 2);
      stream.close();
    });
  });

  it('packs a kitten\'s message to the same bytes whatever is around it', async () => {
    await withHub({}, async (hub, port) => {
      const packedReply = async (yours) => {
        hub.state.syncSnapshot(snapshot([said('m1', 'you', yours), conversation[1]], { title: yours }));
        const stream = await openStream(port, threadKey);
        await stream.untilViews(1);
        const piece = piecesOf(stream.packed()).find((each) => each.text.includes('You wrote: '));
        stream.close();
        return piece.bytes.toString('hex');
      };
      assert.equal(await packedReply(words), await packedReply('Nothing alike'));
    });
  });

  it('packs what comes later apart from what was already sent, pings included', async () => {
    await withHub({ ssePingMs: 20 }, async (hub, port) => {
      hub.state.syncSnapshot(snapshot(conversation));
      const stream = await openStream(port, threadKey);
      await stream.untilViews(1);
      hub.state.syncSnapshot(snapshot([...conversation, said('m4', `kitten:${alphaId}`, `Again: ${words}`)]));
      hub.bridge.emit('snapshotSync');
      await stream.untilViews(2);
      await stream.untilRead(': ping\n\n', 2);
      const later = stream.views()[1];
      assert.deepEqual(later.rows.filter((row) => row.kind === 'same').map((row) => row.id), ['m1', 'm2', 'm3']);
      assert.equal(later.rows.at(-1).text, `Again: ${words}`);
      assertEachOnItsOwn(stream, 6);
      const unchanged = piecesOf(stream.packed()).map((piece) => piece.text.split('"kind":"same"').length - 1).filter((count) => count > 0);
      assert.deepEqual(unchanged, [1, 2], 'unchanged rows next to each other go together');
      const pings = piecesOf(stream.packed()).filter((piece) => piece.text.includes('ping'));
      assert.ok(pings.length >= 2);
      assert.deepEqual([...new Set(pings.map((piece) => piece.text))], [': ping\n\n']);
      stream.close();
    });
  });

  it('packs what an awake Mac sends the same way, and passes on every word of it', async () => {
    const fromTheMac = {
      box: { label: `Replies in ${words}`, placeholder: 'Reply…', ready: true, files: false },
      cantReachT3: false,
      key: threadKey,
      places: [{ key: 'activity', title: 'Activity' }],
      rows: [
        { id: 'm1', kind: 'same' },
        { id: 'm2', kind: 'same' },
        { id: 'm3', kind: 'message', mine: true, name: 'You', text: words },
        { id: 'card', kind: 'report', name: 'Alpha', text: words, title: words, answer: words, context: words, working: words, reply: { name: 'Alpha', text: words } },
        { id: 'm5', kind: 'same' },
        { kind: 'note', text: 'Curly “quotes”, a slash /, a tab \t and a 🐈' },
      ],
      subtitle: words,
      title: words,
      usage: { line: words },
    };
    await withHub({}, async (hub, port) => {
      const mac = await connectFakeMacBridge(port, bridgeToken, {
        onSseOpen: (msg, ws) => ws.sendJson({ type: 'sse_event', id: msg.id, data: JSON.stringify(fromTheMac) }),
      });
      try {
        const stream = await openStream(port, threadKey);
        await stream.untilViews(1);
        assert.deepEqual(stream.views(), [fromTheMac]);
        assertEachOnItsOwn(stream, 11);
        stream.close();
      } finally {
        mac.ws.close();
      }
    });
  });

  it('sends the same views to a browser that takes nothing packed', async () => {
    await withHub({}, async (hub, port) => {
      hub.state.syncSnapshot(snapshot(conversation));
      const packed = await openStream(port, threadKey);
      await packed.untilViews(1);
      const plain = await openStream(port, threadKey, 'identity');
      await plain.untilViews(1);
      assert.equal(plain.headers['content-encoding'], undefined);
      assert.deepEqual(plain.views(), packed.views());
      plain.close();
    });
  });

  it('sends each view and each ping in one write, and passes on what it can\'t read as it came', async () => {
    const writes = [];
    let landed = () => {};
    const socket = new Writable({
      writev(chunks, done) {
        writes.push(Buffer.concat(chunks.map(({ chunk }) => Buffer.from(chunk))));
        done();
        landed();
      },
      write(chunk, _, done) {
        writes.push(Buffer.from(chunk));
        done();
        landed();
      },
    });
    const res = new http.ServerResponse(Object.assign(new http.IncomingMessage(null), { httpVersionMajor: 1, httpVersionMinor: 1 }));
    res.assignSocket(socket);
    res.writeHead(200);
    const once = (act) => new Promise((resolve) => {
      landed = resolve;
      act();
    });
    await once(() => res.flushHeaders());
    writes.length = 0;
    const stream = new PhoneStream(res, { gzip: true });
    const view = { key: 'home', title: 'Home', rows: Array.from({ length: 200 }, (_, index) => ({ kind: 'message', id: `m${index}`, name: 'Alpha', text: `${index}: ${words}` })) };
    await once(() => stream.sendView(view));
    await once(() => stream.sendView({ ...view, title: 'Again' }));
    await once(() => stream.sendViewJson('not a view'));
    await once(() => stream.ping());
    await new Promise(setImmediate);
    const all = unchunked(Buffer.concat(writes));
    assert.equal(zlib.gunzipSync(all, upToHere).toString('utf8'), `data: ${JSON.stringify(view)}\n\ndata: ${JSON.stringify({ ...view, title: 'Again' })}\n\ndata: not a view\n\n: ping\n\n`);
    assert.deepEqual([writes.length, piecesOf(all).length], [4, 204 + 204 + 1 + 1]);
    stream.end();
  });

  it('ends a stream its page has replaced cleanly, with everything it was sent', async () => {
    await withHub({}, async (hub, port) => {
      hub.state.syncSnapshot(snapshot(conversation));
      const old = await openStream(port, threadKey);
      await old.untilViews(1);
      const next = await openStream(port, 'home');
      await old.untilOver();
      assert.equal(zlib.gunzipSync(old.packed()).toString('utf8'), old.read());
      assert.equal(old.views().length, 1);
      next.close();
    });
  });
});
