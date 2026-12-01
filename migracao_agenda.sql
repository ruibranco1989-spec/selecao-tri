-- Agenda: eventos da Seleção Territorial (prova, encontro, reunião ou visita).
-- Só o selecionador cria, altera e apaga eventos; todos os utilizadores com sessão iniciada os podem ver.

create table if not exists eventos_agenda (
  id          bigint generated always as identity primary key,
  data        date        not null,
  hora        time        not null,
  tipo        text        not null check (tipo in ('Prova', 'Encontro', 'Reunião', 'Visita')),
  local       text        not null check (length(trim(local)) > 0 and char_length(local) <= 120),
  criado_por  uuid        not null default auth.uid() references auth.users (id),
  criado_em   timestamptz not null default now()
);

create index if not exists eventos_agenda_data_idx on eventos_agenda (data, hora);

alter table eventos_agenda enable row level security;

drop policy if exists "eventos: leitura" on eventos_agenda;
create policy "eventos: leitura"
  on eventos_agenda for select
  to authenticated
  using (true);

drop policy if exists "eventos: criação pelo selecionador" on eventos_agenda;
create policy "eventos: criação pelo selecionador"
  on eventos_agenda for insert
  to authenticated
  with check (
    criado_por = auth.uid()
    and exists (select 1 from perfis p where p.user_id = auth.uid() and p.papel = 'admin')
  );

drop policy if exists "eventos: alteração pelo selecionador" on eventos_agenda;
create policy "eventos: alteração pelo selecionador"
  on eventos_agenda for update
  to authenticated
  using (exists (select 1 from perfis p where p.user_id = auth.uid() and p.papel = 'admin'))
  with check (exists (select 1 from perfis p where p.user_id = auth.uid() and p.papel = 'admin'));

drop policy if exists "eventos: apagar pelo selecionador" on eventos_agenda;
create policy "eventos: apagar pelo selecionador"
  on eventos_agenda for delete
  to authenticated
  using (exists (select 1 from perfis p where p.user_id = auth.uid() and p.papel = 'admin'));
