'use strict';
// Mhasbi : affiche les notifications push (demandes de l'équipe…) et ouvre l'appli au toucher.
// Garde aussi les fichiers de l'appli sur l'appareil : elle s'ouvre sans attendre le réseau, et sans internet.
//
// À l'ouverture, tout vient de l'appareil. La version en ligne est comparée ensuite (fichiers.json, écrit par
// deploy/liste-fichiers.sh) ; si elle a changé, seuls les fichiers modifiés sont téléchargés, dans une réserve à part.
// L'ouverture suivante passe d'un coup à la nouvelle version. Chaque fichier gardé est vérifié par son empreinte :
// deux versions ne se mélangent jamais, même si une mise en ligne tombe pendant le téléchargement.

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()));

// Ce fichier sert aussi aux pages publiques (/menu/…) : seule l'appli se garde
const APP = new URL(self.registration.scope).pathname === '/app/';
const FILES = 'mhasbi-app'; // + « - » et la version ; sans version : l'ancienne réserve, d'avant ce fonctionnement
const STATE = 'mhasbi-etat';
const CURRENT = '/app/.version-ouverte';
const READY = '/app/.version-prete';
const LIST = '/app/fichiers.json';
const NEEDED = ['index.html', 'flutter_bootstrap.js', 'main.dart.js'];

const isAppFile = (url) => url.origin === self.location.origin && url.pathname.startsWith('/app/') && !['/app/push-sw.js', LIST].includes(url.pathname);
const cacheOf = (list) => `${FILES}-${list.version}`;
const isOurs = (name) => name === FILES || name.startsWith(`${FILES}-`);

// Une page de l'appli, quelle que soit son adresse, est toujours la même
const nameOf = (pathname) => (pathname === '/app/' ? 'index.html' : decodeURIComponent(pathname.slice('/app/'.length)));
const pathOf = (name) => (name === 'index.html' ? '/app/' : new URL(name.split('/').map(encodeURIComponent).join('/'), self.registration.scope).pathname);

async function readState(key) {
  const saved = await caches.match(key, { cacheName: STATE });
  return saved ? saved.json() : null;
}

async function writeState(key, list) {
  const cache = await caches.open(STATE);
  await (list ? cache.put(key, new Response(JSON.stringify(list))) : cache.delete(key));
}

// Version ouverte, gardée en mémoire tant que ce script vit
let current;
const currentList = async () => (current === undefined ? (current = await readState(CURRENT)) : current);

async function matches(response, hash) {
  const digest = await crypto.subtle.digest('SHA-256', await response.clone().arrayBuffer());
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, '0')).join('') === hash;
}

const cacheable = (response) => response.ok && response.type === 'basic' && !response.redirected;

// Ouverture d'une page : la version prête, s'il y en a une, remplace l'ancienne
async function openPage(request) {
  const ready = await readState(READY);
  if (ready) {
    current = ready;
    await writeState(CURRENT, ready);
    await writeState(READY, null);
    for (const name of await caches.keys()) if (isOurs(name) && name !== cacheOf(ready)) await caches.delete(name);
  }
  return serve(request, '/app/');
}

async function serve(request, path) {
  const list = await currentList();
  const saved = list && (await caches.match(path, { cacheName: cacheOf(list) }));
  if (saved) return saved;
  try {
    const response = await fetch(request);
    const hash = list && list.files[nameOf(path)];
    if (hash && cacheable(response)) {
      const copy = response.clone();
      matches(copy, hash).then(async (same) => same && (await caches.open(cacheOf(list))).put(path, copy)).catch(() => {});
    }
    return response;
  } catch (e) {
    // Sans internet : à défaut, une copie de l'ancienne réserve
    const old = await caches.match(path, { cacheName: FILES });
    if (old) return old;
    throw e;
  }
}

self.addEventListener('fetch', (event) => {
  const { request } = event;
  if (!APP || request.method !== 'GET') return;
  if (request.mode === 'navigate') {
    if (new URL(request.url).pathname.startsWith('/app/')) event.respondWith(openPage(request));
    return;
  }
  const url = new URL(request.url);
  if (isAppFile(url)) event.respondWith(serve(request, url.pathname));
});

// Compare avec la version en ligne et prépare la nouvelle. Renvoie vrai si elle attend la prochaine ouverture.
async function prepare(used) {
  const answer = await fetch(LIST, { cache: 'no-store' });
  if (!answer.ok || !(answer.headers.get('content-type') || '').includes('json')) return false;
  const next = await answer.json();
  const list = await currentList();
  const ready = await readState(READY);
  if (list && list.version === next.version) {
    // Retour à la version ouverte : celle qui était prête n'a plus lieu d'être
    if (ready) await writeState(READY, null);
  } else if (ready && ready.version === next.version) {
    return true;
  }

  // Ce que cet appareil utilise : ce que la page a chargé et ce qui est déjà gardé
  const names = new Set([...NEEDED, ...used]);
  const caches_ = [];
  for (const name of await caches.keys()) {
    if (!isOurs(name)) continue;
    const cache = await caches.open(name);
    caches_.push(cache);
    for (const request of await cache.keys()) names.add(nameOf(new URL(request.url).pathname));
  }

  const target = await caches.open(cacheOf(next));
  for (const name of names) {
    const hash = next.files[name];
    const path = pathOf(name);
    if (!hash || (await target.match(path))) continue;
    let found = null;
    for (const cache of caches_) {
      const saved = await cache.match(path);
      if (saved && (await matches(saved, hash))) {
        found = saved;
        break;
      }
    }
    if (!found) {
      found = await fetch(path, { cache: 'no-cache' });
      // Une autre mise en ligne est passée entre-temps : on recommencera
      if (!cacheable(found) || !(await matches(found, hash))) throw new Error(`Fichier différent de la liste : ${name}`);
    }
    await target.put(path, found);
  }

  if (list && list.version === next.version) return false;
  if (!list) {
    // Première fois : la page affichée vient du réseau, rien à remplacer
    current = next;
    await writeState(CURRENT, next);
    await caches.delete(FILES);
    return false;
  }
  await writeState(READY, next);
  for (const name of await caches.keys()) if (isOurs(name) && ![cacheOf(list), cacheOf(next)].includes(name)) await caches.delete(name);
  return true;
}

// La page, une fois affichée, donne la liste de ses fichiers et demande s'il y a du nouveau
let preparing = null;
self.addEventListener('message', (event) => {
  if (!APP || !event.data || !Array.isArray(event.data.keep)) return;
  const used = event.data.keep.map((link) => new URL(link, self.registration.scope)).filter(isAppFile).map((url) => nameOf(url.pathname));
  preparing ??= prepare(used).finally(() => (preparing = null));
  event.waitUntil(
    preparing.then((ready) => ready && event.source && event.source.postMessage({ newVersion: true })).catch(() => {
      // Réessayé à la prochaine ouverture
    }),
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
