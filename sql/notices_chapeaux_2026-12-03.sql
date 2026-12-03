-- BliGO - Notices chapeaux (regroupement par œuvre) - 03/12/2026
-- Demande de la directrice de la médiathèque de Cognac : toutes les éditions,
-- traductions et adaptations d'une même œuvre (ex. Victor Hugo, Les Misérables :
-- poche, grand format, traduction, film, BD) regroupées sous une seule notice
-- chapeau, au lieu d'une liste « façon Fnac » document par document.
-- Modèle de la Transition bibliographique (BnF / Abes) : œuvre > expression >
-- manifestation (notre notice « books ») > exemplaire (« book_copies »).
--
-- 1. Table works (l'œuvre) + books.work_id, books.work_relation
--    (edition / traduction / adaptation), books.work_manual.
-- 2. Rattachement automatique : même titre (sans sous-titre) + même premier
--    auteur, quel que soit l'ordre « Victor Hugo » / « Hugo, Victor », sans
--    accents ni ponctuation. Les traductions et adaptations (titre ou auteur
--    différents) se rattachent à la main dans le logiciel, avec suggestions.
-- 3. File d'attente « n'importe quelle édition » : holds.any_edition. Au retour
--    d'un exemplaire, une personne qui attend une autre édition du même
--    document (même œuvre, même type de document, relation « édition ») passe
--    aussi dans la file.
-- Idempotent : peut être relancé.

-- ---------- 1. Structure ----------
create table if not exists public.works (
  id bigserial primary key,
  title text not null,
  author text,
  work_key text not null unique,
  title_key text not null,
  created_at timestamptz not null default now()
);
create index if not exists works_title_key_idx on public.works (title_key);

alter table public.works enable row level security;
drop policy if exists "Les œuvres sont publiques en lecture" on public.works;
create policy "Les œuvres sont publiques en lecture" on public.works for select using (true);
-- Pas d'écriture directe : tout passe par les fonctions ci-dessous.

alter table public.books add column if not exists work_id bigint references public.works(id) on delete set null;
alter table public.books add column if not exists work_relation text not null default 'edition';
alter table public.books add column if not exists work_manual boolean not null default false;
do $$ begin
  alter table public.books add constraint books_work_relation_check check (work_relation in ('edition', 'traduction', 'adaptation'));
exception when duplicate_object then null; end $$;
create index if not exists books_work_id_idx on public.books (work_id);

alter table public.holds add column if not exists any_edition boolean not null default false;

-- ---------- 2. Clés de regroupement ----------
create or replace function public.bligo_norm(p text)
returns text language sql immutable as $$
  select trim(regexp_replace(regexp_replace(lower(translate(coalesce(p, ''),
    'ÀÁÂÃÄÅàáâãäåÇçÈÉÊËèéêëÌÍÎÏìíîïÑñÒÓÔÕÖòóôõöÙÚÛÜùúûüÝýÿŒœÆæ’''',
    'AAAAAAaaaaaaCcEEEEeeeeIIIIiiiiNnOOOOOoooooUUUUuuuuYyyOoAa  ')),
    '[^a-z0-9]+', ' ', 'g'), '\s+', ' ', 'g'));
$$;

-- Titre de l'œuvre : sans sous-titre (« : … ») ni article, au début ou rejeté :
-- « Les Misérables » = « Misérables (Les) ».
create or replace function public.bligo_title_key(p_title text)
returns text language sql immutable as $$
  select regexp_replace(public.bligo_norm(regexp_replace(split_part(coalesce(p_title, ''), ' : ', 1), '\s*\((le|la|les|l''|un|une|des)\)\s*$', '', 'i')),
    '^(le|la|les|l|un|une|des|the) ', '');
$$;

-- Premier auteur, mots triés : « Victor Hugo » = « Hugo, Victor » = « HUGO Victor (1802-1885) ».
create or replace function public.bligo_author_key(p_author text)
returns text language sql immutable as $$
  select coalesce(string_agg(w, ' ' order by w), '')
  from unnest(string_to_array(public.bligo_norm(regexp_replace(
         regexp_replace(split_part(split_part(split_part(coalesce(p_author, ''), ';', 1), ' et ', 1), ' & ', 1), '\([^)]*\)', '', 'g'),
         '[0-9]', '', 'g')), ' ')) as w
  where length(w) > 1;
$$;

-- Œuvre correspondant à un titre + auteur (créée si besoin).
create or replace function public.bligo_work_for(p_title text, p_author text)
returns bigint language plpgsql security definer set search_path = public as $$
declare
  v_tk text := public.bligo_title_key(p_title);
  v_key text;
  v_id bigint;
begin
  if v_tk = '' then return null; end if;
  v_key := v_tk || '|' || public.bligo_author_key(p_author);
  select id into v_id from public.works where work_key = v_key;
  if v_id is null then
    insert into public.works (title, author, work_key, title_key)
    values (trim(split_part(p_title, ' : ', 1)), nullif(trim(p_author), ''), v_key, v_tk)
    on conflict (work_key) do nothing
    returning id into v_id;
    if v_id is null then select id into v_id from public.works where work_key = v_key; end if;
  end if;
  return v_id;
end $$;

-- Rattachement automatique à l'ajout et quand le titre ou l'auteur change
-- (sauf rattachement fait à la main par un agent).
create or replace function public.trg_books_work()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    if new.work_id is null then new.work_id := public.bligo_work_for(new.title, new.author); end if;
  elsif not new.work_manual and (new.work_id is null
        or new.title is distinct from old.title or new.author is distinct from old.author) then
    new.work_id := public.bligo_work_for(new.title, new.author);
  end if;
  return new;
end $$;
drop trigger if exists trg_books_work on public.books;
create trigger trg_books_work before insert or update of title, author, work_id on public.books
  for each row execute function public.trg_books_work();

-- Le rattachement à une œuvre n'est pas une modification de la notice : un
-- agent peut le faire même sur une notice qu'il n'a pas cataloguée.
create or replace function public.trg_protect_book_notice()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare k text[] := array['available','equipped','shelf_location','is_featured','archived','loan_duration_days_override','is_new_release','is_staff_pick','on_site_only','cover_color','work_id','work_relation','work_manual'];
begin
  if auth.uid() is not null and public.is_agent() and (to_jsonb(new) - k) is distinct from (to_jsonb(old) - k)
     and not public.can_edit_book(old.id) then
    raise exception 'Cette notice est en lecture seule : seuls l''agent qui l''a ajoutée et la direction peuvent la modifier.';
  end if;
  return new;
end $function$;

-- Rattrapage des notices existantes.
update public.books set work_id = public.bligo_work_for(title, author) where work_id is null;

-- ---------- Fonctions du logiciel agents ----------
create or replace function public.bligo_agent_can_touch(p_book_id bigint)
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin() or (public.is_agent() and exists (
    select 1 from public.books b where b.id = p_book_id and (b.commune_id is null or public.agent_sees_commune(b.commune_id))));
$$;

-- Rattacher une notice à l'œuvre d'une autre notice.
create or replace function public.work_link(p_book_id bigint, p_target_book_id bigint, p_relation text default 'edition')
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_work bigint;
begin
  if not public.bligo_agent_can_touch(p_book_id) then raise exception 'Accès refusé'; end if;
  if p_relation not in ('edition', 'traduction', 'adaptation') then raise exception 'Type de lien inconnu'; end if;
  select work_id into v_work from public.books where id = p_target_book_id;
  if v_work is null then return jsonb_build_object('ok', false, 'message', 'Notice introuvable.'); end if;
  update public.books set work_id = v_work, work_relation = p_relation, work_manual = true where id = p_book_id;
  return jsonb_build_object('ok', true, 'work_id', v_work);
end $$;

-- Détacher une notice : elle redevient une œuvre à elle seule.
create or replace function public.work_unlink(p_book_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_b public.books; v_id bigint;
begin
  if not public.bligo_agent_can_touch(p_book_id) then raise exception 'Accès refusé'; end if;
  select * into v_b from public.books where id = p_book_id;
  insert into public.works (title, author, work_key, title_key)
  values (trim(split_part(v_b.title, ' : ', 1)), v_b.author,
          public.bligo_title_key(v_b.title) || '|' || public.bligo_author_key(v_b.author) || '#' || v_b.id,
          public.bligo_title_key(v_b.title))
  on conflict (work_key) do update set title = excluded.title
  returning id into v_id;
  update public.books set work_id = v_id, work_relation = 'edition', work_manual = true where id = p_book_id;
  return jsonb_build_object('ok', true, 'work_id', v_id);
end $$;

create or replace function public.work_set_relation(p_book_id bigint, p_relation text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.bligo_agent_can_touch(p_book_id) then raise exception 'Accès refusé'; end if;
  if p_relation not in ('edition', 'traduction', 'adaptation') then raise exception 'Type de lien inconnu'; end if;
  update public.books set work_relation = p_relation where id = p_book_id;
end $$;

-- Titre affiché de l'œuvre (ex. « Les Misérables »).
create or replace function public.work_rename(p_work_id bigint, p_title text, p_author text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.is_super_admin() or (public.is_agent() and exists (
    select 1 from public.books b where b.work_id = p_work_id and (b.commune_id is null or public.agent_sees_commune(b.commune_id))))) then
    raise exception 'Accès refusé';
  end if;
  if coalesce(trim(p_title), '') = '' then raise exception 'Titre obligatoire'; end if;
  update public.works set title = trim(p_title), author = nullif(trim(p_author), '') where id = p_work_id;
end $$;

-- Suggestions : notices du réseau au titre voisin mais rangées dans une autre
-- œuvre (film, BD, traduction au même titre, autre graphie de l'auteur).
create or replace function public.work_suggestions(p_book_id bigint)
returns table (id bigint, title text, author text, category text, publisher text, published_date text, commune_id bigint, work_id bigint)
language sql stable security definer set search_path = public as $$
  select b2.id, b2.title, b2.author, b2.category, b2.publisher, b2.published_date, b2.commune_id, b2.work_id
  from public.books b
  join public.works w on w.id = b.work_id
  join public.works w2 on w2.title_key = w.title_key and w2.id <> w.id
  join public.books b2 on b2.work_id = w2.id
  where b.id = p_book_id and public.bligo_agent_can_touch(p_book_id)
    and (b2.commune_id is null or public.agent_sees_commune(b2.commune_id))
    and not coalesce(b2.archived, false)
  order by b2.title
  limit 20;
$$;

-- ---------- 3. « N'importe quelle édition » ----------
-- Éditions interchangeables d'une notice : même œuvre, même type de document,
-- relation « édition » des deux côtés (une traduction ou un film ne remplacent
-- pas le livre demandé), dans la même médiathèque ou le même réseau.
create or replace function public.compatible_editions(p_book_id bigint)
returns setof bigint language sql stable security definer set search_path = public as $$
  select b2.id
  from public.books b
  join public.books b2 on b2.work_id = b.work_id and b2.id <> b.id
  left join public.communes c1 on c1.id = b.commune_id
  left join public.communes c2 on c2.id = b2.commune_id
  where b.id = p_book_id and b.work_id is not null
    and b.work_relation = 'edition' and b2.work_relation = 'edition'
    and b2.category is not distinct from b.category
    and b2.equipped and not coalesce(b2.archived, false) and not coalesce(b2.on_site_only, false)
    and (b2.commune_id is not distinct from b.commune_id
         or (c1.community_id is not null and c1.community_id = c2.community_id));
$$;

drop function if exists public.join_hold(bigint);
create or replace function public.join_hold(p_book_id bigint, p_any_edition boolean default false)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare
  v_book public.books;
  v_status text;
  v_position integer;
  v_other bigint;
begin
  if auth.uid() is null then
    raise exception 'Connexion requise';
  end if;
  select * into v_book from public.books where id = p_book_id;
  if v_book.id is null then
    return jsonb_build_object('ok', false, 'message', 'Livre introuvable.');
  end if;
  if coalesce(v_book.on_site_only, false) then
    return jsonb_build_object('ok', false, 'message', 'Ce document se consulte uniquement sur place.');
  end if;
  -- Un exemplaire en rayon déjà promis à une commande ne compte pas comme libre.
  if public.free_copies_count(p_book_id) > 0 then
    return jsonb_build_object('ok', false, 'message', 'Ce livre est disponible : tu peux le réserver directement.');
  end if;
  -- N'importe quelle édition : si une autre édition est libre, on la propose.
  if p_any_edition then
    select e into v_other from public.compatible_editions(p_book_id) e where public.free_copies_count(e) > 0 limit 1;
    if v_other is not null then
      return jsonb_build_object('ok', false, 'other_available', v_other,
        'message', 'Une autre édition est disponible : tu peux la réserver directement.');
    end if;
  end if;
  if exists (select 1 from public.reservations where book_id = p_book_id and user_id = auth.uid() and status in ('preparation', 'pret'))
    or exists (select 1 from public.loans l join public.book_copies c on c.id = l.copy_id
               where c.book_id = p_book_id and l.user_id = auth.uid() and l.returned_at is null) then
    return jsonb_build_object('ok', false, 'message', 'Tu as déjà ce livre en réservation ou en prêt.');
  end if;

  v_status := public.membership_status(auth.uid(), v_book.commune_id);
  if v_status <> 'ok' then
    return jsonb_build_object('ok', false, 'message', public.membership_error_message(v_status));
  end if;

  -- Déjà à son maximum (22/10/2026) : pas de file d'attente, la liste d'envie.
  if public.loan_limit_error(auth.uid(), p_book_id) is not null then
    return jsonb_build_object('ok', false, 'limit_reached', true,
      'message', 'Tu as atteint le nombre maximum de livres pour ta médiathèque. Ajoute-le à ta liste d''envie : tu seras prévenu(e) dès son retour.');
  end if;

  insert into public.holds (book_id, user_id, any_edition) values (p_book_id, auth.uid(), coalesce(p_any_edition, false))
  on conflict do nothing;
  update public.holds set any_edition = coalesce(p_any_edition, false)
  where book_id = p_book_id and user_id = auth.uid() and status = 'waiting';

  select count(*) into v_position from public.holds
  where book_id = p_book_id and status = 'waiting'
    and created_at <= (select created_at from public.holds where book_id = p_book_id and user_id = auth.uid() and status = 'waiting');

  return jsonb_build_object('ok', true, 'position', v_position,
    'message', 'Tu es n° ' || v_position || ' dans la file d''attente. Tu seras prévenu(e) dès que le livre sera mis de côté pour toi.');
end;
$function$;

-- Au retour d'un exemplaire : la file de ce livre, plus les personnes qui
-- attendent une autre édition interchangeable et ont coché « n'importe quelle
-- édition », dans l'ordre d'arrivée.
create or replace function public.promote_next_hold(p_copy_id bigint)
 returns boolean
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare
  v_copy public.book_copies;
  v_hold public.holds;
  v_reservation_id bigint;
  v_title text;
  v_email text;
  v_name text;
  v_over_limit boolean;
  v_delai text;
begin
  select * into v_copy from public.book_copies where id = p_copy_id;
  if v_copy.id is null then
    return false;
  end if;
  select title into v_title from public.books where id = v_copy.book_id;
  v_delai := public.pickup_delay_label(v_copy.current_commune_id);

  for v_hold in
    select * from public.holds h
    where h.status = 'waiting'
      and (h.book_id = v_copy.book_id
           or (h.any_edition and h.book_id in (select public.compatible_editions(v_copy.book_id))))
      -- Pas deux fois le même document pour la même personne.
      and not exists (select 1 from public.reservations r where r.user_id = h.user_id and r.book_id = v_copy.book_id and r.status in ('preparation', 'pret'))
    order by h.created_at
  loop
    begin
      -- Déjà à son maximum (il a emprunté d'autres livres en attendant) : le
      -- livre lui est quand même mis de côté, avec un message pour qu'il en
      -- rapporte un en venant (22/10/2026).
      v_over_limit := public.loan_limit_error(v_hold.user_id, v_copy.book_id) is not null;
      perform set_config('bligo.hold_promotion', 'on', true);
      insert into public.reservations (user_id, book_id, status, pickup_commune_id)
      values (v_hold.user_id, v_copy.book_id, 'preparation', v_copy.current_commune_id)
      returning id into v_reservation_id;
      perform set_config('bligo.hold_promotion', 'off', true);

      update public.book_copies set status = 'reserved' where id = v_copy.id;
      update public.reservations set status = 'pret' where id = v_reservation_id;
      if v_over_limit then
        insert into public.notifications (user_id, message)
        values (v_hold.user_id, 'Bonne nouvelle : « ' || coalesce(v_title, '') || ' » est arrivé ! Il t''attend ' || v_delai || ' à la Médiathèque Municipale. Tu as atteint ton maximum d''emprunts : pense à rapporter un livre en venant le chercher.');
      end if;
      update public.holds set status = 'promoted', reservation_id = v_reservation_id, promoted_at = now() where id = v_hold.id;

      select u.email, p.full_name into v_email, v_name
      from auth.users u left join public.profiles p on p.id = u.id where u.id = v_hold.user_id;
      if v_email is not null and to_regclass('public.email_outbox') is not null then
        insert into public.email_outbox (to_email, to_name, subject, body_text)
        values (v_email, v_name, 'Ton livre est arrivé : « ' || coalesce(v_title, '') || ' »',
          case when v_over_limit then
            'Bonjour' || coalesce(' ' || v_name, '') || E',\n\nBonne nouvelle : « ' || coalesce(v_title, '') ||
            E' » est arrivé ! Il t''attend ' || v_delai || E' à la Médiathèque Municipale.\n' ||
            E'Tu as atteint ton maximum d''emprunts : pense à rapporter un livre en venant le chercher.\n\nÀ bientôt,\nTa Médiathèque Municipale'
          else
            'Bonjour' || coalesce(' ' || v_name, '') || E',\n\nLe livre « ' || coalesce(v_title, '') ||
            E' » que tu attendais est revenu : il est mis de côté pour toi à la Médiathèque Municipale.\n' ||
            E'Tu as ' || v_delai || E' pour venir le chercher, passé ce délai il sera proposé à la personne suivante.\n\nÀ bientôt,\nTa Médiathèque Municipale'
          end);
      end if;
      return true;
    exception when others then
      update public.holds set status = 'skipped' where id = v_hold.id;
      insert into public.notifications (user_id, message)
      values (v_hold.user_id, '« ' || coalesce(v_title, '') || ' » que tu attendais est revenu, mais il n''a pas pu être mis de côté pour toi (' || sqlerrm || '). Il passe à la personne suivante.');
    end;
  end loop;
  return false;
end;
$function$;

drop function if exists public.my_holds();
create or replace function public.my_holds()
 returns table(hold_id bigint, book_id bigint, title text, author text, cover_url text, cover_initial text, queue_position bigint, created_at timestamp with time zone, any_edition boolean)
 language sql
 stable security definer
 set search_path to 'public'
as $function$
  select h.id, b.id, b.title, b.author, b.cover_url, b.cover_initial,
    (select count(*) from public.holds h2 where h2.book_id = h.book_id and h2.status = 'waiting' and h2.created_at <= h.created_at),
    h.created_at, h.any_edition
  from public.holds h
  join public.books b on b.id = h.book_id
  where h.user_id = auth.uid() and h.status = 'waiting'
  order by h.created_at;
$function$;

grant execute on function public.join_hold(bigint, boolean) to authenticated;
grant execute on function public.my_holds() to authenticated;
grant execute on function public.work_link(bigint, bigint, text), public.work_unlink(bigint), public.work_set_relation(bigint, text),
  public.work_rename(bigint, text, text), public.work_suggestions(bigint), public.compatible_editions(bigint) to authenticated;
grant execute on function public.compatible_editions(bigint) to anon;
