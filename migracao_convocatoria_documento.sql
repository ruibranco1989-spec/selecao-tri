-- Documento de convocatória: tipo e detalhes do encontro, número por época,
-- treinadores convocados e selecionadores territoriais (1 de Trampolim, 1 de DMT).

-- 1. Encontro: tipo, modalidade, detalhes que saem no documento e número da convocatória.
alter table encontros
  add column if not exists tipo text not null default 'Encontro',
  add column if not exists modalidade text not null default 'TRI',
  add column if not exists hora_concentracao time,
  add column if not exists horario text,
  add column if not exists material text,
  add column if not exists prazo_confirmacao date,
  add column if not exists notas text,
  add column if not exists epoca integer,
  add column if not exists numero integer;

do $$ begin
  alter table encontros add constraint encontros_tipo_check check (tipo in ('Encontro', 'Prova', 'Estágio', 'Outro'));
exception when duplicate_object then null; end $$;
do $$ begin
  alter table encontros add constraint encontros_modalidade_check check (modalidade in ('TRI', 'DMT'));
exception when duplicate_object then null; end $$;

-- Época de uma data: de setembro em diante conta para a época que começa nesse ano.
create or replace function epoca_de(d date) returns integer
language sql immutable as $$
  select case when extract(month from d) >= 9 then extract(year from d)::int else extract(year from d)::int - 1 end
$$;

-- Número sequencial por época, dado ao criar (ou ao mudar a data para outra época).
create or replace function encontros_numerar() returns trigger
language plpgsql as $$
begin
  if tg_op = 'INSERT' or new.epoca is distinct from epoca_de(new.data) then
    new.epoca := epoca_de(new.data);
    perform pg_advisory_xact_lock(hashtext('encontros_numero'), new.epoca);
    select coalesce(max(numero), 0) + 1 into new.numero from encontros where epoca = new.epoca and id <> coalesce(new.id, -1);
  end if;
  return new;
end;
$$;

drop trigger if exists encontros_numero on encontros;
create trigger encontros_numero before insert or update of data on encontros
  for each row execute function encontros_numerar();

-- Encontros que já existem: numerados pela data dentro de cada época.
update encontros e set epoca = x.epoca, numero = x.n
from (select id, epoca_de(data) as epoca, row_number() over (partition by epoca_de(data) order by data, id) as n from encontros) x
where e.id = x.id and e.numero is null;

do $$ begin
  alter table encontros add constraint encontros_epoca_numero_key unique (epoca, numero);
exception when duplicate_object or duplicate_table then null; end $$;

-- 2. Treinadores convocados para cada encontro.
create table if not exists encontro_treinadores (
  encontro_id bigint not null references encontros(id) on delete cascade,
  treinador_id integer not null references treinadores(id) on delete cascade,
  primary key (encontro_id, treinador_id)
);
alter table encontro_treinadores enable row level security;
drop policy if exists "encontro_treinadores: ver" on encontro_treinadores;
create policy "encontro_treinadores: ver" on encontro_treinadores for select to authenticated using (
  exists (select 1 from perfis p join treinadores t on t.id = encontro_treinadores.treinador_id
          where p.user_id = auth.uid() and (p.papel = 'admin' or p.clube = t.clube))
);

-- 3. Selecionadores territoriais: um por modalidade.
create table if not exists selecionadores (
  modalidade text primary key check (modalidade in ('TRI', 'DMT')),
  nome text not null,
  telefone text,
  email text,
  atualizado_em timestamptz not null default now()
);
alter table selecionadores enable row level security;
drop policy if exists "selecionadores: ler" on selecionadores;
create policy "selecionadores: ler" on selecionadores for select to authenticated using (true);

-- 4. Funções (só o selecionador).
drop function if exists criar_encontro(text, date, text);
create or replace function criar_encontro(p_nome text, p_data date, p_local text, p_tipo text default 'Encontro')
returns bigint language plpgsql security definer set search_path = public as $$
declare novo_id bigint;
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode criar encontros.';
  end if;
  if btrim(coalesce(p_nome, '')) = '' then
    raise exception 'O encontro precisa de um nome.';
  end if;
  insert into encontros (nome, data, local, tipo, criado_por)
  values (btrim(p_nome), p_data, nullif(btrim(p_local), ''), coalesce(p_tipo, 'Encontro'), auth.uid())
  returning id into novo_id;
  return novo_id;
end;
$$;

create or replace function atualizar_encontro(
  p_id bigint, p_nome text, p_data date, p_local text, p_tipo text,
  p_hora_concentracao time, p_horario text, p_material text, p_prazo_confirmacao date, p_notas text
) returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode alterar encontros.';
  end if;
  if btrim(coalesce(p_nome, '')) = '' then
    raise exception 'O encontro precisa de um nome.';
  end if;
  update encontros set
    nome = btrim(p_nome), data = p_data, local = nullif(btrim(p_local), ''), tipo = coalesce(p_tipo, 'Encontro'),
    hora_concentracao = p_hora_concentracao, horario = nullif(btrim(p_horario), ''),
    material = nullif(btrim(p_material), ''), prazo_confirmacao = p_prazo_confirmacao,
    notas = nullif(btrim(p_notas), '')
  where id = p_id;
  if not found then raise exception 'Encontro não encontrado.'; end if;
end;
$$;

create or replace function definir_treinadores_encontro(p_encontro_id bigint, p_treinador_ids integer[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode convocar treinadores.';
  end if;
  if not exists (select 1 from encontros where id = p_encontro_id) then
    raise exception 'Encontro não encontrado.';
  end if;
  delete from encontro_treinadores where encontro_id = p_encontro_id
    and treinador_id <> all (coalesce(p_treinador_ids, '{}'::integer[]));
  insert into encontro_treinadores (encontro_id, treinador_id)
  select p_encontro_id, t.id from treinadores t where t.id = any (coalesce(p_treinador_ids, '{}'::integer[]))
  on conflict do nothing;
end;
$$;

create or replace function guardar_selecionador(p_modalidade text, p_nome text, p_telefone text, p_email text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode alterar os selecionadores.';
  end if;
  if btrim(coalesce(p_nome, '')) = '' then
    delete from selecionadores where modalidade = p_modalidade;
    return;
  end if;
  insert into selecionadores (modalidade, nome, telefone, email, atualizado_em)
  values (p_modalidade, btrim(p_nome), nullif(btrim(p_telefone), ''), nullif(btrim(p_email), ''), now())
  on conflict (modalidade) do update set nome = excluded.nome, telefone = excluded.telefone,
    email = excluded.email, atualizado_em = now();
end;
$$;

-- Convocar: verifica a inscrição na modalidade do encontro. Só os encontros e os estágios
-- têm ficha de treino (séries, ligações, progressões); provas e outros só têm a lista de convocados.
create or replace function convocar_ginastas(p_encontro_id bigint, p_ginasta_ids integer[])
returns integer language plpgsql security definer set search_path = public as $$
declare
  g_id integer;
  nova bigint;
  criadas integer := 0;
  enc record;
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode convocar ginastas.';
  end if;
  select id, tipo, modalidade into enc from encontros where id = p_encontro_id;
  if not found then
    raise exception 'Encontro não encontrado.';
  end if;

  foreach g_id in array coalesce(p_ginasta_ids, '{}'::integer[]) loop
    if not exists (select 1 from inscricoes where ginasta_id = g_id and modalidade = enc.modalidade) then
      raise exception 'O ginasta % não está inscrito em %.', g_id, enc.modalidade;
    end if;

    insert into convocatorias (encontro_id, ginasta_id)
    values (p_encontro_id, g_id)
    on conflict (encontro_id, ginasta_id) do nothing
    returning id into nova;

    if nova is not null then
      if enc.tipo in ('Encontro', 'Estágio') then
        insert into fichas_encontro (convocatoria_id, snapshot)
        values (nova, montar_snapshot_ficha(g_id, p_encontro_id));
      end if;
      criadas := criadas + 1;
    end if;
  end loop;

  return criadas;
end;
$$;

revoke all on function criar_encontro(text, date, text, text) from public, anon;
revoke all on function atualizar_encontro(bigint, text, date, text, text, time, text, text, date, text) from public, anon;
revoke all on function definir_treinadores_encontro(bigint, integer[]) from public, anon;
revoke all on function guardar_selecionador(text, text, text, text) from public, anon;
grant execute on function criar_encontro(text, date, text, text) to authenticated;
grant execute on function atualizar_encontro(bigint, text, date, text, text, time, text, text, date, text) to authenticated;
grant execute on function definir_treinadores_encontro(bigint, integer[]) to authenticated;
grant execute on function guardar_selecionador(text, text, text, text) to authenticated;
grant select on encontro_treinadores, selecionadores to authenticated;
