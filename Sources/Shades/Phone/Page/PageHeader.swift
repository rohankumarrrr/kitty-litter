enum PageHeader {
    static let barStyle = """
        #top { position: sticky; top: var(--above, 0px); z-index: 2; background: var(--page);
          padding: env(safe-area-inset-top) calc(env(safe-area-inset-right) + 8px) 0 calc(env(safe-area-inset-left) + 8px); }
        #top.collapsed { background: var(--glass); box-shadow: 0 1px var(--glass-edge); -webkit-backdrop-filter: blur(20px); backdrop-filter: blur(20px); }
        #bar { display: grid; grid-template-columns: minmax(0, 1fr) auto minmax(0, 1fr); align-items: center; min-height: 44px; }
        /* Outside the repo: WebKit bug 244139: Safari on iPhone doesn't always redraw what changes in a sticky bar, but does redraw a part on a layer of its own. */
        #bar > * { will-change: transform; }
        #back { grid-column: 1; justify-self: start; display: flex; align-items: center; gap: 2px; max-width: 100%; padding-right: 8px;
          color: var(--lilac); white-space: nowrap; overflow: hidden; }
        #back .symbol { stroke-width: 2.2; }
        #backtitle { overflow: hidden; text-overflow: ellipsis; }
        #bartitle { grid-column: 2; margin: 0; max-width: calc(100vw - 200px); color: var(--white); font-weight: 600; white-space: nowrap; overflow: hidden;
          text-overflow: ellipsis; visibility: hidden; }
        #top.collapsed #bartitle { visibility: visible; }
        #actions { grid-column: 3; justify-self: end; display: flex; }
        """

    static let headStyle = """
        #jumpnew { position: absolute; left: 50%; top: calc(100% + 8px); transform: translateX(-50%); white-space: nowrap; padding: 0 16px;
          color: var(--lilac); background: var(--glass); box-shadow: inset 0 0 0 1px var(--glass-edge), 0 4px 16px rgba(0, 0, 0, .5);
          border-radius: 999px; font-size: calc(15em / 17); font-weight: 600; }
        #banner { color: var(--error-text); background: var(--error-surface); font-size: calc(15em / 17);
          margin: 0 calc(-8px - env(safe-area-inset-right)) 0 calc(-8px - env(safe-area-inset-left));
          padding: 10px calc(env(safe-area-inset-right) + 16px) 10px calc(env(safe-area-inset-left) + 16px); }
        #banner:empty { padding: 0; }

        #head { display: flex; align-items: center; gap: 12px; padding: 2px calc(env(safe-area-inset-right) + 16px) 10px calc(env(safe-area-inset-left) + 16px); }
        #names { flex: 1; min-width: 0; }
        #title { margin: 0; color: var(--white); font-size: calc(32em / 17); font-weight: 700; line-height: 1.15; overflow-wrap: anywhere; }
        #subtitle { margin: 2px 0 0; color: var(--secondary); font-size: calc(15em / 17); }
        #subtitle:empty { display: none; }
        #link, #t3, #backlog { display: block; color: var(--lilac); font-size: calc(15em / 17); text-align: left; margin: -8px 0 -12px; }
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
        $('back').onclick = () => { if (view && view.back) go(view.back); };
        $('link').onclick = () => { if (view && view.link) go(view.link.open); };
        $('t3').onclick = () => { if (view && view.t3) openInT3(view.t3); };
        $('backlog').onclick = () => { if (view && view.backlog) go(view.backlog.open); };

        // Outside the repo: T3 Code's own page is at this host on the usual HTTPS port, and asks you to sign in itself.
        function openInT3(path) {
          window.open('https://' + location.hostname + path, '_blank', 'noopener,noreferrer');
        }
        """#
}
