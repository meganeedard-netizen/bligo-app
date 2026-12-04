-- BliGO - Couvertures de démo en adresse complète (04/12/2026)
-- Les visuels de démo (img/covers/…) étaient en adresse relative : il fallait
-- les embarquer dans les applis mobiles (5,9 Mo, appli Android passée de 7 à
-- 15,6 Mo). En adresse complète, l'appli les charge depuis bligo.app comme
-- toutes les autres couvertures, et ils ne sont plus embarqués.
update public.books set cover_url = 'https://bligo.app/' || cover_url where cover_url like 'img/covers/%';
update public.cover_bank set image_url = 'https://bligo.app/' || image_url where image_url like 'img/covers/%';
