enum PageBox {
    static let alsoStyle = """
        #alsolabel { display: flex; align-items: center; gap: 8px; min-height: 44px; color: var(--secondary); font-size: calc(14em / 17); margin: 0 4px -8px; }
        #also { accent-color: var(--violet); width: 18px; height: 18px; margin: 0; }
        """

    static let style = """
        #box { position: sticky; bottom: var(--below, 0px); background: var(--glass); box-shadow: 0 -1px var(--glass-edge); -webkit-backdrop-filter: blur(20px); backdrop-filter: blur(20px);
          padding: 8px calc(env(safe-area-inset-right, 0px) + 12px) calc(var(--foot) + 8px) calc(env(safe-area-inset-left, 0px) + 8px); }
        #label { display: block; color: var(--secondary); font-size: calc(13em / 17); margin: 0 4px 6px 8px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        .field { display: flex; align-items: flex-end; gap: 4px; }
        #attach { color: var(--body); }
        .entry { flex: 1; min-width: 0; display: flex; align-items: flex-end; background: var(--raised); box-shadow: inset 0 0 0 1px var(--field-edge); border-radius: 22px; }
        #words { flex: 1; min-width: 0; resize: none; font: inherit; font-size: max(16px, 1em); color: var(--white); caret-color: var(--lilac); background: none; border: 0;
          outline: none; padding: 11px 4px 11px 15px; min-height: 44px; max-height: 40vh; }
        #words::placeholder { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        #send { display: grid; place-items: center; }
        #send .disc { display: grid; place-items: center; width: 30px; height: 30px; border-radius: 50%; color: var(--white); background: var(--primary); }
        #send .symbol { width: 18px; height: 18px; stroke-width: 2.4; }
        #attached { display: flex; flex-wrap: wrap; gap: 6px; margin: 0 0 8px 8px; }
        .attachment { display: flex; align-items: center; gap: 8px; padding: 2px 0 2px 8px; border-radius: 12px; background: var(--raised); box-shadow: inset 0 0 0 1px var(--field-edge); max-width: 100%; min-width: 0; }
        .attachment img { width: 36px; height: 36px; border-radius: 8px; object-fit: cover; flex: none; }
        .attachment span { font-size: calc(14em / 17); white-space: nowrap; }
        .attachment .name { overflow: hidden; text-overflow: ellipsis; min-width: 0; max-width: 40vw; }
        .attachment .state { flex: none; }
        .attachment button { color: var(--secondary); }
        .attachment.going img { filter: brightness(.55); }
        .attachment.going span { color: var(--secondary); }
        """

    static let script = #"""
        const drafts = () => JSON.parse(localStorage.getItem('shades.drafts') || '{}');
        function keepDraft(box, text) {
          const all = drafts();
          if (text.trim()) all[box] = text; else delete all[box];
          localStorage.setItem('shades.drafts', JSON.stringify(all));
        }
        function moveDraft(from, to) {
          const all = drafts();
          keepDraft(from, '');
          keepDraft(to, [all[to], all[from]].filter(Boolean).join('\n'));
        }
        function moveStarted(newThreads) {
          let moved = false;
          for (const box of Object.keys(drafts()).filter((box) => box.startsWith('t:sent-'))) {
            const [thread, kitten] = box.split('@');
            const now = newThreads[thread] || kitten;
            if (now === box) continue;
            moveDraft(box, now);
            moved = true;
          }
          return moved;
        }
        function fill() {
          const text = drafts()[boxOf(key)] || '';
          if ($('words').value !== text) {
            $('words').value = text;
            fit();
          }
          sendable();
        }
        function showBox() {
          const wasHidden = $('box').hidden;
          $('box').hidden = !$('search').hidden || !(view && view.box);
          if (wasHidden && !$('box').hidden) fit();
        }

        const going = new Map();
        function checkGoing(isStillInFront) {
          const box = boxOf(key);
          if (going.has(box) && !isStillInFront(going.get(box))) going.set(box, '');
        }
        $('box').onsubmit = async (event) => {
          event.preventDefault();
          const from = key;
          const box = boxOf(from);
          const typed = $('words').value;
          const text = typed.trim();
          if ((!text && !attached.length) || uploading || going.has(box)) return;
          going.set(box, typed);
          sendable();
          let done = null;
          let sent = '';
          try {
            done = await act({ act: 'send', key, text, also: !$('alsolabel').hidden && $('also').checked, files: attached.map((file) => file.id) });
          } finally {
            sent = going.get(box);
            going.delete(box);
            sendable();
          }
          if (!done) return;
          const left = drafts()[box] || '';
          keepDraft(box, left.startsWith(sent) ? left.slice(sent.length).trimStart() : left);
          if (done.open && key === from) moveDraft(box, boxOf(done.open));
          if (boxOf(key) === box) fill();
          if (key !== from) return;
          $('also').checked = false;
          attached = [];
          chips();
          away(false);
          if (done.open) return go(done.open, 'push', true);
          jumped = false;
          window.scrollTo(0, document.body.scrollHeight);
          foot();
        };

        let attached = [];
        let uploading = false;
        $('attach').onclick = () => $('pick').click();
        $('pick').onchange = () => {
          const files = [...$('pick').files];
          $('pick').value = '';
          attach(files);
        };
        $('words').addEventListener('paste', (event) => {
          const files = [...(event.clipboardData ? event.clipboardData.files : [])];
          if (!files.length || !view || !view.box || !view.box.files) return;
          event.preventDefault();
          attach(files);
        });

        async function attach(files) {
          if (!files.length || uploading) return;
          banner(attached.length + files.length > 10 ? words.tooMany : '');
          uploading = true;
          $('send').disabled = true;
          try {
            for (const file of files.slice(0, 10 - attached.length)) {
              const isPicture = file.type.startsWith('image/');
              if (!isPicture && file.type !== 'application/pdf') { banner(words.cantRead); continue; }
              const name = isPicture ? (file.name || 'photo').replace(/\.[^.]*$/, '') + '.jpg' : file.name;
              const going = { name, picture: null, sent: 0 };
              attached.push(going);
              chips();
              const blob = isPicture ? await shrink(file) : file;
              if (isPicture) { going.picture = await preview(blob); chips(); }
              if (!attached.includes(going)) continue;
              if (blob.size > 10 * 1024 * 1024) { drop(going); banner(words.tooBig); continue; }
              const holding = pass;
              const response = await upload(blob, name, going);
              if (!attached.includes(going)) continue;
              if (response.status === 401 && refused(holding)) return;
              if (!response.ok) { drop(going); banner(response.status === 413 ? words.tooBig : words.unreachable); continue; }
              going.id = response.id;
              delete going.sent;
              chips();
            }
          } catch (error) {
            banner(words.unreachable);
          } finally {
            uploading = false;
            sendable();
          }
        }

        // Outside the repo: XMLHttpRequest reports upload progress, which fetch can't.
        function upload(blob, name, going) {
          return new Promise((resolve) => {
            const request = new XMLHttpRequest();
            going.cancel = () => request.abort();
            request.open('POST', '/file');
            const sent = headers({ 'Content-Type': blob.type || 'application/octet-stream', 'X-Shades': '1', 'X-Name': encodeURIComponent(name) });
            for (const header of Object.keys(sent)) request.setRequestHeader(header, sent[header]);
            request.upload.onprogress = (event) => {
              if (!event.lengthComputable || going.sent === undefined) return;
              going.sent = event.loaded / event.total;
              chips();
            };
            request.onload = () => {
              let id = null;
              try { id = JSON.parse(request.responseText).id; } catch (error) {}
              resolve({ status: request.status, ok: request.status >= 200 && request.status < 300 && Boolean(id), id });
            };
            request.onerror = request.onabort = () => resolve({ status: 0, ok: false });
            request.send(blob);
          });
        }

        function drop(file) {
          attached = attached.filter((other) => other !== file);
          chips();
        }

        function chips() {
          $('attached').replaceChildren(...attached.map((file) => {
            const chip = el('div', 'attachment' + (file.sent === undefined ? '' : ' going'));
            if (file.picture) {
              const picture = el('img');
              picture.src = file.picture;
              picture.alt = '';
              chip.append(picture);
            }
            chip.append(el('span', 'name', file.name));
            if (file.sent !== undefined) chip.append(el('span', 'state', file.sent > 0 && file.sent < 1 ? Math.round(file.sent * 100) + '%' : words.sending));
            const remove = button('✕', () => {
              drop(file);
              forget([file]);
            });
            remove.setAttribute('aria-label', 'Remove ' + file.name);
            chip.append(remove);
            return chip;
          }));
          $('attached').hidden = !attached.length;
          sendable();
        }

        function sendable() {
          $('send').disabled = !(view && view.box && view.box.ready) || uploading || going.has(boxOf(key)) || (!$('words').value.trim() && !attached.length);
        }

        function preview(blob) {
          return new Promise((resolve) => {
            const reader = new FileReader();
            reader.onload = () => resolve(reader.result);
            reader.onerror = () => resolve(null);
            reader.readAsDataURL(blob);
          });
        }

        function unattach() {
          forget(attached);
          attached = [];
          chips();
        }

        function forget(files) {
          for (const file of files) {
            if (file.sent !== undefined) file.cancel && file.cancel();
            else post('/act', { act: 'unattach', id: file.id });
          }
        }

        // Outside the repo: a model scales a picture down to about 1.15 megapixels and 1568 pixels a side before reading it.
        async function shrink(file) {
          const bitmap = await createImageBitmap(file, { imageOrientation: 'from-image' });
          const scale = Math.min(1, 1568 / Math.max(bitmap.width, bitmap.height), Math.sqrt(1150000 / (bitmap.width * bitmap.height)));
          const canvas = document.createElement('canvas');
          canvas.width = Math.floor(bitmap.width * scale);
          canvas.height = Math.floor(bitmap.height * scale);
          canvas.getContext('2d').drawImage(bitmap, 0, 0, canvas.width, canvas.height);
          return new Promise((resolve, reject) => canvas.toBlob((blob) => blob ? resolve(blob) : reject(new Error('no picture')), 'image/jpeg', 0.8));
        }

        function fit() {
          const words = $('words');
          words.style.height = 'auto';
          if (words.value) words.style.height = words.scrollHeight + 'px';
        }
        $('words').addEventListener('beforeinput', () => checkGoing((sent) => $('words').selectionStart >= sent.length));
        $('words').addEventListener('input', () => {
          checkGoing((sent) => $('words').value.startsWith(sent));
          keepDraft(boxOf(key), $('words').value);
        });
        $('words').addEventListener('input', fit);
        $('words').addEventListener('input', sendable);

        window.addEventListener('storage', (event) => { if (event.key === 'shades.drafts') fill(); });
        """#
}
