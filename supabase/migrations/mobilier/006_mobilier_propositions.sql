-- Nouvel article proposé par le dépôt (application dépôt, bouton « Nouvel article ») :
-- le responsable envoie une photo et une quantité (et une note facultative). Le bureau complète
-- la fiche (nom, catégorie, prix…) et un admin la valide : l'article entre alors au catalogue.
-- Tant qu'elle n'est pas validée, une proposition n'est ni dans le catalogue ni réservable.

create table public.mobilier_propositions (
  id uuid primary key default gen_random_uuid(),
  photo_path text,
  quantite integer not null check (quantite > 0),
  note text,
  propose_par text,
  created_at timestamptz not null default now(),
  statut text not null default 'À valider' check (statut in ('À valider', 'Validé', 'Refusé')),
  article_id uuid references public.mobilier_articles(id) on delete set null,
  traite_par text,
  traite_le timestamptz
);
create index mobilier_propositions_statut on public.mobilier_propositions (statut, created_at);

alter table public.mobilier_propositions enable row level security;
create policy "mobilier_propositions: lecture" on public.mobilier_propositions for select to authenticated using ((select private.is_member()));
create policy "mobilier_propositions: admin modifie" on public.mobilier_propositions for update to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "mobilier_propositions: admin supprime" on public.mobilier_propositions for delete to authenticated using ((select private.is_admin()));
revoke all on public.mobilier_propositions from anon;
grant select, update, delete on public.mobilier_propositions to authenticated;
alter publication supabase_realtime add table public.mobilier_propositions;

-- Valider : crée l'article (avec la photo du dépôt) et clôt la proposition. Admins et super admins.
create or replace function public.mobilier_proposition_valider(p_id uuid, p_nom text, p_ref text, p_categorie text, p_dimensions text,
  p_couleur text, p_prix numeric, p_emplacement text, p_quantite integer)
returns uuid language plpgsql security definer set search_path = '' as $$
declare pr public.mobilier_propositions; aid uuid;
begin
  if not private.is_admin() then raise exception 'Réservé aux administrateurs' using errcode = '42501'; end if;
  select * into pr from public.mobilier_propositions where id = p_id for update;
  if not found or pr.statut <> 'À valider' then raise exception 'Proposition introuvable ou déjà traitée' using errcode = 'P0002'; end if;
  if coalesce(trim(p_nom), '') = '' then raise exception 'Le nom est obligatoire' using errcode = '22023'; end if;
  insert into public.mobilier_articles (nom, ref, categorie, dimensions, couleur, prix_jour, emplacement, quantite, photo_path, notes)
  values (trim(p_nom), nullif(trim(p_ref), ''), nullif(trim(p_categorie), ''), nullif(trim(p_dimensions), ''), nullif(trim(p_couleur), ''),
          p_prix, nullif(trim(p_emplacement), ''), greatest(coalesce(p_quantite, pr.quantite), 0), pr.photo_path,
          'Ajouté par le dépôt' || coalesce(' (' || pr.propose_par || ')', '') || ' le ' || to_char(pr.created_at, 'DD/MM/YYYY') || coalesce(' — ' || pr.note, ''))
  returning id into aid;
  update public.mobilier_propositions set statut = 'Validé', article_id = aid, traite_par = private.my_person(), traite_le = now() where id = p_id;
  return aid;
end $$;

create or replace function public.mobilier_proposition_refuser(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_admin() then raise exception 'Réservé aux administrateurs' using errcode = '42501'; end if;
  update public.mobilier_propositions set statut = 'Refusé', traite_par = private.my_person(), traite_le = now()
   where id = p_id and statut = 'À valider';
  if not found then raise exception 'Proposition introuvable ou déjà traitée' using errcode = 'P0002'; end if;
end $$;

revoke all on function public.mobilier_proposition_valider(uuid, text, text, text, text, text, numeric, text, integer) from public, anon;
revoke all on function public.mobilier_proposition_refuser(uuid) from public, anon;
grant execute on function public.mobilier_proposition_valider(uuid, text, text, text, text, text, numeric, text, integer) to authenticated;
grant execute on function public.mobilier_proposition_refuser(uuid) to authenticated;

-- Supprimer ou remplacer une photo demande aussi de pouvoir la lire via l'API de stockage
-- (sans cela, la suppression ne fait rien, sans erreur) : lecture accordée aux admins.
create policy "mobilier-photos: lecture admin" on storage.objects for select to authenticated
  using (bucket_id = 'mobilier-photos' and (select private.is_admin()));
