import { answerIdOf, hashOf, markOfCard, readAnswerId, ThreadRequests } from './answers.mjs';

const read = new WeakMap();

export function requestsOf(threadId, projection) {
  if (!read.has(projection)) read.set(projection, new ThreadRequests(threadId, projection));
  return read.get(projection);
}

function wordsAsked({ change, choice, ask, idea }) {
  if (change) return ['change', change.file, change.replace, change.with, change.why];
  if (choice) return ['choose', choice.choose, choice.why, ...choice.options.flatMap((option) => [option.label, option.does])];
  if (ask) return [ask.readFromWords ? 'read' : 'ask', ask.ask, ask.why];
  return idea ? ['idea', idea.idea, idea.why, idea.size] : null;
}

function wordsOn(card) {
  const asked = wordsAsked(card);
  if (asked) return [...asked, (card.change || card.choice || card.ask || card.idea).review, card.ask?.readFromWords ? card.text : null];
  if (card.form) return ['question', card.text, ...card.form.parts.flatMap((part) => [part.text, ...part.options, ...part.values, part.takesOwnWords, part.picksSeveral])];
  return [card.kind, card.text, card.summary, card.answer];
}

const inFull = (part) => (part === undefined || part === null ? '-' : `+${part}`);

export function shownOn(card) {
  return card.shown || hashOf([card.id, card.request, ...wordsOn(card)].map(inFull));
}

export function asTheMacShowed(row, rowsOnTheMac = []) {
  const onTheMac = rowsOnTheMac.find((one) => one?.id === row.id);
  const isTheSame = onTheMac && JSON.stringify(wordsOn(onTheMac).map(inFull)) === JSON.stringify(wordsOn(row).map(inFull));
  return isTheSame ? { ...row, shown: onTheMac.shown } : row;
}

function saysTheSame(a, b) {
  return JSON.stringify(wordsAsked(a).map(inFull)) === JSON.stringify(wordsAsked(b).map(inFull));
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
    case 'ask': {
      const { ask, why } = request.ask;
      return { ...card, kind: 'decision', text: why ? `${ask}\n\nIts reason: “${why}”` : ask, ask: request.ask };
    }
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
  if (!thread) return { ...entry, canAnswer: false };
  const run = readAnswerId(entry.request)?.run;
  if (thread.asking?.answerTo(run, markOfCard(entry.threadID, entry))) return null;
  const isTheLastRun = run && run === (thread.asking?.lastRun ?? thread.lastRunID);
  return isTheLastRun ? { ...entry, canAnswer: true } : { ...entry, ask: undefined };
}

function asItStands(entry, thread) {
  const known = readAnswerId(entry.request);
  const mark = known?.mark ?? markOfCard(entry.threadID, entry);
  const asIs = { ...entry, request: entry.request || answerIdOf(`card-${entry.id}`, mark) };
  if (!thread) return { ...asIs, canAnswer: false };
  const { asking } = thread;
  if (!asking) return { ...asIs, canAnswer: true };
  const isWhole = thread.isWhole && !thread.isBehind;
  const newest = asking.newest(mark);
  const isAskedAgain = newest && (asking.knows(known?.run) ? asking.turns.get(newest.run) > asking.turns.get(known.run) : isWhole);
  const run = isAskedAgain ? newest.run : known?.run;
  if (asking.answerTo(run, mark) || asking.isTakenBack(run, mark)) return null;
  const asked = asking.askedIn(run, mark);
  if (!asked) return { ...asIs, canAnswer: !isWhole };
  const card = cardOf(thread, asked);
  if (!saysTheSame(card, entry)) return { ...card, macID: entry.id, macShown: entry.shown, canAnswer: true };
  return run === known?.run ? { ...asIs, canAnswer: true } : { ...entry, request: card.request, macShown: entry.shown, shown: undefined, canAnswer: true };
}

function hasBeenToTheMac(run, { asking, isWhole, isBehind }, listed) {
  if (!listed?.lastRunID) return false;
  if (!asking.knows(listed.lastRunID)) return isWhole || isBehind;
  const heard = asking.turns.get(listed.lastRunID);
  return asking.turns.get(run) < heard || asking.turns.get(run) === heard && !listed.isWorking;
}

export function standingCards({ snapshot, handled, threads }) {
  const cards = [];
  const shown = new Set();
  const macNamesRequests = Array.isArray(snapshot.waiting?.settled);
  for (const entry of [...(snapshot.waiting?.reports || []), ...(snapshot.waiting?.ideas || [])]) {
    if (handled.hides(entry) || handled.requests.has(entry.request)) continue;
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
      if (hasBeenToTheMac(asked.run, thread, snapshot.listed?.[thread.id])) continue;
      const card = { ...cardOf(thread, asked), canAnswer: true };
      if (shown.has(card.request) || handled.requests.has(card.request)) continue;
      if (!thread.asking.answerTo(asked.run, asked.mark)) live.push(card);
    }
  }
  const all = [...live, ...cards].map((card) => (card.canAnswer ? { ...card, canAnswer: macNamesRequests && card.machine === 'server' } : card));
  return { reports: all.filter((card) => !card.idea), ideas: all.filter((card) => card.idea) };
}
