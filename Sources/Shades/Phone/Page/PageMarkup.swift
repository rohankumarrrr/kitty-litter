enum PageMarkup {
    static let html = """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover, interactive-widget=resizes-content">
        <meta name="color-scheme" content="dark">
        <meta name="theme-color" content="#000000">
        <meta name="apple-mobile-web-app-capable" content="yes">
        <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
        <meta name="apple-mobile-web-app-title" content="Kitty Litter">
        <title>The Kitty Litter</title>
        <link rel="manifest" href="/manifest.json">
        <link rel="apple-touch-icon" href="/icon.png">
        <link rel="stylesheet" href="/app.css">
        <script src="/app.js" defer></script>
        </head>
        <body>
        <div id="app">
        <header id="top" class="tab" hidden>
          <nav id="bar">
            <button id="back" class="icon" type="button" aria-label="Back" hidden><svg class="symbol" viewBox="0 0 24 24" aria-hidden="true"><path d="M15 4l-8 8 8 8"/></svg></button>
            <h1 id="title">Kittens</h1>
            <button id="pill" type="button" hidden><span id="pillcat"></span><span id="pillname"></span><svg id="pillchevron" class="symbol" viewBox="0 0 24 24" aria-hidden="true"><path d="M9 6l6 6-6 6"/></svg></button>
            <div id="actions">
              <button id="unread" class="icon symbolic" type="button" hidden><svg class="symbol" viewBox="0 0 24 24" aria-hidden="true"><path d="M13 5H4a1 1 0 0 0-1 1v12a1 1 0 0 0 1 1h16a1 1 0 0 0 1-1v-7"/><path d="M3 7l9 6 3-2"/><circle class="fill" cx="19" cy="5" r="3"/></svg><span class="unseen">Mark unread</span></button>
              <button id="read" class="icon symbolic" type="button" hidden><svg class="symbol" viewBox="0 0 24 24" aria-hidden="true"><path d="M3 10l9-6 9 6v9a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1z"/><path d="M3 10l9 6 9-6"/></svg><span class="unseen">Mark as read</span></button>
              <button id="find" class="icon symbolic" type="button" hidden><svg class="symbol" viewBox="0 0 24 24" aria-hidden="true"><circle cx="10.5" cy="10.5" r="6.5"/><path d="M15.5 15.5 21 21"/></svg><span class="unseen">Search</span></button>
            </div>
          </nav>
          <form id="search" hidden>
            <svg class="symbol" viewBox="0 0 24 24" aria-hidden="true"><circle cx="10.5" cy="10.5" r="6.5"/><path d="M15.5 15.5 21 21"/></svg>
            <input id="query" type="search" enterkeyhint="search" autocomplete="off" placeholder="Search messages" aria-label="Search messages">
            <button id="searchcancel" type="button">Cancel</button>
          </form>
          <button id="jumpnew" type="button" hidden></button>
          <div id="banner" role="status"></div>
        </header>
        <div id="scroll">
        <div id="stage">
        <div id="macstatus" role="status" hidden></div>
        <div id="usage" role="status" hidden></div>
        <div id="intro" hidden>
          <span id="introcat" class="tile large" hidden></span>
          <h2 id="introtitle" hidden></h2>
          <p id="subtitle"></p>
          <div id="introchips" hidden>
            <button id="link" type="button" hidden></button>
            <button id="backlog" type="button" hidden></button>
            <button id="routines" type="button" hidden></button>
            <button id="t3" type="button" hidden>Open in T3</button>
          </div>
          <div id="shadeschips" hidden></div>
        </div>
        <div id="notify" hidden>
          <label class="notify-copy" for="notifybutton">
            <span id="notifytitle">Allow notifications</span>
            <p id="notifytext"></p>
          </label>
          <input id="notifybutton" type="checkbox" switch aria-labelledby="notifytitle" aria-describedby="notifytext" hidden>
        </div>
        <main id="rows" class="list"></main>
        <section id="usageboard" aria-label="Usage" hidden></section>
        <main id="found" class="list" hidden></main>
        </div>
        </div>
        <nav id="tabs" aria-label="Sections" hidden>
          <button type="button" data-tab="home" aria-label="Kittens"><svg class="symbol outline" viewBox="0 0 24 24" aria-hidden="true"><path d="M5 9V4l4 3h6l4-3v5a7 7 0 0 1-14 0z"/><circle class="fill" cx="9.5" cy="11.5" r="1"/><circle class="fill" cx="14.5" cy="11.5" r="1"/></svg><svg class="symbol solid" viewBox="0 0 24 24" aria-hidden="true"><path class="fill" d="M5 4l4 3h6l4-3v5a7 7 0 0 1-14 0V4z"/></svg></button>
          <button type="button" data-tab="threads" aria-label="Threads"><svg class="symbol outline" viewBox="0 0 24 24" aria-hidden="true"><path d="M4 4h11a1 1 0 0 1 1 1v7a1 1 0 0 1-1 1H9l-4 3v-3H4a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1z"/><path d="M19 9h1a1 1 0 0 1 1 1v6a1 1 0 0 1-1 1h-1v3l-4-3h-4a1 1 0 0 1-1-1v-1"/></svg><svg class="symbol solid" viewBox="0 0 24 24" aria-hidden="true"><path class="fill" d="M4 3h11a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2H9.3l-3.8 2.85A.75.75 0 0 1 4.25 16.25V14H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2zm15 6h1a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2h-.25v2.25a.75.75 0 0 1-1.2.6L14.7 18H11a2 2 0 0 1-2-2v-.5h6a3.5 3.5 0 0 0 3.5-3.5V9z"/></svg></button>
          <button type="button" data-tab="activity" aria-label="Activity"><svg class="symbol outline" viewBox="0 0 24 24" aria-hidden="true"><path d="M6 16v-5a6 6 0 0 1 12 0v5l2 2H4z"/><path d="M10 21h4"/></svg><svg class="symbol solid" viewBox="0 0 24 24" aria-hidden="true"><path class="fill" d="M12 4a7 7 0 0 0-7 7v4.6l-1.7 1.7a1 1 0 0 0 .7 1.7h16a1 1 0 0 0 .7-1.7L19 15.6V11a7 7 0 0 0-7-7zm-2.5 16a2.5 2.5 0 0 0 5 0h-5z"/></svg><span id="tabbadge" class="badge" hidden></span></button>
        </nav>
        <form id="box" hidden>
          <label id="label" class="unseen" for="words"></label>
          <div class="composer">
            <div id="attached" hidden></div>
            <textarea id="words" rows="1"></textarea>
            <div class="tools" id="tools">
              <div class="tools-left">
                <button id="attach" class="round" type="button" aria-label="Attach photos, videos, or files"><svg class="symbol" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 5v14M5 12h14"/></svg></button>
                <label id="alsolabel" hidden><input type="checkbox" id="also"><span id="alsotext"></span></label>
              </div>
              <div class="tools-right">
                <button id="mic" class="round" type="button" aria-label="Speak"><svg class="symbol" viewBox="0 0 24 24" aria-hidden="true"><rect x="9" y="3" width="6" height="11" rx="3"/><path d="M6 11a6 6 0 0 0 12 0M12 17v4M9 21h6"/></svg></button>
                <button id="send" class="round" type="submit" aria-label="Send"><svg class="symbol send-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 19V5M6 11l6-6 6 6"/></svg><svg class="symbol stop-icon" viewBox="0 0 24 24" aria-hidden="true"><rect class="fill" x="6" y="6" width="12" height="12" rx="2.5"/></svg><span class="unseen">Send</span></button>
              </div>
            </div>
            <div id="voicerow" hidden>
              <button id="voicecancel" class="round" type="button" aria-label="Cancel recording"><svg class="symbol" viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6 6 18"/></svg></button>
              <div id="voicestatus" role="status" aria-live="polite">
                <span id="voicedot" aria-hidden="true"></span>
                <span id="voicebars" aria-hidden="true"><i></i><i></i><i></i><i></i><i></i></span>
                <span id="voicetime">0:00</span>
                <span id="voicelabel" hidden>Transcribing…</span>
              </div>
              <button id="voicedone" class="round" type="button" aria-label="Done speaking"><svg class="symbol" viewBox="0 0 24 24" aria-hidden="true"><rect class="fill" x="7" y="7" width="10" height="10" rx="2.5"/></svg></button>
            </div>
          </div>
          <input id="pickmedia" type="file" accept="image/*,video/*" multiple hidden>
          <input id="pickcamera" type="file" accept="image/*,video/*" capture hidden>
          <input id="pickfiles" type="file" multiple hidden>
        </form>
        <section id="pair" hidden>
          <img class="pairicon" src="/icon.png" alt="">
          <h1>Pair this phone</h1>
          <p id="pairhow">Turn on The Kitty Litter on my phone in Settings on your Mac, and it shows a code. Scan it with your camera, or type it here.</p>
          <form id="pairform">
            <input id="code" autocomplete="one-time-code" autocapitalize="characters" autocorrect="off" spellcheck="false" placeholder="ABCD-EFGH" aria-label="Code">
            <button type="submit" class="go">Pair</button>
          </form>
          <p id="pairnote" role="status"></p>
        </section>
        </div>
        <dialog id="attachsheet" class="sheet" aria-label="Attach">
          <div class="grab" aria-hidden="true"></div>
          <div class="sheet-body">
            <div id="attachactions">
              <button id="attachmedia" class="attach-row" type="button">
                <span class="attach-well" aria-hidden="true"><svg class="symbol" viewBox="0 0 24 24"><rect x="3" y="4" width="18" height="16" rx="3"/><circle cx="8.5" cy="9.5" r="1.5"/><path d="M21 15l-4.5-4.5L9 18"/></svg></span>
                <span class="attach-copy"><span class="attach-title">Photos &amp; Videos</span><span class="attach-sub">From your library</span></span>
              </button>
              <button id="attachcamera" class="attach-row" type="button">
                <span class="attach-well" aria-hidden="true"><svg class="symbol" viewBox="0 0 24 24"><path d="M4 8a2 2 0 0 1 2-2h2.2l1.3-2h5l1.3 2H18a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2z"/><circle cx="12" cy="12.5" r="3.5"/></svg></span>
                <span class="attach-copy"><span class="attach-title">Take Photo or Video</span><span class="attach-sub">Use your camera</span></span>
              </button>
              <button id="attachfiles" class="attach-row" type="button">
                <span class="attach-well" aria-hidden="true"><svg class="symbol" viewBox="0 0 24 24"><path d="M4 7a2 2 0 0 1 2-2h4l2 2h6a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2z"/></svg></span>
                <span class="attach-copy"><span class="attach-title">Choose Files</span><span class="attach-sub">PDFs, docs, code, and more</span></span>
              </button>
            </div>
          </div>
        </dialog>
        <dialog id="linksheet" class="sheet" aria-labelledby="linktitle">
          <div class="grab" aria-hidden="true"></div>
          <div class="sheet-body">
            <p id="linktitle"></p>
            <p id="linkaddress"></p>
            <div class="buttons">
              <button id="linkcancel" type="button" autofocus>Cancel</button>
              <button id="linkpreview" class="go" type="button" hidden>Preview</button>
              <a id="linkopen" class="go" target="_blank" rel="noopener noreferrer">Open</a>
              <button id="linkshow" class="go" type="button" hidden>Show</button>
            </div>
          </div>
        </dialog>
        <dialog id="reactsheet" class="sheet" aria-label="React">
          <div class="grab" aria-hidden="true"></div>
          <div id="marks"></div>
        </dialog>
        <dialog id="filesheet" class="sheet" aria-labelledby="filetitle">
          <div class="grab" aria-hidden="true"></div>
          <div class="file-head">
            <div class="file-titles">
              <h2 id="filetitle"></h2>
              <p id="filemeta"></p>
            </div>
            <button id="fileclose" type="button" aria-label="Close"><svg class="symbol" viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6 6 18"/></svg></button>
          </div>
          <div class="file-bar">
            <div id="filemodes" role="group" aria-label="View mode" hidden></div>
            <button id="filecopy" class="file-act" type="button" hidden>Copy</button>
            <button id="fileshare" class="file-act" type="button" hidden>Share</button>
          </div>
          <p id="filenotice" role="status" hidden></p>
          <div id="filebody"></div>
        </dialog>
        </body>
        </html>
        """
}
