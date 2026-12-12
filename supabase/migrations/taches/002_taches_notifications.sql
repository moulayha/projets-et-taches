-- Emails des tâches (Paramètres → Emails des tâches) :
--   1. la personne à qui on confie une tâche reçoit un email quelques minutes après ;
--   2. rappel par email la veille de la date limite, à l'heure choisie (heure du Maroc).
--
-- Réglages dans settings 'options' → data.notifTaches = {affectation: bool, veille: bool, heure: 7..21}.
-- Tout est désactivé tant qu'un administrateur ne coche rien.
--
-- Fonctionnement :
--   - un déclencheur sur public.tasks met en file (private.taches_notif) chaque nouveau responsable,
--     sauf la personne qui fait la modification (on ne se prévient pas soi-même) et les personnes sans compte ;
--   - toutes les 5 minutes, private.taches_notif_tick() (pg_cron) ajoute les rappels de la veille,
--     écarte ce qui n'a plus lieu d'être (tâche terminée, archivée, supprimée, responsable retiré, date changée),
--     puis envoie un seul email par personne, qui regroupe tout ce qui l'attend ;
--   - l'envoi passe par Resend (pg_net), avec la même clé (vault 'resend_api_key') et le même expéditeur
--     que l'email hebdomadaire. Le bouton de l'email ouvre « Mes tâches » (taches.html).
-- Une tâche confiée attend 2 minutes avant l'envoi : si on corrige le responsable tout de suite,
-- la première personne ne reçoit rien.

create table if not exists private.taches_notif (
  id bigint generated always as identity primary key,
  person_id text not null,
  task_id text not null,
  kind text not null check (kind in ('affectation', 'veille')),
  due date,
  par text,
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  etat text check (etat in ('envoyee', 'ignoree')),
  request_id bigint
);
comment on table private.taches_notif is 'File des emails de tâches (affectation, rappel de la veille). Écrite par le déclencheur tasks_notif_affectation et par private.taches_notif_tick().';
-- une seule notification en attente par personne, tâche et sorte ; un seul rappel par date limite
-- (un rappel écarté, par exemple date reportée puis remise, peut repartir)
create unique index if not exists taches_notif_attente on private.taches_notif (person_id, task_id, kind) where sent_at is null;
create unique index if not exists taches_notif_veille on private.taches_notif (person_id, task_id, due) where kind = 'veille' and etat is distinct from 'ignoree';
create index if not exists taches_notif_a_envoyer on private.taches_notif (created_at) where sent_at is null;
alter table private.taches_notif enable row level security;
revoke all on private.taches_notif from public, anon, authenticated;

-- Nouveau responsable sur une tâche → mise en file. Ne bloque jamais l'enregistrement de la tâche.
create or replace function private.taches_notif_affectation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  cfg jsonb; moi text; anciens text[];
begin
  begin
    select data -> 'notifTaches' into cfg from public.settings where id = 'options';
    if not coalesce((cfg ->> 'affectation')::boolean, false) then return null; end if;
    if new.archived_at is not null or new.status is not distinct from 'Terminé' then return null; end if;
    moi := private.my_person();
    anciens := case when tg_op = 'UPDATE' then coalesce(old.owners, '{}') else '{}' end;
    insert into private.taches_notif (person_id, task_id, kind, par)
      select distinct o, new.id, 'affectation', moi
      from unnest(new.owners) o
      where o is not null and o is distinct from moi and not (o = any(anciens))
        and exists (select 1 from public.app_users u where u.id = o)
      on conflict do nothing;
  exception when others then
    raise warning 'taches_notif_affectation : %', sqlerrm;
  end;
  return null;
end $function$;

drop trigger if exists tasks_notif_affectation on public.tasks;
create trigger tasks_notif_affectation
  after insert or update of owners on public.tasks
  for each row execute function private.taches_notif_affectation();

-- Contenu d'un email : nouvelles = tâches confiées, demain = tâches à rendre demain.
-- Chaque ligne : {nom, projet, due, par}. Renvoie null s'il n'y a rien à dire.
create or replace function private.taches_notif_email(pid text, nouvelles jsonb, demain jsonb, exemple boolean default false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  em text; nm text; nn int := jsonb_array_length(coalesce(nouvelles, '[]'));
  nd int := jsonb_array_length(coalesce(demain, '[]'));
  td text := 'padding:7px 10px;border-bottom:1px solid #eceae4;font-size:14px;vertical-align:top';
  sec text := 'margin:26px 0 8px;font-size:16px;font-family:Arial,sans-serif';
  rows_n text; rows_d text; body text; subj text;
begin
  select u.email, p.name into em, nm from public.app_users u join public.people p on p.id = u.id where u.id = pid;
  if em is null or nn + nd = 0 then return null; end if;

  select string_agg(format('<tr><td style="%s"><strong>%s</strong></td><td style="%s;color:#6b6b6b">%s</td><td style="%s;white-space:nowrap">%s</td></tr>',
           td, private.h(coalesce(nullif(x ->> 'nom', ''), 'Sans titre')),
           td, private.h(concat_ws(' · ', nullif(x ->> 'projet', ''), case when nullif(x ->> 'par', '') is not null then 'confiée par ' || (x ->> 'par') end)),
           td, case when nullif(x ->> 'due', '') is null then '<span style="color:#8a8f8d">Sans date</span>'
                    else 'Pour le ' || to_char((x ->> 'due')::date, 'DD/MM') end), '')
    into rows_n from jsonb_array_elements(coalesce(nouvelles, '[]')) x;
  select string_agg(format('<tr><td style="%s"><strong>%s</strong></td><td style="%s;color:#6b6b6b">%s</td></tr>',
           td, private.h(coalesce(nullif(x ->> 'nom', ''), 'Sans titre')), td, private.h(coalesce(x ->> 'projet', ''))), '')
    into rows_d from jsonb_array_elements(coalesce(demain, '[]')) x;

  body := '<div style="font-family:Arial,Helvetica,sans-serif;color:#1c2321;max-width:640px;margin:0 auto">'
    || '<div style="background:#0f6b66;color:#fff;padding:18px 22px;border-radius:10px 10px 0 0"><div style="font-size:12px;letter-spacing:2px;opacity:.85">'
    || case when exemple then 'EXEMPLE · ' else '' end || 'TES TÂCHES</div>'
    || '<div style="font-size:20px;font-weight:bold;margin-top:4px">'
    || case when nn > 0 and nd > 0 then 'Du nouveau et un rappel pour demain'
            when nn > 0 then case when nn = 1 then 'Une tâche t’a été confiée' else nn || ' tâches t’ont été confiées' end
            else case when nd = 1 then 'Une tâche à rendre demain' else nd || ' tâches à rendre demain' end end
    || '</div></div>'
    || '<div style="border:1px solid #e0e5e3;border-top:0;border-radius:0 0 10px 10px;padding:6px 22px 22px">'
    || '<p style="font-size:15px">Bonjour ' || private.h(split_part(coalesce(nm, ''), ' ', 1)) || ',</p>';
  if nn > 0 then
    body := body || '<h2 style="' || sec || '">' || case when nn = 1 then 'On t’a confié cette tâche' else 'On t’a confié ces tâches (' || nn || ')' end
      || '</h2><table style="width:100%;border-collapse:collapse">' || rows_n || '</table>';
  end if;
  if nd > 0 then
    body := body || '<h2 style="' || sec || ';color:#b3362a">À rendre demain (' || nd || ')</h2><table style="width:100%;border-collapse:collapse">' || rows_d || '</table>';
  end if;
  body := body || '<p style="margin-top:26px"><a href="https://status.clicevent.ma/taches.html" style="background:#0f6b66;color:#fff;text-decoration:none;padding:10px 18px;border-radius:8px;font-size:14px;display:inline-block">Ouvrir mes tâches</a></p>'
    || '<p style="font-size:12px;color:#8a8f8d;margin-top:22px">'
    || case when exemple then 'Ceci est un exemple envoyé depuis Paramètres → Emails des tâches. ' else '' end
    || 'Email automatique de WEEKLY STATUS quand on te confie une tâche ou la veille de sa date limite. Les réglages se trouvent dans Paramètres → Emails des tâches.</p></div></div>';

  subj := case when exemple then '[Exemple] ' else '' end
    || case when nn > 0 and nd > 0 then nn || ' nouvelle' || case when nn > 1 then 's' else '' end || ' tâche' || case when nn > 1 then 's' else '' end
                                        || ' · ' || nd || ' à rendre demain'
            when nn = 1 then 'Nouvelle tâche pour toi : ' || coalesce(nullif(nouvelles -> 0 ->> 'nom', ''), 'Sans titre')
            when nn > 1 then nn || ' nouvelles tâches pour toi'
            when nd = 1 then 'À rendre demain : ' || coalesce(nullif(demain -> 0 ->> 'nom', ''), 'Sans titre')
            else nd || ' tâches à rendre demain' end;
  return jsonb_build_object('from', 'WEEKLY STATUS <weekly-status@ownload.net>', 'to', jsonb_build_array(em), 'subject', left(subj, 180), 'html', body);
end $function$;

-- Toutes les 5 minutes (pg_cron). p_now sert aux essais.
create or replace function private.taches_notif_tick(p_now timestamptz default now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  cfg jsonb; aff boolean; vei boolean; heure int;
  loc timestamp := p_now at time zone 'Africa/Casablanca';
  k text; pid text; e jsonb; emails jsonb := '[]'::jsonb; ids bigint[] := '{}'; pids bigint[];
  nv jsonb; dm jsonb; n int := 0; rid bigint;
begin
  if not pg_try_advisory_xact_lock(hashtext('private.taches_notif_tick')) then return jsonb_build_object('ok', false, 'error', 'busy'); end if;
  select data -> 'notifTaches' into cfg from public.settings where id = 'options';
  aff := coalesce((cfg ->> 'affectation')::boolean, false);
  vei := coalesce((cfg ->> 'veille')::boolean, false);
  heure := coalesce(nullif(cfg ->> 'heure', '')::int, 17);

  -- rappels de la veille : à partir de l'heure choisie, une fois par tâche, personne et date limite
  if vei and extract(hour from loc)::int >= heure then
    insert into private.taches_notif (person_id, task_id, kind, due, created_at)
      select distinct o, t.id, 'veille', t.due, p_now
      from public.tasks t cross join unnest(t.owners) o
      where t.due = loc::date + 1 and t.archived_at is null and t.status is distinct from 'Terminé'
        and exists (select 1 from public.app_users u where u.id = o)
      on conflict do nothing;
  end if;

  -- ce qui n'a plus lieu d'être n'est pas envoyé
  update private.taches_notif q set sent_at = p_now, etat = 'ignoree'
  where q.sent_at is null and (
       (q.kind = 'affectation' and not aff)
    or (q.kind = 'veille' and (not vei or q.due is distinct from loc::date + 1))
    or not exists (select 1 from public.app_users u where u.id = q.person_id)
    or not exists (select 1 from public.tasks t
                   where t.id = q.task_id and q.person_id = any(t.owners) and t.archived_at is null
                     and t.status is distinct from 'Terminé' and (q.kind <> 'veille' or t.due = q.due)));

  if not exists (select 1 from private.taches_notif where sent_at is null) then
    delete from private.taches_notif where created_at < p_now - interval '90 days';
    return jsonb_build_object('ok', true, 'sent', 0);
  end if;
  select decrypted_secret into k from vault.decrypted_secrets where name = 'resend_api_key' limit 1;
  if k is null then return jsonb_build_object('ok', false, 'error', 'no_key'); end if;

  for pid in
    select distinct q.person_id from private.taches_notif q
    where q.sent_at is null and (q.kind = 'veille' or q.created_at <= p_now - interval '2 minutes')
    order by 1 limit 100
  loop
    select array_agg(q.id),
           jsonb_agg(jsonb_build_object('nom', t.name, 'projet', pr.name, 'due', t.due, 'par', pp.name) order by t.due nulls last, t.created_at)
             filter (where q.kind = 'affectation'),
           jsonb_agg(jsonb_build_object('nom', t.name, 'projet', pr.name, 'due', t.due) order by t.created_at)
             filter (where q.kind = 'veille' and not exists (
               select 1 from private.taches_notif a where a.sent_at is null and a.kind = 'affectation' and a.person_id = q.person_id
                 and a.task_id = q.task_id and a.created_at <= p_now - interval '2 minutes'))
      into pids, nv, dm
    from private.taches_notif q
    join public.tasks t on t.id = q.task_id
    left join public.projects pr on pr.id = t.project
    left join public.people pp on pp.id = q.par
    where q.person_id = pid and q.sent_at is null and (q.kind = 'veille' or q.created_at <= p_now - interval '2 minutes');
    e := private.taches_notif_email(pid, coalesce(nv, '[]'::jsonb), coalesce(dm, '[]'::jsonb), false);
    ids := ids || coalesce(pids, '{}');
    if e is not null then emails := emails || jsonb_build_array(e); n := n + 1; end if;
  end loop;

  if n > 0 then
    select net.http_post(url := 'https://api.resend.com/emails/batch',
                         body := emails,
                         headers := jsonb_build_object('Authorization', 'Bearer ' || k, 'Content-Type', 'application/json'),
                         timeout_milliseconds := 15000) into rid;
  end if;
  update private.taches_notif set sent_at = p_now, etat = 'envoyee', request_id = rid where id = any(ids);
  delete from private.taches_notif where created_at < p_now - interval '90 days';
  return jsonb_build_object('ok', true, 'sent', n, 'request_id', rid);
end $function$;

-- Exemple envoyé à l'administrateur qui clique sur « M'envoyer un exemple » (rien n'est mis en file).
create or replace function public.taches_notif_test()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  me text := private.my_person(); k text; nv jsonb; dm jsonb; e jsonb; rid bigint;
  d1 date := (now() at time zone 'Africa/Casablanca')::date + 1;
begin
  if not private.is_admin() or me is null then raise exception 'Réservé aux administrateurs' using errcode = '42501'; end if;
  select jsonb_agg(jsonb_build_object('nom', x.name, 'projet', x.pname, 'due', x.due, 'par', null)) into nv
  from (select t.name, pr.name pname, t.due from public.tasks t left join public.projects pr on pr.id = t.project
        where me = any(t.owners) and t.archived_at is null and t.status is distinct from 'Terminé' and t.due is distinct from d1
        order by t.due nulls last, t.created_at limit 3) x;
  select jsonb_agg(jsonb_build_object('nom', t.name, 'projet', pr.name, 'due', t.due)) into dm
  from public.tasks t left join public.projects pr on pr.id = t.project
  where me = any(t.owners) and t.archived_at is null and t.status is distinct from 'Terminé' and t.due = d1;
  if nv is null and dm is null then
    nv := jsonb_build_array(jsonb_build_object('nom', 'Exemple : préparer le devis', 'projet', 'Projet exemple', 'due', d1 + 6, 'par', null));
  end if;
  e := private.taches_notif_email(me, coalesce(nv, '[]'::jsonb), coalesce(dm, '[]'::jsonb), true);
  if e is null then return jsonb_build_object('ok', false, 'error', 'no_email'); end if;
  select decrypted_secret into k from vault.decrypted_secrets where name = 'resend_api_key' limit 1;
  if k is null then return jsonb_build_object('ok', false, 'error', 'no_key'); end if;
  select net.http_post(url := 'https://api.resend.com/emails/batch', body := jsonb_build_array(e),
                       headers := jsonb_build_object('Authorization', 'Bearer ' || k, 'Content-Type', 'application/json'),
                       timeout_milliseconds := 15000) into rid;
  return jsonb_build_object('ok', true, 'request_id', rid);
end $function$;

-- Droits : rien d'exécutable par anon ; seul l'exemple est appelable par un compte connecté (il vérifie le rôle).
revoke execute on function private.taches_notif_affectation() from public, anon, authenticated;
revoke execute on function private.taches_notif_email(text, jsonb, jsonb, boolean) from public, anon, authenticated;
revoke execute on function private.taches_notif_tick(timestamptz) from public, anon, authenticated;
revoke execute on function public.taches_notif_test() from public, anon;
grant execute on function public.taches_notif_test() to authenticated;

-- Toutes les 5 minutes
select cron.schedule('taches-notif', '*/5 * * * *', 'select private.taches_notif_tick()');
