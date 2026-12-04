-- Informação técnica do ginasta (ficha técnica geral, válida para DMT e TRI).
-- Catálogo dos 55 elementos da folha: 3 níveis, rotações para trás e para a frente.
-- Cada avaliação marca cada elemento com A, B ou C:
--   A = sem ajuda, isolado e ligado;
--   B = em desenvolvimento, já executa com ajuda ou para meios facilitadores (colchão, fosso, etc.);
--   C = em aprendizagem, ainda só executa as progressões.
-- É independente das marcas DMT (avaliacoes_dmt): não há ligação automática entre as duas.
-- Uma proposta de novo ginasta leva a folha técnica, com pelo menos uma marca; ao ser aceite, fica como primeira avaliação.
-- Cada alteração cria uma nova avaliação, por isso o histórico fica guardado.
-- Pode correr-se mais de uma vez, numa base nova ou numa que já tenha a versão anterior.

-- Catálogo de elementos (nível 1 = 8-11 anos, nível 2 = 11-14 anos, nível 3 = 16+ anos).
create table if not exists elementos_tecnicos (
  id      integer generated always as identity primary key,
  nivel   smallint not null check (nivel in (1, 2, 3)),
  direcao text not null check (direcao in ('tras', 'frente')),
  codigo  text not null check (btrim(codigo) <> ''),
  ordem   smallint not null,
  unique (nivel, direcao, codigo)
);

-- Uma avaliação técnica de um ginasta, numa data, com a origem (proposta ou revisão).
create table if not exists avaliacoes_tecnicas (
  id            bigint generated always as identity primary key,
  ginasta_id    integer not null references ginastas(id) on delete cascade,
  data          date not null default current_date,
  origem        text not null check (origem in ('proposta', 'revisao')),
  observacoes   text,
  registado_por uuid references auth.users(id) on delete set null,
  criado_em     timestamptz not null default now()
);
create index if not exists avaliacoes_tecnicas_ginasta on avaliacoes_tecnicas (ginasta_id, data desc);

-- A marca de cada elemento numa avaliação.
create table if not exists marcas_tecnicas (
  avaliacao_id bigint  not null references avaliacoes_tecnicas(id) on delete cascade,
  elemento_id  integer not null references elementos_tecnicos(id),
  marca        text    not null check (marca in ('A', 'B', 'C')),
  primary key (avaliacao_id, elemento_id)
);

-- Catálogo da folha (idempotente: se já existir, só atualiza a ordem).
insert into elementos_tecnicos (nivel, direcao, codigo, ordem) values
  (1, 'tras', 'Recepção Dorsal', 1),
  (1, 'tras', '4 - o', 2),
  (1, 'tras', '4 - <', 3),
  (1, 'tras', '4 - /', 4),
  (1, 'tras', '3 - 0', 5),
  (1, 'tras', '3 - <', 6),
  (1, 'tras', '3 - /', 7),
  (1, 'tras', '½ pra picket', 8),
  (1, 'tras', '4 2', 9),
  (1, 'tras', 'Recepção Dorsal + ½ para de pé', 10),
  (1, 'tras', '5- 0', 11),
  (1, 'tras', 'Cruise c/ ligação', 12),
  (1, 'frente', '3 - /', 1),
  (1, 'frente', '3 - <', 2),
  (1, 'frente', '3 - o', 3),
  (1, 'frente', '4 - o', 4),
  (1, 'frente', '4 - <', 5),
  (1, 'frente', '4 - /', 6),
  (1, 'frente', '4 1 o', 7),
  (1, 'frente', '4 1 <', 8),
  (1, 'frente', '4 1 /', 9),
  (1, 'frente', '4 3 /', 10),
  (1, 'frente', 'Ball out', 11),
  (1, 'frente', 'mortar e 3 quartos', 12),
  (2, 'tras', '4 4', 1),
  (2, 'tras', '8- - o', 2),
  (2, 'tras', '8- - <', 3),
  (2, 'tras', '8- - /', 4),
  (2, 'tras', '8 1 1 0', 5),
  (2, 'tras', '8 1 1 <', 6),
  (2, 'frente', '4 5 /', 1),
  (2, 'frente', '8 - 1 0', 2),
  (2, 'frente', '8 - 1 <', 3),
  (2, 'frente', '8 - 3 o', 4),
  (2, 'frente', '8 - 3 <', 5),
  (2, 'frente', '8 2 1 o', 6),
  (2, 'frente', '8 2 1 <', 7),
  (3, 'tras', '8 1 3 o', 1),
  (3, 'tras', '8 1 3 <', 2),
  (3, 'tras', '8 2 2 0', 3),
  (3, 'tras', '8 2 2 <', 4),
  (3, 'tras', '8 2 2 /', 5),
  (3, 'tras', '8 3 3 o', 6),
  (3, 'tras', '8 3 3 /', 7),
  (3, 'tras', '8 3 5 /', 8),
  (3, 'tras', '12 1 – 1 0', 9),
  (3, 'tras', '12 1 – 1 <', 10),
  (3, 'frente', '8 2 3 0', 1),
  (3, 'frente', '8 2 3 /', 2),
  (3, 'frente', '12 - - 1 0', 3),
  (3, 'frente', '12 - - 1 <', 4),
  (3, 'frente', '12 - - 3 0', 5),
  (3, 'frente', '12 - - 3 <', 6),
  (3, 'frente', '12 – 2 1 o', 7),
  (3, 'frente', '12 2 2 1 0', 8)
on conflict (nivel, direcao, codigo) do update set ordem = excluded.ordem;

alter table elementos_tecnicos  enable row level security;
alter table avaliacoes_tecnicas enable row level security;
alter table marcas_tecnicas     enable row level security;

-- Leitura: o catálogo é para todos os utilizadores autenticados.
drop policy if exists "elementos tecnicos: ler" on elementos_tecnicos;
create policy "elementos tecnicos: ler" on elementos_tecnicos for select to authenticated
  using (true);

-- Avaliações: o selecionador vê todas; um clube vê as dos seus ginastas.
drop policy if exists "avaliacoes tecnicas: ver" on avaliacoes_tecnicas;
create policy "avaliacoes tecnicas: ver" on avaliacoes_tecnicas for select to authenticated
  using (exists (
    select 1 from perfis p
    join ginastas g on g.id = avaliacoes_tecnicas.ginasta_id
    where p.user_id = auth.uid() and (p.papel = 'admin' or p.clube = g.clube)
  ));

-- Marcas: seguem a visibilidade da avaliação a que pertencem.
drop policy if exists "marcas tecnicas: ver" on marcas_tecnicas;
create policy "marcas tecnicas: ver" on marcas_tecnicas for select to authenticated
  using (exists (select 1 from avaliacoes_tecnicas a where a.id = marcas_tecnicas.avaliacao_id));

-- Sem escrita direta: as avaliações só se criam pelas funções abaixo (e pela aprovação de propostas).
revoke insert, update, delete on elementos_tecnicos, avaliacoes_tecnicas, marcas_tecnicas from authenticated, anon;

-- Verdadeiro se o JSON for um objeto com pelo menos uma marca, cujas chaves são elementos do catálogo
-- e cujas marcas são A, B ou C. Os elementos sem marca não entram no JSON: são os que o ginasta ainda não executa.
create or replace function marcas_tecnicas_validas(p jsonb)
returns boolean
language sql
stable
set search_path = public
as $$
  select case
    when p is null or jsonb_typeof(p) <> 'object' then false
    else exists (select 1 from jsonb_object_keys(p))
         and not exists (
           select 1 from jsonb_object_keys(p) k
           where not exists (select 1 from elementos_tecnicos e where e.id::text = k)
         )
         and not exists (
           select 1 from jsonb_each_text(p) v
           where coalesce(v.value, '') not in ('A', 'B', 'C')
         )
  end;
$$;

-- Propostas: o JSON guarda {observacoes, marcas}; um novo ginasta exige uma folha técnica válida.
alter table propostas add column if not exists avaliacao_tecnica jsonb;

-- Recria a política de criação de propostas, com a exigência da informação técnica.
drop policy if exists "propostas criar" on propostas;
create policy "propostas criar" on propostas for insert to authenticated
  with check (
    criado_por = auth.uid()
    and estado = 'pendente'
    and exists (select 1 from perfis p
                where p.user_id = auth.uid() and p.papel = 'clube' and p.clube = propostas.clube)
    and (
      (tipo = 'novo_ginasta'
        and btrim(coalesce(numero_filiado, '')) <> ''
        and btrim(coalesce(licenca_fig, '')) <> ''
        and inicio_modalidade is not null
        and inicio_modalidade <= extract(year from current_date)
        and participacoes_cmgi is not null
        and participacoes_ce is not null
        and participacoes_cm is not null
        and marcas_tecnicas_validas(avaliacao_tecnica -> 'marcas'))
      or (tipo = 'retirada'
        and exists (select 1 from ginastas g
                    join inscricoes i on i.ginasta_id = g.id
                    where g.id = propostas.ginasta_id
                      and g.clube = propostas.clube
                      and i.modalidade = propostas.modalidade))
    )
  );

-- A função antiga exigia uma marca em todos os elementos; já não é usada.
drop function if exists marcas_tecnicas_completas(jsonb);

-- Nova avaliação de um ginasta (pelo selecionador ou pelo clube do ginasta). Cada uma fica no histórico.
create or replace function registar_avaliacao_tecnica(p_ginasta_id integer, p_observacoes text, p_marcas jsonb)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  nova_id bigint;
begin
  if not exists (
    select 1
    from perfis p
    join ginastas g on g.id = p_ginasta_id
    where p.user_id = auth.uid()
      and (p.papel = 'admin' or p.clube = g.clube)
  ) then
    raise exception 'Sem permissão para avaliar este ginasta.';
  end if;

  if not marcas_tecnicas_validas(p_marcas) then
    raise exception 'A folha técnica precisa de pelo menos uma marca (A, B ou C).';
  end if;

  insert into avaliacoes_tecnicas (ginasta_id, origem, observacoes, registado_por)
  values (p_ginasta_id, 'revisao', nullif(btrim(p_observacoes), ''), auth.uid())
  returning id into nova_id;

  insert into marcas_tecnicas (avaliacao_id, elemento_id, marca)
  select nova_id, e.id, p_marcas ->> e.id::text
  from elementos_tecnicos e
  where p_marcas ->> e.id::text is not null;

  return nova_id;
end;
$$;

revoke execute on function registar_avaliacao_tecnica(integer, text, jsonb) from public, anon;
grant execute on function registar_avaliacao_tecnica(integer, text, jsonb) to authenticated;

-- Aceitar uma proposta de novo ginasta: copia os dados pessoais e, se existir, a informação técnica
-- (fica como primeira avaliação, com origem «proposta»). Recusar não cria nada.
create or replace function decidir_proposta(p_id bigint, p_aceitar boolean, p_motivo text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  p propostas%rowtype;
  m jsonb;
  novo_id int;
  av_id bigint;
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode decidir propostas.';
  end if;

  select * into p from propostas where id = p_id for update;
  if not found then
    raise exception 'Proposta não encontrada.';
  end if;
  if p.estado <> 'pendente' then
    raise exception 'Esta proposta já foi decidida.';
  end if;

  if p_aceitar then
    if p.tipo = 'novo_ginasta' then
      insert into ginastas (nome, genero, clube, data_nascimento, observacoes, foto_path,
                            numero_filiado, licenca_fig, inicio_modalidade,
                            participacoes_cmgi, participacoes_ce, participacoes_cm,
                            primeiro_nome, ultimo_nome)
      values (p.nome, p.genero, p.clube, p.data_nascimento, p.observacoes, p.foto_path,
              nullif(btrim(p.numero_filiado), ''), nullif(btrim(p.licenca_fig), ''), p.inicio_modalidade,
              p.participacoes_cmgi, p.participacoes_ce, p.participacoes_cm,
              coalesce(nullif(btrim(p.primeiro_nome), ''), regexp_replace(btrim(p.nome), '\s.*$', '')),
              coalesce(nullif(btrim(p.ultimo_nome), ''), regexp_replace(btrim(p.nome), '^.*\s', '')))
      returning id into novo_id;

      for m in select value from jsonb_array_elements(p.modalidades) loop
        insert into inscricoes (ginasta_id, modalidade, escalao)
        values (novo_id, m->>'modalidade', m->>'escalao');
      end loop;

      if p.avaliacao_tecnica is not null then
        if not marcas_tecnicas_validas(p.avaliacao_tecnica -> 'marcas') then
          raise exception 'A folha técnica da proposta precisa de pelo menos uma marca (A, B ou C).';
        end if;

        insert into avaliacoes_tecnicas (ginasta_id, origem, observacoes, registado_por)
        values (novo_id, 'proposta', nullif(btrim(p.avaliacao_tecnica ->> 'observacoes'), ''), p.criado_por)
        returning id into av_id;

        insert into marcas_tecnicas (avaliacao_id, elemento_id, marca)
        select av_id, e.id, p.avaliacao_tecnica -> 'marcas' ->> e.id::text
        from elementos_tecnicos e
        where p.avaliacao_tecnica -> 'marcas' ->> e.id::text is not null;
      end if;
    else
      delete from inscricoes where ginasta_id = p.ginasta_id and modalidade = p.modalidade;
    end if;

    update propostas set estado = 'aceite', decidido_em = now() where id = p_id;
  else
    update propostas
      set estado = 'recusada', motivo_recusa = nullif(btrim(p_motivo), ''), decidido_em = now()
      where id = p_id;
  end if;
end;
$$;

revoke execute on function decidir_proposta(bigint, boolean, text) from public;
grant execute on function decidir_proposta(bigint, boolean, text) to authenticated;
