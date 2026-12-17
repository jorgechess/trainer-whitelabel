-- Clube da Luta: perfil do jogador e resultado do torneio, ligados ao login (Supabase Auth).
-- Projeto: trainer-prototipos (ref mlhsilzeklwfvvcjedve). Pode rodar de novo sem quebrar.
--
-- O site fala com o banco só pelas funções public.cdl_* (RPC). Assim o schema clube_luta
-- não precisa ser exposto na Data API. As tabelas têm RLS mesmo assim: cada jogador só
-- enxerga o próprio perfil e os próprios resultados.

create schema if not exists clube_luta;

-- 1. Perfil do jogador (um por conta do Supabase Auth)
create table if not exists clube_luta.perfis (
  id            uuid primary key references auth.users(id) on delete cascade,
  apelido       text not null default 'Lutador',
  avatar_url    text,
  provedor      text,                       -- google ou discord
  criado_em     timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);

alter table clube_luta.perfis enable row level security;

drop policy if exists "perfil: ver o proprio" on clube_luta.perfis;
create policy "perfil: ver o proprio" on clube_luta.perfis
  for select to authenticated using ((select auth.uid()) = id);

drop policy if exists "perfil: editar o proprio" on clube_luta.perfis;
create policy "perfil: editar o proprio" on clube_luta.perfis
  for update to authenticated
  using ((select auth.uid()) = id) with check ((select auth.uid()) = id);

-- 2. Resultado do torneio (uma tentativa por jogador em cada torneio)
create table if not exists clube_luta.resultados_torneio (
  id          bigint generated always as identity primary key,
  jogador_id  uuid not null references clube_luta.perfis(id) on delete cascade,
  torneio     text not null default 'early-game-2bb',
  pontos      int  not null check (pontos between 0 and 300),
  tempo_ms    int  not null check (tempo_ms >= 0),
  respostas   int[] not null,               -- 30 ações: 0 = fold, 1 = all-in / pagar
  criado_em   timestamptz not null default now(),
  unique (jogador_id, torneio)
);

create index if not exists resultados_torneio_ranking
  on clube_luta.resultados_torneio (torneio, pontos desc, tempo_ms);

alter table clube_luta.resultados_torneio enable row level security;

drop policy if exists "resultado: ver o proprio" on clube_luta.resultados_torneio;
create policy "resultado: ver o proprio" on clube_luta.resultados_torneio
  for select to authenticated using ((select auth.uid()) = jogador_id);
-- Sem policy de insert: o resultado só entra pela função cdl_salvar_resultado,
-- que calcula os pontos no servidor.

grant usage on schema clube_luta to authenticated;
grant select, update (apelido) on clube_luta.perfis to authenticated;
grant select on clube_luta.resultados_torneio to authenticated;
revoke all on clube_luta.perfis, clube_luta.resultados_torneio from anon;

-- 3. Entrar: cria ou atualiza o perfil a partir do login (Google ou Discord)
create or replace function public.cdl_entrar()
returns clube_luta.perfis
language plpgsql security definer set search_path = ''
as $$
declare
  u   auth.users%rowtype;
  nome text;
  p   clube_luta.perfis;
begin
  select * into u from auth.users where id = auth.uid();
  if not found then raise exception 'faça login primeiro'; end if;

  nome := coalesce(
    u.raw_user_meta_data #>> '{custom_claims,global_name}',  -- nome de exibição no Discord
    u.raw_user_meta_data ->> 'full_name',
    u.raw_user_meta_data ->> 'name',
    split_part(u.email, '@', 1),
    'Lutador');

  insert into clube_luta.perfis (id, apelido, avatar_url, provedor)
  values (u.id, left(nome, 40), u.raw_user_meta_data ->> 'avatar_url', u.raw_app_meta_data ->> 'provider')
  on conflict (id) do update
    set avatar_url = excluded.avatar_url,
        provedor = excluded.provedor,
        atualizado_em = now()
  returning * into p;
  return p;
end $$;

-- 4. Salvar o resultado: os pontos são calculados aqui, com o gabarito da aula
create or replace function public.cdl_salvar_resultado(p_respostas int[], p_tempo_ms int)
returns clube_luta.resultados_torneio
language plpgsql security definer set search_path = ''
as $$
declare
  -- pontos de cada mão das 30, para fold (0) e para a ação agressiva (1)
  k_fold int[] := array[0,10,0,5,0,0,10,10,5,0,10,0,0,0,10,0,5,10,10,10,0,10,10,5,10,0,10,10,0,10];
  k_agr  int[] := array[10,0,10,10,10,10,0,0,10,10,0,10,10,10,0,10,10,5,0,0,10,0,0,10,5,10,0,0,10,5];
  total int := 0;
  r clube_luta.resultados_torneio;
begin
  if auth.uid() is null then raise exception 'faça login primeiro'; end if;
  if coalesce(array_length(p_respostas, 1), 0) <> 30 then raise exception 'são 30 respostas'; end if;
  if p_tempo_ms is null or p_tempo_ms < 0 then raise exception 'tempo inválido'; end if;
  for i in 1..30 loop
    if p_respostas[i] = 1 then total := total + k_agr[i];
    elsif p_respostas[i] = 0 then total := total + k_fold[i];
    else raise exception 'resposta % inválida', i; end if;
  end loop;

  perform public.cdl_entrar();
  insert into clube_luta.resultados_torneio (jogador_id, pontos, tempo_ms, respostas)
  values (auth.uid(), total, p_tempo_ms, p_respostas)
  returning * into r;
  return r;
exception when unique_violation then
  raise exception 'você já jogou este torneio' using errcode = 'P0001';
end $$;

-- 5. Meu resultado (null se ainda não jogou)
create or replace function public.cdl_meu_resultado(p_torneio text default 'early-game-2bb')
returns clube_luta.resultados_torneio
language sql stable security definer set search_path = ''
as $$
  select * from clube_luta.resultados_torneio
  where jogador_id = auth.uid() and torneio = p_torneio;
$$;

-- 6. Ranking: só apelido, avatar, pontos e tempo (nada de e-mail)
create or replace function public.cdl_ranking(p_torneio text default 'early-game-2bb', p_limite int default 20)
returns table (posicao bigint, apelido text, avatar_url text, pontos int, tempo_ms int, eu boolean)
language sql stable security definer set search_path = ''
as $$
  select row_number() over (order by r.pontos desc, r.tempo_ms, r.criado_em),
         p.apelido, p.avatar_url, r.pontos, r.tempo_ms, r.jogador_id = auth.uid()
  from clube_luta.resultados_torneio r
  join clube_luta.perfis p on p.id = r.jogador_id
  where r.torneio = p_torneio
  order by r.pontos desc, r.tempo_ms, r.criado_em
  limit least(greatest(p_limite, 1), 100);
$$;

revoke execute on function public.cdl_entrar(), public.cdl_salvar_resultado(int[], int),
  public.cdl_meu_resultado(text), public.cdl_ranking(text, int) from public, anon;
grant execute on function public.cdl_entrar(), public.cdl_salvar_resultado(int[], int),
  public.cdl_meu_resultado(text), public.cdl_ranking(text, int) to authenticated;
