import crypto from 'node:crypto';
import { hashOf, isWorkingStatus, markOfWords, readAnswerId } from './answers.mjs';
import { requestsOf, shownOn } from './cards.mjs';
import {
  formatAskAnswerNote,
  formatChoiceAnswerNote,
  formatIdeaAnswerNote,
  formatManualCarryOnNote,
  isValidWorkspaceContent,
  safeAttachmentName,
  validateWorkspaceFile,
} from './requests.mjs';
import {
  isUserFacingThread,
  kittenMayReceiveFilesOnServer,
  mayReadThread,
  threadMayReceiveFiles,
} from './router.mjs';
import {
  buildMergedModel,
  canCarryOnThread,
  liveRequest,
  parsePlaceKey,
  placeKeyOfKitten,
  placeKeyOfThread,
} from './view.mjs';

const VALID_APPROVAL_DECISIONS = new Set(['accept', 'acceptForSession', 'decline']);
const VALID_CLEAR_KINDS = new Set(['shipped', 'note']);

const anotherStands = (value = '') => ({ status: 409, json: { stood: value } });

function takes(part, answer) {
  if (!Array.isArray(answer) || answer.length === 0 || !answer.every((value) => typeof value === 'string')) return false;
  if (answer.length === 1 && part.takesOwnWords && answer[0].trim()) return true;
  return (answer.length === 1 || part.picksSeveral) && new Set(answer).size === answer.length && answer.every((value) => part.values.includes(value));
}

export function answersTo(form, answers) {
  if (!form || !Array.isArray(answers) || answers.length !== form.parts.length) return null;
  if (!form.parts.every((part, index) => takes(part, answers[index]))) return null;
  return Object.fromEntries(form.parts.map((part, index) => {
    const answer = answers[index];
    return [part.key, part.picksSeveral && answer.every((value) => part.values.includes(value)) ? answer : answer[0]];
  }));
}

function makeSessionBriefs(model) {
  const active = [...model.listed.values()]
    .filter((t) => isUserFacingThread(t, { approvals: model.approvals, questions: model.questions, reports: model.reports }))
    .sort((a, b) => {
      if (Boolean(a.isWorking) !== Boolean(b.isWorking)) return a.isWorking ? -1 : 1;
      return (b.updatedAt || 0) - (a.updatedAt || 0);
    })
    .slice(0, 10);

  return active.map((t, idx) => {
    const owner = t.ownerId ? model.kittenById.get(t.ownerId) : null;
    const thread = model.threads.get(t.id);
    const lastReply = thread && mayReadThread(t, { kitten: owner, snapshot: model.snap })
      ? [...(thread.messages || [])].reverse().find((m) => m.kind === 'reply' && m.text)
      : null;
    return {
      number: idx + 1,
      id: t.id,
      title: t.title,
      project: t.projectTitle || owner?.name || null,
      projectPath: t.projectPath || null,
      repositoryKey: t.repositoryKey || null,
      status: t.status,
      model: t.model || 'Claude',
      machine: t.machine,
      isActive: Boolean(t.isWorking),
      kittenID: owner?.id || null,
      kittenName: owner?.name || null,
      lastSaid: lastReply ? lastReply.text.slice(0, 240) : null,
    };
  });
}

export class StandbyActions {
  constructor({ state, t3, router, localKittens = [], onChange = () => {}, now = () => Date.now() }) {
    this.state = state;
    this.t3 = t3;
    this.router = router;
    this.localKittens = localKittens;
    this.onChange = onChange;
    this.now = now;
    this.answering = new Map();
    this.unsure = new Map();
  }

  async perform(ask) {
    if (!ask || typeof ask !== 'object' || typeof ask.act !== 'string') {
      return { status: 400 };
    }
    if (ask.act === 'unattach') {
      if (ask.id) this.state.removeUploadedFile(ask.id);
      return { status: 204 };
    }

    const model = this.#model();

    switch (ask.act) {
      case 'send':
        return this.#handleSend(ask, model);
      case 'approval':
        return this.#handleApproval(ask);
      case 'answer':
        return this.#handleAnswer(ask);
      case 'ask':
        return this.#handleAskCard(ask, model);
      case 'choose':
        return this.#handleChooseCard(ask);
      case 'idea':
        return this.#handleIdeaCard(ask);
      case 'done':
        return this.#handleDone(ask, model);
      case 'clear':
        return this.#handleClear(ask, model);
      case 'seen':
        return this.#handleSeen(ask);
      case 'read':
        return this.#handleRead(ask, model);
      case 'unread':
        return this.#handleUnread(ask, model);
      case 'stop':
        return this.#handleStop(ask, model);
      case 'stopChildren':
        return this.#handleStopChildren(ask, model);
      case 'dismissStoppedChildren':
        return this.#handleDismissStoppedChildren(ask);
      case 'carryOn':
        return this.#handleCarryOn(ask, model);
      case 'carryOnAll':
        return this.#handleCarryOnAll(model);
      case 'routineToggle':
        return this.#handleRoutineToggle(ask, model);
      case 'routineRun':
        return this.#handleRoutineRun(ask, model);
      case 'retry':
        return this.#handleRetry(ask, model);
      default:
        return { status: 409 };
    }
  }

  async #handleSend(ask, model) {
    const words = typeof ask.text === 'string' ? ask.text.trim() : '';
    const fileIds = Array.isArray(ask.files) ? ask.files : [];
    if (!words && fileIds.length === 0) return { status: 409 };
    if (fileIds.length > 10) return { status: 409 };
    if (typeof ask.key !== 'string' || !ask.key) return { status: 409 };

    const parsed = parsePlaceKey(ask.key);

    if (parsed.kind === 'shades') {
      const files = this.state.takeUploadedFiles(fileIds);
      if (files === null) return { status: 409 };
      const sessions = makeSessionBriefs(model);
      this.router.routeMessage({ words, files, kittens: model.kittens, sessions, listed: model.listed }).catch(() => {});
      return { status: 200, json: {} };
    }

    if (parsed.kind === 'kitten') {
      const kitten = model.kittenById.get(parsed.kittenId);
      if (!kitten || kitten.planned || kitten.runsOn !== 'server') return { status: 409 };
      if (fileIds.length > 0 && !kittenMayReceiveFilesOnServer({
        kitten,
        kittens: model.kittens,
        serverSendsScreen: model.snap.serverSendsScreen === true,
      })) {
        return { status: 409 };
      }
      const files = this.state.takeUploadedFiles(fileIds);
      if (files === null) return { status: 409 };

      const topicId = `sent-${crypto.randomUUID()}`;
      const channelKey = placeKeyOfKitten(kitten.id);
      this.state.localStartingThreads.set(topicId, {
        id: topicId,
        title: words.slice(0, 60) || kitten.name,
        home: channelKey,
        ownerId: kitten.id,
        machine: 'server',
        hasYou: true,
        isStarting: true,
        updatedAt: this.now(),
        messages: [
          {
            id: `${topicId}:ask`,
            exchangeID: topicId,
            kind: 'ask',
            speaker: 'you',
            text: words,
            at: this.now(),
            isSending: true,
            files: files.map((f) => ({ name: f.name })),
          },
        ],
      });
      this.onChange();

      try {
        const started = await this.router.startServerKittenThread({ kitten, words, files, kittens: model.kittens });
        this.state.localStartedTopics.set(topicId, started.threadId);
        this.onChange();
        return { status: 200, json: { open: placeKeyOfThread(started.threadId, channelKey) } };
      } catch {
        this.state.localStartingThreads.delete(topicId);
        this.onChange();
        return { status: 409 };
      }
    }

    if (parsed.kind === 'thread' || parsed.kind === 'reply') {
      const threadId = this.state.localStartedTopics.get(parsed.threadId) || parsed.threadId;
      const thread = model.threads.get(threadId);
      const listed = model.listed.get(threadId);
      if ((!thread && !listed) || (thread?.machine || listed?.machine) !== 'server') {
        return { status: 409 };
      }
      if (fileIds.length > 0 && !threadMayReceiveFiles({
        threadId,
        title: thread?.title || listed?.title || '',
        projectPath: listed?.projectPath || null,
        repositoryKey: listed?.repositoryKey || null,
        kittens: model.kittens,
        t3: this.t3,
        listed: model.listed,
        serverSendsScreen: model.snap.serverSendsScreen === true,
      })) {
        return { status: 409 };
      }
      const files = this.state.takeUploadedFiles(fileIds);
      if (files === null) return { status: 409 };

      const uploaded = [];
      for (const file of files) {
        uploaded.push(await this.t3.uploadAttachment(file));
      }
      try {
        await this.t3.dispatchFollowUp({
          threadId,
          text: words,
          attachments: uploaded,
          followUpBehavior: model.snap.followUpBehavior,
        });
      } catch {
        return { status: 409 };
      }
      if (parsed.kind === 'reply') {
        this.state.recordReconcileAction({ kind: 'repliedReport', id: parsed.reportId, threadId });
      }
      this.t3.getThreadProjection(threadId).catch(() => {});
      this.onChange();
      return { status: 200, json: {} };
    }

    return { status: 409 };
  }

  #model(wholeReads) {
    return buildMergedModel({ state: this.state, t3: this.t3, localKittens: this.localKittens, nowMs: this.now(), wholeReads });
  }

  #settle(action) {
    this.state.recordReconcileAction(action);
    this.onChange();
    return { status: 200, json: {} };
  }

  #settleCard(kind, card, value, more = {}) {
    return this.#settle({
      kind, id: card.macID || card.id, request: card.request, threadId: card.threadID, value, pressed: shownOn(card), shown: card.macShown || card.shown, ...more,
    });
  }

  #ignoreCard(kind, card) {
    return this.#settleCard(kind, card, 'ignore', { words: markOfWords(card) });
  }

  #asShown(ask, card) {
    return card && shownOn(card) === ask.shown ? card : null;
  }

  async #reachT3(send) {
    try {
      await send();
      return null;
    } catch (error) {
      return { status: error?.rejected ? 409 : 503 };
    }
  }

  async #inTurn(threadId, answer) {
    const before = this.answering.get(threadId);
    const turn = (async () => {
      await before?.catch(() => {});
      return answer();
    })();
    this.answering.set(threadId, turn);
    try {
      return await turn;
    } finally {
      if (this.answering.get(threadId) === turn) this.answering.delete(threadId);
    }
  }

  #pressedBefore(ask) {
    this.onChange();
    const { presses } = this.state.handled();
    if (!ask.shown || !presses.has(ask.shown)) return { status: 409 };
    const value = presses.get(ask.shown);
    if (value === ask.value) return { status: 200 };
    return value === 'ignore' ? { status: 409 } : anotherStands(ask.act === 'answer' ? '' : value);
  }

  #standing({ ask, card, find, whole }) {
    const { run, mark } = readAnswerId(card.request) ?? {};
    const asking = requestsOf(card.threadID, whole);
    if (!asking.isInFull) {
      return {
        card: null,
        isComplete: false,
        isStaleShell: !this.t3.shellFresh,
      };
    }
    const answer = asking.answerTo(run, mark);
    if (answer) return answer.text === null ? { incompleteAnswer: true } : { answer };
    const listed = this.t3.threads.get(card.threadID);
    const isUpToDate = this.t3.shellFresh && asking.isUpToDateWith(listed, this.state.snapshot.listed?.[card.threadID]);
    const isAtWork = listed?.activeRunId !== null || Boolean(listed?.pendingRuntimeRequest) || isWorkingStatus(listed?.status);
    const isStillAsked = isUpToDate && !isAtWork && asking.stillAsks(run, card);
    const now = isStillAsked && this.#asShown(ask, find(this.#model(new Map([[card.threadID, whole]]))));
    return {
      card: now?.canAnswer ? now : null,
      isComplete: isUpToDate && !asking.mayHaveAnAnswer(run, mark),
      isStaleShell: !this.t3.shellFresh,
    };
  }

  #alreadyTold({ ask, kind, card, notes, answer }) {
    const [stood] = [...notes].find(([, note]) => note === answer.text) || [];
    const settled = this.#settleCard(kind, card, stood || 'ignore');
    return stood === ask.value ? settled : anotherStands(stood);
  }

  #unsureKey(kind, ask) {
    return ask?.id && ask?.shown ? JSON.stringify([kind, ask.id, ask.shown]) : null;
  }

  async #answerCard({ ask, kind, find, notesOf }) {
    const key = this.#unsureKey(kind, ask);
    const unsure = key ? this.unsure.get(key) : null;
    const card = this.#asShown(ask, find(this.#model())) || unsure;
    if (!card) return this.#pressedBefore(ask);
    if (ask.value === 'ignore') {
      return this.#inTurn(card.threadID, () => this.#ignoreInTurn({ ask, kind, find, notesOf }));
    }
    if (!notesOf(card).has(ask.value)) return { status: 409 };
    if (!card.canAnswer && !unsure) {
      const canCheckWorking = card.machine === 'server'
        && !card.ask?.readFromWords
        && !card.change
        && Array.isArray(this.state.snapshot.waiting?.settled)
        && Boolean(this.t3.threads.get(card.threadID)?.activeRunId);
      if (!canCheckWorking) return { status: 409 };
      return this.#inTurn(card.threadID, () => this.#checkAlreadyAnswered({ ask, kind, card, find, notesOf }));
    }
    return this.#inTurn(card.threadID, () => this.#sendAnswer({ ask, kind, card, find, notesOf }));
  }

  async #ignoreInTurn({ ask, kind, find, notesOf }) {
    const key = this.#unsureKey(kind, ask);
    const unsure = key ? this.unsure.get(key) : null;
    const current = this.#asShown(ask, find(this.#model())) || unsure;
    if (!current) return this.#pressedBefore(ask);
    if (!unsure) return this.#ignoreCard(kind, current);
    let standing = null;
    const trouble = await this.#reachT3(async () => {
      standing = this.#standing({ ask, card: current, find, whole: await this.t3.getWholeThread(current.threadID) });
    });
    if (trouble || standing.incompleteAnswer) return { status: 503 };
    if (standing.answer) {
      if (key) this.unsure.delete(key);
      return this.#alreadyTold({ ask, kind, card: current, notes: notesOf(current), answer: standing.answer });
    }
    if (!standing.isComplete) return { status: 503 };
    if (key) this.unsure.delete(key);
    return this.#ignoreCard(kind, current);
  }

  async #checkAlreadyAnswered({ ask, kind, card, find, notesOf }) {
    let standing = null;
    const trouble = await this.#reachT3(async () => {
      standing = this.#standing({ ask, card, find, whole: await this.t3.getWholeThread(card.threadID) });
    });
    if (trouble) return { status: 409 };
    if (standing.incompleteAnswer) return { status: 503 };
    if (standing.answer) return this.#alreadyTold({ ask, kind, card, notes: notesOf(card), answer: standing.answer });
    return { status: 409 };
  }

  async #sendAnswer({ ask, kind, card, find, notesOf }) {
    const { threadID: threadId, request } = card;
    const key = this.#unsureKey(kind, ask);
    let standing = null;
    let hasTried = false;
    let isTaken = false;
    const lookAt = (whole) => { standing = this.#standing({ ask, card, find, whole }); };
    const trouble = await this.#reachT3(async () => {
      isTaken = await this.t3.answerCard({
        threadId,
        request,
        followUpBehavior: this.state.snapshot.followUpBehavior,
        answerTo: (whole) => {
          lookAt(whole);
          hasTried = hasTried || Boolean(standing.card);
          return standing.card && notesOf(standing.card).get(ask.value);
        },
        lastRefused: this.state.refusedTries(request),
        noteRefused: (number) => this.state.noteRefusedTry(request, number),
      });
    });
    if (!hasTried && !standing) return { status: 503 };
    if (hasTried && await this.#reachT3(async () => lookAt(await this.t3.getWholeThread(threadId)))) {
      if (key) this.unsure.set(key, card);
      return { status: 503 };
    }
    if (standing.answer) {
      if (key) this.unsure.delete(key);
      return this.#alreadyTold({ ask, kind, card, notes: notesOf(card), answer: standing.answer });
    }
    if (standing.incompleteAnswer) {
      if ((isTaken || hasTried) && key) this.unsure.set(key, card);
      return { status: 503 };
    }
    if (hasTried && ((trouble && trouble.status !== 409) || isTaken || !standing.isComplete)) {
      if (key) this.unsure.set(key, card);
      return { status: 503 };
    }
    if (!hasTried && !standing.isComplete) {
      if ((key && this.unsure.has(key)) || standing.isStaleShell) return { status: 503 };
      return trouble || this.#pressedBefore(ask);
    }
    if (key) this.unsure.delete(key);
    if (trouble) return trouble;
    return this.#pressedBefore(ask);
  }

  #settleRequest(ask, { threadID }) {
    return this.#settle({ kind: 'ignoreApproval', id: ask.id, threadId: threadID, value: ask.value, pressed: ask.shown, shown: ask.shown });
  }

  async #respond({ ask, answersOf }) {
    return this.#inTurn(ask.id, async () => {
      let answered = null;
      const trouble = await this.#reachT3(() => this.t3.answerRequest(ask.id, ({ shell, item }) => {
        const card = this.#asShown(ask, liveRequest(shell, item, { state: this.state, t3: this.t3, localKittens: this.localKittens, nowMs: this.now() }));
        const answer = card?.canAnswer && !card.isHandled && answersOf(card);
        answered = answer ? card : null;
        return answer;
      }));
      if (trouble) return trouble;
      return answered ? this.#settleRequest(ask, answered) : this.#pressedBefore(ask);
    });
  }

  async #handleApproval(ask) {
    if (ask.value === 'ignore') {
      return this.#inTurn(ask.id, () => {
        const card = this.#asShown(ask, this.#model().approvals.find((request) => request.id === ask.id));
        return card ? this.#settleRequest(ask, card) : this.#pressedBefore(ask);
      });
    }
    return this.#respond({
      ask,
      answersOf: ({ kind }) => {
        const isOffered = VALID_APPROVAL_DECISIONS.has(ask.value) && !(ask.value === 'acceptForSession' && (kind === 'permission' || kind === 'mcp-elicitation'));
        return isOffered && { decision: ask.value };
      },
    });
  }

  async #handleAnswer(ask) {
    return this.#respond({
      ask: { ...ask, value: hashOf([JSON.stringify(ask.answers ?? null)]) },
      answersOf: ({ form }) => {
        const answers = answersTo(form, ask.answers);
        return answers && { answers };
      },
    });
  }

  async #handleAskCard(ask, model) {
    if (!['accept', 'decline', 'ignore'].includes(ask.value)) return { status: 409 };
    if (model.reports.some((r) => r.id === ask.id && r.change)) {
      const change = this.#asShown(ask, model.reports.find((r) => r.id === ask.id));
      if (!change || ask.value !== 'ignore') return { status: 409 };
      return this.#inTurn(change.threadID, () => {
        const current = this.#asShown(ask, this.#model().reports.find((r) => r.id === ask.id && r.change));
        return current ? this.#ignoreCard('dismissChange', current) : this.#pressedBefore(ask);
      });
    }
    return this.#answerCard({
      ask,
      kind: 'ignoreAsk',
      find: (from) => from.reports.find((r) => r.id === ask.id && r.ask),
      notesOf: (card) => new Map(['accept', 'decline'].map((value) => [value, formatAskAnswerNote(card.ask, value === 'accept')])),
    });
  }

  async #handleChooseCard(ask) {
    return this.#answerCard({
      ask: { ...ask, value: String(ask.value) },
      kind: 'ignoreChoose',
      find: (from) => from.reports.find((r) => r.id === ask.id && r.choice),
      notesOf: ({ choice }) => new Map(choice.options.map((_, index) => [String(index), formatChoiceAnswerNote(choice, index)])),
    });
  }

  async #handleIdeaCard(ask) {
    if (!['do', 'later', 'no'].includes(ask.value)) return { status: 409 };
    return this.#answerCard({
      ask,
      kind: 'ideaAction',
      find: (from) => from.ideas.find((i) => i.id === ask.id),
      notesOf: ({ idea }) => new Map(['do', 'later', 'no'].map((value) => [value, formatIdeaAnswerNote(idea, value)])),
    });
  }

  async #handleDone(ask, model) {
    const entry = this.#asShown(ask, model.reports.find((r) => r.id === ask.id && r.kind === 'decision' && !r.change && !r.ask && !r.choice));
    if (!entry) return this.#pressedBefore(ask);
    return this.#settleCard('doneReport', entry);
  }

  async #handleClear(ask, { reports }) {
    if (!VALID_CLEAR_KINDS.has(ask.kind)) return { status: 409 };
    const rows = reports.filter(({ kind }) => kind === ask.kind).map(({ id, shown }) => ({ id, shown }));
    return this.#settle({ kind: 'clearInbox', inboxKind: ask.kind, rows });
  }

  async #handleSeen(ask) {
    if (typeof ask.key !== 'string') return { status: 409 };
    const parsed = parsePlaceKey(ask.key);
    if (parsed.kind === 'thread' || parsed.kind === 'reply') {
      const threadId = this.state.localStartedTopics.get(parsed.threadId) || parsed.threadId;
      this.state.localReadThreads.add(threadId);
      this.state.localUnreadFrom.delete(threadId);
      this.state.recordReconcileAction({ kind: 'seen', threadId });
      this.onChange();
      return { status: 200, json: {} };
    }
    return { status: 200, json: {} };
  }

  async #handleRead(ask, model) {
    if (typeof ask.key !== 'string') return { status: 409 };
    const parsed = parsePlaceKey(ask.key);
    let ids = [];
    if (parsed.kind === 'kitten') {
      ids = [...model.unreadSet].filter((id) => model.threads.get(id)?.ownerId === parsed.kittenId);
    } else if (parsed.kind === 'threads') {
      ids = [...model.unreadSet].filter((id) => model.threads.get(id)?.hasYou);
    } else {
      return { status: 409 };
    }
    if (ids.length === 0) return { status: 409 };
    for (const id of ids) {
      this.state.localReadThreads.add(id);
      this.state.localUnreadFrom.delete(id);
    }
    this.state.recordReconcileAction({ kind: 'markRead', threadIds: ids });
    this.onChange();
    return { status: 200, json: {} };
  }

  async #handleUnread(ask, model) {
    if (typeof ask.key !== 'string' || typeof ask.id !== 'string') return { status: 409 };
    const parsed = parsePlaceKey(ask.key);
    if (parsed.kind !== 'thread' && parsed.kind !== 'reply') return { status: 409 };
    const threadId = this.state.localStartedTopics.get(parsed.threadId) || parsed.threadId;
    const thread = model.threads.get(threadId);
    if (!thread || !(thread.messages || []).some((m) => m.id === ask.id)) return { status: 409 };
    this.state.localReadThreads.delete(threadId);
    this.state.localUnreadFrom.set(threadId, ask.id);
    this.state.recordReconcileAction({ kind: 'markUnread', threadId, fromId: ask.id });
    this.onChange();
    return { status: 200, json: {} };
  }

  async #handleStop(ask, model) {
    const parsed = typeof ask.key === 'string' ? parsePlaceKey(ask.key) : null;
    const threadId = ask.id || parsed?.threadId;
    if (!threadId) return { status: 409 };
    const entry = model.listed.get(threadId);
    if (!entry || entry.machine !== 'server') return { status: 409 };
    const runId = entry.activeRunID || entry.lastRunID;
    if (!runId) return { status: 409 };
    this.state.localUserStopped.set(threadId, runId);
    try {
      await this.t3.interruptRun({ threadId, runId });
      this.onChange();
      return { status: 200, json: {} };
    } catch {
      this.state.localUserStopped.delete(threadId);
      return { status: 409 };
    }
  }

  async #handleStopChildren(ask, model) {
    const ids = Array.isArray(ask.ids) ? ask.ids : [];
    const valid = ids.filter((id) => {
      const entry = model.listed.get(id);
      return entry && entry.machine === 'server' && (entry.activeRunID || entry.lastRunID);
    });
    if (valid.length === 0) return { status: 409 };
    for (const id of valid) {
      const entry = model.listed.get(id);
      const runId = entry.activeRunID || entry.lastRunID;
      this.state.localUserStopped.set(id, runId);
      await this.t3.interruptRun({ threadId: id, runId }).catch(() => {});
    }
    this.onChange();
    return { status: 200, json: {} };
  }

  async #handleDismissStoppedChildren(ask) {
    if (!ask.id) return { status: 409 };
    this.state.localDismissedStoppedChildren.add(ask.id);
    this.onChange();
    return { status: 200, json: {} };
  }

  async #carryOnOne(threadId, model) {
    if (!canCarryOnThread(threadId, model)) return false;
    const entry = model.listed.get(threadId);
    const runId = entry.lastRunID || 'latest';
    const runKey = `${threadId}:${runId}`;
    if (this.state.localCarriedOnRuns.has(runKey)) return false;
    this.state.localCarriedOnRuns.add(runKey);
    const messageId = `shades-continue:${runId}:${crypto.randomUUID()}`;
    const note = formatManualCarryOnNote();
    try {
      await this.t3.dispatchMessage({
        threadId,
        text: note,
        createdBy: 'agent',
        messageId,
        commandId: messageId,
        manualContinuationOfRunId: entry.lastRunID || null,
      });
      return true;
    } catch {
      if (entry.status !== 'failed') {
        this.state.localCarriedOnRuns.delete(runKey);
        return false;
      }
      try {
        const retryId = `shades-continue:${runId}:${crypto.randomUUID()}`;
        await this.t3.dispatchMessage({
          threadId,
          text: note,
          createdBy: 'agent',
          messageId: retryId,
          commandId: retryId,
        });
        return true;
      } catch {
        this.state.localCarriedOnRuns.delete(runKey);
        return false;
      }
    }
  }

  async #handleCarryOn(ask, model) {
    const parsed = typeof ask.key === 'string' ? parsePlaceKey(ask.key) : null;
    const threadId = ask.id || parsed?.threadId;
    if (!threadId) return { status: 409 };
    const ok = await this.#carryOnOne(threadId, model);
    if (!ok) return { status: 409 };
    this.onChange();
    return { status: 200, json: {} };
  }

  async #handleCarryOnAll(model) {
    const eligible = [...model.listed.values()].filter((t) => canCarryOnThread(t.id, model));
    if (eligible.length < 2) return { status: 409 };
    for (const t of eligible) {
      await this.#carryOnOne(t.id, model);
    }
    this.onChange();
    return { status: 200, json: {} };
  }

  async #handleRoutineToggle(ask, model) {
    if (typeof ask.id !== 'string' || typeof ask.enabled !== 'boolean') return { status: 409 };
    const rawId = ask.id.startsWith('server:') ? ask.id.slice('server:'.length) : ask.id;
    if (ask.id.startsWith('mac:')) return { status: 409 };
    const task = model.schedules.find((s) => s.machine === 'server' && s.id === rawId);
    if (!task) return { status: 409 };
    await this.t3.setScheduledTaskEnabled(task.id, ask.enabled);
    this.onChange();
    return { status: 200, json: {} };
  }

  async #handleRoutineRun(ask, model) {
    if (typeof ask.id !== 'string') return { status: 409 };
    const rawId = ask.id.startsWith('server:') ? ask.id.slice('server:'.length) : ask.id;
    if (ask.id.startsWith('mac:')) return { status: 409 };
    const task = model.schedules.find((s) => s.machine === 'server' && s.id === rawId);
    if (!task) return { status: 409 };
    await this.t3.runScheduledTaskNow(task.id);
    this.onChange();
    return { status: 200, json: {} };
  }

  async #handleRetry(ask, model) {
    if (typeof ask.id !== 'string') return { status: 409 };
    if (ask.id.startsWith('route-ask:') && ask.id.endsWith(':ask')) {
      const routeId = ask.id.slice('route-ask:'.length, -':ask'.length);
      const route = model.shadesRoutes.find((r) => r.id === routeId && r.kind === 'failed' && !r.hasFiles);
      if (!route) return { status: 409 };
      const sessions = makeSessionBriefs(model);
      this.router.routeMessage({ words: route.asked, files: [], kittens: model.kittens, sessions }).catch(() => {});
      return { status: 200, json: {} };
    }
    return { status: 409 };
  }

  async search(wordsRaw) {
    const query = String(wordsRaw || '').trim();
    if (query.length < 2) return { found: [], more: false };
    const terms = query.toLowerCase().split(/\s+/).filter(Boolean);
    const model = this.#model();

    let serverHitIds = [];
    if (this.t3.connected) {
      try {
        serverHitIds = await this.t3.searchThreads(query, 30);
      } catch {
      }
    }

    const found = [];
    const seenKeys = new Set();

    const addHit = (thread, msg, text) => {
      const lower = text.toLowerCase();
      if (!terms.every((t) => lower.includes(t))) return;
      const firstPos = lower.indexOf(terms[0]);
      const start = Math.max(0, firstPos - 40);
      const snippet = text.slice(start, start + 180);
      const marks = [];
      const snippetLower = snippet.toLowerCase();
      for (const term of terms) {
        const idx = snippetLower.indexOf(term);
        if (idx >= 0) marks.push([idx, term.length]);
      }
      marks.sort((a, b) => a[0] - b[0]);

      const owner = thread.ownerId ? model.kittenById.get(thread.ownerId) : null;
      const home = owner ? placeKeyOfKitten(owner.id) : 'threads';
      const open = placeKeyOfThread(thread.id, home);
      const hitId = msg ? msg.id : `${thread.id}:title`;
      const dedupeKey = `${open}:${hitId}`;
      if (seenKeys.has(dedupeKey)) return;
      seenKeys.add(dedupeKey);
      found.push({
        id: hitId,
        open,
        name: owner?.name || thread.title || 'Thread',
        detail: thread.title || '',
        text: snippet,
        marks,
        at: msg?.at || thread.updatedAt || 0,
      });
    };

    for (const thread of model.threads.values()) {
      for (const msg of thread.messages || []) {
        if (msg.text) addHit(thread, msg, msg.text);
      }
      if (thread.title) addHit(thread, null, thread.title);
    }

    for (const hitThreadId of serverHitIds) {
      const thread = model.threads.get(hitThreadId);
      const listed = model.listed.get(hitThreadId);
      if (!thread && !listed) continue;
      const owner = (thread?.ownerId || listed?.ownerId)
        ? model.kittenById.get(thread?.ownerId || listed?.ownerId)
        : null;
      const home = owner ? placeKeyOfKitten(owner.id) : 'threads';
      const open = placeKeyOfThread(hitThreadId, home);
      if ([...seenKeys].some((k) => k.startsWith(`${open}:`))) continue;
      found.push({
        id: `${hitThreadId}:match`,
        open,
        name: owner?.name || listed?.title || 'Thread',
        detail: listed?.title || '',
        text: listed?.title || query,
        marks: [],
        at: listed?.updatedAt || 0,
      });
    }

    found.sort((a, b) => b.at - a.at);
    const limit = 20;
    const more = found.length > limit;
    return {
      found: found.slice(0, limit).map(({ id, open, name, detail, text, marks }) => ({ id, open, name, detail, text, marks })),
      more,
    };
  }

  async workspaceFile({ thread: threadId, path: rawPath }) {
    if (typeof threadId !== 'string' || !threadId) return { status: 400 };
    const ref = validateWorkspaceFile(rawPath);
    if (!ref) return { status: 400 };

    const model = this.#model();
    const thread = model.threads.get(threadId);
    if (!thread || !thread.ownerId || !model.kittenById.has(thread.ownerId)) {
      return { status: 403 };
    }
    if (thread.machine !== 'server') {
      return { status: 404 };
    }
    const referenced = (thread.messages || []).some(
      (m) => m.kind === 'reply' && (m.allWorkspaceFiles || m.workspaceFiles || []).some((f) => f.path === ref.path),
    );
    if (!referenced) return { status: 404 };

    const data = await this.t3.readWorkspaceFile(threadId, ref);
    if (!data || !isValidWorkspaceContent(data, ref)) return { status: 404 };
    return {
      status: 200,
      contentType: ref.contentType,
      body: data,
      filename: safeAttachmentName(ref.name, ref),
    };
  }
}
