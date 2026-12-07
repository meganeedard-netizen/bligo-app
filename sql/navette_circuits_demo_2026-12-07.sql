-- Réseau de démo (community 2) : 2 circuits pour la démo MD22 du jeu. 10/12/2026.
do $$ declare n bigint; s bigint;
begin
  if exists (select 1 from public.navette_circuits where community_id = 2) then return; end if;
  insert into public.navette_circuits (community_id, name, weekday) values (2, 'Circuit Nord', 4) returning id into n;
  insert into public.navette_circuits (community_id, name, weekday) values (2, 'Circuit Sud', 2) returning id into s;
  insert into public.navette_circuit_stops values (n, 10, 1), (n, 9, 2), (s, 11, 1);
end $$;
