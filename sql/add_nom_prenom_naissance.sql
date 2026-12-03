-- BliGO - Prénom et nom séparés + date de naissance demandée dans l'appli (03/12/2026)
-- Demande de Mégane après la visio Novatice (API des ordinateurs de la
-- médiathèque : prénom, nom, date de naissance).
-- - profiles.first_name / last_name. full_name reste (« Prénom Nom ») et suit
--   automatiquement ; un ancien code qui n'écrit que full_name est découpé
--   (premier mot = prénom).
-- - declare_my_profile accepte la date de naissance (inscription, profil).
-- - set_my_birth_date : une seule fois, pour un compte qui n'en a pas.
-- - update_usager_names : correction par un agent.
-- Migration additive, relançable.

alter table public.profiles add column if not exists first_name text;
alter table public.profiles add column if not exists last_name text;

create or replace function public.profiles_set_names() returns trigger
language plpgsql set search_path = public as $$
begin
  new.first_name := nullif(trim(regexp_replace(coalesce(new.first_name, ''), '\s+', ' ', 'g')), '');
  new.last_name := nullif(trim(regexp_replace(coalesce(new.last_name, ''), '\s+', ' ', 'g')), '');
  if tg_op = 'INSERT' or new.first_name is distinct from old.first_name or new.last_name is distinct from old.last_name then
    if new.first_name is not null or new.last_name is not null then
      new.full_name := trim(coalesce(new.first_name, '') || ' ' || coalesce(new.last_name, ''));
      return new;
    end if;
  end if;
  if (tg_op = 'INSERT' or new.full_name is distinct from old.full_name)
     and new.full_name is not null and new.full_name <> 'Nouvel usager' then
    new.first_name := nullif(split_part(trim(new.full_name), ' ', 1), '');
    new.last_name := nullif(trim(substr(trim(new.full_name), length(split_part(trim(new.full_name), ' ', 1)) + 1)), '');
  end if;
  return new;
end $$;

drop trigger if exists trg_profiles_names on public.profiles;
create trigger trg_profiles_names before insert or update of full_name, first_name, last_name on public.profiles
  for each row execute function public.profiles_set_names();

-- Comptes existants : découpage du nom complet.
update public.profiles set
  first_name = nullif(split_part(trim(full_name), ' ', 1), ''),
  last_name = nullif(trim(substr(trim(full_name), length(split_part(trim(full_name), ' ', 1)) + 1)), '')
 where first_name is null and last_name is null and full_name is not null and full_name <> 'Nouvel usager';

-- Inscription dans l'appli : prénom et nom séparés dès la création.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer as $function$
declare
  v_social boolean := coalesce(new.raw_app_meta_data->>'provider', 'email') in ('google', 'apple');
  v_account_type text := case when v_social or new.raw_user_meta_data->>'account_type' = 'officiel' then 'officiel' else 'libre' end;
  v_commune_id bigint := nullif(new.raw_user_meta_data->>'commune_id', '')::bigint;
  v_self_declared text := nullif(new.raw_user_meta_data->>'self_declared_category', '');
begin
  insert into public.profiles (id, full_name, first_name, last_name, subscriber_number, account_type, commune_id, registration_status, tariff_category, email_verifie)
  values (
    new.id,
    coalesce(nullif(new.raw_user_meta_data->>'full_name', ''), nullif(new.raw_user_meta_data->>'name', ''), 'Nouvel usager'),
    nullif(new.raw_user_meta_data->>'first_name', ''),
    nullif(new.raw_user_meta_data->>'last_name', ''),
    'VF-' || to_char(now(), 'YYYY') || '-' || lpad(floor(random() * 99999)::text, 5, '0'),
    v_account_type,
    case when v_account_type = 'officiel' then v_commune_id else null end,
    case when v_account_type = 'officiel' then 'pre_inscrit' else 'valide' end,
    case when v_self_declared in ('mineur', 'majeur') then v_self_declared else null end,
    v_social
  );
  return new;
end;
$function$;

-- L'usager peut corriger son prénom et son nom comme son nom complet.
create or replace function public.protect_profile_columns()
returns trigger language plpgsql set search_path to 'public' as $function$
declare
  allowed text[] := array[
    'full_name', 'first_name', 'last_name', 'preferred_categories', 'onboarding_completed',
    'reading_pace', 'reading_goal', 'notifications_enabled'
  ];
begin
  if current_user not in ('authenticated', 'anon') then return new; end if;
  if pg_trigger_depth() > 1 then return new; end if;
  if public.is_agent() then return new; end if;
  if (to_jsonb(new) - allowed) is distinct from (to_jsonb(old) - allowed) then
    raise exception 'Modification non autorisée : seuls ton nom et tes préférences peuvent être modifiés depuis l''appli.';
  end if;
  return new;
end;
$function$;

-- Déclaration à l'inscription / dans le profil, avec la date de naissance.
drop function if exists public.declare_my_profile(text, integer, integer, integer[]);
create or replace function public.declare_my_profile(p_category text, p_age integer default null, p_adults integer default null,
  p_children integer[] default null, p_birth_date date default null)
returns void language plpgsql security definer set search_path to 'public' as $function$
declare c integer;
begin
  if p_category is null or p_category not in ('majeur', 'mineur', 'famille') then raise exception 'Catégorie invalide.'; end if;
  if p_birth_date is not null and (p_birth_date > current_date or p_birth_date < date '1900-01-01') then raise exception 'Date de naissance invalide.'; end if;
  if p_birth_date is not null then
    p_age := extract(year from age(current_date, p_birth_date))::int;
    if p_category = 'mineur' and p_age >= 18 then p_category := 'majeur'; end if;
    if p_category <> 'mineur' and p_age < 18 then p_category := 'mineur'; end if;
  end if;
  if p_category = 'mineur' and (p_age is null or p_age < 0 or p_age > 17) then raise exception 'Indique ton âge (17 ans au plus).'; end if;
  if p_category = 'famille' then
    if p_adults is null or p_adults not in (1, 2) then raise exception 'Indique 1 ou 2 adultes.'; end if;
    if coalesce(array_length(p_children, 1), 0) not between 1 and 10 then raise exception 'Indique de 1 à 10 enfants.'; end if;
    foreach c in array p_children loop
      if c is null or c < 0 or c > 17 then raise exception 'Indique l''âge de chaque enfant (17 ans au plus).'; end if;
    end loop;
  end if;
  update public.profiles set
    tariff_category = p_category,
    declared_age = case when p_category = 'mineur' then p_age end,
    declared_on = case when p_category in ('mineur', 'famille') then current_date end,
    family_adults = case when p_category = 'famille' then p_adults end,
    family_children = case when p_category = 'famille' then p_children::smallint[] end,
    birth_date = coalesce(p_birth_date, birth_date)
  where id = auth.uid() and role = 'usager' and coalesce(registration_status, 'pre_inscrit') <> 'valide';
  if not found then raise exception 'Ton inscription est déjà validée : demande la modification à ta médiathèque.'; end if;
end $function$;
grant execute on function public.declare_my_profile(text, integer, integer, integer[], date) to authenticated;

-- Compte déjà validé sans date de naissance : l'usager la donne une fois.
-- Ensuite, seule la médiathèque la corrige.
create or replace function public.set_my_birth_date(p_birth_date date)
returns void language plpgsql security definer set search_path to 'public' as $function$
begin
  if p_birth_date is null or p_birth_date > current_date or p_birth_date < date '1900-01-01' then
    raise exception 'Date de naissance invalide.';
  end if;
  update public.profiles set birth_date = p_birth_date where id = auth.uid() and birth_date is null;
  if not found then raise exception 'Ta date de naissance est déjà enregistrée : demande la correction à ta médiathèque.'; end if;
end $function$;
grant execute on function public.set_my_birth_date(date) to authenticated;

-- Correction du prénom et du nom par un agent.
create or replace function public.update_usager_names(p_user_id uuid, p_first_name text, p_last_name text)
returns void language plpgsql security definer set search_path to 'public' as $function$
begin
  if not (public.is_agent() or public.is_super_admin()) then raise exception 'Accès réservé aux agents'; end if;
  if trim(coalesce(p_first_name, '')) = '' or trim(coalesce(p_last_name, '')) = '' then
    raise exception 'Le prénom et le nom sont obligatoires';
  end if;
  update public.profiles set first_name = trim(p_first_name), last_name = trim(p_last_name) where id = p_user_id;
end $function$;
grant execute on function public.update_usager_names(uuid, text, text) to authenticated;
