enum PageVoice {
    static let style = """
        .tools-right { display: flex; align-items: center; gap: 8px; flex: none; }
        .tools-right .round::after { inset: -8px -4px; }
        #mic { color: var(--body); background: var(--control); }
        #mic:active { background: var(--control-hover); }
        #mic:disabled { opacity: .4; }
        #mic .symbol { width: 18px; height: 18px; }
        .composer.listening { border-color: var(--violet); box-shadow: 0 0 0 1px color-mix(in srgb, var(--violet) 35%, transparent); }
        .composer.transcribing { border-color: var(--field-edge); }
        #voicerow { display: flex; align-items: center; justify-content: space-between; gap: 10px; }
        #voicecancel { color: var(--secondary); background: var(--control); }
        #voicecancel:active { background: var(--control-hover); }
        #voicecancel .symbol { width: 16px; height: 16px; stroke-width: 2; }
        #voicedone { color: var(--white); background: var(--primary); }
        #voicedone:active { opacity: .8; }
        #voicedone:disabled { opacity: .4; }
        #voicedone .symbol { width: 16px; height: 16px; }
        #voicestatus { flex: 1; min-width: 0; display: flex; align-items: center; justify-content: center; gap: 8px; }
        @keyframes voice-breathe { 0%, 100% { opacity: .45; transform: scale(.86); } 50% { opacity: 1; transform: scale(1); } }
        #voicedot { width: 8px; height: 8px; border-radius: 50%; flex: none; background: var(--violet); animation: voice-breathe 1.6s ease-in-out infinite; }
        #voicebars { display: inline-flex; align-items: center; gap: 3px; height: 16px; }
        #voicebars i { display: block; width: 2.5px; height: 16px; border-radius: 2px; background: var(--lilac); transform: scaleY(.28); transform-origin: center; transition: transform 60ms linear; }
        #voicetime { font-size: calc(13em / 17); line-height: calc(18 / 13); font-weight: 500; font-variant-numeric: tabular-nums; color: var(--secondary); }
        @keyframes voice-wait { 0%, 100% { opacity: .55; } 50% { opacity: 1; } }
        #voicelabel { font-size: calc(14em / 17); line-height: calc(20 / 14); font-weight: 500; color: var(--lilac); animation: voice-wait 1.8s ease-in-out infinite; }
        """

    static let script = #"""
        const VOICE_MAX_SECONDS = 120;
        const VOICE_MAX_BYTES = 10 * 1024 * 1024;
        const VOICE_BAR_WEIGHTS = [0.55, 0.85, 1, 0.8, 0.5];
        let voiceState = 'idle';
        let voiceToken = 0;
        let voiceStream = null;
        let voiceRecorder = null;
        let voiceChunks = [];
        let voiceMime = '';
        let voiceAudio = null;
        let voiceAnalyser = null;
        let voiceData = null;
        let voiceFrame = null;
        let voiceTick = null;
        let voiceLimit = null;
        let voiceStartedAt = 0;
        let voiceBox = null;
        let voiceAbort = null;

        function voiceBusy() {
          return voiceState !== 'idle';
        }

        function pickVoiceMime() {
          if (typeof MediaRecorder === 'undefined') return '';
          if (typeof MediaRecorder.isTypeSupported !== 'function') return '';
          const types = ['audio/mp4', 'audio/webm;codecs=opus', 'audio/webm', 'audio/ogg;codecs=opus'];
          for (const type of types) {
            if (MediaRecorder.isTypeSupported(type)) return type;
          }
          return '';
        }

        function formatVoiceTime(ms) {
          const total = Math.max(0, Math.floor(ms / 1000));
          const minutes = Math.floor(total / 60);
          const seconds = total % 60;
          return minutes + ':' + (seconds < 10 ? '0' : '') + seconds;
        }

        function setVoiceBars(level) {
          const bars = $('voicebars') ? [...$('voicebars').children] : [];
          bars.forEach((bar, index) => {
            const weight = VOICE_BAR_WEIGHTS[index] || 0.6;
            const scale = Math.min(1, Math.max(0.22, 0.22 + level * 0.78 * weight));
            bar.style.transform = 'scaleY(' + scale.toFixed(2) + ')';
          });
        }

        function syncVoiceUI() {
          const composer = $('box') ? $('box').querySelector('.composer') : null;
          if (!composer) return;
          const active = voiceState !== 'idle' && voiceState !== 'starting' && voiceBox === boxOf(key);
          const listening = active && voiceState === 'listening';
          const transcribing = active && voiceState === 'transcribing';
          composer.classList.toggle('listening', listening);
          composer.classList.toggle('transcribing', transcribing);
          $('tools').hidden = active;
          $('voicerow').hidden = !active;
          $('voicedot').hidden = !listening;
          $('voicebars').hidden = !listening;
          $('voicetime').hidden = !listening;
          $('voicelabel').hidden = !transcribing;
          if (transcribing) $('voicelabel').textContent = words.voiceTranscribing;
          $('voicedone').disabled = !listening;
          sendable();
          syncBoxHeight(false);
        }

        function stopVoiceHardware() {
          if (voiceFrame != null && typeof cancelAnimationFrame === 'function') cancelAnimationFrame(voiceFrame);
          voiceFrame = null;
          if (voiceTick != null) clearInterval(voiceTick);
          voiceTick = null;
          if (voiceLimit != null) clearTimeout(voiceLimit);
          voiceLimit = null;
          if (voiceStream) {
            try { voiceStream.getTracks().forEach((track) => track.stop()); } catch (_) {}
            voiceStream = null;
          }
          if (voiceAudio) {
            try {
              const closed = voiceAudio.close();
              if (closed && typeof closed.catch === 'function') closed.catch(() => {});
            } catch (_) {}
            voiceAudio = null;
          }
          voiceAnalyser = null;
          voiceData = null;
        }

        function resetVoice() {
          stopVoiceHardware();
          voiceRecorder = null;
          voiceChunks = [];
          voiceBox = null;
          voiceAbort = null;
          voiceState = 'idle';
          setVoiceBars(0);
          syncVoiceUI();
        }

        function cancelRecording() {
          if (voiceState !== 'starting' && voiceState !== 'listening') return;
          cancelVoice();
        }

        function cancelVoice() {
          voiceToken += 1;
          if (voiceAbort) {
            try { voiceAbort.abort(); } catch (_) {}
            voiceAbort = null;
          }
          if (voiceRecorder) {
            voiceRecorder.ondataavailable = null;
            voiceRecorder.onstop = null;
            voiceRecorder.onerror = null;
            if (voiceRecorder.state !== 'inactive') {
              try { voiceRecorder.stop(); } catch (_) {}
            }
          }
          resetVoice();
        }

        function paintVoiceBars() {
          if (voiceState !== 'listening') return;
          if (voiceAnalyser && voiceData) {
            voiceAnalyser.getByteTimeDomainData(voiceData);
            let sum = 0;
            for (let i = 0; i < voiceData.length; i += 1) {
              const sample = (voiceData[i] - 128) / 128;
              sum += sample * sample;
            }
            const rms = Math.sqrt(sum / voiceData.length);
            const level = Math.min(1, rms * 4.5);
            setVoiceBars(level);
          }
          if (typeof requestAnimationFrame === 'function') {
            voiceFrame = requestAnimationFrame(paintVoiceBars);
          }
        }

        async function startVoice() {
          if (voiceState !== 'idle' || uploading || !(view && view.box && view.box.ready)) return;
          if (!navigator.mediaDevices || typeof navigator.mediaDevices.getUserMedia !== 'function' || typeof MediaRecorder === 'undefined') {
            banner(words.voiceUnsupported);
            return;
          }
          const token = ++voiceToken;
          voiceBox = boxOf(key);
          voiceState = 'starting';
          banner('');
          sendable();
          let media;
          try {
            media = await navigator.mediaDevices.getUserMedia({ audio: true });
          } catch (error) {
            if (token !== voiceToken) return;
            resetVoice();
            const name = error && error.name;
            if (name === 'NotAllowedError' || name === 'PermissionDeniedError') banner(words.voiceDenied);
            else if (name === 'NotFoundError' || name === 'DevicesNotFoundError') banner(words.voiceNoMic);
            else banner(words.voiceFailed);
            return;
          }
          if (token !== voiceToken) {
            try { media.getTracks().forEach((track) => track.stop()); } catch (_) {}
            return;
          }
          voiceStream = media;
          const chunks = [];
          voiceChunks = chunks;
          voiceMime = pickVoiceMime();
          let recorder;
          try {
            recorder = voiceMime ? new MediaRecorder(media, { mimeType: voiceMime }) : new MediaRecorder(media);
          } catch (_) {
            if (token !== voiceToken) return;
            resetVoice();
            banner(words.voiceUnsupported);
            return;
          }
          voiceRecorder = recorder;
          recorder.ondataavailable = (event) => {
            if (event.data && event.data.size > 0) chunks.push(event.data);
          };
          recorder.onerror = () => {
            if (token !== voiceToken) return;
            cancelVoice();
            banner(words.voiceFailed);
          };
          try {
            const Ctx = window.AudioContext || window.webkitAudioContext;
            if (Ctx && !still()) {
              voiceAudio = new Ctx();
              const source = voiceAudio.createMediaStreamSource(media);
              voiceAnalyser = voiceAudio.createAnalyser();
              voiceAnalyser.fftSize = 256;
              voiceData = new Uint8Array(voiceAnalyser.fftSize);
              source.connect(voiceAnalyser);
            }
          } catch (_) {
            voiceAudio = null;
            voiceAnalyser = null;
            voiceData = null;
          }
          try {
            recorder.start();
          } catch (_) {
            if (token !== voiceToken) return;
            cancelVoice();
            banner(words.voiceFailed);
            return;
          }
          voiceState = 'listening';
          voiceStartedAt = Date.now();
          $('voicetime').textContent = '0:00';
          setVoiceBars(still() ? 0.35 : 0.12);
          syncVoiceUI();
          voiceTick = setInterval(() => {
            if (voiceState !== 'listening') return;
            $('voicetime').textContent = formatVoiceTime(Date.now() - voiceStartedAt);
          }, 250);
          voiceLimit = setTimeout(() => {
            if (token === voiceToken && voiceState === 'listening') finishVoice();
          }, VOICE_MAX_SECONDS * 1000);
          if (!still() && voiceAnalyser && typeof requestAnimationFrame === 'function') {
            voiceFrame = requestAnimationFrame(paintVoiceBars);
          }
        }

        function appendSpoken(targetBox, spoken) {
          const current = boxOf(key) === targetBox ? $('words').value : (drafts()[targetBox] || '');
          const joiner = current && !/\s$/.test(current) ? ' ' : '';
          const next = current + joiner + spoken;
          keepDraft(targetBox, next);
          if (boxOf(key) === targetBox) {
            $('words').value = next;
            fit();
            sendable();
            syncBoxHeight(true);
            $('words').focus();
            $('words').selectionStart = $('words').selectionEnd = next.length;
          }
        }

        async function finishVoice() {
          if (voiceState !== 'listening') return;
          const token = voiceToken;
          const fromBox = voiceBox;
          const recorder = voiceRecorder;
          voiceState = 'transcribing';
          syncVoiceUI();
          if (recorder && recorder.state !== 'inactive') {
            await new Promise((resolve) => {
              let settled = false;
              const done = () => {
                if (settled) return;
                settled = true;
                clearTimeout(guard);
                resolve();
              };
              const guard = setTimeout(done, 2000);
              recorder.onstop = done;
              try { recorder.stop(); } catch (_) { done(); }
            });
          }
          if (token !== voiceToken) return;
          stopVoiceHardware();
          voiceRecorder = null;
          const type = voiceMime || (recorder && recorder.mimeType) || 'audio/mp4';
          const blob = new Blob(voiceChunks, { type });
          voiceChunks = [];
          if (!blob.size) {
            resetVoice();
            banner(words.voiceNothing);
            return;
          }
          if (blob.size > VOICE_MAX_BYTES) {
            resetVoice();
            banner(words.voiceTooBig);
            return;
          }
          await sendVoice(blob, fromBox, token);
        }

        async function sendVoice(blob, fromBox, token) {
          const holding = pass;
          const abort = typeof AbortController === 'function' ? new AbortController() : null;
          voiceAbort = abort;
          let response = null;
          try {
            const payload = typeof blob.arrayBuffer === 'function' ? await blob.arrayBuffer() : blob;
            if (token !== voiceToken) return;
            response = await fetch('/voice', {
              method: 'POST',
              cache: 'no-store',
              headers: headers({ 'Content-Type': blob.type || 'audio/mp4', 'X-Shades': '1' }),
              body: payload,
              signal: abort ? abort.signal : undefined,
            });
          } catch (_) {
            response = null;
          }
          if (token !== voiceToken) return;
          voiceAbort = null;
          if (!response) {
            resetVoice();
            banner(words.unreachable);
            return;
          }
          if (response.status === 401) {
            resetVoice();
            refused(holding);
            return;
          }
          if (response.status === 413) {
            resetVoice();
            banner(words.voiceTooBig);
            return;
          }
          let data = {};
          try { data = await response.json(); } catch (_) {}
          if (token !== voiceToken) return;
          if (!response.ok) {
            resetVoice();
            if (response.status === 503 && data.error === 'not_ready') banner(words.voiceNotReady);
            else if (response.status === 503) banner(words.voiceUnavailable);
            else if (response.status === 504) banner(words.voiceTimedOut);
            else banner(words.voiceFailed);
            return;
          }
          const spoken = (data.text || '').trim();
          resetVoice();
          if (!spoken) {
            banner(words.voiceNothing);
            return;
          }
          banner('');
          appendSpoken(fromBox, spoken);
        }

        $('mic').onclick = () => { startVoice(); };
        $('voicecancel').onclick = () => { cancelVoice(); };
        $('voicedone').onclick = () => { finishVoice(); };
        window.addEventListener('keydown', (event) => {
          if (event.key === 'Escape' && voiceState === 'listening' && !document.querySelector('dialog[open]')) {
            event.preventDefault();
            cancelVoice();
          }
        });
        """#
}
