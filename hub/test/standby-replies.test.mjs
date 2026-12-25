import assert from 'node:assert/strict';
import { afterEach, beforeEach, describe, it, mock } from 'node:test';
import { T3Client } from '../src/t3.mjs';
import { Transcripts } from '../src/transcripts.mjs';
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

  const readsOf = (threadId) => night.t3.rpcLog.filter((call) => call.tag === 'orchestration.getThreadProjection' && call.payload.threadId === threadId).length;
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
    const said = (id, kind, speaker, text) => ({ id, exchangeID: id, kind, speaker, text, at: Date.now() });
    await night.sleep(mac, night.snapshot({
      threads: {
        'th-1': {
          id: 'th-1', title: 'Alpha: Tidy up', machine: 'server', ownerId: '/kittens/alpha', home: 'c:/kittens/alpha', hasYou: true, updatedAt: Date.now(),
          messages: [said('a', 'ask', 'you', 'And the drawers'), said('b', 'reply', 'kitten:/kittens/alpha', 'The drawers are tidy.')],
        },
      },
    }));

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

  it('shows a thread as it is now, not as your Mac last had it, once its last run is taken back', async () => {
    const words = [['a', 'ask', 'you', 'Tidy up'], ['b', 'reply', 'kitten:/kittens/alpha', 'The first reply.'], ['c', 'ask', 'you', 'Taken back']];
    await fallAsleep(night.snapshot({
      threads: {
        'th-1': {
          id: 'th-1', title: 'Alpha: Tidy up', machine: 'server', ownerId: '/kittens/alpha', hasYou: true, updatedAt: Date.now(), messages: words.map(([id, kind, speaker, text]) => ({ id, kind, speaker, text, at: Date.now() })),
        },
      },
    }));
    const phone = night.look(THREAD);
    await phone.until('the thread without it', () => phone.shows('The first reply.') && !phone.shows('Taken back'));
    thread.tell({});
    const other = night.thread('th-2', 'Alpha: Something else');
    other.start('other-1', 'Go on');
    await until('the hub hears more', () => night.hub.t3.threads.has('th-2'));
    assert.ok(!phone.shows('Taken back'));
    assert.ok(readsOf('th-1') <= 2, `read ${readsOf('th-1')} times`);
  });
});

describe('When the hub reads a thread', () => {
  const shell = (id, changes = {}) => ({ id, status: 'running', latestRunId: 'run-1', activeRunId: 'run-1', updatedAt: '2026-01-01T00:00:00.000Z', ...changes });
  let t3;
  let asked;
  let open;
  let transcripts;

  beforeEach(() => {
    mock.timers.enable({ apis: ['setTimeout', 'Date'] });
    asked = [];
    open = ['open'];
    t3 = new T3Client({ origin: 'http://127.0.0.1:1', stateDir: '/nowhere' });
    t3.connected = true;
    t3.call = (_, { threadId }) => new Promise((resolve, reject) => { asked.push({ threadId, resolve, reject }); });
    transcripts = new Transcripts({ t3, state: { snapshot: {} }, isAsleep: () => true, openThreads: () => new Set(open), rereadMs: 5000 });
  });

  afterEach(() => {
    transcripts.stop();
    mock.timers.reset();
  });

  const threads = () => asked.map((each) => each.threadId);
  const answered = async (index) => {
    asked[index].resolve({ runs: [], turnItems: [] });
    await new Promise((resolve) => { setImmediate(resolve); });
  };

  it('never asks again while it waits for an answer', async () => {
    open = ['slow'];
    t3.threads.set('slow', shell('slow'));
    transcripts.look();
    for (let second = 0; second < 30; second += 1) {
      t3.threads.set('slow', shell('slow', { updatedAt: `2026-01-01T00:00:${10 + second}.000Z` }));
      transcripts.look();
      mock.timers.tick(1000);
    }
    assert.deepEqual(threads(), ['slow']);
    await answered(0);
    assert.deepEqual(threads(), ['slow', 'slow']);
  });

  it('looks again for whichever thread is due first', async () => {
    for (const [index, id] of ['first', 'second', 'third'].entries()) {
      t3.threads.set(id, shell(id));
      open = [id, ...open];
      transcripts.look();
      await answered(index);
      mock.timers.tick(1000);
    }
    open = ['third', 'second'];
    mock.timers.tick(2000);
    assert.deepEqual(threads(), ['first', 'second', 'third']);
    mock.timers.tick(1000);
    assert.deepEqual(threads(), ['first', 'second', 'third', 'second']);
  });

  it('stops for good when the hub does', async () => {
    t3.threads.set('open', shell('open'));
    transcripts.look();
    await answered(0);
    transcripts.stop();
    mock.timers.tick(60_000);
    transcripts.look();
    assert.deepEqual(threads(), ['open']);
  });

  it('keeps the newer of two reads, whichever lands last', async () => {
    t3.threads.set('open', shell('open'));
    const older = t3.getThreadProjection('open');
    t3.threads.set('open', shell('open', { status: 'completed', activeRunId: null }));
    const newer = t3.getThreadProjection('open');
    asked[1].resolve({ turnItems: ['what it ended on'] });
    await newer;
    asked[0].resolve({ turnItems: ['halfway'] });
    await older;
    assert.deepEqual(t3.projections.get('open').turnItems, ['what it ended on']);
  });

  it('never takes a read from before a run ended for one from after it', () => {
    t3.threads.set('open', shell('open'));
    t3.readThreadProjection('open');
    t3.readThreadProjection('open');
    assert.equal(asked.length, 1, 'one change, one read');
    t3.threads.set('open', shell('open', { status: 'completed', activeRunId: null }));
    t3.readThreadProjection('open');
    assert.equal(asked.length, 2);
  });
});
