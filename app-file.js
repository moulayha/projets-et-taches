// لاكيس hors réseau : file d'attente des envois gardés sur le téléphone (IndexedDB).
// Partagée par la page (app.html) et son service worker (app-sw.js), qui vide la file dès que
// le réseau revient, même application fermée (Android). Chaque envoi porte une clé unique :
// le serveur reconnaît un envoi déjà reçu, il n'y a donc jamais de doublon.
(function (g) {
  'use strict';
  const BASE = 'lakis', VERSION = 1;
  let db = null;
  function ouvrir() {
    if (db) return Promise.resolve(db);
    return new Promise((ok, ko) => {
      const r = indexedDB.open(BASE, VERSION);
      r.onupgradeneeded = () => {
        const d = r.result;
        if (!d.objectStoreNames.contains('file')) d.createObjectStore('file', { keyPath: 'cle' });
        if (!d.objectStoreNames.contains('reglages')) d.createObjectStore('reglages');
      };
      r.onsuccess = () => { db = r.result; db.onclose = () => { db = null; }; ok(db); };
      r.onerror = () => ko(r.error);
    });
  }
  const req = (r) => new Promise((ok, ko) => { r.onsuccess = () => ok(r.result); r.onerror = () => ko(r.error); });
  const magasin = async (nom, mode) => (await ouvrir()).transaction(nom, mode).objectStore(nom);

  const F = {
    ajouter: async (it) => req((await magasin('file', 'readwrite')).put(it)),
    lister: async () => ((await req((await magasin('file', 'readonly')).getAll())) || []).sort((a, b) => a.t - b.t),
    retirer: async (cle) => req((await magasin('file', 'readwrite')).delete(cle)),
    regler: async (k, v) => req((await magasin('reglages', 'readwrite')).put(v, k)),
    reglage: async (k) => req((await magasin('reglages', 'readonly')).get(k)),

    // Le corps de la requête d'un envoi gardé (differe : personne pour répondre à une question).
    corps(it, differe) {
      if (it.action === 'transferer' || it.action === 'commande' || it.action === 'pointer') {
        return { json: JSON.stringify({ ...it.champs, cle: it.cle, cree_le: it.jour }) };
      }
      const f = new FormData();
      Object.entries(it.champs || {}).forEach(([k, v]) => f.append(k, v));
      if (it.blob) f.append('fichier', it.blob, it.nomFichier || 'fichier');
      f.append('cle', it.cle);
      f.append('cree_le', it.jour);
      if (differe) f.append('differe', '1');
      return { form: f };
    },

    // Envoie tout ce qui attend, dans l'ordre. S'arrête au premier « pas de réseau » ;
    // une erreur passagère du serveur laisse l'envoi dans la file pour plus tard.
    async vider() {
      const tourner = async () => {
        const api = await F.reglage('api'), entetes = await F.reglage('entetes');
        const resultats = [];
        let horsReseau = false;
        if (api && entetes && entetes['x-acces-appareil']) {
          for (const it of await F.lister()) {
            const c = F.corps(it, true);
            const opts = { method: 'POST', headers: { ...entetes } };
            if (c.json) { opts.body = c.json; opts.headers['Content-Type'] = 'application/json'; } else opts.body = c.form;
            let r, d;
            try {
              r = await fetch(api + '?action=' + it.action, opts);
              d = await r.json().catch(() => ({}));
            } catch (e) { horsReseau = true; break; }
            if (r.status === 401 || r.status === 403) break;              // code à retaper ou accès coupé : on garde tout
            if (r.status >= 500 || d.erreur === 'en_cours' || d.erreur === 'serveur') {
              it.essais = (it.essais || 0) + 1; await F.ajouter(it); continue;  // réessaiera plus tard
            }
            await F.retirer(it.cle);
            resultats.push({ action: it.action, ok: !d.erreur, d });
          }
        }
        return { resultats, horsReseau, reste: (await F.lister()).length };
      };
      if (g.navigator && g.navigator.locks) return g.navigator.locks.request('lakis-file', tourner);
      return tourner();
    },
  };
  g.LakisFile = F;
})(self);
