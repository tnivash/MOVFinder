// Runs in every frame. Reports video addresses back to the app.
(function () {
  if (window.__videoFinder) return;
  window.__videoFinder = true;

  var sent = new Set();
  var filePattern = /\.(mp4|m4v|mov|webm|mkv|m3u8|mpd)(\?|#|$)/i;

  function report(raw, hint) {
    if (!raw || typeof raw !== 'string') return;
    var url;
    try { url = new URL(raw, document.baseURI).href; } catch (e) { return; }
    if (!/^https?:/i.test(url)) return;
    if (hint === 'link' && !filePattern.test(url)) return;
    var key = hint + ' ' + url;
    if (sent.has(key)) return;
    sent.add(key);
    try { window.webkit.messageHandlers.video.postMessage({ url: url, hint: hint }); } catch (e) {}
  }

  function checkType(url, type) {
    if (!type) return report(url, 'link');
    if (/mpegurl/i.test(type)) return report(url, 'hls');
    if (/^video\/(?!mp2t|iso\.segment)/i.test(type)) return report(url, 'media');
    report(url, 'link');
  }

  function scan() {
    document.querySelectorAll('video').forEach(function (v) {
      report(v.currentSrc, 'player');
      report(v.getAttribute('src'), 'player');
      v.querySelectorAll('source').forEach(function (s) {
        var src = s.getAttribute('src');
        report(src, /mpegurl/i.test(s.type) ? 'hls' : 'player');
      });
    });
    document.querySelectorAll(
      'meta[property^="og:video"], meta[name="twitter:player:stream"], [itemprop="contentUrl"]'
    ).forEach(function (m) { report(m.content || m.getAttribute('href'), 'link'); });
    document.querySelectorAll('a[href]').forEach(function (a) { report(a.href, 'link'); });
    // Player setup code often holds the address as a quoted string.
    document.querySelectorAll('script:not([src])').forEach(function (s) {
      var text = (s.textContent || '').replace(/\\\//g, '/').replace(/\\u0026/g, '&');
      var found = text.match(/https?:\/\/[^"'\s<>\\]+\.(mp4|m3u8|webm|mov)(\?[^"'\s<>\\]*)?/gi);
      if (found) found.forEach(function (u) { report(u, 'link'); });
    });
    if (window.performance) {
      performance.getEntriesByType('resource').forEach(function (e) { report(e.name, 'link'); });
    }
  }

  // For the first seconds of a page, start its player so the video address appears.
  var started = Date.now();
  var clicked = new WeakSet();
  var playButtons = [
    '.vjs-big-play-button', '.jw-icon-display', '.jw-display-icon-container',
    '.plyr__control--overlaid', '.fp-play', '.mejs__overlay-button', '.ytp-large-play-button',
    '.play-button', '.btn-play', '#play-button',
    'button[aria-label^="play" i]', '[role="button"][aria-label^="play" i]'
  ].join(',');

  function autoPlay() {
    if (Date.now() - started > 20000) return;
    if (/(^|\.)duckduckgo\.com$/i.test(location.hostname)) return;
    document.querySelectorAll('video').forEach(function (v) {
      v.muted = true;
      if (v.paused) {
        var result = v.play();
        if (result) result.catch(function () {});
      }
    });
    document.querySelectorAll(playButtons).forEach(function (button) {
      // Never follow a link: those usually lead to ads.
      var link = button.closest('a[href]');
      if (clicked.has(button) || (link && !/^(#|javascript:)/i.test(link.getAttribute('href')))) return;
      clicked.add(button);
      button.click();
    });
  }

  var originalFetch = window.fetch;
  if (originalFetch) {
    window.fetch = function () {
      return originalFetch.apply(this, arguments).then(function (response) {
        checkType(response.url, response.headers.get('content-type'));
        return response;
      });
    };
  }

  var originalOpen = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function () {
    this.addEventListener('load', function () {
      checkType(this.responseURL, this.getResponseHeader('content-type'));
    });
    return originalOpen.apply(this, arguments);
  };

  ['loadstart', 'loadedmetadata', 'playing'].forEach(function (name) {
    document.addEventListener(name, scan, true);
  });
  document.addEventListener('DOMContentLoaded', scan);
  window.addEventListener('pageshow', function (e) { if (e.persisted) { sent.clear(); started = Date.now(); } scan(); });
  setInterval(function () { autoPlay(); scan(); }, 700);
})();
