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
        #box { position: relative; flex: none; z-index: 25; background: var(--page);
          padding: 4px calc(env(safe-area-inset-right, 0px) + 12px) max(8px, calc(var(--foot) - 10px)) calc(env(safe-area-inset-left, 0px) + 12px); }
        .composer { display: grid; gap: 4px; padding: 8px; border-radius: 24px; background: var(--raised); border: 1px solid var(--border);
          transition: border-color var(--time-press) var(--ease), box-shadow var(--time-press) var(--ease); }
        .composer:focus-within { border-color: var(--violet); }
        #box.paused .composer { border-color: var(--error-edge); }
        #words { width: 100%; min-width: 0; min-height: 40px; max-height: 144px; padding: 6px 8px 4px; border: 0; outline: none; background: none; resize: none;
          font: inherit; font-size: max(16px, 1em); line-height: calc(24 / 17); color: var(--white); caret-color: var(--lilac); field-sizing: content; }
        #words::placeholder { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        #box.paused #words:disabled { color: var(--error-text); opacity: 1; }
        #box.paused #words:disabled::placeholder { color: var(--error-text); }
        #box.paused #attach:disabled, #box.paused #mic:disabled { opacity: .4; }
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
        #send .stop-icon { display: none; }
        #send.stopping { background: var(--control-hover); color: var(--white); }
        #send.stopping .send-icon { display: none; }
        #send.stopping .stop-icon { display: block; width: 16px; height: 16px; }
        #attached { display: flex; flex-wrap: nowrap; gap: 8px; overflow-x: auto; padding: 2px 2px 4px; overscroll-behavior-x: contain; }
        .attachment { display: flex; align-items: center; gap: 8px; flex: none; max-width: 208px; min-width: 0; padding: 5px 6px 5px 5px;
          border-radius: 12px; background: var(--control); box-shadow: inset 0 0 0 1px var(--border); }
        .attachment img { width: 34px; height: 34px; border-radius: 8px; object-fit: cover; flex: none; display: block; }
        .attachment-media { position: relative; width: 34px; height: 34px; border-radius: 8px; overflow: hidden; flex: none; background: var(--raised); }
        .attachment-media img { width: 100%; height: 100%; border-radius: 0; }
        .attachment-play { position: absolute; inset: 0; margin: auto; width: 18px; height: 18px; border-radius: 50%; display: grid; place-items: center;
          background: rgba(0, 0, 0, .68); color: var(--white); }
        .attachment-play .symbol { width: 10px; height: 10px; }
        .attachment-tile { width: 34px; height: 34px; border-radius: 8px; flex: none; display: grid; place-items: center;
          background: var(--raised); box-shadow: inset 0 0 0 1px var(--field-edge); color: var(--lilac); }
        .attachment-tile .symbol { width: 18px; height: 18px; }
        .attachment-tile.video { background: var(--selected); color: var(--lilac); }
        .attachment-info { display: flex; flex-direction: column; min-width: 0; flex: 1; }
        .attachment span { font-size: calc(13em / 17); line-height: calc(18 / 13); white-space: nowrap; color: var(--body); }
        .attachment .name { display: block; overflow: hidden; text-overflow: ellipsis; font-weight: 500; }
        .attachment .state { display: block; font-size: calc(12em / 17); line-height: calc(16 / 12); font-variant-numeric: tabular-nums; color: var(--secondary); }
        .attachment-meta { font-size: calc(12em / 17); line-height: calc(16 / 12); font-variant-numeric: tabular-nums; white-space: nowrap;
          overflow: hidden; text-overflow: ellipsis; color: var(--secondary); }
        .attachment button { position: relative; display: grid; place-items: center; flex: none; width: 24px; height: 24px; min-width: 0; min-height: 0;
          border-radius: 50%; background: var(--control-hover); color: var(--body); font-size: calc(12em / 17); }
        .attachment button::after { content: ''; position: absolute; inset: -10px; }
        .attachment button:active { opacity: .6; }
        .attachment.going img { filter: brightness(.55); }
        .attachment.going span { color: var(--secondary); }
        .attachment.going .attachment-tile { color: var(--secondary); }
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
          if (voiceBox === from) voiceBox = to;
        }
        function moveStarted(newThreads) {
          let moved = false;
          for (const box of new Set([...Object.keys(drafts()), voiceBox])) {
            if (!box || !box.startsWith('t:sent-')) continue;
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
            scrollByY(height - prev);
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
            if (!lastBoxH || typeof ResizeObserver !== 'function') syncBoxHeight(false);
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
          if (isStopMode()) {
            const threadID = view.box.threadID;
            $('send').disabled = true;
            await act({ act: 'stop', key, id: threadID });
            sendable();
            return;
          }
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
          scrollToBottom();
          foot();
        };

        const MAX_IMAGE_BYTES = 10 * 1024 * 1024;
        const MAX_FILE_BYTES = 50 * 1024 * 1024;
        const VIDEO_EXTENSIONS = new Set(['mp4', 'mov', 'm4v', 'webm', 'mkv', 'avi', 'mpeg', 'mpg']);
        const CODE_EXTENSIONS = new Set([
          'swift', 'ts', 'tsx', 'js', 'jsx', 'py', 'rb', 'go', 'rs', 'c', 'h', 'cpp', 'cc',
          'java', 'kt', 'sh', 'zsh', 'bash', 'json', 'yaml', 'yml', 'toml', 'xml', 'html', 'css', 'sql',
        ]);
        const ARCHIVE_EXTENSIONS = new Set(['zip', 'tar', 'gz', 'tgz', '7z', 'rar']);
        const AUDIO_EXTENSIONS = new Set(['mp3', 'm4a', 'wav', 'aac', 'flac', 'ogg']);
        const SHEET_EXTENSIONS = new Set(['csv', 'tsv', 'xls', 'xlsx', 'numbers']);
        const DOC_EXTENSIONS = new Set(['pdf', 'txt', 'md', 'markdown', 'rtf', 'doc', 'docx', 'pages']);

        let attached = [];
        let uploading = false;

        function fileExtension(name) {
          const clean = (name || '').trim();
          const dot = clean.lastIndexOf('.');
          return dot > 0 && dot < clean.length - 1 ? clean.slice(dot + 1).toLowerCase() : '';
        }

        function fileKind(file) {
          const type = (file.type || '').toLowerCase();
          const ext = fileExtension(file.name);
          if (type.startsWith('image/')) return 'image';
          if (type.startsWith('video/') || VIDEO_EXTENSIONS.has(ext)) return 'video';
          if (type.startsWith('audio/') || AUDIO_EXTENSIONS.has(ext)) return 'audio';
          if (type === 'application/pdf' || ext === 'pdf') return 'pdf';
          if (CODE_EXTENSIONS.has(ext)) return 'code';
          if (ARCHIVE_EXTENSIONS.has(ext)) return 'archive';
          if (SHEET_EXTENSIONS.has(ext)) return 'sheet';
          if (DOC_EXTENSIONS.has(ext) || type.startsWith('text/')) return 'doc';
          return 'file';
        }

        function formatBytes(bytes) {
          if (!bytes || bytes <= 0) return '';
          if (bytes < 1024) return bytes + ' B';
          if (bytes < 1024 * 1024) return Math.round(bytes / 1024) + ' KB';
          return (bytes / (1024 * 1024)).toFixed(bytes >= 10 * 1024 * 1024 ? 0 : 1) + ' MB';
        }

        function attachmentMeta(file) {
          const ext = (file.ext || fileExtension(file.name)).toUpperCase();
          const size = formatBytes(file.size);
          if (ext && size) return ext + ' \u00b7 ' + size;
          return ext || size;
        }

        function playMark() {
          const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
          svg.setAttribute('viewBox', '0 0 24 24');
          svg.setAttribute('aria-hidden', 'true');
          svg.setAttribute('class', 'symbol');
          const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
          path.setAttribute('class', 'fill');
          path.setAttribute('d', 'M8 5.5v13l11-6.5z');
          svg.append(path);
          return svg;
        }

        function openAttach() {
          if (uploading || !(view && view.box && view.box.files)) return;
          const sheet = $('attachsheet');
          sheet.classList.remove('going');
          sheet.style.translate = '';
          sheet.style.transition = '';
          if (!sheet.open) sheet.showModal();
          $('attachmedia').focus();
        }

        $('attach').onclick = () => openAttach();
        // Outside the repo: iOS Safari drops the user gesture for file inputs unless click() runs synchronously inside the tap handler.
        for (const [row, input] of [['attachmedia', 'pickmedia'], ['attachcamera', 'pickcamera'], ['attachfiles', 'pickfiles']]) {
          $(row).onclick = () => {
            $(input).click();
            closeSheet($('attachsheet'));
          };
          $(input).onchange = () => {
            const files = [...$(input).files];
            $(input).value = '';
            attach(files);
          };
        }
        $('words').addEventListener('paste', (event) => {
          const files = [...(event.clipboardData ? event.clipboardData.files : [])];
          if (!files.length || !view || !view.box || !view.box.files) return;
          event.preventDefault();
          attach(files);
        });

        let boxesLeft = 0;
        async function attach(files) {
          if (!files.length || uploading) return;
          const left = boxesLeft;
          banner(attached.length + files.length > 10 ? words.tooMany : '');
          uploading = true;
          $('send').disabled = true;
          if ($('mic')) $('mic').disabled = true;
          try {
            for (const file of files.slice(0, 10 - attached.length)) {
              if (left !== boxesLeft) return;
              if (!file.size) { banner(words.emptyFile); continue; }
              const kind = fileKind(file);
              const isPicture = kind === 'image';
              const isVideo = kind === 'video';
              if (!isPicture && file.size > MAX_FILE_BYTES) { banner(words.fileTooBig); continue; }
              let name = file.name || (isPicture ? 'photo' : isVideo ? 'video' : 'file');
              const going = { name, kind, ext: fileExtension(name), size: file.size, picture: null, sent: 0 };
              attached.push(going);
              chips();
              let blob = file;
              if (isPicture) {
                try {
                  blob = await shrink(file);
                  name = (file.name || 'photo').replace(/\.[^.]*$/, '') + '.jpg';
                  going.name = name;
                  going.ext = 'jpg';
                  going.size = blob.size;
                  going.picture = await preview(blob);
                  chips();
                } catch (_) {
                  blob = file;
                }
                if (!attached.includes(going)) continue;
                if (blob.size > MAX_IMAGE_BYTES) { drop(going); banner(words.imageTooBig); continue; }
              } else if (isVideo) {
                videoPoster(file).then((poster) => {
                  if (!poster || !attached.includes(going)) return;
                  going.picture = poster;
                  chips();
                });
              }
              const holding = pass;
              const response = await upload(blob, name, going);
              if (!attached.includes(going)) continue;
              if (response.status === 401 && refused(holding)) return;
              if (!response.ok) {
                drop(going);
                banner(response.status === 413 ? (isPicture ? words.imageTooBig : words.fileTooBig) : words.unreachable);
                continue;
              }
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
            let cancelled = false;
            let request = null;
            going.cancel = () => {
              cancelled = true;
              if (request) request.abort();
            };
            const begin = (body) => {
              if (cancelled) return resolve({ status: 0, ok: false });
              request = new XMLHttpRequest();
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
              request.send(body);
            };
            if (blob && typeof blob.arrayBuffer === 'function') {
              blob.arrayBuffer().then(begin, () => begin(blob));
            } else {
              begin(blob);
            }
          });
        }

        function drop(file) {
          attached = attached.filter((other) => other !== file);
          chips();
        }

        function chips() {
          $('attached').replaceChildren(...attached.map((file) => {
            const chip = el('div', 'attachment' + (file.sent === undefined ? '' : ' going'));
            chip.dataset.kind = file.kind || 'file';
            if (file.kind === 'video' && file.picture) {
              const media = el('div', 'attachment-media');
              const picture = el('img');
              picture.src = file.picture;
              picture.alt = '';
              const play = el('div', 'attachment-play');
              play.setAttribute('aria-hidden', 'true');
              play.append(playMark());
              media.append(picture, play);
              chip.append(media);
            } else if (file.picture) {
              const picture = el('img');
              picture.src = file.picture;
              picture.alt = '';
              chip.append(picture);
            } else {
              const tile = el('div', 'attachment-tile' + (file.kind === 'video' ? ' video' : ''));
              tile.setAttribute('aria-hidden', 'true');
              tile.append(icon(file.kind || 'file'));
              chip.append(tile);
            }
            const info = el('div', 'attachment-info');
            info.append(el('span', 'name', file.name));
            if (file.sent !== undefined) {
              info.append(el('span', 'state', file.sent > 0 && file.sent < 1 ? Math.round(file.sent * 100) + '%' : words.sending));
            } else {
              const detail = attachmentMeta(file);
              if (detail) info.append(el('div', 'attachment-meta', detail));
            }
            chip.append(info);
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

        function isStopMode() {
          return Boolean(view && view.box && view.box.stoppable && !$('words').value.trim() && !attached.length && !uploading && !going.has(boxOf(key)));
        }

        function sendable() {
          const hasBox = Boolean(view && view.box);
          const ready = Boolean(hasBox && view.box.ready);
          const paused = hasBox && !ready;
          const stopping = isStopMode();
          if ($('box').classList) $('box').classList.toggle('paused', paused);
          $('words').disabled = paused;
          if ($('attach')) $('attach').disabled = !ready || uploading;
          const send = $('send');
          if (send.classList) send.classList.toggle('stopping', stopping);
          if (send.setAttribute) send.setAttribute('aria-label', stopping ? words.stop : words.send);
          send.disabled = stopping ? false : (!ready || uploading || going.has(boxOf(key)) || (!$('words').value.trim() && !attached.length));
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

        function videoPoster(file) {
          if (typeof URL === 'undefined' || typeof URL.createObjectURL !== 'function') return Promise.resolve(null);
          return new Promise((resolve) => {
            const url = URL.createObjectURL(file);
            const video = document.createElement('video');
            let settled = false;
            const finish = (data) => {
              if (settled) return;
              settled = true;
              clearTimeout(timer);
              video.onloadedmetadata = null;
              video.onloadeddata = null;
              video.onseeked = null;
              video.onerror = null;
              video.removeAttribute('src');
              try { video.load(); } catch (_) {}
              URL.revokeObjectURL(url);
              resolve(data);
            };
            const capture = () => {
              if (!video.videoWidth || !video.videoHeight) return finish(null);
              try {
                const scale = Math.min(1, 160 / Math.max(video.videoWidth, video.videoHeight));
                const canvas = document.createElement('canvas');
                canvas.width = Math.max(1, Math.round(video.videoWidth * scale));
                canvas.height = Math.max(1, Math.round(video.videoHeight * scale));
                canvas.getContext('2d').drawImage(video, 0, 0, canvas.width, canvas.height);
                finish(canvas.toDataURL('image/jpeg', 0.72));
              } catch (_) {
                finish(null);
              }
            };
            const timer = setTimeout(() => finish(null), 1200);
            video.muted = true;
            video.playsInline = true;
            video.preload = 'auto';
            video.onloadeddata = () => {
              if (video.duration > 0.2) {
                video.onseeked = capture;
                try { video.currentTime = Math.min(0.1, video.duration / 2); } catch (_) { capture(); }
              } else {
                capture();
              }
            };
            video.onerror = () => finish(null);
            video.src = url;
            try { video.load(); } catch (_) {}
          });
        }

        function unattach() {
          boxesLeft += 1;
          if ($('attachsheet') && $('attachsheet').open) closeSheet($('attachsheet'));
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
