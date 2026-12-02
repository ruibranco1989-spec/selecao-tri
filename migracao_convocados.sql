-- Convocados aos encontros da agenda: ginastas aceites ou propostos da Seleção Territorial.
-- Só o selecionador convoca e retira, e só em eventos do tipo Encontro ou Prova.
-- Quem pode ver a inscrição de uma ginasta pode ver que foi convocada.

create table if not exists convocados_agenda (
  evento_id    bigint      not null references eventos_agenda (id) on delete cascade,
  inscricao_id bigint      not null references inscricoes (id) on delete cascade,
  criado_por   uuid        not null default auth.uid() references auth.users (id),
  criado_em    timestamptz not null default now(),
  primary key (evento_id, inscricao_id)
);

alter table convocados_agenda enable row level security;

drop policy if exists "convocados: leitura" on convocados_agenda;
create policy "convocados: leitura"
  on convocados_agenda for select
  to authenticated
  using (exists (select 1 from inscricoes i where i.id = convocados_agenda.inscricao_id));

drop policy if exists "convocados: convocar pelo selecionador" on convocados_agenda;
create policy "convocados: convocar pelo selecionador"
  on convocados_agenda for insert
  to authenticated
  with check (
    criado_por = auth.uid()
    and exists (select 1 from perfis p where p.user_id = auth.uid() and p.papel = 'admin')
    and exists (select 1 from eventos_agenda e where e.id = evento_id and e.tipo in ('Encontro', 'Prova'))
  );

drop policy if exists "convocados: retirar pelo selecionador" on convocados_agenda;
create policy "convocados: retirar pelo selecionador"
  on convocados_agenda for delete
  to authenticated
  using (exists (select 1 from perfis p where p.user_id = auth.uid() and p.papel = 'admin'));
