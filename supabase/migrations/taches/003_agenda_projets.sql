-- (003, appliqué en production le 12 décembre 2026 sous le nom agenda_projets.)
-- Abonnement agenda : ajoute des projets au flux du lien d'agenda de chaque personne.
-- Réglage par personne, dans Mes tâches (colonne agenda_liens.projets) :
--   'miens' (par défaut) : projets où elle est responsable, pilote ou créa ;
--   'tous'  : tous les projets en cours (tout membre les voit déjà dans l'application) ;
--   'aucun' : pas de projets.
-- Projets exclus : archivés, annulés, sans aucune date, ou terminés depuis plus de 90 jours.
-- Les droits restent ceux de 001 : agenda_flux réservé à service_role.

alter table public.agenda_liens
  add column if not exists projets text not null default 'miens';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'agenda_liens_projets_check') then
    alter table public.agenda_liens add constraint agenda_liens_projets_check check (projets in ('aucun', 'miens', 'tous'));
  end if;
end $$;

create or replace function public.agenda_lien_etat()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(
    (select jsonb_build_object('actif', true, 'cree_le', l.created_at, 'lu_le', l.lu_le, 'projets', l.projets)
       from public.agenda_liens l where l.person_id = private.my_person()),
    jsonb_build_object('actif', false));
$function$;

-- Change le réglage des projets de son propre lien. Renvoie le réglage enregistré.
create or replace function public.agenda_lien_projets(p_choix text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v text;
begin
  if p_choix is null or p_choix not in ('aucun', 'miens', 'tous') then
    raise exception 'Réglage inconnu.' using errcode = '22023';
  end if;
  update public.agenda_liens set projets = p_choix
   where person_id = private.my_person()
   returning projets into v;
  if v is null then
    raise exception 'Crée d''abord ton lien d''agenda.' using errcode = 'P0002';
  end if;
  return v;
end;
$function$;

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
    ), '[]'::jsonb),
    'projets', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', p.id, 'nom', p.name, 'code', p.code, 'statut', p.status,
               'client', p.client, 'typologie', p.typologie,
               'debut', p.start_date, 'fin', p.end_date, 'echeance', p.deadline,
               'roles', array_remove(array[
                 case when coalesce(p.owners, '{}') @> array[l.person_id] then 'Responsable' end,
                 case when coalesce(p.pilots, '{}') @> array[l.person_id] then 'Pilote' end,
                 case when coalesce(p.creas, '{}') @> array[l.person_id] then 'Créa' end], null))
             order by coalesce(p.start_date, p.end_date, p.deadline), p.name)
        from public.projects p
       where l.projets <> 'aucun'
         and (l.projets = 'tous'
              or coalesce(p.owners, '{}') @> array[l.person_id]
              or coalesce(p.pilots, '{}') @> array[l.person_id]
              or coalesce(p.creas, '{}') @> array[l.person_id])
         and p.archived_at is null
         and p.status is distinct from 'Projets Annulés'
         and greatest(p.start_date, p.end_date, p.deadline) >= current_date - 90
    ), '[]'::jsonb));
end;
$function$;

revoke execute on function public.agenda_flux(text) from public, anon, authenticated;
grant execute on function public.agenda_flux(text) to service_role;

revoke execute on function public.agenda_lien_etat() from public, anon;
revoke execute on function public.agenda_lien_projets(text) from public, anon;
grant execute on function public.agenda_lien_etat() to authenticated;
grant execute on function public.agenda_lien_projets(text) to authenticated;
