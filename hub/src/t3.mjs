import { execFile } from 'node:child_process';
import crypto from 'node:crypto';
import { EventEmitter } from 'node:events';
import fs from 'node:fs';
import path from 'node:path';
import { promisify } from 'node:util';
import { IN_PART, readAnswerId, wholenessOf } from './answers.mjs';
import { writePrivateFileAtomic } from './config.mjs';
import { showingWhatHides, withoutWhatHides } from './hidden.mjs';
import { SteadyLines } from './steady-lines.mjs';
import { connectWebSocket } from './ws.mjs';

const execFileAsync = promisify(execFile);

export const T3_PROTOCOL_VERSION = 2;
export const T3_SCOPES = ['orchestration:read', 'orchestration:operate', 'filesystem:read', 'access:write'];
const RENEW_BEFORE_MS = 7 * 24 * 60 * 60 * 1000;
const CALL_TIMEOUT_MS = 30_000;
const PING_INTERVAL_MS = 10_000;
const SILENCE_LIMIT_MS = 25_000;
const QUICKEST_RETRY_MS = 200;
const SLOWEST_RETRY_MS = 5_000;
const TRANSCRIPT_LIMIT = 8_000;
const CUT_ENDING = '\n\nThe rest is in T3.';
const BOOKKEEPING_TOOLS = new Set(['todowrite', 'taskcreate', 'taskupdate', 'tasklist', 'taskget', 'toolsearch']);
const TOOL_BLOCK_NAMES = [
  'system-reminder', 'task-notification', 'scheduled-task', 'ci-monitor-event', 'side-sessions-event',
  'bash-input', 'bash-stdout', 'bash-stderr', 'command-name', 'command-message', 'command-args',
  'local-command-[a-z]+', 'artifact-view-context', 'cross-session-message', 'sandbox_violations',
].join('|');

export function parseVersionNumbers(version) {
  if (typeof version !== 'string') return null;
  const parts = version.split('.');
  if (parts.length === 0) return null;
  const nums = [];
  for (const part of parts) {
    const match = /^(\d+)/.exec(part);
    if (!match) return null;
    nums.push(Number.parseInt(match[1], 10));
  }
  return nums;
}

export function antigravityEffortOptionId(serverVersion) {
  const nums = parseVersionNumbers(serverVersion);
  if (!nums) return 'thought_level';
  const target = [0, 1, 13];
  for (let i = 0; i < Math.max(nums.length, target.length); i += 1) {
    const a = nums[i] || 0;
    const b = target[i] || 0;
    if (a < b) return 'thinking_level';
    if (a > b) return 'thought_level';
  }
  return 'thought_level';
}

export function defaultEffortOptionId(provider, serverVersion = null) {
  if (typeof provider === 'string' && provider.startsWith('codex')) return 'reasoningEffort';
  if (provider === 'antigravity') return antigravityEffortOptionId(serverVersion);
  return 'effort';
}

export function buildModelSelection(choice, serverVersion = null, overrideOptionId = null) {
  const optionId = overrideOptionId || defaultEffortOptionId(choice.provider, serverVersion);
  const result = {
    instanceId: choice.provider,
    model: choice.model,
  };
  if (choice.effort) {
    result.options = [{ id: optionId, value: choice.effort }];
  }
  return result;
}

export function sessionIdFromToken(token) {
  if (typeof token !== 'string') return null;
  const dot = token.indexOf('.');
  if (dot <= 0) return null;
  try {
    const claims = JSON.parse(Buffer.from(token.slice(0, dot), 'base64url').toString('utf8'));
    if (claims && claims.kind === 'session' && typeof claims.sid === 'string') return claims.sid;
  } catch {
  }
  return null;
}

export function sameOriginUrl(baseOrigin, relativeUrl) {
  const base = new URL(baseOrigin);
  const resolved = new URL(relativeUrl, base);
  if (resolved.origin !== base.origin) {
    throw new Error('Refused cross-origin T3 asset or upload URL');
  }
  return resolved.toString();
}

export function stripXmlBlocks(namesPattern, text) {
  if (typeof text !== 'string' || text.length === 0) return '';
  const regex = new RegExp(
    `\`<\\s{0,8}/?\\s{0,8}(?:${namesPattern})(?![\\w-])[^<>\`\\n]{0,200}>\`|<\\s{0,8}(/?)\\s{0,8}(${namesPattern})(?![\\w-])(?:[^<>]{0,200}>)?`,
    'gi',
  );
  let kept = '';
  let cursor = 0;
  let inside = null;
  for (const match of text.matchAll(regex)) {
    if (!match[2]) continue;
    const name = match[2].toLowerCase();
    const closes = match[1].length > 0;
    const start = match.index;
    const end = start + match[0].length;
    if (inside) {
      if (name !== inside.name) continue;
      inside.depth += closes ? -1 : 1;
      if (inside.depth === 0) {
        inside = null;
        cursor = end;
      }
    } else if (!closes) {
      kept += text.slice(cursor, start);
      inside = { name, depth: 1 };
    } else if (cursor > 0) {
      cursor = end;
    }
  }
  if (!inside) kept += text.slice(cursor);
  return kept.trim();
}

export function stripScreenBlocks(text) {
  return stripXmlBlocks('screen|attached', text);
}

export function stripToolBlocks(text) {
  return stripXmlBlocks(TOOL_BLOCK_NAMES, text);
}

export function extractOwnWords(text) {
  if (typeof text !== 'string') return null;
  const lines = text.split(/\r?\n/);
  const above = [];
  for (const line of lines) {
    if (/^---\s*$/.test(line)) break;
    above.push(line);
  }
  const joined = above.join('\n').trim();
  if (!joined || stripScreenBlocks(joined) !== joined) return null;
  const cleaned = stripToolBlocks(joined);
  if (!cleaned || cleaned === '[User attached one or more files without additional text. Respond using the conversation context and the attached files.]') {
    return null;
  }
  const stripped = cleaned.startsWith('Ultrathink:') ? cleaned.slice('Ultrathink:'.length).trim() : cleaned;
  if (!stripped) return null;
  return stripped.length > TRANSCRIPT_LIMIT
    ? stripped.slice(0, TRANSCRIPT_LIMIT - CUT_ENDING.length) + CUT_ENDING
    : stripped;
}

export function runCarriedOnBy(messageId) {
  if (typeof messageId !== 'string') return null;
  if (messageId.startsWith('shades-carry-on:')) return messageId.slice('shades-carry-on:'.length) || null;
  if (!messageId.startsWith('shades-continue:')) return null;
  const rest = messageId.slice('shades-continue:'.length);
  const sep = rest.lastIndexOf(':');
  if (sep < 0) return rest || null;
  return rest.slice(0, sep) || null;
}

function stepKindForItem(item) {
  switch (item.type) {
    case 'command_execution':
      return item.nativeItemRef ? 'command' : null;
    case 'file_change':
      return 'edit';
    case 'file_search':
    case 'web_search':
      return 'search';
    case 'subagent':
      return 'subtask';
    case 'dynamic_tool': {
      const tool = String(item.toolName || '').toLowerCase();
      if (BOOKKEEPING_TOOLS.has(tool)) return null;
      if (tool === 'read' || tool === 'notebookread') return 'read';
      if (tool === 'grep' || tool === 'glob' || tool === 'ls') return 'search';
      return 'tool';
    }
    default:
      return null;
  }
}

export function parseTimestamp(value) {
  if (typeof value === 'number' && Number.isFinite(value)) return value;
  if (typeof value === 'string') {
    const parsed = Date.parse(value);
    if (!Number.isNaN(parsed)) return parsed;
  }
  return 0;
}

export const OVER = new Set(['completed', 'failed', 'interrupted', 'cancelled', 'rolled_back']);

export function parseRunsWork(items, runs, plans, exchangeForRun) {
  const ownItems = (items || [])
    .filter((i) => i && !i.parentItemId && i.runId && i.type !== 'user_message')
    .sort((a, b) => parseTimestamp(a.startedAt || a.updatedAt) - parseTimestamp(b.startedAt || b.updatedAt));
  const byRun = new Map();
  for (const item of ownItems) {
    if (!byRun.has(item.runId)) byRun.set(item.runId, []);
    byRun.get(item.runId).push(item);
  }
  const checklists = new Map();
  for (const plan of plans || []) {
    if (plan && plan.kind === 'todo_list' && plan.status !== 'superseded' && plan.runId) {
      checklists.set(plan.runId, (plan.steps || []).map((step) => ({
        text: stripToolBlocks(stripScreenBlocks(step.text || '')),
        state: step.status === 'completed' ? 'done' : step.status === 'running' ? 'underWay' : 'waiting',
        since: step.durationAnchorAt ? parseTimestamp(step.durationAnchorAt) : null,
      })));
    }
  }

  const out = [];
  for (const run of runs || []) {
    if (!run || !run.startedAt) continue;
    const startedAt = parseTimestamp(run.startedAt);
    const runItems = byRun.get(run.id) || [];
    let movedAt = startedAt;
    const taken = {};
    const stepEntries = [];
    let lastWentOn = -1;
    for (let idx = 0; idx < runItems.length; idx += 1) {
      const item = runItems[idx];
      const ts = Math.max(parseTimestamp(item.startedAt), parseTimestamp(item.completedAt), parseTimestamp(item.updatedAt));
      if (ts > movedAt) movedAt = ts;
      if (item.type === 'assistant_message' || item.type === 'reasoning') lastWentOn = idx;
      const kind = stepKindForItem(item);
      if (kind) {
        taken[kind] = (taken[kind] || 0) + 1;
        stepEntries.push({ kind, idx, item });
      }
    }
    const isOver = OVER.has(run.status);
    let latest = null;
    if (stepEntries.length > 0) {
      let currentPos = -1;
      for (let i = stepEntries.length - 1; i >= 0; i -= 1) {
        if (stepEntries[i].idx > lastWentOn && stepEntries[i].item.status === 'running') {
          currentPos = i;
          break;
        }
      }
      if (currentPos < 0) currentPos = stepEntries.length - 1;
      const current = stepEntries[currentPos];
      let firstPos = currentPos;
      while (firstPos > 0 && stepEntries[firstPos - 1].kind === current.kind) firstPos -= 1;
      latest = {
        kind: current.kind,
        inARow: currentPos - firstPos + 1,
        since: parseTimestamp(stepEntries[firstPos].item.startedAt || stepEntries[firstPos].item.updatedAt),
        endedAt: current.item.status === 'running' && !isOver
          ? null
          : parseTimestamp(current.item.completedAt || current.item.updatedAt || current.item.startedAt),
      };
    }
    const runningSubtasks = runItems.filter((i) => stepKindForItem(i) === 'subtask' && i.status === 'running');
    const subtasks = !isOver && runningSubtasks.length > 0
      ? {
          kind: 'subtask',
          inARow: runningSubtasks.length,
          since: parseTimestamp(runningSubtasks[0].startedAt || runningSubtasks[0].updatedAt),
        }
      : null;

    out.push({
      id: run.id,
      exchangeID: exchangeForRun ? exchangeForRun(run.id) : null,
      startedAt,
      endedAt: isOver ? (run.completedAt ? parseTimestamp(run.completedAt) : movedAt) : null,
      movedAt,
      taken,
      latest,
      subtasks,
      checklist: checklists.get(run.id) || [],
    });
  }
  return out;
}

const SAID = new Set(['user_message', 'assistant_message', 'error']);

export function isSaid(item) {
  return SAID.has(item?.type);
}

export function lastSaidAt(item) {
  return parseTimestamp(item.updatedAt || item.startedAt);
}

function rowsOf(projection) {
  return (Array.isArray(projection.turnItems) ? projection.turnItems : []).filter(Boolean);
}

// Outside the repo: T3 adds to its latest rows every stop request, and every question and approval still waiting, however old.
const SENT_HOWEVER_OLD = new Set(['run_interrupt_request', 'user_input_request', 'approval_request']);

function isOneOfItsLatest(item) {
  return !SENT_HOWEVER_OLD.has(item.type);
}

export function firstOfItsLatestRows(projection) {
  return projection.turnItems.find(isOneOfItsLatest) || null;
}

// Outside the repo: T3 leaves out of a short read the rows of a run you took back, and a message still in line for its turn. A whole one has both.
function isLeftOutOfAShortRead(item, run) {
  if (!run) return false;
  if (run.status === 'rolled_back') return true;
  return item.type === 'user_message' && item.inputIntent === 'queued_turn' && (run.status === 'queued' || (run.status === 'cancelled' && !run.startedAt));
}

function withoutWhatItDid({ id, ordinal, type, runId, toolName, nativeItemRef, status, startedAt, completedAt, updatedAt }) {
  return { id, ordinal, type, runId, toolName, nativeItemRef, status, startedAt, completedAt, updatedAt };
}

function wordsAndSteps(threadId, read, isWhole) {
  const runs = read.runs || [];
  const runsById = new Map(runs.map((run) => [run.id, run]));
  const rows = rowsOf(read).filter((item) => !isLeftOutOfAShortRead(item, runsById.get(item.runId)));
  const latest = rows.filter(isOneOfItsLatest).map(({ ordinal }) => ordinal);
  return {
    thread: read.thread,
    wholeness: isWhole ? wholenessOf(threadId, read) : IN_PART,
    runs,
    messages: (read.messages || [])
      .filter((message) => message?.role === 'user')
      .map(({ id, threadId: messageThreadId, runId, role, text, streaming, textOmitted, createdAt }) => ({
        id,
        ...(messageThreadId !== undefined ? { threadId: messageThreadId } : {}),
        runId,
        role,
        text,
        ...(streaming !== undefined ? { streaming } : {}),
        ...(textOmitted !== undefined ? { textOmitted } : {}),
        ...(createdAt !== undefined ? { createdAt } : {}),
      })),
    isEmpty: rows.length === 0,
    start: latest.reduce((least, ordinal) => Math.min(least, ordinal), Infinity),
    end: latest.reduce((most, ordinal) => Math.max(most, ordinal), -Infinity),
    turnItems: rows.filter((item) => !item.parentItemId).map((item) => (isSaid(item) ? item : withoutWhatItDid(item))),
  };
}

function asOver(each) {
  return OVER.has(each.status) ? each : { ...each, status: 'completed' };
}

// Outside the repo: T3 numbers a thread's rows as it stores them and sends them in that order. A reply is dated from its first word and stored later, after anything you wrote meanwhile.
function withOlderRows(kept, read) {
  if (read.isEmpty) return read;
  const inBoth = new Set(read.turnItems.map((item) => item.id));
  const older = kept.turnItems
    .filter((item) => item.ordinal < read.start && !inBoth.has(item.id))
    .map((item) => (item.status === 'running' ? asOver(item) : item));
  const olderRuns = kept.runs.filter((run) => older.some((item) => item.runId === run.id) && !read.runs.some(({ id }) => id === run.id));
  const olderMessages = kept.messages.filter((message) => !read.messages.some(({ id }) => id === message.id));
  return {
    ...read,
    runs: [...olderRuns.map(asOver), ...read.runs],
    messages: [...olderMessages, ...read.messages],
    start: Math.min(kept.start, read.start),
    turnItems: [...older, ...read.turnItems],
  };
}

function leavesAReplyHalfWritten(kept, read) {
  return kept.turnItems.some((item) => item.streaming && item.ordinal < read.start);
}

function markingRunsAskedInAGap(joined, kept, hasGap) {
  const sent = new Set(joined.turnItems.map(({ messageId }) => messageId));
  const ranBefore = new Set((kept?.turnItems || []).map(({ runId }) => runId));
  const inAGapBefore = new Set((kept?.runs || []).filter(({ wasAskedInAGap }) => wasAskedInAGap).map(({ id }) => id));
  const wasAskedInAGap = ({ id, userMessageId }) => Boolean(userMessageId) && !sent.has(userMessageId) && (ranBefore.has(id) ? inAGapBefore.has(id) : hasGap);
  return { ...joined, runs: joined.runs.map((run) => ({ ...run, wasAskedInAGap: wasAskedInAGap(run) })) };
}

export function parseTranscript(projection) {
  const runs = Array.isArray(projection?.runs) ? projection.runs : [];
  const items = Array.isArray(projection?.turnItems) ? projection.turnItems : [];
  const plans = Array.isArray(projection?.plans) ? projection.plans : [];
  const askedInRun = new Map();
  for (const run of runs) {
    if (run && run.id && run.userMessageId) askedInRun.set(run.id, run.userMessageId);
  }
  const askedInAGap = new Set(runs.filter((run) => run?.wasAskedInAGap).map(({ id }) => id));

  const ownItems = items
    .filter((i) => i && !i.parentItemId)
    .sort((a, b) => parseTimestamp(a.startedAt || a.updatedAt) - parseTimestamp(b.startedAt || b.updatedAt));

  const exchanges = [];
  const byMessage = new Map();
  const steered = new Map();
  const woken = new Map();

  const exchangeForRun = (runId) => {
    if (steered.has(runId)) return steered.get(runId);
    const msgId = askedInRun.get(runId);
    return msgId !== undefined && byMessage.has(msgId) ? byMessage.get(msgId) : null;
  };

  const ensureExchange = (item) => {
    const idx = item.runId ? exchangeForRun(item.runId) : null;
    if (idx !== null && idx !== undefined) return idx;
    const isItsOwn = askedInAGap.has(item.runId);
    if (exchanges.length > 0 && !isItsOwn) return exchanges.length - 1;
    if (isItsOwn) byMessage.set(askedInRun.get(item.runId), exchanges.length);
    exchanges.push({
      id: item.id,
      asker: 'you',
      askedAt: parseTimestamp(item.startedAt || item.updatedAt),
      ask: null,
      reply: null,
      repliedAt: null,
      failure: null,
      earlierNotes: 0,
      files: [],
    });
    return exchanges.length - 1;
  };

  for (const item of ownItems) {
    const when = parseTimestamp(item.startedAt || item.updatedAt);
    if (item.type === 'user_message') {
      if (item.idleCompaction || item.workflowScript) continue;
      const carried = !item.senderThreadId ? runCarriedOnBy(item.messageId) : null;
      if (carried) {
        const opened = askedInRun.has(carried) ? byMessage.get(askedInRun.get(carried)) : null;
        const answered = steered.has(carried) ? steered.get(carried) : (opened ?? (exchanges.length > 0 ? exchanges.length - 1 : null));
        if (answered !== null && answered !== undefined) exchanges[answered].failure = null;
        if (item.messageId) byMessage.set(item.messageId, opened ?? answered);
        if (item.runId) {
          if (steered.has(carried)) steered.set(item.runId, steered.get(carried));
          if (opened !== null && opened !== undefined) exchanges[opened].opensRun = item.runId;
        }
        continue;
      }
      if (item.messageId) byMessage.set(item.messageId, exchanges.length);
      if (item.runId && askedInRun.has(item.runId) && askedInRun.get(item.runId) !== item.messageId) {
        steered.set(item.runId, exchanges.length);
      }
      const isFromPerson = item.createdBy === undefined || item.createdBy === null || item.createdBy === 'user';
      const isRelay = !item.senderThreadId && typeof item.messageId === 'string' && item.messageId.startsWith('shades-relay:');
      const asker = item.scheduledTaskId ? 'schedule' : (isFromPerson || isRelay ? 'you' : 'agent');
      const ask = isFromPerson || isRelay ? extractOwnWords(item.text) : (item.text ? stripScreenBlocks(item.text) : null);
      const files = isFromPerson && Array.isArray(item.attachments)
        ? item.attachments.filter((a) => a && a.name).map((a) => ({ name: a.name, attachmentID: a.id, mimeType: a.mimeType || null }))
        : [];
      exchanges.push({
        id: item.id,
        asker,
        askedAt: when,
        ask,
        reply: null,
        repliedAt: null,
        failure: null,
        earlierNotes: 0,
        files,
        opensRun: item.runId && askedInRun.get(item.runId) === item.messageId ? item.runId : null,
      });
    } else if (item.type === 'assistant_message' && !String(item.id || '').includes('thinking') && typeof item.text === 'string' && item.text.trim().length > 0) {
      const idx = ensureExchange(item);
      const words = stripScreenBlocks(item.text);
      const capped = words.length > TRANSCRIPT_LIMIT
        ? words.slice(0, TRANSCRIPT_LIMIT - CUT_ENDING.length) + CUT_ENDING
        : words;
      if (exchanges[idx].reply !== null) exchanges[idx].earlierNotes += 1;
      exchanges[idx].reply = capped;
      exchanges[idx].repliedAt = lastSaidAt(item);
      exchanges[idx].failure = null;
    } else if (item.type === 'error') {
      const idx = ensureExchange(item);
      const msg = item.failure?.message ? stripScreenBlocks(item.failure.message) : 'Something went wrong.';
      exchanges[idx].failure = msg;
    }
    if (item.runId && exchangeForRun(item.runId) === null && exchanges.length > 0) {
      woken.set(item.runId, exchanges.length - 1);
    }
  }

  const runsWork = parseRunsWork(items, runs, plans, (runId) => {
    const idx = exchangeForRun(runId) ?? woken.get(runId);
    return idx !== undefined && idx !== null && exchanges[idx] ? exchanges[idx].id : null;
  });

  return { exchanges, runs: runsWork };
}

const transcripts = new WeakMap();

export function transcriptOf(projection) {
  if (!transcripts.has(projection)) transcripts.set(projection, parseTranscript(projection));
  return transcripts.get(projection);
}

export function deriveAgentStatus(shell) {
  const pending = shell?.pendingRuntimeRequest;
  if (pending && pending.blocking !== false) {
    if (pending.kind === 'user_input') return 'waitingForAnswer';
    if (['command', 'file-read', 'file-change', 'mcp-elicitation', 'permission'].includes(pending.kind)) {
      return 'waitingForApproval';
    }
  }
  switch (shell?.status) {
    case 'preparing':
    case 'queued':
    case 'starting':
      return 'starting';
    case 'running':
    case 'waiting':
      return 'running';
    case 'completed':
      return 'completed';
    case 'failed':
      return 'failed';
    case 'interrupted':
    case 'cancelled':
    case 'rolled_back':
      return 'interrupted';
    default:
      return 'idle';
  }
}

export function newsOf(shell) {
  const status = deriveAgentStatus(shell);
  if (status === 'waitingForApproval') return { kind: 'approval', id: shell.pendingRuntimeRequest.id };
  if (status === 'waitingForAnswer') return { kind: 'question', id: shell.pendingRuntimeRequest.id };
  if (status === 'completed') return { kind: 'finished', id: shell.latestRunId || status };
  if (status === 'failed') return { kind: 'failed', id: shell.latestRunId || status };
  return null;
}

function unwrappedCommand(input) {
  const wrapped = input.trim();
  const inner = /^(?:\/usr)?\/bin\/(?:zsh|bash|sh) -l?c '([\s\S]*)'$/.exec(wrapped)?.[1].replaceAll("'\\''", '\0');
  return inner === undefined || inner.includes("'") ? wrapped : inner.replaceAll('\0', "'");
}

// Outside the repo: Codex wraps a command as /bin/zsh -lc '...', and its prompt can go on after it with the folder and the network it wants.
function unwrappedAround(command, prompt) {
  if (!command) return prompt && unwrappedCommand(prompt);
  if (!prompt || prompt === command) return unwrappedCommand(command);
  return prompt.startsWith(command) ? unwrappedCommand(command) + prompt.slice(command.length) : prompt;
}

const shownWhole = (text) => (typeof text === 'string' ? showingWhatHides(text).trim() : '');

// Outside the repo: prompt says what would be done, and so does Codex's when its reason comes apart, in reason. An older T3 put Codex's reason in prompt, so with no reason there's no telling which it is.
function whatItWouldDo(kind, item, provider) {
  const { input, fileName } = item?.related || {};
  const isCodex = (item?.nativeItemRef?.driver || provider).startsWith('codex');
  const isEitherOne = isCodex && !plainShown(item?.reason);
  const said = shownWhole(item?.prompt) || shownWhole(item?.title);
  const prompt = isEitherOne ? '' : said;
  const own = shownWhole(kind === 'command' ? input : fileName);
  const asCodexSaysIt = () => (kind === 'command' ? unwrappedAround(own, prompt) : prompt || own);
  return { act: isCodex ? asCodexSaysIt() : own || prompt, own, said, aside: isEitherOne && said ? `\nCodex says: ${said}` : '' };
}

export function approvalSummary(kind, item, provider = '') {
  const { act, said, aside } = whatItWouldDo(kind, item, provider);
  switch (kind) {
    case 'command':
      return (act ? `Run: ${act}` : 'Run a command') + aside;
    case 'file-change':
      return (act ? `Change: ${act}` : 'Change some files') + aside;
    case 'file-read':
      return (act ? `Read: ${act}` : 'Read a file') + aside;
    case 'mcp-elicitation': {
      const asker = shownWhole(item?.appName) || 'A tool';
      return said ? `${asker} asks: ${said}` : `${asker} has a question`;
    }
    case 'permission':
      return said || shownWhole(item?.reason) || 'Get more permissions';
    default:
      return 'Needs approval';
  }
}

const HAS_TO_SAY_WHAT = new Set(['command', 'file-change', 'file-read']);
const ONE_WORD = /^[\p{L}\p{N}_-]*$/u;
const EDGE_PUNCTUATION = /^[\p{P}\p{S}\s]+|[\p{P}\p{S}\s]+$/gu;
const LEADING_ARTICLE = /^(?:the|a|an|this)\s+/i;
const TRAILING_TOOL_NOUN = /\s+(?:tool|command|shell|action|operation|app)$/i;
const TRAILING_APP = /\.app$/i;
const GENERIC_COMMAND_NOUN = '(?:(?:shell|bash|zsh|sh|terminal|command)\\s+)?(?:commands?|scripts?|shell|terminal(?:\\.app)?|tool|bash|zsh|sh|execution|app)';
const TRAILING_ACTION = new RegExp(`\\s+to\\s+(?:run|execute|edit|change|write|read)(?:\\s+(?:a|an|the|some|this|multiple|several)?\\s*${GENERIC_COMMAND_NOUN})?$`, 'i');
const TRAILING_COMMAND_TARGET = /\s+(?:in|with|using|via|on)\s+(.+)$/i;
const COLON_ACTION = /^(.+?)\s*:\s*(?:run|execute|invoke|use|call|allow|approve)$/i;
const PLACEHOLDER_FILE = /^(?:(?:a|an|the|some|this|multiple|several)\s+)?(?:files?(?:\s+changes?)?|patch(?:es)?|changes?)$/i;
const RESULT_LABEL = /\bresult$/i;
const GENERIC_FILE_TOOL = /^(?:(?:the|a|an|this)\s+)?(?:(?:edit|change|write|modify|update|create|delete|remove|read|view|open|apply|patch|file)\s+)?tool$/i;
const GENERIC_FILE_PROMPT = /^(?:edit|change|write|modify|update|create|delete|remove|read|view|open|apply|use|allow|approve)(?:\s+(?:to|from|in|with|on|for))?(?:\s+(?:a|an|the|some|this|multiple|several))?\s+(?:files?(?:\s+changes?)?|patch(?:es)?|changes?|tool)$/i;
const GENERIC_FILE_WORD = /^(?:edit|change|write|modify|update|create|delete|remove|read|view|open|apply|patch|file|tool)$/i;
const PLACEHOLDER_COMMAND = new RegExp(`^(?:(?:a|an|the|some|this|multiple|several)\\s+)?(?:${GENERIC_COMMAND_NOUN}|(?:\\/?usr\\/)?\\/?bin\\/(?:ba|z|da|k|c|tc|fi)?sh)$`, 'i');
const GENERIC_COMMAND_PROMPT = new RegExp(`^(?:run|execute|invoke|use|call|allow|approve)(?:\\s+(?:in|to|from|with|on|for|using|via))?(?:\\s+(?:a|an|the|some|this|multiple|several))?\\s+${GENERIC_COMMAND_NOUN}$`, 'i');
const COMMAND_LABELS = /^(?:(?:(?:allow|approve|use|run|execute|invoke|call)\s+)?(?:tool|commands?)|run|execute|commands?|tool|allow|approve|use)\s*:\s*/i;
const FILE_LABELS = /^(?:(?:(?:allow|approve|use|run|change|edit|write|read|apply|patch)\s+)?(?:tool|file|patch)|run|change|edit|write|read|tool|file|patch|allow|approve|use)\s*:\s*/i;
const COMMAND_VERBS = /^(?:(?:use|using|allow|allowing|approve|approving|run|running|execute|executing|invoke|invoking|call|calling)(?:\s+(?:in|to|from|with|on|for))?|tool)\s+/i;
const FILE_VERBS = /^(?:(?:use|using|allow|allowing|approve|approving|run|running|execute|executing|invoke|invoking|call|calling|edit|editing|change|changing|write|writing|read|reading|apply|applying|modify|modifying|update|updating|create|creating|delete|deleting|remove|removing|view|viewing|open|opening)(?:\s+(?:in|to|from|with|on|for))?|tool)\s+/i;
const plainShown = (text) => (typeof text === 'string' ? withoutWhatHides(text).replace(/\s+/g, ' ').trim() : '');

function matchesTool(value, tool) {
  if (!tool) return false;
  const target = tool.toLowerCase().replace(TRAILING_APP, '');
  const lowered = value.toLowerCase();
  if (lowered === target || lowered.replace(TRAILING_APP, '') === target) return true;
  const trimmed = lowered.replace(TRAILING_ACTION, '').replace(LEADING_ARTICLE, '').replace(TRAILING_TOOL_NOUN, '').trim();
  return trimmed === target || trimmed.replace(TRAILING_APP, '') === target;
}

function matchesAnyTool(value, tools) {
  return tools.some((tool) => matchesTool(value, tool));
}

function peel(value, labels, verbs) {
  let core = value;
  while (core) {
    const next = core
      .replace(labels, '')
      .replace(verbs, '')
      .replace(TRAILING_ACTION, '')
      .replace(EDGE_PUNCTUATION, '')
      .replace(/\s+/g, ' ')
      .trim();
    if (next === core) break;
    core = next;
  }
  return core;
}

function peelCommand(value, tools) {
  let core = value;
  while (core) {
    let next = core
      .replace(COMMAND_LABELS, '')
      .replace(COMMAND_VERBS, '')
      .replace(TRAILING_ACTION, '')
      .replace(EDGE_PUNCTUATION, '')
      .replace(/\s+/g, ' ')
      .trim();
    const colon = next.match(COLON_ACTION);
    if (colon) next = colon[1].replace(EDGE_PUNCTUATION, '').trim();
    const target = next.match(TRAILING_COMMAND_TARGET);
    if (target) {
      const tail = target[1].replace(EDGE_PUNCTUATION, '').trim();
      if (PLACEHOLDER_COMMAND.test(tail) || matchesAnyTool(tail, tools)) {
        next = next.slice(0, target.index).replace(EDGE_PUNCTUATION, '').trim();
      }
    }
    if (next === core) break;
    core = next;
  }
  return core;
}

function normalizedAct(text, labels) {
  let value = plainShown(text);
  while (value) {
    const next = value.replace(labels, '').replace(EDGE_PUNCTUATION, '').replace(/\s+/g, ' ').trim();
    if (next === value) break;
    value = next;
  }
  return value;
}

function chosenAct(kind, item, provider) {
  const { input, fileName } = item?.related || {};
  const isCodex = (item?.nativeItemRef?.driver || provider).startsWith('codex');
  const isEitherOne = isCodex && !plainShown(item?.reason);
  const rawSaid = shownWhole(item?.prompt) ? item.prompt : (shownWhole(item?.title) ? item.title : '');
  const rawPrompt = isEitherOne ? '' : rawSaid;
  const rawOwn = kind === 'command' ? input : fileName;
  const shownOwn = shownWhole(rawOwn);
  const shownPrompt = shownWhole(rawPrompt);
  const own = plainShown(rawOwn);
  const prompt = isEitherOne ? '' : plainShown(item?.prompt);
  if (!isCodex) {
    return shownOwn
      ? { act: own, usesOwn: true, hasPrompt: Boolean(prompt) }
      : { act: plainShown(rawPrompt), usesOwn: false, hasPrompt: Boolean(prompt) };
  }
  if (kind !== 'command') {
    return shownPrompt
      ? { act: plainShown(rawPrompt), usesOwn: false, hasPrompt: Boolean(prompt) }
      : { act: own, usesOwn: Boolean(shownOwn), hasPrompt: Boolean(prompt) };
  }
  if (!shownOwn) return { act: plainShown(unwrappedCommand(rawPrompt)), usesOwn: false, hasPrompt: Boolean(prompt) };
  if (!shownPrompt || shownPrompt === shownOwn || shownPrompt.startsWith(shownOwn)) {
    return { act: plainShown(unwrappedCommand(typeof rawOwn === 'string' ? rawOwn : '')), usesOwn: true, hasPrompt: Boolean(prompt) };
  }
  return { act: plainShown(rawPrompt), usesOwn: false, hasPrompt: Boolean(prompt) };
}

function isPlaceholderFile(text, tools) {
  const value = normalizedAct(text, FILE_LABELS);
  return !value || PLACEHOLDER_FILE.test(value) || RESULT_LABEL.test(value) || matchesAnyTool(value, tools);
}

function isGenericFilePrompt(text, tools) {
  const value = normalizedAct(text, FILE_LABELS);
  if (!value || ONE_WORD.test(value)) return true;
  const core = peel(value, FILE_LABELS, FILE_VERBS);
  return [value, core].some((part) => !part
    || PLACEHOLDER_FILE.test(part)
    || RESULT_LABEL.test(part)
    || GENERIC_FILE_TOOL.test(part)
    || GENERIC_FILE_WORD.test(part)
    || GENERIC_FILE_PROMPT.test(part)
    || matchesAnyTool(part, tools));
}

function isGenericCommand(value, tools) {
  if (!value) return true;
  const core = peelCommand(value, tools);
  return [value, core].some((part) => !part
    || PLACEHOLDER_COMMAND.test(part)
    || GENERIC_COMMAND_PROMPT.test(part)
    || matchesAnyTool(part, tools));
}

function isGenericCommandInput(text, tools) {
  return isGenericCommand(normalizedAct(text, COMMAND_LABELS), tools);
}

function isGenericCommandPrompt(text, tools) {
  const value = normalizedAct(text, COMMAND_LABELS);
  return ONE_WORD.test(value) || isGenericCommand(value, tools);
}

// Outside the repo: where T3 has no file to name it says "file", or "Edit result" for a tool such as Edit, and some providers' prompts are only a tool's name.
export function saysWhatItWouldDo(kind, item, provider = '') {
  if (!HAS_TO_SAY_WHAT.has(kind)) return true;
  const { act, usesOwn, hasPrompt } = chosenAct(kind, item, provider);
  const tools = [plainShown(item?.related?.toolName), plainShown(item?.toolName)].filter(Boolean);
  if (kind === 'command') {
    return usesOwn ? !isGenericCommandInput(act, tools) : (hasPrompt && !isGenericCommandPrompt(act, tools));
  }
  return usesOwn ? !isPlaceholderFile(act, tools) : (hasPrompt && !isGenericFilePrompt(act, tools));
}

export function parseAnswerForm(questions) {
  if (!Array.isArray(questions) || questions.length === 0) return null;
  const parts = [];
  for (const q of questions) {
    if (typeof q?.id !== 'string' || typeof q.question !== 'string') return null;
    const options = Array.isArray(q.options) ? q.options : [];
    if (!options.every((o) => typeof o?.label === 'string' && typeof (o.value ?? '') === 'string')) return null;
    const part = {
      key: q.id,
      text: q.question,
      options: options.map((o) => o.label),
      values: options.map((o) => o.value ?? o.label),
      takesOwnWords: q.allowCustomAnswer !== false,
      picksSeveral: q.multiSelect === true,
    };
    const existingIndex = parts.findIndex((p) => p.key === q.id);
    if (existingIndex < 0) {
      parts.push(part);
    } else if (JSON.stringify(parts[existingIndex]) !== JSON.stringify(part)) {
      parts[existingIndex] = {
        key: q.id,
        text: `${parts[existingIndex].text}\n${part.text}`,
        options: [],
        values: [],
        takesOwnWords: true,
        picksSeveral: false,
      };
    }
  }
  return { parts };
}

export class T3AuthClient {
  constructor({ origin, stateDir, t3Bin = 't3', label = 'Shades Hub', fetchImpl = null, execFileImpl = null, now = () => Date.now() }) {
    this.origin = origin.replace(/\/+$/, '');
    this.sessionPath = path.join(stateDir, 't3-session.json');
    this.t3Bin = t3Bin;
    this.label = label;
    this.fetchImpl = fetchImpl || fetch;
    this.execFileImpl = execFileImpl || execFileAsync;
    this.now = now;
    this.credential = null;
    this.environment = null;
  }

  async checkEnvironment() {
    const res = await this.fetchImpl(`${this.origin}/.well-known/t3/environment`, { redirect: 'manual' });
    if (res.status !== 200) throw new Error(`T3 environment probe failed: HTTP ${res.status}`);
    const env = await res.json();
    if (env.orchestrationProtocolVersion !== T3_PROTOCOL_VERSION) {
      throw new Error(`Incompatible T3 protocol version: ${env.orchestrationProtocolVersion}`);
    }
    this.environment = env;
    return env;
  }

  #loadSaved() {
    if (this.credential) return this.credential;
    if (!fs.existsSync(this.sessionPath)) return null;
    try {
      const parsed = JSON.parse(fs.readFileSync(this.sessionPath, 'utf8'));
      if (parsed && typeof parsed.token === 'string' && typeof parsed.sessionId === 'string') {
        this.credential = parsed;
        return parsed;
      }
    } catch {
    }
    return null;
  }

  #saveCredential(cred) {
    this.credential = cred;
    writePrivateFileAtomic(this.sessionPath, JSON.stringify(cred), 0o600);
  }

  async #validateSaved(saved) {
    const res = await this.fetchImpl(`${this.origin}/api/auth/session`, {
      headers: { Authorization: `Bearer ${saved.token}` },
      redirect: 'manual',
    });
    if (res.status === 401) return null;
    if (res.status !== 200) throw new Error(`T3 session check failed: HTTP ${res.status}`);
    const state = await res.json();
    if (!state.authenticated) return null;
    const granted = new Set(state.permissions || state.scopes || []);
    for (const scope of T3_SCOPES) {
      if (!granted.has(scope)) return null;
    }
    const expiresAt = state.expiresAt ? Date.parse(state.expiresAt) : null;
    const dueForRenewal = expiresAt !== null && !Number.isNaN(expiresAt) && (expiresAt - this.now()) < RENEW_BEFORE_MS;
    return { credential: saved, dueForRenewal, expiresAt };
  }

  async #renewOverHttp(saved) {
    const pairRes = await this.fetchImpl(`${this.origin}/api/auth/pairing-token`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${saved.token}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ label: this.label, scopes: T3_SCOPES }),
      redirect: 'manual',
    });
    if (pairRes.status !== 200) return null;
    const paired = await pairRes.json();
    if (!paired || typeof paired.credential !== 'string') return null;

    const form = new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:token-exchange',
      subject_token: paired.credential,
      subject_token_type: 'urn:t3:params:oauth:token-type:environment-bootstrap',
      requested_token_type: 'urn:ietf:params:oauth:token-type:access_token',
      scope: T3_SCOPES.join(' '),
      client_label: this.label,
      client_device_type: 'bot',
    });
    const tokRes = await this.fetchImpl(`${this.origin}/oauth/token`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: form.toString(),
      redirect: 'manual',
    });
    if (tokRes.status !== 200) return null;
    const issued = await tokRes.json();
    if (!issued || typeof issued.access_token !== 'string') return null;
    const sessionId = sessionIdFromToken(issued.access_token);
    if (!sessionId) return null;
    const next = {
      sessionId,
      token: issued.access_token,
      expiresAt: typeof issued.expires_in === 'number' ? new Date(this.now() + issued.expires_in * 1000).toISOString() : null,
    };
    this.#saveCredential(next);
    if (saved.sessionId && saved.sessionId !== sessionId) {
      this.fetchImpl(`${this.origin}/api/auth/clients/revoke`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${next.token}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ sessionId: saved.sessionId }),
        redirect: 'manual',
      }).catch(() => {});
    }
    return next;
  }

  async #revokeSession(sessionId, activeToken) {
    if (!sessionId || !activeToken) return;
    try {
      await this.fetchImpl(`${this.origin}/api/auth/clients/revoke`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${activeToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ sessionId }),
        redirect: 'manual',
      });
    } catch {
    }
  }

  async #issueViaCli(previousSessionId = null) {
    const args = [
      'auth', 'session', 'issue',
      '--scope', 'orchestration:read',
      '--scope', 'orchestration:operate',
      '--scope', 'filesystem:read',
      '--scope', 'access:write',
      '--ttl', '30d',
      '--label', this.label,
      '--json',
    ];
    const { stdout } = await this.execFileImpl(this.t3Bin, args, { timeout: 20_000 });
    const raw = String(stdout || '');
    const open = raw.indexOf('{');
    const close = raw.lastIndexOf('}');
    if (open < 0 || close <= open) throw new Error('T3 CLI returned invalid session JSON');
    const parsed = JSON.parse(raw.slice(open, close + 1));
    if (!parsed || typeof parsed.token !== 'string' || typeof parsed.sessionId !== 'string') {
      throw new Error('T3 CLI session missing token or sessionId');
    }
    const next = {
      sessionId: parsed.sessionId,
      token: parsed.token,
      expiresAt: parsed.expiresAt || null,
    };
    this.#saveCredential(next);
    if (previousSessionId && previousSessionId !== next.sessionId) {
      this.#revokeSession(previousSessionId, next.token).catch(() => {});
    }
    return next;
  }

  async getToken({ forceNew = false } = {}) {
    await this.checkEnvironment();
    const existing = this.#loadSaved();
    const saved = forceNew ? null : existing;
    if (saved) {
      const checked = await this.#validateSaved(saved);
      if (checked && !checked.dueForRenewal) return checked.credential.token;
      if (checked && checked.dueForRenewal) {
        const renewed = await this.#renewOverHttp(checked.credential);
        if (renewed) return renewed.token;
        try {
          const fresh = await this.#issueViaCli(checked.credential.sessionId);
          return fresh.token;
        } catch {
          return checked.credential.token;
        }
      }
    }
    const fresh = await this.#issueViaCli(existing?.sessionId || null);
    return fresh.token;
  }

  wsUrl() {
    const parsed = new URL(this.origin);
    parsed.protocol = parsed.protocol === 'https:' ? 'wss:' : 'ws:';
    parsed.pathname = '/ws';
    parsed.search = `?orchestrationProtocol=${T3_PROTOCOL_VERSION}`;
    return parsed.toString();
  }
}

const unanswered = (message) => Object.assign(new Error(message), { unanswered: true });

export class T3Client extends EventEmitter {
  constructor({ origin, stateDir, t3Bin = 't3', fetchImpl = null, execFileImpl = null, connectWsImpl = null, now = () => Date.now() }) {
    super();
    this.origin = origin.replace(/\/+$/, '');
    this.auth = new T3AuthClient({ origin: this.origin, stateDir, t3Bin, fetchImpl, execFileImpl, now });
    this.fetchImpl = fetchImpl || fetch;
    this.connectWsImpl = connectWsImpl || connectWebSocket;
    this.now = now;

    this.ws = null;
    this.connected = false;
    this.stopped = false;
    this.reconnectTimer = null;
    this.pingTimer = null;
    this.retryDelayMs = QUICKEST_RETRY_MS;
    this.lastFrameAt = 0;
    this.nextRequestId = 0;

    this.pendingCalls = new Map();
    this.subscriptions = new Map();
    this.subByRequestId = new Map();

    this.projects = new Map();
    this.threads = new Map();
    this.hasListedThreads = false;
    this.shellFresh = false;
    this.notListedYet = new Set();
    this.scheduledTasks = new Map();
    this.projections = new Map();
    this.readsStarted = 0;
    this.startsOfReads = new WeakMap();
    this.readsUnderWay = new Map();
    this.workingLines = new SteadyLines();
    this.pendingRequestDetails = new Map();
    this.scratchProjectId = null;
    this.usageLimits = null;
    this.usageLimitResetAt = null;
  }

  get environmentId() {
    return this.auth.environment?.environmentId || null;
  }

  get serverVersion() {
    return this.auth.environment?.serverVersion || null;
  }

  start() {
    if (this.stopped) return;
    this.#ensureShellSubscription();
    this.#ensureSchedulesSubscription();
    this.#connectLoop(false);
  }

  stop() {
    this.stopped = true;
    clearTimeout(this.reconnectTimer);
    clearInterval(this.pingTimer);
    this.reconnectTimer = null;
    this.pingTimer = null;
    for (const [, call] of this.pendingCalls) {
      clearTimeout(call.timer);
      call.reject(unanswered('T3 client stopped'));
    }
    this.pendingCalls.clear();
    if (this.ws) {
      this.ws.close(1000, 'shutdown');
      this.ws = null;
    }
    this.connected = false;
    this.shellFresh = false;
  }

  async #connectLoop(forceNew) {
    if (this.stopped) return;
    try {
      const token = await this.auth.getToken({ forceNew });
      if (this.stopped) return;
      const ws = await this.connectWsImpl(this.auth.wsUrl(), {
        headers: { Authorization: `Bearer ${token}` },
      });
      if (this.stopped) {
        ws.close();
        return;
      }
      this.ws = ws;
      this.connected = true;
      this.retryDelayMs = QUICKEST_RETRY_MS;
      this.lastFrameAt = this.now();

      ws.on('message', (data) => this.#onMessage(data));
      ws.on('error', () => {});
      ws.on('close', () => this.#onDisconnect(ws, false));

      this.#startKeepAlive(ws);
      for (const subId of this.subscriptions.keys()) {
        this.#openSubscription(subId);
      }
      this.emit('connection', true);
      this.refreshServerConfig().catch(() => {});
    } catch (error) {
      const unauthorized = error && error.statusCode === 401;
      this.#scheduleReconnect(unauthorized);
    }
  }

  #startKeepAlive(ws) {
    clearInterval(this.pingTimer);
    this.pingTimer = setInterval(() => {
      if (this.ws !== ws || !ws.isOpen) return;
      if (this.now() - this.lastFrameAt > SILENCE_LIMIT_MS) {
        ws.terminate();
        return;
      }
      ws.sendJson({ _tag: 'Ping' });
    }, PING_INTERVAL_MS);
  }

  #onDisconnect(ws, forceNew) {
    if (this.ws !== ws) return;
    clearInterval(this.pingTimer);
    this.pingTimer = null;
    this.ws = null;
    const wasConnected = this.connected;
    this.connected = false;
    this.shellFresh = false;
    for (const [reqId, call] of this.pendingCalls) {
      clearTimeout(call.timer);
      call.reject(unanswered('T3 connection lost'));
      this.pendingCalls.delete(reqId);
    }
    this.subByRequestId.clear();
    for (const sub of this.subscriptions.values()) {
      sub.requestId = null;
    }
    if (wasConnected) this.emit('connection', false);
    this.#scheduleReconnect(forceNew);
  }

  #scheduleReconnect(forceNew) {
    if (this.stopped || this.reconnectTimer) return;
    const delay = this.retryDelayMs;
    this.retryDelayMs = Math.min(this.retryDelayMs * 2, SLOWEST_RETRY_MS);
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = null;
      this.#connectLoop(forceNew);
    }, delay);
  }

  #nextId() {
    this.nextRequestId += 1;
    return String(this.nextRequestId);
  }

  #onMessage(raw) {
    this.lastFrameAt = this.now();
    const text = Buffer.isBuffer(raw) ? raw.toString('utf8') : String(raw);
    let parsed;
    try {
      parsed = JSON.parse(text);
    } catch {
      return;
    }
    const frames = Array.isArray(parsed) ? parsed : [parsed];
    for (const frame of frames) {
      if (!frame || typeof frame !== 'object') continue;
      if (frame._tag === 'Pong') continue;
      const reqId = frame.requestId;
      if (!reqId) continue;

      if (frame._tag === 'Chunk') {
        const subId = this.subByRequestId.get(reqId);
        if (subId) {
          const sub = this.subscriptions.get(subId);
          if (sub) {
            const values = Array.isArray(frame.values) ? frame.values : [];
            Promise.resolve(sub.onChunk(values))
              .catch(() => {})
              .finally(() => {
                if (this.ws && this.ws.isOpen && this.subByRequestId.get(reqId) === subId) {
                  this.ws.sendJson({ _tag: 'Ack', requestId: reqId });
                }
              });
          }
        }
        continue;
      }

      if (frame._tag === 'Exit') {
        const call = this.pendingCalls.get(reqId);
        if (call) {
          this.pendingCalls.delete(reqId);
          clearTimeout(call.timer);
          const exit = frame.exit;
          if (exit && exit._tag === 'Success') {
            call.resolve(exit.value);
          } else {
            const cause = Array.isArray(exit?.cause) ? exit.cause : [];
            const msg = cause.map((c) => c?.error?.detail || c?.error?.message || c?.error?._tag || c?.defect).find(Boolean)
              || 'T3 Code turned that down.';
            const err = new Error(msg);
            err.rejected = !(cause.length && cause.every((c) => c?._tag === 'Interrupt'));
            call.reject(err);
          }
          continue;
        }
        const subId = this.subByRequestId.get(reqId);
        if (subId) {
          this.subByRequestId.delete(reqId);
          const sub = this.subscriptions.get(subId);
          if (sub) {
            sub.requestId = null;
            if (subId === this.shellSubId) this.shellFresh = false;
            if (sub.retriesOnFailure && !this.stopped) {
              setTimeout(() => {
                if (this.ws && this.ws.isOpen && this.subscriptions.has(subId) && !sub.requestId) {
                  this.#openSubscription(subId);
                }
              }, 1000);
            } else {
              this.subscriptions.delete(subId);
              if (sub.onEnd) sub.onEnd(frame.exit);
            }
          }
        }
      }
    }
  }

  call(method, payload = {}) {
    return new Promise((resolve, reject) => {
      if (!this.ws || !this.ws.isOpen) {
        reject(new Error('T3 Code is not connected'));
        return;
      }
      const id = this.#nextId();
      const timer = setTimeout(() => {
        this.pendingCalls.delete(id);
        reject(unanswered(`T3 RPC timed out: ${method}`));
      }, CALL_TIMEOUT_MS);
      this.pendingCalls.set(id, { resolve, reject, timer });
      this.ws.sendJson({ _tag: 'Request', id, tag: method, payload, headers: [] });
    });
  }

  subscribe(method, payloadFn, { onChunk, onEnd = null, retriesOnFailure = false } = {}) {
    const id = crypto.randomUUID();
    this.subscriptions.set(id, { method, payloadFn, onChunk, onEnd, retriesOnFailure, requestId: null });
    if (this.ws && this.ws.isOpen) {
      this.#openSubscription(id);
    }
    return id;
  }

  unsubscribe(subId) {
    const sub = this.subscriptions.get(subId);
    if (!sub) return;
    this.subscriptions.delete(subId);
    if (sub.requestId) {
      this.subByRequestId.delete(sub.requestId);
      if (this.ws && this.ws.isOpen) {
        this.ws.sendJson({ _tag: 'Interrupt', requestId: sub.requestId });
      }
    }
  }

  #openSubscription(subId) {
    const sub = this.subscriptions.get(subId);
    if (!sub || sub.requestId || !this.ws || !this.ws.isOpen) return;
    if (subId === this.shellSubId) this.shellFresh = false;
    const reqId = this.#nextId();
    sub.requestId = reqId;
    this.subByRequestId.set(reqId, subId);
    const payload = typeof sub.payloadFn === 'function' ? sub.payloadFn() : (sub.payloadFn || {});
    this.ws.sendJson({ _tag: 'Request', id: reqId, tag: sub.method, payload, headers: [] });
  }

  #ensureShellSubscription() {
    if (this.shellSubId) return;
    this.shellSubId = this.subscribe(
      'orchestration.subscribeShell',
      () => ({ requestCompletionMarker: true, omitIdleSubagents: true, omitOlderSettled: true }),
      {
        retriesOnFailure: true,
        onChunk: (items) => {
          let changed = false;
          for (const item of items) {
            if (!item || typeof item !== 'object') continue;
            if (item.kind === 'snapshot' && item.snapshot) {
              if (Array.isArray(item.snapshot.projects)) {
                this.projects.clear();
                for (const p of item.snapshot.projects) {
                  if (p && p.id) this.projects.set(p.id, p);
                }
              }
              if (!item.resolvedRepositoryIdentityRoots && Array.isArray(item.snapshot.threads)) {
                const before = this.threads;
                this.threads = new Map();
                for (const t of item.snapshot.threads) {
                  if (t && t.id) this.#upsertThreadShell(t, before.get(t.id));
                }
                this.hasListedThreads = true;
                this.shellFresh = true;
              }
              changed = true;
            } else if (item.kind === 'thread.updated' && item.thread) {
              if (item.location === 'archive') {
                this.threads.delete(item.thread.id);
              } else {
                this.#upsertThreadShell(item.thread);
              }
              changed = true;
            } else if (item.kind === 'thread.removed' && item.threadId) {
              this.threads.delete(item.threadId);
              changed = true;
            } else if (item.kind === 'project.updated' && item.project) {
              this.projects.set(item.project.id, item.project);
              changed = true;
            } else if (item.kind === 'project.removed' && item.projectId) {
              this.projects.delete(item.projectId);
              changed = true;
            }
          }
          if (changed) this.emit('shell');
        },
      },
    );
  }

  #upsertThreadShell(shell, prev = this.threads.get(shell.id)) {
    this.threads.set(shell.id, shell);
    this.notListedYet.delete(shell.id);
    if (shell.lastErrorClass === 'usage_limit' && shell.providerInstanceId === 'claudeAgent') {
      const resetMs = shell.usageLimitResetAt ? parseTimestamp(shell.usageLimitResetAt) : this.now() + 15 * 60 * 1000;
      if (resetMs > this.now() && resetMs - this.now() <= 8 * 24 * 60 * 60 * 1000) {
        if (!this.usageLimitResetAt || resetMs > this.usageLimitResetAt) {
          this.usageLimitResetAt = resetMs;
        }
      }
    }
    const pending = shell.pendingRuntimeRequest;
    if (pending?.id) this.#fetchPendingRequestDetail(shell.id, pending);
    const news = newsOf(shell);
    const isOver = news?.kind === 'finished' || news?.kind === 'failed';
    const mayBeOld = !prev && (isOver || !this.hasListedThreads);
    if (news && news.id !== newsOf(prev)?.id && !mayBeOld) this.emit('news', { thread: shell, news });
  }

  async #fetchPendingRequestDetail(threadId, pending) {
    const read = await this.#readRequest(threadId, pending).catch(() => ({ isWhole: false }));
    if (read.isWhole || !this.pendingRequestDetails.has(pending.id)) this.#keepRequest(pending.id, read);
  }

  #keepRequest(requestId, read) {
    const isNews = JSON.stringify(read) !== JSON.stringify(this.pendingRequestDetails.get(requestId));
    this.pendingRequestDetails.set(requestId, read);
    if (isNews) this.emit('shell');
  }

  async #readRequest(threadId, { id, kind }) {
    const read = (itemId) => this.call('orchestration.getTurnItem', { threadId, itemId }).then((answer) => answer?.item || null);
    const item = await read(`turn-item:runtime-request:${encodeURIComponent(id)}`);
    const ref = item?.nativeItemRef;
    const related = ref ? await read(`turn-item:provider:${encodeURIComponent(ref.driver)}:native-item:${encodeURIComponent(ref.nativeId)}`).catch(() => null) : null;
    return { ...item, related, isWhole: Boolean(item && (related || !ref || !HAS_TO_SAY_WHAT.has(kind))) };
  }

  #threadAsking(requestId) {
    if (!this.hasListedThreads || !this.shellFresh) throw new Error('T3 Code has not listed its threads yet');
    if (typeof requestId !== 'string' || !requestId) return null;
    return [...this.threads.values()].find((shell) => shell.pendingRuntimeRequest?.id === requestId) || null;
  }

  async #readRequestNow(requestId) {
    const before = this.#threadAsking(requestId);
    if (!before) return null;
    const item = await this.#readRequest(before.id, before.pendingRuntimeRequest).catch(() => null);
    if (!item?.isWhole) throw new Error('T3 Code could not say what this request would do');
    this.#keepRequest(requestId, item);
    const shell = this.#threadAsking(requestId);
    return shell?.id === before.id ? { shell, item } : null;
  }

  async answerRequest(requestId, answerTo) {
    const now = await this.#readRequestNow(requestId);
    const answer = now && answerTo(now);
    if (!answer) return false;
    await this.call('orchestration.dispatchCommand', {
      type: 'runtime-request.respond',
      commandId: crypto.randomUUID(),
      threadId: now.shell.id,
      requestId,
      ...answer,
    });
    return true;
  }

  #ensureSchedulesSubscription() {
    if (this.schedulesSubId) return;
    this.schedulesSubId = this.subscribe(
      'scheduledTasks.subscribe',
      () => ({}),
      {
        retriesOnFailure: true,
        onChunk: (items) => {
          for (const item of items) {
            if (!item || !Array.isArray(item.tasks)) continue;
            this.scheduledTasks.clear();
            for (const task of item.tasks) {
              if (task && task.id) this.scheduledTasks.set(task.id, task);
            }
            this.emit('schedules');
          }
        },
      },
    );
  }

  async refreshServerConfig() {
    const cfg = await this.call('server.getConfig', {});
    if (cfg && Array.isArray(cfg.providers)) {
      const claude = cfg.providers.find((p) => p && (p.id === 'claudeAgent' || p.provider === 'claudeAgent'));
      if (claude && claude.usageLimits) {
        this.usageLimits = claude.usageLimits;
        this.emit('usage');
      }
    }
    return cfg;
  }

  projectForRepository(canonicalKey) {
    if (!canonicalKey) return null;
    const matches = [];
    for (const p of this.projects.values()) {
      if (p?.repositoryIdentity?.canonicalKey === canonicalKey) matches.push(p);
    }
    return matches.length === 1 ? matches[0] : null;
  }

  projectAtPath(workspaceRoot) {
    if (!workspaceRoot) return null;
    const normalized = path.resolve(workspaceRoot);
    for (const p of this.projects.values()) {
      if (p?.workspaceRoot && path.resolve(p.workspaceRoot) === normalized) return p;
    }
    return null;
  }

  async ensureProject(workspaceRoot, title) {
    const existing = this.projectAtPath(workspaceRoot);
    if (existing) return existing.id;
    try {
      const created = await this.call('projects.mutate', {
        type: 'project.create',
        commandId: crypto.randomUUID(),
        projectId: crypto.randomUUID(),
        title,
        workspaceRoot,
      });
      if (created && created.id) return created.id;
    } catch (error) {
      const retry = this.projectAtPath(workspaceRoot);
      if (retry) return retry.id;
      throw error;
    }
    const retry = this.projectAtPath(workspaceRoot);
    if (retry) return retry.id;
    throw new Error('Could not register project in T3');
  }

  async ensureScratchProject() {
    if (this.scratchProjectId) return this.scratchProjectId;
    const res = await this.call('projects.ensureScratch', {});
    this.scratchProjectId = res.projectId;
    return this.scratchProjectId;
  }

  async launchThread({ projectId, title = '', generateTitle = true, modelChoice, runtimeMode = 'full-access', text, attachments = [] }) {
    const threadId = crypto.randomUUID();
    const messageId = crypto.randomUUID();
    const start = this.#startRead(threadId, { isWhole: true });
    const result = await this.call('orchestration.launchThread', {
      commandId: crypto.randomUUID(),
      threadId,
      projectId,
      title,
      generateTitle,
      modelSelection: buildModelSelection(modelChoice, this.serverVersion),
      runtimeMode,
      interactionMode: 'default',
      workspaceStrategy: { type: 'root' },
      initialMessage: { messageId, text, attachments },
    });
    if (result?.projection) {
      this.startsOfReads.set(result.projection, start);
      this.projections.set(result.threadId || threadId, result.projection);
    }
    if (result?.threadId && !this.threads.has(result.threadId)) this.notListedYet.add(result.threadId);
    return result;
  }

  async dispatchMessage(message) {
    if (readAnswerId(message.messageId)) throw new Error('An answer to a card goes through answerCard');
    return this.#dispatchMessage(message);
  }

  async #dispatchMessage({ threadId, text, attachments = [], deliveryIntent = null, modelChoice = null, createdBy = 'user', messageId = null, commandId = null, manualContinuationOfRunId = null }) {
    const payload = {
      type: 'message.dispatch',
      commandId: commandId || crypto.randomUUID(),
      threadId,
      messageId: messageId || crypto.randomUUID(),
      text,
      attachments,
      dispatchMode: { type: 'start_immediately' },
      createdBy,
      creationSource: 'web',
    };
    if (deliveryIntent) payload.deliveryIntent = deliveryIntent;
    if (modelChoice) payload.modelSelection = buildModelSelection(modelChoice, this.serverVersion);
    if (manualContinuationOfRunId) payload.manualContinuationOfRunId = manualContinuationOfRunId;
    return this.call('orchestration.dispatchCommand', payload);
  }

  async dispatchFollowUp({ threadId, text, attachments = [], followUpBehavior = 'steer', createdBy = 'user' }) {
    const deliveryIntent = followUpBehavior === 'queue' ? null : 'steer';
    try {
      return await this.dispatchMessage({ threadId, text, attachments, deliveryIntent, createdBy });
    } catch (error) {
      if (deliveryIntent === 'steer' && (error?.rejected || /cannot be steered|starting/i.test(String(error?.message || '')))) {
        return this.dispatchMessage({ threadId, text, attachments, deliveryIntent: null, createdBy });
      }
      throw error;
    }
  }

  // Outside the repo: T3 runs a command ID once, forgets some refusals and keeps the rest for good, so an ID is only given up once it's refused without a steer too.
  async answerCard({ threadId, request, answerTo, followUpBehavior, lastRefused, noteRefused }) {
    const first = lastRefused + 1;
    const tries = [...(followUpBehavior === 'queue' ? [] : [[first, 'steer']]), [first, null], [first + 1, null]];
    let refusal = null;
    for (const [number, deliveryIntent] of tries) {
      const text = answerTo(await this.getWholeThread(threadId));
      if (!text) return false;
      try {
        await this.#dispatchMessage({ threadId, text, deliveryIntent, createdBy: 'agent', messageId: request, commandId: number === 1 ? request : `${request}:${number}` });
        return true;
      } catch (error) {
        if (!error?.rejected) throw error;
        refusal = error;
        if (!deliveryIntent) noteRefused(number);
      }
    }
    throw refusal;
  }

  async interruptRun({ threadId, runId }) {
    return this.call('orchestration.dispatchCommand', {
      type: 'run.interrupt',
      commandId: crypto.randomUUID(),
      threadId,
      runId,
      holdQueue: true,
    });
  }

  async settleThread(threadId) {
    return this.call('orchestration.dispatchCommand', {
      type: 'thread.settle',
      commandId: crypto.randomUUID(),
      threadId,
    });
  }

  async archiveThread(threadId) {
    return this.call('orchestration.dispatchCommand', {
      type: 'thread.archive',
      commandId: crypto.randomUUID(),
      threadId,
    });
  }

  async setRuntimeMode(threadId, runtimeMode) {
    return this.call('orchestration.dispatchCommand', {
      type: 'thread.runtime-mode.set',
      commandId: crypto.randomUUID(),
      threadId,
      runtimeMode,
    });
  }

  async switchModel(threadId, modelChoice) {
    return this.call('orchestration.dispatchCommand', {
      type: 'provider.switch',
      commandId: crypto.randomUUID(),
      threadId,
      modelSelection: buildModelSelection(modelChoice, this.serverVersion),
    });
  }

  #startRead(threadId, { isWhole = false } = {}) {
    this.readsStarted += 1;
    return { order: this.readsStarted, at: this.now(), shell: this.threads.get(threadId) || null, isWhole };
  }

  startOfRead(projection) {
    return this.startsOfReads.get(projection) || { order: 0, at: this.now(), shell: null, isWhole: false };
  }

  // Outside the repo: T3's getThreadProjection answers with only a thread's latest 75 or so rows.
  readWholeThread(threadId) {
    if (!this.connected) return Promise.reject(new Error('T3 Code is not connected'));
    const start = this.#startRead(threadId, { isWhole: true });
    let subId;
    let timer;
    let drop;
    return new Promise((resolve, reject) => {
      drop = () => reject(new Error('T3 connection lost'));
      this.on('connection', drop);
      timer = setTimeout(() => reject(new Error('T3 took too long over a whole thread')), CALL_TIMEOUT_MS);
      timer.unref?.();
      subId = this.subscribe('orchestration.subscribeThread', { threadId, acceptBoundedSnapshot: false }, {
        onChunk: (items) => {
          const projection = items.find((item) => item?.kind === 'snapshot')?.projection;
          if (!projection) return;
          this.startsOfReads.set(projection, start);
          resolve(projection);
        },
        onEnd: () => reject(new Error('T3 Code turned that down.')),
      });
    }).finally(() => {
      clearTimeout(timer);
      this.off('connection', drop);
      this.unsubscribe(subId);
    });
  }

  readThreadProjection(threadId) {
    const underWay = this.readsUnderWay.get(threadId);
    if (underWay && underWay.shell === (this.threads.get(threadId) || null)) return underWay.projection;
    const start = this.#startRead(threadId);
    const projection = this.call('orchestration.getThreadProjection', { threadId }).then((read) => {
      if (read) this.startsOfReads.set(read, start);
      return read;
    }).finally(() => {
      if (this.readsUnderWay.get(threadId)?.projection === projection) this.readsUnderWay.delete(threadId);
    });
    this.readsUnderWay.set(threadId, { shell: start.shell, projection });
    return projection;
  }

  keepThreadProjection(threadId, projection) {
    const startOfThis = this.startOfRead(projection);
    const read = wordsAndSteps(threadId, projection, startOfThis.isWhole);
    this.startsOfReads.set(read, startOfThis);
    const last = this.projections.get(threadId);
    const isLate = last && this.startOfRead(last).order > this.startOfRead(read).order;
    const isSpoiltWhole = startOfThis.isWhole && !read.wholeness.isInFull;
    if (isSpoiltWhole && last && !isLate && (this.startOfRead(last).isWhole ? Boolean(last.wholeness?.isInFull) : last.thread?.id === threadId)) return;
    const [older, newer] = isLate ? [read, last] : [last, read];
    const start = this.startOfRead(newer);
    if (isLate && (start.isWhole || start.hasAGapInside || !this.startOfRead(older).isWhole)) return;
    const kept = start.isWhole ? null : older;
    const hasGap = !start.isWhole && !(kept && kept.end >= newer.start);
    const joined = markingRunsAskedInAGap(kept ? withOlderRows(kept, newer) : newer, kept, hasGap);
    const isWhole = start.isWhole || !hasGap && this.startOfRead(kept).isWhole && !leavesAReplyHalfWritten(kept, newer);
    const hasAGapInside = Boolean(kept) && (hasGap || Boolean(this.startOfRead(kept).hasAGapInside));
    this.startsOfReads.set(joined, { ...start, isWhole, hasAGapInside, isInOneRead: start.isWhole, isSpoiltWhole: start.isWhole && !joined.wholeness?.isInFull });
    this.projections.set(threadId, joined);
    this.emit('projection', { threadId, projection: joined });
  }

  async getThreadProjection(threadId) {
    const projection = await this.readThreadProjection(threadId);
    if (projection) this.keepThreadProjection(threadId, projection);
    return projection;
  }

  async getWholeThread(threadId) {
    const projection = await this.readWholeThread(threadId);
    this.keepThreadProjection(threadId, projection);
    return projection;
  }

  forgetThread(threadId) {
    this.projections.delete(threadId);
    this.workingLines.forget(threadId);
  }

  async searchThreads(query, limit = 50) {
    const result = await this.call('orchestration.searchThreads', { query, limit });
    return Array.isArray(result?.matches) ? result.matches.map((m) => m.threadId) : [];
  }

  async setScheduledTaskEnabled(id, enabled) {
    const res = await this.call('scheduledTasks.setEnabled', { id, enabled });
    if (res?.task?.id) {
      this.scheduledTasks.set(res.task.id, res.task);
      this.emit('schedules');
    }
    return res;
  }

  async runScheduledTaskNow(id) {
    const res = await this.call('scheduledTasks.runNow', { id });
    if (res?.task?.id) {
      this.scheduledTasks.set(res.task.id, res.task);
      this.emit('schedules');
    }
    return res;
  }

  async uploadAttachment({ name, mimeType, data }) {
    const safeMime = String(mimeType || 'application/octet-stream').slice(0, 100);
    const kind = ['image/gif', 'image/jpeg', 'image/png', 'image/webp'].includes(safeMime.toLowerCase()) ? 'image' : 'file';
    const ticket = await this.call('attachments.createUploadUrl', {
      type: kind,
      name,
      mimeType: safeMime,
      sizeBytes: data.length,
    });
    const uploadUrl = sameOriginUrl(this.origin, ticket.relativeUrl);
    const token = await this.auth.getToken();
    const res = await this.fetchImpl(uploadUrl, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${token}`,
        'Content-Type': safeMime,
      },
      body: data,
      redirect: 'manual',
    });
    if (res.status < 200 || res.status >= 300) {
      throw new Error(`T3 attachment upload failed: HTTP ${res.status}`);
    }
    return {
      type: kind,
      id: ticket.attachmentId,
      name,
      mimeType: safeMime,
      sizeBytes: data.length,
    };
  }

  async fetchWorkspaceAsset(threadId, ref) {
    let asset;
    try {
      asset = await this.call('assets.createUrl', {
        resource: { _tag: 'workspace-file', threadId, path: ref.path },
      });
    } catch {
      return null;
    }
    const url = sameOriginUrl(this.origin, asset.relativeUrl);
    const token = await this.auth.getToken();
    const res = await this.fetchImpl(url, {
      headers: { Authorization: `Bearer ${token}` },
      redirect: 'manual',
    });
    if (res.status !== 200) return null;
    const rawMime = (res.headers.get('content-type') || '').split(';')[0].trim().toLowerCase();
    if (rawMime === 'text/html' || rawMime === 'application/xhtml+xml' || rawMime === 'image/svg+xml') {
      if (res.body && typeof res.body.cancel === 'function') res.body.cancel().catch(() => {});
      return null;
    }
    if (ref.kind === 'pdf' && rawMime && rawMime !== 'application/pdf' && rawMime !== 'application/octet-stream') {
      if (res.body && typeof res.body.cancel === 'function') res.body.cancel().catch(() => {});
      return null;
    }
    if (ref.kind === 'image' && (!rawMime.startsWith('image/') || rawMime === 'image/svg+xml')) {
      if (res.body && typeof res.body.cancel === 'function') res.body.cancel().catch(() => {});
      return null;
    }
    const contentLen = Number.parseInt(res.headers.get('content-length') || '', 10);
    if (Number.isFinite(contentLen) && contentLen > ref.maxBytes) {
      if (res.body && typeof res.body.cancel === 'function') res.body.cancel().catch(() => {});
      return null;
    }
    if (!res.body || typeof res.body.getReader !== 'function') {
      const buf = Buffer.from(await res.arrayBuffer());
      return buf.length <= ref.maxBytes ? buf : null;
    }
    const reader = res.body.getReader();
    const chunks = [];
    let total = 0;
    for (;;) {
      const { value, done } = await reader.read();
      if (done) break;
      const piece = Buffer.from(value);
      total += piece.length;
      if (total > ref.maxBytes) {
        reader.cancel().catch(() => {});
        return null;
      }
      chunks.push(piece);
    }
    return Buffer.concat(chunks);
  }

  async readWorkspaceFile(threadId, ref) {
    const thread = this.threads.get(threadId);
    const project = thread ? this.projects.get(thread.projectId) : null;
    const cwd = thread?.worktreePath || project?.workspaceRoot;
    if (ref.kind === 'pdf' || ref.kind === 'image') {
      return this.fetchWorkspaceAsset(threadId, ref);
    }
    if (cwd) {
      try {
        const res = await this.call('projects.readFile', {
          cwd,
          relativePath: ref.path,
          allowMissing: true,
        });
        if (res && res.exists !== false && res.truncated !== true && typeof res.contents === 'string') {
          return Buffer.from(res.contents, 'utf8');
        }
        if (ref.kind !== 'other') return null;
      } catch {
        if (ref.kind !== 'other') return null;
      }
    }
    if (ref.kind !== 'other') return null;
    return this.fetchWorkspaceAsset(threadId, ref);
  }

  followThreadOnce(threadId, { timeoutMs = 90_000 } = {}) {
    return new Promise((resolve, reject) => {
      let lastSpoken = '';
      let lastError = null;
      let usageLimited = null;
      let done = false;
      let subId = null;

      const finish = (err, result) => {
        if (done) return;
        done = true;
        clearTimeout(timer);
        if (subId) this.unsubscribe(subId);
        if (err) reject(err);
        else resolve(result);
      };

      const timer = setTimeout(() => finish(new Error('Router turn timed out')), timeoutMs);

      const handleItem = (item) => {
        if (!item || item.parentItemId) return;
        if (item.type === 'assistant_message' && !String(item.id || '').includes('thinking') && typeof item.text === 'string') {
          if (item.text.trim()) lastSpoken = item.text;
        } else if (item.type === 'error') {
          lastError = item.failure?.message || 'Something went wrong.';
          if (item.failure?.class === 'usage_limit') {
            usageLimited = {
              message: lastError,
              resetAt: item.failure.resetAt ? parseTimestamp(item.failure.resetAt) : null,
            };
          }
        }
      };

      subId = this.subscribe(
        'orchestration.subscribeThread',
        () => ({ threadId, acceptBoundedSnapshot: false }),
        {
          onChunk: (chunks) => {
            for (const entry of chunks) {
              if (!entry || typeof entry !== 'object') continue;
              if (entry.kind === 'snapshot' && entry.projection) {
                for (const item of entry.projection.turnItems || []) handleItem(item);
                const latestRun = (entry.projection.runs || []).slice(-1)[0];
                if (latestRun && ['completed', 'failed', 'interrupted', 'cancelled', 'rolled_back'].includes(latestRun.status)) {
                  finish(null, { text: lastSpoken, error: lastError, usageLimited, status: latestRun.status });
                  return;
                }
              } else if (entry.kind === 'event' && entry.event) {
                if (entry.event.type === 'turn-item.updated') {
                  handleItem(entry.event.payload);
                } else if (entry.event.type === 'run.updated' || entry.event.type === 'run.created') {
                  const run = entry.event.payload;
                  if (run && ['completed', 'failed', 'interrupted', 'cancelled', 'rolled_back'].includes(run.status)) {
                    finish(null, { text: lastSpoken, error: lastError, usageLimited, status: run.status });
                    return;
                  }
                }
              }
            }
          },
          onEnd: () => {
            finish(null, { text: lastSpoken, error: lastError, usageLimited, status: 'ended' });
          },
        },
      );
    });
  }
}
