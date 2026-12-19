// Service de l'application dépôt (depot.html) : la rend installable et l'ouvre même avec un réseau faible.
// Il ne s'occupe que des fichiers de l'application ; les appels au serveur passent sans lui.
const CACHE = 'depot-app-v9';
const FICHIERS = ['depot.html', 'depot.webmanifest', 'depot-icone-192.png', 'depot-icone-512.png', 'config.js', 'acces.js'];

// Lecteur de QR code du pointage pour les téléphones sans lecteur intégré (iPhone) : gardé pour marcher hors réseau.
const JSQR = 'https://cdn.jsdelivr.net/npm/jsqr@1.4.0/dist/jsQR.js';

self.addEventListener('install', (e) => {
  e.waitUntil(caches.open(CACHE).then((c) => c.addAll(FICHIERS).then(() => c.add(new Request(JSQR, { mode: 'cors' })).catch(() => {})))
    .then(() => self.skipWaiting()));
});

self.addEventListener('activate', (e) => {
  e.waitUntil(caches.keys()
    .then((cles) => Promise.all(cles.filter((k) => k.startsWith('depot-app-') && k !== CACHE).map((k) => caches.delete(k))))
    .then(() => self.clients.claim()));
});

// Réseau d'abord (pour avoir la dernière version), le cache si le réseau ne répond pas.
self.addEventListener('fetch', (e) => {
  const url = new URL(e.request.url);
  if (e.request.method === 'GET' && url.href === JSQR) {
    e.respondWith(caches.match(JSQR).then((r) => r || fetch(e.request).then((n) => {
      if (n.ok) { const copie = n.clone(); caches.open(CACHE).then((c) => c.put(JSQR, copie)); }
      return n;
    })));
    return;
  }
  if (e.request.method !== 'GET' || url.origin !== self.location.origin) return;
  const nom = url.pathname.split('/').pop() || '';
  if (!FICHIERS.includes(nom)) return;
  e.respondWith(
    fetch(e.request)
      .then((r) => { const copie = r.clone(); caches.open(CACHE).then((c) => c.put(e.request, copie)); return r; })
      .catch(() => caches.match(e.request, { ignoreSearch: true }))
  );
});

// Notification « nouvelle commande » envoyée par le serveur (Web Push), même application fermée.
self.addEventListener('push', (e) => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (_) { d = { texte: e.data ? e.data.text() : '' }; }
  e.waitUntil(self.registration.showNotification(d.titre || 'Dépôt Clic Event', {
    body: d.texte || 'Nouvelle commande de mobilier', icon: 'depot-icone-192.png', badge: 'depot-icone-192.png',
    tag: d.tag || 'commande', renotify: true, vibrate: [200, 100, 200], data: { url: d.url || 'depot.html' },
  }));
});
// Toucher la notification : ouvre (ou ramène au premier plan) l'application dépôt.
self.addEventListener('notificationclick', (e) => {
  e.notification.close();
  const url = new URL((e.notification.data && e.notification.data.url) || 'depot.html', self.registration.scope).href;
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((cs) => {
    const c = cs.find((x) => x.url.includes('depot.html'));
    if (c) { c.focus(); return c.navigate ? c.navigate(url).catch(() => {}) : null; }
    return self.clients.openWindow(url);
  }));
});
