import { EventEmitter } from 'node:events';
import fs from 'node:fs';
import { MacBridge } from '../src/bridge.mjs';
import { HubState } from '../src/state.mjs';
import { makeTempDir } from './helpers.mjs';
import { leftBehind } from './left-behind.mjs';
import { recorded } from './recorded-frames.mjs';

function ordered(value) {
  if (Array.isArray(value)) return value.map(ordered);
  if (value === null || typeof value !== 'object') return value;
  return Object.fromEntries(Object.keys(value).sort().map((key) => [key, ordered(value[key])]));
}

export function contents(snapshot) {
  return JSON.stringify({
    orderOfThreads: Object.keys(snapshot.threads),
    orderOfListed: Object.keys(snapshot.listed),
    ...ordered(JSON.parse(JSON.stringify(snapshot))),
  });
}

const markers = [...new Set(JSON.stringify(recorded).match(/\b[A-Z]+(?:-[A-Z]+)*-(?:\d+|[A-Z]+)\b/g))];

export function markersIn(text) {
  return markers.filter((words) => text.includes(words));
}

class MacSocket extends EventEmitter {
  constructor() {
    super();
    this.isOpen = true;
    this.heard = [];
  }

  says(frame) {
    this.saysText(JSON.stringify(frame));
  }

  saysText(text) {
    this.emit('received');
    this.emit('message', text);
  }

  sendJson(message) {
    this.heard.push(message);
  }

  close() {
    this.isOpen = false;
  }

  terminate() {
    this.drops();
  }

  drops() {
    if (!this.isOpen) return;
    this.isOpen = false;
    this.emit('close');
  }
}

export class Hub {
  constructor(options = {}) {
    this.dir = makeTempDir();
    this.options = options;
    this.start();
  }

  start() {
    clearInterval(this.bridge?.heartbeatTimer);
    clearTimeout(this.state?.snapshotSaveTimer);
    this.state = new HubState({ stateDir: this.dir, bridgeToken: 'made-up', ...this.options });
    this.bridge = new MacBridge({ state: this.state, ...this.options });
  }

  connect() {
    const mac = new MacSocket();
    this.bridge.attach(mac);
    return mac;
  }

  get memory() {
    return contents(this.state.snapshot);
  }

  get saved() {
    const file = this.state.snapshotPath;
    return fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, 'utf8')) : null;
  }

  get disk() {
    return this.saved ? contents(this.saved) : '';
  }

  get leftOnDisk() {
    return this.saved ? leftBehind(this.saved, this.state.snapshot) : [];
  }

  end() {
    this.bridge.stop();
    fs.rmSync(this.dir, { recursive: true, force: true });
  }
}

export function withHub(work, options) {
  const hub = new Hub(options);
  try {
    return work(hub);
  } finally {
    hub.end();
  }
}
