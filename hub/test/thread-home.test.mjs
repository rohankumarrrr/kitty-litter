import assert from 'node:assert/strict';
import fs from 'node:fs';
import { it } from 'node:test';
import { HubState } from '../src/state.mjs';
import { buildStandbyPhoneView, placeKeyOfKitten, placeKeyOfThread } from '../src/view.mjs';
import { makeTempDir } from './helpers.mjs';

const kitten = (name, runsOn) => ({
  id: `/k/${name}`, name, folder: `/k/${name}`, project: null, workspace: null,
  role: 'Helper', covers: 'Work', planned: false, seesScreen: true, runsOn, color: '#7c5cff',
});

it('says which kitten a thread is with wherever you open it, two in one colour included', () => {
  const dir = makeTempDir();
  try {
    const state = new HubState({ stateDir: dir, bridgeToken: 'thread-home' });
    state.snapshot.kittens = [kitten('Alpha', 'server'), kitten('Beta', 'server'), kitten('Gamma', 'mac')];
    const t3 = {
      connected: true, environmentId: 'env-home', pendingRequestDetails: new Map(), scheduledTasks: new Map(), projections: new Map(),
      projects: new Map(['Alpha', 'Beta', 'Gamma', 'shared'].map((name) => [name, { id: name, title: name, workspaceRoot: `/k/${name}` }])),
      threads: new Map(['Alpha', 'Beta', 'Gamma', 'shared'].map((name) => [`with ${name}`, {
        id: `with ${name}`, projectId: name, title: 'Work', status: 'completed', createdBy: 'user', lineage: {}, updatedAt: new Date().toISOString(),
      }])),
      workingLines: () => null, startOfRead: () => null,
    };
    const page = (key) => buildStandbyPhoneView({ key, state, t3 });
    for (const { id, name } of state.snapshot.kittens) {
      for (const openedFrom of ['activity', 'threads', placeKeyOfKitten(id)]) {
        const { home, places } = page(placeKeyOfThread(`with ${name}`, openedFrom));
        assert.equal(places.find((place) => place.key === home)?.title, name, openedFrom);
      }
    }
    assert.equal('home' in page(placeKeyOfThread('with shared', 'threads')), false, 'and says nothing of one no kitten owns');
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
