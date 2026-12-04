enum PageSearch {
    static let style = """
        #search { position: relative; display: flex; align-items: center; gap: 4px; min-height: 52px; padding: 4px 0; }
        #search .symbol { position: absolute; left: 12px; width: 18px; height: 18px; color: var(--secondary); pointer-events: none; }
        /* Outside the repo: Safari on iPhone zooms in on a field under 16px as you type. */
        #query { flex: 1; min-width: 0; font: inherit; font-size: max(16px, 1em); color: var(--white); caret-color: var(--lilac); background: var(--raised);
          border: 1px solid var(--field-edge); border-radius: var(--corner-control); padding: 8px 12px 8px 36px; min-height: 44px; }
        #query::placeholder, #words::placeholder, #code::placeholder, .card input::placeholder { color: var(--secondary); }
        #searchcancel { color: var(--lilac); padding: 0 8px; }
        #searchcancel:active { opacity: .6; }
        """

    static let hitsStyle = """
        .hit { flex-direction: column; align-items: stretch; justify-content: center; gap: 4px; border-bottom: 1px solid var(--border); }
        .hit small { color: var(--secondary); font-size: calc(12em / 17); line-height: calc(16 / 12); font-weight: 500; }
        .hit p { margin: 0; color: var(--body); font-size: calc(14em / 17); line-height: calc(20 / 14); overflow-wrap: anywhere;
          display: -webkit-box; -webkit-line-clamp: 3; -webkit-box-orient: vertical; overflow: hidden; }
        .hit b { color: var(--white); font-weight: 600; }
        """

    static let script = #"""
        let finding = null;
        function searching(open) {
          if (open) searchY = window.scrollY;
          $('top').classList.toggle('searching', open);
          away(false);
          for (const id of ['search', 'found']) $(id).hidden = !open;
          for (const id of ['bar', 'rows']) $(id).hidden = open;
          if (open) {
            for (const id of ['usage', 'intro', 'notify', 'tabs']) $(id).hidden = true;
          } else {
            if (view) renderHeader(view);
            $('notify').hidden = key !== 'activity' || !$('notifytext').textContent;
            updateTabs(key);
          }
          showBox();
          clearTimeout(finding);
          $('query').value = '';
          $('found').replaceChildren(el('p', 'note', words.searchHint));
          if (open) { window.scrollTo(0, 0); $('query').focus(); }
          else window.scrollTo(0, searchY);
        }
        $('find').addEventListener('click', () => searching(true));
        $('searchcancel').addEventListener('click', () => {
          searching(false);
          seen();
        });
        $('search').addEventListener('submit', (event) => { event.preventDefault(); $('query').blur(); });
        $('query').addEventListener('input', () => { clearTimeout(finding); finding = setTimeout(find, 250); });

        async function find() {
          const asked = $('query').value;
          if (asked.trim().length < 2) return $('found').replaceChildren(el('p', 'note', words.searchHint));
          const holding = pass;
          const response = await request('/search', { words: asked });
          if (asked !== $('query').value || $('search').hidden) return;
          if (response && response.status === 401) return refused(holding);
          if (!response || !response.ok) return banner(response && response.status === 409 ? words.gone : words.unreachable);
          banner('');
          const result = await response.json();
          const hits = result.found.map((item) => {
            const node = el('button', 'row hit');
            node.type = 'button';
            node.append(el('small', null, item.name + ' · ' + item.detail), marked(item.text, item.marks));
            node.onclick = () => {
              landing = { key: item.open, id: item.id };
              searching(false);
              if (item.open === key && view) show(view); else go(item.open, 'push');
            };
            return node;
          });
          if (!hits.length) hits.push(el('p', 'note', words.searchNothing));
          if (result.more) hits.push(el('p', 'note', words.searchMore(result.found.length)));
          $('found').replaceChildren(...hits);
        }

        function marked(text, marks) {
          const node = el('p');
          let at = 0;
          for (const [start, length] of marks) {
            if (start < at) continue;
            node.append(text.slice(at, start), el('b', null, text.slice(start, start + length)));
            at = start + length;
          }
          node.append(text.slice(at));
          return node;
        }
        """#
}
