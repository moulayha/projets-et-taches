// Service des notifications du bureau (index.html) : affiche les alertes envoyées par le serveur
// (Web Push), même quand la page est fermée. Il ne met rien en cache et ne touche à aucune requête :
// les applications caisse (app.html) et dépôt (depot.html) gardent leur propre service.

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()));

self.addEventListener('push', (e) => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (_) { d = { texte: e.data ? e.data.text() : '' }; }
  e.waitUntil(self.registration.showNotification(d.titre || 'Projets et tâches', {
    body: d.texte || '', lang: 'fr', tag: d.tag || 'bureau', renotify: true,
    data: { url: d.url || 'index.html' },
  }));
});

// Toucher la notification : ramène la page au premier plan (ou l'ouvre) sur la commande concernée.
self.addEventListener('notificationclick', (e) => {
  e.notification.close();
  const url = new URL((e.notification.data && e.notification.data.url) || 'index.html', self.registration.scope).href;
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((pages) => {
    const p = pages.find((c) => /\/(index\.html)?(#.*)?$/.test(new URL(c.url).pathname + new URL(c.url).hash));
    if (p) { p.postMessage({ type: 'ouvrir', url }); return p.focus(); }
    return self.clients.openWindow(url);
  }));
});
