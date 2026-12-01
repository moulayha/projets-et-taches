-- Supprimer une commande : admins et super admins seulement.
-- Retirer un article d'une commande : un membre ne le peut que tant que la commande est « Réservé »
-- (une fois sortie, seuls les admins le peuvent).

drop policy "mobilier_commandes: suppression" on public.mobilier_commandes;
create policy "mobilier_commandes: admin supprime" on public.mobilier_commandes for delete to authenticated
  using ((select private.is_admin()));

drop policy "mobilier_reservations: suppression" on public.mobilier_reservations;
create policy "mobilier_reservations: suppression" on public.mobilier_reservations for delete to authenticated
  using ((select private.is_admin()) or ((select private.can_edit()) and statut = 'Réservé'));

-- Familles remises d'aplomb le 01/12/2026 (validé par l'utilisateur) : voir le journal du module.
