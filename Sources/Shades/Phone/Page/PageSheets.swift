enum PageSheets {
    static let style = """
        /* Outside the repo: a closed dialog is hidden only by the browser's own rule, which a display set here would override. */
        .sheet[open] { position: fixed; margin: 0; width: auto; max-width: none; display: flex; flex-direction: column;
          inset: auto calc(env(safe-area-inset-right) + 8px) calc(env(safe-area-inset-bottom) + 8px) calc(env(safe-area-inset-left) + 8px);
          max-height: calc(100dvh - env(safe-area-inset-top) - env(safe-area-inset-bottom) - 24px);
          color: var(--body); background: var(--glass); border: 0; box-shadow: inset 0 0 0 1px var(--glass-edge), 0 12px 40px rgba(0, 0, 0, .6);
          border-radius: 24px; padding: 18px 18px 16px; }
        dialog::backdrop { background: rgba(0, 0, 0, .55); }
        #linktitle { margin: 0; color: var(--white); font-size: calc(15em / 17); font-weight: 600; overflow-wrap: anywhere; }
        #linkaddress { margin: 8px 0 0; color: var(--body); font: calc(14em / 17)/1.4 ui-monospace, Menlo, monospace; overflow-wrap: anywhere; overflow-y: auto; min-height: 0; }
        #linksheet .buttons { justify-content: flex-end; }
        #linksheet .buttons .go { display: inline-flex; align-items: center; min-height: 44px; text-decoration: none; }
        #marks { display: flex; justify-content: space-between; }
        #marks button { font-size: calc(26em / 17); min-width: 50px; min-height: 50px; border-radius: 999px; }
        #marks button:active { background: var(--control); }
        #marks button.on { background: var(--selected); box-shadow: inset 0 0 0 1.5px var(--violet); }
        """

    static let reactScript = #"""
        function react(item) {
          $('marks').replaceChildren(...view.marks.map((mark) => {
            const on = item.reactions.some((reaction) => reaction.value === mark.value);
            const pick = button(mark.label, () => { $('reactsheet').close(); act({ act: 'react', id: item.id, value: mark.value }); }, on ? 'on' : null);
            pick.setAttribute('aria-pressed', String(on));
            return pick;
          }));
          if (!$('reactsheet').open) $('reactsheet').showModal();
          $('marks').firstChild.focus();
        }
        """#

    static let linkScript = #"""
        let showing = null;
        function ask(link, show) {
          showing = show || null;
          $('linktitle').textContent = show ? words.showPicture(new URL(link).host) : words.openLink(new URL(link).host);
          $('linkaddress').textContent = link;
          $('linkaddress').scrollTop = 0;
          $('linkopen').hidden = !!show;
          $('linkshow').hidden = !show;
          if (show) $('linkopen').removeAttribute('href'); else $('linkopen').href = link;
          if (!$('linksheet').open) $('linksheet').showModal();
        }
        """#

    static let script = #"""
        $('linkcancel').onclick = () => $('linksheet').close();
        $('linkopen').onclick = () => $('linksheet').close();
        // Outside the repo: a tap on a dialog's backdrop lands on the dialog itself, outside its box.
        for (const sheet of document.querySelectorAll('dialog')) {
          sheet.onclick = (event) => {
            const box = sheet.getBoundingClientRect();
            const outside = event.clientY < box.top || event.clientY > box.bottom || event.clientX < box.left || event.clientX > box.right;
            if (event.target === sheet && outside) sheet.close();
          };
        }
        $('linkshow').onclick = () => {
          $('linksheet').close();
          if (showing) showing();
          showing = null;
        };
        """#
}
