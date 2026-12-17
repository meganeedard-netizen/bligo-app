-- Préinscription / ajout d'un inscrit (17/12/2026, demande de Mégane) :
-- âge exact (et plus la tranche) + commune de domicile choisie dans une liste.
-- La tranche d'âge Néoscrib et « habite la commune » sont déduites automatiquement.
alter table public.profiles add column if not exists home_commune text;
alter table public.communes add column if not exists code_departement text;
update public.communes set code_departement = '971' where id in (1, 8, 9, 10, 11, 12) and code_departement is null;

drop function if exists public.set_usager_neoscrib(uuid, text, boolean, boolean);
create or replace function public.set_usager_neoscrib(p_user_id uuid, p_age_group text, p_resident boolean, p_collectivite boolean,
  p_age smallint default null, p_home_commune text default null)
returns void language plpgsql security definer set search_path to 'public' as $function$
begin
  if not (public.is_super_admin() or (public.is_agent() and exists (
    select 1 from public.profiles p where p.id = p_user_id and p.commune_id = public.agent_commune_id()))) then
    raise exception 'Réservé aux agents de la médiathèque de cet usager';
  end if;
  if p_age_group is not null and p_age_group not in ('enfant', 'adulte', 'senior') then
    raise exception 'Tranche d''âge inconnue';
  end if;
  if p_age is not null and (p_age < 0 or p_age > 120) then
    raise exception 'Âge invalide';
  end if;
  update public.profiles
     set age_group = p_age_group, resident = p_resident, is_collectivite = coalesce(p_collectivite, false),
         declared_age = case when p_age is not null and p_age <= 17 then p_age when p_age is not null then null else declared_age end,
         declared_on = case when p_age is not null and p_age <= 17 then current_date when p_age is not null then null else declared_on end,
         birth_year = case when p_age is not null and birth_date is null then (extract(year from current_date)::int - p_age)::smallint else birth_year end,
         home_commune = coalesce(nullif(trim(p_home_commune), ''), home_commune)
   where id = p_user_id;
end;
$function$;
grant execute on function public.set_usager_neoscrib(uuid, text, boolean, boolean, smallint, text) to authenticated;
notify pgrst, 'reload schema';
