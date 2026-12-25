import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { ensurePrivateDir, isRemoved, isWritten, screenAndMachine, writePrivateFileAtomic } from './config.mjs';
import { takeSnapshotDelta } from './delta.mjs';

export const MAX_UPLOAD_FILES = 10;
export const MAX_FILE_BYTES = 50 * 1024 * 1024;
export const MAX_IMAGE_BYTES = 10 * 1024 * 1024;
export const UPLOAD_TTL_MS = 10 * 60 * 1000;
export const SNAPSHOT_SAVE_EVERY_MS = 5 * 60 * 1000;
export const STRICTEST_MODE = 'approval-required';
const MODES = [STRICTEST_MODE, 'auto-accept-edits', 'auto', 'full-access'];

export function sha256Hex(value) {
  return crypto.createHash('sha256').update(value).digest('hex');
}

export function timingSafeStringEqual(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string') return false;
  const bufA = Buffer.from(a, 'utf8');
  const bufB = Buffer.from(b, 'utf8');
  if (bufA.length !== bufB.length) return false;
  return crypto.timingSafeEqual(bufA, bufB);
}

export function makeStaticAsset(type, body) {
  const buf = Buffer.isBuffer(body) ? body : Buffer.from(body);
  const digest = crypto.createHash('sha256').update(buf).digest();
  const etag = `"${digest.subarray(0, 8).toString('hex')}"`;
  const gzipped = buf.length > 1024 && type.startsWith('text/') ? zlib.gzipSync(buf) : null;
  return { type, body: buf, gzipped, etag };
}

function assetDiskKey(urlPath) {
  return crypto.createHash('sha256').update(urlPath).digest('hex');
}

function isPlainObject(value) {
  return Boolean(value) && typeof value === 'object' && !Array.isArray(value);
}

function arrayOfObjects(value) {
  return Array.isArray(value) ? value.filter((item) => isPlainObject(item)) : [];
}

function arrayOfStrings(value) {
  return Array.isArray(value) ? value.filter((item) => typeof item === 'string') : [];
}

function knownTimeZone(value) {
  if (typeof value !== 'string' || !value) return null;
  try {
    return new Intl.DateTimeFormat('en-US', { timeZone: value }).resolvedOptions().timeZone;
  } catch {
    return null;
  }
}

function wholeFolderList(value) {
  const isWhole = Array.isArray(value) && value.every((folder) => typeof folder === 'string' && folder.startsWith('/'));
  return isWhole ? value : null;
}

function serverFolderList(raw) {
  const listed = isPlainObject(raw.listed) ? Object.values(raw.listed) : null;
  const hasAnswers = (raw.readableServerFolders ?? null) !== null || listed?.some((entry) => isPlainObject(entry) && 'mayBeRead' in entry);
  if (!hasAnswers) return null;
  if (!listed) return [];
  const areNames = (list) => Array.isArray(list) && list.every((name) => name && typeof name === 'string');
  return arrayOfObjects(raw.readableServerFolders)
    .filter((folder) => areNames([folder.path]) && areNames(folder.repositories) && areNames(folder.otherFolders))
    .map(({ path, repositories, otherFolders }) => ({ path, repositories, otherFolders }));
}

function defaultSnapshot() {
  return {
    syncedAt: null,
    macEnvironmentId: null,
    timeZone: null,
    serverSendsScreen: false,
    privateFolders: null,
    readableServerFolders: null,
    kittens: [],
    threads: {},
    listed: {},
    schedules: [],
    waiting: {
      approvals: [],
      questions: [],
      reports: [],
      ideas: [],
      lockdown: null,
      sendingIdeas: [],
    },
    shadesRoutes: [],
    priorities: { focus: null, backlogs: {} },
    usageLine: null,
    usage: null,
    claudeFallback: null,
    channelNotifications: {},
    notifyFinished: 'off',
    doNotDisturb: false,
    followUpBehavior: 'steer',
    you: null,
    unreadThreads: [],
    newFrom: {},
    pulls: {},
    talks: [],
    catsWork: [],
    onPhone: [],
    started: {},
    stoppedChildren: {},
    userStopped: {},
  };
}

const USAGE_TEXT_LIMIT = 300;

function usageText(value) {
  return typeof value === 'string' ? value.slice(0, USAGE_TEXT_LIMIT) : '';
}

function usageMaybeText(value) {
  return typeof value === 'string' ? value.slice(0, USAGE_TEXT_LIMIT) : null;
}

function usageNumber(value) {
  return typeof value === 'number' && Number.isFinite(value) ? value : 0;
}

function usageLine(raw) {
  return {
    name: usageText(raw.name),
    cost: usageText(raw.cost),
    tokens: usageText(raw.tokens),
    costShare: usageNumber(raw.costShare),
    tokenShare: usageNumber(raw.tokenShare),
    unpriced: raw.unpriced === true,
    costUSD: Math.max(usageNumber(raw.costUSD), 0),
    tokenCount: Math.max(usageNumber(raw.tokenCount), 0),
  };
}

export function sanitizeUsage(raw) {
  if (!isPlainObject(raw)) return null;
  return {
    limits: arrayOfObjects(raw.limits).slice(0, 12).map((provider) => ({
      name: usageText(provider.name),
      checkedAt: Math.max(usageNumber(provider.checkedAt), 0),
      windows: arrayOfObjects(provider.windows).slice(0, 8).map((window) => ({
        label: usageText(window.label),
        line: usageText(window.line),
        pace: usageMaybeText(window.pace),
        used: Math.min(Math.max(usageNumber(window.used), 0), 1),
        tick: typeof window.tick === 'number' && Number.isFinite(window.tick) ? Math.min(Math.max(window.tick, 0), 1) : null,
        over: window.over === true,
        resetsAt: typeof window.resetsAt === 'number' && Number.isFinite(window.resetsAt) ? window.resetsAt : null,
      })),
      notes: arrayOfStrings(provider.notes).slice(0, 6).map(usageText),
    })),
    spans: arrayOfObjects(raw.spans).slice(0, 3).map((span) => ({
      id: usageText(span.id),
      title: usageText(span.title),
      cost: usageText(span.cost),
      tokens: usageText(span.tokens),
      costLine: usageText(span.costLine),
      tokensLine: usageText(span.tokensLine),
      unpriced: usageMaybeText(span.unpriced),
      bars: arrayOfObjects(span.bars).slice(0, 31).map((bar) => ({
        label: usageText(bar.label),
        detail: usageText(bar.detail),
        cost: Math.max(usageNumber(bar.cost), 0),
        tokens: Math.max(usageNumber(bar.tokens), 0),
        future: bar.future === true,
        current: bar.current === true,
      })),
      models: arrayOfObjects(span.models).slice(0, 24).map(usageLine),
      providers: arrayOfObjects(span.providers).slice(0, 12).map(usageLine),
    })),
    note: usageText(raw.note),
    problem: usageMaybeText(raw.problem),
    meter: usageMaybeText(raw.meter),
    at: Math.max(usageNumber(raw.at), 0),
  };
}

export function sanitizeSnapshot(raw, fallbackSyncedAt = null) {
  const base = defaultSnapshot();
  if (!isPlainObject(raw)) return base;
  const waitingRaw = isPlainObject(raw.waiting) ? raw.waiting : {};
  const prioritiesRaw = isPlainObject(raw.priorities) ? raw.priorities : {};

  return {
    ...base,
    syncedAt: typeof raw.syncedAt === 'number' && Number.isFinite(raw.syncedAt) ? raw.syncedAt : fallbackSyncedAt,
    macEnvironmentId: typeof raw.macEnvironmentId === 'string' ? raw.macEnvironmentId : null,
    timeZone: knownTimeZone(raw.timeZone),
    serverSendsScreen: raw.serverSendsScreen === true,
    privateFolders: wholeFolderList(isPlainObject(raw.privateFolders) ? raw.privateFolders.folders : raw.privateFolders),
    readableServerFolders: serverFolderList(raw),
    kittens: arrayOfObjects(raw.kittens)
      .filter((k) => typeof k.id === 'string' && typeof k.name === 'string')
      .map((k) => ({ ...k, ...screenAndMachine(k) })),
    threads: isPlainObject(raw.threads) ? raw.threads : {},
    listed: isPlainObject(raw.listed) ? raw.listed : {},
    schedules: arrayOfObjects(raw.schedules),
    waiting: {
      approvals: arrayOfObjects(waitingRaw.approvals),
      questions: arrayOfObjects(waitingRaw.questions),
      reports: arrayOfObjects(waitingRaw.reports),
      ideas: arrayOfObjects(waitingRaw.ideas),
      lockdown: isPlainObject(waitingRaw.lockdown) ? waitingRaw.lockdown : null,
      sendingIdeas: arrayOfStrings(waitingRaw.sendingIdeas),
      settled: Array.isArray(waitingRaw.settled) ? arrayOfStrings(waitingRaw.settled) : null,
      settledBefore: Array.isArray(waitingRaw.settledBefore) ? arrayOfStrings(waitingRaw.settledBefore) : null,
    },
    shadesRoutes: arrayOfObjects(raw.shadesRoutes),
    priorities: {
      focus: typeof prioritiesRaw.focus === 'string' ? prioritiesRaw.focus : null,
      backlogs: isPlainObject(prioritiesRaw.backlogs) ? prioritiesRaw.backlogs : {},
    },
    usageLine: typeof raw.usageLine === 'string' ? raw.usageLine : null,
    usage: sanitizeUsage(raw.usage),
    claudeFallback: isPlainObject(raw.claudeFallback) ? raw.claudeFallback : null,
    quickModel: isPlainObject(raw.quickModel) ? raw.quickModel : undefined,
    frontierModel: isPlainObject(raw.frontierModel) ? raw.frontierModel : undefined,
    fallbackModel: isPlainObject(raw.fallbackModel) ? raw.fallbackModel : undefined,
    frontierMode: MODES.includes(raw.frontierMode) ? raw.frontierMode : undefined,
    channelNotifications: isPlainObject(raw.channelNotifications) ? raw.channelNotifications : {},
    notifyFinished: typeof raw.notifyFinished === 'string' ? raw.notifyFinished : 'off',
    doNotDisturb: raw.doNotDisturb === true,
    followUpBehavior: raw.followUpBehavior === 'queue' ? 'queue' : 'steer',
    you: typeof raw.you === 'string' ? raw.you : null,
    unreadThreads: arrayOfStrings(raw.unreadThreads),
    newFrom: isPlainObject(raw.newFrom) ? raw.newFrom : {},
    pulls: isPlainObject(raw.pulls) ? raw.pulls : {},
    talks: arrayOfStrings(raw.talks),
    catsWork: arrayOfStrings(raw.catsWork),
    onPhone: arrayOfStrings(raw.onPhone),
    started: isPlainObject(raw.started) ? raw.started : {},
    stoppedChildren: isPlainObject(raw.stoppedChildren) ? raw.stoppedChildren : {},
    userStopped: isPlainObject(raw.userStopped) ? raw.userStopped : {},
  };
}

function withoutWords({ threads, listed, schedules, waiting, shadesRoutes, priorities, ...rest }) {
  const settledBefore = [...(waiting.settledBefore || []), ...(waiting.settled || [])];
  return sanitizeSnapshot({ ...rest, waiting: { lockdown: waiting.lockdown, settledBefore } });
}

function withoutThreads(snapshot, isGone) {
  const stays = (rows) => rows.filter((row) => !isGone(row.threadID));
  const others = (byThread) => Object.fromEntries(Object.entries(byThread).filter(([id]) => !isGone(id)));
  const { threads, listed, unreadThreads, waiting } = snapshot;
  const { approvals, questions, reports, ideas } = waiting;
  return {
    ...snapshot,
    threads: others(threads),
    listed: others(listed),
    unreadThreads: unreadThreads.filter((id) => !isGone(id)),
    waiting: { ...waiting, approvals: stays(approvals), questions: stays(questions), reports: stays(reports), ideas: stays(ideas) },
  };
}

function defaultAuth() {
  return {
    pairedHashes: [],
    vapidPrivateKey: null,
    vapidPublicKey: null,
    pushSubscriptions: [],
  };
}

const REFUSALS_KEPT = 200;

function sanitizeReconcile(raw) {
  const actionsIn = (list) => arrayOfObjects(list).filter((action) => typeof action.id === 'string' && typeof action.kind === 'string');
  const { takenSince, refused } = raw;
  const tries = isPlainObject(refused) ? Object.entries(refused).filter(([, number]) => Number.isInteger(number)) : [];
  return {
    actions: actionsIn(raw.actions),
    takenSince: actionsIn(takenSince),
    ...(tries.length ? { refused: Object.fromEntries(tries) } : {}),
  };
}

function takesAKeyOrAnAddressAway(before, after) {
  const addresses = new Set(after.pushSubscriptions.map(({ endpoint }) => endpoint));
  return before.pairedHashes.some((hash) => !after.pairedHashes.includes(hash))
    || before.pushSubscriptions.some(({ endpoint }) => !addresses.has(endpoint));
}

const nameOf = ({ id, shown }) => JSON.stringify([id, shown]);

function madeAt(row) {
  return typeof row.newsAt === 'number' ? row.newsAt : row.at;
}

export class HubState {
  constructor({ stateDir, bridgeToken, now = () => Date.now(), snapshotSaveEveryMs = SNAPSHOT_SAVE_EVERY_MS }) {
    this.stateDir = stateDir;
    this.assetsDir = path.join(stateDir, 'assets');
    this.authPath = path.join(stateDir, 'auth.json');
    this.snapshotPath = path.join(stateDir, 'snapshot.json');
    this.reconcilePath = path.join(stateDir, 'reconcile.json');
    this.bridgeToken = bridgeToken;
    this.now = now;
    this.snapshotSaveEveryMs = snapshotSaveEveryMs;
    this.snapshotSaveTimer = null;
    this.isSnapshotUnsaved = false;
    this.oldSnapshotMustGo = false;
    this.oldAuthMustGo = false;

    ensurePrivateDir(this.stateDir, 0o700);
    ensurePrivateDir(this.assetsDir, 0o700);
    this.#removeUnfinishedSnapshots();

    this.assets = new Map();
    this.auth = { ...defaultAuth(), ...this.#readJson(this.authPath, {}) };
    this.snapshot = sanitizeSnapshot(this.#readJson(this.snapshotPath, defaultSnapshot()));
    this.reconcile = sanitizeReconcile(this.#readJson(this.reconcilePath, {}));
    this.onRecorded = () => {};
    this.uploadedFiles = new Map();
    this.localRoutes = [];
    this.localReadThreads = new Set();
    this.localUnreadFrom = new Map();
    this.localDismissedStoppedChildren = new Set();
    this.localUserStopped = new Map();
    this.localCarriedOnRuns = new Set();
    this.localStartedTopics = new Map();
    this.localStartingThreads = new Map();
    this.localLockdownThread = null;

    this.#loadAssetsFromDisk();
  }

  #readJson(filePath, fallback) {
    if (!fs.existsSync(filePath)) return fallback;
    try {
      const parsed = JSON.parse(fs.readFileSync(filePath, 'utf8'));
      return parsed && typeof parsed === 'object' ? parsed : fallback;
    } catch {
      return fallback;
    }
  }

  #removeUnfinishedSnapshots() {
    const opening = `.${path.basename(this.snapshotPath)}.`;
    for (const name of fs.readdirSync(this.stateDir)) {
      if (name.startsWith(opening) && name.endsWith('.tmp')) fs.rmSync(path.join(this.stateDir, name), { force: true });
    }
  }

  #loadAssetsFromDisk() {
    const manifestPath = path.join(this.assetsDir, 'index.json');
    if (!fs.existsSync(manifestPath)) return;
    try {
      const index = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
      for (const [urlPath, meta] of Object.entries(index)) {
        if (!meta || typeof meta.type !== 'string' || typeof meta.file !== 'string') continue;
        const binPath = path.join(this.assetsDir, path.basename(meta.file));
        if (!fs.existsSync(binPath)) continue;
        const body = fs.readFileSync(binPath);
        this.assets.set(urlPath, makeStaticAsset(meta.type, body));
      }
    } catch {
    }
  }

  #saveAssetsManifest() {
    const index = {};
    for (const [urlPath, asset] of this.assets.entries()) {
      index[urlPath] = { type: asset.type, file: `${assetDiskKey(urlPath)}.bin` };
    }
    isWritten(path.join(this.assetsDir, 'index.json'), index);
  }

  syncAssets(entries) {
    if (!entries || typeof entries !== 'object') return;
    const list = Array.isArray(entries)
      ? entries
      : Object.entries(entries).map(([urlPath, val]) => ({ path: urlPath, ...val }));
    let changed = false;
    for (const entry of list) {
      if (!entry || typeof entry.path !== 'string' || typeof entry.type !== 'string') continue;
      if (!entry.path.startsWith('/')) continue;
      const body = Buffer.isBuffer(entry.body)
        ? entry.body
        : typeof entry.bodyBase64 === 'string'
          ? Buffer.from(entry.bodyBase64, 'base64')
          : typeof entry.body === 'string'
            ? Buffer.from(entry.body, 'utf8')
            : null;
      if (!body) continue;
      const asset = makeStaticAsset(entry.type, body);
      const prev = this.assets.get(entry.path);
      if (prev && prev.etag === asset.etag && prev.type === asset.type) continue;
      this.assets.set(entry.path, asset);
      try {
        writePrivateFileAtomic(path.join(this.assetsDir, `${assetDiskKey(entry.path)}.bin`), body, 0o600);
        changed = true;
      } catch {
      }
    }
    if (changed) this.#saveAssetsManifest();
  }

  getAsset(urlPath) {
    return this.assets.get(urlPath) || null;
  }

  syncAuth(payload) {
    if (!payload || typeof payload !== 'object') return;
    const next = {
      pairedHashes: Array.isArray(payload.pairedHashes)
        ? [...new Set(payload.pairedHashes.filter((h) => typeof h === 'string' && h.length === 64))]
        : this.auth.pairedHashes,
      vapidPrivateKey: typeof payload.vapidPrivateKey === 'string' ? payload.vapidPrivateKey : this.auth.vapidPrivateKey,
      vapidPublicKey: typeof payload.vapidPublicKey === 'string' ? payload.vapidPublicKey : this.auth.vapidPublicKey,
      pushSubscriptions: Array.isArray(payload.pushSubscriptions)
        ? payload.pushSubscriptions.filter((s) => s && typeof s.endpoint === 'string')
        : this.auth.pushSubscriptions,
    };
    this.oldAuthMustGo ||= takesAKeyOrAnAddressAway(this.auth, next);
    this.auth = next;
    this.#saveAuth();
    if (!this.hasPhones) this.#forgetNewPushAddresses();
  }

  #saveAuth() {
    const isSaved = isWritten(this.authPath, this.auth);
    if (!isSaved && !(this.oldAuthMustGo && isRemoved(this.authPath))) return;
    if (!isSaved) isWritten(this.authPath, this.auth);
    this.oldAuthMustGo = false;
  }

  #forgetNewPushAddresses() {
    const kept = this.reconcile.actions.filter((action) => action.kind !== 'pushSubscribe');
    if (kept.length === this.reconcile.actions.length) return;
    this.reconcile.actions = kept;
    isWritten(this.reconcilePath, this.reconcile);
  }

  forgetEverything() {
    this.auth = defaultAuth();
    this.reconcile = sanitizeReconcile({});
    this.uploadedFiles.clear();
    this.clearStandbyOverlay();
    this.#replaceSnapshot({}, { savesNow: true });
    this.oldAuthMustGo = !isRemoved(this.authPath);
    return isRemoved(this.reconcilePath) && !this.oldAuthMustGo && !this.oldSnapshotMustGo;
  }

  addPushSubscription(subscription) {
    const filtered = this.auth.pushSubscriptions.filter((s) => s.endpoint !== subscription.endpoint);
    const updated = [...filtered, subscription].slice(-8);
    this.auth = { ...this.auth, pushSubscriptions: updated };
    writePrivateFileAtomic(this.authPath, JSON.stringify(this.auth), 0o600);
  }

  removePushSubscription(endpoint) {
    const updated = this.auth.pushSubscriptions.filter((s) => s.endpoint !== endpoint);
    if (updated.length === this.auth.pushSubscriptions.length) return;
    this.auth = { ...this.auth, pushSubscriptions: updated };
    writePrivateFileAtomic(this.authPath, JSON.stringify(this.auth), 0o600);
  }

  addPairedHash(hash) {
    if (typeof hash !== 'string' || hash.length !== 64) return;
    if (this.auth.pairedHashes.includes(hash)) return;
    this.auth = { ...this.auth, pairedHashes: [...this.auth.pairedHashes, hash] };
    writePrivateFileAtomic(this.authPath, JSON.stringify(this.auth), 0o600);
  }

  get hasPhones() {
    return this.auth.pairedHashes.length > 0;
  }

  hasPairedHash(candidateHash) {
    if (typeof candidateHash !== 'string' || candidateHash.length !== 64) return false;
    let matched = false;
    for (const storedHash of this.auth.pairedHashes) {
      if (timingSafeStringEqual(candidateHash, storedHash)) matched = true;
    }
    return matched;
  }

  extractPhoneBearerHash(authHeader) {
    if (typeof authHeader !== 'string' || !authHeader.startsWith('Bearer ')) return null;
    const token = authHeader.slice(7);
    if (!token) return null;
    return sha256Hex(token);
  }

  syncSnapshot(payload) {
    if (!isPlainObject(payload)) return;
    this.#takeFromTheMac(payload, { savesNow: true });
  }

  takeSnapshotDelta(at, delta) {
    try {
      const taken = takeSnapshotDelta({ ...at, snapshot: this.snapshot }, delta);
      if (!taken) return null;
      this.#takeFromTheMac(taken.snapshot, taken);
      return { epoch: taken.epoch, revision: taken.revision };
    } catch {
      return null;
    }
  }

  forgetWords() {
    this.#replaceSnapshot(withoutWords(this.snapshot), { savesNow: true });
  }

  forgetThreads(threadIds) {
    const { threads, listed } = this.snapshot;
    const held = new Set([...threadIds].filter((id) => Object.hasOwn(threads, id) || Object.hasOwn(listed, id)));
    if (held.size === 0) return false;
    this.#replaceSnapshot(withoutThreads(this.snapshot, (id) => held.has(id)), { savesNow: true });
    return true;
  }

  #takeFromTheMac(raw, { savesNow }) {
    this.#replaceSnapshot(raw, { savesNow });
    if (this.reconcile.takenSince.length === 0) return;
    this.saveSnapshot();
    if (this.isSnapshotUnsaved) return;
    const reconcile = { ...this.reconcile, takenSince: [] };
    if (isWritten(this.reconcilePath, reconcile)) this.reconcile = reconcile;
  }

  #replaceSnapshot(raw, { savesNow }) {
    this.snapshot = sanitizeSnapshot(raw, this.now());
    this.isSnapshotUnsaved = true;
    if (savesNow) {
      this.oldSnapshotMustGo = true;
      this.saveSnapshot();
    } else {
      this.#saveSnapshotLater();
    }
  }

  #saveSnapshotLater() {
    if (this.snapshotSaveTimer) return;
    this.snapshotSaveTimer = setTimeout(() => this.saveSnapshot(), this.snapshotSaveEveryMs);
    this.snapshotSaveTimer.unref();
  }

  saveSnapshot() {
    clearTimeout(this.snapshotSaveTimer);
    this.snapshotSaveTimer = null;
    if (!this.isSnapshotUnsaved) return;
    if (isWritten(this.snapshotPath, this.snapshot) || (this.oldSnapshotMustGo && this.#isSavedOverTheOldOne())) {
      this.isSnapshotUnsaved = false;
      this.oldSnapshotMustGo = false;
    } else {
      this.#saveSnapshotLater();
    }
  }

  #isSavedOverTheOldOne() {
    const bare = withoutWords(this.snapshot);
    if (!isWritten(this.snapshotPath, bare)) {
      if (!isRemoved(this.snapshotPath)) return false;
      isWritten(this.snapshotPath, bare);
    }
    this.oldSnapshotMustGo = false;
    return isWritten(this.snapshotPath, this.snapshot);
  }

  recordReconcileAction(action) {
    const entry = {
      id: crypto.randomUUID(),
      key: crypto.randomUUID(),
      at: this.now(),
      ...action,
    };
    this.reconcile.actions.push(entry);
    if (this.reconcile.actions.length > 500) {
      this.reconcile.actions = this.reconcile.actions.slice(-500);
    }
    writePrivateFileAtomic(this.reconcilePath, JSON.stringify(this.reconcile), 0o600);
    this.onRecorded(entry);
    return entry;
  }

  ackReconcileActions(ids) {
    if (!Array.isArray(ids) || ids.length === 0) return;
    const acked = new Set(ids);
    const isAcked = (action) => acked.has(action.key) || acked.has(action.id);
    const takenByMac = this.reconcile.actions
      .filter(isAcked)
      .map(({ id, at, kind, rows, request, value, pressed, shown, words }) => ({ id, at, kind, rows, request, value, pressed, shown, words }));
    this.reconcile = {
      ...this.reconcile,
      actions: this.reconcile.actions.filter((action) => !isAcked(action)),
      takenSince: [...this.reconcile.takenSince, ...takenByMac],
    };
    isWritten(this.reconcilePath, this.reconcile);
  }

  refusedTries(request) {
    const last = this.reconcile.refused?.[request];
    return Number.isInteger(last) ? last : 0;
  }

  noteRefusedTry(request, number) {
    const others = Object.entries(this.reconcile.refused || {}).filter(([id]) => id !== request);
    this.reconcile.refused = Object.fromEntries([...others, [request, number]].slice(-REFUSALS_KEPT));
    writePrivateFileAtomic(this.reconcilePath, JSON.stringify(this.reconcile), 0o600);
  }

  pendingReconcileActions() {
    return [...this.reconcile.actions];
  }

  handled() {
    const { settled, settledBefore } = this.snapshot.waiting;
    const actions = [...this.reconcile.takenSince, ...this.reconcile.actions];
    const onRow = Map.groupBy(actions, (action) => action.id);
    const cleared = new Set(actions.flatMap((action) => arrayOfObjects(action.rows).map(nameOf)));
    const isAbout = (action, row) => (action.shown && row.shown ? action.shown === row.shown : !(madeAt(row) > action.at));
    const settledOnYourMac = new Set([...(settled || []), ...(settledBefore || [])]);
    const onRequests = actions.filter((action) => action.request);
    return {
      presses: new Map(actions.map((action) => [action.pressed, action.value])),
      requests: new Set([...settledOnYourMac, ...onRequests.filter((action) => !action.words).map((action) => action.request)]),
      ignored: new Set(onRequests.filter((action) => action.words).map((action) => `${action.request} ${action.words}`)),
      hidesApproval: (row) => settledOnYourMac.has(row.id) || Boolean(onRow.get(row.id)?.some((action) => action.value !== 'ignore' || isAbout(action, row))),
      hides: (row) => Boolean(onRow.get(row.id)?.some((action) => isAbout(action, row))) || cleared.has(nameOf(row)),
    };
  }

  verifyBridgeBearer(authHeader) {
    if (typeof authHeader !== 'string' || !authHeader.startsWith('Bearer ')) return false;
    const token = authHeader.slice(7);
    return timingSafeStringEqual(token, this.bridgeToken);
  }

  verifyPhoneBearer(authHeader) {
    const candidateHash = this.extractPhoneBearerHash(authHeader);
    if (!candidateHash) return false;
    return this.hasPairedHash(candidateHash);
  }

  keepUploadedFile(buffer, name, mimeType) {
    const nowMs = this.now();
    for (const [id, entry] of this.uploadedFiles.entries()) {
      if (nowMs - entry.at >= UPLOAD_TTL_MS) this.uploadedFiles.delete(id);
    }
    while (this.uploadedFiles.size >= MAX_UPLOAD_FILES) {
      let oldestId = null;
      let oldestAt = Infinity;
      for (const [id, entry] of this.uploadedFiles.entries()) {
        if (entry.at < oldestAt) {
          oldestAt = entry.at;
          oldestId = id;
        }
      }
      if (!oldestId) break;
      this.uploadedFiles.delete(oldestId);
    }
    const id = crypto.randomUUID();
    this.uploadedFiles.set(id, {
      id,
      data: buffer,
      name,
      mimeType: mimeType || 'application/octet-stream',
      at: nowMs,
    });
    return id;
  }

  takeUploadedFiles(ids) {
    if (!Array.isArray(ids) || ids.length === 0) return [];
    const seen = new Set();
    const files = [];
    for (const id of ids) {
      if (typeof id !== 'string' || seen.has(id)) return null;
      seen.add(id);
      const entry = this.uploadedFiles.get(id);
      if (!entry) return null;
      files.push(entry);
    }
    for (const id of ids) this.uploadedFiles.delete(id);
    return files;
  }

  removeUploadedFile(id) {
    if (typeof id === 'string') this.uploadedFiles.delete(id);
  }

  clearStandbyOverlay() {
    this.localRoutes = [];
    this.localReadThreads.clear();
    this.localUnreadFrom.clear();
    this.localDismissedStoppedChildren.clear();
    this.localUserStopped.clear();
    this.localCarriedOnRuns.clear();
    this.localStartedTopics.clear();
    this.localStartingThreads.clear();
    this.localLockdownThread = null;
  }
}
