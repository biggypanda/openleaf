/* OpenLeaf tanıtım sitesi: etkileşim ve animasyon.
   Yalnız transform ve opacity animasyonu. Hareketi azalt açıksa her şey son haliyle durur. */
(function () {
  'use strict';

  var doc = document.documentElement;
  var mm = function (q) { return window.matchMedia && window.matchMedia(q).matches; };
  var reduce = mm('(prefers-reduced-motion: reduce)');
  var small = mm('(max-width: 640px)');
  var fine = mm('(pointer: fine)');
  var G = window.gsap;
  var animate = !!G && !reduce;
  var $ = function (s, r) { return (r || document).querySelector(s); };
  var $$ = function (s, r) { return Array.prototype.slice.call((r || document).querySelectorAll(s)); };
  var store = {
    get: function (k) { try { return localStorage.getItem(k); } catch (e) { return null; } },
    set: function (k, v) { try { localStorage.setItem(k, v); } catch (e) {} }
  };

  /* ---------- Tema ---------- */
  var themeBtn = $('.theme');
  if (themeBtn) {
    themeBtn.addEventListener('click', function () {
      var cur = doc.getAttribute('data-theme') || (mm('(prefers-color-scheme: dark)') ? 'dark' : 'light');
      var next = cur === 'dark' ? 'light' : 'dark';
      doc.setAttribute('data-theme', next);
      store.set('ol-theme', next);
    });
  }

  /* ---------- Dil: seçimi hatırla, aynı bölümde kal ---------- */
  var anchors = ['top', 'how', 'write', 'pdf', 'tape', 'paper', 'move', 'extras', 'quiz', 'start'];
  function currentSection() {
    var line = window.innerHeight * 0.4, found = '';
    anchors.forEach(function (id) {
      var el = document.getElementById(id);
      if (el && el.getBoundingClientRect().top < line) found = id;
    });
    // Özellikler bölümündeyken ekranda açık olan sahne esas alınır
    var on = document.querySelector('.chapter.is-on');
    if (on && ['how', 'write', 'pdf', 'tape', 'paper', 'move'].indexOf(found) > -1) found = on.id;
    return found === 'top' ? '' : found;
  }
  $$('[data-lang]').forEach(function (a) {
    a.addEventListener('click', function () {
      store.set('ol-lang', a.getAttribute('data-lang'));
      if (document.body.getAttribute('data-page') !== 'home') return;
      var id = currentSection();
      a.setAttribute('href', a.getAttribute('href').split('#')[0] + (id ? '#' + id : ''));
    });
  });

  /* ---------- Bantlı sorular ---------- */
  var tapes = $$('.tape');
  var peelAll = $('.peel-all');
  function setTape(t, open) {
    t.setAttribute('aria-expanded', open ? 'true' : 'false');
    var q = t.getAttribute('aria-label').split(': ').slice(1).join(': ');
    t.setAttribute('aria-label', t.getAttribute(open ? 'data-hide' : 'data-show') + ': ' + q);
  }
  function syncPeelAll() {
    if (!peelAll) return;
    var anyCovered = tapes.some(function (t) { return t.getAttribute('aria-expanded') !== 'true'; });
    peelAll.textContent = peelAll.getAttribute(anyCovered ? 'data-show' : 'data-hide');
  }
  tapes.forEach(function (t) {
    t.addEventListener('click', function (e) {
      e.stopPropagation();
      setTape(t, t.getAttribute('aria-expanded') !== 'true');
      syncPeelAll();
    });
    // Açılmış kartın üstüne tıklayınca bant geri yapışır
    var item = t.closest('.qa-item');
    item.addEventListener('click', function (e) {
      if (t.getAttribute('aria-expanded') !== 'true' || e.target.closest('a')) return;
      if (window.getSelection && String(window.getSelection())) return;
      setTape(t, false);
      syncPeelAll();
    });
  });
  if (peelAll) {
    peelAll.addEventListener('click', function () {
      var open = tapes.some(function (t) { return t.getAttribute('aria-expanded') !== 'true'; });
      tapes.forEach(function (t, i) {
        if (animate && open) setTimeout(function () { setTape(t, true); }, i * 70);
        else setTape(t, open);
      });
      setTimeout(syncPeelAll, animate && open ? tapes.length * 70 : 0);
    });
  }

  if (document.body.getAttribute('data-page') !== 'home') { doc.classList.add('ready'); return; }

  /* ---------- Hareketsiz yol (GSAP yok ya da hareketi azalt) ---------- */
  if (!animate) doc.classList.add('static');

  if (G && window.ScrollTrigger) G.registerPlugin(window.ScrollTrigger);
  var ST = window.ScrollTrigger;

  /* Kırpılmış açılış: dış kutu bir yönden, iç metin öbür yönden gelir */
  function reveal(tl, el, dur, at, axis) {
    var inner = el.firstElementChild;
    var p = axis === 'y' ? 'yPercent' : 'xPercent';
    var a = {}; a[p] = -101;
    var b = {}; b[p] = 101;
    var to = { duration: dur, ease: axis === 'y' ? 'power3.out' : 'none' }; to[p] = 0;
    tl.fromTo(el, a, Object.assign({}, to), at);
    tl.fromTo(inner, b, Object.assign({}, to), at);
    return tl;
  }

  /* ---------- Açılış sahnesi ---------- */
  function hero() {
    var screen = $('.hero-device .screen');
    var words = $$('.hero-title .w');
    var copy = $$('.hero .lede, .hero .actions, .hero .fine');
    var device = $('.hero-device');
    var lines = $$('.hero-device .ink');
    var pencil = $('.hero-device .pencil');
    var hl = $('.hero-device .hl-mark');
    var sticky = $('.hero-device .sticky-note');

    if (!animate) { doc.classList.add('ready'); return; }

    G.set(words, { yPercent: 101 }); G.set(words.map(function (w) { return w.firstElementChild; }), { yPercent: -101 });
    G.set(copy, { opacity: 0, y: 18 });
    G.set(device, { opacity: 0, y: 60, rotation: -8 });
    lines.forEach(function (l) { var r = l.querySelector('.rv'); G.set(r, { xPercent: -101 }); G.set(r.firstElementChild, { xPercent: 101 }); });
    doc.classList.add('ready');

    var tl = G.timeline({ delay: 0.15 });
    words.forEach(function (w, i) { reveal(tl, w, 0.8, i * 0.07, 'y'); });
    tl.to(copy, { opacity: 1, y: 0, duration: 0.7, stagger: 0.08, ease: 'power2.out' }, 0.45);
    tl.to(device, { opacity: 1, y: 0, rotation: -4, duration: 1.1, ease: 'power3.out' }, 0.3);

    // Kalem satırları yazar
    var sr = screen.getBoundingClientRect();
    var pw = pencil.getBoundingClientRect().width || sr.width * 0.04;
    G.set(pencil, { x: sr.width * 0.5, y: sr.height * 0.9, rotation: -26, transformOrigin: '50% 0' });
    tl.to(pencil, { opacity: 1, duration: 0.3 }, 1.1);
    var t = 1.2;
    lines.forEach(function (l) {
      var r = l.getBoundingClientRect();
      var x0 = r.left - sr.left - pw / 2, y0 = r.top - sr.top + r.height * 0.78;
      var dur = Math.max(0.45, Math.min(1.4, r.width / sr.width * 2.6));
      tl.to(pencil, { x: x0, y: y0, duration: 0.28, ease: 'power2.inOut' }, t);
      t += 0.28;
      reveal(tl, l.querySelector('.rv'), dur, t, 'x');
      tl.to(pencil, { x: x0 + r.width, duration: dur, ease: 'none' }, t);
      tl.to(pencil, { y: '-=' + (sr.width * 0.004), duration: dur / 6, yoyo: true, repeat: 5, ease: 'sine.inOut' }, t);
      t += dur + 0.06;
    });
    // Fosforlu kalemle altını çiz, yapışkan not
    var hr = hl.getBoundingClientRect();
    tl.to(pencil, { x: hr.left - sr.left - pw / 2, y: hr.top - sr.top + hr.height * 0.6, duration: 0.3, ease: 'power2.inOut' }, t);
    tl.to(hl, { scaleX: 1, duration: 0.55, ease: 'power1.inOut' }, t + 0.3);
    tl.to(pencil, { x: '+=' + hr.width, duration: 0.55, ease: 'power1.inOut' }, t + 0.3);
    tl.to(pencil, { opacity: 0, y: '+=' + sr.height * 0.2, duration: 0.5, ease: 'power2.in' }, t + 1);
    tl.to(sticky, { opacity: 1, scale: 1, rotation: 3, duration: 0.6, ease: 'back.out(2)' }, t + 1.05);

    if (ST && !small) {
      G.to(device, { yPercent: -8, ease: 'none', scrollTrigger: { trigger: '.hero', start: 'top top', end: 'bottom top', scrub: true } });
    }
  }

  /* ---------- Kalemin izi (yalnız fare) ---------- */
  function doodle() {
    var cv = $('.doodle'), sheet = $('.hero-sheet');
    if (!cv || !animate || !fine || small) return;
    var ctx = cv.getContext('2d'), pts = [], raf = 0, color = '#24483F', dpr = 1;
    function size() {
      dpr = Math.min(window.devicePixelRatio || 1, 2);
      cv.width = sheet.clientWidth * dpr; cv.height = sheet.clientHeight * dpr;
      color = getComputedStyle(doc).getPropertyValue('--accent').trim() || color;
    }
    size();
    window.addEventListener('resize', size);
    themeBtn && themeBtn.addEventListener('click', function () { setTimeout(size, 0); });
    sheet.addEventListener('pointermove', function (e) {
      if (e.pointerType !== 'mouse') return;
      var r = sheet.getBoundingClientRect();
      pts.push({ x: (e.clientX - r.left) * dpr, y: (e.clientY - r.top) * dpr, t: performance.now() });
      if (!raf) raf = requestAnimationFrame(draw);
    });
    sheet.addEventListener('pointerleave', function () { pts.push(null); });
    var life = 900;
    function draw(now) {
      ctx.clearRect(0, 0, cv.width, cv.height);
      while (pts.length && (!pts[0] || now - pts[0].t > life)) pts.shift();
      ctx.lineCap = 'round'; ctx.lineJoin = 'round'; ctx.strokeStyle = color;
      for (var i = 1; i < pts.length; i++) {
        var a = pts[i - 1], b = pts[i];
        if (!a || !b) continue;
        var k = 1 - (now - b.t) / life;
        ctx.globalAlpha = Math.max(0, k) * 0.55;
        ctx.lineWidth = (1.2 + 1.6 * k) * dpr;
        ctx.beginPath(); ctx.moveTo(a.x, a.y); ctx.lineTo(b.x, b.y); ctx.stroke();
      }
      raf = pts.length ? requestAnimationFrame(draw) : 0;
      if (!raf) ctx.clearRect(0, 0, cv.width, cv.height);
    }
  }

  /* ---------- Özellik sahneleri ---------- */
  var builders = {
    write: function (s) {
      var tl = G.timeline({ repeat: -1, repeatDelay: 1.2, paused: true });
      var ms = $$('.math .rv', s), pal = $('.palette', s), dots = $$('.dot', s);
      tl.call(function () { dots.forEach(function (d, i) { d.classList.toggle('on', i === 0); }); }, null, 0);
      ms.forEach(function (m) { G.set(m, { xPercent: -101 }); G.set(m.firstElementChild, { xPercent: 101 }); });
      reveal(tl, ms[0], 1.1, 0.2, 'x');
      tl.fromTo(pal, { opacity: 0, scale: 0.8, y: -8 }, { opacity: 1, scale: 1, y: 0, duration: 0.3, ease: 'back.out(2)' }, 1.5);
      tl.call(function () { dots.forEach(function (d, i) { d.classList.toggle('on', i === 1); }); }, null, 2.0);
      tl.to(pal, { opacity: 0, scale: 0.9, duration: 0.2 }, 2.2);
      reveal(tl, ms[1], 1.3, 2.4, 'x');
      tl.call(function () { dots.forEach(function (d, i) { d.classList.toggle('on', i === 2); }); }, null, 3.8);
      reveal(tl, ms[2], 1.1, 4.0, 'x');
      tl.addLabel('hold', 5.2);
      tl.to(ms, { opacity: 0, duration: 0.4 }, 7.2);
      tl.set(ms, { opacity: 1 }, 7.7);
      return tl;
    },
    pdf: function (s) {
      var tl = G.timeline({ repeat: -1, repeatDelay: 0.8, paused: true });
      var s1 = $('.slide-1', s), circle = $('.circle .rv', s), note = $('.note .rv', s);
      G.set(s1, { rotationY: 0, transformPerspective: 1200 });
      reveal(tl, circle, 0.6, 0.3, 'x');
      reveal(tl, note, 0.8, 0.9, 'x');
      tl.addLabel('hold', 1.8);
      tl.to(s1, { rotationY: -160, duration: 1.1, ease: 'power2.inOut' }, 3.2);
      tl.to(s1, { opacity: 0, duration: 0.3 }, 4.0);
      tl.set(s1, { rotationY: 0 }, 6.2);
      tl.to(s1, { opacity: 1, duration: 0.4 }, 6.2);
      tl.set([circle, note], { xPercent: -101 }, 6.6);
      tl.set([circle.firstElementChild, note.firstElementChild], { xPercent: 101 }, 6.6);
      return tl;
    },
    tape: function (s) {
      var tl = G.timeline({ repeat: -1, repeatDelay: 0.6, paused: true });
      var bands = $$('.mtape', s), tap = $('.tap', s), page = $('.terms', s);
      tl.set(bands, { x: 0, rotation: 0, opacity: 0.96 }, 0);
      bands.forEach(function (b, i) {
        var at = 0.5 + i * 1.0;
        tl.call(function () {
          var pr = page.getBoundingClientRect(), br = b.getBoundingClientRect();
          G.set(tap, { x: br.left - pr.left + br.width * 0.12, y: br.top - pr.top - br.height * 0.05 });
        }, null, at);
        tl.fromTo(tap, { opacity: 0, scale: 1.4 }, { opacity: 1, scale: 1, duration: 0.25 }, at);
        tl.to(tap, { opacity: 0, duration: 0.25 }, at + 0.35);
        tl.to(b, { x: '+=30', y: -6, rotation: 8, opacity: 0, duration: 0.5, ease: 'power2.in' }, at + 0.3);
      });
      tl.addLabel('hold', 4.4);
      tl.to(bands, { x: 0, y: 0, rotation: 0, opacity: 0.96, duration: 0.5, stagger: 0.1, ease: 'power2.out' }, 6.4);
      return tl;
    },
    paper: function (s) {
      var tl = G.timeline({ repeat: -1, paused: true });
      var pp = $$('.pp', s), labels = $$('.pp-labels span', s);
      G.set(pp, { opacity: 0 }); G.set(labels, { opacity: 0 });
      pp.forEach(function (p, i) {
        var at = i * 1.4;
        tl.fromTo(p, { opacity: 0, y: 14 }, { opacity: 1, y: 0, duration: 0.35, ease: 'power2.out' }, at);
        tl.fromTo(labels[i], { opacity: 0, y: 6 }, { opacity: 1, y: 0, duration: 0.3 }, at + 0.1);
        if (i === 2) tl.addLabel('hold', at + 0.5);
        tl.to([p, labels[i]], { opacity: 0, duration: 0.3 }, at + 1.2);
      });
      return tl;
    },
    move: function (s) {
      var tl = G.timeline({ repeat: -1, repeatDelay: 0.8, paused: true });
      var zip = $('.zip', s), news = $$('.cv.new', s), toast = $('.toast', s);
      G.set(news, { opacity: 0, scale: 0.7 });
      tl.fromTo(zip, { opacity: 0, y: -30, scale: 0.9 }, { opacity: 1, y: 0, scale: 1, duration: 0.5, ease: 'back.out(1.6)' }, 0.3);
      tl.to(zip, { x: '-=40%', y: '+=60%', scale: 0.5, opacity: 0, duration: 0.6, ease: 'power2.in' }, 1.3);
      tl.to(news, { opacity: 1, scale: 1, duration: 0.45, stagger: 0.12, ease: 'back.out(1.8)' }, 1.8);
      tl.fromTo(toast, { opacity: 0, y: 14 }, { opacity: 1, y: 0, duration: 0.35 }, 2.4);
      tl.addLabel('hold', 2.9);
      tl.to(toast, { opacity: 0, duration: 0.3 }, 4.6);
      tl.to(news, { opacity: 0, scale: 0.7, duration: 0.3 }, 5.2);
      tl.set(zip, { x: 0, y: 0 }, 5.5);
      return tl;
    }
  };

  function scenes() {
    var chapters = $$('.chapter');
    var dots = $$('.stage-dots li');
    var tls = {}, active = '';
    if (!chapters.length) return;

    function show(id) {
      if (id === active) return;
      if (active && tls[active]) tls[active].pause();
      active = id;
      $$('.scene').forEach(function (s) { s.classList.toggle('on', s.getAttribute('data-scene') === id); });
      chapters.forEach(function (c) { c.classList.toggle('is-on', c.id === id); });
      dots.forEach(function (d) { d.classList.toggle('on', d.getAttribute('data-for') === id); });
      if (!G || !builders[id]) return;
      var s = $('.scene[data-scene="' + id + '"]');
      if (!tls[id]) tls[id] = builders[id](s);
      if (animate) tls[id].restart();
      else tls[id].seek('hold').pause();
    }
    // Sayfa ortasındaki çizgiye değen bölüm (bağlantıyla doğrudan gelince de doğru sahne açılsın)
    function pick() {
      var line = window.innerHeight * (small ? 0.58 : 0.5), id = chapters[0].id;
      chapters.forEach(function (c) { if (c.getBoundingClientRect().top < line) id = c.id; });
      show(id);
    }
    pick();
    window.addEventListener('load', pick);
    setTimeout(pick, 400);

    var ticking = false;
    window.addEventListener('scroll', function () {
      if (ticking) return;
      ticking = true;
      requestAnimationFrame(function () { ticking = false; pick(); });
    }, { passive: true });
    window.addEventListener('resize', pick);

    if (!('IntersectionObserver' in window)) return;

    // Ekran dışındayken sahneyi durdur
    var stage = $('.stage');
    new IntersectionObserver(function (entries) {
      var vis = entries[0].isIntersecting;
      if (!animate || !tls[active]) return;
      vis ? tls[active].play() : tls[active].pause();
    }).observe(stage);
  }

  /* ---------- Liste işaretleri ---------- */
  function checks() {
    var ticks = $$('.checks .tick-wrap');
    if (!animate || !ST || !ticks.length) return;
    G.set(ticks, { scale: 0, opacity: 0, transformOrigin: '7px 14px' });
    ST.batch($$('.checks li'), {
      start: 'top 85%', once: true,
      onEnter: function (els) {
        G.to(els.map(function (li) { return $('.tick-wrap', li); }), { scale: 1, opacity: 1, duration: 0.45, stagger: 0.12, ease: 'back.out(2.4)' });
      }
    });
  }

  /* ---------- Kapak yelpazesi ---------- */
  function covers() {
    var cs = $$('.cover');
    if (!animate || !ST || !cs.length) return;
    G.from(cs, {
      rotation: 0, y: 30, ease: 'none', stagger: 0.02,
      scrollTrigger: { trigger: '.covers', start: 'top 92%', end: 'top 40%', scrub: 0.6 }
    });
  }

  function start() {
    hero();
    doodle();
    scenes();
    checks();
    covers();
  }
  if (document.fonts && document.fonts.ready && animate) {
    // Yazı tipi gelmeden ölçülürse kalem yanlış yere gider
    var done = false, go = function () { if (!done) { done = true; start(); } };
    document.fonts.ready.then(go); setTimeout(go, 1200);
  } else start();
})();
