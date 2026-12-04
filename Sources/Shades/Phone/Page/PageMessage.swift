enum PageMessage {
    static let style = """
        .day { text-align: center; color: var(--secondary); font-size: calc(13em / 17); font-weight: 600; margin: 20px 0 6px; }
        .msg { margin: 6px 0; display: flex; flex-direction: column; align-items: flex-start; }
        .msg.mine { align-items: flex-end; }
        .msg.withcat { padding-left: 40px; }
        .said { display: flex; align-items: flex-end; gap: 8px; align-self: stretch; }
        .msg.mine .said { justify-content: flex-end; }
        .said .cat { margin-left: -40px; }
        .msg.withyou { padding-right: 40px; }
        .said .you { margin-right: -40px; }
        .meta { color: var(--secondary); font-size: calc(13em / 17); margin: 4px 12px 3px; }
        .bubble { position: relative; max-width: 86%; padding: 9px 14px; border-radius: 18px; color: var(--body);
          white-space: pre-wrap; overflow-wrap: anywhere; }
        .mine .bubble { --under: var(--fill, var(--selected)); background: var(--under); }
        .mine .bubble.faded { --under: color-mix(in srgb, var(--fill, var(--selected)) 55%, var(--page)); color: var(--secondary); }
        .bubble.lit { --under: var(--card-bottom-solid); }
        .bubble.lit.faded { --rim: color-mix(in srgb, var(--light) 55%, transparent); color: var(--secondary); }
        .msg.landed .bubble { outline: 2px solid var(--violet); outline-offset: 2px; }
        .bubble code { font: .9em ui-monospace, Menlo, monospace; }
        .bubble a, .bubble .link { color: var(--lilac); }
        .bubble .link { text-decoration: underline; text-decoration-color: color-mix(in srgb, var(--lilac) 50%, transparent); cursor: pointer; }
        .bubble > * { margin: 0; }
        .bubble > * + * { margin-top: .5em; }
        .bubble > .item + .item { margin-top: .15em; }
        .bubble h4 { font-size: 1em; color: var(--white); }
        .bubble strong { color: var(--white); }
        .bubble blockquote { padding-left: 10px; border-left: 3px solid var(--field-edge); }
        .bubble .item { display: flex; gap: .4em; }
        .bubble .marker { flex: none; min-width: .8em; }
        .bubble .code { border-radius: 10px; background: rgba(255, 255, 255, .06); box-shadow: inset 0 0 0 1px rgba(255, 255, 255, .06); }
        .bubble pre { margin: 0; padding: 8px 10px; font: calc(14em / 17)/1.4 ui-monospace, Menlo, monospace; white-space: pre; overflow-x: auto; }
        .bubble .copy { position: relative; display: block; margin: -8px 0 -18px auto; padding: 0 10px; color: var(--lilac); font-size: calc(13em / 17); }
        .bubble .table { overflow-x: auto; }
        .bubble table { border-collapse: collapse; font-size: calc(15em / 17); white-space: normal; }
        .bubble th, .bubble td { overflow-wrap: normal; border: 1px solid var(--field-edge); padding: 3px 8px; text-align: left; vertical-align: top; }
        .bubble th { color: var(--white); background: rgba(255, 255, 255, .04); }
        .bubble hr { border: 0; border-top: 1px solid var(--field-edge); margin: .6em 0; }
        .chip { display: inline-block; border-radius: 999px; padding: 0 8px; font-size: calc(14em / 17); font-weight: 600; color: var(--body);
          background: var(--control); box-shadow: inset 0 0 0 1px var(--field-edge); white-space: nowrap; }
        .chip[data-state=open] { color: var(--good); }
        .chip[data-state=merged] { color: var(--lilac); }
        .chip[data-state=closed] { color: var(--error-text); }
        .bubble.cut { max-height: calc(40.5em + 18px); overflow: hidden; }
        .bubble.cut::before { content: ''; position: absolute; left: 0; right: 0; bottom: 0; height: 4em; pointer-events: none;
          background: linear-gradient(transparent, var(--under)); }
        .more { color: var(--secondary); font-size: calc(14em / 17); margin: -8px 12px -12px; }
        .failure { color: var(--error-text); font-size: calc(13em / 17); margin: 3px 12px 0; }
        .retry { color: var(--lilac); font-size: calc(14em / 17); font-weight: 600; margin: -8px 12px -12px; }
        .open, .react { color: var(--lilac); font-size: calc(14em / 17); font-weight: 600; margin: -8px 12px -12px; }
        .open:not(:focus), .react:not(:focus) { position: absolute; width: 1px; min-width: 0; height: 1px; min-height: 0; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
        .reactions { display: flex; flex-wrap: wrap; gap: 4px; margin: 4px 8px 0; }
        .reactions button { position: relative; min-height: 32px; background: var(--control); box-shadow: inset 0 0 0 1px var(--field-edge);
          border-radius: 999px; padding: 0 10px; font-size: calc(15em / 17); }
        .reactions button::after { content: ''; position: absolute; inset: -6px 0; }
        .context { color: var(--secondary); font-size: calc(13em / 17); margin: 0 12px -6px; text-align: left; }
        """

    static let picturesStyle = """
        .pictures { display: flex; flex-wrap: wrap; gap: 4px; margin-top: 4px; max-width: 86%; }
        .mine .pictures { margin-left: auto; justify-content: flex-end; }
        .picture { max-width: 66%; max-height: 240px; border-radius: 14px; display: block; }
        .pictures.several .picture { width: 31%; max-width: 120px; height: 96px; object-fit: cover; }
        .web { color: var(--body); text-align: left; }
        .file { display: flex; align-items: center; gap: 8px; margin-top: 4px; padding: 8px 12px; border-radius: 12px; color: var(--body);
          background: var(--raised); box-shadow: inset 0 0 0 1px var(--field-edge); font-size: calc(14em / 17); max-width: 86%; overflow-wrap: anywhere; }
        """

    static let cutScript = #"""
        function cutLong() {
          const fresh = [...$('rows').querySelectorAll('.msg > .said > .bubble:not(.measured)')];
          fresh.forEach((bubble) => bubble.classList.add('measured'));
          const long = fresh.filter((bubble) => bubble.scrollHeight > 40 * parseFloat(getComputedStyle(bubble).lineHeight));
          for (const bubble of long) {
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
        }
        """#

    static let script = #"""
        function message(item) {
          const yours = item.mine && view.you;
          const node = el('div', 'msg' + (item.mine ? ' mine' : '') + (item.cat ? ' withcat' : '') + (yours ? ' withyou' : ''));
          if (item.context) {
            const context = el('button', 'context', item.context);
            context.type = 'button';
            context.onclick = () => go(item.open);
            node.append(context);
          }
          const meta = item.mine ? [item.sending ? words.sending : time(item.at)] : [item.name, item.detail, time(item.at)];
          node.append(el('div', 'meta', meta.filter(Boolean).join(' · ')));
          const said = el('div', 'said');
          if (item.cat) said.append(cat(item.cat));
          if (said.childElementCount || item.text || yours) node.append(said);
          if (item.text) {
            const bubble = el('div', 'bubble' + (item.mine ? '' : ' lit') + (item.faded ? ' faded' : ''));
            bubble.append(...(item.markup ? markup(item.markup) : [item.text]));
            if (item.mine && item.color) bubble.style.setProperty('--fill', item.color);
            if (!item.mine) lit(bubble, item.cat);
            said.append(bubble);
          }
          if (yours) said.append(you());
          if (item.files) {
            const pictures = el('div', 'pictures' + (item.files.filter((file) => file.picture).length > 1 ? ' several' : ''));
            item.files.forEach((file) => {
              if (file.picture) {
                const picture = el('img', 'picture');
                picture.onload = settle;
                picture.src = file.picture;
                picture.alt = file.name;
                pictures.append(picture);
              } else if (file.web) {
                const host = new URL(file.web).host;
                const label = file.failed ? file.name + ' · ' + words.couldntShow : words.pictureFrom(host);
                pictures.append(button(label, () => ask(file.web, () => act({ act: 'picture', id: item.id, value: file.web })), 'file web'));
              } else {
                pictures.append(el('div', 'file', '📄 ' + file.name));
              }
            });
            if (pictures.childElementCount) node.append(pictures);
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
          const bubble = node.querySelector('.bubble');
          if (item.reactions && bubble && item.kind !== 'parent') {
            bubble.addEventListener('click', (event) => {
              if (selecting() || event.target.closest('[role=link], button')) return;
              react(item);
            });
            node.append(button(words.react, () => react(item), 'react'));
          }
          return node;
        }
        """#

    static let markupScript = #"""
        function markup(blocks) {
          return blocks.map((block) => {
            if (block.kind === 'code') return code(block.code);
            if (block.kind === 'table') return table(block.rows);
            if (block.kind === 'rule') return el('hr');
            const node = el({ heading: 'h4', quote: 'blockquote', item: 'div' }[block.kind] || 'p', block.kind === 'item' ? 'item' : null);
            let words = node;
            if (block.kind === 'item') {
              node.style.paddingLeft = (block.depth - 1) * 1.2 + 'em';
              words = el('span');
              node.append(el('span', 'marker', block.marker), words);
            }
            words.append(...block.spans.map(span));
            return node;
          });
        }

        function span(part) {
          let node = document.createTextNode(part.text);
          for (const [on, tag] of [[part.code, 'code'], [part.strike, 's'], [part.italic, 'em'], [part.bold, 'strong']]) {
            if (!on) continue;
            const wrap = el(tag);
            wrap.append(node);
            node = wrap;
          }
          if (part.pull) {
            node = el('span', 'chip', part.pull.state ? part.text + ' · ' + part.pull.state : part.text);
            node.dataset.state = part.pull.state || '';
          }
          if (!part.link || !/^https?:\/\//i.test(part.link)) return node;
          // Outside the repo: a browser lets a long press, a middle click or a new window follow any href.
          const link = el('span', 'link');
          link.setAttribute('role', 'link');
          link.tabIndex = 0;
          link.append(node);
          link.onclick = () => ask(part.link);
          // Outside the repo: an Enter that isn't held back goes on to press whatever the sheet just put the keyboard on.
          link.onkeydown = (event) => { if (event.key === 'Enter') { event.preventDefault(); ask(part.link); } };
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

        function table(rows) {
          const node = el('div', 'table');
          const grid = el('table');
          rows.forEach((row, index) => {
            const line = el('tr');
            for (const cell of row) {
              const box = el(index ? 'td' : 'th');
              box.append(...cell.map(span));
              line.append(box);
            }
            grid.append(line);
          });
          node.append(grid);
          return node;
        }
        """#
}
