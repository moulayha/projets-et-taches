// Service de l'application intervenant (app.html) : la rend installable et l'ouvre
// même avec un réseau faible. Il ne s'occupe que des fichiers de l'application ;
// les autres pages du site (projets, caisse) et les appels au serveur passent sans lui.
// Il envoie aussi les dépenses gardées hors réseau dès que le réseau revient (app-file.js)
// et affiche les notifications envoyées par le serveur.
importScripts('app-file.js');

const CACHE = 'caisse-app-v12';
const FICHIERS = ['app.html', 'app.webmanifest', 'app-icone-192.png', 'app-icone-512.png', 'config.js', 'app-file.js', 'acces.js'];

// Lecteur de QR code du pointage pour les téléphones sans lecteur intégré (iPhone) : gardé pour marcher hors réseau.
const JSQR = 'https://cdn.jsdelivr.net/npm/jsqr@1.4.0/dist/jsQR.js';

self.addEventListener('install', (e) => {
  e.waitUntil(caches.open(CACHE).then((c) => c.addAll(FICHIERS).then(() => c.add(new Request(JSQR, { mode: 'cors' })).catch(() => {})))
    .then(() => self.skipWaiting()));
});

self.addEventListener('activate', (e) => {
  e.waitUntil(caches.keys()
    .then((cles) => Promise.all(cles.filter((k) => k.startsWith('caisse-app-') && k !== CACHE).map((k) => caches.delete(k))))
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

// Le réseau est revenu (Background Sync) : envoi de ce qui attend, même application fermée.
self.addEventListener('sync', (e) => {
  if (e.tag !== 'lakis-envoi') return;
  e.waitUntil(self.LakisFile.vider().then(async (r) => {
    const n = r.resultats.filter((x) => x.ok).length;
    const pages = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    pages.forEach((c) => c.postMessage({ type: 'file', n, reste: r.reste }));
    if (n && !pages.some((c) => c.visibilityState === 'visible') && self.Notification && Notification.permission === 'granted') {
      await self.registration.showNotification('✅ لاكيس', {
        body: n === 1 ? 'تصيفط اللي كان كيتسنى الريزو.' : `تصيفطو ${n} حوايج اللي كانو كيتسناو الريزو.`,
        icon: 'app-icone-192.png', badge: 'app-icone-192.png', tag: 'file', data: { url: 'app.html' },
      });
    }
    if (r.horsReseau && r.reste) throw new Error('toujours hors réseau'); // le navigateur réessaiera
  }));
});

// Notification envoyée par le serveur (Web Push), même application fermée.
self.addEventListener('push', (e) => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (_) { d = { texte: e.data ? e.data.text() : '' }; }
  e.waitUntil(self.registration.showNotification(d.titre || 'لاكيس', {
    body: d.texte || '', icon: 'app-icone-192.png', badge: 'app-icone-192.png', dir: 'rtl', lang: 'ar',
    tag: d.tag || 'lakis', renotify: true, vibrate: [200, 100, 200], data: { url: d.url || 'app.html' },
  }));
});
// Toucher la notification : ouvre (ou ramène au premier plan) لاكيس.
self.addEventListener('notificationclick', (e) => {
  e.notification.close();
  const url = new URL((e.notification.data && e.notification.data.url) || 'app.html', self.registration.scope).href;
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((cs) => {
    const c = cs.find((x) => x.url.includes('app.html'));
    if (c) { c.focus(); c.postMessage({ type: 'maj' }); return null; }
    return self.clients.openWindow(url);
  }));
});
