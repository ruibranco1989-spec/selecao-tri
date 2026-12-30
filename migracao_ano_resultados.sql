-- Ano da prova em cada resultado. As fichas podem ter resultados de CMGI e de Campeonatos da Europa
-- de qualquer ano; os rankings só contam os de 2026 (ver migracao_rankings.sql, a correr a seguir).
-- Sem valor por omissão, para que cada resultado novo indique o ano. Pode correr-se mais do que uma vez.

alter table resultados add column if not exists ano integer;
update resultados set ano = 2026 where ano is null;
alter table resultados alter column ano set not null;
