enum PagePairing {
    static let notifyStyle = """
        #notify { display: flex; align-items: center; gap: var(--space-3);
          padding: 14px calc(env(safe-area-inset-right, 0px) + var(--gutter)) 14px calc(env(safe-area-inset-left, 0px) + var(--gutter));
          background: var(--page); border-bottom: 1px solid var(--border); }
        #intro[hidden] + #notify { padding-top: calc(env(safe-area-inset-top, 0px) + var(--bar) + 20px); }
        .notify-copy { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; cursor: pointer; }
        #notifytitle { color: var(--white); font-size: calc(16em / 17); line-height: calc(24 / 16); font-weight: 500; }
        #notifytext { margin: 0; color: var(--secondary); font-size: calc(13em / 17); line-height: calc(18 / 13); }
        #notifybutton { flex: none; margin: 0; accent-color: var(--violet); cursor: pointer; }
        """

    static let style = """
        #pair { flex: 1; min-height: 0; overflow-y: auto; display: flex; flex-direction: column; justify-content: center;
          padding: calc(env(safe-area-inset-top, 0px) + 32px) calc(env(safe-area-inset-right, 0px) + var(--gutter)) calc(var(--foot) + 32px) calc(env(safe-area-inset-left, 0px) + var(--gutter)); }
        .pairicon { width: 96px; height: 96px; border-radius: 22px; margin: 0 auto var(--space-5); display: block; }
        #pair h1 { color: var(--white); font-size: calc(24em / 17); line-height: calc(32 / 24); font-weight: 600; text-align: center; margin: 0 0 var(--space-2); }
        #pair p { color: var(--secondary); font-size: calc(15em / 17); line-height: calc(21 / 15); text-align: center; margin: 0 0 var(--space-5); }
        #pairnote { color: var(--error-text) !important; margin-top: var(--space-3); }
        #pairform { display: flex; flex-direction: column; gap: var(--space-3); }
        #code { margin: 0; height: 48px; text-align: center; font-size: calc(20em / 17); letter-spacing: .12em; text-transform: uppercase; }
        #pairform .go { width: 100%; height: 48px; }
        """

    static let script = #"""
        async function start() {
          clearTimeout(retry);
          const code = new URLSearchParams(location.hash.slice(1)).get('pair');
          if (code) {
            history.replaceState(history.state, '', location.pathname + location.search);
            if (!(await pair(code)) && !pass) return;
          }
          if (!pass) return pairing();
          let hello = null;
          const holding = pass;
          try { hello = await fetch('/hello', { headers: headers(), cache: 'no-store' }); } catch (error) {}
          if (hello && hello.status === 401) {
            if (!refused(holding)) return;
            if (code) $('pairnote').textContent = words.wrongCode;
            return;
          }
          $('pair').hidden = true;
          $('top').hidden = false;
          $('scroll').hidden = false;
          if (!hello || !hello.ok) { banner(words.unreachable); retry = setTimeout(start, 5000); return; }
          if (!history.state || !history.state.key) history.replaceState({ key, from: null }, '', location.pathname + location.search);
          for (const id of ['rows', 'find']) $(id).hidden = false;
          updateTabs(key);
          listen();
          notifications().catch(() => {});
        }

        let pushKey = null;
        async function notifications() {
          if (!('serviceWorker' in navigator) || !('PushManager' in window) || !('Notification' in window)) {
            return offer(words.homeScreen, false);
          }
          const registration = await navigator.serviceWorker.register('/sw.js');
          for (const shown of await registration.getNotifications()) shown.close();
          if (Notification.permission === 'denied') return offer(null);
          const response = await fetch('/push', { headers: headers(), cache: 'no-store' });
          if (!response.ok) return offer(null);
          pushKey = (await response.json()).key;
          let subscription = await registration.pushManager.getSubscription();
          if (subscription && encode(subscription.options.applicationServerKey) !== pushKey) {
            await subscription.unsubscribe();
            subscription = null;
          }
          if (subscription && Notification.permission === 'granted') {
            const kept = await keep(subscription);
            if (!kept || kept.ok) return offer(null);
          }
          offer(words.notifyAsk, true);
        }

        function offer(text, asks) {
          $('notifytext').textContent = text || '';
          $('notifybutton').hidden = !asks;
          $('notifybutton').checked = false;
          $('notify').hidden = !text || key !== 'activity' || !$('search').hidden || !$('pair').hidden;
        }

        $('notifybutton').onchange = async () => {
          if (!$('notifybutton').checked) return;
          $('notifybutton').disabled = true;
          try {
            if (await Notification.requestPermission() !== 'granted') return offer(null);
            const registration = await navigator.serviceWorker.ready;
            const subscription = await registration.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: decode(pushKey) });
            const kept = await keep(subscription);
            if (!kept || !kept.ok) {
              $('notifybutton').checked = false;
              return banner(kept ? words.notifyRefused : words.unreachable);
            }
            offer(null);
          } catch (error) {
            $('notifybutton').checked = false;
            banner(words.unreachable);
          } finally {
            $('notifybutton').disabled = false;
          }
        };

        function keep(subscription) {
          const json = subscription.toJSON();
          return post('/push', { endpoint: json.endpoint, p256dh: json.keys.p256dh, auth: json.keys.auth });
        }

        function encode(buffer) {
          return btoa(String.fromCharCode(...new Uint8Array(buffer))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
        }

        function decode(text) {
          const base64 = text.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((text.length + 3) % 4);
          return Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
        }

        function refused(holding) {
          if (holding !== pass) return false;
          const stored = localStorage.getItem('shades.key');
          if (stored && stored !== holding) {
            pass = stored;
            start();
            return false;
          }
          pairing();
          return true;
        }

        function pairing() {
          if (stream) stream.abort();
          stream = null;
          clearTimeout(retry);
          retry = null;
          held = null;
          view = null;
          cancelVoice();
          cancelTurn();
          clearTimeout(finding);
          finding = null;
          clearTimeout(pressTimer);
          pressTimer = null;
          pressStart = null;
          kept.clear();
          seenIds.clear();
          openSteps.clear();
          expanded.clear();
          answers.clear();
          pressedCards.clear();
          received = null;
          landing = null;
          olderAsked = null;
          keptUnread = null;
          showing = null;
          previewing = null;
          pushKey = null;
          usageBar = null;
          jumped = false;
          atFoot = false;
          footY = 0;
          searchY = 0;
          lastPlaces = [];
          const stored = localStorage.getItem('shades.key');
          if (!stored || stored === pass) for (const item of ['shades.key', 'shades.drafts']) localStorage.removeItem(item);
          pass = null;
          blank('home');
          $('words').value = '';
          boxesLeft += 1;
          attached.forEach((file) => { if (file.cancel) file.cancel(); });
          attached = [];
          chips();
          for (const sheet of document.querySelectorAll('dialog')) {
            cancelSheetClose(sheet);
            if (sheet.open) sheet.close();
          }
          $('found').replaceChildren();
          $('bar').hidden = false;
          $('top').classList.remove('away', 'searching');
          banner('');
          for (const id of ['pillname', 'pillcat', 'label', 'alsotext', 'jumpnew', 'linktitle', 'linkaddress', 'marks']) $(id).replaceChildren();
          delete $('pillcat').dataset.cat;
          delete $('pill').dataset.open;
          $('pill').removeAttribute('aria-label');
          $('linkopen').removeAttribute('href');
          $('query').value = '';
          $('words').placeholder = '';
          for (const id of ['top', 'scroll', 'usage', 'intro', 'notify', 'rows', 'box', 'tabs', 'search', 'found']) $(id).hidden = true;
          drawn = new WeakMap();
          dividers = new Map();
          newMarker = null;
          olderButton = null;
          hasCodeBlocks = false;
          openIdeaGroups.clear();
          $('macstatus').hidden = true;
          clearFilePreview();
          if (navigator.standalone || matchMedia('(display-mode: standalone)').matches) $('pairhow').textContent = words.pairHomeScreen;
          $('pair').hidden = false;
        }

        async function pair(code) {
          const response = await post('/pair', { code });
          if (response && response.ok) {
            pass = (await response.json()).key;
            localStorage.setItem('shades.key', pass);
            $('pairnote').textContent = '';
            return true;
          }
          if (pass) {
            banner(response ? words.stillPaired : words.unreachable);
            return false;
          }
          pairing();
          $('pairnote').textContent = response ? words.wrongCode : words.unreachable;
          return false;
        }
        """#

    static let codeScript = #"""
        $('pairform').onsubmit = async (event) => {
          event.preventDefault();
          if (await pair($('code').value)) start();
        };

        window.addEventListener('hashchange', () => {
          if (new URLSearchParams(location.hash.slice(1)).get('pair')) start();
        });
        """#
}
