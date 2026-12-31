import crypto from 'node:crypto';
import { extractRequestsFromReply, isTheSameIdea } from './requests.mjs';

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

export function wordsAsked({ change, choice, ask, idea }) {
  if (change) return ['change', change.file, change.replace, change.with, change.why];
  if (choice) return ['choose', choice.choose, choice.why, ...choice.options.flatMap((option) => [option.label, option.does])];
  if (ask) return [ask.readFromWords ? 'read' : 'ask', ask.ask, ask.why];
  return idea ? ['idea', idea.idea, idea.why, idea.size] : null;
}

export const inFull = (part) => (part === undefined || part === null ? '-' : `+${part}`);

export function markOfWords(card) {
  return hashOf(wordsAsked(card).map(inFull));
}

function asksForTheSame(one, other) {
  const [first, second] = [one, other].map(askedBy);
  if (first?.kind !== second?.kind) return false;
  return first.kind === 'idea' ? isTheSameIdea(...first.words, ...second.words) : markOf({ threadId: '', ...first }) === markOf({ threadId: '', ...second });
}

function takesBack(target, card) {
  const { kind, words: [asked] } = askedBy(card);
  if (kind === 'idea') return isTheSameIdea(target, asked);
  return kind !== 'read' && onOneLine(target).normalize() === onOneLine(asked).normalize();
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

const STOPPED = ['interrupted', 'failed', 'cancelled'];
const TERMINAL = new Set([...STOPPED, 'completed', 'rolled_back']);
const IDLE_THREAD_STATUSES = new Set(['idle', ...TERMINAL]);
const WORKING_STATUSES = new Set(['preparing', 'queued', 'starting', 'running', 'waiting']);
export const isWorkingStatus = (status) => !IDLE_THREAD_STATUSES.has(status);
const RUN_STATUSES = new Set([...TERMINAL, ...WORKING_STATUSES]);
const MESSAGE_ROLES = new Set(['user', 'assistant', 'system']);

const isName = (value) => typeof value === 'string' && value !== '';
const isNameOrNull = (value) => value === null || isName(value);
const isTime = (value) => typeof value === 'string' && Number.isFinite(Date.parse(value));
const isTimeOrAbsent = (value) => value === undefined || value === null || isTime(value);
const areAll = (values, isRight) => Array.isArray(values) && values.every((value) => Boolean(value) && isRight(value));
const areAllDifferent = (values) => new Set(values).size === values.length;
export const fitsThread = (threadId) => (part) => part.threadId === undefined || part.threadId === threadId;

function isRunInFull({ id, ordinal, status, userMessageId, startedAt, completedAt }) {
  return isName(id)
    && Number.isInteger(ordinal)
    && ordinal >= 1
    && RUN_STATUSES.has(status)
    && isName(userMessageId)
    && isTimeOrAbsent(startedAt)
    && isTimeOrAbsent(completedAt);
}

function isMessageInFull({ id, role, text, textOmitted, streaming, createdAt }) {
  return isName(id)
    && MESSAGE_ROLES.has(role)
    && !(role !== 'user' && readAnswerId(id))
    && !textOmitted
    && typeof text === 'string'
    && (role === 'assistant' ? (streaming === undefined || typeof streaming === 'boolean') : (streaming === undefined || streaming === false))
    && isTimeOrAbsent(createdAt);
}

function isItemInFull({ id, type, messageId, runId, parentItemId, text, streaming, textOmitted, startedAt, updatedAt }) {
  if (!isName(id) || !isName(type) || !isTimeOrAbsent(startedAt) || !isTimeOrAbsent(updatedAt)) return false;
  if (type === 'user_message') return isName(messageId) && (parentItemId === undefined || parentItemId === null) && !textOmitted && (streaming === undefined || streaming === false);
  if (type !== 'assistant_message') return true;
  return isName(messageId)
    && !readAnswerId(messageId)
    && [runId, parentItemId].every(isNameOrNull)
    && typeof text === 'string'
    && typeof streaming === 'boolean'
    && !textOmitted
    && (isTime(startedAt) || isTime(updatedAt));
}

function list(value) {
  return Array.isArray(value) ? value.filter((item) => item && typeof item === 'object') : [];
}

const hasWords = ({ text }) => typeof text === 'string' && text.trim() !== '';
const timestampOf = (value) => {
  const parsed = Date.parse(value || '');
  return Number.isFinite(parsed) ? parsed : 0;
};
const whenSaid = ({ startedAt, updatedAt }) => timestampOf(startedAt || updatedAt);
const whenUpdated = ({ updatedAt, startedAt }) => timestampOf(updatedAt || startedAt);

function isLaterThan(one, other) {
  const start = whenSaid(one) - whenSaid(other);
  if (start !== 0) return start > 0;
  const updated = whenUpdated(one) - whenUpdated(other);
  if (updated !== 0) return updated > 0;
  return Number.isInteger(one.ordinal) && Number.isInteger(other.ordinal) && one.ordinal > other.ordinal;
}

const isThinking = ({ id }) => String(id || '').includes('thinking');

function isReply(item) {
  return item.type === 'assistant_message' && !item.parentItemId && !isThinking(item) && hasWords(item);
}

function requestsIn(threadId, { text }) {
  const written = extractRequestsFromReply(text);
  return {
    requests: new Map(written.flatMap((request) => (askedBy(request) ? [[markOfCard(threadId, request), request]] : []))),
    takenBack: written.filter(({ type }) => type === 'withdraw').map(({ target }) => target),
  };
}

const isAbout = ({ requests, takenBack }, card) => [...requests.values()].some((request) => asksForTheSame(request, card)) || takenBack.some((target) => takesBack(target, card));

const hasSameTime = (one, other) => whenSaid(one) === whenSaid(other) && whenUpdated(one) === whenUpdated(other);

function lastRepliesIn(threadId, said, hasOrdinals) {
  const replies = new Map();
  for (const item of said) {
    const current = replies.get(item.runId);
    const before = current?.latest;
    const tied = Boolean(current?.tied) || (!hasOrdinals && current?.items.some((other) => hasSameTime(other, item)));
    const items = current ? [...current.items, item] : [item];
    replies.set(item.runId, {
      last: item,
      latest: before && isLaterThan(before, item) ? before : item,
      tied,
      items,
    });
  }
  return new Map([...replies].map(([run, { last, latest, tied }]) => [run, { ...requestsIn(threadId, latest), at: whenSaid(latest), isFinished: !tied && last === latest && latest.streaming === false }]));
}

// Outside the repo: T3 sends all of these with every whole thread, but names a thread's latest run only in its list.
function isInFull(threadId, { thread, runs, messages, turnItems }) {
  if (thread?.id !== threadId) return false;
  if (!areAll(runs, isRunInFull) || !areAll(messages, isMessageInFull) || !areAll(turnItems, isItemInFull)) return false;
  if (!areAllDifferent(runs.map(({ id }) => id)) || !areAllDifferent(runs.map(({ ordinal }) => ordinal))) return false;
  if (!runs.every(({ ordinal }) => ordinal <= runs.length)) return false;
  if (!areAllDifferent(messages.map(({ id }) => id)) || !areAllDifferent(turnItems.map(({ id }) => id))) return false;
  if (!areAllDifferent(turnItems.filter((item) => item.type === 'assistant_message' || item.type === 'user_message').map(({ messageId }) => messageId))) return false;
  const belongs = fitsThread(threadId);
  if (!runs.every(belongs) || !messages.every(belongs) || !turnItems.every(belongs)) return false;
  const known = new Set(runs.map(({ id }) => id));
  const hasKnownRun = ({ runId }) => runId === undefined || runId === null || known.has(runId);
  if (!messages.every(hasKnownRun) || !turnItems.every(hasKnownRun)) return false;
  const needsRun = ({ runId }) => isName(runId) && known.has(runId);
  if (!messages.filter(({ role }) => role === 'assistant' || role === 'user').every(needsRun)) return false;
  if (!turnItems.filter((item) => !item.parentItemId && (item.type === 'assistant_message' || item.type === 'user_message')).every(needsRun)) return false;
  const hasOrdinals = turnItems.some(({ ordinal }) => ordinal !== undefined);
  if (hasOrdinals && !turnItems.every((item, index) => Number.isInteger(item.ordinal) && (index === 0 || item.ordinal > turnItems[index - 1].ordinal))) return false;
  return thread.latestRunId === undefined || runs.some(({ id }) => id === thread.latestRunId);
}

export const IN_PART = { isInFull: false, runsInDoubt: new Set(), strays: [] };

// Outside the repo: T3 stores every reply twice, once among a thread's rows and once among its messages, and the message that starts a run among both.
export function wholenessOf(threadId, projection) {
  const [runs, messages, items] = [projection.runs, projection.messages, projection.turnItems].map(list);
  const known = new Set(runs.map(({ id }) => id));
  const entry = (id, { runId, text }) => JSON.stringify([id, runId, text]);
  const replies = items.filter(isReply);
  const spoken = messages.filter((message) => message.role === 'assistant' && !isThinking(message) && hasWords(message));
  const silentAssistant = messages.filter((message) => message.role === 'assistant' && !hasWords(message));
  const silentAssistantRows = items.filter((item) => item.type === 'assistant_message' && !item.parentItemId && !isThinking(item) && !hasWords(item));
  const userRows = items.filter((item) => item.type === 'user_message');
  const amongRows = new Set(replies.map((item) => entry(item.messageId, item)));
  const amongMessages = new Set(spoken.map((message) => entry(message.id, message)));
  const userMessages = new Set(messages.filter((message) => message.role === 'user').map((message) => entry(message.id, message)));
  const messageIds = new Set(messages.map(({ id }) => id));
  const messageById = new Map(messages.map((message) => [message.id, message]));
  const userRowByMessageId = new Map(userRows.map((item) => [item.messageId, item]));
  const hasRunMismatch = runs.some((run) => {
    const message = messageById.get(run.userMessageId);
    const row = userRowByMessageId.get(run.userMessageId);
    return (message && message.runId !== run.id) || (row && row.runId !== run.id);
  }) || userRows.some((row) => {
    const message = messageById.get(row.messageId);
    return message && message.runId !== row.runId;
  });
  const silentInDoubt = [...silentAssistant, ...silentAssistantRows];
  const missingUsers = userRows.filter((item) => !userMessages.has(entry(item.messageId, item)));
  const missing = [...spoken.filter((message) => !amongRows.has(entry(message.id, message))), ...replies.filter((item) => !amongMessages.has(entry(item.messageId, item)))];
  const hasUnknownMissing = [...missing, ...silentInDoubt, ...missingUsers].some(({ runId }) => !runId || !known.has(runId));
  return {
    isInFull: isInFull(threadId, projection) && !hasUnknownMissing && !hasRunMismatch,
    runsInDoubt: new Set([...missing.map(({ runId }) => runId), ...silentInDoubt.map(({ runId }) => runId), ...missingUsers.map(({ runId }) => runId), ...runs.filter(({ userMessageId }) => !messageIds.has(userMessageId)).map(({ id }) => id)]),
    strays: [...replies, ...missing].filter(({ runId }) => !known.has(runId)).map((said) => requestsIn(threadId, said)),
  };
}

const isToMakeRoom = (item) => item.type === 'user_message' && (Boolean(item.idleCompaction) || String(item.text).trim().toLowerCase() === '/compact');

export class ThreadRequests {
  constructor(threadId, projection) {
    const runs = list(projection.runs);
    const messages = list(projection.messages);
    const items = list(projection.turnItems);
    const belongs = fitsThread(threadId);
    const hasConsistentRuns = areAll(runs, isRunInFull)
      && runs.every(belongs)
      && areAllDifferent(runs.map(({ id }) => id))
      && areAllDifferent(runs.map(({ ordinal }) => ordinal));
    this.threadId = threadId;
    this.matchesThread = projection.thread?.id === threadId;
    this.hasValidRunOrder = hasConsistentRuns && runs.every(({ ordinal }) => ordinal <= runs.length);
    Object.assign(this, projection.wholeness ?? wholenessOf(threadId, projection));
    this.turns = new Map(runs.map((run, index) => [run.id, typeof run.ordinal === 'number' ? run.ordinal : index + 1]));
    this.runs = [...runs].sort((a, b) => this.turns.get(a.id) - this.turns.get(b.id));
    this.said = items.filter(isReply);
    this.streamingRuns = new Set([
      ...items.filter((item) => item.type === 'assistant_message' && item.streaming !== false).map(({ runId }) => runId),
      ...messages.filter((message) => message.role === 'assistant' && message.streaming === true).map(({ runId }) => runId),
    ]);
    const hasOrdinals = items.some(({ ordinal }) => ordinal !== undefined);
    this.replies = lastRepliesIn(threadId, this.said, hasOrdinals);
    const canReadReports = this.matchesThread && (projection.wholeness === IN_PART ? hasConsistentRuns : this.hasValidRunOrder);
    this.reports = canReadReports
      ? this.runs.filter(({ id, status }) => status === 'completed' && this.replies.has(id))
        .map(({ id, completedAt }) => ({ run: id, ...this.replies.get(id), at: Date.parse(completedAt || '') || this.replies.get(id).at || null }))
      : [];
    this.runsToMakeRoom = new Set(items.filter(isToMakeRoom).map(({ messageId }) => messageId));

    const seenAnswers = new Map();
    const recordAnswer = (id, run, text, isComplete, hasText = true) => {
      const answer = readAnswerId(id);
      if (!answer) return;
      let seen = seenAnswers.get(id);
      if (!seen) {
        seen = { mark: answer.mark, runs: new Set(), texts: new Set(), incomplete: false, hasUnknownRun: false };
        seenAnswers.set(id, seen);
      }
      if (run !== undefined && run !== null) {
        seen.runs.add(run);
        if (!this.turns.has(run)) seen.hasUnknownRun = true;
      }
      if (!isComplete) {
        seen.incomplete = true;
      } else if (hasText) {
        if (typeof text === 'string' && text !== '') seen.texts.add(text);
        else seen.incomplete = true;
      }
    };
    const hasMessagesList = Array.isArray(projection.messages);
    const messageIdCounts = new Map();
    for (const message of messages) {
      if (isName(message.id)) messageIdCounts.set(message.id, (messageIdCounts.get(message.id) ?? 0) + 1);
    }
    const validUserMessageIds = new Set();
    for (const message of messages) {
      if (!readAnswerId(message.id)) continue;
      const isValid = message.role === 'user'
        && belongs(message)
        && messageIdCounts.get(message.id) === 1
        && isMessageInFull(message)
        && message.text !== ''
        && (message.runId === undefined || message.runId === null || this.turns.has(message.runId));
      if (isValid) validUserMessageIds.add(message.id);
      recordAnswer(message.id, message.runId, message.text, isValid, true);
    }
    for (const run of runs) {
      if (!belongs(run)) continue;
      recordAnswer(run.userMessageId, run.id, null, true, false);
    }
    const itemMessageIdCounts = new Map();
    for (const item of items) {
      if ((item.type === 'user_message' || item.type === 'assistant_message') && isName(item.messageId)) {
        itemMessageIdCounts.set(item.messageId, (itemMessageIdCounts.get(item.messageId) ?? 0) + 1);
      }
    }
    for (const item of items) {
      if (!readAnswerId(item.messageId)) continue;
      if (item.type === 'assistant_message') {
        recordAnswer(item.messageId, item.runId, null, false, true);
        continue;
      }
      if (item.type !== 'user_message') continue;
      const isValid = belongs(item)
        && itemMessageIdCounts.get(item.messageId) === 1
        && isItemInFull(item)
        && typeof item.text === 'string'
        && item.text !== ''
        && this.turns.has(item.runId)
        && (!hasMessagesList || validUserMessageIds.has(item.messageId));
      recordAnswer(item.messageId, item.runId, item.text, isValid, true);
    }
    this.answers = new Map();
    for (const [id, seen] of seenAnswers) {
      const tainted = seen.incomplete || seen.hasUnknownRun || seen.runs.size > 1 || seen.texts.size > 1;
      const [onlyRun] = seen.runs;
      const [onlyText] = seen.texts;
      const turns = !tainted && seen.runs.size === 1 && this.turns.has(onlyRun) ? [this.turns.get(onlyRun)] : [];
      this.answers.set(id, {
        mark: seen.mark,
        turns,
        text: tainted ? null : (onlyText ?? null),
        incomplete: tainted,
      });
    }
  }

  knows(run) {
    return this.turns.has(run);
  }

  answerTo(run, mark) {
    if (!this.matchesThread) return null;
    const exact = this.answers.get(answerIdOf(run, mark));
    if (exact) return exact;
    if (!this.hasValidRunOrder || !this.knows(run)) return null;
    return this.#alike(mark).find(({ turns }) => turns.length > 0 && Math.max(...turns) > this.turns.get(run)) || null;
  }

  mayHaveAnAnswer(run, mark) {
    return !this.answerTo(run, mark) && this.#alike(mark).some(({ turns }) => turns.length === 0);
  }

  #alike(mark) {
    return [...this.answers.values()].filter((answer) => answer.mark === mark);
  }

  isTakenBack(run, card) {
    return this.reports.some((report) => this.turns.get(report.run) > this.turns.get(run) && report.takenBack.some((target) => takesBack(target, card)));
  }

  isUpToDateWith(listed, macsListed) {
    const macRuns = typeof macsListed === 'string'
      ? [macsListed]
      : [macsListed?.lastRunID, macsListed?.activeRunID].filter(Boolean);
    return this.isInFull
      && this.knows(listed?.latestRunId)
      && (listed.activeRunId === null || this.knows(listed.activeRunId))
      && macRuns.every((run) => this.knows(run));
  }

  stillAsks(run, card) {
    const mark = markOfCard(this.threadId, card);
    const asked = this.askedIn(run, mark);
    if (!this.isInFull || !asked || markOfWords(asked.request) !== markOfWords(card)) return false;
    if (!this.replies.get(run).isFinished || this.runsInDoubt.has(run) || this.streamingRuns.size > 0) return false;
    if (this.runs.some(({ status }) => !TERMINAL.has(status))) return false;
    if (this.answerTo(run, mark) || this.mayHaveAnAnswer(run, mark)) return false;
    const since = this.runs.filter(({ id }) => this.turns.get(id) > this.turns.get(run));
    return since.every((later) => this.#leavesAlone(later, card)) && !this.strays.some((words) => isAbout(words, card));
  }

  #leavesAlone({ id, status, userMessageId }, card) {
    if (this.runsInDoubt.has(id) || this.streamingRuns.has(id)) return false;
    if (status === 'rolled_back') return true;
    const speaksOfIt = this.said.some((item) => item.runId === id && isAbout(requestsIn(this.threadId, item), card));
    if (speaksOfIt) return false;
    const reply = this.replies.get(id);
    return STOPPED.includes(status) || status === 'completed' && (reply ? reply.isFinished : this.runsToMakeRoom.has(userMessageId));
  }

  askedIn(run, mark) {
    return this.#asking(this.reports.find((report) => report.run === run), mark);
  }

  newest(card) {
    const report = this.reports.findLast(({ requests }) => [...requests.values()].some((request) => asksForTheSame(request, card)));
    const [mark] = [...(report?.requests ?? [])].findLast(([, request]) => asksForTheSame(request, card)) ?? [];
    return this.#asking(report, mark);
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
