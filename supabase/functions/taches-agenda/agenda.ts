// Réponse HTTP de l'abonnement agenda, séparée de index.ts pour pouvoir la tester sans Supabase.
import { calendrier, type Projet, type Tache } from "./ics.ts";

export type Flux = { nom: string; taches: Tache[]; projets?: Projet[] } | null;
export type LireFlux = (jeton: string) => Promise<{ data: Flux; error: unknown }>;

const JETON = /^[0-9a-f]{64}$/;
const texteBrut = (corps: string, status: number) =>
  new Response(corps, { status, headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store", "X-Robots-Tag": "noindex" } });

// Le jeton est la fin du chemin (…/taches-agenda/<jeton>.ics) ou le paramètre ?t=<jeton>.
export function jetonDe(url: URL): string {
  const fin = decodeURIComponent(url.pathname.split("/").pop() || "").replace(/\.ics$/i, "");
  return JETON.test(fin) ? fin : url.searchParams.get("t") || "";
}

export function gestionnaire(lire: LireFlux, site: string) {
  return async (req: Request): Promise<Response> => {
    if (req.method !== "GET" && req.method !== "HEAD") {
      return new Response(null, { status: 405, headers: { Allow: "GET, HEAD" } });
    }
    const jeton = jetonDe(new URL(req.url));
    if (!JETON.test(jeton)) return texteBrut("Lien d'agenda incomplet.", 404);
    const { data, error } = await lire(jeton);
    if (error) { console.error("agenda_flux", error); return texteBrut("Agenda indisponible pour le moment.", 503); }
    if (!data) return texteBrut("Ce lien d'agenda n'existe pas ou a été coupé. Crée un nouveau lien dans Mes tâches.", 404);
    const corps = calendrier(data.nom, data.taches || [], site, new Date(), data.projets || []);
    return new Response(req.method === "HEAD" ? null : corps, {
      status: 200,
      headers: {
        "Content-Type": "text/calendar; charset=utf-8",
        "Content-Disposition": 'inline; filename="mes-taches.ics"',
        "Cache-Control": "private, max-age=900",
        "X-Robots-Tag": "noindex",
      },
    });
  };
}
