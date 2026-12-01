-- Notifications « nouvelle commande » sur le téléphone du responsable dépôt (Web Push),
-- même quand l'application est fermée. Le téléphone s'abonne depuis l'application dépôt
-- (bouton « Activer les notifications ») ; à chaque nouvelle commande, la base appelle la
-- fonction mobilier-depot (pg_net), qui envoie la notification à tous les téléphones abonnés.
-- Les clés VAPID sont créées par la fonction au premier usage et ne sortent jamais du serveur
-- (tables sans aucune règle d'accès : seule la clé de service les lit).

create table public.mobilier_push_config (
  id integer primary key default 1 check (id = 1),
  vapid_public text,
  vapid_private text,
  secret text not null default replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '')
);
insert into public.mobilier_push_config (id) values (1);

create table public.mobilier_depot_push (
  id uuid primary key default gen_random_uuid(),
  depot_id uuid not null references public.mobilier_depot(id) on delete cascade,
  endpoint text not null unique,
  p256dh text not null,
  auth text not null,
  created_at timestamptz not null default now()
);

alter table public.mobilier_push_config enable row level security;
alter table public.mobilier_depot_push enable row level security;
revoke all on public.mobilier_push_config, public.mobilier_depot_push from anon, authenticated;

-- Nouvelle commande → la fonction mobilier-depot envoie les notifications (après validation de la transaction).
create or replace function private.mobilier_push_nouvelle()
returns trigger language plpgsql security definer set search_path = '' as $$
declare s text;
begin
  if not exists (select 1 from public.mobilier_depot_push) then return null; end if;
  select secret into s from public.mobilier_push_config where id = 1;
  perform net.http_post(
    url := 'https://bskzcjhlnmkhafcfnrqo.supabase.co/functions/v1/mobilier-depot?action=push_nouvelle',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', s),
    body := jsonb_build_object('commande', new.id),
    timeout_milliseconds := 10000);
  return null;
end $$;
create trigger mobilier_push_nouvelle
  after insert on public.mobilier_commandes
  for each row execute function private.mobilier_push_nouvelle();
