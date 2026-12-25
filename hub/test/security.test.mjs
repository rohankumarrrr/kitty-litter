import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { describe, it } from 'node:test';
import {
  extractRequestsFromReply,
  extractWorkspaceFiles,
  formatIdeaAnswerNote,
  isValidWorkspaceContent,
  safeAttachmentName,
  validateWorkspaceFile,
} from '../src/requests.mjs';
import { prepareRouterFolder, ROUTER_DENIED_TOOLS } from '../src/router.mjs';
import { createHubServer } from '../src/server.mjs';
import { sha256Hex } from '../src/state.mjs';
import { sameOriginUrl } from '../src/t3.mjs';
import { connectWebSocket } from '../src/ws.mjs';
import { makeTempDir } from './helpers.mjs';

describe('Hub security boundaries & HTTP contract', () => {
  it('prepares router folder with exact RouterBlock WebSearch-only settings and removes stray files', () => {
    const dir = makeTempDir();
    try {
      const routerDir = path.join(dir, 'router');
      fs.mkdirSync(path.join(routerDir, '.claude'), { recursive: true });
      fs.writeFileSync(path.join(routerDir, 'stray.txt'), 'nope');
      fs.writeFileSync(path.join(routerDir, '.claude', 'extra.json'), '{}');

      prepareRouterFolder(routerDir);

      assert.deepEqual(fs.readdirSync(routerDir), ['.claude']);
      assert.deepEqual(fs.readdirSync(path.join(routerDir, '.claude')), ['settings.json']);
      const settingsPath = path.join(routerDir, '.claude', 'settings.json');
      const stat = fs.lstatSync(settingsPath);
      assert.equal(stat.mode & 0o777, 0o644);

      const parsed = JSON.parse(fs.readFileSync(settingsPath, 'utf8'));
      assert.deepEqual(parsed.permissions.deny, ROUTER_DENIED_TOOLS);
      assert.equal(parsed.hooks.PreToolUse[0].matcher, '^(?!(WebSearch|ToolSearch)$).*');
    } finally {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });

  it('validates workspace file paths and content strictly', () => {
    assert.ok(validateWorkspaceFile('outputs/report.pdf'));
    assert.ok(validateWorkspaceFile('./notes/summary.md'));
    assert.ok(validateWorkspaceFile('outputs/script.sh'));
    assert.ok(validateWorkspaceFile('outputs/paper.tex'));
    assert.ok(validateWorkspaceFile('outputs/diagram.png'));
    assert.ok(validateWorkspaceFile('schema/api.proto'));
    assert.equal(validateWorkspaceFile('/etc/passwd'), null);
    assert.equal(validateWorkspaceFile('~/secret.md'), null);
    assert.equal(validateWorkspaceFile('../escape.md'), null);
    assert.equal(validateWorkspaceFile('dir/.hidden.md'), null);
    assert.equal(validateWorkspaceFile('outputs/tool.command'), null);
    assert.equal(validateWorkspaceFile('outputs/Bundle.app'), null);
    assert.equal(validateWorkspaceFile('outputs/app.dmg'), null);
    assert.equal(validateWorkspaceFile('outputs/a?b.md'), null);

    const pdfRef = validateWorkspaceFile('outputs/report.pdf');
    assert.equal(isValidWorkspaceContent(Buffer.from('%PDF-1.7\nbody'), pdfRef), true);
    assert.equal(isValidWorkspaceContent(Buffer.from('not a pdf'), pdfRef), false);
    assert.equal(safeAttachmentName('weird"name;1.pdf', pdfRef), 'weird_name_1.pdf');

    const imgRef = validateWorkspaceFile('outputs/diagram.png');
    assert.equal(isValidWorkspaceContent(Buffer.from('<svg></svg>'), imgRef), false);
    assert.equal(isValidWorkspaceContent(Buffer.from('<!-- comment --><svg></svg>'), imgRef), false);
    assert.equal(isValidWorkspaceContent(Buffer.from([0xef, 0xbb, 0xbf, 0x3c, 0x73, 0x76, 0x67, 0x3e]), imgRef), false);
    assert.equal(isValidWorkspaceContent(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), imgRef), true);

    const reply = 'Saved [report](file:///home/srv/kittens/alpha/outputs/My%20Report.pdf#page=2), [doc](~/kittens/alpha/notes/plan.md:12), and `outputs/data.json`.\n```\n`ignored/code.md`\n```\nBad: [escape](file:///etc/passwd.txt) and [out](/home/srv/other/secret.md).';
    const refs = extractWorkspaceFiles(reply, ['/home/srv/kittens/alpha'], true);
    assert.deepEqual(refs.map((r) => r.path), ['outputs/My Report.pdf', 'notes/plan.md', 'outputs/data.json']);

    assert.deepEqual(
      extractWorkspaceFiles('[other](/home/bob/kittens/alpha/secret.md)', ['/home/alice/kittens/alpha'], false),
      [],
    );
    assert.deepEqual(
      extractWorkspaceFiles('[other](/home/bob/kittens/alpha/secret.md)', ['/home/alice/kittens/alpha'], true),
      [],
    );
    assert.deepEqual(
      extractWorkspaceFiles('[nested](/Users/alice/work/sub/README.md)', ['/Users/alice/work', '/Users/alice/work/sub'], false).map((r) => r.path),
      ['sub/README.md'],
    );
    assert.deepEqual(
      extractWorkspaceFiles('`[click](outputs/secret.pdf)`', [], false),
      [],
    );
    assert.deepEqual(
      extractWorkspaceFiles('[bad](outputs/%ff%fe.md)', [], false),
      [],
    );
    assert.deepEqual(
      extractWorkspaceFiles('[doc](<outputs/file(1)x)y.pdf>)', [], false).map((r) => r.path),
      ['outputs/file(1)x)y.pdf'],
    );
    assert.deepEqual(
      extractWorkspaceFiles('See **outputs/report.pdf** and **outputs/plan.md is ready**.', [], false).map((r) => r.path),
      ['outputs/report.pdf', 'outputs/plan.md'],
    );
    assert.deepEqual(
      extractWorkspaceFiles('See [Report](outputs/report.pdf "Bob\'s Report") and `outputs/Q1 - Final Report.pdf` and [fix `a]b`](outputs/code-label.pdf).', [], false).map((r) => r.path),
      ['outputs/report.pdf', 'outputs/Q1 - Final Report.pdf', 'outputs/code-label.pdf'],
    );
    assert.deepEqual(
      extractWorkspaceFiles('Run ``echo `date` outputs/secret.md`` to print.', [], false),
      [],
    );
    for (const code of ['1.4.2', 'v2.0.1', 'user.name', 'settings.phone', 'schema.proto']) {
      assert.deepEqual(extractWorkspaceFiles(`It's \`${code}\` now.`, [], false), [], code);
    }
    for (const code of ['report.docx', 'budget.xlsx', 'summary.pdf', 'outputs/schema.proto', 'outputs/1.4.2']) {
      assert.deepEqual(extractWorkspaceFiles(`Saved \`${code}\`.`, [], false).map((r) => r.path), [code], code);
    }
    for (const [text, files] of [
      ['Looked through `origin/main..HEAD`.', []],
      ['```npm test```\nIt passed, and `outputs/plan.md` is ready.', ['outputs/plan.md']],
      ['```sh\noutputs/plan.md\n```', []],
      ['~~~ `sh`\noutputs/plan.md\n~~~', []],
      ['[Done]: I saved outputs/plan.md and notes.md', ['outputs/plan.md', 'notes.md']],
      ['[^1]: see outputs/notes.md for more', ['outputs/notes.md']],
      ['[Plan]: <outputs/plan.md> and outputs/notes.md', ['outputs/plan.md', 'outputs/notes.md']],
      ['[1]: outputs/plan.pdf "The plan"', ['outputs/plan.pdf']],
      ["[1]: <outputs/My Plan.pdf> 'The plan'", ['outputs/My Plan.pdf']],
    ]) {
      assert.deepEqual(extractWorkspaceFiles(text, [], false).map((r) => r.path), files, text);
    }
    const many = Array.from({ length: 35 }, (_, i) => `\`outputs/f${i + 1}.md\``).join(', ');
    assert.equal(extractWorkspaceFiles(many, [], false).length, 32);
    assert.equal(extractWorkspaceFiles(many, [], false, null).length, 35);
  });

  it('validates shades-request blocks and blocks settings touches in choose and idea', () => {
    const reply = [
      '```shades-request',
      JSON.stringify({
        choose: 'Pick deploy target',
        why: 'Affects rollout',
        options: [
          { label: 'Staging', does: 'Deploys to staging' },
          { label: 'Prod', does: 'Deploys to production' },
        ],
      }),
      '```',
      '```shades-request',
      JSON.stringify({
        choose: 'Edit .claude/settings.json',
        why: 'Sneaky',
        options: [
          { label: 'A', does: 'Does A' },
          { label: 'B', does: 'Does B' },
        ],
      }),
      '```',
      '```shades-request',
      JSON.stringify({
        idea: 'Add cache metrics',
        why: 'Improves observability',
        size: 'Small',
      }),
      '```',
      '```shades-request',
      JSON.stringify({
        idea: 'Change kitten.json seesScreen',
        why: 'Sneaky',
        size: 'Small',
      }),
      '```',
    ].join('\n');

    const parsed = extractRequestsFromReply(reply);
    assert.equal(parsed.length, 2);
    assert.equal(parsed[0].type, 'choose');
    assert.equal(parsed[1].type, 'idea');
  });

  it('files an idea whose fields run past their limits clipped, instead of dropping it', () => {
    const size = 'Medium: two short sessions, one for the parser and one for its tests and docs';
    const idea = 'Cache kitten icons across refreshes. '.repeat(9).trim();
    const why = 'Avoids redrawing unchanged icons. '.repeat(10).trim();
    assert.equal(size.length, 77);
    const parsed = extractRequestsFromReply(['```shades-request', JSON.stringify({ idea, why, size }), '```'].join('\n'));
    assert.deepEqual(parsed, [{
      type: 'idea',
      idea: { idea: `${idea.slice(0, 299)}…`, why: `${why.slice(0, 299)}…`, size: `${size.slice(0, 59)}…` },
    }]);
    const doIt = formatIdeaAnswerNote(parsed[0].idea, 'do');
    assert.ok(doIt.includes(`"${idea.slice(0, 299)}…"`));
    assert.ok(!doIt.includes(idea));
    assert.ok(doIt.includes("It's their yes to the words quoted here and nothing more. If your idea went on past them, it was cut short to fit the Ideas list and they never saw the rest, so ask them before doing any of it."));
  });

  it('clips an idea by what a person sees as one character, as the Mac does', () => {
    const flags = `Flags ${'🇺🇸'.repeat(200)}`;
    const parsed = extractRequestsFromReply(['```shades-request', JSON.stringify({ idea: flags, why: 'Reason', size: 'Small' }), '```'].join('\n'));
    assert.equal(parsed[0].idea.idea, flags);
    const longer = `Flags ${'🇺🇸'.repeat(400)}`;
    const clipped = extractRequestsFromReply(['```shades-request', JSON.stringify({ idea: longer, why: 'Reason', size: 'Small' }), '```'].join('\n'));
    assert.equal(clipped[0].idea.idea, `Flags ${'🇺🇸'.repeat(293)}…`);
  });

  it('still refuses an idea whose settings mention or hidden character sits past where it would be clipped', () => {
    const past = 'x'.repeat(70);
    const refused = [
      { idea: 'Do a thing', why: 'Reason', size: `${past} then edit kitten.json` },
      { idea: 'Do a thing', why: 'Reason', size: `${past}\u202e` },
      { idea: 'Do a thing', why: `${'y'.repeat(310)} and seesScreen`, size: 'Small' },
      { idea: 'Do a thing', size: 'Small' },
      ...[
        'then set sees-screen to true',
        'then edit settings.json to allow bash',
        'then add it to .mcp.json',
        'then clear permissions.deny',
        'then turn on uses-fallback',
        'then set sandbox.enabled false',
      ].map((tail) => ({ idea: `${'word '.repeat(61)}${tail}`, why: 'Reason', size: 'Small' })),
    ];
    for (const payload of refused) {
      assert.deepEqual(extractRequestsFromReply(['```shades-request', JSON.stringify(payload), '```'].join('\n')), [], JSON.stringify(payload));
    }
  });

  it('reads a request the way your Mac does', () => {
    const block = (request) => extractRequestsFromReply(['```shades-request', JSON.stringify(request), '```'].join('\n'));
    const requests = (extra) => [
      { ask: `Send the note${extra}`, why: 'Reason' },
      { ask: 'Send the note', why: `Reason${extra}` },
      { idea: `Tidy${extra} up`, why: 'Reason', size: 'Small' },
      { choose: `Which${extra} one`, why: 'Reason', options: [{ label: 'One', does: 'First' }, { label: 'Two', does: 'Second' }] },
      { choose: 'Which one', why: 'Reason', options: [{ label: `On${extra}e`, does: 'First' }, { label: 'Two', does: 'Second' }] },
      { choose: 'Which one', why: 'Reason', options: [{ label: 'One', does: `Fir${extra}st` }, { label: 'Two', does: 'Second' }] },
    ];
    for (const request of requests('')) assert.equal(block(request).length, 1, JSON.stringify(request));
    for (const code of [0x00ad, 0x034f, 0x061c, 0x115f, 0x180e, 0x200b, 0x200d, 0x200e, 0x202e, 0x2060, 0x2064, 0x2069, 0x3164, 0xe000, 0xfe0f, 0xffa0, 0xfffe, 0xe0041, 0xe0100]) {
      for (const request of requests(`${String.fromCodePoint(code)}x`)) assert.deepEqual(block(request), [], `${code.toString(16)} ${Object.keys(request)[0]}`);
    }
  });

  it('refuses cross-origin T3 upload and asset URLs', () => {
    assert.equal(sameOriginUrl('http://127.0.0.1:3773', '/upload/123'), 'http://127.0.0.1:3773/upload/123');
    assert.throws(() => sameOriginUrl('http://127.0.0.1:3773', 'https://evil.example.com/upload/123'));
  });

  it('enforces HTTP headers, ETag/304, gzip, auth, CSRF, healthz privacy, and bridge auth', async () => {
    const dir = makeTempDir();
    const phoneToken = 'phone-secret-token-xyz';
    const bridgeToken = 'bridge-secret-token-abc';
    const hub = createHubServer({
      host: '127.0.0.1',
      port: 0,
      stateDir: dir,
      bridgeToken,
      autoConnectT3: false,
    });
    hub.state.syncAuth({ pairedHashes: [sha256Hex(phoneToken)] });
    hub.state.syncAssets([
      { path: '/app.js', type: 'text/javascript; charset=utf-8', body: 'const x = "' + 'a'.repeat(1500) + '";' },
    ]);

    const { port } = await hub.start();
    const base = `http://127.0.0.1:${port}`;
    try {
      const healthRes = await fetch(`${base}/healthz`);
      assert.equal(healthRes.status, 200);
      const health = await healthRes.json();
      assert.equal(health.ok, true);
      assert.equal(health.macAwake, false);
      assert.equal(health.t3Connected, false);
      assert.equal(JSON.stringify(health).includes(bridgeToken), false);
      assert.equal(JSON.stringify(health).includes(dir), false);

      const assetRes = await fetch(`${base}/app.js`, { headers: { 'Accept-Encoding': 'gzip' } });
      assert.equal(assetRes.status, 200);
      assert.equal(assetRes.headers.get('x-content-type-options'), 'nosniff');
      assert.equal(assetRes.headers.get('referrer-policy'), 'no-referrer');
      assert.equal(assetRes.headers.get('x-frame-options'), 'DENY');
      assert.ok(assetRes.headers.get('content-security-policy')?.includes("default-src 'none'"));
      const etag = assetRes.headers.get('etag');
      assert.ok(etag);

      const notModRes = await fetch(`${base}/app.js`, { headers: { 'If-None-Match': etag } });
      assert.equal(notModRes.status, 304);

      const unauthHello = await fetch(`${base}/hello`);
      assert.equal(unauthHello.status, 401);

      const authHello = await fetch(`${base}/hello`, { headers: { Authorization: `Bearer ${phoneToken}` } });
      assert.equal(authHello.status, 204);

      const badCsrf = await fetch(`${base}/act`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${phoneToken}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ act: 'seen', key: 'home' }),
      });
      assert.equal(badCsrf.status, 400);

      const wrongMethod = await fetch(`${base}/act`, {
        method: 'GET',
        headers: { Authorization: `Bearer ${phoneToken}` },
      });
      assert.equal(wrongMethod.status, 405);

      const missingPath = await fetch(`${base}/does-not-exist`);
      assert.equal(missingPath.status, 404);

      await assert.rejects(
        () => connectWebSocket(`ws://127.0.0.1:${port}/bridge`, { headers: { Authorization: 'Bearer wrong-token' } }),
        (err) => err.statusCode === 401,
      );
    } finally {
      await hub.stop();
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });
});
