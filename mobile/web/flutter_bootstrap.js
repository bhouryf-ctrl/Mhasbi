{{flutter_js}}
{{flutter_build_config}}

// Pas de service worker Flutter (il se désinscrit tout seul et effacerait celui des notifications)
_flutter.loader.load();

// Notifications push : le service worker de Mhasbi
if ('serviceWorker' in navigator) {
  navigator.serviceWorker.register('push-sw.js').catch((e) => console.warn('Notifications indisponibles :', e));
}
