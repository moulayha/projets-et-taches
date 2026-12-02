-- mobilier_depot a des droits par colonne (le hash du jeton reste caché) :
-- le bureau doit aussi pouvoir lire, choisir et changer le dépôt de chaque responsable.
grant select (lieu_id), insert (lieu_id), update (lieu_id) on public.mobilier_depot to authenticated;
