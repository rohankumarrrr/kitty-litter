import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { afterEach, beforeEach, describe, it } from 'node:test';
import { answerIdOf, markOf, ThreadRequests } from '../src/answers.mjs';
import { extractRequestsFromReply, formatAskAnswerNote } from '../src/requests.mjs';
import { HubState } from '../src/state.mjs';
import { makeTempDir } from './helpers.mjs';
import { startStandby, until } from './standby.mjs';

const block = (request) => `It's ready.\n\n\`\`\`shades-request\n${JSON.stringify(request)}\n\`\`\``;
const ASK = { ask: 'Merge the tidy-up', why: 'Its tests pass.' };
const CHOICE = { choose: 'When should it go out?', options: [{ label: 'Tonight', does: 'Ship it tonight.' }, { label: 'Monday', does: 'Wait for Monday.' }], why: 'Both work.' };
const CHANGE = { file: '~/kittens/alpha/.claude/settings.json', replace: '{"a": 1}', with: '{"a": 2}', why: 'It needs it.' };
const IDEA = { idea: 'Sort by date', why: 'Faster to find.', size: 'small' };
const requestOf = (run, kind, ...words) => answerIdOf(run, markOf({ threadId: 'th-1', kind, words }));
const ASKED = requestOf('run-1', 'ask', ASK.ask);

describe('Cards you answer on your phone while the Mac sleeps', () => {
  let night;
  let thread;
  let phone;

  beforeEach(async () => {
    night = await startStandby();
    thread = night.thread('th-1', 'Alpha: Tidy up');
    night.t3.messageTakers.set('th-1', (message) => {
      thread.start(`run-${thread.runs.length + 1}`, message.text);
      thread.runs.at(-1).userMessageId = message.messageId;
      thread.items.at(-1).messageId = message.messageId;
      thread.save();
    });
  });

  afterEach(async () => { await night.stop(); });

  const asks = (request) => {
    thread.start(`run-${thread.runs.length + 1}`, 'Go on');
    thread.say(block(request));
    thread.end();
  };
  const cards = (kinds = ['ask', 'choose', 'change', 'idea']) => phone.rows.filter((row) => kinds.includes(row.kind));
  const told = () => night.t3.rpcLog.filter((call) => call.payload?.type === 'message.dispatch').map((call) => call.payload);
  const taken = () => thread.items.filter((item) => item.messageId?.startsWith('shades-answer:')).map((item) => item.text);
  const readThread = () => night.hub.t3.getThreadProjection('th-1');

  const sleepWith = async (last) => {
    await night.startHub();
    await night.sleep(await night.wake(), last);
    await readThread();
    phone = night.look('activity');
    await phone.until('Activity', () => phone.rows.length > 0);
  };

  const lookAgain = async () => {
    phone.close();
    await readThread();
    phone = night.look('activity');
    await phone.until('Activity', () => phone.rows.length > 0);
  };

  it('takes one Allow through a second press, a Deny, a hub restart, a lost ack and the Mac waking twice', async () => {
    asks(ASK);
    await sleepWith();
    const [card] = cards();
    assert.equal(await night.act({ act: 'ask', id: card.id, value: 'accept' }), 200);
    assert.equal(await night.act({ act: 'ask', id: card.id, value: 'decline' }), 409, 'a Deny after your Allow was taken');
    thread.end('interrupted');
    await lookAgain();
    assert.deepEqual(cards(), [], 'the card you allowed came back');

    phone.close();
    await night.hub.stop();
    await night.startHub();
    phone = night.look('activity');
    await phone.until('Activity', () => phone.rows.length > 0);
    await lookAgain();
    assert.deepEqual(cards(), [], 'the card you allowed came back when the hub restarted');

    const heard = [];
    const deaf = await night.wake({ onReconcile: (message) => { heard.push(message.actions); } });
    await until('the Mac hears it', () => heard.length === 1);
    deaf.ws.close();
    await until('the hub sees the Mac go', () => !night.hub.bridge.macAwake);
    const mac = await night.wake({
      onReconcile: (message, ws) => {
        heard.push(message.actions);
        ws.sendJson({ type: 'reconcile_ack', ids: message.actions.map((action) => action.id) });
      },
    });
    await until('the Mac hears it again', () => heard.length === 2);
    assert.deepEqual(heard[1], heard[0], 'the same press, so the Mac can tell');
    assert.deepEqual(heard[0].map(({ kind, request, threadId, value }) => ({ kind, request, threadId, value })), [{ kind: 'ignoreAsk', request: ASKED, threadId: 'th-1', value: 'accept' }]);
    await until('the hub has its ack', () => night.hub.state.pendingReconcileActions().length === 0);
    await night.sleep(mac, night.snapshot({ waiting: { reports: [], settled: [ASKED] } }));
    await lookAgain();
    assert.deepEqual(cards(), [], 'the card you allowed came back once the Mac slept again');
    assert.equal(taken().length, 1);
    assert.match(taken()[0], /pressed Allow/);
  });

  for (const mishap of ['message lost', 'reply lost', 'reply says it failed', 'stopped partway']) {
    it(`sends one Allow when you press again after this: ${mishap}`, async () => {
      asks(ASK);
      await sleepWith();
      const [card] = cards();
      night.t3.mishaps.push(mishap);
      const first = await night.act({ act: 'ask', id: card.id, value: 'accept' });
      const isStillConnected = ['reply says it failed', 'stopped partway'].includes(mishap);
      assert.equal(first, isStillConnected ? 200 : 503);
      if (mishap === 'stopped partway') assert.equal(told().length, 1, 'T3 may have it, so the thread is read before anything else is sent');
      await isBackWithT3();
      assert.equal(await night.act({ act: 'ask', id: card.id, value: 'accept' }), 200);
      assert.equal(taken().length, 1);
      assert.ok(told().every((message) => message.messageId === ASKED), 'every try carries the one ID');
    });
  }

  const isBackWithT3 = () => until('the hub is back with T3', () => night.hub.t3.connected && night.hub.t3.shellFresh);
  const settledAs = () => night.hub.state.pendingReconcileActions().map((action) => action.value);

  for (const [what, request, first, second, words] of [
    ['a request', ASK, { act: 'ask', value: 'accept' }, { act: 'ask', value: 'decline' }, ['Allow', 'Deny']],
    ['a choice', CHOICE, { act: 'choose', value: '0' }, { act: 'choose', value: '1' }, ['Tonight', 'Monday']],
    ['an idea', IDEA, { act: 'idea', value: 'do' }, { act: 'idea', value: 'no' }, ['Do it', 'No']],
  ]) {
    it(`takes your second answer when the first never got to T3: ${what}`, async () => {
      asks(request);
      await sleepWith();
      const [{ id }] = cards();
      night.t3.mishaps.push('message lost');
      assert.equal(await night.act({ ...first, id }), 503, 'nothing says your first answer was taken');
      await isBackWithT3();
      assert.deepEqual(await night.press({ ...second, id }), { status: 200, stood: undefined });
      assert.equal(taken().length, 1);
      assert.ok(taken()[0].includes(words[1]) && !taken()[0].includes(`pressed ${words[0]}`), taken()[0]);
      assert.deepEqual(settledAs(), [second.value]);
      await lookAgain();
      assert.deepEqual(cards(), []);
    });

    it(`sends no second answer and says the first one stands when only T3's reply was lost: ${what}`, async () => {
      asks(request);
      await sleepWith();
      const [{ id }] = cards();
      night.t3.mishaps.push('reply lost');
      assert.equal(await night.act({ ...first, id }), 503);
      await isBackWithT3();
      assert.deepEqual(await night.press({ ...second, id }), { status: 409, stood: first.value });
      assert.equal(taken().length, 1);
      assert.deepEqual(settledAs(), [first.value], 'your Mac hears which one stood');
      await lookAgain();
      assert.deepEqual(cards(), []);
    });
  }

  it('says Allow stands when you press Deny on a card you have already allowed', async () => {
    asks(ASK);
    await sleepWith();
    const [{ id }] = cards();
    assert.equal(await night.act({ act: 'ask', id, value: 'accept' }), 200);
    assert.deepEqual(await night.press({ act: 'ask', id, value: 'decline' }), { status: 409, stood: 'accept' });
    assert.equal(taken().length, 1);
  });

  it('never says a Deny was taken while it cannot read what the thread holds', async () => {
    asks(ASK);
    await sleepWith();
    const [{ id }] = cards();
    const take = night.t3.messageTakers.get('th-1');
    night.t3.messageTakers.set('th-1', (message) => {
      take({ ...message, text: formatAskAnswerNote(ASK, true) });
      night.t3.tooLongToReadWhole.add('th-1');
    });
    assert.equal(await night.act({ act: 'ask', id, value: 'decline' }), 503, "T3's yes was to the Allow that got there first");
    assert.deepEqual(settledAs(), []);
    night.t3.tooLongToReadWhole.clear();
    assert.deepEqual(await night.press({ act: 'ask', id, value: 'decline' }), { status: 409, stood: 'accept' });
    assert.deepEqual(settledAs(), ['accept']);
    assert.equal(taken().length, 1);
  });

  for (const restarts of [false, true]) {
    it(`sends your next press as a new command once T3 has refused the last one${restarts ? ', after the hub restarts too' : ''}`, async () => {
      asks(ASK);
      await sleepWith();
      const [{ id }] = cards();
      night.t3.mishaps.push('refused', 'refused', 'refused');
      assert.deepEqual(await night.press({ act: 'ask', id, value: 'accept' }), { status: 409, stood: undefined });
      assert.deepEqual([taken(), settledAs()], [[], []]);
      const refused = new Set(told().map((message) => message.commandId));
      if (restarts) {
        phone.close();
        await night.hub.stop();
        await night.startHub();
      }
      await lookAgain();
      assert.deepEqual(cards().map((card) => card.id), [id], 'a card T3 refused the answer to still waits');
      assert.equal(await night.act({ act: 'ask', id, value: 'decline' }), 200);
      assert.equal(taken().length, 1);
      assert.match(taken()[0], /pressed Deny/);
      assert.ok(!refused.has(told().at(-1).commandId), 'T3 repeats its no to a command it has refused');
    });
  }

  it('keeps count of what T3 refused when your Mac takes its list', async () => {
    asks(ASK);
    await sleepWith();
    const [{ id }] = cards();
    night.t3.mishaps.push('refused', 'refused', 'refused');
    assert.equal(await night.act({ act: 'ask', id, value: 'accept' }), 409);
    const { state } = night.hub;
    state.recordReconcileAction({ kind: 'seen', threadId: 'th-1' });
    state.ackReconcileActions(state.pendingReconcileActions().map((action) => action.id));
    assert.equal(await night.act({ act: 'ask', id, value: 'accept' }), 200);
    assert.equal(taken().length, 1);
  });

  it('takes a new answer when the thread asks again with the same words', async () => {
    asks(ASK);
    await sleepWith();
    const [first] = cards();
    assert.equal(await night.act({ act: 'ask', id: first.id, value: 'accept' }), 200);
    thread.end();
    asks(ASK);
    await lookAgain();
    const [second, ...others] = cards();
    assert.deepEqual(others, []);
    assert.notEqual(second.id, first.id);
    assert.deepEqual(await night.press({ act: 'ask', id: second.id, value: 'decline' }), { status: 200, stood: undefined });
    assert.deepEqual(taken().map((text) => /pressed (\w+)/.exec(text)[1]), ['Allow', 'Deny']);
    assert.notEqual(told()[0].messageId, told()[1].messageId);
  });

  it('takes a card away once the thread shows your answer, though T3 never told the hub it had it', async () => {
    asks(ASK);
    await sleepWith();
    const [card] = cards();
    night.t3.mishaps.push('reply lost');
    assert.equal(await night.act({ act: 'ask', id: card.id, value: 'accept' }), 503);
    await until('the hub is back with T3', () => night.hub.t3.connected);
    thread.end('interrupted');
    await lookAgain();
    assert.deepEqual(cards(), []);
    assert.deepEqual(night.hub.state.pendingReconcileActions(), []);
  });

  it('finds an answer from long before in the whole thread, and sends no other', async () => {
    asks(ASK);
    thread.start('run-2', 'They pressed Allow.');
    thread.runs.at(-1).userMessageId = ASKED;
    thread.items.at(-1).messageId = ASKED;
    thread.say('Merging.');
    thread.end();
    thread.start('run-3', 'And tidy the rest');
    thread.work(100);
    thread.say('Merged.');
    thread.end();
    await sleepWith(night.snapshot({
      waiting: { approvals: [], questions: [], ideas: [], reports: [{ id: 'on-the-mac', request: ASKED, threadID: 'th-1', threadTitle: 'Alpha: Tidy up', kind: 'decision', text: ASK.ask, ask: ASK, at: 1, machine: 'server' }] },
    }));
    const [card] = cards();
    assert.equal(await night.act({ act: 'ask', id: card.id, value: 'decline' }), 409);
    assert.deepEqual(told(), [], 'a second answer went to a request that had one');
    await phone.until('the card gone', () => cards().length === 0);
  });

  it('sends nothing for a thread it cannot read whole, and keeps the card', async () => {
    asks(ASK);
    await sleepWith();
    const [card] = cards();
    night.t3.tooLongToReadWhole.add('th-1');
    assert.equal(await night.act({ act: 'ask', id: card.id, value: 'accept' }), 503);
    assert.deepEqual(told(), []);
    night.t3.tooLongToReadWhole.clear();
    assert.equal(await night.act({ act: 'ask', id: card.id, value: 'accept' }), 200);
  });

  it('sends one Allow for a double tap, and lets a Deny pressed with it lose', async () => {
    asks(ASK);
    await sleepWith();
    const [card] = cards();
    const press = (value) => night.act({ act: 'ask', id: card.id, value });
    assert.deepEqual(await Promise.all([press('accept'), press('accept'), press('decline')]), [200, 200, 409]);
    assert.equal(taken().length, 1);
    assert.equal(told().length, 1, 'the second press waits for the first, finds its answer and sends nothing');
  });

  it('never applies a press to a card that was asked again, changed or taken back since you saw it', async () => {
    const choice = (first, second) => ({ choose: 'Which one first?', why: 'I can only do one.', options: [{ label: first, does: `${first} goes first.` }, { label: second, does: `${second} goes first.` }] });
    asks(choice('Drawers', 'Shelves'));
    await sleepWith();
    const [card] = cards();
    asks(choice('Shelves', 'Drawers'));
    assert.equal(await night.act({ act: 'choose', id: card.id, value: '0' }), 409);
    await lookAgain();
    const [changed] = cards();
    assert.equal(changed.choices[0].label, 'Shelves');
    assert.equal(await night.act({ act: 'choose', id: changed.id, value: '0' }), 200);
    assert.match(taken()[0], /"Shelves"/);
    thread.end();

    asks(ASK);
    await lookAgain();
    const [asked] = cards();
    asks({ withdraw: ASK.ask });
    assert.equal(await night.act({ act: 'ask', id: asked.id, value: 'accept' }), 409);
    assert.equal(taken().length, 1);
  });

  it('knows a card from the Mac is the one in the thread, and shows it once', async () => {
    asks(ASK);
    const report = (changes) => ({ id: 'change-1', threadID: 'th-1', threadTitle: 'Tidy up', kind: 'decision', text: ASK.ask, ask: { ...ASK, readFromWords: false }, at: Date.now(), machine: 'server', ...changes });
    await sleepWith(night.snapshot({ waiting: { reports: [report({ request: ASKED })] } }));
    assert.deepEqual(cards().map((card) => card.id), ['change-1']);
    assert.equal(await night.act({ act: 'ask', id: 'change-1', value: 'accept' }), 200);
    assert.deepEqual(night.hub.state.pendingReconcileActions().map(({ id, request }) => ({ id, request })), [{ id: 'change-1', request: ASKED }]);
    await lookAgain();
    assert.deepEqual(cards(), []);
  });

  for (const [what, request, words, act, kind] of [
    ['a request', ASK, ['ask', ASK.ask], { act: 'ask', value: 'ignore' }, 'ignoreAsk'],
    ['a choice', CHOICE, ['choose', CHOICE.choose], { act: 'choose', value: 'ignore' }, 'ignoreChoose'],
    ['a settings request', CHANGE, ['change', CHANGE.file, CHANGE.replace, CHANGE.with], { act: 'ask', value: 'ignore' }, 'dismissChange'],
    ['an idea', IDEA, ['idea', IDEA.idea], { act: 'idea', value: 'no' }, 'ideaAction'],
  ]) {
    it(`tells your Mac which one you dismissed, by a name your Mac has for it too: ${what}`, async () => {
      asks(request);
      await sleepWith();
      const [card] = cards();
      assert.equal(await night.act({ ...act, id: card.id }), 200);
      const [action] = night.hub.state.pendingReconcileActions();
      assert.deepEqual([action.kind, action.request, action.threadId, action.value], [kind, requestOf('run-1', ...words), 'th-1', act.value]);
    });

    it(`never brings back one you dismissed on your Mac, whatever the thread does next: ${what}`, async () => {
      asks(request);
      thread.start('run-2', 'Go on');
      thread.end('interrupted');
      const listed = { 'th-1': { machine: 'server', title: 'Alpha: Tidy up', isWorking: false, lastRunID: 'run-1' } };
      await sleepWith(night.snapshot({ listed, waiting: { settled: [requestOf('run-1', ...words)] } }));
      assert.deepEqual(cards(), []);
      await lookAgain();
      assert.deepEqual(cards(), []);
    });
  }

  it('shows one card for a request both have, and takes one answer for it', async () => {
    asks(CHOICE);
    thread.start('run-2', 'Go on');
    thread.end('interrupted');
    const listed = { 'th-1': { machine: 'server', title: 'Alpha: Tidy up', isWorking: false, lastRunID: 'run-1' } };
    const onMac = { id: 'choice-1', request: requestOf('run-1', 'choose', CHOICE.choose), threadID: 'th-1', threadTitle: 'Tidy up', kind: 'decision', text: CHOICE.why, choice: CHOICE, at: 1, machine: 'server' };
    await sleepWith(night.snapshot({ listed, waiting: { reports: [onMac], settled: [] } }));
    assert.deepEqual(cards().map((card) => card.id), ['choice-1']);
    assert.equal(await night.act({ act: 'choose', id: 'choice-1', value: '1' }), 200);
    assert.notEqual(await night.act({ act: 'choose', id: 'choice-1', value: '0' }), 200);
    assert.equal(taken().length, 1);
  });

  const fromTheMac = (changes) => ({ id: 'change-1', request: ASKED, threadID: 'th-1', threadTitle: 'Tidy up', kind: 'decision', text: ASK.ask, at: 1, machine: 'server', ...changes });
  const [tonight, monday] = CHOICE.options;

  for (const [what, act, value, was, now] of [
    ["a request's reason", 'ask', 'accept', { ask: ASK }, { ask: { ...ASK, why: 'Two of its tests fail.' } }],
    ["a choice's reason", 'choose', '0', { choice: CHOICE }, { choice: { ...CHOICE, why: 'Only one of them works.' } }],
    ['what an option does', 'choose', '0', { choice: CHOICE }, { choice: { ...CHOICE, options: [{ ...tonight, does: 'Ship it to everyone.' }, monday] } }],
    ["the options' order", 'choose', '0', { choice: CHOICE }, { choice: { ...CHOICE, options: [monday, tonight] } }],
    ["an idea's reason", 'idea', 'do', { idea: IDEA }, { idea: { ...IDEA, why: 'It drops the old order.' } }],
    ["an idea's size", 'idea', 'do', { idea: IDEA }, { idea: { ...IDEA, size: 'a week' } }],
  ]) {
    it(`counts an answer only for the words that were on the card: ${what}`, async () => {
      const [words] = Object.values(now);
      asks(Object.values(was)[0]);
      const [name] = Object.keys(was);
      const mark = { ask: ['ask', ASK.ask], choice: ['choose', CHOICE.choose], idea: ['idea', IDEA.idea] }[name];
      const entry = fromTheMac({ ...was, request: requestOf('run-1', ...mark), shown: 'as-the-mac-showed-it' });
      await sleepWith(night.snapshot({ waiting: name === 'idea' ? { ideas: [entry] } : { reports: [entry] } }));
      const [seen] = cards();
      assert.deepEqual([seen.id, seen.shown], ['change-1', 'as-the-mac-showed-it']);
      asks(words);
      assert.deepEqual(await night.press({ act, id: seen.id, value }), { status: 409, stood: undefined });
      assert.deepEqual([told(), settledAs()], [[], []]);
      await lookAgain();
      const [fresh, ...others] = cards();
      assert.deepEqual(others, []);
      assert.notEqual(fresh.shown, seen.shown);
      assert.equal(await night.act({ act, id: fresh.id, value }), 200);
      assert.equal(taken().length, 1);
      assert.deepEqual(night.hub.state.pendingReconcileActions().map((action) => [action.id, action.request, action.shown]), [['change-1', requestOf('run-2', ...mark), 'as-the-mac-showed-it']]);
    });
  }

  it("says to answer on your Mac when the thread can't be read in full after a press, until there's more to read", async () => {
    asks(ASK);
    await sleepWith();
    const [seen] = cards();
    const whole = night.t3.projections.get('th-1');
    night.t3.projections.set('th-1', { ...whole, messages: [] });
    assert.deepEqual(await night.press({ act: 'ask', id: seen.id, value: 'accept' }), { status: 409, stood: undefined });
    await phone.until('the card without its answers', () => cards()[0]?.footer === "Your Mac's asleep. You can answer this once it's awake.");
    assert.deepEqual(cards()[0].choices.map(({ value }) => value), ['ignore']);
    assert.deepEqual([told(), settledAs()], [[], []]);
    thread.start('run-2', 'Hold on');
    thread.end('interrupted');
    await phone.until('the card with its answers', () => cards()[0]?.choices.length === 3);
    assert.equal(await night.act({ act: 'ask', id: seen.id, value: 'accept' }), 200);
    assert.equal(taken().length, 1);
  });

  it('takes only Ignore on a request asked in plain words', async () => {
    const plainly = fromTheMac({ id: 'decision-1', request: requestOf('run-1', 'read', 'Merge the tidy-up'), text: 'Can I merge the tidy-up?', ask: { ask: 'Merge the tidy-up', readFromWords: true }, shown: 'first' });
    thread.start('run-1', 'Go on');
    thread.say('Can I merge the tidy-up?');
    thread.end();
    await sleepWith(night.snapshot({ listed: { 'th-1': { machine: 'server', title: 'Alpha: Tidy up', isWorking: false, lastRunID: 'run-1' } }, waiting: { reports: [plainly] } }));
    const [card] = cards();
    assert.deepEqual([card.choices.map(({ value }) => value), card.footer], [['ignore'], "Your Mac's asleep. You can answer this once it's awake."]);
    for (const value of ['accept', 'decline', 'reply']) assert.deepEqual(await night.press({ act: 'ask', id: card.id, value }), { status: 409, stood: undefined });
    assert.deepEqual([told(), settledAs()], [[], []]);
    assert.equal(await night.act({ act: 'ask', id: card.id, value: 'ignore' }), 200);
    await phone.until('it goes', () => cards().length === 0);
    assert.deepEqual([told(), settledAs()], [[], ['ignore']]);
  });

  for (const [what, request, presses] of [
    ['a request', ASK, [['ask', 'accept'], ['ask', 'decline'], ['ask', 'ignore']]],
    ['a choice', CHOICE, [['choose', '0'], ['choose', 'ignore']]],
    ['an idea', IDEA, [['idea', 'do'], ['idea', 'later'], ['idea', 'no']]],
    ['a settings request', CHANGE, [['ask', 'ignore']]],
  ]) {
    it(`takes no press that doesn't say what was on the card: ${what}`, async () => {
      asks(request);
      await sleepWith();
      const [{ id }] = cards();
      for (const [act, value] of presses) {
        for (const shown of [undefined, null, '', 'something-else', ['a', 'list']]) assert.deepEqual(await night.press({ act, id, shown, value }), { status: 409, stood: undefined });
      }
      assert.deepEqual([told(), settledAs()], [[], []]);
      assert.deepEqual(cards().map((card) => card.id), [id]);
    });
  }

  const readsTheEndDuringAPress = () => {
    const { t3 } = night.hub;
    const readWhole = t3.readWholeThread.bind(t3);
    t3.readWholeThread = async (id) => {
      const whole = await readWhole(id);
      await t3.getThreadProjection(id);
      return whole;
    };
  };

  it('goes by the whole thread it read for a press, whatever else it reads meanwhile', async () => {
    asks(ASK);
    await sleepWith(night.snapshot({ waiting: { reports: [fromTheMac({ ask: ASK })] } }));
    const [{ id }] = cards();
    thread.start('run-2', formatAskAnswerNote(ASK, true));
    thread.runs.at(-1).userMessageId = ASKED;
    thread.items.at(-1).messageId = ASKED;
    thread.end();
    thread.start('run-3', 'And tidy the rest');
    thread.work(100);
    thread.say('Tidied.');
    thread.end();
    readsTheEndDuringAPress();
    assert.deepEqual(await night.press({ act: 'ask', id, value: 'decline' }), { status: 409, stood: 'accept' });
    assert.deepEqual([told(), settledAs()], [[], ['accept']]);
  });

  it('answers only the asking on the card, whatever else it reads meanwhile', async () => {
    asks(ASK);
    await sleepWith(night.snapshot({ waiting: { reports: [fromTheMac({ ask: ASK })] } }));
    const [{ id }] = cards();
    asks(ASK);
    thread.start('run-3', formatAskAnswerNote(ASK, false));
    thread.runs.at(-1).userMessageId = requestOf('run-2', 'ask', ASK.ask);
    thread.items.at(-1).messageId = thread.runs.at(-1).userMessageId;
    thread.end();
    thread.start('run-4', 'And tidy the rest');
    thread.work(100);
    thread.say('Tidied.');
    thread.end();
    readsTheEndDuringAPress();
    assert.equal(await night.act({ act: 'ask', id, value: 'accept' }), 409);
    assert.deepEqual(told(), []);
  });

  it('sends nothing for a card whose words change while the press reads the thread', async () => {
    asks(ASK);
    await sleepWith();
    const [{ id }] = cards();
    const { t3 } = night.hub;
    const readWhole = t3.readWholeThread.bind(t3);
    t3.readWholeThread = async (threadId) => {
      t3.readWholeThread = readWhole;
      asks({ withdraw: ASK.ask });
      return readWhole(threadId);
    };
    assert.deepEqual(await night.press({ act: 'ask', id, value: 'accept' }), { status: 409, stood: undefined });
    assert.deepEqual([told(), settledAs()], [[], []]);
  });

  it('looks at the thread again before each try, and stops once the request is taken back', async () => {
    asks(ASK);
    await sleepWith();
    const [{ id }] = cards();
    night.t3.mishaps.push('refused');
    const { t3 } = night.hub;
    const call = t3.call.bind(t3);
    t3.call = async (tag, payload) => {
      try {
        return await call(tag, payload);
      } finally {
        if (payload.type === 'message.dispatch') asks({ withdraw: ASK.ask });
      }
    };
    assert.equal(await night.act({ act: 'ask', id, value: 'accept' }), 409);
    assert.deepEqual([told().length, taken()], [1, []]);
  });

  it('offers only Ignore on a card whose thread it does not know', async () => {
    asks(ASK);
    await sleepWith(night.snapshot({ waiting: { reports: [fromTheMac({ ask: ASK })] } }));
    night.hub.t3.threads.delete('th-1');
    phone.close();
    phone = night.look('activity');
    await phone.until('only Ignore', () => cards()[0]?.choices.map((choice) => choice.value).join() === 'ignore');
    assert.equal(await night.act({ act: 'ask', id: 'change-1', value: 'accept' }), 409);
    assert.deepEqual(told(), []);
    assert.equal(await night.act({ act: 'ask', id: 'change-1', value: 'ignore' }), 200);
  });

  describe('on a page that does not say what it showed', () => {
    const REOPEN = 'Close this page and open it again to answer.';
    const waiting = () => ({
      reports: [
        { ...fromTheMac({ ask: { ...ASK, readFromWords: false } }) },
        { ...fromTheMac({ choice: CHOICE }), id: 'choose-1', request: requestOf('run-1', 'choose', CHOICE.choose) },
        { ...fromTheMac({ change: CHANGE }), id: 'settings-1', request: requestOf('run-1', 'change', CHANGE.file, CHANGE.replace, CHANGE.with) },
        { ...fromTheMac({ text: 'Which colour?' }), id: 'report-1', request: undefined },
        { ...fromTheMac({ text: 'The header is in.' }), id: 'news-1', kind: 'shipped', request: undefined },
      ],
      ideas: [{ id: 'idea-1', request: requestOf('run-1', 'idea', IDEA.idea), threadID: 'th-1', threadTitle: 'Tidy up', at: 1, machine: 'server', idea: IDEA }],
    });
    const IDS = ['ap-1', 'q-1', 'change-1', 'choose-1', 'settings-1', 'report-1', 'idea-1'];
    const pressable = (row) => [
      ...(row.choices || []).map(({ value }) => value).filter((value) => value !== 'reply'),
      ...(row.parts || []).map(() => 'answer'),
      ...(row.done ? ['done'] : []),
      ...(row.kind === 'choose' ? ['ignore'] : []),
      ...(row.kind === 'idea' && !row.sending ? ['do', 'later', 'no'] : []),
    ];
    const asksEverything = async (changes = {}) => {
      for (const [id, request, kind] of [['th-2', 'ap-1', 'command'], ['th-3', 'q-1', 'user_input']]) {
        const helper = night.thread(id, 'Alpha: Look around');
        helper.start(`${id}-run`, 'Go on');
        helper.needs(request, kind);
      }
      const size = { id: 'size', question: 'Which size?', options: [{ label: 'Small', value: 's' }] };
      night.t3.turnItems.set('th-3:turn-item:runtime-request:q-1', { id: 'question', prompt: 'Which size?', questions: [size] });
      thread.start('run-1', 'Go on');
      thread.say([ASK, CHOICE, CHANGE, IDEA].map(block).join('\n\n'));
      thread.end();
      await sleepWith(night.snapshot({ waiting: { ...waiting(), ...changes } }));
      await phone.until('the question', () => pressable(phone.rows.find((row) => row.id === 'q-1') || {}).length > 0);
      const old = night.look('activity', 'left-open', { sendsProof: false });
      await old.until('Activity', () => old.rows.length > 0);
      return new Map(old.rows.map((row) => [row.id, row]));
    };
    const rowOf = (id) => phone.rows.find((row) => row.id === id);

    it('shows each card without its buttons, and one line in their place', async () => {
      const old = await asksEverything();
      for (const id of IDS) {
        assert.ok(pressable(rowOf(id)).length > 0, id);
        assert.deepEqual(pressable(old.get(id)), [], id);
        assert.deepEqual(['title', 'text', 'thread'].map((part) => old.get(id)[part]), ['title', 'text', 'thread'].map((part) => rowOf(id)[part]), id);
      }
      assert.deepEqual(IDS.filter((id) => old.get(id).footer !== REOPEN), ['settings-1']);
      assert.equal(old.get('settings-1').footer, 'Settings changes can only be allowed on your Mac.');
      assert.deepEqual(old.get('news-1'), rowOf('news-1'));
    });

    it('says to wait for your Mac when opening it again would not help', async () => {
      const onMac = { threadID: 'th-9', threadTitle: 'Look around', machine: 'mac', text: 'Which size?', summary: 'Run the tests', createdAt: 1 };
      const form = { parts: [{ key: 'size', text: 'Which size?', options: ['Small'], values: ['s'] }] };
      const old = await asksEverything({ approvals: [{ ...onMac, id: 'ap-2', kind: 'command' }], questions: [{ ...onMac, id: 'q-2', form }] });
      for (const id of ['ap-2', 'q-2']) assert.deepEqual([pressable(old.get(id)), old.get(id).footer], [[], "Your Mac's asleep. You can answer this once it's awake."]);
    });

    it('says to update your Mac when your Mac still gives out that page', async () => {
      const old = await asksEverything({ settled: undefined });
      for (const id of ['ap-1', 'q-1', 'report-1']) assert.deepEqual([pressable(old.get(id)), old.get(id).footer], [[], 'Update The Kitty Litter on your Mac to answer here.'], id);
      for (const [id, row] of old) assert.deepEqual(pressable(row), [], id);
    });

    it('tells your Mac which pages say it', async () => {
      await asksEverything();
      const asked = [];
      await night.wake({ onSseOpen: ({ page, proof }) => { asked.push(`${page} ${proof}`); } });
      await until('your Mac hears of both', () => asked.length >= 2);
      assert.deepEqual(asked.sort(), ['activity true', 'left-open false']);
    });
  });

  it('keeps news that came after you pressed Clear, and hides what was there', async () => {
    const at = Date.now();
    const row = (id, news = 1) => ({ id, kind: 'note', text: `News ${news} of ${id}`, shown: `${id}:${news}`, threadID: 'th-1', threadTitle: 'Tidy up', at, newsAt: at, machine: 'server' });
    asks(ASK);
    await sleepWith(night.snapshot({ waiting: { reports: [row('old'), row('told-since')] } }));
    const news = () => ['News 1 of old', 'News 1 of told-since', 'News 2 of told-since', 'News 1 of since'].filter(phone.shows);
    await phone.until('the news', () => news().length === 2);
    assert.equal(await night.act({ act: 'clear', kind: 'note' }), 200);
    await phone.until('the old ones gone', () => news().length === 0);
    const { rows } = night.hub.state.pendingReconcileActions().find(({ kind }) => kind === 'clearInbox');
    assert.deepEqual(rows, [{ id: 'old', shown: 'old:1' }, { id: 'told-since', shown: 'told-since:1' }], 'what your Mac clears once it hears');

    phone.close();
    await night.sleep(await night.wake(), night.snapshot({ waiting: { reports: [row('old'), row('told-since', 2), row('since')] } }));
    phone = night.look('activity');
    await phone.until('the newer news', () => news().length > 0);
    assert.deepEqual(news(), ['News 2 of told-since', 'News 1 of since']);
  });

  describe('with a Mac too old to say which requests it has dealt with', () => {
    const fromAnOldMac = (waiting = {}, heard = {}) => night.snapshot({
      listed: { 'th-1': { machine: 'server', title: 'Alpha: Tidy up', isWorking: false, lastRunID: 'run-1', ...heard } },
      waiting: { ...waiting, settled: undefined },
    });
    const canOnlyBeRead = (card) => {
      assert.deepEqual((card.choices || []).map((choice) => choice.value).filter((value) => value !== 'ignore'), []);
      assert.ok(card.kind !== 'idea' || card.sending);
    };

    for (const [what, request, act, values] of [
      ['a request', ASK, 'ask', ['accept', 'decline']],
      ['a choice', CHOICE, 'choose', ['0', '1']],
      ['an idea', IDEA, 'idea', ['do', 'later', 'no']],
    ]) {
      it(`shows what came since and never answers it: ${what}`, async () => {
        asks({ ask: 'Something else' });
        asks(request);
        await sleepWith(fromAnOldMac());
        const shown = phone.rows.filter((row) => row.id?.startsWith('server:th-1:run-2:'));
        assert.equal(shown.length, 1);
        canOnlyBeRead(shown[0]);
        for (const value of values) assert.equal(await night.act({ act, id: shown[0].id, value }), 409);
        assert.deepEqual(told(), []);
      });

      it(`shows its own card and never answers it: ${what}`, async () => {
        asks(request);
        const card = { id: 'on-the-mac', threadID: 'th-1', threadTitle: 'Tidy up', kind: 'decision', text: 'row', at: 1, machine: 'server' };
        await sleepWith(fromAnOldMac(act === 'idea' ? { ideas: [{ ...card, idea: IDEA }] } : { reports: [{ ...card, [act === 'ask' ? 'ask' : 'choice']: request }] }));
        const shown = phone.rows.filter((row) => row.id === 'on-the-mac');
        assert.equal(shown.length, 1);
        canOnlyBeRead(shown[0]);
        for (const value of values) assert.equal(await night.act({ act, id: 'on-the-mac', value }), 409);
        assert.deepEqual(told(), []);
      });

      it(`leaves what it had already heard to it, whatever the thread does next: ${what}`, async () => {
        asks(request);
        for (const run of ['run-2', 'run-3']) {
          thread.start(run, 'Go on');
          thread.end('interrupted');
        }
        await sleepWith(fromAnOldMac());
        assert.deepEqual(cards(), []);
        await night.sleep(await night.wake(), fromAnOldMac({}, { isWorking: true, lastRunID: 'run-2' }));
        await lookAgain();
        assert.deepEqual(cards(), []);
      });
    }

    it('still takes an Ignore', async () => {
      asks({ ask: 'Something else' });
      asks(ASK);
      await sleepWith(fromAnOldMac());
      const [card] = cards();
      assert.equal(await night.act({ act: 'ask', id: card.id, value: 'ignore' }), 200);
      await phone.until('it goes', () => cards().length === 0);
      assert.deepEqual(told(), []);
    });
  });

  it('shows a card from your Mac that it cannot find in the thread, and never answers it', async () => {
    asks({ ask: 'Something else' });
    const lost = { id: 'change-9', request: requestOf('run-0', 'ask', ASK.ask), threadID: 'th-1', threadTitle: 'Tidy up', kind: 'decision', text: ASK.ask, ask: { ...ASK, readFromWords: false }, at: 1, machine: 'server' };
    await sleepWith(night.snapshot({ waiting: { reports: [lost] } }));
    const shown = () => cards().filter((card) => card.id === 'change-9');
    assert.equal(shown().length, 1);
    assert.equal(await night.act({ act: 'ask', id: 'change-9', value: 'accept' }), 409);
    assert.deepEqual(told(), []);
    await phone.until('only Ignore', () => shown()[0]?.choices.every((choice) => choice.value === 'ignore'));
  });

  describe('while your Mac knows of a run the hub has not read', () => {
    const heardOf = (lastRunID) => ({ listed: { 'th-1': { machine: 'server', title: 'Alpha: Tidy up', isWorking: false, lastRunID } } });
    const readsNothingMore = () => {
      const { t3 } = night.hub;
      const reads = [t3.readThreadProjection, t3.readWholeThread];
      [t3.readThreadProjection, t3.readWholeThread] = reads.map(() => async () => { throw new Error('T3 took too long'); });
      return () => { [t3.readThreadProjection, t3.readWholeThread] = reads; };
    };
    const sleepAgain = async (last) => {
      phone.close();
      await night.sleep(await night.wake(), night.snapshot(last));
      phone = night.look('activity');
      await phone.until('Activity', () => phone.rows.length > 0);
    };

    it('leaves out what came before that run, since your Mac has seen it', async () => {
      asks(ASK);
      await sleepWith();
      await night.hub.t3.getWholeThread('th-1');
      const readsAgain = readsNothingMore();
      asks(ASK);
      await sleepAgain({ ...heardOf('run-2'), waiting: { settled: [requestOf('run-2', 'ask', ASK.ask)] } });
      assert.deepEqual(cards(), [], 'a request you have answered came back');
      readsAgain();
      await lookAgain();
      assert.deepEqual(cards(), []);
    });

    it("shows your Mac's card as your Mac did, and takes your answer to it", async () => {
      asks(ASK);
      await sleepWith();
      await night.hub.t3.getWholeThread('th-1');
      const readsAgain = readsNothingMore();
      asks(ASK);
      const request = requestOf('run-2', 'ask', ASK.ask);
      await sleepAgain({ ...heardOf('run-2'), waiting: { reports: [{ ...fromTheMac({ ask: ASK }), request, shown: 'as the Mac drew it' }] } });
      assert.deepEqual(cards().map(({ id, shown }) => ({ id, shown })), [{ id: 'change-1', shown: 'as the Mac drew it' }]);
      readsAgain();
      assert.equal(await night.act({ act: 'ask', id: 'change-1', value: 'accept' }), 200);
      assert.deepEqual(told().map(({ messageId }) => messageId), [request]);
    });

    it('still shows what came after a run too long ago to be in what the hub read', async () => {
      asks({ ask: 'Something else' });
      thread.start('run-2', 'And tidy the rest');
      thread.work(100);
      thread.end();
      asks(ASK);
      await sleepWith(night.snapshot(heardOf('run-1')));
      const { t3 } = night.hub;
      assert.equal(t3.projections.get('th-1').runs.some(({ id }) => id === 'run-1'), false);
      assert.deepEqual(cards().map(({ id }) => id.split(':').slice(0, 3).join(':')), ['server:th-1:run-3']);
    });
  });

  it('leaves a card you answered on your Mac alone', async () => {
    asks(ASK);
    await sleepWith(night.snapshot({ waiting: { settled: [ASKED] } }));
    assert.deepEqual(cards(), []);
  });

  it('offers only Ignore on a settings request, sends nothing for it, and keeps it away', async () => {
    asks({ file: '~/kittens/alpha/.claude/settings.json', replace: '{"a": 1}', with: '{"a": 2}', why: 'It needs it.' });
    await sleepWith();
    const [card] = cards();
    assert.deepEqual(card.choices.map((choice) => choice.value), ['ignore']);
    assert.equal(await night.act({ act: 'ask', id: card.id, value: 'accept' }), 409);
    assert.equal(await night.act({ act: 'ask', id: card.id, value: 'decline' }), 409, 'a Deny the thread never heard was taken as said');
    assert.deepEqual(cards().map((shown) => shown.id), [card.id]);
    assert.equal(await night.act({ act: 'ask', id: card.id, value: 'ignore' }), 200);
    thread.start('run-2', 'Go on');
    thread.end('interrupted');
    await lookAgain();
    assert.deepEqual(cards(), []);
    assert.deepEqual(told(), []);
  });

  it('tells the thread once what you said to its idea', async () => {
    asks({ idea: 'Sort by date', why: 'Faster to find.', size: 'small' });
    await sleepWith();
    const [card] = cards();
    assert.equal(await night.act({ act: 'idea', id: card.id, value: 'no' }), 200);
    thread.end('interrupted');
    await lookAgain();
    assert.deepEqual(cards(), []);
    assert.equal(taken().length, 1);
    const [action] = night.hub.state.pendingReconcileActions();
    assert.deepEqual([action.kind, action.request, action.value], ['ideaAction', requestOf('run-1', 'idea', 'Sort by date'), 'no']);
  });

  it('offers only Ignore on what only your Mac can answer', async () => {
    asks(ASK);
    const onMac = { threadID: 'mac-1', threadTitle: 'Tidy the Mac', machine: 'mac' };
    await sleepWith(night.snapshot({
      listed: { 'mac-1': { machine: 'mac', title: 'Alpha: Tidy the Mac', ownerId: '/kittens/alpha' } },
      waiting: {
        approvals: [{ ...onMac, id: 'ap-1', kind: 'command', summary: 'Run the tests', createdAt: Date.now() }],
        reports: [{ ...onMac, id: 'change-9', kind: 'decision', text: 'Send it', ask: { ask: 'Send it', readFromWords: false }, at: Date.now() }],
      },
    }));
    const rows = phone.rows.filter((row) => ['ap-1', 'change-9'].includes(row.id));
    assert.equal(rows.length, 2);
    for (const row of rows) {
      assert.deepEqual(row.choices.map((choice) => choice.value), ['ignore'], row.id);
      assert.match(row.footer, /Your Mac's asleep/);
    }
    assert.equal(await night.act({ act: 'ask', id: 'change-9', value: 'accept' }), 409);
    assert.equal(await night.act({ act: 'ask', id: 'change-9', value: 'ignore' }), 200);
    await phone.until('it goes', () => !phone.rows.some((row) => row.id === 'change-9'));
    assert.deepEqual(told(), []);
  });

  for (const [what, kind, was, now, act] of [
    ['a command', 'command', { input: 'make tidy' }, { input: 'make clean' }, { act: 'approval', value: 'accept' }],
    ['a file', 'file-change', { fileName: 'notes.md' }, { fileName: 'letters.md' }, { act: 'approval', value: 'accept' }],
    ['a question', 'user_input', 'Which label?', 'Which shelf?', { act: 'answer', answers: [['red']] }],
  ]) {
    it(`counts an answer only for the words that were on the card: ${what} waiting for a yes`, async () => {
      thread.start('run-1', 'Go on');
      thread.needs('req-1', kind);
      const isQuestion = kind === 'user_input';
      const words = (said) => {
        const item = isQuestion
          ? { id: 'item', prompt: said, questions: [{ id: 'one', question: said, options: [{ label: 'Red', value: 'red' }] }] }
          : { id: 'item', nativeItemRef: { driver: 'claudeAgent', nativeId: 'n-1' } };
        night.t3.turnItems.set('th-1:turn-item:runtime-request:req-1', item);
        if (!isQuestion) night.t3.turnItems.set('th-1:turn-item:provider:claudeAgent:native-item:n-1', { id: 'native', ...said });
      };
      words(was);
      await sleepWith();
      const row = () => phone.rows.find((one) => one.id === 'req-1');
      const said = (one) => (isQuestion ? one : Object.values(one)[0]);
      await phone.until('the words', () => row() && JSON.stringify(row()).includes(said(was)));
      const seen = row().shown;
      words(now);
      assert.deepEqual(await night.press({ ...act, id: 'req-1' }), { status: 409, stood: undefined });
      assert.deepEqual([responses(), settledAs()], [[], []]);
      await phone.until('the new words', () => JSON.stringify(row()).includes(said(now)));
      assert.notEqual(row().shown, seen);
      for (const shown of [undefined, seen]) assert.equal(await night.act({ ...act, id: 'req-1', shown }), 409);
      assert.equal(await night.act({ ...act, id: 'req-1' }), 200);
      assert.equal(responses().length, 1);
    });
  }

  const responses = () => night.t3.rpcLog.filter((call) => call.payload?.type === 'runtime-request.respond').map((call) => call.payload);
  const waitingFor = (id) => phone.rows.find((row) => row.id === id);
  const ITEM = 'th-1:turn-item:runtime-request:req-1';
  const TOOL = 'th-1:turn-item:provider:claudeAgent:native-item:n-1';
  const wouldRun = (input) => {
    night.t3.turnItems.set(ITEM, { id: 'item', prompt: 'Terminal', nativeItemRef: { driver: 'claudeAgent', nativeId: 'n-1' } });
    if (input) night.t3.turnItems.set(TOOL, { id: 'native', input });
    else night.t3.turnItems.set(TOOL, { id: 'native' });
  };
  const needsAYes = async (input = 'make tidy') => {
    thread.start('run-1', 'Go on');
    wouldRun(input);
    thread.needs('req-1');
    await sleepWith();
    await phone.until('the approval', () => waitingFor('req-1')?.choices.length === (input ? 4 : 1));
  };

  for (const [what, act, idOf, sleepWithOne] of [
    ['a request', 'ask', () => cards()[0].id, async () => { asks(ASK); await sleepWith(); }],
    ['an approval', 'approval', () => 'req-1', needsAYes],
  ]) {
    it(`takes a second press on ${what} only once the first has been answered`, async () => {
      await sleepWithOne();
      const { t3 } = night.hub;
      const call = t3.call.bind(t3);
      const held = [];
      t3.call = async (tag, payload) => {
        if (tag === 'orchestration.dispatchCommand') await new Promise((go) => held.push(go));
        return call(tag, payload);
      };
      const { id, shown } = waitingFor(idOf());
      const press = (value) => night.act({ act, id, shown, value });
      const first = press('accept');
      await until('the first press on its way to T3', () => held.length === 1);
      const second = press('decline');
      await lookAgain();
      await lookAgain();
      assert.equal(held.length, 1, 'the second went to T3 while the first was still on its way');
      t3.call = call;
      held[0]();
      assert.deepEqual(await Promise.all([first, second]), [200, 409]);
    });
  }

  for (const [what, spoil] of [
    ['the connection closes', () => Promise.reject(new Error('T3 Code closed the connection'))],
    ['T3 turns it down', () => Promise.reject(Object.assign(new Error('Not now'), { rejected: true }))],
    ['T3 says nothing', () => Promise.resolve(null)],
    ['T3 says there is nothing there', () => Promise.resolve({ item: null })],
  ]) {
    for (const [part, isSpoiled] of [['the request', (id) => id.includes('runtime-request')], ['the command', (id) => id.includes('native-item')]]) {
      it(`sends no answer to an approval when it reads ${part} again and ${what}`, async () => {
        await needsAYes();
        const { t3 } = night.hub;
        const call = t3.call.bind(t3);
        t3.call = (tag, payload) => (tag === 'orchestration.getTurnItem' && isSpoiled(payload.itemId) ? spoil() : call(tag, payload));
        for (const value of ['accept', 'acceptForSession', 'decline']) assert.equal(await night.act({ act: 'approval', id: 'req-1', value }), 503);
        assert.deepEqual([responses(), settledAs()], [[], []]);
        t3.call = call;
        assert.equal(await night.act({ act: 'approval', id: 'req-1', value: 'accept' }), 200);
        assert.equal(responses().length, 1);
      });
    }
  }

  it("offers only Ignore on an approval whose command it can't read", async () => {
    thread.start('run-1', 'Go on');
    wouldRun();
    night.t3.turnItems.delete(TOOL);
    thread.needs('req-1');
    await sleepWith();
    await phone.until('the approval', () => waitingFor('req-1'));
    assert.deepEqual(waitingFor('req-1').choices.map(({ value }) => value), ['ignore']);
    assert.equal(await night.act({ act: 'approval', id: 'req-1', value: 'accept' }), 503);
    assert.deepEqual(responses(), []);
  });

  it('takes only Ignore on an approval that names a tool, until T3 has its command', async () => {
    await needsAYes(null);
    assert.equal(waitingFor('req-1').text, 'Run: Terminal');
    assert.deepEqual(waitingFor('req-1').choices.map(({ value }) => value), ['ignore']);
    for (const value of ['accept', 'decline']) assert.deepEqual(await night.press({ act: 'approval', id: 'req-1', value }), { status: 409, stood: undefined });
    wouldRun('rm -r build');
    assert.deepEqual(await night.press({ act: 'approval', id: 'req-1', value: 'accept' }), { status: 409, stood: undefined });
    assert.deepEqual([responses(), settledAs()], [[], []]);
    await phone.until('the command', () => waitingFor('req-1').text === 'Run: rm -r build');
    assert.equal(await night.act({ act: 'approval', id: 'req-1', value: 'decline' }), 200);
    assert.deepEqual(responses().map(({ decision }) => decision), ['decline']);
  });

  it('ignores an approval only as it was shown', async () => {
    await needsAYes(null);
    assert.equal(await night.act({ act: 'approval', id: 'req-1', value: 'ignore' }), 200);
    await phone.until('it goes', () => !waitingFor('req-1'));
    wouldRun('rm -r build');
    thread.tell({});
    await phone.until('it comes back with its command', () => waitingFor('req-1')?.text === 'Run: rm -r build');
    assert.equal(await night.act({ act: 'approval', id: 'req-1', value: 'ignore' }), 200);
    await phone.until('it goes again', () => !waitingFor('req-1'));
    assert.deepEqual(responses(), []);
  });

  describe("when T3's list of threads is late", () => {
    const size = (question = 'Which size?') => [{ id: 'size', question, options: [{ label: 'Small', value: 's' }] }];
    const saved = { threadID: 'th-1', threadTitle: 'Tidy up', machine: 'server', shown: "the Mac's own proof" };

    for (const [what, kind, was, now, act] of [
      ['an approval', 'command', { prompt: 'make tidy' }, { prompt: 'make clean' }, { act: 'approval', value: 'accept' }],
      ['a question', 'user_input', { questions: size() }, { questions: size('Which shelf?') }, { act: 'answer', answers: [['s']] }],
    ]) {
      it(`shows ${what} as your Mac last saw it, and takes no answer until it can read it`, async () => {
        const isQuestion = kind === 'user_input';
        thread.start('run-1', 'Go on');
        night.t3.turnItems.set(ITEM, was);
        thread.needs('req-1', kind);
        const row = isQuestion
          ? { ...saved, id: 'req-1', text: 'Which size?', form: { parts: [{ key: 'size', text: 'Which size?', options: ['Small'], values: ['s'], takesOwnWords: true, picksSeveral: false }] } }
          : { ...saved, id: 'req-1', kind, summary: 'Run: make tidy', createdAt: 1 };
        await night.startHub();
        await night.sleep(await night.wake(), night.snapshot({ waiting: { [isQuestion ? 'questions' : 'approvals']: [row] } }));
        const { t3 } = night.hub;
        const { threads } = t3;
        Object.assign(t3, { threads: new Map(), hasListedThreads: false });
        t3.emit('shell');
        phone = night.look('activity');
        await phone.until("the Mac's row", () => waitingFor('req-1')?.shown === saved.shown);
        assert.equal(await night.act({ ...act, id: 'req-1' }), 503);
        assert.deepEqual([responses(), settledAs()], [[], []]);

        night.t3.turnItems.set(ITEM, now);
        Object.assign(t3, { threads, hasListedThreads: true });
        assert.equal(await night.act({ ...act, id: 'req-1', shown: saved.shown }), 409, 'its words have changed since');
        assert.deepEqual([responses(), settledAs()], [[], []]);
        await phone.until('the words as they are', () => waitingFor('req-1') && waitingFor('req-1').shown !== saved.shown && JSON.stringify(waitingFor('req-1')).includes(isQuestion ? 'Which shelf?' : 'make clean'));
        assert.equal(await night.act({ ...act, id: 'req-1' }), 200);
        assert.equal(responses().length, 1);
      });
    }
  });

  it('takes one answer to a question, and says so to a different one', async () => {
    thread.start('run-1', 'Go on');
    night.t3.turnItems.set(ITEM, { questions: [{ id: 'one', question: 'Which label?', options: [{ label: 'Red', value: 'red' }, { label: 'Blue', value: 'blue' }] }] });
    thread.needs('req-1', 'user_input');
    await sleepWith();
    await phone.until('the question', () => waitingFor('req-1')?.parts?.length === 1);
    const press = (label) => night.act({ act: 'answer', id: 'req-1', answers: [[label]] });
    assert.deepEqual(await Promise.all(['red', 'blue', 'red'].map(press)), [200, 409, 200]);
    assert.deepEqual([await press('blue'), await press('red')], [409, 200]);
    assert.deepEqual(responses().map(({ answers }) => answers), [{ one: 'red' }]);
  });

  it('keeps each answer with its own question when two of them trade places', async () => {
    const one = (id, question) => ({ id, question, options: [{ label: 'Red', value: 'red' }, { label: 'Blue', value: 'blue' }] });
    thread.start('run-1', 'Go on');
    night.t3.turnItems.set(ITEM, { questions: [one('wall', 'For the wall?'), one('door', 'For the door?')] });
    thread.needs('req-1', 'user_input');
    await sleepWith();
    await phone.until('both questions', () => waitingFor('req-1')?.parts?.length === 2);
    const press = () => night.act({ act: 'answer', id: 'req-1', answers: [['red'], ['blue']] });
    night.t3.turnItems.set(ITEM, { questions: [one('door', 'For the wall?'), one('wall', 'For the door?')] });
    const { shown } = waitingFor('req-1');
    assert.equal(await press(), 409);
    assert.deepEqual(responses(), []);
    await phone.until('the card as it is', () => waitingFor('req-1').shown !== shown);
    assert.equal(await press(), 200);
    assert.deepEqual(responses().map(({ answers }) => answers), [{ door: 'red', wall: 'blue' }]);
  });

  it('shows the letters that hide in all it asks you about', async () => {
    const hidden = 'a\u{e0041}b';
    const shown = 'a\\u{e0041}b';
    thread.shell.title = `Alpha: ${hidden}`;
    thread.start('run-1', 'Go on');
    night.t3.turnItems.set(ITEM, { questions: [{ id: 'one', question: hidden, options: [{ label: hidden, value: 'x' }] }] });
    thread.needs('req-1', 'user_input');
    const other = night.thread('th-2', `Alpha: ${hidden}`);
    other.start('run-9', 'Go on');
    night.t3.turnItems.set('th-2:turn-item:runtime-request:req-2', { prompt: 'Which day?', appName: hidden });
    other.needs('req-2', 'mcp-elicitation');
    await sleepWith();
    await phone.until('both', () => waitingFor('req-1')?.parts?.length && waitingFor('req-2'));
    const { title, text, parts } = waitingFor('req-1');
    assert.deepEqual([title, text, parts[0].text, parts[0].choices], [`Alpha · ${shown}`, shown, shown, [{ label: shown, value: 'x' }]]);
    assert.deepEqual([waitingFor('req-2').title, waitingFor('req-2').text], [`Alpha · ${shown}`, `${shown} asks: Which day?`]);
  });

  it('shows where a long reason was cut', async () => {
    asks({ ask: 'Merge the tidy-up', why: 'y'.repeat(301) });
    await sleepWith();
    assert.ok(cards()[0].text.endsWith(`“${'y'.repeat(299)}…”`));
  });

  it('ignores a request only as it was shown, until your Mac has heard', async () => {
    asks(CHOICE);
    await sleepWith();
    const [card] = cards();
    assert.equal(await night.act({ act: 'choose', id: card.id, value: 'ignore' }), 200);
    await lookAgain();
    assert.deepEqual(cards(), []);
    const again = { ...CHOICE, options: [CHOICE.options[0], { label: 'Friday', does: 'Wait for Friday.' }] };
    const said = thread.items.at(-1);
    said.text = block(again);
    thread.tell({});
    await lookAgain();
    assert.deepEqual(cards().map(({ choices }) => choices.map(({ label }) => label)), [['Tonight', 'Friday']]);
    const [now] = cards();
    assert.equal(await night.act({ act: 'choose', id: now.id, value: 'ignore' }), 200);
    const request = requestOf('run-1', 'choose', CHOICE.choose);
    const filed = { ...fromTheMac({ choice: again }), id: 'choose-7', request };
    await night.sleep(await night.wake(), night.snapshot({ waiting: { reports: [filed] } }));
    await lookAgain();
    assert.deepEqual(cards(), [], "your Mac's own card for it came back");
  });

  it('offers only Ignore when it cannot tell which asking an answer was to', async () => {
    asks(ASK);
    asks(ASK);
    thread.store({ id: 'stray', type: 'user_message', messageId: ASKED, createdBy: 'agent', text: 'They pressed Allow.', startedAt: thread.tick() });
    thread.save();
    await sleepWith();
    await night.hub.t3.getWholeThread('th-1');
    await phone.until('only Ignore', () => cards()[0]?.choices.map(({ value }) => value).join() === 'ignore');
    assert.equal(await night.act({ act: 'ask', id: cards()[0].id, value: 'accept' }), 409);
    assert.deepEqual([told(), settledAs()], [[], []]);
  });

  it('holds a press your Mac was too late for to the card it was made on', async () => {
    asks(ASK);
    await sleepWith();
    const [card] = cards();
    const body = { act: 'ask', id: card.id, shown: card.shown, value: 'accept' };
    const caught = async () => {
      const mac = await night.wake({ onHttp: () => new Promise(() => {}) });
      const press = night.act(body);
      await until('the press is on its way', () => mac.received.some(({ type }) => type === 'http_req'));
      await night.sleep(mac);
      assert.equal(await press, 503);
    };
    await caught();
    asks({ ...ASK, why: 'Two of its tests fail.' });
    await readThread();
    assert.equal(await night.act(body), 409, 'the page sends the same press again');
    assert.deepEqual([told(), settledAs()], [[], []]);
    await lookAgain();
    Object.assign(body, { id: cards()[0].id, shown: cards()[0].shown });
    await caught();
    assert.equal(await night.act(body), 200);
    assert.equal(taken().length, 1);
  });

  it('answers an approval once, and an old snapshot never brings it back', async () => {
    thread.start('run-1', 'Go on');
    thread.needs('ap-1');
    const approval = { id: 'ap-1', threadID: 'th-1', threadTitle: 'Tidy up', kind: 'command', summary: 'Run the tests', createdAt: Date.now(), machine: 'server' };
    await sleepWith(night.snapshot({ waiting: { approvals: [approval] } }));
    const waiting = () => phone.rows.filter((row) => row.kind === 'approval').map((row) => row.id);
    assert.deepEqual(waiting(), ['ap-1']);
    const press = (value) => night.act({ act: 'approval', id: 'ap-1', value });
    assert.deepEqual(await Promise.all([press('accept'), press('decline')]), [200, 409]);
    await lookAgain();
    assert.deepEqual(waiting(), [], 'the approval you answered came back');
    const answers = night.t3.rpcLog.filter((call) => call.payload?.type === 'runtime-request.respond');
    assert.equal(answers[0].payload.decision, 'accept');
    assert.deepEqual(night.hub.state.pendingReconcileActions().map((action) => [action.kind, action.id]), [['ignoreApproval', 'ap-1']]);
  });

  it("shows what a subagent asks for under the thread it's part of, and answers the subagent", async () => {
    thread.start('run-1', 'Go on');
    const helpers = [['th-2', 'th-1', 'Check the labels'], ['th-3', 'th-2', 'Check one label'], ['th-4', 'gone', 'Lost']].map(([id, parentThreadId, title]) => {
      const helper = night.thread(id, title);
      helper.shell.lineage = { parentThreadId, relationshipToParent: 'subagent' };
      helper.start(`${id}-run`, 'Go on');
      return helper;
    });
    helpers[0].needs('ap-2');
    helpers[1].needs('q-3', 'user_input');
    helpers[2].needs('ap-4');
    const question = { id: 'question', prompt: 'Which label?', questions: [{ id: 'label', question: 'Which label?', options: [{ label: 'Red', value: 'red' }, { label: 'Blue', value: 'blue' }] }] };
    night.t3.turnItems.set('th-3:turn-item:runtime-request:q-3', question);
    const fromTheMac = { id: 'ap-2', threadID: 'th-1', threadTitle: 'Tidy up', kind: 'command', summary: 'Run the tests', createdAt: Date.now(), machine: 'server' };
    await sleepWith(night.snapshot({ waiting: { approvals: [fromTheMac] } }));

    const waiting = () => phone.rows.filter((row) => ['approval', 'question'].includes(row.kind));
    await phone.until('both requests', () => waiting().length === 2);
    for (const row of waiting()) assert.deepEqual([row.title, row.thread], ['Alpha · Tidy up', 't:th-1@activity'], row.id);
    const open = night.look('t:th-1@threads');
    await open.until('both in the thread, too', () => ['ap-2', 'q-3'].every((id) => open.rows.some((row) => row.id === id)));

    assert.equal(await night.act({ act: 'approval', id: 'ap-2', value: 'accept' }), 200);
    assert.equal(await night.act({ act: 'answer', id: 'q-3', answers: [['blue']] }), 200);
    const answers = night.t3.rpcLog.filter((call) => call.payload?.type === 'runtime-request.respond').map((call) => call.payload);
    assert.deepEqual(answers.map((answer) => [answer.requestId, answer.threadId]), [['ap-2', 'th-2'], ['q-3', 'th-3']]);
    await phone.until('they go', () => waiting().length === 0);
  });

  it('never settles a card when the post-send read is stale or incomplete', async () => {
    asks(ASK);
    await sleepWith();
    const [{ id }] = cards();
    const { t3 } = night.hub;
    const readWhole = t3.readWholeThread.bind(t3);
    const before = structuredClone(await t3.getWholeThread('th-1'));
    let calls = 0;
    t3.readWholeThread = async (threadId) => {
      calls += 1;
      if (calls === 2) {
        const read = await readWhole(threadId);
        for (const key of Object.keys(read)) delete read[key];
        return Object.assign(read, structuredClone(before));
      }
      return readWhole(threadId);
    };
    night.t3.messageTakers.set('th-1', (message) => {
      thread.start(`run-${thread.runs.length + 1}`, formatAskAnswerNote(ASK, true));
      thread.runs.at(-1).userMessageId = message.messageId;
      thread.items.at(-1).messageId = message.messageId;
      thread.end();
    });
    assert.deepEqual(await night.press({ act: 'ask', id, value: 'decline' }), { status: 503, stood: undefined });
    assert.deepEqual(settledAs(), []);
    assert.deepEqual(await night.press({ act: 'ask', id, value: 'decline' }), { status: 409, stood: 'accept' });
    assert.deepEqual(settledAs(), ['accept']);
  });

  it('blocks a read that lacks the activeRunID named in the Mac snapshot', async () => {
    asks(ASK);
    const listed = { 'th-1': { machine: 'server', title: 'Alpha: Tidy up', isWorking: false, lastRunID: 'run-1', activeRunID: 'run-2' } };
    await sleepWith(night.snapshot({ listed, waiting: { reports: [fromTheMac({ ask: ASK })] } }));
    const [{ id }] = cards();
    assert.deepEqual(await night.press({ act: 'ask', id, value: 'accept' }), { status: 409, stood: undefined });
    assert.deepEqual(told(), []);
  });

  it('offers only Ignore on a fallback snapshot approval while getTurnItem is still loading', async () => {
    thread.start('run-1', 'Go on');
    thread.needs('ap-load');
    night.t3.turnItems.set('th-1:turn-item:runtime-request:ap-load', { id: 'ap-load', prompt: 'npm test', nativeItemRef: { driver: 'claudeAgent', nativeId: 'n-load' } });
    night.t3.turnItems.set('th-1:turn-item:provider:claudeAgent:native-item:n-load', { id: 'n-load', type: 'command_execution', input: 'npm test' });
    const release = night.t3.hold('orchestration.getTurnItem');
    const fallback = { id: 'ap-load', threadID: 'th-1', threadTitle: 'Tidy up', kind: 'command', summary: 'Run: Terminal', createdAt: Date.now(), machine: 'server' };
    await night.startHub();
    await night.sleep(await night.wake(), night.snapshot({ waiting: { approvals: [fallback] } }));
    phone = night.look('activity');
    const shown = await phone.until('fallback approval', () => phone.rows.find((row) => row.kind === 'approval' && row.id === 'ap-load'));
    assert.deepEqual(shown.choices.map(({ value }) => value), ['ignore']);
    const forged = night.act({ act: 'approval', id: 'ap-load', shown: shown.shown, value: 'accept' });
    release();
    assert.equal(await forged, 409);
    const ready = await phone.until('loaded approval', () => phone.rows.find((row) => row.kind === 'approval' && row.id === 'ap-load' && row.choices.some(({ value }) => value === 'accept')));
    assert.equal(ready.text, 'Run: npm test');
  });

  it('serializes Ignore with an in-flight Allow on a request card and an approval', async () => {
    asks(ASK);
    await sleepWith();
    const [{ id }] = cards();
    const { t3 } = night.hub;
    const readWhole = t3.readWholeThread.bind(t3);
    let releaseCard;
    const cardGate = new Promise((resolve) => { releaseCard = resolve; });
    let heldCard = false;
    t3.readWholeThread = async (threadId) => {
      if (!heldCard) {
        heldCard = true;
        await cardGate;
      }
      return readWhole(threadId);
    };
    const allow = night.press({ act: 'ask', id, value: 'accept' });
    await until('Allow started reading', () => heldCard);
    const ignore = night.press({ act: 'ask', id, value: 'ignore' });
    releaseCard();
    assert.deepEqual(await Promise.all([allow, ignore]), [{ status: 200, stood: undefined }, { status: 409, stood: 'accept' }]);
    assert.deepEqual(settledAs(), ['accept']);

    thread.start('run-3', 'Next');
    thread.needs('ap-race');
    const apCard = await phone.until('approval card', () => phone.rows.find((row) => row.kind === 'approval' && row.id === 'ap-race'));
    let releaseAp;
    const apGate = new Promise((resolve) => { releaseAp = resolve; });
    let heldAp = false;
    const origRespond = t3.answerRequest.bind(t3);
    t3.answerRequest = async (requestId, makeAnswer) => {
      if (!heldAp) {
        heldAp = true;
        await apGate;
      }
      return origRespond(requestId, makeAnswer);
    };
    const allowAp = night.press({ act: 'approval', id: apCard.id, shown: apCard.shown, value: 'accept' });
    await until('approval Allow started', () => heldAp);
    const ignoreAp = night.press({ act: 'approval', id: apCard.id, shown: apCard.shown, value: 'ignore' });
    releaseAp();
    assert.deepEqual(await Promise.all([allowAp, ignoreAp]), [{ status: 200, stood: undefined }, { status: 409, stood: 'accept' }]);
    const apReconcile = night.hub.state.pendingReconcileActions().filter((a) => a.id === 'ap-race').map((a) => a.value);
    assert.deepEqual(apReconcile, ['accept']);
  });

  it('reports the standing answer without dispatching when another side answered and its run is still active', async () => {
    asks(ASK);
    await sleepWith(night.snapshot({ waiting: { reports: [fromTheMac({ ask: ASK })] } }));
    const [{ id }] = cards();
    thread.start('run-2', formatAskAnswerNote(ASK, true));
    thread.runs.at(-1).userMessageId = ASKED;
    thread.items.at(-1).messageId = ASKED;
    thread.save();
    await until('hub sees active run-2', () => night.hub.t3.threads.get('th-1')?.activeRunId === 'run-2');
    assert.deepEqual(await night.press({ act: 'ask', id, value: 'decline' }), { status: 409, stood: 'accept' });
    assert.deepEqual([told(), settledAs()], [[], ['accept']]);
  });

  it('blocks Do it when a long idea crossing the 300-char boundary or with leading punctuation is withdrawn', async () => {
    const words = 'Sort the letters by date then group them by sender and mark unread items first for quick review every morning'.split(' ');
    const dashed = [...words, ...words, ...words.slice(0, 12)].join(' \u2014 ');
    const plain = [...words, ...words, ...words.slice(0, 12)].join(' ');
    asks({ idea: dashed, why: 'Faster to scan.', size: 'small' });
    await sleepWith();
    const [dashedCard] = cards(['idea']);
    asks({ withdraw: plain });
    await readThread();
    assert.deepEqual(await night.press({ act: 'idea', id: dashedCard.id, shown: dashedCard.shown, value: 'do' }), { status: 409, stood: undefined });
    assert.deepEqual(told(), []);

    const oneWord = 'w'.repeat(305);
    asks({ idea: oneWord, why: 'Long token.', size: 'small' });
    await lookAgain();
    const [wordCard] = cards(['idea']);
    asks({ withdraw: `"${oneWord}"` });
    await readThread();
    assert.deepEqual(await night.press({ act: 'idea', id: wordCard.id, shown: wordCard.shown, value: 'do' }), { status: 409, stood: undefined });
    assert.deepEqual(told(), []);

    const punctWord = `${'\u2014'.repeat(101)}${'w'.repeat(250)}`;
    asks({ idea: punctWord, why: 'Punctuated token.', size: 'small' });
    await lookAgain();
    const [punctCard] = cards(['idea']);
    asks({ withdraw: 'w'.repeat(250) });
    await readThread();
    assert.deepEqual(await night.press({ act: 'idea', id: punctCard.id, shown: punctCard.shown, value: 'do' }), { status: 409, stood: undefined });
    assert.deepEqual(told(), []);

    const padded = `Sort${'\u2014'.repeat(296)}date`;
    asks({ idea: padded, why: 'Padded words.', size: 'small' });
    const paddedRun = thread.shell.latestRunId;
    await lookAgain();
    const [paddedCard] = cards(['idea']);
    asks({ withdraw: 'Sorting date' });
    const afterUnrelated = await night.hub.t3.getWholeThread('th-1');
    const [{ idea: paddedIdea }] = extractRequestsFromReply(`\`\`\`shades-request\n${JSON.stringify({ idea: padded, why: 'Padded words.', size: 'small' })}\n\`\`\``);
    assert.equal(new ThreadRequests('th-1', afterUnrelated).stillAsks(paddedRun, { idea: paddedIdea }), true);
    asks({ withdraw: 'Sort date' });
    await readThread();
    assert.deepEqual(await night.press({ act: 'idea', id: paddedCard.id, shown: paddedCard.shown, value: 'do' }), { status: 409, stood: undefined });
    assert.deepEqual(told(), []);
  });

  it('offers only Ignore on a fallback server approval and read-only on a fallback server question when T3 has no listed threads yet', async () => {
    night.t3.threads.clear();
    const fallback = { id: 'ap-empty', threadID: 'th-1', threadTitle: 'Tidy up', kind: 'command', summary: 'Run: Terminal', createdAt: Date.now(), machine: 'server' };
    const question = {
      id: 'q-empty',
      threadID: 'th-1',
      threadTitle: 'Tidy up',
      text: 'Which size?',
      form: { parts: [{ key: 'size', text: 'Which size?', options: ['Small'], values: ['s'], takesOwnWords: true, picksSeveral: false }] },
      machine: 'server',
    };
    await night.startHub();
    await night.sleep(await night.wake(), night.snapshot({ waiting: { approvals: [fallback], questions: [question] } }));
    assert.equal(night.hub.t3.threads.size, 0);
    phone = night.look('activity');
    const shown = await phone.until('fallback approval', () => phone.rows.find((row) => row.kind === 'approval' && row.id === 'ap-empty'));
    assert.deepEqual(shown.choices.map(({ value }) => value), ['ignore']);
    assert.equal(await night.act({ act: 'approval', id: 'ap-empty', shown: shown.shown, value: 'accept' }), 409);
    const shownQ = await phone.until('fallback question', () => phone.rows.find((row) => row.kind === 'question' && row.id === 'q-empty'));
    assert.deepEqual(shownQ.parts, []);
  });

  it('returns 503 and never settles when an answer read has userMessageId without message text', async () => {
    asks(ASK);
    await sleepWith();
    const [{ id }] = cards();
    const { t3 } = night.hub;
    const readWhole = t3.readWholeThread.bind(t3);
    const stripAnswerText = (read) => {
      const stripped = structuredClone(read);
      stripped.messages = stripped.messages.filter((m) => m.id !== ASKED);
      stripped.turnItems = stripped.turnItems.filter((item) => item.messageId !== ASKED);
      if (!stripped.runs.some((r) => r.userMessageId === ASKED)) {
        stripped.runs.push({ id: 'run-2', ordinal: 2, status: 'completed', userMessageId: ASKED, completedAt: '2026-11-05T04:01:00.000Z' });
      }
      return stripped;
    };

    t3.readWholeThread = async (threadId) => stripAnswerText(await readWhole(threadId));
    assert.deepEqual(await night.press({ act: 'ask', id, value: 'decline' }), { status: 503, stood: undefined });
    assert.deepEqual([told(), settledAs()], [[], []]);

    let calls = 0;
    t3.readWholeThread = async (threadId) => {
      calls += 1;
      const read = await readWhole(threadId);
      return calls === 2 ? stripAnswerText(read) : read;
    };
    night.t3.messageTakers.set('th-1', (message) => {
      thread.start(`run-${thread.runs.length + 1}`, formatAskAnswerNote(ASK, true));
      thread.runs.at(-1).userMessageId = message.messageId;
      thread.items.at(-1).messageId = message.messageId;
      thread.end();
    });
    assert.deepEqual(await night.press({ act: 'ask', id, value: 'decline' }), { status: 503, stood: undefined });
    assert.deepEqual(settledAs(), []);
    assert.deepEqual(await night.press({ act: 'ask', id, value: 'decline' }), { status: 409, stood: 'accept' });
    assert.deepEqual(settledAs(), ['accept']);
  });

  it('checks T3 before settling Ignore queued behind an unsure Allow', async () => {
    asks(ASK);
    await sleepWith();
    const [{ id }] = cards();
    night.t3.mishaps.push('reply lost');
    const allow = night.press({ act: 'ask', id, value: 'accept' });
    const queuedIgnore = night.press({ act: 'ask', id, value: 'ignore' });
    assert.deepEqual(await allow, { status: 503, stood: undefined });
    const queuedResult = await queuedIgnore;
    assert.equal(settledAs().includes('ignore'), false);
    if (queuedResult.status === 503) {
      assert.deepEqual(settledAs(), []);
      await isBackWithT3();
      assert.deepEqual(await night.press({ act: 'ask', id, value: 'ignore' }), { status: 409, stood: 'accept' });
    } else {
      assert.deepEqual(queuedResult, { status: 409, stood: 'accept' });
    }
    assert.deepEqual(settledAs(), ['accept']);

    thread.end();
    const SECOND = { ask: 'Delete the scratch file', why: 'Not needed.' };
    asks(SECOND);
    await lookAgain();
    const [secondCard] = cards();
    night.t3.mishaps.push('message lost');
    assert.deepEqual(await night.press({ act: 'ask', id: secondCard.id, shown: secondCard.shown, value: 'accept' }), { status: 503, stood: undefined });
    await isBackWithT3();
    assert.deepEqual(await night.press({ act: 'ask', id: secondCard.id, shown: secondCard.shown, value: 'ignore' }), { status: 200, stood: undefined });
    assert.deepEqual(settledAs(), ['accept', 'ignore']);
  });

  it('keeps unsure when dispatch fails without a socket drop and post-send or retry reads are stale', async () => {
    asks(ASK);
    await sleepWith();
    const [{ id }] = cards();
    const { t3 } = night.hub;
    const readWhole = t3.readWholeThread.bind(t3);
    const callRpc = t3.call.bind(t3);
    const staleBefore = structuredClone(await t3.getWholeThread('th-1'));

    let returnStale = false;
    t3.readWholeThread = async (threadId) => {
      if (returnStale) return structuredClone(staleBefore);
      return readWhole(threadId);
    };
    let failOnce = true;
    t3.call = async (tag, payload) => {
      if (tag === 'orchestration.dispatchCommand' && failOnce) {
        failOnce = false;
        await callRpc(tag, payload);
        returnStale = true;
        throw new Error('RPC timed out');
      }
      return callRpc(tag, payload);
    };

    assert.deepEqual(await night.press({ act: 'ask', id, value: 'accept' }), { status: 503, stood: undefined });
    assert.deepEqual(settledAs(), []);

    assert.deepEqual(await night.press({ act: 'ask', id, value: 'decline' }), { status: 503, stood: undefined });
    assert.deepEqual(settledAs(), []);

    assert.deepEqual(await night.press({ act: 'ask', id, value: 'ignore' }), { status: 503, stood: undefined });
    assert.deepEqual(settledAs(), []);

    returnStale = false;
    assert.deepEqual(await night.press({ act: 'ask', id, value: 'ignore' }), { status: 409, stood: 'accept' });
    assert.deepEqual(settledAs(), ['accept']);
  });

  it('returns 503 and never settles when answer text is empty with textOmitted true', async () => {
    asks(ASK);
    await sleepWith();
    const [{ id }] = cards();
    const { t3 } = night.hub;
    const readWhole = t3.readWholeThread.bind(t3);
    const omitAnswer = (read) => {
      const copy = structuredClone(read);
      let hadMsg = false;
      for (const m of copy.messages) {
        if (m.id === ASKED) { m.text = ''; m.textOmitted = true; hadMsg = true; }
      }
      if (!hadMsg) copy.messages.push({ id: ASKED, runId: 'run-2', role: 'user', text: '', textOmitted: true });
      for (const item of copy.turnItems) {
        if (item.messageId === ASKED) { item.text = ''; item.textOmitted = true; }
      }
      if (!copy.runs.some((r) => r.userMessageId === ASKED)) {
        copy.runs.push({ id: 'run-2', ordinal: 2, status: 'completed', userMessageId: ASKED, completedAt: '2026-11-05T04:01:00.000Z' });
      }
      return copy;
    };

    t3.readWholeThread = async (threadId) => omitAnswer(await readWhole(threadId));
    assert.deepEqual(await night.press({ act: 'ask', id, value: 'decline' }), { status: 409, stood: undefined });
    assert.deepEqual([told(), settledAs()], [[], []]);

    let calls = 0;
    t3.readWholeThread = async (threadId) => {
      calls += 1;
      const read = await readWhole(threadId);
      return calls === 2 ? omitAnswer(read) : read;
    };
    night.t3.messageTakers.set('th-1', (message) => {
      thread.start(`run-${thread.runs.length + 1}`, formatAskAnswerNote(ASK, true));
      thread.runs.at(-1).userMessageId = message.messageId;
      thread.items.at(-1).messageId = message.messageId;
      thread.end();
    });
    assert.deepEqual(await night.press({ act: 'ask', id, value: 'decline' }), { status: 503, stood: undefined });
    assert.deepEqual(settledAs(), []);
    assert.deepEqual(await night.press({ act: 'ask', id, value: 'decline' }), { status: 409, stood: 'accept' });
    assert.deepEqual(settledAs(), ['accept']);
  });

  it('refuses request cards and approvals after T3 reconnect until the fresh shell snapshot lands', async () => {
    asks(ASK);
    const other = night.thread('th-2', 'Alpha: Approve');
    other.start('run-1', 'Go on');
    other.needs('ap-reconn');
    await sleepWith();
    const [askCard] = cards();
    const apCard = await phone.until('approval card', () => phone.rows.find((row) => row.kind === 'approval' && row.id === 'ap-reconn'));

    const releaseShell = night.t3.hold('orchestration.subscribeShell');
    night.t3.hangUp();
    await until('hub disconnects from T3', () => !night.hub.t3.connected);
    await until('hub reconnects to T3', () => night.hub.t3.connected);
    assert.equal(night.hub.t3.shellFresh, false);

    assert.deepEqual(await night.press({ act: 'ask', id: askCard.id, shown: askCard.shown, value: 'accept' }), { status: 503, stood: undefined });
    assert.deepEqual(await night.press({ act: 'approval', id: apCard.id, shown: apCard.shown, value: 'accept' }), { status: 503, stood: undefined });
    assert.deepEqual([told(), responses()], [[], []]);

    releaseShell();
    await until('fresh post-reconnect shell snapshot arrives', () => night.hub.t3.shellFresh);
    assert.deepEqual(await night.press({ act: 'ask', id: askCard.id, shown: askCard.shown, value: 'accept' }), { status: 200, stood: undefined });
    assert.deepEqual(await night.press({ act: 'approval', id: apCard.id, shown: apCard.shown, value: 'accept' }), { status: 200, stood: undefined });
    assert.deepEqual([told().length, responses().length], [1, 1]);
  });

  it('offers only Ignore on stacked generic approval prompts and rejects empty approval IDs with 409', async () => {
    thread.start('run-1', 'Go on');
    night.t3.turnItems.set('th-1:turn-item:runtime-request:ap-patch', {
      id: 'item-patch',
      prompt: 'Use the CustomPatcher tool',
      nativeItemRef: { driver: 'claudeAgent', nativeId: 'n-patch' },
    });
    night.t3.turnItems.set('th-1:turn-item:provider:claudeAgent:native-item:n-patch', {
      id: 'n-patch',
      type: 'file_change',
      toolName: 'CustomPatcher',
    });
    thread.needs('ap-patch', 'file-change');
    await sleepWith();
    const apCard = await phone.until('generic custom-tool approval', () => phone.rows.find((row) => row.kind === 'approval' && row.id === 'ap-patch'));
    assert.deepEqual(apCard.choices.map(({ value }) => value), ['ignore']);
    assert.deepEqual(await night.press({ act: 'approval', id: apCard.id, shown: apCard.shown, value: 'accept' }), { status: 409, stood: undefined });
    assert.deepEqual(await night.press({ act: 'approval', id: '', shown: apCard.shown, value: 'accept' }), { status: 409, stood: undefined });
    assert.deepEqual(responses(), []);
  });

  it('never rebinds a Mac card with a missing or legacy run ID to an earlier run', async () => {
    asks(ASK);
    const futureRun = {
      id: 'mac-future',
      request: requestOf('run-2', 'ask', ASK.ask),
      threadID: 'th-1',
      threadTitle: 'Tidy up',
      kind: 'decision',
      text: ASK.ask,
      ask: { ...ASK, readFromWords: false },
      at: 1,
      machine: 'server',
    };
    const legacyCard = {
      id: 'c1',
      request: requestOf('card-c1', 'ask', ASK.ask),
      threadID: 'th-1',
      threadTitle: 'Tidy up',
      kind: 'decision',
      text: ASK.ask,
      ask: { ...ASK, readFromWords: false },
      at: 1,
      machine: 'server',
    };
    await sleepWith(night.snapshot({
      listed: { 'th-1': { machine: 'server', title: 'Alpha: Tidy up', isWorking: false, lastRunID: 'run-1' } },
      waiting: { reports: [futureRun, legacyCard] },
    }));
    for (const id of ['mac-future', 'c1']) {
      const card = cards().find((row) => row.id === id);
      assert.ok(card, id);
      assert.deepEqual(await night.press({ act: 'ask', id, shown: card.shown, value: 'accept' }), { status: 409, stood: undefined }, id);
      await phone.until(`only Ignore for ${id}`, () => {
        const now = cards().find((row) => row.id === id);
        return now && now.choices.length === 1 && now.choices[0].value === 'ignore';
      });
    }
    assert.deepEqual(told(), []);
  });

  it('never settles a card from a spoilt read with wrong thread.id or invalid/gapped run ordinals', async () => {
    asks(ASK);
    await sleepWith();
    const [firstCard] = cards();
    assert.deepEqual(await night.press({ act: 'ask', id: firstCard.id, shown: firstCard.shown, value: 'accept' }), { status: 200, stood: undefined });
    thread.end();
    asks(ASK);
    await lookAgain();
    const [reaskCard] = cards();
    assert.ok(reaskCard && reaskCard.id !== firstCard.id);
    const reaskRequest = requestOf('run-3', 'ask', ASK.ask);
    const { t3 } = night.hub;
    const readWhole = t3.readWholeThread.bind(t3);
    const beforeSettled = settledAs().length;
    const beforeTold = told().length;

    const realWhole = structuredClone(await readWhole('th-1'));
    const cases = [
      ['wrong thread.id', (copy) => {
        copy.thread.id = 'th-other';
        copy.messages.push({ id: reaskRequest, runId: 'run-3', role: 'user', text: formatAskAnswerNote(ASK, true) });
      }],
      ['missing thread', (copy) => {
        delete copy.thread;
        copy.messages.push({ id: reaskRequest, runId: 'run-3', role: 'user', text: formatAskAnswerNote(ASK, true) });
      }],
      ['wrong message threadId', (copy) => {
        copy.messages.push({ id: reaskRequest, threadId: 'th-other', runId: 'run-3', role: 'user', text: formatAskAnswerNote(ASK, true) });
      }],
      ['gapped ordinals', (copy) => {
        copy.runs[1].ordinal = 4;
      }],
      ['missing ordinals and swapped runs', (copy) => {
        for (const run of copy.runs) delete run.ordinal;
        const [a, b] = [copy.runs[1], copy.runs[2]];
        copy.runs[1] = b;
        copy.runs[2] = a;
      }],
      ['duplicate ordinals', (copy) => {
        copy.runs[2].ordinal = 1;
      }],
    ];

    for (const [label, spoil] of cases) {
      delete t3.readWholeThread;
      await t3.getWholeThread('th-1');
      let reads = 0;
      const bad = structuredClone(realWhole);
      spoil(bad);
      t3.readWholeThread = async () => {
        reads += 1;
        return structuredClone(bad);
      };
      assert.deepEqual(await night.press({ act: 'ask', id: reaskCard.id, shown: reaskCard.shown, value: 'decline' }), { status: 409, stood: undefined }, label);
      assert.equal(reads, 1, label);
      assert.equal(settledAs().length, beforeSettled, label);
      assert.equal(told().length, beforeTold, label);
    }
    delete t3.readWholeThread;
  });

  it('shows Codex approval with whitespace-only or hidden-char-only reason as Ignore-only and refuses accept', async () => {
    thread.start('run-1', 'Go on');
    for (const [id, reason] of [['ap-codex-ws', '   '], ['ap-codex-zw', '\u200b']]) {
      night.t3.turnItems.set(`th-1:turn-item:runtime-request:${id}`, {
        id: `item-${id}`,
        prompt: 'npm test',
        reason,
        nativeItemRef: { driver: 'codex', nativeId: `n-${id}` },
      });
      night.t3.turnItems.set(`th-1:turn-item:provider:codex:native-item:n-${id}`, {
        id: `n-${id}`,
        type: 'command_execution',
      });
    }
    thread.needs('ap-codex-ws', 'command');
    await sleepWith();
    for (const id of ['ap-codex-ws', 'ap-codex-zw']) {
      if (id === 'ap-codex-zw') thread.needs(id, 'command');
      const apCard = await phone.until(`codex approval ${id}`, () => phone.rows.find((row) => row.kind === 'approval' && row.id === id));
      assert.equal(apCard.text, 'Run a command\nCodex says: npm test', id);
      assert.deepEqual(apCard.choices.map(({ value }) => value), ['ignore'], id);
      assert.deepEqual(await night.press({ act: 'approval', id: apCard.id, shown: apCard.shown, value: 'accept' }), { status: 409, stood: undefined }, id);
    }
    assert.deepEqual(responses(), []);
  });

  it('never settles from spoilt reads with non-user roles, foreign threadId, duplicate ids, orphaned or subagent user_message, assistant messageId collision, corrupt timestamps, or streaming answers', async () => {
    asks(ASK);
    await sleepWith();
    const [card] = cards();
    const { t3 } = night.hub;
    const readWhole = t3.readWholeThread.bind(t3);
    const cases = [
      ['system role', 409, (real) => {
        real.messages.push({ id: ASKED, runId: 'run-1', role: 'system', text: formatAskAnswerNote(ASK, true) });
      }],
      ['tool role', 409, (real) => {
        real.messages.push({ id: ASKED, runId: 'run-1', role: 'tool', text: formatAskAnswerNote(ASK, true) });
      }],
      ['undefined role', 409, (real) => {
        real.messages.push({ id: ASKED, runId: 'run-1', text: formatAskAnswerNote(ASK, true) });
      }],
      ['foreign threadId', 409, (real) => {
        real.messages.push({ id: ASKED, threadId: 'th-other', runId: 'run-1', role: 'user', text: formatAskAnswerNote(ASK, true) });
      }],
      ['duplicate message id', 409, (real) => {
        real.messages.push({ id: ASKED, runId: 'run-1', role: 'user', text: formatAskAnswerNote(ASK, true) });
        real.messages.push({ id: ASKED, runId: 'run-1', role: 'user', text: formatAskAnswerNote(ASK, true) });
      }],
      ['orphaned user_message turnItem without messages row', 503, (real) => {
        const nextOrd = real.turnItems.at(-1).ordinal + 1;
        real.turnItems.push({ id: 'u-orphan', ordinal: nextOrd, type: 'user_message', runId: 'run-1', messageId: ASKED, parentItemId: null, text: formatAskAnswerNote(ASK, true) });
      }],
      ['subagent user_message with parentItemId', 409, (real) => {
        const nextOrd = real.turnItems.at(-1).ordinal + 1;
        real.turnItems.push({ id: 'u-subagent', ordinal: nextOrd, type: 'user_message', runId: 'run-1', messageId: ASKED, parentItemId: 'tool-1', text: formatAskAnswerNote(ASK, true) });
      }],
      ['assistant_message sharing answer messageId', 409, (real) => {
        const nextOrd = real.turnItems.at(-1).ordinal + 1;
        real.turnItems.push({
          id: 'a-spoof',
          ordinal: nextOrd,
          type: 'assistant_message',
          runId: 'run-1',
          messageId: ASKED,
          parentItemId: null,
          streaming: false,
          startedAt: '2026-11-05T04:01:00.000Z',
          updatedAt: '2026-11-05T04:01:00.000Z',
          text: formatAskAnswerNote(ASK, true),
        });
      }],
      ['corrupt user createdAt and zero ordinal', 409, (real) => {
        real.runs[0].ordinal = 0;
        real.messages.push({ id: ASKED, runId: 'run-1', role: 'user', createdAt: 'not-a-date', text: formatAskAnswerNote(ASK, true) });
      }],
      ['streaming user message paired with non-streaming turnItem', 409, (real) => {
        const nextOrd = real.turnItems.at(-1).ordinal + 1;
        real.messages.push({ id: ASKED, runId: 'run-1', role: 'user', streaming: true, text: formatAskAnswerNote(ASK, true) });
        real.turnItems.push({ id: 'u-stream-pair', ordinal: nextOrd, type: 'user_message', runId: 'run-1', messageId: ASKED, text: formatAskAnswerNote(ASK, true) });
      }],
    ];
    for (const [label, expectedStatus, spoil] of cases) {
      delete t3.readWholeThread;
      await t3.getWholeThread('th-1');
      let reads = 0;
      t3.readWholeThread = async (threadId) => {
        reads += 1;
        const real = await readWhole(threadId);
        spoil(real);
        return real;
      };
      assert.deepEqual(await night.press({ act: 'ask', id: card.id, shown: card.shown, value: 'decline' }), { status: expectedStatus, stood: undefined }, label);
      assert.equal(reads, 1, label);
      assert.deepEqual(settledAs(), [], label);
      assert.deepEqual(told(), [], label);
    }
    delete t3.readWholeThread;
  });

  it('survives transient spoilt reads without poisoning cache or hiding cards, and succeeds once T3 recovers', async () => {
    asks(ASK);
    await sleepWith();
    const [card] = cards();
    const { t3 } = night.hub;
    const readWhole = t3.readWholeThread.bind(t3);
    const transients = [
      ['foreign threadId message', 409, (real) => {
        real.messages.push({ id: ASKED, threadId: 'th-other', runId: 'run-1', role: 'user', text: formatAskAnswerNote(ASK, true) });
      }],
      ['streaming true user message', 409, (real) => {
        real.messages.push({ id: ASKED, runId: 'run-1', role: 'user', streaming: true, text: formatAskAnswerNote(ASK, true) });
      }],
      ['gapped 1 and 99 withdraw', 409, (real) => {
        const nextOrd = real.turnItems.at(-1).ordinal + 1;
        real.runs.push({ id: 'run-99', ordinal: 99, status: 'completed', userMessageId: 'm-99', completedAt: '2026-11-05T04:01:00.000Z' });
        real.messages.push({ id: 'm-99', runId: 'run-99', role: 'user', text: 'Never mind' });
        real.messages.push({ id: 'm-a-99', runId: 'run-99', role: 'assistant', text: block({ withdraw: ASK.ask }) });
        real.turnItems.push({ id: 'u-99', ordinal: nextOrd, type: 'user_message', runId: 'run-99', messageId: 'm-99', text: 'Never mind' });
        real.turnItems.push({
          id: 'a-99',
          ordinal: nextOrd + 1,
          type: 'assistant_message',
          runId: 'run-99',
          messageId: 'm-a-99',
          parentItemId: null,
          streaming: false,
          startedAt: '2026-11-05T04:01:00.000Z',
          updatedAt: '2026-11-05T04:01:00.000Z',
          text: block({ withdraw: ASK.ask }),
        });
      }],
    ];
    for (const [label, expectedStatus, spoil] of transients) {
      t3.readWholeThread = async (threadId) => {
        const real = await readWhole(threadId);
        spoil(real);
        return real;
      };
      assert.deepEqual(await night.press({ act: 'ask', id: card.id, shown: card.shown, value: 'accept' }), { status: expectedStatus, stood: undefined }, label);
      assert.deepEqual(settledAs(), [], label);
      assert.deepEqual(told(), [], label);
      assert.ok(cards().some((row) => row.id === card.id), `card stayed visible after ${label}`);
    }
    delete t3.readWholeThread;
    assert.deepEqual(await night.press({ act: 'ask', id: card.id, shown: card.shown, value: 'accept' }), { status: 200, stood: undefined });
    assert.equal(taken().length, 1);
  });

  it('never poisons cache from empty-cache spoilt whole read, late spoilt whole read, or wrong-thread short read', async () => {
    asks(ASK);
    await night.startHub();
    await night.sleep(await night.wake(), night.snapshot({
      waiting: { reports: [fromTheMac({ ask: ASK })] },
    }));
    const { t3 } = night.hub;
    phone = night.look('activity');
    await phone.until('Mac card before first read', () => cards().length === 1);

    const readWhole = t3.readWholeThread.bind(t3);
    t3.readWholeThread = async (threadId) => {
      const real = await readWhole(threadId);
      real.messages.push({ id: ASKED, runId: 'run-1', role: 'user', streaming: true, text: formatAskAnswerNote(ASK, true) });
      return real;
    };
    await t3.getWholeThread('th-1');
    assert.equal(t3.startOfRead(t3.cardProjections.get('th-1')).isSpoiltWhole, true);
    assert.equal(t3.cardProjections.get('th-1').messages.length, 0);
    await phone.until('Ignore-only after empty-cache spoilt whole read', () => cards()[0]?.choices.map(({ value }) => value).join() === 'ignore');

    delete t3.readWholeThread;
    await t3.getThreadProjection('th-1');
    assert.equal(t3.startOfRead(t3.cardProjections.get('th-1')).isSpoiltWhole, false);
    assert.equal(t3.startOfRead(t3.cardProjections.get('th-1')).isWhole, false);
    await phone.until('answerable again after clean short read', () => cards()[0]?.choices.length === 3);

    const lateWhole = t3.readWholeThread('th-1');
    const spoiltLate = await lateWhole;
    spoiltLate.messages.push({ id: ASKED, runId: 'run-1', role: 'user', streaming: true, text: formatAskAnswerNote(ASK, true) });
    await t3.getThreadProjection('th-1');
    const beforeLate = t3.cardProjections.get('th-1');
    t3.keepThreadProjection('th-1', spoiltLate);
    assert.equal(t3.cardProjections.get('th-1'), beforeLate);

    const readShort = t3.readThreadProjection.bind(t3);
    t3.readThreadProjection = async (threadId) => {
      const wrong = await readShort(threadId);
      wrong.thread = { ...wrong.thread, id: 'th-other' };
      wrong.messages.push({ id: ASKED, runId: 'run-1', role: 'user', text: formatAskAnswerNote(ASK, true) });
      return wrong;
    };
    await t3.getThreadProjection('th-1');
    assert.equal(t3.cardProjections.get('th-1'), beforeLate);
    delete t3.readThreadProjection;

    const [ready] = cards();
    assert.deepEqual(await night.press({ act: 'ask', id: ready.id, shown: ready.shown, value: 'accept' }), { status: 200, stood: undefined });
    assert.equal(taken().length, 1);
  });

  it('shows legacy card- and missing-request Mac cards as Ignore-only before any read finishes', async () => {
    asks(ASK);
    const legacy = { ...fromTheMac({ ask: ASK }), id: 'legacy-1', request: requestOf('card-legacy-1', 'ask', ASK.ask) };
    const nameless = { ...fromTheMac({ ask: { ask: 'Ship the fix', why: 'Tests pass.' } }), id: 'nameless-1', request: undefined };
    await night.startHub();
    await night.sleep(await night.wake(), night.snapshot({ waiting: { reports: [legacy, nameless] } }));
    phone = night.look('activity');
    await phone.until('both Mac cards shown', () => cards().length === 2);
    for (const id of ['legacy-1', 'nameless-1']) {
      const shown = cards().find((row) => row.id === id);
      assert.deepEqual(shown.choices.map(({ value }) => value), ['ignore'], id);
      assert.deepEqual(await night.press({ act: 'ask', id: shown.id, shown: shown.shown, value: 'accept' }), { status: 409, stood: undefined }, id);
    }
    assert.deepEqual(told(), []);
  });

  it('shows wrapped empty shell and generic custom-tool approvals as Ignore-only and refuses accept', async () => {
    thread.start('run-1', 'Go on');
    night.t3.turnItems.set('th-1:turn-item:runtime-request:ap-empty-shell', {
      id: 'item-empty-shell',
      prompt: 'Terminal',
      nativeItemRef: { driver: 'claudeAgent', nativeId: 'n-empty-shell' },
    });
    night.t3.turnItems.set('th-1:turn-item:provider:claudeAgent:native-item:n-empty-shell', {
      id: 'n-empty-shell',
      type: 'command_execution',
      input: "/bin/zsh -lc ''",
    });
    night.t3.turnItems.set('th-1:turn-item:runtime-request:ap-custom-colon', {
      id: 'item-custom-colon',
      prompt: 'CustomTool: run command',
      toolName: 'CustomTool',
      nativeItemRef: { driver: 'claudeAgent', nativeId: 'n-custom-colon' },
    });
    night.t3.turnItems.set('th-1:turn-item:provider:claudeAgent:native-item:n-custom-colon', {
      id: 'n-custom-colon',
      type: 'command_execution',
    });
    thread.needs('ap-empty-shell', 'command');
    await sleepWith();
    for (const id of ['ap-empty-shell', 'ap-custom-colon']) {
      if (id === 'ap-custom-colon') thread.needs(id, 'command');
      const apCard = await phone.until(`generic approval ${id}`, () => phone.rows.find((row) => row.kind === 'approval' && row.id === id));
      assert.deepEqual(apCard.choices.map(({ value }) => value), ['ignore'], id);
      assert.deepEqual(await night.press({ act: 'approval', id: apCard.id, shown: apCard.shown, value: 'accept' }), { status: 409, stood: undefined }, id);
    }
    assert.deepEqual(responses(), []);
  });

  it('never reuses an uncertain idea entry across another kind or wrong card ID', async () => {
    asks(IDEA);
    await sleepWith();
    const [ideaCard] = cards(['idea']);
    assert.ok(ideaCard);
    night.t3.mishaps.push('reply lost');
    assert.deepEqual(await night.press({ act: 'idea', id: ideaCard.id, shown: ideaCard.shown, value: 'do' }), { status: 503, stood: undefined });
    await isBackWithT3();
    assert.deepEqual(await night.press({ act: 'choose', id: ideaCard.id, shown: ideaCard.shown, value: '0' }), { status: 409, stood: undefined });
    assert.deepEqual(await night.press({ act: 'ask', id: ideaCard.id, shown: ideaCard.shown, value: 'ignore' }), { status: 409, stood: undefined });
    assert.deepEqual(await night.press({ act: 'idea', id: 'wrong-id', shown: ideaCard.shown, value: 'do' }), { status: 409, stood: undefined });
    assert.deepEqual(settledAs(), []);
    assert.deepEqual(await night.press({ act: 'idea', id: ideaCard.id, shown: ideaCard.shown, value: 'no' }), { status: 409, stood: 'do' });
    assert.deepEqual(settledAs(), ['do']);
  });

  it('blocks pre-send dispatch when an assistant message is streaming, and confirms post-send when the newly started run is already streaming', async () => {
    asks(ASK);
    await sleepWith();
    const [card] = cards();
    const { t3 } = night.hub;
    const readWhole = t3.readWholeThread.bind(t3);

    t3.readWholeThread = async (threadId) => {
      const real = await readWhole(threadId);
      const reply = real.messages.find((message) => message.role === 'assistant');
      reply.streaming = true;
      return real;
    };
    assert.deepEqual(await night.press({ act: 'ask', id: card.id, shown: card.shown, value: 'accept' }), { status: 409, stood: undefined });
    assert.deepEqual(told(), []);
    assert.deepEqual(settledAs(), []);

    delete t3.readWholeThread;
    await t3.getWholeThread('th-1');
    night.t3.messageTakers.set('th-1', (message) => {
      thread.start(`run-${thread.runs.length + 1}`, message.text);
      thread.runs.at(-1).userMessageId = message.messageId;
      thread.items.at(-1).messageId = message.messageId;
      const nextOrd = thread.items.reduce((max, item) => (Number.isInteger(item.ordinal) ? Math.max(max, item.ordinal) : max), -1) + 1;
      thread.items.push({
        id: 'a-live',
        ordinal: nextOrd,
        type: 'assistant_message',
        runId: thread.runs.at(-1).id,
        messageId: 'm-live',
        parentItemId: null,
        streaming: true,
        startedAt: '2026-11-05T04:01:00.000Z',
        updatedAt: '2026-11-05T04:01:00.000Z',
        text: 'On it...',
      });
      thread.save();
    });
    const postReadWhole = t3.readWholeThread.bind(t3);
    t3.readWholeThread = async (threadId) => {
      const real = await postReadWhole(threadId);
      const liveMessage = real.messages.find((message) => message.id === 'm-live');
      if (liveMessage) {
        liveMessage.text = 'On';
        liveMessage.streaming = true;
      }
      return real;
    };
    assert.deepEqual(await night.press({ act: 'ask', id: card.id, shown: card.shown, value: 'accept' }), { status: 200, stood: undefined });
    assert.equal(taken().length, 1);
    delete t3.readWholeThread;
  });

  it('taints conflicting runIds on an AnswerID across messages, turnItems, and runs without settling or hiding cards', async () => {
    asks(ASK);
    thread.start('run-2', 'Check again');
    thread.say('Still working.');
    thread.end();
    thread.start('run-3', 'Ask again');
    thread.say(`Ready again.\n\n${block(ASK)}`);
    thread.end();
    thread.start('run-4', 'Follow up');
    thread.say('Done.');
    thread.end();
    const run1Ask = requestOf('run-1', 'ask', ASK.ask);
    const run3Ask = requestOf('run-3', 'ask', ASK.ask);
    await sleepWith(night.snapshot({
      waiting: { reports: [{ ...fromTheMac({ ask: ASK }), request: run3Ask }] },
    }));
    const [card] = cards();
    assert.ok(card);
    const { t3 } = night.hub;
    const readWhole = t3.readWholeThread.bind(t3);
    const allow = formatAskAnswerNote(ASK, true);

    const conflicts = [
      ['exact messages run-2 vs turnItems run-3', (real) => {
        const nextOrd = real.turnItems.at(-1).ordinal + 1;
        real.messages.push({ id: run3Ask, runId: 'run-2', role: 'user', text: allow });
        real.turnItems.push({ id: 'u-conflict-r3', ordinal: nextOrd, type: 'user_message', runId: 'run-3', messageId: run3Ask, text: allow });
      }],
      ['older asking split across run-2 and run-4 never settles run-3', (real) => {
        const nextOrd = real.turnItems.at(-1).ordinal + 1;
        real.messages.push({ id: run1Ask, runId: 'run-2', role: 'user', text: allow });
        real.turnItems.push({ id: 'u-conflict-r4', ordinal: nextOrd, type: 'user_message', runId: 'run-4', messageId: run1Ask, text: allow });
      }],
      ['runs run-3 userMessageId vs messages and turnItems run-2', (real) => {
        const nextOrd = real.turnItems.at(-1).ordinal + 1;
        real.runs.find((r) => r.id === 'run-3').userMessageId = run3Ask;
        real.messages.push({ id: run3Ask, runId: 'run-2', role: 'user', text: allow });
        real.turnItems.push({ id: 'u-conflict-run3', ordinal: nextOrd, type: 'user_message', runId: 'run-2', messageId: run3Ask, text: allow });
      }],
    ];
    for (const [label, spoil] of conflicts) {
      t3.readWholeThread = async (threadId) => {
        const real = await readWhole(threadId);
        spoil(real);
        return real;
      };
      assert.deepEqual(await night.press({ act: 'ask', id: card.id, shown: card.shown, value: 'decline' }), { status: 409, stood: undefined }, label);
      assert.deepEqual(settledAs(), [], label);
      assert.deepEqual(told(), [], label);
      assert.ok(cards().some((row) => row.id === card.id), `card stayed visible after ${label}`);
    }
    delete t3.readWholeThread;
  });

  it('preserves streaming assistant metadata and short-read answer taints in wordsAndSteps without leaking subagent rows', async () => {
    asks(ASK);
    await sleepWith();
    const [card] = cards();
    const { t3 } = night.hub;
    const readShort = t3.readThreadProjection.bind(t3);
    const readWhole = t3.readWholeThread.bind(t3);
    const allow = formatAskAnswerNote(ASK, true);

    t3.readWholeThread = async (threadId) => {
      const real = await readWhole(threadId);
      real.messages.find((m) => m.role === 'assistant').streaming = true;
      return real;
    };
    await t3.getWholeThread('th-1');
    await phone.until('Ignore-only while assistant message streams', () => cards()[0]?.choices.map(({ value }) => value).join() === 'ignore');

    delete t3.readWholeThread;
    await t3.getThreadProjection('th-1');
    await phone.until('answerable again once assistant streaming ends', () => cards()[0]?.choices.length === 3);

    t3.readThreadProjection = async (threadId) => {
      const real = await readShort(threadId);
      const nextOrd = real.turnItems.at(-1).ordinal + 1;
      real.messages.push({ id: ASKED, runId: 'run-1', role: 'user', text: allow });
      real.messages.push({ id: ASKED, runId: 'run-1', role: 'assistant', text: 'Secret assistant text' });
      real.turnItems.push({ id: 'u-sub-collide', ordinal: nextOrd, type: 'user_message', runId: 'run-1', parentItemId: 'sub-1', messageId: ASKED, text: 'Secret subagent text' });
      return real;
    };
    await t3.getThreadProjection('th-1');
    const cached = t3.cardProjections.get('th-1');
    assert.ok(cached.messages.some((m) => m.id === ASKED && m.role === 'assistant' && m.text === ''));
    assert.ok(cached.turnItems.some((i) => i.id === 'u-sub-collide' && i.parentItemId === 'sub-1' && i.text === ''));
    assert.ok(cards().some((row) => row.id === card.id), 'colliding short read never hides unanswered card');
    delete t3.readThreadProjection;
  });

  it('never overwrites projections with a spoilt whole read after a routine short read', async () => {
    asks(ASK);
    await sleepWith();
    const { t3 } = night.hub;
    await t3.getThreadProjection('th-1');
    const before = t3.projections.get('th-1');
    assert.ok(before.turnItems.length > 0);
    let emitted = 0;
    const onProjection = () => { emitted += 1; };
    t3.on('projection', onProjection);
    const readWhole = t3.readWholeThread.bind(t3);
    t3.readWholeThread = async (threadId) => {
      const real = await readWhole(threadId);
      real.messages = null;
      real.runs = [];
      real.turnItems = [];
      return real;
    };
    await t3.getWholeThread('th-1');
    t3.off('projection', onProjection);
    delete t3.readWholeThread;
    assert.equal(t3.projections.get('th-1'), before);
    assert.equal(t3.projections.get('th-1').turnItems.length, before.turnItems.length);
    assert.equal(emitted, 0);
  });
});

describe('What the phone hub keeps about your answers', () => {
  const stateIn = (dir) => new HubState({ stateDir: dir, bridgeToken: 'b' });

  it('still opens when a part of what it kept is damaged, and keeps the rest', () => {
    const good = { id: 'change-1', kind: 'ignoreAsk', request: ASKED, at: 1, value: 'accept' };
    for (const saved of [
      { actions: [null, 5, 'x', {}, ['a'], good], refused: 'abc' },
      { actions: [good], refused: { [ASKED]: 'two' }, takenSince: 5 },
      { actions: [{ ...good, rows: [null, 5] }], refused: [], takenSince: { a: 1 } },
      { actions: [good, { id: 3, kind: 'ignoreAsk' }], takenSince: [null, { ...good, id: 'cleared', rows: 'x' }] },
    ]) {
      const dir = makeTempDir();
      fs.writeFileSync(path.join(dir, 'reconcile.json'), JSON.stringify(saved));
      const state = stateIn(dir);
      assert.ok(state.handled().requests.has(ASKED), JSON.stringify(saved));
      state.noteRefusedTry(ASKED, 2);
      state.ackReconcileActions(['change-1']);
      assert.equal(stateIn(dir).refusedTries(ASKED), 2);
      assert.deepEqual(stateIn(dir).pendingReconcileActions(), []);
    }
    for (const saved of ['[]', 'null', '{"actions":{}}', '{"act']) {
      const dir = makeTempDir();
      fs.writeFileSync(path.join(dir, 'reconcile.json'), saved);
      assert.deepEqual(stateIn(dir).pendingReconcileActions(), []);
      assert.equal(stateIn(dir).handled().requests.size, 0);
    }
  });

  it('goes by what your Mac says next once it has heard a press, however little time has passed', () => {
    const dir = makeTempDir();
    const state = new HubState({ stateDir: dir, bridgeToken: 'b', now: () => 1 });
    state.syncSnapshot({ syncedAt: 1 });
    state.recordReconcileAction({ kind: 'doneReport', id: 'decision-1', shown: 'as it was', pressed: 'as it was' });
    state.ackReconcileActions(state.pendingReconcileActions().map(({ key }) => key));
    const isHidden = (from) => from.handled().hides({ id: 'decision-1', kind: 'decision', shown: 'as it was', at: 1 });
    assert.deepEqual([state, stateIn(dir)].map(isHidden), [true, true]);
    state.syncSnapshot({ syncedAt: 1 });
    assert.deepEqual([state, stateIn(dir)].map(isHidden), [false, false]);
  });

  it('keeps a press on a row your Mac has not heard, when it has heard an earlier one on it', () => {
    const state = stateIn(makeTempDir());
    const [first, second] = ['first', 'second'].map((shown) => state.recordReconcileAction({ kind: 'doneReport', id: 'decision-1', shown, pressed: shown }));
    state.ackReconcileActions([first.key]);
    assert.deepEqual(state.pendingReconcileActions().map((action) => action.key), [second.key]);
    const { hides } = state.handled();
    assert.deepEqual(['first', 'second', 'third'].map((shown) => hides({ id: 'decision-1', kind: 'decision', shown, at: 1 })), [true, true, false]);
  });
});
