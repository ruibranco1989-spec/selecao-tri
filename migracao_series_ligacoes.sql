-- Mais séries e mais ligações por convocatória (ajuste à fase 4).
--   Séries: de 1 a 10 por ginasta (antes só 1 e 2), cada uma com até 10 elementos.
--   Ligações: de 1 a 20 por ginasta (antes até 4), cada uma com 2 a 4 elementos.
--   As observações por série acompanham o novo limite.
-- Pode correr-se mais de uma vez.

alter table series drop constraint if exists series_numero_check;
alter table series add constraint series_numero_check check (numero between 1 and 10);

alter table observacoes drop constraint if exists observacoes_serie_numero_check;
alter table observacoes add constraint observacoes_serie_numero_check check (serie_numero between 1 and 10);

alter table ligacoes drop constraint if exists ligacoes_numero_check;
alter table ligacoes add constraint ligacoes_numero_check check (numero between 1 and 20);

-- Guarda uma série inteira (da 1 à 10). p_elementos tem uma posição por índice, de 1 a 10;
-- uma posição nula fica vazia. Substitui o que lá estava. Só o selecionador ou o clube do ginasta.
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
  if p_numero is null or p_numero not between 1 and 10 then
    raise exception 'A série tem de ser da 1 à 10.';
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

-- Guarda uma ligação inteira (da 1 à 20). p_elementos: até 4 elementos seguidos; nulos são ignorados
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
  if p_numero is null or p_numero not between 1 and 20 then
    raise exception 'A ligação tem de ser da 1 à 20.';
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
