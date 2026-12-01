-- Pointage ligne par ligne par le dépôt, prix fixés par la fiche article, catalogue réservé aux admins.
--
-- 1. Chaque ligne se pointe à la sortie (quantité réellement sortie, jamais plus que commandé)
--    puis au retour (quantité rentrée, jamais plus que sortie). La commande passe « Sorti » quand
--    toutes ses lignes sont sorties et « Retourné » quand toutes sont rentrées (fonction mobilier-depot).
--    Le montant et le stock comptent la quantité sortie dès qu'elle est connue.
-- 2. Le prix d'une ligne est toujours celui de l'article : impossible de le changer sur une réservation.
--    Changer le prix de l'article met à jour les commandes pas encore retournées.
-- 3. Seuls les admins et super admins créent, modifient ou suppriment les articles (et leurs photos).

-- ---------------------------------------------------------------- 1. Pointage
alter table public.mobilier_reservations
  drop column montant,
  drop column manquant,
  add column qte_sortie integer check (qte_sortie >= 0),
  add column sortie_ok_le timestamptz,
  add column retour_ok_le timestamptz;
alter table public.mobilier_reservations
  add constraint mobilier_qte_sortie_max check (qte_sortie <= quantite),
  add constraint mobilier_qte_retour_max check (qte_retour <= coalesce(qte_sortie, quantite)),
  add column montant numeric(12,2) generated always as (coalesce(qte_sortie, quantite) * coalesce(prix_jour, 0) * (fin - debut + 1)) stored,
  add column manquant integer generated always as (case when qte_retour is null then null else greatest(coalesce(qte_sortie, quantite) - qte_retour, 0) end) stored;

-- Le stock compte la quantité sortie dès qu'elle est connue (3 commandées, 2 sorties → 2 occupées).
create or replace function private.mobilier_controle_stock()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  a public.mobilier_articles;
  pic integer;
  jour date;
  q integer := coalesce(new.qte_sortie, new.quantite);
begin
  if new.statut = 'Retourné' then return new; end if;
  select * into a from public.mobilier_articles where id = new.article_id for update;
  select d::date, coalesce(sum(coalesce(r.qte_sortie, r.quantite)), 0)
    into jour, pic
    from generate_series(new.debut, new.fin, interval '1 day') d
    left join public.mobilier_reservations r
      on r.article_id = new.article_id and r.id <> new.id and r.statut <> 'Retourné'
     and d::date between r.debut and r.fin
   group by d order by 2 desc, 1 limit 1;
  if pic + q > a.quantite - a.hors_service then
    raise exception 'MOBILIER_STOCK: % disponible(s) le % pour « % »', greatest(a.quantite - a.hors_service - pic, 0), to_char(jour, 'DD/MM/YYYY'), a.nom
      using errcode = 'P0001';
  end if;
  return new;
end $$;
drop trigger mobilier_controle_stock on public.mobilier_reservations;
create trigger mobilier_controle_stock
  before insert or update of article_id, quantite, qte_sortie, debut, fin, statut on public.mobilier_reservations
  for each row execute function private.mobilier_controle_stock();

-- Quand le bureau change l'état d'une commande à la main, les lignes suivent :
-- en avant, les lignes pas encore pointées le sont (quantités = commandées / sorties) ;
-- en arrière depuis un état entièrement pointé, le pointage correspondant est effacé.
-- (Un dépôt qui dépointe une seule ligne fait reculer la commande sans toucher aux autres lignes.)
create or replace function private.mobilier_commande_vers_lignes()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (new.statut, new.debut, new.fin, new.project_id, new.task_id) is distinct from (old.statut, old.debut, old.fin, old.project_id, old.task_id) then
    update public.mobilier_reservations
       set statut = new.statut, debut = new.debut, fin = new.fin, project_id = new.project_id, task_id = new.task_id
     where commande_id = new.id;
  end if;
  if new.statut is distinct from old.statut then
    if new.statut in ('Sorti', 'Retourné') then
      update public.mobilier_reservations set sortie_ok_le = now(), qte_sortie = coalesce(qte_sortie, quantite)
       where commande_id = new.id and sortie_ok_le is null;
    end if;
    if new.statut = 'Retourné' then
      update public.mobilier_reservations set retour_ok_le = now(), qte_retour = coalesce(qte_retour, coalesce(qte_sortie, quantite))
       where commande_id = new.id and retour_ok_le is null;
    end if;
    if new.statut = 'Réservé' and not exists (select 1 from public.mobilier_reservations where commande_id = new.id and sortie_ok_le is null) then
      update public.mobilier_reservations set sortie_ok_le = null, qte_sortie = null, retour_ok_le = null, qte_retour = null where commande_id = new.id;
    end if;
    if new.statut = 'Sorti' and old.statut = 'Retourné' and not exists (select 1 from public.mobilier_reservations where commande_id = new.id and retour_ok_le is null) then
      update public.mobilier_reservations set retour_ok_le = null, qte_retour = null where commande_id = new.id;
    end if;
  end if;
  return null;
end $$;

-- Les commandes déjà sorties ou retournées (le cas échéant) : lignes pointées comme commandées.
update public.mobilier_reservations r set sortie_ok_le = coalesce(c.sortie_le, now()), qte_sortie = r.quantite
  from public.mobilier_commandes c where c.id = r.commande_id and c.statut in ('Sorti', 'Retourné') and r.sortie_ok_le is null;
update public.mobilier_reservations r set retour_ok_le = coalesce(c.retour_le, now()), qte_retour = coalesce(r.qte_retour, r.qte_sortie)
  from public.mobilier_commandes c where c.id = r.commande_id and c.statut = 'Retourné' and r.retour_ok_le is null;

-- ---------------------------------------------------------------- 2. Prix fixés par l'article
drop trigger mobilier_prix_defaut on public.mobilier_reservations;
drop function private.mobilier_prix_defaut();
create or replace function private.mobilier_prix_article()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' or new.article_id is distinct from old.article_id then
    select a.prix_jour into new.prix_jour from public.mobilier_articles a where a.id = new.article_id;
  elsif new.prix_jour is distinct from old.prix_jour and coalesce(current_setting('mobilier.prix_article', true), '') <> 'on' then
    new.prix_jour := old.prix_jour;  -- le prix ne se change que sur la fiche article
  end if;
  return new;
end $$;
create trigger mobilier_prix_article
  before insert or update on public.mobilier_reservations
  for each row execute function private.mobilier_prix_article();

-- Nouveau prix sur la fiche article → commandes pas encore retournées mises à jour.
create or replace function private.mobilier_prix_propage()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.prix_jour is distinct from old.prix_jour then
    perform set_config('mobilier.prix_article', 'on', true);
    update public.mobilier_reservations r set prix_jour = new.prix_jour
      from public.mobilier_commandes c
     where r.article_id = new.id and c.id = r.commande_id and c.statut <> 'Retourné';
    perform set_config('mobilier.prix_article', 'off', true);
  end if;
  return null;
end $$;
create trigger mobilier_prix_propage
  after update of prix_jour on public.mobilier_articles
  for each row execute function private.mobilier_prix_propage();

-- Les lignes existantes prennent le prix actuel de leur article.
select set_config('mobilier.prix_article', 'on', true);
update public.mobilier_reservations r set prix_jour = a.prix_jour from public.mobilier_articles a
 where a.id = r.article_id and r.prix_jour is distinct from a.prix_jour;
select set_config('mobilier.prix_article', 'off', true);

-- ---------------------------------------------------------------- 3. Catalogue réservé aux admins
drop policy "mobilier_articles: création" on public.mobilier_articles;
drop policy "mobilier_articles: modification" on public.mobilier_articles;
drop policy "mobilier_articles: suppression" on public.mobilier_articles;
create policy "mobilier_articles: admin crée" on public.mobilier_articles for insert to authenticated with check ((select private.is_admin()));
create policy "mobilier_articles: admin modifie" on public.mobilier_articles for update to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "mobilier_articles: admin supprime" on public.mobilier_articles for delete to authenticated using ((select private.is_admin()));

drop policy "mobilier-photos: ajout" on storage.objects;
drop policy "mobilier-photos: modification" on storage.objects;
drop policy "mobilier-photos: suppression" on storage.objects;
create policy "mobilier-photos: ajout" on storage.objects for insert to authenticated
  with check (bucket_id = 'mobilier-photos' and (select private.is_admin()));
create policy "mobilier-photos: modification" on storage.objects for update to authenticated
  using (bucket_id = 'mobilier-photos' and (select private.is_admin()));
create policy "mobilier-photos: suppression" on storage.objects for delete to authenticated
  using (bucket_id = 'mobilier-photos' and (select private.is_admin()));
