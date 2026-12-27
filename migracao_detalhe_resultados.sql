-- Migração: detalhe de cada resultado, rotina a rotina (DMT e TRI)
-- rotinas é uma lista com uma entrada por rotina, pela ordem em que foram executadas:
--   e = execução, d = dificuldade, h = deslocamento horizontal, t = tempo de voo,
--   p = penalização, n = nota. No DMT não há h nem t; no TRI vêm a null se não foram medidos.
-- As regras de leitura (RLS) de resultados já cobrem a coluna nova.
-- Os dados não ficam neste repositório, que é público. Pode correr-se mais do que uma vez.

alter table resultados add column if not exists rotinas jsonb
  check (rotinas is null or jsonb_typeof(rotinas) = 'array');
