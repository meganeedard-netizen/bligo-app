-- Mode « MD externe » (04/12/2026, demande de Mégane).
-- La médiathèque départementale (MD) n'est pas sur BliGO (ex. BiblioPôle 49
-- sous Orphée) : la médiathèque commande sur le portail professionnel de la
-- MD, reçoit les documents par la navette avec les codes-barres de la MD,
-- les catalogue dans BliGO (import du fichier de la MD ou scan, origine
-- « dépôt de la médiathèque départementale » = book_copies.source 'depot_bd'),
-- les prête, puis les rend à la MD quand elle les rappelle.
-- Si la MD du réseau EST sur BliGO, c'est le prêt à deux niveaux qui
-- s'applique (sql/pret_deux_niveaux_2026-11-16.sql) : ce mode ne s'affiche pas.

alter table public.communes add column if not exists md_nom text;
alter table public.communes add column if not exists md_portail_url text;
alter table public.communes add column if not exists md_contact text;
alter table public.book_copies add column if not exists md_a_rendre boolean not null default false;

-- Nouveau motif de sortie du fonds : rendu à la MD (pas un désherbage).
alter table public.book_copies drop constraint if exists book_copies_withdrawn_reason_check;
alter table public.book_copies add constraint book_copies_withdrawn_reason_check check (withdrawn_reason is null or withdrawn_reason = any (array['incorrect', 'ordinaire', 'use', 'perime', 'inadequat', 'autre', 'rendu_md']));
alter table public.book_copies drop constraint if exists book_copies_withdrawn_destination_check;
alter table public.book_copies add constraint book_copies_withdrawn_destination_check check (withdrawn_destination is null or withdrawn_destination = any (array['don', 'pilon', 'vente', 'autre_structure', 'autre', 'md']));

-- Réglages > Médiathèque départementale (direction)
create or replace function public.update_commune_md(p_commune_id bigint, p_nom text, p_url text, p_contact text)
returns void language plpgsql security definer set search_path = public as $$
declare v_url text := nullif(trim(coalesce(p_url, '')), '');
begin
  if not (public.is_super_admin() or (public.is_direction() and public.agent_commune_id() = p_commune_id)) then
    raise exception 'Réservé à la direction de cette médiathèque';
  end if;
  if v_url is not null and v_url !~* '^https?://' then v_url := 'https://' || v_url; end if;
  update public.communes
    set md_nom = nullif(trim(coalesce(p_nom, '')), ''),
        md_portail_url = v_url,
        md_contact = nullif(trim(coalesce(p_contact, '')), '')
    where id = p_commune_id;
end $$;

-- Tout l'écran « Dépôts MD » en mode externe
create or replace function public.md_externe_overview()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_commune bigint; c record; v_has_bdp boolean;
begin
  if not (public.is_agent() or public.is_super_admin()) then raise exception 'Accès réservé aux agents'; end if;
  v_commune := public.agent_commune_id();
  select * into c from public.communes where id = v_commune;
  v_has_bdp := coalesce(c.is_bdp, false) or exists (
    select 1 from public.communes x where x.is_bdp and c.community_id is not null and x.community_id = c.community_id);
  return jsonb_build_object(
    'has_bdp_reseau', v_has_bdp,
    'nom', c.md_nom, 'url', c.md_portail_url, 'contact', c.md_contact,
    'copies', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', bc.id, 'barcode', bc.barcode, 'status', bc.status, 'a_rendre', bc.md_a_rendre,
        'depuis', coalesce(bc.acquired_at, bc.created_at::date),
        'book_id', b.id, 'title', b.title, 'author', b.author, 'cover_url', b.cover_url,
        'cover_initial', b.cover_initial, 'category', b.category, 'shelf_location', coalesce(bc.shelf_location, b.shelf_location),
        'due_date', (select l.due_at from public.loans l where l.copy_id = bc.id and l.returned_at is null order by l.id desc limit 1)
      ) order by bc.md_a_rendre desc, b.title)
      from public.book_copies bc join public.books b on b.id = bc.book_id
      where bc.source = 'depot_bd' and bc.owner_commune_id = v_commune and bc.status not in ('withdrawn', 'lost')), '[]'::jsonb),
    'rendus_90j', (select count(*) from public.book_copies bc
      where bc.source = 'depot_bd' and bc.owner_commune_id = v_commune and bc.status = 'withdrawn'
        and bc.withdrawn_reason = 'rendu_md' and bc.withdrawn_at > now() - interval '90 days')
  );
end $$;

-- La MD rappelle des documents : cocher / décocher « à rendre »
create or replace function public.md_marquer_a_rendre(p_copy_ids bigint[], p_value boolean)
returns integer language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if not (public.is_agent() or public.is_super_admin()) then raise exception 'Accès réservé aux agents'; end if;
  update public.book_copies set md_a_rendre = coalesce(p_value, false)
    where id = any(p_copy_ids) and source = 'depot_bd' and owner_commune_id = public.agent_commune_id();
  get diagnostics n = row_count;
  return n;
end $$;

-- Retour à la MD : un scan = un document mis dans la navette.
-- Le document sort du fonds (comme un désherbage, motif « Rendu à la MD ») ;
-- s'il n'en reste aucun exemplaire, la notice sort du catalogue.
create or replace function public.md_rendre(p_barcode text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_commune bigint; v_copy record; v_book record; v_archived boolean := false;
begin
  if not (public.is_agent() or public.is_super_admin()) then raise exception 'Accès réservé aux agents'; end if;
  v_commune := public.agent_commune_id();
  select bc.* into v_copy from public.book_copies bc
    where upper(trim(bc.barcode)) = upper(trim(p_barcode)) and bc.owner_commune_id = v_commune
    order by (bc.status = 'withdrawn'), bc.id desc limit 1;
  if v_copy.id is null then
    return jsonb_build_object('ok', false, 'message', 'Aucun document de la médiathèque avec ce code-barres.');
  end if;
  select * into v_book from public.books where id = v_copy.book_id;
  if v_copy.source is distinct from 'depot_bd' then
    return jsonb_build_object('ok', false, 'title', v_book.title, 'message', '« ' || v_book.title || ' » n''est pas un document de la médiathèque départementale.');
  end if;
  if v_copy.status = 'withdrawn' then
    return jsonb_build_object('ok', false, 'title', v_book.title, 'message', '« ' || v_book.title || ' » est déjà rendu à la médiathèque départementale.');
  end if;
  if v_copy.status in ('borrowed', 'reserved', 'in_transit') then
    update public.book_copies set md_a_rendre = true where id = v_copy.id;
    return jsonb_build_object('ok', false, 'title', v_book.title, 'message',
      '« ' || v_book.title || ' » est ' || case v_copy.status when 'borrowed' then 'prêté à un usager' when 'reserved' then 'mis de côté pour un usager' else 'en transit' end
      || ' : il est marqué « à rendre » et le comptoir le signalera à son retour.');
  end if;
  update public.book_copies
    set status = 'withdrawn', withdrawn_reason = 'rendu_md', withdrawn_destination = 'md',
        withdrawn_at = now(), withdrawn_by = auth.uid(), md_a_rendre = false
    where id = v_copy.id;
  if not exists (select 1 from public.book_copies c where c.book_id = v_book.id and c.status not in ('withdrawn', 'lost')) then
    update public.books set archived = true, available = false where id = v_book.id;
    update public.holds set status = 'cancelled' where book_id = v_book.id and status = 'waiting';
    v_archived := true;
  end if;
  return jsonb_build_object('ok', true, 'title', v_book.title, 'archived', v_archived,
    'message', '« ' || v_book.title || ' » rendu à la médiathèque départementale.');
end $$;

-- Au comptoir : un document rendu par un usager et attendu par la MD
create or replace function public.md_copie_a_rendre(p_barcode text)
returns boolean language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.book_copies
    where upper(trim(barcode)) = upper(trim(p_barcode)) and source = 'depot_bd' and md_a_rendre
      and owner_commune_id = public.agent_commune_id());
$$;

grant execute on function public.update_commune_md(bigint, text, text, text) to authenticated;
grant execute on function public.md_externe_overview() to authenticated;
grant execute on function public.md_marquer_a_rendre(bigint[], boolean) to authenticated;
grant execute on function public.md_rendre(text) to authenticated;
grant execute on function public.md_copie_a_rendre(text) to authenticated;

-- Statistiques de désherbage : sans les documents rendus à la MD
CREATE OR REPLACE FUNCTION public.weeding_stats(p_year integer)
 RETURNS TABLE(reason text, destination text, copies bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select withdrawn_reason, withdrawn_destination, count(*)
  from public.book_copies
  where status = 'withdrawn' and extract(year from withdrawn_at) = p_year
      and withdrawn_reason is distinct from 'rendu_md' -- documents rendus à la MD : pas du désherbage (04/12/2026)
    and (public.agent_commune_id() is null or current_commune_id = public.agent_commune_id())
  group by 1, 2 order by 3 desc;
$function$;
