enum PagePlaces {
    static let script = #"""
        function go(next, push = true, stillTyping = false) {
          if (!next || next === key) return;
          if (!$('search').hidden) searching(false);
          key = next;
          banner('');
          for (const id of ['back', 'headcat', 'link', 't3', 'backlog', 'unread', 'read']) $(id).hidden = true;
          for (const id of ['title', 'subtitle', 'bartitle']) $(id).textContent = '';
          keptUnread = null;
          jumped = false;
          view = null;
          $('box').hidden = !stillTyping;
          fill();
          if (push) history.pushState({ key }, '', '?key=' + encodeURIComponent(key));
          $('rows').replaceChildren();
          listen();
        }

        window.addEventListener('popstate', (event) => go((event.state && event.state.key) || 'home', false));

        let held = null;
        function selecting() {
          const selection = document.getSelection();
          return Boolean(selection && !selection.isCollapsed && $('rows').contains(selection.anchorNode));
        }
        document.addEventListener('selectionchange', () => {
          if (!held || selecting()) return;
          const next = held;
          held = null;
          show(next);
        });

        function lowestInSight() {
          const seen = [...$('rows').children].filter(child => {
            const box = child.getBoundingClientRect();
            return child.dataset.id && box.bottom > 0 && box.top < window.innerHeight;
          }).pop();
          return seen ? { id: seen.dataset.id, top: seen.getBoundingClientRect().top } : null;
        }

        let drawn = new WeakMap();
        function place(nodes) {
          const rows = $('rows');
          let at = rows.firstChild;
          for (const node of nodes) {
            if (node === at) { at = at.nextSibling; continue; }
            rows.insertBefore(node, at);
          }
          while (at) { const next = at.nextSibling; at.remove(); at = next; }
        }

        function show(next) {
          if (view && view.key === next.key && selecting()) { held = next; return; }
          held = null;
          const fresh = !view || view.key !== next.key;
          const before = view;
          const nearBottom = !jumped && window.innerHeight + window.scrollY >= document.body.scrollHeight - 60;
          const moved = moveStarted(next.newThreads || {});
          if (next.key !== key) {
            key = next.key;
            history.replaceState({ key }, '', '?key=' + encodeURIComponent(key));
          }
          view = next;
          $('title').textContent = next.title;
          $('bartitle').textContent = next.title;
          $('subtitle').textContent = next.subtitle || '';
          $('headcat').replaceChildren(...(next.cat ? [cat(next.cat)] : []));
          lit($('headcat'), next.cat);
          $('headcat').hidden = !next.cat;
          $('link').hidden = !next.link;
          $('link').textContent = next.link ? next.link.label : '';
          $('t3').hidden = !next.t3;
          $('backlog').hidden = !next.backlog;
          $('backlog').textContent = next.backlog ? next.backlog.label : '';
          $('back').hidden = !next.back;
          $('backtitle').textContent = next.back ? next.backTitle : '';
          $('unread').hidden = !next.unread;
          $('read').hidden = !(next.places.find((place) => place.key === next.key) || {}).unread;
          if (fresh || moved) fill();
          showBox();
          if (fresh || !next.box || !next.box.files) unattach();
          if (next.box) {
            $('label').textContent = next.box.label;
            $('words').placeholder = next.box.placeholder;
            sendable();
            $('attach').hidden = !next.box.files;
            $('alsolabel').hidden = !next.box.also;
            $('alsotext').textContent = next.box.also || '';
            if (fresh) $('also').checked = false;
          }
          const kept = fresh || nearBottom || !conversation(key) ? null : lowestInSight();
          if (fresh || !before || before.you !== next.you) drawn = new WeakMap();
          place(key === 'home' ? places(next.places) : next.rows.map(item => {
            let node = drawn.get(item);
            if (!node) {
              node = row(item);
              if (item.id) node.dataset.id = item.id;
              drawn.set(item, node);
            }
            return node;
          }));
          cutLong();
          $('notify').hidden = key !== 'home' || !$('notifytext').textContent;
          if (conversation(key) && (fresh || nearBottom)) window.scrollTo(0, document.body.scrollHeight);
          else if (fresh) window.scrollTo(0, 0);
          else if (kept) {
            const node = [...$('rows').children].find(child => child.dataset.id === kept.id);
            if (node) window.scrollBy(0, node.getBoundingClientRect().top - kept.top);
          }
          foot();
          if (landing && landing.key !== next.key) landing = null;
          const landed = landing && [...$('rows').children].find(child => child.dataset.id === landing.id);
          if (landed) {
            landing = null;
            landed.scrollIntoView({ block: 'center' });
            landed.classList.add('landed');
            setTimeout(() => landed.classList.remove('landed'), 2500);
          }
          showJump();
          collapse();
          seen();
        }
        """#
}
