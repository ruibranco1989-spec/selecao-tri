-- Encontros e convocatórias (trampolim TRI).
-- Ao convocar um ginasta, fica guardada uma ficha com o retrato da folha técnica nesse momento:
-- os elementos em aprendizagem (marca B ou C) da última avaliação. A ficha não muda depois de criada,
-- para o que for impresso bater com o que foi avaliado.
-- Pode correr-se mais de uma vez, numa base nova ou numa que já tenha a versão anterior.

-- Encontros (provas, estágios, treinos de convocação).
create table if not exists encontros (
  id          bigint generated always as identity primary key,
  nome        text not null check (btrim(nome) <> ''),
  data        date not null,
  local       text,
  criado_por  uuid references auth.users(id) on delete set null,
  criado_em   timestamptz not null default now()
);

-- Um ginasta convocado para um encontro (uma vez por encontro).
create table if not exists convocatorias (
  id           bigint generated always as identity primary key,
  encontro_id  bigint  not null references encontros(id) on delete cascade,
  ginasta_id   integer not null references ginastas(id) on delete cascade,
  criado_em    timestamptz not null default now(),
  unique (encontro_id, ginasta_id)
);
create index if not exists convocatorias_ginasta on convocatorias (ginasta_id);

-- A ficha de cada convocatória: snapshot em jsonb, criado uma só vez.
create table if not exists fichas_encontro (
  convocatoria_id bigint primary key references convocatorias(id) on delete cascade,
  gerada_em       timestamptz not null default now(),
  snapshot        jsonb not null
);

alter table encontros       enable row level security;
alter table convocatorias   enable row level security;
alter table fichas_encontro enable row level security;

-- Leitura: os encontros são para todos os utilizadores autenticados.
drop policy if exists "encontros: ler" on encontros;
create policy "encontros: ler" on encontros for select to authenticated
  using (true);

-- Convocatórias: o selecionador vê todas; um clube vê as dos seus ginastas.
drop policy if exists "convocatorias: ver" on convocatorias;
create policy "convocatorias: ver" on convocatorias for select to authenticated
  using (exists (
    select 1 from perfis p
    join ginastas g on g.id = convocatorias.ginasta_id
    where p.user_id = auth.uid() and (p.papel = 'admin' or p.clube = g.clube)
  ));

-- Fichas: seguem a visibilidade da convocatória a que pertencem.
drop policy if exists "fichas encontro: ver" on fichas_encontro;
create policy "fichas encontro: ver" on fichas_encontro for select to authenticated
  using (exists (select 1 from convocatorias c where c.id = fichas_encontro.convocatoria_id));

-- Sem escrita direta: tudo passa pelas funções abaixo.
revoke insert, update, delete on encontros, convocatorias, fichas_encontro from authenticated, anon;
revoke all on encontros, convocatorias, fichas_encontro from anon;

-- Retrato da folha de um ginasta no momento da convocatória (uso interno das funções).
create or replace function montar_snapshot_ficha(p_ginasta_id integer, p_encontro_id bigint)
returns jsonb
language sql
stable
set search_path = public
as $$
  with ultima as (
    select a.id, a.data
    from avaliacoes_tecnicas a
    where a.ginasta_id = p_ginasta_id
    order by a.data desc, a.criado_em desc
    limit 1
  )
  select jsonb_build_object(
    'ginasta', (
      select jsonb_build_object(
        'nome', g.nome,
        'clube', g.clube,
        'escalao', (select i.escalao from inscricoes i
                    where i.ginasta_id = g.id and i.modalidade = 'TRI' limit 1))
      from ginastas g where g.id = p_ginasta_id
    ),
    'encontro', (
      select jsonb_build_object('nome', e.nome, 'data', e.data, 'local', e.local)
      from encontros e where e.id = p_encontro_id
    ),
    'avaliacao', (select jsonb_build_object('data', u.data) from ultima u),
    'elementos', coalesce((
      select jsonb_agg(jsonb_build_object(
               'nivel', el.nivel, 'direcao', el.direcao, 'codigo', el.codigo,
               'ordem', el.ordem, 'marca', m.marca)
             order by el.nivel, el.direcao, el.ordem)
      from marcas_tecnicas m
      join elementos_tecnicos el on el.id = m.elemento_id
      where m.avaliacao_id = (select u.id from ultima u)
        and m.marca in ('B', 'C')
    ), '[]'::jsonb)
  )
$$;

revoke execute on function montar_snapshot_ficha(integer, bigint) from public, anon, authenticated;

-- Cria um encontro. Só o selecionador.
create or replace function criar_encontro(p_nome text, p_data date, p_local text)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  novo_id bigint;
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode criar encontros.';
  end if;
  if btrim(coalesce(p_nome, '')) = '' then
    raise exception 'O encontro precisa de um nome.';
  end if;

  insert into encontros (nome, data, local, criado_por)
  values (btrim(p_nome), p_data, nullif(btrim(p_local), ''), auth.uid())
  returning id into novo_id;

  return novo_id;
end;
$$;

revoke execute on function criar_encontro(text, date, text) from public, anon;
grant execute on function criar_encontro(text, date, text) to authenticated;

-- Convoca ginastas de trampolim para um encontro e cria a ficha de cada um. Um ginasta já convocado
-- mantém a ficha que tinha. Devolve quantas convocatórias novas foram criadas. Só o selecionador.
create or replace function convocar_ginastas(p_encontro_id bigint, p_ginasta_ids integer[])
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  g_id integer;
  nova bigint;
  criadas integer := 0;
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode convocar ginastas.';
  end if;
  if not exists (select 1 from encontros where id = p_encontro_id) then
    raise exception 'Encontro não encontrado.';
  end if;

  foreach g_id in array coalesce(p_ginasta_ids, '{}'::integer[]) loop
    if not exists (select 1 from inscricoes where ginasta_id = g_id and modalidade = 'TRI') then
      raise exception 'O ginasta % não está inscrito em trampolim.', g_id;
    end if;

    insert into convocatorias (encontro_id, ginasta_id)
    values (p_encontro_id, g_id)
    on conflict (encontro_id, ginasta_id) do nothing
    returning id into nova;

    if nova is not null then
      insert into fichas_encontro (convocatoria_id, snapshot)
      values (nova, montar_snapshot_ficha(g_id, p_encontro_id));
      criadas := criadas + 1;
    end if;
  end loop;

  return criadas;
end;
$$;

revoke execute on function convocar_ginastas(bigint, integer[]) from public, anon;
grant execute on function convocar_ginastas(bigint, integer[]) to authenticated;

-- Retira uma convocatória (e a sua ficha). Só o selecionador.
create or replace function retirar_convocatoria(p_id bigint)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode retirar convocatórias.';
  end if;

  delete from convocatorias where id = p_id;
  if not found then
    raise exception 'Convocatória não encontrada.';
  end if;
end;
$$;

revoke execute on function retirar_convocatoria(bigint) from public, anon;
grant execute on function retirar_convocatoria(bigint) to authenticated;
