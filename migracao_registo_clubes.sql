-- Registo de clubes novos.
-- Um clube sem conta cria a conta e envia um pedido. O pedido fica pendente até o selecionador aprovar.
-- Só a aprovação cria o clube (tabela clubes) e o acesso (tabela perfis); o clube nunca os cria sozinho.
-- Pode correr-se mais de uma vez, numa base nova ou numa que já tenha a versão anterior.

create table if not exists pedidos_clube (
  id            bigint generated always as identity primary key,
  user_id       uuid not null unique references auth.users(id) on delete cascade,
  utilizador    text not null check (char_length(utilizador) between 3 and 30),
  nome          text not null check (char_length(btrim(nome)) between 2 and 80),
  codigo        text not null check (codigo ~ '^[A-Za-z0-9]{2,12}$'),
  morada        text check (morada is null or char_length(morada) <= 200),
  contacto      text check (contacto is null or char_length(contacto) <= 200),
  estado        text not null default 'pendente' check (estado in ('pendente', 'aprovado', 'recusado')),
  motivo_recusa text,
  criado_em     timestamptz not null default now(),
  decidido_em   timestamptz
);

alter table pedidos_clube enable row level security;

-- Cada conta vê o seu próprio pedido (para saber se está em análise ou recusado).
drop policy if exists "pedidos clube: próprio" on pedidos_clube;
create policy "pedidos clube: próprio" on pedidos_clube
  for select to authenticated
  using (user_id = auth.uid());

-- O selecionador vê todos os pedidos.
drop policy if exists "pedidos clube: selecionador" on pedidos_clube;
create policy "pedidos clube: selecionador" on pedidos_clube
  for select to authenticated
  using (exists (select 1 from perfis p where p.user_id = auth.uid() and p.papel = 'admin'));

-- Criar pedido: só para a própria conta, sempre pendente, e só se a conta ainda não tem acesso.
drop policy if exists "pedidos clube: criar" on pedidos_clube;
create policy "pedidos clube: criar" on pedidos_clube
  for insert to authenticated
  with check (
    user_id = auth.uid()
    and estado = 'pendente'
    and decidido_em is null
    and motivo_recusa is null
    and not exists (select 1 from perfis p where p.user_id = auth.uid())
  );

-- Sem alterações nem apagamentos diretos: as decisões passam só pela função abaixo.
revoke update, delete on pedidos_clube from authenticated;

-- Decisão do selecionador. Aprovar cria o clube e o acesso da conta; recusar guarda o motivo.
drop function if exists decidir_pedido_clube(bigint, boolean, text);
create or replace function decidir_pedido_clube(p_id bigint, p_aceitar boolean, p_motivo text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  r pedidos_clube%rowtype;
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode decidir pedidos de registo.';
  end if;

  select * into r from pedidos_clube where id = p_id for update;
  if not found then
    raise exception 'Pedido não encontrado.';
  end if;
  if r.estado <> 'pendente' then
    raise exception 'Este pedido já foi decidido.';
  end if;

  if p_aceitar then
    if exists (select 1 from clubes where upper(codigo) = upper(btrim(r.codigo))) then
      raise exception 'Já existe um clube com a sigla %.', btrim(r.codigo);
    end if;
    if exists (select 1 from perfis where user_id = r.user_id) then
      raise exception 'Esta conta já tem acesso configurado.';
    end if;

    insert into clubes (codigo, nome, morada)
    values (btrim(r.codigo), btrim(r.nome), nullif(btrim(r.morada), ''));
    insert into perfis (user_id, papel, clube)
    values (r.user_id, 'clube', btrim(r.codigo));

    update pedidos_clube set estado = 'aprovado', decidido_em = now() where id = p_id;
  else
    update pedidos_clube
      set estado = 'recusado', motivo_recusa = nullif(btrim(p_motivo), ''), decidido_em = now()
      where id = p_id;
  end if;
end;
$$;

revoke execute on function decidir_pedido_clube(bigint, boolean, text) from public;
grant execute on function decidir_pedido_clube(bigint, boolean, text) to authenticated;
