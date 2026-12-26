const MAY_BE_OLDER = [
  'status', 'isWorking', 'turnEnded', 'stoppedByUsageLimit', 'updatedAt', 'hasYou', 'hasYourWords',
  'lastRunID', 'activeRunID', 'lastRunEndedAt', 'pullRequest',
];
const A_REPLYS_WORDING = ['text', 'workspaceFiles', 'earlierNotes', 'at', 'isStillGoing'];

function text(value) {
  if (Array.isArray(value)) return `[${value.map(text).join()}]`;
  if (value === null || typeof value !== 'object') return JSON.stringify(value);
  return `{${Object.keys(value).sort().filter((key) => value[key] !== undefined).map((key) => `${key}:${text(value[key])}`).join()}}`;
}

function without(row, keys) {
  return Object.fromEntries(Object.entries(row).filter(([key]) => !keys.includes(key)));
}

function messagesIn(snapshot) {
  return Object.values(snapshot.threads).flatMap((thread) => thread.messages);
}

function beingWritten(disk, held) {
  const now = new Map(messagesIn(held).map((message) => [message.id, message]));
  return new Set(messagesIn(disk).filter(({ id, isStillGoing }) => isStillGoing && typeof now.get(id)?.text === 'string').map(({ id }) => id));
}

function everythingIn(snapshot, mayHaveEarlierWording) {
  const found = new Map();
  const keep = (place, value) => {
    if (value !== null && value !== undefined) found.set(place, text(value));
  };
  const { syncedAt, unreadThreads, usage, usageLine, listed, threads, schedules, shadesRoutes, waiting, ...rest } = snapshot;
  for (const [key, value] of Object.entries(rest)) keep(key, value);
  if (usage) found.set('usage', 'some');
  if (usageLine) found.set('usageLine', 'some');
  for (const [id, row] of Object.entries(listed)) keep(`listed ${id}`, without(row, MAY_BE_OLDER));
  for (const [id, thread] of Object.entries(threads)) {
    keep(`thread ${id}`, without(thread, [...MAY_BE_OLDER, 'messages']));
    for (const message of thread.messages) {
      keep(`message ${message.id}`, mayHaveEarlierWording.has(message.id) ? without(message, A_REPLYS_WORDING) : message);
    }
  }
  for (const [key, value] of Object.entries({ ...waiting, schedules, shadesRoutes })) {
    if (Array.isArray(value) && key !== 'sendingIdeas') value.forEach((row) => keep(`${key} ${row.id}`, row));
    else keep(key, value);
  }
  return found;
}

export function leftBehind(disk, held) {
  const mayHaveEarlierWording = beingWritten(disk, held);
  const now = everythingIn(held, mayHaveEarlierWording);
  return [...everythingIn(disk, mayHaveEarlierWording)]
    .filter(([place, words]) => words !== now.get(place))
    .map(([place]) => place);
}
