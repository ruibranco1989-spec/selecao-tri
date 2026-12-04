-- Ficha individual do ginasta.
-- Informação pessoal: nº de filiado, nº licença FIG, ano de início na modalidade,
-- participações em CMGI, CE e CM.
-- Informação técnica: participações em provas distritais e nacionais.
-- Os clubes preenchem estes campos nos seus ginastas, pelo mesmo caminho seguro dos dados do ginasta.
-- Propostas de novo ginasta passam a exigir estes mesmos dados pessoais (ver o fim do ficheiro).
-- Pode correr-se mais de uma vez, numa base nova ou numa que já tenha a versão anterior.

alter table ginastas add column if not exists numero_filiado text;
alter table ginastas add column if not exists licenca_fig text;
-- Primeiro e último nome (os que se usam no dia a dia). Se não vierem, derivam-se do nome completo.
alter table ginastas add column if not exists primeiro_nome text;
alter table ginastas add column if not exists ultimo_nome text;
update ginastas
   set primeiro_nome = regexp_replace(btrim(nome), '\s.*$', ''),
       ultimo_nome   = regexp_replace(btrim(nome), '^.*\s', '')
 where primeiro_nome is null or ultimo_nome is null;
alter table ginastas add column if not exists inicio_modalidade integer
  check (inicio_modalidade is null or inicio_modalidade between 1950 and 2100);
alter table ginastas add column if not exists participacoes_cmgi integer
  check (participacoes_cmgi is null or participacoes_cmgi >= 0);
alter table ginastas add column if not exists participacoes_ce integer
  check (participacoes_ce is null or participacoes_ce >= 0);
alter table ginastas add column if not exists participacoes_cm integer
  check (participacoes_cm is null or participacoes_cm >= 0);
alter table ginastas add column if not exists participacoes_distritais integer
  check (participacoes_distritais is null or participacoes_distritais >= 0);
alter table ginastas add column if not exists participacoes_nacionais integer
  check (participacoes_nacionais is null or participacoes_nacionais >= 0);

-- Versão anterior: os anos de prática passam a ser o ano de início (ano atual menos os anos; valor aproximado).
do $$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'ginastas' and column_name = 'anos_pratica'
  ) then
    execute 'update ginastas
                set inicio_modalidade = extract(year from current_date)::int - anos_pratica
              where anos_pratica is not null and inicio_modalidade is null';
  end if;
end $$;

alter table ginastas drop column if exists anos_pratica;
alter table ginastas drop column if exists participacoes_internacionais;

-- Não há política de UPDATE direta para os clubes: a alteração faz-se só por esta função, que verifica a permissão.
drop function if exists atualizar_ficha_ginasta(integer, text, text, date, text, text, integer, integer, integer, integer, text);
drop function if exists atualizar_ficha_ginasta(integer, text, text, date, text, text, integer, integer, integer, integer, integer, integer, text);

create or replace function atualizar_ficha_ginasta(
  p_id                       integer,
  p_nome                     text,
  p_genero                   text,
  p_data_nascimento          date    default null,
  p_numero_filiado           text    default null,
  p_licenca_fig              text    default null,
  p_inicio_modalidade        integer default null,
  p_participacoes_cmgi       integer default null,
  p_participacoes_ce         integer default null,
  p_participacoes_cm         integer default null,
  p_participacoes_distritais integer default null,
  p_participacoes_nacionais  integer default null,
  p_observacoes              text    default null,
  p_primeiro_nome            text    default null,
  p_ultimo_nome              text    default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (
    select 1
    from perfis p
    join ginastas g on g.id = p_id
    where p.user_id = auth.uid()
      and (p.papel = 'admin' or p.clube = g.clube)
  ) then
    raise exception 'Sem permissão para alterar este ginasta.';
  end if;

  if p_nome is null or btrim(p_nome) = '' then
    raise exception 'O nome é obrigatório.';
  end if;

  if p_genero not in ('Feminino', 'Masculino') then
    raise exception 'Género inválido.';
  end if;

  if p_inicio_modalidade is not null
     and (p_inicio_modalidade < 1950 or p_inicio_modalidade > extract(year from current_date)) then
    raise exception 'O ano de início na modalidade tem de estar entre 1950 e %.', extract(year from current_date)::int;
  end if;

  if coalesce(p_participacoes_cmgi, 0) < 0
     or coalesce(p_participacoes_ce, 0) < 0
     or coalesce(p_participacoes_cm, 0) < 0
     or coalesce(p_participacoes_distritais, 0) < 0
     or coalesce(p_participacoes_nacionais, 0) < 0 then
    raise exception 'As participações não podem ser negativas.';
  end if;

  update ginastas
     set nome                       = btrim(p_nome),
         genero                     = p_genero,
         data_nascimento            = p_data_nascimento,
         numero_filiado             = nullif(btrim(p_numero_filiado), ''),
         licenca_fig                = nullif(btrim(p_licenca_fig), ''),
         inicio_modalidade          = p_inicio_modalidade,
         participacoes_cmgi         = p_participacoes_cmgi,
         participacoes_ce           = p_participacoes_ce,
         participacoes_cm           = p_participacoes_cm,
         participacoes_distritais   = p_participacoes_distritais,
         participacoes_nacionais    = p_participacoes_nacionais,
         observacoes                = nullif(btrim(p_observacoes), ''),
         primeiro_nome              = coalesce(nullif(btrim(p_primeiro_nome), ''), regexp_replace(btrim(p_nome), '\s.*$', '')),
         ultimo_nome                = coalesce(nullif(btrim(p_ultimo_nome), ''), regexp_replace(btrim(p_nome), '^.*\s', ''))
   where id = p_id;
end;
$$;

revoke execute on function atualizar_ficha_ginasta(integer, text, text, date, text, text, integer, integer, integer, integer, integer, integer, text, text, text) from public;
grant execute on function atualizar_ficha_ginasta(integer, text, text, date, text, text, integer, integer, integer, integer, integer, integer, text, text, text) to authenticated;

-- Propostas de novo ginasta: levam os mesmos dados pessoais da ficha, todos obrigatórios.
-- As propostas antigas (sem estes campos) continuam válidas; só as novas são exigidas.
alter table propostas
  add column if not exists primeiro_nome text,
  add column if not exists ultimo_nome text,
  add column if not exists numero_filiado text,
  add column if not exists licenca_fig text,
  add column if not exists inicio_modalidade integer
    check (inicio_modalidade is null or inicio_modalidade between 1950 and 2100),
  add column if not exists participacoes_cmgi integer
    check (participacoes_cmgi is null or participacoes_cmgi >= 0),
  add column if not exists participacoes_ce integer
    check (participacoes_ce is null or participacoes_ce >= 0),
  add column if not exists participacoes_cm integer
    check (participacoes_cm is null or participacoes_cm >= 0);

-- Propostas já enviadas: o 1.º e o último nome derivam-se do nome completo.
update propostas
   set primeiro_nome = regexp_replace(btrim(nome), '\s.*$', ''),
       ultimo_nome   = regexp_replace(btrim(nome), '^.*\s', '')
 where tipo = 'novo_ginasta' and (primeiro_nome is null or ultimo_nome is null);

-- Clube cria propostas só para o seu clube, sempre como pendentes.
-- Novo ginasta: exige os dados pessoais. Retirada: só para uma inscrição existente desse clube.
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
        and participacoes_cm is not null)
      or (tipo = 'retirada'
        and exists (select 1 from ginastas g
                    join inscricoes i on i.ginasta_id = g.id
                    where g.id = propostas.ginasta_id
                      and g.clube = propostas.clube
                      and i.modalidade = propostas.modalidade))
    )
  );

-- Aceitar uma proposta de novo ginasta copia também os dados pessoais para a ficha.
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
