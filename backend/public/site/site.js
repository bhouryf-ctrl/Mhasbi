(() => {
  const $ = s => document.querySelector(s), $$ = s => [...document.querySelectorAll(s)];
  const calm = matchMedia('(prefers-reduced-motion: reduce)').matches;
  const C = { n: '#14163a', y: '#ffc21a', t: '#ff6440', p: '#ffa3cb', g: '#1fc08a', b: '#2947e8', l: '#b8a4ff', m: '#c4f3dc', w: '#ffffff' };

  // Formes d'un carreau : huit rayons, pour que toutes se transforment entre elles
  const R = (a, b, c, d, e = a, f = b, g = c, h = d) => `${a}% ${b}% ${c}% ${d}% / ${e}% ${f}% ${g}% ${h}%`;
  const S = { '#': R(0, 0, 0, 0), a: R(100, 0, 0, 0), b: R(0, 100, 0, 0), c: R(0, 0, 100, 0), d: R(0, 0, 0, 100), o: R(50, 50, 50, 50), '(': R(100, 0, 0, 100, 50, 0, 0, 50), ')': R(0, 100, 100, 0, 0, 50, 50, 0), '^': R(50, 50, 0, 0, 100, 100, 0, 0), v: R(0, 0, 50, 50, 0, 0, 100, 100), l: R(0, 100, 0, 100), k: R(100, 0, 100, 0) };

  // Dessins : une grille de formes, une grille de couleurs
  const bars = [2, 3, 3, 5, 4, 6, 7, 8], bc = 'ntbngtpb';
  const pics = [
    ['..k..k.. ..l..l.. ######.. ######b. ######c. d####c.. .d##c... (######)', '..w..y.. ..y..w.. wwwwww.. yyyyyyn. nnnnnnn. wwwwww.. .wwww... nnnnnnnn'],
    ['...##... ...##... ..ab##.. ..dc##.. .##ab##. .##dc##. ab##ab## dc##dc##', '...yy... ...yy... ..ttww.. ..ttww.. .nnyypp. .nnyypp. wwbbttnn wwbbttnn'],
    ['...ab... ...dc... ..a##b.. ()####() ab####ab ######## ######## ########', '...nn... ...nn... ..yyyy.. ttyyyybb wwyyyypp wwynnypp wwyyyypp wwyyyypp'],
    ['...()... ..a##b.. .a#oo#b. ^#o##o#^ v#o##o#v .d#oo#c. ..d##c.. ...()...', '...nn... ..wwww.. .wwttww. nwtyytwn nwtyytwn .wwttww. ..wwww.. ...nn...'],
    [[0, 1, 2, 3, 4, 5, 6, 7].map(r => bars.map(h => 8 - r === h ? '^' : 8 - r < h ? '#' : '.').join('')).join(' '), [0, 1, 2, 3, 4, 5, 6, 7].map(() => bc).join(' ')],
    ['.a####b. .######. .######. .######. .######. .######. .######. .vvvvvv.', '.wwwwww. .wnnnww. .wwwwww. .wttwgw. .wwwwww. .wyyyyw. .wwwwww. .wwwwww.'],
    ['o.o.o..# .o.o..## o.o..### #...###. ##.###o. #####.o. .###.o.o o.#.o.o.', 't.p.g..y .b.l..yy p.g..yyy y...yyy. yy.yyyt. yyyyy.b. .yyy.g.p l.y.t.b.']
  ].map((p, i, a) => a[[2, 1, 0, 3, 4, 5, 6][i]]).map(([s, c]) => [s.replace(/ /g, ''), c.replace(/ /g, '')]);

  const build = host => { const a = []; for (let i = 0; i < 64; i++) { const e = document.createElement('i'), x = i % 8, y = i >> 3; e.style.setProperty('--d', calm ? 0 : Math.round(Math.hypot(x - 3.5, y - 3.5) * 55)); a.push(e); host.append(e); } return a; };
  const paint = (cells, [s, c], turn = 0) => cells.forEach((e, i) => {
    const q = s[i]; e.style.borderRadius = S[q] || S.o; if (C[c[i]]) e.style.backgroundColor = C[c[i]];
    e.style.transform = `rotate(${turn * 360 * ((i % 2) * 2 - 1)}deg) scale(${q === '.' ? 0 : 1})`;
  });

  // Mur de carreaux de l'accueil
  const hero = $('#hero'), tiles = [], pairs = ['ny', 'tp', 'gm', 'bl', 'yt', 'pn', 'lb', 'mg', 'wn', 'ng', 'pt', 'yb'];
  let seed = 11; const rnd = n => (seed = (seed * 16807) % 2147483647) % n;
  const wide = () => innerWidth > 900;
  const wall = () => {
    tiles.splice(0).forEach(t => t.remove()); hero.querySelector('.ar')?.remove(); seed = 11;
    const total = wide() ? 6 * 5 + 9 : 6 * 4 + 3;
    for (let i = 0; i < total; i++) {
      const b = document.createElement('div'), p = pairs[rnd(12)]; let r = rnd(4);
      b.className = 't k' + rnd(7); b.style.cssText = `--a:${C[p[0]]};--b:${C[p[1]]};--r:${r}`; b.append(document.createElement('i'));
      b.turn = () => b.style.setProperty('--r', ++r); b.onpointerenter = b.turn; b.onclick = b.turn; b.setAttribute('aria-hidden', 'true'); tiles.push(b); hero.append(b);
      if (i === total - (wide() ? 6 : 1) - 1) { const a = document.createElement('div'); a.className = 'ar'; a.lang = 'ar'; a.dir = 'rtl'; a.textContent = 'محاسبي'; hero.append(a); }
    }
  };
  wall(); let was = wide(); addEventListener('resize', () => { if (wide() !== was) { was = wide(); wall(); } });
  if (!calm) setInterval(() => { if (scrollY < innerHeight && !document.hidden) { const s = Math.floor(Math.random() * tiles.length); [0, 1, 5, 6].forEach((k, j) => setTimeout(() => tiles[s + k]?.turn(), j * 110)); } }, 1300);

  // Le métier change dans le titre
  const swap = $('#swap'), words = ['café', 'resto', 'salon', 'four', 'stock']; let w = 0;
  if (!calm) setInterval(() => { swap.className = 'swap out'; setTimeout(() => { swap.textContent = words[w = (w + 1) % 3]; swap.className = 'swap in'; }, 250); }, 2600);

  // Les services : le même mur se réorganise
  const cells = build($('#mosaic')), stage = $('.stage'), pin = $('.pin'), scenes = $$('.scene'), steps = $$('#steps button');
  const bg = { tomato: '#ff6440', green: '#1fc08a', lilac: '#b8a4ff', pink: '#ffa3cb', yellow: '#ffc21a', blue: '#2947e8' };
  let cur = -1;
  const clip = $('#clip'), paper = $('.paper'), bl = $$('.bl');
  const print = i => {
    bl.forEach((b, k) => { b.classList.toggle('now', k === i); });
    clip.style.height = (!wide() || i === 5 ? paper.offsetHeight : bl[i].offsetTop + bl[i].offsetHeight + 16) + 'px';
  };
  addEventListener('resize', () => print(Math.max(0, cur))); document.fonts?.ready.then(() => print(Math.max(0, cur)));
  const go = i => {
    if (i === cur) return; cur = i; paint(cells, pics[i], i % 2 ? .5 : 0);
    scenes.forEach((s, k) => s.classList.toggle('on', k === i)); steps.forEach((s, k) => s.setAttribute('aria-current', k === i));
    pin.style.backgroundColor = bg[scenes[i].dataset.c]; pin.classList.toggle('dark', i === 5); print(i);
  };
  const span = () => stage.offsetHeight - pin.offsetHeight;
  const track = () => { const y = -stage.getBoundingClientRect().top + pin.offsetTop * 0 + 72; go(Math.max(0, Math.min(5, Math.floor(y / span() * 6)))); };
  addEventListener('scroll', track, { passive: true }); track();
  steps.forEach((b, i) => b.onclick = () => scrollTo({ top: stage.offsetTop - 72 + span() * (i + .4) / 6 }));

  // Dernier dessin : le compte est juste
  const last = build($('#last')); paint(last, [pics[6][0].replace(/[^x]/g, '.'), pics[6][1]]);
  new IntersectionObserver((e, o) => { if (e[0].isIntersecting) { paint(last, pics[6]); o.disconnect(); } }, { threshold: .35 }).observe($('#last'));

  // Tarifs par métier (source : docs/FONCTIONS_PAR_ACTIVITE.md, partie 4)
  const T = [['Café', [29, 59, 99], '#ff6440', '##b##c(#)'], ['Restaurant, fast-food', [0, 79, 129], '#1fc08a', 'a^b(o)dvc'], ['Salon de thé', [29, 69, 109], '#ffa3cb', '.k.a#bdvc'], ['Boulangerie, pâtisserie', [29, 59, 99], '#ffc21a', 'a#b#o#a.b'], ['Épicerie', [29, 69, 99], '#b8a4ff', '#o#ab#dc#'], ['Boutique', [29, 69, 99], '#c4f3dc', 'a^b######']];
  const F = [['Essentiel', ['Stock, factures, fournisseurs', 'Carte par QR code', 'Comptage des ventes', 'Export comptable']], ['Pro', ["Tout l'Essentiel", '100 photos lues par mois', 'Caisse et anti-fuite', 'Comptabilité et trésorerie', 'Analyses, résumé WhatsApp']], ['Premium', ['Tout le Pro', '200 photos lues par mois', 'Planning et présence', 'Paie', 'Anti-fuite par équipe']]];
  const el = (n, c, x) => { const e = document.createElement(n); if (c) e.className = c; if (x !== undefined) e.textContent = x; return e; };
  let t = 0, y = 0; const trades = $('#trades'), plans = $('#plans'), sw = $$('.switch button');
  const draw = () => {
    [...trades.children].forEach((b, i) => b.setAttribute('aria-pressed', i === t)); sw.forEach(b => b.setAttribute('aria-pressed', +b.dataset.y === y));
    plans.replaceChildren(...F.flatMap(([n, li], i) => {
      const p = T[t][1][i]; if (!p) return []; let items = li;
      if (!i && (t === 3 || t === 5)) items = ['Caisse au comptoir', ...li];
      if (i === 1 && !T[t][1][0]) items = ['Stock, factures, fournisseurs', 'Tables et réservations', ...li.slice(1)];
      const c = el('div', 'plan'), ul = el('ul'), a = el('a', 'cta', 'Commencer'); items.forEach(x => ul.append(el('li', '', x))); a.href = '/app/'; a.setAttribute('aria-label', 'Commencer avec ' + n); c.style.animationDelay = i * 70 + 'ms';
      c.append(el('h3', '', n), el('p', 'num', y ? p * 10 : p), el('p', 'per', y ? 'dinars par an' : 'dinars par mois'), ul, a); return [c];
    }));
  };
  T.forEach(([n, , c, m], i) => {
    const b = el('button'), g = el('span', 'mini'); b.style.setProperty('--c', c);
    [...m].forEach(q => { const e = el('i'); e.style.borderRadius = S[q] || 0; if (q === '.') e.style.visibility = 'hidden'; g.append(e); });
    b.append(g, el('span', '', n)); b.onclick = () => { t = i; draw(); }; trades.append(b);
  });
  sw.forEach(b => b.onclick = () => { y = +b.dataset.y; draw(); }); draw();
})();
