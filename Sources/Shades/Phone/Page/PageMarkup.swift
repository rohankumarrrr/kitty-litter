enum PageMarkup {
    static let html = """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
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
        <header id="top">
          <nav id="bar">
            <button id="back" type="button" hidden><svg class="symbol" viewBox="0 0 24 24" aria-hidden="true"><path d="M15 4l-8 8 8 8"/></svg><span id="backtitle"></span></button>
            <p id="bartitle" aria-hidden="true"></p>
            <div id="actions">
              <button id="unread" class="symbolic" type="button" hidden><svg class="symbol" viewBox="0 0 24 24" aria-hidden="true"><path d="M13 5H4a1 1 0 0 0-1 1v12a1 1 0 0 0 1 1h16a1 1 0 0 0 1-1v-7"/><path d="M3 7l9 6 3-2"/><circle class="fill" cx="19" cy="5" r="3"/></svg><span class="unseen">Mark unread</span></button>
              <button id="read" class="symbolic" type="button" hidden><svg class="symbol" viewBox="0 0 24 24" aria-hidden="true"><path d="M3 10l9-6 9 6v9a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1z"/><path d="M3 10l9 6 9-6"/></svg><span class="unseen">Mark as read</span></button>
              <button id="find" class="symbolic" type="button" hidden><svg class="symbol" viewBox="0 0 24 24" aria-hidden="true"><circle cx="10.5" cy="10.5" r="6.5"/><path d="M15.5 15.5 21 21"/></svg><span class="unseen">Search</span></button>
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
        <div id="head" hidden>
          <span id="headcat" class="tile" hidden></span>
          <div id="names">
            <h1 id="title">The Kitty Litter</h1>
            <p id="subtitle"></p>
            <button id="link" type="button" hidden></button>
            <button id="t3" type="button" hidden>Open in T3</button>
            <button id="backlog" type="button" hidden></button>
          </div>
        </div>
        <div id="notify" class="lit" hidden>
          <p id="notifytext"></p>
          <button id="notifybutton" class="go" type="button" hidden>Turn on</button>
        </div>
        <main id="rows"></main>
        <main id="found" hidden></main>
        <form id="box" hidden>
          <label id="label" for="words"></label>
          <div id="attached" hidden></div>
          <div class="field">
            <button id="attach" class="symbolic" type="button" aria-label="Add a photo or file"><svg class="symbol" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 5v14M5 12h14"/></svg></button>
            <div class="entry">
              <textarea id="words" rows="1"></textarea>
              <button id="send" type="submit"><span class="disc"><svg class="symbol" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 19V5M6 11l6-6 6 6"/></svg></span><span class="unseen">Send</span></button>
            </div>
          </div>
          <input id="pick" type="file" accept="image/*,application/pdf" multiple hidden>
          <label id="alsolabel" hidden><input type="checkbox" id="also"> <span id="alsotext"></span></label>
        </form>
        <dialog id="linksheet" class="sheet" aria-labelledby="linktitle">
          <p id="linktitle"></p>
          <p id="linkaddress"></p>
          <div class="buttons">
            <button id="linkcancel" type="button" autofocus>Cancel</button>
            <a id="linkopen" class="go" target="_blank" rel="noopener noreferrer">Open</a>
            <button id="linkshow" class="go" type="button" hidden>Show</button>
          </div>
        </dialog>
        <dialog id="reactsheet" class="sheet" aria-label="React">
          <div id="marks"></div>
        </dialog>
        <section id="pair" hidden>
          <h1>Pair this phone</h1>
          <p id="pairhow">Turn on The Kitty Litter on my phone in Settings on your Mac, and it shows a code. Scan it with your camera, or type it here.</p>
          <form id="pairform">
            <input id="code" autocomplete="one-time-code" autocapitalize="characters" autocorrect="off" spellcheck="false" placeholder="ABCD-EFGH" aria-label="Code">
            <button type="submit" class="go">Pair</button>
          </form>
          <p id="pairnote" role="status"></p>
        </section>
        </body>
        </html>
        """
}
