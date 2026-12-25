import assert from 'node:assert/strict';
import fs from 'node:fs';
import { describe, it } from 'node:test';
import { answersTo } from '../src/actions.mjs';
import { answerIdOf, markOf, readAnswerId, ThreadRequests } from '../src/answers.mjs';
import { shownOn } from '../src/cards.mjs';
import { formatAskAnswerNote, formatChoiceAnswerNote, formatIdeaAnswerNote } from '../src/requests.mjs';
import { approvalSummary, parseAnswerForm, T3Client } from '../src/t3.mjs';
import { makeTempDir } from './helpers.mjs';

const read = (name) => JSON.parse(fs.readFileSync(new URL(name, import.meta.url), 'utf8'));

describe('What your Mac and the phone hub both have to say the same', () => {
  const { cards, approvals, questions } = read('shown-cards.json');
  const asked = ({ questions: parts }) => ({
    id: 'req-1', askedIn: 'th-1', form: parseAnswerForm(parts), text: parts[0].question, options: (parts[0].options || []).map(({ label }) => label), moreCount: parts.length - 1,
  });

  it('gives one card the same proof', () => {
    for (const { proof, ...card } of cards) assert.equal(shownOn(card), proof, `hub/src/cards.mjs and ShownCard.swift must prove one card the same: ${JSON.stringify(card)}`);
    for (const { kind, provider, item, related, summary, proof } of approvals) {
      assert.equal(approvalSummary(kind, { ...item, related }, provider), summary);
      assert.equal(shownOn({ id: 'req-1', askedIn: 'th-1', kind, summary }), proof, summary);
    }
    for (const question of questions) assert.equal(shownOn(asked(question)), question.proof, JSON.stringify(question.questions));
  });

  it('gives no two cards one proof, whichever part of them differs', () => {
    const proofs = [...cards, ...approvals.filter(({ summary }, index) => approvals.findIndex((one) => one.summary === summary) === index), ...questions].map(({ proof }) => proof);
    assert.equal(new Set(proofs).size, proofs.length);
  });

  it('sends the same for the same buttons of a question', () => {
    for (const question of questions) {
      for (const { given, sent } of question.answers) assert.deepEqual(answersTo(asked(question).form, given), sent, `hub/src/actions.mjs and T3Wire.answers must send the same for ${JSON.stringify(given)} to ${JSON.stringify(question.questions)}`);
    }
    assert.equal(answersTo(asked(questions[0]).form, [[3]]), null);
  });

  it('calls one request the same thing', () => {
    for (const { thread, run, kind, words, id } of read('answer-ids.json')) {
      assert.equal(answerIdOf(run, markOf({ threadId: thread, kind, words })), id, 'hub/src/answers.mjs and AnswerID.swift must name one request the same, or an answer on each could both be taken');
      assert.equal(readAnswerId(id).run, run);
    }
  });

  it('tells the thread the same words for one button', () => {
    for (const { ask, readFromWords = false, choice, idea, value, note } of read('answer-notes.json')) {
      const said = (choice && formatChoiceAnswerNote(choice, Number(value)))
        || (idea && formatIdeaAnswerNote(idea, value))
        || formatAskAnswerNote({ ask, readFromWords }, value === 'accept');
      assert.equal(said, note, 'hub/src/requests.mjs and Prompts+Changes.swift must say one answer the same, or neither can tell which button stood');
    }
  });
});

describe('An answer the phone hub finds in a thread', () => {
  const words = ['Merge it'];
  const mark = markOf({ threadId: 'th-1', kind: 'ask', words });
  const reply = '```shades-request\n{"ask": "Merge it"}\n```';
  const threadWith = (...sent) => new ThreadRequests('th-1', {
    runs: ['run-1', 'run-2', 'run-3'].map((id, index) => ({ id, ordinal: index + 1, status: 'completed' })),
    turnItems: [
      { id: 'said', type: 'assistant_message', runId: 'run-2', text: reply },
      ...sent.map(([asked, runId], index) => ({ id: `item-${index}`, type: 'user_message', runId, messageId: answerIdOf(asked, mark), text: 'They pressed Allow.' })),
    ],
  });
  const standing = (...sent) => [Boolean(threadWith(...sent).answerTo('run-2', mark)), threadWith(...sent).mayHaveAnAnswer('run-2', mark)];

  it('is neither older nor newer than an asking when its run is not known', () => {
    assert.deepEqual(standing(), [false, false]);
    assert.deepEqual(standing(['run-1', 'run-1']), [false, false], 'it came before');
    assert.deepEqual(standing(['run-1', 'run-3']), [true, false], 'it came after');
    for (const run of [undefined, null, 'run-9']) {
      assert.deepEqual(standing(['run-1', run]), [false, true], String(run));
      assert.deepEqual(standing(['run-2', run]), [true, false], 'it has the ID of this very asking');
      assert.deepEqual(standing(['run-1', run], ['run-2', 'run-3']), [true, false]);
    }
  });
});

describe('The ways an answer to a card can leave the phone hub', () => {
  const sources = new URL('../src/', import.meta.url);
  const naming = (words) => fs.readdirSync(sources).flatMap((file) => Array(fs.readFileSync(new URL(file, sources), 'utf8').split(words).length - 1).fill(file));

  it('are the two that read the card first', async () => {
    assert.deepEqual(naming('runtime-request.respond'), ['t3.mjs'], 'an answer to T3 goes only through T3Client.answerRequest');
    const client = new T3Client({ origin: 'http://127.0.0.1:1', stateDir: makeTempDir() });
    const sent = [];
    client.call = async (tag, payload) => { sent.push(payload); return {}; };
    await assert.rejects(client.dispatchMessage({ threadId: 'th-1', text: 'Yes', messageId: answerIdOf('run-1', 'a'.repeat(32)) }), /answerCard/);
    assert.deepEqual(sent, []);
    await client.dispatchMessage({ threadId: 'th-1', text: 'Go on', messageId: 'shades-continue:run-1:1' });
    assert.equal(sent.length, 1);
  });

  it('keep the same command when T3 only turns down steering, and take a new one when it still says no', async () => {
    const request = answerIdOf('run-1', 'a'.repeat(32));
    for (const [refusals, commands, refused] of [[0, [[request, 'steer']], []], [1, [[request, 'steer'], [request, undefined]], []], [2, [[request, 'steer'], [request, undefined], [`${request}:2`, undefined]], [1]]]) {
      const client = new T3Client({ origin: 'http://127.0.0.1:1', stateDir: makeTempDir() });
      const sent = [];
      const noted = [];
      client.getWholeThread = async () => ({});
      client.call = async (tag, { commandId, deliveryIntent }) => {
        sent.push([commandId, deliveryIntent]);
        if (sent.length <= refusals) throw Object.assign(new Error('Not now'), { rejected: true });
      };
      assert.equal(await client.answerCard({ threadId: 'th-1', request, answerTo: () => 'Yes', followUpBehavior: 'steer', lastRefused: 0, noteRefused: (number) => noted.push(number) }), true);
      assert.deepEqual([sent, noted], [commands, refused]);
    }
  });
});
