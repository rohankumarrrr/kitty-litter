const MOST_MESSAGES_IN_A_THREAD = 200;
const PARTS = ['type', 'epoch', 'base', 'revision', 'syncedAt', 'set', 'unset', 'listed', 'threads'];
const SENT_APART = ['threads', 'listed', 'syncedAt'];
const HOW_A_THREAD_IS_DOING = [
  'status', 'isWorking', 'turnEnded', 'stoppedByUsageLimit', 'updatedAt', 'hasYou', 'hasYourWords',
  'lastRunID', 'activeRunID', 'lastRunEndedAt', 'pullRequest',
];
const WHICH_RUN_THE_MAC_HAS_HEARD_OF = ['lastRunID', 'activeRunID', 'isWorking'];
const A_REPLYS_WORDING = ['text', 'workspaceFiles', 'earlierNotes', 'at', 'isStillGoing'];
const HOW_A_SERVER_THREAD_IS_DOING = HOW_A_THREAD_IS_DOING.filter((key) => !WHICH_RUN_THE_MAC_HAS_HEARD_OF.includes(key));

function isObject(value) {
  return Boolean(value) && typeof value === 'object' && !Array.isArray(value);
}

function hasOnly(parts, value) {
  return isObject(value) && Object.keys(value).every((key) => parts.includes(key));
}

function rowsOf(value) {
  return Array.isArray(value) ? value : [];
}

function isSame(before, after) {
  return before === after || JSON.stringify(before ?? null) === JSON.stringify(after ?? null);
}

function losesOrChangesARow(before, after, mayWait = () => false) {
  const now = new Map(rowsOf(after).map((row) => [row?.id, row]));
  return rowsOf(before).some((row) => {
    const kept = now.get(row?.id);
    return !kept || !(isSame(row, kept) || mayWait(row, kept));
  });
}

function losesOrChangesAField(before, after, mayWait) {
  return Object.keys({ ...before, ...after }).some((key) => !mayWait.includes(key) && !isSame(before[key], after[key]));
}

function isNewWordingOfAReplyBeingWritten(before, after) {
  return before?.isStillGoing === true && typeof after.text === 'string' && !losesOrChangesAField(before, after, A_REPLYS_WORDING);
}

function mustBeSavedNow(key, before, after) {
  if (key === 'unreadThreads') return false;
  if (key === 'usage' || key === 'usageLine') return isSame(after, null);
  return !['schedules', 'shadesRoutes'].includes(key) || losesOrChangesARow(before, after);
}

function messagesAfter(held, change) {
  if (!hasOnly(['of', 'parts'], change) || change.of !== held.length || !Array.isArray(change.parts)) return null;
  const messages = [];
  let next = 0;
  for (const part of change.parts) {
    if (isObject(part)) {
      messages.push(part);
    } else {
      if (!Array.isArray(part)) return null;
      const [start, count] = part;
      if (!Number.isInteger(start) || !Number.isInteger(count)) return null;
      if (start < next || count < 1 || start + count > held.length) return null;
      if (messages.length + count > MOST_MESSAGES_IN_A_THREAD) return null;
      messages.push(...held.slice(start, start + count));
      next = start + count;
    }
    if (messages.length > MOST_MESSAGES_IN_A_THREAD) return null;
  }
  return messages;
}

function threadAfter(held, change) {
  if (!hasOnly(['row', 'messages'], change) || !isObject(change.row)) return null;
  const { messages: before = [], ...rowBefore } = held ?? {};
  const changesItsRow = Boolean(held) && losesOrChangesAField(rowBefore, change.row, HOW_A_THREAD_IS_DOING);
  if (change.messages === undefined) return held ? { row: { ...change.row, messages: before }, savesNow: changesItsRow } : null;
  const messages = messagesAfter(rowsOf(before), change.messages);
  return messages && {
    row: { ...change.row, messages },
    savesNow: changesItsRow || losesOrChangesARow(before, messages, isNewWordingOfAReplyBeingWritten),
  };
}

function listedAfter(held, row) {
  if (!isObject(row)) return null;
  if (row.machine === 'server') return { row, savesNow: !held || losesOrChangesAField(held, row, HOW_A_SERVER_THREAD_IS_DOING) };
  return { row, savesNow: Boolean(held) && losesOrChangesAField(held, row, HOW_A_THREAD_IS_DOING) };
}

function rowsAfter(held, change, rowAfter) {
  if (!hasOnly(['set', 'gone'], change) || !isObject(change.set) || !Array.isArray(change.gone)) return null;
  const rows = new Map(Object.entries(held));
  let savesNow = change.gone.length > 0;
  for (const id of change.gone) rows.delete(id);
  for (const [id, value] of Object.entries(change.set)) {
    const after = rowAfter(rows.get(id), value);
    if (!after) return null;
    rows.set(id, after.row);
    savesNow ||= after.savesNow;
  }
  const ordered = [...rows].sort(([a], [b]) => (a < b ? -1 : 1));
  return { rows: Object.fromEntries(ordered), savesNow };
}

export function takeSnapshotDelta(held, delta) {
  if (!hasOnly(PARTS, delta) || delta.epoch !== held.epoch || delta.base !== held.revision) return null;
  if (delta.revision !== held.revision + 1 || !isObject(delta.set) || !Array.isArray(delta.unset)) return null;
  const changed = [...Object.keys(delta.set), ...delta.unset];
  if (changed.some((key) => SENT_APART.includes(key))) return null;
  const listed = rowsAfter(held.snapshot.listed, delta.listed, listedAfter);
  const threads = rowsAfter(held.snapshot.threads, delta.threads, threadAfter);
  if (!listed || !threads) return null;

  const snapshot = {
    ...held.snapshot,
    ...delta.set,
    listed: listed.rows,
    threads: threads.rows,
    syncedAt: delta.syncedAt,
  };
  for (const key of delta.unset) delete snapshot[key];
  const savesNow = listed.savesNow
    || threads.savesNow
    || changed.some((key) => mustBeSavedNow(key, held.snapshot[key], snapshot[key]));
  return { epoch: delta.epoch, revision: delta.revision, snapshot, savesNow };
}
