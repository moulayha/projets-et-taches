-- Plusieurs dépôts (lieux de stockage) : Principale, Bengurir, Bureau, Médina.
--
-- · mobilier_lieux    : la liste des dépôts (ordre d'affichage). Le premier (ordre le plus petit) est le dépôt
--                       par défaut : les nouveaux articles y sont rangés.
-- · mobilier_stock    : quantité et pièces hors service d'un article DANS un dépôt. Les colonnes
--                       mobilier_articles.quantite / hors_service deviennent des totaux tenus à jour par la base
--                       (on ne peut plus les modifier directement : on modifie le stock d'un dépôt).
-- · une commande part d'UN dépôt (mobilier_commandes.lieu_id, recopié sur ses lignes) ; le contrôle de
--   surréservation se fait dépôt par dépôt. On ne change le dépôt d'une commande que tant qu'elle est « Réservé ».
-- · un responsable dépôt est rattaché à un dépôt : il ne voit que ses commandes, son inventaire, et ses
--   propositions d'articles y sont rangées.
-- · un inventaire porte sur un dépôt (un seul « En cours » par dépôt).
-- · mobilier_transferts + mobilier_transferer() : un admin déplace des pièces d'un dépôt à un autre
--   (refusé si le dépôt de départ n'en a plus assez pour ses réservations à venir).
-- Tout l'existant (stock, commandes, inventaires, responsables) est rangé dans « Principale ».

-- ------------------------------------------------------------------ dépôts
create table public.mobilier_lieux (
  id uuid primary key default gen_random_uuid(),
  nom text not null unique check (btrim(nom) <> ''),
  ordre integer not null default 0,
  created_at timestamptz not null default now()
);
insert into public.mobilier_lieux (nom, ordre) values ('Principale', 0), ('Bengurir', 1), ('Bureau', 2), ('Médina', 3);

create function private.mobilier_lieu_defaut() returns uuid
language sql stable security definer set search_path = '' as $$
  select id from public.mobilier_lieux order by ordre, created_at limit 1;
$$;

alter table public.mobilier_lieux enable row level security;
revoke all on public.mobilier_lieux from anon, authenticated;
grant select, insert, update on public.mobilier_lieux to authenticated;
create policy "mobilier_lieux: lecture" on public.mobilier_lieux for select to authenticated using ((select private.is_member()));
create policy "mobilier_lieux: admin crée" on public.mobilier_lieux for insert to authenticated with check ((select private.is_admin()));
create policy "mobilier_lieux: admin modifie" on public.mobilier_lieux for update to authenticated
  using ((select private.is_admin())) with check ((select private.is_admin()));

-- ------------------------------------------------------------------ stock par dépôt
create table public.mobilier_stock (
  id uuid primary key default gen_random_uuid(),
  article_id uuid not null references public.mobilier_articles(id) on delete cascade,
  lieu_id uuid not null references public.mobilier_lieux(id) on delete restrict,
  quantite integer not null default 0 check (quantite >= 0),
  hors_service integer not null default 0 check (hors_service >= 0 and hors_service <= quantite),
  unique (article_id, lieu_id)
);
create index mobilier_stock_lieu on public.mobilier_stock (lieu_id);

alter table public.mobilier_stock enable row level security;
revoke all on public.mobilier_stock from anon, authenticated;
grant select, insert, update, delete on public.mobilier_stock to authenticated;
create policy "mobilier_stock: lecture" on public.mobilier_stock for select to authenticated using ((select private.is_member()));
create policy "mobilier_stock: admin crée" on public.mobilier_stock for insert to authenticated with check ((select private.is_admin()));
create policy "mobilier_stock: admin modifie" on public.mobilier_stock for update to authenticated
  using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "mobilier_stock: admin supprime" on public.mobilier_stock for delete to authenticated using ((select private.is_admin()));

-- Totaux de l'article = somme des dépôts
create function private.mobilier_stock_sync() returns trigger
language plpgsql security definer set search_path = '' as $$
declare aid uuid := coalesce(new.article_id, old.article_id);
begin
  perform set_config('mobilier.sync', '1', true);
  update public.mobilier_articles a set quantite = s.q, hors_service = s.h
    from (select coalesce(sum(quantite), 0)::int q, coalesce(sum(hors_service), 0)::int h from public.mobilier_stock where article_id = aid) s
   where a.id = aid and (a.quantite, a.hors_service) is distinct from (s.q, s.h);
  perform set_config('mobilier.sync', '', true);
  return null;
end $$;
create trigger mobilier_stock_sync after insert or update or delete on public.mobilier_stock
  for each row execute function private.mobilier_stock_sync();

-- Les totaux ne se modifient plus directement
create function private.mobilier_article_garde() returns trigger
language plpgsql set search_path = '' as $$
begin
  if (new.quantite, new.hors_service) is distinct from (old.quantite, old.hors_service)
     and coalesce(current_setting('mobilier.sync', true), '') <> '1' then
    raise exception 'Le stock se modifie dépôt par dépôt (fiche article).' using errcode = 'P0001';
  end if;
  return new;
end $$;
create trigger mobilier_article_garde before update on public.mobilier_articles
  for each row execute function private.mobilier_article_garde();

-- Un nouvel article est rangé dans le dépôt par défaut, avec la quantité donnée à la création
create function private.mobilier_article_stock_initial() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.mobilier_stock (article_id, lieu_id, quantite, hors_service)
  values (new.id, private.mobilier_lieu_defaut(), greatest(new.quantite, 0), least(greatest(new.hors_service, 0), greatest(new.quantite, 0)));
  return null;
end $$;
create trigger mobilier_article_stock_initial after insert on public.mobilier_articles
  for each row execute function private.mobilier_article_stock_initial();

-- Reprise : tout le stock actuel dans « Principale »
insert into public.mobilier_stock (article_id, lieu_id, quantite, hors_service)
select id, private.mobilier_lieu_defaut(), quantite, least(hors_service, quantite) from public.mobilier_articles;

-- ------------------------------------------------------------------ commandes et lignes
alter table public.mobilier_commandes add column lieu_id uuid references public.mobilier_lieux(id) on delete restrict;
update public.mobilier_commandes set lieu_id = private.mobilier_lieu_defaut();
alter table public.mobilier_commandes alter column lieu_id set not null, alter column lieu_id set default private.mobilier_lieu_defaut();
create index mobilier_commandes_lieu on public.mobilier_commandes (lieu_id);

alter table public.mobilier_reservations add column lieu_id uuid references public.mobilier_lieux(id) on delete restrict;
update public.mobilier_reservations r set lieu_id = c.lieu_id from public.mobilier_commandes c where c.id = r.commande_id;
alter table public.mobilier_reservations alter column lieu_id set not null;
create index mobilier_reservations_article_lieu on public.mobilier_reservations (article_id, lieu_id);

create or replace function private.mobilier_ligne_depuis_commande() returns trigger
language plpgsql security definer set search_path = '' as $$
declare c public.mobilier_commandes;
begin
  select * into c from public.mobilier_commandes where id = new.commande_id;
  if not found then raise exception 'Commande introuvable' using errcode = 'P0002'; end if;
  new.project_id := c.project_id; new.task_id := c.task_id;
  new.debut := c.debut; new.fin := c.fin; new.statut := c.statut; new.lieu_id := c.lieu_id;
  return new;
end $$;

create or replace function private.mobilier_commande_vers_lignes() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.lieu_id is distinct from old.lieu_id and old.statut <> 'Réservé' then
    raise exception 'Le dépôt ne se change que sur une commande « Réservé ».' using errcode = 'P0001';
  end if;
  if (new.statut, new.debut, new.fin, new.project_id, new.task_id, new.lieu_id) is distinct from (old.statut, old.debut, old.fin, old.project_id, old.task_id, old.lieu_id) then
    update public.mobilier_reservations
       set statut = new.statut, debut = new.debut, fin = new.fin, project_id = new.project_id, task_id = new.task_id, lieu_id = new.lieu_id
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

-- Surréservation : contrôlée dans le dépôt de la commande
create or replace function private.mobilier_controle_stock() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  a public.mobilier_articles;
  dispo integer;
  pic integer;
  jour date;
  ln text;
  q integer := coalesce(new.qte_sortie, new.quantite);
begin
  if new.statut = 'Retourné' then return new; end if;
  select * into a from public.mobilier_articles where id = new.article_id for update;
  select coalesce(sum(s.quantite - s.hors_service), 0)::int into dispo
    from public.mobilier_stock s where s.article_id = new.article_id and s.lieu_id = new.lieu_id;
  select d::date, coalesce(sum(coalesce(r.qte_sortie, r.quantite)), 0)
    into jour, pic
    from generate_series(new.debut, new.fin, interval '1 day') d
    left join public.mobilier_reservations r
      on r.article_id = new.article_id and r.lieu_id = new.lieu_id and r.id <> new.id and r.statut <> 'Retourné'
     and d::date between r.debut and r.fin
   group by d order by 2 desc, 1 limit 1;
  if pic + q > dispo then
    select nom into ln from public.mobilier_lieux where id = new.lieu_id;
    raise exception 'MOBILIER_STOCK: % disponible(s) le % pour « % » au dépôt %', greatest(dispo - pic, 0), to_char(jour, 'DD/MM/YYYY'), a.nom, ln
      using errcode = 'P0001';
  end if;
  return new;
end $$;

-- Changer le dépôt d'une commande revérifie aussi le stock (dans le nouveau dépôt)
drop trigger mobilier_controle_stock on public.mobilier_reservations;
create trigger mobilier_controle_stock before insert or update of article_id, quantite, qte_sortie, debut, fin, statut, lieu_id
  on public.mobilier_reservations for each row execute function private.mobilier_controle_stock();

-- Réserver depuis un dépôt (l'ancienne signature reste valable : dépôt par défaut)
create function public.mobilier_reserver(p_project text, p_task text, p_debut date, p_fin date, p_notes text, p_lignes jsonb, p_lieu uuid)
returns uuid language plpgsql set search_path = '' as $$
declare cid uuid;
begin
  insert into public.mobilier_commandes (project_id, task_id, debut, fin, notes, lieu_id)
  values (p_project, nullif(p_task, ''), p_debut, p_fin, nullif(trim(p_notes), ''), coalesce(p_lieu, private.mobilier_lieu_defaut())) returning id into cid;
  insert into public.mobilier_reservations (commande_id, article_id, project_id, quantite, debut, fin, prix_jour)
  select cid, (l->>'article_id')::uuid, p_project, (l->>'quantite')::int, p_debut, p_fin, (l->>'prix_jour')::numeric
  from jsonb_array_elements(p_lignes) l;
  return cid;
end $$;

-- ------------------------------------------------------------------ pièces sorties d'un dépôt
create function private.mobilier_en_sortie(p_article uuid, p_lieu uuid) returns integer
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(coalesce(r.qte_sortie, r.quantite)), 0)::int
    from public.mobilier_reservations r where r.article_id = p_article and r.lieu_id = p_lieu and r.statut = 'Sorti';
$$;

-- ------------------------------------------------------------------ inventaires par dépôt
alter table public.mobilier_inventaires add column lieu_id uuid references public.mobilier_lieux(id) on delete restrict;
update public.mobilier_inventaires set lieu_id = private.mobilier_lieu_defaut();
alter table public.mobilier_inventaires alter column lieu_id set not null, alter column lieu_id set default private.mobilier_lieu_defaut();
drop index public.mobilier_inventaire_un_seul_en_cours;
create unique index mobilier_inventaire_un_en_cours_par_lieu on public.mobilier_inventaires (lieu_id) where statut = 'En cours';

create or replace function public.mobilier_inventaire_appliquer(p_id uuid) returns integer
language plpgsql security definer set search_path = '' as $$
declare n integer := 0; l record; q integer; lid uuid;
begin
  if not private.is_admin() then raise exception 'Réservé aux administrateurs' using errcode = '42501'; end if;
  select lieu_id into lid from public.mobilier_inventaires where id = p_id and statut in ('En cours', 'Terminé');
  if not found then raise exception 'Inventaire introuvable ou déjà appliqué' using errcode = 'P0002'; end if;
  for l in select * from public.mobilier_inventaire_lignes where inventaire_id = p_id loop
    q := l.qte_comptee + private.mobilier_en_sortie(l.article_id, lid);
    insert into public.mobilier_stock as s (article_id, lieu_id, quantite, hors_service) values (l.article_id, lid, q, 0)
    on conflict (article_id, lieu_id) do update set quantite = excluded.quantite, hors_service = least(s.hors_service, excluded.quantite)
     where s.quantite is distinct from excluded.quantite;
    if found then n := n + 1; end if;
  end loop;
  update public.mobilier_inventaires set statut = 'Appliqué', applique_le = now(), applique_par = private.my_person(),
         termine_le = coalesce(termine_le, now()) where id = p_id;
  return n;
end $$;

-- ------------------------------------------------------------------ manquants : dans le dépôt de la commande
create or replace function public.mobilier_manquant_traiter(p_ligne uuid, p_action text) returns void
language plpgsql security definer set search_path = '' as $$
declare l public.mobilier_reservations; m integer;
begin
  if not private.is_admin() then raise exception 'Réservé aux administrateurs' using errcode = '42501'; end if;
  if p_action not in ('Déduit', 'Réparation', 'Retrouvé') then raise exception 'Action inconnue' using errcode = '22023'; end if;
  select * into l from public.mobilier_reservations where id = p_ligne for update;
  if not found then raise exception 'Ligne introuvable' using errcode = 'P0002'; end if;
  m := coalesce(l.manquant, 0);
  if m <= 0 or l.manquant_traite is not null then raise exception 'Aucun manquant à traiter sur cette ligne' using errcode = 'P0002'; end if;
  if p_action = 'Déduit' then
    update public.mobilier_stock set quantite = greatest(quantite - m, 0), hors_service = least(hors_service, greatest(quantite - m, 0))
     where article_id = l.article_id and lieu_id = l.lieu_id;
  elsif p_action = 'Réparation' then
    update public.mobilier_stock set hors_service = least(hors_service + m, quantite) where article_id = l.article_id and lieu_id = l.lieu_id;
  else
    update public.mobilier_reservations set qte_retour = coalesce(qte_sortie, quantite) where id = p_ligne;
  end if;
  update public.mobilier_reservations set manquant_traite = p_action, manquant_traite_le = now(), manquant_traite_par = private.my_person() where id = p_ligne;
end $$;

-- ------------------------------------------------------------------ responsables et propositions
alter table public.mobilier_depot add column lieu_id uuid references public.mobilier_lieux(id) on delete restrict;
update public.mobilier_depot set lieu_id = private.mobilier_lieu_defaut();
alter table public.mobilier_depot alter column lieu_id set not null, alter column lieu_id set default private.mobilier_lieu_defaut();

alter table public.mobilier_propositions add column lieu_id uuid references public.mobilier_lieux(id) on delete set null;

create or replace function public.mobilier_proposition_valider(p_id uuid, p_nom text, p_ref text, p_categorie text, p_dimensions text, p_couleur text, p_prix numeric, p_emplacement text, p_quantite integer)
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
  -- le stock créé dans le dépôt par défaut va dans le dépôt du responsable qui a proposé l'article
  if pr.lieu_id is not null then update public.mobilier_stock set lieu_id = pr.lieu_id where article_id = aid; end if;
  update public.mobilier_propositions set statut = 'Validé', article_id = aid, traite_par = private.my_person(), traite_le = now() where id = p_id;
  return aid;
end $$;

-- ------------------------------------------------------------------ transferts entre dépôts
create table public.mobilier_transferts (
  id uuid primary key default gen_random_uuid(),
  article_id uuid not null references public.mobilier_articles(id) on delete cascade,
  de_lieu uuid not null references public.mobilier_lieux(id) on delete restrict,
  vers_lieu uuid not null references public.mobilier_lieux(id) on delete restrict,
  quantite integer not null check (quantite > 0),
  note text,
  par text default private.my_person(),
  created_at timestamptz not null default now()
);
create index mobilier_transferts_article on public.mobilier_transferts (article_id, created_at desc);
alter table public.mobilier_transferts enable row level security;
revoke all on public.mobilier_transferts from anon, authenticated;
grant select on public.mobilier_transferts to authenticated;
create policy "mobilier_transferts: lecture" on public.mobilier_transferts for select to authenticated using ((select private.is_member()));

create function public.mobilier_transferer(p_article uuid, p_de uuid, p_vers uuid, p_qte integer, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare s public.mobilier_stock; pic integer; libre integer; a text; ln text;
begin
  if not private.is_admin() then raise exception 'Réservé aux administrateurs' using errcode = '42501'; end if;
  if p_de = p_vers then raise exception 'Choisis deux dépôts différents.' using errcode = '22023'; end if;
  if coalesce(p_qte, 0) < 1 then raise exception 'Indique un nombre de pièces.' using errcode = '22023'; end if;
  if not exists (select 1 from public.mobilier_lieux where id = p_vers) then raise exception 'Dépôt introuvable' using errcode = 'P0002'; end if;
  perform 1 from public.mobilier_articles where id = p_article for update;
  select * into s from public.mobilier_stock where article_id = p_article and lieu_id = p_de for update;
  -- pièces déjà engagées au départ : sorties en ce moment, ou réservées un jour à venir (pic journalier)
  select coalesce(max(n), 0) into pic from (
    select d::date, sum(coalesce(r.qte_sortie, r.quantite)) n
      from generate_series(current_date, greatest(current_date, (select max(fin) from public.mobilier_reservations
             where article_id = p_article and lieu_id = p_de and statut <> 'Retourné')), interval '1 day') d
      join public.mobilier_reservations r on r.article_id = p_article and r.lieu_id = p_de and r.statut <> 'Retourné'
       and (r.statut = 'Sorti' or d::date between r.debut and r.fin)
     group by 1) x;
  libre := coalesce(s.quantite, 0) - coalesce(s.hors_service, 0) - pic;
  if p_qte > libre then
    select nom into a from public.mobilier_articles where id = p_article;
    select nom into ln from public.mobilier_lieux where id = p_de;
    raise exception 'MOBILIER_STOCK: % pièce(s) de « % » transférable(s) depuis %', greatest(libre, 0), a, ln using errcode = 'P0001';
  end if;
  update public.mobilier_stock set quantite = quantite - p_qte where id = s.id;
  insert into public.mobilier_stock as t (article_id, lieu_id, quantite) values (p_article, p_vers, p_qte)
  on conflict (article_id, lieu_id) do update set quantite = t.quantite + excluded.quantite;
  insert into public.mobilier_transferts (article_id, de_lieu, vers_lieu, quantite, note) values (p_article, p_de, p_vers, p_qte, nullif(trim(p_note), ''));
end $$;

-- Supprimer un dépôt vide et sans historique (admins)
create function public.mobilier_lieu_supprimer(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_admin() then raise exception 'Réservé aux administrateurs' using errcode = '42501'; end if;
  if (select count(*) from public.mobilier_lieux) <= 1 then raise exception 'Il faut garder au moins un dépôt.' using errcode = 'P0001'; end if;
  if exists (select 1 from public.mobilier_stock where lieu_id = p_id and quantite > 0) then
    raise exception 'Ce dépôt a encore du stock : transfère-le d’abord.' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.mobilier_commandes where lieu_id = p_id) or exists (select 1 from public.mobilier_inventaires where lieu_id = p_id)
     or exists (select 1 from public.mobilier_depot where lieu_id = p_id) or exists (select 1 from public.mobilier_transferts where de_lieu = p_id or vers_lieu = p_id) then
    raise exception 'Ce dépôt a des commandes, inventaires, responsables ou transferts : il ne peut pas être supprimé.' using errcode = 'P0001';
  end if;
  delete from public.mobilier_stock where lieu_id = p_id;
  delete from public.mobilier_lieux where id = p_id;
end $$;

revoke execute on function public.mobilier_transferer(uuid, uuid, uuid, integer, text) from public, anon;
revoke execute on function public.mobilier_lieu_supprimer(uuid) from public, anon;
revoke execute on function public.mobilier_reserver(text, text, date, date, text, jsonb, uuid) from public, anon;
grant execute on function public.mobilier_transferer(uuid, uuid, uuid, integer, text) to authenticated;
grant execute on function public.mobilier_lieu_supprimer(uuid) to authenticated;
grant execute on function public.mobilier_reserver(text, text, date, date, text, jsonb, uuid) to authenticated;

alter publication supabase_realtime add table public.mobilier_lieux, public.mobilier_stock, public.mobilier_transferts;
