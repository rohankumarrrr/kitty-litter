const text = (value) => JSON.stringify(value);
const copyOf = (value) => JSON.parse(text(value));

function changedRows(held, now, change) {
  const set = Object.entries(now).map(([id, row]) => [id, change(held[id], row)]).filter(([, changed]) => changed);
  return { set: Object.fromEntries(set), gone: Object.keys(held).filter((id) => !(id in now)).sort() };
}

function partsOf(held, now) {
  if (text(held) === text(now)) return null;
  const parts = [];
  let next = 0;
  for (const message of now) {
    const place = held.findIndex(({ id }) => id === message.id);
    if (place < next || text(held[place]) !== text(message)) {
      parts.push(message);
      continue;
    }
    const last = parts.at(-1);
    if (Array.isArray(last) && last[0] + last[1] === place) last[1] += 1;
    else parts.push([place, 1]);
    next = place + 1;
  }
  return parts;
}

function threadChange(held, now) {
  const { messages, ...row } = now;
  if (!held) return { row, messages: { of: 0, parts: messages } };
  const { messages: before, ...rowBefore } = held;
  const parts = partsOf(before, messages);
  if (parts) return { row, messages: { of: before.length, parts } };
  return text(rowBefore) === text(row) ? null : { row };
}

export class MacFrames {
  constructor(epoch = 'stand-in') {
    this.epoch = epoch;
    this.connections = 0;
    this.connected();
  }

  connected() {
    this.connections += 1;
    this.sent = null;
    this.revision = 0;
  }

  next(snapshot) {
    const now = copyOf({ listed: {}, threads: {}, ...snapshot });
    const held = this.sent;
    this.sent = now;
    const epoch = `${this.epoch} ${this.connections}`;
    if (!held) return { type: 'snapshot_sync', epoch, revision: 0, snapshot: now };
    const { listed, threads, syncedAt, ...rest } = now;
    const { listed: listedBefore, threads: threadsBefore, syncedAt: _, ...restBefore } = held;
    const change = {
      set: Object.fromEntries(Object.entries(rest).filter(([key, value]) => text(value) !== text(restBefore[key]))),
      unset: Object.keys(restBefore).filter((key) => !(key in rest)).sort(),
      listed: changedRows(listedBefore, listed, (before, row) => (text(before) === text(row) ? null : row)),
      threads: changedRows(threadsBefore, threads, threadChange),
    };
    const isNothing = [change.set, change.unset, change.listed.set, change.listed.gone, change.threads.set, change.threads.gone].every((part) => Object.keys(part).length === 0);
    if (isNothing) {
      this.sent = held;
      return null;
    }
    this.revision += 1;
    return { type: 'snapshot_delta', epoch, base: this.revision - 1, revision: this.revision, syncedAt, ...change };
  }
}
