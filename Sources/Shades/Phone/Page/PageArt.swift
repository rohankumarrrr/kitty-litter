enum PageArt {
    static let style = """
        .lit { --light: var(--shades); position: relative;
          background: radial-gradient(70% 64.8% at 50% 108.64%, color-mix(in srgb, var(--rim, var(--light)) 30%, transparent), transparent 72%),
            linear-gradient(var(--card-top), var(--card-bottom));
          box-shadow: inset 0 0 0 1px rgba(255, 255, 255, .07); }
        .lit::after { content: ''; position: absolute; inset: 0; border-radius: inherit; padding: 1.2px; pointer-events: none;
          background: linear-gradient(transparent 58%, color-mix(in srgb, var(--rim, var(--light)) 55%, transparent) 82%, var(--rim, var(--light)));
          -webkit-mask: linear-gradient(#000 0 0) content-box, linear-gradient(#000 0 0); -webkit-mask-composite: xor; mask-composite: exclude; }
        .tile { --light: var(--shades); position: relative; flex: none; width: 40px; height: 40px; border-radius: 22.5%; display: grid; place-items: center;
          color: var(--white);
          background: radial-gradient(100% 60% at 50% 100%, color-mix(in srgb, var(--light) 45%, transparent), transparent),
            linear-gradient(var(--card-top-solid), var(--card-bottom-solid)); }
        .tile::after { content: ''; position: absolute; inset: 0; border-radius: inherit; padding: 1.5px; pointer-events: none;
          background: linear-gradient(rgba(255, 255, 255, .22), transparent 40%, transparent 60%, var(--light));
          -webkit-mask: linear-gradient(#000 0 0) content-box, linear-gradient(#000 0 0); -webkit-mask-composite: xor; mask-composite: exclude; }
        .tile.large { width: 72px; height: 72px; }
        """

    static let facesStyle = """
        .cat { width: 32px; height: 32px; flex: none; image-rendering: -webkit-optimize-contrast; image-rendering: pixelated; }
        .cat.small { width: 16px; height: 16px; }
        .cat.step, .cat.group { width: 20px; height: 20px; }
        .cat.bar { width: 24px; height: 24px; }
        .cat.large { width: 48px; height: 48px; }
        .face { width: 16px; height: 16px; flex: none; border-radius: 4px; background: var(--selected); box-shadow: inset 0 0 0 1px var(--dim); }
        .you { width: 32px; height: 32px; flex: none; border-radius: 50%; object-fit: cover; box-shadow: 0 0 0 .5px var(--border); }
        .you.small { width: 16px; height: 16px; }
        """

    static let script = #"""
        function cat(key, size) {
          const kind = size === true ? 'small' : size;
          const node = el('img', kind ? 'cat ' + kind : 'cat');
          node.alt = '';
          node.src = '/cat/dark/' + key + '.png';
          return node;
        }

        function chevron() {
          const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
          svg.setAttribute('viewBox', '0 0 24 24');
          svg.setAttribute('aria-hidden', 'true');
          svg.setAttribute('class', 'symbol chevron');
          const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
          path.setAttribute('d', 'M9 6l6 6-6 6');
          svg.append(path);
          return svg;
        }

        function lit(node, key) {
          const jacket = (key || '').split('/')[1];
          if (jacket && jacket !== 'shades') node.style.setProperty('--light', '#' + jacket);
          else node.style.removeProperty('--light');
          return node;
        }

        function drift(index, count) {
          return 'hsl(' + (172 + 172 * index / Math.max(count - 1, 1)) + ' 100% 68%)';
        }

        function tile(child) {
          const node = el('span', 'tile');
          node.append(child);
          return node;
        }

        function you(small) {
          const node = el('img', small ? 'you small' : 'you');
          node.alt = '';
          node.src = view.you;
          return node;
        }
        function face(color) {
          if (view.you) return you(true);
          const node = el('span', 'face');
          if (color) node.style.background = color;
          return node;
        }

        const icons = {
          activity: ['M6 16v-5a6 6 0 0 1 12 0v5l2 2H4z', 'M10 21h4'],
          threads: ['M4 4h11a1 1 0 0 1 1 1v7a1 1 0 0 1-1 1H9l-4 3v-3H4a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1z',
            'M19 9h1a1 1 0 0 1 1 1v6a1 1 0 0 1-1 1h-1v3l-4-3h-4a1 1 0 0 1-1-1v-1'],
          read: ['M3 10l9-6 9 6v9a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1z', 'M3 10l9 6 9-6'],
          done: ['M5 12.5l4.5 4.5L19 7.5'],
          ignore: ['M6 6l12 12', 'M18 6L6 18'],
          video: ['M4 6a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2z', 'M10 9l5 3-5 3z'],
          pdf: ['M6 3h8l4 4v14H6z', 'M14 3v4h4', 'M9 13h6', 'M9 17h4'],
          doc: ['M6 3h8l4 4v14H6z', 'M14 3v4h4', 'M9 13h6', 'M9 17h6'],
          code: ['M8.5 8.5 4.5 12l4 3.5', 'M15.5 8.5l4 3.5-4 3.5', 'M13.5 6.5l-3 11'],
          sheet: ['M4 5a1 1 0 0 1 1-1h14a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1z', 'M4 10h16', 'M10 4v16'],
          archive: ['M4 6h16v4H4z', 'M6 10v9a1 1 0 0 0 1 1h10a1 1 0 0 0 1-1v-9', 'M10 14h4'],
          audio: ['M5 10v4', 'M9 7v10', 'M13 4v16', 'M17 8v8', 'M21 11v2'],
          image: ['M4 6a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2z', 'M20 16l-4.5-4.5L9 18'],
          file: ['M6 3h8l4 4v14H6z', 'M14 3v4h4'],
          routines: ['M12 7v5l3 2', 'M21 12a9 9 0 1 1-2.64-6.36', 'M21 3v5h-5'],
          usage: ['M4 20h16', 'M6 16v-4', 'M10 16V8', 'M14 16v-6', 'M18 16V5'],
          clock: ['M12 7v5l3 2', 'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0z'],
          pause: ['M9 6v12', 'M15 6v12'],
          warning: ['M12 9v4', 'M12 17h.01', 'M10.29 3.86 1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z'],
          play: ['M8 5.5v13l11-6.5z'],
        };
        function icon(name) {
          const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
          svg.setAttribute('viewBox', '0 0 24 24');
          svg.setAttribute('aria-hidden', 'true');
          svg.setAttribute('class', 'symbol');
          for (const d of icons[name] || []) {
            const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
            path.setAttribute('d', d);
            svg.append(path);
          }
          return svg;
        }

        function dot(color) {
          const node = el('span', 'dot' + (color === 'offline' ? ' offline' : ''));
          if (color && color !== 'offline') node.style.background = color;
          return node;
        }
        """#
}
