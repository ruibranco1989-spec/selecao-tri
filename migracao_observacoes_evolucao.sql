-- Observações, mudanças de marca no encontro e evolução (trampolim TRI), fase 3.
-- Observações: escritas pelo selecionador durante e no fim do encontro, por salto, por série ou gerais.
--   Cada uma é «clube» (o clube vê) ou «privada» (só o selecionador).
-- Mudança de marca no encontro: sobe a marca de elementos em aprendizagem (C→B, B→A, C→A) e cria uma
--   nova avaliação com origem «encontro», ligada ao encontro, com a data do encontro (ou, se já houver
--   uma avaliação mais recente, com a data dessa, para a mudança ficar como a última).
-- Pode correr-se mais de uma vez, numa base nova ou numa que já tenha a migração anterior.

-- 1. Avaliações: ligação ao encontro e nova origem «encontro».
alter table avaliacoes_tecnicas add column if not exists encontro_id bigint references encontros(id) on delete set null;
alter table avaliacoes_tecnicas drop constraint if exists avaliacoes_tecnicas_origem_check;
alter table avaliacoes_tecnicas add constraint avaliacoes_tecnicas_origem_check
  check (origem in ('proposta', 'revisao', 'encontro'));

-- 2. Observações de uma convocatória.
create table if not exists observacoes (
  id               bigint generated always as identity primary key,
  convocatoria_id  bigint   not null references convocatorias(id) on delete cascade,
  alvo             text     not null check (alvo in ('elemento', 'serie', 'geral')),
  elemento_id      integer  references elementos_tecnicos(id),
  serie_numero     smallint check (serie_numero in (1, 2)),
  texto            text     not null check (btrim(texto) <> ''),
  visibilidade     text     not null check (visibilidade in ('clube', 'privada')),
  autor            uuid     references auth.users(id) on delete set null,
  criado_em        timestamptz not null default now(),
  constraint observacoes_alvo_certo check (
    (alvo = 'elemento' and elemento_id is not null and serie_numero is null)
    or (alvo = 'serie' and serie_numero is not null and elemento_id is null)
    or (alvo = 'geral' and elemento_id is null and serie_numero is null)
  )
);

alter table observacoes enable row level security;

-- Leitura: o selecionador vê todas; o clube vê só as «clube» das convocatórias dos seus ginastas.
drop policy if exists "observacoes: ver" on observacoes;
create policy "observacoes: ver" on observacoes for select to authenticated
  using (
    exists (select 1 from perfis p where p.user_id = auth.uid() and p.papel = 'admin')
    or (observacoes.visibilidade = 'clube'
        and exists (select 1 from convocatorias c where c.id = observacoes.convocatoria_id))
  );

revoke insert, update, delete on observacoes from authenticated, anon;
revoke all on observacoes from anon;

-- Acrescenta uma observação. Só o selecionador.
create or replace function registar_observacao(
  p_convocatoria_id bigint,
  p_alvo text,
  p_elemento_id integer,
  p_serie_numero smallint,
  p_texto text,
  p_visibilidade text
)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  novo_id bigint;
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode escrever observações.';
  end if;
  if not exists (select 1 from convocatorias where id = p_convocatoria_id) then
    raise exception 'Convocatória não encontrada.';
  end if;
  if btrim(coalesce(p_texto, '')) = '' then
    raise exception 'A observação precisa de texto.';
  end if;
  if p_visibilidade not in ('clube', 'privada') then
    raise exception 'A observação é para o clube ou privada.';
  end if;
  if p_alvo = 'elemento' and (p_elemento_id is null or p_serie_numero is not null) then
    raise exception 'A observação de um salto precisa de um elemento.';
  end if;
  if p_alvo = 'serie' and (p_serie_numero is null or p_elemento_id is not null) then
    raise exception 'A observação de uma série precisa do número da série (1 ou 2).';
  end if;
  if p_alvo = 'geral' and (p_elemento_id is not null or p_serie_numero is not null) then
    raise exception 'A observação geral não leva elemento nem série.';
  end if;
  if p_alvo not in ('elemento', 'serie', 'geral') then
    raise exception 'Alvo de observação desconhecido.';
  end if;
  if p_elemento_id is not null and not exists (select 1 from elementos_tecnicos where id = p_elemento_id) then
    raise exception 'Elemento não encontrado.';
  end if;

  insert into observacoes (convocatoria_id, alvo, elemento_id, serie_numero, texto, visibilidade, autor)
  values (p_convocatoria_id, p_alvo, p_elemento_id, p_serie_numero, btrim(p_texto), p_visibilidade, auth.uid())
  returning id into novo_id;

  return novo_id;
end;
$$;

revoke execute on function registar_observacao(bigint, text, integer, smallint, text, text) from public, anon;
grant execute on function registar_observacao(bigint, text, integer, smallint, text, text) to authenticated;

-- Corrige o texto ou a visibilidade de uma observação. Só o selecionador.
create or replace function editar_observacao(p_id bigint, p_texto text, p_visibilidade text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode alterar observações.';
  end if;
  if not exists (select 1 from observacoes where id = p_id) then
    raise exception 'Observação não encontrada.';
  end if;
  if btrim(coalesce(p_texto, '')) = '' then
    raise exception 'A observação precisa de texto.';
  end if;
  if p_visibilidade not in ('clube', 'privada') then
    raise exception 'A observação é para o clube ou privada.';
  end if;

  update observacoes set texto = btrim(p_texto), visibilidade = p_visibilidade where id = p_id;
end;
$$;

revoke execute on function editar_observacao(bigint, text, text) from public, anon;
grant execute on function editar_observacao(bigint, text, text) to authenticated;

-- Apaga uma observação. Só o selecionador.
create or replace function apagar_observacao(p_id bigint)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode apagar observações.';
  end if;
  if not exists (select 1 from observacoes where id = p_id) then
    raise exception 'Observação não encontrada.';
  end if;

  delete from observacoes where id = p_id;
end;
$$;

revoke execute on function apagar_observacao(bigint) from public, anon;
grant execute on function apagar_observacao(bigint) to authenticated;

-- Muda marcas no encontro. p_marcas diz, por elemento, a nova marca: {"<elemento_id>": "B"}.
-- Só sobe (C→B, B→A, C→A) e só em elementos em aprendizagem (B ou C) na última avaliação.
-- Cria a nova avaliação (origem «encontro», data do encontro ou da última avaliação, se for posterior)
-- com todas as marcas: as que não mudam
-- ficam como estavam. Devolve o id da nova avaliação. Só o selecionador.
create or replace function mudar_marcas_encontro(p_convocatoria_id bigint, p_marcas jsonb)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ginasta integer;
  v_encontro bigint;
  v_data date;
  v_ultima bigint;
  v_data_ultima date;
  v_nova bigint;
  atual text;
  alt record;
  n integer := 0;
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode mudar marcas no encontro.';
  end if;

  select c.ginasta_id, c.encontro_id, e.data into v_ginasta, v_encontro, v_data
  from convocatorias c join encontros e on e.id = c.encontro_id
  where c.id = p_convocatoria_id;
  if not found then
    raise exception 'Convocatória não encontrada.';
  end if;

  select a.id, a.data into v_ultima, v_data_ultima
  from avaliacoes_tecnicas a
  where a.ginasta_id = v_ginasta
  order by a.data desc, a.criado_em desc
  limit 1;
  if v_ultima is null then
    raise exception 'O ginasta ainda não tem avaliação técnica.';
  end if;

  if p_marcas is null or jsonb_typeof(p_marcas) <> 'object' then
    raise exception 'Não há mudanças de marca para guardar.';
  end if;

  for alt in select key::integer as elemento_id, value as nova from jsonb_each_text(p_marcas) loop
    select m.marca into atual from marcas_tecnicas m
    where m.avaliacao_id = v_ultima and m.elemento_id = alt.elemento_id;
    if atual is null then
      raise exception 'O elemento % não tem marca na última avaliação.', alt.elemento_id;
    end if;
    if not ((atual = 'C' and alt.nova in ('B', 'A')) or (atual = 'B' and alt.nova = 'A')) then
      raise exception 'Só se pode subir a marca (C→B, B→A ou C→A). Elemento %: %→%.', alt.elemento_id, atual, alt.nova;
    end if;
    n := n + 1;
  end loop;
  if n = 0 then
    raise exception 'Não há mudanças de marca para guardar.';
  end if;

  insert into avaliacoes_tecnicas (ginasta_id, data, origem, encontro_id, registado_por)
  values (v_ginasta, greatest(v_data, v_data_ultima), 'encontro', v_encontro, auth.uid())
  returning id into v_nova;

  insert into marcas_tecnicas (avaliacao_id, elemento_id, marca)
  select v_nova, m.elemento_id, coalesce(p_marcas ->> m.elemento_id::text, m.marca)
  from marcas_tecnicas m
  where m.avaliacao_id = v_ultima;

  return v_nova;
end;
$$;

revoke execute on function mudar_marcas_encontro(bigint, jsonb) from public, anon;
grant execute on function mudar_marcas_encontro(bigint, jsonb) to authenticated;
