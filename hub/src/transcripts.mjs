import { isSaid, OVER, parseTimestamp } from './t3.mjs';

const REREAD_MS = 5_000;
const LONGEST_WAIT_MS = 5 * 60_000;
const MOST_AT_ONCE = 4;

function isOver(shell) {
  return !shell.activeRunId && OVER.has(shell.status);
}

function runOf(shell) {
  return shell ? `${shell.latestRunId}|${isOver(shell)}` : null;
}

function newest(times) {
  return times.reduce((latest, time) => Math.max(latest, time || 0), 0);
}

function lastSaidIn(projection) {
  const items = Array.isArray(projection.turnItems) ? projection.turnItems : [];
  return newest(items
    .filter((item) => !item.parentItemId && isSaid(item))
    .map((item) => parseTimestamp(item.type === 'user_message' ? item.startedAt || item.updatedAt : item.updatedAt || item.startedAt)));
}

export class Transcripts {
  constructor({ t3, state, isAsleep, openThreads, now = () => Date.now(), rereadMs = REREAD_MS }) {
    this.t3 = t3;
    this.state = state;
    this.isAsleep = isAsleep;
    this.openThreads = openThreads;
    this.now = now;
    this.rereadMs = rereadMs;
    this.tries = new Map();
    this.underWay = 0;
    this.readsWhenTheMacSpoke = 0;
    this.timer = null;
    this.due = 0;
    this.isStopped = false;
  }

  macSpoke() {
    this.readsWhenTheMacSpoke = this.t3.readsStarted;
    this.forgetWhatIsntShown();
  }

  macSlept() {
    for (const threadId of [...this.t3.projections.keys()]) this.#keepTheNewer(threadId);
    this.look();
  }

  landed(threadId) {
    if (this.isAsleep()) this.#keepTheNewer(threadId);
    this.forgetWhatIsntShown();
  }

  look() {
    if (this.isStopped || !this.t3.connected || !this.isAsleep()) return;
    this.forgetWhatIsntShown();
    const open = this.openThreads();
    for (const threadId of new Set([...open, ...this.t3.projections.keys(), ...this.tries.keys()])) {
      this.#keepFresh(threadId, open.has(threadId));
    }
  }

  stop() {
    this.isStopped = true;
    clearTimeout(this.timer);
    this.timer = null;
  }

  forgetWhatIsntShown() {
    for (const threadId of new Set([...this.t3.projections.keys(), ...(this.t3.cardProjections?.keys() || []), ...this.tries.keys()])) {
      if (this.#isShown(threadId)) continue;
      this.t3.forgetThread(threadId);
      this.tries.delete(threadId);
    }
  }

  #isShown(threadId) {
    const isHeldBack = !this.isAsleep() && this.state.snapshot.listed?.[threadId]?.mayBeRead === false;
    return this.state.hasPhones && !isHeldBack && (this.t3.threads.has(threadId) || this.t3.notListedYet.has(threadId));
  }

  #keepTheNewer(threadId) {
    const read = this.t3.projections.get(threadId);
    if (this.t3.startOfRead(read).order > this.readsWhenTheMacSpoke) return;
    const macs = this.state.snapshot.threads?.[threadId]?.messages;
    if (lastSaidIn(read) >= newest((macs || []).map((message) => message.at))) return;
    this.t3.projections.delete(threadId);
  }

  #keepFresh(threadId, isOpen) {
    const shell = this.t3.threads.get(threadId);
    const last = this.tries.get(threadId);
    if (!shell || last?.isUnderWay) return;
    const needsWhole = isOpen && !this.#hasWhole(threadId);
    const isWhole = needsWhole && !(last?.wholeDue > this.now());
    if (needsWhole && !isWhole) this.#lookAgain(last.wholeDue);
    if (!isWhole && !this.#mayHaveMore(threadId, shell, isOpen)) return;
    const isSameAgain = last && last.ran === runOf(shell) && (last.isWhole || !isWhole);
    const due = isSameAgain ? last.endedAt + last.waitMs : this.now();
    if (due > this.now()) this.#lookAgain(due);
    else if (this.underWay < MOST_AT_ONCE) this.#read(threadId, shell, isWhole);
  }

  #hasWhole(threadId) {
    const read = this.t3.projections.get(threadId);
    return Boolean(read) && this.t3.startOfRead(read).isWhole;
  }

  #mayHaveMore(threadId, shell, isOpen) {
    const read = this.t3.projections.get(threadId);
    const then = read && this.t3.startOfRead(read).shell;
    const hasChanged = runOf(then) !== runOf(shell) || then.updatedAt !== shell.updatedAt;
    return isOver(shell) ? hasChanged : isOpen && (hasChanged || Boolean(shell.activeRunId));
  }

  #lookAgain(due) {
    if (this.timer && this.due <= due) return;
    clearTimeout(this.timer);
    this.due = due;
    this.timer = setTimeout(() => {
      this.timer = null;
      this.look();
    }, due - this.now());
    this.timer.unref?.();
  }

  #longerThan(waitMs) {
    return Math.min(waitMs * 2, LONGEST_WAIT_MS);
  }

  async #read(threadId, shell, isWhole) {
    const { waitMs = this.rereadMs, wholeWaitMs = this.rereadMs, wholeDue = 0 } = this.tries.get(threadId) || {};
    const attempt = { ran: runOf(shell), isWhole, isUnderWay: true, waitMs, wholeWaitMs, wholeDue };
    this.tries.set(threadId, attempt);
    this.underWay += 1;
    try {
      const read = await (isWhole ? this.t3.readWholeThread(threadId) : this.t3.readThreadProjection(threadId));
      if (read) this.t3.keepThreadProjection(threadId, read);
      if (isWhole) attempt.wholeWaitMs = this.rereadMs;
      attempt.waitMs = this.rereadMs;
    } catch {
      if (isWhole) {
        attempt.wholeWaitMs = this.#longerThan(wholeWaitMs);
        attempt.wholeDue = this.now() + attempt.wholeWaitMs;
      } else {
        attempt.waitMs = this.#longerThan(waitMs);
      }
    }
    this.underWay -= 1;
    attempt.endedAt = this.now();
    attempt.isUnderWay = false;
    this.look();
  }
}
