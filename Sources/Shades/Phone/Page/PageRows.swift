enum PageRows {
    static let style = """
        .replybar { display: flex; flex-direction: column; justify-content: center; align-items: flex-start; gap: 2px; max-width: calc(100% - 12px); margin: 0 6px -4px; padding: 4px 8px; border-radius: 10px;
          font-size: calc(13em / 17); white-space: nowrap; text-align: left; }
        .mine .replybar { align-items: flex-end; text-align: right; }
        .replybar .summary { display: flex; flex-wrap: wrap; align-items: center; gap: 2px 6px; }
        .mine .replybar .summary { justify-content: flex-end; }
        .replybar b { color: var(--lilac); }
        .replybar .waiting { color: var(--error-text); font-weight: 600; }
        .replybar .unread { width: 8px; height: 8px; flex: none; border-radius: 50%; background: var(--violet); }
        .replybar span { color: var(--secondary); }
        .replybar .working { max-width: 100%; overflow: hidden; text-overflow: ellipsis; font-variant-numeric: tabular-nums; }
        .replies { display: flex; align-items: center; gap: 10px; color: var(--secondary); font-size: calc(13em / 17); margin: 14px 4px 4px; }
        .replies::after { content: ''; flex: 1; border-top: 1px solid var(--border); }
        .new { display: flex; align-items: center; gap: 10px; color: var(--error-text); font-size: calc(13em / 17); font-weight: 600; margin: 14px 4px 4px; }
        .new::before { content: ''; flex: 1; height: 1px; background: var(--rim-line); }
        .digest { display: block; width: 100%; text-align: left; padding: 12px 8px; border-bottom: 1px solid var(--border); }
        .digest h3 { margin: 0 0 6px; color: var(--white); font-size: calc(15em / 17); font-weight: 600; }
        .digest.unread h3::before { content: ''; display: inline-block; width: 8px; height: 8px; border-radius: 50%; background: var(--violet); margin-right: 6px; }
        .digest p { margin: 2px 0 6px; overflow: hidden; display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; }
        .digest small { color: var(--secondary); font-size: calc(13em / 17); }
        .digest .who { display: flex; align-items: center; gap: 6px; }
        .digest .more { color: var(--lilac); font-weight: 600; margin: 0; }
        """

    static let listsStyle = """
        .section { display: flex; justify-content: space-between; align-items: baseline; margin: 24px 0 6px; }
        .section button { color: var(--lilac); font-size: calc(15em / 17); margin: -12px 0; }
        .heading { display: flex; align-items: center; gap: 12px; margin: 18px 0 4px; }
        .heading b { color: var(--white); font-weight: 600; }
        .heading p { margin: 0; color: var(--secondary); font-size: calc(14em / 17); }
        .issue { display: block; width: 100%; text-align: left; padding: 8px 4px 8px 52px; border-radius: 12px; }
        .issue .line { display: flex; align-items: center; gap: 8px; color: var(--body); }
        .issue small { display: block; color: var(--secondary); font-size: calc(14em / 17); margin-left: 16px;
          white-space: nowrap; overflow: hidden; text-overflow: ellipsis; font-variant-numeric: tabular-nums; }
        .issue small.stalled { color: var(--warning); }
        .note { color: var(--secondary); text-align: center; font-size: calc(15em / 17); margin: 28px 16px; }
        .backlog { padding: 10px 4px; }
        .backlog p { margin: 0; color: var(--white); overflow-wrap: anywhere; }
        .backlog small { display: block; margin-top: 3px; color: var(--secondary); font-size: calc(14em / 17); overflow-wrap: anywhere; }
        .older { display: block; width: calc(100% - 32px); color: var(--lilac); background: none; border: 0; font: inherit; margin-block: 12px; }
        .older:disabled { color: var(--secondary); }
        """

    static let script = #"""
        const time = (at) => new Date(at).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });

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
          if (item.working) bar.append(el('span', 'working', item.working));
          bar.onclick = () => go(item.open);
          return bar;
        }

        function row(item) {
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
            case 'message': return message(item);
            case 'parent': {
              const node = message(item);
              const bar = replybar(item);
              if (bar) node.append(bar);
              else node.append(button(words.openThread, () => go(item.open), 'open'));
              node.querySelector('.bubble')?.addEventListener('click', (event) => {
                if (!selecting() && !event.target.closest('[role=link], button')) go(item.open);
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
              const node = el('button', 'digest' + (item.unread ? ' unread' : ''));
              node.type = 'button';
              node.append(el('h3', null, item.title), who(item, item.at), el('p', null, item.text || ''));
              if (item.reply) node.append(who(item.reply, item.reply.at), el('p', null, item.reply.text || ''));
              if (item.more) node.append(el('p', 'more', item.more === 1 ? '1 more reply' : item.more + ' more replies'));
              node.onclick = () => go(item.open);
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
              const node = el('button', 'issue');
              node.type = 'button';
              const line = el('span', 'line');
              line.append(dot(item.dot), el('span', null, item.title));
              node.append(line);
              if (item.text) node.append(el('small', item.stalled ? 'stalled' : null, item.text));
              node.append(el('small', null, item.detail));
              node.onclick = () => { if (item.open) go(item.open); else if (item.t3) openInT3(item.t3); };
              return node;
            }
            default: return card(item);
          }
        }

        function who(item, at) {
          const node = el('small', 'who');
          node.append(item.cat ? cat(item.cat, true) : face(item.color), item.name + ' · ' + time(at));
          return node;
        }
        """#
}
