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
          if (view && conversation(key) && key !== 'shades' && $('search').hidden && document.visibilityState === 'visible' && keptUnread !== key) act({ act: 'seen', key }, true);
        }

        function showJump() {
          const line = newMarker && newMarker.parentNode === $('rows') ? newMarker : null;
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
          if (!conversation(key) || key === 'shades' || !$('search').hidden) return;
          if (window.scrollY >= prevY || document.body.scrollHeight <= window.innerHeight) return;
          if (window.scrollY > window.innerHeight / 2) return;
          const older = olderButton && olderButton.parentNode === $('rows') ? olderButton : null;
          if (!older || older.disabled || olderAsked === view) return;
          olderAsked = view;
          older.disabled = true;
          act({ act: 'older', key }, true).then((done) => {
            older.disabled = false;
            if (!done && olderAsked === view) olderAsked = null;
          });
        }

        function settle() {
          if (atFoot && !jumped && $('search').hidden) window.scrollTo(0, document.body.scrollHeight);
        }

        function away(on) {
          $('top').classList.toggle('away', Boolean(on) && $('top').classList.contains('chat') && $('search').hidden);
        }

        function clampedY() {
          const maxY = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
          return Math.min(maxY, Math.max(0, window.scrollY));
        }

        function trackHeader() {
          const rawY = window.scrollY;
          const maxY = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
          if (rawY <= NEAR_TOP) { away(false); dragY = Math.max(0, rawY); return; }
          if (rawY >= maxY) { dragY = maxY; return; }
          const y = rawY;
          if (!$('top').classList.contains('chat') || !$('search').hidden) { dragY = y; return; }
          const active = dragging || (Date.now() - dragEnd <= 150) || (Date.now() - wheelAt <= 150);
          if (!active) { dragY = y; return; }
          if (dragY === null) { dragY = y; return; }
          const delta = y - dragY;
          if (delta >= TURN) { away(true); dragY = y; }
          else if (delta <= -TURN) { away(false); dragY = y; }
        }

        // Outside the repo: with the keyboard up, Safari on iPhone slides the visual viewport down the page instead of making the page shorter.
        let lastAbove = '';
        let lastBelow = '';
        function followKeyboard() {
          const seen = window.visualViewport;
          if (!seen) return;
          const zoomed = seen.scale > 1.01;
          const shift = Math.max(0, document.documentElement.clientHeight - seen.height);
          const keyboard = !zoomed && shift > 100;
          document.documentElement.classList.toggle('keyboard', keyboard);
          let above = 0;
          let below = 0;
          if (keyboard) {
            const maxY = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
            const overscroll = Math.max(0, window.scrollY - maxY);
            const offset = Math.max(0, seen.offsetTop - overscroll);
            above = Math.min(shift, Math.round(offset));
            below = Math.max(0, Math.round(shift - above));
          }
          const nextAbove = above + 'px';
          const nextBelow = below + 'px';
          if (nextAbove !== lastAbove) {
            lastAbove = nextAbove;
            document.documentElement.style.setProperty('--above', nextAbove);
          }
          if (nextBelow !== lastBelow) {
            lastBelow = nextBelow;
            document.documentElement.style.setProperty('--below', nextBelow);
          }
        }
        if (window.visualViewport) {
          visualViewport.addEventListener('resize', followKeyboard);
          visualViewport.addEventListener('scroll', followKeyboard);
        }
        window.addEventListener('touchstart', () => { dragging = true; dragY = clampedY(); }, { passive: true });
        window.addEventListener('touchend', () => { dragging = false; dragEnd = Date.now(); }, { passive: true });
        window.addEventListener('touchcancel', () => { dragging = false; dragEnd = Date.now(); }, { passive: true });
        window.addEventListener('wheel', () => { wheelAt = Date.now(); if (dragY === null) dragY = clampedY(); }, { passive: true });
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
          const line = newMarker && newMarker.parentNode === $('rows') ? newMarker : $('rows').querySelector('.new');
          if (!line) return;
          jumped = true;
          away(false);
          window.scrollBy(0, line.getBoundingClientRect().top - $('top').getBoundingClientRect().bottom - 8);
        };
        """#
}
