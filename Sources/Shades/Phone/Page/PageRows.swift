enum PageRows {
    static let style = """
        .steps { position: relative; display: inline-flex; align-items: center; gap: 8px; min-width: 0; min-height: 24px; max-width: 100%;
          color: var(--secondary); font-size: calc(14em / 17); line-height: calc(20 / 14); text-align: left; }
        .steps::after { content: ''; position: absolute; inset: -10px 0; }
        .steps:active { opacity: .6; }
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
        .section { display: flex; justify-content: space-between; align-items: baseline; margin: 24px 0 4px;
          padding: 0 calc(env(safe-area-inset-right, 0px) + var(--gutter)) 0 calc(env(safe-area-inset-left, 0px) + var(--gutter)); }
        .section.backlog-head { margin: 24px 0 8px;
          padding: 0 calc(env(safe-area-inset-right, 0px) + var(--gutter) + 4px) 0 calc(env(safe-area-inset-left, 0px) + var(--gutter) + 4px); }
        .section button { color: var(--lilac); font-size: calc(14em / 17); font-weight: 500; margin: -12px 0; }
        .section button:active { opacity: .6; }
        .heading { display: flex; align-items: center; gap: var(--space-3); margin: 16px 0 4px;
          padding: 0 calc(env(safe-area-inset-right, 0px) + var(--gutter)) 0 calc(env(safe-area-inset-left, 0px) + var(--gutter)); }
        .heading b { color: var(--white); font-weight: 600; }
        .heading p { margin: 0; color: var(--secondary); font-size: calc(13em / 17); }
        .issue-wrap { display: flex; align-items: center; gap: 8px; padding-right: calc(env(safe-area-inset-right, 0px) + var(--gutter)); }
        .issue-wrap .issue { flex: 1; min-width: 0; padding-right: 0; }
        .issue-act { flex: none; padding: 0 14px; border-radius: var(--corner-pill);
          color: var(--body); background: var(--control); box-shadow: inset 0 0 0 1px var(--field-edge);
          font-size: calc(13em / 17); font-weight: 500; white-space: nowrap; }
        .issue-act:active { background: var(--control-hover); }
        .issue-act:disabled { opacity: .5; }
        .stopped { display: flex; align-items: center; gap: 10px; margin: 12px 0; padding: 12px 14px; border-radius: var(--corner-card);
          background: var(--raised); box-shadow: inset 0 0 0 1px var(--border); color: var(--body); font-size: calc(14em / 17); line-height: calc(20 / 14); }
        .stopped.quiet { color: var(--secondary); }
        .stopped .stopped-copy { flex: 1; min-width: 0; text-align: left; }
        .stopped .stopped-open { flex: 1; min-width: 0; text-align: left; color: inherit; }
        .stopped .stopped-act { flex: none; padding: 0 14px; border-radius: var(--corner-pill);
          color: var(--body); background: var(--control); box-shadow: inset 0 0 0 1px var(--field-edge);
          font-size: calc(13em / 17); font-weight: 500; white-space: nowrap; }
        .stopped .stopped-act:active { background: var(--control-hover); }
        .stopped .stopped-act:disabled { opacity: .5; }
        .stopped .stopped-close { flex: none; width: 44px; height: 44px; border-radius: 50%;
          display: grid; place-items: center; color: var(--secondary); }
        .stopped .stopped-close:active { background: var(--control); }
        .issue { flex-direction: column; align-items: stretch; justify-content: center; gap: 2px;
          padding-left: calc(env(safe-area-inset-left, 0px) + var(--gutter) + 52px); }
        .issue .line { display: flex; align-items: center; gap: 8px; color: var(--white); font-size: calc(15em / 17); font-weight: 500; min-width: 0; }
        .issue .line span:last-child { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
        .issue small { display: block; color: var(--secondary); font-size: calc(13em / 17); margin-left: 16px;
          white-space: nowrap; overflow: hidden; text-overflow: ellipsis; font-variant-numeric: tabular-nums; }
        .issue small.stalled { color: var(--warning); }
        .issue small.offline { color: var(--error-text); }
        .note { color: var(--secondary); text-align: center; font-size: calc(15em / 17); margin: 28px 16px; }
        .settings-card { margin: 0 calc(env(safe-area-inset-right, 0px) + var(--gutter)) 24px calc(env(safe-area-inset-left, 0px) + var(--gutter));
          background: var(--raised); border: 1px solid var(--border); border-radius: var(--corner-tight); overflow: hidden; }
        .backlog { position: relative; min-height: 56px; padding: 10px 12px; display: flex; flex-direction: column; justify-content: center; gap: 2px; }
        .backlog + .backlog::before { content: ''; position: absolute; left: 12px; right: 0; top: 0; border-top: 1px solid var(--border); }
        .backlog p { margin: 0; color: var(--white); font-size: calc(16em / 17); line-height: calc(24 / 16); font-weight: 500; overflow-wrap: anywhere; }
        .backlog small { display: block; color: var(--secondary); font-size: calc(12em / 17); line-height: calc(16 / 12); overflow-wrap: anywhere; }
        .routine { position: relative; width: 100%; min-height: 56px; padding: 10px 12px; display: flex; align-items: center; gap: 12px; text-align: left; }
        .routine + .routine::before { content: ''; position: absolute; left: 56px; right: 0; top: 0; border-top: 1px solid var(--border); }
        button.routine:active { background: var(--control); }
        .routine .well { width: 32px; height: 32px; flex: none; border-radius: var(--corner-tight); display: grid; place-items: center;
          background: var(--page); box-shadow: inset 0 0 0 1px var(--border); color: var(--secondary); }
        .routine .well .symbol { width: 16px; height: 16px; }
        .routine.warning .well { background: var(--warning-surface); color: var(--warning); }
        .routine.offline .well { background: var(--error-surface); color: var(--error-text); box-shadow: inset 0 0 0 1px var(--error-edge); }
        .routine.running .well { color: var(--lilac); }
        .routine .stack { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
        .routine .name { color: var(--white); font-size: calc(15em / 17); line-height: calc(20 / 15); font-weight: 500; overflow-wrap: anywhere; }
        .routine small { display: block; color: var(--secondary); font-size: calc(13em / 17); line-height: calc(18 / 13); font-variant-numeric: tabular-nums; }
        .routine.warning small { color: var(--warning); }
        .routine.offline small { color: var(--error-text); }
        .routine.running small { color: var(--lilac); }
        .routine .chevron { width: 14px; height: 14px; color: var(--secondary); flex: none; }
        .settings-card .note { min-height: 56px; margin: 0; padding: 10px 12px; display: flex; align-items: center; text-align: left; font-size: calc(14em / 17); }
        .older { display: block; width: calc(100% - 32px); color: var(--lilac); background: none; border: 0; font: inherit; margin: 12px auto; }
        .older:active { opacity: .6; }
        .older:disabled { color: var(--secondary); }
        .swipe { position: relative; overflow: hidden; touch-action: pan-y; }
        .swipe > .front { position: relative;
          transition: transform 355ms linear(0, .083, .245, .416, .566, .685, .777, .844, .892, .926, .95, .966, .977, .985, 1); }
        .swipe > .front:not(.lit) { background: var(--page); }
        .swipe .act { --along: 0; position: absolute; inset: 6px 16px 6px auto; width: 52px; border-radius: 16px;
          display: grid; place-items: center; background: var(--control); color: var(--white);
          opacity: var(--along); visibility: hidden;
          transform: scale(calc(.85 + .15 * var(--along))); transition: opacity 355ms ease-out, transform 355ms ease-out; }
        .swipe .act:active { opacity: .8; }
        .swipe.dragging .act, .swipe.swiped .act { visibility: visible; }
        """

    static let script = #"""
        const time = (at) => timeFormat ? timeFormat.format(at) : new Date(at).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });

        const SWIPE_OPEN = 76;
        const SWIPE_HALF = 26;
        const SWIPE_START = 10;
        const SWIPE_TOSS = 0.05;
        let shownRow = null;

        function closeSwiped() {
          if (shownRow) shownRow.close();
        }

        function swipe(front, action) {
          const wrap = el('div', 'swipe');
          const actBtn = el('button', 'act');
          actBtn.type = 'button';
          actBtn.setAttribute('aria-label', action.label);
          actBtn.append(icon(action.icon));
          actBtn.onclick = () => {
            close();
            action.run();
          };
          front.classList.add('front');
          wrap.append(actBtn, front);
          let from = null;
          let x = 0;
          let dragging = false;
          let eat = false;
          let moves = [];
          const put = (to, glide) => {
            front.style.transition = actBtn.style.transition = glide ? '' : 'none';
            front.style.transform = to ? 'translateX(' + to + 'px)' : '';
            actBtn.style.setProperty('--along', Math.min(1, -to / SWIPE_OPEN));
          };
          const close = () => {
            put(0, true);
            x = 0;
            wrap.classList.remove('swiped', 'dragging');
            if (shownRow === api) shownRow = null;
          };
          const api = { close };
          wrap.addEventListener('pointerdown', (event) => {
            eat = false;
            if (event.button > 0 || event.target.closest('.act') || event.clientX > window.innerWidth - 24) return;
            from = event.clientX;
            moves = [[event.timeStamp, from]];
            dragging = false;
          });
          wrap.addEventListener('pointermove', (event) => {
            if (from === null) return;
            if (!dragging && Math.abs(event.clientX - from) < SWIPE_START) return;
            if (!dragging) {
              dragging = true;
              wrap.classList.add('dragging');
              if (front.setPointerCapture) try { front.setPointerCapture(event.pointerId); } catch (_) {}
            }
            moves = moves.concat([[event.timeStamp, event.clientX]]).slice(-5);
            put(Math.max(-SWIPE_OPEN, Math.min(0, x + event.clientX - from)), false);
          });
          wrap.addEventListener('pointerup', (event) => {
            if (from === null) return;
            const [t0, x0] = moves[0];
            const dt = event.timeStamp - t0;
            const speed = dt > 0 ? (event.clientX - x0) / dt * 1000 : 0;
            const thrown = event.clientX - from + SWIPE_TOSS * speed;
            const opens = x ? thrown < SWIPE_HALF : thrown < -SWIPE_HALF;
            from = null;
            eat = dragging || x !== 0;
            wrap.classList.remove('dragging');
            if (!dragging) { if (x) close(); return; }
            if (!opens) return close();
            if (shownRow && shownRow !== api) shownRow.close();
            shownRow = api;
            x = -SWIPE_OPEN;
            put(-SWIPE_OPEN, true);
            wrap.classList.add('swiped');
          });
          wrap.addEventListener('pointercancel', () => {
            from = null;
            wrap.classList.remove('dragging');
            if (dragging) close();
          });
          wrap.addEventListener('click', (event) => {
            if (eat) { eat = false; event.preventDefault(); event.stopPropagation(); }
            else if (event.target.closest('.act')) close();
          }, true);
          return wrap;
        }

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
          let filled = false;
          const fillBranch = () => {
            if (filled) return;
            filled = true;
            for (let i = 0; i < list.length; i++) branch.appendChild(el('span', null, list[i]));
          };
          if (open) fillBranch();
          toggle.onclick = () => {
            const next = branch.hidden;
            if (next) fillBranch();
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
            case 'routine': {
              const state = item.text || 'scheduled';
              const cls = 'routine' + (state === 'offline' ? ' offline' : state === 'warning' ? ' warning' : state === 'running' ? ' running' : '');
              const node = item.open ? el('button', cls) : el('div', cls);
              if (item.open) {
                node.type = 'button';
                node.onclick = () => go(item.open, 'push');
              }
              const well = el('span', 'well');
              const glyph = state === 'running' ? 'routines' : state === 'warning' ? 'warning' : (state === 'paused' || state === 'offline') ? 'pause' : 'clock';
              well.append(icon(glyph));
              const stack = el('span', 'stack');
              stack.append(el('span', 'name', item.title));
              if (item.detail) stack.append(el('small', null, item.detail));
              node.append(well, stack);
              if (item.open) node.append(chevron());
              return node;
            }
            case 'older': {
              const node = el('button', 'note older', item.text);
              node.type = 'button';
              node.disabled = !!item.done;
              node.onclick = () => { olderAsked = view; act({ act: 'older', key }, true); };
              return node;
            }
            case 'message': return message(item, showSpeaker);
            case 'routed': return routedCard(item);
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
              const node = el('div', 'section' + (key.startsWith('b:') || key === 'routines' || key.startsWith('rt:') ? ' backlog-head' : ''));
              node.append(el('span', null, item.title));
              if (item.clear) {
                const clear = el('button', null, words.clear);
                clear.type = 'button';
                clear.onclick = () => act({ act: 'clear', kind: item.clear });
                node.append(clear);
              } else if (item.carryOnAll) {
                const all = el('button', 'section-act', words.carryOnAll(item.carryOnAll));
                all.type = 'button';
                all.onclick = () => {
                  all.disabled = true;
                  act({ act: 'carryOnAll' }).then((done) => { if (!done) all.disabled = false; });
                };
                node.append(all);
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
              if (item.text) node.append(el('small', item.dot === 'offline' ? 'offline' : item.stalled ? 'stalled' : null, item.text));
              node.append(el('small', null, item.detail));
              node.onclick = () => { if (item.open) go(item.open, 'push'); else if (item.t3) openInT3(item.t3); };
              if (!item.stop && !item.carryOn) return node;
              const wrap = el('div', 'issue-wrap');
              const action = el('button', 'issue-act', item.stop ? words.stop : words.carryOn);
              action.type = 'button';
              action.onclick = (event) => {
                event.stopPropagation();
                action.disabled = true;
                const payload = item.stop ? { act: 'stop', id: item.stop } : { act: 'carryOn', id: item.carryOn };
                act(payload).then((done) => { if (!done) action.disabled = false; });
              };
              wrap.append(node, action);
              return wrap;
            }
            case 'stopped': {
              const node = el('div', 'stopped' + (item.quiet ? ' quiet' : ''));
              if (item.open) {
                const link = el('button', 'stopped-open', item.text);
                link.type = 'button';
                link.onclick = () => go(item.open, 'push');
                node.append(link);
              } else {
                node.append(el('span', 'stopped-copy', item.text));
              }
              if (item.carryOn) {
                const goBtn = el('button', 'stopped-act', words.carryOn);
                goBtn.type = 'button';
                goBtn.onclick = () => {
                  goBtn.disabled = true;
                  act({ act: 'carryOn', id: item.carryOn }).then((done) => { if (!done) goBtn.disabled = false; });
                };
                node.append(goBtn);
              } else if (item.stopChildren && item.stopChildren.length) {
                const stopBtn = el('button', 'stopped-act', item.detail || words.stop);
                stopBtn.type = 'button';
                stopBtn.onclick = () => {
                  stopBtn.disabled = true;
                  act({ act: 'stopChildren', ids: item.stopChildren }).then((done) => { if (!done) stopBtn.disabled = false; });
                };
                node.append(stopBtn);
                if (item.thread) {
                  const closeBtn = el('button', 'stopped-close', '✕');
                  closeBtn.type = 'button';
                  closeBtn.setAttribute('aria-label', words.dismiss);
                  closeBtn.onclick = () => act({ act: 'dismissStoppedChildren', id: item.thread });
                  node.append(closeBtn);
                }
              }
              return node;
            }
            default: return card(item);
          }
        }
        """#
}
