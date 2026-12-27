-- Migração: aceitar a proposta aceita o ginasta, e uma só proposta por ginasta
-- 1. Aceitar uma proposta deixa logo o ginasta Aceite em cada aparelho proposto. Antes, a inscrição
--    nascia como "Proposto" (TRI) ou "Sem proposta" (DMT) e tinha de ser aceite outra vez na ficha.
--    No DMT, a confirmação do nível continua a ser feita à parte, na ficha.
-- 2. Propostas pendentes do mesmo ginasta juntam-se numa só, com os aparelhos de todas. As antigas
--    não se apagam: ficam com o estado "agregada" e a ligação à proposta que as substitui.
-- 3. Aceitar a proposta de um ginasta que já está na seleção acrescenta-lhe os aparelhos em falta,
--    em vez de criar outra ficha com o mesmo nome.
-- Correr uma só vez: repetir o passo 7 voltaria a aceitar quem o selecionador entretanto retirou.

-- 1. Estado "agregada"
alter table propostas add column if not exists agregada_em bigint references propostas(id) on delete set null;
alter table propostas drop constraint if exists propostas_estado_check;
alter table propostas add constraint propostas_estado_check
  check (estado in ('pendente', 'aceite', 'recusada', 'agregada'));

-- 2. Mesmo ginasta: o mesmo nome (sem contar acentos nem maiúsculas) e pelo menos um destes dados
-- iguais: data de nascimento, número de filiado ou licença FIG. Só um deles não chega, porque os
-- clubes enganam-se nos números. A app faz a mesma comparação em mesmoGinasta().
create or replace function mesmo_ginasta(
  nome_a text, nasc_a date, filiado_a text, fig_a text,
  nome_b text, nasc_b date, filiado_b text, fig_b text)
returns boolean
language sql
immutable
set search_path = public
as $$
  select coalesce(
    regexp_replace(regexp_replace(normalize(lower(btrim(nome_a)), NFD), '[\u0300-\u036f]', '', 'g'), '\s+', ' ', 'g')
      = regexp_replace(regexp_replace(normalize(lower(btrim(nome_b)), NFD), '[\u0300-\u036f]', '', 'g'), '\s+', ' ', 'g')
    and (coalesce(nasc_a = nasc_b, false)
      or coalesce(btrim(filiado_a) = btrim(filiado_b) and btrim(filiado_a) !~ '^0*$', false)
      or coalesce(btrim(fig_a) = btrim(fig_b) and btrim(fig_a) !~ '^0*$', false)),
    false)
$$;

-- 3. Junta a uma proposta pendente as pendentes mais antigas do mesmo ginasta e clube.
-- Valem os dados da mais recente; das antigas vêm os aparelhos que ela não traz e a foto, se faltar.
create or replace function agregar_propostas(p_id bigint)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  p propostas%rowtype;
  a propostas%rowtype;
  marcas jsonb;
begin
  select * into p from propostas where id = p_id for update;
  if not found or p.tipo <> 'novo_ginasta' or p.estado <> 'pendente' then
    return;
  end if;

  for a in
    select * from propostas o
    where o.clube = p.clube and o.tipo = 'novo_ginasta' and o.estado = 'pendente' and o.id < p.id
      and mesmo_ginasta(o.nome, o.data_nascimento, o.numero_filiado, o.licenca_fig,
                        p.nome, p.data_nascimento, p.numero_filiado, p.licenca_fig)
    order by o.id desc
    for update
  loop
    -- A folha técnica é do trampolim: só se completa com a antiga se a mais recente não o traz.
    if a.avaliacao_tecnica is not null
       and not exists (select 1 from jsonb_array_elements(p.modalidades) x where x->>'modalidade' = 'TRI') then
      marcas := coalesce(a.avaliacao_tecnica->'marcas', '{}') || coalesce(p.avaliacao_tecnica->'marcas', '{}');
      p.avaliacao_tecnica := a.avaliacao_tecnica || jsonb_strip_nulls(coalesce(p.avaliacao_tecnica, '{}'))
                             || jsonb_build_object('marcas', marcas);
    end if;
    p.modalidades := p.modalidades || coalesce((
      select jsonb_agg(m) from jsonb_array_elements(a.modalidades) m
      where not exists (select 1 from jsonb_array_elements(p.modalidades) x where x->>'modalidade' = m->>'modalidade')
    ), '[]'::jsonb);
    p.foto_path := coalesce(p.foto_path, a.foto_path);
    p.observacoes := coalesce(p.observacoes, a.observacoes);

    update propostas set estado = 'agregada', agregada_em = p.id, decidido_em = now() where id = a.id;
  end loop;

  update propostas
    set modalidades = p.modalidades, avaliacao_tecnica = p.avaliacao_tecnica,
        foto_path = p.foto_path, observacoes = p.observacoes
    where id = p.id;
end;
$$;

create or replace function propostas_agregar()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform agregar_propostas(new.id);
  return null;
end;
$$;

drop trigger if exists propostas_agregar on propostas;
create trigger propostas_agregar after insert on propostas
  for each row when (new.tipo = 'novo_ginasta' and new.estado = 'pendente')
  execute function propostas_agregar();

revoke execute on function mesmo_ginasta(text, date, text, text, text, date, text, text) from public, anon, authenticated;
revoke execute on function agregar_propostas(bigint) from public, anon, authenticated;
revoke execute on function propostas_agregar() from public, anon, authenticated;

-- 4. Aceitar a proposta: ginasta Aceite em cada aparelho, na ficha que já existir
create or replace function decidir_proposta(p_id bigint, p_aceitar boolean, p_motivo text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  p propostas%rowtype;
  m jsonb;
  alvo int;
  existia boolean;
  av_id bigint;
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode decidir propostas.';
  end if;

  select * into p from propostas where id = p_id for update;
  if not found then
    raise exception 'Proposta não encontrada.';
  end if;
  if p.estado = 'agregada' then
    raise exception 'O clube enviou entretanto outra proposta deste ginasta e as duas ficaram juntas. Decide a mais recente.';
  end if;
  if p.estado <> 'pendente' then
    raise exception 'Esta proposta já foi decidida.';
  end if;

  if p_aceitar then
    if p.tipo = 'novo_ginasta' then
      select g.id into alvo from ginastas g
        where g.clube = p.clube
          and mesmo_ginasta(g.nome, g.data_nascimento, g.numero_filiado, g.licenca_fig,
                            p.nome, p.data_nascimento, p.numero_filiado, p.licenca_fig)
        order by g.id limit 1;
      existia := alvo is not null;

      if existia then
        -- Só se preenche o que falta na ficha: o que lá está não muda.
        update ginastas set
          foto_path = coalesce(foto_path, p.foto_path),
          observacoes = coalesce(observacoes, p.observacoes),
          data_nascimento = coalesce(data_nascimento, p.data_nascimento),
          numero_filiado = coalesce(numero_filiado, nullif(btrim(p.numero_filiado), '')),
          licenca_fig = coalesce(licenca_fig, nullif(btrim(p.licenca_fig), '')),
          inicio_modalidade = coalesce(inicio_modalidade, p.inicio_modalidade),
          participacoes_cmgi = coalesce(participacoes_cmgi, p.participacoes_cmgi),
          participacoes_ce = coalesce(participacoes_ce, p.participacoes_ce),
          participacoes_cm = coalesce(participacoes_cm, p.participacoes_cm)
        where id = alvo;
      else
        insert into ginastas (nome, genero, clube, data_nascimento, observacoes, foto_path,
                              numero_filiado, licenca_fig, inicio_modalidade,
                              participacoes_cmgi, participacoes_ce, participacoes_cm,
                              primeiro_nome, ultimo_nome)
        values (p.nome, p.genero, p.clube, p.data_nascimento, p.observacoes, p.foto_path,
                nullif(btrim(p.numero_filiado), ''), nullif(btrim(p.licenca_fig), ''), p.inicio_modalidade,
                p.participacoes_cmgi, p.participacoes_ce, p.participacoes_cm,
                coalesce(nullif(btrim(p.primeiro_nome), ''), regexp_replace(btrim(p.nome), '\s.*$', '')),
                coalesce(nullif(btrim(p.ultimo_nome), ''), regexp_replace(btrim(p.nome), '^.*\s', '')))
        returning id into alvo;
      end if;

      for m in select value from jsonb_array_elements(p.modalidades) loop
        insert into inscricoes (ginasta_id, modalidade, escalao, nivel_proposto, confirmado_em, confirmado_por)
        values (alvo, m->>'modalidade', m->>'escalao',
                case when m->>'modalidade' = 'DMT' then nullif(m->>'nivel', '') end, now(), auth.uid())
        on conflict (ginasta_id, modalidade) do update set
          nivel_proposto = coalesce(inscricoes.nivel_proposto, excluded.nivel_proposto),
          confirmado_em = coalesce(inscricoes.confirmado_em, excluded.confirmado_em),
          confirmado_por = coalesce(inscricoes.confirmado_por, excluded.confirmado_por);

        -- Requisitos do DMT marcados pelo clube: só os do escalão e género do ginasta
        if m->>'modalidade' = 'DMT' and jsonb_typeof(m->'requisitos') = 'object' then
          insert into avaliacoes_dmt (ginasta_id, requisito_id, estado, atualizado_em)
          select alvo, r.id, m->'requisitos'->>r.id::text, now()
          from requisitos r
          where r.modalidade = 'DMT' and r.escalao = m->>'escalao' and r.genero = p.genero
            and m->'requisitos'->>r.id::text in ('Cumprido', 'Em aprendizagem', 'Não cumpre')
          on conflict (ginasta_id, requisito_id) do nothing;
        end if;
      end loop;

      -- Num ginasta que já tem folha técnica, a da proposta só entra se for mais recente do que a
      -- última que o clube enviou e se ninguém a tiver revisto depois (revisão ou encontro).
      if p.avaliacao_tecnica is not null and not (existia and (
           exists (select 1 from avaliacoes_tecnicas a where a.ginasta_id = alvo and a.origem <> 'proposta')
           or exists (select 1 from propostas o
                      where o.clube = p.clube and o.tipo = 'novo_ginasta' and o.estado = 'aceite'
                        and o.criado_em > p.criado_em
                        and mesmo_ginasta(o.nome, o.data_nascimento, o.numero_filiado, o.licenca_fig,
                                          p.nome, p.data_nascimento, p.numero_filiado, p.licenca_fig)))) then
        if not marcas_tecnicas_validas(p.avaliacao_tecnica -> 'marcas') then
          raise exception 'A folha técnica da proposta precisa de pelo menos uma marca (A, B ou C).';
        end if;

        insert into avaliacoes_tecnicas (ginasta_id, origem, observacoes, registado_por)
        values (alvo, 'proposta', nullif(btrim(p.avaliacao_tecnica ->> 'observacoes'), ''), p.criado_por)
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

revoke execute on function decidir_proposta(bigint, boolean, text) from public, anon;
grant execute on function decidir_proposta(bigint, boolean, text) to authenticated;

-- 5. Tirar o nível confirmado já não mexe na aceitação do ginasta (antes gravava uma data nova)
create or replace function inscricoes_guarda()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  eh_admin boolean;
begin
  -- auth.uid() nulo = SQL Editor / painel do Supabase (tratado como admin)
  eh_admin := auth.uid() is null or exists (
    select 1 from perfis p where p.user_id = auth.uid() and p.papel = 'admin'
  );

  if tg_op = 'INSERT' then
    if not eh_admin and new.nivel_confirmado is not null then
      raise exception 'Só o selecionador pode confirmar o nível.';
    end if;
    if not eh_admin and new.confirmado_em is not null then
      raise exception 'Só o selecionador pode aceitar a inscrição.';
    end if;
    if new.nivel_proposto is not null then
      new.proposto_em := now();
      new.proposto_por := auth.uid();
    elsif new.modalidade = 'TRI' then
      new.proposto_em := now();
      new.proposto_por := auth.uid();
    end if;
    if new.nivel_confirmado is not null then
      new.confirmado_em := now();
      new.confirmado_por := auth.uid();
    end if;
  else
    if not eh_admin and (
         new.nivel_confirmado is distinct from old.nivel_confirmado or
         new.confirmado_em    is distinct from old.confirmado_em) then
      raise exception 'Só o selecionador pode confirmar o nível.';
    end if;
    if new.nivel_proposto is distinct from old.nivel_proposto then
      new.proposto_em := now();
      new.proposto_por := auth.uid();
    end if;
    if new.nivel_confirmado is distinct from old.nivel_confirmado and new.nivel_confirmado is not null then
      new.confirmado_em := now();
      new.confirmado_por := auth.uid();
    end if;
  end if;
  return new;
end;
$$;

-- 6. Aceitar ou retirar a aceitação, agora também no DMT (retirar limpa o nível confirmado)
create or replace function definir_aceite_inscricao(p_id integer, p_aceite boolean)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode aceitar inscrições.';
  end if;
  if p_aceite is null then
    raise exception 'Indique se a inscrição é aceite ou retirada.';
  end if;

  update inscricoes
    set confirmado_em    = case when p_aceite then now() end,
        confirmado_por   = case when p_aceite then auth.uid() end,
        nivel_confirmado = case when p_aceite then nivel_confirmado end
    where id = p_id;
  if not found then
    raise exception 'Inscrição não encontrada.';
  end if;
end;
$$;

revoke execute on function definir_aceite_inscricao(integer, boolean) from public, anon;
grant execute on function definir_aceite_inscricao(integer, boolean) to authenticated;

-- 7. Dados que já existem: as inscrições que vieram de propostas aceites ficam Aceites, com a data
-- da decisão, e as propostas pendentes repetidas juntam-se.
update inscricoes i set confirmado_em = p.decidido_em
  from propostas p, ginastas g, jsonb_array_elements(p.modalidades) m
  where p.tipo = 'novo_ginasta' and p.estado = 'aceite'
    and g.id = i.ginasta_id and g.clube = p.clube and g.nome = p.nome
    and g.data_nascimento is not distinct from p.data_nascimento
    and m->>'modalidade' = i.modalidade
    and i.confirmado_em is null and i.nivel_confirmado is null;

select agregar_propostas(id) from propostas
  where tipo = 'novo_ginasta' and estado = 'pendente' order by id;
