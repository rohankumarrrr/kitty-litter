import { answerIdOf, markOfCard, readAnswerId, ThreadRequests } from './answers.mjs';

const read = new WeakMap();

export function requestsOf(threadId, projection) {
  if (!read.has(projection)) read.set(projection, new ThreadRequests(threadId, projection));
  return read.get(projection);
}

function wordsOnCard(card) {
  if (card.choice) return [card.choice.choose, ...card.choice.options.flatMap((option) => [option.label, option.does])];
  if (card.idea) return [card.idea.idea, card.idea.why, card.idea.size];
  return [];
}

function saysTheSame(a, b) {
  return JSON.stringify(wordsOnCard(a)) === JSON.stringify(wordsOnCard(b));
}

const TITLES = { ask: 'Request', choose: 'Choice', change: 'Settings request', idea: 'Idea' };

function cardOf(thread, { run, at, mark, request }) {
  const card = {
    id: `server:${thread.id}:${run}:${mark}`,
    request: answerIdOf(run, mark),
    threadID: thread.id,
    threadTitle: thread.title || TITLES[request.type],
    kittenID: thread.ownerId,
    at: at || thread.updatedAt,
    machine: 'server',
  };
  switch (request.type) {
    case 'ask':
      return { ...card, kind: 'decision', text: request.ask.ask, ask: request.ask };
    case 'choose':
      return { ...card, kind: 'decision', text: request.choice.why, choice: request.choice };
    case 'change': {
      const { file, why } = request.change;
      return { ...card, kind: 'decision', text: `Requested change to ${file}${why ? `: ${why}` : ''}`, change: request.change };
    }
    default:
      return { ...card, idea: request.idea };
  }
}

function readFromWords(entry, thread) {
  const run = readAnswerId(entry.request)?.run;
  const mark = markOfCard(entry.threadID, entry);
  if (thread?.asking?.answerTo(run, mark)) return null;
  const hasMovedOn = !run || (thread && run !== (thread.asking?.lastRun ?? thread.lastRunID));
  return hasMovedOn ? { ...entry, ask: undefined } : { ...entry, canAnswer: true };
}

function asItStands(entry, thread) {
  const known = readAnswerId(entry.request);
  const mark = known?.mark ?? markOfCard(entry.threadID, entry);
  const asking = thread?.asking;
  const newest = asking?.newest(mark);
  const run = newest && (!known || asking.turns.get(newest.run) > (asking.turns.get(known.run) ?? 0))
    ? newest.run
    : known?.run ?? `card-${entry.id}`;
  if (asking?.answerTo(run, mark) || asking?.isTakenBack(run, mark)) return null;
  const isSameRequest = run === known?.run;
  if (newest && !isSameRequest) {
    const card = cardOf(thread, newest);
    if (!saysTheSame(card, entry)) return { ...card, macID: entry.id, canAnswer: true };
  }
  return { ...entry, request: answerIdOf(run, mark), canAnswer: Boolean(newest) || !thread?.isWhole };
}

function hasBeenToTheMac(run, { turns }, listed) {
  const heard = turns.get(listed?.lastRunID) ?? 0;
  return turns.get(run) < heard || turns.get(run) === heard && !listed.isWorking;
}

export function standingCards({ snapshot, handled, threads }) {
  const cards = [];
  const shown = new Set();
  const macNamesRequests = Array.isArray(snapshot.waiting?.settled);
  for (const entry of [...(snapshot.waiting?.reports || []), ...(snapshot.waiting?.ideas || [])]) {
    if (handled.ids.has(entry.id) || handled.requests.has(entry.request)) continue;
    if (entry.kind !== undefined && entry.kind !== 'decision' && handled.kinds.has(entry.kind)) continue;
    const thread = threads.get(entry.threadID);
    const isRequest = entry.change || entry.choice || entry.ask || entry.idea;
    const card = !isRequest
      ? entry
      : entry.ask?.readFromWords
        ? readFromWords(entry, thread)
        : asItStands(entry, thread);
    if (!card || handled.requests.has(card.request)) continue;
    cards.push(card);
    if (card.request) shown.add(card.request);
  }
  const live = [];
  for (const thread of threads.values()) {
    if (thread.isWorking || !thread.asking) continue;
    for (const asked of thread.asking.inLastReport()) {
      if (hasBeenToTheMac(asked.run, thread.asking, snapshot.listed?.[thread.id])) continue;
      const card = { ...cardOf(thread, asked), canAnswer: true };
      if (shown.has(card.request) || handled.requests.has(card.request) || handled.ids.has(card.id)) continue;
      if (!thread.asking.answerTo(asked.run, asked.mark)) live.push(card);
    }
  }
  const all = [...live, ...cards].map((card) => (card.canAnswer ? { ...card, canAnswer: macNamesRequests && card.machine === 'server' } : card));
  return { reports: all.filter((card) => !card.idea), ideas: all.filter((card) => card.idea) };
}
