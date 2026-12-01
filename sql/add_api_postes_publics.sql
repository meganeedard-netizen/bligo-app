-- BliGO - Postes publics (Neos / Novatice) et API usagers (01/12/2026)
--
-- 1. Identifiant court pour les ordinateurs : 6 chiffres, unique dans tout BliGO
--    (profiles.pc_login), donné à chaque usager, affiché sur sa carte dans l'appli.
-- 2. Date de naissance complète (profiles.birth_date) : demandée par les éditeurs
--    de postes publics, sert aussi de mot de passe de départ (JJMMAAAA) à changer
--    à la première connexion (profiles.must_change_password).
-- 3. Charte informatique, règlement intérieur, autorisation parentale : textes
--    par médiathèque (communes), acceptation datée par usager (profiles).
-- 4. Clients de l'API (api_clients, clé stockée en SHA-256 seulement) et journal
--    des appels (api_journal, gardé 1 an) pour l'Edge Function « api ».
-- Migration additive, relançable.

-- ---------- profiles ----------
alter table public.profiles add column if not exists pc_login text;
alter table public.profiles add column if not exists birth_date date;
alter table public.profiles add column if not exists must_change_password boolean not null default false;
alter table public.profiles add column if not exists charte_informatique_at timestamptz;
alter table public.profiles add column if not exists reglement_at timestamptz;
alter table public.profiles add column if not exists parental_consent boolean;
alter table public.profiles add column if not exists parental_consent_at timestamptz;
create unique index if not exists profiles_pc_login_key on public.profiles (pc_login);

-- ---------- communes ----------
alter table public.communes add column if not exists charte_informatique text;
alter table public.communes add column if not exists reglement_interieur text;
alter table public.communes add column if not exists require_charte_informatique boolean not null default false;
alter table public.communes add column if not exists require_reglement boolean not null default false;
alter table public.communes add column if not exists require_parental_consent boolean not null default true;

-- ---------- identifiant court ----------
create or replace function public.new_pc_login() returns text
language plpgsql volatile set search_path = public as $$
declare v text;
begin
  loop
    v := (100000 + floor(random() * 900000))::int::text;
    exit when not exists (select 1 from public.profiles where pc_login = v);
  end loop;
  return v;
end $$;

create or replace function public.profiles_set_pc_login() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.pc_login is null then new.pc_login := public.new_pc_login(); end if;
  if new.birth_date is not null then new.birth_year := extract(year from new.birth_date)::smallint; end if;
  return new;
end $$;

drop trigger if exists trg_profiles_pc_login on public.profiles;
create trigger trg_profiles_pc_login before insert or update of pc_login, birth_date on public.profiles
  for each row execute function public.profiles_set_pc_login();

update public.profiles set pc_login = public.new_pc_login() where pc_login is null;

-- ---------- RPC agent : date de naissance, chartes, autorisation parentale ----------
create or replace function public.agent_can_manage_user(p_user_id uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or (public.is_agent() and exists (
    select 1 from public.profiles p where p.id = p_user_id and p.commune_id = public.agent_commune_id()));
$$;

create or replace function public.set_usager_postes(
  p_user_id uuid, p_birth_date date, p_charte boolean, p_reglement boolean, p_parental boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.agent_can_manage_user(p_user_id) then
    raise exception 'Réservé aux agents de la médiathèque de cet usager';
  end if;
  if p_birth_date is not null and (p_birth_date < date '1900-01-01' or p_birth_date > current_date) then
    raise exception 'Date de naissance invalide';
  end if;
  update public.profiles set
    birth_date = p_birth_date,
    birth_year = coalesce(extract(year from p_birth_date)::smallint, birth_year),
    charte_informatique_at = case when p_charte then coalesce(charte_informatique_at, now()) else null end,
    reglement_at = case when p_reglement then coalesce(reglement_at, now()) else null end,
    parental_consent = p_parental,
    parental_consent_at = case when p_parental is null then null
                               when p_parental is distinct from parental_consent then now()
                               else parental_consent_at end
  where id = p_user_id;
end $$;
grant execute on function public.set_usager_postes(uuid, date, boolean, boolean, boolean) to authenticated;

-- ---------- RPC usager : accepter charte / règlement, mot de passe changé ----------
create or replace function public.accept_my_documents(p_charte boolean, p_reglement boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.profiles set
    charte_informatique_at = case when p_charte then coalesce(charte_informatique_at, now()) else charte_informatique_at end,
    reglement_at = case when p_reglement then coalesce(reglement_at, now()) else reglement_at end
  where id = auth.uid();
end $$;
grant execute on function public.accept_my_documents(boolean, boolean) to authenticated;

create or replace function public.clear_must_change_password()
returns void language sql security definer set search_path = public as $$
  update public.profiles set must_change_password = false where id = auth.uid();
$$;
grant execute on function public.clear_must_change_password() to authenticated;

-- ---------- Clients de l'API et journal ----------
create table if not exists public.api_clients (
  id bigint generated always as identity primary key,
  name text not null,
  key_hash text not null unique,          -- SHA-256 hex de la clé, jamais la clé
  commune_ids bigint[] not null,          -- médiathèques que ce client peut interroger
  allowed_ips text[],                     -- null = toutes les adresses (phase de test)
  active boolean not null default true,
  created_at timestamptz not null default now(),
  last_used_at timestamptz
);
alter table public.api_clients enable row level security;  -- aucune politique : service_role seulement

create table if not exists public.api_journal (
  id bigint generated always as identity primary key,
  client_id bigint references public.api_clients(id) on delete set null,
  route text not null,
  identifiant text,
  user_id uuid,
  resultat text not null,
  ip text,
  at timestamptz not null default now()
);
create index if not exists api_journal_ident_at on public.api_journal (identifiant, at desc);
alter table public.api_journal enable row level security;  -- aucune politique : service_role seulement

create or replace function public.purge_api_journal() returns void
language sql security definer set search_path = public as $$
  delete from public.api_journal where at < now() - interval '1 year';
$$;
