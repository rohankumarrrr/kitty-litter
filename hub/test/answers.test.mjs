import assert from 'node:assert/strict';
import fs from 'node:fs';
import { describe, it } from 'node:test';
import { answerIdOf, markOf, readAnswerId } from '../src/answers.mjs';
import { formatAskAnswerNote, formatChoiceAnswerNote, formatIdeaAnswerNote } from '../src/requests.mjs';

const read = (name) => JSON.parse(fs.readFileSync(new URL(name, import.meta.url), 'utf8'));

describe('What your Mac and the phone hub both have to say the same', () => {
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
