-- Responsable production : quatrième rôle des projets, à côté de Responsable (owners),
-- Pilote de projet (pilots) et Responsable créa (creas).
--
-- 1. Colonne public.projects.prods, même forme que les trois autres : tableau d'identifiants
--    de public.people, sans clé étrangère, vide par défaut. Les politiques RLS de projects
--    ne citent aucune colonne de rôle : elles ne changent pas. L'historique (trigger
--    projects_activity) suit toutes les colonnes : la nouvelle y apparaît sans rien toucher.
-- 2. Email hebdomadaire (private.digest_email) : « Tes projets cette semaine » compte aussi
--    les projets dont la personne est responsable production.
-- 3. Abonnement agenda (public.agenda_flux) : « Mes projets » compte aussi ces projets,
--    et le rôle « Production » s'affiche dans la description de l'événement.
--
-- Les deux fonctions sont recopiées telles qu'en production le 13/12/2026, avec seulement
-- l'ajout de prods. CREATE OR REPLACE garde les droits existants ; on les redonne quand même.
-- Ce script peut être rejoué sans effet de bord.

alter table public.projects add column if not exists prods text[] default '{}'::text[] not null;

CREATE OR REPLACE FUNCTION private.digest_email(pid text, force boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  d0 date := (now() at time zone 'Africa/Casablanca')::date;
  d1 date := d0 + 6;
  em text; nm text;
  done_ps text[];
  late text; week text; projs text;
  nlate int; nweek int; nproj int;
  td text := 'padding:7px 10px;border-bottom:1px solid #eceae4;font-size:14px;vertical-align:top';
  sec text; body text; subj text;
begin
  select u.email, p.name into em, nm from public.app_users u join public.people p on p.id = u.id where u.id = pid;
  if em is null then return null; end if;
  done_ps := coalesce((select array_agg(x ->> 'n') from public.settings s, jsonb_array_elements(s.data -> 'pstat') x
                       where s.id = 'options' and x ->> 'g' = 'done'), array['Terminé', 'Annulé']);

  select count(*), string_agg(format('<tr><td style="%s">%s</td><td style="%s;color:#6b6b6b">%s</td><td style="%s;color:#b3362a;white-space:nowrap">%s · %s j de retard</td></tr>',
           td, private.h(coalesce(nullif(t.name, ''), 'Sans titre')), td, private.h(coalesce(pr.name, '')), td, to_char(t.due, 'DD/MM'), d0 - t.due), '' order by t.due)
    into nlate, late
  from public.tasks t left join public.projects pr on pr.id = t.project
  where pid = any(t.owners) and t.archived_at is null and t.status is distinct from 'Terminé' and t.due < d0;

  select count(*), string_agg(format('<tr><td style="%s">%s</td><td style="%s;color:#6b6b6b">%s</td><td style="%s;white-space:nowrap">%s</td></tr>',
           td, private.h(coalesce(nullif(t.name, ''), 'Sans titre')), td, private.h(coalesce(pr.name, '')), td,
           case when t.due = d0 then 'Aujourd’hui' else to_char(t.due, 'DD/MM') end), '' order by t.due)
    into nweek, week
  from public.tasks t left join public.projects pr on pr.id = t.project
  where pid = any(t.owners) and t.archived_at is null and t.status is distinct from 'Terminé' and t.due between d0 and d1;

  select count(*), string_agg(format('<tr><td style="%s">%s</td><td style="%s;color:#6b6b6b">%s</td><td style="%s;white-space:nowrap">%s</td></tr>',
           td, private.h(coalesce(nullif(pr.name, ''), 'Sans titre')), td, private.h(coalesce(pr.client, '')), td,
           case when pr.start_date between d0 and d1 and pr.end_date is not null and pr.end_date <> pr.start_date then 'Début ' || to_char(pr.start_date, 'DD/MM') || ' → ' || to_char(pr.end_date, 'DD/MM')
                when pr.start_date between d0 and d1 then 'Le ' || to_char(pr.start_date, 'DD/MM')
                else 'Fin ' || to_char(pr.end_date, 'DD/MM') end), '' order by coalesce(pr.start_date, pr.end_date))
    into nproj, projs
  from public.projects pr
  where pr.archived_at is null and not (coalesce(pr.status, '') = any(done_ps))
    and (pid = any(pr.owners) or pid = any(pr.pilots) or pid = any(pr.creas) or pid = any(pr.prods) or pr.created_by = pid)
    and (pr.start_date between d0 and d1 or pr.end_date between d0 and d1);

  if nlate + nweek + nproj = 0 and not force then return null; end if;

  sec := 'margin:26px 0 8px;font-size:16px;font-family:Arial,sans-serif';
  body := '<div style="font-family:Arial,Helvetica,sans-serif;color:#1c2321;max-width:640px;margin:0 auto">'
    || '<div style="background:#0f6b66;color:#fff;padding:18px 22px;border-radius:10px 10px 0 0"><div style="font-size:12px;letter-spacing:2px;opacity:.85">WEEKLY STATUS</div>'
    || '<div style="font-size:20px;font-weight:bold;margin-top:4px">Ta semaine du ' || to_char(d0, 'DD/MM') || ' au ' || to_char(d1, 'DD/MM') || '</div></div>'
    || '<div style="border:1px solid #e0e5e3;border-top:0;border-radius:0 0 10px 10px;padding:6px 22px 22px">'
    || '<p style="font-size:15px">Bonjour ' || private.h(split_part(coalesce(nm, ''), ' ', 1)) || ',</p>';
  if nlate > 0 then
    body := body || '<h2 style="' || sec || ';color:#b3362a">En retard (' || nlate || ')</h2><table style="width:100%;border-collapse:collapse">' || late || '</table>';
  end if;
  if nweek > 0 then
    body := body || '<h2 style="' || sec || '">À faire cette semaine (' || nweek || ')</h2><table style="width:100%;border-collapse:collapse">' || week || '</table>';
  end if;
  if nproj > 0 then
    body := body || '<h2 style="' || sec || '">Tes projets cette semaine (' || nproj || ')</h2><table style="width:100%;border-collapse:collapse">' || projs || '</table>';
  end if;
  if nlate + nweek + nproj = 0 then
    body := body || '<p style="font-size:14px;color:#6b6b6b">Rien de prévu pour toi cette semaine : aucune tâche en retard, aucune échéance, aucun projet qui commence ou se termine.</p>';
  end if;
  body := body || '<p style="margin-top:26px"><a href="https://status.clicevent.ma" style="background:#0f6b66;color:#fff;text-decoration:none;padding:10px 18px;border-radius:8px;font-size:14px;display:inline-block">Ouvrir WEEKLY STATUS</a></p>'
    || '<p style="font-size:12px;color:#8a8f8d;margin-top:22px">Email automatique envoyé chaque semaine aux membres de l’équipe. Les réglages se trouvent dans Paramètres → Email hebdomadaire.</p></div></div>';

  subj := 'Ta semaine : ' || coalesce(nullif(concat_ws(' · ',
         case when nweek + nlate > 0 then (nweek + nlate) || ' tâche' || case when nweek + nlate > 1 then 's' else '' end
              || case when nlate > 0 then ' dont ' || nlate || ' en retard' else '' end end,
         case when nproj > 0 then nproj || ' projet' || case when nproj > 1 then 's' else '' end end), ''), 'rien de prévu');
  return jsonb_build_object('from', 'WEEKLY STATUS <weekly-status@ownload.net>', 'to', jsonb_build_array(em), 'subject', subj, 'html', body);
end $function$;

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
                 case when coalesce(p.creas, '{}') @> array[l.person_id] then 'Créa' end,
                 case when coalesce(p.prods, '{}') @> array[l.person_id] then 'Production' end], null))
             order by coalesce(p.start_date, p.end_date, p.deadline), p.name)
        from public.projects p
       where l.projets <> 'aucun'
         and (l.projets = 'tous'
              or coalesce(p.owners, '{}') @> array[l.person_id]
              or coalesce(p.pilots, '{}') @> array[l.person_id]
              or coalesce(p.creas, '{}') @> array[l.person_id]
              or coalesce(p.prods, '{}') @> array[l.person_id])
         and p.archived_at is null
         and p.status is distinct from 'Projets Annulés'
         and greatest(p.start_date, p.end_date, p.deadline) >= current_date - 90
    ), '[]'::jsonb));
end;
$function$;

revoke execute on function private.digest_email(text, boolean) from public, anon, authenticated;
revoke execute on function public.agenda_flux(text) from public, anon, authenticated;
grant execute on function public.agenda_flux(text) to service_role;
