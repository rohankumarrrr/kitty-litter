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

        const pressedCards = new Map();
        const buttonsOf = (id) => {
          const card = view && view.rows.find((row) => row.id === id);
          const choices = ((card && card.choices) || []).map((choice) => [choice.value, choice.label]);
          return new Map([['do', words.doIt], ['later', words.later], ['no', words.no], ...choices]);
        };

        function sayWhatStood(id, value) {
          const buttons = pressedCards.get(id);
          pressedCards.delete(id);
          banner(words.stood(buttons && buttons.get(value)));
        }

        function sayWhatStands(next) {
          for (const [id, value] of Object.entries(next.stood || {})) if (pressedCards.has(id)) sayWhatStood(id, value);
        }

        async function sayWhyNot(response, id) {
          const said = await response.json().catch(() => null);
          if (said && typeof said.stood === 'string') sayWhatStood(id, said.stood); else banner(words.gone);
        }

        async function act(body, quiet) {
          const asked = Date.now();
          const holding = pass;
          const isAnswer = ['ask', 'choose', 'idea'].includes(body.act);
          if (isAnswer) { pressedCards.set(body.id, buttonsOf(body.id)); banner(''); }
          const response = await request('/act', body);
          if (response && response.ok) {
            if (quiet || isAnswer) reached(); else banner('');
            if (!quiet) setTimeout(() => { if (stream && heard < asked) listen(); }, 3000);
            return response.json();
          }
          if (response && response.status === 401) { refused(holding); return null; }
          if (response && response.status === 409 && stream && heard < asked) listen();
          if (isAnswer && response && response.status === 409) await sayWhyNot(response, body.id);
          else if (!quiet) banner(response && response.status === 409 ? words.gone : words.unreachable);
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
