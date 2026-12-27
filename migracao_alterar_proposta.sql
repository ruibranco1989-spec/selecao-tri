-- Migração: o clube altera uma proposta de novo ginasta já enviada, enquanto está pendente
-- Só pela função alterar_proposta: a tabela continua sem permissão de escrita direta.
-- alterado_em mostra ao Treinador Territorial que a proposta mudou depois de enviada.
-- Pode correr-se mais do que uma vez.

alter table propostas add column if not exists alterado_em timestamptz;

create or replace function alterar_proposta(p_id bigint, p_dados jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  p propostas%rowtype;
  d propostas%rowtype;
begin
  select * into p from propostas where id = p_id for update;
  if not found or not exists (
    select 1 from perfis where user_id = auth.uid() and papel = 'clube' and clube = p.clube
  ) then
    raise exception 'Proposta não encontrada.';
  end if;
  if p.tipo <> 'novo_ginasta' then
    raise exception 'Só se alteram propostas de novo ginasta.';
  end if;
  if p.estado <> 'pendente' then
    raise exception 'Esta proposta já foi decidida e não pode ser alterada.';
  end if;

  d := jsonb_populate_record(null::propostas, p_dados);

  -- As mesmas regras do envio de uma proposta nova
  if btrim(coalesce(d.nome, '')) = '' or d.genero is null or d.data_nascimento is null
     or btrim(coalesce(d.primeiro_nome, '')) = '' or btrim(coalesce(d.ultimo_nome, '')) = ''
     or btrim(coalesce(d.numero_filiado, '')) = '' or btrim(coalesce(d.licenca_fig, '')) = ''
     or d.inicio_modalidade is null or d.inicio_modalidade > extract(year from current_date)
     or d.participacoes_cmgi is null or d.participacoes_ce is null or d.participacoes_cm is null
     or d.modalidades is null
     or not marcas_tecnicas_validas(d.avaliacao_tecnica -> 'marcas') then
    raise exception 'Faltam dados obrigatórios na proposta.';
  end if;
  if d.foto_path is not null and split_part(d.foto_path, '/', 1) <> p.clube then
    raise exception 'Foto inválida.';
  end if;

  update propostas set
    nome = d.nome,
    genero = d.genero,
    data_nascimento = d.data_nascimento,
    observacoes = d.observacoes,
    foto_path = coalesce(d.foto_path, p.foto_path), -- sem foto nova, fica a que já estava
    modalidades = d.modalidades,
    primeiro_nome = d.primeiro_nome,
    ultimo_nome = d.ultimo_nome,
    numero_filiado = d.numero_filiado,
    licenca_fig = d.licenca_fig,
    inicio_modalidade = d.inicio_modalidade,
    participacoes_cmgi = d.participacoes_cmgi,
    participacoes_ce = d.participacoes_ce,
    participacoes_cm = d.participacoes_cm,
    avaliacao_tecnica = d.avaliacao_tecnica,
    alterado_em = now()
  where id = p_id;
end;
$$;

revoke execute on function alterar_proposta(bigint, jsonb) from public, anon;
grant execute on function alterar_proposta(bigint, jsonb) to authenticated;
