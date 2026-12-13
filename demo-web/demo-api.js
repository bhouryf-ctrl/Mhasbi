// ---------------------------------------------------------------------------
// Serveur de démonstration dans le navigateur : la vraie application Flutter
// tourne sans backend. Les appels /api/* sont interceptés et servis à partir
// d'un instantané du café de démonstration (snapshot.js), avec les modifications
// gardées en mémoire le temps de la visite.
// ---------------------------------------------------------------------------
(() => {
  const S = window.MHASBI_SNAPSHOT;

  // L'horloge de l'application est calée sur la date de l'instantané, pour que
  // « aujourd'hui », « ce mois » et « cette semaine » correspondent aux données.
  const RealDate = Date;
  const shift = new RealDate(S.now).getTime() - RealDate.now();
  class DemoDate extends RealDate {
    constructor(...a) { super(...(a.length ? a : [RealDate.now() + shift])); }
    static now() { return RealDate.now() + shift; }
  }
  window.Date = DemoDate;

  const clone = (o) => JSON.parse(JSON.stringify(o));
  const get = clone(S.get);
  // La démo simule la lecture des photos : pas d'avertissement « lecture indisponible »
  for (const m of [get['/api/me'], ...Object.values(S.meByEmail ?? {})]) if (m) m.autoReading = true;
  const bin = Object.fromEntries(Object.entries(S.bin).map(([k, v]) => [k, new Blob([Uint8Array.from(atob(v.data), (c) => c.charCodeAt(0))], { type: v.type })]));
  let seq = 100000;
  const ymd = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  const parse = (s) => { const [y, m, d] = s.split('-').map(Number); return new RealDate(y, m - 1, d, 12); };
  const addDays = (s, n) => { const d = parse(s); d.setDate(d.getDate() + n); return ymd(d); };
  const monday = (s) => addDays(s, -((parse(s).getDay() + 6) % 7));
  const today = () => ymd(new DemoDate());
  const nowIso = () => new DemoDate().toISOString();

  class Fail extends Error { constructor(status, errors) { super(errors.join(' ')); this.status = status; this.errors = errors; } }
  const fail = (errors, status = 422) => { throw new Fail(status, errors); };

  // Comptes : on se connecte comme propriétaire, gérante ou employée ; tous partagent le même café
  for (const m of Object.values(S.meByEmail ?? {})) m.menuUrl = 'https://mhasbi.tn/menu/cafe-demo';
  get['/api/me'].menuUrl = 'https://mhasbi.tn/menu/cafe-demo';
  const me = () => get['/api/me'];
  const cafeMe = get['/api/me'];
  let adminMe = null, admin = null;
  const FEATURES = [
    ['photo_reading', 'Lecture des photos', 'Les factures et les bordereaux pris en photo sont lus automatiquement.'],
    ['sales_count', 'Comptage des ventes', 'Feuille de comptage des ventes par service, confiée au gérant ou à des employés.'],
    ['planning', 'Planning et présence', 'Planning par poste, règles des services, présence et planning de chaque employé.'],
    ['handover', 'Passation de service', 'Contrôle des produits suivis (chicha, verres…) à chaque changement de service.'],
    ['purchase_order', 'Bon de commande', 'Bon de commande proposé d\'après le stock bas.'],
    ['treasury', 'Trésorerie et charges', 'Caisse, banque, charges et charges récurrentes.'],
    ['payroll', 'Paie', 'Salaires et paiements des employés.'],
    ['exports', 'Export comptable', 'Export comptable ZIP pour le comptable.'],
    ['public_menu', 'Carte en ligne (QR code)', 'Page publique de la carte et son QR code.'],
  ];
  const featureList = () => FEATURES.map(([key, label, description]) => ({ key, label, description }));
  // Abonnements : formules, demandes du propriétaire, validation dans le back-office
  const PLANS = [
    { code: 'essentiel', name: 'Essentiel', tagline: 'Stock, factures, clôtures, bon de commande, carte en ligne et export comptable.', monthlyPrice: 29000, yearlyPrice: 290000, features: ['purchase_order', 'exports', 'public_menu'] },
    { code: 'pro', name: 'Pro', tagline: 'Tout l\'Essentiel, plus la lecture des photos, le comptage des ventes, la passation et la trésorerie.', monthlyPrice: 59000, yearlyPrice: 590000,
      features: ['photo_reading', 'sales_count', 'handover', 'purchase_order', 'treasury', 'exports', 'public_menu'] },
    { code: 'complet', name: 'Complet', tagline: 'Tout le Pro, plus le planning, la présence et la paie de l\'équipe.', monthlyPrice: 89000, yearlyPrice: 890000, features: FEATURES.map(([k]) => k) },
  ];
  const METHODS = { transfer: 'Virement bancaire', d17: 'D17', cash: 'Espèces' };
  const billing = { requests: [], nextId: 1,
    instructions: 'Virement bancaire : RIB 00 000 0000000000000 00 (Mhasbi)\nD17 : 00 000 000\nEspèces : à remettre à l\'équipe Mhasbi contre reçu.\nIndiquez le nom de votre établissement avec le paiement.' };
  const planOf = (code) => PLANS.find((p) => p.code === code) ?? fail([`Formule inconnue : ${code}.`]);
  const isoDay = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
  const daysUntil = (iso) => Math.round((new Date(iso + 'T00:00:00') - new Date(today() + 'T00:00:00')) / 86400000) + 1;
  // État d'abonnement d'un établissement de la démo → fonctionnalités ouvertes et cadenas
  const subState = (cafe) => {
    const active = !!cafe.plan && cafe.endsOn >= today();
    const plan = cafe.plan ? planOf(cafe.plan) : null;
    const closed = cafe.closedFeatures ?? [];
    cafe.features = Object.fromEntries(FEATURES.map(([k]) => [k, active && plan.features.includes(k) && !closed.includes(k)]));
    cafe.subscription = { plan: cafe.plan, planName: plan?.name ?? null, trial: !!cafe.trial, active, endsOn: cafe.endsOn, daysLeft: active ? daysUntil(cafe.endsOn) : 0,
      pendingRequest: billing.requests.some((r) => r.cafeId === cafe.id && r.status === 'pending') };
    if (cafe.id === 1) {
      for (const m of new Set([cafeMe, me()])) {
        if (m.role === 'admin') continue;
        Object.assign(m, { features: { ...cafe.features }, subscription: { ...cafe.subscription },
          lockedFeatures: FEATURES.map(([k]) => k).filter((k) => !cafe.features[k] && !closed.includes(k)) });
      }
    }
    return cafe;
  };
  const adminCafes = () => {
    if (!admin) {
      const trialEnd = cafeMe.subscription?.endsOn ?? addDays(today(), 29);
      admin = {
        features: featureList(),
        cafes: [
          [1, cafeMe.cafe ?? 'Café démo', 'cafe', 'Café', cafeMe.email, 6, '2026-09-02', 'complet', trialEnd, true],
          [2, 'Restaurant El Medina', 'restaurant', 'Restaurant', 'gerant@elmedina.tn', 9, '2026-10-14', 'complet', '2027-10-13', false],
          [3, 'Salon de thé Ettawfik', 'tearoom', 'Salon de thé', 'contact@ettawfik.tn', 4, '2026-12-01', 'pro', '2027-01-04', false],
          [4, 'Boulangerie Ennour', 'bakery', 'Boulangerie', null, 1, '2026-12-08', 'essentiel', '2026-12-10', false],
        ].map(([id, name, businessType, businessTypeLabel, owner, accounts, createdAt, plan, endsOn, trial]) =>
          ({ id, name, businessType, businessTypeLabel, owner, accounts, createdAt, plan, endsOn, trial, closedFeatures: [] })),
      };
      // Une demande d'un autre établissement attend déjà : le back-office a quelque chose à montrer
      billing.requests.push({ id: billing.nextId++, cafeId: 3, cafe: 'Salon de thé Ettawfik', plan: 'complet', planName: 'Complet', period: 'year', amount: 890000, method: 'transfer',
        methodLabel: METHODS.transfer, reference: 'VIR 20261212-0042', status: 'pending', requestedBy: 'contact@ettawfik.tn', createdAt: nowIso(), decidedAt: null, note: null });
    }
    admin.cafes.forEach(subState);
    return { ...admin, plans: PLANS, pendingRequests: billing.requests.filter((r) => r.status === 'pending').length, paymentInstructions: billing.instructions };
  };
  const cafeOne = () => adminCafes().cafes.find((c) => c.id === 1);
  const accounts = get['/api/accounts'] ?? [];
  const tempPassword = () => Array.from({ length: 3 }, () => Array.from({ length: 4 }, () => 'abcdefghjkmnpqrstuvwxyz23456789'[Math.floor(Math.random() * 31)]).join('')).join('-');
  const account = (id) => accounts.find((a) => a.id === +id) ?? fail(['Introuvable.'], 404);
  const roleLabels = { owner: 'Propriétaire', manager: 'Gérant', employee: 'Employé' };

  // --- Paie -----------------------------------------------------------------
  const money = (m) => (m / 1000).toFixed(3).replace('.', ',') + ' DT';
  function payroll(month) {
    const key = '/api/payroll?month=' + month;
    if (!get[key]) {
      get[key] = { month, employees: get['/api/employees'].filter((e) => e.active).map((e) => ({ employeeId: e.id, name: e.name, role: e.role, active: true, monthlySalary: e.monthlySalary ?? null, salary: e.monthlySalary ?? null, confirmed: false, note: null, advances: 0, paid: 0, remaining: e.monthlySalary ?? null, plannedMinutes: 0, payments: [] })) };
      refresh(get[key]);
    }
    return get[key];
  }
  function refresh(p, r) {
    for (const x of r ? [r] : p.employees) {
      x.payments.sort((a, b) => a.date.localeCompare(b.date));
      x.advances = x.payments.filter((y) => y.kind === 'advance').reduce((t, y) => t + y.amount, 0);
      x.paid = x.payments.reduce((t, y) => t + y.amount, 0);
      x.remaining = x.salary == null ? null : x.salary - x.paid;
    }
    p.totalSalary = p.employees.reduce((t, x) => t + (x.salary ?? 0), 0);
    p.totalPaid = p.employees.reduce((t, x) => t + x.paid, 0);
    p.totalRemaining = p.employees.reduce((t, x) => t + Math.max(0, x.remaining ?? 0), 0);
    p.toConfirm = p.employees.filter((x) => !x.confirmed && x.salary != null).length;
    return r;
  }

  // --- Planning -----------------------------------------------------------
  const employees = get['/api/employees'];
  const shifts = clone(S.shifts);
  const clock = (m) => `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`;
  const mins = (t) => { const m = /^([01]?\d|2[0-3])[:hH]([0-5]\d)$/.exec(String(t ?? '').trim()); if (!m) fail(['Heure au format HH:MM attendue.']); return +m[1] * 60 + +m[2]; };
  const hours = (m) => (m % 60 ? `${Math.floor(m / 60)} h ${String(m % 60).padStart(2, '0')}` : `${m / 60} h`);
  const employee = (id) => employees.find((e) => e.id === +id) ?? fail(['Introuvable.'], 404);
  function makeShift(b, id) {
    const e = employee(b.employeeId);
    if (!b.date) fail(['Date du service obligatoire.']);
    const s = mins(b.start), f = mins(b.end);
    if (s === f) fail(['Le début et la fin du service sont identiques.']);
    const minutes = ((f - s + 1440) % 1440) || 1440;
    const shift = { id, employeeId: e.id, employee: e.name, date: b.date, start: clock(s), end: clock(f), overnight: f <= s, minutes, note: b.note || null, post: b.post || null, attendance: b.attendance ?? null, attendanceNote: b.attendanceNote ?? null };
    const span = (x) => { const a = parse(x.date).getTime() / 60000 + mins(x.start); return [a, a + x.minutes]; };
    const [a, z] = span(shift);
    for (const o of shifts) {
      if (o.id === id || o.employeeId !== e.id) continue;
      const [oa, oz] = span(o);
      if (a < oz && oa < z) fail([`${e.name} travaille déjà de ${o.start} à ${o.end} ce jour-là.`]);
    }
    return shift;
  }
  function week(day) {
    const start = monday(day || today()), end = addDays(start, 6);
    const list = shifts.filter((s) => s.date >= start && s.date <= end).sort((x, y) => x.date.localeCompare(y.date) || x.start.localeCompare(y.start) || x.employee.localeCompare(y.employee));
    const planned = {};
    for (const s of list) planned[s.employeeId] = (planned[s.employeeId] ?? 0) + s.minutes;
    const team = [], warnings = [];
    for (const e of [...employees].sort((x, y) => x.name.localeCompare(y.name))) {
      const p = planned[e.id] ?? 0;
      if (!e.active && !p) continue;
      team.push({ ...e, plannedMinutes: p });
      if (e.weeklyHours != null && p > e.weeklyHours * 60) warnings.push(`${e.name} : ${hours(p)} prévues pour ${e.weeklyHours} h au contrat.`);
    }
    return { weekStart: start, weekEnd: end, employees: team, shifts: list, totalMinutes: list.reduce((t, s) => t + s.minutes, 0), warnings };
  }
  function saveEmployee(b, e) {
    const name = String(b.name ?? '').trim();
    if (!name) fail(['name : obligatoire']);
    const h = b.weeklyHours == null || b.weeklyHours === '' ? null : +b.weeklyHours;
    if (h != null && (h < 1 || h > 84)) fail(['Heures par semaine : entre 1 et 84.']);
    Object.assign(e, { name, role: b.role || null, phone: b.phone || null, weeklyHours: h, active: b.active ?? true });
    for (const k of ['monthlySalary', 'hiredOn', 'children', 'livesFar', 'preferredShift', 'restDays', 'posts']) if (k in b) e[k] = b[k];
    for (const s of shifts) if (s.employeeId === e.id) s.employee = name;
    return e;
  }

  function saveArticle(a, b) {
    if ('name' in b) a.name = String(b.name ?? '').trim() || fail(['Nom obligatoire.']);
    for (const k of ['description', 'salePrice', 'vatRate', 'visibleOnMenu']) if (k in b) a[k] = b[k];
    if ('category' in b) a.category = b.category || null;
    if (Array.isArray(b.recipe)) {
      a.recipe = b.recipe.map((r) => { const p = get['/api/products'].find((x) => x.id === +r.productId); return { productId: +r.productId, product: p?.name ?? '', unit: p?.unit ?? 'u', quantity: +r.quantity }; });
    }
    return a;
  }

  // --- Documents ----------------------------------------------------------
  const suppliers = get['/api/suppliers'];
  const products = get['/api/products'];
  const listOf = (kind) => get[`/api/${kind}`];
  // Les listes renvoient les mêmes objets que le détail : on remplace la ligne.
  const summary = (kind, d) => {
    const list = listOf(kind), i = list.findIndex((r) => r.id === d.id);
    if (i >= 0) list[i] = clone(d); else list.unshift(clone(d));
    get[`/api/${kind}?status=to_verify`] = list.filter((r) => r.status === 'to_verify');
  };
  function updateInvoice(d, b) {
    if ('supplierId' in b) d.supplier = b.supplierId == null ? null : clone(suppliers.find((s) => s.id === +b.supplierId) ?? null);
    for (const k of ['number', 'issuedOn', 'kind', 'dueDate', 'totalExclTax', 'totalTax', 'stampDuty', 'totalInclTax']) if (k in b) d[k] = b[k];
    if ('categoryId' in b) d.category = (get['/api/expense-categories'] ?? []).find((c) => c.id === +b.categoryId) ?? null;
    if (Array.isArray(b.lines)) {
      d.lines = b.lines.map((l) => {
        const p = products.find((x) => x.id === +l.productId);
        return { ...l, product: p?.name ?? null, baseQuantity: p && l.conversion ? Math.round(l.quantity * l.conversion) : null, confidence: [] };
      });
      if (b.totalExclTax == null) d.totalExclTax = d.lines.reduce((t, l) => t + (l.total || 0), 0);
    }
    d.issues = [];
    if (!d.supplier) d.issues.push({ field: 'supplier', message: 'Fournisseur à choisir.' });
    d.lines.forEach((l, i) => { if (d.kind === 'goods' && !l.productId) d.issues.push({ field: `lines.${i}.product`, message: `Ligne ${i + 1} (« ${l.designation} ») : produit à associer.` }); });
    return d;
  }
  function updateClosure(d, b) {
    for (const k of ['register', 'businessDate', 'totalCollected', 'cashAmount', 'cardAmount', 'covers']) if (k in b) d[k] = b[k];
    d.averageTicket = d.covers > 0 && d.totalCollected != null ? Math.floor(d.totalCollected / d.covers) : null;
    if (Array.isArray(b.lines)) d.lines = b.lines.map((l) => ({ ...l }));
    d.expectedCash = d.cashAmount;
    d.cashGap = d.countedCash == null || d.expectedCash == null ? null : d.countedCash - d.expectedCash;
    d.issues = [];
    return d;
  }

  // Lecture automatique simulée : une photo envoyée devient une facture ou un ticket à vérifier.
  async function upload(kind, form) {
    const files = form.getAll('pages[]');
    if (!files.length) fail(['Ajoutez au moins une photo.']);
    const id = ++seq;
    files.forEach((f, i) => { bin[`/api/${kind}/${id}/pages/${i + 1}`] = f; });
    let d;
    if (kind === 'invoices') {
      d = clone(get[`/api/invoices/${Math.max(...listOf('invoices').map((r) => r.id))}`]);
      Object.assign(d, { id, status: 'to_verify', number: `F-${String(id).slice(-4)}`, issuedOn: today(), createdAt: nowIso(), validatedAt: null, paidOn: null, paymentMethod: null });
    } else {
      const last = Math.max(...listOf('closures').map((r) => r.id));
      d = clone(get[`/api/closures/${last}`]);
      Object.assign(d, { id, status: 'to_verify', register: form.get('register') || '1', businessDate: form.get('businessDate') || today(), countedCash: null, cashGap: null, createdAt: nowIso(), validatedAt: null });
    }
    d.pageCount = files.length;
    get[`/api/${kind}/${id}`] = d;
    summary(kind, d);
    return [202, d];
  }

  // --- Routeur ------------------------------------------------------------
  const notInDemo = () => fail(['Non disponible dans la démo en ligne.'], 503);
  const routes = [
    ['POST', /^\/api\/logout$/, () => [204, null]],
    ['POST', /^\/api\/login$/, (b) => {
      const email = String(b.email ?? '').trim().toLowerCase();
      if (email === 'admin@mhasbi.tn') { adminMe ??= { email, name: 'Équipe Mhasbi', displayName: 'Équipe Mhasbi', role: 'admin', roleLabel: 'Administrateur', mustChangePassword: false }; get['/api/me'] = adminMe; return [200, { token: 'demo' }]; }
      if (me().role === 'admin') get['/api/me'] = cafeMe;
      const known = S.meByEmail?.[email];
      if (known) get['/api/me'] = { ...me(), ...clone(known), cafe: me().cafe };
      // Abonnement modifié pendant la visite (back-office) : le compte du café le reflète
      if (admin) subState(cafeOne());
      return [200, { token: 'demo', cafe: me().cafe }];
    }],
    // Back-office éditeur : les établissements et leurs fonctionnalités
    ['GET', /^\/api\/admin\/cafes$/, () => [200, adminCafes()]],
    ['PATCH', /^\/api\/admin\/cafes\/(\d+)$/, (b, _, id) => {
      const c = adminCafes().cafes.find((x) => x.id === +id) ?? fail(['Introuvable.'], 404);
      for (const [k, v] of Object.entries(b.features ?? {})) {
        c.closedFeatures = (c.closedFeatures ?? []).filter((x) => x !== k);
        if (!v) c.closedFeatures.push(k);
      }
      if ('plan' in b || 'planEndsOn' in b) {
        const plan = 'plan' in b ? b.plan : c.plan;
        if (plan) planOf(plan);
        c.trial = c.trial && plan === c.plan;
        c.plan = plan || null;
        c.endsOn = c.plan ? (b.planEndsOn ?? c.endsOn) : null;
      }
      subState(c);
      return [200, { features: c.features, subscription: c.subscription }];
    }],
    ['GET', /^\/api\/admin\/requests$/, (_, q) => [200, billing.requests.filter((r) => !q.get('status') || r.status === q.get('status')).slice().reverse()]],
    ['POST', /^\/api\/admin\/requests\/(\d+)\/(confirm|reject)$/, (b, _, id, action) => {
      const r = billing.requests.find((x) => x.id === +id) ?? fail(['Introuvable.'], 404);
      if (r.status !== 'pending') fail(['Cette demande est déjà traitée.']);
      Object.assign(r, { status: action === 'confirm' ? 'confirmed' : 'rejected', decidedAt: nowIso(), note: action === 'reject' ? (b.note || null) : null });
      const c = adminCafes().cafes.find((x) => x.id === r.cafeId);
      if (action === 'confirm' && c) {
        const start = c.plan === r.plan && !c.trial && c.endsOn >= today() ? new Date(c.endsOn + 'T00:00:00') : new Date(today() + 'T00:00:00');
        if (c.plan === r.plan && !c.trial && c.endsOn >= today()) start.setDate(start.getDate() + 1);
        const end = new Date(start); r.period === 'year' ? end.setFullYear(end.getFullYear() + 1) : end.setMonth(end.getMonth() + 1); end.setDate(end.getDate() - 1);
        Object.assign(c, { plan: r.plan, endsOn: isoDay(end), trial: false });
      }
      if (c) subState(c);
      return [200, { ...r, subscription: c?.subscription }];
    }],
    ['PUT', /^\/api\/admin\/plans\/(\w+)$/, (b, _, code) => {
      const p = planOf(code);
      Object.assign(p, { name: String(b.name ?? p.name).trim() || p.name, tagline: String(b.tagline ?? ''), monthlyPrice: +b.monthlyPrice || 0, yearlyPrice: +b.yearlyPrice || 0 });
      if (Array.isArray(b.features)) p.features = FEATURES.map(([k]) => k).filter((k) => b.features.includes(k));
      adminCafes();
      return [200, p];
    }],
    ['PUT', /^\/api\/admin\/settings$/, (b) => { billing.instructions = String(b.paymentInstructions ?? ''); return [200, { paymentInstructions: billing.instructions }]; }],
    // Abonnement côté propriétaire
    ['GET', /^\/api\/subscription$/, () => {
      if (me().role !== 'owner') fail(['Accès refusé.'], 403);
      const c = cafeOne();
      return [200, { current: c.subscription, plans: PLANS, features: featureList(), paymentInstructions: billing.instructions,
        requests: billing.requests.filter((r) => r.cafeId === 1).slice().reverse(), methods: Object.entries(METHODS).map(([key, label]) => ({ key, label })) }];
    }],
    ['POST', /^\/api\/subscription\/requests$/, (b) => {
      if (me().role !== 'owner') fail(['Accès refusé.'], 403);
      const plan = planOf(String(b.plan ?? ''));
      if (!['month', 'year'].includes(b.period)) fail(['Durée : au mois ou à l\'année.']);
      if (!METHODS[b.method]) fail(['Moyen de paiement : virement, D17 ou espèces.']);
      if (billing.requests.some((r) => r.cafeId === 1 && r.status === 'pending')) fail(['Une demande est déjà en attente : annulez-la pour en faire une autre.']);
      const r = { id: billing.nextId++, cafeId: 1, cafe: cafeOne().name, plan: plan.code, planName: plan.name, period: b.period, amount: b.period === 'year' ? plan.yearlyPrice : plan.monthlyPrice,
        method: b.method, methodLabel: METHODS[b.method], reference: String(b.reference ?? '').trim() || null, status: 'pending', requestedBy: me().email, createdAt: nowIso(), decidedAt: null, note: null };
      billing.requests.push(r);
      subState(cafeOne());
      return [201, r];
    }],
    ['DELETE', /^\/api\/subscription\/requests\/(\d+)$/, (_, __, id) => {
      const r = billing.requests.find((x) => x.id === +id && x.cafeId === 1) ?? fail(['Introuvable.'], 404);
      if (r.status !== 'pending') fail(['Cette demande est déjà traitée.']);
      Object.assign(r, { status: 'cancelled', decidedAt: nowIso() });
      subState(cafeOne());
      return [200, r];
    }],
    // Remise à zéro : jamais dans la démo partagée
    ['POST', /^\/api\/settings\/reset$/, () => fail(['La remise à zéro n\'est pas disponible dans la démo en ligne : elle fonctionne sur votre compte.'], 503)],
    ['PATCH', /^\/api\/me$/, (b) => {
      if ('newPassword' in b && String(b.newPassword).length < 12) fail(['Le nouveau mot de passe doit faire au moins 12 caractères.']);
      if ('name' in b) Object.assign(me(), { name: String(b.name).trim() || null, displayName: String(b.name).trim() || me().email.split('@')[0] });
      if ('eveningSummary' in b) me().eveningSummary = !!b.eveningSummary;
      const a = accounts.find((x) => x.email === me().email);
      if (a) Object.assign(a, { name: me().name, displayName: me().displayName, eveningSummary: me().eveningSummary });
      return [200, me()];
    }],
    ['GET', /^\/api\/my-planning$/, (_, q) => {
      const w = week(q.get('week')), id = me().employeeId;
      const mine = w.shifts.filter((s) => s.employeeId === id);
      return [200, { weekStart: w.weekStart, weekEnd: w.weekEnd, linked: id != null, employee: id == null ? null : employee(id).name, shifts: mine, totalMinutes: mine.reduce((t, s) => t + s.minutes, 0) }];
    }],
    ['GET', /^\/api\/accounts$/, () => [200, accounts.map((a) => ({ ...a, me: a.email === me().email }))]],
    ['POST', /^\/api\/accounts$/, (b) => {
      if (me().role !== 'owner') fail(['Réservé au propriétaire.'], 403);
      const email = String(b.email ?? '').trim().toLowerCase();
      if (!email.includes('@')) fail(['Adresse e-mail invalide.']);
      if (accounts.some((a) => a.email === email)) fail(['Cette adresse e-mail a déjà un compte Mhasbi.']);
      const role = b.role === 'manager' ? 'manager' : 'employee';
      const e = b.employeeId == null ? null : employee(b.employeeId);
      const a = { id: ++seq, email, name: b.name || null, displayName: b.name || email.split('@')[0], role, roleLabel: roleLabels[role], employeeId: e?.id ?? null, employee: e?.name ?? null, active: true, eveningSummary: false, me: false };
      accounts.push(a);
      return [201, { account: a, temporaryPassword: tempPassword() }];
    }],
    ['PUT', /^\/api\/accounts\/(\d+)$/, (b, _, id) => {
      const a = account(id);
      if (me().role === 'manager' && (a.role !== 'employee' || Object.keys(b).some((k) => k !== 'active'))) fail(['Le gérant peut seulement activer ou désactiver le compte d\'un employé.']);
      if (a.role === 'owner') fail(['Le compte du propriétaire ne se modifie pas d\'ici.']);
      if ('role' in b) Object.assign(a, { role: b.role === 'manager' ? 'manager' : 'employee', roleLabel: roleLabels[b.role === 'manager' ? 'manager' : 'employee'] });
      if ('name' in b) Object.assign(a, { name: b.name || null, displayName: b.name || a.email.split('@')[0] });
      if ('active' in b) a.active = !!b.active;
      if ('employeeId' in b) { const e = b.employeeId == null ? null : employee(b.employeeId); Object.assign(a, { employeeId: e?.id ?? null, employee: e?.name ?? null }); }
      return [200, a];
    }],
    ['POST', /^\/api\/accounts\/(\d+)\/reset-password$/, (_, __, id) => [200, { account: account(id), temporaryPassword: tempPassword() }]],
    ['POST', /^\/api\/register$/, (b) => {
      const errors = [];
      if (!String(b.name ?? '').trim()) errors.push('Le nom de l\'établissement est obligatoire.');
      if (!String(b.email ?? '').includes('@')) errors.push('Adresse e-mail invalide.');
      if (String(b.password ?? '').length < 12) errors.push('Le mot de passe doit faire au moins 12 caractères.');
      if (errors.length) fail(errors);
      const type = get['/api/business-types'].find((t) => t.value === b.businessType) ?? fail(['Activité inconnue.']);
      Object.assign(me(), { cafe: b.name.trim(), email: b.email.trim(), businessType: type.value, businessTypeLabel: type.label, transformsProducts: type.transformsProducts });
      return [201, { token: 'demo', cafe: b.name.trim() }];
    }],
    ['PATCH', /^\/api\/settings$/, (b) => {
      // Extension Comptage des ventes : activée par le propriétaire, ouverte aux comptes choisis
      if ('salesCountEnabled' in b || 'salesCountAccountIds' in b) {
        const enabled = 'salesCountEnabled' in b ? !!b.salesCountEnabled : !!me().salesCountEnabled;
        const ids = 'salesCountAccountIds' in b ? b.salesCountAccountIds.map(Number) : (me().salesCountAccountIds ?? []);
        for (const m of new Set([me(), ...Object.values(S.meByEmail ?? {})])) {
          const id = accounts.find((a) => a.email === m.email)?.id;
          Object.assign(m, { salesCountEnabled: enabled, salesCountAccountIds: ids, canCountSales: enabled && (m.role === 'owner' || ids.includes(id)) });
        }
        return [200, { valuationMethod: me().valuationMethod, valuationMethodLabel: me().valuationMethodLabel, valuationWarning: me().valuationWarning, salesCountEnabled: enabled, salesCountAccountIds: ids }];
      }
      const labels = { fifo: 'PEPS (premier entré, premier sorti)', wavg: 'CMUP (coût moyen pondéré)', lifo: 'DEPS (dernier entré, premier sorti)' };
      if (b.valuationMethod) Object.assign(me(), { valuationMethod: b.valuationMethod, valuationMethodLabel: labels[b.valuationMethod] ?? b.valuationMethod, valuationWarning: b.valuationMethod === 'lifo' ? 'Méthode non admise par les normes comptables : à utiliser pour le pilotage seulement.' : null });
      return [200, { ok: true }];
    }],

    ['GET', /^\/api\/planning$/, (_, q) => [200, week(q.get('week'))]],
    ['POST', /^\/api\/shifts$/, (b) => { const s = makeShift(b, ++seq); shifts.push(s); return [201, s]; }],
    ['PUT', /^\/api\/shifts\/(\d+)$/, (b, _, id) => {
      const i = shifts.findIndex((s) => s.id === +id); if (i < 0) fail(['Introuvable.'], 404);
      const s = makeShift({ employeeId: shifts[i].employeeId, attendance: shifts[i].attendance, attendanceNote: shifts[i].attendanceNote, ...b }, +id); shifts[i] = s; return [200, s];
    }],
    // Feuille de présence : présent, en retard ou absent (jamais pour un jour à venir)
    ['PUT', /^\/api\/shifts\/(\d+)\/attendance$/, (b, _, id) => {
      const s = shifts.find((x) => x.id === +id) ?? fail(['Introuvable.'], 404);
      if (s.date > today()) fail(['La présence se note le jour même ou après.']);
      if (b.status != null && !['present', 'late', 'absent'].includes(b.status)) fail(['Présence : present, late ou absent.']);
      Object.assign(s, { attendance: b.status ?? null, attendanceNote: b.status ? (b.note || null) : null });
      return [200, s];
    }],
    ['DELETE', /^\/api\/shifts\/(\d+)$/, (_, __, id) => { const i = shifts.findIndex((s) => s.id === +id); if (i >= 0) shifts.splice(i, 1); return [204, null]; }],
    ['POST', /^\/api\/planning\/copy$/, (b) => {
      const from = monday(b.from), to = monday(b.to);
      if (from === to) fail(['Choisissez une autre semaine.']);
      const inTo = (s) => s.date >= to && s.date <= addDays(to, 6);
      if (shifts.some(inTo) && !b.replace) fail(['Cette semaine a déjà un planning. Confirmez pour le remplacer.']);
      for (let i = shifts.length - 1; i >= 0; i--) if (inTo(shifts[i])) shifts.splice(i, 1);
      const days = Math.round((parse(to) - parse(from)) / 86400000);
      const copied = shifts.filter((s) => s.date >= from && s.date <= addDays(from, 6) && employee(s.employeeId).active)
        .map((s) => ({ ...s, id: ++seq, date: addDays(s.date, days) }));
      shifts.push(...copied);
      return [200, { copied: copied.length }];
    }],
    ['PUT', /^\/api\/planning\/rules$/, (b) => {
      if (!Array.isArray(b.shifts) || !b.shifts.length) fail(['Ajoutez au moins un service.']);
      for (const x of b.shifts) if (!Array.isArray(x.staff) || x.staff.length !== 7) fail([`${x.label} : indiquez l'effectif (0 à 20) pour chacun des 7 jours.`]);
      return [200, Object.assign(get['/api/planning/rules'], b)];
    }],
    ['POST', /^\/api\/planning\/generate$/, (b) => {
      const g = (S.generated ?? {})[b.month];
      if (!g) fail([`Dans la démo, la génération est disponible pour ${Object.keys(S.generated ?? {}).join(', ')}.`]);
      if (b.dryRun) return [200, g.preview];
      const inMonth = (s) => s.date.startsWith(b.month) && s.date >= (g.preview.from ?? '');
      const existing = shifts.filter(inMonth).length;
      if (existing && !b.replace) fail([(g.preview.from ?? '').endsWith('-01') ? `Ce mois a déjà ${existing} service(s) au planning. Confirmez pour les remplacer.` : `Il y a déjà ${existing} service(s) prévus à partir d'aujourd'hui. Confirmez pour les remplacer.`]);
      for (let i = shifts.length - 1; i >= 0; i--) if (inMonth(shifts[i])) shifts.splice(i, 1);
      shifts.push(...g.shifts.filter(inMonth).map((s) => ({ ...s, id: ++seq, employee: employee(s.employeeId).name })));
      return [201, { ...g.preview, saved: true, replaced: existing }];
    }],
    ['POST', /^\/api\/employees$/, (b) => { const e = saveEmployee(b, { id: ++seq }); employees.push(e); return [201, e]; }],
    ['PUT', /^\/api\/employees\/(\d+)$/, (b, _, id) => [200, saveEmployee(b, employee(id))]],

    ['POST', /^\/api\/(invoices|closures)$/, null], // envoi des photos : traité à part (multipart)
    ['PUT', /^\/api\/invoices\/(\d+)$/, (b, _, id) => { const d = updateInvoice(get[`/api/invoices/${id}`], b); summary('invoices', d); return [200, d]; }],
    ['POST', /^\/api\/invoices\/(\d+)\/validate$/, (_, __, id) => {
      const d = get[`/api/invoices/${id}`];
      if (d.issues.some((i) => i.field === 'supplier' || i.field.endsWith('.product'))) fail(d.issues.map((i) => i.message));
      Object.assign(d, { status: 'validated', validatedAt: nowIso() }); summary('invoices', d);
      get['/api/alerts'].invoicesToVerify = get['/api/invoices?status=to_verify'].length;
      return [200, d];
    }],
    ['POST', /^\/api\/invoices\/(\d+)\/payment$/, (b, _, id) => { const d = get[`/api/invoices/${id}`]; Object.assign(d, { paidOn: b.paidOn ?? null, paymentMethod: b.paidOn ? b.paymentMethod : null, dueDate: b.dueDate ?? d.dueDate }); summary('invoices', d); return [200, d]; }],
    // Ventes comptées à la fin d'un service (feuille de comptage) : clôture enregistrée directement
    ['GET', /^\/api\/closures\/count-sheet$/, () => {
      if (!me().canCountSales) fail([me().salesCountEnabled ? "Le comptage des ventes n'est pas ouvert à ce compte : demandez au propriétaire." : "Le comptage des ventes n'est pas activé : le propriétaire l'active dans les Réglages."]);
      return [200, {
        articles: [...get['/api/articles']].sort((x, y) => x.position - y.position).map((a) => ({ id: a.id, name: a.name, category: a.category, salePrice: a.salePrice, position: a.position })),
        services: (get['/api/planning/rules']?.shifts ?? []).map((s) => ({ label: s.label, start: s.start, end: s.end })),
      }];
    }],
    ['POST', /^\/api\/closures\/count$/, (b) => {
      if (!me().canCountSales) fail(["Le comptage des ventes n'est pas ouvert à ce compte : demandez au propriétaire."]);
      const date = b.businessDate || today(), register = String(b.register ?? '').trim() || fail(['Indiquez le service.']);
      if (date > today()) fail(['Date à venir : impossible de compter des ventes futures.']);
      if (listOf('closures').some((c) => c.businessDate === date && c.register === register)) fail([`Doublon : les ventes du service ${register} de ce jour sont déjà enregistrées.`]);
      const lines = (b.lines ?? []).filter((l) => +l.quantity > 0).map((l) => {
        const a = get['/api/articles'].find((x) => x.id === +l.articleId) ?? fail(['Article introuvable.'], 404);
        return { label: a.name, quantity: +l.quantity, amount: a.salePrice * +l.quantity, articleId: a.id, article: a.name, confidence: [] };
      });
      if (!lines.length) fail(["Comptez au moins un article vendu."]);
      const total = lines.reduce((t, l) => t + l.amount, 0), id = ++seq;
      // Compté par un employé : le gérant vérifie avant validation
      const byEmployee = me().role === 'employee';
      const d = { id, status: byEmployee ? 'to_verify' : 'validated', register, businessDate: date, totalCollected: total, cashAmount: total, cardAmount: 0, covers: null, averageTicket: null,
        countedCash: b.countedCash ?? null, countedBy: b.countedCash == null ? null : me().displayName, expectedCash: total, cashGap: b.countedCash == null ? null : b.countedCash - total,
        pageCount: 0, lines, issues: [], createdAt: nowIso(), validatedAt: byEmployee ? null : nowIso() };
      get[`/api/closures/${id}`] = d; summary('closures', d);
      if (byEmployee) get['/api/alerts'].closuresToVerify = get['/api/closures?status=to_verify'].length;
      return [201, d];
    }],
    ['PUT', /^\/api\/closures\/(\d+)$/, (b, _, id) => { const d = updateClosure(get[`/api/closures/${id}`], b); summary('closures', d); return [200, d]; }],
    ['POST', /^\/api\/closures\/(\d+)\/validate$/, (_, __, id) => { const d = get[`/api/closures/${id}`];
      // Ventes inconnues de la carte : ajoutées comme articles « À classer »
      const made = {};
      for (const l of d.lines ?? []) {
        if (l.articleId != null || !String(l.label ?? '').trim()) continue;
        const key = l.label.trim().toLowerCase();
        if (!made[key]) {
          const name = key[0].toUpperCase() + key.slice(1);
          made[key] = get['/api/articles'].find((a) => a.name.toLowerCase() === key)
            ?? (() => { const a = saveArticle({ id: ++seq, hasPhoto: false, position: get['/api/articles'].length, recipe: [], vatRate: 19 }, { name, salePrice: l.amount && l.quantity ? Math.floor(l.amount / l.quantity) : 0, category: 'À classer', visibleOnMenu: false }); get['/api/articles'].push(a); return a; })();
        }
        l.articleId = made[key].id; l.article = made[key].name;
      }
      Object.assign(d, { status: 'validated', validatedAt: nowIso() }); summary('closures', d); get['/api/alerts'].closuresToVerify = get['/api/closures?status=to_verify'].length; return [200, d]; }],
    ['POST', /^\/api\/closures\/(\d+)\/cash-count$/, (b, _, id) => { const d = get[`/api/closures/${id}`]; if (me().role === 'employee' && d.countedCash != null) fail(['La caisse a déjà été comptée. Demandez au gérant de corriger le montant.']);
      d.countedCash = b.countedCash; d.countedBy = b.countedCash == null ? null : me().displayName; updateClosure(d, {}); summary('closures', d); return [200, d]; }],
    // Réouverture d'un document validé pour le corriger (dans la démo, le stock n'est pas recalculé)
    ['POST', /^\/api\/(invoices|closures)\/(\d+)\/reopen$/, (_, __, kind, id) => {
      const d = get[`/api/${kind}/${id}`] ?? fail(['Introuvable.'], 404);
      if (d.status !== 'validated') fail([kind === 'invoices' ? "Cette facture n'est pas validée." : "Cette clôture n'est pas validée."]);
      d.status = 'to_verify'; summary(kind, d);
      get['/api/alerts'][kind === 'invoices' ? 'invoicesToVerify' : 'closuresToVerify'] = get[`/api/${kind}?status=to_verify`].length;
      return [200, d];
    }],
    // Document envoyé par erreur, ou annulé après validation (dans la démo, le stock n'est pas recalculé)
    ['DELETE', /^\/api\/(invoices|closures)\/(\d+)$/, (_, __, kind, id) => {
      const d = get[`/api/${kind}/${id}`] ?? fail(['Introuvable.'], 404);
      delete get[`/api/${kind}/${id}`];
      const list = listOf(kind), i = list.findIndex((r) => r.id === +id);
      if (i >= 0) list.splice(i, 1);
      get[`/api/${kind}?status=to_verify`] = list.filter((r) => r.status === 'to_verify');
      get['/api/alerts'][kind === 'invoices' ? 'invoicesToVerify' : 'closuresToVerify'] = get[`/api/${kind}?status=to_verify`].length;
      return [204, null];
    }],
    ['PATCH', /^\/api\/suppliers\/(\d+)$/, (b, _, id) => {
      const s = suppliers.find((x) => x.id === +id) ?? fail(['Introuvable.'], 404);
      if ('name' in b) s.name = String(b.name ?? '').trim() || fail(['Nom obligatoire.']);
      if ('taxId' in b) s.taxId = b.taxId || null;
      return [200, s];
    }],
    ['PATCH', /^\/api\/products\/(\d+)$/, (b, _, id) => {
      const p = products.find((x) => x.id === +id) ?? fail(['Introuvable.'], 404);
      if ('minThreshold' in b) { p.minThreshold = +b.minThreshold || 0; p.belowThreshold = p.minThreshold > 0 && p.quantity < p.minThreshold; }
      if ('shiftCheck' in b) { p.shiftCheck = !!b.shiftCheck; const sp = get['/api/stock'].products.find((x) => x.id === +id); if (sp) sp.shiftCheck = p.shiftCheck; }
      return [200, p];
    }],
    ['POST', /^\/api\/articles$/, (b) => {
      const list = get['/api/articles'];
      const name = String(b.name ?? '').trim() || fail(['Nom obligatoire.']);
      if (list.some((a) => a.name.toLowerCase() === name.toLowerCase())) fail(['Un article porte déjà ce nom.']);
      const a = saveArticle({ id: ++seq, hasPhoto: false, position: list.length }, b);
      list.push(a);
      return [201, a];
    }],
    ['PATCH', /^\/api\/articles\/(\d+)$/, (b, _, id) => [200, saveArticle(get['/api/articles'].find((x) => x.id === +id) ?? fail(['Introuvable.'], 404), b)]],
    ['POST', /^\/api\/suppliers$/, (b) => { const s = { id: ++seq, name: String(b.name ?? '').trim() || fail(['Nom obligatoire.']), taxId: b.taxId ?? null }; suppliers.push(s); return [201, s]; }],
    ['POST', /^\/api\/products$/, (b) => {
      const p = { id: ++seq, name: String(b.name ?? '').trim() || fail(['Nom obligatoire.']), unit: b.unit ?? 'u', quantity: 0, display: '0', value: 0, minThreshold: 0, belowThreshold: false, containerSize: null };
      products.push(p); get['/api/stock'].products.push(p); return [201, p];
    }],

    ['POST', /^\/api\/stock\/(\d+)\/losses$/, (b, _, id) => {
      const p = get['/api/stock'].products.find((x) => x.id === +id);
      const m = get[`/api/stock/${id}/movements`];
      if (p && m) m.movements.unshift({ type: 'loss', quantity: -Math.abs(b.quantity), value: -Math.round(p.quantity ? p.value * Math.abs(b.quantity) / p.quantity : 0), date: today(), reason: b.reason ?? null, label: null });
      return [201, { ok: true }];
    }],
    // Passation de fin de service : casse déclarée, puis écart entre l'attendu et le restant compté
    ['POST', /^\/api\/handover$/, (b) => {
      const service = String(b.service ?? '').trim() || fail(['Indiquez le service.']);
      const rows = (b.counts ?? []).map((c) => {
        const p = get['/api/stock'].products.find((x) => x.id === +c.productId);
        if (!p || c.remaining == null) return null;
        const unitValue = p.quantity > 0 ? p.value / p.quantity : 0, broken = Math.max(0, +c.broken || 0);
        const before = p.quantity, expected = before - broken, gap = c.remaining - expected;
        p.quantity = +c.remaining; p.value = Math.round(unitValue * p.quantity); p.display = `${p.quantity}`; p.belowThreshold = p.minThreshold > 0 && p.quantity < p.minThreshold;
        return { productId: p.id, product: p.name, unit: p.unit, before, broken, brokenValue: Math.round(unitValue * broken), expected, remaining: +c.remaining, gap, gapValue: Math.round(unitValue * gap) };
      }).filter(Boolean);
      if (!rows.length) fail(["Indiquez le restant d'au moins un produit."]);
      return [200, { date: b.date ?? today(), service, brokenValue: rows.reduce((t, r) => t + r.brokenValue, 0), gapValue: rows.reduce((t, r) => t + r.gapValue, 0), rows }];
    }],
    ['POST', /^\/api\/inventory$/, (b) => {
      const gaps = (b.counts ?? []).map((c) => {
        const p = get['/api/stock'].products.find((x) => x.id === +c.productId);
        if (!p) return null;
        const gap = c.quantity - p.quantity;
        return { product: p.name, unit: p.unit, counted: c.quantity, theoretical: p.quantity, gap, value: p.quantity ? Math.round(p.value * gap / p.quantity) : 0 };
      }).filter((g) => g && g.gap !== 0);
      return [200, { gaps, totalGapValue: gaps.reduce((t, g) => t + g.value, 0) }];
    }],

    // --- Paie ---
    ['PUT', /^\/api\/payroll\/(\d+)$/, (b, _, id) => {
      const p = payroll(b.month), r = p.employees.find((x) => x.employeeId === +id) ?? fail(['Introuvable.'], 404);
      if (b.salary == null || b.salary < 0) fail(['Indiquez le salaire du mois.']);
      if (b.salary < r.paid) fail([`${r.name} a déjà reçu ${money(r.paid)} ce mois-ci : le salaire ne peut pas être inférieur.`]);
      Object.assign(r, { salary: b.salary, confirmed: true, note: b.note || null });
      return [200, refresh(p, r)];
    }],
    ['POST', /^\/api\/salary-payments$/, (b) => {
      const month = b.month || (b.date ?? today()).slice(0, 7);
      const p = payroll(month), r = p.employees.find((x) => x.employeeId === +b.employeeId) ?? fail(['Introuvable.'], 404);
      const amount = b.amount ?? (b.kind === 'balance' ? r.remaining : null);
      if (amount == null || amount <= 0) fail([b.kind === 'balance' && r.salary == null ? 'Renseignez d\'abord le salaire du mois.' : 'Indiquez un montant supérieur à zéro.']);
      if (r.remaining != null && amount > r.remaining) fail([`Le versement dépasse le reste à payer de ${r.name} (${money(Math.max(0, r.remaining))}).`]);
      const labels = { cash: 'Espèces', transfer: 'Virement', card: 'Carte', cheque: 'Chèque' };
      const pay = { id: ++seq, employeeId: r.employeeId, month, kind: b.kind, kindLabel: b.kind === 'advance' ? 'Avance' : 'Solde', amount, date: b.date ?? today(), paymentMethod: b.paymentMethod ?? 'cash', paymentMethodLabel: labels[b.paymentMethod ?? 'cash'] };
      r.payments.push(pay);
      refresh(p, r);
      const category = get['/api/expense-categories'].find((c) => c.name === 'Salaires');
      (get[`/api/expenses?month=${pay.date.slice(0, 7)}`] ??= []).push({ id: pay.id, label: (b.kind === 'advance' ? 'Avance sur salaire – ' : 'Salaire – ') + r.name, category, date: pay.date, amountExclTax: amount, vat: 0, amountInclTax: amount, dueDate: null, paidOn: pay.date, paymentMethod: pay.paymentMethod, recurringId: null });
      return [201, pay];
    }],
    ['DELETE', /^\/api\/salary-payments\/(\d+)$/, (_, __, id) => {
      for (const [k, p] of Object.entries(get)) {
        if (!k.startsWith('/api/payroll?')) continue;
        for (const r of p.employees) { const i = r.payments.findIndex((x) => x.id === +id); if (i >= 0) { r.payments.splice(i, 1); refresh(p, r); } }
      }
      for (const [k, list] of Object.entries(get)) if (k.startsWith('/api/expenses?')) { const i = list.findIndex((x) => x.id === +id); if (i >= 0) list.splice(i, 1); }
      return [204, null];
    }],

    ['POST', /^\/api\/expenses$/, (b) => {
      const month = (b.date ?? today()).slice(0, 7);
      const category = get['/api/expense-categories'].find((c) => c.id === +b.categoryId) ?? fail(['Catégorie obligatoire.']);
      const e = { id: ++seq, label: b.label, category, date: b.date ?? today(), amountExclTax: b.amountExclTax ?? 0, vat: b.vat ?? 0, amountInclTax: (b.amountExclTax ?? 0) + (b.vat ?? 0), dueDate: b.dueDate ?? null, paidOn: b.paidOn ?? null, paymentMethod: b.paymentMethod ?? null, recurringId: null };
      (get[`/api/expenses?month=${month}`] ??= []).push(e);
      addToDay(e);
      return [201, e];
    }],
    ['PATCH', /^\/api\/expenses\/(\d+)$/, (b, _, id) => {
      for (const [k, list] of Object.entries(get)) if (k.startsWith('/api/expenses?')) { const e = list.find((x) => x.id === +id); if (e) return [200, Object.assign(e, b)]; }
      fail(['Introuvable.'], 404);
    }],
    ['DELETE', /^\/api\/expenses\/(\d+)$/, (_, __, id) => {
      for (const [k, list] of Object.entries(get)) if (k.startsWith('/api/expenses?')) { const i = list.findIndex((x) => x.id === +id); if (i >= 0) list.splice(i, 1); }
      return [204, null];
    }],
    ['POST', /^\/api\/recurring-expenses$/, (b) => {
      const category = get['/api/expense-categories'].find((c) => c.id === +b.categoryId) ?? fail(['Catégorie obligatoire.']);
      const r = { id: ++seq, label: b.label, category, amountExclTax: b.amountExclTax ?? 0, vat: b.vat ?? 0, dayOfMonth: b.dayOfMonth, paymentMethod: b.paymentMethod ?? null, paidAutomatically: !!b.paidAutomatically, startsOn: today(), active: true };
      get['/api/recurring-expenses'].push(r); return [201, r];
    }],
    ['PATCH', /^\/api\/recurring-expenses\/(\d+)$/, (b, _, id) => { const r = get['/api/recurring-expenses'].find((x) => x.id === +id); return [200, Object.assign(r, b)]; }],
    ['PUT', /^\/api\/treasury\/opening$/, () => [200, { ok: true }]],
    ['POST', /^\/api\/treasury\/transfers$/, () => [201, { id: ++seq }]],
    ['GET', /^\/api\/exports\/accounting$/, notInDemo],
  ];

  // « Ma journée » : la photo d'un article apparaît partout où il est listé.
  function setHasPhoto(id, has) {
    for (const [k, v] of Object.entries(get)) {
      if (k.startsWith('/api/day?')) v.articles.filter((a) => a.articleId === id).forEach((a) => { a.hasPhoto = has; });
    }
    (get['/api/articles'] ?? []).filter((a) => a.id === id).forEach((a) => { a.hasPhoto = has; });
  }
  // Une charge saisie pendant la visite s'ajoute aux dépenses du jour.
  function addToDay(e) {
    const d = get[`/api/day?date=${e.date}`] ?? (get[`/api/day?date=${e.date}`] = emptyDay(e.date));
    d.expenses.push({ type: 'expense', id: e.id, label: e.label, category: e.category.name, amount: e.amountInclTax });
    d.expenses.sort((a, b) => b.amount - a.amount);
    d.spent += e.amountInclTax; d.balance = d.revenue - d.spent;
    const c = d.expensesByCategory.find((x) => x.category === e.category.name);
    c ? (c.amount += e.amountInclTax) : d.expensesByCategory.push({ category: e.category.name, amount: e.amountInclTax });
    d.expensesByCategory.sort((a, b) => b.amount - a.amount);
    for (const [k, v] of Object.entries(get)) if (k.startsWith('/api/day?')) v.week.filter((w) => w.date === e.date).forEach((w) => { w.spent += e.amountInclTax; });
  }
  function emptyDay(day) {
    const from = monday(day);
    const week = Array.from({ length: 7 }, (_, i) => {
      const date = addDays(from, i), r = get[`/api/day?date=${date}`];
      return { date, revenue: r?.revenue ?? 0, spent: r?.spent ?? 0 };
    });
    return { date: day, revenue: 0, spent: 0, balance: 0, itemsSold: 0, closures: 0, closuresToVerify: 0, articles: [], unmatched: [], expenses: [], expensesByCategory: [], week };
  }

  // Mois sans données enregistrées : rapport et charges vides plutôt qu'une erreur.
  function fallback(path, q) {
    if (path === '/api/expenses') return [];
    if (path === '/api/day') return emptyDay(q.get('date') || today());
    if (path === '/api/payroll') return payroll(q.get('month') || today().slice(0, 7));
    if (/^\/api\/employees\/\d+\/payroll$/.test(path)) return { employee: '', monthlySalary: null, months: [] };
    if (path === '/api/summary') {
      const d = q.get('date') || today();
      return { date: d, cafe: me().cafe, revenue: 0, closures: [], cashGap: null, losses: [], lossesValue: 0, invoices: [], invoicesTotal: 0, toVerify: 0, tomorrow: [],
        text: `📊 ${me().cafe} – ${d}\n\n💰 Ventes : aucune clôture de caisse envoyée.\n🗑️ Pertes : aucune\n🧾 Factures reçues : aucune` };
    }
    if (path === '/api/reports/month') {
      const any = get[Object.keys(get).find((k) => k.startsWith('/api/reports/month?'))];
      return JSON.parse(JSON.stringify(any), (k, v) => (typeof v === 'number' && !['rate'].includes(k) ? 0 : Array.isArray(v) ? [] : v));
    }
    return undefined;
  }

  const json = (status, body) => new Response(status === 204 ? null : JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
  const realFetch = window.fetch.bind(window);

  window.fetch = async (input, init = {}) => {
    const req = input instanceof Request ? input : null;
    const url = new URL(req ? req.url : String(input), location.href);
    if (!url.pathname.startsWith('/api/')) {
      // Fichiers de l'application que l'hébergeur ne sert pas, embarqués dans embedded-assets.js
      const assets = window.MHASBI_ASSETS ?? {};
      const name = Object.keys(assets).find((k) => decodeURIComponent(url.pathname).endsWith('/' + k));
      if (name) return new Response(Uint8Array.from(atob(assets[name]), (c) => c.charCodeAt(0)), { status: 200 });
      return realFetch(input, init);
    }
    const method = (init.method ?? req?.method ?? 'GET').toUpperCase();
    const path = url.pathname;
    await new Promise((r) => setTimeout(r, 120)); // un peu de réalisme réseau
    try {
      const photo = /^\/api\/articles\/(\d+)\/photo$/.exec(path);
      if (photo && method !== 'GET') {
        let file = null;
        if (method === 'POST') {
          const headers = new Headers(init.headers ?? req?.headers);
          const form = init.body instanceof FormData ? init.body
            : await new Response(init.body ?? (req && (await req.arrayBuffer())), { headers: { 'content-type': headers.get('content-type') ?? '' } }).formData();
          file = form.get('photo') || fail(['Ajoutez une photo.']);
          bin[path] = file;
        } else delete bin[path];
        setHasPhoto(+photo[1], !!file);
        return json(200, { hasPhoto: !!file });
      }
      if (method === 'POST' && /^\/api\/(invoices|closures)$/.test(path)) {
        const headers = new Headers(init.headers ?? req?.headers);
        const form = init.body instanceof FormData ? init.body
          : await new Response(init.body ?? (req && (await req.arrayBuffer())), { headers: { 'content-type': headers.get('content-type') ?? '' } }).formData();
        const [status, body] = await upload(path.slice(5), form);
        return json(status, body);
      }
      for (const [m, re, fn] of routes) {
        const match = re.exec(path);
        if (m !== method || !match || !fn) continue;
        const raw = init.body ?? (req ? await req.text() : null);
        let body = {};
        if (raw) { try { body = JSON.parse(typeof raw === 'string' ? raw : new TextDecoder().decode(raw)); } catch { body = {}; } }
        const [status, out] = fn(body, url.searchParams, ...match.slice(1));
        return json(status, out);
      }
      if (method === 'GET') {
        // Listes par pages de 50 : la démo tient sur la première
        if (url.searchParams.has('page')) { if (+url.searchParams.get('page') > 1) return json(200, []); url.searchParams.delete('page'); }
        const keys = [...url.searchParams.keys()].sort();
        const key = path + (keys.length ? '?' + keys.map((k) => `${k}=${url.searchParams.get(k)}`).join('&') : '');
        if (bin[key]) return new Response(bin[key], { status: 200, headers: { 'content-type': bin[key].type } });
        if (key in get) return json(200, get[key]);
        const f = fallback(path, url.searchParams);
        if (f !== undefined) return json(200, f);
      }
      return json(404, { errors: ['Introuvable dans la démo.'] });
    } catch (e) {
      if (e instanceof Fail) return json(e.status, { errors: e.errors });
      console.error(e);
      return json(500, { errors: ['Erreur de la démo : ' + e.message] });
    }
  };
})();
