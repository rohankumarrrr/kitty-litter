enum PageHome {
    static let style = """
        main { flex: 1; padding: 4px 0 24px; }
        #intro[hidden] + #notify[hidden] + #rows { padding-top: calc(env(safe-area-inset-top, 0px) + var(--bar) + 20px); }
        #found { padding-top: calc(env(safe-area-inset-top, 0px) + 52px + 8px); }
        main.list.with-tabs { padding-bottom: calc(var(--tabs) + max(12px, calc(var(--foot) - 12px)) + 16px); }
        #app:has(#box:not([hidden])) main { padding-bottom: 12px; }
        main.chat { display: flex; flex-direction: column; gap: 20px; padding-left: calc(env(safe-area-inset-left, 0px) + var(--gutter)); padding-right: calc(env(safe-area-inset-right, 0px) + var(--gutter)); }
        .group, .section span { color: var(--secondary); font-size: calc(12em / 17); line-height: calc(16 / 12); font-weight: 500; }
        .group { margin: 20px 0 4px; padding: 0 calc(env(safe-area-inset-right, 0px) + var(--gutter)) 0 calc(env(safe-area-inset-left, 0px) + var(--gutter)); }
        .row { display: flex; align-items: center; gap: var(--space-3); width: 100%; min-height: 64px;
          padding: 12px calc(env(safe-area-inset-right, 0px) + var(--gutter)) 12px calc(env(safe-area-inset-left, 0px) + var(--gutter));
          border-radius: 0; text-align: left; }
        .row:active, .swipe > .row:active, .replybar:active { background: var(--raised); }
        .row .stack { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
        .row .name { color: var(--white); font-size: calc(16em / 17); line-height: calc(24 / 16); font-weight: 500; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        .row.unread .name { font-weight: 600; }
        .row .state { color: var(--secondary); font-size: calc(13em / 17); line-height: calc(18 / 13); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        .row.offline .state { color: var(--error-text); }
        .row .chevron { width: 14px; height: 14px; color: var(--secondary); flex: none; }
        .row .over { display: flex; align-items: center; gap: 6px; color: var(--secondary); font-size: calc(13em / 17); line-height: calc(18 / 13); }
        .row .over .who { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; min-width: 0; }
        .row .over time { flex: none; margin-left: auto; font-variant-numeric: tabular-nums; }
        .row .preview { margin: 0; color: var(--secondary); font-size: calc(14em / 17); line-height: calc(20 / 14);
          display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; }
        .row.chat { align-items: flex-start; min-height: 108px; padding-top: 14px; padding-bottom: 14px; border-bottom: 1px solid var(--border); }
        .count { background: var(--error); color: var(--page); border-radius: var(--corner-pill); padding: 1px 8px;
          font-size: calc(13em / 17); font-weight: 700; font-variant-numeric: tabular-nums; flex: none; }
        .unreadcount { color: var(--secondary); font-size: calc(13em / 17); font-variant-numeric: tabular-nums; flex: none; }
        .dot { width: 8px; height: 8px; border-radius: 50%; flex: none; background: var(--secondary); }
        .dot.offline { background: var(--error-text); }
        """

    static let tabsStyle = """
        #tabs { position: absolute; left: 50%; bottom: max(12px, calc(var(--foot) - 12px)); transform: translateX(-50%); z-index: 25;
          width: min(236px, calc(100% - 32px)); height: var(--tabs); padding: 6px; border-radius: 32px;
          display: grid; grid-template-columns: repeat(3, 1fr); align-items: center;
          background: var(--glass-surface); box-shadow: inset 0 0 0 1px var(--glass-edge), 0 8px 28px rgba(0, 0, 0, .55);
          -webkit-backdrop-filter: blur(22px); backdrop-filter: blur(22px); }
        #tabs button { position: relative; display: grid; place-items: center; width: 100%; height: 52px; border-radius: 26px; color: var(--secondary); }
        #tabs button:active { background: var(--control); }
        #tabs button.active { color: var(--white); background: var(--control); }
        #tabs .solid { display: none; }
        #tabs button.active .outline { display: none; }
        #tabs button.active .solid { display: block; }
        #tabs .badge { position: absolute; top: 7px; right: 10px; min-width: 18px; height: 18px; padding: 0 5px; border-radius: var(--corner-pill);
          display: grid; place-items: center; background: var(--error); color: var(--page);
          font-size: calc(11em / 17); line-height: 1; font-weight: 700; font-variant-numeric: tabular-nums; }
        """

    static let script = #"""
        for (const tab of $('tabs').querySelectorAll('button[data-tab]')) {
          tab.onclick = () => go(tab.dataset.tab, 'tab');
        }

        function places(list) {
          const items = list.filter((place) => !isTab(place.key));
          const glyphs = items.filter((place) => place.icon);
          const nodes = [];
          let group;
          for (const place of items) {
            if (place.group && place.group !== group && place.group !== words.tabTitles.home) nodes.push(el('h2', 'group', place.group));
            group = place.group;
            let node = drawn.get(place);
            if (!node) {
              const button = el('button', 'row place' + (place.featured ? ' featured lit' : '') + (place.unread || place.count ? ' unread' : '') + (place.dot === 'offline' ? ' offline' : ''));
              button.type = 'button';
              if (place.featured) lit(button, place.cat);
              const art = place.icon ? icon(place.icon) : cat(place.cat);
              const lights = place.icon ? tile(art) : lit(tile(art), place.cat);
              if (place.icon) lights.style.setProperty('--light', drift(glyphs.indexOf(place), glyphs.length));
              const stack = el('span', 'stack');
              stack.append(el('span', 'name', place.title));
              if (place.state) stack.append(el('span', 'state', place.state));
              button.append(lights, stack);
              if (place.count) button.append(el('span', 'count', place.count > 99 ? '99+' : String(place.count)));
              else if (place.unread) button.append(el('span', 'unreadcount', String(place.unread)));
              if (place.dot) button.append(dot(place.dot));
              button.append(chevron());
              button.setAttribute('aria-label', [place.title, place.state, place.count && words.waiting(place.count), place.unread && words.unread(place.unread)].filter(Boolean).join(', '));
              button.onclick = () => go(place.key, 'push');
              node = place.unread && (place.key.startsWith('c:') || place.key === 'shades')
                ? swipe(button, { label: words.markRead(place.title), icon: 'read', run: () => act({ act: 'read', key: place.key }) })
                : button;
              drawn.set(place, node);
            }
            nodes.push(node);
          }
          return nodes;
        }
        """#
}
