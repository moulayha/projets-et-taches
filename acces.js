// Accès aux applications à lien (لاكيس = app.html, Dépôt = depot.html). Voir supabase/functions/*/acces.ts.
//
// 1. Le lien personnel (#t=<jeton>) ne sert qu'une fois : à la première ouverture, la personne choisit un
//    code de 4 chiffres et le téléphone reçoit sa propre clé (« appareil »), gardée ici.
// 2. Le code ouvre une session de 12 h (prolongée tant que l'application sert). Quand elle a expiré, le
//    serveur répond « pin_requis » : l'écran du code s'affiche et l'appel est refait.
// 3. Un lien déjà utilisé, un accès coupé ou bloqué (5 codes faux) : un message demande un nouveau lien.
(function (g) {
  'use strict';
  const TXT = {
    ar: {
      choisir: 'اختار كود سري ديال 4 أرقام', choisirS: 'غادي تحتاجو كل مرة تحل التطبيق من بعد شي وقت.',
      confirmer: 'عاود دخل نفس الكود', confirmerS: 'باش نتأكدو.',
      different: 'الكودين ماشي بحال بحال. عاود من الأول.',
      faible: 'هاد الكود ساهل بزاف. اختار كود آخر (ماشي 1234 ولا 0000).',
      entrer: 'دخل الكود السري ديالك', entrerS: '',
      faux: n => `الكود غالط. باقي ليك ${n} ${n > 1 ? 'محاولات' : 'محاولة'}.`,
      oublie: 'نسيتي الكود؟ طلب رابط جديد من Clic Event.',
      reseau: 'ماكاينش الريزو. عاود.', serveur: 'وقع مشكل. عاود.',
      titreStop: 'ماكاينش الدخول',
      utilise: 'هاد الرابط تخدم من قبل على تيليفون آخر. طلب رابط جديد من Clic Event.',
      expire: 'هاد الرابط سالات المدة ديالو. طلب رابط جديد من Clic Event.',
      bloque: 'تبلوكا الدخول حيت تدخل الكود غالط 5 د المرات. طلب رابط جديد من Clic Event.',
      coupe: 'الدخول تقطع. حل التطبيق بالرابط الشخصي اللي صيفطات ليك Clic Event، ولا طلب رابط جديد.',
      effacer: 'مسح',
    },
    fr: {
      choisir: 'Choisis un code secret de 4 chiffres', choisirS: 'Il te sera demandé pour rouvrir l’application après un moment.',
      confirmer: 'Retape le même code', confirmerS: 'Pour être sûr.',
      different: 'Les deux codes sont différents : recommence.',
      faible: 'Ce code est trop simple. Choisis-en un autre (pas 1234 ni 0000).',
      entrer: 'Tape ton code secret', entrerS: '',
      faux: n => `Code faux. Encore ${n} essai${n > 1 ? 's' : ''}.`,
      oublie: 'Code oublié ? Demande un nouveau lien à Clic Event.',
      reseau: 'Pas de réseau : réessaie dans un instant.', serveur: 'Un problème est survenu : réessaie.',
      titreStop: 'Accès impossible',
      utilise: 'Ce lien a déjà été utilisé sur un autre téléphone. Demande un nouveau lien à Clic Event.',
      expire: 'Ce lien a expiré. Demande un nouveau lien à Clic Event.',
      bloque: 'Accès bloqué après 5 codes faux. Demande un nouveau lien à Clic Event.',
      coupe: 'Accès coupé. Ouvre l’application avec le lien personnel envoyé par Clic Event, ou demande un nouveau lien.',
      effacer: 'Effacer',
    },
  };
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const CSS = `
#accesEcran{position:fixed;inset:0;z-index:9999;background:var(--bg,#F6F8F7);color:var(--fg,#1C2321);display:flex;align-items:center;justify-content:center;padding:20px;font:16px/1.4 system-ui,"Segoe UI",sans-serif}
#accesEcran .boite{width:100%;max-width:340px;text-align:center}
#accesEcran h2{font-size:20px;margin:0 0 6px} #accesEcran .s{color:var(--muted,#65706C);font-size:14px;min-height:20px;margin:0 0 18px}
#accesEcran .points{display:flex;gap:16px;justify-content:center;margin:0 0 10px}
#accesEcran .points i{width:16px;height:16px;border-radius:50%;border:2px solid var(--accent,#0F6B66)}
#accesEcran .points i.p{background:var(--accent,#0F6B66)}
#accesEcran .err{color:var(--bad,#B3362A);font-size:14px;min-height:40px;margin:0 0 8px}
#accesEcran .clavier{display:grid;grid-template-columns:repeat(3,1fr);gap:10px}
#accesEcran .clavier button{height:62px;border-radius:14px;border:1px solid var(--line,#E0E5E3);background:var(--surface,#fff);color:inherit;font-size:24px;font-weight:600;cursor:pointer;touch-action:manipulation}
#accesEcran .clavier button:active{background:var(--accent-soft,#DDEEEC)} #accesEcran .clavier button.x{font-size:15px;font-weight:500}
#accesEcran .clavier button:disabled{opacity:.5}
#accesEcran .oublie{color:var(--muted,#65706C);font-size:13px;margin:16px 0 0}
#accesEcran .stop{font-size:40px;margin:0 0 8px}`;

  function creer({ api, nom, langue = 'fr', ancien = '', surEntetes = () => {} }) {
    const T = TXT[langue] || TXT.fr;
    const cle = k => nom + '_acces_' + k;
    const get = k => { try { return localStorage.getItem(cle(k)); } catch (e) { return null; } };
    const set = (k, v) => { try { v == null ? localStorage.removeItem(cle(k)) : localStorage.setItem(cle(k), v); } catch (e) {} };

    // Lien reçu (#t=…) ou ancien jeton gardé par la version précédente : il sert une fois pour activer.
    const m = location.hash.match(/t=([0-9a-f]{64})/);
    if (m) { history.replaceState(null, '', location.pathname + location.search); if (m[1] !== get('lien_fait')) set('lien', m[1]); }
    if (ancien) {
      let v = null; try { v = localStorage.getItem(ancien); localStorage.removeItem(ancien); } catch (e) {}
      if (v && /^[0-9a-f]{64}$/.test(v) && !get('appareil') && !get('lien')) set('lien', v);
    }

    const entetes = () => {
      const h = {}; const a = get('appareil'), s = get('session');
      if (a) h['x-acces-appareil'] = a; if (s) h['x-acces-session'] = s; return h;
    };
    const publier = () => { try { surEntetes(entetes()); } catch (e) {} };

    async function appel(action, h, corps) {
      let r;
      try { r = await fetch(api + '?action=' + action, { method: 'POST', headers: { ...h, 'Content-Type': 'application/json' }, body: JSON.stringify(corps || {}) }); }
      catch (e) { return { reseau: true }; }
      const d = await r.json().catch(() => ({}));
      return { status: r.status, d };
    }

    // ---------- écran
    let el = null;
    function ecran() {
      if (!document.getElementById('accesCss')) { const s = document.createElement('style'); s.id = 'accesCss'; s.textContent = CSS; document.head.appendChild(s); }
      if (!el) { el = document.createElement('div'); el.id = 'accesEcran'; el.setAttribute('role', 'dialog'); el.setAttribute('aria-modal', 'true'); document.body.appendChild(el); }
      el.dir = langue === 'ar' ? 'rtl' : 'ltr'; el.hidden = false; return el;
    }
    function fermer() { if (el) { el.remove(); el = null; } }
    function stop(texte) {
      ecran().innerHTML = `<div class="boite"><div class="stop">🔒</div><h2>${esc(T.titreStop)}</h2><p class="s">${esc(texte)}</p></div>`;
      return false;
    }
    // Saisie de 4 chiffres. Renvoie une promesse du code tapé ; montrerErreur(t) affiche un message.
    function clavier(titre, sous, erreur, pied) {
      return new Promise(res => {
        let code = '';
        const e = ecran();
        e.innerHTML = `<div class="boite"><h2>${esc(titre)}</h2><p class="s">${esc(sous)}</p>
          <div class="points" dir="ltr">${'<i></i>'.repeat(4)}</div><p class="err" role="alert">${esc(erreur || '')}</p>
          <div class="clavier" dir="ltr">${[1, 2, 3, 4, 5, 6, 7, 8, 9].map(n => `<button type="button" data-n="${n}">${n}</button>`).join('')}
            <span></span><button type="button" data-n="0">0</button><button type="button" class="x" data-n="x" aria-label="${esc(T.effacer)}">⌫</button></div>
          ${pied ? `<p class="oublie">${esc(pied)}</p>` : ''}</div>`;
        const maj = () => e.querySelectorAll('.points i').forEach((p, i) => p.classList.toggle('p', i < code.length));
        const touche = n => {
          if (n === 'x') { code = code.slice(0, -1); maj(); return; }
          if (code.length >= 4) return;
          code += n; maj();
          if (code.length === 4) { e.querySelectorAll('.clavier button').forEach(b => { b.disabled = true; }); setTimeout(() => { document.removeEventListener('keydown', clav); res(code); }, 120); }
        };
        const clav = ev => { if (/^\d$/.test(ev.key)) touche(ev.key); else if (ev.key === 'Backspace') touche('x'); };
        e.querySelector('.clavier').onclick = ev => { const b = ev.target.closest('[data-n]'); if (b && !b.disabled) touche(b.dataset.n); };
        document.addEventListener('keydown', clav);
      });
    }

    // ---------- première ouverture : choisir le code, activer le lien
    async function activer() {
      let erreur = '';
      for (;;) {
        const p1 = await clavier(T.choisir, T.choisirS, erreur);
        const p2 = await clavier(T.confirmer, T.confirmerS, '');
        if (p1 !== p2) { erreur = T.different; continue; }
        const h = { 'x-acces-jeton': get('lien') }; if (get('appareil')) h['x-acces-appareil'] = get('appareil');
        const r = await appel('activer', h, { pin: p1 });
        if (r.reseau) { erreur = T.reseau; continue; }
        const d = r.d || {};
        if (d.appareil && d.session) {
          set('appareil', d.appareil); set('session', d.session); set('lien_fait', get('lien')); set('lien', null);
          publier(); fermer(); return true;
        }
        if (d.deja) { set('lien_fait', get('lien')); set('lien', null); return ouvertureNormale(); }
        if (d.erreur === 'pin_faible') { erreur = T.faible; continue; }
        if (r.status >= 500 || d.erreur === 'serveur') { erreur = T.serveur; continue; }
        set('lien', null);
        if (get('appareil')) return ouvertureNormale();   // ce téléphone a déjà son accès
        return stop(d.erreur === 'lien_utilise' ? T.utilise : d.erreur === 'lien_expire' ? T.expire : T.coupe);
      }
    }

    // ---------- code pour rouvrir une session
    async function code() {
      let erreur = '';
      for (;;) {
        const p = await clavier(T.entrer, T.entrerS, erreur, T.oublie);
        const r = await appel('ouvrir', { 'x-acces-appareil': get('appareil') }, { pin: p });
        if (r.reseau) { erreur = T.reseau; continue; }
        const d = r.d || {};
        if (d.session) { set('session', d.session); publier(); fermer(); return true; }
        if (d.erreur === 'pin') { erreur = T.faux(d.restants || 1); continue; }
        if (d.erreur === 'bloque') { set('session', null); publier(); return stop(T.bloque); }
        if (d.erreur === 'lien') { set('appareil', null); set('session', null); publier(); return stop(T.coupe); }
        erreur = T.serveur;
      }
    }

    function ouvertureNormale() {
      if (get('appareil') && get('session')) { fermer(); return Promise.resolve(true); }
      if (get('appareil')) return code();
      return Promise.resolve(stop(T.coupe));
    }

    let enCours = null;
    const une = f => enCours || (enCours = f().finally(() => { enCours = null; }));

    return {
      entetes,
      // Au démarrage : true quand l'application peut appeler le serveur.
      pret() { publier(); return une(() => get('lien') ? activer() : ouvertureNormale()); },
      // Réponse refusée par le serveur. true : refaire l'appel (le code vient d'être retapé).
      async refus(status, d) {
        const e = (d && d.erreur) || '';
        if (e === 'pin_requis') { set('session', null); publier(); return une(code); }
        if (e === 'bloque') { set('session', null); publier(); stop(T.bloque); return false; }
        if (status === 401 || e === 'lien') { set('appareil', null); set('session', null); publier(); stop(T.coupe); return false; }
        return false;
      },
      // Réponse à traiter par refus() ?
      estRefus: (status, d) => status === 401 || (status === 403 && d && d.erreur === 'bloque'),
    };
  }
  g.Acces = { creer };
})(self);
