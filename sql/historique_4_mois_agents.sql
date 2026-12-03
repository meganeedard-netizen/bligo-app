-- BliGO - Historique des prêts : 4 mois pour la médiathèque, tout pour l'usager (03/12/2026)
-- Décision de Mégane (repère CNIL des bibliothèques : lien usager / prêt
-- effacé au plus tard 4 mois après le retour).
-- - Agents et super admin : un prêt rendu depuis plus de 4 mois n'est plus
--   lisible (règle d'accès de la base, pas seulement l'affichage). Prêts en
--   cours, retards et sommes dues restent visibles.
-- - Statistiques : comptées côté serveur, sans nom, donc complètes.
-- - Usager : voit tout son historique tant qu'il garde « Garder mon
--   historique ». S'il le coupe, ses prêts rendus depuis plus de 4 mois sont
--   anonymisés tout de suite, puis chaque nuit.
-- Migration relançable.

-- 1. Prêts
alter policy "Les agents gèrent les prêts de leur réseau" on public.loans
  using ((returned_at is null or returned_at > now() - interval '4 months') and (
    is_super_admin() OR agent_sees_commune(borrowed_at_commune_id) OR agent_sees_commune(returned_at_commune_id)
    OR exists (select 1 from book_copies c where c.id = loans.copy_id and (agent_sees_commune(c.owner_commune_id) or agent_sees_commune(c.current_commune_id)))));

-- 2. Réservations terminées (récupérées ou expirées) depuis plus de 4 mois
create or replace function public.reservation_recente(r public.reservations) returns boolean
language sql stable security definer set search_path = public as $$
  select r.status not in ('recupere', 'expiree')
      or coalesce(r.ready_at, r.ordered_at, r.created_at) > now() - interval '4 months'
      or exists (select 1 from public.loans l where l.reservation_id = r.id
                 and (l.returned_at is null or l.returned_at > now() - interval '4 months'));
$$;
grant execute on function public.reservation_recente(public.reservations) to authenticated, service_role;

alter policy "Un agent voit les réservations de son réseau" on public.reservations
  using (public.reservation_recente(reservations) and (is_super_admin() OR (is_agent() AND (agent_sees_commune(pickup_commune_id)
    OR exists (select 1 from books b where b.id = reservations.book_id and agent_sees_commune(b.commune_id))))));
alter policy "Un agent met à jour les réservations de son réseau" on public.reservations
  using (public.reservation_recente(reservations) and (is_super_admin() OR (is_agent() AND (agent_sees_commune(pickup_commune_id)
    OR exists (select 1 from books b where b.id = reservations.book_id and agent_sees_commune(b.commune_id))))));

-- 3. Statistiques sans nom
create or replace function public.loan_counts_by_month(p_commune_id bigint, p_year integer)
returns integer[] language plpgsql stable security definer set search_path = public as $$
declare v integer[];
begin
  if not (public.is_super_admin() or (public.is_agent() and public.agent_sees_commune(p_commune_id))) then
    raise exception 'Accès réservé aux agents';
  end if;
  select array_agg(coalesce(c, 0) order by m) into v
    from generate_series(1, 12) m
    left join (select extract(month from borrowed_at)::int mo, count(*)::int c from public.loans
                where borrowed_at_commune_id = p_commune_id and extract(year from borrowed_at) = p_year group by 1) x on x.mo = m;
  return v;
end $$;
revoke execute on function public.loan_counts_by_month(bigint, integer) from public, anon;
grant execute on function public.loan_counts_by_month(bigint, integer) to authenticated, service_role;

create or replace function public.loan_counts_for_users(p_user_ids uuid[])
returns table(user_id uuid, total integer, active integer) language sql stable security definer set search_path = public as $$
  select l.user_id, count(*)::int, count(*) filter (where l.returned_at is null)::int
    from public.loans l
   where (public.is_super_admin() or public.is_agent())
     and l.user_id = any(p_user_ids)
     and (public.is_super_admin() or public.agent_sees_commune(l.borrowed_at_commune_id))
   group by l.user_id;
$$;
revoke execute on function public.loan_counts_for_users(uuid[]) from public, anon;
grant execute on function public.loan_counts_for_users(uuid[]) to authenticated, service_role;

-- 4. Choix de l'usager
alter table public.profiles add column if not exists keep_loan_history boolean not null default true;

create or replace function public.anonymize_history_opt_out(p_user_id uuid default null)
returns integer language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  with done as (
    update public.loans l set user_id = null, anonymized_at = now()
      from public.profiles p
     where p.id = l.user_id and p.keep_loan_history = false
       and (p_user_id is null or p.id = p_user_id)
       and l.returned_at is not null and l.returned_at < now() - interval '4 months'
    returning l.id, l.reservation_id
  ), r as (
    update public.reservations set user_id = null
     where id in (select reservation_id from done where reservation_id is not null)
    returning 1
  )
  select count(*) into n from done;
  return n;
end $$;
revoke execute on function public.anonymize_history_opt_out(uuid) from public, anon, authenticated;
grant execute on function public.anonymize_history_opt_out(uuid) to service_role;

create or replace function public.set_keep_loan_history(p_keep boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  update public.profiles set keep_loan_history = coalesce(p_keep, true) where id = auth.uid();
  if p_keep = false then perform public.anonymize_history_opt_out(auth.uid()); end if;
end $$;
revoke execute on function public.set_keep_loan_history(boolean) from public, anon;
grant execute on function public.set_keep_loan_history(boolean) to authenticated;

select cron.unschedule('anonymize-history-opt-out') where exists (select 1 from cron.job where jobname = 'anonymize-history-opt-out');
select cron.schedule('anonymize-history-opt-out', '20 3 * * *', 'select public.anonymize_history_opt_out()');
