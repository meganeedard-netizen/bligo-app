-- BliGO - API usagers, partie 2 (01/12/2026) : fonctions réservées au serveur
-- (Edge Function « api », clé service_role). Jamais appelables depuis l'appli.

-- Retrouve un usager par identifiant court (6 chiffres), n° de carte ou e-mail.
create or replace function public.api_find_user(p_ident text)
returns table (
  user_id uuid, pc_login text, subscriber_number text, full_name text, birth_date date, birth_year smallint,
  registration_status text, membership_expires_at timestamptz, commune_id bigint, commune_name text,
  charte_at timestamptz, reglement_at timestamptz, parental_consent boolean,
  require_charte boolean, require_reglement boolean, require_parental boolean,
  must_change_password boolean, app_access_closed_at timestamptz)
language sql stable security definer set search_path = public, auth as $$
  with q as (select regexp_replace(trim(coalesce(p_ident, '')), '\s+', '', 'g') as v)
  select p.id, p.pc_login, p.subscriber_number, p.full_name, p.birth_date, p.birth_year,
         p.registration_status, p.membership_expires_at, p.commune_id, c.name,
         p.charte_informatique_at, p.reglement_at, p.parental_consent,
         coalesce(c.require_charte_informatique, false), coalesce(c.require_reglement, false),
         coalesce(c.require_parental_consent, true),
         p.must_change_password, p.app_access_closed_at
  from q
  join public.profiles p on (
        p.pc_login = q.v
     or upper(p.subscriber_number) = upper(q.v)
     or (position('@' in q.v) > 0 and p.id = (select u.id from auth.users u where lower(u.email) = lower(q.v) limit 1)))
  left join public.communes c on c.id = p.commune_id
  where q.v <> ''
  limit 1;
$$;

-- Vérifie un mot de passe contre celui du compte (le même que dans l'appli).
create or replace function public.api_check_password(p_user_id uuid, p_password text)
returns boolean language sql stable security definer set search_path = public, auth, extensions as $$
  select exists (select 1 from auth.users u
                 where u.id = p_user_id and u.encrypted_password is not null
                   and u.encrypted_password = extensions.crypt(p_password, u.encrypted_password));
$$;

-- Nombre d'échecs récents pour un identifiant (anti-devinette).
create or replace function public.api_recent_failures(p_ident text)
returns int language sql stable security definer set search_path = public as $$
  select count(*)::int from public.api_journal
  where identifiant = p_ident and resultat in ('mot_de_passe_incorrect', 'inconnu') and at > now() - interval '15 minutes';
$$;

revoke all on function public.api_find_user(text) from public, anon, authenticated;
revoke all on function public.api_check_password(uuid, text) from public, anon, authenticated;
revoke all on function public.api_recent_failures(text) from public, anon, authenticated;
revoke all on function public.purge_api_journal() from public, anon, authenticated;
grant execute on function public.api_find_user(text) to service_role;
grant execute on function public.api_check_password(uuid, text) to service_role;
grant execute on function public.api_recent_failures(text) to service_role;
grant execute on function public.purge_api_journal() to service_role;

-- Réglages direction : charte informatique, règlement intérieur, autorisation parentale.
create or replace function public.update_commune_documents(
  p_commune_id bigint, p_charte text, p_reglement text,
  p_require_charte boolean, p_require_reglement boolean, p_require_parental boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.is_super_admin() or (public.is_direction() and public.agent_commune_id() = p_commune_id)) then
    raise exception 'Réservé à la direction de cette médiathèque';
  end if;
  update public.communes set
    charte_informatique = nullif(trim(coalesce(p_charte, '')), ''),
    reglement_interieur = nullif(trim(coalesce(p_reglement, '')), ''),
    require_charte_informatique = coalesce(p_require_charte, false),
    require_reglement = coalesce(p_require_reglement, false),
    require_parental_consent = coalesce(p_require_parental, true)
  where id = p_commune_id;
end $$;
grant execute on function public.update_commune_documents(bigint, text, text, boolean, boolean, boolean) to authenticated;
