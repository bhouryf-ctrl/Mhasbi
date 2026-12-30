{{flutter_js}}
{{flutter_build_config}}

// Pas de service worker Flutter (il se désinscrit tout seul et effacerait celui des notifications)
_flutter.loader.load();

// Notifications push et ouverture depuis l'appareil : le service worker de Mhasbi
if ('serviceWorker' in navigator) {
  const files = new Set(['./']);
  let asked = 0;
  // Les fichiers utilisés sont gardés sur l'appareil, et une nouvelle version est cherchée
  const keep = async () => {
    asked = Date.now();
    const { active } = await navigator.serviceWorker.ready;
    for (const { name } of performance.getEntriesByType('resource')) files.add(name);
    active?.postMessage({ keep: [...files] });
  };
  // Après le premier écran, pour lui laisser tout le réseau
  window.addEventListener('flutter-first-frame', () => setTimeout(keep, 5000), { once: true });
  // Appli restée ouverte en arrière-plan : on regarde de nouveau quand elle revient
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible' && asked && Date.now() - asked > 10 * 60 * 1000) keep();
  });
  navigator.serviceWorker.addEventListener('message', (event) => {
    const notice = document.getElementById('nouvelle-version');
    if (!event.data?.newVersion || !notice) return;
    // Flutter met la langue de l'application sur la page
    if (document.documentElement.lang.startsWith('ar')) {
      notice.dir = 'rtl';
      for (const e of notice.querySelectorAll('[data-ar]')) e.textContent = e.dataset.ar;
    }
    notice.hidden = false;
  });
  navigator.serviceWorker.register('push-sw.js').catch((e) => console.warn('Notifications indisponibles :', e));
}
