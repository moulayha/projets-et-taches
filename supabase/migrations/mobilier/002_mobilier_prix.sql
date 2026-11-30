-- Prix de location par jour (article) et montant des réservations.
-- La réservation garde le prix du jour au moment où elle est faite (modifiable ensuite, ex. remise) :
-- changer le tarif de l'article ne change pas les réservations déjà passées.
-- Nombre de jours = du jour de sortie au jour de retour, inclus.

alter table public.mobilier_articles
  add column prix_jour numeric(10,2) check (prix_jour >= 0);

alter table public.mobilier_reservations
  add column prix_jour numeric(10,2) check (prix_jour >= 0),
  add column jours integer generated always as (fin - debut + 1) stored,
  add column montant numeric(12,2) generated always as (quantite * coalesce(prix_jour, 0) * (fin - debut + 1)) stored;

create or replace function private.mobilier_prix_defaut()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.prix_jour is null then
    select a.prix_jour into new.prix_jour from public.mobilier_articles a where a.id = new.article_id;
  end if;
  return new;
end $$;

create trigger mobilier_prix_defaut
  before insert on public.mobilier_reservations
  for each row execute function private.mobilier_prix_defaut();
