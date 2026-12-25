import assert from 'node:assert/strict';
import fs from 'node:fs';
import { describe, it } from 'node:test';
import { answersTo } from '../src/actions.mjs';
import { answerIdOf, markOf, readAnswerId, ThreadRequests } from '../src/answers.mjs';
import { shownOn } from '../src/cards.mjs';
import { formatAskAnswerNote, formatChoiceAnswerNote, formatIdeaAnswerNote } from '../src/requests.mjs';
import { approvalSummary, parseAnswerForm, saysWhatItWouldDo, T3Client } from '../src/t3.mjs';
import { makeTempDir } from './helpers.mjs';

const read = (name) => JSON.parse(fs.readFileSync(new URL(name, import.meta.url), 'utf8'));

describe('What your Mac and the phone hub both have to say the same', () => {
  const { cards, approvals, questions } = read('shown-cards.json');
  const asked = ({ questions: parts }) => ({
    id: 'req-1', askedIn: 'th-1', form: parseAnswerForm(parts), text: parts[0].question, options: (parts[0].options || []).map(({ label }) => label), moreCount: parts.length - 1,
  });

  it('gives one card the same proof', () => {
    for (const { proof, ...card } of cards) assert.equal(shownOn(card), proof, `hub/src/cards.mjs and ShownCard.swift must prove one card the same: ${JSON.stringify(card)}`);
    for (const { kind, provider, item, related, summary, proof } of approvals) {
      assert.equal(approvalSummary(kind, { ...item, related }, provider), summary);
      assert.equal(shownOn({ id: 'req-1', askedIn: 'th-1', kind, summary }), proof, summary);
    }
    for (const question of questions) assert.equal(shownOn(asked(question)), question.proof, JSON.stringify(question.questions));
  });

  it('gives no two cards one proof, whichever part of them differs', () => {
    const proofs = [...cards, ...approvals.filter(({ summary }, index) => approvals.findIndex((one) => one.summary === summary) === index), ...questions].map(({ proof }) => proof);
    assert.equal(new Set(proofs).size, proofs.length);
  });

  it('sends the same for the same buttons of a question', () => {
    for (const question of questions) {
      for (const { given, sent } of question.answers) assert.deepEqual(answersTo(asked(question).form, given), sent, `hub/src/actions.mjs and T3Wire.answers must send the same for ${JSON.stringify(given)} to ${JSON.stringify(question.questions)}`);
    }
    assert.equal(answersTo(asked(questions[0]).form, [[3]]), null);
  });

  it('calls one request the same thing', () => {
    for (const { thread, run, kind, words, id } of read('answer-ids.json')) {
      assert.equal(answerIdOf(run, markOf({ threadId: thread, kind, words })), id, 'hub/src/answers.mjs and AnswerID.swift must name one request the same, or an answer on each could both be taken');
      assert.equal(readAnswerId(id).run, run);
    }
  });

  it('tells the thread the same words for one button', () => {
    for (const { ask, choice, idea, value, note } of read('answer-notes.json').filter(({ readFromWords }) => !readFromWords)) {
      const said = (choice && formatChoiceAnswerNote(choice, Number(value)))
        || (idea && formatIdeaAnswerNote(idea, value))
        || formatAskAnswerNote({ ask }, value === 'accept');
      assert.equal(said, note, 'hub/src/requests.mjs and Prompts+Changes.swift must say one answer the same, or neither can tell which button stood');
    }
  });
});

describe('An approval on your phone while the Mac sleeps', () => {
  const claude = (fields, related) => ({ title: null, nativeItemRef: { driver: 'claudeAgent', nativeId: 'n-1' }, ...fields, related });
  const codex = (fields, related) => ({ title: null, nativeItemRef: { driver: 'codex', nativeId: 'n-1' }, ...fields, related });

  // Outside the repo: these are the shapes T3 stores for Claude Code's and Codex's approvals.
  for (const [what, kind, item] of [
    ["a command of Claude's", 'command', claude({ prompt: 'npm test' }, { type: 'command_execution', input: 'npm test' })],
    ["a command of Claude's in one word", 'command', claude({ prompt: 'make' }, { type: 'command_execution', input: 'make' })],
    ["a command of Claude's that only its prompt has", 'command', claude({ prompt: 'npm test' }, { type: 'command_execution' })],
    ["an edit of Claude's", 'file-change', claude({ prompt: 'Edit: /srv/alpha/notes.md' }, { type: 'file_change', fileName: '/srv/alpha/notes.md' })],
    ["a read of Claude's", 'file-read', claude({ prompt: 'Read: /srv/alpha/notes.md' }, { type: 'dynamic_tool', toolName: 'Read', input: { file_path: '/srv/alpha/notes.md' } })],
    ["a connected tool of Claude's", 'command', claude({ prompt: 'mcp__notes__add: {"text":"Milk"}' }, { type: 'dynamic_tool', toolName: 'mcp__notes__add', input: { text: 'Milk' } })],
    ["a page Claude would fetch", 'command', claude({ prompt: 'WebFetch: {"url":"https://example.com"}' }, { type: 'web_search' })],
    ["a command of Codex's with a reason", 'command', codex({ prompt: 'npm test\ncwd /srv/alpha', reason: 'It needs the network.' }, { type: 'command_execution', input: 'npm test' })],
    ["a command of Codex's without one", 'command', codex({ prompt: 'npm test' }, { type: 'command_execution', input: 'npm test' })],
    ["files of Codex's with a reason", 'file-change', codex({ prompt: 'notes.md\nletters.md', reason: 'It tidies both.' }, { type: 'file_change', fileName: 'notes.md' })],
    ["a file of Codex's without one", 'file-change', codex({ prompt: 'Makefile' }, { type: 'file_change', fileName: 'Makefile' })],
    ['a patch diff file prompt', 'file-change', claude({ prompt: 'patch.diff' }, { type: 'file_change' })],
    ['a swift file prompt', 'file-change', claude({ prompt: 'edit.swift' }, { type: 'file_change' })],
    ['a nested tool file prompt', 'file-change', claude({ prompt: 'src/tool.mjs' }, { type: 'file_change' })],
    ['a README file prompt', 'file-change', claude({ prompt: 'README.md' }, { type: 'file_change' })],
    ['an edit README prompt', 'file-change', claude({ prompt: 'Edit README.md' }, { type: 'file_change' })],
    ['a write swift file prompt', 'file-change', claude({ prompt: 'Write src/app.swift' }, { type: 'file_change' })],
    ['an apply patch diff prompt', 'file-change', claude({ prompt: 'Apply patch.diff' }, { type: 'file_change' })],
    ['a bash script command prompt', 'command', claude({ prompt: 'bash script.sh' }, { type: 'command_execution' })],
    ['a sh deploy script command prompt', 'command', claude({ prompt: 'sh ./deploy.sh' }, { type: 'command_execution' })],
    ['a zsh -c npm test command prompt', 'command', claude({ prompt: '/bin/zsh -c "npm test"' }, { type: 'command_execution' })],
    ['a non-Codex zsh -lc npm test input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "/bin/zsh -lc 'npm test'" })],
    ['a bare bash -lc npm test input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "bash -lc 'npm test'" })],
    ['a homebrew bash -c git status input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "/opt/homebrew/bin/bash -c 'git status'" })],
    ['an env zsh -lc swift test input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "/usr/bin/env zsh -lc 'swift test'" })],
    ['an env -u PATH bash -c echo hi input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "/usr/bin/env -u PATH bash -c 'echo hi'" })],
    ['a Run colon wrapped zsh npm test prompt', 'command', claude({ prompt: "Run: /bin/zsh -lc 'npm test'" }, { type: 'command_execution' })],
    ['a Run colon npm test prompt', 'command', claude({ prompt: 'Run: npm test' }, { type: 'command_execution' })],
    ['a nested shell running git status', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "/bin/zsh -lc 'bash -c \"git status\"'" })],
    ['a pwsh -Command Get-ChildItem input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "pwsh -Command 'Get-ChildItem'" })],
    ['a cmd /c dir input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: 'cmd /c dir' })],
    ['a pwd command input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: 'pwd' })],
    ['a ls command input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: 'ls' })],
    ['a git status command prompt', 'command', claude({ prompt: 'git status' }, { type: 'command_execution' })],
    ['a run npm test command prompt', 'command', claude({ prompt: 'run npm test' }, { type: 'command_execution' })],
    ['an allow npm test command prompt', 'command', claude({ prompt: 'Allow npm test' }, { type: 'command_execution' })],
    ['an open macOS app command prompt', 'command', claude({ prompt: 'open /Applications/Safari.app' }, { type: 'command_execution' })],
    ['more permissions', 'permission', codex({ prompt: 'Use the network' })],
    ["a tool's question", 'mcp-elicitation', claude({ prompt: 'Which day?', appName: 'Calendar' })],
  ]) it(`takes your yes to ${what}`, () => assert.equal(saysWhatItWouldDo(kind, item), true));

  for (const [what, kind, item] of [
    ['nothing at all', 'command', claude({}, {})],
    ["only a command tool's name", 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution' })],
    ["only a command tool's name with punctuation", 'command', claude({ prompt: 'Terminal.' }, { type: 'command_execution', toolName: 'Terminal' })],
    ["only a command tool's name with hidden chars", 'command', claude({ prompt: 'Terminal\u200b' }, { type: 'command_execution', toolName: 'Terminal' })],
    ["a labeled command tool's name", 'command', claude({ prompt: 'Run: Terminal' }, { type: 'command_execution', toolName: 'Terminal' })],
    ["a doubly labeled command tool's name", 'command', claude({ prompt: 'Run: Run: Terminal' }, { type: 'command_execution', toolName: 'Terminal' })],
    ["a verb before a command tool's name", 'command', claude({ prompt: 'Run Terminal' }, { type: 'command_execution', toolName: 'Terminal' })],
    ["a labeled two-word tool's name", 'command', claude({ prompt: 'Run: Add note' }, { type: 'dynamic_tool', toolName: 'Add note' })],
    ['a generic run command prompt', 'command', claude({ prompt: 'Run command' }, { type: 'command_execution' })],
    ['a generic run a command prompt', 'command', claude({ prompt: 'Run a command' }, { type: 'command_execution' })],
    ['a generic run a shell command prompt', 'command', claude({ prompt: 'Run a shell command' }, { type: 'command_execution' })],
    ['a generic run a bash command prompt', 'command', claude({ prompt: 'Run a bash command' }, { type: 'command_execution' })],
    ['a generic execute shell command prompt', 'command', claude({ prompt: 'Execute shell command' }, { type: 'command_execution' })],
    ['a generic run a terminal command prompt', 'command', claude({ prompt: 'Run a terminal command' }, { type: 'command_execution' })],
    ['a generic execute a command prompt', 'command', claude({ prompt: 'Execute a command' }, { type: 'command_execution' })],
    ['a generic command execution prompt', 'command', claude({ prompt: 'Command execution' }, { type: 'command_execution' })],
    ['a generic shell execution prompt', 'command', claude({ prompt: 'Shell execution' }, { type: 'command_execution' })],
    ['a tool-labeled terminal prompt', 'command', claude({ prompt: 'Tool: Terminal' }, { type: 'command_execution', toolName: 'Terminal' })],
    ['a command-labeled terminal prompt', 'command', claude({ prompt: 'Command: Terminal' }, { type: 'command_execution', toolName: 'Terminal' })],
    ['a run-tool-labeled terminal prompt', 'command', claude({ prompt: 'Run tool: Terminal' }, { type: 'command_execution', toolName: 'Terminal' })],
    ['an allow-tool-labeled terminal prompt', 'command', claude({ prompt: 'Allow tool: Terminal' }, { type: 'command_execution', toolName: 'Terminal' })],
    ['an allow-labeled terminal prompt', 'command', claude({ prompt: 'Allow: Terminal' }, { type: 'command_execution', toolName: 'Terminal' })],
    ['an approve-labeled bash prompt', 'command', claude({ prompt: 'Approve: bash' }, { type: 'command_execution', toolName: 'bash' })],
    ['a use-tool-labeled CustomShell prompt', 'command', claude({ prompt: 'Use tool: CustomShell' }, { type: 'command_execution', toolName: 'CustomShell' })],
    ['an allow-command-labeled bash prompt', 'command', claude({ prompt: 'Allow command: bash' }, { type: 'command_execution', toolName: 'bash' })],
    ['a run tool bash prompt', 'command', claude({ prompt: 'Run tool bash' }, { type: 'command_execution', toolName: 'bash' })],
    ['an execute in Terminal prompt', 'command', claude({ prompt: 'Execute in Terminal' }, { type: 'command_execution', toolName: 'Terminal' })],
    ['a Terminal.app command prompt', 'command', claude({ prompt: 'Run: Terminal.app' }, { type: 'command_execution', toolName: 'Terminal' })],
    ['a custom toolName on item itself for command', 'command', claude({ toolName: 'CustomShell', prompt: 'Use CustomShell' }, { type: 'command_execution' })],
    ['a custom item toolName alongside dynamic_tool related toolName', 'command', claude({ toolName: 'CustomShell', prompt: 'Use CustomShell' }, { type: 'command_execution', toolName: 'dynamic_tool' })],
    ['an allow running shell commands prompt', 'command', claude({ prompt: 'Allow running shell commands' }, { type: 'command_execution' })],
    ['a use the Bash tool to run commands prompt', 'command', claude({ prompt: 'Use the Bash tool to run commands' }, { type: 'command_execution', toolName: 'Bash' })],
    ['a run a command in Terminal prompt', 'command', claude({ prompt: 'Run a command in Terminal' }, { type: 'command_execution', toolName: 'Terminal' })],
    ['a use Bash to run a command prompt', 'command', claude({ prompt: 'Use Bash to run a command' }, { type: 'command_execution', toolName: 'Bash' })],
    ['a run a script prompt', 'command', claude({ prompt: 'Run a script' }, { type: 'command_execution' })],
    ['an approve using the Terminal app prompt', 'command', claude({ prompt: 'Approve using the Terminal app' }, { type: 'command_execution', toolName: 'Terminal' })],
    ['a Terminal colon run prompt', 'command', claude({ prompt: 'Terminal: run' }, { type: 'command_execution', toolName: 'Terminal' })],
    ['a Terminal colon run command prompt', 'command', claude({ prompt: 'Terminal: run command' }, { type: 'command_execution', toolName: 'Terminal' })],
    ['a Terminal colon bash prompt', 'command', claude({ prompt: 'Terminal: bash' }, { type: 'command_execution', toolName: 'Terminal' })],
    ['a CustomTool colon run command prompt', 'command', claude({ prompt: 'CustomTool: run command' }, { type: 'command_execution', toolName: 'CustomTool' })],
    ['an unknown tool colon run command prompt without toolName', 'command', claude({ prompt: 'CustomTool: run command' }, { type: 'command_execution' })],
    ['a non-Codex wrapped empty shell input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "/bin/zsh -lc ''" })],
    ['a non-Codex wrapped bare bash shell input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "/bin/zsh -lc 'bash'" })],
    ['a non-Codex double-quoted empty shell input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: '/bin/bash -c ""' })],
    ['a wrapped empty shell input with leading zero-width space', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "\u200B/bin/zsh -lc ''" })],
    ['a bare bash -lc empty shell input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "bash -lc ''" })],
    ['a split-flag /bin/zsh -l -c empty shell input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "/bin/zsh -l -c ''" })],
    ['a homebrew bash -c empty shell input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "/opt/homebrew/bin/bash -c ''" })],
    ['an env zsh -lc empty shell input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "/usr/bin/env zsh -lc ''" })],
    ['a bare homebrew bash path input', 'command', claude({}, { type: 'command_execution', input: '/opt/homebrew/bin/bash' })],
    ['a bare usr local zsh path input', 'command', claude({}, { type: 'command_execution', input: '/usr/local/bin/zsh' })],
    ['a bare env zsh input with no command', 'command', claude({}, { type: 'command_execution', input: '/usr/bin/env zsh' })],
    ['a labeled env zsh prompt with no command', 'command', claude({ prompt: 'Run: /usr/bin/env zsh' }, { type: 'command_execution' })],
    ['a Run colon wrapped empty zsh prompt', 'command', claude({ prompt: "Run: /bin/zsh -lc ''" }, { type: 'command_execution' })],
    ['an Allow wrapped empty bash prompt', 'command', claude({ prompt: 'Allow /bin/bash -c ""' }, { type: 'command_execution' })],
    ['a Terminal colon wrapped empty zsh prompt', 'command', claude({ prompt: "Terminal: /bin/zsh -lc ''" }, { type: 'command_execution', toolName: 'Terminal' })],
    ['a Use zsh to run empty zsh prompt without colon', 'command', claude({ prompt: "Use zsh to run /bin/zsh -lc ''" }, { type: 'command_execution' })],
    ['a Use zsh to run colon empty zsh prompt', 'command', claude({ prompt: "Use zsh to run: /bin/zsh -lc ''" }, { type: 'command_execution' })],
    ['a bare shell with flags and no payload input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: '/bin/zsh -lc' })],
    ['a shell with end-of-options before empty payload input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "/bin/zsh -lc -- ''" })],
    ['a shell with long --login flag before -c empty payload input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "/bin/zsh --login -c ''" })],
    ['an env -u PATH bash -c empty payload input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "/usr/bin/env -u PATH bash -c ''" })],
    ['an env -S split-string empty zsh payload input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "/usr/bin/env -S 'zsh -lc \"\"'" })],
    ['a sh -c empty payload with dummy $0 arg input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "sh -c '' _" })],
    ['a nested wrapped empty shell input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "/bin/zsh -lc 'bash -c \"\"'" })],
    ['a pwsh -Command empty input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: "pwsh -Command ''" })],
    ['a cmd /c empty input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: 'cmd /c ""' })],
    ['a bash running a bare shell path input', 'command', claude({ prompt: 'Terminal' }, { type: 'command_execution', input: 'bash /bin/zsh' })],
    ['an allow ApplyPatch to edit a file prompt', 'file-change', claude({ prompt: 'Allow ApplyPatch to edit a file' }, { type: 'file_change', toolName: 'ApplyPatch' })],
    ['an ApplyPatch colon edit a file prompt', 'file-change', claude({ prompt: 'ApplyPatch: edit a file' }, { type: 'file_change', toolName: 'ApplyPatch' })],
    ['an allow file read prompt', 'file-read', claude({ prompt: 'Allow file read' }, { type: 'dynamic_tool', toolName: 'Read' })],
    ['an allow file edit prompt', 'file-change', claude({ prompt: 'Allow file edit' }, { type: 'file_change', toolName: 'Edit' })],
    ['a file-change with fileName Edit a file', 'file-change', claude({ prompt: 'Edit' }, { type: 'file_change', fileName: 'Edit a file' })],
    ['a file-change with fileName Edit tool', 'file-change', claude({ prompt: 'Edit' }, { type: 'file_change', fileName: 'Edit tool' })],
    ['a file-change with fileName Edit without toolName', 'file-change', claude({ prompt: 'Edit' }, { type: 'file_change', fileName: 'Edit' })],
    ['a bare shell path prompt', 'command', claude({ prompt: 'Run: /bin/zsh' }, { type: 'command_execution' })],
    ['a bare usr bin bash input', 'command', claude({}, { type: 'command_execution', input: '/usr/bin/bash' })],
    ['a custom item toolName alongside dynamic_tool for file-change', 'file-change', claude({ toolName: 'CustomPatcher', prompt: 'Use the CustomPatcher tool' }, { type: 'file_change', toolName: 'dynamic_tool' })],
    ['a Codex command with hidden-char-only reason', 'command', codex({ prompt: 'npm test', reason: '\u200b' }, { type: 'command_execution' })],
    ['a Codex command with whitespace and hidden-char-only reason', 'command', codex({ prompt: 'npm test', reason: ' \u200b\u202e ' }, { type: 'command_execution' })],
    ['an allow terminal to run prompt', 'command', claude({ prompt: 'Allow Terminal to run' }, { type: 'command_execution', toolName: 'Terminal' })],
    ['an allow terminal prompt', 'command', claude({ prompt: 'Allow Terminal' }, { type: 'command_execution', toolName: 'Terminal' })],
    ['an approve bash prompt', 'command', claude({ prompt: 'Approve bash' }, { type: 'command_execution', toolName: 'bash' })],
    ['an approve running a command prompt', 'command', claude({ prompt: 'Approve running a command' }, { type: 'command_execution' })],
    ['a use the CustomShell tool prompt', 'command', claude({ prompt: 'Use the CustomShell tool' }, { type: 'command_execution', toolName: 'CustomShell' })],
    ['a labeled placeholder command prompt', 'command', claude({ prompt: 'Run: a command' }, { type: 'command_execution' })],
    ['a command with only hidden chars', 'command', claude({}, { type: 'command_execution', input: '\u200b' })],
    ['a command with hidden chars hiding prompt', 'command', claude({ prompt: 'git status' }, { type: 'command_execution', input: '\u200b' })],
    ["only a connected tool's name", 'command', claude({ prompt: 'mcp__notes__add' }, { type: 'dynamic_tool', toolName: 'mcp__notes__add' })],
    ["only a tool's name in two words", 'command', claude({ prompt: 'Add note' }, { type: 'dynamic_tool', toolName: 'Add note' })],
    ["only the title of a tool", 'command', claude({ title: 'Run a script' }, { type: 'command_execution' })],
    ["an edit's name", 'file-change', claude({ prompt: 'Edit' }, { type: 'file_change' })],
    ['a generic edit a file prompt', 'file-change', claude({ prompt: 'Edit a file' }, { type: 'file_change' })],
    ['a generic edit file prompt', 'file-change', claude({ prompt: 'Edit file' }, { type: 'file_change' })],
    ['a generic write a file prompt', 'file-change', claude({ prompt: 'Write a file' }, { type: 'file_change' })],
    ['a generic write to a file prompt', 'file-change', claude({ prompt: 'Write to a file' }, { type: 'file_change' })],
    ['a generic write some files prompt', 'file-change', claude({ prompt: 'Write some files' }, { type: 'file_change' })],
    ['a generic modify multiple files prompt', 'file-change', claude({ prompt: 'Modify multiple files' }, { type: 'file_change' })],
    ['a generic apply file changes prompt', 'file-change', claude({ prompt: 'Apply file changes' }, { type: 'file_change' })],
    ['a generic apply patch prompt', 'file-change', claude({ prompt: 'Apply patch' }, { type: 'file_change' })],
    ['a generic apply changes prompt', 'file-change', claude({ prompt: 'Apply changes' }, { type: 'file_change' })],
    ['a generic edit tool prompt', 'file-change', claude({ prompt: 'Edit tool' }, { type: 'file_change' })],
    ['a generic write tool prompt', 'file-change', claude({ prompt: 'Write tool' }, { type: 'file_change' })],
    ['a generic read tool prompt', 'file-read', claude({ prompt: 'Read tool' }, { type: 'dynamic_tool', toolName: 'Read' })],
    ['a generic change tool prompt', 'file-change', claude({ prompt: 'Change tool' }, { type: 'file_change' })],
    ['a tool-labeled edit prompt', 'file-change', claude({ prompt: 'Tool: Edit' }, { type: 'file_change', toolName: 'Edit' })],
    ['a use edit prompt', 'file-change', claude({ prompt: 'Use Edit' }, { type: 'file_change', toolName: 'Edit' })],
    ['a use edit tool prompt', 'file-change', claude({ prompt: 'Use Edit tool' }, { type: 'file_change', toolName: 'Edit' })],
    ['a use the edit tool prompt', 'file-change', claude({ prompt: 'Use the Edit tool' }, { type: 'file_change', toolName: 'Edit' })],
    ['an allow write tool prompt', 'file-change', claude({ prompt: 'Allow Write tool' }, { type: 'file_change', toolName: 'Write' })],
    ['a use read tool prompt', 'file-read', claude({ prompt: 'Use Read tool' }, { type: 'dynamic_tool', toolName: 'Read' })],
    ['a use the CustomPatcher tool prompt', 'file-change', claude({ prompt: 'Use the CustomPatcher tool' }, { type: 'file_change', toolName: 'CustomPatcher' })],
    ['an allow-tool-labeled Edit prompt', 'file-change', claude({ prompt: 'Allow tool: Edit' }, { type: 'file_change', toolName: 'Edit' })],
    ['an allow-labeled Edit prompt', 'file-change', claude({ prompt: 'Allow: Edit' }, { type: 'file_change', toolName: 'Edit' })],
    ['an approve-file-labeled Edit prompt', 'file-change', claude({ prompt: 'Approve file: Edit' }, { type: 'file_change', toolName: 'Edit' })],
    ['a use-file-labeled Write prompt', 'file-change', claude({ prompt: 'Use file: Write' }, { type: 'file_change', toolName: 'Write' })],
    ['an allow-tool-labeled CustomPatcher prompt', 'file-change', claude({ prompt: 'Allow tool: CustomPatcher' }, { type: 'file_change', toolName: 'CustomPatcher' })],
    ['an allow-tool-labeled Read prompt', 'file-read', claude({ prompt: 'Allow tool: Read' }, { type: 'dynamic_tool', toolName: 'Read' })],
    ['an allow-labeled Read prompt', 'file-read', claude({ prompt: 'Allow: Read' }, { type: 'dynamic_tool', toolName: 'Read' })],
    ['a custom toolName on item itself for file-change', 'file-change', claude({ toolName: 'CustomPatcher', prompt: 'Use the CustomPatcher tool' }, { type: 'file_change' })],
    ['a Codex command with whitespace-only reason', 'command', codex({ prompt: 'npm test', reason: '   ' }, { type: 'command_execution' })],
    ['a command with whitespace-only prompt and non-empty title', 'command', claude({ prompt: '   ', title: 'Run a script' }, { type: 'command_execution' })],
    ['an allow edit prompt', 'file-change', claude({ prompt: 'Allow Edit' }, { type: 'file_change', toolName: 'Edit' })],
    ['an approve write prompt', 'file-change', claude({ prompt: 'Approve Write' }, { type: 'file_change', toolName: 'Write' })],
    ['a file-change whose fileName equals toolName', 'file-change', claude({ prompt: 'Edit' }, { type: 'file_change', toolName: 'Edit', fileName: 'Edit' })],
    ['a file-read whose fileName equals toolName', 'file-read', claude({ prompt: 'Read' }, { type: 'dynamic_tool', toolName: 'Read', fileName: 'Read' })],
    ['a generic change a file prompt', 'file-change', claude({ prompt: 'Change a file' }, { type: 'file_change' })],
    ['a generic change file prompt', 'file-change', claude({ prompt: 'Change file' }, { type: 'file_change' })],
    ['a generic change some files prompt', 'file-change', claude({ prompt: 'Change some files' }, { type: 'file_change' })],
    ['a placeholder a file prompt', 'file-change', claude({ prompt: 'a file' }, { type: 'file_change' })],
    ['a placeholder some files prompt', 'file-change', claude({ prompt: 'some files' }, { type: 'file_change' })],
    ['an edit that has no file yet', 'file-change', claude({ prompt: 'Edit' }, { type: 'file_change', fileName: 'file' })],
    ['an edit whose fileName is a file', 'file-change', claude({ prompt: 'Edit' }, { type: 'file_change', fileName: 'a file' })],
    ['an edit whose fileName is some files', 'file-change', claude({ prompt: 'Edit' }, { type: 'file_change', fileName: 'some files' })],
    ["an edit that has only its tool's result", 'file-change', claude({ prompt: 'Edit' }, { type: 'file_change', fileName: 'Edit result' })],
    ["a multi-word tool's result", 'file-change', claude({ prompt: 'Edit' }, { type: 'file_change', fileName: 'Multi Edit result' })],
    ['a generic Codex file-change prompt over placeholder file', 'file-change', codex({ prompt: 'Edit a file', reason: 'Update config' }, { type: 'file_change', fileName: 'file' })],
    ["a read's name", 'file-read', claude({ prompt: 'Read' }, { type: 'dynamic_tool', toolName: 'Read' })],
    ['a generic read a file prompt', 'file-read', claude({ prompt: 'Read a file' }, { type: 'dynamic_tool', toolName: 'Read' })],
    ['a generic read from a file prompt', 'file-read', claude({ prompt: 'Read from a file' }, { type: 'dynamic_tool', toolName: 'Read' })],
    ['a generic read file prompt', 'file-read', claude({ prompt: 'Read file' }, { type: 'dynamic_tool', toolName: 'Read' })],
    ["what may be only Codex's reason", 'command', codex({ prompt: 'It needs the network.' }, { type: 'command_execution' })],
    ["what may be only Codex's reason for files", 'file-change', codex({ prompt: 'It tidies both.' }, { type: 'file_change' })],
  ]) it(`takes no yes when it shows ${what}`, () => assert.equal(saysWhatItWouldDo(kind, item), false));

  it('treats whitespace-only and hidden-char-only Codex reason and prompt the same as Mac approvalSummary', () => {
    assert.equal(
      approvalSummary('command', codex({ prompt: 'npm test', reason: '   ' }, { type: 'command_execution' })),
      'Run a command\nCodex says: npm test',
    );
    assert.equal(
      approvalSummary('command', codex({ prompt: 'npm test', reason: '\u200b' }, { type: 'command_execution' })),
      'Run a command\nCodex says: npm test',
    );
    assert.equal(
      approvalSummary('command', codex({ prompt: 'npm test', reason: ' \u200b\u202e ' }, { type: 'command_execution' })),
      'Run a command\nCodex says: npm test',
    );
    assert.equal(
      approvalSummary('command', claude({ prompt: '   ', title: 'Run a script' }, { type: 'command_execution' })),
      'Run: Run a script',
    );
  });
});

describe('An answer the phone hub finds in a thread', () => {
  const words = ['Merge it'];
  const mark = markOf({ threadId: 'th-1', kind: 'ask', words });
  const reply = '```shades-request\n{"ask": "Merge it"}\n```';
  const threadWith = (...sent) => new ThreadRequests('th-1', {
    thread: { id: 'th-1' },
    runs: ['run-1', 'run-2', 'run-3'].map((id, index) => ({ id, ordinal: index + 1, status: 'completed', userMessageId: `m-${id}` })),
    turnItems: [
      { id: 'said', type: 'assistant_message', runId: 'run-2', text: reply },
      ...sent.map(([asked, runId], index) => ({ id: `item-${index}`, type: 'user_message', runId, messageId: answerIdOf(asked, mark), text: 'They pressed Allow.' })),
    ],
  });
  const standing = (...sent) => [Boolean(threadWith(...sent).answerTo('run-2', mark)), threadWith(...sent).mayHaveAnAnswer('run-2', mark)];

  it('is neither older nor newer than an asking when its run is not known', () => {
    assert.deepEqual(standing(), [false, false]);
    assert.deepEqual(standing(['run-1', 'run-1']), [false, false], 'it came before');
    assert.deepEqual(standing(['run-1', 'run-3']), [true, false], 'it came after');
    for (const run of [undefined, null, 'run-9']) {
      assert.deepEqual(standing(['run-1', run]), [false, true], String(run));
      assert.deepEqual(standing(['run-2', run]), [true, false], 'it has the ID of this very asking');
      assert.deepEqual(standing(['run-1', run], ['run-2', 'run-3']), [true, false]);
    }
  });

  it('rejects non-positive run ordinals and unknown-run spoken assistant messages, and taints answers when any copy is textOmitted or streaming', () => {
    const base = {
      thread: { id: 'th-1' },
      runs: [{ id: 'run-1', ordinal: 1, status: 'completed', userMessageId: 'm-u-1' }],
      messages: [
        { id: 'm-u-1', runId: 'run-1', role: 'user', text: 'Go' },
        { id: 'm-a-1', runId: 'run-1', role: 'assistant', text: reply },
      ],
      turnItems: [
        { id: 'u-1', ordinal: 0, type: 'user_message', runId: 'run-1', messageId: 'm-u-1', text: 'Go' },
        { id: 'a-1', ordinal: 1, type: 'assistant_message', runId: 'run-1', messageId: 'm-a-1', parentItemId: null, streaming: false, startedAt: '2026-11-05T04:00:00.000Z', updatedAt: '2026-11-05T04:00:00.000Z', text: reply },
      ],
    };
    for (const ordinal of [0, -1]) {
      const bad = structuredClone(base);
      bad.runs[0].ordinal = ordinal;
      assert.equal(new ThreadRequests('th-1', bad).isInFull, false, `ordinal ${ordinal}`);
    }
    const negTurns = new ThreadRequests('th-1', {
      runs: [{ id: 'run-a', ordinal: -2, status: 'completed' }, { id: 'run-b', ordinal: -1, status: 'completed' }],
      turnItems: [
        { id: 'said', type: 'assistant_message', runId: 'run-a', text: reply },
        { id: 'ans', type: 'user_message', runId: 'run-unknown', messageId: answerIdOf('run-b', mark), text: 'They pressed Allow.' },
      ],
    });
    assert.equal(negTurns.answerTo('run-a', mark), null);
    assert.equal(negTurns.mayHaveAnAnswer('run-a', mark), true);

    const unknownRun = structuredClone(base);
    unknownRun.messages.push({ id: 'm-stray', runId: 'run-99', role: 'assistant', text: 'Withdrawn.' });
    assert.equal(new ThreadRequests('th-1', unknownRun).isInFull, false);

    const omittedMsg = new ThreadRequests('th-1', {
      thread: { id: 'th-1' },
      runs: [
        { id: 'run-1', ordinal: 1, status: 'completed', userMessageId: 'm-u-1' },
        { id: 'run-2', ordinal: 2, status: 'completed', userMessageId: answerIdOf('run-1', mark) },
      ],
      messages: [
        { id: answerIdOf('run-1', mark), runId: 'run-2', role: 'user', text: '', textOmitted: true },
      ],
      turnItems: [
        { id: 'u-2', type: 'user_message', runId: 'run-2', messageId: answerIdOf('run-1', mark), text: 'They pressed Allow.' },
      ],
    });
    assert.equal(omittedMsg.answerTo('run-1', mark)?.text, null);
    assert.equal(omittedMsg.answerTo('run-1', mark)?.incomplete, true);
  });
});

describe('The ways an answer to a card can leave the phone hub', () => {
  const sources = new URL('../src/', import.meta.url);
  const naming = (words) => fs.readdirSync(sources).flatMap((file) => Array(fs.readFileSync(new URL(file, sources), 'utf8').split(words).length - 1).fill(file));

  it('are the two that read the card first', async () => {
    assert.deepEqual(naming('runtime-request.respond'), ['t3.mjs'], 'an answer to T3 goes only through T3Client.answerRequest');
    const client = new T3Client({ origin: 'http://127.0.0.1:1', stateDir: makeTempDir() });
    const sent = [];
    client.call = async (tag, payload) => { sent.push(payload); return {}; };
    await assert.rejects(client.dispatchMessage({ threadId: 'th-1', text: 'Yes', messageId: answerIdOf('run-1', 'a'.repeat(32)) }), /answerCard/);
    assert.deepEqual(sent, []);
    await client.dispatchMessage({ threadId: 'th-1', text: 'Go on', messageId: 'shades-continue:run-1:1' });
    assert.equal(sent.length, 1);
  });

  it('keep the same command when T3 only turns down steering, and take a new one when it still says no', async () => {
    const request = answerIdOf('run-1', 'a'.repeat(32));
    for (const [refusals, commands, refused] of [[0, [[request, 'steer']], []], [1, [[request, 'steer'], [request, undefined]], []], [2, [[request, 'steer'], [request, undefined], [`${request}:2`, undefined]], [1]]]) {
      const client = new T3Client({ origin: 'http://127.0.0.1:1', stateDir: makeTempDir() });
      const sent = [];
      const noted = [];
      client.getWholeThread = async () => ({});
      client.call = async (tag, { commandId, deliveryIntent }) => {
        sent.push([commandId, deliveryIntent]);
        if (sent.length <= refusals) throw Object.assign(new Error('Not now'), { rejected: true });
      };
      assert.equal(await client.answerCard({ threadId: 'th-1', request, answerTo: () => 'Yes', followUpBehavior: 'steer', lastRefused: 0, noteRefused: (number) => noted.push(number) }), true);
      assert.deepEqual([sent, noted], [commands, refused]);
    }
  });

  it('clears shellFresh when T3Client stops', () => {
    const client = new T3Client({ origin: 'http://127.0.0.1:1', stateDir: makeTempDir() });
    client.connected = true;
    client.shellFresh = true;
    client.stop();
    assert.deepEqual([client.connected, client.shellFresh], [false, false]);
  });
});
