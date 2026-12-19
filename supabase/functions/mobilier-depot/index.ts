// Application du responsable dépôt (depot.html) : commandes de mobilier à sortir et à rentrer.
//
// Le responsable ouvre l'application avec son lien personnel, valable une seule fois (acces.ts) :
// à la première ouverture il choisit un code PIN et le téléphone reçoit sa propre clé. Ensuite chaque
// appel porte les en-têtes x-acces-appareil et x-acces-session (session ouverte par le code, 12 h).
// Un nouveau lien créé par le super admin remet tout à zéro.
//   activer → (en-tête x-acces-jeton) { pin } → { appareil, session } ; ouvrir → { pin } → { session }
// Les prix ne sont jamais envoyés à l'application.
// Chaque responsable est rattaché à un dépôt (mobilier_depot.lieu_id) : il ne voit et ne pointe que les
// commandes de ce dépôt, son inventaire porte sur ce dépôt, et seuls ses téléphones sont prévenus
// des nouvelles commandes de ce dépôt.
//
// Le dépôt pointe chaque ligne : à la sortie (quantité réellement sortie, au plus la quantité commandée),
// puis au retour (quantité rentrée, au plus la quantité sortie). La commande passe « Sorti » quand toutes
// ses lignes sont sorties, « Retourné » quand toutes sont rentrées ; dépointer une ligne la fait reculer.
//
// Actions (POST ?action=…) :
//   moi     → nom + commandes « Réservé » et « Sorti » (sans prix) ; une commande rentrée quitte l'appli
//   pointer → { ligne, etape: "sortie" | "retour", ok: boolean, qte } : pointe ou dépointe une ligne ;
//             une sortie inférieure à la quantité commandée prévient le créateur du projet (alerteQuantite)
//   inventaire        → l'inventaire en cours (ou null) + tous les articles avec leur stock théorique au dépôt
//                       (stock total − pièces sorties sur une commande « Sorti ») et la quantité comptée
//   inv_demarrer      → ouvre un inventaire (un seul « En cours » à la fois)
//   inv_compter       → { article, qte } : quantité comptée (qte null = effacer le comptage)
//   inv_terminer      → l'inventaire passe « Terminé » : un admin l'applique ensuite au stock, au bureau
//   inv_supprimer     → supprime l'inventaire « En cours » du dépôt et ses comptages (le stock ne change pas)
//   sortie_infos      → projets en cours + mobilier du dépôt (stock) + pièces déjà prises (pour le disponible)
//   sortie_nouvelle   → { projet, fin, notes, lignes: [{ article, qte }] } : nouvelle sortie saisie au dépôt,
//                       départ aujourd'hui, directement « Sorti » ; le créateur du projet est prévenu
//   article_nouveau   → (multipart) photo + quantite (+ note) : proposition d'article « À valider » par le bureau
//   propositions      → les propositions encore à valider
//   push_cle          → clé publique VAPID (pour abonner le téléphone aux notifications)
//   push_abonner      → { sub } : abonnement Web Push du téléphone ; envoie une notification d'essai
//   push_desabonner   → { endpoint }
//   presence          → { qr, lat?, lng?, precision?, pointe_le?, cle? } : pointage d'entrée ou de sortie avec le
//                       QR code du dépôt (pointage.ts) ; annuler_presence → { id } : scan fait par erreur (10 min)
//   push_nouvelle     → appelée par la base (déclencheur + pg_net, en-tête x-push-secret) à chaque
//                       nouvelle commande : notifie tous les téléphones abonnés
//
// SUPABASE_URL et SUPABASE_SERVICE_ROLE_KEY sont fournis automatiquement.
// Déployer avec verify_jwt = false : l'authentification se fait par acces.ts (lien unique, téléphone, code).

import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import webpush from "npm:web-push@3.6.7";
import { acces, ENTETES_ACCES } from "./acces.ts";
import { pointage } from "./pointage.ts";

const env = (k: string) => (Deno.env.get(k) ?? "").trim();
const URL_BASE = env("SUPABASE_URL");
const sb = createClient(URL_BASE, env("SUPABASE_SERVICE_ROLE_KEY"), {
  auth: { persistSession: false, autoRefreshToken: false },
});

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, " + ENTETES_ACCES,
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...CORS, "Content-Type": "application/json" } });

type Depot = { id: string; nom: string; lieu: string; lieuNom: string };

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ erreur: "methode" }, 405);

  const action = new URL(req.url).searchParams.get("action");
  // appel de la base (nouvelle commande) : authentifié par le secret partagé, pas par un lien
  if (action === "push_nouvelle") {
    try { return await pushNouvelle(req); }
    catch (e) { console.error("push_nouvelle", String((e as Error)?.message ?? e)); return json({ erreur: "serveur" }, 500); }
  }

  // Accès (acces.ts) : lien à usage unique → clé du téléphone + code PIN → session de 12 h.
  try {
    if (action === "activer" || action === "ouvrir") {
      const r = action === "activer" ? await ACCES.activer(req) : await ACCES.ouvrir(req);
      return "refus" in r ? json(r.corps, r.status) : json(r);
    }
  } catch (e) { console.error(action, String((e as Error)?.message ?? e)); return json({ erreur: "serveur" }, 500); }
  const v = await ACCES.verifier(req);
  if ("refus" in v) return json(v.corps, v.status);
  const dep = await responsable(v.id);
  if (!dep) return json({ erreur: "lien" }, 401);

  try {
    if (action === "moi") return json(await moi(dep));
    if (action === "article_nouveau") return json(await articleNouveau(dep, await req.formData()));
    if (action === "propositions") return json(await propositions());
    if (action === "push_cle") return json({ cle: (await vapid()).vapid_public });
    const body = await req.json().catch(() => ({}));
    if (action === "pointer") return json(await pointer(dep, body));
    if (action === "presence") return json(await POINTAGE.pointer(dep.id, body));
    if (action === "annuler_presence") return json(await POINTAGE.annuler(dep.id, body));
    if (action === "inventaire") return json(await inventaire(dep));
    if (action === "sortie_infos") return json(await sortieInfos(dep));
    if (action === "sortie_nouvelle") return json(await sortieNouvelle(dep, body));
    if (action === "inv_demarrer") return json(await invDemarrer(dep));
    if (action === "inv_compter") return json(await invCompter(dep, body));
    if (action === "inv_terminer") return json(await invTerminer(dep));
    if (action === "inv_supprimer") return json(await invSupprimer(dep));
    if (action === "push_abonner") return json(await pushAbonner(dep, body));
    if (action === "push_desabonner") return json(await pushDesabonner(body));
    return json({ erreur: "action" }, 400);
  } catch (e) {
    const msg = String((e as Error)?.message ?? e);
    console.error(action, msg);
    const k = msg.indexOf("MOBILIER_STOCK:");
    if (k >= 0) return json({ erreur: "stock", message: "Stock insuffisant : " + msg.slice(k + 15).trim() + "." }, 409);
    return json({ erreur: "serveur" }, 500);
  }
});

const ACCES = acces(sb, "depot", "mobilier_depot");
const POINTAGE = pointage(sb);

// Le responsable actif dont l'accès vient d'être vérifié.
async function responsable(id: string): Promise<Depot | null> {
  const { data } = await sb.from("mobilier_depot").select("id, nom, actif, lieu_id, mobilier_lieux(nom)").eq("id", id).maybeSingle();
  const l = (data as { mobilier_lieux?: { nom?: string } | null } | null)?.mobilier_lieux;
  return data && data.actif ? { id: data.id, nom: data.nom, lieu: data.lieu_id, lieuNom: l?.nom ?? "" } : null;
}

const photo = (p: string | null) => p ? `${URL_BASE}/storage/v1/object/public/mobilier-photos/${p.split("/").map(encodeURIComponent).join("/")}` : null;
const err = (m: string) => { throw new Error(m); };

// ---------------------------------------------------------------- moi

async function moi(dep: Depot) {
  const { data: cmds, error } = await sb.from("mobilier_commandes")
    .select("id, numero, statut, debut, fin, notes, sortie_le, retour_le, project_id, task_id")
    .eq("lieu_id", dep.lieu)
    .in("statut", ["Réservé", "Sorti"])
    .order("debut");
  if (error) err(error.message);
  const ids = (cmds ?? []).map((c) => c.id);
  const pids = [...new Set((cmds ?? []).map((c) => c.project_id))];
  const tids = [...new Set((cmds ?? []).map((c) => c.task_id).filter(Boolean))];
  const [lig, proj, tach] = await Promise.all([
    ids.length ? sb.from("mobilier_reservations").select("id, commande_id, article_id, quantite, qte_sortie, sortie_ok_le, qte_retour, retour_ok_le, manquant").in("commande_id", ids) : { data: [] },
    pids.length ? sb.from("projects").select("id, code, name, client").in("id", pids) : { data: [] },
    tids.length ? sb.from("tasks").select("id, name").in("id", tids) : { data: [] },
  ]);
  const aids = [...new Set((lig.data ?? []).map((l) => l.article_id))];
  const art = aids.length ? (await sb.from("mobilier_articles").select("id, nom, ref, categorie, emplacement, photo_path").in("id", aids)).data ?? [] : [];
  const A = new Map(art.map((a) => [a.id, a]));
  const P = new Map((proj.data ?? []).map((p) => [p.id, p]));
  const T = new Map((tach.data ?? []).map((t) => [t.id, t]));
  const presence = await POINTAGE.duJour(dep.id);
  return {
    nom: dep.nom,
    depot: dep.lieuNom,
    presence,
    commandes: (cmds ?? []).map((c) => {
      const p = P.get(c.project_id);
      return {
        id: c.id, numero: c.numero, statut: c.statut, debut: c.debut, fin: c.fin, notes: c.notes,
        sortie_le: c.sortie_le, retour_le: c.retour_le,
        projet: p ? { code: p.code, nom: p.name, client: p.client } : null,
        tache: c.task_id && T.get(c.task_id) ? T.get(c.task_id)!.name : null,
        lignes: (lig.data ?? []).filter((l) => l.commande_id === c.id).map((l) => {
          const a = A.get(l.article_id);
          return { id: l.id, quantite: l.quantite, qte_sortie: l.qte_sortie, sortie_ok: !!l.sortie_ok_le, qte_retour: l.qte_retour, retour_ok: !!l.retour_ok_le, manquant: l.manquant,
            nom: a?.nom ?? "Article supprimé", ref: a?.ref ?? null, categorie: a?.categorie ?? null, emplacement: a?.emplacement ?? null, photo: photo(a?.photo_path ?? null) };
        }).sort((x, y) => String(x.categorie ?? "").localeCompare(String(y.categorie ?? ""), "fr") || x.nom.localeCompare(y.nom, "fr")),
      };
    }),
  };
}

// ---------------------------------------------------------------- pointer une ligne

async function pointer(dep: Depot, b: { ligne?: string; etape?: string; ok?: boolean; qte?: number }) {
  if (!b.ligne || (b.etape !== "sortie" && b.etape !== "retour")) return { erreur: "parametres" };
  const { data: l } = await sb.from("mobilier_reservations")
    .select("id, commande_id, article_id, quantite, qte_sortie, sortie_ok_le, qte_retour, retour_ok_le").eq("id", b.ligne).maybeSingle();
  if (!l) return { erreur: "parametres" };
  const { data: c } = await sb.from("mobilier_commandes").select("id, statut").eq("id", l.commande_id).eq("lieu_id", dep.lieu).maybeSingle();   // commandes de son dépôt seulement
  if (!c) return { erreur: "parametres" };
  const ok = b.ok !== false;
  let maj: Record<string, unknown>;
  if (b.etape === "sortie") {
    if (l.retour_ok_le) return { erreur: "etape" };                       // déjà rentrée : dépointer le retour d'abord
    const q = Math.floor(Number(b.qte ?? l.qte_sortie ?? l.quantite));
    if (!(q >= 0) || q > l.quantite) return { erreur: "quantite" };       // jamais plus que commandé
    maj = ok ? { qte_sortie: q, sortie_ok_le: new Date().toISOString(), qte_retour: null, retour_ok_le: null }
             : { qte_sortie: null, sortie_ok_le: null, qte_retour: null, retour_ok_le: null };
  } else {
    if (!l.sortie_ok_le) return { erreur: "etape" };                      // pas encore sortie
    const max = l.qte_sortie ?? l.quantite;
    const q = Math.floor(Number(b.qte ?? l.qte_retour ?? max));
    if (!(q >= 0) || q > max) return { erreur: "quantite" };              // jamais plus que sorti
    maj = ok ? { qte_retour: q, retour_ok_le: new Date().toISOString() } : { qte_retour: null, retour_ok_le: null };
  }
  const { error } = await sb.from("mobilier_reservations").update(maj).eq("id", l.id);
  if (error) err(error.message);

  // État de la commande : toutes rentrées → Retourné ; toutes sorties → Sorti ; sinon Réservé.
  const { data: ls } = await sb.from("mobilier_reservations").select("sortie_ok_le, retour_ok_le").eq("commande_id", c.id);
  const toutes = (k: "sortie_ok_le" | "retour_ok_le") => (ls ?? []).length > 0 && (ls ?? []).every((x) => !!x[k]);
  const statut = toutes("retour_ok_le") ? "Retourné" : toutes("sortie_ok_le") ? "Sorti" : "Réservé";
  if (statut !== c.statut) {
    const m: Record<string, unknown> = { statut };
    if (statut === "Sorti" && c.statut === "Réservé") m.sortie_par = dep.nom;
    if (statut === "Retourné") m.retour_par = dep.nom;
    const { error: e2 } = await sb.from("mobilier_commandes").update(m).eq("id", c.id);
    if (e2) err(e2.message);
  }
  // moins de pièces sorties que commandé : le créateur du projet est prévenu (sans retarder le dépôt)
  if (b.etape === "sortie") {
    const job = alerteQuantite(dep, l as Ligne, ok ? (maj.qte_sortie as number) : null)
      .catch((e) => console.error("alerte", String((e as Error)?.message ?? e)));
    const rt = (globalThis as { EdgeRuntime?: { waitUntil: (p: Promise<unknown>) => void } }).EdgeRuntime;
    if (rt) rt.waitUntil(job); else await job;
  }
  return { ok: true, statut };
}

// ---------------------------------------------------------------- moins de pièces sorties que commandé
// Prévient la personne qui a créé le projet (à défaut, celle qui a passé la commande) : alerte dans
// l'application (mobilier_notifs) + notification sur ses appareils abonnés (mobilier_bureau_push).
// Une ligne repointée remplace son alerte ; sortie complète ou dépointée → l'alerte disparaît.

type Ligne = { id: string; commande_id: string; article_id: string; quantite: number; qte_sortie: number | null; sortie_ok_le: string | null };

async function alerteQuantite(dep: Depot, l: Ligne, q: number | null) {
  const avant = l.sortie_ok_le ? (l.qte_sortie ?? l.quantite) : null;
  const reduit = q != null && q < l.quantite;
  if (!reduit) { await sb.from("mobilier_notifs").delete().eq("reservation_id", l.id); return; }
  if (avant === q) return;                                                // rien de nouveau
  const { data: c } = await sb.from("mobilier_commandes").select("id, numero, project_id, created_by").eq("id", l.commande_id).maybeSingle();
  if (!c) return;
  const [{ data: p }, { data: a }] = await Promise.all([
    c.project_id ? sb.from("projects").select("name, created_by").eq("id", c.project_id).maybeSingle() : Promise.resolve({ data: null }),
    sb.from("mobilier_articles").select("nom").eq("id", l.article_id).maybeSingle(),
  ]);
  const pour = (p as { created_by?: string | null } | null)?.created_by || c.created_by;
  if (!pour) return;
  const num = `C-${String(c.numero).padStart(4, "0")}`;
  const titre = `${num} : moins de pièces sorties`;
  const texte = `${a?.nom ?? "Article"} : ${q} sortie${q! > 1 ? "s" : ""} sur ${l.quantite} commandée${l.quantite > 1 ? "s" : ""}`
    + ` · ${(p as { name?: string } | null)?.name ?? "sans projet"} (dépôt : ${dep.nom})`;
  await sb.from("mobilier_notifs").delete().eq("reservation_id", l.id);
  const { error } = await sb.from("mobilier_notifs").insert({ person_id: pour, commande_id: c.id, reservation_id: l.id, titre, texte });
  if (error) err(error.message);
  const { data: subs } = await sb.from("mobilier_bureau_push").select("id, endpoint, p256dh, auth").eq("person_id", pour);
  if (subs?.length) await envoyer(subs as Abonnement[], { titre, texte, url: `index.html#mc=${c.id}`, tag: "red-" + l.id }, "mobilier_bureau_push");
}

// ---------------------------------------------------------------- inventaire du stock physique

// Un inventaire porte sur le dépôt du responsable (un seul « En cours » par dépôt)
async function invEnCours(lieu: string) {
  const { data } = await sb.from("mobilier_inventaires").select("id, numero, statut, ouvert_par, created_at").eq("statut", "En cours").eq("lieu_id", lieu).maybeSingle();
  return data;
}

// Pièces de ce dépôt actuellement sorties, par article (commandes « Sorti »)
async function enSortie(lieu: string): Promise<Map<string, number>> {
  const { data } = await sb.from("mobilier_reservations").select("article_id, quantite, qte_sortie").eq("statut", "Sorti").eq("lieu_id", lieu);
  const m = new Map<string, number>();
  for (const r of data ?? []) m.set(r.article_id, (m.get(r.article_id) ?? 0) + (r.qte_sortie ?? r.quantite));
  return m;
}

// Stock de chaque article dans ce dépôt
async function stockLieu(lieu: string, article?: string): Promise<Map<string, number>> {
  let q = sb.from("mobilier_stock").select("article_id, quantite").eq("lieu_id", lieu);
  if (article) q = q.eq("article_id", article);
  const { data, error } = await q;
  if (error) err(error.message);
  return new Map((data ?? []).map((s) => [s.article_id, s.quantite]));
}

async function inventaire(dep: Depot) {
  const inv = await invEnCours(dep.lieu);
  const [{ data: arts, error }, sortis, lignes, { data: fams }, stock] = await Promise.all([
    sb.from("mobilier_articles").select("id, nom, ref, categorie, emplacement, photo_path").is("archived_at", null),
    enSortie(dep.lieu),
    inv ? sb.from("mobilier_inventaire_lignes").select("article_id, qte_comptee, compte_par, compte_le").eq("inventaire_id", inv.id) : Promise.resolve({ data: [] }),
    sb.from("mobilier_familles").select("nom, ordre").order("ordre"),
    stockLieu(dep.lieu),
  ]);
  if (error) err(error.message);
  const C = new Map(((lignes as { data: { article_id: string; qte_comptee: number; compte_par: string | null; compte_le: string }[] | null }).data ?? []).map((l) => [l.article_id, l]));
  return {
    inventaire: inv,
    depot: dep.lieuNom,
    familles: (fams ?? []).map((f: { nom: string }) => f.nom), // ordre d'affichage choisi au bureau
    articles: (arts ?? []).map((a) => {
      const s = sortis.get(a.id) ?? 0, c = C.get(a.id);
      return { id: a.id, nom: a.nom, ref: a.ref, categorie: a.categorie, emplacement: a.emplacement, photo: photo(a.photo_path),
        theorique: Math.max((stock.get(a.id) ?? 0) - s, 0), sorti: s, compte: c ? c.qte_comptee : null, compte_par: c?.compte_par ?? null };
    }).sort((x, y) => String(x.categorie ?? "").localeCompare(String(y.categorie ?? ""), "fr") || x.nom.localeCompare(y.nom, "fr")),
  };
}

async function invDemarrer(dep: Depot) {
  if (await invEnCours(dep.lieu)) return { ok: true };
  const { error } = await sb.from("mobilier_inventaires").insert({ ouvert_par: dep.nom, lieu_id: dep.lieu });
  if (error && !/duplicate|unique/i.test(error.message)) err(error.message);
  return { ok: true };
}

async function invCompter(dep: Depot, b: { article?: string; qte?: number | null }) {
  const inv = await invEnCours(dep.lieu);
  if (!inv) return { erreur: "inventaire" };
  if (!b.article) return { erreur: "parametres" };
  if (b.qte == null) {
    const { error } = await sb.from("mobilier_inventaire_lignes").delete().eq("inventaire_id", inv.id).eq("article_id", b.article);
    if (error) err(error.message);
    return { ok: true };
  }
  const q = Math.floor(Number(b.qte));
  if (!(q >= 0) || q > 100000) return { erreur: "quantite" };
  const { data: a } = await sb.from("mobilier_articles").select("id").eq("id", b.article).maybeSingle();
  if (!a) return { erreur: "parametres" };
  const [sortis, stock] = await Promise.all([enSortie(dep.lieu), stockLieu(dep.lieu, a.id)]);
  const s = sortis.get(a.id) ?? 0;
  const { error } = await sb.from("mobilier_inventaire_lignes").upsert({
    inventaire_id: inv.id, article_id: a.id, qte_theorique: Math.max((stock.get(a.id) ?? 0) - s, 0), qte_comptee: q,
    compte_le: new Date().toISOString(), compte_par: dep.nom,
  }, { onConflict: "inventaire_id,article_id" });
  if (error) err(error.message);
  return { ok: true };
}

async function invTerminer(dep: Depot) {
  const inv = await invEnCours(dep.lieu);
  if (!inv) return { erreur: "inventaire" };
  const { error } = await sb.from("mobilier_inventaires").update({ statut: "Terminé", termine_le: new Date().toISOString() }).eq("id", inv.id);
  if (error) err(error.message);
  return { ok: true };
}

// Abandon de l'inventaire en cours : ses comptages partent avec lui (cascade), le stock ne change pas
async function invSupprimer(dep: Depot) {
  const inv = await invEnCours(dep.lieu);
  if (!inv) return { erreur: "inventaire" };
  const { error } = await sb.from("mobilier_inventaires").delete().eq("id", inv.id).eq("statut", "En cours");
  if (error) err(error.message);
  return { ok: true };
}

// ---------------------------------------------------------------- nouvelle sortie saisie au dépôt
// Le responsable choisit un projet, la date de retour et le mobilier qui part maintenant de son dépôt.
// La commande est créée (départ aujourd'hui), puis passée « Sorti » : elle va directement dans « À rentrer ».
// Le contrôle de stock de la base s'applique (pas plus que le disponible au dépôt sur la période).

const aujourdhui = () => new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Casablanca" }).format(new Date());

async function sortieInfos(dep: Depot) {
  const auj = aujourdhui();
  const [{ data: projs, error: e1 }, { data: arts, error: e2 }, { data: stk, error: e3 }, { data: res, error: e4 }, { data: fams }] = await Promise.all([
    sb.from("projects").select("id, code, name, client, start_date, end_date, status").is("archived_at", null),
    sb.from("mobilier_articles").select("id, nom, ref, categorie, emplacement, photo_path").is("archived_at", null),
    sb.from("mobilier_stock").select("article_id, quantite, hors_service").eq("lieu_id", dep.lieu),
    sb.from("mobilier_reservations").select("article_id, quantite, qte_sortie, debut, fin").eq("lieu_id", dep.lieu).neq("statut", "Retourné").gte("fin", auj),
    sb.from("mobilier_familles").select("nom, ordre").order("ordre"),
  ]);
  const e = e1 || e2 || e3 || e4; if (e) err(e.message);
  const S = new Map((stk ?? []).map((s) => [s.article_id, Math.max(s.quantite - (s.hors_service ?? 0), 0)]));
  return {
    aujourdhui: auj,
    depot: dep.lieuNom,
    familles: (fams ?? []).map((f: { nom: string }) => f.nom),
    projets: (projs ?? []).filter((p) => p.status !== "Projets Annulés")
      .map((p) => ({ id: p.id, code: p.code, nom: p.name, client: p.client, debut: p.start_date, fin: p.end_date }))
      .sort((a, b) => String(b.code).localeCompare(String(a.code), "fr", { numeric: true })),
    articles: (arts ?? []).filter((a) => (S.get(a.id) ?? 0) > 0).map((a) => ({
      id: a.id, nom: a.nom, ref: a.ref, categorie: a.categorie, emplacement: a.emplacement, photo: photo(a.photo_path), stock: S.get(a.id) ?? 0,
    })).sort((x, y) => String(x.categorie ?? "").localeCompare(String(y.categorie ?? ""), "fr") || x.nom.localeCompare(y.nom, "fr")),
    // pièces déjà prises sur ce dépôt (commandes non rentrées) : l'appli calcule le disponible sur la période
    prises: (res ?? []).map((r) => ({ article: r.article_id, q: r.qte_sortie ?? r.quantite, debut: r.debut, fin: r.fin })),
  };
}

async function sortieNouvelle(dep: Depot, b: { projet?: string; fin?: string; notes?: string; lignes?: { article?: string; qte?: number }[] }) {
  const auj = aujourdhui();
  if (!b.projet || typeof b.projet !== "string") return { erreur: "projet" };
  if (!b.fin || !/^\d{4}-\d{2}-\d{2}$/.test(b.fin) || b.fin < auj) return { erreur: "date" };
  const maxFin = new Date(auj + "T12:00:00Z"); maxFin.setUTCFullYear(maxFin.getUTCFullYear() + 1);
  if (b.fin > maxFin.toISOString().slice(0, 10)) return { erreur: "date" };
  const L = new Map<string, number>();
  for (const l of Array.isArray(b.lignes) ? b.lignes : []) {
    const q = Math.floor(Number(l?.qte));
    if (!l?.article || typeof l.article !== "string" || !(q >= 1) || q > 100000) return { erreur: "quantite" };
    L.set(l.article, (L.get(l.article) ?? 0) + q);
  }
  if (!L.size || L.size > 200) return { erreur: "quantite" };
  const { data: p } = await sb.from("projects").select("id, name, created_by").eq("id", b.projet).is("archived_at", null).maybeSingle();
  if (!p) return { erreur: "projet" };
  const { data: arts } = await sb.from("mobilier_articles").select("id").in("id", [...L.keys()]).is("archived_at", null);
  if ((arts ?? []).length !== L.size) return { erreur: "quantite" };
  const notes = String(b.notes ?? "").trim().slice(0, 500) || null;

  const { data: c, error } = await sb.from("mobilier_commandes")
    .insert({ project_id: p.id, debut: auj, fin: b.fin, notes, lieu_id: dep.lieu }).select("id, numero").single();
  if (error) err(error.message);
  const { error: e2 } = await sb.from("mobilier_reservations").insert(
    [...L].map(([article_id, quantite]) => ({ commande_id: c.id, article_id, project_id: p.id, quantite, debut: auj, fin: b.fin })));
  if (e2) { await sb.from("mobilier_commandes").delete().eq("id", c.id); err(e2.message); }
  // tout part maintenant : la commande passe « Sorti » (la base pointe chaque ligne sortie)
  const { error: e3 } = await sb.from("mobilier_commandes").update({ statut: "Sorti", sortie_par: dep.nom }).eq("id", c.id);
  if (e3) err(e3.message);

  // le créateur du projet est prévenu (sans retarder le dépôt)
  const pcs = [...L.values()].reduce((s, q) => s + q, 0);
  const job = (async () => {
    const pour = (p as { created_by?: string | null }).created_by;
    if (!pour) return;
    const num = `C-${String(c.numero).padStart(4, "0")}`;
    const titre = `${num} : sortie saisie au dépôt`;
    const texte = `${pcs} pièce${pcs > 1 ? "s" : ""} sortie${pcs > 1 ? "s" : ""} pour ${p.name} · retour ${jourFr(b.fin!)} (dépôt : ${dep.nom})`;
    const { error: e4 } = await sb.from("mobilier_notifs").insert({ person_id: pour, commande_id: c.id, titre, texte });
    if (e4) err(e4.message);
    const { data: subs } = await sb.from("mobilier_bureau_push").select("id, endpoint, p256dh, auth").eq("person_id", pour);
    if (subs?.length) await envoyer(subs as Abonnement[], { titre, texte, url: `index.html#mc=${c.id}`, tag: "sortie-" + c.id }, "mobilier_bureau_push");
  })().catch((e) => console.error("sortie notif", String((e as Error)?.message ?? e)));
  const rt = (globalThis as { EdgeRuntime?: { waitUntil: (p: Promise<unknown>) => void } }).EdgeRuntime;
  if (rt) rt.waitUntil(job); else await job;
  return { ok: true, id: c.id, numero: c.numero };
}

// ---------------------------------------------------------------- nouvel article proposé par le dépôt

const PHOTO_MAX = 10 * 1024 * 1024;

async function articleNouveau(dep: Depot, f: FormData) {
  const photoF = f.get("photo");
  const q = Math.floor(Number(f.get("quantite")));
  const note = String(f.get("note") ?? "").trim().slice(0, 300) || null;
  if (!(photoF instanceof File) || !photoF.size) return { erreur: "photo" };
  if (!/^image\/(jpeg|png|webp)$/.test(photoF.type) || photoF.size > PHOTO_MAX) return { erreur: "photo" };
  if (!(q >= 1) || q > 100000) return { erreur: "quantite" };
  const ext = photoF.type === "image/png" ? "png" : photoF.type === "image/webp" ? "webp" : "jpg";
  const path = `propositions/${crypto.randomUUID()}.${ext}`;
  const up = await sb.storage.from("mobilier-photos").upload(path, photoF, { contentType: photoF.type, upsert: false });
  if (up.error) err(up.error.message);
  const { error } = await sb.from("mobilier_propositions").insert({ photo_path: path, quantite: q, note, propose_par: dep.nom, lieu_id: dep.lieu });
  if (error) { await sb.storage.from("mobilier-photos").remove([path]); err(error.message); }
  return { ok: true };
}

async function propositions() {
  const { data, error } = await sb.from("mobilier_propositions").select("id, photo_path, quantite, note, propose_par, created_at")
    .eq("statut", "À valider").order("created_at", { ascending: false });
  if (error) err(error.message);
  return { propositions: (data ?? []).map((p) => ({ id: p.id, photo: photo(p.photo_path), quantite: p.quantite, note: p.note, propose_par: p.propose_par, created_at: p.created_at })) };
}

// ---------------------------------------------------------------- notifications (Web Push)

type Cfg = { vapid_public: string; vapid_private: string; secret: string };
let CFG: Cfg | null = null;
async function vapid(): Promise<Cfg> {
  if (CFG) return CFG;
  const { data, error } = await sb.from("mobilier_push_config").select("vapid_public, vapid_private, secret").eq("id", 1).single();
  if (error || !data) err(error?.message ?? "config");
  let cfg = data as Cfg;
  if (!cfg.vapid_public || !cfg.vapid_private) {
    // première utilisation : création des clés (une seule fois ; la clé privée ne sort jamais du serveur)
    const k = webpush.generateVAPIDKeys();
    await sb.from("mobilier_push_config").update({ vapid_public: k.publicKey, vapid_private: k.privateKey }).eq("id", 1).is("vapid_public", null);
    const { data: d2 } = await sb.from("mobilier_push_config").select("vapid_public, vapid_private, secret").eq("id", 1).single();
    cfg = d2 as Cfg;
  }
  CFG = cfg;
  return cfg;
}

type Abonnement = { id: string; endpoint: string; p256dh: string; auth: string };
async function envoyer(subs: Abonnement[], message: Record<string, unknown>, table = "mobilier_depot_push") {
  const v = await vapid();
  webpush.setVapidDetails("https://status.clicevent.ma", v.vapid_public, v.vapid_private);
  const payload = JSON.stringify(message);
  let ok = 0;
  for (const s of subs) {
    try {
      await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, payload, { TTL: 24 * 3600, urgency: "high" });
      ok++;
    } catch (e) {
      const st = (e as { statusCode?: number }).statusCode;
      if (st === 404 || st === 410) await sb.from(table).delete().eq("id", s.id);   // abonnement expiré
      else console.error("push", st, String((e as { body?: string }).body ?? e));
    }
  }
  return ok;
}

async function pushAbonner(dep: Depot, b: { sub?: { endpoint?: string; keys?: { p256dh?: string; auth?: string } } }) {
  const s = b.sub;
  if (!s?.endpoint || !/^https:\/\//.test(s.endpoint) || !s.keys?.p256dh || !s.keys?.auth) return { erreur: "parametres" };
  const { data, error } = await sb.from("mobilier_depot_push").upsert(
    { depot_id: dep.id, endpoint: s.endpoint, p256dh: s.keys.p256dh, auth: s.keys.auth }, { onConflict: "endpoint" }).select("id, endpoint, p256dh, auth").single();
  if (error) err(error.message);
  const n = await envoyer([data as Abonnement], { titre: "Notifications activées", texte: "Tu seras prévenu à chaque nouvelle commande de mobilier.", url: "depot.html", tag: "essai" });
  return { ok: true, essai: n === 1 };
}

async function pushDesabonner(b: { endpoint?: string }) {
  if (b.endpoint) await sb.from("mobilier_depot_push").delete().eq("endpoint", b.endpoint);
  return { ok: true };
}

const jourFr = (s: string) => new Date(s + "T12:00:00Z").toLocaleDateString("fr-FR", { weekday: "short", day: "numeric", month: "short", timeZone: "UTC" });

async function pushNouvelle(req: Request) {
  const v = await vapid();
  if (req.headers.get("x-push-secret") !== v.secret) return json({ erreur: "secret" }, 401);
  const { commande } = await req.json().catch(() => ({}));
  const { data: c } = await sb.from("mobilier_commandes").select("id, numero, debut, fin, project_id, lieu_id, created_by").eq("id", commande).maybeSingle();
  if (!c) return json({ ok: false });
  if (!c.created_by) return json({ ok: true, envoyes: 0 });   // sortie saisie au dépôt : le dépôt la connaît déjà
  // seuls les responsables du dépôt de la commande sont prévenus
  const { data: deps } = await sb.from("mobilier_depot").select("id").eq("lieu_id", c.lieu_id);
  const depIds = (deps ?? []).map((d) => d.id);
  if (!depIds.length) return json({ ok: true, envoyes: 0 });
  const [{ data: p }, { data: ls }, { data: subs }] = await Promise.all([
    sb.from("projects").select("name, code").eq("id", c.project_id).maybeSingle(),
    sb.from("mobilier_reservations").select("quantite").eq("commande_id", c.id),
    sb.from("mobilier_depot_push").select("id, endpoint, p256dh, auth").in("depot_id", depIds),
  ]);
  const pcs = (ls ?? []).reduce((s, l) => s + l.quantite, 0);
  const n = await envoyer((subs ?? []) as Abonnement[], {
    titre: `Nouvelle commande C-${String(c.numero).padStart(4, "0")}`,
    texte: `${p?.name ?? "Projet"} · sortie ${jourFr(c.debut)}${pcs ? ` · ${pcs} pièce${pcs > 1 ? "s" : ""}` : ""}`,
    url: "depot.html", tag: c.id,
  });
  return json({ ok: true, envoyes: n });
}
