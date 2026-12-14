-- Pointage des intervenants dans les dépôts (ateliers), avec لاكيس et un QR code par dépôt.
--
-- 1. Chaque dépôt (mobilier_lieux) peut être ouvert au pointage : sa position GPS, le rayon accepté
--    et la version de son QR code sont dans caisse_pointage_lieux (réglés par le super admin).
-- 2. L'intervenant scanne le QR du dépôt dans لاكيس. La fonction caisse-app vérifie la signature du QR,
--    calcule la distance au dépôt et enregistre une entrée ou une sortie dans caisse_pointages.
--    Un pointage douteux (trop loin, sans GPS, envoyé longtemps après, dépôt sans position) arrive
--    « à valider » ; les autres sont validés tout de suite.
-- 3. La clé qui signe les QR codes est dans caisse_pointage_config, lisible seulement par le serveur
--    (RLS sans aucune règle). Changer la version d'un dépôt rend son ancien QR inutilisable.

-- ---------------------------------------------------------------- Clé des QR codes
create table if not exists public.caisse_pointage_config (
  id integer primary key default 1 check (id = 1),
  secret text not null default encode(extensions.gen_random_bytes(32), 'hex')
);
alter table public.caisse_pointage_config enable row level security;
insert into public.caisse_pointage_config (id) values (1) on conflict (id) do nothing;

-- ---------------------------------------------------------------- Dépôts ouverts au pointage
create table if not exists public.caisse_pointage_lieux (
  lieu_id uuid primary key references public.mobilier_lieux(id) on delete cascade,
  actif boolean not null default true,
  lat double precision check (lat between -90 and 90),
  lng double precision check (lng between -180 and 180),
  rayon_m integer not null default 150 check (rayon_m between 30 and 2000),
  qr_version integer not null default 1 check (qr_version > 0),
  position_le timestamptz,
  position_par text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint caisse_pointage_lieux_position_ck check ((lat is null) = (lng is null))
);
alter table public.caisse_pointage_lieux enable row level security;
create policy "caisse_pointage_lieux: lecture" on public.caisse_pointage_lieux
  for select to authenticated using ((select private.caisse_lecture()));
create policy "caisse_pointage_lieux: super crée" on public.caisse_pointage_lieux
  for insert to authenticated with check ((select private.is_super()));
create policy "caisse_pointage_lieux: super modifie" on public.caisse_pointage_lieux
  for update to authenticated using ((select private.is_super())) with check ((select private.is_super()));
create policy "caisse_pointage_lieux: super supprime" on public.caisse_pointage_lieux
  for delete to authenticated using ((select private.is_super()));
create trigger caisse_pointage_lieux_maj before update on public.caisse_pointage_lieux
  for each row execute function private.caisse_maj();
create trigger caisse_journal after insert or update or delete on public.caisse_pointage_lieux
  for each row execute function private.caisse_journal('lieu_id');

-- ---------------------------------------------------------------- Pointages
create table if not exists public.caisse_pointages (
  id uuid primary key default gen_random_uuid(),
  ouvrier_id uuid not null references public.caisse_ouvriers(id) on delete restrict,
  lieu_id uuid not null references public.mobilier_lieux(id) on delete restrict,
  sens text not null check (sens in ('entree', 'sortie')),
  pointe_le timestamptz not null,               -- heure du scan (heure du téléphone si envoyé plus tard)
  jour date not null,                           -- jour du pointage à l'heure du Maroc
  recu_le timestamptz not null default now(),   -- arrivée au serveur
  lat double precision, lng double precision, precision_m double precision,
  distance_m integer,
  statut text not null default 'validee' check (statut in ('a_valider', 'validee', 'rejetee')),
  motif text check (motif in ('loin', 'sans_gps', 'hors_reseau', 'lieu_sans_position')),
  source text not null default 'app' check (source in ('app', 'saisie')),
  note text,
  cle_client text,
  created_by text default private.my_person(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  validee_par text,
  validee_le timestamptz,
  constraint caisse_pointages_cle_key unique (ouvrier_id, cle_client)
);
create index if not exists caisse_pointages_jour_idx on public.caisse_pointages (jour desc);
create index if not exists caisse_pointages_ouvrier_idx on public.caisse_pointages (ouvrier_id, pointe_le desc);
alter table public.caisse_pointages enable row level security;
create policy "caisse_pointages: lecture" on public.caisse_pointages
  for select to authenticated using ((select private.caisse_lecture()));
create policy "caisse_pointages: création" on public.caisse_pointages
  for insert to authenticated with check ((select private.caisse_ecriture()));
create policy "caisse_pointages: modification" on public.caisse_pointages
  for update to authenticated using ((select private.caisse_ecriture())) with check ((select private.caisse_ecriture()));
create policy "caisse_pointages: suppression" on public.caisse_pointages
  for delete to authenticated using ((select private.is_super()));
create trigger caisse_pointages_maj before update on public.caisse_pointages
  for each row execute function private.caisse_maj();
create trigger caisse_pointages_valid before insert or update on public.caisse_pointages
  for each row execute function private.caisse_validation();
create trigger caisse_journal after insert or update or delete on public.caisse_pointages
  for each row execute function private.caisse_journal('id');

-- La caisse (bureau) se met à jour en direct.
alter publication supabase_realtime add table public.caisse_pointages;
alter publication supabase_realtime add table public.caisse_pointage_lieux;
