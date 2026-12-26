enum PageSheets {
    static let style = """
        html:has(dialog[open]), body:has(dialog[open]) #scroll { overflow: hidden; }
        /* Outside the repo: a closed dialog is hidden only by the browser's own rule, which a display set here would override. */
        .sheet[open] { position: fixed; inset: auto 0 0; margin: 0; width: auto; max-width: none; display: flex; flex-direction: column;
          max-height: calc(100dvh - env(safe-area-inset-top, 0px) - 12px);
          color: var(--body); background: var(--glass); border: 0; box-shadow: inset 0 1px 0 var(--glass-edge), 0 -12px 40px rgba(0, 0, 0, .6);
          -webkit-backdrop-filter: blur(22px); backdrop-filter: blur(22px);
          border-radius: 24px 24px 0 0; padding: 0 0 max(env(safe-area-inset-bottom, 0px), 12px);
          transition: translate var(--time-page) var(--ease-page); overscroll-behavior: contain; }
        @starting-style { .sheet[open] { translate: 0 100%; } }
        .sheet.going { translate: 0 100%; }
        .grab { flex: none; height: 24px; display: grid; place-items: center; touch-action: none; cursor: grab; }
        .grab::before { content: ''; width: 36px; height: 5px; border-radius: 3px; background: var(--dim); }
        .sheet-body { display: flex; flex-direction: column; min-height: 0;
          padding: 4px calc(env(safe-area-inset-right, 0px) + 18px) 6px calc(env(safe-area-inset-left, 0px) + 18px); }
        dialog::backdrop { background: rgba(0, 0, 0, .55); transition: opacity var(--time-page) var(--ease-page); }
        @starting-style { dialog[open]::backdrop { opacity: 0; } }
        .sheet.going::backdrop { opacity: 0; }
        #linktitle { margin: 0; color: var(--white); font-size: calc(15em / 17); font-weight: 600; overflow-wrap: anywhere; }
        #linkaddress { margin: 8px 0 0; color: var(--body); font: calc(14em / 17)/1.4 ui-monospace, Menlo, monospace; overflow-wrap: anywhere; overflow-y: auto; min-height: 0; }
        #linksheet .buttons { justify-content: flex-end; }
        #linksheet .buttons .go { display: inline-flex; align-items: center; min-height: 44px; text-decoration: none; }
        #marks { display: flex; justify-content: space-between;
          padding: 4px calc(env(safe-area-inset-right, 0px) + 18px) 6px calc(env(safe-area-inset-left, 0px) + 18px); }
        #marks button { font-size: calc(26em / 17); min-width: 50px; min-height: 50px; border-radius: 999px; }
        #marks button:active { background: var(--control); }
        #marks button.on { background: var(--selected); box-shadow: inset 0 0 0 1.5px var(--violet); }
        #attachactions { display: flex; flex-direction: column; gap: 4px; padding: 2px 0 4px; }
        .attach-row { display: flex; align-items: center; gap: 12px; width: calc(100% + 12px); margin: 0 -6px; min-height: 52px; padding: 8px 10px;
          border-radius: var(--corner-control); text-align: left; color: var(--body); }
        .attach-row:active { background: var(--control); }
        .attach-row:focus-visible { outline: 2px solid var(--violet); outline-offset: -2px; }
        .attach-well { flex: none; width: 38px; height: 38px; border-radius: 10px; display: grid; place-items: center;
          background: var(--control); box-shadow: inset 0 0 0 1px var(--border); color: var(--lilac); }
        .attach-well .symbol { width: 22px; height: 22px; }
        .attach-copy { display: flex; flex-direction: column; gap: 2px; min-width: 0; flex: 1; }
        .attach-title { color: var(--white); font-size: calc(16em / 17); line-height: calc(21 / 16); font-weight: 500; }
        .attach-sub { color: var(--secondary); font-size: calc(13em / 17); line-height: calc(18 / 13); }
        """

    static let reactScript = #"""
        function react(item) {
          $('marks').replaceChildren(...view.marks.map((mark) => {
            const on = item.reactions.some((reaction) => reaction.value === mark.value);
            const pick = button(mark.label, () => { closeSheet($('reactsheet')); act({ act: 'react', id: item.id, value: mark.value }); }, on ? 'on' : null);
            pick.setAttribute('aria-pressed', String(on));
            return pick;
          }));
          cancelSheetClose($('reactsheet'));
          if (!$('reactsheet').open) $('reactsheet').showModal();
          $('marks').firstChild.focus();
        }
        """#

    static let linkScript = #"""
        let showing = null;
        let previewing = null;
        const previewableRemoteExt = new Set(['pdf', 'md', 'markdown', 'json', 'txt', 'csv', 'tsv', 'png', 'jpg', 'jpeg', 'webp', 'gif']);
        function isPreviewableRemoteURL(link) {
          try {
            const parsed = new URL(link);
            if (parsed.protocol !== 'https:' || parsed.username || parsed.password) return false;
            const host = parsed.hostname.toLowerCase().replace(/^\[|\]$/g, '').replace(/\.+$/, '');
            if (!host || !host.includes('.') || host === 'localhost' || host.includes(':')) return false;
            for (const suffix of ['.localhost', '.local', '.internal', '.home.arpa', '.ts.net', '.lan']) {
              if (host.endsWith(suffix)) return false;
            }
            const octets = host.split('.');
            if (octets.length === 4 && octets.every((p) => /^(?:0|[1-9]\d*)$/.test(p) && Number(p) <= 255)) {
              const a = Number(octets[0]);
              const b = Number(octets[1]);
              const c = Number(octets[2]);
              if (a === 0 || a === 10 || a === 127 || (a === 169 && b === 254) || (a === 192 && b === 168) ||
                  (a === 172 && b >= 16 && b <= 31) || (a === 100 && b >= 64 && b <= 127) ||
                  (a === 198 && (b === 18 || b === 19)) || (a === 192 && b === 0 && (c === 0 || c === 2)) ||
                  (a === 192 && b === 88 && c === 99) || (a === 198 && b === 51 && c === 100) ||
                  (a === 203 && b === 0 && c === 113) || a >= 224) return false;
            } else if (octets.every((p) => /^(0x[0-9a-f]+|\d+)$/.test(p))) {
              return false;
            }
            const last = parsed.pathname.split('/').pop() || '';
            const dot = last.lastIndexOf('.');
            if (dot <= 0) return false;
            return previewableRemoteExt.has(last.slice(dot + 1).toLowerCase());
          } catch (error) {
            return false;
          }
        }
        function ask(link, show, thread) {
          showing = show || null;
          previewing = (!show && thread && isPreviewableRemoteURL(link)) ? { url: link, thread } : null;
          $('linktitle').textContent = show ? words.showPicture(new URL(link).host) : words.openLink(new URL(link).host);
          $('linkaddress').textContent = link;
          $('linkaddress').scrollTop = 0;
          $('linkopen').hidden = !!show;
          $('linkshow').hidden = !show;
          $('linkpreview').hidden = !previewing;
          if (show) $('linkopen').removeAttribute('href'); else $('linkopen').href = link;
          cancelSheetClose($('linksheet'));
          if (!$('linksheet').open) $('linksheet').showModal();
        }
        """#

    static let script = #"""
        function cancelSheetClose(sheet) {
          if (sheet._cancelClose) {
            sheet._cancelClose();
            sheet._cancelClose = null;
          }
          sheet.classList.remove('going');
          sheet.style.translate = '';
          sheet.style.transition = '';
        }

        function closeSheet(sheet) {
          if (!sheet.open || sheet.classList.contains('going')) return;
          if (sheet._onClose) sheet._onClose();
          let late = 0;
          const cleanup = () => {
            clearTimeout(late);
            sheet.removeEventListener('transitionend', onEnd);
            if (sheet._cancelClose === cleanup) sheet._cancelClose = null;
          };
          const onEnd = (event) => { if (event.target === sheet) done(); };
          const done = () => {
            cleanup();
            sheet.classList.remove('going');
            sheet.style.translate = '';
            sheet.style.transition = '';
            if (sheet.open) sheet.close();
          };
          if (still() || !document.startViewTransition) return done();
          sheet._cancelClose = cleanup;
          sheet.style.translate = '';
          sheet.style.transition = '';
          sheet.classList.add('going');
          sheet.addEventListener('transitionend', onEnd);
          late = setTimeout(done, 400);
        }

        function wireSheet(sheet) {
          sheet.addEventListener('cancel', (event) => {
            event.preventDefault();
            closeSheet(sheet);
          });
          // Outside the repo: a tap on a dialog's backdrop lands on the dialog itself, outside its box.
          sheet.onclick = (event) => {
            const box = sheet.getBoundingClientRect();
            const outside = event.clientY < box.top || event.clientY > box.bottom || event.clientX < box.left || event.clientX > box.right;
            if (event.target === sheet && outside) closeSheet(sheet);
          };
          const grab = sheet.querySelector('.grab');
          if (!grab) return;
          let startY = null;
          let moves = [];
          grab.addEventListener('pointerdown', (event) => {
            if (event.button > 0 || !sheet.open || sheet.classList.contains('going')) return;
            startY = event.clientY;
            moves = [[event.timeStamp, startY]];
            if (grab.setPointerCapture) try { grab.setPointerCapture(event.pointerId); } catch (_) {}
            sheet.style.transition = 'none';
          });
          grab.addEventListener('pointermove', (event) => {
            if (startY === null) return;
            const dy = Math.max(0, event.clientY - startY);
            moves = moves.concat([[event.timeStamp, event.clientY]]).slice(-5);
            sheet.style.translate = dy ? '0 ' + dy + 'px' : '';
          });
          const release = (event, cancelled) => {
            if (startY === null) return;
            const dy = cancelled ? 0 : Math.max(0, event.clientY - startY);
            const [t0, y0] = moves[0];
            const dt = event.timeStamp - t0;
            const speed = dt > 0 ? (event.clientY - y0) / dt * 1000 : 0;
            const height = sheet.getBoundingClientRect().height || 1;
            startY = null;
            if (!cancelled && (dy > height / 3 || speed > 500)) {
              closeSheet(sheet);
            } else {
              sheet.style.transition = '';
              sheet.style.translate = '';
            }
          };
          grab.addEventListener('pointerup', (event) => release(event, false));
          grab.addEventListener('pointercancel', (event) => release(event, true));
        }

        $('linkcancel').onclick = () => closeSheet($('linksheet'));
        $('linkopen').onclick = () => closeSheet($('linksheet'));
        $('linkpreview').onclick = () => {
          const target = previewing;
          previewing = null;
          closeSheet($('linksheet'));
          if (target) previewRemoteFile(target.thread, target.url);
        };
        for (const sheet of document.querySelectorAll('dialog')) wireSheet(sheet);
        $('linkshow').onclick = () => {
          closeSheet($('linksheet'));
          if (showing) showing();
          showing = null;
        };
        """#
}
