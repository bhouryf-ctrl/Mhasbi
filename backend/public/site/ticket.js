{
const $ = s => document.querySelector(s), nb = (v, d = 3) => v.toFixed(d).replace('.', ',').replace(/\B(?=(\d{3})+,)/g, '\u202f');
const esc = s => s.replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`);
const today = new Date().toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' });
$('#date').textContent = today;

/* Les prix et le contenu des formules, les mêmes que le tableau de la page et config/site */
const PHOTOS = ['100 factures en photo par mois', '200 factures en photo par mois'];
const METIERS = {
  cafe: ['Café', [29, 59, 99], [['Stock et factures', 'Comptage des ventes', 'Lecture du ticket de caisse', 'Planning et présence', 'Carte par QR code'], ['Tout l’Essentiel', 'Caisse', 'Tables et commandes', 'Analyses des ventes', 'Contrôle anti-fuite', PHOTOS[0], 'Trésorerie'], ['Tout le Pro', 'Paie et bulletins', 'Comptabilité', 'Alertes anti-fuite', PHOTOS[1]]]],
  restaurant: ['Restaurant', [0, 79, 129], [[], ['Stock et bons de commande', 'Caisse', 'Tables et commandes', 'Réservations', 'Analyses et anti-fuite', PHOTOS[0], 'Comptabilité'], ['Tout le Pro', 'Planning et présence', 'Paie et bulletins', 'Alertes anti-fuite', PHOTOS[1]]]],
  salon: ['Salon de thé', [29, 69, 109], [['Stock et factures', 'Caisse', 'Lecture du ticket de caisse', 'Planning et présence', 'Carte par QR code'], ['Tout l’Essentiel', 'Tables et commandes', 'Réservations', 'Analyses et anti-fuite', PHOTOS[0], 'Trésorerie'], ['Tout le Pro', 'Paie et bulletins', 'Comptabilité', 'Alertes anti-fuite', PHOTOS[1]]]],
  boulangerie: ['Boulangerie', [29, 59, 99], 0], epicerie: ['Épicerie', [29, 69, 99], 0], boutique: ['Boutique', [29, 69, 99], 0],
};
const base = caisse => [['Stock et factures', 'Comptage des ventes', ...(caisse ? ['Caisse'] : []), 'Bons de commande', 'Export comptable'], ['Tout l’Essentiel', ...(caisse ? [] : ['Caisse']), 'Analyses des ventes', 'Contrôle anti-fuite', PHOTOS[0], 'Comptabilité'], ['Tout le Pro', 'Planning et présence', 'Paie et bulletins', 'Alertes anti-fuite', PHOTOS[1]]];
METIERS.boulangerie[2] = METIERS.boutique[2] = base(true); METIERS.epicerie[2] = base(false);
const NOMS = ['Essentiel', 'Pro', 'Premium'];
const radio = (name, v, label, on) => `<label><input type="radio" name="${name}" id="${name}-${v}" value="${v}"${on ? ' checked' : ''}>${label}</label>`;
$('#choix-metier').innerHTML = Object.entries(METIERS).map(([k, m], i) => radio('m', k, m[0], !i)).join('');
$('#choix-formule').innerHTML = NOMS.map((n, i) => radio('f', i, n, i === 1)).join('');
const val = n => $(`[name=${n}]:checked`).value;
function mien(anim) {
  const [nom, prix, contenu] = METIERS[val('m')], vide = !prix[0];
  $('#f-0').parentNode.hidden = vide; $('#f-0').parentNode.style.display = vide ? 'none' : '';
  if (vide && val('f') === '0') $('#f-1').checked = true;
  const f = +val('f'), an = val('t') === '1', p = prix[f] * (an ? 10 : 1);
  $('#mien').innerHTML = `<p class="n">${esc($('#commerce').value.trim() || 'Votre ' + nom.toLowerCase())}</p><p class="c">${today}</p><hr><p><b>Mhasbi ${NOMS[f]}</b>, ${nom.toLowerCase()}</p><ul>${contenu[f].map(l => `<li>${l}</li>`).join('')}</ul><hr><p class="t z">Aujourd’hui <b>${nb(0)} DT</b></p><p class="t">Après 30 jours <b>${nb(p, 0)} DT ${an ? 'par an' : 'par mois'}</b></p><p class="c">${an ? '10 mois payés au lieu de 12<br>' : ''}Prix TTC, un établissement</p><a class="bouton" href="/app/">Commencer l’essai</a>`;
  if (anim) { const e = $('#mien'); e.classList.remove('sort'); void e.offsetWidth; e.classList.add('sort'); }
}
$('#tarifs form').onsubmit = e => e.preventDefault();
$('#tarifs form').addEventListener('input', e => mien(e.target.type === 'radio'));
mien();
}
