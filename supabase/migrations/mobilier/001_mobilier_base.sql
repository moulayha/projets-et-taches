-- Module Mobilier : stock du mobilier Clic Event et réservations par projet.
-- Lecture : tous les comptes de app_users. Écriture : superadmin, admin, membre (private.can_edit).
-- La base refuse une réservation qui dépasse le stock disponible un des jours de la période.

create table public.mobilier_articles (
  id uuid primary key default gen_random_uuid(),
  ref text,
  nom text not null check (length(trim(nom)) > 0),
  categorie text,
  dimensions text,
  couleur text,
  quantite integer not null default 1 check (quantite >= 0),
  hors_service integer not null default 0 check (hors_service >= 0),
  emplacement text,
  photo_path text,
  notes text,
  created_at timestamptz not null default now(),
  archived_at timestamptz,
  constraint mobilier_hs_max check (hors_service <= quantite)
);
create unique index mobilier_articles_ref_uniq on public.mobilier_articles (lower(ref)) where ref is not null and ref <> '';

create table public.mobilier_reservations (
  id uuid primary key default gen_random_uuid(),
  article_id uuid not null references public.mobilier_articles(id) on delete cascade,
  project_id text not null references public.projects(id) on delete cascade,
  task_id text references public.tasks(id) on delete set null,
  quantite integer not null check (quantite > 0),
  debut date not null,
  fin date not null,
  statut text not null default 'Option' check (statut in ('Option','Confirmé','Sorti','Retourné')),
  notes text,
  created_by text default private.my_person(),
  created_at timestamptz not null default now(),
  constraint mobilier_periode check (fin >= debut)
);
create index mobilier_resa_article on public.mobilier_reservations (article_id, debut, fin);
create index mobilier_resa_project on public.mobilier_reservations (project_id);
create index mobilier_resa_task on public.mobilier_reservations (task_id);

-- Contrôle du stock : pour chaque jour de la période, réservé (hors « Retourné ») <= quantité - hors service.
create or replace function private.mobilier_controle_stock()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  a public.mobilier_articles;
  pic integer;
  jour date;
begin
  if new.statut = 'Retourné' then return new; end if;
  select * into a from public.mobilier_articles where id = new.article_id for update;
  select d::date, coalesce(sum(r.quantite), 0)
    into jour, pic
    from generate_series(new.debut, new.fin, interval '1 day') d
    left join public.mobilier_reservations r
      on r.article_id = new.article_id and r.id <> new.id and r.statut <> 'Retourné'
     and d::date between r.debut and r.fin
   group by d order by 2 desc, 1 limit 1;
  if pic + new.quantite > a.quantite - a.hors_service then
    raise exception 'MOBILIER_STOCK: % disponible(s) le % pour « % »', greatest(a.quantite - a.hors_service - pic, 0), to_char(jour, 'DD/MM/YYYY'), a.nom
      using errcode = 'P0001';
  end if;
  return new;
end $$;

create trigger mobilier_controle_stock
  before insert or update of article_id, quantite, debut, fin, statut on public.mobilier_reservations
  for each row execute function private.mobilier_controle_stock();

alter table public.mobilier_articles enable row level security;
alter table public.mobilier_reservations enable row level security;

create policy "mobilier_articles: lecture" on public.mobilier_articles for select to authenticated using ((select private.is_member()));
create policy "mobilier_articles: création" on public.mobilier_articles for insert to authenticated with check ((select private.can_edit()));
create policy "mobilier_articles: modification" on public.mobilier_articles for update to authenticated using ((select private.can_edit())) with check ((select private.can_edit()));
create policy "mobilier_articles: suppression" on public.mobilier_articles for delete to authenticated using ((select private.can_edit()));

create policy "mobilier_reservations: lecture" on public.mobilier_reservations for select to authenticated using ((select private.is_member()));
create policy "mobilier_reservations: création" on public.mobilier_reservations for insert to authenticated with check ((select private.can_edit()));
create policy "mobilier_reservations: modification" on public.mobilier_reservations for update to authenticated using ((select private.can_edit())) with check ((select private.can_edit()));
create policy "mobilier_reservations: suppression" on public.mobilier_reservations for delete to authenticated using ((select private.can_edit()));

revoke all on public.mobilier_articles, public.mobilier_reservations from anon;
grant select, insert, update, delete on public.mobilier_articles, public.mobilier_reservations to authenticated;

alter publication supabase_realtime add table public.mobilier_articles, public.mobilier_reservations;

-- Photos : bucket public en lecture (photos de mobilier, chemins aléatoires), écriture réservée aux éditeurs.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('mobilier-photos', 'mobilier-photos', true, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;

create policy "mobilier-photos: ajout" on storage.objects for insert to authenticated
  with check (bucket_id = 'mobilier-photos' and (select private.can_edit()));
create policy "mobilier-photos: modification" on storage.objects for update to authenticated
  using (bucket_id = 'mobilier-photos' and (select private.can_edit()));
create policy "mobilier-photos: suppression" on storage.objects for delete to authenticated
  using (bucket_id = 'mobilier-photos' and (select private.can_edit()));
