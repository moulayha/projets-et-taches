// Application du responsable dépôt (depot.html) : commandes de mobilier à sortir et à rentrer.
//
// Le responsable ouvre l'application avec son lien personnel ; le jeton du lien est envoyé dans
// l'en-tête « x-depot-jeton ». Seule son empreinte SHA-256 est en base (mobilier_depot.app_token_hash) ;
// un nouveau lien créé par le super admin désactive l'ancien.
// Les prix ne sont jamais envoyés à l'application.
//
// Le dépôt pointe chaque ligne : à la sortie (quantité réellement sortie, au plus la quantité commandée),
// puis au retour (quantité rentrée, au plus la quantité sortie). La commande passe « Sorti » quand toutes
// ses lignes sont sorties, « Retourné » quand toutes sont rentrées ; dépointer une ligne la fait reculer.
//
// Actions (POST ?action=…) :
//   moi     → nom + commandes « Réservé », « Sorti » et « Retourné » depuis 14 jours (sans prix)
//   pointer → { ligne, etape: "sortie" | "retour", ok: boolean, qte } : pointe ou dépointe une ligne
//   inventaire        → l'inventaire en cours (ou null) + tous les articles avec leur stock théorique au dépôt
//                       (stock total − pièces sorties sur une commande « Sorti ») et la quantité comptée
//   inv_demarrer      → ouvre un inventaire (un seul « En cours » à la fois)
//   inv_compter       → { article, qte } : quantité comptée (qte null = effacer le comptage)
//   inv_terminer      → l'inventaire passe « Terminé » : un admin l'applique ensuite au stock, au bureau
//   article_nouveau   → (multipart) photo + quantite (+ note) : proposition d'article « À valider » par le bureau
//   propositions      → les propositions encore à valider
//
// SUPABASE_URL et SUPABASE_SERVICE_ROLE_KEY sont fournis automatiquement.
// Déployer avec verify_jwt = false : l'authentification se fait par le jeton du lien.

import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const env = (k: string) => (Deno.env.get(k) ?? "").trim();
const URL_BASE = env("SUPABASE_URL");
const sb = createClient(URL_BASE, env("SUPABASE_SERVICE_ROLE_KEY"), {
  auth: { persistSession: false, autoRefreshToken: false },
});

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-depot-jeton",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...CORS, "Content-Type": "application/json" } });

type Depot = { id: string; nom: string };

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ erreur: "methode" }, 405);

  const dep = await responsable(req.headers.get("x-depot-jeton"));
  if (!dep) return json({ erreur: "lien" }, 401);

  const action = new URL(req.url).searchParams.get("action");
  try {
    if (action === "moi") return json(await moi(dep));
    if (action === "article_nouveau") return json(await articleNouveau(dep, await req.formData()));
    if (action === "propositions") return json(await propositions());
    const body = await req.json().catch(() => ({}));
    if (action === "pointer") return json(await pointer(dep, body));
    if (action === "inventaire") return json(await inventaire());
    if (action === "inv_demarrer") return json(await invDemarrer(dep));
    if (action === "inv_compter") return json(await invCompter(dep, body));
    if (action === "inv_terminer") return json(await invTerminer());
    return json({ erreur: "action" }, 400);
  } catch (e) {
    const msg = String((e as Error)?.message ?? e);
    console.error(action, msg);
    const k = msg.indexOf("MOBILIER_STOCK:");
    if (k >= 0) return json({ erreur: "stock", message: "Stock insuffisant : " + msg.slice(k + 15).trim() + "." }, 409);
    return json({ erreur: "serveur" }, 500);
  }
});

const hex = (b: Uint8Array) => Array.from(b, (x) => x.toString(16).padStart(2, "0")).join("");
const sha256 = async (s: string) => hex(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s))));

async function responsable(jeton: string | null): Promise<Depot | null> {
  if (!jeton || !/^[0-9a-f]{64}$/.test(jeton)) return null;
  const { data } = await sb.from("mobilier_depot").select("id, nom, actif").eq("app_token_hash", await sha256(jeton)).maybeSingle();
  return data && data.actif ? { id: data.id, nom: data.nom } : null;
}

const photo = (p: string | null) => p ? `${URL_BASE}/storage/v1/object/public/mobilier-photos/${p.split("/").map(encodeURIComponent).join("/")}` : null;
const err = (m: string) => { throw new Error(m); };

// ---------------------------------------------------------------- moi

async function moi(dep: Depot) {
  const depuis = new Date(Date.now() - 14 * 864e5).toISOString();
  const { data: cmds, error } = await sb.from("mobilier_commandes")
    .select("id, numero, statut, debut, fin, notes, sortie_le, retour_le, project_id, task_id")
    .or(`statut.in.("Réservé","Sorti"),retour_le.gte.${depuis}`)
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
  return {
    nom: dep.nom,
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
    .select("id, commande_id, quantite, qte_sortie, sortie_ok_le, qte_retour, retour_ok_le").eq("id", b.ligne).maybeSingle();
  if (!l) return { erreur: "parametres" };
  const { data: c } = await sb.from("mobilier_commandes").select("id, statut").eq("id", l.commande_id).maybeSingle();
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
  return { ok: true, statut };
}

// ---------------------------------------------------------------- inventaire du stock physique

async function invEnCours() {
  const { data } = await sb.from("mobilier_inventaires").select("id, numero, statut, ouvert_par, created_at").eq("statut", "En cours").maybeSingle();
  return data;
}

// Pièces actuellement sorties, par article (commandes « Sorti »)
async function enSortie(): Promise<Map<string, number>> {
  const { data } = await sb.from("mobilier_reservations").select("article_id, quantite, qte_sortie").eq("statut", "Sorti");
  const m = new Map<string, number>();
  for (const r of data ?? []) m.set(r.article_id, (m.get(r.article_id) ?? 0) + (r.qte_sortie ?? r.quantite));
  return m;
}

async function inventaire() {
  const inv = await invEnCours();
  const [{ data: arts, error }, sortis, lignes] = await Promise.all([
    sb.from("mobilier_articles").select("id, nom, ref, categorie, emplacement, photo_path, quantite").is("archived_at", null),
    enSortie(),
    inv ? sb.from("mobilier_inventaire_lignes").select("article_id, qte_comptee, compte_par, compte_le").eq("inventaire_id", inv.id) : Promise.resolve({ data: [] }),
  ]);
  if (error) err(error.message);
  const C = new Map(((lignes as { data: { article_id: string; qte_comptee: number; compte_par: string | null; compte_le: string }[] | null }).data ?? []).map((l) => [l.article_id, l]));
  return {
    inventaire: inv,
    articles: (arts ?? []).map((a) => {
      const s = sortis.get(a.id) ?? 0, c = C.get(a.id);
      return { id: a.id, nom: a.nom, ref: a.ref, categorie: a.categorie, emplacement: a.emplacement, photo: photo(a.photo_path),
        theorique: Math.max(a.quantite - s, 0), sorti: s, compte: c ? c.qte_comptee : null, compte_par: c?.compte_par ?? null };
    }).sort((x, y) => String(x.categorie ?? "").localeCompare(String(y.categorie ?? ""), "fr") || x.nom.localeCompare(y.nom, "fr")),
  };
}

async function invDemarrer(dep: Depot) {
  if (await invEnCours()) return { ok: true };
  const { error } = await sb.from("mobilier_inventaires").insert({ ouvert_par: dep.nom });
  if (error && !/duplicate|unique/i.test(error.message)) err(error.message);
  return { ok: true };
}

async function invCompter(dep: Depot, b: { article?: string; qte?: number | null }) {
  const inv = await invEnCours();
  if (!inv) return { erreur: "inventaire" };
  if (!b.article) return { erreur: "parametres" };
  if (b.qte == null) {
    const { error } = await sb.from("mobilier_inventaire_lignes").delete().eq("inventaire_id", inv.id).eq("article_id", b.article);
    if (error) err(error.message);
    return { ok: true };
  }
  const q = Math.floor(Number(b.qte));
  if (!(q >= 0) || q > 100000) return { erreur: "quantite" };
  const { data: a } = await sb.from("mobilier_articles").select("id, quantite").eq("id", b.article).maybeSingle();
  if (!a) return { erreur: "parametres" };
  const s = (await enSortie()).get(a.id) ?? 0;
  const { error } = await sb.from("mobilier_inventaire_lignes").upsert({
    inventaire_id: inv.id, article_id: a.id, qte_theorique: Math.max(a.quantite - s, 0), qte_comptee: q,
    compte_le: new Date().toISOString(), compte_par: dep.nom,
  }, { onConflict: "inventaire_id,article_id" });
  if (error) err(error.message);
  return { ok: true };
}

async function invTerminer() {
  const inv = await invEnCours();
  if (!inv) return { erreur: "inventaire" };
  const { error } = await sb.from("mobilier_inventaires").update({ statut: "Terminé", termine_le: new Date().toISOString() }).eq("id", inv.id);
  if (error) err(error.message);
  return { ok: true };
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
  const { error } = await sb.from("mobilier_propositions").insert({ photo_path: path, quantite: q, note, propose_par: dep.nom });
  if (error) { await sb.storage.from("mobilier-photos").remove([path]); err(error.message); }
  return { ok: true };
}

async function propositions() {
  const { data, error } = await sb.from("mobilier_propositions").select("id, photo_path, quantite, note, propose_par, created_at")
    .eq("statut", "À valider").order("created_at", { ascending: false });
  if (error) err(error.message);
  return { propositions: (data ?? []).map((p) => ({ id: p.id, photo: photo(p.photo_path), quantite: p.quantite, note: p.note, propose_par: p.propose_par, created_at: p.created_at })) };
}
