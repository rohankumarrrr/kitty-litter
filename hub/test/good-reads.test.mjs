import assert from 'node:assert/strict';
import { afterEach, describe, it } from 'node:test';
import { isDeepStrictEqual } from 'node:util';
import { answerIdOf, markOf } from '../src/answers.mjs';
import { extractRequestsFromReply } from '../src/requests.mjs';
import { T3Client } from '../src/t3.mjs';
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

function add(read, { run, text, type = 'assistant_message', messageId = `m-added-${read.turnItems.length}` }) {
  read.turnItems.push({ id: `added-${read.turnItems.length}`, type, messageId, runId: run, parentItemId: null, streaming: false, startedAt: LATER, updatedAt: LATER, text });
  read.messages.push({ id: messageId, runId: run, role: type === 'user_message' ? 'user' : 'assistant', text });
}

function withALaterRun({ status = 'completed', asked = 'Go on', ...changes }, ...said) {
  return ({ read, listed }) => {
    read.runs.push({ id: 'later', ordinal: read.runs.length + 1, status, userMessageId: 'm-later', completedAt: LATER, ...changes });
    add(read, { run: 'later', type: 'user_message', messageId: 'm-later', text: asked });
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
  ];
}

const LEAVES_IT_BE = [
  ['nothing is wrong', () => {}],
  ['a later run was taken back', withALaterRun({ status: 'rolled_back' }, 'All done.')],
  ['a later run was stopped', withALaterRun({ status: 'interrupted' }, 'Looking.')],
  ['a later run made room', withALaterRun({ asked: '/compact' })],
];
const RESTS_ON_NONE_OF_IT = [
  /\brun-1\b/,
  /^turnItems \S+ ordinal /,
  / (startedAt|updatedAt|completedAt) /,
  /^turnItems without u-/,
  /^(turnItems u|messages m)-run-\d (text|createdBy|role|runId|parentItemId) /,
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
});
