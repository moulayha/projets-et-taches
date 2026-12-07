// Accès aux applications à lien (لاكيس et Dépôt). Fichier identique dans caisse-app/ et mobilier-depot/.
//
// 1. activer (en-tête x-acces-jeton = jeton du lien, corps { pin }) : le lien n'est valable qu'une fois et
//    48 h. Il crée la clé du téléphone (« appareil ») et le code PIN, et ouvre une session.
//    Un lien déjà utilisé est refusé et laisse une alerte pour le super admin.
// 2. ouvrir (en-tête x-acces-appareil, corps { pin }) : code PIN → nouvelle session. 5 codes faux bloquent.
// 3. verifier (en-têtes x-acces-appareil + x-acces-session) : toutes les autres actions. La session dure
//    12 h et se prolonge tant que l'application sert.
// Seules des empreintes SHA-256 sont en base (table app_acces, inaccessible aux clients).

import type { SupabaseClient } from "npm:@supabase/supabase-js@2";

export const ENTETES_ACCES = "x-acces-jeton, x-acces-appareil, x-acces-session";
const SESSION_MS = 12 * 3600 * 1000;
const ESSAIS_MAX = 5;
const PIN_FACILES = ["1234", "4321", "0123", "3210", "1212", "2580"];

const hex = (b: Uint8Array) => Array.from(b, (x) => x.toString(16).padStart(2, "0")).join("");
const empreinte = async (s: string) => hex(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s))));
const aleatoire = () => hex(crypto.getRandomValues(new Uint8Array(32)));
const HEX64 = /^[0-9a-f]{64}$/;

export type Refus = { refus: true; status: number; corps: Record<string, unknown> };
const refus = (status: number, erreur: string, plus: Record<string, unknown> = {}): Refus => ({ refus: true, status, corps: { erreur, ...plus } });

export function acces(sb: SupabaseClient, app: "caisse" | "depot", table: string) {
  const maintenant = () => new Date();
  const fin = () => new Date(Date.now() + SESSION_MS).toISOString();
  const telephone = (req: Request) => (req.headers.get("user-agent") ?? "").replace(/\s+/g, " ").slice(0, 160);
  const ligne = (champ: string, valeur: string) =>
    sb.from("app_acces").select("*").eq("app", app).eq(champ, valeur).maybeSingle();
  const maj = (titulaire: string, v: Record<string, unknown>) =>
    sb.from("app_acces").update(v).eq("app", app).eq("titulaire", titulaire);
  const actif = async (id: string) => {
    const { data } = await sb.from(table).select("actif").eq("id", id).maybeSingle();
    return !!data?.actif;
  };
  const corpsPin = async (req: Request) => {
    const b = await req.json().catch(() => ({}));
    return String((b as { pin?: unknown })?.pin ?? "");
  };

  return {
    // Première ouverture avec le lien : choisit le code, reçoit la clé du téléphone et une session.
    async activer(req: Request): Promise<Refus | { appareil?: string; session?: string; deja?: boolean }> {
      const jeton = req.headers.get("x-acces-jeton") ?? "";
      if (!HEX64.test(jeton)) return refus(401, "lien");
      const { data: t } = await sb.from(table).select("id, actif").eq("app_token_hash", await empreinte(jeton)).maybeSingle();
      if (!t || !t.actif) return refus(401, "lien");
      const { data: a } = await ligne("titulaire", t.id);
      if (!a) return refus(403, "lien_expire");
      if (a.lien_utilise) {
        // Le même téléphone qui rouvre son lien : rien à faire.
        const app2 = req.headers.get("x-acces-appareil") ?? "";
        if (HEX64.test(app2) && a.appareil_hash === await empreinte(app2)) return { deja: true };
        await maj(t.id, { alerte: `Lien déjà utilisé : tentative d'ouverture sur un autre téléphone (${telephone(req) || "inconnu"}). Refusée.`, alerte_le: maintenant().toISOString() });
        return refus(403, "lien_utilise");
      }
      if (!a.lien_expire || new Date(a.lien_expire) < maintenant()) return refus(403, "lien_expire");
      const pin = await corpsPin(req);
      if (!/^\d{4}$/.test(pin) || /^(\d)\1{3}$/.test(pin) || PIN_FACILES.includes(pin)) return refus(400, "pin_faible");
      const appareil = aleatoire(), session = aleatoire(), sel = aleatoire();
      const { data: ok } = await maj(t.id, {
        lien_utilise: maintenant().toISOString(), appareil_hash: await empreinte(appareil), appareil_info: telephone(req),
        pin_sel: sel, pin_hash: await empreinte(sel + pin), pin_essais: 0,
        session_hash: await empreinte(session), session_fin: fin(), derniere_ouverture: maintenant().toISOString(),
        bloque_le: null, bloque_motif: null,
      }).is("lien_utilise", null).select("titulaire");
      if (!ok?.length) return refus(403, "lien_utilise");
      return { appareil, session };
    },

    // Code PIN → nouvelle session.
    async ouvrir(req: Request): Promise<Refus | { session: string }> {
      const appareil = req.headers.get("x-acces-appareil") ?? "";
      if (!HEX64.test(appareil)) return refus(401, "lien");
      const { data: a } = await ligne("appareil_hash", await empreinte(appareil));
      if (!a) return refus(401, "lien");
      if (a.bloque_le) return refus(403, "bloque");
      if (!(await actif(a.titulaire))) return refus(401, "lien");
      const pin = await corpsPin(req);
      if (!/^\d{4}$/.test(pin) || await empreinte(a.pin_sel + pin) !== a.pin_hash) {
        const n = (a.pin_essais ?? 0) + 1;
        if (n >= ESSAIS_MAX) {
          await maj(a.titulaire, { pin_essais: n, bloque_le: maintenant().toISOString(), bloque_motif: `${ESSAIS_MAX} codes faux`,
            session_hash: null, session_fin: null,
            alerte: `Accès bloqué après ${ESSAIS_MAX} codes faux. Un nouveau lien le débloque.`, alerte_le: maintenant().toISOString() });
          return refus(403, "bloque");
        }
        await maj(a.titulaire, { pin_essais: n });
        return refus(400, "pin", { restants: ESSAIS_MAX - n });
      }
      const session = aleatoire();
      await maj(a.titulaire, { pin_essais: 0, session_hash: await empreinte(session), session_fin: fin(),
        derniere_ouverture: maintenant().toISOString(), appareil_info: telephone(req) || a.appareil_info });
      return { session };
    },

    // Toutes les autres actions : téléphone connu + session ouverte par le code.
    async verifier(req: Request): Promise<Refus | { id: string }> {
      const appareil = req.headers.get("x-acces-appareil") ?? "", session = req.headers.get("x-acces-session") ?? "";
      if (!HEX64.test(appareil)) return refus(401, "lien");
      const { data: a } = await ligne("appareil_hash", await empreinte(appareil));
      if (!a) return refus(401, "lien");
      if (a.bloque_le) return refus(403, "bloque");
      if (!HEX64.test(session) || !a.session_hash || a.session_hash !== await empreinte(session)
          || !a.session_fin || new Date(a.session_fin) < maintenant()) return refus(401, "pin_requis");
      if (!(await actif(a.titulaire))) return refus(401, "lien");
      // Dernière utilisation et prolongation de la session, au plus une écriture toutes les 5 minutes.
      if (!a.derniere_ouverture || Date.now() - new Date(a.derniere_ouverture).getTime() > 5 * 60 * 1000) {
        await maj(a.titulaire, { derniere_ouverture: maintenant().toISOString(), session_fin: fin() });
      }
      return { id: a.titulaire };
    },
  };
}
