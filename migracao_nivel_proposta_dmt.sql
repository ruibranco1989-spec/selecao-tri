-- Migração: nível e requisitos do DMT na proposta de novo ginasta
-- O formulário do clube envia, em propostas.modalidades e só no DMT, os campos "nivel" e
-- "requisitos" (id do requisito -> marca). Ao aceitar a proposta, o nível passa para
-- inscricoes.nivel_proposto e as marcas para avaliacoes_dmt (folha DMT da ficha). A confirmação
-- do nível continua a ser feita pelo Treinador Territorial na ficha. Propostas antigas, sem
-- nível nem requisitos, continuam a poder ser aceites. Pode correr-se mais do que uma vez.

-- 1. Nível 0: ginasta proposto que não evidencia o Nível 1 nem o Nível 2 (art. 8.º, n.º 4)
alter table inscricoes drop constraint if exists inscricoes_nivel_proposto_check;
alter table inscricoes add constraint inscricoes_nivel_proposto_check
  check (nivel_proposto in ('Nível 0', 'Nível 1', 'Nível 2'));
alter table inscricoes drop constraint if exists inscricoes_nivel_confirmado_check;
alter table inscricoes add constraint inscricoes_nivel_confirmado_check
  check (nivel_confirmado in ('Nível 0', 'Nível 1', 'Nível 2'));

-- 2. Requisitos do DMT iguais à tabela do regulamento
-- Elementos ligados por «ou» têm a mesma alternativa e contam como um só requisito.
alter table requisitos add column if not exists alternativa text;
update requisitos set alternativa = '822 ou 813'
  where modalidade = 'DMT' and escalao = 'Juvenil' and genero = 'Masculino' and nivel = 'Nível 2' and codigo in ('822', '813');
update requisitos set alternativa = '821 ou 803'
  where modalidade = 'DMT' and escalao = 'Júnior' and nivel = 'Nível 2' and codigo in ('821', '803');

-- Sem fase indicada no regulamento: basta cumprir o elemento, em qualquer momento
update requisitos set momento = 'qualquer', observacao = null
  where modalidade = 'DMT' and momento = 'não indicado';
update requisitos set observacao = 'ou 831 engrupado (alternativas)'
  where modalidade = 'DMT' and escalao = 'Júnior' and genero = 'Masculino' and nivel = 'Nível 1' and codigo = '822';

-- Posições que não coincidiam com o regulamento
update requisitos set posicoes = 'engrupado ou encarpado'
  where modalidade = 'DMT' and escalao = 'Iniciado' and genero = 'Feminino' and nivel = 'Nível 2' and codigo = '801';
update requisitos set posicoes = 'engrupado ou empranchado'
  where modalidade = 'DMT' and escalao = 'Sénior' and genero = 'Feminino' and nivel = 'Nível 2' and codigo = '822';
update requisitos set posicoes = 'engrupado ou encarpado'
  where modalidade = 'DMT' and escalao = 'Sénior' and genero = 'Masculino' and nivel = 'Nível 2' and codigo = '12001';

-- O termo usado é «engrupado»
update requisitos set posicoes = replace(posicoes, 'agrupado', 'engrupado'),
                      observacao = replace(observacao, 'agrupado', 'engrupado')
  where modalidade = 'DMT' and (posicoes like '%agrupado%' or observacao like '%agrupado%');

-- 3. Aceitar a proposta leva o nível e os requisitos para a ficha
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
        insert into inscricoes (ginasta_id, modalidade, escalao, nivel_proposto)
        values (novo_id, m->>'modalidade', m->>'escalao',
                case when m->>'modalidade' = 'DMT' then nullif(m->>'nivel', '') end);

        -- Requisitos do DMT marcados pelo clube: só os do escalão e género do ginasta
        if m->>'modalidade' = 'DMT' and jsonb_typeof(m->'requisitos') = 'object' then
          insert into avaliacoes_dmt (ginasta_id, requisito_id, estado, atualizado_em)
          select novo_id, r.id, m->'requisitos'->>r.id::text, now()
          from requisitos r
          where r.modalidade = 'DMT' and r.escalao = m->>'escalao' and r.genero = p.genero
            and m->'requisitos'->>r.id::text in ('Cumprido', 'Em aprendizagem', 'Não cumpre');
        end if;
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
