enum PageUsage {
    static let style = """
        #usageboard { padding: 0 calc(env(safe-area-inset-right, 0px) + var(--gutter)) 32px calc(env(safe-area-inset-left, 0px) + var(--gutter)); }
        #usageboard .group { padding: 0; }
        #rows[hidden] ~ #usageboard { display: none; }
        .usage-card { margin: 0 0 12px; padding: 12px; border-radius: var(--corner-card); background: var(--raised); box-shadow: inset 0 0 0 1px var(--border); }
        .usage-head { display: flex; align-items: baseline; justify-content: space-between; gap: 8px; margin-bottom: 8px; }
        .usage-head .name { color: var(--white); font-size: calc(16em / 17); line-height: calc(24 / 16); font-weight: 500; }
        .usage-small { color: var(--secondary); font-size: calc(13em / 17); line-height: calc(18 / 13); }
        .usage-window { padding: 6px 0; }
        .usage-window .usage-head { margin-bottom: 4px; }
        .usage-window .usage-head span:first-child { color: var(--body); font-size: calc(15em / 17); line-height: calc(20 / 15); }
        .usage-window .usage-head span:last-child { color: var(--body); font-size: calc(13em / 17); font-variant-numeric: tabular-nums; text-align: right; }
        .usage-meter { position: relative; height: 3px; margin: 6px 0; border-radius: var(--corner-pill); background: var(--glass-edge); }
        .usage-meter .fill { position: absolute; left: 0; top: 0; bottom: 0; border-radius: var(--corner-pill); background: var(--rim-line); }
        .usage-meter .tick { position: absolute; top: -3px; width: 2px; height: 9px; margin-left: -1px; background: var(--white); }
        .usage-switch { display: inline-grid; grid-auto-flow: column; gap: 2px; padding: 2px; margin: 0 8px 12px 0; border-radius: var(--corner-control); background: var(--control); }
        .usage-switch button { min-height: 44px; padding: 0 14px; border-radius: var(--corner-control); color: var(--secondary); font-size: calc(15em / 17); font-weight: 500; }
        .usage-switch button[aria-pressed="true"] { color: var(--white); background: var(--control-hover); box-shadow: inset 0 0 0 1px var(--glass-edge); }
        .usage-total { margin: 4px 0 0; color: var(--white); font-size: calc(30em / 17); line-height: calc(36 / 30); font-weight: 600; font-variant-numeric: tabular-nums; }
        .usage-line { margin: 2px 0 0; color: var(--secondary); font-size: calc(14em / 17); line-height: calc(20 / 14); }
        .usage-unpriced { margin: 6px 0 0; color: var(--warning); font-size: calc(14em / 17); line-height: calc(20 / 14); }
        .usage-detail { margin: 16px 0 6px; color: var(--body); font-size: calc(14em / 17); line-height: calc(20 / 14); min-height: calc(20em / 17); }
        .usage-chart { display: flex; align-items: flex-end; gap: 3px; height: 144px; padding-bottom: 20px; position: relative; touch-action: pan-y; }
        .usage-chart:focus-visible { outline: 2px solid var(--violet); outline-offset: 4px; border-radius: var(--corner-control); }
        .usage-chart .bar { flex: 1; position: relative; height: 100%; display: flex; align-items: flex-end; }
        .usage-chart .bar span { display: block; width: 100%; border-radius: 4px 4px 0 0; background: var(--dim); }
        .usage-chart .bar.current span { background: var(--secondary); }
        .usage-chart .bar.shown span { background: var(--white); }
        .usage-chart .bar.future span { height: 2px; background: var(--control); }
        .usage-chart .bar i { position: absolute; left: 50%; bottom: -20px; transform: translateX(-50%); color: var(--secondary); font-style: normal; font-size: calc(11em / 17); white-space: nowrap; }
        .usage-chart .bar.shown i { color: var(--white); }
        .usage-row { padding: 8px 0; }
        .usage-row .usage-head { margin-bottom: 0; }
        .usage-row .usage-head span:first-child { color: var(--white); font-size: calc(15em / 17); font-weight: 500; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; min-width: 0; }
        .usage-row .usage-head span:last-child { flex: none; color: var(--body); font-size: calc(13em / 17); font-variant-numeric: tabular-nums; }
        .usage-row.unpriced .usage-head span:last-child { color: var(--warning); }
        .usage-note { margin: 20px 0 0; color: var(--secondary); font-size: calc(12em / 17); line-height: calc(16 / 12); }
        .usage-problem { margin: 0 0 12px; color: var(--error-text); font-size: calc(14em / 17); line-height: calc(20 / 14); }
        """

    static let script = #"""
        let usageSpan = 'week';
        let usageMeasure = 'cost';
        let usageBar = null;
        let usageDrawn = '';

        function renderUsage(next) {
          const board = $('usageboard');
          const data = next && next.dashboard;
          board.hidden = !data;
          if (!data) { board.replaceChildren(); usageDrawn = ''; return; }
          if (!data.spans.some((span) => span.id === usageSpan)) usageSpan = data.spans.length ? data.spans[0].id : 'week';
          const drawn = JSON.stringify([data, usageSpan, usageMeasure, Boolean(next.macAsleep), Math.floor(Date.now() / 60000)]);
          if (drawn === usageDrawn) return;
          usageDrawn = drawn;
          const focused = usageFocus(board);
          const nodes = [];
          if (next.macAsleep && data.at) nodes.push(el('p', 'usage-line', 'Your Mac added these up at ' + new Date(data.at).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }) + ". It's asleep now, so they may be out of date."));
          if (data.problem) nodes.push(el('p', 'usage-problem', data.problem));
          if (data.limits.length) nodes.push(el('h2', 'group', 'Limits'));
          for (const provider of data.limits) nodes.push(usageCard(provider));
          const span = data.spans.find((each) => each.id === usageSpan);
          if (span) {
            nodes.push(el('h2', 'group', 'At API prices'));
            nodes.push(usageSwitch('Range', data.spans.map((each) => [each.id, each.title]), usageSpan, (id) => { usageSpan = id; usageBar = null; renderUsage(view); }));
            nodes.push(usageSwitch('Show', [['cost', 'Cost'], ['tokens', 'Tokens']], usageMeasure, (id) => { usageMeasure = id; renderUsage(view); }));
            const cost = usageMeasure === 'cost';
            nodes.push(el('p', 'usage-total', cost ? span.cost : span.tokens));
            nodes.push(el('p', 'usage-line', cost ? span.costLine : span.tokensLine));
            if (span.unpriced) nodes.push(el('p', 'usage-unpriced', span.unpriced));
            nodes.push(...usageChart(span, cost));
            if (span.models.length) nodes.push(el('h2', 'group', 'By model'), ...usageOrder(span.models, cost).map((line) => usageRow(line, cost)));
            if (span.providers.length) nodes.push(el('h2', 'group', 'By provider'), ...usageOrder(span.providers, cost).map((line) => usageRow(line, cost)));
          }
          if (data.note) nodes.push(el('p', 'usage-note', data.note));
          board.replaceChildren(...nodes);
          usageRefocus(board, focused);
        }

        function usageOrder(lines, cost) {
          return [...lines].sort((a, b) => cost ? (b.costUSD - a.costUSD) || (b.tokenCount - a.tokenCount) : b.tokenCount - a.tokenCount);
        }

        function usageAgo(at) {
          const minutes = Math.max(0, Math.floor((Date.now() - at) / 60000));
          if (minutes < 1) return 'checked just now';
          if (minutes < 60) return 'checked ' + minutes + 'm ago';
          const hours = Math.floor(minutes / 60);
          return hours < 24 ? 'checked ' + hours + 'h ago' : 'checked ' + Math.floor(hours / 24) + 'd ago';
        }

        function usageFocus(board) {
          const active = document.activeElement;
          if (!active || !board.contains(active)) return null;
          if (active.classList.contains('usage-chart')) return '.usage-chart';
          return active.dataset.usage ? '[data-usage="' + active.dataset.usage + '"]' : null;
        }

        function usageRefocus(board, selector) {
          const again = selector && board.querySelector(selector);
          if (again) again.focus({ preventScroll: true });
        }

        function usageMeter(fraction, tick) {
          const meter = el('div', 'usage-meter');
          const fill = el('div', 'fill');
          fill.style.width = Math.round(Math.min(Math.max(fraction, 0), 1) * 1000) / 10 + '%';
          meter.append(fill);
          if (typeof tick === 'number') {
            const mark = el('div', 'tick');
            mark.style.left = Math.round(Math.min(Math.max(tick, 0), 1) * 1000) / 10 + '%';
            meter.append(mark);
          }
          return meter;
        }

        function usageHead(left, right, rightClass) {
          const head = el('div', 'usage-head');
          head.append(el('span', '', left), el('span', rightClass || '', right));
          return head;
        }

        function usageCard(provider) {
          const card = el('section', 'usage-card');
          const head = el('div', 'usage-head');
          head.append(el('span', 'name', provider.name), el('span', 'usage-small', usageAgo(provider.checkedAt)));
          card.append(head);
          for (const limit of provider.windows.filter((each) => !each.resetsAt || each.resetsAt > Date.now())) {
            const row = el('div', 'usage-window');
            row.append(usageHead(limit.label, limit.line), usageMeter(limit.used, limit.tick));
            if (limit.pace) row.append(el('div', 'usage-small', limit.pace));
            card.append(row);
          }
          for (const note of provider.notes) card.append(el('div', 'usage-small', note));
          return card;
        }

        function usageSwitch(label, choices, picked, choose) {
          const group = el('div', 'usage-switch');
          group.setAttribute('role', 'group');
          group.setAttribute('aria-label', label);
          for (const [id, title] of choices) {
            const button = el('button', '', title);
            button.type = 'button';
            button.dataset.usage = id;
            button.setAttribute('aria-pressed', String(id === picked));
            button.onclick = () => { if (id !== picked) choose(id); };
            group.append(button);
          }
          return group;
        }

        function usageChart(span, cost) {
          const values = span.bars.map((bar) => cost ? bar.cost : bar.tokens);
          const largest = Math.max(0, ...values);
          const current = span.bars.findIndex((bar) => bar.current);
          let shown = usageBar !== null && usageBar < span.bars.length ? usageBar : current;
          const detail = el('p', 'usage-detail', shown >= 0 ? span.bars[shown].detail : '');
          const chart = el('div', 'usage-chart');
          chart.tabIndex = 0;
          chart.setAttribute('role', 'slider');
          chart.setAttribute('aria-label', span.id === 'weeks' ? 'Usage by week' : 'Usage by day');
          chart.setAttribute('aria-valuemin', '0');
          chart.setAttribute('aria-valuemax', String(Math.max(span.bars.length - 1, 0)));
          chart.setAttribute('aria-valuenow', String(Math.max(shown, 0)));
          chart.setAttribute('aria-valuetext', detail.textContent);
          const every = span.bars.length > 14 ? 7 : 1;
          const columns = span.bars.map((bar, index) => {
            const column = el('div', 'bar' + (bar.future ? ' future' : '') + (bar.current ? ' current' : '') + (index === shown ? ' shown' : ''));
            const fill = el('span');
            if (!bar.future) fill.style.height = largest > 0 && values[index] > 0 ? Math.max(2, Math.round(values[index] / largest * 1000) / 10) + '%' : '2px';
            column.append(fill);
            if (index % every === 0 || index === span.bars.length - 1) column.append(el('i', '', bar.label));
            chart.append(column);
            return column;
          });
          const pick = (index) => {
            if (!span.bars.length) return;
            const clamped = Math.min(Math.max(index, 0), span.bars.length - 1);
            if (clamped === shown) return;
            shown = clamped;
            usageBar = clamped;
            columns.forEach((column, each) => column.classList.toggle('shown', each === clamped));
            detail.textContent = span.bars[clamped].detail;
            chart.setAttribute('aria-valuenow', String(clamped));
            chart.setAttribute('aria-valuetext', detail.textContent);
          };
          const at = (event) => {
            const box = chart.getBoundingClientRect();
            return Math.floor((event.clientX - box.left) / Math.max(box.width, 1) * span.bars.length);
          };
          chart.onpointerdown = (event) => {
            if (chart.setPointerCapture && event.pointerId !== undefined) { try { chart.setPointerCapture(event.pointerId); } catch (error) {} }
            pick(at(event));
          };
          chart.onpointermove = (event) => { if (event.buttons) pick(at(event)); };
          chart.onkeydown = (event) => {
            if (event.key === 'ArrowLeft') { event.preventDefault(); pick(Math.max(shown, 0) - 1); }
            if (event.key === 'ArrowRight') { event.preventDefault(); pick(Math.max(shown, 0) + 1); }
          };
          return [detail, chart];
        }

        function usageRow(line, cost) {
          const row = el('div', 'usage-row' + (cost && line.unpriced ? ' unpriced' : ''));
          row.append(usageHead(line.name, cost ? line.cost : line.tokens), usageMeter(cost ? line.costShare : line.tokenShare));
          return row;
        }
        """#
}
