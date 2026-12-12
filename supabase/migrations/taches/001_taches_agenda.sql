-- Abonnement agenda des tâches (taches.html → « Mon agenda », fonction taches-agenda).
--
-- Chaque compte peut créer un lien secret personnel à ajouter dans Google Agenda, Outlook ou le
-- calendrier du téléphone. Le lien ne montre que les tâches dont la personne est responsable
-- (tasks.owners), avec une date limite. Un nouveau lien remplace l'ancien ; « Couper le lien » le
-- supprime ; supprimer le compte le supprime aussi.
-- Comme pour les applications à lien (app_acces), seule l'empreinte SHA-256 du jeton est en base :
-- le lien complet n'est montré qu'une fois, au moment où il est créé.

create table if not exists public.agenda_liens (
  person_id text not null,
  jeton_empreinte text not null,
  created_at timestamp with time zone default now() not null,
  lu_le timestamp with time zone,
  constraint agenda_liens_pkey PRIMARY KEY (person_id),
  constraint agenda_liens_jeton_key UNIQUE (jeton_empreinte),
  constraint agenda_liens_person_fkey FOREIGN KEY (person_id) REFERENCES public.app_users(id) ON DELETE CASCADE
);
comment on table public.agenda_liens is 'Lien secret d''abonnement agenda de chaque compte (empreinte SHA-256 du jeton). Accès uniquement par les fonctions agenda_*.';

-- Aucune policy : les clients ne lisent ni n'écrivent la table directement.
alter table public.agenda_liens enable row level security;
revoke all on public.agenda_liens from public, anon, authenticated;

-- État du lien de la personne connectée (sans le jeton, qui n'est pas gardé).
create or replace function public.agenda_lien_etat()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(
    (select jsonb_build_object('actif', true, 'cree_le', l.created_at, 'lu_le', l.lu_le)
       from public.agenda_liens l where l.person_id = private.my_person()),
    jsonb_build_object('actif', false));
$function$;

-- Crée (ou remplace) le lien de la personne connectée et renvoie le jeton, une seule fois.
create or replace function public.agenda_lien_creer()
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  moi text := private.my_person();
  jeton text;
begin
  if moi is null then
    raise exception 'Compte non autorisé.' using errcode = '42501';
  end if;
  jeton := encode(extensions.gen_random_bytes(32), 'hex');
  insert into public.agenda_liens (person_id, jeton_empreinte)
    values (moi, encode(sha256(convert_to(jeton, 'UTF8')), 'hex'))
  on conflict (person_id) do update
    set jeton_empreinte = excluded.jeton_empreinte, created_at = now(), lu_le = null;
  return jeton;
end;
$function$;

-- Coupe le lien de la personne connectée : l'agenda abonné ne reçoit plus rien.
create or replace function public.agenda_lien_couper()
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  delete from public.agenda_liens where person_id = private.my_person();
$function$;

-- Contenu de l'agenda pour un jeton (appelée seulement par la fonction taches-agenda, clé service_role).
-- Renvoie null si le jeton est inconnu. Tâches non archivées, avec date limite, dont la personne est
-- responsable ; les tâches terminées restent 60 jours ; celles d'un projet archivé sont exclues.
create or replace function public.agenda_flux(p_jeton text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  l public.agenda_liens;
begin
  if p_jeton is null or p_jeton !~ '^[0-9a-f]{64}$' then
    return null;
  end if;
  select * into l from public.agenda_liens
    where jeton_empreinte = encode(sha256(convert_to(p_jeton, 'UTF8')), 'hex');
  if not found then
    return null;
  end if;
  if l.lu_le is null or l.lu_le < now() - interval '10 minutes' then
    update public.agenda_liens set lu_le = now() where person_id = l.person_id;
  end if;
  return jsonb_build_object(
    'nom', coalesce((select p.name from public.people p where p.id = l.person_id), ''),
    'taches', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', t.id, 'nom', t.name, 'statut', t.status, 'echeance', t.due,
               'fait_le', t.done_on, 'priorite', t.priority, 'notes', t.notes,
               'projet', pr.name, 'code', pr.code)
             order by t.due, t.name)
        from public.tasks t
        left join public.projects pr on pr.id = t.project
       where t.owners @> array[l.person_id]
         and t.archived_at is null
         and t.due is not null
         and pr.archived_at is null
         and (t.status is distinct from 'Terminé' or t.due >= current_date - 60)
    ), '[]'::jsonb));
end;
$function$;

revoke execute on function public.agenda_lien_etat() from public, anon;
revoke execute on function public.agenda_lien_creer() from public, anon;
revoke execute on function public.agenda_lien_couper() from public, anon;
revoke execute on function public.agenda_flux(text) from public, anon, authenticated;
grant execute on function public.agenda_lien_etat() to authenticated;
grant execute on function public.agenda_lien_creer() to authenticated;
grant execute on function public.agenda_lien_couper() to authenticated;
grant execute on function public.agenda_flux(text) to service_role;
