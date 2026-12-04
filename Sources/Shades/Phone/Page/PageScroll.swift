enum PageScroll {
    static let script = #"""
        function seen() {
          if (view && conversation(key) && $('search').hidden && document.visibilityState === 'visible' && keptUnread !== key) act({ act: 'seen', key }, true);
        }

        function showJump() {
          const line = $('rows').querySelector('.new');
          $('jumpnew').hidden = !line || line.getBoundingClientRect().bottom > $('top').getBoundingClientRect().bottom;
          $('jumpnew').textContent = line ? line.dataset.jump : '';
        }

        function foot() {
          const bottom = window.innerHeight + window.scrollY >= document.body.scrollHeight - 60;
          if (bottom || window.scrollY < footY) atFoot = bottom && conversation(key);
          footY = window.scrollY;
        }

        function settle() {
          if (atFoot && !jumped && $('search').hidden) window.scrollTo(0, document.body.scrollHeight);
        }

        function collapse() {
          $('top').classList.toggle('collapsed', $('head').hidden || $('title').getBoundingClientRect().top < $('bar').getBoundingClientRect().bottom);
        }
        // Outside the repo: with the keyboard up, Safari on iPhone slides the visual viewport down the page instead of making the page shorter.
        function followKeyboard() {
          const seen = window.visualViewport;
          const zoomed = seen.scale > 1.01;
          const above = zoomed ? 0 : Math.max(0, seen.offsetTop);
          const below = zoomed ? 0 : Math.max(0, document.documentElement.clientHeight - seen.height - seen.offsetTop);
          document.documentElement.style.setProperty('--above', above + 'px');
          document.documentElement.style.setProperty('--below', below + 'px');
        }
        if (window.visualViewport) {
          visualViewport.addEventListener('resize', followKeyboard);
          visualViewport.addEventListener('scroll', followKeyboard);
        }
        window.addEventListener('scroll', () => {
          if (window.innerHeight + window.scrollY >= document.body.scrollHeight - 2) jumped = false;
          foot();
          showJump();
          collapse();
        }, { passive: true });
        $('jumpnew').onclick = () => {
          const line = $('rows').querySelector('.new');
          if (!line) return;
          jumped = true;
          window.scrollBy(0, line.getBoundingClientRect().top - $('top').getBoundingClientRect().bottom - 8);
        };
        """#
}
