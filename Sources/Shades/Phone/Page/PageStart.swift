enum PageStart {
    static let style = """
        :root {
          --space-1: 4px; --space-2: 8px; --space-3: 12px; --space-4: 16px; --space-5: 20px; --space-6: 24px; --space-8: 32px;
          --corner-tight: 8px; --corner-control: 14px; --corner-card: 20px; --corner-sheet: 28px; --corner-pill: 999px;
          --ease: cubic-bezier(.23, 1, .32, 1); --ease-page: cubic-bezier(.32, .72, 0, 1);
          --time-press: 120ms; --time-bar: 200ms; --time-page: 280ms;
          --bar: 44px; --gutter: 16px; --foot: env(safe-area-inset-bottom, 0px); --tabs: 64px;
          --font: "Avenir Next", -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;
          font-size: 106.25%; line-height: 1.35; font-family: var(--font);
          -webkit-text-size-adjust: 100%;
        }
        /* Outside the repo: Safari on iPhone starts at 16px whatever its Text Size says, and only gives that setting through -apple-system-body. */
        @supports (-webkit-touch-callout: none) {
          :root { font: -apple-system-body; font-family: var(--font); line-height: 1.35; }
        }
        * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
        html { background: var(--page); color: var(--body); height: 100%; overflow: hidden; overscroll-behavior: none; }
        html.keyboard { --foot: 0px; }
        body { margin: 0; height: 100%; overflow: hidden; overscroll-behavior: none; font-size: var(--size, 100%); }
        #app { position: fixed; left: 0; right: 0; top: var(--app-top, 0px); bottom: 0;
          display: flex; flex-direction: column; overflow: hidden; background: var(--page); }
        /* Outside the repo: WebKit Bug 237961 leaves height: 100% and bottom: 0 short by safe-area-inset-top in standalone black-translucent PWAs; 100vh spans the full display. */
        @media (display-mode: standalone) {
          html, body { height: 100vh; }
          #app { bottom: auto; height: 100vh; }
        }
        html.keyboard #app { bottom: auto; height: var(--app-h, 100%); }
        #scroll { flex: 1; min-height: 0; overflow-y: auto; overflow-x: hidden; -webkit-overflow-scrolling: touch;
          overscroll-behavior-y: contain; scrollbar-width: none; display: flex; flex-direction: column;
          scroll-padding-top: calc(env(safe-area-inset-top, 0px) + var(--bar) + 16px); }
        #scroll::-webkit-scrollbar { display: none; }
        #stage { display: flex; flex-direction: column; min-height: 100%; }
        /* Outside the repo: iOS Safari ignores overscroll-behavior-y: contain unless the scroll container overflows by at least 1px. */
        html.keyboard #stage { min-height: calc(100% + 1px); }
        button { font: inherit; color: inherit; background: none; border: 0; padding: 0; cursor: pointer; min-width: 44px; min-height: 44px; }
        button:focus-visible, a:focus-visible, input:focus-visible, textarea:focus-visible, [role="link"]:focus-visible { outline: 2px solid var(--violet); outline-offset: 2px; }
        button, #bar, #tabs { user-select: none; -webkit-user-select: none; -webkit-touch-callout: none; touch-action: manipulation; }
        [hidden] { display: none !important; }
        .unseen { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
        .symbol { width: 22px; height: 22px; flex: none; fill: none; stroke: currentColor; stroke-width: 1.8; stroke-linecap: round; stroke-linejoin: round; }
        .symbol .fill { fill: currentColor; stroke: none; }
        .symbolic { display: inline-grid; place-items: center; color: var(--lilac); border-radius: 999px; }
        .symbolic:active { background: var(--control); }
        @media (min-width: 700px) {
          #app { max-width: 640px; margin-inline: auto; }
        }
        @media (prefers-reduced-motion: reduce) {
          :root { --time-press: 0ms; --time-bar: 0ms; --time-page: 0ms; }
          ::view-transition-old(root), ::view-transition-new(root), .new-here, .opening, #jumpnew:not([hidden]), #voicedot, #voicelabel { animation: none !important; }
          .swipe > .front, .swipe .act, .sheet[open], dialog::backdrop, #voicebars i { transition: none !important; }
        }
        @media (prefers-reduced-transparency: reduce) {
          #top.chat::before { -webkit-backdrop-filter: none; backdrop-filter: none; }
          #top.chat::after { background: var(--page); }
          #top.chat #back, #top.chat #actions .icon, #pill, #tabs, .sheet[open], #jumpnew {
            -webkit-backdrop-filter: none; backdrop-filter: none; background: var(--raised);
          }
        }
        """

    static let script = #"""
        'use strict';
        const $ = (id) => document.getElementById(id);
        const TABS = new Set(['home', 'threads', 'activity']);
        const isTab = (name) => TABS.has(name);
        const conversation = (key) => /^(c|t|r):/.test(key) || key === 'shades';
        const boxOf = (key) => {
          if (key.startsWith('t:sent-')) return key;
          const [page, thread] = key.split('@');
          return page.startsWith('r:') ? 't:' + thread : page;
        };
        const words = {
          unreachable: "Can't reach your Mac. The Kitty Litter has to be running, and your Mac awake.",
          gone: "That's changed since. Have another look.",
          stood: (label) => label ? 'The thread had already heard “' + label + '” from you, so that one stands.' : 'The thread already has your answer to that one, so the first one stands.',
          wrongCode: "That code didn't work. Turn pairing on again in The Kitty Litter on your Mac for a new one.",
          pairHomeScreen: "Turn on The Kitty Litter on my phone in Settings on your Mac, and it shows a code. Type it here, since scanning it opens Safari rather than this app.",
          stillPaired: "That code didn't work, but this phone is still paired.",
          answer: 'Send answer', openInT3: 'Open in T3', viewThread: 'View thread', more: 'Show more', less: 'Show less', done: 'Done', clear: 'Clear', copy: 'Copy', copied: 'Copied', react: 'React', openThread: 'Open thread',
          waitingOnYou: 'Waiting on you', chooseAnswer: 'Choose an answer', replyOwnWords: 'Reply with my own words',
          doIt: 'Do it', later: 'Later', no: 'No', showMoreIdeas: (count) => 'Show ' + count + ' more',
          markDone: 'Mark done', ignoreItem: 'Ignore',
          markRead: (name) => 'Mark ' + name + ' as read',
          choiceWhy: {
            decline: "The kitten doesn't do it, and is told you said no.",
            accept: "The kitten does it this time. You're asked again next time.",
            acceptForSession: 'Allowed for this session without asking again.',
            ignore: 'Leaves it waiting in Activity without answering.',
            reply: 'Open the thread to write a reply.',
          },
          tabTitles: { home: 'Kittens', threads: 'Threads', activity: 'Activity' },
          backTo: (name) => name ? 'Back to ' + name : 'Back',
          waiting: (count) => count + ' waiting', unread: (count) => count + ' unread',
          workedSteps: (count) => count === 1 ? 'Worked · 1 step' : 'Worked · ' + count + ' steps',
          openLink: (host) => 'Open a link to ' + host + '?',
          showPicture: (host) => 'Show a picture from ' + host + '?', pictureFrom: (host) => '🖼 Picture from ' + host,
          couldntShow: "Couldn't show it.", tooMany: 'One message takes up to 10 files.',
          openFile: 'Open', openingFile: 'Opening\u2026', couldntOpenFile: "Couldn't open that file.",
          previewLoading: 'Loading preview\u2026', previewUnsupported: "This file can't be previewed here.",
          previewTruncated: 'Showing the start of a large file.', invalidJSON: 'Not valid JSON \u00b7 showing raw text',
          shareSave: 'Share', rendered: 'Rendered', pretty: 'Pretty', table: 'Table', raw: 'Raw', wrap: 'Wrap',
          loadMorePages: 'Load more pages', couldntLoadPages: "Couldn't load more pages.", pageOf: (current, total) => 'Page ' + current + ' of ' + total,
          several: 'Pick as many as you like.',
          sending: 'Sending…', retry: 'Try again', send: 'Send', stop: 'Stop', stopped: 'Stopped', carryOn: 'Carry on', dismiss: 'Dismiss',
          carryOnAll: (count) => 'Carry on all (' + count + ')',
          notifyAsk: 'Get a notification when something needs you.',
          notifyRefused: "Notifications didn't turn on, since your Mac couldn't use this phone's push service.",
          emptyFile: 'That file is empty.',
          imageTooBig: 'Images can be up to 10 MB.',
          fileTooBig: 'Files can be up to 50 MB.',
          homeScreen: 'For notifications on an iPhone, add this page to your Home Screen with Share, then pair it there.',
          searchHint: 'Type a word or two from the message.',
          searchNothing: 'No messages with those words.',
          searchMore: (count) => 'The newest ' + count + '. Add a word to narrow it down.',
          voiceTranscribing: 'Transcribing\u2026',
          voiceUnsupported: "This browser can't record audio here.",
          voiceDenied: 'Allow microphone access in Safari Settings to speak here.',
          voiceNoMic: "Can't find a microphone on this device.",
          voiceNotReady: 'Voice is still getting ready on your Mac. Try again in a moment.',
          voiceUnavailable: "Voice transcription isn't available on your Mac right now.",
          voiceTimedOut: 'Transcription took too long. Try a shorter note.',
          voiceTooBig: 'That recording is too long. Try keeping it under 2 minutes.',
          voiceNothing: "Didn't catch any words.",
          voiceFailed: "Couldn't transcribe that recording. Try again.",
        };

        let key = new URLSearchParams(location.search).get('key') || 'home';
        let pass = localStorage.getItem('shades.key');
        let stream = null;
        let received = null;
        let heard = 0;
        const page = Math.random().toString(36).slice(2);
        let view = null;
        let retry = null;
        let keptUnread = null;
        let jumped = false;
        let atFoot = false;
        let footY = 0;
        let olderAsked = null;
        let newMarker = null;
        let olderButton = null;
        let hasCodeBlocks = false;
        const measuredBubbles = new WeakSet();
        const reactItems = new WeakMap();
        const timeFormat = typeof Intl !== 'undefined' && Intl.DateTimeFormat ? new Intl.DateTimeFormat([], { hour: 'numeric', minute: '2-digit' }) : null;
        const expanded = new Set();
        const openSteps = new Set();
        const openIdeaGroups = new Set();
        const seenIds = new Map();
        const answers = new Map();
        const kept = new Map();
        let lastPlaces = [];
        let searchY = 0;
        let landing = null;
        const still = () => matchMedia('(prefers-reduced-motion: reduce)').matches;
        const address = (name) => '?key=' + encodeURIComponent(name);

        function el(tag, className, text) {
          const node = document.createElement(tag);
          if (className) node.className = className;
          if (text != null) node.textContent = text;
          return node;
        }
        """#

    static let lastScript = #"""
        document.addEventListener('visibilitychange', () => {
          if (document.visibilityState !== 'visible') return;
          fill();
          seen();
          revive(15000);
        });

        start();
        """#
}
