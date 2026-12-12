// Abonnement agenda des tâches et projets (piste « Abonnement agenda »).
//
// Chaque compte crée son lien secret dans taches.html → « Mon agenda » (fonction SQL agenda_lien_creer).
// Le lien est https://<projet>.supabase.co/functions/v1/taches-agenda/<jeton>.ics ; Google Agenda,
// Outlook ou le calendrier du téléphone le relisent régulièrement (en général toutes les quelques heures).
// La réponse contient les tâches dont la personne est responsable, avec une date limite, et les
// projets selon son réglage (aucun, les siens ou tous) ; fonction SQL agenda_flux, appelable
// seulement avec la clé service_role.
// Un nouveau lien remplace l'ancien ; « Couper le lien » ou la suppression du compte le rendent inutilisable.
//
// SUPABASE_URL et SUPABASE_SERVICE_ROLE_KEY sont fournis automatiquement.
// Déployer avec verify_jwt = false : un agenda n'envoie pas de connexion, le jeton secret fait office d'accès.

import { createClient } from "npm:@supabase/supabase-js@2";
import { gestionnaire, type Flux } from "./agenda.ts";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const SITE = "https://status.clicevent.ma/";

Deno.serve(gestionnaire(async (jeton) => {
  const r = await sb.rpc("agenda_flux", { p_jeton: jeton });
  return { data: (r.data ?? null) as Flux, error: r.error };
}, SITE));
