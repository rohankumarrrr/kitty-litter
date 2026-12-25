import crypto from 'node:crypto';
import { extractRequestsFromReply } from './requests.mjs';

const PREFIX = 'shades-answer:';
const SPACES = /[\t-\r \u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000\ufeff]+/g;

export function hashOf(parts) {
  const hash = crypto.createHash('sha256');
  for (const part of parts) {
    const bytes = Buffer.from(part, 'utf8');
    hash.update(`${bytes.length}:`).update(bytes);
  }
  return hash.digest('hex').slice(0, 32);
}

const onOneLine = (text) => text.replace(SPACES, ' ').replace(/^ | $/g, '');

export function markOf({ threadId, kind, words }) {
  return hashOf([threadId, kind, ...words].map((part) => onOneLine(String(part ?? ''))));
}

function askedBy(card) {
  if (card.change) return { kind: 'change', words: [card.change.file, card.change.replace, card.change.with] };
  if (card.choice) return { kind: 'choose', words: [card.choice.choose] };
  if (card.ask) return { kind: card.ask.readFromWords ? 'read' : 'ask', words: [card.ask.ask] };
  if (card.idea) return { kind: 'idea', words: [card.idea.idea] };
  return null;
}

export function markOfCard(threadId, card) {
  const asked = askedBy(card);
  return asked && markOf({ threadId, ...asked });
}

export function answerIdOf(run, mark) {
  return `${PREFIX}${run}:${mark}`;
}

export function readAnswerId(id) {
  if (typeof id !== 'string' || !id.startsWith(PREFIX)) return null;
  const end = id.lastIndexOf(':');
  const run = id.slice(PREFIX.length, end);
  return run ? { run, mark: id.slice(end + 1) } : null;
}

function list(value) {
  return Array.isArray(value) ? value.filter((item) => item && typeof item === 'object') : [];
}

function reportsOf(threadId, projection, runs) {
  const said = new Map();
  for (const item of list(projection.turnItems)) {
    if (item.type !== 'assistant_message' || item.parentItemId || !item.runId) continue;
    if (String(item.id || '').includes('thinking') || typeof item.text !== 'string' || !item.text.trim()) continue;
    const at = Date.parse(item.startedAt || item.updatedAt || '') || 0;
    if (at >= (said.get(item.runId)?.at ?? 0)) said.set(item.runId, { at, text: item.text });
  }
  return runs.filter((run) => run.status === 'completed' && said.has(run.id)).map((run) => {
    const requests = new Map();
    const takenBack = new Set();
    for (const request of extractRequestsFromReply(said.get(run.id).text)) {
      if (request.type === 'withdraw') {
        for (const kind of ['ask', 'choose', 'idea']) takenBack.add(markOf({ threadId, kind, words: [request.target] }));
        continue;
      }
      const mark = markOfCard(threadId, request);
      if (mark) requests.set(mark, request);
    }
    return { run: run.id, at: Date.parse(run.completedAt || '') || said.get(run.id).at || null, requests, takenBack };
  });
}

export class ThreadRequests {
  constructor(threadId, projection) {
    const runs = list(projection.runs);
    this.turns = new Map(runs.map((run, index) => [run.id, typeof run.ordinal === 'number' ? run.ordinal : index + 1]));
    this.lastRun = projection.thread?.latestRunId || runs[runs.length - 1]?.id || null;
    this.reports = reportsOf(threadId, projection, [...runs].sort((a, b) => this.turns.get(a.id) - this.turns.get(b.id)));
    this.answers = new Map();
    const sent = [
      ...list(projection.messages).map((message) => [message.id, message.runId, message.text]),
      ...runs.map((run) => [run.userMessageId, run.id]),
      ...list(projection.turnItems).filter((item) => item.type === 'user_message').map((item) => [item.messageId, item.runId, item.text]),
    ];
    for (const [id, run, text] of sent) {
      const answer = readAnswerId(id);
      if (!answer) continue;
      const known = this.answers.get(id);
      this.answers.set(id, {
        mark: answer.mark,
        turns: [...(known?.turns ?? []), ...(this.turns.has(run) ? [this.turns.get(run)] : [])],
        text: known?.text ?? (typeof text === 'string' ? text : null),
      });
    }
  }

  knows(run) {
    return this.turns.has(run);
  }

  answerTo(run, mark) {
    const exact = this.answers.get(answerIdOf(run, mark));
    if (exact || !this.knows(run)) return exact || null;
    return this.#alike(mark).find(({ turns }) => Math.max(0, ...turns) > this.turns.get(run)) || null;
  }

  mayHaveAnAnswer(run, mark) {
    return !this.answerTo(run, mark) && this.#alike(mark).some(({ turns }) => turns.length === 0);
  }

  #alike(mark) {
    return [...this.answers.values()].filter((answer) => answer.mark === mark);
  }

  isTakenBack(run, mark) {
    return this.reports.some((report) => this.turns.get(report.run) > this.turns.get(run) && report.takenBack.has(mark));
  }

  askedIn(run, mark) {
    return this.#asking(this.reports.find((report) => report.run === run), mark);
  }

  newest(mark) {
    return this.#asking(this.reports.findLast((report) => report.requests.has(mark)), mark);
  }

  #asking(report, mark) {
    const request = report?.requests.get(mark);
    return request ? { run: report.run, at: report.at, mark, request } : null;
  }

  inLastReport() {
    const report = this.reports[this.reports.length - 1];
    return report ? [...report.requests.keys()].map((mark) => this.#asking(report, mark)) : [];
  }
}
