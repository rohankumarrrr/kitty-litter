enum PageBox {
    static let alsoStyle = """
        #alsolabel { position: relative; display: inline-flex; align-items: center; gap: 6px; min-height: 32px; max-width: 100%; min-width: 0;
          padding: 0 10px; border-radius: var(--corner-pill); background: var(--control); color: var(--secondary);
          font-size: calc(13em / 17); line-height: calc(18 / 13); font-weight: 500; cursor: pointer; }
        #alsolabel::after { content: ''; position: absolute; inset: -6px 0; }
        #alsolabel:has(#also:checked) { color: var(--white); background: var(--selected); box-shadow: inset 0 0 0 1px var(--violet); }
        #alsolabel:active { opacity: .6; }
        #alsotext { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
        #also { accent-color: var(--violet); width: 14px; height: 14px; margin: 0; flex: none; }
        """

    static let style = """
        #box { position: fixed; left: 0; right: 0; bottom: var(--below, 0px); z-index: 25; background: var(--page);
          padding: 4px calc(env(safe-area-inset-right, 0px) + 12px) calc(max(var(--foot) - var(--below, 0px), 0px) + 8px) calc(env(safe-area-inset-left, 0px) + 12px); }
        .composer { display: grid; gap: 4px; padding: 8px; border-radius: 24px; background: var(--raised); border: 1px solid var(--border);
          transition: border-color var(--time-press) var(--ease), box-shadow var(--time-press) var(--ease); }
        .composer:focus-within { border-color: var(--violet); }
        #words { width: 100%; min-width: 0; min-height: 40px; max-height: 144px; padding: 6px 8px 4px; border: 0; outline: none; background: none; resize: none;
          font: inherit; font-size: max(16px, 1em); line-height: calc(24 / 17); color: var(--white); caret-color: var(--lilac); field-sizing: content; }
        #words::placeholder { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        .composer .tools { display: flex; align-items: center; justify-content: space-between; gap: 8px; min-width: 0; }
        .tools-left { display: flex; align-items: center; gap: 8px; min-width: 0; flex: 1; }
        .round { position: relative; display: grid; place-items: center; width: 32px; height: 32px; min-width: 0; min-height: 0; border-radius: 50%; flex: none; }
        .round::after { content: ''; position: absolute; inset: -8px; }
        #attach { color: var(--body); background: var(--control); }
        #attach:active { background: var(--control-hover); }
        #attach .symbol { width: 20px; height: 20px; }
        #send { color: var(--white); background: var(--primary); }
        #send:active { opacity: .8; }
        #send:disabled { opacity: .4; }
        #send .symbol { width: 18px; height: 18px; stroke-width: 2.2; }
        #attached { display: flex; flex-wrap: nowrap; gap: 8px; overflow-x: auto; padding: 2px 2px 4px; overscroll-behavior-x: contain; }
        .attachment { display: flex; align-items: center; gap: 6px; flex: none; max-width: 208px; min-width: 0; padding: 4px 4px 4px 6px;
          border-radius: var(--corner-tight); background: var(--control); }
        .attachment img { width: 28px; height: 28px; border-radius: 6px; object-fit: cover; flex: none; }
        .attachment span { font-size: calc(14em / 17); line-height: calc(20 / 14); white-space: nowrap; color: var(--body); }
        .attachment .name { overflow: hidden; text-overflow: ellipsis; min-width: 0; flex: 1; }
        .attachment .state { flex: none; color: var(--secondary); }
        .attachment button { position: relative; display: grid; place-items: center; flex: none; width: 24px; height: 24px; min-width: 0; min-height: 0;
          border-radius: 50%; background: var(--control-hover); color: var(--body); font-size: calc(12em / 17); }
        .attachment button::after { content: ''; position: absolute; inset: -10px; }
        .attachment button:active { opacity: .6; }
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
        let lastBoxH = 0;
        function syncBoxHeight(grow) {
          const box = $('box');
          if (box.hidden) return;
          const height = Math.round(box.offsetHeight);
          if (!height || height === lastBoxH) return;
          const prev = lastBoxH;
          lastBoxH = height;
          document.documentElement.style.setProperty('--box-h', height + 'px');
          if (grow && prev > 0 && height > prev && atFoot && !jumped && $('search').hidden) {
            window.scrollBy(0, height - prev);
          }
        }
        if (typeof ResizeObserver === 'function') {
          new ResizeObserver(() => syncBoxHeight(true)).observe($('box'));
        }
        function showBox() {
          const wasHidden = $('box').hidden;
          $('box').hidden = !$('search').hidden || !(view && view.box);
          if ($('box').hidden) {
            cancelRecording();
          } else {
            if (wasHidden) fit();
            syncBoxHeight(false);
          }
        }

        const going = new Map();
        function checkGoing(isStillInFront) {
          const box = boxOf(key);
          if (going.has(box) && !isStillInFront(going.get(box))) going.set(box, '');
        }
        $('send').addEventListener('pointerdown', (event) => { event.preventDefault(); });
        $('send').addEventListener('mousedown', (event) => { event.preventDefault(); });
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
          if ($('mic')) $('mic').disabled = true;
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
          syncBoxHeight(false);
        }

        function sendable() {
          const ready = Boolean(view && view.box && view.box.ready);
          $('send').disabled = !ready || uploading || going.has(boxOf(key)) || (!$('words').value.trim() && !attached.length);
          if ($('mic')) $('mic').disabled = !ready || uploading || voiceBusy();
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

        const nativeFit = typeof CSS !== 'undefined' && CSS.supports && CSS.supports('field-sizing', 'content');
        function fit() {
          if (nativeFit) return;
          const words = $('words');
          words.style.height = 'auto';
          if (words.value) words.style.height = Math.min(words.scrollHeight, 144) + 'px';
        }
        $('words').addEventListener('keydown', (event) => {
          if (event.key === 'Enter' && (event.metaKey || event.ctrlKey)) {
            event.preventDefault();
            $('box').requestSubmit();
          }
        });
        $('words').addEventListener('beforeinput', () => checkGoing((sent) => $('words').selectionStart >= sent.length));
        $('words').addEventListener('input', () => {
          checkGoing((sent) => $('words').value.startsWith(sent));
          keepDraft(boxOf(key), $('words').value);
          fit();
          sendable();
          syncBoxHeight(true);
        });

        window.addEventListener('storage', (event) => { if (event.key === 'shades.drafts') fill(); });
        """#
}
