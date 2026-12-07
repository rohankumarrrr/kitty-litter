enum PageMessage {
    static let style = """
        .day, .when { text-align: center; color: var(--secondary); font-size: calc(12em / 17); line-height: calc(16 / 12); font-weight: 500; padding: 8px 0; margin: 0; }
        .msg { margin: 0; display: flex; flex-direction: column; align-items: flex-start; gap: 4px; }
        main.chat > .msg { content-visibility: auto; contain-intrinsic-size: auto 180px; }
        main.list .msg { margin: 20px calc(env(safe-area-inset-right, 0px) + var(--gutter)) 20px calc(env(safe-area-inset-left, 0px) + var(--gutter)); }
        .msg.mine { align-items: flex-end; }
        .speaker { display: flex; align-items: center; gap: 8px; color: var(--secondary); font-size: calc(12em / 17); line-height: calc(16 / 12); font-weight: 500; }
        .said { display: flex; align-items: flex-end; align-self: stretch; }
        .msg.mine .said { justify-content: flex-end; }
        .meta { color: var(--secondary); font-size: calc(12em / 17); line-height: calc(16 / 12); font-weight: 500; }
        .bubble { position: relative; width: 100%; max-width: none; padding: 0; border-radius: 0; color: var(--body);
          font-size: calc(16em / 17); line-height: calc(24 / 16); white-space: pre-wrap; overflow-wrap: anywhere; --under: var(--page); }
        .bubble.faded { color: var(--secondary); }
        .mine .bubble { width: auto; max-width: 85%; padding: 10px 14px; border-radius: 12px; --under: var(--fill, var(--selected)); background: var(--under); }
        .mine .bubble.faded { --under: color-mix(in srgb, var(--fill, var(--selected)) 55%, var(--page)); color: var(--secondary); }
        .msg.landed .bubble { outline: 2px solid var(--violet); outline-offset: 4px; border-radius: 8px; }
        .bubble code { font: calc(14em / 16) ui-monospace, Menlo, monospace; background: var(--control); padding: 1px 5px; border-radius: 4px; }
        .bubble pre code { background: none; padding: 0; border-radius: 0; }
        .bubble a, .bubble .link { color: var(--white); }
        .bubble .link { text-decoration: underline; text-decoration-color: var(--secondary); text-underline-offset: 2px; cursor: pointer; }
        .bubble > * { margin: 0; }
        .bubble > * + * { margin-top: 1em; }
        .bubble > * + h4 { margin-top: calc(16em / 18); }
        .bubble > .item + .item { margin-top: .25em; }
        .bubble h4 { font-size: calc(18em / 16); line-height: calc(24 / 18); font-weight: 600; color: var(--white); }
        .bubble strong { color: var(--white); font-weight: 600; }
        .bubble blockquote { padding-left: 16px; border-left: 3px solid var(--field-edge); }
        .bubble .item { display: flex; gap: .5em; }
        .bubble .marker { flex: none; min-width: .9em; color: var(--secondary); }
        .bubble .code { border-radius: 8px; background: var(--control); box-shadow: inset 0 0 0 1px var(--border); overflow: hidden; }
        .bubble pre { margin: 0; padding: 16px; font: calc(14em / 16)/1.5 ui-monospace, Menlo, monospace; white-space: pre; overflow-x: auto; }
        .bubble .copy { position: relative; display: block; margin: 0 0 -22px auto; padding: 0 12px; color: var(--lilac); font-size: calc(13em / 16); }
        .bubble .table { overflow-x: auto; }
        .bubble table { border-collapse: collapse; font-size: calc(14em / 16); white-space: normal; width: 100%; }
        .bubble th, .bubble td { overflow-wrap: normal; border: 1px solid var(--border); padding: 6px 10px; text-align: left; vertical-align: top; }
        .bubble th { color: var(--white); background: var(--raised); }
        .bubble hr { border: 0; border-top: 1px solid var(--border); margin: 1em 0; }
        .chip { display: inline-block; border-radius: 999px; padding: 0 8px; font-size: calc(14em / 17); font-weight: 600; color: var(--body);
          background: var(--control); box-shadow: inset 0 0 0 1px var(--field-edge); white-space: nowrap; }
        .chip[data-state=open] { color: var(--good); }
        .chip[data-state=merged] { color: var(--lilac); }
        .chip[data-state=closed] { color: var(--error-text); }
        .bubble.cut { max-height: calc(40.5em + 18px); overflow: hidden; }
        .bubble.cut::before { content: ''; position: absolute; left: 0; right: 0; bottom: 0; height: 4em; pointer-events: none;
          background: linear-gradient(transparent, var(--under)); }
        .more { color: var(--secondary); font-size: calc(14em / 17); margin: -8px 0 -12px; }
        .failure { color: var(--error-text); font-size: calc(13em / 17); margin: 2px 0 0; }
        .retry { color: var(--lilac); font-size: calc(14em / 17); font-weight: 600; margin: -8px 0 -12px; }
        .open, .react { color: var(--lilac); font-size: calc(14em / 17); font-weight: 600; margin: -8px 0 -12px; }
        .open:not(:focus), .react:not(:focus) { position: absolute; width: 1px; min-width: 0; height: 1px; min-height: 0; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
        .reactions { display: flex; flex-wrap: wrap; gap: 4px; margin: 4px 0 0; }
        .reactions button { position: relative; min-height: 32px; background: var(--control); box-shadow: inset 0 0 0 1px var(--field-edge);
          border-radius: 999px; padding: 0 10px; font-size: calc(15em / 17); }
        .reactions button::after { content: ''; position: absolute; inset: -6px 0; }
        .reactions button:active { background: var(--control-hover); }
        .bubble .link:active, .bubble .copy:active, .more:active, .retry:active, .context:active { opacity: .6; }
        .context { color: var(--secondary); font-size: calc(13em / 17); margin: 0 0 -6px; text-align: left; }
        @keyframes arrive { from { opacity: 0; transform: translateY(8px); } to { opacity: 1; transform: none; } }
        .new-here { animation: arrive 200ms var(--ease) both; }
        @keyframes enter { from { opacity: 0; transform: translateY(6px); } to { opacity: 1; transform: none; } }
        .opening { animation: enter 240ms var(--ease) var(--delay, 0ms) both; }
        """

    static let picturesStyle = """
        .pictures { display: flex; flex-wrap: wrap; gap: 6px; margin-top: 4px; max-width: 100%; }
        .mine .pictures { margin-left: auto; justify-content: flex-end; max-width: 85%; }
        .picture { max-width: 100%; max-height: 280px; border-radius: 8px; display: block; }
        .pictures.several .picture { width: 31%; max-width: 120px; height: 96px; object-fit: cover; }
        .web { color: var(--body); text-align: left; }
        .file { display: flex; align-items: center; gap: 8px; margin-top: 4px; padding: 8px 12px; border-radius: 12px; color: var(--body);
          background: var(--raised); box-shadow: inset 0 0 0 1px var(--field-edge); font-size: calc(14em / 17); max-width: 100%; overflow-wrap: anywhere; }
        .file.web:active { background: var(--control); }
        .sent-files { display: flex; flex-direction: column; gap: 8px; margin-top: 8px; width: 100%; max-width: 384px; }
        .sent-file { display: flex; align-items: center; gap: 12px; padding: 12px; border-radius: var(--corner-control);
          background: color-mix(in srgb, var(--control) 40%, var(--page)); box-shadow: inset 0 0 0 1px var(--border); cursor: pointer; }
        .sent-file-tile { flex: none; width: 40px; height: 40px; border-radius: var(--corner-tight); background: var(--raised);
          box-shadow: inset 0 0 0 1px var(--border); display: grid; place-items: center; color: var(--secondary);
          font-size: calc(11em / 17); font-weight: 600; letter-spacing: .02em; }
        .sent-file-info { min-width: 0; flex: 1; display: flex; flex-direction: column; gap: 2px; }
        .sent-file-name { color: var(--body); font-size: calc(14em / 17); line-height: calc(20 / 14); font-weight: 500;
          overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
        .sent-file-meta { color: var(--secondary); font-size: calc(12em / 17); line-height: calc(16 / 12);
          overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
        .sent-file-open { flex: none; min-width: 44px; min-height: 44px; padding: 0 12px; border-radius: var(--corner-tight);
          box-shadow: inset 0 0 0 1px var(--field-edge); color: var(--body); font-size: calc(13em / 17); font-weight: 500; }
        .sent-file-open:active { background: var(--control-hover); }
        .sent-file-open:disabled { opacity: .6; }
        """

    static let cutScript = #"""
        function countLines(text) {
          if (!text) return 0;
          let lines = 1;
          let run = 0;
          for (let i = 0; i < text.length; i++) {
            if (text.charCodeAt(i) === 10) {
              lines += 1;
              run = 0;
            } else {
              run += 1;
              if (run >= 20) {
                lines += 1;
                run = 0;
              }
            }
          }
          return lines;
        }

        function maybeTall(item) {
          if (item.markup) {
            let lines = 0;
            for (let i = 0; i < item.markup.length; i++) {
              const block = item.markup[i];
              if (i > 0) lines += block.kind === 'item' ? 0.5 : 1.5;
              if (block.kind === 'code') {
                lines += 2 + countLines(block.code);
              } else if (block.kind === 'table') {
                lines += 2 + (block.rows ? block.rows.length * 2.5 : 0);
              } else if (block.kind === 'rule') {
                lines += 2;
              } else if (block.spans) {
                let text = '';
                for (let j = 0; j < block.spans.length; j++) text += block.spans[j].text || '';
                lines += countLines(text);
              }
              if (lines >= 35) return true;
            }
            return false;
          }
          if (!item.text) return false;
          if (item.text.length > 700) return true;
          return countLines(item.text) >= 35;
        }

        const cutObserver = typeof IntersectionObserver === 'function'
          ? new IntersectionObserver((entries) => {
              const ready = [];
              for (let i = 0; i < entries.length; i++) {
                if (!entries[i].isIntersecting) continue;
                const msg = entries[i].target;
                cutObserver.unobserve(msg);
                if (msg._cutBubble && !measuredBubbles.has(msg._cutBubble)) ready.push(msg._cutBubble);
              }
              if (ready.length && measureCut(ready)) settle();
            }, { root: $('scroll'), rootMargin: '800px 0px' })
          : null;

        function measureCut(list) {
          const fresh = [];
          for (let i = 0; i < list.length; i++) {
            const bubble = list[i];
            if (measuredBubbles.has(bubble)) continue;
            measuredBubbles.add(bubble);
            fresh.push(bubble);
          }
          if (!fresh.length) return false;
          const lineHeight = parseFloat(getComputedStyle(fresh[0]).lineHeight);
          if (!lineHeight) return false;
          const limit = 40 * lineHeight;
          const long = [];
          for (let i = 0; i < fresh.length; i++) {
            if (fresh[i].scrollHeight > limit) long.push(fresh[i]);
          }
          for (let i = 0; i < long.length; i++) {
            const bubble = long[i];
            const id = bubble.closest('.msg').dataset.id;
            const open = expanded.has(id);
            bubble.classList.toggle('cut', !open);
            const more = el('button', 'more', open ? words.less : words.more);
            more.type = 'button';
            more.onclick = () => {
              if (expanded.has(id)) expanded.delete(id); else expanded.add(id);
              const cut = bubble.classList.toggle('cut');
              more.textContent = cut ? words.more : words.less;
            };
            bubble.parentNode.after(more);
          }
          return long.length > 0;
        }

        function cutLong(candidates) {
          const list = candidates || $('rows').querySelectorAll('.msg > .said > .bubble');
          if (!list.length) return;
          if (cutObserver && list.length > 4) {
            for (let i = 0; i < list.length; i++) {
              const msg = list[i].closest('.msg');
              if (msg && !measuredBubbles.has(list[i])) cutObserver.observe(msg);
            }
            return;
          }
          measureCut(list);
        }
        """#

    static let script = #"""
        let pressTimer = null;
        let pressStart = null;
        function stopPress() {
          clearTimeout(pressTimer);
          pressTimer = null;
          pressStart = null;
        }
        $('rows').addEventListener('pointerdown', (event) => {
          stopPress();
          if (event.button > 0 || selecting() || !event.target || !event.target.closest) return;
          if (event.target.closest('[role=link], button')) return;
          const bubble = event.target.closest('.bubble');
          const item = bubble && reactItems.get(bubble);
          if (!item) return;
          pressStart = [event.clientX || 0, event.clientY || 0];
          pressTimer = setTimeout(() => {
            stopPress();
            if (!selecting()) react(item);
          }, 420);
        });
        $('rows').addEventListener('pointermove', (event) => {
          if (!pressStart) return;
          if (Math.hypot((event.clientX || 0) - pressStart[0], (event.clientY || 0) - pressStart[1]) > 10) stopPress();
        });
        for (const name of ['pointerup', 'pointercancel', 'pointerleave']) $('rows').addEventListener(name, stopPress);

        function message(item, showSpeaker) {
          const node = el('div', 'msg' + (item.mine ? ' mine' : ''));
          if (item.context) {
            const context = el('button', 'context', item.context);
            context.type = 'button';
            context.onclick = () => go(item.open);
            node.append(context);
          }
          if (showSpeaker && !item.mine && (item.cat || item.name)) {
            const speaker = el('div', 'speaker');
            if (item.cat) speaker.append(cat(item.cat, 'group'));
            if (item.name) speaker.append(el('span', null, item.name));
            node.append(speaker);
          }
          if (item.sending || item.detail) {
            const meta = item.sending && item.detail ? words.sending + ' \u00b7 ' + item.detail : (item.sending ? words.sending : item.detail);
            node.append(el('div', 'meta', meta));
          }
          if ((item.working && item.kind !== 'parent') || (item.steps && item.steps.length)) {
            node.append(...stepsLine(item));
          }
          let bubble = null;
          const fileContext = item.thread ? { thread: item.thread, files: item.workspaceFiles || [] } : null;
          if (item.text || item.markup) {
            const said = el('div', 'said');
            bubble = el('div', 'bubble' + (item.faded ? ' faded' : ''));
            if (item.markup) {
              if (fillMarkup(bubble, item.markup, false, fileContext)) node._hasCode = true;
            } else {
              bubble.textContent = item.text;
            }
            if (item.mine && item.color) bubble.style.setProperty('--fill', item.color);
            if (maybeTall(item)) node._cutBubble = bubble;
            said.append(bubble);
            node.append(said);
          }
          if (item.files) {
            const pictures = el('div', 'pictures' + (item.files.filter((file) => file.picture).length > 1 ? ' several' : ''));
            item.files.forEach((file) => {
              if (file.picture) {
                const wrap = el('button', 'picture-btn');
                wrap.type = 'button';
                wrap.setAttribute('aria-label', file.name);
                const picture = el('img', 'picture');
                picture.onload = settle;
                picture.src = file.picture;
                picture.alt = file.name;
                wrap.append(picture);
                wrap.onclick = () => previewImageFile(file);
                pictures.append(wrap);
              } else if (file.web) {
                const host = new URL(file.web).host;
                const label = file.failed ? file.name + ' \u00b7 ' + words.couldntShow : words.pictureFrom(host);
                pictures.append(button(label, () => ask(file.web, () => act({ act: 'picture', id: item.id, value: file.web })), 'file web'));
              } else if (file.id && file.thread) {
                const chip = el('button', 'file file-btn');
                chip.type = 'button';
                chip.append(el('span', null, '\ud83d\udcc4 ' + file.name));
                const meta = formatFileBytes(file.size);
                if (meta) chip.append(el('span', 'file-btn-meta', meta));
                chip.onclick = () => previewAttachmentFile(file);
                pictures.append(chip);
              } else {
                pictures.append(el('div', 'file', '\ud83d\udcc4 ' + file.name));
              }
            });
            if (pictures.childElementCount) node.append(pictures);
          }
          if (item.workspaceFiles && item.workspaceFiles.length) {
            const list = el('div', 'sent-files');
            item.workspaceFiles.forEach((file) => {
              const card = el('div', 'sent-file');
              const badge = file.kind === 'Markdown' ? 'MD' : file.kind === 'Text' ? 'TXT' : file.kind === 'Image' ? 'IMG' : file.kind.slice(0, 4).toUpperCase();
              card.append(el('div', 'sent-file-tile', badge));
              const info = el('div', 'sent-file-info');
              info.append(el('div', 'sent-file-name', file.name));
              const detail = [file.kind, file.folder].filter(Boolean).join(' \u00b7 ');
              info.append(el('div', 'sent-file-meta', detail));
              card.append(info);
              card.onclick = () => previewWorkspaceFile(file);
              const openBtn = button(words.openFile, (event) => {
                event.stopPropagation();
                previewWorkspaceFile(file);
              }, 'sent-file-open');
              openBtn.setAttribute('aria-label', words.openFile + ' ' + file.name);
              card.append(openBtn);
              list.append(card);
            });
            node.append(list);
          }
          if (item.failure) node.append(el('div', 'failure', item.failure));
          if (item.retry) {
            node.append(button(words.retry, (event) => {
              event.target.disabled = true;
              act({ act: 'retry', id: item.id }).then((done) => { if (!done) event.target.disabled = false; });
            }, 'retry'));
          }
          if (item.reactions && item.reactions.length) {
            const marks = el('div', 'reactions');
            for (const reaction of item.reactions) marks.append(button(reaction.label, () => act({ act: 'react', id: item.id, value: reaction.value })));
            node.append(marks);
          }
          if (item.reactions && bubble && item.kind !== 'parent') {
            reactItems.set(bubble, item);
            node.append(button(words.react, () => react(item), 'react'));
          }
          return node;
        }
        """#

    static let markupScript = #"""
        function fillMarkup(target, blocks, noCopy, fileContext) {
          let hasCode = false;
          for (let i = 0; i < blocks.length; i++) {
            const block = blocks[i];
            if (block.kind === 'code') {
              hasCode = true;
              if (noCopy) {
                const box = el('div', 'code');
                box.append(el('pre', null, block.code));
                target.appendChild(box);
              } else {
                target.appendChild(code(block.code));
              }
              continue;
            }
            if (block.kind === 'table') {
              target.appendChild(table(block.rows, fileContext));
              continue;
            }
            if (block.kind === 'rule') {
              target.appendChild(el('hr'));
              continue;
            }
            const tag = block.kind === 'heading' ? 'h4' : block.kind === 'quote' ? 'blockquote' : block.kind === 'item' ? 'div' : 'p';
            const node = el(tag, block.kind === 'item' ? 'item' : null);
            let wordsNode = node;
            if (block.kind === 'item') {
              node.style.paddingLeft = (block.depth - 1) * 1.2 + 'em';
              wordsNode = el('span');
              node.append(el('span', 'marker', block.marker), wordsNode);
            }
            const spans = block.spans;
            if (spans && spans.length === 1) {
              const first = spans[0];
              if (!first.code && !first.strike && !first.italic && !first.bold && !first.pull && !first.link && !first.file) {
                wordsNode.textContent = first.text;
              } else {
                wordsNode.appendChild(span(first, fileContext));
              }
            } else if (spans) {
              for (let j = 0; j < spans.length; j++) wordsNode.appendChild(span(spans[j], fileContext));
            }
            target.appendChild(node);
          }
          return hasCode;
        }

        function span(part, fileContext) {
          let node = document.createTextNode(part.text);
          if (part.code) { const wrap = document.createElement('code'); wrap.appendChild(node); node = wrap; }
          if (part.strike) { const wrap = document.createElement('s'); wrap.appendChild(node); node = wrap; }
          if (part.italic) { const wrap = document.createElement('em'); wrap.appendChild(node); node = wrap; }
          if (part.bold) { const wrap = document.createElement('strong'); wrap.appendChild(node); node = wrap; }
          if (part.pull) {
            node = el('span', 'chip', part.pull.state ? part.text + ' · ' + part.pull.state : part.text);
            node.dataset.state = part.pull.state || '';
          }
          if (part.file && fileContext && fileContext.thread) {
            const link = el('span', 'link file-link');
            link.setAttribute('role', 'link');
            link.tabIndex = 0;
            link.dataset.file = part.file;
            link.appendChild(node);
            const openFile = () => {
              const matched = fileContext.files && fileContext.files.find((f) => f.path === part.file);
              if (matched) {
                previewWorkspaceFile(matched);
              } else {
                const segments = part.file.split('/');
                const name = segments[segments.length - 1] || part.file;
                const folder = segments.length > 1 ? segments.slice(0, -1).join('/') : '';
                previewWorkspaceFile({ thread: fileContext.thread, path: part.file, name, kind: '', folder, mime: '' });
              }
            };
            link.onclick = openFile;
            link.onkeydown = (event) => { if (event.key === 'Enter' || event.key === ' ') { event.preventDefault(); openFile(); } };
            return link;
          }
          if (!part.link || !/^https?:\/\//i.test(part.link)) return node;
          // Outside the repo: a browser lets a long press, a middle click or a new window follow any href.
          const link = el('span', 'link');
          link.setAttribute('role', 'link');
          link.tabIndex = 0;
          link.appendChild(node);
          const thread = fileContext && fileContext.thread ? fileContext.thread : null;
          link.onclick = () => ask(part.link, null, thread);
          // Outside the repo: an Enter that isn't held back goes on to press whatever the sheet just put the keyboard on.
          link.onkeydown = (event) => { if (event.key === 'Enter') { event.preventDefault(); ask(part.link, null, thread); } };
          return link;
        }

        function code(text) {
          const node = el('div', 'code');
          const copy = button(words.copy, async () => {
            try { await navigator.clipboard.writeText(text); } catch (error) { return; }
            copy.textContent = words.copied;
            setTimeout(() => { copy.textContent = words.copy; }, 1200);
          }, 'copy');
          node.append(copy, el('pre', null, text));
          return node;
        }

        function table(rows, fileContext) {
          const node = el('div', 'table');
          const grid = el('table');
          rows.forEach((row, index) => {
            const line = el('tr');
            for (const cell of row) {
              const box = el(index ? 'td' : 'th');
              box.append(...cell.map((part) => span(part, fileContext)));
              line.append(box);
            }
            grid.append(line);
          });
          node.append(grid);
          return node;
        }
        """#
}
