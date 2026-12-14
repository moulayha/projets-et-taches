-- =====================================================================================
-- Droits : rôles sur mesure (option C, choisie par Moulay le 14/12/2026)
--
-- Chaque compte a un rôle (app_users.role -> roles.id). Un rôle règle 29 actions, chacune
-- avec une portée : 0 = non, 1 = ses projets / les siennes, 2 = les tâches de ses projets,
-- 3 = tout. Le rôle « Super admin » est protégé : il a toujours tout.
-- Les 5 rôles d'aujourd'hui sont recréés avec exactement leurs droits actuels, plus :
--   - Membre : modifie aussi les projets où il est nommé (responsable, pilote, créa, production) ;
--     supprime ses tâches et celles de ses projets, plus celles des autres.
--   - l'accès caisse vient désormais du rôle (la table caisse_acces n'est plus lue).
-- Rejouable : chaque objet est créé avec « if not exists » ou remplacé.
-- =====================================================================================

begin;

-- ---------------------------------------------------------------- 1. Catalogue des actions
create table if not exists public.droits_actions (
  cle text primary key,
  module text not null,
  libelle text not null,
  portee text not null check (portee in ('b', 'p', 't')),   -- b : non/oui ; p : non/ses projets/tous ; t : non/les siennes/ses projets/toutes
  ordre int not null
);
alter table public.droits_actions enable row level security;

insert into public.droits_actions (cle, module, libelle, portee, ordre) values
  ('projets.voir',         'Projets',        'Voir les projets', 'b', 10),
  ('projets.creer',        'Projets',        'Créer un projet', 'b', 11),
  ('projets.modifier',     'Projets',        'Modifier un projet (nom, dates, équipe, client, notes…)', 'p', 12),
  ('projets.etat',         'Projets',        'Changer l’état d’avancement', 'p', 13),
  ('projets.archiver',     'Projets',        'Archiver ou désarchiver un projet', 'p', 14),
  ('projets.supprimer',    'Projets',        'Supprimer un projet', 'p', 15),
  ('projets.facturation',  'Projets',        'Changer l’état de facturation', 'p', 16),
  ('projets.clients',      'Projets',        'Gérer les clients et leurs fiches', 'b', 17),
  ('taches.voir',          'Tâches',         'Voir les tâches', 'b', 20),
  ('taches.creer',         'Tâches',         'Créer une tâche (et ajouter celles des modèles)', 'b', 21),
  ('taches.modifier',      'Tâches',         'Modifier et cocher une tâche', 't', 22),
  ('taches.supprimer',     'Tâches',         'Supprimer une tâche', 't', 23),
  ('mobilier.voir',        'Mobilier',       'Voir le catalogue et les réservations', 'b', 30),
  ('mobilier.reserver',    'Mobilier',       'Réserver du mobilier', 'b', 31),
  ('mobilier.commander',   'Mobilier',       'Passer et modifier une commande', 'b', 32),
  ('mobilier.stock',       'Mobilier',       'Gérer le stock, les articles et les dépôts', 'b', 33),
  ('mobilier.inventaire',  'Mobilier',       'Faire un inventaire', 'b', 34),
  ('mobilier.depot',       'Mobilier',       'Gérer les responsables dépôt et leurs liens', 'b', 35),
  ('caisse.voir',          'Caisse',         'Voir la caisse', 'b', 40),
  ('caisse.saisir',        'Caisse',         'Saisir avances, dépenses, factures, recettes', 'b', 41),
  ('caisse.valider',       'Caisse',         'Valider ou rejeter, arrêter un mois', 'b', 42),
  ('caisse.corriger',      'Caisse',         'Corriger ou supprimer un mouvement enregistré, rouvrir un mois', 'b', 43),
  ('caisse.reglages',      'Caisse',         'Gérer intervenants, catégories et réglages', 'b', 44),
  ('pointage.voir',        'Pointage',       'Voir les pointages des intervenants dans les dépôts', 'b', 46),
  ('pointage.valider',     'Pointage',       'Valider ou rejeter un pointage, corriger une heure, ajouter un oubli', 'b', 47),
  ('pointage.supprimer',   'Pointage',       'Supprimer un pointage', 'b', 48),
  ('pointage.depots',      'Pointage',       'Ouvrir ou suspendre un dépôt au pointage, fixer sa position, imprimer son QR code', 'b', 49),
  ('admin.listes',         'Administration', 'Modifier états, étiquettes, typologies et équipe', 'b', 50),
  ('admin.modeles',        'Administration', 'Modifier les modèles de tâches', 'b', 51),
  ('admin.emails',         'Administration', 'Régler les emails (hebdomadaire et tâches)', 'b', 52),
  ('admin.sauvegarde',     'Administration', 'Télécharger une sauvegarde', 'b', 53),
  ('admin.comptes',        'Administration', 'Créer et modifier les comptes', 'b', 54),
  ('admin.roles',          'Administration', 'Créer et modifier les rôles', 'b', 55)
on conflict (cle) do update set module = excluded.module, libelle = excluded.libelle, portee = excluded.portee, ordre = excluded.ordre;

-- ---------------------------------------------------------------- 2. Rôles
create table if not exists public.roles (
  id text primary key,
  nom text not null unique check (length(btrim(nom)) between 1 and 60),
  description text,
  droits jsonb not null default '{}'::jsonb,
  protege boolean not null default false,
  ordre int not null default 100,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by text
);
alter table public.roles enable row level security;

-- droits d'un rôle sous forme {action: portée}, à partir d'une liste (action, portée)
create or replace function private.droits_json(p jsonb) returns jsonb
language sql stable set search_path = '' as $$
  select coalesce(jsonb_object_agg(a.cle, coalesce((p ->> a.cle)::int, 0)), '{}'::jsonb) from public.droits_actions a;
$$;

insert into public.roles (id, nom, description, droits, protege, ordre) values
  ('superadmin', 'Super admin', 'A tous les droits. Son compte est protégé : seul un autre super admin peut le modifier.', '{}', true, 1),
  ('admin', 'Administrateur', 'Modifie tous les projets et toutes les tâches, gère le mobilier, les paramètres et les comptes.',
    '{"projets.voir":3,"projets.creer":3,"projets.modifier":3,"projets.etat":3,"projets.archiver":3,"projets.supprimer":3,"projets.facturation":3,"projets.clients":3,
      "taches.voir":3,"taches.creer":3,"taches.modifier":3,"taches.supprimer":3,
      "mobilier.voir":3,"mobilier.reserver":3,"mobilier.commander":3,"mobilier.stock":3,"mobilier.inventaire":3,
      "admin.listes":3,"admin.modeles":3,"admin.emails":3,"admin.sauvegarde":3,"admin.comptes":3}', false, 2),
  ('member', 'Membre', 'Crée des projets et modifie ceux où il est nommé ; modifie toutes les tâches, supprime celles de ses projets ; réserve et commande du mobilier.',
    '{"projets.voir":3,"projets.creer":3,"projets.modifier":1,"projets.etat":1,"projets.archiver":1,"projets.supprimer":1,"projets.facturation":1,
      "taches.voir":3,"taches.creer":3,"taches.modifier":3,"taches.supprimer":2,
      "mobilier.voir":3,"mobilier.reserver":3,"mobilier.commander":3}', false, 3),
  ('billing', 'Facturation', 'Consulte tout ; change la facturation, archive les projets, gère les fiches clients ; saisit et valide en caisse.',
    '{"projets.voir":3,"projets.archiver":3,"projets.facturation":3,"projets.clients":3,
      "taches.voir":3,"mobilier.voir":3,"caisse.voir":3,"caisse.saisir":3,"caisse.valider":3,"pointage.voir":3,"pointage.valider":3}', false, 4),
  ('viewer', 'Lecture seule', 'Consulte les projets, les tâches et le mobilier sans rien modifier.',
    '{"projets.voir":3,"taches.voir":3,"mobilier.voir":3}', false, 5),
  ('viewer_caisse', 'Lecture seule + Caisse', 'Comme « Lecture seule », et consulte aussi la caisse.',
    '{"projets.voir":3,"taches.voir":3,"mobilier.voir":3,"caisse.voir":3,"pointage.voir":3}', false, 6)
on conflict (id) do nothing;
update public.roles set droits = private.droits_json(droits);

alter table public.app_users drop constraint if exists app_users_role_check;
alter table public.app_users drop constraint if exists app_users_role_fkey;

-- l'ancien accès caisse en lecture d'un compte « Lecture seule » devient son rôle
update public.app_users u set role = 'viewer_caisse'
  where u.role = 'viewer' and exists (select 1 from public.caisse_acces a where a.person_id = u.id and a.niveau = 'lecture');
-- un compte Membre qui avait un accès caisse : on lui crée un rôle sur mesure pour ne rien lui retirer
do $$
declare r record;
begin
  for r in select u.id, a.niveau from public.app_users u join public.caisse_acces a on a.person_id = u.id where u.role = 'member' loop
    insert into public.roles (id, nom, description, droits, ordre)
    select 'member_caisse_' || r.niveau, 'Membre + Caisse (' || case r.niveau when 'lecture' then 'lecture' else 'gestion' end || ')',
           'Comme « Membre », avec l’accès caisse qu’il avait avant.',
           private.droits_json(m.droits || case r.niveau when 'lecture' then '{"caisse.voir":3,"pointage.voir":3}'::jsonb else '{"caisse.voir":3,"caisse.saisir":3,"caisse.valider":3,"pointage.voir":3,"pointage.valider":3}'::jsonb end), 7
    from public.roles m where m.id = 'member' on conflict (id) do nothing;
    update public.app_users set role = 'member_caisse_' || r.niveau where id = r.id;
  end loop;
  for r in select u.id from public.app_users u join public.caisse_acces a on a.person_id = u.id where u.role = 'viewer' and a.niveau = 'gestionnaire' loop
    insert into public.roles (id, nom, description, droits, ordre)
    values ('viewer_caisse_gestion', 'Lecture seule + Caisse (gestion)', 'Comme « Lecture seule », et saisit et valide en caisse.',
            private.droits_json('{"projets.voir":3,"taches.voir":3,"mobilier.voir":3,"caisse.voir":3,"caisse.saisir":3,"caisse.valider":3,"pointage.voir":3,"pointage.valider":3}'), 7)
    on conflict (id) do nothing;
    update public.app_users set role = 'viewer_caisse_gestion' where id = r.id;
  end loop;
end $$;

alter table public.app_users add constraint app_users_role_fkey foreign key (role) references public.roles(id) on update cascade;

-- ---------------------------------------------------------------- 3. Fonctions de droits
-- portée de l'action pour le compte connecté (0 si pas de compte)
create or replace function private.droit(p_action text) returns int
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select case when r.protege then 3 else coalesce((r.droits ->> p_action)::int, 0) end
      from public.app_users u join public.roles r on r.id = u.role
     where u.email = lower(coalesce(auth.jwt() ->> 'email', '')) limit 1), 0);
$$;

-- droits complets d'un rôle (le rôle protégé a tout)
create or replace function private.droits_du_role(p_role text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when r.protege then (select jsonb_object_agg(a.cle, 3) from public.droits_actions a) else private.droits_json(r.droits) end
    from public.roles r where r.id = p_role;
$$;

-- vrai si chaque droit de d est inférieur ou égal à celui du compte connecté
create or replace function private.droits_inclus(d jsonb) returns boolean
language sql stable security definer set search_path = '' as $$
  select d is not null and not exists (select 1 from public.droits_actions a where coalesce((d ->> a.cle)::int, 0) > private.droit(a.cle));
$$;

-- le compte connecté est-il créateur du projet ou nommé dessus ?
create or replace function private.sur_projet(p_created_by text, p_owners text[], p_pilots text[], p_creas text[], p_prods text[]) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(me = p_created_by or me = any(coalesce(p_owners, '{}') || coalesce(p_pilots, '{}') || coalesce(p_creas, '{}') || coalesce(p_prods, '{}')), false)
    from (select private.my_person() as me) m;
$$;

create or replace function private.droit_projet(p_action text, p_created_by text, p_owners text[], p_pilots text[], p_creas text[], p_prods text[]) returns boolean
language sql stable security definer set search_path = '' as $$
  select case private.droit(p_action)
    when 0 then false
    when 3 then true
    else private.sur_projet(p_created_by, p_owners, p_pilots, p_creas, p_prods) end;
$$;

create or replace function private.droit_projet(p_action text, p_pid text) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select private.droit_projet(p_action, p.created_by, p.owners, p.pilots, p.creas, p.prods)
                     from public.projects p where p.id = p_pid), false);
$$;

-- tâches : 1 = les siennes (responsable ou créateur), 2 = aussi celles de ses projets, 3 = toutes
create or replace function private.droit_tache(p_action text, p_owners text[], p_created_by text, p_project text) returns boolean
language sql stable security definer set search_path = '' as $$
  select case
    when d = 0 then false
    when d = 3 then true
    when me = p_created_by or me = any(coalesce(p_owners, '{}')) then true
    when d = 2 and p_project is not null then exists (select 1 from public.projects p where p.id = p_project
                    and private.sur_projet(p.created_by, p.owners, p.pilots, p.creas, p.prods))
    else false end
  from (select private.droit(p_action) as d, private.my_person() as me) x;
$$;

-- vrai quand la requête vient d'un compte de l'application (pas du serveur ni d'une tâche planifiée)
create or replace function private.appel_utilisateur() returns boolean
language sql stable set search_path = '' as $$
  select coalesce(auth.jwt() ->> 'role', '') in ('authenticated', 'anon');
$$;

-- Niveau caisse (lu par les fonctions caisse-app et caisse-whatsapp) : déduit du rôle
create or replace function private.caisse_niveau() returns text
language sql stable security definer set search_path = '' as $$
  select case
    when private.droit('caisse.corriger') > 0 or private.droit('caisse.reglages') > 0 then 'super'
    when private.droit('caisse.saisir') > 0 or private.droit('caisse.valider') > 0 then 'gestionnaire'
    when private.droit('caisse.voir') > 0 then 'lecture'
  end;
$$;
create or replace function private.caisse_lecture() returns boolean
language sql stable security definer set search_path = '' as $$ select private.droit('caisse.voir') > 0; $$;
create or replace function private.caisse_ecriture() returns boolean
language sql stable security definer set search_path = '' as $$ select private.droit('caisse.saisir') > 0 or private.droit('caisse.valider') > 0; $$;

grant execute on function private.droit(text), private.droits_du_role(text), private.droits_inclus(jsonb), private.droits_json(jsonb),
  private.sur_projet(text, text[], text[], text[], text[]), private.droit_projet(text, text, text[], text[], text[], text[]),
  private.droit_projet(text, text), private.droit_tache(text, text[], text, text), private.appel_utilisateur() to authenticated;

-- ---------------------------------------------------------------- 4. Tâches : créateur
alter table public.tasks add column if not exists created_by text default private.my_person();

create or replace function private.tache_createur() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if private.appel_utilisateur() then
    if tg_op = 'INSERT' then new.created_by := private.my_person();
    elsif new.created_by is distinct from old.created_by then new.created_by := old.created_by; end if;
  end if;
  return new;
end $$;
drop trigger if exists tasks_createur on public.tasks;
create trigger tasks_createur before insert or update on public.tasks for each row execute function private.tache_createur();

-- ---------------------------------------------------------------- 5. Projets : droit par colonne
-- La règle RLS laisse passer la modification si le compte a au moins un des droits de modification
-- sur le projet ; ce déclencheur vérifie ensuite chaque colonne changée.
create or replace function private.projet_colonnes() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  o jsonb := to_jsonb(old); n jsonb := to_jsonb(new); k text; act text;
begin
  if not private.appel_utilisateur() then return new; end if;
  for k in select jsonb_object_keys(n) loop
    continue when (o -> k) is not distinct from (n -> k);
    act := case k when 'status' then 'projets.etat' when 'archived_at' then 'projets.archiver' when 'billing' then 'projets.facturation' else 'projets.modifier' end;
    if k = 'created_by' and private.droit('projets.modifier') < 3 then
      raise exception 'Ton rôle ne permet pas de changer le créateur d’un projet' using errcode = '42501';
    end if;
    if not private.droit_projet(act, old.created_by, old.owners, old.pilots, old.creas, old.prods) then
      raise exception 'Ton rôle ne permet pas de modifier « % » sur ce projet', k using errcode = '42501';
    end if;
  end loop;
  return new;
end $$;
drop trigger if exists projects_colonnes on public.projects;
create trigger projects_colonnes before update on public.projects for each row execute function private.projet_colonnes();

-- un projet supprimé emporte ses tâches (avant, l'appli les supprimait une par une).
-- « before » : la clé étrangère tasks.project (on delete set null) passerait sinon en premier.
create or replace function private.projet_suppr_taches() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.tasks where project = old.id;
  return old;
end $$;
drop trigger if exists projects_suppr_taches on public.projects;
create trigger projects_suppr_taches before delete on public.projects for each row execute function private.projet_suppr_taches();

-- ---------------------------------------------------------------- 6. Paramètres : droit par réglage
-- Un réglage que le compte n'a pas le droit de changer garde sa valeur (cas d'une page ouverte
-- depuis longtemps qui renverrait une ancienne valeur).
create or replace function private.reglages_colonnes() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  o jsonb := case when tg_op = 'UPDATE' then old.data else '{}'::jsonb end; k text; act text; ok boolean := false;
begin
  if not private.appel_utilisateur() then return new; end if;
  if new.id <> 'options' then raise exception 'Réglage non modifiable' using errcode = '42501'; end if;
  for k in select jsonb_object_keys(coalesce(new.data, '{}') || o) loop
    continue when (o -> k) is not distinct from (new.data -> k);
    act := case k when 'modeles' then 'admin.modeles' when 'digest' then 'admin.emails' when 'notifTaches' then 'admin.emails'
                  when 'clients' then 'projets.clients' else 'admin.listes' end;
    if private.droit(act) > 0 then ok := true;
    elsif o ? k then new.data := jsonb_set(new.data, array[k], o -> k);
    else new.data := new.data - k; end if;
  end loop;
  return new;
end $$;
drop trigger if exists settings_colonnes on public.settings;
create trigger settings_colonnes before insert or update on public.settings for each row execute function private.reglages_colonnes();

-- ---------------------------------------------------------------- 7. Comptes et personnes
drop trigger if exists caisse_verrou on public.app_users;   -- remplacé : seuls les comptes de service écrivent dans app_users

-- une personne qui a un compte ne peut être supprimée que par quelqu'un qui a au moins ses droits
create or replace function private.caisse_verrou_people() returns trigger
language plpgsql security definer set search_path = '' as $$
declare r text;
begin
  if private.appel_utilisateur() then
    select u.role into r from public.app_users u where u.id = old.id;
    if r is not null and not private.droits_inclus(private.droits_du_role(r)) then
      raise exception 'Cette personne a un compte avec plus de droits que toi : tu ne peux pas la supprimer' using errcode = '42501';
    end if;
  end if;
  return old;
end $$;

-- ---------------------------------------------------------------- 8. Règles RLS
do $$
declare r record;
begin
  for r in select schemaname, tablename, policyname from pg_policies
            where (schemaname = 'public' and (tablename in ('projects', 'tasks', 'people', 'settings', 'app_users', 'roles', 'droits_actions')
                                              or tablename like 'caisse\_%' or (tablename like 'mobilier\_%' and tablename <> 'mobilier_notifs')))
               or (schemaname = 'storage' and tablename = 'objects' and (policyname like 'caisse justificatifs:%' or policyname like 'mobilier-photos:%'))
  loop
    execute format('drop policy %I on %I.%I', r.policyname, r.schemaname, r.tablename);
  end loop;
end $$;

-- catalogue et rôles : lisibles par tous les comptes ; écrits seulement par les fonctions plus bas
create policy "droits_actions: lecture" on public.droits_actions for select to authenticated using ((select private.is_member()));
create policy "roles: lecture" on public.roles for select to authenticated using ((select private.is_member()));

-- comptes : chacun voit le sien ; ceux qui gèrent les comptes voient tout ; écriture par la fonction admin-users
create policy "app_users: lecture" on public.app_users for select to authenticated
  using ((select private.droit('admin.comptes')) > 0 or email = lower(coalesce(auth.jwt() ->> 'email', '')));

-- personnes (équipe)
create policy "people: lecture" on public.people for select to authenticated using ((select private.is_member()));
create policy "people: ajout" on public.people for insert to authenticated
  with check ((select private.droit('admin.listes')) > 0 or (select private.droit('admin.comptes')) > 0);
create policy "people: modification" on public.people for update to authenticated
  using ((select private.droit('admin.listes')) > 0 or (select private.droit('admin.comptes')) > 0)
  with check ((select private.droit('admin.listes')) > 0 or (select private.droit('admin.comptes')) > 0);
create policy "people: suppression" on public.people for delete to authenticated
  using ((select private.droit('admin.listes')) > 0 or (select private.droit('admin.comptes')) > 0);

-- paramètres
create policy "settings: lecture" on public.settings for select to authenticated using ((select private.is_member()));
create policy "settings: ajout" on public.settings for insert to authenticated
  with check ((select private.droit('admin.listes')) > 0 or (select private.droit('admin.modeles')) > 0 or (select private.droit('admin.emails')) > 0 or (select private.droit('projets.clients')) > 0);
create policy "settings: modification" on public.settings for update to authenticated
  using ((select private.droit('admin.listes')) > 0 or (select private.droit('admin.modeles')) > 0 or (select private.droit('admin.emails')) > 0 or (select private.droit('projets.clients')) > 0)
  with check ((select private.droit('admin.listes')) > 0 or (select private.droit('admin.modeles')) > 0 or (select private.droit('admin.emails')) > 0 or (select private.droit('projets.clients')) > 0);

-- projets
create policy "projects: lecture" on public.projects for select to authenticated using ((select private.droit('projets.voir')) > 0);
create policy "projects: création" on public.projects for insert to authenticated
  with check ((select private.droit('projets.creer')) > 0 and (created_by = (select private.my_person()) or (select private.droit('projets.modifier')) = 3));
create policy "projects: modification" on public.projects for update to authenticated
  using (private.droit_projet('projets.modifier', created_by, owners, pilots, creas, prods)
      or private.droit_projet('projets.etat', created_by, owners, pilots, creas, prods)
      or private.droit_projet('projets.archiver', created_by, owners, pilots, creas, prods)
      or private.droit_projet('projets.facturation', created_by, owners, pilots, creas, prods))
  with check ((select private.droit('projets.voir')) > 0);
create policy "projects: suppression" on public.projects for delete to authenticated
  using (private.droit_projet('projets.supprimer', created_by, owners, pilots, creas, prods));

-- tâches
create policy "tasks: lecture" on public.tasks for select to authenticated using ((select private.droit('taches.voir')) > 0);
create policy "tasks: création" on public.tasks for insert to authenticated with check ((select private.droit('taches.creer')) > 0);
create policy "tasks: modification" on public.tasks for update to authenticated
  using (private.droit_tache('taches.modifier', owners, created_by, project))
  with check ((select private.droit('taches.modifier')) > 0);
create policy "tasks: suppression" on public.tasks for delete to authenticated
  using (private.droit_tache('taches.supprimer', owners, created_by, project));

-- mobilier : lecture
do $$
declare t text;
begin
  foreach t in array array['mobilier_articles','mobilier_commandes','mobilier_depot','mobilier_familles','mobilier_inventaire_lignes',
                           'mobilier_inventaires','mobilier_lieux','mobilier_propositions','mobilier_reservations','mobilier_stock','mobilier_transferts'] loop
    execute format('create policy %I on public.%I for select to authenticated using ((select private.droit(''mobilier.voir'')) > 0)', t || ': lecture', t);
  end loop;
  -- stock, articles, familles, dépôts
  foreach t in array array['mobilier_articles','mobilier_familles','mobilier_stock','mobilier_lieux'] loop
    execute format('create policy %I on public.%I for insert to authenticated with check ((select private.droit(''mobilier.stock'')) > 0)', t || ': ajout', t);
    execute format('create policy %I on public.%I for update to authenticated using ((select private.droit(''mobilier.stock'')) > 0) with check ((select private.droit(''mobilier.stock'')) > 0)', t || ': modification', t);
  end loop;
  foreach t in array array['mobilier_articles','mobilier_familles','mobilier_stock'] loop
    execute format('create policy %I on public.%I for delete to authenticated using ((select private.droit(''mobilier.stock'')) > 0)', t || ': suppression', t);
  end loop;
  -- inventaires
  foreach t in array array['mobilier_inventaires','mobilier_inventaire_lignes'] loop
    execute format('create policy %I on public.%I for update to authenticated using ((select private.droit(''mobilier.inventaire'')) > 0) with check ((select private.droit(''mobilier.inventaire'')) > 0)', t || ': modification', t);
    execute format('create policy %I on public.%I for delete to authenticated using ((select private.droit(''mobilier.inventaire'')) > 0)', t || ': suppression', t);
  end loop;
end $$;
create policy "mobilier_inventaires: ajout" on public.mobilier_inventaires for insert to authenticated with check ((select private.droit('mobilier.inventaire')) > 0);
create policy "mobilier_propositions: modification" on public.mobilier_propositions for update to authenticated
  using ((select private.droit('mobilier.stock')) > 0) with check ((select private.droit('mobilier.stock')) > 0);
create policy "mobilier_propositions: suppression" on public.mobilier_propositions for delete to authenticated using ((select private.droit('mobilier.stock')) > 0);
create policy "mobilier_reservations: ajout" on public.mobilier_reservations for insert to authenticated with check ((select private.droit('mobilier.reserver')) > 0);
create policy "mobilier_reservations: modification" on public.mobilier_reservations for update to authenticated
  using ((select private.droit('mobilier.reserver')) > 0) with check ((select private.droit('mobilier.reserver')) > 0);
create policy "mobilier_reservations: suppression" on public.mobilier_reservations for delete to authenticated
  using ((select private.droit('mobilier.stock')) > 0 or ((select private.droit('mobilier.reserver')) > 0 and statut = 'Réservé'));
create policy "mobilier_commandes: ajout" on public.mobilier_commandes for insert to authenticated with check ((select private.droit('mobilier.commander')) > 0);
create policy "mobilier_commandes: modification" on public.mobilier_commandes for update to authenticated
  using ((select private.droit('mobilier.commander')) > 0) with check ((select private.droit('mobilier.commander')) > 0);
create policy "mobilier_commandes: suppression" on public.mobilier_commandes for delete to authenticated using ((select private.droit('mobilier.stock')) > 0);
create policy "mobilier_depot: ajout" on public.mobilier_depot for insert to authenticated with check ((select private.droit('mobilier.depot')) > 0);
create policy "mobilier_depot: modification" on public.mobilier_depot for update to authenticated
  using ((select private.droit('mobilier.depot')) > 0) with check ((select private.droit('mobilier.depot')) > 0);
create policy "mobilier_depot: suppression" on public.mobilier_depot for delete to authenticated using ((select private.droit('mobilier.depot')) > 0);

-- caisse
do $$
declare t text;
begin
  -- lecture
  foreach t in array array['caisse_alimentations','caisse_arretes','caisse_avances','caisse_categories','caisse_commandes','caisse_depenses','caisse_factures',
                           'caisse_fournisseurs','caisse_historique','caisse_messages','caisse_ouvriers','caisse_paiements',
                           'caisse_projets_reglages','caisse_recettes','caisse_reglages','caisse_transferts'] loop
    execute format('create policy %I on public.%I for select to authenticated using ((select private.droit(''caisse.voir'')) > 0)', t || ': lecture', t);
  end loop;
  -- saisie
  foreach t in array array['caisse_alimentations','caisse_avances','caisse_commandes','caisse_depenses','caisse_factures','caisse_fournisseurs',
                           'caisse_paiements','caisse_recettes','caisse_transferts'] loop
    execute format('create policy %I on public.%I for insert to authenticated with check ((select private.caisse_ecriture()))', t || ': ajout', t);
    execute format('create policy %I on public.%I for delete to authenticated using ((select private.droit(''caisse.corriger'')) > 0)', t || ': suppression', t);
  end loop;
  -- mouvements à valider : modifiables avant validation par qui valide, ensuite seulement par qui corrige
  foreach t in array array['caisse_depenses','caisse_factures','caisse_paiements','caisse_transferts'] loop
    execute format('create policy %I on public.%I for update to authenticated using ((select private.droit(''caisse.corriger'')) > 0 or ((select private.droit(''caisse.valider'')) > 0 and statut = ''a_valider'')) with check ((select private.caisse_ecriture()) or (select private.droit(''caisse.corriger'')) > 0)', t || ': modification', t);
  end loop;
  foreach t in array array['caisse_alimentations','caisse_avances'] loop
    execute format('create policy %I on public.%I for update to authenticated using ((select private.droit(''caisse.corriger'')) > 0) with check ((select private.droit(''caisse.corriger'')) > 0)', t || ': modification', t);
  end loop;
  foreach t in array array['caisse_commandes','caisse_fournisseurs','caisse_recettes'] loop
    execute format('create policy %I on public.%I for update to authenticated using ((select private.caisse_ecriture())) with check ((select private.caisse_ecriture()))', t || ': modification', t);
  end loop;
  -- réglages
  foreach t in array array['caisse_categories','caisse_ouvriers','caisse_projets_reglages','caisse_reglages'] loop
    execute format('create policy %I on public.%I for insert to authenticated with check ((select private.droit(''caisse.reglages'')) > 0)', t || ': ajout', t);
    execute format('create policy %I on public.%I for update to authenticated using ((select private.droit(''caisse.reglages'')) > 0) with check ((select private.droit(''caisse.reglages'')) > 0)', t || ': modification', t);
    execute format('create policy %I on public.%I for delete to authenticated using ((select private.droit(''caisse.reglages'')) > 0)', t || ': suppression', t);
  end loop;
end $$;
create policy "caisse_arretes: ajout" on public.caisse_arretes for insert to authenticated
  with check ((select private.droit('caisse.valider')) > 0 and statut = 'cloture');
create policy "caisse_arretes: modification" on public.caisse_arretes for update to authenticated
  using ((select private.droit('caisse.corriger')) > 0 or ((select private.droit('caisse.valider')) > 0 and statut = 'rouvert'))
  with check ((select private.droit('caisse.valider')) > 0 or (select private.droit('caisse.corriger')) > 0);
create policy "caisse_messages: association" on public.caisse_messages for update to authenticated
  using ((select private.droit('caisse.corriger')) > 0) with check ((select private.droit('caisse.corriger')) > 0);
-- pointage des intervenants dans les dépôts (écran Pointages de la Caisse ; l'appli des intervenants passe par la fonction caisse-app)
create policy "caisse_pointages: lecture" on public.caisse_pointages for select to authenticated using ((select private.droit('pointage.voir')) > 0);
create policy "caisse_pointages: ajout" on public.caisse_pointages for insert to authenticated with check ((select private.droit('pointage.valider')) > 0);
create policy "caisse_pointages: modification" on public.caisse_pointages for update to authenticated
  using ((select private.droit('pointage.valider')) > 0) with check ((select private.droit('pointage.valider')) > 0);
create policy "caisse_pointages: suppression" on public.caisse_pointages for delete to authenticated using ((select private.droit('pointage.supprimer')) > 0);
create policy "caisse_pointage_lieux: lecture" on public.caisse_pointage_lieux for select to authenticated using ((select private.droit('pointage.voir')) > 0);
create policy "caisse_pointage_lieux: ajout" on public.caisse_pointage_lieux for insert to authenticated with check ((select private.droit('pointage.depots')) > 0);
create policy "caisse_pointage_lieux: modification" on public.caisse_pointage_lieux for update to authenticated
  using ((select private.droit('pointage.depots')) > 0) with check ((select private.droit('pointage.depots')) > 0);
create policy "caisse_pointage_lieux: suppression" on public.caisse_pointage_lieux for delete to authenticated using ((select private.droit('pointage.depots')) > 0);
-- le nom des dépôts, pour qui voit les pointages sans voir le mobilier
create policy "mobilier_lieux: lecture pointage" on public.mobilier_lieux for select to authenticated using ((select private.droit('pointage.voir')) > 0);

-- ancienne liste d'accès caisse : gardée pour mémoire, en lecture seule
create policy "caisse_acces: lecture" on public.caisse_acces for select to authenticated using ((select private.droit('caisse.reglages')) > 0);

-- fichiers
create policy "caisse justificatifs: lecture" on storage.objects for select to authenticated
  using (bucket_id = 'caisse-justificatifs' and (select private.droit('caisse.voir')) > 0);
create policy "caisse justificatifs: ajout" on storage.objects for insert to authenticated
  with check (bucket_id = 'caisse-justificatifs' and (select private.caisse_ecriture()));
create policy "caisse justificatifs: suppression" on storage.objects for delete to authenticated
  using (bucket_id = 'caisse-justificatifs' and (select private.caisse_ecriture()));
create policy "mobilier-photos: lecture" on storage.objects for select to authenticated
  using (bucket_id = 'mobilier-photos' and (select private.droit('mobilier.stock')) > 0);
create policy "mobilier-photos: ajout" on storage.objects for insert to authenticated
  with check (bucket_id = 'mobilier-photos' and (select private.droit('mobilier.stock')) > 0);
create policy "mobilier-photos: modification" on storage.objects for update to authenticated
  using (bucket_id = 'mobilier-photos' and (select private.droit('mobilier.stock')) > 0);
create policy "mobilier-photos: suppression" on storage.objects for delete to authenticated
  using (bucket_id = 'mobilier-photos' and (select private.droit('mobilier.stock')) > 0);

-- ---------------------------------------------------------------- 9. Fonctions appelées par l'appli
-- mes droits, pour adapter l'affichage
create or replace function public.mes_droits() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('role', r.id, 'nom', r.nom, 'protege', r.protege, 'droits', private.droits_du_role(r.id))
    from public.app_users u join public.roles r on r.id = u.role
   where u.email = lower(coalesce(auth.jwt() ->> 'email', '')) limit 1;
$$;

-- créer ou modifier un rôle ; renvoie son identifiant
create or replace function public.roles_enregistrer(p_id text, p_nom text, p_description text, p_droits jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare
  r public.roles; d jsonb := '{}'::jsonb; a record; v int; nid text := nullif(btrim(coalesce(p_id, '')), '');
begin
  if private.droit('admin.roles') = 0 then raise exception 'Ton rôle ne permet pas de modifier les rôles' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_nom, ''))) not between 1 and 60 then raise exception 'Donne un nom au rôle (60 caractères au plus)' using errcode = '22023'; end if;
  if length(coalesce(p_description, '')) > 300 then raise exception 'Description trop longue' using errcode = '22001'; end if;
  if p_droits is null or jsonb_typeof(p_droits) <> 'object' then raise exception 'Droits invalides' using errcode = '22023'; end if;
  if exists (select 1 from jsonb_object_keys(p_droits) k where not exists (select 1 from public.droits_actions x where x.cle = k)) then
    raise exception 'Action inconnue dans les droits' using errcode = '22023';
  end if;
  for a in select * from public.droits_actions loop
    v := coalesce((p_droits ->> a.cle)::int, 0);
    if not (v = 0 or v = 3 or (a.portee = 'p' and v = 1) or (a.portee = 't' and v in (1, 2))) then
      raise exception 'Portée invalide pour « % »', a.libelle using errcode = '22023';
    end if;
    d := d || jsonb_build_object(a.cle, v);
  end loop;
  -- le pointage se gère dans la Caisse
  if ((d ->> 'pointage.valider')::int + (d ->> 'pointage.supprimer')::int + (d ->> 'pointage.depots')::int) > 0 and (d ->> 'pointage.voir')::int = 0 then
    raise exception 'Pour gérer le pointage, coche aussi « Voir les pointages des intervenants »' using errcode = '22023';
  end if;
  if (d ->> 'pointage.voir')::int > 0 and (d ->> 'caisse.voir')::int = 0 then
    raise exception 'Le pointage se consulte dans la Caisse : coche aussi « Voir la caisse »' using errcode = '22023';
  end if;
  if not private.droits_inclus(d) then
    raise exception 'Un rôle ne peut pas avoir plus de droits que le tien' using errcode = '42501';
  end if;
  if nid is not null then
    select * into r from public.roles where id = nid;
    if not found then raise exception 'Rôle introuvable' using errcode = 'P0002'; end if;
    if r.protege then raise exception 'Le rôle « % » est protégé', r.nom using errcode = '42501'; end if;
    if exists (select 1 from public.app_users u where u.role = nid and u.id = private.my_person()) then
      raise exception 'Tu ne peux pas modifier ton propre rôle' using errcode = '42501';
    end if;
    if not private.droits_inclus(private.droits_du_role(nid)) then
      raise exception 'Ce rôle a plus de droits que le tien : tu ne peux pas le modifier' using errcode = '42501';
    end if;
    update public.roles set nom = btrim(p_nom), description = nullif(btrim(coalesce(p_description, '')), ''), droits = d,
           updated_at = now(), updated_by = private.my_person() where id = nid;
  else
    nid := 'r_' || substr(md5(random()::text || clock_timestamp()::text), 1, 10);
    insert into public.roles (id, nom, description, droits, ordre, updated_by)
    values (nid, btrim(p_nom), nullif(btrim(coalesce(p_description, '')), ''), d, coalesce((select max(ordre) from public.roles), 0) + 1, private.my_person());
  end if;
  return nid;
exception when unique_violation then
  raise exception 'Un autre rôle porte déjà ce nom' using errcode = '23505';
end $$;

create or replace function public.roles_supprimer(p_id text) returns void
language plpgsql security definer set search_path = '' as $$
declare r public.roles; n int;
begin
  if private.droit('admin.roles') = 0 then raise exception 'Ton rôle ne permet pas de modifier les rôles' using errcode = '42501'; end if;
  select * into r from public.roles where id = p_id;
  if not found then raise exception 'Rôle introuvable' using errcode = 'P0002'; end if;
  if r.protege then raise exception 'Le rôle « % » est protégé', r.nom using errcode = '42501'; end if;
  if not private.droits_inclus(private.droits_du_role(p_id)) then
    raise exception 'Ce rôle a plus de droits que le tien : tu ne peux pas le supprimer' using errcode = '42501';
  end if;
  select count(*) into n from public.app_users where role = p_id;
  if n > 0 then raise exception 'Ce rôle est donné à % compte(s) : change-leur d’abord de rôle', n using errcode = 'P0001'; end if;
  delete from public.roles where id = p_id;
end $$;

-- contrôle fait par la fonction admin-users avant toute action sur un compte ; null = autorisé
create or replace function public.compte_controle(p_cible text, p_role text, p_action text) returns text
language plpgsql stable security definer set search_path = '' as $$
declare me text := private.my_person(); actuel text; nom_role text;
begin
  if private.droit('admin.comptes') = 0 then return 'Ton rôle ne permet pas de gérer les comptes.'; end if;
  select u.role into actuel from public.app_users u where u.id = p_cible;
  if p_cible = me then
    if p_action = 'delete' then return 'Tu ne peux pas supprimer ton propre accès.'; end if;
    if p_role is not null and p_role is distinct from actuel then return 'Tu ne peux pas modifier ton propre rôle.'; end if;
  elsif actuel is not null and not private.droits_inclus(private.droits_du_role(actuel)) then
    return 'Ce compte a plus de droits que toi : seul quelqu’un qui a au moins les mêmes droits peut le modifier.';
  end if;
  if p_role is not null and p_role is distinct from actuel then
    select nom into nom_role from public.roles where id = p_role;
    if nom_role is null then return 'Rôle invalide.'; end if;
    if not private.droits_inclus(private.droits_du_role(p_role)) then
      return format('Ton rôle ne permet pas de donner le rôle « %s », qui a plus de droits que le tien.', nom_role);
    end if;
  end if;
  return null;
end $$;

-- qui a accès à la caisse (onglet Réglages de la caisse)
create or replace function public.caisse_acces_liste() returns table (person_id text, role_nom text, niveau text)
language plpgsql stable security definer set search_path = '' as $$
begin
  if private.droit('caisse.reglages') = 0 then raise exception 'Action non autorisée' using errcode = '42501'; end if;
  return query
    select u.id, r.nom, case when (d ->> 'caisse.corriger')::int > 0 or (d ->> 'caisse.reglages')::int > 0 then 'complet'
                             when (d ->> 'caisse.valider')::int > 0 then 'saisie et validation'
                             when (d ->> 'caisse.saisir')::int > 0 then 'saisie'
                             else 'lecture' end
      from public.app_users u join public.roles r on r.id = u.role
      cross join lateral (select private.droits_du_role(r.id) as d) x
     where (d ->> 'caisse.voir')::int > 0;
end $$;

-- nombre de comptes par rôle, pour l'éditeur de rôles
create or replace function public.roles_comptes() returns table (role text, n int)
language plpgsql stable security definer set search_path = '' as $$
begin
  if private.droit('admin.roles') = 0 and private.droit('admin.comptes') = 0 then raise exception 'Action non autorisée' using errcode = '42501'; end if;
  return query select u.role, count(*)::int from public.app_users u group by u.role;
end $$;

revoke all on function public.mes_droits(), public.roles_enregistrer(text, text, text, jsonb), public.roles_supprimer(text),
  public.compte_controle(text, text, text), public.caisse_acces_liste(), public.roles_comptes() from public, anon;
grant execute on function public.mes_droits(), public.roles_enregistrer(text, text, text, jsonb), public.roles_supprimer(text),
  public.compte_controle(text, text, text), public.caisse_acces_liste(), public.roles_comptes() to authenticated;
grant select on public.roles, public.droits_actions to authenticated;

-- les rôles changent en direct dans l'appli
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'roles') then
    execute 'alter publication supabase_realtime add table public.roles';
  end if;
end $$;

-- ---------------------------------------------------------------- 10. Fonctions existantes réécrites sur les droits
-- (contenu identique à avant, seule la vérification des droits change)
CREATE OR REPLACE FUNCTION private.caisse_arrete_avant()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if new.mois > date_trunc('month', (now() at time zone 'Africa/Casablanca'))::date then
    raise exception 'On ne peut pas arrêter un mois qui n''a pas commencé.';
  end if;
  if new.statut = 'cloture' then
    new.solde_theorique := public.caisse_solde_au((new.mois + interval '1 month' - interval '1 day')::date);
    if tg_op = 'INSERT' or old.statut <> 'cloture' then
      new.arrete_par := private.my_person(); new.arrete_le := now();
      new.rouvert_par := null; new.rouvert_le := null;
    end if;
  elsif new.statut = 'rouvert' and (tg_op = 'INSERT' or old.statut <> 'rouvert') then
    if not (private.droit('caisse.corriger') > 0) then raise exception 'Ton rôle ne permet pas de rouvrir un mois arrêté.'; end if;
    new.rouvert_par := private.my_person(); new.rouvert_le := now();
  end if;
  new.updated_at := now();
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.app_acces_alerte_vue(p_app text, p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not (case p_app when 'caisse' then private.droit('caisse.reglages') when 'depot' then private.droit('mobilier.depot') else 0 end > 0) then raise exception 'Action non autorisée' using errcode = '42501'; end if;
  update public.app_acces set alerte = null, alerte_le = null where app = p_app and titulaire = p_id;
end $function$;

CREATE OR REPLACE FUNCTION public.app_acces_etat(p_app text)
 RETURNS TABLE(titulaire uuid, lien_expire timestamp with time zone, lien_utilise timestamp with time zone, appareil_info text, derniere_ouverture timestamp with time zone, bloque_le timestamp with time zone, bloque_motif text, alerte text, alerte_le timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not (case p_app when 'caisse' then private.caisse_lecture() when 'depot' then (private.droit('mobilier.depot') > 0) else false end) then
    raise exception 'Accès refusé' using errcode = '42501';
  end if;
  return query select a.titulaire, a.lien_expire, a.lien_utilise, a.appareil_info, a.derniere_ouverture,
                      a.bloque_le, a.bloque_motif, a.alerte, a.alerte_le
                 from public.app_acces a where a.app = p_app;
end $function$;

CREATE OR REPLACE FUNCTION public.caisse_couper_lien(p_ouvrier uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not (private.droit('caisse.reglages') > 0) then
    raise exception 'Réservé aux super admins' using errcode = '42501';
  end if;
  update public.caisse_ouvriers set app_token_hash = null, app_lien_cree = null where id = p_ouvrier;
  delete from public.app_acces where app = 'caisse' and titulaire = p_ouvrier;
  delete from public.caisse_push where ouvrier_id = p_ouvrier;
end $function$;

CREATE OR REPLACE FUNCTION public.caisse_nouveau_lien(p_ouvrier uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare jeton text;
begin
  if not (private.droit('caisse.reglages') > 0) then
    raise exception 'Réservé aux super admins' using errcode = '42501';
  end if;
  jeton := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  update public.caisse_ouvriers
     set app_token_hash = encode(sha256(convert_to(jeton, 'UTF8')), 'hex'), app_lien_cree = now()
   where id = p_ouvrier;
  if not found then
    raise exception 'Intervenant introuvable' using errcode = 'P0002';
  end if;
  perform private.app_acces_nouveau('caisse', p_ouvrier);
  delete from public.caisse_push where ouvrier_id = p_ouvrier;
  return jeton;
end $function$;

CREATE OR REPLACE FUNCTION public.digest_check(rid bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r record;
begin
  if not (private.droit('admin.emails') > 0) then raise exception 'Réservé aux administrateurs' using errcode = '42501'; end if;
  select status_code, error_msg, left(content, 400) as content into r from net._http_response where id = rid;
  if not found then return jsonb_build_object('pending', true); end if;
  return jsonb_build_object('pending', false, 'status', r.status_code, 'error', r.error_msg, 'content', r.content);
end $function$;

CREATE OR REPLACE FUNCTION public.send_digest_test()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare me text := private.my_person();
begin
  if not (private.droit('admin.emails') > 0) or me is null then raise exception 'Réservé aux administrateurs' using errcode = '42501'; end if;
  return private.send_digest(array[me], 'test');
end $function$;

CREATE OR REPLACE FUNCTION public.taches_notif_test()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  me text := private.my_person(); k text; nv jsonb; dm jsonb; e jsonb; rid bigint;
  d1 date := (now() at time zone 'Africa/Casablanca')::date + 1;
begin
  if not (private.droit('admin.emails') > 0) or me is null then raise exception 'Réservé aux administrateurs' using errcode = '42501'; end if;
  select jsonb_agg(jsonb_build_object('nom', x.name, 'projet', x.pname, 'due', x.due, 'par', null)) into nv
  from (select t.name, pr.name pname, t.due from public.tasks t left join public.projects pr on pr.id = t.project
        where me = any(t.owners) and t.archived_at is null and t.status is distinct from 'Terminé' and t.due is distinct from d1
        order by t.due nulls last, t.created_at limit 3) x;
  select jsonb_agg(jsonb_build_object('nom', t.name, 'projet', pr.name, 'due', t.due)) into dm
  from public.tasks t left join public.projects pr on pr.id = t.project
  where me = any(t.owners) and t.archived_at is null and t.status is distinct from 'Terminé' and t.due = d1;
  if nv is null and dm is null then
    nv := jsonb_build_array(jsonb_build_object('nom', 'Exemple : préparer le devis', 'projet', 'Projet exemple', 'due', d1 + 6, 'par', null));
  end if;
  e := private.taches_notif_email(me, coalesce(nv, '[]'::jsonb), coalesce(dm, '[]'::jsonb), true);
  if e is null then return jsonb_build_object('ok', false, 'error', 'no_email'); end if;
  select decrypted_secret into k from vault.decrypted_secrets where name = 'resend_api_key' limit 1;
  if k is null then return jsonb_build_object('ok', false, 'error', 'no_key'); end if;
  select net.http_post(url := 'https://api.resend.com/emails/batch', body := jsonb_build_array(e),
                       headers := jsonb_build_object('Authorization', 'Bearer ' || k, 'Content-Type', 'application/json'),
                       timeout_milliseconds := 15000) into rid;
  return jsonb_build_object('ok', true, 'request_id', rid);
end $function$;

CREATE OR REPLACE FUNCTION public.mobilier_depot_couper_lien(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not (private.droit('mobilier.depot') > 0) then raise exception 'Réservé aux super admins' using errcode = '42501'; end if;
  update public.mobilier_depot set app_token_hash = null, app_lien_cree = null where id = p_id;
  delete from public.app_acces where app = 'depot' and titulaire = p_id;
  delete from public.mobilier_depot_push where depot_id = p_id;
end $function$;

CREATE OR REPLACE FUNCTION public.mobilier_depot_nouveau_lien(p_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare jeton text;
begin
  if not (private.droit('mobilier.depot') > 0) then raise exception 'Réservé aux super admins' using errcode = '42501'; end if;
  jeton := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  update public.mobilier_depot set app_token_hash = encode(sha256(convert_to(jeton, 'UTF8')), 'hex'), app_lien_cree = now() where id = p_id;
  if not found then raise exception 'Responsable introuvable' using errcode = 'P0002'; end if;
  perform private.app_acces_nouveau('depot', p_id);
  delete from public.mobilier_depot_push where depot_id = p_id;
  return jeton;
end $function$;

CREATE OR REPLACE FUNCTION public.mobilier_inventaire_appliquer(p_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare n integer := 0; l record; q integer; lid uuid;
begin
  if not (private.droit('mobilier.inventaire') > 0) then raise exception 'Réservé aux administrateurs' using errcode = '42501'; end if;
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
end $function$;

CREATE OR REPLACE FUNCTION public.mobilier_lieu_supprimer(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not (private.droit('mobilier.stock') > 0) then raise exception 'Réservé aux administrateurs' using errcode = '42501'; end if;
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
end $function$;

CREATE OR REPLACE FUNCTION public.mobilier_manquant_traiter(p_ligne uuid, p_action text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare l public.mobilier_reservations; m integer;
begin
  if not (private.droit('mobilier.stock') > 0) then raise exception 'Réservé aux administrateurs' using errcode = '42501'; end if;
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
end $function$;

CREATE OR REPLACE FUNCTION public.mobilier_proposition_refuser(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not (private.droit('mobilier.stock') > 0) then raise exception 'Réservé aux administrateurs' using errcode = '42501'; end if;
  update public.mobilier_propositions set statut = 'Refusé', traite_par = private.my_person(), traite_le = now()
   where id = p_id and statut = 'À valider';
  if not found then raise exception 'Proposition introuvable ou déjà traitée' using errcode = 'P0002'; end if;
end $function$;

CREATE OR REPLACE FUNCTION public.mobilier_proposition_valider(p_id uuid, p_nom text, p_ref text, p_categorie text, p_dimensions text, p_couleur text, p_prix numeric, p_emplacement text, p_quantite integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare pr public.mobilier_propositions; aid uuid;
begin
  if not (private.droit('mobilier.stock') > 0) then raise exception 'Réservé aux administrateurs' using errcode = '42501'; end if;
  select * into pr from public.mobilier_propositions where id = p_id for update;
  if not found or pr.statut <> 'À valider' then raise exception 'Proposition introuvable ou déjà traitée' using errcode = 'P0002'; end if;
  if coalesce(trim(p_nom), '') = '' then raise exception 'Le nom est obligatoire' using errcode = '22023'; end if;
  insert into public.mobilier_articles (nom, ref, categorie, dimensions, couleur, prix_jour, emplacement, quantite, photo_path, notes)
  values (trim(p_nom), nullif(trim(p_ref), ''), nullif(trim(p_categorie), ''), nullif(trim(p_dimensions), ''), nullif(trim(p_couleur), ''),
          p_prix, nullif(trim(p_emplacement), ''), greatest(coalesce(p_quantite, pr.quantite), 0), pr.photo_path,
          'Ajouté par le dépôt' || coalesce(' (' || pr.propose_par || ')', '') || ' le ' || to_char(pr.created_at, 'DD/MM/YYYY') || coalesce(' — ' || pr.note, ''))
  returning id into aid;
  if pr.lieu_id is not null then update public.mobilier_stock set lieu_id = pr.lieu_id where article_id = aid; end if;
  update public.mobilier_propositions set statut = 'Validé', article_id = aid, traite_par = private.my_person(), traite_le = now() where id = p_id;
  return aid;
end $function$;

CREATE OR REPLACE FUNCTION public.mobilier_transferer(p_article uuid, p_de uuid, p_vers uuid, p_qte integer, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.mobilier_stock; pic integer; libre integer; a text; ln text;
begin
  if not (private.droit('mobilier.stock') > 0) then raise exception 'Réservé aux administrateurs' using errcode = '42501'; end if;
  if p_de = p_vers then raise exception 'Choisis deux dépôts différents.' using errcode = '22023'; end if;
  if coalesce(p_qte, 0) < 1 then raise exception 'Indique un nombre de pièces.' using errcode = '22023'; end if;
  if not exists (select 1 from public.mobilier_lieux where id = p_vers) then raise exception 'Dépôt introuvable' using errcode = 'P0002'; end if;
  perform 1 from public.mobilier_articles where id = p_article for update;
  select * into s from public.mobilier_stock where article_id = p_article and lieu_id = p_de for update;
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
end $function$;

CREATE OR REPLACE FUNCTION public.next_project_ref(p_typo text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare y int := extract(year from (now() at time zone 'Africa/Casablanca'))::int; n int; t text := upper(btrim(coalesce(p_typo, '')));
begin
  if not (private.droit('projets.creer') > 0 or private.droit('projets.modifier') > 0) then raise exception 'Action non autorisée' using errcode = '42501'; end if;
  if t = '' or length(t) > 20 or t !~ '^[A-Z0-9_-]+$' then raise exception 'Typologie invalide' using errcode = '22023'; end if;
  insert into public.project_counters (typologie, annee, dernier) values (t, y, 1)
    on conflict (typologie, annee) do update set dernier = public.project_counters.dernier + 1
    returning dernier into n;
  return y::text || '-' || t || '-' || lpad(n::text, 2, '0');
end $function$;

CREATE OR REPLACE FUNCTION public.set_project_counter(p_typo text, p_annee integer, p_dernier integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not (private.droit('admin.listes') > 0) then raise exception 'Action non autorisée' using errcode = '42501'; end if;
  if p_dernier < 0 then raise exception 'Valeur invalide' using errcode = '22023'; end if;
  insert into public.project_counters (typologie, annee, dernier) values (upper(btrim(p_typo)), p_annee, p_dernier)
    on conflict (typologie, annee) do update set dernier = excluded.dernier;
end $function$;

CREATE OR REPLACE FUNCTION public.set_client_info(cname text, rs text, ice text, addr text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not (private.droit('projets.clients') > 0) then raise exception 'Action non autorisée' using errcode = '42501'; end if;
  if length(coalesce(rs,'')) > 300 or length(coalesce(ice,'')) > 50 or length(coalesce(addr,'')) > 500 then
    raise exception 'Valeur trop longue' using errcode = '22001';
  end if;
  update public.settings s set data = jsonb_set(s.data, '{clients}', (
      select coalesce(jsonb_agg(case when c ->> 'n' = cname
               then (c - 'rs' - 'ice' - 'addr') || jsonb_strip_nulls(jsonb_build_object('rs', nullif(btrim(rs), ''), 'ice', nullif(btrim(ice), ''), 'addr', nullif(btrim(addr), '')))
               else c end order by ord), '[]'::jsonb)
      from jsonb_array_elements(coalesce(s.data -> 'clients', '[]'::jsonb)) with ordinality t(c, ord)))
  where s.id = 'options';
end $function$;

CREATE OR REPLACE FUNCTION public.set_billing(pid text, val text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not private.droit_projet('projets.facturation', pid) then
    raise exception 'Action non autorisée' using errcode = '42501';
  end if;
  if val is not null and length(val) > 100 then raise exception 'Valeur trop longue' using errcode = '22001'; end if;
  update public.projects set billing = nullif(val, '') where id = pid;
end $function$;

CREATE OR REPLACE FUNCTION public.set_project_archived(pid text, archive boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  cur bigint; ts bigint := (extract(epoch from now()) * 1000)::bigint; n int := 0;
begin
  if not private.droit_projet('projets.archiver', pid) then
    raise exception 'Action non autorisée' using errcode = '42501';
  end if;
  select archived_at into cur from public.projects where id = pid;
  if not found then raise exception 'Projet introuvable' using errcode = 'P0002'; end if;
  if archive then
    if cur is not null then return jsonb_build_object('ok', true, 'tasks', 0, 'archived_at', cur); end if;
    update public.projects set archived_at = ts where id = pid;
    update public.tasks set archived_at = ts where project = pid and archived_at is null;
    get diagnostics n = row_count;
    return jsonb_build_object('ok', true, 'tasks', n, 'archived_at', ts);
  else
    if cur is null then return jsonb_build_object('ok', true, 'tasks', 0); end if;
    update public.projects set archived_at = null where id = pid;
    -- on ramène les tâches archivées en même temps que le projet
    update public.tasks set archived_at = null where project = pid and archived_at = cur;
    get diagnostics n = row_count;
    return jsonb_build_object('ok', true, 'tasks', n);
  end if;
end $function$;


commit;
