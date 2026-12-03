-- BliGO - Nettoyage des avertissements de sécurité Supabase (03/12/2026)
-- 1. Fonctions « security definer » : plus appelables sans connexion, sauf
--    celles des pages visibles sans compte (catalogue invité, agenda,
--    inscription, CAS) et celles des règles d'accès (RLS).
-- 2. search_path figé sur les fonctions qui ne l'avaient pas.
-- 3. Tables internes sans règle : règle explicite « aucun accès direct »
--    (seuls la base et le serveur y accèdent).
-- 4. pg_net sorti du schéma public.

do $$
declare r record;
begin
  for r in
    with keep as (
      select unnest(array['accept_my_documents','agenda_bilan','bdp_for_commune','cas_issue_ticket','clear_must_change_password','confirmer_mon_email','count_digital_open','declare_my_profile','event_rsvp_counts','join_hold','leave_hold','my_holds','neoscrib_auto','rattacher_ma_mediatheque','reconnaitre_adherent','reconnaitre_adherent_par_carte','request_membership','set_my_birth_date',
        'agent_commune_id','agent_sees_commune','hidden_commune_ids','is_agent','is_direction','is_super_admin']) n
    ), nondef as (
      select prosrc from pg_proc where pronamespace = 'public'::regnamespace and not prosecdef
    )
    select p.oid::regprocedure f
      from pg_proc p
     where p.pronamespace = 'public'::regnamespace and p.prosecdef
       and p.prorettype not in ('trigger'::regtype, 'event_trigger'::regtype)
       and p.proname not in (select n from keep)
       and not exists (select 1 from nondef d where d.prosrc ~ ('\m' || p.proname || '\s*\('))
       and has_function_privilege('anon', p.oid, 'execute')
  loop
    execute format('revoke execute on function %s from public, anon', r.f);
    execute format('grant execute on function %s to authenticated, service_role', r.f);
  end loop;
end $$;

do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure f from pg_proc p
     where p.pronamespace = 'public'::regnamespace and p.prokind = 'f'
       and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%')
       and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
  loop
    execute format('alter function %s set search_path = public, extensions', r.f);
  end loop;
end $$;

do $$
declare t text;
begin
  foreach t in array array['adherents_tentatives','api_clients','api_journal','cas_identities','cas_tickets','email_outbox'] loop
    if not exists (select 1 from pg_policy where polrelid = ('public.' || t)::regclass) then
      execute format('create policy "Aucun accès direct" on public.%I for all to anon, authenticated using (false) with check (false)', t);
    end if;
  end loop;
end $$;

-- 4. pg_net (exécuté à part, le 03/12/2026) :
-- drop extension pg_net; create extension pg_net schema extensions;
