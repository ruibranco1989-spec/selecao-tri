-- Progressões e séries (trampolim TRI), fase 2.
-- Progressões: texto livre, por ginasta e por elemento, em ordem. Não há mínimo nem máximo.
--   Escritas pelo treinador do clube do ginasta. As escritas pelo selecionador ficam marcadas como extra.
-- Séries: até 10 posições por série, duas séries por convocatória, escolhidas de todo o catálogo.
--   Preenchidas pelo treinador do clube (ou pelo selecionador). Saem com a convocatória.
-- Pode correr-se mais de uma vez, numa base nova ou numa que já tenha a migração anterior.

-- Progressões de um ginasta num elemento. A ordem é a sequência em que foram escritas.
create table if not exists progressoes (
  id           bigint generated always as identity primary key,
  ginasta_id   integer not null references ginastas(id) on delete cascade,
  elemento_id  integer not null references elementos_tecnicos(id),
  ordem        integer not null check (ordem > 0),
  texto        text not null check (btrim(texto) <> ''),
  extra        boolean not null default false,
  criado_por   uuid references auth.users(id) on delete set null,
  criado_em    timestamptz not null default now(),
  unique (ginasta_id, elemento_id, ordem)
);

-- Séries de uma convocatória: a posição 1 a 10 de cada série (1 ou 2).
create table if not exists series (
  convocatoria_id bigint   not null references convocatorias(id) on delete cascade,
  numero          smallint not null check (numero in (1, 2)),
  posicao         smallint not null check (posicao between 1 and 10),
  elemento_id     integer  not null references elementos_tecnicos(id),
  primary key (convocatoria_id, numero, posicao)
);

alter table progressoes enable row level security;
alter table series      enable row level security;

-- Progressões: o selecionador vê todas; um clube vê as dos seus ginastas.
drop policy if exists "progressoes: ver" on progressoes;
create policy "progressoes: ver" on progressoes for select to authenticated
  using (exists (
    select 1 from perfis p
    join ginastas g on g.id = progressoes.ginasta_id
    where p.user_id = auth.uid() and (p.papel = 'admin' or p.clube = g.clube)
  ));

-- Séries: seguem a visibilidade da convocatória a que pertencem.
drop policy if exists "series: ver" on series;
create policy "series: ver" on series for select to authenticated
  using (exists (select 1 from convocatorias c where c.id = series.convocatoria_id));

-- Sem escrita direta: tudo passa pelas funções abaixo.
revoke insert, update, delete on progressoes, series from authenticated, anon;
revoke all on progressoes, series from anon;

-- Acrescenta uma progressão no fim da lista desse ginasta e desse elemento.
create or replace function adicionar_progressao(p_ginasta_id integer, p_elemento_id integer, p_texto text)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  g_clube text;
  eh_admin boolean;
  eh_clube boolean;
  nova_ordem integer;
  novo_id bigint;
begin
  select g.clube into g_clube from ginastas g where g.id = p_ginasta_id;
  if not found then
    raise exception 'Ginasta não encontrado.';
  end if;

  eh_admin := exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin');
  eh_clube := exists (select 1 from perfis where user_id = auth.uid() and papel = 'clube' and clube = g_clube);
  if not (eh_admin or eh_clube) then
    raise exception 'Sem permissão para registar progressões deste ginasta.';
  end if;
  if btrim(coalesce(p_texto, '')) = '' then
    raise exception 'A progressão precisa de texto.';
  end if;
  if not exists (select 1 from elementos_tecnicos where id = p_elemento_id) then
    raise exception 'Elemento não encontrado.';
  end if;

  select coalesce(max(ordem), 0) + 1 into nova_ordem
  from progressoes where ginasta_id = p_ginasta_id and elemento_id = p_elemento_id;

  insert into progressoes (ginasta_id, elemento_id, ordem, texto, extra, criado_por)
  values (p_ginasta_id, p_elemento_id, nova_ordem, btrim(p_texto), eh_admin, auth.uid())
  returning id into novo_id;

  return novo_id;
end;
$$;

revoke execute on function adicionar_progressao(integer, integer, text) from public, anon;
grant execute on function adicionar_progressao(integer, integer, text) to authenticated;

-- Corrige o texto de uma progressão. Só o selecionador ou o clube do ginasta.
create or replace function editar_progressao(p_id bigint, p_texto text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  g_clube text;
  eh_admin boolean;
  eh_clube boolean;
begin
  select g.clube into g_clube
  from progressoes pr join ginastas g on g.id = pr.ginasta_id
  where pr.id = p_id;
  if not found then
    raise exception 'Progressão não encontrada.';
  end if;

  eh_admin := exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin');
  eh_clube := exists (select 1 from perfis where user_id = auth.uid() and papel = 'clube' and clube = g_clube);
  if not (eh_admin or eh_clube) then
    raise exception 'Sem permissão para alterar esta progressão.';
  end if;
  if btrim(coalesce(p_texto, '')) = '' then
    raise exception 'A progressão precisa de texto.';
  end if;

  update progressoes set texto = btrim(p_texto) where id = p_id;
end;
$$;

revoke execute on function editar_progressao(bigint, text) from public, anon;
grant execute on function editar_progressao(bigint, text) to authenticated;

-- Apaga uma progressão. Só o selecionador ou o clube do ginasta.
create or replace function apagar_progressao(p_id bigint)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  g_clube text;
  eh_admin boolean;
  eh_clube boolean;
begin
  select g.clube into g_clube
  from progressoes pr join ginastas g on g.id = pr.ginasta_id
  where pr.id = p_id;
  if not found then
    raise exception 'Progressão não encontrada.';
  end if;

  eh_admin := exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin');
  eh_clube := exists (select 1 from perfis where user_id = auth.uid() and papel = 'clube' and clube = g_clube);
  if not (eh_admin or eh_clube) then
    raise exception 'Sem permissão para apagar esta progressão.';
  end if;

  delete from progressoes where id = p_id;
end;
$$;

revoke execute on function apagar_progressao(bigint) from public, anon;
grant execute on function apagar_progressao(bigint) to authenticated;

-- Guarda a série inteira de uma convocatória (a 1 ou a 2). p_elementos tem uma posição por índice,
-- de 1 a 10; uma posição nula fica vazia. Substitui o que lá estava. Só o selecionador ou o clube do ginasta.
create or replace function guardar_serie(p_convocatoria_id bigint, p_numero smallint, p_elementos integer[])
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  g_clube text;
  eh_admin boolean;
  eh_clube boolean;
  total integer;
  i integer;
begin
  if p_numero is null or p_numero not in (1, 2) then
    raise exception 'A série tem de ser a 1 ou a 2.';
  end if;

  select g.clube into g_clube
  from convocatorias c join ginastas g on g.id = c.ginasta_id
  where c.id = p_convocatoria_id;
  if not found then
    raise exception 'Convocatória não encontrada.';
  end if;

  eh_admin := exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin');
  eh_clube := exists (select 1 from perfis where user_id = auth.uid() and papel = 'clube' and clube = g_clube);
  if not (eh_admin or eh_clube) then
    raise exception 'Sem permissão para preencher a série deste ginasta.';
  end if;

  total := coalesce(array_length(p_elementos, 1), 0);
  if total > 10 then
    raise exception 'Uma série tem no máximo 10 elementos.';
  end if;

  delete from series where convocatoria_id = p_convocatoria_id and numero = p_numero;
  for i in 1..total loop
    if p_elementos[i] is not null then
      insert into series (convocatoria_id, numero, posicao, elemento_id)
      values (p_convocatoria_id, p_numero, i, p_elementos[i]);
    end if;
  end loop;
end;
$$;

revoke execute on function guardar_serie(bigint, smallint, integer[]) from public, anon;
grant execute on function guardar_serie(bigint, smallint, integer[]) to authenticated;
