-- Ordre d'affichage des familles de mobilier (catalogue, réservation, inventaire du dépôt).
-- Une famille reste le champ « categorie » des articles ; cette table ne garde que sa position.
-- Une famille absente de la table passe après les autres, par ordre alphabétique.
-- Lecture : tous les membres ; écriture : admins (panneau « Familles »). Le dépôt lit via la fonction mobilier-depot.

create table public.mobilier_familles (
  id uuid primary key default gen_random_uuid(),
  nom text not null unique,
  ordre integer not null default 0
);

alter table public.mobilier_familles enable row level security;
revoke all on public.mobilier_familles from anon, authenticated;
grant select, insert, update, delete on public.mobilier_familles to authenticated;
create policy "mobilier_familles: lecture" on public.mobilier_familles for select to authenticated
  using ((select private.is_member()));
create policy "mobilier_familles: admin crée" on public.mobilier_familles for insert to authenticated
  with check ((select private.is_admin()));
create policy "mobilier_familles: admin modifie" on public.mobilier_familles for update to authenticated
  using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "mobilier_familles: admin supprime" on public.mobilier_familles for delete to authenticated
  using ((select private.is_admin()));
alter publication supabase_realtime add table public.mobilier_familles;
