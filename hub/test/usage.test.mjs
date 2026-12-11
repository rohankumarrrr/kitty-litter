import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { HubState, sanitizeUsage } from '../src/state.mjs';
import { buildStandbyPhoneView } from '../src/view.mjs';
import { makeTempDir } from './helpers.mjs';

const usage = {
  limits: [{ name: 'Claude', checkedAt: 1765331800000, windows: [{ label: 'Weekly', line: '71% used, resets Mon 8 PM', pace: 'Projection: about 90% by the reset at this pace', used: 0.71, tick: 0.5, over: true }], notes: ['Weekly reset: 1 banked'] }],
  spans: [{ id: 'week', title: 'This week', cost: '$31.69', tokens: '75M', costLine: 'at API prices this limit week', tokensLine: 'tokens this limit week', unpriced: '47M tokens aren\'t in the cost', bars: [{ label: 'Tue', detail: 'Tue: $12.15', cost: 12.15, tokens: 28000000, future: false, current: true }], models: [{ name: 'claude-opus-5-5', cost: 'Unpriced · 37M tokens', tokens: '37M', costShare: 0, tokenShare: 1, unpriced: true, costUSD: 0, tokenCount: 37000000 }], providers: [] }],
  note: 'API prices from LiteLLM.',
  meter: '29% left',
  at: 1765332000000,
};

describe('Usage on the phone through the hub', () => {
  it('keeps only the parts of the Mac\'s usage it knows, with their types', () => {
    assert.equal(sanitizeUsage('not an object'), null);
    const cleaned = sanitizeUsage({
      ...usage,
      limits: [{ ...usage.limits[0], windows: [{ label: 7, used: 9, tick: 'soon', extra: 'dropped' }] }],
      spans: [{ ...usage.spans[0], bars: [{ cost: -3, tokens: Number.NaN, label: 'x'.repeat(1000) }] }],
      sessions: ['never kept'],
    });
    assert.equal(cleaned.sessions, undefined);
    assert.deepEqual(cleaned.limits[0].windows[0], { label: '', line: '', pace: null, used: 1, tick: null, over: false, resetsAt: null });
    assert.equal(cleaned.spans[0].bars[0].cost, 0);
    assert.equal(cleaned.spans[0].bars[0].tokens, 0);
    assert.equal(cleaned.spans[0].bars[0].label.length, 300);
  });

  it('lists Usage on the home list and serves its page from the Mac\'s last snapshot, and leaves both out without one', () => {
    const dir = makeTempDir();
    const state = new HubState({ stateDir: dir, bridgeToken: 'bridge' });
    const t3 = { connected: true, threads: new Map(), projects: new Map(), scheduledTasks: new Map(), projections: new Map(), pendingRequestDetails: new Map() };
    let home = buildStandbyPhoneView({ key: 'home', state, t3 });
    assert.equal(home.places.some((place) => place.key === 'usage'), false);
    assert.equal(buildStandbyPhoneView({ key: 'usage', state, t3 }).dashboard, undefined);

    state.syncSnapshot({ syncedAt: 1, usage });
    home = buildStandbyPhoneView({ key: 'home', state, t3 });
    const row = home.places.find((place) => place.key === 'usage');
    assert.equal(row.state, 'Claude: 29% left this week');
    const page = buildStandbyPhoneView({ key: 'usage', state, t3 });
    assert.equal(page.title, 'Usage');
    assert.equal(page.back, 'home');
    assert.deepEqual(page.dashboard.spans[0].bars, usage.spans[0].bars);
    assert.equal(page.dashboard.spans[0].models[0].cost, 'Unpriced · 37M tokens');
    assert.equal(page.dashboard.at, usage.at, 'the page can say when the Mac added these up');
    assert.equal(page.macAsleep, true, 'and that the Mac is asleep, so they may be out of date');
  });
});
