// Pointage (entrée / sortie) des responsables de dépôt, avec le QR code collé à l'entrée du dépôt.
// Même règles que le pointage de لاكيس (caisse-app, section « Pointage dans les dépôts ») : QR signé
// (HMAC-SHA256, clé de caisse_pointage_config), distance au dépôt, entrée ou sortie choisie par le serveur,
// pointage douteux « à valider ». Si les règles changent dans caisse-app, les changer ici aussi.
//
// La personne est reliée ou non à un intervenant de لاكيس (mobilier_depot.ouvrier_id) : reliée, ses
// pointages sont au nom de l'intervenant (les deux applis partagent la même journée) ; sinon, à son nom
// (caisse_pointages.depot_id). Source « depot ».

import type { SupabaseClient } from "npm:@supabase/supabase-js@2";

const QR_PREFIXE = "LAKIS-P1";
const ANNULATION_MS = 10 * 60 * 1000;  // un scan fait par erreur peut être annulé pendant 10 minutes
const DOUBLE_SCAN_MS = 2 * 60 * 1000;  // deux scans rapprochés au même dépôt = un seul pointage
const HORS_RESEAU_MS = 15 * 60 * 1000; // envoyé plus tard que ça : l'heure du téléphone est à vérifier
const PRECISION_MAX = 100;             // marge accordée pour l'imprécision du GPS (m)
const CHAMPS = "id, sens, pointe_le, lieu_id, statut, motif, source, created_at";

type Pointage = { id: string; sens: string; pointe_le: string; lieu_id: string; statut: string; motif: string | null; source: string; created_at: string };
type Qui = { colonne: "ouvrier_id" | "depot_id"; id: string };

const hex = (b: Uint8Array) => Array.from(b, (x) => x.toString(16).padStart(2, "0")).join("");
const dateMaroc = (d: Date) => new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Casablanca" }).format(d);
const heureMaroc = (d: Date) => new Intl.DateTimeFormat("fr-FR", { timeZone: "Africa/Casablanca", hour: "2-digit", minute: "2-digit", hour12: false }).format(d);
const cleValide = (v: unknown) => (typeof v === "string" && /^[0-9A-Za-z-]{8,64}$/.test(v) ? v : null);
const memes = (a: string, b: string) => {
  if (a.length !== b.length) return false;
  let x = 0;
  for (let i = 0; i < a.length; i++) x |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return x === 0;
};
function distanceM(lat1: number, lng1: number, lat2: number, lng2: number) {
  const r = Math.PI / 180, R = 6371000;
  const a = Math.sin((lat2 - lat1) * r / 2) ** 2 + Math.cos(lat1 * r) * Math.cos(lat2 * r) * Math.sin((lng2 - lng1) * r / 2) ** 2;
  return 2 * R * Math.asin(Math.min(1, Math.sqrt(a)));
}
function lireQr(t: unknown): { lieu: string; version: number; sig: string } | null {
  const m = /^LAKIS-P1\.([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.(\d{1,6})\.([0-9a-f]{24})$/.exec(String(t ?? "").trim().toLowerCase().replace(/^lakis-p1/, QR_PREFIXE));
  return m ? { lieu: m[1], version: Number(m[2]), sig: m[3] } : null;
}

export function pointage(sb: SupabaseClient) {
  let secret: string | null = null;
  const signature = async (lieu: string, version: number) => {
    if (!secret) {
      const { data, error } = await sb.from("caisse_pointage_config").select("secret").eq("id", 1).single();
      if (error || !data?.secret) throw new Error(error?.message ?? "config pointage");
      secret = String(data.secret);
    }
    const enc = new TextEncoder();
    const k = await crypto.subtle.importKey("raw", enc.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
    return hex(new Uint8Array(await crypto.subtle.sign("HMAC", k, enc.encode(`${lieu}.${version}`)))).slice(0, 24);
  };
  const nomsLieux = async () => {
    const { data } = await sb.from("mobilier_lieux").select("id, nom");
    return new Map<string, string>((data ?? []).map((l: { id: string; nom: string }) => [l.id, l.nom] as [string, string]));
  };
  // Au nom de l'intervenant de لاكيس si la personne y est reliée, sinon à son propre nom.
  const qui = async (depotId: string): Promise<Qui> => {
    const { data } = await sb.from("mobilier_depot").select("ouvrier_id").eq("id", depotId).maybeSingle();
    return data?.ouvrier_id ? { colonne: "ouvrier_id", id: data.ouvrier_id } : { colonne: "depot_id", id: depotId };
  };
  const vue = (p: Pointage, lieux: Map<string, string>) => ({
    id: p.id, sens: p.sens, heure: heureMaroc(new Date(p.pointe_le)), lieu: lieux.get(p.lieu_id) ?? "", statut: p.statut, motif: p.motif,
    annulable: p.source === "depot" && p.statut !== "rejetee" && Date.now() - Date.parse(p.created_at) < ANNULATION_MS,
  });

  return {
    // Pointages du jour (null si aucun dépôt n'est ouvert au pointage : le bouton reste caché).
    async duJour(depotId: string) {
      try {
        const q = await qui(depotId);
        const [{ count }, { data: pts }, lieux] = await Promise.all([
          sb.from("caisse_pointage_lieux").select("lieu_id", { count: "exact", head: true }).eq("actif", true),
          sb.from("caisse_pointages").select(CHAMPS).eq(q.colonne, q.id).eq("jour", dateMaroc(new Date())).neq("statut", "rejetee").order("pointe_le"),
          nomsLieux(),
        ]);
        if (!count) return null;
        return { aujourdhui: ((pts ?? []) as Pointage[]).map((p) => vue(p, lieux)) };
      } catch (e) {
        console.error("pointage du jour", String((e as Error)?.message ?? e));
        return null;
      }
    },

    // QR d'un dépôt scanné → entrée ou sortie.
    async pointer(depotId: string, corps: Record<string, unknown>) {
      const qr = lireQr(corps?.qr);
      if (!qr) return { erreur: "qr" };
      const { data: cfg } = await sb.from("caisse_pointage_lieux").select("lieu_id, actif, lat, lng, rayon_m, qr_version").eq("lieu_id", qr.lieu).maybeSingle();
      if (!cfg || !cfg.actif || qr.version !== cfg.qr_version || !memes(qr.sig, await signature(qr.lieu, qr.version))) return { erreur: "qr" };
      const [q, lieux] = await Promise.all([qui(depotId), nomsLieux()]);

      // Envoi déjà reçu (renvoyé après une coupure de réseau) : même résultat, rien de nouveau.
      const cle = cleValide(corps?.cle);
      const dejaRecu = async () => {
        if (!cle) return null;
        const { data } = await sb.from("caisse_pointages").select(CHAMPS).eq(q.colonne, q.id).eq("cle_client", cle).maybeSingle();
        return data ? { ok: true, deja: true, ...vue(data as Pointage, lieux) } : null;
      };
      const deja = await dejaRecu();
      if (deja) return deja;

      // Heure du scan : celle du téléphone pour un pointage gardé hors réseau (ni dans le futur, ni plus de 3 jours avant).
      const maintenant = Date.now();
      const tel = Date.parse(String(corps?.pointe_le ?? ""));
      const t = Number.isFinite(tel) && tel <= maintenant + 60_000 && maintenant - tel <= 3 * 864e5 ? Math.min(tel, maintenant) : maintenant;
      const quand = new Date(t);
      const jour = dateMaroc(quand);

      const lat = Number(corps?.lat), lng = Number(corps?.lng), prec = Number(corps?.precision);
      const gps = corps?.lat != null && corps?.lng != null && Number.isFinite(lat) && Number.isFinite(lng)
        && Math.abs(lat) <= 90 && Math.abs(lng) <= 180 && !(lat === 0 && lng === 0);
      const precision = gps && Number.isFinite(prec) && prec >= 0 ? Math.round(prec) : null;
      const distance = gps && cfg.lat != null && cfg.lng != null ? Math.round(distanceM(lat, lng, cfg.lat, cfg.lng)) : null;
      let motif: string | null = null;
      if (cfg.lat == null || cfg.lng == null) motif = "lieu_sans_position";
      else if (distance == null) motif = "sans_gps";
      else if (distance - Math.min(precision ?? 0, PRECISION_MAX) > cfg.rayon_m) motif = "loin";
      else if (maintenant - t > HORS_RESEAU_MS) motif = "hors_reseau";

      // Entrée ou sortie : l'inverse du pointage d'avant, le même jour (fait dans l'une ou l'autre appli).
      const { data: avant } = await sb.from("caisse_pointages").select(CHAMPS)
        .eq(q.colonne, q.id).eq("jour", jour).neq("statut", "rejetee").lte("pointe_le", quand.toISOString())
        .order("pointe_le", { ascending: false }).limit(1).maybeSingle();
      if (avant && avant.lieu_id === qr.lieu && t - Date.parse(avant.pointe_le) < DOUBLE_SCAN_MS) {
        return { ok: true, deja: true, ...vue(avant as Pointage, lieux) };
      }
      const sens = avant?.sens === "entree" ? "sortie" : "entree";

      const { data, error } = await sb.from("caisse_pointages").insert({
        [q.colonne]: q.id, lieu_id: qr.lieu, sens, pointe_le: quand.toISOString(), jour,
        lat: gps ? lat : null, lng: gps ? lng : null, precision_m: precision, distance_m: distance,
        statut: motif ? "a_valider" : "validee", motif, source: "depot", cle_client: cle,
      }).select(CHAMPS).single();
      if (error?.code === "23505" && cle) { const d = await dejaRecu(); if (d) return d; }
      if (error) throw new Error(error.message);
      return { ok: true, ...vue(data as Pointage, lieux), distance };
    },

    // Scan fait par erreur dans l'appli Dépôt : supprimé s'il date de moins de 10 minutes (le journal garde la trace).
    async annuler(depotId: string, corps: Record<string, unknown>) {
      if (typeof corps?.id !== "string") return { erreur: "introuvable" };
      const q = await qui(depotId);
      const depuis = new Date(Date.now() - ANNULATION_MS).toISOString();
      const { data, error } = await sb.from("caisse_pointages").delete().eq("id", corps.id).eq(q.colonne, q.id)
        .eq("source", "depot").neq("statut", "rejetee").gte("created_at", depuis).select("id");
      if (error) throw new Error(error.message);
      return data?.length ? { ok: true } : { erreur: "introuvable" };
    },
  };
}
