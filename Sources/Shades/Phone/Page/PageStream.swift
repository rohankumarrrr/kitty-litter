enum PageStream {
    static let script = #"""
        // Outside the repo: EventSource can't send headers.
        async function listen() {
          if (stream) stream.abort();
          const mine = new AbortController();
          stream = mine;
          received = null;
          heard = began = Date.now();
          const holding = pass;
          try {
            const response = await fetch('/events?key=' + encodeURIComponent(key) + '&page=' + page + '&proof=1', { headers: headers(), cache: 'no-store', signal: mine.signal });
            if (mine.signal.aborted || stream !== mine) return;
            if (response.status === 401) return refused(holding);
            if (!response.ok || !response.body) throw new Error(String(response.status));
            const reader = response.body.pipeThrough(new TextDecoderStream()).getReader();
            let buffer = '';
            for (;;) {
              const { value, done } = await reader.read();
              if (done || mine.signal.aborted || stream !== mine) break;
              heard = Date.now();
              buffer += value;
              let end;
              while ((end = buffer.indexOf('\n\n')) >= 0) {
                const event = buffer.slice(0, end);
                buffer = buffer.slice(end + 2);
                for (const line of event.split('\n')) {
                  if (mine.signal.aborted || stream !== mine) break;
                  if (line.startsWith('data: ')) { reached(); show(whole(JSON.parse(line.slice(6)))); shownAt = Date.now(); waiting.splice(0).forEach((resolve) => resolve()); }
                }
              }
            }
          } catch (error) {}
          if (mine.signal.aborted || stream !== mine) return;
          stream = null;
          banner(words.unreachable);
          retry = setTimeout(start, 3000);
        }

        // Outside the repo: after the lock screen, another app or a new network, an iPhone can leave a stream open that never says anything again, and nothing tells the page.
        setInterval(() => { if (stream && Date.now() - heard > 25000) listen(); }, 5000);
        function revive(quiet) { if (stream && Date.now() - heard > quiet) listen(); }
        window.addEventListener('pageshow', (event) => { if (event.persisted) revive(0); });
        window.addEventListener('online', () => revive(0));

        function whole(next) {
          const before = new Map((received ? received.rows : []).map((row) => [row.id, row]));
          next.rows = next.rows.map((row) => (row.kind === 'same' ? before.get(row.id) : row));
          received = next;
          return next;
        }
        """#
}
