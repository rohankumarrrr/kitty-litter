enum PageFilePreview {
    static let style = """
        .picture-btn { display: block; padding: 0; border-radius: var(--corner-tight); overflow: hidden; min-width: 0; min-height: 0; }
        .pictures.several .picture-btn { width: 31%; max-width: 120px; height: 96px; }
        .pictures.several .picture-btn .picture { width: 100%; max-width: none; height: 100%; object-fit: cover; }
        .file-btn { text-align: left; min-height: 44px; cursor: pointer; }
        .file-btn:active { background: var(--control); }
        .file-btn-meta { color: var(--secondary); font-size: calc(12em / 17); margin-left: auto; flex: none; }
        .sent-file:active { background: var(--control); }
        #filesheet[open] { height: calc(100dvh - env(safe-area-inset-top, 0px) - 12px); }
        .file-head { flex: none; display: flex; align-items: flex-start; gap: 10px;
          padding: 2px calc(env(safe-area-inset-right, 0px) + 16px) 10px calc(env(safe-area-inset-left, 0px) + 16px);
          border-bottom: 1px solid var(--border); }
        .file-titles { min-width: 0; flex: 1; display: flex; flex-direction: column; gap: 2px; padding-top: 6px; }
        #filetitle { margin: 0; color: var(--white); font-size: calc(16em / 17); line-height: calc(22 / 16); font-weight: 600;
          overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
        #filemeta { margin: 0; color: var(--secondary); font-size: calc(12em / 17); line-height: calc(16 / 12);
          overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
        #fileclose { flex: none; min-width: 44px; min-height: 44px; display: inline-grid; place-items: center;
          border-radius: var(--corner-pill); color: var(--secondary); }
        #fileclose:active { background: var(--control); color: var(--white); }
        .file-bar { flex: none; display: flex; align-items: center; gap: 8px; flex-wrap: wrap;
          padding: 8px calc(env(safe-area-inset-right, 0px) + 16px) 8px calc(env(safe-area-inset-left, 0px) + 16px);
          border-bottom: 1px solid var(--border); }
        #filemodes { display: inline-flex; align-items: center; gap: 2px; padding: 3px; border-radius: var(--corner-tight);
          background: var(--control); margin-right: auto; }
        #filemodes button { min-width: 44px; min-height: 44px; padding: 0 12px; border-radius: 6px; color: var(--secondary);
          font-size: calc(13em / 17); font-weight: 500; }
        #filemodes button.on { background: var(--control-hover); color: var(--white); }
        .file-act { min-height: 44px; padding: 0 14px; border-radius: var(--corner-tight); font-size: calc(14em / 17); font-weight: 500;
          background: var(--control); color: var(--body); box-shadow: inset 0 0 0 1px var(--field-edge); }
        .file-act:active { background: var(--control-hover); }
        .file-act.primary { background: var(--primary); color: var(--white); box-shadow: none; }
        .file-act.primary:active { background: var(--primary-pressed); }
        .file-act:disabled { opacity: .6; }
        #filenotice { flex: none; margin: 0; padding: 8px calc(env(safe-area-inset-right, 0px) + 16px) 8px calc(env(safe-area-inset-left, 0px) + 16px);
          background: var(--warning-surface); color: var(--warning); font-size: calc(12em / 17); border-bottom: 1px solid var(--border); }
        #filebody { flex: 1; min-height: 0; overflow: auto; -webkit-overflow-scrolling: touch; background: var(--page);
          padding: 16px calc(env(safe-area-inset-right, 0px) + 16px) 24px calc(env(safe-area-inset-left, 0px) + 16px); }
        .file-state { display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 12px;
          min-height: 200px; text-align: center; color: var(--secondary); font-size: calc(15em / 17); }
        .file-state-title { color: var(--white); font-size: calc(17em / 17); font-weight: 600; overflow-wrap: anywhere; }
        .file-pre { margin: 0; font: calc(13em / 17)/1.55 ui-monospace, Menlo, monospace; color: var(--body);
          white-space: pre; overflow-x: auto; user-select: text; -webkit-user-select: text; }
        .file-pre.wrap { white-space: pre-wrap; overflow-wrap: anywhere; }
        .jk { color: var(--lilac); }
        .js { color: var(--good); }
        .jn { color: var(--warning); }
        .jb { color: var(--error-text); }
        .jp { color: var(--secondary); }
        .file-table-wrap { overflow-x: auto; border: 1px solid var(--border); border-radius: var(--corner-tight); }
        .file-table { border-collapse: collapse; width: 100%; font: calc(13em / 17)/1.4 ui-monospace, Menlo, monospace; }
        .file-table th, .file-table td { border: 1px solid var(--border); padding: 8px 10px; text-align: left; vertical-align: top;
          white-space: pre-wrap; max-width: 280px; overflow-wrap: anywhere; user-select: text; -webkit-user-select: text; }
        .file-table th { background: var(--raised); color: var(--white); font-weight: 600; position: sticky; top: 0; }
        .file-table tr:nth-child(even) td { background: var(--raised); }
        .file-md { user-select: text; -webkit-user-select: text; }
        .file-img-wrap { display: flex; justify-content: center; align-items: flex-start; min-height: 100%; }
        .file-img { max-width: 100%; height: auto; border-radius: var(--corner-tight); display: block; }
        .file-pdf-list { display: flex; flex-direction: column; gap: 14px; align-items: center; }
        .file-pdf-item { width: 100%; display: flex; flex-direction: column; align-items: center; gap: 6px; }
        .file-pdf-page { width: 100%; max-width: 640px; height: auto; border-radius: var(--corner-tight);
          box-shadow: 0 0 0 1px var(--border); display: block; }
        .file-pdf-label { color: var(--secondary); font-size: calc(12em / 17); }
        .file-more-pages { margin-top: 4px; }
        """

    static let script = #"""
        let activeFilePreview = null;
        let activePreviewData = null;
        let previewMode = 'formatted';
        let previewWrap = false;
        let previewSeq = 0;

        function formatFileBytes(bytes) {
          if (!bytes || bytes <= 0) return '';
          if (bytes < 1024) return bytes + ' B';
          if (bytes < 1024 * 1024) return (bytes / 1024).toFixed(1).replace(/\.0$/, '') + ' KB';
          return (bytes / (1024 * 1024)).toFixed(1).replace(/\.0$/, '') + ' MB';
        }

        function openFileSheet() {
          const sheet = $('filesheet');
          cancelSheetClose(sheet);
          if (!sheet.open) sheet.showModal();
        }

        function setPreviewHeader(name, meta) {
          $('filetitle').textContent = name || '';
          $('filemeta').textContent = meta || '';
        }

        function setPreviewNotice(text) {
          const notice = $('filenotice');
          notice.textContent = text || '';
          notice.hidden = !text;
        }

        function previewWorkspaceFile(file) {
          activeFilePreview = { source: 'workspace', thread: file.thread, path: file.path, name: file.name, mime: file.mime, folder: file.folder };
          activePreviewData = null;
          previewMode = 'formatted';
          previewWrap = false;
          setPreviewHeader(file.name, [file.kind, file.folder].filter(Boolean).join(' \u00b7 '));
          setPreviewNotice('');
          $('filemodes').hidden = true;
          $('filecopy').hidden = true;
          $('fileshare').hidden = false;
          $('fileshare').disabled = false;
          $('fileshare').textContent = words.shareSave;
          showPreviewLoading();
          openFileSheet();
          loadFilePreview(0, false);
        }

        function previewAttachmentFile(file) {
          activeFilePreview = { source: 'attachment', thread: file.thread, id: file.id, name: file.name, mime: file.mime, size: file.size };
          activePreviewData = null;
          previewMode = 'formatted';
          previewWrap = false;
          setPreviewHeader(file.name, [formatFileBytes(file.size)].filter(Boolean).join(' \u00b7 '));
          setPreviewNotice('');
          $('filemodes').hidden = true;
          $('filecopy').hidden = true;
          $('fileshare').hidden = !(file.thread && file.id);
          $('fileshare').disabled = false;
          $('fileshare').textContent = words.shareSave;
          showPreviewLoading();
          openFileSheet();
          loadFilePreview(0, false);
        }

        function previewImageFile(file) {
          activeFilePreview = file.thread && file.id
            ? { source: 'attachment', thread: file.thread, id: file.id, name: file.name, mime: file.mime || 'image/jpeg', size: file.size }
            : { source: 'inline', name: file.name, mime: file.mime || 'image/jpeg', picture: file.picture };
          activePreviewData = { name: file.name, kind: 'image', label: 'Image', mime: file.mime || 'image/jpeg', size: file.size || 0, image: file.picture };
          previewMode = 'formatted';
          setPreviewHeader(file.name, ['Image', formatFileBytes(file.size)].filter(Boolean).join(' \u00b7 '));
          setPreviewNotice('');
          $('filemodes').hidden = true;
          $('filecopy').hidden = true;
          $('fileshare').hidden = !(file.thread && file.id);
          $('fileshare').disabled = false;
          $('fileshare').textContent = words.shareSave;
          renderFilePreview(activePreviewData);
          openFileSheet();
          if (file.thread && file.id) loadFilePreview(0, false, true);
        }

        function previewRemoteFile(thread, url) {
          let name = 'file';
          let host = '';
          try {
            const parsed = new URL(url);
            host = parsed.host || '';
            const last = parsed.pathname.split('/').pop();
            if (last) name = decodeURIComponent(last);
          } catch (error) {}
          activeFilePreview = { source: 'remote', thread, url, name, folder: host };
          activePreviewData = null;
          previewMode = 'formatted';
          previewWrap = false;
          setPreviewHeader(name, host);
          setPreviewNotice('');
          $('filemodes').hidden = true;
          $('filecopy').hidden = true;
          $('fileshare').hidden = true;
          showPreviewLoading();
          openFileSheet();
          loadFilePreview(0, false);
        }

        function clearFilePreview() {
          previewSeq += 1;
          activeFilePreview = null;
          activePreviewData = null;
          previewMode = 'formatted';
          previewWrap = false;
          setPreviewHeader('', '');
          setPreviewNotice('');
          $('filemodes').hidden = true;
          $('filemodes').replaceChildren();
          $('filecopy').hidden = true;
          $('fileshare').hidden = true;
          $('filebody').replaceChildren();
        }

        function showPreviewLoading() {
          const state = el('div', 'file-state', words.previewLoading);
          $('filebody').replaceChildren(state);
        }

        function showPreviewError() {
          const state = el('div', 'file-state');
          state.append(el('div', null, words.couldntOpenFile));
          const retry = button(words.retry, () => { showPreviewLoading(); loadFilePreview(0, false); }, 'file-act');
          state.append(retry);
          $('filebody').replaceChildren(state);
        }

        function previewFailed(appendPages, silent) {
          const more = appendPages ? $('filebody').querySelector('.file-more-pages') : null;
          if (more) {
            more.disabled = false;
            setPreviewNotice(words.couldntLoadPages);
          } else if (!silent) {
            showPreviewError();
          }
        }

        async function loadFilePreview(page, appendPages, silent) {
          if (!activeFilePreview || activeFilePreview.source === 'inline') return;
          const seq = ++previewSeq;
          const holding = pass;
          const payload = activeFilePreview.source === 'workspace'
            ? { source: 'workspace', thread: activeFilePreview.thread, path: activeFilePreview.path, page }
            : activeFilePreview.source === 'remote'
              ? { source: 'remote', thread: activeFilePreview.thread, url: activeFilePreview.url, page }
              : { source: 'attachment', thread: activeFilePreview.thread, id: activeFilePreview.id, page };
          const response = await request('/file-preview', payload);
          if (seq !== previewSeq || !pass || pass !== holding) return;
          if (response && response.status === 401) { refused(holding); return; }
          if (!response || !response.ok) return previewFailed(appendPages, silent);
          let data;
          try { data = await response.json(); } catch (error) { return previewFailed(appendPages, silent); }
          if (seq !== previewSeq || !pass || pass !== holding) return;
          if (appendPages && activePreviewData && activePreviewData.pages && data.pages) {
            const shown = activePreviewData.pages.length;
            activePreviewData.pages = activePreviewData.pages.concat(data.pages);
            activePreviewData.pageCount = data.pageCount;
            setPreviewNotice('');
            addPDFPages($('filebody').querySelector('.file-pdf-list'), activePreviewData, shown);
            return;
          }
          activePreviewData = data;
          const meta = [data.label, formatFileBytes(data.size), data.folder || activeFilePreview.folder].filter(Boolean).join(' \u00b7 ');
          setPreviewHeader(data.name || activeFilePreview.name, meta);
          renderFilePreview(data);
        }

        function parseDelimitedText(text, delimiter) {
          const parsed = [];
          let row = [];
          let field = '';
          let inQuotes = false;
          let i = text.charCodeAt(0) === 0xFEFF ? 1 : 0;
          const maxRows = 1000;
          const maxCols = 100;
          let truncated = false;
          let stopped = false;
          function pushField() {
            if (row.length < maxCols) row.push(field); else truncated = true;
            field = '';
          }
          function pushRow() {
            pushField();
            if (parsed.length <= maxRows) parsed.push(row); else truncated = stopped = true;
            row = [];
          }
          while (i < text.length) {
            const ch = text[i];
            if (inQuotes) {
              if (ch === '"') {
                if (text[i + 1] === '"') { field += '"'; i += 2; continue; }
                inQuotes = false;
              } else {
                field += ch;
              }
              i += 1;
              continue;
            }
            if (ch === '"' && !field.length) {
              inQuotes = true;
              i += 1;
            } else if (ch === delimiter) {
              pushField();
              i += 1;
            } else if (ch === '\r' || ch === '\n') {
              if (ch === '\r' && text[i + 1] === '\n') i += 2; else i += 1;
              pushRow();
              if (stopped) break;
            } else {
              field += ch;
              i += 1;
            }
          }
          if (!stopped && (field.length || row.length)) pushRow();
          while (parsed.length && parsed[parsed.length - 1].length === 1 && !parsed[parsed.length - 1][0]) parsed.pop();
          return { headers: parsed[0] || [], rows: parsed.slice(1), truncated };
        }

        function appendHighlightedJSON(pre, text) {
          let i = 0;
          while (i < text.length) {
            const ch = text[i];
            if (ch === '"') {
              let end = i + 1;
              let escaped = false;
              while (end < text.length) {
                const c = text[end];
                if (escaped) escaped = false;
                else if (c === '\\') escaped = true;
                else if (c === '"') { end += 1; break; }
                end += 1;
              }
              let look = end;
              while (look < text.length && (text[look] === ' ' || text[look] === '\t')) look += 1;
              const cls = text[look] === ':' ? 'jk' : 'js';
              pre.append(el('span', cls, text.slice(i, end)));
              i = end;
            } else if (ch === '-' || (ch >= '0' && ch <= '9')) {
              let end = i + 1;
              while (end < text.length && /[0-9.eE+-]/.test(text[end])) end += 1;
              pre.append(el('span', 'jn', text.slice(i, end)));
              i = end;
            } else if (/[a-zA-Z]/.test(ch)) {
              let end = i + 1;
              while (end < text.length && /[a-zA-Z]/.test(text[end])) end += 1;
              const word = text.slice(i, end);
              const cls = (word === 'true' || word === 'false' || word === 'null') ? 'jb' : 'jp';
              pre.append(el('span', cls, word));
              i = end;
            } else {
              let end = i + 1;
              while (end < text.length && !/["\-0-9a-zA-Z]/.test(text[end])) end += 1;
              pre.append(el('span', 'jp', text.slice(i, end)));
              i = end;
            }
          }
        }

        function previewCopyString(data) {
          if (!data || data.text == null) return null;
          if (data.kind === 'json' && previewMode === 'formatted') {
            try { return JSON.stringify(JSON.parse(data.text), null, 2); } catch (error) { return data.text; }
          }
          return data.text;
        }

        function setModePills(options) {
          const bar = $('filemodes');
          if (!options || !options.length) { bar.hidden = true; bar.replaceChildren(); return; }
          bar.hidden = false;
          bar.replaceChildren(...options.map((opt) => {
            const pill = button(opt.label, opt.onPress, opt.on ? 'on' : null);
            pill.setAttribute('aria-pressed', String(!!opt.on));
            return pill;
          }));
        }

        function addPDFPages(list, data, shown) {
          const total = data.pageCount || data.pages.length;
          const more = list.querySelector('.file-more-pages');
          data.pages.slice(shown).forEach((src, index) => {
            const label = words.pageOf(shown + index + 1, total);
            const item = el('div', 'file-pdf-item');
            const img = el('img', 'file-pdf-page');
            img.src = src;
            img.alt = label;
            item.append(img, el('div', 'file-pdf-label', label));
            list.insertBefore(item, more);
          });
          if (data.pages.length >= total) {
            if (more) more.remove();
          } else if (more) {
            more.disabled = false;
          } else {
            list.append(button(words.loadMorePages, (event) => {
              event.currentTarget.disabled = true;
              loadFilePreview(data.pages.length, true);
            }, 'file-act file-more-pages'));
          }
        }

        function renderFilePreview(data) {
          const body = $('filebody');
          body.scrollTop = 0;
          setPreviewNotice(data.truncated ? words.previewTruncated : '');
          const copyable = previewCopyString(data);
          $('filecopy').hidden = copyable == null;

          if (data.kind === 'markdown' && data.text != null) {
            setModePills([
              { label: words.rendered, on: previewMode === 'formatted', onPress: () => { previewMode = 'formatted'; renderFilePreview(data); } },
              { label: words.raw, on: previewMode === 'raw', onPress: () => { previewMode = 'raw'; renderFilePreview(data); } },
            ]);
            if (previewMode === 'formatted' && data.markup) {
              const wrap = el('div', 'bubble file-md');
              fillMarkup(wrap, data.markup);
              body.replaceChildren(wrap);
            } else {
              body.replaceChildren(el('pre', 'file-pre wrap', data.text));
            }
            return;
          }

          if (data.kind === 'json' && data.text != null) {
            let pretty = null;
            try { pretty = JSON.stringify(JSON.parse(data.text), null, 2); } catch (error) { pretty = null; }
            if (pretty != null) {
              setModePills([
                { label: words.pretty, on: previewMode === 'formatted', onPress: () => { previewMode = 'formatted'; renderFilePreview(data); } },
                { label: words.raw, on: previewMode === 'raw', onPress: () => { previewMode = 'raw'; renderFilePreview(data); } },
              ]);
            } else {
              setModePills([]);
              if (!data.truncated) setPreviewNotice(words.invalidJSON);
            }
            const pre = el('pre', 'file-pre');
            if (pretty != null && previewMode === 'formatted') {
              appendHighlightedJSON(pre, pretty);
            } else {
              pre.textContent = data.text;
            }
            body.replaceChildren(pre);
            return;
          }

          if ((data.kind === 'csv' || data.kind === 'tsv') && data.text != null) {
            setModePills([
              { label: words.table, on: previewMode === 'formatted', onPress: () => { previewMode = 'formatted'; renderFilePreview(data); } },
              { label: words.raw, on: previewMode === 'raw', onPress: () => { previewMode = 'raw'; renderFilePreview(data); } },
            ]);
            if (previewMode === 'formatted') {
              const parsed = parseDelimitedText(data.text, data.kind === 'tsv' ? '\t' : ',');
              if (parsed.truncated) setPreviewNotice(words.previewTruncated);
              const wrap = el('div', 'file-table-wrap');
              const grid = el('table', 'file-table');
              if (parsed.headers.length) {
                const thead = el('thead');
                const tr = el('tr');
                parsed.headers.forEach((cell) => tr.append(el('th', null, cell)));
                thead.append(tr);
                grid.append(thead);
              }
              const tbody = el('tbody');
              parsed.rows.forEach((r) => {
                const tr = el('tr');
                const colCount = Math.min(Math.max(parsed.headers.length, r.length), 100);
                for (let c = 0; c < colCount; c++) {
                  tr.append(el('td', null, r[c] != null ? r[c] : ''));
                }
                tbody.append(tr);
              });
              grid.append(tbody);
              wrap.append(grid);
              body.replaceChildren(wrap);
            } else {
              body.replaceChildren(el('pre', 'file-pre', data.text));
            }
            return;
          }

          if ((data.kind === 'code' || data.kind === 'text') && data.text != null) {
            setModePills([
              { label: words.wrap, on: previewWrap, onPress: () => { previewWrap = !previewWrap; renderFilePreview(data); } },
            ]);
            body.replaceChildren(el('pre', 'file-pre' + (previewWrap ? ' wrap' : ''), data.text));
            return;
          }

          if (data.kind === 'pdf' && data.pages && data.pages.length) {
            setModePills([]);
            const list = el('div', 'file-pdf-list');
            addPDFPages(list, data, 0);
            body.replaceChildren(list);
            return;
          }

          if (data.kind === 'image' && data.image) {
            setModePills([]);
            const wrap = el('div', 'file-img-wrap');
            const img = el('img', 'file-img');
            img.src = data.image;
            img.alt = data.name || '';
            wrap.append(img);
            body.replaceChildren(wrap);
            return;
          }

          setModePills([]);
          const box = el('div', 'file-state');
          box.append(el('div', 'file-state-title', data.name || (activeFilePreview && activeFilePreview.name) || ''));
          box.append(el('div', null, words.previewUnsupported));
          if (activeFilePreview && activeFilePreview.source !== 'inline' && activeFilePreview.source !== 'remote') {
            box.append(button(words.shareSave, () => sharePreviewFile(), 'file-act primary'));
          }
          body.replaceChildren(box);
        }

        async function copyPreviewText() {
          const text = previewCopyString(activePreviewData);
          if (text == null) return;
          const btn = $('filecopy');
          try { await navigator.clipboard.writeText(text); } catch (error) { return; }
          btn.textContent = words.copied;
          setTimeout(() => { btn.textContent = words.copy; }, 1200);
        }

        async function sharePreviewFile() {
          if (!activeFilePreview || activeFilePreview.source === 'inline' || activeFilePreview.source === 'remote') return;
          const btn = $('fileshare');
          if (btn.disabled) return;
          const holding = pass;
          const target = activeFilePreview;
          const isShown = () => target === activeFilePreview && $('filesheet').open && !$('filesheet').classList.contains('going') && pass && pass === holding;
          const name = (activePreviewData && activePreviewData.name) || target.name;
          const serverMime = activePreviewData && activePreviewData.mime;
          const previous = btn.textContent;
          btn.disabled = true;
          btn.textContent = words.openingFile;
          try {
            const endpoint = target.source === 'workspace' ? '/workspace-file' : '/attachment';
            const body = target.source === 'workspace'
              ? { thread: target.thread, path: target.path }
              : { thread: target.thread, id: target.id };
            const response = await request(endpoint, body);
            if (response && response.status === 401) { refused(holding); return; }
            if (!isShown()) return;
            if (!response || !response.ok) { banner(words.couldntOpenFile); return; }
            const blob = await response.blob();
            if (!isShown()) return;
            const type = blob.type || serverMime || 'application/octet-stream';
            await shareBlob(blob, name, type);
          } catch (error) {
            if (isShown()) banner(words.couldntOpenFile);
          } finally {
            if (target === activeFilePreview) {
              btn.disabled = false;
              btn.textContent = previous;
            }
          }
        }

        $('filesheet')._onClose = () => {
          previewSeq += 1;
          activeFilePreview = null;
        };
        $('fileclose').onclick = () => closeSheet($('filesheet'));
        $('filecopy').onclick = () => copyPreviewText();
        $('fileshare').onclick = () => sharePreviewFile();
        """#
}
