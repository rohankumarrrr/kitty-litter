enum PageScroll {
    static let script = #"""
        const TURN = 10;
        const NEAR_TOP = 48;
        const NEAR_BOTTOM = 80;
        let dragY = null;
        let dragging = false;
        let dragEnd = 0;
        let wheelAt = 0;

        const scroller = () => $('scroll');
        const scrollYPos = () => scroller().scrollTop;
        const scrollViewHeight = () => scroller().clientHeight || window.innerHeight;
        const scrollContentHeight = () => scroller().scrollHeight;

        function scrollToY(y, smooth = false) {
          const box = scroller();
          const top = Math.max(0, y);
          if (smooth && !still() && typeof box.scrollTo === 'function') box.scrollTo({ top, behavior: 'smooth' });
          else box.scrollTop = top;
        }

        function scrollByY(delta) {
          const box = scroller();
          box.scrollTop = Math.max(0, box.scrollTop + delta);
        }

        function scrollToBottom() {
          const box = scroller();
          box.scrollTop = box.scrollHeight;
        }

        function seen() {
          if (view && conversation(key) && key !== 'shades' && $('search').hidden && document.visibilityState === 'visible' && keptUnread !== key) act({ act: 'seen', key }, true);
        }

        function showJump() {
          const line = newMarker && newMarker.parentNode === $('rows') ? newMarker : null;
          $('jumpnew').hidden = !line || line.getBoundingClientRect().bottom > $('top').getBoundingClientRect().bottom;
          $('jumpnew').textContent = line ? line.dataset.jump : '';
        }

        function foot() {
          const y = scrollYPos();
          const bottom = scrollViewHeight() + y >= scrollContentHeight() - NEAR_BOTTOM;
          if (selecting()) atFoot = false;
          else if (bottom || y < footY) atFoot = bottom && conversation(key);
          footY = y;
        }

        function maybeOlder(prevY) {
          if (!conversation(key) || key === 'shades' || !$('search').hidden) return;
          const y = scrollYPos();
          const height = scrollViewHeight();
          if (y >= prevY || scrollContentHeight() <= height) return;
          if (y > height / 2) return;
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
          if (atFoot && !jumped && $('search').hidden) scrollToBottom();
        }

        function away(on) {
          $('top').classList.toggle('away', Boolean(on) && $('top').classList.contains('chat') && $('search').hidden);
        }

        function clampedY() {
          const maxY = Math.max(0, scrollContentHeight() - scrollViewHeight());
          return Math.min(maxY, Math.max(0, scrollYPos()));
        }

        function trackHeader() {
          const rawY = scrollYPos();
          const maxY = Math.max(0, scrollContentHeight() - scrollViewHeight());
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

        // Outside the repo: with the keyboard up, Safari on iPhone shrinks visualViewport instead of the layout viewport and may pan offsetTop.
        let lastAppTop = '';
        let lastAppBottom = '';
        let lastAppH = '';
        function syncViewport() {
          const seen = window.visualViewport;
          if (!seen) return;
          const zoomed = seen.scale > 1.01;
          const docH = typeof document.documentElement.getBoundingClientRect === 'function'
            ? Math.round(document.documentElement.getBoundingClientRect().height || 0)
            : 0;
          const layoutH = Math.max(document.documentElement.clientHeight || 0, window.innerHeight || 0, docH);
          const shift = Math.max(0, layoutH - seen.height);
          const focused = Boolean(document.activeElement && /^(INPUT|TEXTAREA)$/.test(document.activeElement.tagName));
          const keyboard = !zoomed && (shift > 100 || (focused && shift > 24));
          const keepFoot = atFoot && !jumped && $('search').hidden;
          document.documentElement.classList.toggle('keyboard', keyboard);
          let appTop = 0;
          let appBottom = 0;
          let nextAppH = '';
          if (keyboard) {
            if (window.scrollY !== 0) window.scrollTo(0, 0);
            appTop = Math.min(shift, Math.max(0, Math.round(seen.offsetTop)));
            const appHeight = Math.max(0, Math.round(seen.height));
            appBottom = Math.max(0, Math.round(layoutH - appTop - appHeight));
            nextAppH = appHeight + 'px';
          } else if (window.scrollY !== 0) {
            window.scrollTo(0, 0);
          }
          const nextAppTop = appTop + 'px';
          const nextAppBottom = appBottom + 'px';
          const heightChanged = nextAppH !== lastAppH;
          if (nextAppTop !== lastAppTop) {
            lastAppTop = nextAppTop;
            document.documentElement.style.setProperty('--app-top', nextAppTop);
          }
          if (nextAppBottom !== lastAppBottom) {
            lastAppBottom = nextAppBottom;
            document.documentElement.style.setProperty('--app-bottom', nextAppBottom);
          }
          if (heightChanged) {
            lastAppH = nextAppH;
            if (nextAppH) document.documentElement.style.setProperty('--app-h', nextAppH);
            else document.documentElement.style.removeProperty('--app-h');
          }
          if (keyboard && heightChanged && keepFoot) {
            scrollToBottom();
            foot();
          }
        }
        if (window.visualViewport) {
          visualViewport.addEventListener('resize', syncViewport);
          visualViewport.addEventListener('scroll', syncViewport);
        }
        window.addEventListener('focusin', syncViewport);
        window.addEventListener('focusout', syncViewport);
        let kbDrag = null;
        function dismissibleInput() {
          const active = document.activeElement;
          if (!active) return null;
          if (active === $('words') && !$('box').hidden) return active;
          if (active === $('query') && !$('search').hidden) return active;
          return null;
        }
        function startKeyboardDrag(event) {
          const active = dismissibleInput();
          if (!active || !event.touches || event.touches.length !== 1 || selecting()) { kbDrag = null; return; }
          const rawTarget = event.target;
          const target = rawTarget && typeof rawTarget.closest === 'function' ? rawTarget : rawTarget && rawTarget.parentElement;
          if (!target || target.closest('dialog') || target.closest('#mic') || target.closest('#voicerow')) { kbDrag = null; return; }
          const inBox = Boolean(target.closest('#box'));
          const inScroll = Boolean(target.closest('#scroll'));
          if (!inBox && !inScroll) { kbDrag = null; return; }
          if (target === $('words') && $('words').scrollTop > 0) { kbDrag = null; return; }
          const touch = event.touches[0];
          kbDrag = {
            x: touch.clientX,
            y: touch.clientY,
            minY: touch.clientY,
            inBox,
            atTop: inScroll && scrollYPos() <= 0,
          };
        }
        function moveKeyboardDrag(event) {
          if (!kbDrag) return;
          if (!event.touches || event.touches.length !== 1 || selecting()) { kbDrag = null; return; }
          const active = dismissibleInput();
          if (!active) { kbDrag = null; return; }
          const touch = event.touches[0];
          if (touch.clientY < kbDrag.minY) kbDrag.minY = touch.clientY;
          const dx = touch.clientX - kbDrag.x;
          const dy = touch.clientY - kbDrag.minY;
          if (dy <= 0) return;
          if (Math.abs(dx) > dy) {
            if (Math.abs(dx) > 16) kbDrag = null;
            return;
          }
          let dismiss = false;
          if (active === $('words')) {
            if (kbDrag.inBox) {
              dismiss = dy >= 20 && dy > Math.abs(dx) * 1.2;
            } else {
              const edge = $('box').getBoundingClientRect().top;
              dismiss = (dy >= 12 && edge > 0 && touch.clientY >= edge)
                || (kbDrag.atTop && dy >= 40 && dy > Math.abs(dx) * 1.2);
            }
          } else if (!kbDrag.inBox) {
            dismiss = dy >= 28 && dy > Math.abs(dx) * 1.2;
          }
          if (dismiss) {
            kbDrag = null;
            active.blur();
          }
        }
        scroller().addEventListener('touchstart', () => { dragging = true; dragY = clampedY(); }, { passive: true });
        window.addEventListener('touchstart', startKeyboardDrag, { passive: true });
        window.addEventListener('touchmove', moveKeyboardDrag, { passive: true });
        window.addEventListener('touchend', () => { dragging = false; dragEnd = Date.now(); kbDrag = null; }, { passive: true });
        window.addEventListener('touchcancel', () => { dragging = false; dragEnd = Date.now(); kbDrag = null; }, { passive: true });
        scroller().addEventListener('wheel', () => { wheelAt = Date.now(); if (dragY === null) dragY = clampedY(); }, { passive: true });
        $('top').addEventListener('focusin', () => away(false));
        scroller().addEventListener('scroll', () => {
          const prevY = footY;
          if (scrollViewHeight() + scrollYPos() >= scrollContentHeight() - 2) jumped = false;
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
          scrollByY(line.getBoundingClientRect().top - $('top').getBoundingClientRect().bottom - 8);
        };
        """#
}
