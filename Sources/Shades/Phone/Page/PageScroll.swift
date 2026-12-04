enum PageScroll {
    static let script = #"""
        const TURN = 10;
        const NEAR_TOP = 48;
        const NEAR_BOTTOM = 80;
        let dragY = null;
        let dragging = false;
        let dragEnd = 0;
        let wheelAt = 0;

        function seen() {
          if (view && conversation(key) && $('search').hidden && document.visibilityState === 'visible' && keptUnread !== key) act({ act: 'seen', key }, true);
        }

        function showJump() {
          const line = $('rows').querySelector('.new');
          $('jumpnew').hidden = !line || line.getBoundingClientRect().bottom > $('top').getBoundingClientRect().bottom;
          $('jumpnew').textContent = line ? line.dataset.jump : '';
        }

        function foot() {
          const bottom = window.innerHeight + window.scrollY >= document.body.scrollHeight - NEAR_BOTTOM;
          if (selecting()) atFoot = false;
          else if (bottom || window.scrollY < footY) atFoot = bottom && conversation(key);
          footY = window.scrollY;
        }

        function maybeOlder(prevY) {
          if (!conversation(key) || !$('search').hidden) return;
          if (window.scrollY >= prevY || document.body.scrollHeight <= window.innerHeight) return;
          if (window.scrollY > window.innerHeight / 2) return;
          const older = $('rows').querySelector('.older');
          if (!older || older.disabled || olderAsked === view) return;
          olderAsked = view;
          older.disabled = true;
          act({ act: 'older', key }, true);
        }

        function settle() {
          if (atFoot && !jumped && $('search').hidden) window.scrollTo(0, document.body.scrollHeight);
        }

        function away(on) {
          $('top').classList.toggle('away', Boolean(on) && $('top').classList.contains('chat') && $('search').hidden);
        }

        function trackHeader() {
          const y = Math.max(0, window.scrollY);
          const maxY = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
          if (y <= NEAR_TOP) { away(false); dragY = y; return; }
          if (!$('top').classList.contains('chat') || !$('search').hidden) { dragY = y; return; }
          const active = dragging || (Date.now() - dragEnd <= 150) || (Date.now() - wheelAt <= 150);
          if (!active || y >= maxY) { dragY = y; return; }
          if (dragY === null) { dragY = y; return; }
          const delta = y - dragY;
          if (delta >= TURN) { away(true); dragY = y; }
          else if (delta <= -TURN) { away(false); dragY = y; }
        }

        // Outside the repo: with the keyboard up, Safari on iPhone slides the visual viewport down the page instead of making the page shorter.
        function followKeyboard() {
          const seen = window.visualViewport;
          const zoomed = seen.scale > 1.01;
          const keyboard = !zoomed && document.documentElement.clientHeight - seen.height > 100;
          document.documentElement.classList.toggle('keyboard', keyboard);
          const focused = document.activeElement && /^(INPUT|TEXTAREA)$/.test(document.activeElement.tagName);
          const rawAbove = zoomed ? 0 : Math.max(0, seen.offsetTop);
          const above = !focused && !keyboard && rawAbove <= 24 ? 0 : rawAbove;
          const below = zoomed ? 0 : Math.max(0, document.documentElement.clientHeight - seen.height - seen.offsetTop);
          document.documentElement.style.setProperty('--above', above + 'px');
          document.documentElement.style.setProperty('--below', below + 'px');
        }
        if (window.visualViewport) {
          visualViewport.addEventListener('resize', followKeyboard);
          visualViewport.addEventListener('scroll', followKeyboard);
        }
        window.addEventListener('touchstart', () => { dragging = true; dragY = Math.max(0, window.scrollY); }, { passive: true });
        window.addEventListener('touchend', () => { dragging = false; dragEnd = Date.now(); }, { passive: true });
        window.addEventListener('touchcancel', () => { dragging = false; dragEnd = Date.now(); }, { passive: true });
        window.addEventListener('wheel', () => { wheelAt = Date.now(); if (dragY === null) dragY = Math.max(0, window.scrollY); }, { passive: true });
        $('top').addEventListener('focusin', () => away(false));
        window.addEventListener('scroll', () => {
          const prevY = footY;
          if (window.innerHeight + window.scrollY >= document.body.scrollHeight - 2) jumped = false;
          foot();
          maybeOlder(prevY);
          showJump();
          trackHeader();
        }, { passive: true });
        $('jumpnew').onclick = () => {
          const line = $('rows').querySelector('.new');
          if (!line) return;
          jumped = true;
          away(false);
          window.scrollBy(0, line.getBoundingClientRect().top - $('top').getBoundingClientRect().bottom - 8);
        };
        """#
}
