-- Navette « tous les jours » (17/12/2026, demande de Mégane pour les réseaux à navette quotidienne type Valence Romans).
-- weekday = 8 : passage du lundi au samedi. 1..7 = un jour précis, null = pas de jour fixe.
alter table public.navette_circuits drop constraint if exists navette_circuits_weekday_check;
alter table public.navette_circuits add constraint navette_circuits_weekday_check check (weekday between 1 and 8);
CREATE OR REPLACE FUNCTION public.navette_circuit_save(p_id bigint, p_name text, p_weekday integer, p_commune_ids bigint[])
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_comm bigint := public.navette_md_community(); v_id bigint; i int;
begin
  if coalesce(trim(p_name), '') = '' then raise exception 'Donne un nom au circuit'; end if;
  if p_weekday is not null and p_weekday not between 1 and 8 then raise exception 'Jour invalide'; end if;
  if exists (select 1 from unnest(coalesce(p_commune_ids, '{}')) x
             where not exists (select 1 from public.communes c where c.id = x and c.community_id = v_comm and not coalesce(c.is_bdp, false))) then
    raise exception 'Une bibliothèque ne fait pas partie du réseau';
  end if;
  if p_id is null then
    insert into public.navette_circuits (community_id, name, weekday) values (v_comm, trim(p_name), p_weekday) returning id into v_id;
  else
    update public.navette_circuits set name = trim(p_name), weekday = p_weekday
      where id = p_id and community_id = v_comm returning id into v_id;
    if v_id is null then raise exception 'Circuit introuvable'; end if;
  end if;
  -- Une bibliothèque n'est que sur un circuit : on la retire des autres.
  delete from public.navette_circuit_stops s using public.navette_circuits nc
    where s.circuit_id = nc.id and nc.community_id = v_comm
      and (s.circuit_id = v_id or s.commune_id = any(coalesce(p_commune_ids, '{}')));
  if p_commune_ids is not null then
    for i in 1 .. coalesce(array_length(p_commune_ids, 1), 0) loop
      insert into public.navette_circuit_stops (circuit_id, commune_id, position)
        values (v_id, p_commune_ids[i], i) on conflict do nothing;
    end loop;
  end if;
  return v_id;
end $function$

;
notify pgrst, 'reload schema';
