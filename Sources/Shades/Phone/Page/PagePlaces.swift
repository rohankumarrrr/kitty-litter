enum PagePlaces {
    static let style = """
        ::view-transition, ::view-transition-group(*), ::view-transition-image-pair(*), ::view-transition-old(*), ::view-transition-new(*) { pointer-events: none; }
        @keyframes in-from-right { from { transform: translateX(100%); } to { transform: none; } }
        @keyframes out-to-right { from { transform: none; } to { transform: translateX(100%); } }
        @keyframes out-to-left { from { transform: none; } to { transform: translateX(-25%); } }
        @keyframes in-from-left { from { transform: translateX(-25%); } to { transform: none; } }
        html[data-turn="push"]::view-transition-new(root) { z-index: 2; animation: in-from-right var(--time-page) var(--ease-page) both; }
        html[data-turn="push"]::view-transition-old(root) { animation: out-to-left var(--time-page) var(--ease-page) both; }
        html[data-turn="pop"]::view-transition-old(root) { z-index: 2; animation: out-to-right var(--time-page) var(--ease-page) both; }
        html[data-turn="pop"]::view-transition-new(root) { animation: in-from-left var(--time-page) var(--ease-page) both; }
        html[data-turn="tab"]::view-transition-old(root), html[data-turn="tab"]::view-transition-new(root),
        html[data-turn="cut"]::view-transition-old(root), html[data-turn="cut"]::view-transition-new(root) { animation: none; }
        """

    static let script = #"""
        let turnToken = 0;
        let turnPending = false;
        let turnNext = null;
        let activeTurn = null;
        let turnGuard = null;
        function cancelTurn() {
          turnToken += 1;
          turnPending = false;
          turnNext = null;
          clearTimeout(turnGuard);
          turnGuard = null;
          const prev = activeTurn;
          activeTurn = null;
          if (prev && prev.skipTransition) {
            try { prev.skipTransition(); } catch (_) {}
          }
          delete document.documentElement.dataset.turn;
          return turnToken;
        }
        function slide(how, draw) {
          const mine = cancelTurn();
          if (how === 'cut' || how === 'tab' || still() || !document.startViewTransition) {
            return draw();
          }
          turnPending = true;
          document.documentElement.dataset.turn = how;
          const finish = () => {
            if (turnToken !== mine) return;
            clearTimeout(turnGuard);
            turnGuard = null;
            activeTurn = null;
            delete document.documentElement.dataset.turn;
          };
          const apply = () => {
            if (!turnPending || turnToken !== mine) return;
            turnPending = false;
            draw();
            if (turnNext) {
              const fresh = turnNext;
              turnNext = null;
              show(fresh);
            }
          };
          let turn;
          try {
            turn = document.startViewTransition(apply);
          } catch (_) {
            apply();
            finish();
            return;
          }
          activeTurn = turn;
          turnGuard = setTimeout(() => {
            if (turnToken !== mine) return;
            apply();
            if (turn.skipTransition) {
              try { turn.skipTransition(); } catch (_) {}
            }
            finish();
          }, 600);
          if (turn.updateCallbackDone) turn.updateCallbackDone.catch(() => { apply(); });
          turn.finished.catch(() => {}).finally(finish);
        }

        function updateTabs(activeKey, placeList) {
          const shown = isTab(activeKey) && $('search').hidden && $('pair').hidden;
          $('tabs').hidden = !shown;
          for (const button of $('tabs').querySelectorAll('button[data-tab]')) {
            const on = button.dataset.tab === activeKey;
            button.classList.toggle('active', on);
            if (on) button.setAttribute('aria-current', 'page');
            else button.removeAttribute('aria-current');
          }
          const activity = (placeList || lastPlaces).find((place) => place.key === 'activity');
          const count = (activity && activity.count) || 0;
          $('tabbadge').hidden = !count;
          $('tabbadge').textContent = count > 99 ? '99+' : count ? String(count) : '';
          const activityTab = $('tabs').querySelector('button[data-tab="activity"]');
          if (activityTab) activityTab.setAttribute('aria-label', count ? 'Activity, ' + words.waiting(count) : 'Activity');
        }

        function blank(next, from, stillTyping) {
          closeSwiped();
          const place = lastPlaces.find((item) => item.key === next);
          const parent = lastPlaces.find((item) => item.key === from);
          const mode = pageMode(next);
          renderHeader({
            key: next,
            title: (place && place.title) || words.tabTitles[next] || '',
            subtitle: '',
            cat: place ? place.cat : null,
            back: isTab(next) ? null : from || 'home',
            backTitle: (parent && parent.title) || (from && words.tabTitles[from]) || '',
            link: null,
            backlog: null,
            routines: null,
            t3: null,
            unread: null,
            places: lastPlaces,
          });
          $('box').hidden = !stillTyping;
          $('notify').hidden = next !== 'activity' || !$('notifytext').textContent;
          $('rows').className = mode === 'chat' ? 'chat' : isTab(next) ? 'list with-tabs' : 'list';
          $('rows').replaceChildren();
          renderUsage(null);
          updateTabs(next);
          away(false);
          fill();
          scrollToY(0);
        }

        function keepView(placeKey, entry) {
          kept.delete(placeKey);
          kept.set(placeKey, entry);
          if (kept.size > 16) kept.delete(kept.keys().next().value);
        }

        function go(next, how = 'push', stillTyping = false) {
          if (how === true) how = 'push';
          if (how === false) how = 'cut';
          if (!next || next === key) return;
          if (voiceBox !== boxOf(next)) cancelRecording();
          closeSwiped();
          const fromY = $('search').hidden ? scrollYPos() : searchY;
          if (!$('search').hidden) searching(false);
          if (view && view.key === key) keepView(key, { view, y: fromY, drawn, dividers, you: view.you });
          const from = key;
          key = next;
          banner('');
          keptUnread = null;
          jumped = false;
          away(false);
          if (how === 'push') history.pushState({ key, from }, '', address(key));
          else if (how === 'tab') history.replaceState({ key, from: null }, '', address(key));
          const had = kept.get(key);
          const jumpingToHit = Boolean(landing && landing.key === key);
          slide(how, () => {
            view = null;
            if (had) {
              show(had.view, true);
              if (!jumpingToHit) scrollToY(had.y);
            } else {
              blank(key, from, stillTyping);
            }
          });
          listen();
        }

        function back() {
          const up = view && view.back;
          if (!up) return;
          if (history.state && history.state.from === up) return history.back();
          go(up, 'pop');
          history.replaceState({ key: up, from: null }, '', address(up));
        }

        window.addEventListener('popstate', (event) => {
          go((event.state && event.state.key) || 'home', event.hasUAVisualTransition ? 'cut' : 'pop');
        });

        let held = null;
        function selecting() {
          const selection = document.getSelection();
          return Boolean(selection && !selection.isCollapsed && $('rows').contains(selection.anchorNode));
        }
        document.addEventListener('selectionchange', () => {
          if (selecting()) { atFoot = false; return; }
          if (!held) return;
          const next = held;
          held = null;
          show(next);
        });

        function lowestInSight() {
          const area = scroller().getBoundingClientRect();
          const topBound = area.height ? area.top : 0;
          const bottomBound = area.height ? area.bottom : window.innerHeight;
          const seen = [...$('rows').children].filter((child) => {
            const box = child.getBoundingClientRect();
            return child.dataset.id && box.bottom > topBound && box.top < bottomBound;
          }).pop();
          return seen ? { id: seen.dataset.id, top: seen.getBoundingClientRect().top } : null;
        }

        function sameValue(a, b) {
          if (a === b) return true;
          if (a === null || b === null || typeof a !== 'object' || typeof b !== 'object') return false;
          if (Array.isArray(a)) {
            if (!Array.isArray(b) || a.length !== b.length) return false;
            for (let i = 0; i < a.length; i++) {
              const av = a[i] === undefined ? null : a[i];
              const bv = b[i] === undefined ? null : b[i];
              if (!sameValue(av, bv)) return false;
            }
            return true;
          }
          if (Array.isArray(b)) return false;
          const aKeys = Object.keys(a);
          const bKeys = Object.keys(b);
          let aCount = 0;
          for (let i = 0; i < aKeys.length; i++) {
            const k = aKeys[i];
            const av = a[k];
            if (av === undefined) continue;
            aCount += 1;
            const bv = b[k];
            if (bv === undefined || !sameValue(av, bv)) return false;
          }
          let bCount = 0;
          for (let i = 0; i < bKeys.length; i++) {
            if (b[bKeys[i]] !== undefined) bCount += 1;
          }
          return aCount === bCount;
        }

        function reuseList(oldList, newList) {
          if (!oldList || !newList) return newList;
          if (oldList === newList) return oldList;
          const oldByRef = new Set(oldList);
          const used = new Set();
          const keyed = new Map();
          const plain = [];
          for (let i = 0; i < oldList.length; i++) {
            const item = oldList[i];
            if (item && item.id) keyed.set(item.id, item);
            else plain.push(item);
          }
          const result = new Array(newList.length);
          for (let i = 0; i < newList.length; i++) {
            const item = newList[i];
            if (oldByRef.has(item) && !used.has(item)) {
              used.add(item);
              result[i] = item;
              continue;
            }
            if (item && item.id) {
              const old = keyed.get(item.id);
              if (old && !used.has(old) && sameValue(old, item)) {
                used.add(old);
                result[i] = old;
                continue;
              }
              result[i] = item;
              continue;
            }
            let matched = item;
            for (let j = 0; j < plain.length; j++) {
              const candidate = plain[j];
              if (candidate !== undefined && !used.has(candidate) && sameValue(candidate, item)) {
                used.add(candidate);
                plain[j] = undefined;
                matched = candidate;
                break;
              }
            }
            result[i] = matched;
          }
          return result;
        }

        function reuseRows(before, next) {
          if (!before || before.key !== next.key || before.you !== next.you) return;
          next.rows = reuseList(before.rows, next.rows);
          next.places = reuseList(before.places, next.places);
        }

        let drawn = new WeakMap();
        let dividers = new Map();
        const DIVIDER_GAP = 30 * 60 * 1000;
        const ARRIVE_KINDS = new Set(['message', 'parent', 'routed', 'approval', 'question', 'ask', 'choose', 'report', 'change']);

        function codeScrolls() {
          const saved = new Map();
          for (const child of $('rows').children) {
            if (!child.dataset.id) continue;
            const blocks = [...child.querySelectorAll('pre')];
            if (blocks.some((pre) => pre.scrollLeft > 0)) saved.set(child.dataset.id, blocks.map((pre) => pre.scrollLeft));
          }
          return saved;
        }

        function restoreCodeScrolls(saved) {
          if (!saved.size) return;
          for (const child of $('rows').children) {
            const list = child.dataset.id && saved.get(child.dataset.id);
            if (!list) continue;
            child.querySelectorAll('pre').forEach((pre, index) => {
              if (list[index]) pre.scrollLeft = list[index];
            });
          }
        }

        function place(nodes) {
          const rows = $('rows');
          if (!rows.firstChild) {
            if (!nodes.length) return;
            if (typeof document.createDocumentFragment === 'function') {
              const frag = document.createDocumentFragment();
              for (let i = 0; i < nodes.length; i++) frag.appendChild(nodes[i]);
              rows.appendChild(frag);
            } else {
              rows.replaceChildren(...nodes);
            }
            return;
          }
          const keep = new Set(nodes);
          for (const child of [...rows.children]) {
            if (!keep.has(child)) child.remove();
          }
          let at = rows.firstChild;
          for (let i = 0; i < nodes.length; i++) {
            const node = nodes[i];
            if (node === at) { at = at.nextSibling; continue; }
            rows.insertBefore(node, at);
          }
        }

        const speakerOf = (item) => (item.mine ? null : item.name || item.cat || null);
        function hasMultipleSpeakers(next) {
          if (!conversation(next.key)) return false;
          const speakers = new Set();
          for (const item of next.rows) {
            const who = item.kind === 'message' || item.kind === 'parent' ? speakerOf(item) : null;
            if (who) speakers.add(who);
          }
          if (speakers.size !== 1) return speakers.size > 1;
          if (!next.cat) return true;
          const home = /^[tr]:/.test(next.key) ? homeOf(next) : next;
          return Boolean(home) && !speakers.has(home.title);
        }

        function clearMotion(node, className, maxMs = 480) {
          let timer = 0;
          const finish = () => {
            if (timer) { clearTimeout(timer); timer = 0; }
            node.classList.remove(className);
            node.style.removeProperty('--delay');
          };
          node.addEventListener('animationend', finish, { once: true });
          if (typeof requestAnimationFrame === 'function') timer = setTimeout(finish, maxMs);
        }

        function show(next, cached = false) {
          if (!cached && turnPending && next.key === key) { turnNext = next; return; }
          if (view && view.key === next.key && selecting()) { held = next; return; }
          held = null;
          const fresh = !view || view.key !== next.key;
          const before = view;
          reuseRows(before, next);
          const nearBottom = fresh ? true : !jumped && (atFoot || scrollViewHeight() + scrollYPos() >= scrollContentHeight() - 80);
          const moved = moveStarted(next.newThreads || {});
          if (next.key !== key) {
            key = next.key;
            history.replaceState({ key, from: history.state ? history.state.from : null }, '', address(key));
          }
          view = next;
          sayWhatStands(next);
          olderAsked = null;
          if (next.places && next.places.length) lastPlaces = next.places;
          renderHeader(next);
          renderUsage(next);
          const mode = pageMode(next.key);
          $('rows').className = mode === 'chat' ? 'chat' : isTab(next.key) ? 'list with-tabs' : 'list';
          updateTabs(next.key, next.places);
          if (fresh || moved) fill();
          showBox();
          syncVoiceUI();
          if (fresh || !next.box || !next.box.files) unattach();
          if (next.box) {
            $('label').textContent = next.box.label;
            $('words').placeholder = next.box.placeholder;
            sendable();
            $('attach').hidden = !next.box.files;
            $('alsolabel').hidden = !next.box.also;
            $('alsotext').textContent = next.box.also || '';
            if (fresh) $('also').checked = false;
          }
          const anchor = fresh || nearBottom || !conversation(key) ? null : lowestInSight();
          const scrolls = fresh || !hasCodeBlocks ? new Map() : codeScrolls();
          const cachedEntry = cached ? kept.get(next.key) : null;
          if (cached && cachedEntry && cachedEntry.drawn && cachedEntry.you === next.you) {
            drawn = cachedEntry.drawn;
            dividers = cachedEntry.dividers || new Map();
          } else if (fresh || !before || before.you !== next.you) {
            drawn = new WeakMap();
            dividers = new Map();
          }
          newMarker = null;
          olderButton = null;
          hasCodeBlocks = false;
          const pendingCut = [];
          const isChat = conversation(key) || key === 'shades';
          const isBacklog = key.startsWith('b:');
          const isRoutines = key === 'routines' || key.startsWith('rt:');
          const multi = hasMultipleSpeakers(next);
          const knownBefore = !fresh && isChat ? (seenIds.get(key) || new Set()) : null;
          let lastSeenIndex = -1;
          if (knownBefore) {
            next.rows.forEach((item, index) => {
              if (item.id && knownBefore.has(item.id)) lastSeenIndex = index;
            });
          }
          let prevAt = null;
          let prevSpeaker = null;
          let backlogCard = null;
          const ideaGroupCounts = new Map();
          for (const item of next.rows) {
            if (item.kind === 'idea') {
              const groupID = item.group || '';
              ideaGroupCounts.set(groupID, (ideaGroupCounts.get(groupID) || 0) + 1);
            }
          }
          for (const groupID of [...openIdeaGroups]) {
            if ((ideaGroupCounts.get(groupID) || 0) <= 3) openIdeaGroups.delete(groupID);
          }
          let activeIdeaGroup = null;
          let activeIdeaShown = 0;
          let activeIdeaHidden = 0;
          const flushIdeaMore = () => {
            if (activeIdeaGroup !== null && activeIdeaHidden > 0) {
              const groupID = activeIdeaGroup;
              const moreBtn = el('button', 'note older', words.showMoreIdeas(activeIdeaHidden));
              moreBtn.type = 'button';
              moreBtn.onclick = () => {
                openIdeaGroups.add(groupID);
                if (view) show(view, true);
              };
              nodes.push(moreBtn);
            }
            activeIdeaGroup = null;
            activeIdeaShown = 0;
            activeIdeaHidden = 0;
          };
          const freshNodes = [];
          const nodes = key === 'home' ? places(next.places) : [];
          if (key !== 'home') {
            next.rows.forEach((item, index) => {
              if (item.kind === 'idea') {
                const groupID = item.group || '';
                if (activeIdeaGroup !== groupID) {
                  flushIdeaMore();
                  activeIdeaGroup = groupID;
                }
                if (!openIdeaGroups.has(groupID) && activeIdeaShown >= 3) {
                  activeIdeaHidden += 1;
                  return;
                }
                activeIdeaShown += 1;
              } else if (activeIdeaGroup !== null) {
                flushIdeaMore();
              }
              if (item.kind === 'day') {
                prevAt = null;
                prevSpeaker = null;
              }
              const isTalk = item.kind === 'message' || item.kind === 'parent';
              if (isChat && isTalk) {
                if (prevAt !== null && item.at && item.at - prevAt >= DIVIDER_GAP) {
                  const stamp = time(item.at);
                  const dkey = (item.id || index) + ':' + stamp;
                  let div = dividers.get(dkey);
                  if (!div) {
                    div = el('div', 'when', stamp);
                    dividers.set(dkey, div);
                  }
                  nodes.push(div);
                }
                if (item.at) prevAt = item.at;
              }
              const speakerKey = isTalk ? speakerOf(item) : null;
              const showSpeaker = Boolean(isTalk && multi && speakerKey && speakerKey !== prevSpeaker);
              if (isTalk) prevSpeaker = speakerKey;
              let node = drawn.get(item);
              if (!node || (isTalk && node.dataset.speaker !== (showSpeaker ? '1' : '0'))) {
                node = row(item, showSpeaker);
                if (item.id) node.dataset.id = item.id;
                if (isTalk) node.dataset.speaker = showSpeaker ? '1' : '0';
                drawn.set(item, node);
              } else if (!cached && item.kind === 'idea' && !item.sending) {
                node.querySelectorAll('button.idea-act').forEach((b) => { b.disabled = false; });
              }
              if (node._cutBubble && !measuredBubbles.has(node._cutBubble)) pendingCut.push(node._cutBubble);
              if (node._hasCode) hasCodeBlocks = true;
              if (item.kind === 'new') newMarker = node;
              else if (item.kind === 'older') olderButton = node;
              if (knownBefore && item.id && !knownBefore.has(item.id) && index > lastSeenIndex && ARRIVE_KINDS.has(item.kind)) {
                freshNodes.push(node);
              }
              if (isBacklog && (item.kind === 'backlog' || (item.kind === 'note' && nodes.length && nodes[nodes.length - 1].classList.contains('backlog-head')))) {
                if (!backlogCard) {
                  backlogCard = el('div', 'settings-card');
                  nodes.push(backlogCard);
                }
                backlogCard.append(node);
              } else if (isRoutines && item.kind === 'routine') {
                if (!backlogCard) {
                  backlogCard = el('div', 'settings-card');
                  nodes.push(backlogCard);
                }
                backlogCard.append(node);
              } else {
                backlogCard = null;
                nodes.push(node);
              }
            });
            flushIdeaMore();
          }
          place(nodes);
          restoreCodeScrolls(scrolls);
          if (isChat) {
            const known = knownBefore || new Set();
            for (const item of next.rows) if (item.id) known.add(item.id);
            seenIds.set(key, known);
            if (!still() && document.visibilityState !== 'hidden') {
              if (fresh && !cached) {
                const opening = nodes.slice(-8);
                opening.forEach((node, index) => {
                  const delay = index * 30;
                  node.style.setProperty('--delay', delay + 'ms');
                  node.classList.add('opening');
                  clearMotion(node, 'opening', delay + 400);
                });
              } else if (freshNodes.length) {
                for (const node of freshNodes) {
                  node.classList.add('new-here');
                  clearMotion(node, 'new-here', 360);
                }
              }
            }
          }
          cutLong(pendingCut);
          $('notify').hidden = key !== 'activity' || !$('notifytext').textContent;
          if (!cached) {
            if (conversation(key) && (fresh || nearBottom)) scrollToBottom();
            else if (fresh) scrollToY(0);
            else if (anchor) {
              const node = [...$('rows').children].find((child) => child.dataset.id === anchor.id);
              if (node) scrollByY(node.getBoundingClientRect().top - anchor.top);
            }
          }
          foot();
          if (landing && landing.key !== next.key) landing = null;
          const landed = landing && [...$('rows').children].find((child) => child.dataset.id === landing.id);
          if (landed) {
            landing = null;
            landed.scrollIntoView({ block: 'center' });
            landed.classList.add('landed');
            setTimeout(() => landed.classList.remove('landed'), 2500);
          }
          showJump();
          if (!cached) {
            keepView(next.key, { view: next, y: scrollYPos(), drawn, dividers, you: next.you });
            seen();
          }
        }
        """#
}
