enum PageCards {
    static let style = """
        .card.decision { overflow: hidden; border-radius: 12px; background: var(--raised); border: 1px solid var(--border);
          font-size: calc(14em / 17); line-height: calc(20 / 14); }
        .decision .about { display: flex; align-items: flex-start; gap: 16px; padding: 12px 16px 8px; }
        .decision .head { flex: 1; min-width: 0; }
        .decision .title { margin: 0; color: var(--white); font-weight: 500; overflow-wrap: anywhere; }
        .decision .why { margin: 2px 0 0; color: var(--secondary); font-size: calc(12em / 14); line-height: calc(16 / 12); }
        .decision .tag { flex: none; border-radius: 6px; padding: 2px 6px; color: var(--warning); background: var(--warning-surface);
          font-size: calc(12em / 14); line-height: calc(16 / 12); font-weight: 500; }
        .decision .details { padding: 0 16px 12px; }
        .decision .option { display: flex; align-items: flex-start; gap: 12px; min-height: 44px; padding: 10px 16px;
          border-top: 1px solid var(--border); cursor: pointer; }
        .decision .option:active { background: var(--control); }
        .decision .option:has(input:checked) { background: var(--selected); }
        .decision .option input { appearance: none; -webkit-appearance: none; flex: none; width: 14px; height: 14px; min-height: 0;
          margin: 3px 0 0; padding: 0; border-radius: 50%; border: 1px solid var(--dim); background: transparent; }
        .decision .option input:checked { border: 4.5px solid var(--primary); }
        .decision .opt-copy { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
        .decision .opt-name { color: var(--white); font-weight: 500; }
        .decision .opt-why { color: var(--secondary); font-size: calc(12em / 14); line-height: calc(16 / 12); }
        .decision .foot { display: flex; flex-wrap: wrap; align-items: center; justify-content: flex-end; gap: 8px 12px; padding: 10px 16px; border-top: 1px solid var(--border); }
        .decision .foot .quiet-group { margin-right: auto; display: flex; flex-wrap: wrap; align-items: center; gap: 4px 12px; }
        .decision .foot .quiet { color: var(--secondary); font-size: calc(13em / 14); font-weight: 500; padding: 0 4px; min-width: 0; }
        .decision .foot .quiet:active { opacity: .6; }
        .activity-row .options { margin-top: 10px; border: 1px solid var(--border); border-radius: 10px; overflow: hidden; background: var(--raised); }
        .activity-row .option { display: flex; align-items: flex-start; gap: 12px; min-height: 44px; padding: 10px 12px;
          border-top: 1px solid var(--border); cursor: pointer; }
        .activity-row .option:first-child { border-top: 0; }
        .activity-row .option:active { background: var(--control); }
        .activity-row .option:has(input:checked) { background: var(--selected); }
        .activity-row .option input { appearance: none; -webkit-appearance: none; flex: none; width: 14px; height: 14px; min-height: 0;
          margin: 3px 0 0; padding: 0; border-radius: 50%; border: 1px solid var(--dim); background: transparent; }
        .activity-row .option input:checked { border: 4.5px solid var(--primary); }
        .activity-row .opt-copy { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
        .activity-row .opt-name { color: var(--white); font-size: calc(14em / 17); line-height: calc(20 / 14); font-weight: 500; }
        .activity-row .opt-why { color: var(--secondary); font-size: calc(12em / 17); line-height: calc(16 / 12); }
        .activity-row .choose-foot { display: flex; align-items: center; justify-content: flex-end; gap: 8px; margin-top: 10px; width: 100%; }
        .capsule { position: relative; min-width: 76px; min-height: 0; height: 32px; padding: 0 14px; border-radius: 999px;
          color: var(--white); background: var(--primary); font-size: calc(13em / 14); font-weight: 600;
          transition: transform var(--time-press) var(--ease); }
        .capsule::after { content: ''; position: absolute; inset: -6px 0; }
        .capsule:not(:disabled):active { opacity: .8; transform: scale(.97); }
        .capsule:disabled { opacity: .4; }

        .card.activity-row { display: flex; align-items: flex-start; gap: var(--space-3); background: var(--page);
          padding: 16px calc(env(safe-area-inset-right, 0px) + var(--gutter)) 16px calc(env(safe-area-inset-left, 0px) + var(--gutter));
          border-bottom: 1px solid var(--border); }
        .activity-row .row-body { flex: 1; min-width: 0; }
        .activity-row .over { display: flex; align-items: baseline; gap: 8px; }
        .activity-row .title { flex: 1; min-width: 0; color: var(--white); font-size: calc(16em / 17); line-height: calc(24 / 16); font-weight: 500;
          overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
        .card.idea .title, .card.change .title { white-space: normal; overflow: visible; text-overflow: clip; overflow-wrap: anywhere; }
        .activity-row .over time { flex: none; color: var(--secondary); font-size: calc(12em / 17); line-height: calc(16 / 12); font-variant-numeric: tabular-nums; }
        .card .text { margin: 4px 0 0; white-space: pre-wrap; overflow-wrap: anywhere; color: var(--body); font-size: calc(14em / 17); line-height: calc(20 / 14); }
        .card .card-markup { white-space: normal; }
        .card-markup > * { margin: 0; }
        .card-markup > * + * { margin-top: .65em; }
        .card-markup > .item + .item { margin-top: .25em; }
        .card-markup strong { color: var(--white); font-weight: 600; }
        .card-markup code { font: calc(13em / 14) ui-monospace, Menlo, monospace; background: var(--control); padding: 1px 5px; border-radius: 4px; }
        .card-markup pre code { background: none; padding: 0; border-radius: 0; }
        .card-markup .item { display: flex; gap: .5em; }
        .card-markup .marker { flex: none; min-width: .9em; color: var(--secondary); }
        .card-markup .code { border-radius: 8px; background: var(--control); box-shadow: inset 0 0 0 1px var(--border); overflow: hidden; }
        .card-markup pre { margin: 0; padding: 10px 12px; font: calc(13em / 14)/1.45 ui-monospace, Menlo, monospace; white-space: pre; overflow-x: auto; }
        .card.decision .text { font-size: 1em; line-height: calc(20 / 14); }
        .card.approval .text { font: calc(14em / 17)/1.4 ui-monospace, Menlo, monospace; }
        .card.decision.approval .text { font: 1em/1.4 ui-monospace, Menlo, monospace; }
        .card .answer { margin: 8px 0 0; padding-left: 10px; border-left: 3px solid var(--field-edge); white-space: pre-wrap; overflow-wrap: anywhere;
          color: var(--body); font-size: calc(14em / 17); line-height: calc(20 / 14); }
        .card .footer { margin: 8px 0 0; color: var(--secondary); font-size: calc(12em / 17); line-height: calc(16 / 12); }
        .card.decision .footer { margin: 0; padding: 0 16px 12px; font-size: calc(12em / 14); }
        .card .part { margin: 12px 0 0; }
        .card .buttons { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 12px; }
        .card .pair { display: grid; grid-template-columns: 1fr 1fr; gap: 8px; width: 100%; }
        .card .pair button { position: relative; width: 100%; min-height: 40px; padding: 0 14px; border-radius: var(--corner-tight);
          font-size: calc(14em / 17); line-height: calc(20 / 14); font-weight: 500; box-shadow: none; }
        .card .pair button::after { content: ''; position: absolute; inset: -2px 0; }
        .card .extra { display: flex; flex-wrap: wrap; align-items: center; gap: 4px 12px; width: 100%; }
        .card .extra button { min-width: 0; padding: 0 4px; border-radius: var(--corner-tight); background: none; box-shadow: none;
          color: var(--secondary); font-size: calc(14em / 17); line-height: calc(20 / 14); font-weight: 500; text-align: left; }
        .card .extra button:active { opacity: .6; background: none; }
        .card .extra button.session { flex-basis: 100%; }
        .buttons button { color: var(--body); background: var(--control); border-radius: var(--corner-tight); padding: 0 14px;
          font-size: calc(14em / 17); line-height: calc(20 / 14); font-weight: 500; transition: transform var(--time-press) var(--ease); }
        .buttons button:not(:disabled):active { background: var(--control-hover); transform: scale(.98); }
        .buttons button.picked { color: var(--white); background: var(--selected); box-shadow: inset 0 0 0 1.5px var(--violet); }
        .buttons button.go, .buttons a.go, #pairform button { color: var(--white); background: var(--primary); box-shadow: none;
          border-radius: var(--corner-tight); padding: 0 16px; font-size: calc(14em / 17); font-weight: 600;
          transition: transform var(--time-press) var(--ease); }
        .buttons button.go:not(:disabled):active, .buttons a.go:active, #pairform button:not(:disabled):active { opacity: .8; transform: scale(.98); }
        .buttons button:disabled { opacity: .5; }
        .card input[type="text"], .card input:not([type]), #pairform input { width: 100%; font: inherit; font-size: max(16px, 1em); color: var(--white); caret-color: var(--lilac);
          background: var(--raised); border: 1px solid var(--field-edge); border-radius: 12px; padding: 8px 12px; min-height: 44px; margin-top: 8px; }
        """

    static let script = #"""
        function onCard(item, sent) {
          return { ...sent, id: item.id, shown: item.shown };
        }

        function button(label, onclick, className) {
          const node = el('button', className, label);
          node.type = 'button';
          node.onclick = onclick;
          return node;
        }

        function blockReturn(node) {
          node.addEventListener('keydown', (event) => {
            if (event.key === 'Enter') event.preventDefault();
          });
        }

        function cardText(item, cardNode) {
          if (item.markup && item.markup.length) {
            const box = el('div', 'text card-markup');
            if (fillMarkup(box, item.markup, true)) cardNode._hasCode = true;
            return box;
          }
          return el('p', 'text', item.text);
        }

        function card(item) {
          const inChat = conversation(key) || key === 'shades';
          const node = inChat ? decisionCard(item) : activityRow(item);
          if (item.sending && item.kind !== 'idea') showSending(node);
          return node;
        }

        function showSending(node) {
          node.querySelectorAll('.options input, .pair button, button.go').forEach((control) => { control.disabled = true; });
          const confirm = node.querySelector('button.capsule.go');
          if (confirm) confirm.textContent = words.sending;
        }

        function decisionCard(item) {
          const node = el('article', 'card decision ' + item.kind);
          const about = el('div', 'about');
          const head = el('div', 'head');
          head.append(el('p', 'title', item.title));
          if (item.at) head.append(el('p', 'why', time(item.at)));
          about.append(head, el('span', 'tag', words.waitingOnYou));
          node.append(about);

          const details = el('div', 'details');
          if (!(item.parts || []).some((part) => part.text === item.text)) details.append(cardText(item, node));
          if (item.answer) details.append(el('p', 'answer', item.answer));
          let questionFoot = null;
          if (item.kind === 'question') questionFoot = question(item, details, true);
          if (details.childElementCount) node.append(details);

          if ((item.kind === 'approval' || item.kind === 'ask' || item.kind === 'change' || item.kind === 'choose') && item.choices && item.choices.length) {
            const group = el('div', 'options');
            group.setAttribute('role', 'radiogroup');
            let picked = null;
            const confirm = el('button', 'capsule go', words.chooseAnswer);
            confirm.type = 'button';
            confirm.disabled = true;
            blockReturn(confirm);
            const actKind = item.kind === 'approval' ? 'approval' : item.kind === 'choose' ? 'choose' : 'ask';
            for (const choice of item.choices) {
              const label = el('label', 'option');
              const radio = el('input');
              radio.type = 'radio';
              radio.name = 'decision-' + (item.id || '');
              radio.value = choice.value;
              blockReturn(radio);
              radio.onchange = () => {
                if (!radio.checked) return;
                picked = choice;
                confirm.textContent = choice.label;
                confirm.disabled = false;
              };
              const copy = el('span', 'opt-copy');
              copy.append(el('span', 'opt-name', choice.label));
              const why = choice.does || words.choiceWhy[choice.value];
              if (why) copy.append(el('span', 'opt-why', why));
              label.append(radio, copy);
              group.append(label);
            }
            confirm.onclick = () => {
              if (!picked) return;
              if (picked.value === 'reply') { go(item.open, 'push'); return; }
              confirm.disabled = true;
              confirm.textContent = words.sending;
              group.querySelectorAll('input').forEach((input) => { input.disabled = true; });
              act(onCard(item, { act: actKind, value: picked.value })).then((done) => {
                if (done) return;
                confirm.disabled = false;
                confirm.textContent = picked.label;
                group.querySelectorAll('input').forEach((input) => { input.disabled = false; });
              });
            };
            node.append(group);
            const foot = el('div', 'foot');
            const quiet = el('div', 'quiet-group');
            if (item.kind === 'choose') {
              if (item.open) quiet.append(button(words.replyOwnWords, () => go(item.open, 'push'), 'quiet'));
              quiet.append(button(words.ignoreItem, () => act(onCard(item, { act: 'choose', value: 'ignore' })), 'quiet'));
            }
            if (item.t3) quiet.append(button(words.openInT3, () => openInT3(item.t3), 'quiet'));
            if (quiet.childElementCount) foot.append(quiet);
            foot.append(confirm);
            node.append(foot);
          } else if (questionFoot) {
            if (item.t3) questionFoot.prepend(button(words.openInT3, () => openInT3(item.t3), 'quiet'));
            node.append(questionFoot);
          } else if (item.kind === 'report') {
            const foot = el('div', 'foot');
            if (item.t3) foot.append(button(words.openInT3, () => openInT3(item.t3), 'quiet'));
            if (item.done) foot.append(button(words.done, () => act(onCard(item, { act: 'done' })), 'quiet'));
            if (item.choices && item.choices.length) foot.append(button(item.choices[0].label, () => go(item.open, 'push'), 'capsule go'));
            if (foot.childElementCount) node.append(foot);
          } else if (item.t3) {
            const foot = el('div', 'foot');
            foot.append(button(words.openInT3, () => openInT3(item.t3), 'quiet'));
            node.append(foot);
          }
          if (item.footer) node.append(el('p', 'footer', item.footer));
          return node;
        }

        function activityRow(item) {
          const node = el('article', 'card activity-row ' + item.kind);
          const lead = item.cat ? lit(tile(cat(item.cat)), item.cat) : tile(icon('activity'));
          const body = el('div', 'row-body');
          const header = el('header', 'over');
          header.append(el('span', 'title', item.title));
          if (item.at) header.append(el('time', null, time(item.at)));
          body.append(header);
          if (!(item.parts || []).some((part) => part.text === item.text)) body.append(cardText(item, node));
          if (item.kind === 'idea' && item.detail) body.append(el('p', 'footer', item.detail));
          if (item.answer) body.append(el('p', 'answer', item.answer));
          if (item.kind === 'question') question(item, body, false);

          const buttons = el('div', 'buttons');
          const press = (sent) => pressOnce(buttons, sent);
          const openBtn = () => item.thread
            ? button(words.viewThread, () => go(item.thread, 'push'))
            : item.t3 ? button(words.openInT3, () => openInT3(item.t3)) : null;
          if (item.kind === 'idea') {
            const actionButtons = [];
            const setIdeaBusy = (busy) => { actionButtons.forEach((b) => { b.disabled = busy; }); };
            const doBtn = button(words.doIt, () => {
              setIdeaBusy(true);
              act(onCard(item, { act: 'idea', value: 'do' })).then((done) => { if (!done) setIdeaBusy(false); });
            }, 'idea-act');
            blockReturn(doBtn);
            const laterBtn = button(words.later, () => {
              setIdeaBusy(true);
              act(onCard(item, { act: 'idea', value: 'later' })).then((done) => { if (!done) setIdeaBusy(false); });
            }, 'idea-act');
            const noBtn = button(words.no, () => {
              setIdeaBusy(true);
              act(onCard(item, { act: 'idea', value: 'no' })).then((done) => { if (!done) setIdeaBusy(false); });
            }, 'idea-act');
            actionButtons.push(doBtn, laterBtn, noBtn);
            if (item.sending) setIdeaBusy(true);
            buttons.append(doBtn, laterBtn, noBtn);
            const open = openBtn();
            if (open) {
              const extra = el('div', 'extra');
              extra.append(open);
              buttons.append(extra);
            }
          } else if (item.kind === 'approval' || item.kind === 'ask') {
            const choices = item.choices || [];
            const actKind = item.kind === 'approval' ? 'approval' : 'ask';
            const deny = choices.find((c) => c.value === 'decline');
            const allow = choices.find((c) => c.value === 'accept');
            if (deny && allow) {
              const pair = el('div', 'pair');
              pair.append(button(deny.label, () => press(onCard(item, { act: actKind, value: deny.value }))));
              const allowBtn = button(allow.label, () => press(onCard(item, { act: actKind, value: allow.value })), 'go');
              blockReturn(allowBtn);
              pair.append(allowBtn);
              buttons.append(pair);
            }
            const rest = choices.filter((c) => !(deny && allow && (c.value === 'decline' || c.value === 'accept')));
            const open = openBtn();
            if (rest.length || open) {
              const extra = el('div', 'extra');
              for (const choice of rest) {
                if (choice.value === 'reply') {
                  extra.append(button(choice.label, () => go(item.open, 'push')));
                  continue;
                }
                const btn = button(choice.label, () => press(onCard(item, { act: actKind, value: choice.value })), choice.value === 'acceptForSession' ? 'session' : null);
                if (choice.value === 'accept' || choice.value === 'acceptForSession') blockReturn(btn);
                extra.append(btn);
              }
              if (open) extra.append(open);
              buttons.append(extra);
            }
          } else if (item.kind === 'choose') {
            const group = el('div', 'options');
            group.setAttribute('role', 'radiogroup');
            let picked = null;
            const confirm = el('button', 'capsule go', words.chooseAnswer);
            confirm.type = 'button';
            confirm.disabled = true;
            blockReturn(confirm);
            for (const choice of item.choices || []) {
              const label = el('label', 'option');
              const radio = el('input');
              radio.type = 'radio';
              radio.name = 'activity-choose-' + (item.id || '');
              radio.value = choice.value;
              blockReturn(radio);
              radio.onchange = () => {
                if (!radio.checked) return;
                picked = choice;
                confirm.textContent = choice.label;
                confirm.disabled = false;
              };
              const copy = el('span', 'opt-copy');
              copy.append(el('span', 'opt-name', choice.label));
              if (choice.does) copy.append(el('span', 'opt-why', choice.does));
              label.append(radio, copy);
              group.append(label);
            }
            confirm.onclick = () => {
              if (!picked) return;
              confirm.disabled = true;
              confirm.textContent = words.sending;
              group.querySelectorAll('input').forEach((input) => { input.disabled = true; });
              act(onCard(item, { act: 'choose', value: picked.value })).then((done) => {
                if (done) return;
                confirm.disabled = false;
                confirm.textContent = picked.label;
                group.querySelectorAll('input').forEach((input) => { input.disabled = false; });
              });
            };
            body.append(group);
            const foot = el('div', 'choose-foot');
            foot.append(confirm);
            body.append(foot);
            const extra = el('div', 'extra');
            if (item.open) extra.append(button(words.replyOwnWords, () => go(item.open, 'push')));
            extra.append(button(words.ignoreItem, () => press(onCard(item, { act: 'choose', value: 'ignore' }))));
            const open = openBtn();
            if (open) extra.append(open);
            buttons.append(extra);
          } else if (item.kind === 'change') {
            const choices = item.choices || [];
            const picks = choices.filter((c) => c.value !== 'ignore');
            const ignoreChoice = choices.find((c) => c.value === 'ignore');
            let group = null;
            let confirm = null;
            let picked = null;
            if (picks.length) {
              group = el('div', 'options');
              group.setAttribute('role', 'radiogroup');
              confirm = el('button', 'capsule go', words.chooseAnswer);
              confirm.type = 'button';
              confirm.disabled = true;
              blockReturn(confirm);
              for (const choice of picks) {
                const label = el('label', 'option');
                const radio = el('input');
                radio.type = 'radio';
                radio.name = 'activity-change-' + (item.id || '');
                radio.value = choice.value;
                blockReturn(radio);
                radio.onchange = () => {
                  if (!radio.checked) return;
                  picked = choice;
                  confirm.textContent = choice.label;
                  confirm.disabled = false;
                };
                const copy = el('span', 'opt-copy');
                copy.append(el('span', 'opt-name', choice.label));
                const why = choice.does || words.choiceWhy[choice.value];
                if (why) copy.append(el('span', 'opt-why', why));
                label.append(radio, copy);
                group.append(label);
              }
              confirm.onclick = () => {
                if (!picked) return;
                confirm.disabled = true;
                confirm.textContent = words.sending;
                group.querySelectorAll('input').forEach((input) => { input.disabled = true; });
                press(onCard(item, { act: 'ask', value: picked.value })).then((done) => {
                  if (done) return;
                  confirm.disabled = false;
                  confirm.textContent = picked.label;
                  group.querySelectorAll('input').forEach((input) => { input.disabled = false; });
                });
              };
              body.append(group);
              const foot = el('div', 'choose-foot');
              foot.append(confirm);
              body.append(foot);
            }
            const open = openBtn();
            if (ignoreChoice || open) {
              const extra = el('div', 'extra');
              if (ignoreChoice) {
                extra.append(button(ignoreChoice.label, () => {
                  if (confirm) confirm.disabled = true;
                  if (group) group.querySelectorAll('input').forEach((input) => { input.disabled = true; });
                  press(onCard(item, { act: 'ask', value: ignoreChoice.value })).then((done) => {
                    if (done) return;
                    if (group) group.querySelectorAll('input').forEach((input) => { input.disabled = false; });
                    if (confirm) confirm.disabled = !picked;
                  });
                }));
              }
              if (open) extra.append(open);
              buttons.append(extra);
            }
          } else if (item.kind === 'report') {
            if (item.choices && item.choices.length) buttons.append(button(item.choices[0].label, () => go(item.open, 'push')));
            if (item.done) buttons.append(button(words.done, () => act(onCard(item, { act: 'done' }))));
            const open = openBtn();
            if (open) buttons.append(open);
          } else {
            const open = openBtn();
            if (open) buttons.append(open);
          }

          if (buttons.childElementCount) body.append(buttons);
          if (item.footer) body.append(el('p', 'footer', item.footer));
          node.append(lead, body);

          if (item.kind === 'report' && item.done) {
            return swipe(node, { label: words.markDone, icon: 'done', run: () => act(onCard(item, { act: 'done' })) });
          }
          if (item.kind === 'choose') {
            return swipe(node, { label: words.ignoreItem, icon: 'ignore', run: () => act(onCard(item, { act: 'choose', value: 'ignore' })) });
          }
          if ((item.kind === 'approval' || item.kind === 'ask' || item.kind === 'change') && (item.choices || []).some((c) => c.value === 'ignore')) {
            const actKind = item.kind === 'approval' ? 'approval' : 'ask';
            return swipe(node, { label: words.ignoreItem, icon: 'ignore', run: () => act(onCard(item, { act: actKind, value: 'ignore' })) });
          }
          return node;
        }

        async function pressOnce(buttons, sent) {
          const pressed = [...buttons.querySelectorAll('button')];
          pressed.forEach((b) => { b.disabled = true; });
          const done = await act(sent);
          if (!done) pressed.forEach((b) => { b.disabled = false; });
          return done;
        }

        function question(item, node, inChat) {
          const parts = item.parts || [];
          if (!parts.length) return null;
          const picked = answers.get(item.shown) || parts.map(() => []);
          answers.set(item.shown, picked);
          const send = button(words.answer, () => {
            send.disabled = true;
            act(onCard(item, { act: 'answer', answers: picked })).then((done) => { if (done) answers.delete(item.shown); else send.disabled = false; });
          }, inChat ? 'capsule go' : 'go');
          const ready = () => { send.disabled = picked.some((answer) => !answer.join('').trim()); };
          const instant = parts.length === 1 && !parts[0].words && !parts[0].several;
          parts.forEach((part, index) => {
            const box = el('div', 'part');
            box.append(el('p', 'text', (parts.length > 1 ? (index + 1) + ' of ' + parts.length + ': ' : '') + part.text));
            const choices = el('div', 'buttons');
            for (const choice of part.choices) {
              const pick = button(choice.label, () => {
                if (instant) return pressOnce(choices, onCard(item, { act: 'answer', answers: [[choice.value]] }));
                const was = chosen(part, picked[index]);
                const now = !part.several ? [choice.value] : was.includes(choice.value) ? was.filter((value) => value !== choice.value) : was.concat(choice.value);
                picked[index] = part.choices.map((c) => c.value).filter((value) => now.includes(value));
                choices.querySelectorAll('button').forEach((b, i) => mark(b, picked[index].includes(part.choices[i].value)));
                if (input) input.value = '';
                ready();
              });
              if (!instant) mark(pick, chosen(part, picked[index]).includes(choice.value));
              choices.append(pick);
            }
            let input = null;
            if (part.words) {
              input = el('input');
              input.type = 'text';
              input.placeholder = 'Your answer';
              if (!chosen(part, picked[index]).length) input.value = picked[index][0] || '';
              input.oninput = () => {
                picked[index] = [input.value];
                choices.querySelectorAll('button').forEach((b) => mark(b, false));
                ready();
              };
            }
            if (choices.childElementCount) box.append(choices);
            if (part.several) box.append(el('p', 'footer', words.several));
            if (input) box.append(input);
            node.append(box);
          });
          if (!instant) {
            ready();
            const row = el('div', inChat ? 'foot' : 'buttons');
            row.append(send);
            if (inChat) return row;
            node.append(row);
          }
          return null;
        }

        function chosen(part, answer) {
          return answer.every((value) => part.choices.some((choice) => choice.value === value)) ? answer : [];
        }

        function mark(button, picked) {
          button.classList.toggle('picked', picked);
          button.setAttribute('aria-pressed', String(picked));
        }
        """#
}
