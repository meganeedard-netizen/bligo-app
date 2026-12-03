-- BliGO - Numéro de carte = identifiant des ordinateurs (03/12/2026)
-- Demande de Mégane après la visio Novatice : un seul numéro, simple à taper
-- sur un poste public : 3 lettres de la médiathèque + 6 chiffres, sans espace
-- (ex. CLA482615). Remplace l'ancien format VF-AAAA-NNNNN.
-- - communes.card_prefix : 3 lettres, réglables par la direction (n'agit que
--   sur les nouveaux numéros). Par défaut : 3 premières lettres du nom.
-- - Un numéro VF-… est remplacé dès que l'usager a une médiathèque.
-- - Numéro repris d'un ancien logiciel (adhérents importés) : gardé tel quel.
-- - profiles.pc_login suit toujours subscriber_number (même valeur).
-- Migration additive, relançable.

alter table public.communes add column if not exists card_prefix text;

create or replace function public.default_card_prefix(p_name text) returns text
language sql immutable as $$
  select rpad(left(upper(regexp_replace(translate(coalesce(p_name, ''),
    'àâäáãåçéèêëíìîïñóòôöõúùûüýÿÀÂÄÁÃÅÇÉÈÊËÍÌÎÏÑÓÒÔÖÕÚÙÛÜÝ',
    'aaaaaaceeeeiiiinooooouuuuyyAAAAAACEEEEIIIINOOOOOUUUUY'), '[^A-Za-z]', '', 'g')), 3), 3, 'X');
$$;

update public.communes set card_prefix = public.default_card_prefix(name) where card_prefix is null;

create or replace function public.new_card_number(p_commune_id bigint) returns text
language plpgsql volatile security definer set search_path = public as $$
declare v_prefix text; v text;
begin
  select coalesce(card_prefix, public.default_card_prefix(name)) into v_prefix from public.communes where id = p_commune_id;
  v_prefix := coalesce(v_prefix, 'BLI');
  loop
    v := v_prefix || (100000 + floor(random() * 900000))::int::text;
    exit when not exists (select 1 from public.profiles where subscriber_number = v);
  end loop;
  return v;
end $$;

-- Remplace la fonction du trigger du 01/12 (identifiant de 6 chiffres seuls).
create or replace function public.profiles_set_pc_login() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.commune_id is not null and (new.subscriber_number is null or new.subscriber_number ~ '^VF-[0-9]{4}-[0-9]{5}$') then
    new.subscriber_number := public.new_card_number(new.commune_id);
  end if;
  new.pc_login := new.subscriber_number;
  if new.birth_date is not null then new.birth_year := extract(year from new.birth_date)::smallint; end if;
  return new;
end $$;

drop trigger if exists trg_profiles_pc_login on public.profiles;
create trigger trg_profiles_pc_login before insert or update of pc_login, birth_date, commune_id, subscriber_number on public.profiles
  for each row execute function public.profiles_set_pc_login();

-- Numéros existants au format VF-… (comptes de démo et de test au 03/12/2026).
update public.profiles set subscriber_number = subscriber_number
 where commune_id is not null and subscriber_number ~ '^VF-[0-9]{4}-[0-9]{5}$';
update public.profiles set pc_login = subscriber_number where pc_login is distinct from subscriber_number;

-- Réglage direction : les 3 lettres.
create or replace function public.update_commune_card_prefix(p_commune_id bigint, p_prefix text)
returns void language plpgsql security definer set search_path = public as $$
declare v text := upper(trim(coalesce(p_prefix, '')));
begin
  if not (public.is_super_admin() or (public.is_direction() and public.agent_commune_id() = p_commune_id)) then
    raise exception 'Réservé à la direction de cette médiathèque';
  end if;
  if v !~ '^[A-Z]{3}$' then raise exception 'Il faut 3 lettres, sans accent (exemple : CLA)'; end if;
  update public.communes set card_prefix = v where id = p_commune_id;
end $$;
grant execute on function public.update_commune_card_prefix(bigint, text) to authenticated;
