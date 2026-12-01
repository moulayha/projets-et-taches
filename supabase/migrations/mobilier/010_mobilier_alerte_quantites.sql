-- Le responsable dépôt sort moins de pièces que commandé → la personne qui a créé le projet est prévenue
-- (à défaut, celle qui a passé la commande) :
--   · une alerte dans l'application (cloche 🔔 en haut de la page, avec le nombre de non lues) ;
--   · une notification sur ses appareils, si elle l'a activée (Web Push, même page fermée).
-- L'alerte est créée par la fonction mobilier-depot au pointage de la ligne. Une ligne repointée remplace
-- son alerte précédente. Les clés VAPID sont celles des notifications du dépôt (mobilier_push_config).

create table public.mobilier_notifs (
  id uuid primary key default gen_random_uuid(),
  person_id text not null,
  commande_id uuid references public.mobilier_commandes(id) on delete cascade,
  reservation_id uuid references public.mobilier_reservations(id) on delete cascade,
  titre text not null,
  texte text not null,
  created_at timestamptz not null default now(),
  lu_le timestamptz
);
create index mobilier_notifs_person on public.mobilier_notifs (person_id, created_at desc);
create index mobilier_notifs_commande on public.mobilier_notifs (commande_id);
create index mobilier_notifs_reservation on public.mobilier_notifs (reservation_id);

alter table public.mobilier_notifs enable row level security;
revoke all on public.mobilier_notifs from anon, authenticated;
grant select, delete on public.mobilier_notifs to authenticated;
grant update (lu_le) on public.mobilier_notifs to authenticated;
create policy "mobilier_notifs: les miennes" on public.mobilier_notifs for select to authenticated
  using (person_id = (select private.my_person()));
create policy "mobilier_notifs: marquer lue" on public.mobilier_notifs for update to authenticated
  using (person_id = (select private.my_person())) with check (person_id = (select private.my_person()));
create policy "mobilier_notifs: effacer" on public.mobilier_notifs for delete to authenticated
  using (person_id = (select private.my_person()));
alter publication supabase_realtime add table public.mobilier_notifs;

-- Appareils (navigateurs) du bureau abonnés aux notifications : uniquement par les fonctions ci-dessous.
create table public.mobilier_bureau_push (
  id uuid primary key default gen_random_uuid(),
  person_id text not null,
  endpoint text not null unique,
  p256dh text not null,
  auth text not null,
  created_at timestamptz not null default now()
);
create index mobilier_bureau_push_person on public.mobilier_bureau_push (person_id);
alter table public.mobilier_bureau_push enable row level security;
revoke all on public.mobilier_bureau_push from anon, authenticated;

-- Clé publique VAPID (pour abonner le navigateur)
create or replace function public.mobilier_push_bureau_cle()
returns text language sql stable security definer set search_path = '' as $$
  select c.vapid_public from public.mobilier_push_config c where c.id = 1 and private.is_member();
$$;

-- Abonner ce navigateur pour la personne connectée (un navigateur partagé passe à la dernière personne).
create or replace function public.mobilier_push_bureau_abonner(p_endpoint text, p_p256dh text, p_auth text)
returns void language plpgsql security definer set search_path = '' as $$
declare me text := private.my_person();
begin
  if me is null then raise exception 'non autorisé' using errcode = '42501'; end if;
  if coalesce(p_endpoint, '') !~ '^https://' or coalesce(p_p256dh, '') = '' or coalesce(p_auth, '') = '' then
    raise exception 'abonnement invalide' using errcode = '22023';
  end if;
  insert into public.mobilier_bureau_push (person_id, endpoint, p256dh, auth)
  values (me, p_endpoint, p_p256dh, p_auth)
  on conflict (endpoint) do update set person_id = excluded.person_id, p256dh = excluded.p256dh, auth = excluded.auth;
end $$;

create or replace function public.mobilier_push_bureau_desabonner(p_endpoint text)
returns void language sql security definer set search_path = '' as $$
  delete from public.mobilier_bureau_push where endpoint = p_endpoint and person_id = private.my_person();
$$;

revoke all on function public.mobilier_push_bureau_cle(), public.mobilier_push_bureau_abonner(text, text, text),
  public.mobilier_push_bureau_desabonner(text) from public, anon;
grant execute on function public.mobilier_push_bureau_cle(), public.mobilier_push_bureau_abonner(text, text, text),
  public.mobilier_push_bureau_desabonner(text) to authenticated;
