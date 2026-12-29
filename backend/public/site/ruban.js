/*
 * Le ruban de Mhasbi : une seule bande de papier, de la caisse jusqu'au bas de la page.
 *
 * La bande est une ligne d'échantillons ; chacun porte un angle. On additionne les angles pour
 * obtenir la forme : le papier se plie et s'enroule, mais ne s'étire et ne se coupe jamais.
 * L'unité de longueur est la largeur du ruban. Décor seulement : tous les textes utiles sont dans le HTML.
 */
(() => {
  const root = document.documentElement;

  /* ---------- La vente d'exemple : fonctionne aussi sans le ruban ---------- */

  const tnd = n => (n / 1000).toFixed(3).replace('.', ',');
  const LINES = [
    { name: 'Lait 1 L', add: '+8', detail: '8 briques', stock: 12000, show: v => (v / 1000).toFixed(1).replace('.', ',') + ' L' },
    { name: 'Eau 0,5 L', add: '+12', detail: '12 bouteilles', stock: 18, show: v => String(v) },
    { name: 'Café en grain', add: '+3 kg', detail: '3 paquets de 1 kg', stock: 5000, show: v => tnd(v) + ' kg' },
  ];
  const MENU = { express: { name: 'Express', price: 1200, uses: [[2, 14]] }, cappuccino: { name: 'Cappuccino', price: 2500, uses: [[2, 14], [0, 120]] }, eau: { name: 'Eau 0,5 L', price: 1000, uses: [[1, 1]] } };
  const sold = { express: 0, cappuccino: 0, eau: 0 };
  const left = i => LINES[i].stock - Object.entries(sold).reduce((t, [a, n]) => t + n * (MENU[a].uses.find(u => u[0] === i)?.[1] || 0), 0);
  const total = () => Object.entries(sold).reduce((t, [a, n]) => t + n * MENU[a].price, 0);
  const effect = document.querySelector('#effet'), out = document.querySelector('#total');
  let started = false, printed = () => {}, cleared = () => {};
  function sell(a) {
    if (sold[a] >= 9) { effect.textContent = 'Cet exemple s’arrête à 9. Commencez un nouveau ticket.'; return; }
    const uses = MENU[a].uses, old = uses.map(([i]) => left(i));
    sold[a]++;
    effect.textContent = 'En stock, ' + uses.map(([i], k) => `${LINES[i].name} : ${LINES[i].show(old[k])} → ${LINES[i].show(left(i))}`).join(', ') + '.';
    out.textContent = tnd(total()) + ' DT'; printed(a);
  }
  document.querySelectorAll('[data-article]').forEach(b => b.addEventListener('click', () => { started = true; sell(b.dataset.article); }));
  document.querySelector('#nouveau').addEventListener('click', () => {
    started = true; for (const k in sold) sold[k] = 0;
    out.textContent = '0,000 DT'; effect.textContent = 'Nouveau ticket. Touchez un article.'; cleared();
  });

  /* ---------- Les captures de l'application, en fond ---------- */

  const SHOTS = ['planning', 'stock', 'caisse', 'salle', 'ventes', 'bilan'].map(n => `/site/img/ecran-${n}.webp`);
  // Case du mur (colonne, ligne) : six écrans qui se répètent sans se toucher ; les cases 0 à 5 suivent les heures
  const shotAt = (c, r) => ((c % 3) + 3) % 3 + 3 * (((r + Math.floor(c / 3)) % 2 + 2) % 2);
  const picture = src => { const i = new Image(1440, 960); i.alt = ''; i.decoding = 'async'; i.src = src; return i; };
  // Elles attendent que la page soit affichée : elles ne retardent ni le texte ni la caisse
  const showScreens = async () => {
    await Promise.all(SHOTS.map(s => picture(s).decode().catch(() => {})));
    document.querySelector('.toile p').append(...Array.from({ length: 12 }, (_, i) => picture(SHOTS[shotAt(i % 3, i / 3 | 0)])));
    document.querySelectorAll('.heure').forEach((h, i) => h.style.setProperty('--ecran', `url(${SHOTS[i]})`));
    SHOTS.forEach((s, i) => root.style.setProperty(`--e${i}`, `url(${s})`));
    root.classList.add('ecrans');
  };
  document.readyState === 'complete' ? showScreens() : addEventListener('load', showScreens);

  /* ---------- Le ruban ---------- */

  if (!root.classList.contains('ruban')) return;
  const canvas = document.querySelector('#ruban');
  const gl = canvas.getContext('webgl2', { alpha: true, antialias: true, powerPreference: 'high-performance' });
  if (!gl) { root.classList.remove('ruban'); return; }
  canvas.addEventListener('webglcontextlost', () => root.classList.remove('ruban'));

  const { PI, sin, cos, sqrt, min, max, hypot, tan, abs, round } = Math;
  const RAD = PI / 180;
  const clamp = (x, a = 0, b = 1) => min(b, max(a, x));
  const lerp = (a, b, t) => a + (b - a) * t;
  const smooth = (a, b, x) => { const t = clamp((x - a) / (b - a)); return t * t * (3 - 2 * t); };
  const rgb = h => [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16) / 255);
  const NIGHT = rgb('#0E1630'), NIGHT2 = rgb('#1B2648'), YELLOW = rgb('#FFC432'), WHITE = [1, 1, 1], MIST = rgb('#C7D0E2'), ICE = rgb('#DCE3EF');

  /* ---------- 1. Le trajet du papier ---------- */

  // [longueur, angle de départ, angle d'arrivée] ; 0° descend face au visiteur, 90° avance vers lui
  const PATH = [
    [1.75, -180, -180], [.75 * PI, -180, 0], [2.03, 0, 0], [.42 * PI / 2, 0, 90], [3.3, 90, 90], [.3 * PI / 2, 90, 0],
  ];
  const ORIGIN = { y: .72, z: -.32 };
  let acc = 0;
  const legs = PATH.map(([l, a, b]) => { const s = acc; acc += l; return { s, l, a: a * RAD, b: b * RAD }; });
  const EDGE = acc; // fin du virage au bord de la table : à partir d'ici, le papier pend
  const base = u => {
    if (u >= EDGE) return 0;
    for (const g of legs) if (u < g.s + g.l) return g.a + (g.b - g.a) * max(0, (u - g.s) / g.l);
    return 0;
  };

  // Planning : cinq volets en accordéon, un par personne (le premier porte les jours)
  // Facture : trois lignes, chacune cache un pli qui devient une étagère
  const D = .36, RAIL = .125, HEAD = .56;
  const PLAN = EDGE + 1.5, ROW = .34, ROWS = 5, INVOICE = PLAN + ROW * ROWS + .55;
  const PLEAT = 2 * D + RAIL + D; // dessus, bord, dessous, fond
  const pleats = [0, 1, 2].map(i => INVOICE + HEAD + i * PLEAT);
  const FOOT = pleats[2] + PLEAT, TICKET = FOOT + .22, TICKET_L = 1.42;
  // Salle : le même pli, en grand. Le dessus devient le sol, le fond devient le mur.
  const ROOM = TICKET + TICKET_L + .55, RD = 1.2, RR = .17, ROOM_END = ROOM + 3 * RD + RR;
  // Ventes : le papier part vers l'avant et sa pente dessine la courbe de la journée
  const CURVE = ROOM_END + .7, BEND = .45, SLOPES = [[0.0, 8], [0.3, 38], [0.55, 5], [0.85, 58], [1.18, 50], [1.37, 0], [1.55, -56], [1.85, -40], [2.11, 12], [2.4, 34], [2.66, 0], [2.96, -44], [3.18, -20]], CL = 3.2, PEAK = CURVE + BEND + 1.38, CURVE_END = CURVE + 2 * BEND + CL;
  // Dossier : la fin du ruban se replie en pile, la couverture devant
  const FILE = CURVE_END + 1.1, FH = 1.25, FN = 5, END = FILE + FH * FN;
  const rise = d => { for (let i = 1; i < SLOPES.length; i++) if (d <= SLOPES[i][0]) { const [a, x] = SLOPES[i - 1], [b, y] = SLOPES[i]; return x + (y - x) * smooth(a, b, d); } return SLOPES[SLOPES.length - 1][1]; };
  const curveAngle = d => d < BEND ? smooth(0, BEND, d) * (90 + 8) * RAD : d < BEND + CL ? (90 + rise(d - BEND)) * RAD : (1 - smooth(BEND + CL, 2 * BEND + CL, d)) * (90 - 20) * RAD;

  // Échantillons : serrés dans les plis et dans la partie qui s'enroule
  const folds = pleats.flatMap(s => [[s, .03], [s + D, .03], [s + D + RAIL, .05], [s + 2 * D + RAIL, .05]]);
  const roomFolds = [[ROOM, .04], [ROOM + RD, .04], [ROOM + RD + RR, .06], [ROOM + 2 * RD + RR, .06]];
  const planFolds = Array.from({ length: ROWS + 1 }, (_, i) => [PLAN + i * ROW, .03]), fileFolds = Array.from({ length: FN - 1 }, (_, i) => [FILE + (i + 1) * FH, .07]);
  const cuts = [INVOICE, INVOICE + HEAD, FOOT, TICKET, TICKET + TICKET_L, 1.05, 1.75, ...pleats.map(s => s + D + RAIL / 2 + .05)];
  let S = [...cuts, PLAN, PLAN + ROW * ROWS, ROOM + RD - .16, ROOM + RD + RR / 2 + .06, CURVE + BEND, CURVE + BEND + CL, FILE, FILE + FH, PEAK, ...[...folds, ...roomFolds, ...planFolds, ...fileFolds].flatMap(([c, w]) => Array.from({ length: 11 }, (_, i) => c - w / 2 + w * i / 10))];
  for (let s = 0; s < 8.5; s += .045) S.push(s);
  for (let s = 8.5; s <= END; s += .03) S.push(s);
  S = S.sort((a, b) => a - b).filter((s, i, a) => !i || s - a[i - 1] > 1e-5);
  const N = S.length, index = s => { let i = S.findIndex(v => v >= s - 1e-6); return i < 0 ? N - 1 : i; };

  const turn = (s, [c, w]) => clamp((s - c + w / 2) / w);
  const pleatAt = s => { for (let i = 0; i < 3; i++) if (s > pleats[i] - .03 && s < pleats[i] + PLEAT - .03) return i; return -1; };
  const which = S.map(pleatAt);
  const foldAngle = (s, i, open) => {
    const f = i * 4, a = open * PI / 2, b = a - PI;
    return a * turn(s, folds[f]) - a * turn(s, folds[f + 1]) + b * turn(s, folds[f + 2]) - b * turn(s, folds[f + 3]);
  };
  const plan = (s, o) => { let t = 0; for (let i = 0; i < ROWS; i++) t += (i % 2 ? -1 : 1) * (turn(s, planFolds[i]) - turn(s, planFolds[i + 1])); return t * o * 24 * RAD; };
  const room = (s, o) => { const a = o * PI / 2, b = a - PI, f = roomFolds; return a * turn(s, f[0]) - a * turn(s, f[1]) + b * turn(s, f[2]) - b * turn(s, f[3]); };
  const file = (s, o) => { let t = 0; fileFolds.forEach((f, i) => { t += (i % 2 ? 1 : -1) * turn(s, f); }); return t * PI * .985 * o; };
  // Zone de chaque échantillon : 3 planning, 4 salle, 5 courbe, 6 dossier
  const zoneOf = s => s > PLAN - .03 && s < PLAN + ROW * ROWS + .03 ? 3 : s > ROOM - .04 && s < ROOM_END + .04 ? 4 : s > CURVE && s < CURVE_END ? 5 : s > FILE + FH / 2 ? 6 : -1;
  which.forEach((w, i) => { if (w < 0) which[i] = zoneOf(S[i]); });
  const closed = (s, w) => w < 0 ? 0 : w < 3 ? foldAngle(s, w, 0) : w === 4 ? room(s, 0) : 0;
  // Avancée visible du papier quand les plis sont fermés
  const U = new Float32Array(N);
  for (let i = 1; i < N; i++) { const m = (S[i] + S[i - 1]) / 2; U[i] = U[i - 1] + (S[i] - S[i - 1]) * cos(closed(m, pleatAt(m) < 0 ? zoneOf(m) : pleatAt(m))); }
  const uOf = s => U[index(s)], UEND = U[N - 1];

  const PY = new Float32Array(N), PZ = new Float32Array(N), TH = new Float32Array(N);
  const TURNS = .0085 / PI; // épaisseur apparente d'un tour de rouleau
  function shape(front, open, sway, k) {
    const A = .011 + (UEND - front) * TURNS, sA = sqrt(A), bf = base(front);
    for (let i = 0; i < N; i++) {
      const u = U[i], w = which[i];
      let t = u < front ? base(u) : bf + 2 / TURNS * (sA - sqrt(max(1e-5, A - (u - front) * TURNS)));
      if (u > EDGE) t += sway * sin((min(u, front) - EDGE) * 1.15);
      if (w >= 0) t += w < 3 ? foldAngle(S[i], w, open[w]) : w === 3 ? plan(S[i], k.plan) : w === 4 ? room(S[i], k.room) : w === 5 ? k.curve * curveAngle(S[i] - CURVE) : file(S[i], k.file);
      TH[i] = t;
    }
    PY[0] = ORIGIN.y; PZ[0] = ORIGIN.z;
    for (let i = 1; i < N; i++) { const t = (TH[i] + TH[i - 1]) / 2, d = S[i] - S[i - 1]; PY[i] = PY[i - 1] - cos(t) * d; PZ[i] = PZ[i - 1] + sin(t) * d; }
  }

  /* ---------- 2. Matrices et maillages ---------- */

  const mul = (a, b) => { const o = new Float32Array(16); for (let c = 0; c < 4; c++) for (let r = 0; r < 4; r++) o[c * 4 + r] = a[r] * b[c * 4] + a[4 + r] * b[c * 4 + 1] + a[8 + r] * b[c * 4 + 2] + a[12 + r] * b[c * 4 + 3]; return o; };
  const norm = v => { const l = hypot(...v); return v.map(x => x / l); };
  const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
  const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  const look = (e, c, up) => { const z = norm(e.map((v, i) => v - c[i])), x = norm(cross(up, z)), y = cross(z, x); return new Float32Array([x[0], y[0], z[0], 0, x[1], y[1], z[1], 0, x[2], y[2], z[2], 0, -dot(x, e), -dot(y, e), -dot(z, e), 1]); };
  const place = (x, y, z, k = 1, rx = 0, ry = 0, sc = [1, 1, 1]) => { // position, taille, inclinaison, rotation
    const cx = cos(rx), sx = sin(rx), cy = cos(ry), sy = sin(ry), [a, b, c] = sc;
    return new Float32Array([k * a * cy, 0, -k * a * sy, 0, k * b * sy * sx, k * b * cx, k * b * cy * sx, 0, k * c * sy * cx, -k * c * sx, k * c * cy * cx, 0, x, y, z, 1]);
  };

  function mesh(pos, nrm, idx) {
    const vao = gl.createVertexArray(); gl.bindVertexArray(vao);
    [pos, nrm].forEach((d, i) => { gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer()); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(d), gl.STATIC_DRAW); gl.enableVertexAttribArray(i); gl.vertexAttribPointer(i, 3, gl.FLOAT, false, 0, 0); });
    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, gl.createBuffer()); gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array(idx), gl.STATIC_DRAW);
    gl.bindVertexArray(null); return { vao, n: idx.length };
  }
  // Boîte aux arêtes arrondies ; « bend » déforme un point et sa normale
  function box(w, h, d, r, bend) {
    const H = [w / 2, h / 2, d / 2], pos = [], nrm = [], idx = [], K = 4;
    const line = a => { const l = []; for (let i = 0; i <= K; i++) l.push(-a + r * i / K); l.push(-a / 3, 0, a / 3); for (let i = K; i >= 0; i--) l.push(a - r * i / K); return l; };
    for (let ax = 0; ax < 3; ax++) for (const sg of [-1, 1]) {
      const b = (ax + 1) % 3, c = (ax + 2) % 3, lb = line(H[b]), lc = line(H[c]), s0 = pos.length / 3;
      for (const vb of lb) for (const vc of lc) {
        const p = []; p[ax] = sg * H[ax]; p[b] = vb; p[c] = vc;
        const q = p.map((v, i) => clamp(v, r - H[i], H[i] - r)), n = norm(p.map((v, i) => v - q[i]));
        let o = q.map((v, i) => v + n[i] * r), m = n;
        if (bend) [o, m] = bend(o, n);
        pos.push(...o); nrm.push(...norm(m));
      }
      const L = lc.length;
      for (let i = 0; i < lb.length - 1; i++) for (let j = 0; j < L - 1; j++) { const k = s0 + i * L + j; idx.push(k, k + L, k + 1, k + 1, k + L, k + L + 1); }
    }
    return mesh(pos, nrm, idx);
  }
  function lathe(prof) {
    const pos = [], nrm = [], idx = [], A = 18;
    prof.forEach(([r, y], i) => {
      const p = prof[max(0, i - 1)], q = prof[min(prof.length - 1, i + 1)], n = norm([q[1] - p[1], p[0] - q[0], 0]);
      for (let a = 0; a <= A; a++) { const t = a / A * 2 * PI; pos.push(r * cos(t), y, r * sin(t)); nrm.push(n[0] * cos(t), n[1], n[0] * sin(t)); }
    });
    for (let i = 0; i < prof.length - 1; i++) for (let a = 0; a < A; a++) { const k = i * (A + 1) + a; idx.push(k, k + A + 1, k + 1, k + 1, k + A + 1, k + A + 2); }
    return mesh(pos, nrm, idx);
  }

  // La caisse du logo
  const BODY_H = 1.2, BODY_D = 1.5;
  const body = box(2.3, BODY_H, BODY_D, .1, ([x, y, z], [a, b, c]) => { // façade inclinée
    const g = 1 - .4 * (y / BODY_H + .5), dg = -.4 / BODY_H, zz = z + BODY_D / 2;
    return [[x, y, zz * g - BODY_D / 2], [a, b - c * zz * dg / g, c / g]];
  });
  const slope = Math.atan(.6 / 1.2), key = box(.34, .23, .14, .045), tall = box(.27, .56, .14, .045);
  const drawer = box(2.62, .46, 1.74, .08), handle = box(.5, .075, .07, .03), slot = box(1.16, .05, .16, .02), unit = box(1, 1, 1, .02);
  const face = (x, t) => [x, .48 + 1.2 * t, .75 - .6 * t]; // point de la façade inclinée
  const register = [[drawer, NIGHT2, place(0, .25, .02)], [body, NIGHT, place(0, .48 + BODY_H / 2, 0)], [handle, MIST, place(0, .25, .9)], [slot, NIGHT2, place(0, 1.69, ORIGIN.z)]];
  for (const row of [0, 1]) for (const col of [0, 1, 2]) { const [x, y, z] = face(-.72 + col * .43, .68 - row * .3); register.push([key, ICE, place(x, y, z, 1, -slope)]); }
  { const [x, y, z] = face(.68, .53); register.push([tall, YELLOW, place(x, y, z, 1, -slope)]); }

  // Les produits
  const pinch = (h, k) => ([x, y, z], n) => { const t = smooth(.1, .5, y / h); return [[x, y, z * (1 - k * t)], [n[0], n[1] + t * k * abs(n[2]) * .6, n[2]]]; };
  const goods = [
    { parts: [[box(.125, .23, .11, .014, pinch(.23, .85)), WHITE, .115], [box(.128, .07, .112, .01), NIGHT, .075]], cols: 6, rows: 2, dx: .152, dz: .145 },
    { parts: [[lathe([[0, 0], [.036, 0], [.04, .008], [.04, .06], [.036, .07], [.04, .08], [.04, .165], [.032, .195], [.015, .215], [.015, .235]]), rgb('#BCC8DE'), 0], [lathe([[.018, .228], [.018, .255], [0, .256]]), NIGHT, 0], [lathe([[.0412, .09], [.0412, .145]]), WHITE, 0]], cols: 9, rows: 2, dx: .101, dz: .13 },
    { parts: [[box(.15, .25, .115, .022, pinch(.25, .8)), NIGHT, .125], [box(.09, .075, .121, .008), ICE, .1]], cols: 5, rows: 1, dx: .182, dz: 0 },
  ];
  const items = goods.flatMap((g, k) => Array.from({ length: g.cols * g.rows }, (_, i) => {
    const c = i % g.cols, r = i / g.cols | 0;
    return { k, i, x: (c - (g.cols - 1) / 2) * g.dx, z: (g.rows - 1) * g.dz / 2 - r * g.dz, on: 1, ry: ((i * 37) % 11 - 5) * .012 };
  }));

  const top0 = lathe([[0, .15], [.125, .15], [.13, .157], [.125, .165], [0, .165]]), foot = lathe([[.06, 0], [.06, .008], [.014, .016], [.014, .15]]), stool = lathe([[0, 0], [.036, 0], [.036, .075], [.03, .082], [0, .082]]);
  const TABLES = [[-.3, -.42], [.02, -.42], [.33, -.42], [-.3, 0], [.33, 0], [.02, .33]], HELD = 4;
  const pin = lathe(Array.from({ length: 13 }, (_, i) => [.085 * sin(i * PI / 12), .085 - .085 * cos(i * PI / 12)])), stem = lathe([[.009, 0], [.009, .34]]);

  /* ---------- 3. Ce qui est imprimé ---------- */

  const TW = min(1024, innerWidth < 700 ? 768 : 1024), MONO = '"IBM Plex Mono", monospace', INK = '#0E1630', GREY = '#5B6785';
  const aniso = gl.getExtension('EXT_texture_filter_anisotropic');
  function zone(s0, s1, draw, back) {
    const c = document.createElement('canvas'); c.width = TW; c.height = round((s1 - s0) * TW);
    const g = c.getContext('2d'), tex = gl.createTexture(), k = TW / 1000;
    const z = { s0, s1, a: index(s0), b: index(s1), tex, back, hot: [0, 0, 0, 0], glow: 0, draw() {
      g.setTransform(1, 0, 0, 1, 0, 0); g.fillStyle = '#fff'; g.fillRect(0, 0, c.width, c.height); g.scale(k, k); g.fillStyle = INK; draw(g, (s1 - s0) * 1000);
      gl.bindTexture(gl.TEXTURE_2D, tex); gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, c); gl.generateMipmap(gl.TEXTURE_2D);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
      for (const w of [gl.TEXTURE_WRAP_S, gl.TEXTURE_WRAP_T]) gl.texParameteri(gl.TEXTURE_2D, w, gl.CLAMP_TO_EDGE);
      if (aniso) gl.texParameterf(gl.TEXTURE_2D, aniso.TEXTURE_MAX_ANISOTROPY_EXT, 8);
    } };
    return z;
  }
  const text = (g, s, x, y, size, o = {}) => { g.font = `${o.bold ? 600 : 400} ${size}px ${o.font || MONO}`; g.textAlign = o.align || 'left'; g.fillStyle = o.color || INK; g.fillText(s, x, y); };
  const rule = (g, y) => { g.strokeStyle = GREY; g.lineWidth = 3; g.setLineDash([14, 12]); g.beginPath(); g.moveTo(70, y); g.lineTo(930, y); g.stroke(); g.setLineDash([]); };


  const stocked = [false, false, false];
  let reveal = { a: null, t: 1 };

  const QR = 'jvse7 a6y4h ek3ml ejecd ekw2l a5d8h jvfy7 s1s ch6dz 4p9z2 9a8o9 20xb 8qb7l cuys2 gix27 di4rx c68s6 1zbq jvrrl a6uq8 ekvsj el5xf ej44f a5vef jvn2h'.split(' ').map(r => parseInt(r, 36));
  const zones = [
    zone(1.05, 1.75, (g, h) => { // le ticket du logo, imprimé au dos : il monte, donc on le dessine tête en bas
      g.translate(0, h); g.scale(1, -1);
      g.fillStyle = '#FFC432'; g.beginPath(); g.arc(500, 330, 190, 0, 7); g.fill();
      g.strokeStyle = INK; g.lineWidth = 46; g.lineCap = g.lineJoin = 'round'; g.beginPath(); g.moveTo(415, 335); g.lineTo(478, 398); g.lineTo(592, 268); g.stroke();
    }, true),
    zone(PLAN, PLAN + ROW * ROWS, g => {
      const days = ['L', 'M', 'M', 'J', 'V', 'S', 'D'], R = ROW * 1000, X = i => 300 + i * 92;
      text(g, 'Semaine 52', 60, 105, 58, { bold: 1 }); text(g, 'Exemple', 60, 185, 44, { color: GREY });
      days.forEach((d, i) => text(g, d, X(i) + 40, 270, 54, { bold: 1, align: 'center' }));
      [['Amine', '1101110'], ['Sarra', '1110011'], ['Youssef', '0111101'], ['Ines', '1011011']].forEach(([n, w], k) => {
        const y = R * (k + 1); text(g, n, 60, y + R / 2 + 18, 52, { bold: 1 });
        for (let i = 0; i < 7; i++) { const on = +w[i]; g.fillStyle = on ? INK : '#fff'; g.strokeStyle = on ? INK : '#AEB9CF'; g.lineWidth = 4; g.beginPath(); g.roundRect(X(i), y + 100, 80, 140, 12); g.fill(); g.stroke(); if (on) text(g, k % 2 ? '15h' : '07h', X(i) + 40, y + 184, 34, { bold: 1, align: 'center', color: '#fff' }); }
      });
    }),
    zone(INVOICE, INVOICE + HEAD, g => {
      text(g, 'FACTURE', 70, 110, 84, { bold: 1 }); text(g, '10:30', 930, 110, 84, { bold: 1, align: 'right' });
      text(g, 'Grossiste Exemple', 70, 200, 52); text(g, 'N° 118', 930, 200, 52, { align: 'right' });
      rule(g, 262); text(g, 'Désignation', 70, 345, 44, { color: GREY }); text(g, 'Quantité', 930, 345, 44, { color: GREY, align: 'right' });
    }),
    ...pleats.map((s, i) => zone(s + D - .16, s + D + RAIL / 2 + .05, g => { // le bas du dessus et le bord de l'étagère
      const L = LINES[i], y = 160 + 82;
      if (!stocked[i]) text(g, L.detail, 70, 100, 44, { color: GREY });
      text(g, L.name, 70, y, 62, { bold: 1 }); text(g, stocked[i] ? L.show(left(i)) : L.add, 930, y, 62, { bold: 1, align: 'right' });
    })),
    zone(FOOT, TICKET, g => { rule(g, 40); text(g, 'Exemple', 500, 115, 44, { color: GREY, align: 'center' }); }),
    zone(TICKET, TICKET + TICKET_L, g => {
      text(g, 'Café Exemple', 500, 95, 76, { bold: 1, align: 'center' }); text(g, 'Table 4', 70, 185, 52); text(g, '13:02', 930, 185, 52, { align: 'right' });
      rule(g, 235); let y = 325;
      for (const [a, n] of Object.entries(sold)) if (n) {
        g.save(); if (reveal.a === a) { g.beginPath(); g.rect(0, y - 70, 1000 * reveal.t, 100); g.clip(); }
        text(g, `${n} ${MENU[a].name}`, 70, y, 60, { bold: 1 }); text(g, tnd(n * MENU[a].price), 930, y, 60, { bold: 1, align: 'right' }); g.restore(); y += 92;
      }
      if (y === 325) text(g, 'En attente d’une vente', 500, 370, 48, { color: GREY, align: 'center' });
      rule(g, 580); text(g, 'Total DT', 70, 690, 80, { bold: 1 }); text(g, tnd(total()), 930, 690, 80, { bold: 1, align: 'right' });
      const q = 15.5, ox = 70, oy = 810; QR.forEach((r, j) => { for (let i = 0; i < 25; i++) if (r >> (24 - i) & 1) g.fillRect(ox + i * q, oy + j * q, q + .4, q + .4); });
      text(g, 'Table 4', 510, 870, 56, { bold: 1 }); ['Scannez', 'pour voir la carte', 'et commander.'].forEach((t, i) => text(g, t, 510, 950 + i * 62, 42));
      rule(g, 1255); text(g, 'Ticket non fiscal, exemple', 500, 1345, 46, { color: GREY, align: 'center' });
    }),
    zone(ROOM + RD - .16, ROOM + RD + RR / 2 + .06, g => { text(g, 'Table 5', 60, 268, 66, { bold: 1 }); text(g, '20:30, 4 pers.', 940, 268, 60, { bold: 1, align: 'right' }); }),
    zone(CURVE + BEND, CURVE + BEND + CL, g => {
      // De 7 h à 21 h ; 13 h tombe sur le sommet de la courbe
      for (let h = 7; h <= 21; h++) { const y = 1380 + (h - 13) * 222; g.fillStyle = '#C9D2E3'; g.fillRect(0, y - 111, 1000, 5); if (h % 2) text(g, h + 'h', 500, y + 45, 130, { bold: 1, align: 'center' }); }
    }),
    zone(FILE, FILE + FH, g => {
      g.lineWidth = 8; g.strokeStyle = INK; g.strokeRect(45, 45, 910, 1160);
      text(g, 'Clôture du jour', 100, 175, 72, { bold: 1 }); text(g, '23:00, exemple', 100, 255, 48, { color: GREY });
      rule(g, 310); [['Ventes DT', tnd(612300 + total())], ['Express vendus', String(96 + sold.express)], ['Écart de caisse', '0,000'], ['TVA par taux', 'prête'], ['Pour le comptable', 'prêt']].forEach(([a, b], i) => { text(g, a, 100, 400 + i * 88, 50); text(g, b, 900, 400 + i * 88, 50, { bold: 1, align: 'right' }); });
      rule(g, 805);
      g.fillStyle = '#FFC432'; g.beginPath(); g.arc(500, 1000, 145, 0, 7); g.fill(); g.strokeStyle = INK; g.lineWidth = 34; g.lineCap = g.lineJoin = 'round'; g.beginPath(); g.moveTo(436, 1004); g.lineTo(484, 1052); g.lineTo(570, 952); g.stroke();
    }),
  ];
  const RAILS = zones.slice(3, 6), TICK = zones[7], SEAT = zones[8], COVER = zones[10];


  /* ---------- 4. Rendu ---------- */

  const LIT = `
    uniform highp sampler2DShadow sh; uniform mat4 SM; uniform vec3 L; uniform float far;
    float shade(vec3 p, vec3 n, float r){ vec3 q=(SM*vec4(p+n*.02,1)).xyz*.5+.5; if(q.x<0.||q.y<0.||q.x>1.||q.y>1.) return 1.;
      float a=fract(sin(dot(gl_FragCoord.xy,vec2(12.9898,78.233)))*43758.5453)*6.283, t=0.;
      for(int i=0;i<14;i++){ float f=float(i), d=sqrt((f+.5)/14.)*r/far, b=a+f*2.39996; t+=texture(sh,vec3(q.xy+vec2(cos(b),sin(b))*d,q.z-.0012)); } return t/14.; }
    vec3 light(vec3 c, vec3 n, float s){ float d=max(dot(n,L),0.)*s; vec3 a=mix(vec3(.72,.76,.85),vec3(.86,.885,.935),n.y*.5+.5); return c*min(a+d*vec3(.30,.255,.17),vec3(1)); }`;
  const HEAD_F = '#version 300 es\nprecision highp float;out vec4 o;';
  const program = (v, f) => {
    const p = gl.createProgram();
    for (const [t, s] of [[gl.VERTEX_SHADER, '#version 300 es\n' + v], [gl.FRAGMENT_SHADER, HEAD_F + f]]) { const x = gl.createShader(t); gl.shaderSource(x, s); gl.compileShader(x); if (!gl.getShaderParameter(x, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(x)); gl.attachShader(p, x); }
    ['p', 'n', 't'].forEach((a, i) => gl.bindAttribLocation(p, i, a)); gl.linkProgram(p);
    const u = {}; for (let i = 0, n = gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS); i < n; i++) { const k = gl.getActiveUniform(p, i).name; u[k] = gl.getUniformLocation(p, k); }
    return { p, u };
  };
  const V = 'in vec3 p;in vec3 n;in vec3 t;uniform mat4 VP,M;out vec3 P,Q,T;void main(){vec4 w=M*vec4(p,1);P=w.xyz;Q=mat3(M)*n;T=t;gl_Position=VP*w;}';
  const paper = program(V, `in vec3 P,Q,T;uniform sampler2D ink;uniform vec2 span;uniform float side;uniform vec4 hot;uniform float glow;${LIT}
    void main(){ vec3 n=normalize(Q); float e=min(T.x,1.-T.x), w=fwidth(T.x);
      float g=fract(sin(dot(floor(T.xy*vec2(420.,420.)),vec2(41.3,289.1)))*43758.5); vec3 c=vec3(.985,.99,1.)-g*.012;
      if(abs(T.z-side)<.1&&span.y>span.x){ vec2 k=vec2(T.x,(T.y-span.x)/(span.y-span.x));
        vec2 h=smoothstep(hot.xy-.004,hot.xy+.004,k)*(1.-smoothstep(hot.zw-.004,hot.zw+.004,k)); c=mix(c,vec3(1.,.769,.196),h.x*h.y*glow);
        c*=texture(ink,k).rgb; }
      if(T.z>1.5&&T.z<2.5) c*=.985;
      if(T.z>2.5) c*=vec3(.80,.835,.90); else c*=mix(vec3(.86,.885,.935),vec3(1),smoothstep(0.,max(.006,w*1.6),e));
      o=vec4(light(c,n,shade(P,n,.045)),1); }`);
  const solid = program(V, `in vec3 P,Q,T;uniform vec3 color,eye;${LIT}
    void main(){ vec3 n=normalize(Q), v=normalize(eye-P); float s=shade(P,n,.03); vec3 c=light(color,n,s);
      float h=pow(max(dot(n,normalize(v+L)),0.),38.)*s, f=pow(1.-max(dot(n,v),0.),4.); o=vec4(min(c+h*.16+f*.10,vec3(1)),1); }`);
  const floorP = program(V, `in vec3 P,Q,T;uniform vec4 fade;uniform float soft,power;${LIT}
    void main(){ float s=1.-shade(P,vec3(0),soft); float k=smoothstep(fade.x,fade.x+.5,P.y+P.z*fade.w)*(1.-smoothstep(fade.y-.35,fade.y,P.y+P.z*fade.w)); float a=s*power*k; o=vec4(vec3(.055,.10,.24)*a,a); }`);
  const depth = program('in vec3 p;uniform mat4 VP,M;void main(){gl_Position=VP*M*vec4(p,1);}', 'void main(){o=vec4(1);}');

  // Maillage du ruban : une section rectangulaire (recto, verso, deux tranches)
  const HALF = .5, THICK = .007, STRIDE = 9, verts = new Float32Array(N * 8 * STRIDE), strip = gl.createVertexArray(), vb = gl.createBuffer();
  gl.bindVertexArray(strip); gl.bindBuffer(gl.ARRAY_BUFFER, vb); gl.bufferData(gl.ARRAY_BUFFER, verts.byteLength, gl.DYNAMIC_DRAW);
  [0, 1, 2].forEach(i => { gl.enableVertexAttribArray(i); gl.vertexAttribPointer(i, 3, gl.FLOAT, false, STRIDE * 4, i * 12); });
  const quads = new Uint16Array((N - 1) * 24);
  for (let i = 0, k = 0; i < N - 1; i++) for (let f = 0; f < 4; f++) { const a = i * 8 + f * 2, b = a + 8; quads.set([a, b, a + 1, a + 1, b, b + 1], k); k += 6; }
  gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, gl.createBuffer()); gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, quads, gl.STATIC_DRAW); gl.bindVertexArray(null);
  function weave() {
    let k = 0; const v = verts;
    const put = (x, y, z, a, b, c, u, s, f) => { v[k++] = x; v[k++] = y; v[k++] = z; v[k++] = a; v[k++] = b; v[k++] = c; v[k++] = u; v[k++] = s; v[k++] = f; };
    for (let i = 0; i < N; i++) {
      const ny = sin(TH[i]), nz = cos(TH[i]), y = PY[i], z = PZ[i], s = S[i], fy = y + ny * THICK, fz = z + nz * THICK, by = y - ny * THICK, bz = z - nz * THICK;
      put(-HALF, fy, fz, 0, ny, nz, 0, s, 1); put(HALF, fy, fz, 0, ny, nz, 1, s, 1);
      put(-HALF, by, bz, 0, -ny, -nz, 0, s, 2); put(HALF, by, bz, 0, -ny, -nz, 1, s, 2);
      put(-HALF, fy, fz, -1, 0, 0, .5, s, 3); put(-HALF, by, bz, -1, 0, 0, .5, s, 3);
      put(HALF, fy, fz, 1, 0, 0, .5, s, 3); put(HALF, by, bz, 1, 0, 0, .5, s, 3);
    }
    gl.bindBuffer(gl.ARRAY_BUFFER, vb); gl.bufferSubData(gl.ARRAY_BUFFER, 0, v);
  }

  const SHADOW = innerWidth < 700 ? 1024 : 2048, shTex = gl.createTexture(), shFb = gl.createFramebuffer();
  gl.bindTexture(gl.TEXTURE_2D, shTex); gl.texImage2D(gl.TEXTURE_2D, 0, gl.DEPTH_COMPONENT24, SHADOW, SHADOW, 0, gl.DEPTH_COMPONENT, gl.UNSIGNED_INT, null);
  for (const [k, w] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE], [gl.TEXTURE_COMPARE_MODE, gl.COMPARE_REF_TO_TEXTURE], [gl.TEXTURE_COMPARE_FUNC, gl.LEQUAL]]) gl.texParameteri(gl.TEXTURE_2D, k, w);
  gl.bindFramebuffer(gl.FRAMEBUFFER, shFb); gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.TEXTURE_2D, shTex, 0); gl.drawBuffers([gl.NONE]); gl.bindFramebuffer(gl.FRAMEBUFFER, null);

  const SUN = norm([-.42, .85, .8]), ID = place(0, 0, 0), blank = gl.createTexture();
  gl.bindTexture(gl.TEXTURE_2D, blank); gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array([255, 255, 255, 255]));
  const HANG = ORIGIN.z - 1.5 + .42 + 3.3 + .3, WALL = HANG - .3;
  const table = mesh([-9, 0, -7, 9, 0, -7, -9, 0, WALL, 9, 0, WALL], [0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0], [0, 2, 1, 1, 2, 3]);
  const wall = mesh([-9, 0, WALL, 9, 0, WALL, -9, -30, WALL, 9, -30, WALL], [0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1], [0, 2, 1, 1, 2, 3]);

  function render(cam, extras) {
    const w = canvas.width, h = canvas.height, ar = w / h, fov = 22 * RAD, dist = cam.H / 2 / tan(fov / 2);
    const cp = cos(cam.pitch), dir = [sin(cam.yaw) * cp, sin(cam.pitch), cos(cam.yaw) * cp], c = [0, cam.y, cam.z], eye = c.map((v, i) => v + dir[i] * dist);
    const f = 1 / tan(fov / 2), nr = dist * .3, fr = dist + 14;
    const proj = new Float32Array([f / ar, 0, 0, 0, 0, f, 0, 0, -cam.sx, -cam.sy, (fr + nr) / (nr - fr), -1, 0, 0, 2 * fr * nr / (nr - fr), 0]);
    const VP = mul(proj, look(eye, c, [0, 1, 0]));
    const R = max(cam.H, 3) * .78, SM = mul(new Float32Array([1 / R, 0, 0, 0, 0, 1 / R, 0, 0, 0, 0, -1 / 14, 0, 0, 0, -1, 1]), look(c.map((v, i) => v + SUN[i] * 14), c, [0, 1, 0]));

    // Ombres
    gl.bindFramebuffer(gl.FRAMEBUFFER, shFb); gl.viewport(0, 0, SHADOW, SHADOW); gl.clear(gl.DEPTH_BUFFER_BIT); gl.enable(gl.DEPTH_TEST); gl.depthMask(true); gl.disable(gl.BLEND);
    gl.useProgram(depth.p); gl.uniformMatrix4fv(depth.u.VP, false, SM); gl.uniformMatrix4fv(depth.u.M, false, ID);
    gl.bindVertexArray(strip); gl.drawElements(gl.TRIANGLES, quads.length, gl.UNSIGNED_SHORT, 0);
    const solids = [...(cam.y + cam.H > -1 ? register : []), ...extras];
    for (const [m, , M, ghost] of solids) if (!ghost) { gl.uniformMatrix4fv(depth.u.M, false, M); gl.bindVertexArray(m.vao); gl.drawElements(gl.TRIANGLES, m.n, gl.UNSIGNED_SHORT, 0); }

    // Image
    gl.bindFramebuffer(gl.FRAMEBUFFER, null); gl.viewport(0, 0, w, h); gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    const use = P => { gl.useProgram(P.p); gl.uniformMatrix4fv(P.u.VP, false, VP); gl.uniformMatrix4fv(P.u.M, false, ID); gl.uniformMatrix4fv(P.u.SM, false, SM); if (P.u.L) gl.uniform3fv(P.u.L, SUN); gl.uniform1f(P.u.far, 2 * R); gl.uniform1i(P.u.sh, 1); };
    gl.activeTexture(gl.TEXTURE1); gl.bindTexture(gl.TEXTURE_2D, shTex); gl.activeTexture(gl.TEXTURE0);
    use(solid); gl.uniform3fv(solid.u.eye, eye);
    for (const [m, col, M] of solids) { gl.uniform3fv(solid.u.color, col); gl.uniformMatrix4fv(solid.u.M, false, M); gl.bindVertexArray(m.vao); gl.drawElements(gl.TRIANGLES, m.n, gl.UNSIGNED_SHORT, 0); }
    use(paper); gl.uniform1i(paper.u.ink, 0); gl.bindVertexArray(strip);
    const run = (a, b, z) => {
      if (b <= a) return;
      gl.bindTexture(gl.TEXTURE_2D, z ? z.tex : blank); gl.uniform2f(paper.u.span, z ? z.s0 : 0, z ? z.s1 : 0); gl.uniform1f(paper.u.side, z?.back ? 2 : 1);
      gl.uniform4fv(paper.u.hot, z ? z.hot : [0, 0, 0, 0]); gl.uniform1f(paper.u.glow, z ? z.glow : 0); gl.drawElements(gl.TRIANGLES, (b - a) * 24, gl.UNSIGNED_SHORT, a * 48);
    };
    let at = 0; for (const z of zones) { run(at, z.a); run(z.a, z.b, z); at = z.b; } run(at, N - 1);
    use(floorP); gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA); gl.depthMask(false);
    gl.uniform1f(floorP.u.soft, .16); gl.uniform1f(floorP.u.power, .26); gl.uniform4f(floorP.u.fade, -7, WALL + .1, 0, 1); gl.bindVertexArray(table.vao); gl.drawElements(gl.TRIANGLES, 6, gl.UNSIGNED_SHORT, 0);
    gl.uniform1f(floorP.u.soft, .12); gl.uniform1f(floorP.u.power, .16); gl.uniform4f(floorP.u.fade, -40, .1, 0, 0); gl.uniform1f(floorP.u.power, .16 * (1 - cam.free)); gl.uniformMatrix4fv(floorP.u.M, false, place(0, 0, cam.wall)); gl.bindVertexArray(wall.vao); gl.drawElements(gl.TRIANGLES, 6, gl.UNSIGNED_SHORT, 0);
    gl.depthMask(true); gl.disable(gl.BLEND);
    return VP;
  }

  /* ---------- Les écrans de l'application, derrière le papier ---------- */

  const arc = document.querySelector('.arc'), veil = document.querySelector('.voile'), mur = document.querySelector('.mur'), direct = document.querySelector('.direct');
  let placeScreens = () => {}, turnWall = () => {};
  const writeTicket = () => {
    direct.firstChild.innerHTML = Object.entries(sold).filter(([, n]) => n).map(([a, n]) => `<li>${MENU[a].name} <span>× ${n}</span> <b>${tnd(n * MENU[a].price)}</b></li>`).join('');
    direct.lastChild.lastChild.textContent = tnd(total()) + ' DT';
  };
  // Milieu de chaque écran, en part de la largeur : le papier ne cache jamais l'essentiel
  const CENTER = [.74, .74, .14, .44, .73, .73];
  // Écran qui fait face au visiteur : 0 à 5, un par heure
  const facing = (p, first) => { let v = first; for (let i = 0; i < 6; i++) { const from = i ? i - 1 : first; v += (i - from) * smooth(2 * i, 2 * i + 1, p); } return v; };

  /* ---------- 5. Le défilement ---------- */

  // p : 0 ouverture, puis chaque heure i occupe [2i-1, 2i] ; 13 : sortie
  const hours = [...document.querySelectorAll('.heure')], stage = document.querySelector('.journee'), LAST = hours.length * 2 + 1;
  let marks = [], wide = true;
  const track = (p, keys) => { for (let i = 1; i < keys.length; i++) if (p <= keys[i][0]) { const [a, x] = keys[i - 1], [b, y] = keys[i], t = smooth(a, b, p); return x + (y - x) * t; } return keys[keys.length - 1][1]; };
  // Point visé : une position sur le papier, suivie même quand les plis d'au-dessus bougent
  const at = (s, dy = 0, dz = 0) => { const i = index(s); return () => [PY[i] + dy, PZ[i] + dz]; };
  const AIM = [[0, null], [1, at(PLAN + ROW * ROWS / 2)], [2, at(PLAN + ROW * ROWS / 2)], [3, at(INVOICE, -1.02)], [4, at(INVOICE, -1.04)], [5, at(TICKET + TICKET_L, 1.3)], [6, at(TICKET + TICKET_L, 1.3)], [7, at(ROOM, -.42, .5)], [8, at(ROOM, -.42, .5)], [9, at(PEAK, -.42, .12)], [10, at(PEAK, -.42, .12)], [11, at(FILE + FH / 2)], [LAST, at(FILE + FH / 2)]];
  const aim = p => { for (let i = 1; i < AIM.length; i++) if (p <= AIM[i][0]) { const [a, f] = AIM[i - 1], [b, g] = AIM[i], t = smooth(a, b, p), A = f ? f() : [heroY, -.1], B = g(); return [lerp(A[0], B[0], t), lerp(A[1], B[1], t)]; } return AIM[AIM.length - 1][1](); };
  let K = {}, heroY = 1.3;
  function layout() {
    const vw = canvas.clientWidth, vh = canvas.clientHeight, dpr = min(devicePixelRatio || 1, vw < 700 ? 2 : 1.75), top = e => e.getBoundingClientRect().top + scrollY;
    if (canvas.width !== round(vw * dpr) || canvas.height !== round(vh * dpr)) { canvas.width = round(vw * dpr); canvas.height = round(vh * dpr); }
    wide = vw >= 900;
    marks = [0, ...hours.flatMap(h => [top(h), top(h) + h.offsetHeight - vh]), top(stage) + stage.offsetHeight];
    const ar = vw / vh, deg = keys => keys.map(([p, v]) => [p, v * RAD]);
    // [p, valeur] : cadrage de chaque étape, sur ordinateur puis sur téléphone
    if (wide) {
      const cw = max(4, 6.9 / ar);
      heroY = 1.3;
      K = {
        H: [[0, max(5.3, 8.2 / ar)], [.5, max(5.1, 7.9 / ar)], [1, 2.6], [2, 2.6], [3, 2.95], [4, 2.95], [5, 3.3], [6, 3.3], [7, 3.1], [8, 3.1], [9, cw], [10, cw], [11, 2.3], [LAST, 2.3]],
        sx: [[0, .46], [1, .58], [4.22, .58], [4.72, -.58], [6.2, -.58], [7, -.52], [8.22, -.52], [8.8, .47], [10, .47], [11, .58], [LAST, .58]], sy: [[0, -.04], [LAST, -.05]],
        yaw: deg([[0, -34], [1, -24], [2, -24], [3, -20], [4, -24], [5, 17], [6, 13], [7, 26], [8, 20], [9, -64], [10, -58], [11, -20], [12, -14], [LAST, -12]]),
        pitch: deg([[0, 17], [1, 6], [2, 6], [3, 9], [3.4, 17], [4, 17], [5, 13], [6, 12], [6.6, 14], [7.5, 38], [8, 38], [9, 16], [10, 14], [11, 8], [LAST, 8]]),
      };
    } else {
      // Sur téléphone, le ruban sort de sous le texte : on cadre l'espace qui reste en dessous
      const free = [document.querySelector('.ouverture'), ...hours].map(h => { const b = min(vh * .72, h.querySelector('.texte').offsetHeight + 72); return [vh / (vh - b), -b / vh]; });
      const need = [[4.3, 3.7], [2.1, 1.75], [2.45, 1.7], [2.3, 1.7], [2.4, 2], [3, 3.7], [1.75, 1.7]].map(([h, w], i) => max(h * free[i][0], w / ar));
      const both = v => [[0, v[0]], ...v.slice(1).flatMap((x, i) => [[2 * i + 1, x], [2 * i + 2, x]]), [LAST, v[v.length - 1]]];
      heroY = 1.42;
      K = {
        H: both(need), sx: [[0, 0], [1, .3], [8, .3], [9, 0], [10, 0], [11, .12], [LAST, .12]], sy: both(free.map(f => f[1])),
        yaw: deg([[0, -34], [1, -20], [2, -20], [3, -16], [4, -20], [5, 13], [6, 9], [7, 24], [8, 20], [9, -64], [10, -58], [11, -18], [LAST, -12]]),
        pitch: deg([[0, 17], [1, 6], [2, 6], [3, 9], [3.4, 18], [4, 18], [5, 13], [6, 12], [6.6, 14], [7.5, 38], [8, 38], [9, 16], [10, 14], [11, 8], [LAST, 8]]),
      };
      K.sy.splice(1, 0, [.6, .1]);
    }
    placeScreens(vw, vh);
    AIM[5][1] = AIM[6][1] = at(TICKET + TICKET_L, wide ? 1.3 : 1.08);
    dirty = true;
  }
  // Trois mises en scène à comparer (?fond=1, 2 ou 3)
  const FOND = +new URLSearchParams(location.search).get('fond') || 1;
  mur.classList.add('fond' + FOND);
  const panel = (n, cls = '') => { const e = document.createElement('div'); e.className = 'ecran ' + cls; e.style.setProperty('--e', `var(--e${((n % 6) + 6) % 6})`); arc.append(e); return e; };
  const glow = document.createElement('i'); glow.className = 'lueur';
  let tiles = [];
  if (FOND === 1) { for (let r = -1; r < 3; r++) for (let c = -1; c < 4; c++) tiles.push([panel(shotAt(c, r)), c, r]); arc.append(glow); }
  if (FOND === 2) for (let i = -1; i < 7; i++) tiles.push([panel(i), i], [panel(i, 'miroir'), i, 1]);
  // Vitres : les six écrans du récit au premier plan, d'autres plus loin et plus floues
  const DRIFT = [[-1.1, -.12, -.25, 16], [.45, -.5, -1.1, -10], [.6, .62, -.9, 12], [1.65, -.62, -.8, 14], [2.6, .6, -1.2, -12], [3.6, -.55, -.9, 10], [4.7, .58, -1, -14], [5.8, -.5, -1, 12], [6.35, .1, -.4, -16], [-.5, .6, -1, -12], [-.6, -.7, -1.2, 10], [-1.9, .3, -1, 14]];
  if (FOND === 3) { DRIFT.forEach(([x, y, z, a], i) => tiles.push([panel(i * 5 + 3, z < -.7 ? 'loin' : ''), x, y, z, a])); for (let i = 0; i < 6; i++) tiles.push([panel(i), i * 1.12, i % 2 ? .05 : -.04, 0, i % 2 ? 5 : -5]); }
  // Le ticket vivant est posé dans l'écran « Caisse » de 13:00
  tiles.find(([e, a, b]) => e.style.getPropertyValue('--e') === 'var(--e2)' && (FOND === 1 ? a === 2 && b === 0 : FOND === 2 ? a === 2 : a === 2 * 1.12))[0].append(direct);
  placeScreens = (vw, vh) => {
    const W = wide ? max(vw * .78, vh * 1.1) : vw * 2.1, H = W / 1.5, GX = W * 1.05, GY = W * .72, R = W * 1.5, STEP = .7;
    mur.style.perspective = W * 1.7 + 'px'; mur.style.setProperty('--w', W + 'px');
    const pose = {
      1: ([, c, r]) => `translate(${c * GX}px,${r * GY}px)`,
      2: ([, i, m]) => `rotateY(${i * STEP}rad) translate3d(0,${m ? H * 1.02 : 0}px,${-R}px)` + (m ? ' scaleY(-1)' : ''),
      3: ([, x, y, z, a]) => `translate3d(${x * W}px,${y * W}px,${z * W}px) rotateY(${a}deg)`,
    }[FOND];
    for (const t of tiles) Object.assign(t[0].style, { width: W + 'px', height: H + 'px', margin: `${-H / 2}px 0 0 ${-W / 2}px`, transform: pose(t) });
    turnWall = c => {
      const right = 1 - smooth(4.2, 4.75, p) * (1 - smooth(8.2, 8.8, p)), hero = 1 - smooth(0, 1, p);
      veil.style.setProperty('--g', right); veil.style.setProperty('--d', 1 - right);
      const spot = clamp(facing(p, 0), 0, 5), a = spot | 0, b = min(5, a + 1), t = spot - a;
      const x = wide ? (lerp(CENTER[a], CENTER[b], t) - .5) * vw : vw * lerp(.15, .12, hero), drop = wide ? 0 : -c.sy * vh / 2;
      if (!wide) { veil.style.setProperty('--b', round(vh * -K.sy[0][1])); veil.style.setProperty('--h', 1 - smooth(.3, .8, p)); }
      if (FOND === 1) {
        const X = lerp(a % 3, b % 3, t) * GX, Y = lerp(a / 3 | 0, b / 3 | 0, t) * GY;
        arc.style.transform = `translate3d(${x}px,${drop + vh * .03}px,${-W * lerp(.12, 1.1, hero)}px) rotateX(${lerp(8, 34, hero)}deg) rotateY(${lerp(-6, -8, hero)}deg) rotateZ(${lerp(2, 18, hero)}deg) translate(${-lerp(X, W * .95, hero)}px,${-lerp(Y, W * .36, hero)}px)`;
        glow.style.transform = `translate3d(${lerp(X, W * .95, hero) + W * (((p * .9 + px * .12 + 1.05) % 2) - 1)}px,0,0)`;
      } else if (FOND === 2) {
        const i = lerp(spot, .4, hero);
        arc.style.transform = `translate3d(${x}px,${drop - vh * lerp(.03, .16, hero)}px,${R - W * lerp(.24, 1.3, hero)}px) rotateX(${lerp(-2, -5, hero)}deg) rotateY(${-i * STEP - px * .015}rad)`;
        for (const [e, k] of tiles) e.style.visibility = abs(k - i) < 1.55 ? '' : 'hidden';
      } else {
        const X = lerp(spot * 1.12, .75, hero) * W;
        arc.style.transform = `translate3d(${x}px,${drop + vh * .03}px,${-W * lerp(.1, .8, hero)}px) rotateX(${lerp(1, 6, hero)}deg) rotateY(${lerp(-4, -24, hero) + px * 1.2}deg) translate(${-X}px,0)`;
      }
    };
  };
  const uE = s => uOf(s);
  const FRONT = [[0, EDGE - 1.25], [.42, EDGE + .15], [1, uE(PLAN + ROW * ROWS) + .25], [2.1, uE(PLAN + ROW * ROWS) + .25], [3, uE(FOOT) + .22], [4.15, uE(FOOT) + .22], [5, uE(TICKET + TICKET_L) + .16], [6.1, uE(TICKET + TICKET_L) + .16], [7, uE(ROOM_END) + .3], [8.1, uE(ROOM_END) + .3], [8.75, uE(CURVE_END) + .5], [10.1, uE(CURVE_END) + .5], [10.8, UEND], [LAST, UEND]];
  const progress = () => { const y = scrollY; for (let i = 1; i < marks.length; i++) if (y < marks[i]) return i - 1 + (y - marks[i - 1]) / (marks[i] - marks[i - 1]); return LAST; };

  const tag = document.querySelector('#pointe');
  let dirty = true, p = 0, sway = 0, swayV = 0, last = 0, px = 0, pxT = 0, visible = true;
  const pulse = [0, 0, 0], open = [0, 0, 0]; let tPulse = 0;
  const step = i => 1.12 + i * .27 + 2; // moment où la ligne i est lue
  function frame(now) {
    requestAnimationFrame(frame);
    const dt = min(.05, (now - last) / 1000 || .016); last = now;
    const goal = progress(); root.classList.toggle('nuit', goal > 10.6); root.classList.toggle('apres', goal > LAST - .09);
    if (!visible) return;
    const old = p; p += (goal - p) * (1 - Math.exp(-dt * 9)); if (abs(goal - p) < .0004) p = goal;
    px += (pxT - px) * (1 - Math.exp(-dt * 5));
    swayV += (-60 * sway - 7 * swayV + clamp((p - old) / dt, -1.5, 1.5) * 1.6) * dt; sway += swayV * dt;
    const moving = p !== old || abs(sway) > .0008 || abs(swayV) > .004 || abs(pxT - px) > .001;
    if (p > 5.02 && !started) { started = true; if (!total()) sell('express'); }
    if (!moving && !dirty && !busy()) return;
    dirty = false; draw(dt);
  }
  const busy = () => tPulse > 0 || pulse.some(v => v > 0) || reveal.t < 1 || items.some(o => abs(o.on - target(o)) > .002);
  const target = o => o.k === 1 ? +(o.i < left(1)) : 1;

  function draw(dt) {
    for (let i = 0; i < 3; i++) {
      const t = step(i); open[i] = smooth(t + .02, t + .17, p) * .985 + .015;
      const now = p > t + .1; if (now !== stocked[i]) { stocked[i] = now; RAILS[i].draw(); }
      pulse[i] = max(0, pulse[i] - dt / 1.1);
      RAILS[i].glow = max(smooth(t - .06, t, p) * (1 - smooth(t + .2, t + .3, p)), min(1, pulse[i] * 2));
    }
    if (reveal.t < 1) { reveal.t = min(1, reveal.t + dt / .32); TICK.draw(); }
    tPulse = max(0, tPulse - dt / 1.1); TICK.glow = min(1, tPulse * 2);
    const seat = smooth(7.45, 7.6, p); SEAT.glow = seat * (1 - smooth(8.3, 8.6, p));
    shape(track(p, FRONT), open, sway * (p < 6.2 ? 1 : 0), { plan: smooth(1.02, 1.5, p), room: smooth(6.75, 7.35, p) * .99 + .01, curve: smooth(8.45, 9.25, p), file: smooth(11.05, 11.75, p) }); weave();

    const extras = [];
    items.forEach(o => {
      o.on += (target(o) - o.on) * (1 - Math.exp(-dt * 11));
      const s = pleats[o.k] + D * .47, a = index(s), t0 = step(o.k) + .12 + (o.i % goods[o.k].cols) * .008 + (o.i / goods[o.k].cols | 0) * .015;
      const g = smooth(t0, t0 + .07, p), k = g * o.on; if (k < .01) return;
      const y = PY[a] + THICK, z = PZ[a] + o.z + .01;
      for (const [m, col, dy] of goods[o.k].parts) extras.push([m, col, place(o.x, y + dy * k + (1 - g) * .06, z, k, 0, o.ry)]);
    });
    // La salle : les tables se lèvent du sol, une seule s'allume
    const lift = smooth(7.15, 7.45, p) * (p < 9.4);
    if (lift > .01) {
      const f = index(ROOM + RD / 2), y = PY[f] + THICK, z = PZ[f];
      TABLES.forEach(([x, tz], i) => {
        const k = lift, on = i === HELD; extras.push([foot, NIGHT, place(x, y, z + tz, k)], [top0, on && seat > .5 ? YELLOW : ICE, place(x, y, z + tz, k * (on ? 1 + .12 * sin(seat * PI) : 1))]);
        for (const [a, b] of [[-.155, 0], [.155, 0], [0, -.155], [0, .155]]) extras.push([stool, NIGHT2, place(x + a * .92, y, z + tz + b * .92, k)]);
      });
    }
    // Le point fort des ventes
    const high = smooth(9.2, 9.4, p) * (1 - smooth(10.3, 10.6, p));
    if (high > .01) { const f = index(PEAK); extras.push([stem, NIGHT, place(0, PY[f], PZ[f], high)], [pin, YELLOW, place(0, PY[f] + .33 * high, PZ[f], high)]); }
    // Le viseur de l'appareil photo et la ligne de lecture
    const v = smooth(2.92, 3.04, p) * (1 - smooth(3.86, 3.95, p));
    if (v > .01) {
      const top = PY[index(INVOICE)] + .04, bot = PY[index(FOOT)] + .06, X = .6 + (1 - v) * .12, z = HANG + .02, e = .016 * v, l = .17;
      for (const x of [-1, 1]) for (const [y, d] of [[top, -1], [bot, 1]]) {
        extras.push([unit, NIGHT, place(x * (X - l / 2), y, z, 1, 0, 0, [l, e, e]), 1], [unit, NIGHT, place(x * X, y + d * l / 2, z, 1, 0, 0, [e, l, e]), 1]);
      }
      const r = i => PY[index(pleats[i] + D + RAIL)] - .012, sy = track(p, [[3.02, top], [step(0), r(0)], [step(0) + .19, r(0)], [step(1), r(1)], [step(1) + .19, r(1)], [step(2), r(2)], [step(2) + .1, r(2)], [3.84, bot]]);
      extras.push([unit, YELLOW, place(0, sy, HANG + .05, 1, 0, 0, [1.2 * v, .016, .01]), 1]);
    }
    const c = {}; for (const k in K) c[k] = track(p, K[k]);
    [c.y, c.z] = aim(p); c.free = max(smooth(8.3, 8.6, p) * (1 - smooth(10.5, 10.9, p)), .45 * smooth(6.6, 7, p) * (1 - smooth(8.3, 8.6, p))); c.wall = p > 8.6 ? PZ[index(FILE)] - HANG : 0; c.yaw += px * .06;
    turnWall(c);
    const VP = render(c, extras);
    if (tag) { const f = index(PEAK), v = [0, PY[f] + .56, PZ[f]], q = i => VP[i] * v[0] + VP[4 + i] * v[1] + VP[8 + i] * v[2] + VP[12 + i]; tag.style.opacity = high; tag.style.transform = `translate(${(q(0) / q(3) * .5 + .5) * canvas.clientWidth}px,${(.5 - q(1) / q(3) * .5) * canvas.clientHeight}px) translate(-50%,-100%)`; }
  }

  printed = a => {
    reveal = { a, t: 0 }; const y = 325 + Object.keys(sold).filter(k => sold[k]).indexOf(a) * 92, h = TICKET_L * 1000;
    TICK.hot = [.05, (y - 64) / h, .95, (y + 22) / h]; tPulse = 1;
    MENU[a].uses.forEach(([i]) => { pulse[i] = 1; RAILS[i].draw(); }); COVER.draw(); writeTicket(); dirty = true;
  };
  cleared = () => { reveal = { a: null, t: 1 }; tPulse = 0; TICK.draw(); COVER.draw(); RAILS.forEach(z => z.draw()); writeTicket(); dirty = true; };

  RAILS.forEach(z => { z.hot = [.6, .52, .95, .93]; }); SEAT.hot = [.36, .56, .96, .97];
  addEventListener('resize', layout); if (matchMedia('(hover: hover)').matches) addEventListener('pointermove', e => { pxT = e.clientX / innerWidth * 2 - 1; }, { passive: true });
  new IntersectionObserver(e => { visible = e[0].isIntersecting; dirty = true; }).observe(stage);
  Promise.all([document.fonts.load('600 40px "IBM Plex Mono"'), document.fonts.load('400 40px "IBM Plex Mono"')]).catch(() => {}).then(() => {
    layout(); p = progress(); zones.forEach(z => z.draw()); last = performance.now(); requestAnimationFrame(frame); canvas.classList.add('pret');
    document.fonts.ready.then(layout); addEventListener('load', layout);
  });
})();
