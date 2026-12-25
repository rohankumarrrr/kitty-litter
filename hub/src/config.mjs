import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

export const HUB_VERSION = '0.1.0';

export function expandHome(filePath) {
  if (!filePath) return filePath;
  if (filePath === '~') return os.homedir();
  if (filePath.startsWith('~/')) return path.join(os.homedir(), filePath.slice(2));
  return filePath;
}

export function ensurePrivateDir(dirPath, mode = 0o700) {
  fs.mkdirSync(dirPath, { recursive: true, mode });
  try {
    fs.chmodSync(dirPath, mode);
  } catch {
  }
  return dirPath;
}

export function writePrivateFileAtomic(filePath, content, mode = 0o600) {
  const dir = path.dirname(filePath);
  ensurePrivateDir(dir, 0o700);
  const tmpPath = path.join(dir, `.${path.basename(filePath)}.${process.pid}.${crypto.randomBytes(6).toString('hex')}.tmp`);
  const payload = Buffer.isBuffer(content) ? content : Buffer.from(String(content), 'utf8');
  try {
    fs.writeFileSync(tmpPath, payload, { mode });
    try {
      fs.chmodSync(tmpPath, mode);
    } catch {
    }
    fs.renameSync(tmpPath, filePath);
  } catch (error) {
    fs.rmSync(tmpPath, { force: true });
    throw error;
  }
}

export function isWritten(filePath, value) {
  try {
    writePrivateFileAtomic(filePath, JSON.stringify(value), 0o600);
    return true;
  } catch {
    return false;
  }
}

export function isRemoved(filePath) {
  try {
    fs.rmSync(filePath, { force: true });
    return true;
  } catch {
    return false;
  }
}

export function loadOrCreateBridgeToken(tokenFilePath) {
  const resolved = path.resolve(expandHome(tokenFilePath));
  if (fs.existsSync(resolved)) {
    const existing = fs.readFileSync(resolved, 'utf8').trim();
    if (existing.length >= 16) return existing;
  }
  const generated = crypto.randomBytes(32).toString('base64url');
  writePrivateFileAtomic(resolved, `${generated}\n`, 0o600);
  return generated;
}

export function parseArgs(argv = process.argv.slice(2), env = process.env) {
  const flags = new Map();
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (!arg.startsWith('--')) continue;
    const eq = arg.indexOf('=');
    if (eq > 0) {
      flags.set(arg.slice(2, eq), arg.slice(eq + 1));
      continue;
    }
    const key = arg.slice(2);
    const next = argv[i + 1];
    if (next !== undefined && !next.startsWith('--')) {
      flags.set(key, next);
      i += 1;
    } else {
      flags.set(key, 'true');
    }
  }

  const pick = (flag, envKey, fallback) => {
    if (flags.has(flag)) return flags.get(flag);
    if (env[envKey] !== undefined && env[envKey] !== '') return env[envKey];
    return fallback;
  };

  const stateDir = path.resolve(expandHome(pick('state-dir', 'SHADES_HUB_STATE_DIR', '~/.local/state/shades-hub')));
  const bridgeTokenFile = path.resolve(
    expandHome(pick('bridge-token-file', 'SHADES_HUB_BRIDGE_TOKEN_FILE', path.join(stateDir, 'bridge-token'))),
  );
  const kittensDir = path.resolve(expandHome(pick('kittens-dir', 'SHADES_HUB_KITTENS_DIR', '~/kittens')));
  const rawPort = pick('port', 'SHADES_HUB_PORT', '4798');
  const port = Number.parseInt(rawPort, 10);
  if (!Number.isInteger(port) || port < 0 || port > 65535) {
    throw new Error(`Invalid port: ${rawPort}`);
  }

  const t3Origin = pick('t3-origin', 'SHADES_HUB_T3_ORIGIN', 'http://127.0.0.1:3773').replace(/\/+$/, '');
  const parsedOrigin = new URL(t3Origin);
  if (parsedOrigin.protocol !== 'http:' && parsedOrigin.protocol !== 'https:') {
    throw new Error(`Invalid t3-origin protocol: ${parsedOrigin.protocol}`);
  }

  return {
    host: pick('host', 'SHADES_HUB_HOST', '127.0.0.1'),
    port,
    stateDir,
    t3Origin,
    t3Bin: pick('t3-bin', 'SHADES_HUB_T3_BIN', 't3'),
    bridgeTokenFile,
    kittensDir,
    help: flags.has('help') || argv.includes('-h'),
  };
}

export function screenAndMachine({ seesScreen, runsOn }) {
  const maySee = (seesScreen ?? true) === true;
  return { seesScreen: maySee, runsOn: maySee && runsOn === 'server' ? 'server' : 'mac' };
}

export function loadLocalKittens(kittensDir) {
  if (!kittensDir) return [];
  const resolved = path.resolve(expandHome(kittensDir));
  if (!fs.existsSync(resolved)) return [];
  let entries;
  try {
    entries = fs.readdirSync(resolved, { withFileTypes: true });
  } catch {
    return [];
  }
  const kittens = [];
  for (const entry of entries) {
    if (!entry.isDirectory()) continue;
    const folder = path.join(resolved, entry.name);
    const file = path.join(folder, 'kitten.json');
    if (!fs.existsSync(file)) continue;
    try {
      const profile = JSON.parse(fs.readFileSync(file, 'utf8'));
      if (typeof profile.name !== 'string' || typeof profile.role !== 'string' || typeof profile.covers !== 'string') {
        continue;
      }
      const project = typeof profile.project === 'string' && profile.project.length > 0
        ? path.resolve(folder, expandHome(profile.project))
        : folder;
      const { seesScreen, runsOn } = screenAndMachine(profile);
      const usesFallback = typeof profile.usesFallback === 'boolean' ? profile.usesFallback : false;
      const takesAttachedFiles = typeof profile.takesAttachedFiles === 'boolean' ? profile.takesAttachedFiles : false;
      kittens.push({
        id: folder,
        name: profile.name,
        role: profile.role,
        covers: profile.covers,
        folder,
        project,
        workspace: seesScreen ? project : folder,
        planned: profile.planned === true,
        color: typeof profile.color === 'string' ? profile.color : null,
        seesScreen,
        usesInbox: profile.inbox === true,
        runsOn,
        usesFallback,
        takesAttachedFiles,
        waitsForClaude: !seesScreen && !usesFallback,
        refusesAttachedFiles: !seesScreen && !takesAttachedFiles,
      });
    } catch {
    }
  }
  kittens.sort((a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: 'base' }));
  return kittens;
}
