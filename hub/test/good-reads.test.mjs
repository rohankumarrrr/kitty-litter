import assert from 'node:assert/strict';
import { afterEach, describe, it } from 'node:test';
import { isDeepStrictEqual } from 'node:util';
import { answerIdOf, markOf, ThreadRequests, wholenessOf } from '../src/answers.mjs';
import { extractRequestsFromReply } from '../src/requests.mjs';
import { saysWhatItWouldDo, T3Client } from '../src/t3.mjs';
import { startStandby } from './standby.mjs';

const THREAD = 'th-1';
const LATER = '2099-01-01T00:00:00.000Z';
const block = (request) => `\`\`\`shades-request\n${JSON.stringify(request)}\n\`\`\``;
const ASK = { ask: 'Merge the tidy-up', why: 'Its tests pass.' };
const CHOICE = { choose: 'When should it go out?', options: [{ label: 'Tonight', does: 'Ship it tonight.' }, { label: 'Monday', does: 'Wait for Monday.' }], why: 'Both work.' };
const IDEA = { idea: 'Sort by date', why: 'Faster to find.', size: 'small' };
const CHANGE = { file: '~/kittens/alpha/.claude/settings.json', replace: '{"a": 1}', with: '{"a": 2}', why: 'It needs it.' };

const LONG = { ...IDEA, idea: 'Sort the letters by the date they came and then by who wrote them. '.repeat(6).trim() };
const [{ idea: LONG_AS_SHOWN }] = extractRequestsFromReply(block(LONG));

const CARDS = [
  { what: 'a request', request: ASK, words: ['ask', ASK.ask], onMac: { ask: { ...ASK, readFromWords: false } }, press: { act: 'ask', value: 'accept' } },
  { what: 'a choice', request: CHOICE, words: ['choose', CHOICE.choose], onMac: { choice: CHOICE }, press: { act: 'choose', value: '0' } },
  { what: 'an idea', request: IDEA, words: ['idea', IDEA.idea], onMac: { idea: IDEA }, press: { act: 'idea', value: 'do' } },
  { what: 'a long idea', request: LONG, words: ['idea', LONG_AS_SHOWN.idea], onMac: { idea: LONG_AS_SHOWN }, press: { act: 'idea', value: 'do' } },
];
const ONLY_IGNORED = [
  { what: 'a settings request', request: CHANGE, words: ['change', CHANGE.file, CHANGE.replace, CHANGE.with], onMac: { change: CHANGE }, press: { act: 'ask', value: 'accept' } },
  { what: 'a request asked in plain words', says: 'Can I merge the tidy-up?', words: ['read', ASK.ask], onMac: { ask: { ask: ASK.ask, readFromWords: true } }, press: { act: 'ask', value: 'accept' } },
];

const requestIn = ({ words: [kind, ...words] }) => answerIdOf('run-2', markOf({ threadId: THREAD, kind, words }));

async function aNightWith(kind, isFromTheMac) {
  const { request, says, onMac } = kind;
  const night = await startStandby();
  const thread = night.thread(THREAD, 'Alpha: Tidy up');
  night.t3.messageTakers.set(THREAD, (message) => {
    thread.start(`run-${thread.runs.length + 1}`, message.text);
    thread.runs.at(-1).userMessageId = message.messageId;
    thread.items.at(-1).messageId = message.messageId;
    thread.save();
  });
  const turn = (asked, ...said) => {
    thread.start(`run-${thread.runs.length + 1}`, asked);
    for (const one of said) thread.say(one);
    thread.end();
  };
  turn('Hello', 'Hello to you.');
  turn('Go on', 'Looking.', says || `It's ready.\n\n${block(request)}`);
  if (isFromTheMac) turn('And the weather?', 'It looks dry.');
  const card = { id: 'card-1', request: requestIn(kind), threadID: THREAD, threadTitle: 'Tidy up', kind: 'decision', text: says || 'words', at: 1, machine: 'server', shown: 'as-the-mac-showed-it', ...onMac };
  const listed = { [THREAD]: { machine: 'server', title: 'Alpha: Tidy up', isWorking: false, lastRunID: thread.shell.latestRunId } };
  await night.startHub();
  await night.sleep(await night.wake(), night.snapshot(isFromTheMac ? { listed, waiting: onMac.idea ? { ideas: [card] } : { reports: [card] } } : {}));
  await night.hub.t3.getWholeThread(THREAD);
  return night;
}

const without = (list, one) => { list.splice(list.indexOf(one), 1); };
const put = (one, key, value) => { if (value === undefined) delete one[key]; else one[key] = value; };
const NOTHING = [['left out', undefined], ['null', null], ['an object', {}]];

function spoiltPartByPart(good) {
  const lists = ['thread', 'runs', 'messages', 'turnItems'].flatMap((list) => [...NOTHING, ['empty', []], ['words', 'words']].map(([how, value]) => [`${list} ${how}`, ({ read }) => put(read, list, value)]));
  const parts = ['runs', 'messages', 'turnItems'].flatMap((list) => good[list].flatMap((one, index) => [
    [`${list} without ${one.id}`, ({ read }) => without(read[list], read[list][index])],
    ...Object.keys(one).flatMap((key) => NOTHING.map(([how, value]) => [`${list} ${one.id} ${key} ${how}`, ({ read }) => put(read[list][index], key, value)])),
  ]));
  return [...lists, ...parts];
}

const FROM_THE_LIST = ['latestRunId', 'activeRunId'].flatMap((key) => [...NOTHING, ['a run it lacks', 'run-9']].map(([how, value]) => [`listed ${key} ${how}`, ({ listed }) => put(listed, key, value)]));

function add(read, { run, text, type = 'assistant_message', messageId = `m-added-${read.turnItems.length}`, ...extra }) {
  const nextOrdinal = read.turnItems.reduce((max, item) => (Number.isInteger(item.ordinal) ? Math.max(max, item.ordinal) : max), -1) + 1;
  read.turnItems.push({ id: `added-${read.turnItems.length}`, ordinal: nextOrdinal, type, messageId, runId: run, parentItemId: null, streaming: false, startedAt: LATER, updatedAt: LATER, text, ...extra });
  read.messages.push({ id: messageId, runId: run, role: type === 'user_message' ? 'user' : 'assistant', text });
}

function withALaterRun({ status = 'completed', asked = 'Go on', idleCompaction = false, ...changes }, ...said) {
  return ({ read, listed }) => {
    read.runs.push({ id: 'later', ordinal: read.runs.length + 1, status, userMessageId: 'm-later', completedAt: LATER, ...changes });
    add(read, { run: 'later', type: 'user_message', messageId: 'm-later', text: asked, ...(idleCompaction ? { idleCompaction: true } : {}) });
    for (const text of said) add(read, { run: 'later', text });
    listed.latestRunId = 'later';
  };
}

function withoutRun(read, run) {
  for (const list of ['messages', 'turnItems']) read[list] = read[list].filter(({ runId }) => runId !== run);
  read.runs = read.runs.filter(({ id }) => id !== run);
}

function spoiltByWhatCameLater({ request }) {
  const [asked] = Object.values(request);
  const again = block(request);
  const otherwise = block({ ...request, why: 'Something else.' });
  const back = block({ withdraw: asked });
  const roughly = block({ withdraw: request.idea ? `“${asked.toUpperCase()}”!` : ` ${asked.replaceAll(' ', '  ')} ` });
  const inTheSameRun = (item) => ({ read }) => add(read, { run: 'run-2', ...item });
  return [
    ...[['asks again', again], ['asks again for another reason', otherwise], ['takes it back', back], ['takes it back in rough words', roughly]].flatMap(([what, text]) => [
      ...['completed', 'interrupted', 'failed', 'cancelled', 'running', 'something new'].map((status) => [`a later run ${what}, ${status}`, withALaterRun({ status }, text)]),
      [`a later run ${what}, then goes on`, withALaterRun({}, text, 'All done.')],
      [`a later run ${what}, still being written`, ({ read, listed }) => { withALaterRun({}, text)({ read, listed }); read.turnItems.at(-1).streaming = true; }],
      [`a later run ${what}, not among its rows`, ({ read, listed }) => { withALaterRun({}, 'All done.', text)({ read, listed }); read.turnItems.pop(); }],
      [`the same run ${what}`, inTheSameRun({ text })],
      [`no run ${what}`, inTheSameRun({ run: null, text })],
      [`an unknown run ${what}`, inTheSameRun({ run: 'run-9', text })],
    ]),
    ...['preparing', 'queued', 'starting', 'running', 'waiting', 'something new'].map((status) => [`a later run is ${status}`, withALaterRun({ status })]),
    ['a later run ends without a word', withALaterRun({})],
    ['a later run has the same number', withALaterRun({ ordinal: 2 }, 'All done.')],
    ['a later run is not in the read yet', ({ listed }) => { listed.latestRunId = 'later'; }],
    ['a run is going that is not in the read yet', ({ listed }) => { listed.activeRunId = 'later'; }],
    ['the read is from before the last run', ({ read }) => withoutRun(read, read.runs.at(-1).id)],
    ['the read is from before it was asked', ({ read }) => ['run-2', 'run-3'].forEach((run) => withoutRun(read, run))],
    ['the same run says more', inTheSameRun({ text: 'All done.' })],
    ['duplicate message IDs', ({ read }) => { read.messages.push({ ...read.messages[0] }); }],
    ['duplicate turnItem IDs', ({ read }) => { read.turnItems.push({ ...read.turnItems[0], ordinal: 999 }); }],
    ['reordered turnItems', ({ read }) => { const [first, second] = [read.turnItems[0], read.turnItems[1]]; read.turnItems[0] = second; read.turnItems[1] = first; }],
    ['equal-startedAt tie with earlier updatedAt last', ({ read }) => {
      const reply = read.turnItems.findLast((item) => item.runId === 'run-2' && item.type === 'assistant_message');
      const earlier = read.turnItems.find((item) => item.runId === 'run-2' && item.type === 'assistant_message' && item !== reply);
      earlier.startedAt = reply.startedAt;
      earlier.updatedAt = LATER;
    }],
    ['earlier assistant item still streaming in asking run', ({ read }) => {
      const reply = read.turnItems.find((item) => item.runId === 'run-2' && item.type === 'assistant_message');
      reply.streaming = true;
    }],
    ['whitespace-only assistant item still streaming in asking run', ({ read }) => {
      const nextOrdinal = read.turnItems.at(-1).ordinal + 1;
      read.turnItems.push({ id: 'ws-stream', ordinal: nextOrdinal, type: 'assistant_message', messageId: 'm-ws', runId: 'run-2', parentItemId: null, streaming: true, startedAt: LATER, updatedAt: LATER, text: '   ' });
    }],
    ['later completed run has an earlier streaming item', ({ read, listed }) => {
      withALaterRun({}, 'First.', 'Second.')({ read, listed });
      read.turnItems[read.turnItems.length - 2].streaming = true;
    }],
    ['wrong threadId on a run', ({ read }) => { read.runs[0].threadId = 'th-other'; }],
    ['wrong threadId on a message', ({ read }) => { read.messages[0].threadId = 'th-other'; }],
    ['wrong threadId on a turnItem', ({ read }) => { read.turnItems[0].threadId = 'th-other'; }],
    ['assistant withdrawal paired with thinking turnItem', ({ read, listed }) => {
      withALaterRun({}, 'All done.')({ read, listed });
      const nextOrdinal = read.turnItems.at(-1).ordinal + 1;
      read.turnItems.push({ id: 'thinking-withdraw', ordinal: nextOrdinal, type: 'assistant_message', messageId: 'm-think-w', runId: 'later', parentItemId: null, streaming: false, startedAt: LATER, updatedAt: LATER, text: back });
      read.messages.push({ id: 'm-think-w', runId: 'later', role: 'assistant', text: back });
    }],
    ['assistant withdrawal paired with child turnItem', ({ read, listed }) => {
      withALaterRun({}, 'All done.')({ read, listed });
      const nextOrdinal = read.turnItems.at(-1).ordinal + 1;
      read.turnItems.push({ id: 'child-withdraw', ordinal: nextOrdinal, type: 'assistant_message', messageId: 'm-child-w', runId: 'later', parentItemId: 'parent-1', streaming: false, startedAt: LATER, updatedAt: LATER, text: back });
      read.messages.push({ id: 'm-child-w', runId: 'later', role: 'assistant', text: back });
    }],
    ['invalid message role', ({ read }) => { read.messages[0].role = 'tool'; }],
    ['message with textOmitted', ({ read }) => { read.messages[0].textOmitted = true; }],
    ['user_message turnItem with textOmitted', ({ read }) => { read.turnItems.find((item) => item.type === 'user_message').textOmitted = true; }],
    ['message with non-string text', ({ read }) => { read.messages[0].text = null; }],
    ['empty assistant message without turnItem in known run', ({ read }) => { read.messages.push({ id: 'm-empty-known', runId: 'run-2', role: 'assistant', text: '   ' }); }],
    ['empty assistant message without turnItem in unknown run', ({ read }) => { read.messages.push({ id: 'm-empty-unknown', runId: null, role: 'assistant', text: '' }); }],
    ['spoken assistant message with unknown runId and no turnItem', ({ read }) => { read.messages.push({ id: 'm-spoken-unknown', runId: 'run-99', role: 'assistant', text: 'No longer needed.' }); }],
    ['run with zero ordinal', ({ read }) => { read.runs[0].ordinal = 0; }],
    ['run with negative ordinal', ({ read }) => { read.runs[0].ordinal = -1; }],
    ['ordinal-less equal-timestamp replies in asking run', ({ read }) => {
      for (const item of read.turnItems) delete item.ordinal;
      for (const item of read.turnItems.filter((row) => row.runId === 'run-2' && row.type === 'assistant_message')) {
        item.startedAt = LATER;
        item.updatedAt = LATER;
      }
    }],
    ['ordinal-less equal-timestamp replies in later run', ({ read, listed }) => {
      withALaterRun({}, 'First.', 'Second.')({ read, listed });
      for (const item of read.turnItems) delete item.ordinal;
      for (const item of read.turnItems.filter((row) => row.runId === 'later' && row.type === 'assistant_message')) {
        item.startedAt = LATER;
        item.updatedAt = LATER;
      }
    }],
    ['rolled_back later run in doubt', ({ read, listed }) => {
      withALaterRun({ status: 'rolled_back' }, 'All done.')({ read, listed });
      read.messages = read.messages.filter(({ id }) => id !== 'm-later');
    }],
    ['dropped run whose runId appears in matching messages and turnItems', ({ read, listed }) => {
      withALaterRun({}, 'All done.')({ read, listed });
      read.runs.pop();
      listed.latestRunId = read.runs.at(-1).id;
    }],
    ['live shell activeRunId contradicting completed run', ({ read, listed }) => {
      listed.activeRunId = read.runs.at(-1).id;
    }],
    ...['preparing', 'queued', 'starting', 'running', 'waiting', 'something_new_working', '', null].map((status) => [
      `live shell non-idle status ${String(status)} with activeRunId null`,
      ({ listed }) => { listed.status = status; listed.activeRunId = null; },
    ]),
    ['gapped run ordinals with skipped run', ({ read, listed }) => {
      withALaterRun({ ordinal: read.runs.length + 2 }, 'All done.')({ read, listed });
    }],
    ['duplicate user_message messageId', ({ read }) => {
      const user = read.turnItems.find((item) => item.type === 'user_message');
      const nextOrdinal = read.turnItems.at(-1).ordinal + 1;
      read.turnItems.push({ ...user, id: 'u-doubled', ordinal: nextOrdinal });
    }],
    ['mismatched user_message text versus messages', ({ read }) => {
      const user = read.turnItems.find((item) => item.runId === 'run-2' && item.type === 'user_message');
      user.text = 'Changed user text';
    }],
    ['paired empty top-level assistant_message in both messages and turnItems', ({ read }) => {
      const nextOrdinal = read.turnItems.at(-1).ordinal + 1;
      read.turnItems.push({ id: 'a-empty-pair', ordinal: nextOrdinal, type: 'assistant_message', messageId: 'm-empty-pair', runId: 'run-2', parentItemId: null, streaming: false, startedAt: LATER, updatedAt: LATER, text: '' });
      read.messages.push({ id: 'm-empty-pair', runId: 'run-2', role: 'assistant', text: '' });
    }],
    ['message still marked streaming', ({ read }) => {
      read.messages[0].streaming = true;
    }],
    ['message with corrupt created-at timestamp', ({ read }) => {
      read.messages[0].createdAt = 'not-a-timestamp';
    }],
    ['run with corrupt started-at timestamp', ({ read }) => {
      read.runs[0].startedAt = 12345;
    }],
    ['run with corrupt completed-at timestamp', ({ read }) => {
      read.runs[0].completedAt = 'not-a-timestamp';
    }],
    ['live shell has pendingRuntimeRequest', ({ listed }) => {
      listed.pendingRuntimeRequest = { id: 'req-live', kind: 'command', blocking: true };
    }],
    ['user_message turnItem still marked streaming', ({ read }) => {
      const user = read.turnItems.find((item) => item.type === 'user_message');
      user.streaming = true;
    }],
    ['user_message turnItem with corrupt started-at timestamp', ({ read }) => {
      const user = read.turnItems.find((item) => item.type === 'user_message');
      user.startedAt = 'not-a-timestamp';
    }],
    ['non-assistant turnItem with corrupt updated-at timestamp', ({ read }) => {
      const nextOrdinal = read.turnItems.at(-1).ordinal + 1;
      read.turnItems.push({ id: 'w-corrupt', ordinal: nextOrdinal, type: 'command_execution', runId: 'run-2', status: 'completed', updatedAt: 'not-a-timestamp' });
    }],
    ['unbacked user message with null runId', ({ read }) => {
      read.messages.push({ id: 'u-stray', runId: null, role: 'user', text: 'Stray user words' });
    }],
    ['earlier-ordinal run still active', ({ read }) => {
      read.runs[0].status = 'running';
    }],
    ['empty top-level assistant_message turnItem without matching messages row', ({ read }) => {
      const nextOrdinal = read.turnItems.at(-1).ordinal + 1;
      read.turnItems.push({ id: 'a-empty-row', ordinal: nextOrdinal, type: 'assistant_message', messageId: 'm-empty-row', runId: 'run-2', parentItemId: null, streaming: false, startedAt: LATER, updatedAt: LATER, text: '' });
    }],
    ['assistant_message turnItem with null messageId', ({ read }) => {
      const reply = read.turnItems.find((item) => item.runId === 'run-2' && item.type === 'assistant_message');
      reply.messageId = null;
    }],
    ['corrupt updated-at timestamp', ({ read }) => {
      const reply = read.turnItems.findLast((item) => item.runId === 'run-2' && item.type === 'assistant_message');
      reply.updatedAt = 'not-a-timestamp';
    }],
    ['corrupt started-at timestamp', ({ read }) => {
      const reply = read.turnItems.findLast((item) => item.runId === 'run-2' && item.type === 'assistant_message');
      reply.startedAt = 'not-a-timestamp';
    }],
    ['numeric zero timestamp', ({ read }) => {
      const reply = read.turnItems.findLast((item) => item.runId === 'run-2' && item.type === 'assistant_message');
      reply.startedAt = 0;
    }],
    ['numeric year timestamp', ({ read }) => {
      const reply = read.turnItems.findLast((item) => item.runId === 'run-2' && item.type === 'assistant_message');
      reply.updatedAt = 2026;
    }],
    ['array timestamp', ({ read }) => {
      const reply = read.turnItems.findLast((item) => item.runId === 'run-2' && item.type === 'assistant_message');
      reply.startedAt = [LATER];
    }],
    ['doubled assistant_message turnItem sharing messageId with fresh id', ({ read }) => {
      const reply = read.turnItems.findLast((item) => item.runId === 'run-2' && item.type === 'assistant_message');
      const nextOrdinal = read.turnItems.at(-1).ordinal + 1;
      read.turnItems.push({ ...reply, id: 'a-doubled', ordinal: nextOrdinal });
    }],
  ];
}

const LEAVES_IT_BE = [
  ['nothing is wrong', () => {}],
  ['a later run was taken back', withALaterRun({ status: 'rolled_back' }, 'All done.')],
  ['a later run was stopped', withALaterRun({ status: 'interrupted' }, 'Looking.')],
  ['a later run made room', withALaterRun({ asked: '/compact' })],
  ['a later run ran idle compaction', withALaterRun({ asked: 'Compacting conversation', idleCompaction: true })],
];
const RESTS_ON_NONE_OF_IT = [
  /\brun-1\b/,
  / (startedAt|updatedAt|completedAt) /,
  /^turnItems without u-/,
  /^turnItems u-run-\d (text|createdBy|runId|parentItemId) /,
  /^messages m-run-\d (createdBy|runId|parentItemId) /,
  /^the same run asks again$/,
];

describe('An answer from your phone while the Mac sleeps', () => {
  let night;

  afterEach(async () => { await night.stop(); });

  const cardOn = async (kind) => {
    const phone = night.look('activity');
    return phone.until('the card', () => phone.rows.find((row) => row.kind === kind));
  };
  const readsAs = (t3, { read: spoilt, listed }) => {
    t3.readWholeThread = async (threadId) => {
      const read = await T3Client.prototype.readWholeThread.call(t3, threadId);
      t3.threads.set(threadId, listed);
      for (const part of Object.keys(read)) delete read[part];
      return Object.assign(read, spoilt);
    };
  };
  const sent = () => night.t3.rpcLog.filter((call) => call.payload?.type === 'message.dispatch').map((call) => call.payload.messageId);

  for (const kind of CARDS) {
    for (const isFromTheMac of [false, true]) {
      it(`goes to ${kind.what}${isFromTheMac ? ' your Mac showed' : ''} only after a read that proves it still stands`, async () => {
        night = await aNightWith(kind, isFromTheMac);
        const { t3 } = night.hub;
        const good = structuredClone({ read: await t3.getWholeThread(THREAD), listed: t3.threads.get(THREAD) });
        const card = await cardOn(kind.press.act);
        const press = () => night.press({ ...kind.press, id: card.id, shown: card.shown });
        const goesAfter = async ([what, spoil]) => {
          t3.threads.set(THREAD, good.listed);
          await t3.getWholeThread(THREAD);
          const now = structuredClone(good);
          spoil(now);
          readsAs(t3, now);
          night.t3.mishaps.splice(0, Infinity, 'refused', 'refused', 'refused');
          const [reads, before] = [t3.readsStarted, sent().length];
          const { status } = await press();
          delete t3.readWholeThread;
          assert.ok(t3.readsStarted > reads, `the thread wasn't read after the press: ${what}`);
          assert.ok([409, 503].includes(status), `${what}: ${status}`);
          return sent().length > before;
        };
        const talksOn = ['a later run says something else', withALaterRun({}, 'Looking.', 'All done.')];
        for (const way of [...LEAVES_IT_BE, ...(isFromTheMac ? [talksOn] : [])]) assert.ok(await goesAfter(way), `never sent: ${way[0]}`);

        const isStillGood = (what) => RESTS_ON_NONE_OF_IT.some((part) => part.test(what));
        const ways = [...spoiltPartByPart(good.read), ...FROM_THE_LIST, ...spoiltByWhatCameLater(kind)].filter(([, spoil]) => {
          const now = structuredClone(good);
          spoil(now);
          return !isDeepStrictEqual(now, good);
        });
        const went = [];
        for (const way of ways) if (await goesAfter(way) && !isStillGood(way[0])) went.push(way[0]);
        assert.deepEqual(went, [], 'an answer went out after a read that no longer proves the request');

        night.t3.mishaps.length = 0;
        t3.threads.set(THREAD, good.listed);
        await t3.getWholeThread(THREAD);
        assert.deepEqual([await press(), new Set(sent())], [{ status: 200, stood: undefined }, new Set([requestIn(kind)])]);
      });
    }
  }

  for (const kind of ONLY_IGNORED) {
    it(`never goes to ${kind.what}`, async () => {
      night = await aNightWith(kind, true);
      const { id, shown, choices } = await cardOn(kind.onMac.change ? 'change' : 'ask');
      assert.deepEqual(choices.map(({ value }) => value), ['ignore']);
      const reads = night.hub.t3.readsStarted;
      for (const value of ['accept', 'decline', 'reply', '0', 'do']) {
        for (const act of ['ask', 'choose', 'idea', 'approval']) assert.deepEqual(await night.press({ act, id, shown, value }), { status: 409, stood: undefined });
      }
      assert.deepEqual([sent(), night.hub.t3.readsStarted], [[], reads]);
    });
  }

  for (const provider of ['codex', 'antigravity', 'claudeAgent']) {
    it(`accepts real-T3 ${provider} projection shapes through ask, follow-up, active, interrupted, woken, and answered runs`, () => {
      const threadId = `th-${provider}`;
      const bell = { ask: 'Ring the small bell', why: 'To check the chime.', readFromWords: false };
      const card = { ask: bell };
      const mark = markOf({ threadId, kind: 'ask', words: [bell.ask] });
      const answerId = answerIdOf('run-1', mark);
      let ord = 0;
      let sec = 0;
      const at = () => {
        sec += 1;
        return new Date(Date.UTC(2026, 11, 1, 0, 0, sec)).toISOString();
      };
      const runs = [];
      const messages = [];
      const turnItems = [];
      const pushUser = (runId, messageId, text, extra = {}) => {
        const ts = at();
        turnItems.push({ id: `u-${ord}`, threadId, ordinal: ord, type: 'user_message', runId, messageId, parentItemId: null, createdBy: 'user', text, startedAt: ts, updatedAt: ts, ...extra });
        ord += 1;
        messages.push({ id: messageId, threadId, runId, role: 'user', text });
      };
      const pushAssistant = (runId, text) => {
        const ts = at();
        const messageId = `m-a-${ord}`;
        turnItems.push({ id: `a-${ord}`, threadId, ordinal: ord, type: 'assistant_message', runId, messageId, parentItemId: null, streaming: false, text, startedAt: ts, updatedAt: ts });
        ord += 1;
        messages.push({ id: messageId, threadId, runId, role: 'assistant', text });
      };
      const pushWork = (runId, type, extra = {}) => {
        const ts = at();
        turnItems.push({ id: `w-${ord}`, threadId, ordinal: ord, type, runId, parentItemId: null, status: 'completed', startedAt: ts, updatedAt: ts, ...extra });
        ord += 1;
      };
      const check = (listed, expectStillAsks) => {
        const projection = { thread: { id: threadId, title: 'Bell check', projectId: 'p-1' }, runs, messages, turnItems };
        const whole = wholenessOf(threadId, projection);
        assert.deepEqual([whole.isInFull, whole.runsInDoubt.size, whole.strays.length], [true, 0, 0]);
        const tr = new ThreadRequests(threadId, projection);
        assert.equal(tr.isUpToDateWith(listed, null), true);
        assert.equal(tr.stillAsks('run-1', card), expectStillAsks);
        return tr;
      };

      runs.push({ id: 'run-1', threadId, ordinal: 1, status: 'completed', userMessageId: 'm-u-1', completedAt: at() });
      pushUser('run-1', 'm-u-1', 'Check the bell.');
      pushWork('run-1', 'reasoning', { text: 'Thinking about the bell.' });
      if (provider === 'claudeAgent') {
        const ts1 = at();
        turnItems.push({ id: `turn-item:thinking:${ord}`, threadId, ordinal: ord, type: 'assistant_message', runId: 'run-1', messageId: `m-think-${ord}`, parentItemId: null, streaming: false, text: '   ', startedAt: ts1, updatedAt: ts1 });
        ord += 1;
        const ts2 = at();
        turnItems.push({ id: `turn-item:thinking:${ord}`, threadId, ordinal: ord, type: 'assistant_message', runId: 'run-1', messageId: `m-thinking-${ord}`, parentItemId: null, streaming: false, text: 'Thinking quietly.', startedAt: ts2, updatedAt: ts2 });
        messages.push({ id: `m-thinking-${ord}`, threadId, runId: 'run-1', role: 'assistant', text: 'Thinking quietly.' });
        ord += 1;
      }
      pushAssistant('run-1', 'Checking the bell.');
      const toolId = `w-${ord}`;
      pushWork('run-1', provider === 'codex' ? 'command_execution' : 'dynamic_tool', { input: 'echo chime' });
      if (provider === 'claudeAgent') {
        const ts3 = at();
        turnItems.push({ id: `turn-item:child:${ord}`, threadId, ordinal: ord, type: 'assistant_message', runId: 'run-1', messageId: `m-child-${ord}`, parentItemId: toolId, streaming: false, text: '', startedAt: ts3, updatedAt: ts3 });
        ord += 1;
        const ts4 = at();
        turnItems.push({ id: `turn-item:child:${ord}`, threadId, ordinal: ord, type: 'assistant_message', runId: 'run-1', messageId: `m-child-${ord}`, parentItemId: toolId, streaming: false, text: 'Subagent note.', startedAt: ts4, updatedAt: ts4 });
        ord += 1;
      }
      pushAssistant('run-1', 'Still checking.');
      pushAssistant('run-1', 'Almost ready.');
      pushAssistant('run-1', `Ready.\n\n${block({ ask: bell.ask, why: bell.why })}`);
      check({ latestRunId: 'run-1', activeRunId: null }, true);

      runs.push({ id: 'run-2', threadId, ordinal: 2, status: 'completed', userMessageId: 'm-u-2', completedAt: at() });
      pushUser('run-2', 'm-u-2', 'How is the weather?');
      pushAssistant('run-2', 'Clear and mild.');
      check({ latestRunId: 'run-2', activeRunId: null }, true);

      runs.push({ id: 'run-3', threadId, ordinal: 3, status: 'running', userMessageId: 'm-u-3' });
      pushUser('run-3', 'm-u-3', 'Draft a long list.');
      check({ latestRunId: 'run-3', activeRunId: 'run-3' }, false);

      runs[2].status = 'interrupted';
      runs[2].completedAt = at();
      pushWork('run-3', 'run_interrupt_request');
      pushAssistant('run-3', 'Stopped halfway.');
      check({ latestRunId: 'run-3', activeRunId: null }, true);

      runs.push({ id: 'run-4', threadId, ordinal: 4, status: 'completed', userMessageId: 'm-u-4', completedAt: at() });
      pushUser('run-4', 'm-u-4', 'Background finished.');
      pushWork('run-4', 'notification');
      pushAssistant('run-4', 'Noted.');
      check({ latestRunId: 'run-4', activeRunId: null }, true);

      runs.push({ id: 'run-5', threadId, ordinal: 5, status: 'completed', userMessageId: answerId, completedAt: at() });
      pushUser('run-5', answerId, 'They pressed Deny.');
      pushAssistant('run-5', 'Leaving the bell alone.');
      const done = check({ latestRunId: 'run-5', activeRunId: null }, false);
      assert.equal(done.answerTo('run-1', mark)?.text, 'They pressed Deny.');
    });
  }

  it('rejects stacked label, verb, article, and custom-tool approval prompts while keeping concrete acts', () => {
    const item = (prompt, toolName) => ({ title: null, nativeItemRef: { driver: 'claudeAgent', nativeId: 'n-1' }, prompt, related: toolName ? { toolName } : {} });
    for (const [kind, prompt, toolName] of [
      ['file-change', 'Use Edit tool', 'Edit'],
      ['file-change', 'Use the Edit tool', 'Edit'],
      ['file-change', 'Allow Write tool', 'Write'],
      ['file-read', 'Use Read tool', 'Read'],
      ['command', 'Command: Terminal', 'Terminal'],
      ['file-change', 'Use the CustomPatcher tool', 'CustomPatcher'],
      ['command', 'Use the CustomShell tool', 'CustomShell'],
      ['command', 'Approve running a command', 'Terminal'],
      ['command', 'Run tool: Terminal', 'Terminal'],
      ['command', 'Allow Terminal to run', 'Terminal'],
    ]) {
      assert.equal(saysWhatItWouldDo(kind, item(prompt, toolName)), false, `${kind}: ${prompt}`);
    }
    for (const [kind, prompt, toolName] of [
      ['file-change', 'Edit README.md', 'Edit'],
      ['file-change', 'Write src/app.swift', 'Write'],
      ['file-change', 'Apply patch.diff', 'CustomPatcher'],
      ['command', 'run npm test', 'CustomShell'],
      ['command', 'Allow npm test', 'Terminal'],
      ['command', 'bash script.sh', 'bash'],
    ]) {
      assert.equal(saysWhatItWouldDo(kind, item(prompt, toolName)), true, `${kind}: ${prompt}`);
    }
  });
});
