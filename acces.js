// Accès aux applications à lien (لاكيس = app.html, Dépôt = depot.html). Voir supabase/functions/*/acces.ts.
//
// 1. Le lien personnel (#t=<jeton>) ne sert qu'une fois : à la première ouverture, la personne choisit un
//    code de 4 chiffres et le téléphone reçoit sa propre clé (« appareil »), gardée ici.
// 2. Le code ouvre une session de 12 h (prolongée tant que l'application sert). Quand elle a expiré, le
//    serveur répond « pin_requis » : l'écran du code s'affiche et l'appel est refait.
// 3. Un lien déjà utilisé rouvert sur un navigateur sans la clé (autre navigateur du téléphone, navigateur
//    intégré de WhatsApp…) : la personne retape son code et l'accès passe sur ce navigateur (« reprendre »),
//    l'ancien le perd. Fonction de la base app_acces_reprendre (supabase/migrations/caisse/003_acces_reprendre.sql),
//    appelée avec la clé publique. Un accès coupé ou bloqué (5 codes faux) : un message demande un nouveau lien.
// 4. iPhone/iPad : Safari, Chrome, le navigateur intégré de WhatsApp ou d'Instagram et l'icône de l'écran
//    d'accueil gardent chacun leurs données à part. La première ouverture rappelle d'utiliser toujours le
//    même navigateur ; un navigateur intégré reconnaissable a un écran dédié avant le code.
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
      // iPhone
      avisIos: '📱 آيفون: حل هاد الرابط ف Safari ولا Chrome، ومن بعد ديما حل التطبيق من نفس البرنامج، ماشي من واتساب.',
      integreT: 'حل هاد الرابط ف Safari ولا Chrome',
      integreS: 'راك فاتح الرابط من داخل تطبيق آخر (واتساب، فيسبوك، إنستغرام…). إلا كملتي هنا، الدخول غادي يتقفل عليك من بعد.',
      integreEtapes: ['رجع للميساج ف واتساب.', 'ضغط مطول على الرابط.', 'اختار «Ouvrir dans Safari» ولا «فتح في Safari».'],
      integreCopier: 'كوبي الرابط باش تحطو ف Safari ولا Chrome', integreCopie: '✅ تكوبا. حطو ف Safari ولا Chrome.',
      integreQuandMeme: 'كمل هنا (ماشي مزيان)',
      utiliseIos: 'هاد الرابط تخدم من قبل. ف الآيفون، Safari و Chrome و واتساب كل واحد عندو الذاكرة ديالو: إلا حليتيه ف واحد ودابا راك ف واحد آخر، ما كيعرفكش. رجع للبرنامج اللي حليتي فيه أول مرة، ولا طلب رابط جديد من Clic Event وحلو ف Safari ولا Chrome، ومن بعد ديما نفس البرنامج.',
      coupeIos: 'هاد البرنامج ماعندوش الدخول ديالك. حل الرابط الشخصي اللي صيفطات ليك Clic Event ف Safari ولا Chrome ودخل الكود السري ديالك، ومن بعد ديما نفس البرنامج. ولا طلب رابط جديد.',
      sansCle: 'هاد البرنامج ماعندوش الدخول ديالك. حل الرابط الشخصي اللي صيفطات ليك Clic Event ودخل الكود السري ديالك، ولا طلب رابط جديد.',
      reprendre: 'دخل الكود السري ديالك',
      reprendreS: 'هاد الرابط تحل من قبل ف بلاصة أخرى. بالكود ديالك، الدخول غادي يدوز لهنا، والبلاصة القديمة ما يبقاش عندها.',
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
      // iPhone
      avisIos: '📱 iPhone : ouvre ce lien dans Safari ou Chrome, puis utilise toujours ce même navigateur pour l’application (pas WhatsApp).',
      integreT: 'Ouvre ce lien dans Safari ou Chrome',
      integreS: 'Tu as ouvert le lien à l’intérieur d’une autre application (WhatsApp, Facebook, Instagram…). Si tu continues ici, l’accès sera refusé plus tard.',
      integreEtapes: ['Reviens au message dans WhatsApp.', 'Appuie longuement sur le lien.', 'Choisis « Ouvrir dans Safari ».'],
      integreCopier: 'Copier le lien pour le coller dans Safari ou Chrome', integreCopie: '✅ Lien copié. Colle-le dans Safari ou Chrome.',
      integreQuandMeme: 'Continuer ici quand même (déconseillé)',
      utiliseIos: 'Ce lien a déjà été utilisé. Sur iPhone, Safari, Chrome et WhatsApp gardent chacun leurs données à part : si tu l’as ouvert dans l’un et que tu es maintenant dans un autre, il ne te reconnaît pas. Retourne dans le navigateur de la première ouverture, ou demande un nouveau lien à Clic Event, ouvre-le dans Safari ou Chrome, puis utilise toujours ce même navigateur.',
      coupeIos: 'Ce navigateur n’a pas ton accès. Ouvre le lien personnel envoyé par Clic Event dans Safari ou Chrome et tape ton code secret, puis utilise toujours ce même navigateur. Ou demande un nouveau lien.',
      sansCle: 'Ce navigateur n’a pas ton accès. Ouvre le lien personnel envoyé par Clic Event et tape ton code secret, ou demande un nouveau lien.',
      reprendre: 'Tape ton code secret',
      reprendreS: 'Ce lien a déjà été ouvert ailleurs. Avec ton code, l’accès passe ici et l’ancien navigateur ne l’a plus.',
    },
  };
  // iPhone/iPad (un iPad récent se présente comme un Mac avec écran tactile).
  const UA = (g.navigator && g.navigator.userAgent) || '';
  const IOS = /iPad|iPhone|iPod/.test(UA) || (/Macintosh/.test(UA) && (g.navigator.maxTouchPoints || 0) > 1);
  // Navigateur intégré reconnaissable (WhatsApp, Facebook, Instagram, Snapchat, TikTok, Google…). Celui de
  // WhatsApp ne se signale pas toujours : le rappel de la première ouverture couvre ce cas.
  const INTEGRE = IOS && /WhatsApp|FBAN|FBAV|FB_IAB|FBIOS|Instagram|Snapchat|musical_ly|TikTok|BytedanceWebview|LinkedInApp|Line\/|GSA\//.test(UA);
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
#accesEcran .stop{font-size:40px;margin:0 0 8px}
#accesEcran .ios{background:#FFF4D6;color:#5C4300;border:1px solid #F0D58A;border-radius:12px;padding:10px 12px;font-size:14px;margin:0 0 14px;text-align:start}
#accesEcran ol{text-align:start;margin:0 0 16px;padding-inline-start:22px;font-size:15px} #accesEcran ol li{margin:4px 0}
#accesEcran .btn{display:block;width:100%;min-height:50px;border-radius:14px;border:0;background:var(--accent,#0F6B66);color:#fff;font-size:16px;font-weight:600;margin:0 0 10px;cursor:pointer}
#accesEcran .btn.l{background:none;color:var(--muted,#65706C);border:1px solid var(--line,#E0E5E3);font-weight:500;font-size:14px}
#accesEcran .ok{color:var(--accent,#0F6B66);font-size:14px;min-height:20px;margin:0 0 10px}`;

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

    // Reprise : fonction de la base, appelée avec la clé publique (le jeton du lien et le code font foi).
    async function appelReprendre(pin) {
      const C = g.APP_CONFIG || {};
      let r;
      try {
        r = await fetch(C.supabaseUrl + '/rest/v1/rpc/app_acces_reprendre', { method: 'POST',
          headers: { apikey: C.supabaseKey, Authorization: 'Bearer ' + C.supabaseKey, 'Content-Type': 'application/json' },
          body: JSON.stringify({ p_app: nom, p_jeton: get('lien'), p_pin: pin }) });
      } catch (e) { return { reseau: true }; }
      const d = await r.json().catch(() => ({}));
      return { status: r.ok ? 200 : (r.status || 500), d: r.ok ? d : { erreur: 'serveur' } };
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
    function clavier(titre, sous, erreur, pied, avis) {
      return new Promise(res => {
        let code = '';
        const e = ecran();
        e.innerHTML = `<div class="boite">${avis ? `<p class="ios" role="note">${esc(avis)}</p>` : ''}<h2>${esc(titre)}</h2><p class="s">${esc(sous)}</p>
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

    // Navigateur intégré sur iPhone : conseiller Safari ou Chrome avant de choisir le code.
    function integre() {
      return new Promise(res => {
        const e = ecran();
        e.innerHTML = `<div class="boite"><div class="stop">🧭</div><h2>${esc(T.integreT)}</h2><p class="s">${esc(T.integreS)}</p>
          <ol>${T.integreEtapes.map(x => `<li>${esc(x)}</li>`).join('')}</ol>
          <button type="button" class="btn" data-a="copier">${esc(T.integreCopier)}</button><p class="ok" role="status"></p>
          <button type="button" class="btn l" data-a="ici">${esc(T.integreQuandMeme)}</button></div>`;
        e.querySelector('[data-a="copier"]').onclick = async () => {
          const url = location.origin + location.pathname + location.search + '#t=' + get('lien');
          let ok = false;
          try { await navigator.clipboard.writeText(url); ok = true; } catch (x) {}
          if (!ok) { try { const t = document.createElement('textarea'); t.value = url; document.body.appendChild(t); t.select(); ok = document.execCommand('copy'); t.remove(); } catch (x) {} }
          e.querySelector('.ok').textContent = ok ? T.integreCopie : url;
        };
        e.querySelector('[data-a="ici"]').onclick = () => res();
      });
    }

    // ---------- première ouverture : choisir le code, activer le lien
    const essai = pin => {
      const h = { 'x-acces-jeton': get('lien') }; if (get('appareil')) h['x-acces-appareil'] = get('appareil');
      return appel('activer', h, { pin });
    };
    const garder = d => { set('appareil', d.appareil); set('session', d.session); set('lien_fait', get('lien')); set('lien', null); publier(); fermer(); return true; };
    // Réponses qui terminent l'activation (tout sauf un code à refaire).
    function finir(d) {
      if (d.deja) { set('lien_fait', get('lien')); set('lien', null); return ouvertureNormale(); }
      if (d.erreur === 'lien_utilise' && !get('appareil')) return reprendre();
      set('lien', null);
      if (get('appareil')) return ouvertureNormale();   // ce téléphone a déjà son accès
      if (d.erreur === 'bloque') return stop(T.bloque);
      return stop(d.erreur === 'lien_utilise' ? (IOS ? T.utiliseIos : T.utilise) : d.erreur === 'lien_expire' ? T.expire : coupe());
    }
    async function activer() {
      if (INTEGRE && !get('appareil')) await integre();
      // Sonde sans code (le serveur ne consomme rien) : un lien déjà ouvert ailleurs mène tout de suite au
      // code de reprise, sans faire choisir un nouveau code.
      const r0 = await essai('');
      if (!r0.reseau && r0.status < 500 && r0.d && r0.d.erreur && r0.d.erreur !== 'pin_faible' && r0.d.erreur !== 'serveur') return finir(r0.d);
      if (r0.d && r0.d.deja) return finir(r0.d);
      let erreur = '';
      for (;;) {
        const p1 = await clavier(T.choisir, T.choisirS, erreur, '', IOS ? T.avisIos : '');
        const p2 = await clavier(T.confirmer, T.confirmerS, '');
        if (p1 !== p2) { erreur = T.different; continue; }
        const r = await essai(p1);
        if (r.reseau) { erreur = T.reseau; continue; }
        const d = r.d || {};
        if (d.appareil && d.session) return garder(d);
        if (d.erreur === 'pin_faible') { erreur = T.faible; continue; }
        if (r.status >= 500 || d.erreur === 'serveur') { erreur = T.serveur; continue; }
        return finir(d);
      }
    }

    // ---------- lien déjà ouvert ailleurs : le code fait passer l'accès sur ce navigateur
    async function reprendre() {
      // Sans code : la reprise est-elle possible (pas bloqué, code déjà choisi) ? Rien n'est compté.
      const r0 = await appelReprendre('');
      const d0 = r0.d || {};
      if (!r0.reseau && r0.status < 500 && d0.erreur && d0.erreur !== 'serveur') { set('lien', null); return stop(d0.erreur === 'bloque' ? T.bloque : d0.erreur === 'lien_utilise' ? (IOS ? T.utiliseIos : T.utilise) : coupe()); }
      let erreur = '';
      for (;;) {
        const p = await clavier(T.reprendre, T.reprendreS, erreur, T.oublie, IOS ? T.avisIos : '');
        const r = await appelReprendre(p);
        if (r.reseau) { erreur = T.reseau; continue; }
        const d = r.d || {};
        if (d.appareil && d.session) return garder(d);
        if (d.erreur === 'pin') { erreur = T.faux(d.restants || 1); continue; }
        if (r.status >= 500 || d.erreur === 'serveur') { erreur = T.serveur; continue; }
        set('lien', null);
        if (d.erreur === 'bloque') return stop(T.bloque);
        return stop(d.erreur === 'lien_utilise' ? (IOS ? T.utiliseIos : T.utilise) : coupe());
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

    // Ce navigateur n'a pas de clé : rouvrir le lien personnel permet de reprendre l'accès avec le code.
    const coupe = () => IOS ? T.coupeIos : T.sansCle;

    function ouvertureNormale() {
      if (get('appareil') && get('session')) { fermer(); return Promise.resolve(true); }
      if (get('appareil')) return code();
      return Promise.resolve(stop(coupe()));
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
