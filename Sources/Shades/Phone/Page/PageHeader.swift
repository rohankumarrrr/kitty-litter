enum PageHeader {
    static let barStyle = """
        #top { position: absolute; top: 0; left: 0; right: 0; z-index: 30;
          padding: env(safe-area-inset-top, 0px) calc(env(safe-area-inset-right, 0px) + var(--gutter)) 0 calc(env(safe-area-inset-left, 0px) + var(--gutter)); }
        #top.tab, #top.pushed { background: var(--page); }
        #top.chat { pointer-events: none; padding-bottom: 10px; }
        #top.chat::before { content: ''; position: absolute; inset: 0 0 -40px 0; z-index: -2; pointer-events: none;
          -webkit-backdrop-filter: blur(18px); backdrop-filter: blur(18px);
          -webkit-mask-image: linear-gradient(to bottom, rgb(0 0 0) 0%, rgb(0 0 0) 58%, transparent 100%);
          mask-image: linear-gradient(to bottom, rgb(0 0 0) 0%, rgb(0 0 0) 58%, transparent 100%); }
        #top.chat::after { content: ''; position: absolute; inset: 0 0 -40px 0; z-index: -1; pointer-events: none;
          background: linear-gradient(to bottom, var(--page) 0%, color-mix(in srgb, var(--page) 78%, transparent) 55%, transparent 100%); }
        #top.chat.away::before { bottom: auto; height: env(safe-area-inset-top, 0px); }
        #top.chat.away::after { bottom: auto; height: calc(env(safe-area-inset-top, 0px) + 16px); }
        #top.chat #bar { transition: transform var(--time-bar) var(--ease), opacity var(--time-bar) var(--ease); }
        #top.chat.away #bar { transform: translateY(-44px); opacity: 0; pointer-events: none; }
        #top.chat.away #bar button { pointer-events: none; }
        #top.chat button, #top.chat #actions, #top.chat #search, #top.chat #banner { pointer-events: auto; }
        #top.searching { background: var(--page); pointer-events: auto; }
        #top.searching::before, #top.searching::after { display: none; }
        #bar { display: grid; grid-template-columns: minmax(44px, 1fr) auto minmax(44px, 1fr); align-items: center; gap: var(--space-2); min-height: var(--bar); }
        #top.tab #bar { grid-template-columns: minmax(0, 1fr) auto; }
        /* Outside the repo: WebKit bug 244139: Safari on iPhone doesn't always redraw what changes in a sticky bar, but does redraw a part on a layer of its own. */
        #bar > * { will-change: transform; }
        #back { grid-column: 1; justify-self: start; display: grid; place-items: center; width: 44px; height: 44px; border-radius: 50%; color: var(--white); }
        #back:active { background: var(--control); }
        #back .symbol { stroke-width: 2.2; }
        #top.chat #back, #top.chat #actions .icon { background: var(--glass-surface); box-shadow: inset 0 0 0 1px var(--glass-edge); }
        #title { grid-column: 2; justify-self: center; margin: 0; max-width: calc(100vw - 132px); color: var(--white); font-size: 1em; line-height: calc(22 / 17); font-weight: 600;
          white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        #top.tab #title { grid-column: 1; justify-self: start; max-width: 100%; font-size: calc(28em / 17); line-height: calc(34 / 28); font-weight: 700; letter-spacing: -.015em; }
        #top.chat #title { display: none; }
        #pill { grid-column: 2; justify-self: center; display: inline-flex; align-items: center; gap: 8px; height: 44px; max-width: calc(100vw - 176px);
          padding: 0 14px 0 10px; border-radius: var(--corner-pill); color: var(--white); background: var(--glass-surface);
          box-shadow: inset 0 0 0 1px var(--glass-edge); }
        #pill:active { background: var(--control); }
        #pillcat { display: grid; place-items: center; flex: none; }
        #pillname { font-size: calc(15em / 17); font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; min-width: 0; }
        #pillchevron { width: 14px; height: 14px; color: var(--secondary); flex: none; }
        #actions { grid-column: 3; justify-self: end; display: flex; align-items: center; gap: var(--space-2); }
        #top.tab #actions { grid-column: 2; }
        """

    static let headStyle = """
        @keyframes jump-in { from { opacity: 0; transform: translate(-50%, -6px); } to { opacity: 1; transform: translateX(-50%); } }
        #jumpnew { position: absolute; left: 50%; top: calc(100% + 8px); transform: translateX(-50%); white-space: nowrap; padding: 0 16px;
          color: var(--lilac); background: var(--glass); box-shadow: inset 0 0 0 1px var(--glass-edge), 0 4px 16px rgba(0, 0, 0, .5);
          border-radius: 999px; font-size: calc(15em / 17); font-weight: 600; }
        #jumpnew:not([hidden]) { animation: jump-in var(--time-bar) var(--ease) both; }
        #jumpnew:active { opacity: .6; }
        #banner { position: fixed; left: calc(env(safe-area-inset-left, 0px) + var(--gutter)); right: calc(env(safe-area-inset-right, 0px) + var(--gutter));
          top: calc(var(--app-top, 0px) + env(safe-area-inset-top, 0px) + var(--bar) + 8px); z-index: 35; border-radius: var(--corner-card);
          color: var(--error-text); background: var(--error-surface); box-shadow: inset 0 0 0 1px var(--error-edge), 0 8px 24px rgba(0, 0, 0, .45);
          font-size: calc(15em / 17); padding: 10px 14px; }
        #app:has(#box:not([hidden])) #banner { top: auto; bottom: calc(var(--app-bottom, 0px) + var(--box-h, 114px) + 8px); }
        #app:has(#tabs:not([hidden])) #banner { top: auto; bottom: calc(var(--app-bottom, 0px) + var(--tabs) + max(12px, calc(var(--foot) - 12px)) + 12px); }
        #banner:empty { padding: 0; box-shadow: none; pointer-events: none; }
        #macstatus { margin: calc(env(safe-area-inset-top, 0px) + var(--bar) + 8px) calc(env(safe-area-inset-right, 0px) + var(--gutter)) 0 calc(env(safe-area-inset-left, 0px) + var(--gutter));
          padding: 8px 14px; border-radius: var(--corner-control);
          color: var(--error-text); background: var(--error-surface); box-shadow: inset 0 0 0 1px var(--error-edge);
          font-size: calc(13em / 17); line-height: calc(18 / 13); font-weight: 500; }
        #macstatus:not([hidden]) + #usage { margin-top: 8px; }
        #macstatus:not([hidden]) + #usage[hidden] + #intro { padding-top: 12px; }
        #macstatus:not([hidden]) + #usage[hidden] + #intro[hidden] + #notify { padding-top: 14px; }
        #macstatus:not([hidden]) + #usage[hidden] + #intro[hidden] + #notify[hidden] + #rows { padding-top: 12px; }
        #usage { margin: calc(env(safe-area-inset-top, 0px) + var(--bar) + 8px) calc(env(safe-area-inset-right, 0px) + var(--gutter)) 0 calc(env(safe-area-inset-left, 0px) + var(--gutter));
          padding: 10px 14px; border-radius: var(--corner-control);
          color: var(--warning); background: var(--warning-surface); box-shadow: inset 0 0 0 1px var(--border);
          font-size: calc(14em / 17); line-height: calc(20 / 14); font-weight: 500; }
        #usage:not([hidden]) + #intro { padding-top: 12px; }
        #usage:not([hidden]) + #intro[hidden] + #notify { padding-top: 14px; }
        #usage:not([hidden]) + #intro[hidden] + #notify[hidden] + #rows { padding-top: 12px; }

        #intro { display: flex; flex-direction: column; align-items: flex-start; gap: var(--space-1);
          padding: calc(env(safe-area-inset-top, 0px) + var(--bar) + 12px) calc(env(safe-area-inset-right, 0px) + var(--gutter)) 12px calc(env(safe-area-inset-left, 0px) + var(--gutter)); }
        #intro.channel { align-items: center; text-align: center; padding-top: calc(env(safe-area-inset-top, 0px) + var(--bar) + 20px); gap: var(--space-2); }
        #intro.thread { padding-top: calc(env(safe-area-inset-top, 0px) + var(--bar) + 20px); gap: var(--space-2); }
        #introtitle { margin: 0; color: var(--white); font-size: calc(24em / 17); line-height: calc(32 / 24); font-weight: 600; overflow-wrap: anywhere; }
        #subtitle { margin: 0; color: var(--secondary); font-size: calc(14em / 17); line-height: calc(20 / 14); }
        #subtitle:empty { display: none; }
        #introchips { display: flex; flex-wrap: wrap; gap: var(--space-2); margin-top: var(--space-1); }
        #intro.channel #introchips { justify-content: center; }
        #introchips button { display: inline-flex; align-items: center; padding: 0 14px; border-radius: var(--corner-pill);
          color: var(--lilac); background: var(--control); box-shadow: inset 0 0 0 1px var(--field-edge); font-size: calc(14em / 17); font-weight: 500; }
        #introchips button:active { background: var(--control-hover); }
        """

    static let marksScript = #"""
        $('read').onclick = () => act({ act: 'read', key });
        $('unread').onclick = () => {
          if (!view || !view.unread) return;
          keptUnread = key;
          act({ act: 'unread', key, id: view.unread });
        };
        """#

    static let script = #"""
        function pageMode(name) {
          if (isTab(name)) return 'tab';
          return conversation(name) ? 'chat' : 'pushed';
        }

        function kittenOf(next) {
          const places = (next && next.places) || lastPlaces;
          if (next && next.back && next.back.startsWith('c:')) {
            const parent = places.find((place) => place.key === next.back);
            if (parent) return parent;
          }
          if (next && next.cat) {
            const match = places.find((place) => place.cat === next.cat && place.key.startsWith('c:'));
            if (match) return match;
          }
          return null;
        }

        function setCat(box, catKey, size) {
          if (!catKey) {
            if (box.firstChild) box.replaceChildren();
            delete box.dataset.cat;
            return;
          }
          const sig = catKey + ':' + size;
          if (box.dataset.cat === sig && box.firstChild) return;
          box.dataset.cat = sig;
          const img = box.firstChild;
          if (img && img.localName === 'img') {
            img.className = 'cat ' + size;
            img.src = '/cat/dark/' + catKey + '.png';
          } else {
            box.replaceChildren(cat(catKey, size));
          }
        }

        function renderHeader(next) {
          const mode = pageMode(next.key);
          const top = $('top');
          top.classList.toggle('tab', mode === 'tab');
          top.classList.toggle('pushed', mode === 'pushed');
          top.classList.toggle('chat', mode === 'chat');
          if (mode !== 'chat') top.classList.remove('away');
          const shownTitle = mode === 'tab' ? (words.tabTitles[next.key] || next.title) : next.title;
          if ($('title').textContent !== shownTitle) $('title').textContent = shownTitle;
          const nextTitle = next.key === 'home' ? 'The Kitty Litter' : shownTitle + ' — The Kitty Litter';
          if (document.title !== nextTitle) document.title = nextTitle;
          $('back').hidden = mode === 'tab' || !next.back;
          $('back').setAttribute('aria-label', words.backTo(next.backTitle));
          $('pill').hidden = mode !== 'chat';
          if (mode === 'chat') {
            const thread = next.key.startsWith('t:') || next.key.startsWith('r:');
            const kitten = thread ? kittenOf(next) : null;
            const pillName = (kitten && kitten.title) || next.title;
            const target = kitten && kitten.key !== next.key ? kitten.key : '';
            setCat($('pillcat'), next.cat, 'bar');
            $('pillcat').hidden = !next.cat;
            if ($('pillname').textContent !== pillName) $('pillname').textContent = pillName;
            if (target) $('pillchevron').removeAttribute('hidden');
            else $('pillchevron').setAttribute('hidden', '');
            $('pill').dataset.open = target;
            $('pill').setAttribute('aria-label', pillName);
          }
          $('unread').hidden = !next.unread;
          $('read').hidden = !((next.places || []).find((place) => place.key === next.key) || {}).unread;
          const isChannel = next.key.startsWith('c:') || next.key === 'shades';
          const isThread = next.key.startsWith('t:') || next.key.startsWith('r:');
          const intro = $('intro');
          intro.className = isChannel ? 'channel' : isThread ? 'thread' : '';
          setCat($('introcat'), isChannel ? next.cat : null, 'large');
          lit($('introcat'), isChannel ? next.cat : null);
          $('introcat').hidden = !(isChannel && next.cat);
          const heading = mode === 'chat' ? (next.title || '') : '';
          $('introtitle').textContent = heading;
          $('introtitle').hidden = !heading;
          const sub = next.subtitle || '';
          $('subtitle').textContent = sub;
          $('subtitle').hidden = !sub;
          $('link').hidden = !next.link;
          $('link').textContent = next.link ? next.link.label : '';
          $('backlog').hidden = !next.backlog;
          $('backlog').textContent = next.backlog ? next.backlog.label : '';
          $('routines').hidden = !next.routines;
          $('routines').textContent = next.routines ? next.routines.label : '';
          $('t3').hidden = !next.t3;
          $('introchips').hidden = !next.link && !next.backlog && !next.routines && !next.t3;
          renderShadesChips(next);
          intro.hidden = !$('search').hidden || ($('introcat').hidden && $('introtitle').hidden && $('subtitle').hidden && $('introchips').hidden && $('shadeschips').hidden);
          const macNotice = next.macAsleep ? (next.macNotice || 'Mac asleep \u00b7 server kittens active') : '';
          $('macstatus').textContent = macNotice;
          $('macstatus').hidden = !macNotice || !$('search').hidden;
          const usage = next.usage || '';
          $('usage').textContent = usage;
          $('usage').hidden = !usage || !$('search').hidden;
        }

        $('back').onclick = back;
        $('pill').onclick = () => {
          const target = $('pill').dataset.open;
          if (target) go(target, 'push');
          else scrollToY(0, true);
        };
        $('link').onclick = () => { if (view && view.link) go(view.link.open, isTab(view.link.open) ? 'tab' : 'push'); };
        $('t3').onclick = () => { if (view && view.t3) openInT3(view.t3); };
        $('backlog').onclick = () => { if (view && view.backlog) go(view.backlog.open, 'push'); };
        $('routines').onclick = () => { if (view && view.routines) go(view.routines.open, 'push'); };

        // Outside the repo: T3 Code's mobile and desktop apps register t3code://threads/<environmentId>/<threadId>.
        function openInT3(path) {
          if (typeof path !== 'string' || !/^\/[^/?#\s]+\/[^/?#\s]+$/.test(path)) return;
          location.href = 't3code://threads' + path;
        }
        """#
}
