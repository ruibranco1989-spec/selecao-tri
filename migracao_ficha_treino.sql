-- Ficha de treino do encontro (fase 4).
--   1. Dificuldade de cada elemento do catálogo, calculada pelo Código de Pontuação FIG 2025-2028
--      a partir do código do elemento. O selecionador pode corrigir qualquer valor.
--   2. Ligações de cada convocatória (até 4, de 2 a 4 elementos), preenchidas pelo treinador do clube
--      ou pelo selecionador, como as séries.
--   3. «Dificuldades encontradas»: texto livre dos treinadores em cada convocatória.
-- Pode correr-se mais de uma vez.

-- 1. Dificuldade ------------------------------------------------------------------------------

alter table elementos_tecnicos add column if not exists dificuldade numeric(3, 1)
  check (dificuldade is null or (dificuldade >= 0 and dificuldade < 10));

-- Valor FIG de um elemento escrito na notação numérica (ex.: «8 - 1 <», «4 1 /», «12 - - 1 o»).
--   quartos de mortal (o primeiro número), meias piruetas (um algarismo por mortal; «-» = 0)
--   e a posição no fim (o / 0 engrupado, < encarpado, / esticado).
-- Regras (CoP 2025-2028, 17.1): ¼ de mortal 0,1; mortal 0,5; duplo 1,0; triplo 1,6; ½ pirueta 0,1;
-- mortal simples sem pirueta encarpado/esticado +0,1; múltiplos encarpados/esticados +0,1 por mortal;
-- duplo para trás +0,1, triplo para trás +0,2; duplo com mais de 2 piruetas +0,1 por ½ a mais;
-- triplo com mais de 1 pirueta +0,2 por ½ a mais. Devolve null quando o código não é numérico.
create or replace function dificuldade_fig(p_codigo text, p_direcao text)
returns numeric
language plpgsql
immutable
set search_path = public
as $$
declare
  txt text;
  quartos integer;
  resto text;
  simbolos text[];
  mortais integer;
  n_piruetas integer;
  meias integer := 0;
  posicao text := null;
  base numeric;
  valor numeric;
  i integer;
begin
  if p_codigo is null then
    return null;
  end if;
  txt := translate(p_codigo, '–—', '--');
  if txt !~ '^\s*[1-9]' then
    return null;
  end if;
  -- Os quartos vêm primeiro: 10 a 16 têm dois algarismos; senão é um só («41/» = 4 quartos e ½ pirueta).
  quartos := substring(txt from '^\s*(1[0-6]|[1-9])')::integer;
  resto := regexp_replace(substring(txt from '^\s*(?:1[0-6]|[1-9])(.*)$'), '\s', '', 'g');
  if resto !~ '^[-0-9oO</]*$' or quartos < 1 or quartos > 16 then
    return null;
  end if;
  simbolos := regexp_split_to_array(resto, '');
  if resto = '' then
    simbolos := '{}';
  end if;

  mortais := quartos / 4;
  n_piruetas := greatest(1, ceil(quartos / 4.0)::integer);
  for i in 1 .. coalesce(array_length(simbolos, 1), 0) loop
    if i <= n_piruetas and simbolos[i] ~ '^[-0-9]$' then
      if simbolos[i] ~ '^[0-9]$' then
        meias := meias + simbolos[i]::integer;
      end if;
    elsif i = array_length(simbolos, 1) and simbolos[i] in ('o', 'O', '0', '<', '/') then
      posicao := case simbolos[i] when '<' then 'encarpado' when '/' then 'esticado' else 'engrupado' end;
    else
      return null;
    end if;
  end loop;

  base := case
    when quartos < 4 then 0.1 * quartos
    when quartos < 8 then 0.5 + 0.1 * (quartos - 4)
    when quartos < 12 then 1.0 + 0.1 * (quartos - 8)
    when quartos < 16 then 1.6 + 0.1 * (quartos - 12)
    else 2.2
  end;
  valor := base + 0.1 * meias;

  if posicao in ('encarpado', 'esticado') then
    if quartos between 4 and 7 and meias = 0 then
      valor := valor + 0.1;
    elsif mortais >= 2 then
      valor := valor + 0.1 * mortais;
    end if;
  end if;
  if p_direcao = 'tras' and mortais = 2 then
    valor := valor + 0.1;
  elsif p_direcao = 'tras' and mortais = 3 then
    valor := valor + 0.2;
  end if;
  if mortais = 2 and meias > 4 then
    valor := valor + 0.1 * (meias - 4);
  elsif mortais = 3 and meias > 2 then
    valor := valor + 0.2 * (meias - 2);
  end if;
  return round(valor, 1);
end;
$$;

-- Preenche só os que ainda não têm valor, para não apagar correções do selecionador.
update elementos_tecnicos
set dificuldade = dificuldade_fig(codigo, direcao)
where dificuldade is null;

-- O selecionador corrige (ou apaga, com null) a dificuldade de um elemento.
create or replace function definir_dificuldade(p_elemento_id integer, p_valor numeric)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode alterar a dificuldade dos elementos.';
  end if;
  if p_valor is not null and (p_valor < 0 or p_valor >= 10) then
    raise exception 'A dificuldade tem de estar entre 0 e 9,9.';
  end if;
  update elementos_tecnicos set dificuldade = round(p_valor, 1) where id = p_elemento_id;
  if not found then
    raise exception 'Elemento não encontrado.';
  end if;
end;
$$;

revoke execute on function definir_dificuldade(integer, numeric) from public, anon;
grant execute on function definir_dificuldade(integer, numeric) to authenticated;

-- 2. Ligações ---------------------------------------------------------------------------------

create table if not exists ligacoes (
  convocatoria_id bigint   not null references convocatorias(id) on delete cascade,
  numero          smallint not null check (numero between 1 and 4),
  posicao         smallint not null check (posicao between 1 and 4),
  elemento_id     integer  not null references elementos_tecnicos(id),
  primary key (convocatoria_id, numero, posicao)
);

alter table ligacoes enable row level security;

-- Seguem a visibilidade da convocatória, como as séries.
drop policy if exists "ligacoes: ver" on ligacoes;
create policy "ligacoes: ver" on ligacoes for select to authenticated
  using (exists (select 1 from convocatorias c where c.id = ligacoes.convocatoria_id));

revoke insert, update, delete on ligacoes from authenticated, anon;
revoke all on ligacoes from anon;
grant select on ligacoes to authenticated;

-- Guarda uma ligação inteira (1 a 4). p_elementos: até 4 elementos seguidos; nulos são ignorados
-- e os restantes ficam encostados ao início. Vazia apaga a ligação; com um só elemento é recusada.
create or replace function guardar_ligacao(p_convocatoria_id bigint, p_numero smallint, p_elementos integer[])
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  g_clube text;
  eh_admin boolean;
  eh_clube boolean;
  ids integer[];
  i integer;
begin
  if p_numero is null or p_numero not between 1 and 4 then
    raise exception 'A ligação tem de ser da 1 à 4.';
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
    raise exception 'Sem permissão para preencher as ligações deste ginasta.';
  end if;

  ids := array(select x from unnest(coalesce(p_elementos, '{}')) with ordinality u(x, n) where x is not null order by n);
  if coalesce(array_length(ids, 1), 0) > 4 then
    raise exception 'Uma ligação tem no máximo 4 elementos.';
  end if;
  if coalesce(array_length(ids, 1), 0) = 1 then
    raise exception 'Uma ligação tem pelo menos 2 elementos.';
  end if;

  delete from ligacoes where convocatoria_id = p_convocatoria_id and numero = p_numero;
  for i in 1 .. coalesce(array_length(ids, 1), 0) loop
    insert into ligacoes (convocatoria_id, numero, posicao, elemento_id)
    values (p_convocatoria_id, p_numero, i, ids[i]);
  end loop;
end;
$$;

revoke execute on function guardar_ligacao(bigint, smallint, integer[]) from public, anon;
grant execute on function guardar_ligacao(bigint, smallint, integer[]) to authenticated;

-- 3. Dificuldades encontradas ------------------------------------------------------------------

alter table convocatorias add column if not exists dificuldades_encontradas text;

-- Texto livre dos treinadores (o clube do ginasta) ou do selecionador. Vazio apaga.
create or replace function guardar_dificuldades_encontradas(p_convocatoria_id bigint, p_texto text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  g_clube text;
begin
  select g.clube into g_clube
  from convocatorias c join ginastas g on g.id = c.ginasta_id
  where c.id = p_convocatoria_id;
  if not found then
    raise exception 'Convocatória não encontrada.';
  end if;

  if not exists (select 1 from perfis where user_id = auth.uid()
                 and (papel = 'admin' or (papel = 'clube' and clube = g_clube))) then
    raise exception 'Sem permissão para escrever as dificuldades deste ginasta.';
  end if;
  if length(coalesce(p_texto, '')) > 4000 then
    raise exception 'O texto tem no máximo 4000 caracteres.';
  end if;

  update convocatorias
  set dificuldades_encontradas = nullif(btrim(coalesce(p_texto, '')), '')
  where id = p_convocatoria_id;
end;
$$;

revoke execute on function guardar_dificuldades_encontradas(bigint, text) from public, anon;
grant execute on function guardar_dificuldades_encontradas(bigint, text) to authenticated;
