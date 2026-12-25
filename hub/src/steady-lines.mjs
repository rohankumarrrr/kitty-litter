const SHORTEST_MS = 10_000;

export class SteadyLines {
  constructor() {
    this.shown = new Map();
  }

  hold(threadId, runId, line, nowMs) {
    const before = this.shown.get(threadId);
    if (before?.runId === runId && (before.line === line || nowMs - before.at < SHORTEST_MS)) return before.line;
    this.shown.set(threadId, { runId, line, at: nowMs });
    return line;
  }

  forget(threadId) {
    this.shown.delete(threadId);
  }
}
