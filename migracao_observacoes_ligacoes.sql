-- Observações nas ligações: o selecionador pode escrever observações sobre uma ligação (da 1 à 20).
-- Nova coluna ligacao_numero; a função registar_observacao ganha p_ligacao_numero (opcional, no fim).
-- Pode correr-se mais de uma vez.

alter table observacoes add column if not exists ligacao_numero smallint;
alter table observacoes drop constraint if exists observacoes_ligacao_numero_check;
alter table observacoes add constraint observacoes_ligacao_numero_check check (ligacao_numero between 1 and 20);

alter table observacoes drop constraint if exists observacoes_alvo_check;
alter table observacoes add constraint observacoes_alvo_check check (alvo in ('elemento', 'serie', 'ligacao', 'geral'));

alter table observacoes drop constraint if exists observacoes_alvo_certo;
alter table observacoes add constraint observacoes_alvo_certo check (
  (alvo = 'elemento' and elemento_id is not null and serie_numero is null and ligacao_numero is null)
  or (alvo = 'serie' and serie_numero is not null and elemento_id is null and ligacao_numero is null)
  or (alvo = 'ligacao' and ligacao_numero is not null and elemento_id is null and serie_numero is null)
  or (alvo = 'geral' and elemento_id is null and serie_numero is null and ligacao_numero is null)
);

-- A versão antiga (6 argumentos) sai, para não haver duas funções com o mesmo nome a responder à aplicação.
drop function if exists registar_observacao(bigint, text, integer, smallint, text, text);

create or replace function registar_observacao(
  p_convocatoria_id bigint,
  p_alvo text,
  p_elemento_id integer,
  p_serie_numero smallint,
  p_texto text,
  p_visibilidade text,
  p_ligacao_numero smallint default null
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
  if p_alvo not in ('elemento', 'serie', 'ligacao', 'geral') then
    raise exception 'Alvo de observação desconhecido.';
  end if;
  if p_alvo = 'elemento' and (p_elemento_id is null or p_serie_numero is not null or p_ligacao_numero is not null) then
    raise exception 'A observação de um salto precisa de um elemento.';
  end if;
  if p_alvo = 'serie' and (p_serie_numero is null or p_elemento_id is not null or p_ligacao_numero is not null) then
    raise exception 'A observação de uma série precisa do número da série.';
  end if;
  if p_alvo = 'ligacao' and (p_ligacao_numero is null or p_elemento_id is not null or p_serie_numero is not null) then
    raise exception 'A observação de uma ligação precisa do número da ligação.';
  end if;
  if p_ligacao_numero is not null and p_ligacao_numero not between 1 and 20 then
    raise exception 'A ligação tem de ser da 1 à 20.';
  end if;
  if p_alvo = 'geral' and (p_elemento_id is not null or p_serie_numero is not null or p_ligacao_numero is not null) then
    raise exception 'A observação geral não leva elemento, série nem ligação.';
  end if;
  if p_elemento_id is not null and not exists (select 1 from elementos_tecnicos where id = p_elemento_id) then
    raise exception 'Elemento não encontrado.';
  end if;

  insert into observacoes (convocatoria_id, alvo, elemento_id, serie_numero, ligacao_numero, texto, visibilidade, autor)
  values (p_convocatoria_id, p_alvo, p_elemento_id, p_serie_numero, p_ligacao_numero, btrim(p_texto), p_visibilidade, auth.uid())
  returning id into novo_id;

  return novo_id;
end;
$$;

revoke execute on function registar_observacao(bigint, text, integer, smallint, text, text, smallint) from public, anon;
grant execute on function registar_observacao(bigint, text, integer, smallint, text, text, smallint) to authenticated;
