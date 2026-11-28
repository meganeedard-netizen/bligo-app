-- Transferts visibles sur le compte de Mégane (28/11/2026, demande de Mégane) :
-- pendant ses visios, elle montre l'écran Transferts depuis son propre compte
-- (Val-Fleuri), sans se reconnecter sur un compte de démo.
-- On ajoute une médiathèque de démo « Bellerive » dans le réseau de
-- Val-Fleuri (Communauté pilote). Elle n'est visible QUE par les agents de ce
-- réseau (et la super-admin) : usagers, visiteurs et autres réseaux ne la
-- voient pas (ni la commune, ni ses exemplaires).
-- Retour arrière : en bas du fichier.

alter table public.communes add column if not exists demo_partner boolean not null default false;
comment on column public.communes.demo_partner is 'Médiathèque fictive de démonstration, visible seulement par les agents de son réseau.';

create or replace function public.hidden_commune_ids()
 returns bigint[]
 language sql
 stable security definer
 set search_path to 'public'
as $function$
  with moi as (
    select c2.community_id, co2.is_demo, p.role
    from public.profiles p
    join public.communes c2 on c2.id = p.commune_id
    join public.communities co2 on co2.id = c2.community_id
    where p.id = auth.uid()
  )
  select coalesce(array_agg(cm.id), '{}'::bigint[])
  from public.communes cm
  join public.communities co on co.id = cm.community_id
  where not public.is_super_admin()
    and (
      -- vrais comptes et visiteurs : réseaux de démo cachés
      (co.is_demo and cm.community_id is distinct from (select community_id from moi))
      -- comptes de démo : tout ce qui n'est pas leur réseau est caché
      or (coalesce((select is_demo from moi), false) and cm.community_id is distinct from (select community_id from moi))
      -- médiathèque fictive de démo : seulement pour les agents de son réseau
      or (cm.demo_partner and not exists (
            select 1 from moi where moi.role in ('agent', 'super_admin') and moi.community_id = cm.community_id))
    );
$function$;

-- La médiathèque fictive, réglages copiés de Val-Fleuri.
do $$
declare cols text; v_id bigint;
begin
  select string_agg(quote_ident(column_name), ', ') into cols
    from information_schema.columns
   where table_schema = 'public' and table_name = 'communes'
     and column_name not in ('id', 'name', 'created_at', 'logo_url', 'barcode_prefix', 'barcode_next',
                             'agenda_digest_last_at', 'lat', 'lng', 'payfip_numcli', 'payfip_mode',
                             'demo_partner', 'transfer_day', 'address', 'is_bdp');
  execute format('insert into public.communes (name, demo_partner, transfer_day, %s)
                  select %L, true, %L, %s from public.communes where id = 1 returning id',
                 cols, 'Bellerive', 'Mardi', cols) into v_id;

  -- Exemplaires de Bellerive en route vers Val-Fleuri (réservations d'usagers).
  insert into public.book_copies (book_id, barcode, owner_commune_id, current_commune_id, status, source)
  values (10, 'DEMO-BEL-0001', v_id, v_id, 'in_transit', 'purchase'),
         (13, 'DEMO-BEL-0002', v_id, v_id, 'in_transit', 'purchase'),
         (17, 'DEMO-BEL-0003', v_id, v_id, 'available',  'purchase'),
         (11, 'DEMO-BEL-0004', v_id, v_id, 'available',  'purchase');

  insert into public.transfers (copy_id, from_commune_id, to_commune_id, status, kind, requested_at, sent_at, notes)
  select c.id, v_id, 1, 'in_transit', 'standard', now() - interval '2 days', now() - interval '1 day',
         'Réservation d''un usager de Val-Fleuri'
    from public.book_copies c where c.barcode in ('DEMO-BEL-0001', 'DEMO-BEL-0002');

  -- Livres de Val-Fleuri demandés par Bellerive : à préparer pour la tournée du mardi.
  insert into public.transfers (copy_id, from_commune_id, to_commune_id, status, kind, requested_at, notes) values
    (23, 1, v_id, 'requested', 'standard', now() - interval '1 day',  'Réservation d''un usager de Bellerive'),
    (24, 1, v_id, 'requested', 'standard', now() - interval '5 hours', 'Réservation d''un usager de Bellerive'),
    (21, 1, v_id, 'requested', 'standard', now() - interval '2 hours', 'Réservation d''un usager de Bellerive');
end $$;

-- Retour arrière :
-- delete from public.transfers where from_commune_id = (select id from public.communes where demo_partner)
--    or to_commune_id = (select id from public.communes where demo_partner);
-- update public.book_copies set status = 'available', current_commune_id = owner_commune_id where id in (21, 23, 24);
-- delete from public.book_copies where barcode like 'DEMO-BEL-%';
-- delete from public.communes where demo_partner;
