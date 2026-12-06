// Enregistre les réponses de l'API du café de démonstration pour la démo hors ligne.
// Usage : node demo-web/record.mjs demo-web/build/snapshot.js (backend démarré, `app:demo:seed` exécuté)
import { writeFileSync } from 'node:fs';

const base = process.env.API ?? 'http://127.0.0.1:8000';
// Comptes enregistrés sous les adresses de la démo : par défaut le café de démonstration ;
// ACCOUNTS="salah@…,salah.gerant@…,salah.salarie@…" et PASSWORD pour un autre établissement
const demoEmails = ['demo@mhasbi.test', 'gerante@mhasbi.test', 'caisse@mhasbi.test'];
const accounts = process.env.ACCOUNTS ? process.env.ACCOUNTS.split(',') : demoEmails;
const password = process.env.PASSWORD ?? 'demo-mhasbi-2026';
const login = await (await fetch(base + '/api/login', {
  method: 'POST',
  headers: { 'content-type': 'application/json' },
  body: JSON.stringify({ email: accounts[0], password }),
})).json();
const h = { Authorization: 'Bearer ' + login.token };
const snap = { now: new Date().toISOString(), get: {}, bin: {}, shifts: [], meByEmail: {} };

const get = async (path) => {
  const r = await fetch(base + path, { headers: h });
  if (!r.ok) { console.error('HTTP', r.status, path); return null; }
  const type = r.headers.get('content-type') || '';
  if (type.includes('json')) return (snap.get[path] = await r.json());
  snap.bin[path] = { type, data: Buffer.from(await r.arrayBuffer()).toString('base64') };
  return null;
};

const now = new Date();
const ymd = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
const months = [0, 1, 2].map((k) => ymd(new Date(now.getFullYear(), now.getMonth() - k, 15)).slice(0, 7));

for (const p of ['/api/me', '/api/dashboard', '/api/alerts', '/api/stock', '/api/products', '/api/articles', '/api/suppliers',
  '/api/expense-categories', '/api/recurring-expenses', '/api/treasury', '/api/business-types', '/api/menu/qr', '/api/employees',
  '/api/invoices', '/api/invoices?status=to_verify', '/api/closures', '/api/closures?status=to_verify', '/api/purchase-order']) await get(p);
for (const m of months) {
  await get('/api/reports/month?month=' + m); await get('/api/expenses?month=' + m); await get('/api/payroll?month=' + m);
  // Excel du mois : ventes par plat et par jour
  const [y, mo] = m.split('-').map(Number);
  await get(`/api/dashboard?from=${m}-01&to=${ymd(new Date(y, mo, 0))}`);
}
for (const e of snap.get['/api/employees'] ?? []) await get(`/api/employees/${e.id}/payroll?month=${months[0]}`);
for (const i of snap.get['/api/invoices'] ?? []) {
  const d = await get('/api/invoices/' + i.id);
  for (let n = 1; n <= (d?.pageCount ?? 0); n++) await get(`/api/invoices/${i.id}/pages/${n}`);
}
for (const c of snap.get['/api/closures'] ?? []) {
  const d = await get('/api/closures/' + c.id);
  for (let n = 1; n <= (d?.pageCount ?? 0); n++) await get(`/api/closures/${c.id}/pages/${n}`);
}
for (const p of snap.get['/api/stock']?.products ?? []) await get(`/api/stock/${p.id}/movements`);

// Planning : les services de 3 semaines avant à 1 semaine après ; la démo recalcule les semaines elle-même
for (let k = -3; k <= 1; k++) {
  const d = new Date(now); d.setDate(d.getDate() + 7 * k);
  const w = await (await fetch(base + '/api/planning?week=' + ymd(d), { headers: h })).json();
  snap.shifts.push(...w.shifts);
}

// Comptes multiples : la fiche /api/me de chaque rôle, et les résumés des 7 derniers jours
await get('/api/accounts');
// « Ma journée » : trois semaines en arrière
for (let k = 0; k <= 21; k++) await get('/api/day?date=' + ymd(new Date(now.getFullYear(), now.getMonth(), now.getDate() - k)));
for (let k = 0; k <= 7; k++) await get('/api/summary?date=' + ymd(new Date(now.getFullYear(), now.getMonth(), now.getDate() - k)));
for (const [i, email] of accounts.entries()) {
  const t = (await (await fetch(base + '/api/login', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) })).json()).token;
  snap.meByEmail[demoEmails[i]] = await (await fetch(base + '/api/me', { headers: { Authorization: 'Bearer ' + t } })).json();
}

// Planning généré : règles, puis pour ce mois et les deux suivants l'aperçu et les services enregistrés
// (en dernier : l'enregistrement remplace les services du mois dans la base de démonstration)
await get('/api/planning/rules');
snap.generated = {};
const post = async (path, body) => (await fetch(base + path, { method: 'POST', headers: { ...h, 'content-type': 'application/json' }, body: JSON.stringify(body) })).json();
for (const k of [0, 1, 2]) {
  const first = new Date(now.getFullYear(), now.getMonth() + k, 1);
  const month = ymd(first).slice(0, 7);
  const preview = await post('/api/planning/generate', { month, dryRun: true });
  const saved = await post('/api/planning/generate', { month, replace: true });
  const list = [];
  for (let d = new Date(first); d.getMonth() === first.getMonth() || d < first; d.setDate(d.getDate() + 7)) {
    const w = await (await fetch(base + '/api/planning?week=' + ymd(d), { headers: h })).json();
    list.push(...w.shifts.filter((s) => s.date.startsWith(month) && s.date >= saved.from && !list.some((x) => x.id === s.id)));
  }
  snap.generated[month] = { preview, created: saved.created, shifts: list };
}

writeFileSync(process.argv[2], 'window.MHASBI_SNAPSHOT = ' + JSON.stringify(snap) + ';\n');
console.log(Object.keys(snap.get).length, 'réponses,', Object.keys(snap.bin).length, 'binaires,', snap.shifts.length, 'services');
