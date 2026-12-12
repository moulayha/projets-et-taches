// Fabrique le fichier agenda (iCalendar, RFC 5545) des tâches et des projets d'une personne.
// Une tâche = un événement « journée entière » le jour de sa date limite.
// Un projet = un événement sur ses dates (début → fin), plus un événement le jour de son échéance.
// Fichier sans dépendance : il est aussi testé hors de Supabase.

export type Tache = {
  id: string;
  nom: string;
  statut: string | null;
  echeance: string; // AAAA-MM-JJ
  fait_le: string | null;
  priorite: string | null;
  notes: string | null;
  projet: string | null;
  code: string | null;
};

export type Projet = {
  id: string;
  nom: string;
  code: string | null;
  statut: string | null;
  client: string | null;
  typologie: string | null;
  debut: string | null; // AAAA-MM-JJ
  fin: string | null;
  echeance: string | null;
  roles: string[] | null;
};

const CRLF = "\r\n";

// Texte iCalendar : \ ; , et retours à la ligne échappés.
export const texte = (s: string) =>
  s.replace(/\r\n?/g, "\n").replace(/\\/g, "\\\\").replace(/;/g, "\\;").replace(/,/g, "\\,").replace(/\n/g, "\\n");

// Lignes de 75 octets au plus (UTF-8), suite précédée d'un espace, sans couper un caractère.
export function plier(ligne: string): string {
  const enc = new TextEncoder();
  const morceaux: string[] = [];
  let cur = "", taille = 0, max = 75;
  for (const c of ligne) {
    const n = enc.encode(c).length;
    if (taille + n > max) { morceaux.push(cur); cur = ""; taille = 0; max = 74; }
    cur += c; taille += n;
  }
  morceaux.push(cur);
  return morceaux.join(CRLF + " ");
}

const jour = (iso: string) => iso.slice(0, 10).replace(/-/g, "");
const lendemain = (iso: string) => {
  const [a, m, j] = iso.slice(0, 10).split("-").map(Number);
  return new Date(Date.UTC(a, m - 1, j + 1)).toISOString().slice(0, 10).replace(/-/g, "");
};
const horodatage = (d: Date) => d.toISOString().replace(/[-:]/g, "").replace(/\.\d{3}/, "");
const dateFr = (iso: string) => { const [a, m, j] = iso.slice(0, 10).split("-"); return `${j}/${m}/${a}`; };
const DATE = /^\d{4}-\d{2}-\d{2}/;

export function calendrier(nom: string, taches: Tache[], site: string, maintenant = new Date(), projets: Projet[] = []): string {
  const lien = site + "taches.html";
  const stamp = horodatage(maintenant);
  const l: string[] = [
    "BEGIN:VCALENDAR",
    "VERSION:2.0",
    "PRODID:-//Clic Event//Projets et taches//FR",
    "CALSCALE:GREGORIAN",
    "METHOD:PUBLISH",
    "X-WR-CALNAME:" + texte("Mes tâches · Clic Event"),
    "X-WR-CALDESC:" + texte(`Tâches et projets de ${nom || "mon compte"} dans Projets et tâches.`),
    "REFRESH-INTERVAL;VALUE=DURATION:PT1H",
    "X-PUBLISHED-TTL:PT1H",
  ];
  for (const t of taches) {
    if (!t || !t.id || !DATE.test(t.echeance || "")) continue;
    const fait = t.statut === "Terminé";
    const projet = [t.code, t.projet].filter((x) => x && x.trim()).join(" · ");
    const titre = (fait ? "✓ " : "") + (t.nom || "Tâche sans nom") + (projet ? " · " + projet : "");
    const details = [
      projet && "Projet : " + projet,
      "Statut : " + (t.statut || "À faire"),
      t.priorite && "Priorité : " + t.priorite,
      fait && t.fait_le && DATE.test(t.fait_le) && "Fait le : " + dateFr(t.fait_le),
      (t.notes || "").trim() && "\n" + (t.notes || "").trim().slice(0, 1000),
      "\nOuvrir mes tâches : " + lien,
    ].filter(Boolean).join("\n");
    l.push(
      "BEGIN:VEVENT",
      "UID:tache-" + t.id.replace(/[^\w-]/g, "") + "@status.clicevent.ma",
      "DTSTAMP:" + stamp,
      "DTSTART;VALUE=DATE:" + jour(t.echeance),
      "DTEND;VALUE=DATE:" + lendemain(t.echeance),
      "SUMMARY:" + texte(titre),
      "DESCRIPTION:" + texte(details),
      "URL:" + lien,
      "TRANSP:TRANSPARENT",
      "STATUS:CONFIRMED",
      "END:VEVENT",
    );
  }
  const evenement = (uid: string, debut: string, finIncluse: string, titre: string, details: string, url: string) => l.push(
    "BEGIN:VEVENT",
    "UID:" + uid + "@status.clicevent.ma",
    "DTSTAMP:" + stamp,
    "DTSTART;VALUE=DATE:" + jour(debut),
    "DTEND;VALUE=DATE:" + lendemain(finIncluse),
    "SUMMARY:" + texte(titre),
    "DESCRIPTION:" + texte(details),
    "URL:" + url,
    "TRANSP:TRANSPARENT",
    "STATUS:CONFIRMED",
    "END:VEVENT",
  );
  for (const p of projets) {
    if (!p || !p.id) continue;
    const id = p.id.replace(/[^\w-]/g, "");
    const debut = p.debut && DATE.test(p.debut) ? p.debut.slice(0, 10) : null;
    const fin = p.fin && DATE.test(p.fin) ? p.fin.slice(0, 10) : null;
    const echeance = p.echeance && DATE.test(p.echeance) ? p.echeance.slice(0, 10) : null;
    const nomP = [p.code, p.nom || "Projet sans nom"].filter((x) => x && x.trim()).join(" · ");
    const roles = (p.roles || []).filter(Boolean).join(", ");
    const periode = debut && fin && fin !== debut ? `du ${dateFr(debut)} au ${dateFr(fin)}` : (debut || fin) ? `le ${dateFr((debut || fin)!)}` : "";
    const details = [
      p.client && "Client : " + p.client,
      "Statut : " + (p.statut || "—"),
      roles && "Ton rôle : " + roles,
      p.typologie && "Type : " + p.typologie,
      periode && "Dates : " + periode,
      echeance && "Échéance : " + dateFr(echeance),
      "\nOuvrir Projets et tâches : " + site,
    ].filter(Boolean).join("\n");
    if (debut || fin) {
      const d = debut || fin!, f = fin && fin >= d ? fin : d;
      evenement("projet-" + id, d, f, "📁 " + nomP, details, site);
    }
    if (echeance) evenement("projet-" + id + "-echeance", echeance, echeance, "⏰ Échéance · " + nomP, details, site);
  }
  l.push("END:VCALENDAR");
  return l.map(plier).join(CRLF) + CRLF;
}
