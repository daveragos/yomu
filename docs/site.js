// Yomu's website. No tracking and no cookies; the only request it makes on
// its own is to GitHub, to find the releases.
(function () {
  'use strict';

  var root = document.documentElement;
  var os = root.getAttribute('data-os') || 'other';
  var $ = function (sel, ctx) { return (ctx || document).querySelector(sel); };
  var $$ = function (sel, ctx) { return Array.prototype.slice.call((ctx || document).querySelectorAll(sel)); };
  var ICONS = 'assets/icons.svg';

  function store(kind, key, value) {
    try {
      var s = window[kind];
      if (value === undefined) return s.getItem(key);
      s.setItem(key, value);
    } catch (e) {}
    return null;
  }

  // A small seeded random, so the drawings look the same on every visit.
  function seeded(seed) {
    var a = seed >>> 0;
    return function () {
      a = (a + 0x6D2B79F5) >>> 0;
      var t = a;
      t = Math.imul(t ^ (t >>> 15), t | 1);
      t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }

  // ── Theme ──────────────────────────────────────────────────────────────

  var THEME_BG = { light: '#F5F5F2', dark: '#0A0B0E' };

  function applyTheme(theme, remember) {
    root.setAttribute('data-theme', theme);
    if (remember) store('localStorage', 'yomu-theme', theme);
    var meta = $('meta[name="theme-color"]');
    if (meta) meta.setAttribute('content', THEME_BG[theme]);
    var next = theme === 'dark' ? 'light' : 'dark';
    $$('[data-theme-cycle]').forEach(function (btn) {
      btn.setAttribute('aria-label', 'Switch to ' + next + ' theme');
    });
  }
  applyTheme(root.getAttribute('data-theme') || 'dark', false);

  $$('[data-theme-cycle]').forEach(function (btn) {
    btn.addEventListener('click', function () {
      applyTheme(root.getAttribute('data-theme') === 'dark' ? 'light' : 'dark', true);
    });
  });
  if (window.matchMedia) {
    var light = matchMedia('(prefers-color-scheme: light)');
    var follow = function (e) {
      if (!store('localStorage', 'yomu-theme')) applyTheme(e.matches ? 'light' : 'dark', false);
    };
    if (light.addEventListener) light.addEventListener('change', follow);
    else if (light.addListener) light.addListener(follow);
  }

  // ── Header ─────────────────────────────────────────────────────────────

  var nav = $('[data-nav]');
  if (nav) {
    var onScroll = function () { nav.classList.toggle('scrolled', window.scrollY > 8); };
    window.addEventListener('scroll', onScroll, { passive: true });
    onScroll();

    var menu = $('[data-menu]', nav);
    var setMenu = function (open) {
      nav.classList.toggle('open', open);
      if (menu) {
        menu.setAttribute('aria-expanded', String(open));
        menu.setAttribute('aria-label', open ? 'Close menu' : 'Open menu');
      }
    };
    if (menu) menu.addEventListener('click', function () { setMenu(!nav.classList.contains('open')); });
    $$('.nav-links a', nav).forEach(function (a) { a.addEventListener('click', function () { setMenu(false); }); });
    document.addEventListener('keydown', function (e) { if (e.key === 'Escape') setMenu(false); });
  }

  $$('[data-year]').forEach(function (el) { el.textContent = String(new Date().getFullYear()); });

  // ── Reveal on scroll ───────────────────────────────────────────────────

  var reveals = $$('.reveal');
  if ('IntersectionObserver' in window) {
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (e) {
        if (e.isIntersecting) { e.target.classList.add('in'); io.unobserve(e.target); }
      });
    }, { rootMargin: '0px 0px -8% 0px', threshold: 0.08 });
    reveals.forEach(function (el) { io.observe(el); });
  } else {
    reveals.forEach(function (el) { el.classList.add('in'); });
  }

  // ── Drawings: waveforms and activity graphs ────────────────────────────

  $$('[data-wave]').forEach(function (el) {
    var n = parseInt(el.getAttribute('data-wave'), 10) || 30;
    var rnd = seeded(parseInt(el.getAttribute('data-seed'), 10) || 11);
    var html = '';
    for (var i = 0; i < n; i++) {
      var shape = 0.45 + 0.35 * Math.sin(i / n * Math.PI) + 0.2 * Math.sin(i * 0.9);
      var h = Math.max(0.18, Math.min(1, shape * (0.55 + rnd() * 0.6)));
      html += '<i style="height:' + Math.round(h * 100) + '%"></i>';
    }
    el.innerHTML = html;
  });

  $$('[data-graph]').forEach(function (el) {
    var weeks = parseInt(el.getAttribute('data-graph'), 10) || 20;
    var rnd = seeded(parseInt(el.getAttribute('data-seed'), 10) || 5);
    var days = weeks * 7, html = '';
    for (var d = 0; d < days; d++) {
      var recent = d / days;                 // reading picks up over time
      var streak = d >= days - 12;           // the last twelve days, every day
      var r = rnd();
      var level = 0;
      if (streak || r < 0.25 + recent * 0.5) {
        var v = rnd() * (0.6 + recent);
        level = v > 1.05 ? 4 : v > 0.75 ? 3 : v > 0.4 ? 2 : 1;
      }
      html += '<i' + (level ? ' class="g' + level + '"' : '') + '></i>';
    }
    el.innerHTML = html;
  });

  // ── The voice notes play (a drawing of playing: there's no sound) ──────

  function playIcon(btn, playing) {
    var use = $('use', btn);
    if (use) use.setAttribute('href', ICONS + '#i-' + (playing ? 'pause' : 'play'));
  }

  $$('.voice-chip').forEach(function (chip) {
    var bars = $$('.wave i', chip);
    var time = $('.vc-time', chip);
    var btn = $('.vc-play', chip);
    var total = 14, timer = null, start = 0, done = 0;
    var label = time ? time.textContent : '';

    function frame() {
      var t = Math.min(total, done + (Date.now() - start) / 1000);
      var lit = Math.round(t / total * bars.length);
      bars.forEach(function (b, i) { b.classList.toggle('on', i < lit); });
      if (time) time.textContent = '0:' + String(Math.floor(t)).padStart(2, '0');
      if (t >= total) { stop(true); return; }
      timer = requestAnimationFrame(frame);
    }
    function stop(ended) {
      cancelAnimationFrame(timer); timer = null;
      chip.classList.remove('playing'); playIcon(btn, false);
      if (ended) {
        done = 0;
        setTimeout(function () {
          if (timer) return;
          bars.forEach(function (b) { b.classList.remove('on'); });
          if (time) time.textContent = label;
        }, 900);
      }
    }
    chip.addEventListener('click', function () {
      if (timer) {
        done += (Date.now() - start) / 1000;
        stop(false);
      } else {
        start = Date.now(); chip.classList.add('playing'); playIcon(btn, true);
        timer = requestAnimationFrame(frame);
      }
    });
  });

  // ── Reading: try the page colours ──────────────────────────────────────

  var sample = $('[data-paper-sample]');
  $$('[data-paper]').forEach(function (b) {
    b.addEventListener('click', function () {
      $$('[data-paper]').forEach(function (x) { x.classList.toggle('is-on', x === b); });
      if (sample) sample.className = sample.className.replace(/\bp-\w+/, 'p-' + b.getAttribute('data-paper'));
    });
  });

  // ── Changelog: earlier versions ────────────────────────────────────────

  var changelog = $('[data-changelog]');
  var showOlder = $('[data-show-older]');
  if (showOlder && changelog) {
    if (!$('.release.older', changelog)) showOlder.hidden = true;
    showOlder.addEventListener('click', function () { changelog.classList.add('show-all'); });
  }

  // ── Your device ────────────────────────────────────────────────────────

  var card = $('[data-os-card="' + os + '"]');
  if (card) {
    card.classList.add('is-you');
    var tag = document.createElement('span');
    tag.className = 'you-tag';
    tag.textContent = 'Your device';
    $('.dl-head', card).appendChild(tag);
  }

  var HERO = {
    android: { label: 'Other platforms', href: '#download', key: 'apk', ready: 'Download for Android' },
    ios: { label: 'Get it for iPhone', href: '#dl-ios', key: 'ipa' },
    mac: { label: 'Get it for Mac', href: '#dl-mac', key: 'dmg', ready: 'Download for Mac' },
    linux: { label: 'Get it for Linux', href: '#dl-linux', key: 'deb', ready: 'Download for Linux' }
  };
  var hero = HERO[os];
  var heroBtn = $('[data-hero-download]');
  function applyHero(files) {
    if (!hero || !heroBtn) return;
    var f = hero.key && files && files[hero.key];
    var ready = !!(f && hero.ready);
    heroBtn.href = ready ? f.url : hero.href;
    heroBtn.classList.toggle('btn-primary', ready);
    heroBtn.classList.toggle('btn-ghost', !ready);
    $('[data-hero-label]', heroBtn).textContent = ready ? hero.ready : hero.label;
  }
  applyHero(null);

  // ── Releases ───────────────────────────────────────────────────────────
  // Downloads and the changelog fill in from GitHub Releases, so publishing a
  // release there is all a new version needs. GitHub allows 60 lookups an hour
  // per address; anyone over that keeps what's written in the page.

  var REPO = 'daveragos/yomu';
  var PATTERNS = {
    apk: [/universal.*\.apk$/i, /arm64-v8a.*\.apk$/i, /\.apk$/i],
    ipa: [/\.ipa$/i],
    dmg: [/\.dmg$/i],
    deb: [/amd64.*\.deb$/i, /\.deb$/i],
    tar: [/linux.*\.tar\.gz$/i, /\.tar\.gz$/i]
  };

  function versionOf(tag) { return String(tag || '').replace(/^v/i, ''); }
  function compare(a, b) {
    var x = a.split(/[.+-]/), y = b.split(/[.+-]/);
    for (var i = 0; i < 3; i++) {
      var d = (parseInt(x[i], 10) || 0) - (parseInt(y[i], 10) || 0);
      if (d) return d;
    }
    return 0;
  }
  function megabytes(bytes) { return Math.round(bytes / 1e6) + ' MB'; }
  function monthYear(iso) {
    try { return new Date(iso).toLocaleDateString('en', { month: 'long', day: 'numeric', year: 'numeric' }); }
    catch (e) { return iso.slice(0, 10); }
  }
  function esc(s) {
    return String(s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }
  function inline(s) {
    return esc(s)
      .replace(/\*\*(.+?)\*\*/g, '<b>$1</b>')
      .replace(/`([^`]+)`/g, '<code>$1</code>');
  }

  function filesOf(release) {
    var files = {};
    Object.keys(PATTERNS).forEach(function (key) {
      PATTERNS[key].some(function (re) {
        var hit = release.assets.filter(function (a) { return re.test(a.name) && !/source/i.test(a.name); })[0];
        if (hit) files[key] = { name: hit.name, url: hit.browser_download_url, size: hit.size };
        return !!hit;
      });
    });
    return files;
  }

  function applyDownloads(release) {
    var files = filesOf(release);
    $$('[data-dl]').forEach(function (a) {
      var f = files[a.getAttribute('data-dl')];
      if (!f) return;
      a.href = f.url;
      a.hidden = false;
    });
    $$('[data-size]').forEach(function (el) {
      var f = files[el.getAttribute('data-size')];
      if (f && f.size) el.textContent = megabytes(f.size);
    });
    $$('[data-soon]').forEach(function (el) {
      if (files[el.getAttribute('data-soon')]) el.hidden = true;
    });
    $$('[data-release-link]').forEach(function (a) { a.href = release.html_url; a.hidden = false; });
    $$('[data-latest-version]').forEach(function (el) { el.textContent = versionOf(release.tag_name); });
    applyHero(files);
  }

  // Release notes in Markdown, read simply: headings, bullets and paragraphs.
  function notesHtml(body) {
    var out = '', list = false;
    String(body || '').split(/\r?\n/).forEach(function (line) {
      var bullet = line.match(/^\s*[-*]\s+(.*)/);
      if (bullet) {
        if (!list) { out += '<ul>'; list = true; }
        out += '<li>' + inline(bullet[1]) + '</li>';
        return;
      }
      if (list) { out += '</ul>'; list = false; }
      var head = line.match(/^#{1,4}\s+(.*)/);
      if (head) out += '<p><b>' + inline(head[1]) + '</b></p>';
      else if (line.trim()) out += '<p>' + inline(line) + '</p>';
    });
    if (list) out += '</ul>';
    return out;
  }

  function releaseItem(r, version) {
    var li = document.createElement('li');
    li.className = 'release';
    li.setAttribute('data-version', version);
    var title = r.name && r.name.indexOf(version) === -1 ? '<h3>' + esc(r.name) + '</h3>' : '';
    li.innerHTML =
      '<div class="rel-meta"><span class="rel-version">' + esc(version) + '</span>' +
      '<time datetime="' + esc(r.published_at) + '">' + esc(monthYear(r.published_at)) + '</time>' +
      '<a href="' + esc(r.html_url) + '" rel="noopener">On GitHub</a></div>' +
      '<div class="rel-body">' + title + (notesHtml(r.body) || '<p>Fixes and improvements.</p>') + '</div>';
    return li;
  }

  function applyChangelog(releases) {
    if (!changelog) return;
    var latest = releases[0] && versionOf(releases[0].tag_name);
    releases.slice().reverse().forEach(function (r) {
      var v = versionOf(r.tag_name);
      var li = $('.release[data-version="' + v + '"]', changelog);
      if (li) {
        // Written in the page already: date it and link it.
        if (li.hasAttribute('data-upcoming')) {
          li.removeAttribute('data-upcoming');
          var status = $('[data-rel-status]', li);
          if (status) status.remove();
        }
        var time = $('time', li);
        if (!time) { time = document.createElement('time'); $('.rel-meta', li).appendChild(time); }
        time.textContent = monthYear(r.published_at);
        time.setAttribute('datetime', r.published_at);
        if (!$('.rel-meta a', li)) {
          var a = document.createElement('a');
          a.href = r.html_url; a.rel = 'noopener'; a.textContent = 'On GitHub';
          $('.rel-meta', li).appendChild(a);
        }
        return;
      }
      // Newer than the page: add it in order.
      var item = releaseItem(r, v);
      var after = $$('.release', changelog).filter(function (x) {
        return compare(x.getAttribute('data-version'), v) < 0;
      })[0];
      changelog.insertBefore(item, after || null);
    });
    // An upcoming version that a newer release has overtaken has shipped under that name.
    $$('.release[data-upcoming]', changelog).forEach(function (li) {
      if (latest && compare(li.getAttribute('data-version'), latest) <= 0) li.remove();
    });
    var first = $('.release:not([data-upcoming])', changelog);
    if (first && latest && first.getAttribute('data-version') === latest && !$('.badge', first)) {
      var badge = document.createElement('span');
      badge.className = 'badge live';
      badge.textContent = 'Latest';
      $('.rel-version', first).insertAdjacentElement('afterend', badge);
    }
  }

  function useReleases(list) {
    var releases = (list || []).filter(function (r) { return r && r.tag_name && !r.draft && !r.prerelease; });
    if (!releases.length) return;
    releases.sort(function (a, b) { return compare(versionOf(b.tag_name), versionOf(a.tag_name)); });
    applyDownloads(releases[0]);
    applyChangelog(releases);
  }

  var CACHE = 'yomu-releases';
  var cached = null;
  try { cached = JSON.parse(store('sessionStorage', CACHE) || 'null'); } catch (e) {}
  var wantsReleases = !!(changelog || $('[data-dl]'));
  if (!wantsReleases) {
    // Nothing on this page to fill in.
  } else if (cached && Date.now() - cached.at < 30 * 60 * 1000) {
    useReleases(cached.list);
  } else if (window.fetch) {
    fetch('https://api.github.com/repos/' + REPO + '/releases?per_page=30', { headers: { Accept: 'application/vnd.github+json' } })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (list) {
        if (!Array.isArray(list)) return;
        var slim = list.map(function (r) {
          return {
            tag_name: r.tag_name, name: r.name, body: r.body, html_url: r.html_url,
            published_at: r.published_at, draft: r.draft, prerelease: r.prerelease,
            assets: (r.assets || []).map(function (a) { return { name: a.name, browser_download_url: a.browser_download_url, size: a.size }; })
          };
        });
        store('sessionStorage', CACHE, JSON.stringify({ at: Date.now(), list: slim }));
        useReleases(slim);
      })
      .catch(function () {});
  }
})();
