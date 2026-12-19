-- Pointage aussi depuis l'application Dépôt (responsables de dépôt, table mobilier_depot).
--
-- Une personne de l'appli Dépôt peut être reliée à son intervenant de لاكيس (mobilier_depot.ouvrier_id) :
-- ses pointages sont alors enregistrés au nom de l'intervenant, quelle que soit l'appli utilisée, et une
-- entrée faite dans l'une se ferme par une sortie faite dans l'autre. Une personne non reliée pointe à son
-- propre nom (caisse_pointages.depot_id). Chaque pointage a donc soit ouvrier_id, soit depot_id.
-- La source « depot » indique un scan fait dans l'appli Dépôt.

alter table public.mobilier_depot
  add column if not exists ouvrier_id uuid references public.caisse_ouvriers(id) on delete set null;
create unique index if not exists mobilier_depot_ouvrier_key on public.mobilier_depot (ouvrier_id) where ouvrier_id is not null;

alter table public.caisse_pointages alter column ouvrier_id drop not null;
alter table public.caisse_pointages
  add column if not exists depot_id uuid references public.mobilier_depot(id) on delete restrict;
alter table public.caisse_pointages
  add constraint caisse_pointages_qui_ck check ((ouvrier_id is not null) <> (depot_id is not null));
alter table public.caisse_pointages
  add constraint caisse_pointages_depot_cle_key unique (depot_id, cle_client);
alter table public.caisse_pointages drop constraint if exists caisse_pointages_source_check;
alter table public.caisse_pointages
  add constraint caisse_pointages_source_check check (source in ('app', 'depot', 'saisie'));
create index if not exists caisse_pointages_depot_idx on public.caisse_pointages (depot_id, pointe_le desc);

-- Les personnes de l'appli Dépôt, pour l'onglet Pointages de la caisse (sans exiger le droit de voir le Mobilier).
create or replace function public.pointage_personnes_depot()
returns table (id uuid, nom text, actif boolean, ouvrier_id uuid)
language sql stable security definer set search_path = '' as $$
  select d.id, d.nom, d.actif, d.ouvrier_id from public.mobilier_depot d
  where (select private.droit('pointage.voir')) > 0
  order by d.nom;
$$;
revoke all on function public.pointage_personnes_depot() from public, anon;
grant execute on function public.pointage_personnes_depot() to authenticated;

-- Relier (ou délier, p_ouvrier null) une personne de l'appli Dépôt à son intervenant de لاكيس.
-- Ses pointages déjà faits à son propre nom passent au nom de l'intervenant (et inversement au déliage).
create or replace function public.pointage_lier_depot(p_depot uuid, p_ouvrier uuid)
returns void
language plpgsql security definer set search_path = '' as $$
declare ancien uuid;
begin
  if (select private.droit('pointage.depots')) <= 0 then raise exception 'interdit' using errcode = '42501'; end if;
  select ouvrier_id into ancien from public.mobilier_depot where id = p_depot for update;
  if not found then raise exception 'introuvable'; end if;
  if ancien is not distinct from p_ouvrier then return; end if;
  if p_ouvrier is not null and exists (select 1 from public.mobilier_depot where ouvrier_id = p_ouvrier and id <> p_depot) then
    raise exception 'Cet intervenant est déjà relié à une autre personne du dépôt.';
  end if;
  update public.mobilier_depot set ouvrier_id = p_ouvrier where id = p_depot;
  if p_ouvrier is not null then
    update public.caisse_pointages set ouvrier_id = p_ouvrier, depot_id = null where depot_id = p_depot;
  else
    update public.caisse_pointages set depot_id = p_depot, ouvrier_id = null where ouvrier_id = ancien and source = 'depot';
  end if;
end $$;
revoke all on function public.pointage_lier_depot(uuid, uuid) from public, anon;
grant execute on function public.pointage_lier_depot(uuid, uuid) to authenticated;

-- Les personnes présentes dans les deux applis, reliées d'office par leur nom.
update public.mobilier_depot d set ouvrier_id = o.id
from public.caisse_ouvriers o
where d.ouvrier_id is null and lower(btrim(d.nom)) = lower(btrim(o.nom))
  and not exists (select 1 from public.mobilier_depot x where x.ouvrier_id = o.id);
