-- BliGO - assistant IA des agents (07/12/2026)
--
-- Chaque question posée à l'assistant est payée à l'usage sur le compte
-- Anthropic de BliGO. Pour que la facture ne s'envole pas (grands réseaux,
-- beaucoup d'agents, curiosité des premiers jours), trois plafonds :
--   1. par agent et par jour (fixé dans l'Edge Function assistant-agent) ;
--   2. par médiathèque et par mois : communes.ia_assistant_limite_mois ;
--   3. pour tout BliGO et par mois (coupe-circuit, dans l'Edge Function).
-- Le super-admin n'est pas limité. Les compteurs repartent le 1er du mois.

alter table public.communes add column if not exists ia_assistant_limite_mois integer not null default 300;

create table if not exists public.ia_assistant_usage (
  id bigint generated always as identity primary key,
  commune_id bigint references public.communes(id) on delete cascade,
  user_id uuid references auth.users(id) on delete set null,
  model text not null,
  input_tokens integer,
  cache_read_tokens integer,
  cache_write_tokens integer,
  output_tokens integer,
  created_at timestamptz not null default now()
);

create index if not exists ia_assistant_usage_commune_mois on public.ia_assistant_usage (commune_id, created_at);
create index if not exists ia_assistant_usage_user_jour on public.ia_assistant_usage (user_id, created_at);
create index if not exists ia_assistant_usage_mois on public.ia_assistant_usage (created_at);

-- Écrite seulement par l'Edge Function (clé de service) ; lecture réservée au
-- super-admin pour suivre la consommation. Les questions elles-mêmes ne sont
-- PAS enregistrées (un agent peut y glisser le nom d'un usager).
alter table public.ia_assistant_usage enable row level security;

drop policy if exists "Le super-admin voit la consommation de l'assistant" on public.ia_assistant_usage;
create policy "Le super-admin voit la consommation de l'assistant"
  on public.ia_assistant_usage for select
  using (public.is_super_admin());

-- Pour donner plus à une médiathèque (contrat réseau par exemple) :
--   update public.communes set ia_assistant_limite_mois = 600 where name = 'Val-Fleuri';
-- Pour couper l'assistant d'une médiathèque :
--   update public.communes set ia_assistant_limite_mois = 0 where name = 'Val-Fleuri';
-- Suivi du mois en cours :
--   select c.name, count(*) as questions, sum(u.output_tokens) as sortie
--   from public.ia_assistant_usage u join public.communes c on c.id = u.commune_id
--   where u.created_at >= date_trunc('month', now()) group by c.name order by 2 desc;
