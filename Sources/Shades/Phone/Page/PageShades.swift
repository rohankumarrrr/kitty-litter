enum PageShades {
    static let style = """
        .row.place.featured { margin: 8px calc(env(safe-area-inset-right, 0px) + var(--gutter)) 14px calc(env(safe-area-inset-left, 0px) + var(--gutter));
          width: calc(100% - env(safe-area-inset-left, 0px) - env(safe-area-inset-right, 0px) - var(--gutter) * 2);
          padding: 14px 16px; border-radius: var(--corner-card); }
        #shadeschips { display: flex; flex-wrap: nowrap; gap: var(--space-2); overflow-x: auto; max-width: 100%; padding: 4px 2px;
          -webkit-overflow-scrolling: touch; scrollbar-width: none; }
        #shadeschips::-webkit-scrollbar { display: none; }
        .kchip { display: inline-flex; align-items: center; gap: 6px; flex: none;
          padding: 0 14px 0 10px; border-radius: var(--corner-pill);
          background: var(--raised); box-shadow: inset 0 0 0 1px var(--border);
          color: var(--white); font-size: calc(14em / 17); line-height: calc(20 / 14); font-weight: 500; }
        .kchip:active { background: var(--control-hover); }
        .routed { display: flex; align-items: center; gap: var(--space-3); width: 100%; padding: 12px 14px;
          border-radius: var(--corner-card); text-align: left; color: var(--white); }
        .routed.tappable:active { opacity: .8; }
        .routed-copy { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
        .routed-action { color: var(--lilac); font-size: calc(13em / 17); line-height: calc(18 / 13); font-weight: 600;
          white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        .routed-title { color: var(--white); font-size: calc(15em / 17); line-height: calc(21 / 15); font-weight: 500;
          display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; overflow-wrap: anywhere; }
        .routed-detail { color: var(--secondary); font-size: calc(13em / 17); line-height: calc(18 / 13); overflow-wrap: anywhere; }
        .routed .chevron { width: 14px; height: 14px; color: var(--secondary); flex: none; }
        """

    static let script = #"""
        function insertShadesMention(slug) {
          const input = $('words');
          const prefix = '@' + slug + ' ';
          const current = input.value;
          let updated;
          if (current.startsWith('@')) {
            const space = current.search(/\s/);
            const rest = space === -1 ? '' : current.slice(space).replace(/^ +/, '');
            updated = rest ? prefix + rest : prefix;
          } else if (!current.trim()) {
            updated = prefix;
          } else {
            updated = prefix + current;
          }
          input.value = updated;
          keepDraft(boxOf(key), updated);
          fit();
          sendable();
          input.focus();
          if (input.setSelectionRange) input.setSelectionRange(updated.length, updated.length);
        }

        function renderShadesChips(next) {
          const strip = $('shadeschips');
          if (!strip) return;
          const list = next.key === 'shades' && Array.isArray(next.kittens) ? next.kittens : [];
          if (!list.length) {
            strip.hidden = true;
            strip.replaceChildren();
            delete strip.dataset.sig;
            return;
          }
          const sig = list.map((item) => item.slug + ':' + item.name + ':' + item.cat).join('|');
          if (strip.dataset.sig !== sig) {
            strip.dataset.sig = sig;
            strip.replaceChildren(...list.map((item) => {
              const chip = el('button', 'kchip');
              chip.type = 'button';
              chip.setAttribute('aria-label', 'Mention ' + item.name);
              chip.append(cat(item.cat, 'small'), el('span', null, item.name));
              chip.onclick = () => insertShadesMention(item.slug);
              return chip;
            }));
          }
          strip.hidden = false;
        }

        function routedCard(item) {
          const clickable = Boolean(item.open);
          const node = el(clickable ? 'button' : 'div', clickable ? 'routed lit tappable' : 'routed lit');
          if (clickable) node.type = 'button';
          lit(node, item.cat);
          const avatar = lit(tile(cat(item.cat || 'sit/shades')), item.cat);
          const copy = el('span', 'routed-copy');
          if (item.name) copy.append(el('span', 'routed-action', item.name));
          if (item.title) copy.append(el('span', 'routed-title', item.title));
          if (item.detail) copy.append(el('span', 'routed-detail', item.detail));
          node.append(avatar, copy);
          if (clickable) {
            node.append(chevron());
            node.onclick = () => go(item.open, 'push');
          }
          node.setAttribute('aria-label', [item.name, item.title, item.detail].filter(Boolean).join(', '));
          return node;
        }
        """#
}
