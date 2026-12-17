-- Trainer white label: aprovação de membros por clube (tenant)
-- Qualquer pessoa pode fazer login, mas entra como "pendente".
-- O admin do clube aprova ou recusa pelo painel do próprio app.
-- Pode rodar de novo sem quebrar nada.

create schema if not exists trainer;

-- 1. Clubes (tenants)
create table if not exists trainer.clubes (
  id        text primary key check (id ~ '^[a-z0-9-]{2,40}$'),
  nome      text not null,
  criado_em timestamptz not null default now()
);
insert into trainer.clubes (id, nome) values ('clube-da-luta', 'Clube da Luta')
on conflict (id) do nothing;

-- 2. Membros de cada clube, com status e papel
create table if not exists trainer.membros (
  clube_id     text not null references trainer.clubes(id) on delete cascade,
  user_id      uuid not null references auth.users(id) on delete cascade,
  status       text not null default 'pendente' check (status in ('pendente','aprovado','recusado')),
  papel        text not null default 'jogador'  check (papel in ('admin','jogador')),
  apelido      text,
  avatar_url   text,
  email        text,
  provedor     text,
  pedido_em    timestamptz not null default now(),
  decidido_em  timestamptz,
  decidido_por uuid references auth.users(id) on delete set null,
  primary key (clube_id, user_id)
);
create index if not exists membros_clube_status on trainer.membros (clube_id, status);

alter table trainer.clubes  enable row level security;
alter table trainer.membros enable row level security;

-- 3. Quem é admin / quem está aprovado (usado nas regras e nas funções)
create or replace function trainer.e_admin(p_clube text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from trainer.membros
                 where clube_id = p_clube and user_id = auth.uid()
                   and status = 'aprovado' and papel = 'admin');
$$;

create or replace function trainer.e_aprovado(p_clube text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from trainer.membros
                 where clube_id = p_clube and user_id = auth.uid() and status = 'aprovado');
$$;

drop policy if exists "clubes: ver" on trainer.clubes;
create policy "clubes: ver" on trainer.clubes for select to authenticated using (true);

drop policy if exists "membros: ver o proprio ou ser admin do clube" on trainer.membros;
create policy "membros: ver o proprio ou ser admin do clube" on trainer.membros
  for select to authenticated
  using (user_id = (select auth.uid()) or trainer.e_admin(clube_id));
-- Sem regra de insert/update/delete: tudo passa pelas funções abaixo.

grant usage on schema trainer to authenticated;
grant select on trainer.clubes, trainer.membros to authenticated;
revoke all on trainer.clubes, trainer.membros from anon;
revoke execute on function trainer.e_admin(text), trainer.e_aprovado(text) from public, anon;
grant execute on function trainer.e_admin(text), trainer.e_aprovado(text) to authenticated;

-- 4. Entrar no clube: cria o pedido como "pendente" (ou só atualiza nome e foto)
create or replace function public.tw_entrar(p_clube text)
returns json
language plpgsql security definer set search_path = ''
as $$
declare
  u    auth.users%rowtype;
  nome text;
  m    trainer.membros;
  c    trainer.clubes;
begin
  select * into u from auth.users where id = auth.uid();
  if not found then raise exception 'faça login primeiro'; end if;
  select * into c from trainer.clubes where id = p_clube;
  if not found then raise exception 'clube não encontrado'; end if;

  nome := coalesce(
    u.raw_user_meta_data #>> '{custom_claims,global_name}',
    u.raw_user_meta_data ->> 'full_name',
    u.raw_user_meta_data ->> 'name',
    split_part(u.email, '@', 1),
    'Lutador');

  insert into trainer.membros (clube_id, user_id, apelido, avatar_url, email, provedor)
  values (p_clube, u.id, left(nome, 40), u.raw_user_meta_data ->> 'avatar_url', u.email,
          u.raw_app_meta_data ->> 'provider')
  on conflict (clube_id, user_id) do update
    set apelido = excluded.apelido, avatar_url = excluded.avatar_url,
        email = excluded.email, provedor = excluded.provedor
  returning * into m;

  return json_build_object('clube', c.id, 'clube_nome', c.nome, 'status', m.status, 'papel', m.papel);
end $$;

-- 5. Painel do admin: lista os membros do clube
create or replace function public.tw_membros(p_clube text)
returns table (user_id uuid, apelido text, avatar_url text, email text, provedor text,
               status text, papel text, pedido_em timestamptz, decidido_em timestamptz, eu boolean)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not trainer.e_admin(p_clube) then raise exception 'só o admin do clube pode ver os membros'; end if;
  return query
    select m.user_id, m.apelido, m.avatar_url, m.email, m.provedor, m.status, m.papel,
           m.pedido_em, m.decidido_em, m.user_id = auth.uid()
    from trainer.membros m
    where m.clube_id = p_clube
    order by case m.status when 'pendente' then 0 when 'aprovado' then 1 else 2 end, m.pedido_em;
end $$;

-- 6. Painel do admin: aprovar, recusar ou mudar o papel de alguém
create or replace function public.tw_decidir(p_clube text, p_user uuid, p_status text, p_papel text default null)
returns trainer.membros
language plpgsql security definer set search_path = ''
as $$
declare m trainer.membros;
begin
  if not trainer.e_admin(p_clube) then raise exception 'só o admin do clube pode aprovar'; end if;
  if p_user = auth.uid() then raise exception 'você não pode mudar o seu próprio acesso'; end if;
  if p_status not in ('pendente','aprovado','recusado') then raise exception 'status inválido'; end if;
  if p_papel is not null and p_papel not in ('admin','jogador') then raise exception 'papel inválido'; end if;

  update trainer.membros
     set status = p_status,
         papel = case when p_status = 'aprovado' then coalesce(p_papel, papel) else 'jogador' end,
         decidido_em = now(), decidido_por = auth.uid()
   where clube_id = p_clube and user_id = p_user
  returning * into m;
  if not found then raise exception 'membro não encontrado'; end if;
  return m;
end $$;

revoke execute on function public.tw_entrar(text), public.tw_membros(text),
  public.tw_decidir(text, uuid, text, text) from public, anon;
grant execute on function public.tw_entrar(text), public.tw_membros(text),
  public.tw_decidir(text, uuid, text, text) to authenticated;

-- 7. O torneio do Clube da Luta passa a exigir membro aprovado
create or replace function public.cdl_salvar_resultado(p_respostas int[], p_tempo_ms int)
returns clube_luta.resultados_torneio
language plpgsql security definer set search_path = ''
as $$
declare
  k_fold int[] := array[0,10,0,5,0,0,10,10,5,0,10,0,0,0,10,0,5,10,10,10,0,10,10,5,10,0,10,10,0,10];
  k_agr  int[] := array[10,0,10,10,10,10,0,0,10,10,0,10,10,10,0,10,10,5,0,0,10,0,0,10,5,10,0,0,10,5];
  total int := 0;
  r clube_luta.resultados_torneio;
begin
  if auth.uid() is null then raise exception 'faça login primeiro'; end if;
  if not trainer.e_aprovado('clube-da-luta') then raise exception 'seu acesso ainda não foi aprovado'; end if;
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

create or replace function public.cdl_meu_resultado(p_torneio text default 'early-game-2bb')
returns clube_luta.resultados_torneio
language sql stable security definer set search_path = ''
as $$
  select * from clube_luta.resultados_torneio
  where jogador_id = auth.uid() and torneio = p_torneio
    and trainer.e_aprovado('clube-da-luta');
$$;

create or replace function public.cdl_ranking(p_torneio text default 'early-game-2bb', p_limite int default 20)
returns table (posicao bigint, apelido text, avatar_url text, pontos int, tempo_ms int, eu boolean)
language sql stable security definer set search_path = ''
as $$
  select row_number() over (order by r.pontos desc, r.tempo_ms, r.criado_em),
         p.apelido, p.avatar_url, r.pontos, r.tempo_ms, r.jogador_id = auth.uid()
  from clube_luta.resultados_torneio r
  join clube_luta.perfis p on p.id = r.jogador_id
  join trainer.membros m on m.clube_id = 'clube-da-luta' and m.user_id = r.jogador_id and m.status = 'aprovado'
  where r.torneio = p_torneio and trainer.e_aprovado('clube-da-luta')
  order by r.pontos desc, r.tempo_ms, r.criado_em
  limit least(greatest(p_limite, 1), 100);
$$;
