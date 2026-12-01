-- Clubes: morada e posição no mapa do distrito de Leiria.
-- Só o selecionador altera a morada e a posição; nome e código continuam fixos.

alter table clubes add column if not exists morada text
  check (morada is null or char_length(morada) <= 200);
alter table clubes add column if not exists latitude double precision
  check (latitude is null or latitude between -90 and 90);
alter table clubes add column if not exists longitude double precision
  check (longitude is null or longitude between -180 and 180);

-- Permissões de alteração: apenas estas três colunas, e só pelo selecionador (regra abaixo).
revoke update on clubes from authenticated;
grant update (morada, latitude, longitude) on clubes to authenticated;

drop policy if exists "clubes: alteração pelo selecionador" on clubes;
create policy "clubes: alteração pelo selecionador"
  on clubes for update
  to authenticated
  using (exists (select 1 from perfis p where p.user_id = auth.uid() and p.papel = 'admin'))
  with check (exists (select 1 from perfis p where p.user_id = auth.uid() and p.papel = 'admin'));
