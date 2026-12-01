-- Traiter les pièces manquantes au retour (onglet Mobilier → Alertes, admins) :
--   « Déduit »     : perdues ou détruites → le stock de l'article baisse d'autant ;
--   « Réparation » : cassées → passent « hors service » (le stock utilisable baisse, le total reste) ;
--   « Retrouvé »   : finalement rentrées → la quantité rentrée est corrigée, plus de manquant.
-- Une fois traité, le manquant ne remonte plus dans les alertes.

alter table public.mobilier_reservations
  add column manquant_traite text check (manquant_traite in ('Déduit', 'Réparation', 'Retrouvé')),
  add column manquant_traite_le timestamptz,
  add column manquant_traite_par text;

create or replace function public.mobilier_manquant_traiter(p_ligne uuid, p_action text)
returns void language plpgsql security definer set search_path = '' as $$
declare l public.mobilier_reservations; m integer;
begin
  if not private.is_admin() then raise exception 'Réservé aux administrateurs' using errcode = '42501'; end if;
  if p_action not in ('Déduit', 'Réparation', 'Retrouvé') then raise exception 'Action inconnue' using errcode = '22023'; end if;
  select * into l from public.mobilier_reservations where id = p_ligne for update;
  if not found then raise exception 'Ligne introuvable' using errcode = 'P0002'; end if;
  m := coalesce(l.manquant, 0);
  if m <= 0 or l.manquant_traite is not null then raise exception 'Aucun manquant à traiter sur cette ligne' using errcode = 'P0002'; end if;
  if p_action = 'Déduit' then
    update public.mobilier_articles set quantite = greatest(quantite - m, 0), hors_service = least(hors_service, greatest(quantite - m, 0)) where id = l.article_id;
  elsif p_action = 'Réparation' then
    update public.mobilier_articles set hors_service = least(hors_service + m, quantite) where id = l.article_id;
  else
    update public.mobilier_reservations set qte_retour = coalesce(qte_sortie, quantite) where id = p_ligne;
  end if;
  update public.mobilier_reservations set manquant_traite = p_action, manquant_traite_le = now(), manquant_traite_par = private.my_person() where id = p_ligne;
end $$;
revoke all on function public.mobilier_manquant_traiter(uuid, text) from public, anon;
grant execute on function public.mobilier_manquant_traiter(uuid, text) to authenticated;
