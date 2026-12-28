// Assistant du site : un bouton en bas de page, une conversation, les réponses de /api/site-chat.
// Sans JavaScript rien ne s'affiche : la section « Questions » de la page répond déjà.
(() => {
  const KEY = 'mhasbi-assistant', MAX = 600;
  const LINKS = {
    signup: ['/app/', 'Essayer gratuitement'],
    pricing: ['/#tarifs', 'Voir les tarifs'],
    services: ['/#services', 'Voir les services'],
    trades: ['/#metiers', 'Voir les métiers'],
  };
  const STARTERS = ['Combien ça coûte pour un café ?', 'Dois-je changer ma caisse ?', 'Comment marche le stock ?', 'Chnouwa Mhasbi ?'];
  const el = (tag, props = {}, ...children) => { const e = Object.assign(document.createElement(tag), props); e.append(...children); return e; };
  const face = size => el('img', { src: '/site/img/pastrami.svg', alt: '', width: size, height: size });

  let talk = [], busy = false;
  try { talk = (JSON.parse(sessionStorage.getItem(KEY)) || []).filter(m => m && typeof m.content === 'string'); } catch { /* conversation neuve */ }
  const save = () => { try { sessionStorage.setItem(KEY, JSON.stringify(talk.slice(-20))); } catch { /* navigation privée */ } };

  const open = el('button', { type: 'button', className: 'aide', ariaExpanded: 'false' }, face(40), el('span', { textContent: 'Une question ?' }));
  open.setAttribute('aria-controls', 'assistant');
  const close = el('button', { type: 'button', className: 'aide-fermer', ariaLabel: 'Fermer' });
  const list = el('div', { className: 'aide-fil', role: 'log', tabIndex: 0, ariaLabel: 'Conversation' });
  const input = el('textarea', { rows: 1, maxLength: MAX, placeholder: 'Votre question', ariaLabel: 'Votre question', enterKeyHint: 'send', dir: 'auto' });
  const send = el('button', { type: 'submit', className: 'bouton', textContent: 'Envoyer' });
  const form = el('form', {}, input, send);
  const panel = el('section', { id: 'assistant', className: 'assistant', hidden: true, role: 'dialog' },
    el('header', {}, face(44), el('div', {}, el('strong', { textContent: 'Pastrami' }), el('span', { textContent: 'Assistant automatique de Mhasbi' })), close),
    list, form);
  panel.setAttribute('aria-label', 'Assistant Mhasbi');

  const bubble = m => {
    const b = el('div', { className: m.role === 'user' ? 'dit moi' : 'dit', dir: 'auto' }, el('p', { textContent: m.content }));
    const link = LINKS[m.link];
    if (link) {
      const a = el('a', { href: link[0], textContent: link[1] });
      // Sur téléphone, la conversation couvre la page
      a.addEventListener('click', () => { if (innerWidth < 620) toggle(false); });
      b.append(a);
    }
    return b;
  };
  const down = () => { list.scrollTop = list.scrollHeight; };

  function draw() {
    list.replaceChildren(bubble({ role: 'assistant', content: 'Bonjour ! Posez votre question sur Mhasbi, en français, en derja ou en arabe.' }), ...talk.map(bubble));
    if (!talk.length) {
      list.append(el('div', { className: 'pistes' }, ...STARTERS.map(q => {
        const b = el('button', { type: 'button', textContent: q });
        b.addEventListener('click', () => ask(q));
        return b;
      })));
    }
    down();
  }

  function toggle(on) {
    panel.hidden = !on;
    open.ariaExpanded = String(on);
    document.documentElement.classList.toggle('aide-ouverte', on);
    if (on) { down(); input.focus({ preventScroll: true }); } else open.focus({ preventScroll: true });
  }

  async function ask(text) {
    text = text.trim().slice(0, MAX);
    if (!text || busy) return;
    busy = send.disabled = true;
    talk.push({ role: 'user', content: text });
    input.value = '';
    grow();
    draw();
    const wait = el('div', { className: 'dit attente' }, el('p', { textContent: 'Je cherche…' }));
    list.append(wait);
    down();
    let error = 'La réponse n’est pas arrivée. Vérifiez votre connexion, puis renvoyez votre question.';
    try {
      const r = await fetch('/api/site-chat', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ messages: talk.slice(-9).map(({ role, content }) => ({ role, content })) }),
        signal: AbortSignal.timeout ? AbortSignal.timeout(60000) : undefined,
      });
      if (r.status === 429) error = 'Trop de messages à la suite. Réessayez dans une minute.';
      if (!r.ok) throw new Error(r.status);
      const { text: content, link } = await r.json();
      talk.push({ role: 'assistant', content, link });
      save();
      draw();
    } catch {
      // La question revient dans le champ, prête à repartir
      talk.pop();
      draw();
      list.append(el('div', { className: 'dit erreur' }, el('p', { textContent: error })));
      if (!input.value) input.value = text;
      grow();
      down();
    }
    busy = send.disabled = false;
  }

  const grow = () => { input.style.height = 'auto'; input.style.height = Math.min(input.scrollHeight + 3, 132) + 'px'; };
  input.addEventListener('input', grow);
  input.addEventListener('keydown', e => { if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); ask(input.value); } });
  form.addEventListener('submit', e => { e.preventDefault(); ask(input.value); });
  open.addEventListener('click', () => toggle(true));
  close.addEventListener('click', () => toggle(false));
  panel.addEventListener('keydown', e => { if (e.key === 'Escape') toggle(false); });

  draw();
  document.body.append(open, panel);
})();
