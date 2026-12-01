// Application du responsable dépôt (depot.html) : commandes de mobilier à sortir et à rentrer.
//
// Le responsable ouvre l'application avec son lien personnel ; le jeton du lien est envoyé dans
// l'en-tête « x-depot-jeton ». Seule son empreinte SHA-256 est en base (mobilier_depot.app_token_hash) ;
// un nouveau lien créé par le super admin désactive l'ancien.
// Les prix ne sont jamais envoyés à l'application.
//
// Actions (POST ?action=…) :
//   moi      → nom + commandes « Réservé », « Sorti » et « Retourné » depuis 14 jours (sans prix)
//   statut   → { id, statut } : Réservé → Sorti → Retourné (ou retour arrière d'une étape)
//   quantite → { ligne, quantite } : corrige la quantité d'une ligne (commande Réservé ou Sorti)
//   retour   → { ligne, qte_retour } : quantité réellement rentrée (commande Sorti ou Retourné)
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
const ETATS = ["Réservé", "Sorti", "Retourné"];

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ erreur: "methode" }, 405);

  const dep = await responsable(req.headers.get("x-depot-jeton"));
  if (!dep) return json({ erreur: "lien" }, 401);

  const action = new URL(req.url).searchParams.get("action");
  try {
    if (action === "moi") return json(await moi(dep));
    const body = await req.json().catch(() => ({}));
    if (action === "statut") return json(await changerStatut(dep, body));
    if (action === "quantite") return json(await changerQuantite(body));
    if (action === "retour") return json(await changerRetour(body));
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
    .select("id, numero, statut, debut, fin, notes, sortie_le, sortie_par, retour_le, retour_par, project_id, task_id")
    .or(`statut.in.("Réservé","Sorti"),retour_le.gte.${depuis}`)
    .order("debut");
  if (error) err(error.message);
  const ids = (cmds ?? []).map((c) => c.id);
  const pids = [...new Set((cmds ?? []).map((c) => c.project_id))];
  const tids = [...new Set((cmds ?? []).map((c) => c.task_id).filter(Boolean))];
  const [lig, proj, tach] = await Promise.all([
    ids.length ? sb.from("mobilier_reservations").select("id, commande_id, article_id, quantite, qte_retour, manquant").in("commande_id", ids) : { data: [] },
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
          return { id: l.id, quantite: l.quantite, qte_retour: l.qte_retour, manquant: l.manquant,
            nom: a?.nom ?? "Article supprimé", ref: a?.ref ?? null, categorie: a?.categorie ?? null, emplacement: a?.emplacement ?? null, photo: photo(a?.photo_path ?? null) };
        }).sort((x, y) => String(x.categorie ?? "").localeCompare(String(y.categorie ?? ""), "fr") || x.nom.localeCompare(y.nom, "fr")),
      };
    }),
  };
}

// ---------------------------------------------------------------- écritures

async function commande(id: string) {
  const { data } = await sb.from("mobilier_commandes").select("id, statut").eq("id", id).maybeSingle();
  return data;
}

async function changerStatut(dep: Depot, b: { id?: string; statut?: string }) {
  const c = b.id ? await commande(b.id) : null;
  if (!c || !ETATS.includes(String(b.statut))) return { erreur: "parametres" };
  const de = ETATS.indexOf(c.statut), vers = ETATS.indexOf(String(b.statut));
  if (Math.abs(vers - de) !== 1) return { erreur: "etape" };
  const maj: Record<string, unknown> = { statut: b.statut };
  if (b.statut === "Sorti" && c.statut === "Réservé") maj.sortie_par = dep.nom;
  if (b.statut === "Retourné") {
    maj.retour_par = dep.nom;
    // une ligne sans quantité rentrée saisie : tout est rentré
    const { data: ls } = await sb.from("mobilier_reservations").select("id, quantite").eq("commande_id", c.id).is("qte_retour", null);
    for (const l of ls ?? []) {
      const { error } = await sb.from("mobilier_reservations").update({ qte_retour: l.quantite }).eq("id", l.id);
      if (error) err(error.message);
    }
  }
  const { error } = await sb.from("mobilier_commandes").update(maj).eq("id", c.id);
  if (error) err(error.message);
  return { ok: true };
}

async function ligne(id: string) {
  const { data } = await sb.from("mobilier_reservations").select("id, commande_id, quantite, qte_retour").eq("id", id).maybeSingle();
  if (!data) return null;
  const c = await commande(data.commande_id);
  return c ? { ...data, statut: c.statut } : null;
}

async function changerQuantite(b: { ligne?: string; quantite?: number }) {
  const l = b.ligne ? await ligne(b.ligne) : null;
  const q = Math.floor(Number(b.quantite));
  if (!l || !(q >= 1)) return { erreur: "parametres" };
  if (l.statut === "Retourné") return { erreur: "etape" };
  const maj: Record<string, unknown> = { quantite: q };
  if (l.qte_retour != null && l.qte_retour > q) maj.qte_retour = q;
  const { error } = await sb.from("mobilier_reservations").update(maj).eq("id", l.id);
  if (error) err(error.message);
  return { ok: true };
}

async function changerRetour(b: { ligne?: string; qte_retour?: number }) {
  const l = b.ligne ? await ligne(b.ligne) : null;
  const q = Math.floor(Number(b.qte_retour));
  if (!l || !(q >= 0) || q > l.quantite) return { erreur: "parametres" };
  if (l.statut === "Réservé") return { erreur: "etape" };
  const { error } = await sb.from("mobilier_reservations").update({ qte_retour: q }).eq("id", l.id);
  if (error) err(error.message);
  return { ok: true };
}
