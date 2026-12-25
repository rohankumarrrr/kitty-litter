import { parseTimestamp } from './t3.mjs';

const REREAD_MS = 5_000;
const OVER = new Set(['completed', 'failed', 'interrupted', 'cancelled', 'rolled_back']);
const SAID = new Set(['user_message', 'assistant_message', 'error']);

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
    .filter((item) => item && !item.parentItemId && SAID.has(item.type))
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
    this.readsWhenTheMacSpoke = 0;
    this.timer = null;
    this.due = 0;
    this.isStopped = false;
  }

  macSpoke() {
    this.readsWhenTheMacSpoke = this.t3.readsStarted;
  }

  macSlept() {
    for (const threadId of [...this.t3.projections.keys()]) this.#keepTheNewer(threadId);
    this.look();
  }

  landed(threadId) {
    if (this.isAsleep()) this.#keepTheNewer(threadId);
  }

  look() {
    if (this.isStopped || !this.t3.connected || !this.isAsleep()) return;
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
    if (!shell || last?.isUnderWay || !this.#mayHaveMore(threadId, shell, isOpen)) return;
    const due = last && last.ran === runOf(shell) ? last.at + this.rereadMs : this.now();
    if (due > this.now()) this.#lookAgain(due);
    else this.#read(threadId, shell);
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

  async #read(threadId, shell) {
    const attempt = { ran: runOf(shell), at: this.now(), isUnderWay: true };
    this.tries.set(threadId, attempt);
    try {
      await this.t3.getThreadProjection(threadId);
    } catch {
    }
    attempt.isUnderWay = false;
    this.look();
  }
}
