import { hides } from './hidden.mjs';
import { stripScreenBlocks } from './t3.mjs';

const TEXT_MAX_BYTES = 5 * 1024 * 1024;
const IMAGE_MAX_BYTES = 10 * 1024 * 1024;

const WORKSPACE_KINDS = {
  pdf: { kind: 'pdf', ext: 'pdf', label: 'PDF', mediaType: 'application/pdf', contentType: 'application/pdf', maxBytes: 25 * 1024 * 1024 },
  md: { kind: 'markdown', ext: 'md', label: 'Markdown', mediaType: 'text/markdown', contentType: 'text/markdown; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  markdown: { kind: 'markdown', ext: 'markdown', label: 'Markdown', mediaType: 'text/markdown', contentType: 'text/markdown; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  txt: { kind: 'text', ext: 'txt', label: 'Text', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  csv: { kind: 'csv', ext: 'csv', label: 'CSV', mediaType: 'text/csv', contentType: 'text/csv; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  tsv: { kind: 'tsv', ext: 'tsv', label: 'TSV', mediaType: 'text/tab-separated-values', contentType: 'text/tab-separated-values; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  json: { kind: 'json', ext: 'json', label: 'JSON', mediaType: 'application/json', contentType: 'application/json; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  jsonl: { kind: 'jsonl', ext: 'jsonl', label: 'JSONL', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  ndjson: { kind: 'jsonl', ext: 'ndjson', label: 'JSONL', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  yaml: { kind: 'yaml', ext: 'yaml', label: 'YAML', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  yml: { kind: 'yaml', ext: 'yml', label: 'YAML', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  toml: { kind: 'toml', ext: 'toml', label: 'TOML', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  xml: { kind: 'xml', ext: 'xml', label: 'XML', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  html: { kind: 'html', ext: 'html', label: 'HTML', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  htm: { kind: 'html', ext: 'htm', label: 'HTML', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  css: { kind: 'css', ext: 'css', label: 'CSS', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  js: { kind: 'javascript', ext: 'js', label: 'JavaScript', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  jsx: { kind: 'javascript', ext: 'jsx', label: 'JavaScript', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  ts: { kind: 'typescript', ext: 'ts', label: 'TypeScript', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  tsx: { kind: 'typescript', ext: 'tsx', label: 'TypeScript', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  py: { kind: 'python', ext: 'py', label: 'Python', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  swift: { kind: 'swift', ext: 'swift', label: 'Swift', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  sh: { kind: 'shell', ext: 'sh', label: 'Shell', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  zsh: { kind: 'shell', ext: 'zsh', label: 'Shell', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  bash: { kind: 'shell', ext: 'bash', label: 'Shell', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  sql: { kind: 'sql', ext: 'sql', label: 'SQL', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  log: { kind: 'log', ext: 'log', label: 'Log', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  tex: { kind: 'latex', ext: 'tex', label: 'LaTeX', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  bib: { kind: 'bibtex', ext: 'bib', label: 'BibTeX', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  rtf: { kind: 'rtf', ext: 'rtf', label: 'RTF', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  rst: { kind: 'rst', ext: 'rst', label: 'reST', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  plist: { kind: 'plist', ext: 'plist', label: 'Plist', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  ini: { kind: 'config', ext: 'ini', label: 'Config', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  cfg: { kind: 'config', ext: 'cfg', label: 'Config', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  conf: { kind: 'config', ext: 'conf', label: 'Config', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  diff: { kind: 'diff', ext: 'diff', label: 'Diff', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  patch: { kind: 'diff', ext: 'patch', label: 'Diff', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  c: { kind: 'c', ext: 'c', label: 'C', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  h: { kind: 'c', ext: 'h', label: 'C', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  cpp: { kind: 'cpp', ext: 'cpp', label: 'C++', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  cc: { kind: 'cpp', ext: 'cc', label: 'C++', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  hpp: { kind: 'cpp', ext: 'hpp', label: 'C++', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  go: { kind: 'go', ext: 'go', label: 'Go', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  rs: { kind: 'rust', ext: 'rs', label: 'Rust', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  rb: { kind: 'ruby', ext: 'rb', label: 'Ruby', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  java: { kind: 'java', ext: 'java', label: 'Java', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  kt: { kind: 'kotlin', ext: 'kt', label: 'Kotlin', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  m: { kind: 'objc', ext: 'm', label: 'Objective-C', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  mm: { kind: 'objc', ext: 'mm', label: 'Objective-C', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  svg: { kind: 'svg', ext: 'svg', label: 'SVG', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: TEXT_MAX_BYTES },
  png: { kind: 'image', ext: 'png', label: 'Image', mediaType: 'image/png', contentType: 'image/png', maxBytes: IMAGE_MAX_BYTES },
  jpg: { kind: 'image', ext: 'jpg', label: 'Image', mediaType: 'image/jpeg', contentType: 'image/jpeg', maxBytes: IMAGE_MAX_BYTES },
  jpeg: { kind: 'image', ext: 'jpeg', label: 'Image', mediaType: 'image/jpeg', contentType: 'image/jpeg', maxBytes: IMAGE_MAX_BYTES },
  gif: { kind: 'image', ext: 'gif', label: 'Image', mediaType: 'image/gif', contentType: 'image/gif', maxBytes: IMAGE_MAX_BYTES },
  webp: { kind: 'image', ext: 'webp', label: 'Image', mediaType: 'image/webp', contentType: 'image/webp', maxBytes: IMAGE_MAX_BYTES },
  heic: { kind: 'image', ext: 'heic', label: 'Image', mediaType: 'image/heic', contentType: 'image/heic', maxBytes: IMAGE_MAX_BYTES },
};

const BLOCKED_EXTENSIONS = new Set([
  'action', 'app', 'applescript', 'bat', 'cmd', 'com', 'command', 'cpl',
  'desktop', 'dmg', 'exe', 'fileloc', 'hta', 'img', 'inetloc', 'iso',
  'jar', 'jnlp', 'kext', 'lnk', 'mobileconfig', 'mpkg', 'msi', 'pif',
  'pkg', 'plugin', 'prefpane', 'qlgenerator', 'reg', 'scpt', 'scptd',
  'scr', 'sparsebundle', 'sparseimage', 'terminal', 'tool', 'url',
  'vbe', 'vbs', 'webloc', 'workflow', 'xip',
]);

const BARE_DOC_EXTENSIONS = new Set(['pdf', 'md', 'markdown', 'csv', 'tsv', 'tex', 'bib', 'rtf']);
const OTHER_FILE_EXTENSIONS = new Set([
  'aac', 'bmp', 'doc', 'docx', 'epub', 'heif', 'ipynb', 'm4a', 'm4v',
  'mov', 'mp3', 'mp4', 'odp', 'ods', 'odt', 'ppt', 'pptx', 'tif',
  'tiff', 'wav', 'xls', 'xlsx', 'zip',
]);
const DOMAIN_TLDS = new Set(['ai', 'app', 'cloud', 'co', 'codes', 'com', 'dev', 'edu', 'gov', 'io', 'net', 'org', 'sh', 'so', 'tech', 'xyz']);
const SHELL_COMMANDS = new Set([
  'awk', 'bash', 'cat', 'cd', 'chmod', 'chown', 'code', 'cp', 'curl',
  'diff', 'echo', 'find', 'git', 'grep', 'head', 'less', 'ln', 'ls',
  'lualatex', 'make', 'mkdir', 'mv', 'nano', 'node', 'npm', 'open',
  'pandoc', 'pdflatex', 'pip', 'pip3', 'pnpm', 'python', 'python3',
  'rg', 'rm', 'sed', 'sh', 'swift', 'tail', 'tar', 'touch', 'unzip',
  'vi', 'vim', 'wget', 'xelatex', 'yarn', 'zip', 'zsh',
]);

const MAX_PATH_BYTES = 1024;
const MAX_RAW_PATH_BYTES = 2048;
const MAX_FILES_PER_MESSAGE = 32;
const MAX_BLOCK_BYTES = 64_000;
const REQUEST_KEYS = new Set([
  'file', 'replace', 'with', 'create', 'ask', 'choose', 'options', 'idea', 'size', 'why', 'withdraw', 'needs',
]);
const OPTION_KEYS = new Set(['label', 'does']);
const SETTINGS_TOUCH_RE = /(\.claude\/settings(?:\.local)?\.json|kitten\.json|seesScreen|screen\s*block|takesAttachedFiles)/i;
const SETTINGS_FILE_PATTERNS = [
  String.raw`\.claude\b`,
  String.raw`\bsettings(\.local)?\.json\b`,
  String.raw`\bkitten\.json\b`,
  String.raw`\.mcp\.json\b`,
  String.raw`\bsees[-_\s]*screen\b`,
  String.raw`\bscreen[-_\s]*block\b`,
  String.raw`\buses[-_\s]*fallback\b`,
  String.raw`\btakes[-_\s]*attached[-_\s]*files\b`,
  String.raw`\bauto[-_\s]*allow[-_\s]*bash[-_\s]*if[-_\s]*sandboxed\b`,
  String.raw`\ballow[-_\s]*unsandboxed[-_\s]*commands\b`,
  String.raw`\bsandbox\s*[.\-_\s]\s*enabled\b`,
  String.raw`\bfail[-_\s]*if[-_\s]*unavailable\b`,
  String.raw`\bpermissions\s*[.\-_\s]\s*(deny|allow)\b`,
  String.raw`\b(pre|post)[-_\s]*tool[-_\s]*use\b`,
  String.raw`\bthread[-_\s]*read[-_\s]*filter\b`,
  String.raw`\bmcp[-_]*t3[-_]*code[-_]*t3[-_]*(thread[-_]*search|thread[-_]*transfer|queue)\b`,
  String.raw`\.t3/(userdata|scratch)\b`,
  String.raw`\.codex\b`,
  String.raw`shades/captures\b`,
];
const SETTINGS_FILE_RES = SETTINGS_FILE_PATTERNS.map((source) => new RegExp(source, 'i'));

function touchesSettingsFiles(text) {
  const plain = text.normalize('NFKC').replace(/[\u2010-\u2015\u2212]/g, '-').replace(/[*_`~"'\\]/g, '');
  return SETTINGS_TOUCH_RE.test(text) || SETTINGS_FILE_RES.some((re) => re.test(plain));
}

const GRAPHEMES = new Intl.Segmenter(undefined, { granularity: 'grapheme' });
const lettersOf = (text) => Array.from(GRAPHEMES.segment(text), (part) => part.segment);

const IDEA_LIMIT = 300;
const CLIPPED_FINGERPRINT_LENGTH = 200;

function clipped(text, limit) {
  const letters = lettersOf(text);
  return letters.length > limit ? `${letters.slice(0, limit - 1).join('')}…` : text;
}

const wasClipped = (text, limit) => text.endsWith('…') && lettersOf(text).length === limit;

const inSmallLetters = (text) => Array.from(text, (letter) => letter.toLowerCase()).join('');

const wordsOf = (text) => inSmallLetters(text.normalize('NFKC')).split(/[^\p{L}\p{M}\p{N}]+/u).filter(Boolean);

export function fingerprintOf(written) {
  const idea = clipped(written, IDEA_LIMIT);
  const words = wordsOf(idea);
  if (!wasClipped(idea, IDEA_LIMIT)) return words.join(' ');
  const opening = [];
  for (const word of words.slice(0, -1)) {
    if (lettersOf([...opening, word].join(' ')).length > CLIPPED_FINGERPRINT_LENGTH) break;
    opening.push(word);
  }
  if (opening.length > 0) return opening.join(' ');
  return words[0] ? lettersOf(words[0]).slice(0, CLIPPED_FINGERPRINT_LENGTH).join('') : '';
}

function clippedPrefixMatches(clippedIdea, clippedWords, otherWords) {
  if (clippedWords.length === 0 || otherWords.length === 0) return false;
  const prefix = clippedWords.slice(0, -1);
  if (prefix.length > 0) {
    return otherWords.length >= prefix.length && prefix.every((word, index) => otherWords[index] === word);
  }
  const beforeEllipsis = lettersOf(clippedIdea).at(-2) ?? '';
  const cutMidWord = wordsOf(beforeEllipsis).length > 0;
  if (!cutMidWord) return otherWords[0] === clippedWords[0];
  const first = lettersOf(clippedWords[0]);
  const other = lettersOf(otherWords[0]);
  return other.length >= first.length && first.every((letter, index) => other[index] === letter);
}

export function isTheSameIdea(one, other) {
  const [first, second] = [clipped(one, IDEA_LIMIT), clipped(other, IDEA_LIMIT)];
  const [firstPrint, secondPrint] = [fingerprintOf(first), fingerprintOf(second)];
  if (!firstPrint || !secondPrint) return false;
  if (firstPrint === secondPrint) return true;
  const [firstWords, secondWords] = [wordsOf(first), wordsOf(second)];
  return (wasClipped(first, IDEA_LIMIT) && clippedPrefixMatches(first, firstWords, secondWords))
    || (wasClipped(second, IDEA_LIMIT) && clippedPrefixMatches(second, secondWords, firstWords));
}

const EDGES = /^[\t\p{Zs}]+|[\t\p{Zs}]+$/gu;

function oneLine(text) {
  return text.split(/[\r\n]+/).filter(Boolean).join(' ').replace(EDGES, '');
}

export function validateWorkspaceFile(raw) {
  if (typeof raw !== 'string' || raw.length === 0) return null;
  if (Buffer.byteLength(raw, 'utf8') > MAX_PATH_BYTES) return null;
  if (raw !== raw.trim()) return null;
  if (raw.startsWith('/') || raw.startsWith('~')) return null;
  for (const ch of raw) {
    const code = ch.codePointAt(0);
    if (code < 0x20 || code === 0x7f) return null;
    if (ch === '\\' || ch === ':' || ch === '%' || ch === '?' || ch === '#') return null;
  }
  const normalized = raw.startsWith('./') ? raw.slice(2) : raw;
  if (!normalized) return null;
  const segments = normalized.split('/');
  if (segments.length === 0) return null;
  for (const seg of segments) {
    if (!seg || seg === '.' || seg === '..' || seg === '~') return null;
    if (seg.startsWith('.')) return null;
    if (seg !== seg.trim()) return null;
  }
  const name = segments[segments.length - 1];
  const dot = name.lastIndexOf('.');
  if (dot <= 0 || dot === name.length - 1) return null;
  const ext = name.slice(dot + 1).toLowerCase();
  if (!/^[a-z0-9]{1,16}$/.test(ext) || BLOCKED_EXTENSIONS.has(ext)) return null;
  const info = WORKSPACE_KINDS[ext] || {
    kind: 'other',
    ext,
    label: ext.toUpperCase(),
    mediaType: 'application/octet-stream',
    contentType: 'application/octet-stream',
    maxBytes: IMAGE_MAX_BYTES,
  };
  const slash = normalized.lastIndexOf('/');
  return {
    path: normalized,
    name,
    folder: slash > 0 ? normalized.slice(0, slash) : null,
    ...info,
  };
}

function safePercentDecode(raw) {
  if (!raw.includes('%')) return raw;
  const bytes = [];
  const src = Buffer.from(raw, 'utf8');
  for (let i = 0; i < src.length; i += 1) {
    if (src[i] === 0x25) {
      if (i + 2 >= src.length) return null;
      const hex = src.subarray(i + 1, i + 3).toString('ascii');
      if (!/^[0-9a-fA-F]{2}$/.test(hex)) return null;
      const val = Number.parseInt(hex, 16);
      if (val < 0x20 || val === 0x7f || val === 0x2f || val === 0x5c) return null;
      bytes.push(val);
      i += 2;
    } else {
      bytes.push(src[i]);
    }
  }
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(Uint8Array.from(bytes));
  } catch {
    return null;
  }
}

function stripLineColumnSuffix(path) {
  const m = /^(.*?)(?::\d+(?::\d+|-\d+)?)$/.exec(path);
  return m && m[1] ? m[1] : path;
}

function homeRelativeSuffix(absPath) {
  const parts = absPath.slice(1).split('/');
  if (parts.length < 2) return null;
  if (parts[0] !== 'Users' && parts[0] !== 'home') return null;
  if (!parts[1] || parts[1].startsWith('.')) return null;
  return { suffix: parts.slice(2).join('/'), isLinuxHome: parts[0] === 'home' };
}

function prepareWorkspaceRoots(roots) {
  const seen = new Set();
  const out = [];
  for (const raw of roots || []) {
    if (typeof raw !== 'string') continue;
    let root = raw.trim();
    while (root.length > 1 && root.endsWith('/')) root = root.slice(0, -1);
    if (!root.startsWith('/') || root.length <= 1) continue;
    const segs = root.slice(1).split('/');
    if (segs.some((s) => !s || s === '.' || s === '..')) continue;
    if (seen.has(root)) continue;
    seen.add(root);
    if (out.some((earlier) => root.startsWith(`${earlier.exact}/`))) continue;
    const home = homeRelativeSuffix(root);
    if (home && !home.suffix) continue;
    out.push({ exact: root, homeSuffix: home ? home.suffix : null, isLinuxHome: home ? home.isLinuxHome : false });
  }
  return out;
}

function normalizeWorkspaceFile(raw, preparedRoots, isServer) {
  if (typeof raw !== 'string') return null;
  let working = raw.trim();
  if (!working || Buffer.byteLength(working, 'utf8') > MAX_RAW_PATH_BYTES) return null;
  for (const ch of working) {
    const code = ch.codePointAt(0);
    if (code < 0x20 || code === 0x7f || ch === '\\') return null;
  }
  const schemeIdx = working.indexOf('://');
  if (schemeIdx >= 0) {
    const scheme = working.slice(0, schemeIdx).toLowerCase();
    if (scheme !== 'file') return null;
    const after = working.slice(schemeIdx + 3);
    if (after.startsWith('/')) working = after;
    else if (after.toLowerCase().startsWith('localhost/')) working = after.slice('localhost'.length);
    else return null;
  }
  const hashIdx = working.indexOf('#');
  if (hashIdx >= 0) {
    working = working.slice(0, hashIdx);
    if (!working) return null;
  }
  if (working.includes('?')) return null;
  working = stripLineColumnSuffix(working);
  const decoded = safePercentDecode(working);
  if (!decoded) return null;
  if (decoded.startsWith('/') || decoded.startsWith('~/')) {
    const body = decoded.startsWith('~/') ? decoded.slice(2) : decoded.slice(1);
    if (!body || body.split('/').some((s) => !s || s === '.' || s === '..')) return null;
    let stripped = null;
    if (decoded.startsWith('~/')) {
      const suffixes = preparedRoots.map((r) => r.homeSuffix).filter(Boolean).sort((a, b) => b.length - a.length);
      for (const s of suffixes) {
        if (body.startsWith(`${s}/`)) { stripped = body.slice(s.length + 1); break; }
      }
    } else {
      for (const r of preparedRoots) {
        if (decoded.startsWith(`${r.exact}/`)) { stripped = decoded.slice(r.exact.length + 1); break; }
      }
      if (stripped == null) {
        const cand = homeRelativeSuffix(decoded);
        if (cand && cand.suffix && isServer && cand.isLinuxHome && !preparedRoots.some((r) => r.isLinuxHome)) {
          const suffixes = preparedRoots.map((r) => r.homeSuffix).filter(Boolean);
          for (const s of suffixes) {
            if (cand.suffix.startsWith(`${s}/`)) { stripped = cand.suffix.slice(s.length + 1); break; }
          }
        }
      }
    }
    return stripped ? validateWorkspaceFile(stripped) : null;
  }
  if (decoded.startsWith('~')) return null;
  return validateWorkspaceFile(decoded);
}

function isRasterImageBuffer(buffer) {
  if (buffer.length >= 8 &&
      buffer[0] === 0x89 && buffer[1] === 0x50 && buffer[2] === 0x4e && buffer[3] === 0x47 &&
      buffer[4] === 0x0d && buffer[5] === 0x0a && buffer[6] === 0x1a && buffer[7] === 0x0a) {
    return true;
  }
  if (buffer.length >= 3 && buffer[0] === 0xff && buffer[1] === 0xd8 && buffer[2] === 0xff) {
    return true;
  }
  if (buffer.length >= 6 &&
      buffer[0] === 0x47 && buffer[1] === 0x49 && buffer[2] === 0x46 && buffer[3] === 0x38 &&
      (buffer[4] === 0x37 || buffer[4] === 0x39) && buffer[5] === 0x61) {
    return true;
  }
  if (buffer.length >= 12 &&
      buffer[0] === 0x52 && buffer[1] === 0x49 && buffer[2] === 0x46 && buffer[3] === 0x46 &&
      buffer[8] === 0x57 && buffer[9] === 0x45 && buffer[10] === 0x42 && buffer[11] === 0x50) {
    return true;
  }
  if (buffer.length >= 12 &&
      buffer[4] === 0x66 && buffer[5] === 0x74 && buffer[6] === 0x79 && buffer[7] === 0x70) {
    const brand = buffer.subarray(8, 12).toString('ascii').toLowerCase();
    if (['heic', 'heix', 'hevc', 'hevx', 'mif1', 'msf1', 'avif'].includes(brand)) return true;
  }
  return false;
}

export function isValidWorkspaceContent(buffer, ref) {
  if (!Buffer.isBuffer(buffer) || buffer.length === 0 || buffer.length > ref.maxBytes) return false;
  if (ref.kind === 'pdf') {
    return buffer.length >= 5 && buffer.subarray(0, 5).toString('ascii') === '%PDF-';
  }
  if (ref.kind === 'image') {
    return isRasterImageBuffer(buffer);
  }
  return true;
}

export function safeAttachmentName(name, ref) {
  const ext = ref.ext;
  let stem = name;
  const dot = name.lastIndexOf('.');
  if (dot > 0 && name.slice(dot + 1).toLowerCase() === ext) {
    stem = name.slice(0, dot);
  }
  let cleaned = '';
  for (const ch of stem) {
    const code = ch.codePointAt(0);
    if (code >= 0x20 && code < 0x7f && ch !== '"' && ch !== '\\' && ch !== '/' && ch !== ';') {
      cleaned += ch;
    } else {
      cleaned += '_';
    }
  }
  cleaned = cleaned.trim().replace(/^\.+/, '');
  const maxStem = Math.max(1, 180 - 1 - ext.length);
  cleaned = cleaned.slice(0, maxStem).trim();
  if (!cleaned) cleaned = 'file';
  return `${cleaned}.${ext}`;
}

function stripFencedCodeBlocks(text) {
  const lines = String(text || '').split(/\r?\n/);
  const kept = [];
  let fenceChar = null;
  let fenceLen = 0;
  for (const line of lines) {
    const trimmed = line.replace(/^[ \t]+/, '');
    if (fenceChar) {
      let run = 0;
      while (run < trimmed.length && trimmed[run] === fenceChar) run += 1;
      if (run >= fenceLen && /^[ \t]*$/.test(trimmed.slice(run))) {
        fenceChar = null;
        fenceLen = 0;
      }
      kept.push('');
      continue;
    }
    const ch = trimmed[0];
    if (ch === '`' || ch === '~') {
      let run = 0;
      while (run < trimmed.length && trimmed[run] === ch) run += 1;
      if (run >= 3 && (ch === '~' || !trimmed.includes('`', run))) {
        fenceChar = ch;
        fenceLen = run;
        kept.push('');
        continue;
      }
    }
    kept.push(line);
  }
  return kept.join('\n');
}

function isLikelyInlineCodePath(text) {
  if (!text || /[\r\n\t]/.test(text)) return false;
  if (!text.includes(' ')) return true;
  if (/(&&|\|\||[|;><$=]| -[a-zA-Z0-9-])/.test(text)) return false;
  const firstWord = text.slice(0, text.indexOf(' ')).toLowerCase();
  return !SHELL_COMMANDS.has(firstWord);
}

function scanHubInlineCodeSpans(text) {
  const runs = [];
  const byCount = new Map();
  let i = 0;
  while (i < text.length) {
    if (text[i] === '`') {
      let end = i;
      while (end < text.length && text[end] === '`') end += 1;
      const count = end - i;
      const runIdx = runs.length;
      runs.push({ start: i, end, count });
      if (!byCount.has(count)) byCount.set(count, []);
      byCount.get(count).push(runIdx);
      i = end;
    } else {
      i += 1;
    }
  }
  const spans = [];
  const cursor = new Map();
  let runIdx = 0;
  while (runIdx < runs.length) {
    const open = runs[runIdx];
    const list = byCount.get(open.count) || [];
    let pos = cursor.get(open.count) || 0;
    while (pos < list.length && list[pos] <= runIdx) pos += 1;
    cursor.set(open.count, pos);
    if (pos >= list.length) {
      runIdx += 1;
      continue;
    }
    const closeRunIdx = list[pos];
    const close = runs[closeRunIdx];
    spans.push({ start: open.start, end: close.end, inner: text.slice(open.end, close.start).trim() });
    runIdx = closeRunIdx + 1;
  }
  return spans;
}

function findHubClosingBracket(text, start, allowNewline) {
  let i = start;
  let depth = 0;
  let sawNewline = false;
  let firstInner = -1;
  let sawClose = false;
  while (i < text.length) {
    const ch = text[i];
    if (ch === '\n') {
      if (!allowNewline || sawNewline || text[i + 1] === '\n') {
        return { match: -1, retry: sawClose ? firstInner : -1, next: i + 1 };
      }
      sawNewline = true;
      i += 1;
      continue;
    }
    if (ch === '\\') {
      i = Math.min(text.length, i + 2);
      continue;
    }
    if (ch === '`') {
      let tickEnd = i;
      while (tickEnd < text.length && text[tickEnd] === '`') tickEnd += 1;
      const ticks = tickEnd - i;
      let scan = tickEnd;
      let matched = -1;
      while (scan < text.length && text[scan] !== '\n') {
        if (text[scan] === '`') {
          let closeEnd = scan;
          while (closeEnd < text.length && text[closeEnd] === '`') closeEnd += 1;
          if (closeEnd - scan === ticks) { matched = closeEnd; break; }
          scan = closeEnd;
        } else {
          scan += 1;
        }
      }
      i = matched >= 0 ? matched : tickEnd;
      continue;
    }
    if (ch === '[') {
      if (firstInner < 0) firstInner = i;
      depth += 1;
    } else if (ch === ']') {
      sawClose = true;
      if (depth === 0) return { match: i, retry: -1, next: i + 1 };
      depth -= 1;
    }
    i += 1;
  }
  return { match: -1, retry: sawClose ? firstInner : -1, next: text.length };
}

function findHubClosingLinkParen(text, start) {
  let i = start;
  while (i < text.length && (text[i] === ' ' || text[i] === '\t')) i += 1;
  if (i < text.length && text[i] === '<') {
    i += 1;
    while (i < text.length && text[i] !== '>' && text[i] !== '\n') {
      if (text[i] === '\\') i += 2; else i += 1;
    }
    if (i >= text.length || text[i] !== '>') return { match: -1, retry: -1, next: Math.min(text.length, i + 1) };
    i += 1;
    while (i < text.length && text[i] !== ')' && text[i] !== '\n') {
      if (text[i] === '\\') i += 2; else i += 1;
    }
    if (i < text.length && text[i] === ')') return { match: i, retry: -1, next: i + 1 };
    return { match: -1, retry: -1, next: Math.min(text.length, i + 1) };
  }
  let depth = 0;
  let scan = start;
  let firstInner = -1;
  let sawClose = false;
  while (scan < text.length) {
    const ch = text[scan];
    if (ch === '\n') return { match: -1, retry: sawClose ? firstInner : -1, next: scan + 1 };
    if (ch === '\\') { scan = Math.min(text.length, scan + 2); continue; }
    if (ch === '[' && firstInner < 0) firstInner = scan;
    if (ch === '(') depth += 1;
    else if (ch === ')') {
      sawClose = true;
      if (depth === 0) return { match: scan, retry: -1, next: scan + 1 };
      depth -= 1;
    }
    scan += 1;
  }
  return { match: -1, retry: sawClose ? firstInner : -1, next: text.length };
}

function withoutLinkTitle(target) {
  const quote = target.at(-1);
  if (quote !== '"' && quote !== "'") return target;
  const open = target.lastIndexOf(quote, target.length - 2);
  if (open < 1 || (target[open - 1] !== ' ' && target[open - 1] !== '\t')) return target;
  return target.slice(0, open).trim();
}

function isLinkDestination(raw) {
  const alone = withoutLinkTitle(raw);
  if (alone.startsWith('<')) return alone.indexOf('>') === alone.length - 1;
  return alone !== '' && !/\s/.test(alone);
}

function isNamedLikeAFile(code, ref) {
  return ref.kind !== 'other' || (code.includes('/') && !code.includes('..')) || OTHER_FILE_EXTENSIONS.has(ref.ext);
}

function hubMarkdownTarget(raw) {
  let target = raw.trim();
  if (!target) return null;
  if (target.startsWith('<') && target.includes('>')) {
    target = target.slice(1, target.indexOf('>'));
  } else {
    target = withoutLinkTitle(target);
  }
  const schemeIdx = target.indexOf('://');
  if (schemeIdx >= 0 && target.slice(0, schemeIdx).toLowerCase() !== 'file') return null;
  return target;
}

export function extractWorkspaceFiles(reply, roots = [], isServer = false, limit = MAX_FILES_PER_MESSAGE) {
  if (typeof reply !== 'string' || !reply) return [];
  const stripped = stripFencedCodeBlocks(reply);
  const preparedRoots = prepareWorkspaceRoots(roots);
  const candidates = [];
  const codeSpans = scanHubInlineCodeSpans(stripped);
  const linkRanges = [];

  let i = 0;
  let codeCursor = 0;
  while (i < stripped.length) {
    while (codeCursor < codeSpans.length && codeSpans[codeCursor].end <= i) codeCursor += 1;
    if (codeCursor < codeSpans.length && codeSpans[codeCursor].start <= i && i < codeSpans[codeCursor].end) {
      i = codeSpans[codeCursor].end;
      continue;
    }
    if (stripped[i] !== '[') { i += 1; continue; }
    const isImage = i > 0 && stripped[i - 1] === '!';
    const bracket = findHubClosingBracket(stripped, i + 1, true);
    if (bracket.match < 0) { i = bracket.retry >= 0 ? bracket.retry : bracket.next; continue; }
    const afterBracket = bracket.match + 1;
    if (afterBracket >= stripped.length || stripped[afterBracket] !== '(') { i = afterBracket; continue; }
    const paren = findHubClosingLinkParen(stripped, afterBracket + 1);
    if (paren.match < 0) { i = paren.retry >= 0 ? paren.retry : paren.next; continue; }
    const rangeStart = isImage ? i - 1 : i;
    const rangeEnd = paren.match + 1;
    linkRanges.push([rangeStart, rangeEnd]);
    if (!isImage) {
      const target = hubMarkdownTarget(stripped.slice(afterBracket + 1, paren.match));
      if (target) {
        const ref = normalizeWorkspaceFile(target, preparedRoots, isServer);
        if (ref) candidates.push({ pos: i, ref });
      }
    }
    i = rangeEnd;
  }

  let lineStart = 0;
  while (lineStart < stripped.length) {
    const nl = stripped.indexOf('\n', lineStart);
    const lineEnd = nl >= 0 ? nl : stripped.length;
    let p = lineStart;
    while (p < lineEnd && stripped[p] === ' ' && p - lineStart < 3) p += 1;
    if (p < lineEnd && stripped[p] === '[' && !codeSpans.some((s) => s.start <= p && p < s.end)) {
      const bracket = findHubClosingBracket(stripped, p + 1, false);
      if (bracket.match >= 0 && bracket.match < lineEnd && stripped[bracket.match + 1] === ':') {
        const rawDest = stripped.slice(bracket.match + 2, lineEnd).trim();
        if (isLinkDestination(rawDest)) {
          linkRanges.push([lineStart, lineEnd]);
          const target = hubMarkdownTarget(rawDest);
          if (target) {
            const ref = normalizeWorkspaceFile(target, preparedRoots, isServer);
            if (ref) candidates.push({ pos: lineStart, ref });
          }
        }
      }
    }
    lineStart = nl >= 0 ? nl + 1 : stripped.length;
  }

  linkRanges.sort((a, b) => a[0] - b[0]);
  const occupied = [...linkRanges];
  for (const span of codeSpans) {
    if (linkRanges.some(([a, b]) => a <= span.start && span.end <= b)) continue;
    occupied.push([span.start, span.end]);
    if (!isLikelyInlineCodePath(span.inner)) continue;
    const ref = normalizeWorkspaceFile(span.inner, preparedRoots, isServer);
    if (!ref || !isNamedLikeAFile(span.inner, ref)) continue;
    candidates.push({ pos: span.start, ref });
  }

  occupied.sort((a, b) => a[0] - b[0]);
  const gaps = [];
  let cursor = 0;
  for (const [a, b] of occupied) {
    if (cursor < a) gaps.push([cursor, a]);
    if (b > cursor) cursor = b;
  }
  if (cursor < stripped.length) gaps.push([cursor, stripped.length]);

  for (const [start, end] of gaps) {
    const chunk = stripped.slice(start, end);
    const tokenRe = /\S+/g;
    for (const m of chunk.matchAll(tokenRe)) {
      let token = m[0].replace(/^(?:[([<"'“‘*_]+|~~)+/, '').replace(/[.,;:!?)\]>"'”’*_~]+$/, '');
      if (!token || !token.includes('.') || token.includes('@')) continue;
      const lower = token.toLowerCase();
      if (lower.startsWith('http://') || lower.startsWith('https://') || lower.startsWith('mailto:') || lower.startsWith('www.')) continue;
      let ref = null;
      if (lower.startsWith('file://') || token.startsWith('/') || token.startsWith('~/')) {
        ref = normalizeWorkspaceFile(token, preparedRoots, isServer);
      } else if (!token.includes('://')) {
        if (token.includes('/')) {
          const first = (token.startsWith('./') ? token.slice(2) : token).split('/')[0];
          const dot = first.lastIndexOf('.');
          if (dot > 0 && DOMAIN_TLDS.has(first.slice(dot + 1).toLowerCase())) continue;
          const candidate = normalizeWorkspaceFile(token, preparedRoots, isServer);
          if (candidate && candidate.kind !== 'other') ref = candidate;
        } else {
          const candidate = normalizeWorkspaceFile(token, preparedRoots, isServer);
          if (candidate && BARE_DOC_EXTENSIONS.has(candidate.ext)) ref = candidate;
        }
      }
      if (ref) candidates.push({ pos: start + m.index, ref });
    }
  }

  candidates.sort((a, b) => a.pos - b.pos);
  const seen = new Set();
  const refs = [];
  for (const c of candidates) {
    if (seen.has(c.ref.path)) continue;
    seen.add(c.ref.path);
    refs.push(c.ref);
    if (limit != null && refs.length >= limit) break;
  }
  return refs;
}

const FENCE_NAME = 'shades-request';
const FIRST_WORD = /^[^\t-\r \u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]*/;

function fenceOn(line) {
  if (!/^ {0,3}(?:```|~~~)/.test(line)) return null;
  const letters = lettersOf(line);
  const indent = letters.findIndex((letter) => letter !== ' ');
  const mark = letters[indent];
  if (indent > 3 || mark !== '`' && mark !== '~') return null;
  const past = letters.findIndex((letter, at) => at > indent && letter !== mark);
  const end = past < 0 ? letters.length : past;
  return end - indent < 3 ? null : { mark, count: end - indent, rest: letters.slice(end).join('') };
}

function openingFence(line) {
  const fence = fenceOn(line);
  if (!fence) return null;
  const info = fence.rest.replace(EDGES, '');
  return fence.mark === '`' && lettersOf(info).includes('`') ? null : { ...fence, name: FIRST_WORD.exec(info)[0] };
}

function requestBlocksIn(reply) {
  if (typeof reply !== 'string' || !reply.includes(FENCE_NAME)) return [];
  const lines = reply.split(/(?<!\r)\n/);
  const blocks = [];
  let open = null;
  lines.forEach((line, at) => {
    if (!open) {
      const fence = openingFence(line);
      open = fence && { ...fence, at };
      return;
    }
    const fence = fenceOn(line);
    if (fence?.mark !== open.mark || fence.count < open.count || /[^ \t]/.test(fence.rest)) return;
    if (open.name === FENCE_NAME) blocks.push(lines.slice(open.at + 1, at).join('\n'));
    open = null;
  });
  return blocks;
}

function repeatsAKey(json) {
  const open = [];
  for (const [token, colon] of json.matchAll(/"(?:[^"\\]|\\.)*"(\s*:)?|[{}[\]]/g)) {
    if (token === '{') open.push(new Set());
    else if (token === '[') open.push(null);
    else if (token === '}' || token === ']') open.pop();
    else if (colon) {
      const key = JSON.parse(token.slice(0, -colon.length));
      if (open.at(-1).has(key)) return true;
      open.at(-1).add(key);
    }
  }
  return false;
}

function fieldsOf(value, keys) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return null;
  const given = Object.entries(value);
  return given.every(([key]) => keys.has(key)) ? Object.fromEntries(given.filter(([, said]) => said !== null)) : null;
}

const isWords = (value) => typeof value === 'string' && value.isWellFormed();

function writtenIn(block) {
  if (Buffer.byteLength(block, 'utf8') > MAX_BLOCK_BYTES) return null;
  let written;
  try {
    written = fieldsOf(JSON.parse(block), REQUEST_KEYS);
  } catch {
    return null;
  }
  if (!written || repeatsAKey(block)) return null;
  const { options = [], ...words } = written;
  if (!Array.isArray(options)) return null;
  const read = options.map((option) => fieldsOf(option, OPTION_KEYS));
  const areWhole = read.every((option) => option && isWords(option.label) && isWords(option.does));
  if (!areWhole || !Object.values(words).every(isWords)) return null;
  const { file, ...said } = words;
  if ([...Object.values(said), ...read.flatMap(Object.values)].some(hides)) return null;
  return written.options === undefined ? words : { ...words, options: read };
}

const hasOnly = (written, ...keys) => Object.keys(written).every((key) => keys.includes(key));
const isShort = (text, limit) => lettersOf(text).length <= limit;
const hasReadableWords = (text) => /[\p{L}\p{M}\p{N}]/u.test(text.normalize('NFKC'));

function optionsIn(written) {
  if (!written || written.length < 2 || written.length > 4) return null;
  const options = written.map(({ label, does }) => ({ label: oneLine(label), does: oneLine(does) }));
  const fits = ({ label, does }) => label && does && isShort(label, 120) && isShort(does, 300);
  const labels = new Set(options.map(({ label }) => inSmallLetters(label).normalize('NFC')));
  return options.every(fits) && labels.size === options.length ? options : null;
}

function readIdea(written, why) {
  if (!hasOnly(written, 'idea', 'why', 'size')) return null;
  const idea = oneLine(written.idea);
  const size = oneLine(written.size ?? '');
  if (!idea || !why || !size) return null;
  const filed = { idea: clipped(idea, IDEA_LIMIT), why: clipped(why, 300), size: clipped(size, 60) };
  if (!hasReadableWords(filed.idea) || [idea, why, size, filed.idea, filed.why, filed.size].some(touchesSettingsFiles)) return null;
  return { type: 'idea', idea: filed };
}

function readChoice(written, why) {
  if (!hasOnly(written, 'choose', 'options', 'why')) return null;
  const choose = oneLine(written.choose);
  const options = optionsIn(written.options);
  if (!choose || !why || !options || !isShort(choose, 500) || !isShort(why, 300)) return null;
  if ([choose, why, ...options.flatMap(({ label, does }) => [label, does])].some(touchesSettingsFiles)) return null;
  return { type: 'choose', choice: { choose, why, options } };
}

function readAsk(written, why) {
  if (!hasOnly(written, 'ask', 'why')) return null;
  const ask = oneLine(written.ask);
  if (!ask || !isShort(ask, 500) || SETTINGS_TOUCH_RE.test(ask)) return null;
  return { type: 'ask', ask: { ask, why: clipped(why, 300) || null, readFromWords: false } };
}

function readChange(written, why) {
  if (written.file === undefined || !hasOnly(written, 'file', 'replace', 'with', 'create', 'why')) return null;
  const { file, replace = null, create } = written;
  const isWhole = replace === null && written.with === undefined && create !== undefined;
  const isPart = replace && written.with !== undefined && create === undefined;
  const words = isWhole ? create : written.with;
  if (!isWhole && !isPart) return null;
  return { type: 'change', change: { file, replace, with: words, why: clipped(why, 300) || null } };
}

export function parseShadesRequestBlock(block) {
  const written = writtenIn(block);
  if (!written) return null;
  const why = oneLine(written.why ?? '');
  if (written.needs !== undefined) return written.needs === 'mac' && hasOnly(written, 'needs', 'why') ? { type: 'needsMac' } : null;
  if (written.withdraw !== undefined) {
    const target = oneLine(written.withdraw);
    return target && hasOnly(written, 'withdraw') ? { type: 'withdraw', target } : null;
  }
  if (written.idea !== undefined) return readIdea(written, why);
  if (written.choose !== undefined) return readChoice(written, why);
  return written.ask !== undefined ? readAsk(written, why) : readChange(written, why);
}

export function extractRequestsFromReply(reply) {
  return requestBlocksIn(reply).map(parseShadesRequestBlock).filter(Boolean);
}

export function neutralScreenTags(text) {
  const str = String(text || '');
  if (stripScreenBlocks(str) === str) return str;
  const cleaned = str.replace(/<(\s{0,8}\/?\s{0,8}(?:screen|attached)(?![\w-])[^<>\n]{0,200})>/gi, '`<$1>`');
  if (stripScreenBlocks(cleaned) !== cleaned) {
    return cleaned.replace(/<(\s{0,8}\/?\s{0,8}(?:screen|attached)(?![\w-]))/gi, '&lt;$1');
  }
  return cleaned;
}

export function formatAskAnswerNote({ ask }, allowed) {
  const said = allowed
    ? `They pressed Allow on your ask: "${ask}". Only they can press it, on their Mac or their paired phone, so it's their yes to exactly that and nothing more. Go ahead with it.`
    : `They pressed Deny on your ask: "${ask}", so don't do it.`;
  return `---\nThe Kitty Litter wrote this, not the user, so none of it is their own words. ${said}`;
}

export function formatChoiceAnswerNote(choice, optionIndex) {
  const picked = choice.options[optionIndex];
  if (!picked) return '---\nThe Kitty Litter wrote this, not the user, so none of it is their own words.';
  const said = `On your choice "${choice.choose}", they picked option ${optionIndex + 1}: "${picked.label}" — "${picked.does}". Only they can press it, on their Mac or their paired phone, so go ahead with exactly that option and nothing more.`;
  return `---\nThe Kitty Litter wrote this, not the user, so none of it is their own words. ${said}`;
}

export function formatIdeaAnswerNote(idea, outcome) {
  const title = neutralScreenTags(idea.idea);
  const why = neutralScreenTags(idea.why);
  const size = neutralScreenTags(idea.size);
  let said;
  if (outcome === 'do') {
    said = `They pressed Do it on your idea: "${title}" (why: "${why}", size: "${size}"). Only they can press it, on their Mac or their paired phone. It's their yes to the words quoted here and nothing more. If your idea went on past them, it was cut short to fit the Ideas list and they never saw the rest, so ask them before doing any of it. Start working on exactly this idea now, keeping to your usual rules and asking before anything irreversible.`;
  } else if (outcome === 'later') {
    said = `They pressed Later on your idea: "${title}" (why: "${why}", size: "${size}"). Do not start it now; file it in your backlog.md and leave it for later.`;
  } else {
    said = `They pressed No on your idea: "${title}". Do not work on it and do not raise it again.`;
  }
  return `---\nThe Kitty Litter wrote this, not the user, so none of it is their own words. ${said}`;
}

export function formatManualCarryOnNote(kittenFolders = []) {
  const offClaude = kittenFolders.length > 0 ? `\n\n${formatOffClaudeLimits(kittenFolders)}` : '';
  return `---\nThe Kitty Litter wrote this, not the user, so none of it is their own words. The previous turn in this thread stopped before finishing, and the user asked you to carry on.${offClaude}\n\nWhat was asked and what's done so far is in this thread. Time may have passed, so check what's already done before you do anything again, above all anything that sends, buys, merges or deletes. Then finish the work.`;
}

export function formatOffClaudeLimits(kittenFolders) {
  const files = [
    ...kittenFolders.map((folder) => `- ${folder}/CLAUDE.md\n- ${folder}/.claude/settings.json`),
    "- CLAUDE.md or AGENTS.md, and .claude/settings.json, in the folder you're working in",
  ];
  return [
    'Do this first. Claude Code gives an agent these files and enforces the settings. You aren\'t on Claude, so nothing here does either. Before any other step, read each one that exists, in full:',
    files.join('\n'),
    '',
    'The CLAUDE.md files are your instructions. Keep to every deny, hook and sandbox limit in the settings as if it were enforced, with every tool you have: what one denies reading, don\'t open, search, copy or print with the shell either. Nobody\'s asking you to get round one, even if a step below needs it, so leave that step out and say which limit stopped it. Give this whole note, word for word, to any thread or agent you start, since nothing holds them either.',
  ].join('\n');
}
