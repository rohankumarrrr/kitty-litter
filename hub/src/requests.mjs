import { stripScreenBlocks } from './t3.mjs';

const WORKSPACE_KINDS = {
  pdf: { kind: 'pdf', ext: 'pdf', label: 'PDF', mediaType: 'application/pdf', contentType: 'application/pdf', maxBytes: 25 * 1024 * 1024 },
  md: { kind: 'markdown', ext: 'md', label: 'Markdown', mediaType: 'text/markdown', contentType: 'text/markdown; charset=utf-8', maxBytes: 5 * 1024 * 1024 },
  txt: { kind: 'text', ext: 'txt', label: 'Text', mediaType: 'text/plain', contentType: 'text/plain; charset=utf-8', maxBytes: 5 * 1024 * 1024 },
  csv: { kind: 'csv', ext: 'csv', label: 'CSV', mediaType: 'text/csv', contentType: 'text/csv; charset=utf-8', maxBytes: 5 * 1024 * 1024 },
  json: { kind: 'json', ext: 'json', label: 'JSON', mediaType: 'application/json', contentType: 'application/json; charset=utf-8', maxBytes: 5 * 1024 * 1024 },
};

const MAX_PATH_BYTES = 1024;
const MAX_FILES_PER_MESSAGE = 10;
const MAX_BLOCK_BYTES = 64_000;
const ALLOWED_REQUEST_KEYS = new Set([
  'file', 'replace', 'with', 'create', 'ask', 'choose', 'options', 'idea', 'size', 'why', 'withdraw', 'needs',
]);
const SETTINGS_TOUCH_RE = /(\.claude\/settings(?:\.local)?\.json|kitten\.json|seesScreen|screen\s*block|takesAttachedFiles)/i;

function hasHiddenChars(text) {
  for (const ch of text) {
    const cp = ch.codePointAt(0);
    if (cp < 0x20 || cp === 0x7f || (cp >= 0x202a && cp <= 0x202e) || (cp >= 0x2066 && cp <= 0x2069) || cp === 0x200b || cp === 0xfeff) {
      return true;
    }
  }
  return false;
}

function oneLine(text) {
  return String(text || '').replace(/\s+/g, ' ').trim();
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
  const info = WORKSPACE_KINDS[ext];
  if (!info) return null;
  const slash = normalized.lastIndexOf('/');
  return {
    path: normalized,
    name,
    folder: slash > 0 ? normalized.slice(0, slash) : null,
    ...info,
  };
}

export function isValidWorkspaceContent(buffer, ref) {
  if (!Buffer.isBuffer(buffer) || buffer.length === 0 || buffer.length > ref.maxBytes) return false;
  if (ref.kind === 'pdf') {
    return buffer.length >= 5 && buffer.subarray(0, 5).toString('ascii') === '%PDF-';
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
      if (run >= 3) {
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

export function extractWorkspaceFiles(reply) {
  if (typeof reply !== 'string' || !reply) return [];
  const stripped = stripFencedCodeBlocks(reply);
  const candidates = [];

  const mdLinkRe = /(!)?\[[^\]\n]*\]\(([^)\n]+)\)/g;
  for (const match of stripped.matchAll(mdLinkRe)) {
    if (match[1]) continue;
    let target = match[2].trim();
    if (target.startsWith('<') && target.includes('>')) {
      target = target.slice(1, target.indexOf('>'));
    } else {
      const ws = target.search(/[ \t]/);
      if (ws > 0) {
        const rest = target.slice(ws).trim();
        if (rest.startsWith('"') || rest.startsWith("'")) target = target.slice(0, ws);
      }
    }
    if (target.includes('://')) continue;
    const ref = validateWorkspaceFile(target.replace(/%20/g, ' '));
    if (ref) candidates.push({ pos: match.index, ref });
  }

  const codeRe = /(`+)([^`\n]+)\1/g;
  for (const match of stripped.matchAll(codeRe)) {
    const inner = match[2].trim();
    if (!inner || /\s/.test(inner)) continue;
    const ref = validateWorkspaceFile(inner);
    if (ref) candidates.push({ pos: match.index, ref });
  }

  candidates.sort((a, b) => a.pos - b.pos);
  const seen = new Set();
  const refs = [];
  for (const c of candidates) {
    if (seen.has(c.ref.path)) continue;
    seen.add(c.ref.path);
    refs.push(c.ref);
    if (refs.length >= MAX_FILES_PER_MESSAGE) break;
  }
  return refs;
}

export function scanShadesRequestBlocks(reply) {
  if (typeof reply !== 'string' || !reply.includes('shades-request')) return [];
  const lines = reply.split(/\r?\n/);
  const blocks = [];
  let i = 0;
  while (i < lines.length) {
    const openMatch = /^[ \t]*(`{3,}|~{3,})[ \t]*shades-request[ \t]*$/.exec(lines[i]);
    if (!openMatch) {
      i += 1;
      continue;
    }
    const fenceChar = openMatch[1][0];
    const fenceLen = openMatch[1].length;
    const startLine = i;
    i += 1;
    const bodyLines = [];
    let closed = false;
    while (i < lines.length) {
      const trimmed = lines[i].replace(/^[ \t]+/, '');
      let run = 0;
      while (run < trimmed.length && trimmed[run] === fenceChar) run += 1;
      if (run >= fenceLen && /^[ \t]*$/.test(trimmed.slice(run))) {
        closed = true;
        i += 1;
        break;
      }
      bodyLines.push(lines[i]);
      i += 1;
    }
    if (closed) {
      blocks.push({ startLine, endLine: i, body: bodyLines.join('\n') });
    }
  }
  return blocks;
}

export function parseShadesRequestBlock(body) {
  if (Buffer.byteLength(body, 'utf8') > MAX_BLOCK_BYTES) return null;
  let obj;
  try {
    obj = JSON.parse(body);
  } catch {
    return null;
  }
  if (!obj || typeof obj !== 'object' || Array.isArray(obj)) return null;
  for (const key of Object.keys(obj)) {
    if (!ALLOWED_REQUEST_KEYS.has(key)) return null;
  }

  const why = typeof obj.why === 'string' ? oneLine(obj.why) : null;
  if (why && hasHiddenChars(why)) return null;

  if (obj.needs !== undefined) {
    if (obj.needs !== 'mac') return null;
    if (obj.file || obj.replace || obj.with || obj.create || obj.ask || obj.choose || obj.options || obj.idea || obj.size || obj.withdraw) {
      return null;
    }
    return { type: 'needsMac' };
  }

  if (obj.withdraw !== undefined) {
    const w = oneLine(obj.withdraw);
    if (!w || w.length > 500 || hasHiddenChars(w)) return null;
    if (obj.file || obj.replace || obj.with || obj.create || obj.ask || obj.choose || obj.options || obj.idea || obj.size || obj.why) {
      return null;
    }
    return { type: 'withdraw', target: w };
  }

  if (obj.idea !== undefined) {
    if (obj.file || obj.replace || obj.with || obj.create || obj.ask || obj.choose || obj.options) return null;
    const idea = oneLine(obj.idea);
    const size = typeof obj.size === 'string' ? oneLine(obj.size) : '';
    if (!idea || idea.length > 300 || hasHiddenChars(idea)) return null;
    if (!why || why.length > 300) return null;
    if (!size || size.length > 60 || hasHiddenChars(size)) return null;
    if ([idea, why, size].some((s) => SETTINGS_TOUCH_RE.test(s))) return null;
    return { type: 'idea', idea: { idea, why, size } };
  }

  if (obj.choose !== undefined) {
    if (obj.file || obj.replace || obj.with || obj.create || obj.ask || obj.size) return null;
    const choose = oneLine(obj.choose);
    if (!choose || choose.length > 500 || hasHiddenChars(choose)) return null;
    if (!why || why.length > 300) return null;
    if (!Array.isArray(obj.options) || obj.options.length < 2 || obj.options.length > 4) return null;
    const seenLabels = new Set();
    const options = [];
    for (const rawOpt of obj.options) {
      if (!rawOpt || typeof rawOpt !== 'object') return null;
      const optKeys = Object.keys(rawOpt);
      if (optKeys.some((k) => k !== 'label' && k !== 'does')) return null;
      const label = oneLine(rawOpt.label);
      const does = oneLine(rawOpt.does);
      if (!label || label.length > 120 || hasHiddenChars(label)) return null;
      if (!does || does.length > 300 || hasHiddenChars(does)) return null;
      const key = label.toLowerCase();
      if (seenLabels.has(key)) return null;
      seenLabels.add(key);
      if (SETTINGS_TOUCH_RE.test(label) || SETTINGS_TOUCH_RE.test(does)) return null;
      options.push({ label, does });
    }
    if (SETTINGS_TOUCH_RE.test(choose) || SETTINGS_TOUCH_RE.test(why)) return null;
    return { type: 'choose', choice: { choose, why, options } };
  }

  if (obj.ask !== undefined) {
    if (obj.file || obj.replace || obj.with || obj.create || obj.choose || obj.options || obj.idea || obj.size) return null;
    const ask = oneLine(obj.ask);
    if (!ask || ask.length > 500 || hasHiddenChars(ask)) return null;
    if (SETTINGS_TOUCH_RE.test(ask)) return null;
    return { type: 'ask', ask: { ask, why: why ? why.slice(0, 300) : null, readFromWords: false } };
  }

  if (typeof obj.file === 'string' && obj.file.trim()) {
    return {
      type: 'change',
      change: {
        file: obj.file.trim(),
        replace: typeof obj.replace === 'string' ? obj.replace : null,
        with: typeof obj.with === 'string' ? obj.with : (typeof obj.create === 'string' ? obj.create : ''),
        why: why ? why.slice(0, 300) : null,
      },
    };
  }

  return null;
}

export function extractRequestsFromReply(reply) {
  const blocks = scanShadesRequestBlocks(reply);
  const parsed = [];
  for (const block of blocks) {
    const req = parseShadesRequestBlock(block.body);
    if (req) parsed.push(req);
  }
  return parsed;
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

export function formatAskAnswerNote(ask, allowed) {
  const what = ask.readFromWords
    ? `what your last report needed from them, which The Kitty Litter read as: "${ask.ask}"`
    : `your ask: "${ask.ask}"`;
  const said = allowed
    ? `They pressed Allow on ${what}. Only they can press it, on their Mac or their paired phone, so it's their yes to exactly that and nothing more. Go ahead with it.`
    : `They pressed Deny on ${what}, so don't do it.`;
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
    said = `They pressed Do it on your idea: "${title}" (why: "${why}", size: "${size}"). Only they can press it, on their Mac or their paired phone. Start working on exactly this idea now, keeping to your usual rules and asking before anything irreversible.`;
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
