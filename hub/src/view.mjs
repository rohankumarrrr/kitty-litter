import path from 'node:path';
import { IN_PART, isWorkingStatus } from './answers.mjs';
import { requestsOf, shownOn, standingCards } from './cards.mjs';
import { showingWhatHides } from './hidden.mjs';
import { extractRequestsFromReply, extractWorkspaceFiles } from './requests.mjs';
import { kittenMayReceiveFilesOnServer, lockdownTakesFiles, slugOf, threadMayReceiveFiles } from './router.mjs';
import { approvalSummary, deriveAgentStatus, firstOfItsLatestRows, lastSaidAt, parseAnswerForm, parseTimestamp, saysWhatItWouldDo, transcriptOf } from './t3.mjs';

export const REACTION_MARKS = [
  { label: '👍', value: 'thumbsUp' },
  { label: '✅', value: 'check' },
  { label: '👀', value: 'eyes' },
  { label: '❤️', value: 'heart' },
  { label: '😂', value: 'laugh' },
  { label: '🎉', value: 'celebrate' },
];

const COLOR_WORKING = '#a57cff';
const COLOR_NEEDS_YOU = '#ff5c72';
const COLOR_IDLE = '#3dd68c';
const COLOR_STALLED = '#f5a524';
const CARRY_ON_WINDOW_MS = 24 * 60 * 60 * 1000;
const NO_FILES_HERE = '… no files here';
const NO_FILES_NOW = '… no files now';
const OLDEST_STEP_MS = 60_000;

export function escapePlacePart(text) {
  if (/^[A-Za-z0-9\-_]+$/.test(text)) return text;
  return encodeURIComponent(text).replace(/[!'.()*]/g, (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`);
}

export function unescapePlacePart(text) {
  try {
    const decoded = decodeURIComponent(text);
    return decoded.length > 0 ? decoded : null;
  } catch {
    return null;
  }
}

export function placeKeyOfThread(threadId, placeKey) {
  return `t:${escapePlacePart(threadId)}@${placeKey}`;
}

export function placeKeyOfKitten(kittenId) {
  return `c:${escapePlacePart(kittenId)}`;
}

export function parsePlaceKey(rawKey) {
  const key = typeof rawKey === 'string' && rawKey.length > 0 ? rawKey : 'home';
  if (key === 'home') return { kind: 'home', key: 'home' };
  if (key === 'routines') return { kind: 'routines', kittenId: null, key: 'routines' };
  if (key === 'usage') return { kind: 'usage', key: 'usage' };
  if (key.startsWith('rt:')) {
    const kittenId = unescapePlacePart(key.slice(3));
    if (kittenId) return { kind: 'routines', kittenId, key };
  }
  if (key.startsWith('b:')) {
    const kittenId = unescapePlacePart(key.slice(2));
    if (kittenId) return { kind: 'backlog', kittenId, key };
  }
  if (key.startsWith('r:')) {
    const atIdx = key.indexOf('@');
    if (atIdx > 2) {
      const reportId = unescapePlacePart(key.slice(2, atIdx));
      const threadId = unescapePlacePart(key.slice(atIdx + 1));
      if (reportId && threadId) return { kind: 'reply', reportId, threadId, key };
    }
  }
  if (key.startsWith('t:')) {
    const atIdx = key.lastIndexOf('@');
    if (atIdx > 2) {
      const threadId = unescapePlacePart(key.slice(2, atIdx));
      const parent = key.slice(atIdx + 1);
      if (threadId && parent) return { kind: 'thread', threadId, parent, key };
    }
  }
  if (key === 'activity' || key === 'needs') return { kind: 'activity', key: 'activity' };
  if (key === 'threads') return { kind: 'threads', key: 'threads' };
  if (key === 'shades' || key === 'general' || key === 'everyone') return { kind: 'shades', key: 'shades' };
  if (key.startsWith('c:')) {
    const kittenId = unescapePlacePart(key.slice(2));
    if (kittenId) return { kind: 'kitten', kittenId, key };
  }
  return { kind: 'home', key: 'home' };
}

function catKeyFor(pose, colorHex) {
  if (!colorHex) return `${pose}/shades`;
  const clean = String(colorHex).replace(/^#/, '').toLowerCase();
  if (/^[0-9a-f]{6}$/.test(clean)) return `${pose}/${clean}`;
  return `${pose}/shades`;
}

function stripOwnerPrefix(title, kitten) {
  if (!title || !kitten) return title || '';
  const prefix = `${kitten.name}:`;
  if (title.toLowerCase().startsWith(prefix.toLowerCase())) {
    return title.slice(prefix.length).trim() || title;
  }
  return title;
}

function parseMs(value) {
  if (typeof value === 'number' && Number.isFinite(value)) return value;
  if (typeof value === 'string') {
    const parsed = Date.parse(value);
    if (!Number.isNaN(parsed)) return parsed;
  }
  return 0;
}

const dateFormats = new Map();

function dateText(ms, timeZone, options) {
  const key = `${timeZone}|${Object.entries(options).join('|')}`;
  if (!dateFormats.has(key)) dateFormats.set(key, new Intl.DateTimeFormat('en-US', { ...options, ...(timeZone ? { timeZone } : {}) }));
  return dateFormats.get(key).format(ms);
}

const MONTH_AND_DAY = { month: 'short', day: 'numeric' };
const WHOLE_DAY = { year: 'numeric', ...MONTH_AND_DAY };
const dayNumber = (ms, timeZone) => Date.parse(`${dateText(ms, timeZone, WHOLE_DAY)} UTC`) / 86_400_000;

function relativePast(ms, nowMs, timeZone) {
  const mins = Math.floor(Math.max(0, nowMs - ms) / 60_000);
  if (mins < 1) return 'just now';
  if (mins < 60) return `${mins}m ago`;
  const hours = Math.floor(mins / 60);
  if (hours < 24) return `${hours}h ago`;
  const days = Math.floor(hours / 24);
  if (days < 14) return `${days}d ago`;
  return dateText(ms, timeZone, MONTH_AND_DAY);
}

function relativeFuture(ms, nowMs, timeZone) {
  const diffSec = (ms - nowMs) / 1000;
  if (diffSec <= 0) return 'due now';
  const mins = Math.ceil(diffSec / 60);
  if (mins < 1) return 'in <1m';
  if (mins < 60) return `in ${mins}m`;
  const hours = Math.floor(mins / 60);
  const rem = mins % 60;
  if (hours < 6 && rem > 0) return `in ${hours}h ${rem}m`;
  if (hours < 24) return `in ${hours}h`;
  const days = Math.floor(hours / 24);
  if (days < 7) return `in ${days}d`;
  return dateText(ms, timeZone, MONTH_AND_DAY);
}

function formatDayHeading(ms, nowMs, timeZone) {
  const daysAgo = dayNumber(nowMs, timeZone) - dayNumber(ms, timeZone);
  if (daysAgo === 0) return 'Today';
  if (daysAgo === 1) return 'Yesterday';
  const isThisYear = dateText(ms, timeZone, { year: 'numeric' }) === dateText(nowMs, timeZone, { year: 'numeric' });
  return dateText(ms, timeZone, { weekday: 'long', ...(isThisYear ? MONTH_AND_DAY : WHOLE_DAY) });
}

function formatScheduleLabel(schedule, nowMs, timeZone) {
  if (!schedule || typeof schedule !== 'object') return null;
  if (schedule.type === 'interval' && typeof schedule.everyMs === 'number') {
    const mins = Math.max(1, Math.floor(schedule.everyMs / 60_000));
    if (mins % 1440 === 0) {
      const days = mins / 1440;
      return days === 1 ? 'Every day' : `Every ${days}d`;
    }
    if (mins % 60 === 0) {
      const hours = mins / 60;
      return hours === 1 ? 'Every hour' : `Every ${hours}h`;
    }
    return mins === 1 ? 'Every minute' : `Every ${mins}m`;
  }
  if (schedule.type === 'fixed_time') {
    const raw = schedule.timeOfDay || '';
    const parts = raw.split(':');
    let timeText = raw;
    if (parts.length === 2) {
      const h = Number.parseInt(parts[0], 10);
      const m = Number.parseInt(parts[1], 10);
      if (Number.isInteger(h) && Number.isInteger(m)) {
        const suffix = h < 12 ? 'AM' : 'PM';
        const dh = h % 12 === 0 ? 12 : h % 12;
        timeText = `${dh}:${String(m).padStart(2, '0')} ${suffix}`;
      }
    }
    const weekdays = Array.isArray(schedule.weekdays) ? [...new Set(schedule.weekdays)].sort((a, b) => a - b) : [];
    let days = 'Every day';
    if (weekdays.length > 0 && weekdays.length < 7) {
      const key = weekdays.join(',');
      if (key === '1,2,3,4,5') days = 'Every weekday';
      else if (key === '0,6') days = 'Weekends';
      else {
        const names = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
        days = weekdays.map((d) => names[d]).filter(Boolean).join(', ') || 'Every day';
      }
    }
    return timeText ? `${days} at ${timeText}` : days;
  }
  if (schedule.type === 'once') {
    const runAt = parseMs(schedule.runAt);
    if (!runAt) return 'Once';
    const time = dateText(runAt, timeZone, { hour: 'numeric', minute: '2-digit' });
    if (dayNumber(runAt, timeZone) === dayNumber(nowMs, timeZone)) return `Once at ${time}`;
    return `Once · ${dateText(runAt, timeZone, MONTH_AND_DAY)}, ${time}`;
  }
  if (schedule.type === 'webhook') return 'Webhook';
  return null;
}

function formatRunSteps(run) {
  if (!run || !run.taken) return null;
  const order = [
    ['read', 'Read 1 file', (n) => `Read ${n} files`],
    ['search', '1 search', (n) => `${n} searches`],
    ['edit', '1 edit', (n) => `${n} edits`],
    ['command', '1 command', (n) => `${n} commands`],
    ['subtask', '1 subtask', (n) => `${n} subtasks`],
    ['tool', '1 tool', (n) => `${n} tools`],
  ];
  const lines = [];
  for (const [key, one, many] of order) {
    const count = run.taken[key] || 0;
    if (count > 0) lines.push(count === 1 ? one : many(count));
  }
  return lines.length > 0 ? lines : null;
}

function formatWorkingPhrase(run, nowMs) {
  if (!run) return 'Working on it';
  const latest = run.subtasks || run.latest;
  const labels = {
    command: ['Running a command', 'Running commands'],
    edit: ['Editing a file', 'Editing files'],
    search: ['Searching', 'Searching'],
    read: ['Reading a file', 'Reading files'],
    subtask: ['Running a subtask', 'Running subtasks'],
    tool: ['Using a tool', 'Using its tools'],
  };
  const quietMs = nowMs - (run.movedAt || run.startedAt || nowMs);
  if (!run.subtasks && quietMs >= 3 * 60_000) {
    const mins = Math.floor(quietMs / 60_000);
    return `Nothing new for ${mins === 1 ? '1 minute' : `${mins} minutes`}`;
  }
  if (latest && labels[latest.kind]) {
    const phrase = latest.inARow === 1 ? labels[latest.kind][0] : labels[latest.kind][1];
    const mins = Math.floor(Math.max(0, nowMs - (latest.since || nowMs)) / 60_000);
    return mins > 0 ? `${phrase}, ${mins === 1 ? '1 minute' : `${mins} minutes`}` : phrase;
  }
  return 'Thinking';
}

function workingLine(threadId, run, projection, { t3, nowMs }) {
  if (!run || nowMs - t3.startOfRead(projection).at > OLDEST_STEP_MS) return formatWorkingPhrase(null, nowMs);
  return t3.workingLines.hold(threadId, run.id, formatWorkingPhrase(run, nowMs), nowMs);
}

function hasNewerWords(next, runs, macsLastRunID) {
  if (next?.kind !== 'reply' || !(next.text || next.failure)) return false;
  return !macsLastRunID || runs.some(({ id, exchangeID }) => id === macsLastRunID && exchangeID === next.exchangeID);
}

function whatTheMacHasFromBefore(projection, { messages, runs }, { macs, macsLastRunID }, working) {
  const ids = new Set(messages.map(({ id }) => id));
  const missing = (macs || []).filter(({ id }) => !ids.has(id));
  if (projection.isEmpty || missing.length === 0) return [];
  const first = messages.length > 0 ? firstOfItsLatestRows(projection) : null;
  const began = first ? parseTimestamp(first.startedAt || first.updatedAt) : Infinity;
  const stored = first?.type === 'assistant_message' ? lastSaidAt(first) : began;
  const repliesInTheRead = new Set(projection.turnItems.filter((item) => !item.parentItemId && item.type === 'assistant_message').map(lastSaidAt));
  const isReplaced = hasNewerWords(messages[0], runs, macsLastRunID);
  const askedBefore = new Set(missing.filter(({ kind, at }) => kind === 'ask' && at <= stored).map(({ exchangeID }) => exchangeID));
  return missing
    .filter(({ kind, exchangeID, at }) => askedBefore.has(exchangeID) || (kind === 'reply' && at <= began))
    .filter(({ kind, at, isStillGoing }) => kind === 'ask' || !(repliesInTheRead.has(at) || (isStillGoing && isReplaced)))
    .map((message) => asItIsNow(message, working))
    .filter(Boolean);
}

function asItIsNow(message, working) {
  if (!message.isStillGoing) return message;
  return message.text || working ? { ...message, isStillGoing: Boolean(working), working } : null;
}

const filesNamed = new WeakMap();

function filesNamedIn(exchange, roots) {
  const from = roots.join('\n');
  if (filesNamed.get(exchange)?.from !== from) filesNamed.set(exchange, { from, files: extractWorkspaceFiles(exchange.reply, roots, true, null) });
  return filesNamed.get(exchange).files;
}

function encodeT3Path(envId, threadId) {
  if (!envId || !threadId) return null;
  return `/${encodeURIComponent(envId)}/${encodeURIComponent(threadId)}`;
}

export function matchOwnerOfThread({ title, projectPath, repositoryKey }, kittens) {
  const normalizedPath = projectPath ? path.resolve(projectPath) : null;
  for (const k of kittens) {
    if (k.folderRepositoryKey && repositoryKey && k.folderRepositoryKey === repositoryKey) return k;
    if (normalizedPath && k.folder && path.resolve(k.folder) === normalizedPath) return k;
  }
  const cleanTitle = String(title || '');
  for (const k of kittens) {
    if (cleanTitle.toLowerCase().startsWith(`${k.name.toLowerCase()}:`)) return k;
  }
  for (const k of kittens) {
    if (k.projectRepositoryKey && repositoryKey && k.projectRepositoryKey === repositoryKey) return k;
    if (normalizedPath && k.project && path.resolve(k.project) === normalizedPath) return k;
  }
  return null;
}

function kittensOf({ state, localKittens = [] }) {
  const { kittens } = state.snapshot;
  return Array.isArray(kittens) && kittens.length > 0 ? kittens : localKittens;
}

function ownerOfShell(shell, { t3, kittens }) {
  const project = t3.projects.get(shell.projectId);
  return matchOwnerOfThread(
    { title: shell.title, projectPath: project?.workspaceRoot || null, repositoryKey: project?.repositoryIdentity?.canonicalKey || null },
    kittens,
  );
}

function isPartOfAnotherThread(shell) {
  return shell.lineage?.relationshipToParent === 'subagent' || shell.lineage?.sideChat === true;
}

function isRouterThread(shell, t3) {
  return t3.projects.get(shell.projectId)?.title === 'Shades router';
}

function whoAskedForIt(shell) {
  return { createdBy: shell.createdBy || 'user', hasYourWords: Boolean(shell.latestUserAuthoredMessageAt) };
}

function shownThreadOf(shell, t3) {
  const passed = new Set();
  let current = shell;
  while (current && isPartOfAnotherThread(current) && !passed.has(current.id)) {
    passed.add(current.id);
    current = t3.threads.get(current.lineage.parentThreadId || current.lineage.rootThreadId);
  }
  return current && !isPartOfAnotherThread(current) ? current : null;
}

function whoseThread(shown, { state, t3, localKittens }) {
  const kittens = kittensOf({ state, localKittens });
  const { localLockdownThread } = state;
  const lockedTo = shown.id === localLockdownThread?.threadID && kittens.find((k) => k.id === localLockdownThread.kittenID);
  return lockedTo || ownerOfShell(shown, { t3, kittens });
}

function isPassedByLockdown(shown, kitten, { waiting }) {
  const lockdown = waiting?.lockdown;
  return !lockdown || Boolean(shown) && (kitten?.id === lockdown.kitten || shown.id === lockdown.thread);
}

function reportsToYou(shell) {
  const { createdBy, hasYourWords } = whoAskedForIt(shell);
  return hasYourWords || createdBy !== 'agent' && !shell.id.startsWith('thread:delegated-task:');
}

async function endsWithACard(shell, t3) {
  const projection = await t3.readThreadProjection(shell.id).catch(() => null);
  if (!projection) return false;
  const reply = transcriptOf(projection).exchanges.at(-1)?.reply || '';
  const hasCard = extractRequestsFromReply(reply).some((request) => request.type !== 'idea');
  if (hasCard || t3.projections.has(shell.id)) t3.keepThreadProjection(shell.id, projection);
  return hasCard;
}

export async function pushAbout(shell, news, { state, t3, localKittens = [] }) {
  const isOver = news.kind === 'finished' || news.kind === 'failed';
  if (isRouterThread(shell, t3) || isOver && isPartOfAnotherThread(shell)) return null;
  const shown = shownThreadOf(shell, t3);
  const kitten = shown && whoseThread(shown, { state, t3, localKittens });
  if (!isPassedByLockdown(shown, kitten, state.snapshot)) return null;
  const isWithShades = shown && state.snapshot.listed?.[shown.id]?.home === 'shades';
  const push = { kitten, channelKey: isWithShades ? 'shades' : kitten ? `kitten:${kitten.id}` : null };
  if (!isOver) return { ...push, kind: news.kind, openKey: 'activity' };
  if (news.kind === 'finished' && await endsWithACard(shell, t3)) return { ...push, kind: 'decision', openKey: 'activity' };
  if (!reportsToYou(shell)) return null;
  return { ...push, kind: news.kind === 'failed' && kitten ? 'decision' : 'finished', openKey: placeKeyOfThread(shell.id, 'threads') };
}

function serverFolderOf(project) {
  const repository = project?.repositoryIdentity;
  const others = project?.trackedFolders ?? [];
  return {
    path: project?.workspaceRoot,
    repositories: [repository?.canonicalKey, repository?.origin?.canonicalKey].filter((key) => typeof key === 'string'),
    otherFolders: Array.isArray(others) ? others.map((folder) => folder?.path) : null,
  };
}

const APPROVALS = new Set(['command', 'file-read', 'file-change', 'mcp-elicitation', 'permission']);

export function liveRequest(shell, item, { state, t3, localKittens = [], nowMs = Date.now() }) {
  const pending = shell.pendingRuntimeRequest;
  const isQuestion = pending.kind === 'user_input';
  if (pending.blocking === false || !isQuestion && !(item && APPROVALS.has(pending.kind))) return null;
  const shown = shownThreadOf(shell, t3);
  if (!shown || [shell, shown].some((one) => one.archivedAt || one.deletedAt || isRouterThread(one, t3))) return null;
  const provider = shell.providerInstanceId || shell.modelSelection?.instanceId || '';
  const asked = {
    id: pending.id,
    threadID: shown.id,
    askedIn: shell.id,
    kittenID: ownerOfShell(shown, { t3, kittens: kittensOf({ state, localKittens }) })?.id || null,
    machine: 'server',
    canAnswer: Boolean(item?.isWhole) && saysWhatItWouldDo(pending.kind, item, provider),
    ...(isQuestion ? questionIn(item, shown) : {
      threadTitle: shown.title || 'Approval',
      kind: pending.kind,
      summary: approvalSummary(pending.kind, item, provider),
      createdAt: parseMs(pending.createdAt) || nowMs,
    }),
  };
  const request = { ...asked, shown: shownOn(asked) };
  return { ...request, isHandled: state.handled().hidesApproval(request) };
}

function questionIn(item, shown) {
  const questions = Array.isArray(item?.questions) ? item.questions : [];
  const form = parseAnswerForm(questions);
  return {
    threadTitle: shown.title || 'Question',
    text: form ? questions[0].question : '',
    options: form ? (questions[0].options || []).map(({ label }) => label) : [],
    moreCount: Math.max(0, questions.length - 1),
    form,
  };
}

export function buildMergedModel({ state, t3, localKittens = [], nowMs = Date.now(), wholeReads = new Map() }) {
  const snap = state.snapshot;
  const kittens = kittensOf({ state, localKittens });
  const kittenById = new Map(kittens.map((k) => [k.id, k]));

  const listed = new Map();
  for (const [id, entry] of Object.entries(snap.listed || {})) {
    if (!entry) continue;
    listed.set(id, { ...entry, id, machine: entry.machine || 'mac' });
  }

  const threads = new Map();
  for (const [id, thread] of Object.entries(snap.threads || {})) {
    if (!thread) continue;
    threads.set(id, {
      ...thread,
      id,
      machine: thread.machine || listed.get(id)?.machine || 'mac',
      messages: Array.isArray(thread.messages) ? thread.messages : [],
    });
  }

  for (const [topicId, startedThreadId] of state.localStartedTopics.entries()) {
    if (!threads.has(startedThreadId) && state.localStartingThreads.has(topicId)) {
      const starting = state.localStartingThreads.get(topicId);
      threads.set(startedThreadId, { ...starting, id: startedThreadId, isStarting: false });
    }
  }
  for (const [topicId, starting] of state.localStartingThreads.entries()) {
    if (!state.localStartedTopics.has(topicId)) {
      threads.set(topicId, starting);
    }
  }

  const liveServerApprovals = [];
  const liveServerQuestions = [];
  const askedIn = new Set();
  const askingThreads = new Map();
  const handled = state.handled();

  for (const shell of t3.threads.values()) {
    const pending = shell?.pendingRuntimeRequest;
    if (!pending) continue;
    askedIn.add(pending.id);
    const request = liveRequest(shell, t3.pendingRequestDetails.get(pending.id) || null, { state, t3, localKittens, nowMs });
    if (request) (pending.kind === 'user_input' ? liveServerQuestions : liveServerApprovals).push(request);
  }

  for (const shell of t3.threads.values()) {
    if (!shell || shell.archivedAt || shell.deletedAt) continue;
    if (isPartOfAnotherThread(shell) || isRouterThread(shell, t3)) continue;
    const project = t3.projects.get(shell.projectId) || null;
    const repoKey = project?.repositoryIdentity?.canonicalKey || null;
    const owner = ownerOfShell(shell, { t3, kittens });
    const status = deriveAgentStatus(shell);
    const updatedAt = parseMs(shell.updatedAt) || nowMs;
    const latestRunEndedAt = parseMs(shell.latestRunCompletedAt) || null;
    const isWorking = status === 'starting' || status === 'running';
    const hasPendingBg = Array.isArray(shell.pendingBackgroundTasks) && shell.pendingBackgroundTasks.some((b) => b?.awaited);
    const latestPr = Array.isArray(shell.pullRequests) && shell.pullRequests.length > 0
      ? shell.pullRequests[shell.pullRequests.length - 1]
      : null;

    const listedEntry = {
      id: shell.id,
      title: shell.title || 'New thread',
      projectTitle: project?.title || null,
      projectPath: project?.workspaceRoot || null,
      worktreePath: shell.worktreePath || null,
      repositoryKey: repoKey,
      serverFolder: serverFolderOf(project),
      status,
      isWorking: isWorking || hasPendingBg,
      turnEnded: status === 'completed' && hasPendingBg,
      machine: 'server',
      updatedAt,
      lastRunID: shell.latestRunId || shell.activeRunId || null,
      activeRunID: shell.activeRunId || null,
      lastRunEndedAt: latestRunEndedAt,
      ...whoAskedForIt(shell),
      parentThreadId: shell.lineage?.parentThreadId || null,
      ownerId: owner ? owner.id : null,
      home: owner ? `c:${owner.id}` : 'threads',
      model: shell.modelSelection?.model || '',
      provider: shell.providerInstanceId || shell.modelSelection?.instanceId || '',
      stoppedByUsageLimit: shell.lastErrorClass === 'usage_limit',
      pullRequest: latestPr
        ? {
            number: latestPr.number,
            state: latestPr.snapshot?.state,
            checks: latestPr.snapshot?.checksState,
            review: latestPr.snapshot?.reviewDecision,
            watched: Boolean(latestPr.watch),
          }
        : null,
    };
    listed.set(shell.id, listedEntry);

    const projection = t3.projections.get(shell.id);
    const cardProjection = t3.cardProjections?.get(shell.id) ?? projection;
    const wholeRead = wholeReads.get(shell.id);
    const cardStart = cardProjection ? t3.startOfRead(cardProjection) : null;
    const lastRead = wholeRead || cardProjection;
    const asking = lastRead ? requestsOf(shell.id, lastRead) : null;
    const isWhole = Boolean(wholeRead) || Boolean(cardStart?.isWhole);
    const lacks = (run) => Boolean(run) && !asking.knows(run);
    const isAtWork = Boolean(shell.activeRunId) || Boolean(shell.pendingRuntimeRequest) || isWorkingStatus(shell.status);
    const macsListed = snap.listed?.[shell.id];
    const macsLastRun = macsListed?.lastRunID;
    const macsActiveRun = macsListed?.activeRunID;
    const isStillAsListed = ['latestRunId', 'activeRunId'].every((run) => cardStart?.shell?.[run] === shell[run]);
    const isBehind = !wholeRead && Boolean(asking) && (lacks(listedEntry.lastRunID) || lacks(listedEntry.activeRunID) || isWhole && (lacks(macsLastRun) || lacks(macsActiveRun)));
    askingThreads.set(shell.id, {
      id: shell.id,
      title: shell.title,
      ownerId: owner?.id || null,
      isWorking: isWorking || isAtWork,
      isAtWork,
      updatedAt,
      asking,
      isWhole,
      isBehind,
      isUpToDate: Boolean(asking?.isUpToDateWith(shell, macsListed)),
      isWholeNow: Boolean(wholeRead) || (Boolean(cardStart?.isInOneRead) || Boolean(cardStart?.isSpoiltWhole)) && isStillAsListed,
    });
    if (projection) {
      const parsed = transcriptOf(projection);
      const msgs = [];
      for (const ex of parsed.exchanges) {
        if (ex.ask || (ex.files && ex.files.length > 0)) {
          msgs.push({
            id: `${ex.id}:ask`,
            exchangeID: ex.id,
            kind: 'ask',
            speaker: ex.asker === 'you' ? 'you' : (owner ? `kitten:${owner.id}` : 'agent'),
            text: ex.ask,
            at: ex.askedAt || updatedAt,
            files: ex.files || [],
            workspaceFiles: [],
          });
        }
        if (ex.reply || ex.failure || (isWorking && ex === parsed.exchanges[parsed.exchanges.length - 1])) {
          const isLastWorking = isWorking && ex === parsed.exchanges[parsed.exchanges.length - 1] && !ex.reply && !ex.failure;
          const run = parsed.runs.find((r) => r.exchangeID === ex.id) || (isLastWorking ? parsed.runs.find((r) => !r.endedAt) : null);
          const ownRoots = [shell.worktreePath, project?.workspaceRoot].filter(Boolean);
          const threadRoots = ownRoots.length > 0 ? ownRoots : [owner?.folder, owner?.project].filter(Boolean);
          const allRefs = ex.reply ? filesNamedIn(ex, threadRoots) : [];
          msgs.push({
            id: `${ex.id}:reply`,
            exchangeID: ex.id,
            kind: 'reply',
            speaker: owner ? `kitten:${owner.id}` : 'agent',
            text: ex.reply,
            failure: ex.failure,
            at: ex.repliedAt || updatedAt,
            isStillGoing: isLastWorking,
            working: isLastWorking ? workingLine(shell.id, run, projection, { t3, nowMs }) : null,
            steps: formatRunSteps(run),
            earlierNotes: ex.earlierNotes || 0,
            files: [],
            workspaceFiles: allRefs.slice(0, 32),
            allWorkspaceFiles: allRefs,
          });
        }
      }

      const working = isWorking && msgs.length === 0 ? workingLine(shell.id, parsed.runs.find((run) => !run.endedAt), projection, { t3, nowMs }) : null;
      const macsMessages = { macs: snap.threads?.[shell.id]?.messages, macsLastRunID: snap.listed?.[shell.id]?.lastRunID };
      const messages = [...whatTheMacHasFromBefore(projection, { messages: msgs, runs: parsed.runs }, macsMessages, working), ...msgs];
      threads.set(shell.id, {
        id: shell.id,
        title: shell.title || 'New thread',
        home: owner ? `c:${owner.id}` : 'threads',
        ownerId: owner?.id || null,
        machine: 'server',
        hasYou: messages.some((m) => m.speaker === 'you'),
        messages,
        updatedAt,
        runs: parsed.runs,
      });
    } else if (!threads.has(shell.id)) {
      threads.set(shell.id, {
        id: shell.id,
        title: shell.title || 'New thread',
        home: owner ? `c:${owner.id}` : 'threads',
        ownerId: owner?.id || null,
        machine: 'server',
        hasYou: shell.createdBy === 'user',
        messages: [],
        updatedAt,
        runs: [],
      });
    } else {
      const existing = threads.get(shell.id);
      threads.set(shell.id, { ...existing, machine: 'server', updatedAt });
    }
  }

  const unreadSet = new Set(snap.unreadThreads || []);
  for (const id of state.localReadThreads) unreadSet.delete(id);
  for (const id of state.localUnreadFrom.keys()) unreadSet.add(id);

  const serverSchedules = [];
  for (const task of t3.scheduledTasks.values()) {
    const project = t3.projects.get(task.projectId) || null;
    serverSchedules.push({
      id: task.id,
      title: task.title || 'Routine',
      projectID: task.projectId,
      projectPath: project?.workspaceRoot || null,
      repositoryKey: project?.repositoryIdentity?.canonicalKey || null,
      enabled: task.enabled !== false,
      schedule: task.schedule || { type: 'other' },
      threadID: task.threadId || null,
      nextRunAt: parseMs(task.nextRunAt) || null,
      lastRunAt: parseMs(task.lastRunAt) || null,
      lastRunStatus: task.lastRunStatus || 'never',
      lastRunError: task.lastRunError || null,
      blockedByPolicy: task.blockedByPolicy || null,
      machine: 'server',
    });
  }

  const macSchedules = (snap.schedules || [])
    .filter((s) => s && (s.machine || 'mac') === 'mac')
    .map((s) => ({ ...s, machine: 'mac' }));

  const schedules = [...serverSchedules, ...macSchedules];

  const stillPending = (request) => (request.machine === 'server' && t3.threads.size > 0
    ? askedIn.has(request.id)
    : true) && !handled.hidesApproval(request);

  const seenApprovalIds = new Set(liveServerApprovals.map((a) => a.id));
  const fallbackApprovals = (snap.waiting?.approvals || [])
    .filter((a) => a && !seenApprovalIds.has(a.id) && stillPending(a))
    .map((a) => (a.machine === 'server' ? { ...a, canAnswer: false } : a));
  const approvals = [
    ...liveServerApprovals.filter((a) => !a.isHandled),
    ...fallbackApprovals,
  ];

  const seenQuestionIds = new Set(liveServerQuestions.map((q) => q.id));
  const fallbackQuestions = (snap.waiting?.questions || [])
    .filter((q) => q && !seenQuestionIds.has(q.id) && stillPending(q))
    .map((q) => (q.machine === 'server' ? { ...q, canAnswer: false } : q));
  const questions = [
    ...liveServerQuestions.filter((q) => !q.isHandled),
    ...fallbackQuestions,
  ];

  const { reports, ideas } = standingCards({ snapshot: snap, handled, threads: askingThreads });

  const mergedRoutes = [...(snap.shadesRoutes || []), ...state.localRoutes];

  return {
    kittens,
    kittenById,
    listed,
    threads,
    schedules,
    approvals,
    questions,
    reports,
    ideas,
    shadesRoutes: mergedRoutes,
    unreadSet,
    snap,
    t3,
    state,
    nowMs,
  };
}

function buildRoutineGroups(model) {
  const { kittens, listed, schedules, nowMs } = model;
  const grouped = new Map();

  for (const task of schedules) {
    const thread = task.threadID ? listed.get(task.threadID) : null;
    const owner = (thread?.ownerId ? model.kittenById.get(thread.ownerId) : null)
      || matchOwnerOfThread({ title: task.title, projectPath: task.projectPath, repositoryKey: task.repositoryKey }, kittens);
    if (!owner || owner.planned) continue;

    let stateText;
    let detail;
    if (task.machine === 'mac') {
      stateText = 'offline';
      detail = 'Paused · Mac asleep · Mac';
    } else {
      const machineLabel = 'server';
      const lastRan = thread?.lastRunEndedAt || task.lastRunAt;
      const scheduleText = formatScheduleLabel(task.schedule, nowMs, model.snap.timeZone);
      const threadRunning = thread && thread.isWorking && thread.status !== 'waitingForApproval' && thread.status !== 'waitingForAnswer';
      const taskRunning = !thread && task.lastRunStatus === 'running';
      if (threadRunning || taskRunning) {
        stateText = 'running';
        detail = `Running now · ${machineLabel}`;
      } else if (!task.enabled) {
        const failed = thread?.status === 'failed' || (!thread && task.lastRunStatus === 'failed');
        const parts = ['Paused'];
        if (failed && lastRan) parts.push(`last run failed ${relativePast(lastRan, nowMs, model.snap.timeZone)}`);
        else if (lastRan) parts.push(`last ran ${relativePast(lastRan, nowMs, model.snap.timeZone)}`);
        else if (scheduleText) parts.push(scheduleText);
        else parts.push('never ran');
        parts.push(machineLabel);
        stateText = 'paused';
        detail = parts.join(' · ');
      } else if (task.blockedByPolicy) {
        stateText = 'warning';
        detail = `Blocked: ${task.blockedByPolicy} · ${machineLabel}`;
      } else if (thread && (thread.status === 'waitingForApproval' || thread.status === 'waitingForAnswer')) {
        stateText = 'warning';
        detail = `Needs you · ${machineLabel}`;
      } else if (thread?.status === 'failed') {
        const reason = thread.stoppedByUsageLimit ? 'Stopped by Claude limit' : 'Last run failed';
        detail = [reason, lastRan ? relativePast(lastRan, nowMs, model.snap.timeZone) : null, machineLabel].filter(Boolean).join(' · ');
        stateText = 'warning';
      } else if (thread?.status === 'interrupted') {
        detail = ['Last run stopped', lastRan ? relativePast(lastRan, nowMs, model.snap.timeZone) : null, machineLabel].filter(Boolean).join(' · ');
        stateText = 'warning';
      } else if (task.lastRunStatus === 'failed' || task.lastRunError) {
        detail = ['Last run failed', lastRan ? relativePast(lastRan, nowMs, model.snap.timeZone) : null, machineLabel].filter(Boolean).join(' · ');
        stateText = 'warning';
      } else {
        const parts = [];
        if (scheduleText) parts.push(scheduleText);
        if (task.nextRunAt) parts.push(`next ${relativeFuture(task.nextRunAt, nowMs, model.snap.timeZone)}`);
        else if (lastRan) parts.push(`last ran ${relativePast(lastRan, nowMs, model.snap.timeZone)}`);
        parts.push(machineLabel);
        stateText = 'scheduled';
        detail = parts.join(' · ');
      }
    }

    const entryId = `${task.machine}:${task.id || task.title}`;
    const entry = {
      id: entryId,
      routineId: task.id,
      machine: task.machine,
      enabled: task.enabled,
      title: stripOwnerPrefix(task.title, owner),
      state: stateText,
      detail,
      threadID: task.threadID || null,
      owner,
    };
    if (!grouped.has(owner.id)) grouped.set(owner.id, []);
    grouped.get(owner.id).push(entry);
  }

  const groups = [];
  for (const kitten of kittens) {
    const items = grouped.get(kitten.id);
    if (!items || items.length === 0) continue;
    items.sort((a, b) => a.title.localeCompare(b.title, undefined, { sensitivity: 'base' }) || a.id.localeCompare(b.id));
    groups.push({ id: kitten.id, kitten, title: kitten.name, entries: items });
  }
  return groups;
}

function summarizeRoutines(groups) {
  const all = groups.flatMap((g) => g.entries);
  const running = all.filter((e) => e.state === 'running').length;
  const warnings = all.filter((e) => e.state === 'warning').length;
  const paused = all.filter((e) => e.state === 'paused' || e.state === 'offline').length;
  const parts = [all.length === 1 ? '1 routine' : `${all.length} routines`];
  if (running > 0) parts.push(`${running} running`);
  if (warnings > 0) parts.push(warnings === 1 ? '1 warning' : `${warnings} warnings`);
  if (paused > 0) parts.push(`${paused} paused`);
  return parts.join(' · ');
}

function routineRowsFromGroups(groups, includeGroupHeaders, model) {
  if (groups.length === 0) {
    return [
      { kind: 'note', text: 'Ask a kitten to set up a scheduled task and it will appear here.' },
      { kind: 'note', text: "System timers such as cron, systemd timers, and git sync aren't T3 tasks and don't appear here. Pausing and resuming an interval routine can shift its next run until it re-aims itself." },
    ];
  }
  const rows = [];
  for (const group of groups) {
    if (includeGroupHeaders) {
      const countLabel = group.entries.length === 1 ? '1 routine' : `${group.entries.length} routines`;
      rows.push({ kind: 'section', title: `${group.title} · ${countLabel}` });
    }
    for (const entry of group.entries) {
      const openKey = entry.threadID && model.threads.has(entry.threadID)
        ? placeKeyOfThread(entry.threadID, placeKeyOfKitten(group.kitten.id))
        : null;
      const row = {
        kind: 'routine',
        id: entry.id,
        title: entry.title,
        detail: entry.detail,
        text: entry.state,
      };
      if (entry.state === 'running') row.working = entry.detail;
      if (openKey) row.open = openKey;
      if (entry.state === 'warning') row.stalled = true;
      rows.push(row);
    }
  }
  rows.push({ kind: 'note', text: "System timers such as cron, systemd timers, and git sync aren't T3 tasks and don't appear here. Pausing and resuming an interval routine can shift its next run until it re-aims itself." });
  return rows;
}

function canStopThread(threadId, model) {
  const entry = model.listed.get(threadId);
  if (!entry || entry.machine !== 'server') return false;
  return entry.status === 'starting' || entry.status === 'running';
}

export function canCarryOnThread(threadId, model) {
  const entry = model.listed.get(threadId);
  if (!entry || entry.machine !== 'server') return false;
  if (entry.isWorking) return false;
  if (entry.status !== 'failed' && entry.status !== 'interrupted') return false;
  if (entry.stoppedByUsageLimit) return false;
  const runKey = `${threadId}:${entry.lastRunID || 'latest'}`;
  if (model.state?.localCarriedOnRuns?.has(runKey)) return false;
  return (model.nowMs - entry.updatedAt) < CARRY_ON_WINDOW_MS;
}

function isUserStopped(threadId, model) {
  const entry = model.listed.get(threadId);
  if (!entry) return false;
  const runId = entry.lastRunID || '';
  if (model.state.localUserStopped.get(threadId) === runId) return true;
  if (model.snap.userStopped && model.snap.userStopped[threadId] === runId) return true;
  return false;
}

function t3LinkForThread(threadId, model) {
  const entry = model.listed.get(threadId);
  if (!entry) return null;
  const envId = entry.machine === 'server' ? model.t3.environmentId : model.snap.macEnvironmentId;
  return encodeT3Path(envId, threadId);
}

function buildMessageRow(msg, thread, model) {
  const isYou = msg.speaker === 'you';
  const owner = thread.ownerId ? model.kittenById.get(thread.ownerId) : null;
  const name = isYou ? 'You' : (msg.speaker === 'cat' ? 'Shades' : (owner?.name || 'Agent'));
  const cat = isYou ? null : catKeyFor(msg.isStillGoing ? 'work' : 'sit', owner?.color);
  const row = {
    kind: 'message',
    id: msg.id,
    name,
    at: Math.round(msg.at || thread.updatedAt || model.nowMs),
  };
  if (msg.text != null) row.text = msg.text;
  if (isYou) row.mine = true;
  if (cat) row.cat = cat;
  if (msg.earlierNotes > 0) row.detail = msg.earlierNotes === 1 ? '1 earlier note' : `${msg.earlierNotes} earlier notes`;
  if (msg.isStillGoing || msg.isSending) row.faded = true;
  if (msg.isSending) row.sending = true;
  if (msg.working) row.working = msg.working;
  if (Array.isArray(msg.steps) && msg.steps.length > 0) row.steps = msg.steps;
  if (msg.failure) row.failure = msg.failure;
  if (msg.retryable) row.retry = true;
  if (Array.isArray(msg.files) && msg.files.length > 0) {
    row.files = msg.files.map((f) => ({
      name: f.name,
      ...(f.picture ? { picture: f.picture } : {}),
      ...(f.web ? { web: f.web } : {}),
      ...(f.failed ? { failed: true } : {}),
    }));
  }
  if (msg.kind === 'reply' && Array.isArray(msg.workspaceFiles) && msg.workspaceFiles.length > 0 && owner) {
    row.workspaceFiles = msg.workspaceFiles.map((f) => ({
      thread: thread.id,
      path: f.path,
      name: f.name,
      kind: f.label || f.kind,
      ...(f.folder ? { folder: f.folder } : {}),
      mime: f.mediaType || f.mime || 'application/octet-stream',
    }));
  }
  return row;
}

function buildCardRow(kind, item, model, extra = {}) {
  const kitten = item.kittenID ? model.kittenById.get(item.kittenID) : null;
  const title = kitten
    ? `${kitten.name} · ${stripOwnerPrefix(item.threadTitle || item.title || '', kitten)}`
    : (item.threadTitle || item.title || 'Shades');
  const row = {
    kind,
    id: item.id,
    shown: shownOn(item),
    title,
    name: kitten?.name || 'Someone else',
    text: item.text || item.summary || (kind === 'question' ? UNREADABLE_QUESTION : ''),
    cat: catKeyFor('alert', kitten?.color),
    ...extra,
  };
  if (item.at || item.createdAt) row.at = Math.round(item.at || item.createdAt);
  if (item.threadID && model.threads.has(item.threadID)) {
    row.thread = placeKeyOfThread(item.threadID, 'activity');
  }
  const link = item.threadID ? t3LinkForThread(item.threadID, model) : null;
  if (link) row.t3 = link;
  const whole = kind === 'report' ? row : withNothingHidden(row);
  return waitsForMac(item) ? waitingForMac(whole) : whole;
}

function withNothingHidden(row) {
  const said = (one, ...keys) => Object.fromEntries(keys.filter((key) => typeof one[key] === 'string').map((key) => [key, showingWhatHides(one[key])]));
  const each = (choices) => choices.map((choice) => ({ ...choice, ...said(choice, 'label', 'does') }));
  return {
    ...row,
    ...said(row, 'title', 'detail', 'text', 'answer'),
    ...(row.choices ? { choices: each(row.choices) } : {}),
    ...(row.parts ? { parts: row.parts.map((part) => ({ ...part, ...said(part, 'text'), choices: each(part.choices) })) } : {}),
  };
}

function waitsForMac(item) {
  return item.machine !== 'server' || item.canAnswer === false;
}

const UNREADABLE_QUESTION = "They asked something I couldn't read.";
const OPEN_THE_PAGE_AGAIN = 'Close this page and open it again to answer.';
const UPDATE_THE_MAC = 'Update The Kitty Litter on your Mac to answer here.';

function withoutAnswers(row, footer) {
  switch (row.kind) {
    case 'approval':
    case 'ask':
    case 'change': {
      const couldAnswer = row.choices.some(({ value }) => value !== 'reply' && value !== 'ignore');
      return { ...row, choices: row.choices.filter(({ value }) => value === 'reply'), footer: couldAnswer ? footer : row.footer };
    }
    case 'choose':
      return { ...row, kind: 'report', choices: [], footer };
    case 'idea':
      return row.sending ? row : { ...row, kind: 'report', footer };
    case 'question':
      return row.parts?.length ? { ...row, parts: [], footer } : row;
    case 'report':
      return row.done ? { ...row, done: undefined, footer } : row;
    default:
      return row;
  }
}

function waitingForMac(row) {
  const footer = "Your Mac's asleep. You can answer this once it's awake.";
  switch (row.kind) {
    case 'approval':
    case 'ask':
      return { ...row, choices: row.choices.filter((choice) => choice.value === 'ignore'), footer };
    case 'question':
      return { ...row, parts: [], footer };
    case 'choose':
      return { ...row, kind: 'report', choices: [], open: undefined, footer };
    default:
      return row;
  }
}

function buildActivityRows(model) {
  const rows = [];
  const waitingRows = [];

  for (const req of model.approvals) {
    const choices = [
      { label: 'Deny', value: 'decline' },
      { label: 'Allow', value: 'accept' },
      ...(req.kind !== 'permission' && req.kind !== 'mcp-elicitation'
        ? [{ label: 'Allow for this session', value: 'acceptForSession' }]
        : []),
      { label: 'Ignore', value: 'ignore' },
    ];
    waitingRows.push(buildCardRow('approval', req, model, {
      choices,
      footer: 'Ignore leaves it waiting in T3.',
    }));
  }

  for (const q of model.questions) {
    const parts = (q.form?.parts || []).map((p) => ({
      text: p.text,
      choices: p.options.map((label, idx) => ({ label, value: p.values[idx] ?? label })),
      words: Boolean(p.takesOwnWords),
      several: Boolean(p.picksSeveral),
    }));
    waitingRows.push(buildCardRow('question', q, model, {
      parts,
      ...(q.form ? {} : { footer: "This one's answered in T3." }),
    }));
  }

  const decisionReports = model.reports.filter((r) => r.kind === 'decision');
  for (const entry of decisionReports) {
    if (entry.choice) {
      waitingRows.push(buildCardRow('choose', { ...entry, threadTitle: entry.choice.choose }, model, {
        title: entry.choice.choose,
        text: entry.choice.why,
        ...(entry.choice.review ? { answer: entry.choice.review } : {}),
        open: `r:${escapePlacePart(entry.id)}@${escapePlacePart(entry.threadID)}`,
        choices: entry.choice.options.map((opt, idx) => ({
          label: opt.label,
          value: String(idx),
          does: opt.does,
        })),
      }));
    } else if (entry.change) {
      waitingRows.push(buildCardRow('change', entry, model, {
        ...(entry.change.review ? { answer: entry.change.review } : {}),
        footer: 'Settings changes can only be allowed on your Mac.',
        choices: [{ label: 'Ignore', value: 'ignore' }],
      }));
    } else if (entry.ask) {
      const choices = [
        { label: 'Deny', value: 'decline' },
        { label: 'Allow', value: 'accept' },
        { label: 'Ignore', value: 'ignore' },
      ];
      waitingRows.push(buildCardRow('ask', entry, model, {
        ...(entry.ask.review ? { answer: entry.ask.review } : {}),
        ...(entry.ask.readFromWords ? { open: `r:${escapePlacePart(entry.id)}@${escapePlacePart(entry.threadID)}` } : {}),
        choices,
      }));
    } else {
      waitingRows.push(buildCardRow('report', entry, model, {
        ...(entry.answer ? { answer: entry.answer } : {}),
        done: true,
        open: `r:${escapePlacePart(entry.id)}@${escapePlacePart(entry.threadID)}`,
        choices: [{ label: 'Reply', value: 'reply' }],
      }));
    }
  }

  rows.push({ kind: 'section', title: 'Waiting on you' });
  if (waitingRows.length === 0) {
    rows.push({ kind: 'note', text: 'Nothing needs you.' });
  } else {
    rows.push(...waitingRows);
  }

  const shipped = model.reports.filter((r) => r.kind === 'shipped');
  if (shipped.length > 0) {
    rows.push({ kind: 'section', title: 'Shipped', clear: 'shipped' });
    for (const entry of shipped) {
      rows.push(buildCardRow('report', entry, model, {
        ...(entry.answer ? { answer: entry.answer } : {}),
        open: `r:${escapePlacePart(entry.id)}@${escapePlacePart(entry.threadID)}`,
        choices: [{ label: 'Ask', value: 'reply' }],
      }));
    }
  }

  const notes = model.reports.filter((r) => r.kind === 'note');
  if (notes.length > 0) {
    rows.push({ kind: 'section', title: 'Also', clear: 'note' });
    for (const entry of notes) {
      rows.push(buildCardRow('report', entry, model, {
        ...(entry.answer ? { answer: entry.answer } : {}),
        open: `r:${escapePlacePart(entry.id)}@${escapePlacePart(entry.threadID)}`,
        choices: [{ label: 'Ask', value: 'reply' }],
      }));
    }
  }

  const activeThreads = [...model.listed.values()].filter((t) => t.isWorking || canCarryOnThread(t.id, model));
  if (activeThreads.length > 0) {
    const eligibleCarryOn = activeThreads.filter((t) => canCarryOnThread(t.id, model));
    const section = { kind: 'section', title: 'In progress' };
    if (eligibleCarryOn.length >= 2) section.carryOnAll = eligibleCarryOn.length;
    rows.push(section);
    for (const t of activeThreads.sort((a, b) => b.updatedAt - a.updatedAt)) {
      const stopped = isUserStopped(t.id, model);
      const stop = canStopThread(t.id, model) ? t.id : null;
      const carryOn = !stop && canCarryOnThread(t.id, model) ? t.id : null;
      const dotColor = t.machine === 'mac'
        ? 'offline'
        : stopped
          ? null
          : t.status === 'waitingForApproval' || t.status === 'waitingForAnswer'
            ? COLOR_NEEDS_YOU
            : t.isWorking
              ? COLOR_WORKING
              : COLOR_STALLED;
      const row = {
        kind: 'issue',
        id: `issue:${t.id}`,
        title: t.title,
        detail: `${relativePast(t.updatedAt, model.nowMs, model.snap.timeZone)} · ${t.machine === 'mac' ? 'Paused · Mac asleep' : t.status}`,
      };
      if (stopped) row.text = 'Stopped';
      else if (t.machine === 'mac') row.text = 'Paused · Mac asleep';
      else if (t.isWorking) row.text = 'Working on it';
      if (dotColor) row.dot = dotColor;
      if (model.threads.has(t.id)) row.open = placeKeyOfThread(t.id, 'activity');
      if (stop) row.stop = stop;
      if (carryOn) row.carryOn = carryOn;
      const link = t3LinkForThread(t.id, model);
      if (link) row.t3 = link;
      rows.push(row);
    }
  }

  if (model.ideas.length > 0) {
    rows.push({ kind: 'section', title: 'Ideas' });
    for (const entry of model.ideas) {
      const kitten = entry.kittenID ? model.kittenById.get(entry.kittenID) : null;
      const cleanTitle = stripOwnerPrefix(entry.threadTitle || '', kitten);
      const isOnMac = waitsForMac(entry);
      const detail = [kitten?.name, entry.idea.size, cleanTitle, isOnMac && 'Paused · Mac asleep'].filter(Boolean).join(' · ');
      const row = {
        kind: 'idea',
        id: entry.id,
        shown: shownOn(entry),
        title: entry.idea.idea,
        name: kitten?.name || 'Shades',
        detail,
        text: entry.idea.why,
        cat: catKeyFor('sit', kitten?.color),
        at: Math.round(entry.at || model.nowMs),
        group: kitten?.id || 'shades',
        ...(isOnMac ? { sending: true } : {}),
      };
      if (entry.idea.review) row.answer = entry.idea.review;
      if (entry.threadID && model.threads.has(entry.threadID)) {
        row.thread = placeKeyOfThread(entry.threadID, 'activity');
      }
      const link = entry.threadID ? t3LinkForThread(entry.threadID, model) : null;
      if (link) row.t3 = link;
      rows.push(withNothingHidden(row));
    }
  }

  return rows;
}

function buildShadesRows(model) {
  const routes = [...model.shadesRoutes].sort((a, b) => (a.at || 0) - (b.at || 0));
  if (routes.length === 0) {
    return [{ kind: 'note', text: 'Ask Shades anything — it answers quickly or routes to the right kitten.' }];
  }
  const rows = [];
  let lastDay = '';
  for (const route of routes) {
    const day = formatDayHeading(route.at || model.nowMs, model.nowMs, model.snap.timeZone);
    if (day !== lastDay) {
      rows.push({ kind: 'day', text: day });
      lastDay = day;
    }
    const askRow = {
      kind: 'message',
      id: `route-ask:${route.id}:ask`,
      name: 'You',
      text: route.asked,
      mine: true,
      at: Math.round(route.at || model.nowMs),
    };
    if (route.kind === 'routing') {
      askRow.sending = true;
      askRow.faded = true;
    } else if (route.kind === 'failed') {
      askRow.failure = route.note || 'Hm, nothing came back. Try again?';
      if (!route.hasFiles) askRow.retry = true;
    }
    rows.push(askRow);

    if (route.kind === 'routing') {
      rows.push({
        kind: 'message',
        id: `route-state:${route.id}:reply`,
        name: 'Shades',
        cat: 'work/shades',
        faded: true,
        working: 'Routing…',
        at: Math.round(route.updatedAt || route.at || model.nowMs),
      });
    } else if (route.kind === 'answered') {
      rows.push({
        kind: 'message',
        id: `route-reply:${route.id}:reply`,
        name: 'Shades',
        text: route.answer || '',
        cat: 'sit/shades',
        at: Math.round(route.updatedAt || route.at || model.nowMs),
      });
    } else if (route.kind !== 'failed') {
      const kitten = route.kittenID ? model.kittenById.get(route.kittenID) : null;
      const kittenName = route.kittenName || kitten?.name;
      const actionLabels = {
        kitten: kittenName ? `Routed to ${kittenName}` : 'Routed to a kitten',
        directMention: kittenName ? `Sent to ${kittenName}` : 'Sent to a kitten',
        session: kittenName ? `Forwarded to ${kittenName}` : 'Forwarded to thread',
        busySession: kittenName ? `Forwarded to ${kittenName}` : 'Forwarded to thread',
        correction: kittenName ? `Correction to ${kittenName}` : 'Sent correction',
        handoff: 'Started work',
        lockdown: kittenName ? `Locked to ${kittenName}` : 'Sent in lockdown',
      };
      const homeKey = kitten ? placeKeyOfKitten(kitten.id) : 'threads';
      const openKey = route.threadID && model.threads.has(route.threadID)
        ? placeKeyOfThread(route.threadID, homeKey)
        : null;
      const card = {
        kind: 'routed',
        id: `route-card:${route.id}`,
        name: actionLabels[route.kind] || 'Routed',
        title: route.threadTitle || route.asked,
        cat: catKeyFor('sit', kitten?.color),
        at: Math.round(route.updatedAt || route.at || model.nowMs),
      };
      const detail = [route.fileLeftOut ? 'Your file was left out.' : null, route.note].filter(Boolean).join(' ');
      if (detail) card.detail = detail;
      if (openKey) card.open = openKey;
      rows.push(card);
    }
  }
  return rows;
}

function buildKittenChannelRows(kitten, model) {
  const channelKey = placeKeyOfKitten(kitten.id);
  const owned = [...model.threads.values()]
    .filter((t) => t.ownerId === kitten.id || t.home === channelKey)
    .sort((a, b) => (a.updatedAt || 0) - (b.updatedAt || 0));

  if (owned.length === 0) {
    return [{ kind: 'note', text: `You and ${kitten.name} haven't started a thread yet.` }];
  }

  const rows = [];
  let lastDay = '';
  for (const thread of owned) {
    const msgs = thread.messages || [];
    const parentMsg = msgs[0] || {
      id: `${thread.id}:parent`,
      speaker: 'you',
      text: thread.title,
      at: thread.updatedAt,
    };
    const day = formatDayHeading(parentMsg.at || thread.updatedAt || model.nowMs, model.nowMs, model.snap.timeZone);
    if (day !== lastDay) {
      rows.push({ kind: 'day', text: day });
      lastDay = day;
    }
    const row = buildMessageRow(parentMsg, thread, model);
    row.kind = 'parent';
    row.open = placeKeyOfThread(thread.id, channelKey);
    const repliesCount = Math.max(0, msgs.length - 1);
    if (repliesCount > 0) {
      row.replies = repliesCount;
      const last = msgs[msgs.length - 1];
      if (last?.at) row.lastReply = `Last reply ${relativePast(last.at, model.nowMs, model.snap.timeZone)}`;
    }
    const entry = model.listed.get(thread.id);
    if (entry?.isWorking && entry.machine === 'server') {
      row.working = 'Working on it';
    }
    if (model.unreadSet.has(thread.id)) row.unread = true;
    const needsYou = model.approvals.some((a) => a.threadID === thread.id)
      || model.questions.some((q) => q.threadID === thread.id)
      || model.reports.some((r) => r.threadID === thread.id && r.kind === 'decision');
    if (needsYou) row.waiting = true;
    rows.push(row);
  }
  return rows;
}

function buildThreadsTabRows(model) {
  const list = [...model.threads.values()]
    .filter((t) => t.hasYou || model.listed.get(t.id)?.createdBy === 'user')
    .sort((a, b) => {
      const aUnread = model.unreadSet.has(a.id) ? 1 : 0;
      const bUnread = model.unreadSet.has(b.id) ? 1 : 0;
      if (aUnread !== bUnread) return bUnread - aUnread;
      return (b.updatedAt || 0) - (a.updatedAt || 0);
    });

  if (list.length === 0) {
    return [{ kind: 'note', text: 'Threads you write in show up here.' }];
  }

  return list.map((thread) => {
    const owner = thread.ownerId ? model.kittenById.get(thread.ownerId) : null;
    const msgs = thread.messages || [];
    const first = msgs[0];
    const last = msgs.length > 1 ? msgs[msgs.length - 1] : null;
    const row = {
      kind: 'digest',
      id: thread.id,
      title: owner?.name || thread.title || 'Thread',
      name: first?.speaker === 'you' ? 'You' : (owner?.name || 'Agent'),
      text: first?.text || thread.title,
      cat: catKeyFor('sit', owner?.color),
      at: Math.round(first?.at || thread.updatedAt || model.nowMs),
      open: placeKeyOfThread(thread.id, 'threads'),
      unread: model.unreadSet.has(thread.id),
    };
    if (last) {
      row.reply = {
        name: last.speaker === 'you' ? 'You' : (owner?.name || 'Agent'),
        text: last.text || last.failure || '',
        cat: last.speaker === 'you' ? null : catKeyFor('sit', owner?.color),
        at: Math.round(last.at || thread.updatedAt || model.nowMs),
      };
    }
    if (msgs.length > 2) row.more = msgs.length - 2;
    return row;
  });
}

function buildThreadRows(thread, model) {
  const msgs = thread.messages || [];
  const rows = [];
  if (msgs.length === 0) {
    rows.push({ kind: 'note', text: thread.machine === 'mac' ? 'Cached from your Mac.' : 'Reading their messages…' });
  } else {
    rows.push(buildMessageRow(msgs[0], thread, model));
    if (msgs.length > 1) {
      rows.push({ kind: 'replies', text: msgs.length === 2 ? '1 reply' : `${msgs.length - 1} replies` });
      for (let i = 1; i < msgs.length; i += 1) {
        rows.push(buildMessageRow(msgs[i], thread, model));
      }
    }
  }

  for (const req of model.approvals.filter((a) => a.threadID === thread.id)) {
    const choices = [
      { label: 'Deny', value: 'decline' },
      { label: 'Allow', value: 'accept' },
      ...(req.kind !== 'permission' && req.kind !== 'mcp-elicitation'
        ? [{ label: 'Allow for this session', value: 'acceptForSession' }]
        : []),
      { label: 'Ignore', value: 'ignore' },
    ];
    rows.push(buildCardRow('approval', req, model, { choices, footer: 'Ignore leaves it waiting in T3.' }));
  }

  for (const q of model.questions.filter((item) => item.threadID === thread.id)) {
    const parts = (q.form?.parts || []).map((p) => ({
      text: p.text,
      choices: p.options.map((label, idx) => ({ label, value: p.values[idx] ?? label })),
      words: Boolean(p.takesOwnWords),
      several: Boolean(p.picksSeveral),
    }));
    rows.push(buildCardRow('question', q, model, { parts }));
  }

  for (const entry of model.reports.filter((r) => r.threadID === thread.id && r.kind === 'decision')) {
    if (entry.choice) {
      rows.push(buildCardRow('choose', { ...entry, threadTitle: entry.choice.choose }, model, {
        title: entry.choice.choose,
        text: entry.choice.why,
        choices: entry.choice.options.map((opt, idx) => ({ label: opt.label, value: String(idx), does: opt.does })),
      }));
    } else if (entry.change) {
      rows.push(buildCardRow('change', entry, model, {
        footer: 'Settings changes can only be allowed on your Mac.',
        choices: [{ label: 'Ignore', value: 'ignore' }],
      }));
    } else if (entry.ask) {
      rows.push(buildCardRow('ask', entry, model, {
        choices: [
          { label: 'Deny', value: 'decline' },
          { label: 'Allow', value: 'accept' },
          { label: 'Ignore', value: 'ignore' },
        ],
      }));
    }
  }

  if (canCarryOnThread(thread.id, model)) {
    const stopped = isUserStopped(thread.id, model);
    rows.push({
      kind: 'stopped',
      id: `stopped:${thread.id}:${model.listed.get(thread.id)?.lastRunID || ''}`,
      text: stopped ? 'Stopped' : 'It stopped before it could say why.',
      carryOn: thread.id,
      ...(stopped ? { quiet: true } : {}),
    });
  }

  return rows;
}

function buildPlaces(model, routineGroups) {
  const { kittens, listed, approvals, questions, reports, unreadSet } = model;
  const activityBadge = approvals.length + questions.length + reports.filter((r) => r.kind === 'decision').length;

  let threadsUnread = 0;
  const channelUnread = new Map();
  for (const id of unreadSet) {
    const t = model.threads.get(id);
    if (!t) continue;
    if (t.hasYou) threadsUnread += 1;
    if (t.ownerId) channelUnread.set(t.ownerId, (channelUnread.get(t.ownerId) || 0) + 1);
  }

  const places = [
    {
      key: 'activity',
      title: 'Activity',
      ...(activityBadge > 0 ? { count: activityBadge } : {}),
      icon: 'activity',
    },
    {
      key: 'threads',
      title: 'Threads',
      ...(threadsUnread > 0 ? { unread: threadsUnread } : {}),
      icon: 'threads',
    },
    {
      key: 'shades',
      title: 'Shades',
      group: 'Kittens',
      cat: 'sit/shades',
      state: 'Routes to the right kitten',
      featured: true,
    },
  ];

  if (routineGroups.length > 0) {
    places.push({
      key: 'routines',
      title: 'Routines',
      state: summarizeRoutines(routineGroups),
      icon: 'routines',
    });
  }

  if (model.snap.usage) {
    places.push({
      key: 'usage',
      title: 'Usage',
      state: model.snap.usage.meter ? `Claude: ${model.snap.usage.meter} this week` : "What's left, and what it would cost",
      icon: 'usage',
    });
  }

  for (const kitten of kittens) {
    if (kitten.planned) continue;
    const isServer = kitten.runsOn === 'server';
    const badge = approvals.filter((a) => a.kittenID === kitten.id).length
      + questions.filter((q) => q.kittenID === kitten.id).length
      + reports.filter((r) => r.kittenID === kitten.id && r.kind === 'decision').length;
    const unread = channelUnread.get(kitten.id) || 0;

    if (!isServer) {
      places.push({
        key: placeKeyOfKitten(kitten.id),
        title: kitten.name,
        group: 'Kittens',
        ...(badge > 0 ? { count: badge } : {}),
        ...(unread > 0 ? { unread } : {}),
        cat: catKeyFor('sleep', kitten.color),
        state: 'Mac asleep',
        dot: 'offline',
      });
      continue;
    }

    const workingCount = [...listed.values()].filter((t) => t.ownerId === kitten.id && t.machine === 'server' && t.isWorking).length;
    let pose = 'sleep';
    let stateText = 'Idle';
    let dot = COLOR_IDLE;
    if (badge > 0) {
      pose = 'alert';
      stateText = 'Needs you';
      dot = null;
    } else if (workingCount > 0) {
      pose = 'work';
      stateText = workingCount === 1 ? 'Working' : `Working on ${workingCount} things`;
      dot = COLOR_WORKING;
    }
    places.push({
      key: placeKeyOfKitten(kitten.id),
      title: kitten.name,
      group: 'Kittens',
      ...(badge > 0 ? { count: badge } : {}),
      ...(unread > 0 ? { unread } : {}),
      cat: catKeyFor(pose, kitten.color),
      state: stateText,
      ...(dot ? { dot } : {}),
    });
  }

  return places;
}

export function buildStandbyPhoneView({ sendsProof = true, ...asked }) {
  const view = viewOf(asked);
  if (sendsProof) return view;
  const macServesAPageThatDoes = Array.isArray(asked.state.snapshot.waiting?.settled);
  return { ...view, rows: view.rows.map((row) => withoutAnswers(row, macServesAPageThatDoes ? OPEN_THE_PAGE_AGAIN : UPDATE_THE_MAC)) };
}

function viewOf({ key, state, t3, localKittens = [], nowMs = Date.now() }) {
  const model = buildMergedModel({ state, t3, localKittens, nowMs });
  const parsed = parsePlaceKey(key);
  const routineGroups = buildRoutineGroups(model);
  const places = buildPlaces(model, routineGroups);
  const newThreads = {};
  for (const [topicId, startedId] of state.localStartedTopics.entries()) {
    newThreads[`t:${escapePlacePart(topicId)}`] = `t:${escapePlacePart(startedId)}`;
  }

  const base = {
    key: parsed.key,
    ...(Object.keys(newThreads).length > 0 ? { newThreads } : {}),
    title: 'The Kitty Litter',
    places,
    rows: [],
    cantReachT3: !t3.connected,
    marks: REACTION_MARKS,
    macAsleep: true,
    macNotice: 'Mac asleep · server kittens active',
  };
  if (model.snap.usageLine) base.usage = model.snap.usageLine;
  if (model.snap.you) base.you = model.snap.you;

  if (parsed.kind === 'usage') {
    return {
      ...base,
      key: 'usage',
      title: 'Usage',
      subtitle: "What's left on each plan, and what your use would cost at API prices.",
      back: 'home',
      backTitle: 'The Kitty Litter',
      rows: [],
      ...(model.snap.usage ? { dashboard: model.snap.usage } : {}),
    };
  }

  if (parsed.kind === 'routines') {
    if (parsed.kittenId) {
      const kitten = model.kittenById.get(parsed.kittenId);
      if (kitten && !kitten.planned) {
        const groups = routineGroups.filter((g) => g.kitten.id === kitten.id);
        return {
          ...base,
          key: `rt:${escapePlacePart(kitten.id)}`,
          title: 'Routines',
          subtitle: kitten.name,
          cat: catKeyFor('sit', kitten.color),
          back: placeKeyOfKitten(kitten.id),
          backTitle: kitten.name,
          rows: routineRowsFromGroups(groups, false, model),
        };
      }
    }
    return {
      ...base,
      key: 'routines',
      title: 'Routines',
      subtitle: 'Scheduled tasks across this Mac and your server',
      back: 'home',
      backTitle: 'The Kitty Litter',
      rows: routineRowsFromGroups(routineGroups, true, model),
    };
  }

  if (parsed.kind === 'backlog') {
    const kitten = model.kittenById.get(parsed.kittenId);
    if (kitten && !kitten.planned) {
      const backlog = model.snap.priorities?.backlogs?.[kitten.id] || { items: [] };
      const levels = ['Doing', 'Next', 'Later'];
      const rows = [];
      for (const level of levels) {
        rows.push({ kind: 'section', title: level });
        const items = (backlog.items || []).filter((i) => i.level === level);
        if (items.length === 0) {
          rows.push({ kind: 'note', text: 'Nothing waiting.' });
        } else {
          for (const item of items) {
            const detail = [item.date, item.words ? `“${item.words}”` : null].filter(Boolean).join(' · ');
            rows.push({ kind: 'backlog', title: item.what, ...(detail ? { detail } : {}) });
          }
        }
      }
      return {
        ...base,
        key: `b:${escapePlacePart(kitten.id)}`,
        title: 'Backlog',
        subtitle: `${kitten.name} keeps this. To change it, ask ${kitten.name}.`,
        cat: catKeyFor('sit', kitten.color),
        back: placeKeyOfKitten(kitten.id),
        backTitle: kitten.name,
        rows,
      };
    }
  }

  if (parsed.kind === 'activity') {
    return {
      ...base,
      key: 'activity',
      title: 'Activity',
      subtitle: "What's waiting on you, and what each kitten is on",
      back: 'home',
      backTitle: 'The Kitty Litter',
      rows: buildActivityRows(model),
    };
  }

  if (parsed.kind === 'threads') {
    return {
      ...base,
      key: 'threads',
      title: 'Threads',
      subtitle: "Every thread you've written in",
      back: 'home',
      backTitle: 'The Kitty Litter',
      rows: buildThreadsTabRows(model),
    };
  }

  if (parsed.kind === 'shades') {
    const { lockdown } = model.snap.waiting;
    const files = lockdown ? lockdownTakesFiles(model) : model.snap.serverSendsScreen === true;
    const chips = (lockdown ? [] : model.kittens)
      .filter((k) => !k.planned)
      .map((k) => ({
        slug: slugOf(k.name),
        name: k.name,
        cat: catKeyFor('sit', k.color),
      }));
    return {
      ...base,
      key: 'shades',
      title: 'Shades',
      subtitle: "Ask anything, and I'll answer or route to the right kitten",
      cat: 'sit/shades',
      back: 'home',
      backTitle: 'The Kitty Litter',
      ...(chips.length > 0 ? { kittens: chips } : {}),
      box: {
        label: 'To me, without looking at your screen',
        placeholder: `Message Shades${files ? '' : NO_FILES_NOW}`,
        ready: true,
        files,
      },
      rows: buildShadesRows(model),
    };
  }

  if (parsed.kind === 'kitten') {
    const kitten = model.kittenById.get(parsed.kittenId);
    if (kitten) {
      const isServer = kitten.runsOn === 'server';
      const channelKey = placeKeyOfKitten(kitten.id);
      const group = routineGroups.find((g) => g.kitten.id === kitten.id);
      const backlogItems = model.snap.priorities?.backlogs?.[kitten.id]?.items || [];
      const files = isServer && kittenMayReceiveFilesOnServer({
        kitten,
        kittens: model.kittens,
        serverSendsScreen: model.snap.serverSendsScreen === true,
      });
      const view = {
        ...base,
        key: channelKey,
        title: kitten.name,
        subtitle: isServer ? kitten.role : `${kitten.role} · Paused · Mac asleep`,
        cat: catKeyFor(isServer ? 'sit' : 'sleep', kitten.color),
        back: 'home',
        backTitle: 'The Kitty Litter',
        box: isServer
          ? {
              label: `Starts a new thread with ${kitten.name}`,
              placeholder: `Message ${kitten.name}${files ? '' : NO_FILES_NOW}`,
              ready: true,
              files,
            }
          : {
              label: 'Paused · Mac asleep',
              placeholder: 'Paused · Mac asleep',
              ready: false,
              files: false,
            },
        rows: buildKittenChannelRows(kitten, model),
      };
      if (backlogItems.length > 0) {
        view.backlog = { label: `${backlogItems.length} in backlog`, open: `b:${escapePlacePart(kitten.id)}` };
      }
      if (group && group.entries.length > 0) {
        const countLabel = group.entries.length === 1 ? '1 routine' : `${group.entries.length} routines`;
        view.routines = { label: countLabel, open: `rt:${escapePlacePart(kitten.id)}` };
      }
      return view;
    }
  }

  if (parsed.kind === 'thread' || parsed.kind === 'reply') {
    const resolvedId = state.localStartedTopics.get(parsed.threadId) || parsed.threadId;
    const thread = model.threads.get(resolvedId);
    if (thread) {
      const owner = thread.ownerId ? model.kittenById.get(thread.ownerId) : null;
      const isServerThread = thread.machine === 'server';
      const backKey = parsed.kind === 'reply' ? 'activity' : parsed.parent;
      const backTitle = backKey === 'activity'
        ? 'Activity'
        : backKey === 'threads'
          ? 'Threads'
          : owner?.name || 'The Kitty Litter';
      const stoppable = canStopThread(thread.id, model);
      const entry = model.listed.get(thread.id);
      const files = isServerThread && threadMayReceiveFiles({
        threadId: thread.id,
        title: thread.title || entry?.title || '',
        projectPath: entry?.projectPath || null,
        repositoryKey: entry?.repositoryKey || null,
        kittens: model.kittens,
        t3: model.t3,
        listed: model.listed,
        serverSendsScreen: model.snap.serverSendsScreen === true,
      });
      const box = isServerThread
        ? {
            label: thread.title ? `Replies in ${thread.title}` : 'Replies in this thread',
            placeholder: files || !model.snap.serverSendsScreen ? 'Reply…' : `Reply${NO_FILES_HERE}`,
            ready: true,
            files,
            ...(stoppable ? { stoppable: true, threadID: thread.id } : {}),
          }
        : {
            label: 'Paused · Mac asleep',
            placeholder: 'Paused · Mac asleep',
            ready: false,
            files: false,
          };
      const link = t3LinkForThread(thread.id, model);
      const msgs = thread.messages || [];
      const lastUnreadId = msgs.length > 0 ? msgs[msgs.length - 1].id : null;
      return {
        ...base,
        key: parsed.kind === 'reply' ? parsed.key : placeKeyOfThread(thread.id, parsed.parent),
        title: thread.title || owner?.name || 'Thread',
        subtitle: isServerThread ? (owner?.name || 'server') : `${owner?.name || 'Mac'} · Paused · Mac asleep`,
        cat: catKeyFor(isServerThread ? 'sit' : 'sleep', owner?.color),
        ...(owner ? { home: placeKeyOfKitten(owner.id) } : {}),
        back: backKey,
        backTitle,
        ...(link ? { t3: link } : {}),
        ...(lastUnreadId ? { unread: lastUnreadId } : {}),
        box,
        rows: buildThreadRows(thread, model),
      };
    }
  }

  return {
    ...base,
    key: 'home',
    title: 'The Kitty Litter',
    ...(model.snap.priorities?.focus ? { subtitle: model.snap.priorities.focus } : {}),
    rows: [],
  };
}

export function diffPhoneView(nextView, prevView) {
  if (!prevView) return nextView;
  const prevById = new Map();
  const duplicateIds = new Set();
  for (const row of prevView.rows || []) {
    if (!row || !row.id) continue;
    if (prevById.has(row.id)) duplicateIds.add(row.id);
    else prevById.set(row.id, JSON.stringify(row));
  }
  const rows = (nextView.rows || []).map((row) => {
    if (!row || !row.id || duplicateIds.has(row.id)) return row;
    const prevJson = prevById.get(row.id);
    if (prevJson && prevJson === JSON.stringify(row)) {
      return { id: row.id, kind: 'same' };
    }
    return row;
  });
  return { ...nextView, rows };
}
