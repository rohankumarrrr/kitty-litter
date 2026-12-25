const MAY_BE_OLDER = [
  'status', 'isWorking', 'turnEnded', 'stoppedByUsageLimit', 'updatedAt', 'hasYou', 'hasYourWords',
  'lastRunID', 'activeRunID', 'lastRunEndedAt', 'pullRequest',
];

function text(value) {
  if (Array.isArray(value)) return `[${value.map(text).join()}]`;
  if (value === null || typeof value !== 'object') return JSON.stringify(value);
  return `{${Object.keys(value).sort().filter((key) => value[key] !== undefined).map((key) => `${key}:${text(value[key])}`).join()}}`;
}

function without(row, keys) {
  return Object.fromEntries(Object.entries(row).filter(([key]) => !keys.includes(key)));
}

function everythingIn(snapshot) {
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
      keep(`message ${message.id}`, message);
      if (message.isStillGoing) found.set(`message ${message.id}`, 'being written');
    }
  }
  for (const [key, value] of Object.entries({ ...waiting, schedules, shadesRoutes })) {
    if (Array.isArray(value) && key !== 'sendingIdeas') value.forEach((row) => keep(`${key} ${row.id}`, row));
    else keep(key, value);
  }
  return found;
}

export function leftBehind(disk, held) {
  const now = everythingIn(held);
  return [...everythingIn(disk)]
    .filter(([place, words]) => !now.has(place) || (words !== 'being written' && words !== now.get(place)))
    .map(([place]) => place);
}
