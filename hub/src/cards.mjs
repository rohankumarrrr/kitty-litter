import { answerIdOf, hashOf, inFull, markOfCard, markOfWords, readAnswerId, ThreadRequests, wordsAsked } from './answers.mjs';

const read = new WeakMap();

export function requestsOf(threadId, projection) {
  if (!read.has(projection)) read.set(projection, new ThreadRequests(threadId, projection));
  return read.get(projection);
}

const KINDS_ON_YOUR_MAC = { 'file-read': 'fileRead', 'file-change': 'fileChange', 'mcp-elicitation': 'mcpElicitation' };

function wordsOn(card) {
  const { change, choice, ask, idea, form } = card;
  const askedIn = card.askedIn || card.threadID;
  if (change) return [card.request, ...wordsAsked(card), change.before, change.problem, change.review, null, ...(change.opensScreenBlock || []), null, ...(change.widens || [])];
  if (choice || idea) return [card.request, ...wordsAsked(card), (choice || idea).review];
  if (ask) return [card.request, ...wordsAsked(card), ask.review, ask.readFromWords ? card.text : null];
  if (card.summary !== undefined) return ['approval', askedIn, KINDS_ON_YOUR_MAC[card.kind] || card.kind, card.summary];
  if (form === undefined) return [card.request, 'report', card.kind, card.text, card.answer];
  const parts = (form?.parts || []).flatMap((part) => [null, part.key, part.text, part.takesOwnWords, part.picksSeveral, ...part.options, null, ...part.values]);
  return ['question', askedIn, card.text, card.moreCount || 0, ...(card.options || []), ...parts];
}

export function shownOn(card) {
  return card.shown || hashOf([card.id, ...wordsOn(card)].map(inFull));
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

function canBeAnswered({ asking, isWholeNow, isUpToDate, isAtWork }, run, card) {
  return !isAtWork
    && (!asking || !asking.mayHaveAnAnswer(run, markOfCard(card.threadID, card)))
    && (isWholeNow ? isUpToDate && asking.stillAsks(run, card) : true);
}

function readFromWords(entry, thread) {
  const run = readAnswerId(entry.request)?.run;
  return thread?.asking?.answerTo(run, markOfCard(entry.threadID, entry))?.text ? null : { ...entry, canAnswer: false };
}

function asItStands(entry, thread) {
  const known = readAnswerId(entry.request);
  const askedFirst = { run: known?.run, mark: known?.mark ?? markOfCard(entry.threadID, entry) };
  const asIs = { ...entry, request: entry.request || answerIdOf(`card-${entry.id}`, askedFirst.mark) };
  if (!thread) return { ...asIs, canAnswer: false };
  const { asking } = thread;
  if (!asking) {
    if (!known || known.run.startsWith('card-')) return { ...asIs, canAnswer: false };
    return { ...asIs, canAnswer: canBeAnswered(thread) };
  }
  const newest = asking.newest(entry);
  const isAskedAgain = Boolean(newest && asking.knows(known?.run) && asking.turns.get(newest.run) > asking.turns.get(known.run));
  const { run, mark } = isAskedAgain ? newest : askedFirst;
  if (asking.answerTo(run, mark)?.text || asking.isTakenBack(run, entry)) return null;
  const canAnswer = canBeAnswered(thread, run, entry);
  const asked = asking.askedIn(run, mark);
  if (!asked) return { ...asIs, canAnswer };
  const card = cardOf(thread, asked);
  if (markOfWords(card) !== markOfWords(entry)) return { ...card, macID: entry.id, macShown: entry.shown, canAnswer: canBeAnswered(thread, run, card) };
  return isAskedAgain ? { ...entry, request: card.request, macShown: entry.shown, shown: undefined, canAnswer } : { ...asIs, canAnswer };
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
  const isSettled = (card) => handled.requests.has(card.request) || handled.ignored.has(`${card.request} ${markOfWords(card)}`);
  for (const entry of [...(snapshot.waiting?.reports || []), ...(snapshot.waiting?.ideas || [])]) {
    const isRequest = entry.change || entry.choice || entry.ask || entry.idea;
    if (handled.hides(entry) || isRequest && isSettled(entry)) continue;
    const thread = threads.get(entry.threadID);
    const card = !isRequest
      ? entry
      : entry.ask?.readFromWords
        ? readFromWords(entry, thread)
        : asItStands(entry, thread);
    if (!card || wordsAsked(card) && isSettled(card)) continue;
    cards.push(card);
    if (card.request) shown.add(card.request);
  }
  const live = [];
  for (const thread of threads.values()) {
    if (thread.isWorking || !thread.asking) continue;
    for (const asked of thread.asking.inLastReport()) {
      if (hasBeenToTheMac(asked.run, thread, snapshot.listed?.[thread.id])) continue;
      const card = cardOf(thread, asked);
      if (shown.has(card.request) || isSettled(card)) continue;
      if (!thread.asking.answerTo(asked.run, asked.mark)?.text) live.push({ ...card, canAnswer: canBeAnswered(thread, asked.run, card) });
    }
  }
  const all = [...live, ...cards].map((card) => (card.canAnswer ? { ...card, canAnswer: macNamesRequests && card.machine === 'server' } : card));
  return { reports: all.filter((card) => !card.idea), ideas: all.filter((card) => card.idea) };
}
