enum PagePairing {
    static let notifyStyle = """
        #notify { display: flex; align-items: center; gap: 12px; padding: 14px 16px; border-radius: 18px;
          margin: 8px calc(env(safe-area-inset-right) + 16px) 12px calc(env(safe-area-inset-left) + 16px); }
        #notifytext { flex: 1; margin: 0; color: var(--body); font-size: calc(15em / 17); }
        """

    static let style = """
        #pair { padding: calc(env(safe-area-inset-top) + 56px) calc(env(safe-area-inset-right) + 20px) 24px calc(env(safe-area-inset-left) + 20px); }
        #pair h1 { color: var(--white); font-size: calc(32em / 17); font-weight: 700; line-height: 1.15; margin: 0 0 10px; }
        #pair p { color: var(--secondary); }
        #pairnote { color: var(--error-text) !important; }
        #pairform { display: flex; gap: 8px; align-items: center; }
        #pairform input { margin: 0; font-size: calc(22em / 17); letter-spacing: .1em; text-transform: uppercase; }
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
          if (!hello || !hello.ok) { banner(words.unreachable); retry = setTimeout(start, 5000); return; }
          for (const id of ['head', 'rows', 'find']) $(id).hidden = false;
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
          $('notify').hidden = !text || key !== 'home';
        }

        $('notifybutton').onclick = async () => {
          $('notifybutton').disabled = true;
          try {
            if (await Notification.requestPermission() !== 'granted') return offer(null);
            const registration = await navigator.serviceWorker.ready;
            const subscription = await registration.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: decode(pushKey) });
            const kept = await keep(subscription);
            if (!kept || !kept.ok) return banner(kept ? words.notifyRefused : words.unreachable);
            offer(null);
          } catch (error) {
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
          held = null;
          const stored = localStorage.getItem('shades.key');
          if (!stored || stored === pass) for (const kept of ['shades.key', 'shades.drafts']) localStorage.removeItem(kept);
          pass = null;
          $('words').value = '';
          attached = [];
          chips();
          for (const sheet of document.querySelectorAll('dialog')) if (sheet.open) sheet.close();
          $('found').replaceChildren();
          $('bar').hidden = false;
          banner('');
          for (const id of ['top', 'head', 'rows', 'box', 'search', 'found']) $(id).hidden = true;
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
