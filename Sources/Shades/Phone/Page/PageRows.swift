enum PageRows {
    static let style = """
        .steps { position: relative; display: inline-flex; align-items: center; gap: 8px; min-width: 0; min-height: 24px; max-width: 100%;
          color: var(--secondary); font-size: calc(14em / 17); line-height: calc(20 / 14); text-align: left; }
        .steps::after { content: ''; position: absolute; inset: -10px 0; }
        .steps .phrase { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-variant-numeric: tabular-nums; }
        .steps .chevron { width: 12px; height: 12px; color: var(--secondary); flex: none; transition: transform var(--time-bar) var(--ease); }
        .steps[aria-expanded="true"] .chevron { transform: rotate(90deg); }
        .branch { margin: 2px 0 4px 9px; padding: 2px 0 2px 16px; border-left: 1px solid var(--border); display: flex; flex-direction: column; gap: 4px;
          color: var(--secondary); font-size: calc(13em / 17); line-height: calc(18 / 13); font-variant-numeric: tabular-nums; }
        .replybar { display: flex; flex-direction: column; justify-content: center; align-items: flex-start; gap: 2px; max-width: 100%; margin: 2px 0 -4px; padding: 4px 0; border-radius: 10px;
          font-size: calc(13em / 17); white-space: nowrap; text-align: left; }
        .mine .replybar { align-items: flex-end; text-align: right; }
        .replybar .summary { display: flex; flex-wrap: wrap; align-items: center; gap: 2px 6px; }
        .mine .replybar .summary { justify-content: flex-end; }
        .replybar b { color: var(--lilac); }
        .replybar .waiting { color: var(--error-text); font-weight: 600; }
        .replybar .unread { width: 8px; height: 8px; flex: none; border-radius: 50%; background: var(--violet); }
        .replybar span { color: var(--secondary); }
        .replybar .workline { display: flex; align-items: center; gap: 6px; max-width: 100%; }
        .replybar .working { max-width: 100%; overflow: hidden; text-overflow: ellipsis; font-variant-numeric: tabular-nums; }
        .replies { display: flex; align-items: center; gap: 10px; color: var(--secondary); font-size: calc(13em / 17); margin: 4px 0; }
        .replies::after { content: ''; flex: 1; border-top: 1px solid var(--border); }
        .new { display: flex; align-items: center; gap: 10px; color: var(--error-text); font-size: calc(13em / 17); font-weight: 600; margin: 4px 0; }
        .new::before { content: ''; flex: 1; height: 1px; background: var(--rim-line); }
        .digest.unread .over::before { content: ''; display: inline-block; width: 8px; height: 8px; flex: none; border-radius: 50%; background: var(--violet); }
        .digest .more { color: var(--lilac); font-size: calc(13em / 17); font-weight: 600; margin: 2px 0 0; }
        """

    static let listsStyle = """
        .section { display: flex; justify-content: space-between; align-items: baseline; margin: 20px 0 4px;
          padding: 0 calc(env(safe-area-inset-right, 0px) + var(--gutter)) 0 calc(env(safe-area-inset-left, 0px) + var(--gutter)); }
        .section button { color: var(--lilac); font-size: calc(14em / 17); font-weight: 500; margin: -12px 0; }
        .heading { display: flex; align-items: center; gap: var(--space-3); margin: 16px 0 4px;
          padding: 0 calc(env(safe-area-inset-right, 0px) + var(--gutter)) 0 calc(env(safe-area-inset-left, 0px) + var(--gutter)); }
        .heading b { color: var(--white); font-weight: 600; }
        .heading p { margin: 0; color: var(--secondary); font-size: calc(13em / 17); }
        .issue { flex-direction: column; align-items: stretch; justify-content: center; gap: 2px;
          padding-left: calc(env(safe-area-inset-left, 0px) + var(--gutter) + 52px); }
        .issue .line { display: flex; align-items: center; gap: 8px; color: var(--white); font-size: calc(15em / 17); font-weight: 500; min-width: 0; }
        .issue .line span:last-child { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
        .issue small { display: block; color: var(--secondary); font-size: calc(13em / 17); margin-left: 16px;
          white-space: nowrap; overflow: hidden; text-overflow: ellipsis; font-variant-numeric: tabular-nums; }
        .issue small.stalled { color: var(--warning); }
        .note { color: var(--secondary); text-align: center; font-size: calc(15em / 17); margin: 28px 16px; }
        .backlog { padding: 12px calc(env(safe-area-inset-right, 0px) + var(--gutter)) 12px calc(env(safe-area-inset-left, 0px) + var(--gutter)); border-bottom: 1px solid var(--border); }
        .backlog p { margin: 0; color: var(--white); font-size: calc(16em / 17); line-height: calc(24 / 16); overflow-wrap: anywhere; }
        .backlog small { display: block; margin-top: 3px; color: var(--secondary); font-size: calc(14em / 17); line-height: calc(20 / 14); overflow-wrap: anywhere; }
        .older { display: block; width: calc(100% - 32px); color: var(--lilac); background: none; border: 0; font: inherit; margin: 12px auto; }
        .older:disabled { color: var(--secondary); }
        """

    static let script = #"""
        const time = (at) => new Date(at).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });

        function when(at) {
          if (!at) return '';
          const mins = Math.floor(Math.max(0, Date.now() - at) / 60000);
          if (mins < 1) return 'now';
          if (mins < 60) return mins + 'm';
          const hours = Math.floor(mins / 60);
          if (hours < 24) return hours + 'h';
          const days = Math.floor(hours / 24);
          if (days < 7) return days + 'd';
          return new Date(at).toLocaleDateString([], { month: 'short', day: 'numeric' });
        }

        function workCatKey(item) {
          const base = item.cat || (view && view.cat) || 'sit/shades';
          return base.replace(/^[^/]+/, 'work');
        }

        function stepsLine(item) {
          const list = item.steps || [];
          const phrase = item.working || words.workedSteps(list.length);
          const art = item.working ? cat(workCatKey(item), 'step') : cat(item.cat || (view && view.cat) || 'sit/shades', 'step');
          if (!list.length) {
            const line = el('div', 'steps');
            line.append(art, el('span', 'phrase', phrase));
            return [line];
          }
          const id = item.id || phrase;
          const open = openSteps.has(id);
          const toggle = el('button', 'steps');
          toggle.type = 'button';
          toggle.setAttribute('aria-expanded', String(open));
          toggle.append(art, el('span', 'phrase', phrase), chevron());
          const branch = el('div', 'branch');
          branch.hidden = !open;
          for (const step of list) branch.append(el('span', null, step));
          toggle.onclick = () => {
            const next = branch.hidden;
            branch.hidden = !next;
            toggle.setAttribute('aria-expanded', String(next));
            if (next) openSteps.add(id); else openSteps.delete(id);
          };
          return [toggle, branch];
        }

        function replybar(item) {
          if (!item.replies && !item.working && !item.waiting) return null;
          const bar = el('button', 'replybar');
          bar.type = 'button';
          if (item.replies || item.waiting || item.unread || (item.faces && item.faces.length)) {
            const line = el('span', 'summary');
            for (const person of item.faces || []) line.append(person.cat ? cat(person.cat, true) : face(person.color));
            if (item.unread) line.append(el('span', 'unread'));
            if (item.waiting) line.append(el('span', 'waiting', 'Needs you'));
            if (item.replies) line.append(el('b', null, item.replies === 1 ? '1 reply' : item.replies + ' replies'));
            if (item.lastReply) line.append(el('span', null, item.lastReply));
            bar.append(line);
          }
          if (item.working) {
            const line = el('span', 'workline');
            line.append(cat(workCatKey(item), 'step'), el('span', 'working', item.working));
            bar.append(line);
          }
          bar.onclick = () => go(item.open, 'push');
          return bar;
        }

        function row(item, showSpeaker) {
          switch (item.kind) {
            case 'day': return el('div', 'day', item.text);
            case 'note': return el('p', 'note', item.text);
            case 'backlog': {
              const node = el('div', 'backlog');
              node.append(el('p', null, item.title));
              if (item.detail) node.append(el('small', null, item.detail));
              return node;
            }
            case 'older': {
              const node = el('button', 'note older', item.text);
              node.type = 'button';
              node.disabled = !!item.done;
              node.onclick = () => act({ act: 'older', key }, true);
              return node;
            }
            case 'message': return message(item, showSpeaker);
            case 'parent': {
              const node = message(item, showSpeaker);
              const bar = replybar(item);
              if (bar) node.append(bar);
              else node.append(button(words.openThread, () => go(item.open, 'push'), 'open'));
              node.querySelector('.bubble')?.addEventListener('click', (event) => {
                if (!selecting() && !event.target.closest('[role=link], button')) go(item.open, 'push');
              });
              return node;
            }
            case 'replies': return el('div', 'replies', item.text);
            case 'new': {
              const node = el('div', 'new', item.text);
              node.dataset.jump = item.detail;
              return node;
            }
            case 'digest': {
              const node = el('button', 'row chat digest' + (item.unread ? ' unread' : ''));
              node.type = 'button';
              const art = item.cat || (item.reply && item.reply.cat);
              const lead = art ? lit(tile(cat(art)), art) : tile(icon('threads'));
              const stack = el('span', 'stack');
              const over = el('span', 'over');
              over.append(el('span', 'who', item.title), el('time', null, when((item.reply && item.reply.at) || item.at)));
              stack.append(over, el('span', 'name', item.text || item.title));
              if (item.reply && item.reply.text) stack.append(el('p', 'preview', item.reply.text));
              if (item.more) stack.append(el('span', 'more', item.more === 1 ? '1 more reply' : item.more + ' more replies'));
              node.append(lead, stack);
              node.onclick = () => go(item.open, 'push');
              return node;
            }
            case 'section': {
              const node = el('div', 'section');
              node.append(el('span', null, item.title));
              if (item.clear) {
                const clear = el('button', null, words.clear);
                clear.type = 'button';
                clear.onclick = () => act({ act: 'clear', kind: item.clear });
                node.append(clear);
              }
              return node;
            }
            case 'heading': {
              const node = el('div', 'heading');
              const name = el('div');
              name.append(el('b', null, item.name), el('p', null, item.detail));
              node.append(lit(tile(cat(item.cat)), item.cat), name);
              return node;
            }
            case 'issue': {
              const node = el('button', 'row issue');
              node.type = 'button';
              const line = el('span', 'line');
              line.append(dot(item.dot), el('span', null, item.title));
              node.append(line);
              if (item.text) node.append(el('small', item.stalled ? 'stalled' : null, item.text));
              node.append(el('small', null, item.detail));
              node.onclick = () => { if (item.open) go(item.open, 'push'); else if (item.t3) openInT3(item.t3); };
              return node;
            }
            default: return card(item);
          }
        }
        """#
}
