-- BliGO - Sécurité (03/12/2026, analyse de sécurité Supabase)
-- Des fonctions « security definer » étaient appelables par n'importe qui,
-- même sans compte (droit EXECUTE donné à PUBLIC par défaut) :
-- 1. Tâches planifiées et internes : plus appelables que par la base
--    elle-même (pg_cron, autres fonctions) et le service_role.
-- 2. Fonctions qui renvoient des infos sur un usager : réservées aux
--    personnes connectées.
-- Vérifié avant : aucune n'est appelée par l'appli ou le logiciel sauf
-- family_usage et inventory_report (connectés), aucune règle d'accès (RLS)
-- ni fonction non-definer ne les utilise.

do $$
declare f text;
begin
  foreach f in array array[
    'expire_old_free_book_loans', 'expire_old_reservations', 'mark_presumed_lost',
    'queue_membership_reminders', 'queue_return_reminders', 'recheck_evenement_culturel_defi',
    'remind_to_review_returned_books', 'remind_upcoming_returns', 'send_event_reminders',
    'promote_next_hold', 'refresh_book_available', 'check_and_award_badges', 'check_defis'] loop
    execute (select string_agg(format('revoke execute on function %s from public, anon, authenticated; grant execute on function %s to service_role;', p.oid::regprocedure, p.oid::regprocedure), ' ')
             from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = f);
  end loop;
  foreach f in array array[
    'family_usage', 'has_open_debt', 'family_quota_reached', 'loan_limit_error', 'membership_status',
    'age_block_message', 'inventory_report', 'new_card_number'] loop
    execute (select string_agg(format('revoke execute on function %s from public, anon; grant execute on function %s to authenticated, service_role;', p.oid::regprocedure, p.oid::regprocedure), ' ')
             from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = f);
  end loop;
end $$;
