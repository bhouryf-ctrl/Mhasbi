{{flutter_js}}
{{flutter_build_config}}

// Pas de service worker Flutter (il se désinscrit tout seul et effacerait celui des notifications)
_flutter.loader.load();

// Notifications push et ouverture sans internet : le service worker de Mhasbi
if ('serviceWorker' in navigator) {
  // Une fois l'appli affichée, ses fichiers sont gardés sur l'appareil
  setTimeout(async () => {
    const { active } = await navigator.serviceWorker.ready;
    const files = performance.getEntriesByType('resource').map((e) => e.name);
    active?.postMessage({ keep: ['./', ...files] });
  }, 15000);
  navigator.serviceWorker.register('push-sw.js').catch((e) => console.warn('Notifications indisponibles :', e));
}
