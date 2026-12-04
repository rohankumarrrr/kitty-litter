enum PageCards {
    static let style = """
        .card { border-radius: 18px; padding: 14px 16px 16px; margin: 10px 0; }
        .card header { display: flex; align-items: center; gap: 10px; color: var(--secondary); font-size: calc(13em / 17); }
        .card header .title { flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--white); font-weight: 600; font-size: calc(15em / 13); }
        .card .text { margin: 10px 0 0; white-space: pre-wrap; overflow-wrap: anywhere; color: var(--body); }
        .card.approval .text { font: calc(14em / 17)/1.4 ui-monospace, Menlo, monospace; }
        .card .answer { margin: 8px 0 0; padding-left: 10px; border-left: 3px solid var(--field-edge); white-space: pre-wrap; overflow-wrap: anywhere; }
        .card .footer { margin: 8px 0 0; color: var(--secondary); font-size: calc(13em / 17); }
        .card .part { margin: 14px 0 0; }
        .card header + .part { margin: 0; }
        .buttons { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 14px; }
        .buttons button { color: var(--body); background: var(--control); box-shadow: inset 0 0 0 1px var(--field-edge); border-radius: 999px; padding: 0 18px; font-size: calc(15em / 17); }
        .buttons button:active { background: var(--control-hover); }
        .buttons button.picked { color: var(--white); background: var(--selected); box-shadow: inset 0 0 0 1.5px var(--violet); }
        .buttons button.go, .buttons a.go, #notifybutton, #pairform button { color: var(--white); background: var(--primary); box-shadow: none;
          border-radius: 999px; padding: 0 18px; font-size: calc(15em / 17); font-weight: 600; }
        .buttons button.go:active, .buttons a.go:active, #notifybutton:active, #pairform button:active { background: var(--primary-pressed); }
        .buttons button:disabled, #send:disabled .disc { opacity: .4; }
        .card input, #pairform input { width: 100%; font: inherit; font-size: max(16px, 1em); color: var(--white); caret-color: var(--lilac); background: var(--raised);
          border: 1px solid var(--field-edge); border-radius: 12px; padding: 8px 12px; min-height: 44px; margin-top: 8px; }
        """

    static let script = #"""
        function button(label, onclick, className) {
          const node = el('button', className, label);
          node.type = 'button';
          node.onclick = onclick;
          return node;
        }

        function card(item) {
          const node = lit(el('article', 'card ' + item.kind), item.cat);
          const header = el('header');
          header.append(cat(item.cat), el('span', 'title', item.title));
          if (item.at) header.append(el('time', null, time(item.at)));
          node.append(header);
          if (!(item.parts || []).some((part) => part.text === item.text)) node.append(el('p', 'text', item.text));
          if (item.answer) node.append(el('p', 'answer', item.answer));
          if (item.kind === 'question') question(item, node);
          const buttons = el('div', 'buttons');
          if (item.kind === 'approval') {
            for (const choice of item.choices) {
              buttons.append(button(choice.label, (event) => {
                buttons.querySelectorAll('button').forEach((b) => { b.disabled = true; });
                act({ act: 'approval', id: item.id, value: choice.value });
              }, choice.value === 'accept' ? 'go' : null));
            }
          }
          if (item.kind === 'ask' || item.kind === 'change') {
            for (const choice of item.choices) {
              if (choice.value === 'reply') { buttons.append(button(choice.label, () => go(item.open))); continue; }
              buttons.append(button(choice.label, () => {
                buttons.querySelectorAll('button').forEach((b) => { b.disabled = true; });
                act({ act: 'ask', id: item.id, value: choice.value });
              }, choice.value === 'accept' ? 'go' : null));
            }
          }
          if (item.kind === 'report') {
            buttons.append(button(item.choices[0].label, () => go(item.open)));
            if (item.done) buttons.append(button(words.done, () => act({ act: 'done', id: item.id })));
          }
          if (item.t3) buttons.append(button(words.openInT3, () => openInT3(item.t3)));
          if (buttons.childElementCount) node.append(buttons);
          if (item.footer) node.append(el('p', 'footer', item.footer));
          return node;
        }

        function question(item, node) {
          const parts = item.parts || [];
          if (!parts.length) return;
          const picked = answers.get(item.id) || parts.map(() => []);
          answers.set(item.id, picked);
          const send = button(words.answer, () => {
            send.disabled = true;
            act({ act: 'answer', id: item.id, answers: picked }).then((done) => { if (done) answers.delete(item.id); else send.disabled = false; });
          }, 'go');
          const ready = () => { send.disabled = picked.some((answer) => !answer.join('').trim()); };
          const instant = parts.length === 1 && !parts[0].words && !parts[0].several;
          parts.forEach((part, index) => {
            const box = el('div', 'part');
            box.append(el('p', 'text', (parts.length > 1 ? (index + 1) + ' of ' + parts.length + ': ' : '') + part.text));
            const choices = el('div', 'buttons');
            for (const choice of part.choices) {
              const pick = button(choice.label, () => {
                if (instant) {
                  choices.querySelectorAll('button').forEach((b) => { b.disabled = true; });
                  act({ act: 'answer', id: item.id, answers: [[choice.value]] });
                  return;
                }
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
            const row = el('div', 'buttons');
            row.append(send);
            node.append(row);
          }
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
