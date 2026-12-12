// Fabrique le fichier agenda (iCalendar, RFC 5545) des tâches d'une personne.
// Une tâche = un événement « journée entière » le jour de sa date limite.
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

export function calendrier(nom: string, taches: Tache[], site: string, maintenant = new Date()): string {
  const lien = site + "taches.html";
  const stamp = horodatage(maintenant);
  const l: string[] = [
    "BEGIN:VCALENDAR",
    "VERSION:2.0",
    "PRODID:-//Clic Event//Projets et taches//FR",
    "CALSCALE:GREGORIAN",
    "METHOD:PUBLISH",
    "X-WR-CALNAME:" + texte("Mes tâches · Clic Event"),
    "X-WR-CALDESC:" + texte(`Tâches de ${nom || "mon compte"} dans Projets et tâches (date limite).`),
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
  l.push("END:VCALENDAR");
  return l.map(plier).join(CRLF) + CRLF;
}
