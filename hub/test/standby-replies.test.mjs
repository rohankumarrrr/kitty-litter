import assert from 'node:assert/strict';
import { afterEach, beforeEach, describe, it, mock } from 'node:test';
import { answerIdOf } from '../src/answers.mjs';
import { requestsOf } from '../src/cards.mjs';
import { SteadyLines } from '../src/steady-lines.mjs';
import { parseTranscript, T3Client } from '../src/t3.mjs';
import { Transcripts } from '../src/transcripts.mjs';
import { latestRowsOf } from './helpers.mjs';
import { startStandby, until } from './standby.mjs';

const THREAD = 't:th-1@threads';

describe('Replies while the Mac sleeps', () => {
  let night;
  let thread;

  beforeEach(async () => {
    night = await startStandby({ rereadMs: 20 });
    thread = night.thread('th-1', 'Alpha: Tidy up');
    thread.start('run-1', 'Tidy up');
    thread.say('The first reply.');
    thread.end();
    await night.startHub();
  });

  afterEach(async () => {
    await night.stop();
  });

  const askedFor = (tag, threadId) => night.t3.rpcLog.filter((call) => call.tag === tag && call.payload.threadId === threadId);
  const readsOf = (threadId) => askedFor('orchestration.getThreadProjection', threadId).length + askedFor('orchestration.subscribeThread', threadId).length;
  const said = (id, kind, speaker, text, at) => ({ id, exchangeID: id, kind, speaker, text, at });
  const whatTheMacHas = (messages, changes = {}) => night.snapshot({
    threads: {
      'th-1': { id: 'th-1', title: 'Alpha: Tidy up', machine: 'server', ownerId: '/kittens/alpha', home: 'c:/kittens/alpha', hasYou: true, updatedAt: Date.now(), messages },
    },
    ...changes,
  });
  const timesShown = (phone, words) => phone.rows.filter((row) => JSON.stringify(row).includes(words)).length;
  const fallAsleep = async (last) => night.sleep(await night.wake(), last);

  it('shows each new reply in a thread that stays open on the phone', async () => {
    await fallAsleep();
    const phone = night.look(THREAD);
    await phone.until('the reply from before', () => phone.shows('The first reply.'));

    thread.start('run-2', 'And the drawers');
    thread.say('Halfway through the drawers.');
    await phone.until('what it says while it works', () => phone.shows('Halfway through the drawers.'));
    thread.say('The drawers are tidy.');
    thread.end();
    await phone.until('the reply its run ended on', () => phone.shows('The drawers are tidy.'));
  });

  it('shows a reply that came after the thread was closed again', async () => {
    await fallAsleep();
    const phone = night.look(THREAD);
    await phone.until('the reply from before', () => phone.shows('The first reply.'));
    phone.close();

    thread.start('run-2', 'And the drawers');
    thread.say('The drawers are tidy.');
    thread.end();
    const threads = night.look('threads');
    await threads.until('the new reply in the list of threads', () => threads.shows('The drawers are tidy.'));
  });

  it('never shows an older copy of a thread than the Mac sent before it slept again', async () => {
    await fallAsleep();
    const phone = night.look(THREAD);
    await phone.until('the reply from before', () => phone.shows('The first reply.'));
    phone.close();

    const mac = await night.wake();
    thread.start('run-2', 'And the drawers');
    thread.say('The drawers are tidy.');
    thread.end();
    await until('the hub hears the run end', () => night.hub.t3.threads.get('th-1').latestRunId === 'run-2');
    await night.sleep(mac, whatTheMacHas([
      said('a', 'ask', 'you', 'And the drawers', Date.now()),
      said('b', 'reply', 'kitten:/kittens/alpha', 'The drawers are tidy.', Date.now()),
    ]));

    const threads = night.look('threads');
    await threads.until('the list of threads', () => threads.rows.length > 0);
    assert.ok(threads.shows('The drawers are tidy.'), 'an old copy of the thread hid what the Mac had already shown');
  });

  it('shows new replies under a report you opened, too', async () => {
    await fallAsleep();
    const phone = night.look('r:some-report@th-1');
    await phone.until('the reply from before', () => phone.shows('The first reply.'));
    thread.start('run-2', 'And the drawers');
    thread.say('The drawers are tidy.');
    thread.end();
    await phone.until('the new reply', () => phone.shows('The drawers are tidy.'));
  });

  it('shows the replies in a thread you just started from the phone, on the page it started on', async () => {
    await fallAsleep();
    const sent = night.look('c:/kittens/alpha');
    await sent.until('the kitten', () => true);
    night.hub.state.localStartingThreads.set('sent-1', { id: 'sent-1', title: 'Sweep', home: 'c:/kittens/alpha', ownerId: '/kittens/alpha', machine: 'server', hasYou: true, isStarting: true, updatedAt: Date.now(), messages: [] });
    night.hub.state.localStartedTopics.set('sent-1', 'th-2');
    const phone = night.look('t:sent-1@threads');
    const started = night.thread('th-2', 'Alpha: Sweep');
    started.start('sweep-1', 'Sweep the floor');
    started.say('Swept.');
    started.end();
    await phone.until('its reply', () => phone.shows('Swept.'));
  });

  it('keeps every word of a long thread while it works, open or in the list of threads', async () => {
    await fallAsleep(whatTheMacHas([said('u-run-1:ask', 'ask', 'you', 'Tidy up', 1), said('u-run-1:reply', 'reply', 'kitten:/kittens/alpha', 'The first reply.', 2)]));
    const phone = night.look(THREAD);
    await phone.until('the reply from before', () => phone.shows('The first reply.'));
    const threads = night.look('threads');

    thread.start('run-2', 'And the drawers');
    for (const drawer of ['first', 'second', 'third']) {
      thread.work(80);
      thread.say(`The ${drawer} drawer is tidy.`);
      await phone.until(`the words after the ${drawer} 80 commands`, () => phone.shows(`The ${drawer} drawer is tidy.`));
      await threads.until('them in the list, too', () => threads.shows(`The ${drawer} drawer is tidy.`));
    }
    thread.end();
    await phone.until('all it did', () => phone.shows('240 commands'));
    assert.deepEqual(phone.lost('Tidy up', 'The first reply.', 'And the drawers'), []);
    assert.deepEqual(threads.lost('Tidy up'), []);
  });

  for (const [what, happens] of [
    ['a question waits', () => thread.needs('question-1', 'user_input')],
    ['an approval waits', () => thread.needs('approval-1')],
    ['the run before it was stopped', () => { thread.end('interrupted'); thread.start('run-3', 'Then the shelves'); }],
  ]) {
    it(`keeps every word of a long thread while ${what}`, async () => {
      const words = ['Tidy up', 'The first reply.', 'And the drawers', 'Skip the top one', 'Skipped it.', 'And the next one'];
      await fallAsleep();
      const phone = night.look(THREAD);
      await phone.until('the reply from before', () => phone.shows('The first reply.'));
      thread.start('run-2', 'And the drawers');
      await phone.until('what you asked', () => phone.shows('And the drawers'));

      happens();
      thread.hear('Skip the top one');
      thread.say('Skipped it.');
      thread.hear('And the next one');
      await phone.until('what it says next', () => words.every((said) => phone.shows(said)));
      thread.work(80);
      thread.say('Still tidying.');
      await phone.until('what it says after 80 commands', () => phone.shows('Still tidying.'));
      assert.deepEqual(phone.lost(...words), []);
      phone.close();

      const again = night.look(THREAD);
      await again.until('the thread', () => again.shows('Still tidying.'));
      assert.deepEqual(again.lost(...words), []);
      thread.say('All tidy.');
      thread.end();
      await again.until('the reply its run ended on', () => again.shows('All tidy.'));
      assert.deepEqual(again.lost(...words), []);
    });
  }

  it('keeps every word when a read has room only for the question it asked', async () => {
    await fallAsleep();
    const phone = night.look(THREAD);
    await phone.until('the reply from before', () => phone.shows('The first reply.'));
    thread.start('run-2', 'And the drawers');
    thread.say('Which drawer first?');
    await phone.until('what it says', () => phone.shows('Which drawer first?'));
    night.t3.setRowsInARead(1);
    const reads = askedFor('orchestration.getThreadProjection', 'th-1').length;
    thread.needs('question-1', 'user_input');
    await until('a short read', () => askedFor('orchestration.getThreadProjection', 'th-1').length > reads);
    thread.say('I started with the top one.');
    await phone.until('what it says next', () => phone.shows('I started with the top one.'));
    assert.deepEqual(phone.lost('Tidy up', 'The first reply.', 'And the drawers'), []);
  });

  it('keeps what you write while it is still writing a reply', async () => {
    await fallAsleep();
    const phone = night.look(THREAD);
    await phone.until('the reply from before', () => phone.shows('The first reply.'));
    thread.start('run-2', 'And the drawers');
    const began = thread.tick();
    thread.hear('Skip the top one');
    await phone.until('what you wrote', () => phone.shows('Skip the top one'));
    night.t3.setRowsInARead(1);
    const reads = askedFor('orchestration.getThreadProjection', 'th-1').length;
    thread.say('I start with the top one.', { began });
    await until('a read that starts on its reply', () => askedFor('orchestration.getThreadProjection', 'th-1').length > reads);
    await phone.until('its reply', () => phone.shows('I start with the top one.'));
    thread.say('Skipped it.');
    await phone.until('what it says next', () => phone.shows('Skipped it.'));
    assert.deepEqual(phone.lost('Tidy up', 'The first reply.', 'And the drawers', 'Skip the top one'), []);
  });

  it('leaves out a run you took back, however much of the thread it reads', async () => {
    thread.start('run-2', 'And the drawers');
    thread.say('The drawers are tidy.');
    thread.takeBack();
    await fallAsleep();
    const phone = night.look(THREAD);
    await phone.until('the reply from before', () => phone.shows('The first reply.'));
    thread.start('run-3', 'And the shelves');
    thread.work(80);
    thread.say('The shelves are tidy.');
    await phone.until('the next run', () => phone.shows('And the shelves') && phone.shows('The shelves are tidy.'));
    thread.takeBack();
    await phone.until('it gone', () => !phone.shows('shelves'));
    assert.ok(phone.shows('The first reply.'));
    assert.equal(phone.everShown('drawers'), false);
  });

  it('shows what came and went while nobody had the thread open', async () => {
    await fallAsleep();
    const phone = night.look(THREAD);
    await phone.until('the reply from before', () => phone.shows('The first reply.'));
    phone.close();
    for (const [run, asked, reply] of [['run-2', 'And the drawers', 'The drawers are tidy.'], ['run-3', 'And the shelves', 'The shelves are tidy.']]) {
      thread.start(run, asked);
      thread.say(reply);
      thread.work(80);
      thread.end();
    }
    const threads = night.look('threads');
    await threads.until('the thread', () => threads.shows('Tidy up'));

    const again = night.look(THREAD);
    await again.until('every word', () => ['Tidy up', 'The first reply.', 'And the drawers', 'The drawers are tidy.', 'And the shelves', 'The shelves are tidy.'].every(again.shows));
    for (const { payload } of askedFor('orchestration.subscribeThread', 'th-1')) assert.deepEqual(payload, { threadId: 'th-1', acceptBoundedSnapshot: false });
    assert.deepEqual([...night.hub.t3.subscriptions.values()].filter(({ method }) => method === 'orchestration.subscribeThread'), [], 'it goes on listening to a thread it has read');
  });

  it('shows once a message that both your Mac and T3 have', async () => {
    await fallAsleep(whatTheMacHas([said('u-run-1:ask', 'ask', 'you', 'Tidy up', Date.parse(thread.items[0].startedAt))]));
    const phone = night.look(THREAD);
    await phone.until('the reply', () => phone.shows('The first reply.'));
    assert.equal(phone.rows.filter((row) => JSON.stringify(row).includes('Tidy up')).length, 1);
  });

  it('puts what your Mac had above the latest words of a thread too long to read whole', async () => {
    night.t3.tooLongToReadWhole.add('th-1');
    await fallAsleep(whatTheMacHas([said('u-run-1:ask', 'ask', 'you', 'Tidy up', 1), said('u-run-1:reply', 'reply', 'kitten:/kittens/alpha', 'The first reply.', 2)]));
    thread.start('run-2', 'And the drawers');
    thread.work(80);
    thread.say('Halfway through the drawers.');
    const phone = night.look(THREAD);
    await phone.until('its latest words', () => phone.shows('Halfway through the drawers.'));
    for (const words of ['Tidy up', 'The first reply.']) assert.ok(phone.shows(words), `lost: ${words}`);
    thread.say('The drawers are tidy.');
    thread.end();
    await phone.until('the reply its run ended on', () => phone.shows('The drawers are tidy.'));
  });

  describe('in a thread too long to read whole', () => {
    const FIRST = [said('u-run-1:ask', 'ask', 'you', 'Tidy up', 1), said('u-run-1:reply', 'reply', 'kitten:/kittens/alpha', 'The first reply.', 2)];
    const lookAt = async (messages, changes) => {
      night.t3.tooLongToReadWhole.add('th-1');
      await fallAsleep(whatTheMacHas(messages, changes));
      const phone = night.look(THREAD);
      await until('the hub reads it', () => night.hub.t3.projections.has('th-1'));
      return phone;
    };

    it('keeps what you wrote while it was still writing the reply its read starts on', async () => {
      thread.start('run-2', 'And the drawers');
      const began = thread.tick();
      thread.hear('Skip the top one');
      const wrote = Date.parse(thread.items.at(-1).startedAt);
      thread.say('I start with the top one.', { began });
      night.t3.setRowsInARead(1);
      const phone = await lookAt([...FIRST, said('u-run-2:ask', 'ask', 'you', 'And the drawers', 3), said('steer:ask', 'ask', 'you', 'Skip the top one', wrote)]);
      await phone.until('its reply', () => phone.shows('I start with the top one.'));
      for (const words of ['Tidy up', 'The first reply.', 'And the drawers', 'Skip the top one']) assert.ok(phone.shows(words), `lost: ${words}`);
    });

    it('keeps a reply it finished after you wrote what its read starts on', async () => {
      thread.start('run-2', 'And the drawers');
      thread.say('I start with the top one.');
      thread.hear('Skip the top one');
      const reply = thread.items.at(-2);
      reply.updatedAt = thread.tick();
      thread.tell({});
      night.t3.setRowsInARead(1);
      const phone = await lookAt([...FIRST, said('drawers', 'ask', 'you', 'And the drawers', 3), { ...said('drawers:reply', 'reply', 'kitten:/kittens/alpha', reply.text, Date.parse(reply.updatedAt)), exchangeID: 'drawers' }]);
      await phone.until('what you wrote', () => phone.shows('Skip the top one'));
      assert.ok(phone.shows('I start with the top one.'));
    });

    it('shows a reply once when its read starts on it', async () => {
      const [asked, replied] = thread.items.map((item) => Date.parse(item.startedAt));
      night.t3.setRowsInARead(1);
      const phone = await lookAt([said('u-run-1:ask', 'ask', 'you', 'Tidy up', asked), { ...said('u-run-1:reply', 'reply', 'kitten:/kittens/alpha', 'The first reply.', replied), exchangeID: 'u-run-1:ask' }]);
      await phone.until('the thread', () => phone.shows('Tidy up') && phone.shows('The first reply.'));
      assert.equal(timesShown(phone, 'The first reply.'), 1);
    });

    it('keeps what a run had said when it was stopped, above the words of the run after it', async () => {
      thread.start('run-2', 'And the drawers');
      thread.end('interrupted');
      thread.start('run-3', 'And the shelves');
      thread.work(80);
      thread.say('The shelves are tidy.');
      const halfway = { ...said('u-run-2:reply', 'reply', 'kitten:/kittens/alpha', 'Halfway through the drawers.', 4), isStillGoing: true };
      const listed = { 'th-1': { id: 'th-1', title: 'Alpha: Tidy up', machine: 'server', isWorking: true, lastRunID: 'run-2' } };
      const phone = await lookAt([...FIRST, said('u-run-2:ask', 'ask', 'you', 'And the drawers', 3), halfway], { listed });
      await phone.until('its latest words', () => phone.shows('The shelves are tidy.'));
      assert.ok(phone.shows('Halfway through the drawers.'));
    });

    it("keeps what your Mac had while a read holds only a subagent's steps", async () => {
      thread.start('run-2', 'And the drawers');
      thread.work(80, 'command_execution', { parentItemId: 'task' });
      const wordless = { ...said('u-run-2:reply', 'reply', 'kitten:/kittens/alpha', null, 4), isStillGoing: true, working: 'Running a command, 2 minutes' };
      const phone = await lookAt([...FIRST, said('u-run-2:ask', 'ask', 'you', 'And the drawers', 3), wordless]);
      await phone.until('how its run goes now, under the words', () => ['Tidy up', 'The first reply.', 'And the drawers', 'Nothing new for'].every((shown) => phone.shows(shown)));
    });
  });

  describe('what your Mac last had of a run in a thread too long to read whole', () => {
    const unfinished = (text, at) => ({ ...said('u-run-2:reply', 'reply', 'kitten:/kittens/alpha', text, at), isStillGoing: true, working: 'Running a command, 2 minutes' });
    const isGoing = (place) => place.rows.some((row) => row.faded || row.working);
    let phone;

    beforeEach(() => {
      night.t3.tooLongToReadWhole.add('th-1');
      thread.start('run-2', 'And the drawers');
      thread.work(80);
    });

    const lookAfter = async (text, at = 4) => {
      await fallAsleep(whatTheMacHas([said('u-run-1:ask', 'ask', 'you', 'Tidy up', 1), said('u-run-1:reply', 'reply', 'kitten:/kittens/alpha', 'The first reply.', 2), said('u-run-2:ask', 'ask', 'you', 'And the drawers', 3), unfinished(text, at)]));
      phone = night.look(THREAD);
      await until('the hub reads it', () => night.hub.t3.projections.has('th-1'));
      await phone.until('what you asked', () => phone.shows('And the drawers'));
    };

    it('makes way for the reply it ended on', async () => {
      await lookAfter('Halfway through the drawers.');
      thread.say('The drawers are tidy.');
      thread.end();
      await phone.until('the reply its run ended on', () => phone.shows('The drawers are tidy.'));
      assert.ok(!phone.shows('Halfway through the drawers.'), 'the unfinished reply stays above the finished one');
      assert.ok(!isGoing(phone));
    });

    it('stays while the hub has nothing newer, without the step it was on', async () => {
      await lookAfter('Halfway through the drawers.', Date.now());
      await phone.until('the words from before, and not the old step', () => phone.shows('Halfway through the drawers.') && !phone.shows('2 minutes'));
      assert.ok(isGoing(phone));
      thread.end();
      await phone.until('the run over', () => !isGoing(phone));
      assert.ok(phone.shows('Halfway through the drawers.'));
    });

    it('goes with its run when it never said a word', async () => {
      await lookAfter(null);
      assert.ok(isGoing(phone));
      thread.end();
      await phone.until('the run over', () => !isGoing(phone));
      assert.equal(phone.rows.filter(({ kind }) => kind === 'message').length, 3);
    });
  });

  it('says what a working thread is on for ten seconds at least, and only while it knows', async () => {
    await night.stop();
    let later = 0;
    night = await startStandby({ rereadMs: 20, now: () => Date.now() + later });
    thread = night.thread('th-1', 'Alpha: Tidy up');
    thread.clock = Date.now();
    thread.start('run-1', 'Tidy up');
    thread.work(1);
    await night.startHub();
    await fallAsleep();
    const phone = night.look(THREAD);
    await phone.until('its step', () => phone.shows('Running a command'));

    thread.work(1, 'file_change');
    await until('the hub reads its next step', () => night.hub.t3.projections.get('th-1').turnItems.some((item) => item.type === 'file_change'));
    assert.ok(phone.shows('Running a command'));
    assert.equal(phone.shows('Editing a file'), false);
    later = 10_000;
    await phone.until('its next step', () => phone.shows('Editing a file'));

    night.t3.projections.delete('th-1');
    later = 71_000;
    night.thread('th-2', 'Alpha: Something else').start('other-1', 'Go on');
    await phone.until('that it works, and no old step', () => phone.shows('Working on it') && !phone.shows('Editing a file'));
  });

  describe('when a run ended on a request', () => {
    const ASK = '```shades-request\n{"ask": "Throw out the odd socks", "why": "They match nothing."}\n```';

    const readOnceThenAskedByDay = async (last) => {
      await fallAsleep();
      const phone = night.look(THREAD);
      await phone.until('the reply from before', () => phone.shows('The first reply.'));
      phone.close();
      const mac = await night.wake();
      thread.start('run-2', 'And the socks');
      thread.say(ASK);
      thread.end();
      await until('the hub hears the run end', () => night.hub.t3.threads.get('th-1').latestRunId === 'run-2');
      const before = readsOf('th-1');
      await night.sleep(mac, whatTheMacHas([said('u-run-1:ask', 'ask', 'you', 'Tidy up', 1)], last));
      await until('the hub reads it again', () => readsOf('th-1') > before && night.hub.t3.projections.get('th-1')?.runs.some((run) => run.id === 'run-2'));
      const activity = night.look('activity');
      await activity.until('Activity', () => true);
      return activity;
    };
    const listed = (changes = {}) => ({ 'th-1': { id: 'th-1', title: 'Alpha: Tidy up', machine: 'server', isWorking: false, lastRunID: 'run-2', ...changes } });

    it('leaves out one you dealt with on your Mac', async () => {
      const activity = await readOnceThenAskedByDay({ listed: listed() });
      assert.equal(activity.shows('Throw out the odd socks'), false);
    });

    it('shows one that still waits on your Mac once', async () => {
      const ask = { ask: 'Throw out the odd socks', why: 'They match nothing.' };
      const report = { id: 'mac-card', threadID: 'th-1', threadTitle: 'Alpha: Tidy up', kittenID: '/kittens/alpha', kind: 'decision', text: ask.ask, ask, at: Date.now(), machine: 'server' };
      const activity = await readOnceThenAskedByDay({ listed: listed(), waiting: { approvals: [], questions: [], reports: [report], ideas: [] } });
      assert.equal(activity.rows.filter((row) => JSON.stringify(row).includes('Throw out the odd socks')).length, 1);
    });

    for (const [when, changes] of [['your Mac had only heard of the run before', { lastRunID: 'run-1' }], ['the run was still going when your Mac slept', { isWorking: true }]]) {
      it(`shows one your Mac never saw, when ${when}`, async () => {
        const activity = await readOnceThenAskedByDay({ listed: listed(changes) });
        await activity.until('the card', () => activity.shows('Throw out the odd socks'));
      });
    }
  });

  it('reads a thread nothing is happening in only once', async () => {
    await fallAsleep();
    const phone = night.look(THREAD);
    await phone.until('the reply from before', () => phone.shows('The first reply.'));
    const other = night.thread('th-2', 'Alpha: Something else');
    for (let run = 1; run <= 20; run += 1) {
      other.start(`other-${run}`, 'Go on');
      other.end();
    }
    await until('the other thread is done', () => night.hub.t3.threads.get('th-2')?.latestRunId === 'other-20');
    assert.equal(readsOf('th-1'), 1);
  });

  it('reads an open thread no more than its limit, however quickly what it asks changes', async () => {
    await night.stop();
    night = await startStandby({ rereadMs: 60_000 });
    thread = night.thread('th-1', 'Alpha: Tidy up');
    thread.start('run-1', 'Tidy up');
    await night.startHub();
    await fallAsleep();
    const phone = night.look(THREAD);
    await phone.until('what you asked', () => phone.shows('Tidy up'));
    for (let request = 1; request <= 60; request += 1) {
      thread.needs(`req-${request}`);
      thread.needs(null);
    }
    thread.needs('the-last');
    await until('the last request', () => night.hub.t3.threads.get('th-1').pendingRuntimeRequest?.id === 'the-last');
    assert.equal(readsOf('th-1'), 1);
  });

  it('goes through a read once, however many pages show it and however often they are drawn', async () => {
    await fallAsleep();
    const pages = [night.look(THREAD, 'one'), night.look(THREAD, 'two')];
    for (const page of pages) await page.until('the reply from before', () => page.shows('The first reply.'));
    const read = night.hub.t3.projections.get('th-1');
    let times = 0;
    const reply = read.turnItems.find((item) => item.type === 'assistant_message');
    Object.defineProperty(reply, 'text', { get: () => { times += 1; return 'The first reply.'; } });

    pages.push(night.look(THREAD, 'three'), night.look('threads'));
    const other = night.thread('th-2', 'Alpha: Something else');
    other.start('other-1', 'Go on');
    for (const page of pages) await page.until('the thread', () => page.shows('Tidy up'));
    await pages[3].until('the other thread', () => pages[3].shows('Something else'));
    assert.equal(night.hub.t3.projections.get('th-1'), read);
    assert.equal(times, 0);
  });

  it('looks for the files a reply names in the folder its project is in now', async () => {
    thread.start('run-2', 'Where is the plan?');
    thread.say('It is in [the plan](/srv/kittens/moved/outputs/plan.md).');
    thread.end();
    await fallAsleep();
    const phone = night.look(THREAD);
    const hasTheFile = () => phone.rows.some((row) => row.workspaceFiles?.some(({ path }) => path === 'outputs/plan.md'));
    await phone.until('the reply', () => phone.shows('the plan'));
    assert.ok(!hasTheFile());
    const project = { ...night.t3.projects.get('proj-alpha'), workspaceRoot: '/srv/kittens/moved' };
    night.t3.projects.set('proj-alpha', project);
    night.t3.broadcastShell({ kind: 'project.updated', project });
    await phone.until('the file', hasTheFile);
  });

  it('shows a thread as it is now, not as your Mac last had it, once its last run is taken back', async () => {
    await fallAsleep(whatTheMacHas([
      said('a', 'ask', 'you', 'Tidy up', Date.now()),
      said('b', 'reply', 'kitten:/kittens/alpha', 'The first reply.', Date.now()),
      said('c', 'ask', 'you', 'Taken back', Date.now()),
    ]));
    const phone = night.look(THREAD);
    await phone.until('the thread without it', () => phone.shows('The first reply.') && !phone.shows('Taken back'));
    assert.equal(timesShown(phone, 'The first reply.'), 1);
    thread.tell({});
    const other = night.thread('th-2', 'Alpha: Something else');
    other.start('other-1', 'Go on');
    await until('the hub hears more', () => night.hub.t3.threads.has('th-2'));
    assert.ok(!phone.shows('Taken back'));
    assert.ok(readsOf('th-1') <= 2, `read ${readsOf('th-1')} times`);
  });

  it('shows nothing of a thread once every run in it is taken back', async () => {
    await fallAsleep(whatTheMacHas([said('a', 'ask', 'you', 'Tidy up', 1), said('b', 'reply', 'kitten:/kittens/alpha', 'The first reply.', 2)]));
    const phone = night.look(THREAD);
    await phone.until('the thread', () => phone.shows('The first reply.') && night.hub.t3.projections.has('th-1'));
    night.t3.tooLongToReadWhole.add('th-1');
    thread.takeBack();
    await phone.until('nothing', () => !phone.rows.some((row) => row.kind === 'message'));
  });
});

describe('When the hub reads a thread', () => {
  const START = Date.UTC(2026, 0, 1);
  const at = (seconds) => new Date(START + seconds * 1000).toISOString();
  const shell = (id, changes = {}) => ({ id, status: 'running', latestRunId: 'run-1', activeRunId: 'run-1', updatedAt: at(0), ...changes });
  const over = (status = 'completed') => ({ status, activeRunId: null });
  const words = (id, seconds, changes = {}) => ({ id, ordinal: seconds, type: 'assistant_message', runId: 'run-1', text: id, startedAt: at(seconds), updatedAt: at(seconds), ...changes });
  const asks = (id, seconds) => ({ id, ordinal: seconds, type: 'user_message', messageId: `m-${id}`, runId: `run-${id}`, createdBy: 'user', text: id, startedAt: at(seconds) });
  const run = (id, seconds) => ({ id: `run-${id}`, userMessageId: `m-${id}`, startedAt: at(seconds) });
  const settle = () => new Promise((resolve) => { setImmediate(resolve); });
  let t3;
  let asked;
  let open;
  let state;
  let transcripts;

  beforeEach(() => {
    mock.timers.enable({ apis: ['setTimeout', 'Date'], now: START });
    asked = [];
    open = [];
    state = { snapshot: {}, hasPhones: true };
    t3 = new T3Client({ origin: 'http://127.0.0.1:1', stateDir: '/nowhere' });
    t3.connected = true;
    t3.call = (_, { threadId }) => new Promise((resolve, reject) => {
      asked.push({
        threadId,
        isWhole: false,
        resolve: (projection) => resolve({ thread: { id: threadId }, ...projection }),
        reject: () => reject(new Error('No.')),
      });
    });
    t3.subscribe = (_, { threadId }, { onChunk, onEnd }) => {
      asked.push({
        threadId,
        isWhole: true,
        resolve: (projection) => onChunk([{ kind: 'snapshot', projection: { thread: { id: threadId }, ...projection } }]),
        reject: onEnd,
      });
      return `whole-${asked.length}`;
    };
    transcripts = new Transcripts({ t3, state, isAsleep: () => true, openThreads: () => new Set(open) });
  });

  afterEach(() => {
    transcripts.stop();
    mock.timers.reset();
  });

  const threads = () => asked.map((each) => each.threadId);
  const answered = async (index, turnItems = []) => {
    asked[index].resolve({ runs: [], turnItems });
    await settle();
  };
  const refused = async (index) => {
    asked[index].reject();
    await settle();
  };
  const pass = async (ms) => {
    mock.timers.tick(ms);
    await settle();
  };
  const alreadyRead = async (id, changes) => {
    t3.threads.set(id, shell(id, changes));
    const read = t3.getThreadProjection(id);
    asked.pop().resolve({ runs: [], turnItems: [words(`${id} before`, 0)] });
    await read;
  };

  const readLatestRows = async (runs, turnItems) => {
    const read = t3.getThreadProjection('open');
    asked.at(-1).resolve({ runs, turnItems });
    await read;
  };
  const readWhole = async (runs, turnItems) => {
    const read = t3.readWholeThread('open');
    asked.at(-1).resolve({ runs, turnItems });
    t3.keepThreadProjection('open', await read);
  };
  const answers = () => parseTranscript(t3.projections.get('open')).exchanges.map(({ ask, reply }) => [ask, reply]);

  it('never asks again while it waits for an answer', async () => {
    open = ['slow'];
    t3.threads.set('slow', shell('slow'));
    transcripts.look();
    for (let second = 0; second < 20; second += 1) {
      t3.threads.set('slow', shell('slow', { updatedAt: at(10 + second) }));
      transcripts.look();
      await pass(1000);
    }
    assert.deepEqual(threads(), ['slow']);
    await answered(0);
    await pass(5000);
    assert.deepEqual(threads(), ['slow', 'slow']);
  });

  it('waits five seconds after one read of a thread before the next', async () => {
    open = ['open'];
    t3.threads.set('open', shell('open'));
    transcripts.look();
    await pass(2000);
    await answered(0);
    await pass(4999);
    assert.equal(asked.length, 1);
    await pass(1);
    assert.equal(asked.length, 2);
  });

  it('looks again for whichever thread is due first', async () => {
    for (const [index, id] of ['first', 'second', 'third'].entries()) {
      t3.threads.set(id, shell(id));
      open = [id, ...open];
      transcripts.look();
      await answered(index);
      await pass(1000);
    }
    open = ['third', 'second'];
    await pass(2000);
    assert.deepEqual(threads(), ['first', 'second', 'third']);
    await pass(1000);
    assert.deepEqual(threads(), ['first', 'second', 'third', 'second']);
  });

  it('stops for good when the hub does', async () => {
    open = ['open'];
    t3.threads.set('open', shell('open'));
    transcripts.look();
    await answered(0);
    transcripts.stop();
    await pass(60_000);
    transcripts.look();
    assert.deepEqual(threads(), ['open']);
  });

  it('reads a thread whole once when you open it, and its latest rows after that', async () => {
    await alreadyRead('open');
    open = ['open'];
    transcripts.look();
    assert.deepEqual(asked.map((each) => each.isWhole), [true]);
    await answered(0, [words('first', 0), words('second', 1)]);
    await pass(5000);
    await answered(1, [words('second', 1), words('third', 2)]);
    await pass(5000);
    assert.deepEqual(asked.map((each) => each.isWhole), [true, false, false]);
    assert.deepEqual(t3.projections.get('open').turnItems.map((item) => item.id), ['first', 'second', 'third']);
  });

  it('still knows which message an older reply answered', async () => {
    const runs = [{ id: 'run-first', userMessageId: 'm-first', startedAt: at(0) }, { id: 'run-queued', userMessageId: 'm-queued', startedAt: at(3) }];
    open = ['open'];
    t3.threads.set('open', shell('open'));
    transcripts.look();
    asked[0].resolve({ runs, turnItems: [asks('first', 0), asks('queued', 1), words('answers the first', 2, { runId: 'run-first' })] });
    await settle();
    await pass(5000);
    asked[1].resolve({ runs: runs.slice(1), turnItems: [words('answers the queued one', 4, { runId: 'run-queued' })] });
    await settle();
    assert.deepEqual(answers(), [['first', 'answers the first'], ['queued', 'answers the queued one']]);
  });

  it('never puts what a run says in place of an older reply because it has not read what you asked it yet', async () => {
    await readWhole([run('first', 0)], [asks('first', 0), words('answers the first', 1, { runId: 'run-first' })]);
    await readLatestRows([run('second', 2)], [words('starts on the second', 4, { runId: 'run-second' })]);
    assert.deepEqual(answers(), [['first', 'answers the first'], [null, 'starts on the second']]);
    await readLatestRows([run('second', 2)], [words('starts on the second', 4, { runId: 'run-second' }), words('answers the second', 5, { runId: 'run-second' })]);
    assert.deepEqual(answers(), [['first', 'answers the first'], [null, 'answers the second']]);
    await readWhole([run('first', 0), run('second', 2)], [
      asks('first', 0), words('answers the first', 1, { runId: 'run-first' }), asks('second', 3), words('answers the second', 5, { runId: 'run-second' }),
    ]);
    assert.deepEqual(answers(), [['first', 'answers the first'], ['second', 'answers the second']]);
  });

  it('puts what a run nobody asked for says where your Mac does, under the last thing you asked', async () => {
    const first = [asks('first', 0), words('answers the first', 1, { runId: 'run-first' })];
    const woken = words('says so when it wakes', 3, { runId: 'run-woken' });
    await readWhole([run('first', 0)], first);
    await readLatestRows([run('first', 0), run('woken', 2)], [...first, woken]);
    assert.deepEqual(answers(), [['first', 'says so when it wakes']]);
    await readLatestRows([run('second', 4)], [words('answers the second', 6, { runId: 'run-second' })]);
    assert.deepEqual(answers(), [['first', 'says so when it wakes'], [null, 'answers the second']]);
    await readWhole([run('first', 0), run('woken', 2), run('second', 4)], [...first, woken, asks('second', 5), words('answers the second', 6, { runId: 'run-second' })]);
    assert.deepEqual(answers(), [['first', 'says so when it wakes'], ['second', 'answers the second']]);
  });

  it('keeps every message and reply, in whatever order T3 stored them and wherever a read starts', async () => {
    const command = (id, seconds, runId) => ({ id, ordinal: seconds, type: 'command_execution', nativeItemRef: {}, runId, status: 'completed', startedAt: at(seconds), updatedAt: at(seconds) });
    const rows = [
      asks('first', 0),
      words('answers the first', 1, { runId: 'run-first' }),
      asks('second', 2),
      command('a', 3, 'run-second'),
      { ...asks('sent while it writes', 4), runId: 'run-second' },
      words('begun before that', 5, { runId: 'run-second', startedAt: at(3) }),
      command('b', 6, 'run-second'),
      command('c', 7, 'run-second'),
      { ...asks('sent while it works', 8), runId: 'run-second' },
      words('dated from when its run began', 9, { runId: 'run-second', startedAt: at(2) }),
      asks('third', 10),
      command('d', 11, 'run-third'),
      words('answers the third', 12, { runId: 'run-third' }),
    ];
    const upTo = (count) => ({ runs: [run('first', 0), run('second', 2), run('third', 10)].filter(({ id }) => rows.slice(0, count).some(({ runId }) => runId === id)), turnItems: rows.slice(0, count) });
    const shownIn = (exchanges) => exchanges.flatMap(({ ask, reply }) => [ask, reply]).filter(Boolean);
    const read = async (count) => {
      const before = shownIn(parseTranscript(t3.projections.get('open')).exchanges);
      const { runs, turnItems } = latestRowsOf(upTo(count), 4);
      await readLatestRows(runs, turnItems);
      const { exchanges } = parseTranscript(upTo(count));
      const now = answers();
      if (t3.startOfRead(t3.projections.get('open')).isWhole) assert.deepEqual(now, exchanges.map(({ ask, reply }) => [ask, reply]));
      return shownIn(exchanges).filter((text) => before.includes(text) && !now.flat().includes(text));
    };
    for (let whole = 1; whole <= rows.length; whole += 1) {
      for (let next = whole; next <= rows.length; next += 1) {
        for (let last = next; last <= rows.length; last += 1) {
          t3.projections.delete('open');
          await readWhole(upTo(whole).runs, upTo(whole).turnItems);
          assert.deepEqual([await read(next), await read(last)], [[], []], `after ${whole} rows, then ${next}, then ${last}`);
        }
      }
    }
  });

  it('leaves out what you took back and what still waits in line, as a short read does', async () => {
    const queued = { ...asks('queued', 4), inputIntent: 'queued_turn' };
    const rows = [asks('first', 0), words('answers the first', 1, { runId: 'run-first' }), asks('second', 2), words('answers the second', 3, { runId: 'run-second' }), queued];
    await readWhole([run('first', 0), { ...run('second', 2), status: 'rolled_back' }, { ...run('queued', 4), status: 'queued' }], rows);
    assert.deepEqual(answers(), [['first', 'answers the first']]);
    await readLatestRows([run('first', 0), { ...run('queued', 4), status: 'running' }], [rows[0], rows[1], queued]);
    assert.deepEqual(answers(), [['first', 'answers the first'], ['queued', null]]);
    await readWhole([{ ...run('first', 0), status: 'rolled_back' }, run('queued', 4)], [rows[0], rows[1], queued]);
    assert.deepEqual(answers(), [['queued', null]]);
  });

  it('puts words dated before a message it has read where your Mac does, though more came than one read holds', async () => {
    const early = words('dated from before you wrote', 6, { runId: 'run-second', startedAt: at(4) });
    await readWhole([run('first', 0)], [asks('first', 0), words('answers the first', 1, { runId: 'run-first' })]);
    await readLatestRows([run('second', 4)], [asks('second', 5), early]);
    assert.deepEqual(answers(), [['first', 'dated from before you wrote'], ['second', null]]);
  });

  it("keeps the words it has when a read holds only a subagent's steps, and knows it missed nothing", async () => {
    const child = (seconds) => ({ ...words(`child ${seconds}`, seconds, { runId: 'run-first' }), type: 'command_execution', parentItemId: 'task' });
    const isWhole = () => t3.startOfRead(t3.projections.get('open')).isWhole;
    await readWhole([run('first', 0)], [asks('first', 0), words('answers the first', 1, { runId: 'run-first' }), child(2), child(3)]);
    await readLatestRows([run('first', 0)], [child(3), child(4)]);
    assert.deepEqual([answers(), isWhole()], [[['first', 'answers the first']], true]);
    await readLatestRows([run('first', 0)], [child(6), child(7)]);
    assert.deepEqual([answers(), isWhole()], [[['first', 'answers the first']], false]);
  });

  it('reads a thread whole again when it has only the start of a reply that newer rows left behind', async () => {
    const reply = (text, changes) => words(text, 1, { id: 'reply', runId: 'run-first', ...changes });
    const child = (seconds) => ({ ...words(`child ${seconds}`, seconds, { runId: 'run-first' }), type: 'command_execution', parentItemId: 'task' });
    const isWhole = () => t3.startOfRead(t3.projections.get('open')).isWhole;
    await readWhole([run('first', 0)], [asks('first', 0), reply('I have asked', { streaming: true }), child(2)]);
    await readLatestRows([run('first', 0)], [reply('I have asked three', { streaming: true }), child(2)]);
    assert.equal(isWhole(), true);
    await readLatestRows([run('first', 0)], [child(2), child(3)]);
    assert.equal(isWhole(), false);
    await readWhole([run('first', 0)], [asks('first', 0), reply('I have asked three helpers.', { streaming: false }), child(2), child(3)]);
    await readLatestRows([run('first', 0)], [child(3), child(4)]);
    assert.deepEqual([answers(), isWhole()], [[['first', 'I have asked three helpers.']], true]);
  });

  it('never says an older run still goes once T3 leaves it out', async () => {
    await readWhole([{ ...run('first', 0), status: 'running' }], [asks('first', 0), words('answers the first', 1, { runId: 'run-first' })]);
    await readLatestRows([{ ...run('second', 2), status: 'running' }], [asks('second', 2), words('answers the second', 3, { runId: 'run-second' })]);
    assert.deepEqual(parseTranscript(t3.projections.get('open')).runs.map(({ id, endedAt }) => [id, endedAt !== null]), [['run-first', true], ['run-second', false]]);
  });

  it('keeps of an older step only its kind, and never says it still runs', async () => {
    const step = (id, type, seconds) => ({ id, ordinal: seconds, type, nativeItemRef: {}, runId: 'run-1', status: 'running', input: 'secret', output: 'secret', startedAt: at(seconds), updatedAt: at(seconds) });
    const runs = [{ id: 'run-1', startedAt: at(0) }];
    const plans = [{ kind: 'todo_list', runId: 'run-1', steps: [{ text: 'secret', status: 'running' }] }];
    open = ['open'];
    t3.threads.set('open', shell('open'));
    transcripts.look();
    asked[0].resolve({ runs, plans, turnItems: [step('older', 'subagent', 0), step('newer', 'command_execution', 1)] });
    await settle();
    assert.equal(JSON.stringify(t3.projections.get('open')).includes('secret'), false);
    assert.equal(parseTranscript(t3.projections.get('open')).runs[0].subtasks.inARow, 1);
    await pass(5000);
    asked[1].resolve({ runs, turnItems: [step('newer', 'command_execution', 1)] });
    await settle();
    const [run] = parseTranscript(t3.projections.get('open')).runs;
    assert.equal(run.subtasks, null);
    assert.deepEqual(run.taken, { subtask: 1, command: 1 });
  });

  it('reads it whole again when more came than one read holds', async () => {
    open = ['open'];
    t3.threads.set('open', shell('open'));
    transcripts.look();
    await answered(0, [words('first', 0)]);
    await pass(5000);
    await answered(1, [words('third', 2)]);
    await pass(5000);
    assert.deepEqual(asked.map((each) => each.isWhole), [true, false, true]);
  });

  for (const [what, fails] of [
    ['T3 refuses', (index) => refused(index)],
    ['T3 drops over', async () => { t3.emit('connection', false); await settle(); }],
  ]) it(`reads the latest rows of a thread ${what} each time it is read whole, and tries the whole of it again after twice as long each time`, async () => {
    open = ['open'];
    t3.threads.set('open', shell('open', over()));
    transcripts.look();
    const seen = [];
    for (let second = 0; second <= 1200; second += 1) {
      for (let next = seen.length; next < asked.length; next = seen.length) {
        seen.push([second, asked[next].isWhole]);
        if (asked[next].isWhole) await fails(next);
        else await answered(next, [words('latest', 0)]);
      }
      await pass(1000);
    }
    assert.deepEqual(seen, [[0, true], [5, false], ...[10, 30, 70, 150, 310, 610, 910].map((second) => [second, true])]);
  });

  it('waits twice as long after each read T3 refuses, up to five minutes, and reads four at once', async () => {
    for (let count = 0; count < 50; count += 1) {
      await alreadyRead(`refused-${count}`);
      t3.threads.set(`refused-${count}`, shell(`refused-${count}`, over()));
    }
    let most = 0;
    let refusedSoFar = 0;
    const refuseAll = async () => {
      while (refusedSoFar < asked.length) {
        most = Math.max(most, asked.length - refusedSoFar);
        await refused(refusedSoFar);
        refusedSoFar += 1;
      }
    };
    transcripts.look();
    const readsBy = [];
    for (let second = 0; second <= 3600; second += 1) {
      await refuseAll();
      if ([0, 60, 3600].includes(second)) readsBy.push(asked.length / 50);
      mock.timers.tick(1000);
    }
    assert.equal(most, 4);
    assert.deepEqual(readsBy, [1, 3, 16]);
  });

  it('waits five seconds again once T3 has answered', async () => {
    open = ['open'];
    t3.threads.set('open', shell('open'));
    transcripts.look();
    await answered(0, [words('first', 0)]);
    await pass(5000);
    await refused(1);
    await pass(9999);
    assert.equal(asked.length, 2);
    await pass(1);
    await answered(2, [words('first', 0)]);
    await pass(4999);
    assert.equal(asked.length, 3);
    await pass(1);
    assert.equal(asked.length, 4);
  });

  it('forgets a thread that leaves the list T3 gives', async () => {
    await alreadyRead('gone');
    await alreadyRead('launched');
    t3.workingLines.hold('gone', 'run-1', 'Thinking', START);
    open = ['gone'];
    transcripts.look();
    t3.threads.delete('gone');
    t3.threads.delete('launched');
    t3.notListedYet.add('launched');
    await answered(0);
    assert.deepEqual([...t3.projections.keys()], ['launched']);
    assert.deepEqual([...transcripts.tries.keys()], []);
    assert.equal(t3.workingLines.shown.size, 0);
  });

  for (const status of ['completed', 'failed', 'interrupted', 'cancelled', 'rolled_back']) {
    it(`reads a thread you've closed once more when its run ends as ${status}`, async () => {
      await alreadyRead('closed');
      transcripts.look();
      t3.threads.set('closed', shell('closed', { status, updatedAt: at(1) }));
      transcripts.look();
      assert.deepEqual(threads(), [], 'another run in it still works');
      t3.threads.set('closed', shell('closed', { ...over(status), updatedAt: at(2) }));
      transcripts.look();
      assert.deepEqual(threads(), ['closed']);
    });
  }

  it('reads a thread it started for you once its run ends, though you never opened it', async () => {
    t3.call = async (_, { threadId }) => ({ threadId, projection: { runs: [], turnItems: [words('sent', 0)] } });
    const { threadId } = await t3.launchThread({ projectId: 'p', modelChoice: 'claude-opus-5-6', text: 'Tidy up' });
    t3.threads.set(threadId, shell(threadId, over()));
    t3.call = async (_, asks) => { asked.push(asks); };
    transcripts.look();
    assert.deepEqual(threads(), [threadId]);
  });

  it('has the whole of a thread it started for you, so opening it reads only what is new', async () => {
    const launch = async (_, { threadId }) => ({ threadId, projection: { runs: [], turnItems: [words('sent', 0)] } });
    const { call } = t3;
    t3.call = launch;
    const { threadId } = await t3.launchThread({ projectId: 'p', modelChoice: 'claude-opus-5-6', text: 'Tidy up' });
    t3.call = call;
    t3.threads.set(threadId, shell(threadId));
    open = [threadId];
    transcripts.look();
    assert.deepEqual(asked.map((each) => each.isWhole), [false]);
  });

  describe('chooses between its own copy and the one your Mac sent', () => {
    const lastFromTheMac = 10;
    for (const [what, item, isKept] of [
      ['newer words', words('mine', 11), true],
      ['older words', words('mine', 9), false],
      ['a newer error', { id: 'mine', type: 'error', startedAt: at(11), updatedAt: at(11) }, true],
      ["a subagent's newer words", words('mine', 11, { parentItemId: 'task' }), false],
      ['a newer command', { id: 'mine', type: 'command_execution', startedAt: at(11), updatedAt: at(11) }, false],
      ['a message of yours from before, changed since', { id: 'mine', type: 'user_message', startedAt: at(9), updatedAt: at(11) }, false],
      ['a reply begun before and finished since', words('mine', 9, { updatedAt: at(11) }), true],
    ]) {
      it(`${isKept ? 'keeps its own with' : "takes your Mac's over"} ${what}`, async () => {
        t3.threads.set('th', shell('th'));
        const read = t3.getThreadProjection('th');
        asked[0].resolve({ runs: [], turnItems: [item] });
        await read;
        transcripts.macSpoke();
        state.snapshot = { threads: { th: { messages: [{ id: 'a', at: START }, { id: 'b', at: START + lastFromTheMac * 1000 }] } } };
        transcripts.macSlept();
        assert.equal(t3.projections.has('th'), isKept);
      });
    }
  });

  it('keeps the newer of two reads, whichever lands last', async () => {
    t3.threads.set('open', shell('open'));
    const older = t3.getThreadProjection('open');
    t3.threads.set('open', shell('open', over()));
    const newer = t3.getThreadProjection('open');
    asked[1].resolve({ turnItems: [words('what it ended on', 1)] });
    await newer;
    asked[0].resolve({ turnItems: [words('halfway', 0)] });
    await older;
    assert.deepEqual(t3.projections.get('open').turnItems.map((item) => item.id), ['what it ended on']);
  });

  it('puts a whole read that lands late under the newer words already here', async () => {
    t3.threads.set('open', shell('open'));
    const whole = t3.getWholeThread('open');
    const latest = t3.getThreadProjection('open');
    asked[1].resolve({ turnItems: [words('second', 1, { text: 'finished' }), words('third', 2)] });
    await latest;
    asked[0].resolve({ turnItems: [words('first', 0), words('second', 1, { text: 'halfway' })] });
    await whole;
    const read = t3.projections.get('open');
    assert.deepEqual(read.turnItems.map((item) => [item.id, item.text]), [['first', 'first'], ['second', 'finished'], ['third', 'third']]);
    assert.equal(t3.startOfRead(read).isWhole, true);
  });

  it('never takes a whole read that lands late for the whole of what came in two parts since', async () => {
    t3.threads.set('open', shell('open'));
    const whole = t3.getWholeThread('open');
    for (const turnItems of [[words('first', 0), words('second', 1)], [words('fourth', 3)]]) {
      const latest = t3.getThreadProjection('open');
      asked.at(-1).resolve({ turnItems });
      await latest;
    }
    asked[0].resolve({ turnItems: [words('first', 0)] });
    await whole;
    assert.equal(t3.startOfRead(t3.projections.get('open')).isWhole, false);
  });

  it('keeps knowing an answer T3 has taken but not yet put among its rows', async () => {
    const answer = answerIdOf('run-1', 'some-mark');
    t3.threads.set('open', shell('open'));
    for (const messages of [[{ id: answer, role: 'user', text: 'They pressed Allow.' }], []]) {
      const read = t3.getThreadProjection('open');
      asked.at(-1).resolve({ thread: { id: 'open' }, messages, turnItems: [words('latest', 0)] });
      await read;
      assert.equal(requestsOf('open', t3.projections.get('open')).answerTo('run-1', 'some-mark')?.text, 'They pressed Allow.');
    }
  });

  it('says at once that it cannot read a whole thread while T3 is away', async () => {
    t3.connected = false;
    await assert.rejects(t3.readWholeThread('open'));
    assert.deepEqual(asked, []);
  });

  it('never takes a read from before a run ended for one from after it', () => {
    t3.threads.set('open', shell('open'));
    t3.readThreadProjection('open');
    t3.readThreadProjection('open');
    assert.equal(asked.length, 1, 'one change, one read');
    t3.threads.set('open', shell('open', over()));
    t3.readThreadProjection('open');
    assert.equal(asked.length, 2);
  });

  it('gives up on a whole thread when T3 drops, and never picks it up again by itself', async () => {
    const read = t3.readWholeThread('open');
    t3.emit('connection', false);
    await assert.rejects(read);
    assert.equal(t3.listenerCount('connection'), 0);
  });
});

describe('What a working thread is on', () => {
  const lines = (...shown) => {
    const steady = new SteadyLines();
    return shown.map(([seconds, runId, line]) => steady.hold('th-1', runId, line, seconds * 1000));
  };

  it('changes at most once every ten seconds while a run goes', () => {
    assert.deepEqual(
      lines([0, 'run-1', 'Searching'], [5, 'run-1', 'Editing files'], [9.9, 'run-1', 'Thinking'], [10, 'run-1', 'Thinking'], [19, 'run-1', 'Searching'], [20, 'run-1', 'Searching']),
      ['Searching', 'Searching', 'Searching', 'Thinking', 'Thinking', 'Searching'],
    );
  });

  it("is never another run's", () => {
    assert.deepEqual(lines([0, 'run-1', 'Searching'], [1, 'run-2', 'Thinking']), ['Searching', 'Thinking']);
  });
});
