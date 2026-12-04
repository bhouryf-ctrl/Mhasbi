// ---------------------------------------------------------------------------
// Backend simulé dans le navigateur : reprend les règles du backend Symfony
// (valorisation PEPS/CMUP/DEPS, recettes, contrôles, doublons, apprentissage).
// Montants en millimes, quantités en unité de base (g, ml, unité).
// ---------------------------------------------------------------------------
const FB = (() => {
  const db = { cafe: { name: 'Café Démo', method: 'fifo' }, products: [], articles: [], suppliers: [], invoices: [], closures: [], movements: [], mappings: {}, aliases: {} };
  let seq = 1;
  const id = () => seq++;
  const key = (s) => String(s).toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/[^a-z0-9%,./]+/g, ' ').replace(/\s+/g, ' ').trim();
  const ymd = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  const addDays = (s, n) => { const d = new Date(s + 'T12:00'); d.setDate(d.getDate() + n); return ymd(d); };
  const todayStr = () => ymd(new Date());
  const fail = (status, errors) => { const e = new Error(errors.join(' ')); e.status = status; e.errors = errors; throw e; };
  const P = (pid) => db.products.find((p) => p.id === +pid) || fail(404, ['Introuvable.']);
  const A = (aid) => db.articles.find((a) => a.id === +aid) || fail(404, ['Introuvable.']);
  const close = (a, b) => Math.abs(a - b) <= Math.max(10, Math.round(Math.abs(b) * 0.005));
  const money = (m) => (m < 0 ? '−' : '') + (Math.abs(m) / 1000).toLocaleString('fr-FR', { minimumFractionDigits: 3 }) + ' DT';

  // --- Valorisation -------------------------------------------------------
  function receive(p, qty, unitCost, date) {
    const cur = p.quantity;
    p.avg = cur > 0 && p.avg > 0 ? (cur * p.avg + qty * unitCost) / (cur + qty) : unitCost;
    p.last = unitCost; p.quantity = cur + qty;
    const lotQty = cur < 0 ? qty + cur : qty;
    if (lotQty > 0) p.lots.push({ date, remaining: lotQty, cost: unitCost, n: id() });
  }
  function consume(p, qty) {
    let lots = p.lots.filter((l) => l.remaining > 0).sort((a, b) => a.date.localeCompare(b.date) || a.n - b.n);
    if (db.cafe.method === 'lifo') lots = lots.reverse();
    let rest = qty, cost = 0;
    for (const l of lots) { if (!rest) break; const t = Math.min(rest, l.remaining); l.remaining -= t; cost += t * l.cost; rest -= t; }
    const fb = p.avg > 0 ? p.avg : p.last;
    cost += rest * fb;
    if (db.cafe.method === 'wavg') cost = qty * fb;
    p.quantity -= qty;
    return Math.round(cost);
  }
  function stockValue(p) {
    if (p.quantity <= 0) return 0;
    if (db.cafe.method === 'wavg') return Math.round(p.quantity * p.avg);
    return Math.round(p.lots.reduce((s, l) => s + l.remaining * l.cost, 0));
  }
  function describe(p) {
    const q = p.quantity, u = { g: 'g', ml: 'ml', u: 'unité' }[p.unit];
    if (p.container && q > 0) {
      const full = Math.floor(q / p.container), rest = q % p.container, parts = [];
      if (full) parts.push(full + ' plein' + (full > 1 ? 's' : ''));
      if (rest) parts.push('entamé : ' + rest + ' ' + u);
      return parts.join(' + ');
    }
    const dec = (v) => v.toLocaleString('fr-FR', { maximumFractionDigits: 3 });
    if (p.unit === 'g') return Math.abs(q) >= 1000 ? dec(q / 1000) + ' kg' : q + ' g';
    if (p.unit === 'ml') return Math.abs(q) >= 1000 ? dec(q / 1000) + ' l' : q + ' ml';
    return q + ' unité' + (Math.abs(q) > 1 ? 's' : '');
  }
  const move = (p, type, qty, value, date, extra = {}) => db.movements.push({ id: id(), productId: p.id, type, quantity: qty, value, date, reason: null, ...extra });

  // --- Contrôles ----------------------------------------------------------
  const LBL = { supplier: 'Fournisseur', number: 'Numéro de facture', issuedOn: 'Date', total: 'total', quantity: 'quantité' };
  function checkInvoice(i) {
    const out = [], add = (field, message) => out.push({ field, message });
    for (const [f, c] of Object.entries(i.confidence || {})) if (c < 0.85) add(f, `${LBL[f] || f} : lecture incertaine, à vérifier.`);
    if (!i.supplierId) add('supplier', 'Fournisseur à choisir.');
    if (!i.number) add('number', 'Numéro de facture manquant.');
    if (!i.issuedOn) add('issuedOn', 'Date de facture manquante.');
    let sum = 0;
    i.lines.forEach((l, n) => {
      sum += l.total;
      for (const [f, c] of Object.entries(l.confidence || {})) if (c < 0.85) add(`lines.${n}.${f}`, `Ligne ${n + 1}, ${LBL[f] || f} : lecture incertaine, à vérifier.`);
      const exp = Math.round(l.quantity * l.unitPrice);
      if (!close(exp, l.total)) add(`lines.${n}.total`, `Ligne ${n + 1} : quantité × prix = ${money(exp)}, mais le total lu est ${money(l.total)}.`);
      if (!l.productId || !l.conversion) add(`lines.${n}.product`, `Ligne ${n + 1} (« ${l.designation} ») : produit à associer.`);
    });
    if (i.totalExclTax != null && i.lines.length && !close(sum, i.totalExclTax)) add('totalExclTax', `La somme des lignes (${money(sum)}) ne correspond pas au total HT (${money(i.totalExclTax)}).`);
    if (i.totalExclTax != null && i.totalTax != null && i.totalInclTax != null && !close(i.totalExclTax + i.totalTax + i.stampDuty, i.totalInclTax))
      add('totalInclTax', `HT + TVA + timbre = ${money(i.totalExclTax + i.totalTax + i.stampDuty)}, mais le TTC lu est ${money(i.totalInclTax)}.`);
    return out;
  }
  function checkClosure(c) {
    const out = [], add = (field, message) => out.push({ field, message });
    if (!c.businessDate) add('businessDate', 'Date de clôture manquante.');
    let sum = 0, all = true;
    c.lines.forEach((l, n) => {
      const a = l.articleId && db.articles.find((x) => x.id === l.articleId);
      if (!a) add(`lines.${n}.article`, `« ${l.label} » : article à associer.`);
      else if (!a.recipe.length) add(`lines.${n}.article`, `« ${a.name} » n'a pas de fiche recette.`);
      if (l.amount == null) all = false; else sum += l.amount;
    });
    if (all && c.totalCollected != null && c.lines.length && !close(sum, c.totalCollected)) add('totalCollected', `La somme des ventes (${money(sum)}) ne correspond pas au total encaissé (${money(c.totalCollected)}).`);
    if (c.totalCollected != null && c.cashAmount != null && c.cardAmount != null && !close(c.cashAmount + c.cardAmount, c.totalCollected)) add('cashAmount', 'Espèces + carte ne correspondent pas au total encaissé.');
    return out;
  }

  // --- Suggestions et validation -----------------------------------------
  function suggestInvoice(i) {
    if (!i.supplierId) return;
    for (const l of i.lines) if (!l.productId) { const m = db.mappings[i.supplierId + '|' + key(l.designation)]; if (m) { l.productId = m.productId; l.conversion = m.conversion; } }
  }
  function suggestClosure(c) {
    for (const l of c.lines) if (!l.articleId) {
      l.articleId = db.aliases[key(l.label)] ?? db.articles.find((a) => key(a.name) === key(l.label))?.id ?? null;
    }
  }
  function validateInvoice(i) {
    const errs = [];
    if (i.status !== 'to_verify') errs.push('Cette facture est déjà validée.');
    if (!i.supplierId) errs.push('Choisissez le fournisseur.');
    if (!i.number) errs.push('Indiquez le numéro de facture.');
    if (!i.issuedOn) errs.push('Indiquez la date de la facture.');
    if (!i.lines.length) errs.push("La facture n'a aucune ligne.");
    i.lines.forEach((l, n) => {
      if (!l.productId || !(l.conversion > 0)) errs.push(`Ligne ${n + 1} (« ${l.designation} ») : associez un produit et sa conversion.`);
      else if (Math.round(l.quantity * l.conversion) <= 0) errs.push(`Ligne ${n + 1} (« ${l.designation} ») : la quantité doit être positive.`);
    });
    if (!errs.length) {
      const dup = db.invoices.find((o) => o !== i && o.status === 'validated' && o.supplierId === i.supplierId && key(o.number) === key(i.number));
      if (dup) errs.push(`Doublon : la facture n° ${i.number} de ${db.suppliers.find((s) => s.id === i.supplierId).name} est déjà enregistrée.`);
    }
    if (errs.length) fail(422, errs);
    for (const l of i.lines) {
      const p = P(l.productId), q = Math.round(l.quantity * l.conversion);
      receive(p, q, l.total / q, i.issuedOn);
      move(p, 'purchase', q, l.total, i.issuedOn, { invoiceId: i.id });
      db.mappings[i.supplierId + '|' + key(l.designation)] = { productId: l.productId, conversion: l.conversion };
    }
    i.status = 'validated'; i.validatedAt = new Date().toISOString();
  }
  function validateClosure(c) {
    const errs = [];
    if (c.status !== 'to_verify') errs.push('Cette clôture est déjà validée.');
    if (!c.businessDate) errs.push('Indiquez la date de la clôture.');
    if (!c.lines.length) errs.push("Le bordereau n'a aucune vente.");
    for (const l of c.lines) {
      const a = l.articleId && db.articles.find((x) => x.id === l.articleId);
      if (!a) errs.push(`« ${l.label} » : associez cet article de caisse.`);
      else if (!a.recipe.length) errs.push(`« ${a.name} » : créez sa fiche recette avant de valider.`);
    }
    if (!errs.length && db.closures.some((o) => o !== c && o.status === 'validated' && o.register === c.register && o.businessDate === c.businessDate))
      errs.push(`Doublon : un bordereau de la caisse « ${c.register} » est déjà validé pour le ${new Date(c.businessDate + 'T12:00').toLocaleDateString('fr-FR')}.`);
    if (errs.length) fail(422, errs);
    const totals = new Map();
    for (const l of c.lines) for (const r of A(l.articleId).recipe) totals.set(r.productId, (totals.get(r.productId) || 0) + r.quantity * l.quantity);
    for (const [pid, q] of totals) { if (q <= 0) continue; const p = P(pid); move(p, 'sale', -q, -consume(p, q), c.businessDate, { closureId: c.id }); }
    for (const l of c.lines) { const a = A(l.articleId); if (key(l.label) !== key(a.name)) db.aliases[key(l.label)] = a.id; }
    c.status = 'validated'; c.validatedAt = new Date().toISOString();
  }

  // --- Présentation -------------------------------------------------------
  const pProduct = (p) => ({ id: p.id, name: p.name, unit: p.unit, quantity: p.quantity, display: describe(p), value: stockValue(p), minThreshold: p.min, belowThreshold: p.min > 0 && p.quantity < p.min, containerSize: p.container });
  const pSupplier = (s) => ({ id: s.id, name: s.name, taxId: s.taxId ?? null });
  const pArticle = (a) => ({ ...a, recipe: a.recipe.map((r) => { const p = P(r.productId); return { productId: p.id, product: p.name, unit: p.unit, quantity: r.quantity }; }) });
  const pInvoice = (i) => ({ ...i, supplier: i.supplierId ? pSupplier(db.suppliers.find((s) => s.id === i.supplierId)) : null, pageCount: i.pages,
    lines: i.lines.map((l) => ({ ...l, product: l.productId ? P(l.productId).name : null, baseQuantity: l.conversion ? Math.round(l.quantity * l.conversion) : null })),
    issues: i.status === 'validated' ? [] : checkInvoice(i) });
  const pClosure = (c) => ({ ...c, pageCount: c.pages, lines: c.lines.map((l) => ({ ...l, article: l.articleId ? A(l.articleId).name : null })), issues: c.status === 'validated' ? [] : checkClosure(c) });

  // --- Statistiques -------------------------------------------------------
  function dashboard(from, to) {
    const inRange = (d, f, t) => d >= f && d <= t;
    const days = Math.round((new Date(to + 'T12:00') - new Date(from + 'T12:00')) / 864e5) + 1;
    const pt = addDays(from, -1), pf = addDays(pt, -(days - 1));
    const vc = db.closures.filter((c) => c.status === 'validated');
    const rev = (f, t) => vc.filter((c) => inRange(c.businessDate, f, t)).reduce((s, c) => s + (c.totalCollected || 0), 0);
    const byDay = {};
    vc.filter((c) => inRange(c.businessDate, from, to)).forEach((c) => byDay[c.businessDate] = (byDay[c.businessDate] || 0) + (c.totalCollected || 0));
    const sales = {};
    vc.filter((c) => inRange(c.businessDate, from, to)).forEach((c) => c.lines.forEach((l) => { const n = A(l.articleId).name; sales[n] ??= { article: n, quantity: 0, amount: 0 }; sales[n].quantity += l.quantity; sales[n].amount += l.amount || 0; }));
    const cons = {};
    db.movements.filter((m) => m.type === 'sale' && inRange(m.date, from, to)).forEach((m) => { const p = P(m.productId); cons[p.name] ??= { product: p.name, unit: p.unit, quantity: 0, cost: 0 }; cons[p.name].quantity -= m.quantity; cons[p.name].cost -= m.value; });
    const revenue = rev(from, to), previous = rev(pf, pt);
    return { revenue, previousRevenue: previous, revenueChange: previous ? Math.round((revenue - previous) / previous * 1000) / 10 : null,
      revenueByDay: Object.keys(byDay).sort().map((d) => ({ date: d, revenue: byDay[d] })),
      salesByArticle: Object.values(sales).sort((a, b) => b.quantity - a.quantity || a.article.localeCompare(b.article)),
      consumption: Object.values(cons).sort((a, b) => a.product.localeCompare(b.product)) };
  }

  // --- Routes -------------------------------------------------------------
  const body = (b) => b || {};
  const routes = [
    ['POST', /^\/api\/login$/, (m, b) => { if (b.email !== 'demo@mhasbi.test' || b.password !== 'demo-mhasbi-2026') fail(401, ['E-mail ou mot de passe incorrect.']); return { token: 'demo' }; }],
    ['GET', /^\/api\/me$/, () => ({ cafe: db.cafe.name, menuUrl: 'menu', valuationMethod: db.cafe.method })],
    ['PATCH', /^\/api\/settings$/, (m, b) => { if (!['fifo', 'wavg', 'lifo'].includes(b.valuationMethod)) fail(422, ['Méthode attendue : fifo, wavg ou lifo.']); db.cafe.method = b.valuationMethod; return { valuationMethod: b.valuationMethod }; }],
    ['GET', /^\/api\/products$/, () => db.products.map(pProduct)],
    ['GET', /^\/api\/suppliers$/, () => db.suppliers.map(pSupplier)],
    ['GET', /^\/api\/articles$/, () => db.articles.map(pArticle)],
    ['PATCH', /^\/api\/articles\/(\d+)$/, (m, b) => { const a = A(m[1]); if ('salePrice' in b) a.salePrice = Math.max(0, b.salePrice); if ('visibleOnMenu' in b) a.visibleOnMenu = !!b.visibleOnMenu; return pArticle(a); }],
    ['GET', /^\/api\/alerts$/, () => ({ lowStock: db.products.filter((p) => p.min > 0 && p.quantity < p.min).map(pProduct) })],
    ['GET', /^\/api\/invoices\?status=(\w+)$/, (m) => db.invoices.filter((i) => i.status === m[1]).map(pInvoice)],
    ['GET', /^\/api\/closures\?status=(\w+)$/, (m) => db.closures.filter((c) => c.status === m[1]).map(pClosure)],
    ['POST', /^\/api\/invoices$/, (m, b) => { const i = { id: id(), status: 'to_verify', supplierId: null, readSupplierName: null, number: null, issuedOn: null, totalExclTax: null, totalTax: null, stampDuty: 0, totalInclTax: null, pages: b.pages, lines: [], confidence: {} }; db.invoices.unshift(i); return pInvoice(i); }],
    ['POST', /^\/api\/closures$/, (m, b) => { const c = { id: id(), status: 'to_verify', register: b.register || '1', businessDate: b.businessDate || null, totalCollected: null, cashAmount: null, cardAmount: null, pages: b.pages, lines: [] }; db.closures.unshift(c); return pClosure(c); }],
    ['GET', /^\/api\/invoices\/(\d+)$/, (m) => pInvoice(db.invoices.find((i) => i.id === +m[1]) || fail(404, ['Introuvable.']))],
    ['GET', /^\/api\/closures\/(\d+)$/, (m) => pClosure(db.closures.find((c) => c.id === +m[1]) || fail(404, ['Introuvable.']))],
    ['PUT', /^\/api\/invoices\/(\d+)$/, (m, b) => {
      const i = db.invoices.find((x) => x.id === +m[1]) || fail(404, ['Introuvable.']);
      if (i.status !== 'to_verify') fail(422, ['Cette facture ne peut plus être modifiée.']);
      Object.assign(i, { supplierId: b.supplierId, number: b.number || null, issuedOn: b.issuedOn, totalExclTax: b.totalExclTax, totalTax: b.totalTax, stampDuty: b.stampDuty || 0, totalInclTax: b.totalInclTax });
      i.confidence = {};
      i.lines = b.lines.map((l) => ({ designation: l.designation, quantity: l.quantity, unit: null, unitPrice: l.unitPrice, total: l.total, productId: l.productId, conversion: l.productId ? l.conversion : null, confidence: {} }));
      suggestInvoice(i); return pInvoice(i);
    }],
    ['PUT', /^\/api\/closures\/(\d+)$/, (m, b) => {
      const c = db.closures.find((x) => x.id === +m[1]) || fail(404, ['Introuvable.']);
      if (c.status !== 'to_verify') fail(422, ['Cette clôture ne peut plus être modifiée.']);
      Object.assign(c, { register: b.register, businessDate: b.businessDate, totalCollected: b.totalCollected, cashAmount: b.cashAmount, cardAmount: b.cardAmount });
      c.lines = b.lines.map((l) => ({ label: l.label, quantity: l.quantity, amount: l.amount, articleId: l.articleId }));
      suggestClosure(c); return pClosure(c);
    }],
    ['POST', /^\/api\/invoices\/(\d+)\/validate$/, (m) => { const i = db.invoices.find((x) => x.id === +m[1]); validateInvoice(i); return pInvoice(i); }],
    ['POST', /^\/api\/closures\/(\d+)\/validate$/, (m) => { const c = db.closures.find((x) => x.id === +m[1]); validateClosure(c); return pClosure(c); }],
    ['GET', /^\/api\/stock$/, () => { const ps = db.products.map(pProduct); return { valuationMethod: db.cafe.method, totalValue: ps.reduce((s, p) => s + p.value, 0), products: ps }; }],
    ['GET', /^\/api\/stock\/(\d+)\/movements$/, (m) => { const p = P(m[1]); return { product: pProduct(p), movements: db.movements.filter((x) => x.productId === p.id).sort((a, b) => b.date.localeCompare(a.date) || b.id - a.id).slice(0, 200) }; }],
    ['POST', /^\/api\/stock\/(\d+)\/losses$/, (m, b) => {
      const p = P(m[1]);
      if (!(b.quantity > 0)) fail(422, ['La quantité perdue doit être positive.']);
      if (!b.reason) fail(422, ['Indiquez le motif de la perte.']);
      move(p, 'loss', -b.quantity, -consume(p, b.quantity), todayStr(), { reason: b.reason }); return {};
    }],
    ['POST', /^\/api\/inventory$/, (m, b) => {
      const date = todayStr();
      const gaps = b.counts.map(({ productId, counted }) => {
        const p = P(productId), theo = p.quantity, gap = counted - theo;
        if (counted < 0 || Number.isNaN(counted)) fail(422, [`« ${p.name} » : quantité comptée invalide.`]);
        let value = 0;
        if (gap < 0) value = -consume(p, -gap);
        else if (gap > 0) { const c = p.last || p.avg; receive(p, gap, c, date); value = Math.round(gap * c); }
        if (gap) move(p, 'inventory', gap, value, date, { reason: 'Inventaire' });
        return { productId: p.id, product: p.name, unit: p.unit, theoretical: theo, counted, gap, value };
      });
      return { date, totalGapValue: gaps.reduce((s, g) => s + g.value, 0), gaps };
    }],
    ['GET', /^\/api\/dashboard$/, () => { const to = todayStr(); return dashboard(addDays(to, -6), to); }],
  ];

  async function request(method, path, b) {
    await new Promise((r) => setTimeout(r, 120));
    for (const [m, re, fn] of routes) {
      const match = method === m && path.match(re);
      if (match) return JSON.parse(JSON.stringify(fn(match, body(b))));
    }
    fail(404, ['Introuvable.']);
  }

  // --- Café de démonstration (14 jours) ---------------------------------
  (function seed() {
    const prod = (name, unit, min, container = null) => { const p = { id: id(), name, unit, quantity: 0, avg: 0, last: 0, min, container, lots: [] }; db.products.push(p); return p; };
    const coffee = prod('Café en grain', 'g', 1500), milk = prod('Lait', 'ml', 6000), choc = prod('Chocolat en poudre', 'g', 500),
      tea = prod('Sachet de thé', 'u', 30), syrup = prod('Sirop', 'ml', 700, 700), soda = prod('Canette de soda', 'u', 24);
    const art = (name, cat, price, recipe, desc = null) => { const a = { id: id(), name, description: desc, category: cat, salePrice: price, vatRate: 19, visibleOnMenu: true, position: db.articles.length, recipe: recipe.map(([p, q]) => ({ productId: p.id, quantity: q })) }; db.articles.push(a); return a; };
    const A_ = {
      Expresso: art('Expresso', 'Boissons chaudes', 1500, [[coffee, 14]], 'Pur arabica, torréfié à Tunis'),
      Noisette: art('Noisette', 'Boissons chaudes', 1800, [[coffee, 14], [milk, 20]]),
      Cappuccino: art('Cappuccino', 'Boissons chaudes', 3500, [[coffee, 14], [milk, 120]]),
      'Café latte': art('Café latte', 'Boissons chaudes', 4000, [[coffee, 14], [milk, 200]]),
      'Chocolat chaud': art('Chocolat chaud', 'Boissons chaudes', 4000, [[choc, 25], [milk, 200]]),
      Thé: art('Thé', 'Boissons chaudes', 1200, [[tea, 1]]),
      Sirop: art('Sirop', 'Boissons fraîches', 1000, [[syrup, 20]]),
      'Canette de soda': art('Canette de soda', 'Boissons fraîches', 2500, [[soda, 1]]),
    };
    const sup = (name, taxId) => { const s = { id: id(), name, taxId }; db.suppliers.push(s); return s; };
    const roaster = sup('Torréfaction du Sud', '1234567/A/M/000'), dairy = sup('Laiterie Centrale'), drinks = sup('Boissons & Co');
    const start = addDays(todayStr(), -14);
    const inv = (s, number, date, lines) => {
      const ls = lines.map(([designation, quantity, unitPrice, p, conversion]) => ({ designation, quantity, unit: 'u', unitPrice, total: Math.round(quantity * unitPrice), productId: p.id, conversion, confidence: {} }));
      const ht = ls.reduce((t, l) => t + l.total, 0), tva = Math.round(ht * 0.19);
      const i = { id: id(), status: 'to_verify', supplierId: s.id, readSupplierName: null, number, issuedOn: date, totalExclTax: ht, totalTax: tva, stampDuty: 1000, totalInclTax: ht + tva + 1000, pages: 1, lines: ls, confidence: {} };
      db.invoices.push(i); validateInvoice(i);
    };
    inv(roaster, 'TS-2611', start, [['Café grain Lavazza 1 kg', 6, 32000, coffee, 1000], ['Chocolat poudre 1 kg', 2, 18000, choc, 1000]]);
    inv(dairy, 'LC-0412', start, [['Lait demi-écrémé 1 L', 24, 1450, milk, 1000]]);
    inv(drinks, 'BC-889', start, [['Sirop fraise 70 cl', 3, 8400, syrup, 700], ['Canette soda 33 cl x24', 3, 19200, soda, 24], ['Thé vert boîte 100 sachets', 1, 9500, tea, 100]]);
    inv(dairy, 'LC-0419', addDays(start, 3), [['Lait demi-écrémé 1 L', 24, 1500, milk, 1000]]);
    inv(roaster, 'TS-2615', addDays(start, 4), [['Café grain Lavazza 1 kg', 4, 32500, coffee, 1000]]);
    inv(roaster, 'TS-2617', addDays(start, 8), [['Café grain Lavazza 1 kg', 6, 33000, coffee, 1000]]);
    inv(dairy, 'LC-0426', addDays(start, 9), [['Lait demi-écrémé 1 L', 24, 1500, milk, 1000]]);
    inv(drinks, 'BC-902', addDays(start, 9), [['Canette soda 33 cl x24', 2, 19200, soda, 24], ['Thé vert boîte 100 sachets', 1, 9500, tea, 100]]);
    const labels = { EXPRESSO: 'Expresso', NOISETTE: 'Noisette', CAPPUCCINO: 'Cappuccino', 'CAFE LATTE': 'Café latte', CHOCOLAT: 'Chocolat chaud', THE: 'Thé', SIROP: 'Sirop', 'SODA 33CL': 'Canette de soda' };
    for (let d = 0; d < 14; d++) {
      const lines = Object.entries(labels).map(([label, name]) => {
        const q = { Expresso: 38 + (3 * d) % 11, Noisette: 12 + d % 4, Cappuccino: 9 + d % 3, 'Café latte': 4 + d % 2, 'Chocolat chaud': 3 + d % 3, Thé: 6 + d % 4, Sirop: 5 + d % 3 }[name] ?? 6 + d % 5;
        return { label, quantity: q, amount: q * A_[name].salePrice, articleId: A_[name].id };
      });
      const total = lines.reduce((s, l) => s + l.amount, 0);
      const c = { id: id(), status: 'to_verify', register: '1', businessDate: addDays(start, d), totalCollected: total, cashAmount: Math.round(total * 0.8), cardAmount: total - Math.round(total * 0.8), pages: 1, lines };
      db.closures.push(c); validateClosure(c);
    }
    const pending = { id: id(), status: 'to_verify', supplierId: roaster.id, readSupplierName: null, number: 'TS-2618', issuedOn: todayStr(), totalExclTax: 111000, totalTax: 21090, stampDuty: 1000, totalInclTax: 133090, pages: 1, confidence: { number: 0.97, issuedOn: 0.62 },
      lines: [{ designation: 'Café grain Lavazza 1 kg', quantity: 3, unit: 'u', unitPrice: 33000, total: 99000, productId: null, conversion: null, confidence: {} },
              { designation: 'Gobelets carton 25 cl x50', quantity: 2, unit: 'u', unitPrice: 6500, total: 12000, productId: null, conversion: null, confidence: { total: 0.55 } }] };
    suggestInvoice(pending);
    db.invoices.unshift(pending);
  })();

  return { request, db, menu: () => ({ cafe: db.cafe.name, articles: db.articles.filter((a) => a.visibleOnMenu) }) };
})();
