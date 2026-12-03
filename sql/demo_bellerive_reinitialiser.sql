-- Remet la démo Bellerive à zéro après une visio (03/12/2026) :
-- 2 livres en route de Bellerive vers Val-Fleuri, 3 livres de Val-Fleuri à envoyer.
begin;
update public.transfers set status = 'in_transit', received_at = null, received_by = null, sent_by = null,
       requested_at = now() - interval '2 days', sent_at = now() - interval '1 day' where id in (34, 35);
update public.book_copies set status = 'in_transit', current_commune_id = 12 where id in (400, 401);
update public.transfers set status = 'requested', sent_at = null, sent_by = null, received_at = null, received_by = null,
       requested_at = now() - case id when 36 then interval '1 day' when 37 then interval '5 hours' else interval '2 hours' end
 where id in (36, 37, 38);
update public.book_copies set status = 'available', current_commune_id = 1 where id in (21, 23, 24);
commit;
