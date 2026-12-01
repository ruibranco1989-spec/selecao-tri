-- Migração: Proposto / Aceite também no trampolim (TRI)
-- No DMT, o estado vem do nível (nivel_proposto / nivel_confirmado).
-- No TRI não há nível: a inscrição nasce Proposta (proposto_em) e fica Aceite
-- quando o selecionador a aceita (confirmado_em). Também os novos ginastas propostos
-- pelos clubes entram sempre como Proposto. Correr uma vez no SQL Editor, depois das
-- migrações anteriores (incluindo migracao_propostas.sql).

-- 1. Regras de escrita: o clube não pode aceitar; o TRI regista a proposta ao entrar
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
    if new.nivel_confirmado is distinct from old.nivel_confirmado then
      new.confirmado_em := now();
      new.confirmado_por := auth.uid();
    end if;
  end if;
  return new;
end;
$$;

-- 2. Aceitar ou retirar a aceitação de uma inscrição de trampolim (só o selecionador)
create or replace function definir_aceite_inscricao(p_id integer, p_aceite boolean)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_modalidade text;
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode aceitar inscrições.';
  end if;
  if p_aceite is null then
    raise exception 'Indique se a inscrição é aceite ou retirada.';
  end if;

  select modalidade into v_modalidade from inscricoes where id = p_id;
  if not found then
    raise exception 'Inscrição não encontrada.';
  end if;
  if v_modalidade <> 'TRI' then
    raise exception 'No DMT a aceitação faz-se pelo nível.';
  end if;

  update inscricoes
    set confirmado_em  = case when p_aceite then now() end,
        confirmado_por = case when p_aceite then auth.uid() end
    where id = p_id;
end;
$$;

revoke execute on function definir_aceite_inscricao(integer, boolean) from public;
grant execute on function definir_aceite_inscricao(integer, boolean) to authenticated;
