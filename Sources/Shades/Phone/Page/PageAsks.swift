enum PageAsks {
    static let script = #"""
        function banner(text) {
          if ($('banner').textContent !== (text || '')) $('banner').textContent = text || '';
        }

        function reached() {
          if ($('banner').textContent === words.unreachable) banner('');
        }

        function headers(extra) {
          return Object.assign({ Authorization: 'Bearer ' + pass }, extra);
        }

        async function post(path, body) {
          try {
            return await fetch(path, {
              method: 'POST', cache: 'no-store',
              headers: headers({ 'Content-Type': 'application/json', 'X-Shades': '1' }),
              body: JSON.stringify(body),
            });
          } catch (error) {
            return null;
          }
        }

        let began = 0;
        let shownAt = 0;
        const waiting = [];
        async function request(path, body) {
          const sent = Date.now();
          const response = await post(path, body);
          if (!response || response.status !== 503) return response;
          if (shownAt < sent) {
            const shown = new Promise((resolve) => { waiting.push(resolve); setTimeout(resolve, 10000); });
            if (began < sent) listen();
            await shown;
          }
          return post(path, body);
        }

        async function act(body, quiet) {
          const asked = Date.now();
          const holding = pass;
          const response = await request('/act', body);
          if (response && response.ok) {
            if (quiet) reached(); else banner('');
            if (!quiet) setTimeout(() => { if (stream && heard < asked) listen(); }, 3000);
            return response.json();
          }
          if (response && response.status === 401) { refused(holding); return null; }
          if (!quiet) banner(response && response.status === 409 ? words.gone : words.unreachable);
          return null;
        }

        async function shareBlob(blob, name, type) {
          const named = typeof File === 'function' ? new File([blob], name, { type }) : null;
          if (named && navigator.share && (!navigator.canShare || navigator.canShare({ files: [named] }))) {
            try {
              await navigator.share({ files: [named], title: name });
              banner('');
              return;
            } catch (error) {
              if (error && error.name === 'AbortError') return;
            }
          }
          const url = URL.createObjectURL(blob);
          const save = document.createElement('a');
          save.href = url;
          save.download = name;
          save.style.display = 'none';
          document.body.append(save);
          save.click();
          save.remove();
          setTimeout(() => URL.revokeObjectURL(url), 60000);
          banner('');
        }

        async function openWorkspaceFile(file, btn) {
          if (btn.disabled) return;
          const holding = pass;
          const previous = btn.textContent;
          btn.disabled = true;
          btn.textContent = words.openingFile;
          try {
            const response = await request('/workspace-file', { thread: file.thread, path: file.path });
            if (response && response.status === 401) { refused(holding); return; }
            if (!response || !response.ok) { banner(words.couldntOpenFile); return; }
            const blob = await response.blob();
            const type = file.mime || blob.type || 'application/octet-stream';
            await shareBlob(blob, file.name, type);
          } catch (error) {
            banner(words.couldntOpenFile);
          } finally {
            btn.disabled = false;
            btn.textContent = previous;
          }
        }
        """#
}
