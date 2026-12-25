import assert from 'node:assert/strict';
import fs from 'node:fs';
import { describe, it } from 'node:test';
import { hides, showingWhatHides } from '../src/hidden.mjs';
import { extractRequestsFromReply, fingerprintOf, isTheSameIdea } from '../src/requests.mjs';

const read = (name) => JSON.parse(fs.readFileSync(new URL(name, import.meta.url), 'utf8'));

const WORDS = {
  ask: ({ ask }) => [ask.ask, ask.why],
  choose: ({ choice }) => [choice.choose, choice.why, ...choice.options.flatMap(({ label, does }) => [label, does])],
  idea: ({ idea }) => [idea.idea, idea.why, idea.size],
  change: ({ change }) => [change.file, change.replace, change.with, change.why],
  withdraw: ({ target }) => [target],
};
const wordsOf = (request) => (request.type === 'needsMac' ? ['needs', 'mac'] : [request.type, ...WORDS[request.type](request)]);

describe('A request as the phone hub reads it', () => {
  it('says what your Mac reads in the same reply, or nothing', () => {
    for (const { what, reply, requests } of read('request-blocks.json')) {
      assert.deepEqual(extractRequestsFromReply(reply).map(wordsOf), requests, `${what}: hub/src/requests.mjs and ChangeRequest.swift must read one reply the same, or one request could be two cards`);
    }
  });

  it('takes two ideas for one when your Mac does', () => {
    for (const { idea, fingerprint, sameAs } of read('idea-fingerprints.json')) {
      assert.equal(fingerprintOf(idea), fingerprint, `hub/src/requests.mjs and IdeaRequest.swift must tell ideas apart the same way, or one taken back on your Mac could still be answered here: ${idea}`);
      if (sameAs) {
        assert.equal(isTheSameIdea(idea, sameAs), true, `clipped boundary should match: ${idea}`);
        assert.equal(isTheSameIdea(sameAs, idea), true, `clipped boundary should match in reverse: ${sameAs}`);
      }
    }
    assert.equal(isTheSameIdea('Sort by date', 'Sort by size'), false);
    assert.equal(isTheSameIdea('w'.repeat(199), 'w'.repeat(301)), false);
    assert.equal(isTheSameIdea(`Sort${'\u2014'.repeat(296)}date`, 'Sorting date'), false);
  });

  it('knows the same hidden letters as your Mac, over all of Unicode', () => {
    const hidden = read('hidden-letters.json').map((range) => range.split('-').map((code) => parseInt(code, 16))).map(([first, last = first]) => [first, last]);
    const listed = (code) => hidden.some(([first, last]) => first <= code && code <= last);
    const wrong = [];
    for (let code = 0; code <= 0x10ffff; code += 1) {
      const letter = String.fromCodePoint(code);
      if (listed(code) !== hides(letter) && !(hides(letter) && /\p{Cn}/u.test(letter))) wrong.push(code.toString(16));
    }
    assert.deepEqual(wrong, [], 'hub/src/hidden.mjs and hub/test/hidden-letters.json differ, and ChangeRequests.hides must say the same');
    assert.equal(showingWhatHides('caf\u00e9 \u{1f408}\n\t\u202e\u{e0041}.'), 'caf\u00e9 \u{1f408}\n\t\\u{202e}\\u{e0041}.');
  });
});
