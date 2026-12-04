enum PageHome {
    static let style = """
        main { flex: 1; padding: 4px calc(env(safe-area-inset-right) + 16px) 24px calc(env(safe-area-inset-left) + 16px); }
        .group, .section span { color: var(--label); font-size: calc(12em / 17); font-weight: 500; letter-spacing: .09em; text-transform: uppercase; }
        .group { margin: 24px 0 6px; }
        .place { display: flex; align-items: center; gap: 12px; width: calc(100% + 16px); margin: 0 -8px; padding: 6px 8px; border-radius: 14px; text-align: left; }
        .place:active, .issue:active, .hit:active, .digest:active, .replybar:active { background: var(--raised); }
        .place .name { flex: 1; color: var(--body); }
        .place.unread .name { color: var(--white); font-weight: 600; }
        .count { background: var(--error); color: var(--page); border-radius: 999px; padding: 1px 8px; font-size: calc(13em / 17); font-weight: 700; font-variant-numeric: tabular-nums; }
        .unreadcount { color: var(--secondary); font-size: calc(13em / 17); font-variant-numeric: tabular-nums; }
        .dot { width: 8px; height: 8px; flex: none; background: var(--secondary); }
        """

    static let script = #"""
        function places(list) {
          const nodes = [];
          const glyphs = list.filter((place) => place.icon);
          let group;
          for (const place of list) {
            if (place.group && place.group !== group) nodes.push(el('h2', 'group', place.group));
            group = place.group;
            const button = el('button', 'place' + (place.unread || place.count ? ' unread' : ''));
            button.type = 'button';
            const art = place.icon ? icon(place.icon) : cat(place.cat);
            const lights = place.icon ? tile(art) : lit(tile(art), place.cat);
            if (place.icon) lights.style.setProperty('--light', drift(glyphs.indexOf(place), glyphs.length));
            button.append(lights);
            button.append(el('span', 'name', place.title));
            if (place.count) button.append(el('span', 'count', String(place.count)));
            else if (place.unread) button.append(el('span', 'unreadcount', String(place.unread)));
            if (place.dot) button.append(dot(place.dot));
            button.setAttribute('aria-label', [place.title, place.state, place.count && words.waiting(place.count), place.unread && words.unread(place.unread)].filter(Boolean).join(', '));
            button.onclick = () => go(place.key);
            nodes.push(button);
          }
          return nodes;
        }
        """#
}
