'use strict';
// Mhasbi : affiche les notifications push (demandes de l'équipe…) et ouvre l'appli au toucher.
// Garde aussi les fichiers de l'appli sur l'appareil, pour la rouvrir sans internet.

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()));

// Ce fichier sert aussi aux pages publiques (/menu/…) : seule l'appli se garde
const APP = new URL(self.registration.scope).pathname === '/app/';
const FILES = 'mhasbi-app';
const PATIENCE = 6000;

const isAppFile = (url) => APP && url.origin === self.location.origin && url.pathname.startsWith('/app/') && !url.pathname.endsWith('/push-sw.js');

// Une page de l'appli, quelle que soit son adresse, est toujours la même
const keyOf = (request) => (request.mode === 'navigate' ? '/app/' : new URL(request.url).pathname);

async function fromNetwork(request) {
  const response = await fetch(request);
  if (response.ok && response.type === 'basic' && !response.redirected) {
    const copy = response.clone();
    caches.open(FILES).then((cache) => cache.put(keyOf(request), copy)).catch(() => {});
  }
  return response;
}

// Internet d'abord, pour avoir la dernière version ; la copie gardée s'il manque ou s'il traîne
self.addEventListener('fetch', (event) => {
  const { request } = event;
  if (request.method !== 'GET' || !isAppFile(new URL(request.url))) return;
  event.respondWith(
    (async () => {
      const saved = await caches.match(keyOf(request), { cacheName: FILES });
      if (!saved) return fromNetwork(request);
      const network = fromNetwork(request);
      network.catch(() => {});
      const late = new Promise((resolve) => setTimeout(() => resolve(saved), PATIENCE));
      try {
        const response = await Promise.race([network, late]);
        return response.status >= 500 ? saved : response;
      } catch (e) {
        return saved;
      }
    })(),
  );
});

// Première ouverture : l'appli donne la liste de ses fichiers, chargés avant que ce script soit prêt
self.addEventListener('message', (event) => {
  if (!APP || !event.data || !Array.isArray(event.data.keep)) return;
  event.waitUntil(
    (async () => {
      const cache = await caches.open(FILES);
      for (const link of event.data.keep) {
        const url = new URL(link, self.location.href);
        if (!isAppFile(url) || (await cache.match(url.pathname))) continue;
        try {
          const response = await fetch(url.href, { cache: 'force-cache' });
          if (response.ok) await cache.put(url.pathname, response);
        } catch (e) {
          // Réessayé à la prochaine ouverture
        }
      }
    })(),
  );
});

self.addEventListener('push', (event) => {
  let data = {};
  try {
    data = event.data ? event.data.json() : {};
  } catch (e) {
    data = { body: event.data ? event.data.text() : '' };
  }
  event.waitUntil(
    self.registration.showNotification(data.title || 'Mhasbi', {
      body: data.body || '',
      icon: '/app/icons/Icon-192.png',
      badge: '/app/icons/Icon-192.png',
      tag: data.tag || 'mhasbi',
      renotify: true,
      data: { url: data.url || './' },
    }),
  );
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const url = new URL((event.notification.data && event.notification.data.url) || './', self.location.href).href;
  event.waitUntil(
    (async () => {
      const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
      for (const client of windows) {
        if (client.url.startsWith(self.registration.scope) && 'focus' in client) {
          return client.focus();
        }
      }
      return self.clients.openWindow(url);
    })(),
  );
});
