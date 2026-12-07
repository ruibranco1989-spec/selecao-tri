-- Testes da migração da ficha de treino (fase 4). Corre-se sobre a base com as migrações anteriores.
\set ON_ERROR_STOP 1
set client_min_messages = warning;

create temp table resultados (n serial, nome text, ok boolean);
grant all on resultados to authenticated;
grant all on sequence resultados_n_seq to authenticated;

create or replace function pg_temp.espera_erro(sql text, contem text) returns boolean language plpgsql as $$
begin
  execute sql;
  return false;
exception when others then
  return position(contem in sqlerrm) > 0;
end $$;

-- Dados
insert into auth.users values ('00000000-0000-0000-0000-00000000000a'), ('00000000-0000-0000-0000-00000000000b'), ('00000000-0000-0000-0000-00000000000c');
insert into perfis values ('00000000-0000-0000-0000-00000000000a', 'admin', null),
                          ('00000000-0000-0000-0000-00000000000b', 'clube', 'TCL'),
                          ('00000000-0000-0000-0000-00000000000c', 'clube', 'ADL');
insert into ginastas (id, nome, clube) values (1, 'ANA Teste', 'TCL'), (2, 'RUI Outro', 'ADL');
insert into inscricoes (ginasta_id, modalidade, escalao) values (1, 'TRI', 'Juvenis'), (2, 'TRI', 'Seniores');

set app.uid = '00000000-0000-0000-0000-00000000000a';
set role authenticated;
select criar_encontro('Encontro T', '2026-12-26', 'Leiria') as enc \gset
select convocar_ginastas(:enc, array[1, 2]);
reset role;
select id as conv1 from convocatorias where ginasta_id = 1 \gset
select id as conv2 from convocatorias where ginasta_id = 2 \gset
select id as e1 from elementos_tecnicos where codigo = '8 - 1 0' \gset
select id as e2 from elementos_tecnicos where codigo = '8- - o' \gset
select id as e3 from elementos_tecnicos where codigo = '4 1 /' \gset

-- 1. Dificuldade calculada
insert into resultados (nome, ok) values
  ('8-1 o = 1,1', dificuldade_fig('8 - 1 o', 'frente') = 1.1),
  ('8-- o para trás = 1,1', dificuldade_fig('8- - o', 'tras') = 1.1),
  ('8-1 < = 1,3', dificuldade_fig('8 - 1 <', 'frente') = 1.3),
  ('4-< = 0,6', dificuldade_fig('4 - <', 'frente') = 0.6),
  ('4-o = 0,5', dificuldade_fig('4 - o', 'tras') = 0.5),
  ('41 / = 0,6', dificuldade_fig('41 /', 'frente') = 0.6),
  ('42 = 0,7', dificuldade_fig('42', 'frente') = 0.7),
  ('43 = 0,8', dificuldade_fig('43', 'frente') = 0.8),
  ('3-/ = 0,3', dificuldade_fig('3 - /', 'frente') = 0.3),
  ('8 3 5 / = 2,5', dificuldade_fig('8 3 5 /', 'tras') = 2.5),
  ('12 - - 1 o = 1,7', dificuldade_fig('12 - - 1 o', 'frente') = 1.7),
  ('traço longo aceite', dificuldade_fig('12 – 2 1 o', 'frente') = 2.1),
  ('código em texto = null', dificuldade_fig('Ball out', 'frente') is null),
  ('½ = null', dificuldade_fig('½ pra picket', 'tras') is null),
  ('catálogo preenchido', (select count(*) from elementos_tecnicos where dificuldade is not null) >= 45);

-- O selecionador corrige; o clube não
set role authenticated;
set app.uid = '00000000-0000-0000-0000-00000000000a';
select definir_dificuldade(:e1, 1.5);
insert into resultados (nome, ok) values ('admin corrige', (select dificuldade from elementos_tecnicos where id = :e1) = 1.5);
select definir_dificuldade(:e1, null);
insert into resultados (nome, ok) values ('admin apaga', (select dificuldade from elementos_tecnicos where id = :e1) is null);
insert into resultados (nome, ok) values ('valor fora de limite', pg_temp.espera_erro(format('select definir_dificuldade(%s, 12)', :e1), 'entre 0 e 9,9'));
set app.uid = '00000000-0000-0000-0000-00000000000b';
insert into resultados (nome, ok) values ('clube não corrige', pg_temp.espera_erro(format('select definir_dificuldade(%s, 1)', :e1), 'Só o selecionador'));
insert into resultados (nome, ok) values ('sem update direto', pg_temp.espera_erro(format('update elementos_tecnicos set dificuldade = 1 where id = %s', :e1), 'permission denied'));
reset role;
update elementos_tecnicos set dificuldade = dificuldade_fig(codigo, direcao) where id = :e1;
-- Correr a migração de novo não apaga correções
update elementos_tecnicos set dificuldade = 1.5 where id = :e1;
\i /home/user/selecao-tri/migracao_ficha_treino.sql
set client_min_messages = warning;
insert into resultados (nome, ok) values ('migração repetida mantém correção', (select dificuldade from elementos_tecnicos where id = :e1) = 1.5);

-- 2. Ligações
set role authenticated;
set app.uid = '00000000-0000-0000-0000-00000000000b';
select guardar_ligacao(:conv1, 1::smallint, array[:e1, null, :e2, :e3]);
insert into resultados (nome, ok) values
  ('clube guarda ligação encostada', (select array_agg(elemento_id order by posicao) from ligacoes where convocatoria_id = :conv1 and numero = 1) = array[:e1, :e2, :e3]),
  ('clube vê a ligação', (select count(*) from ligacoes where convocatoria_id = :conv1) = 3),
  ('clube não escreve noutro clube', pg_temp.espera_erro(format('select guardar_ligacao(%s, 1::smallint, array[%s, %s])', :conv2, :e1, :e2), 'Sem permissão')),
  ('um só elemento recusado', pg_temp.espera_erro(format('select guardar_ligacao(%s, 2::smallint, array[%s])', :conv1, :e1), 'pelo menos 2')),
  ('cinco elementos recusados', pg_temp.espera_erro(format('select guardar_ligacao(%s, 2::smallint, array[%s,%s,%s,%s,%s])', :conv1, :e1, :e1, :e1, :e1, :e1), 'no máximo 4')),
  ('número 5 recusado', pg_temp.espera_erro(format('select guardar_ligacao(%s, 5::smallint, array[%s, %s])', :conv1, :e1, :e2), 'da 1 à 4')),
  ('sem insert direto', pg_temp.espera_erro(format('insert into ligacoes values (%s, 2, 1, %s)', :conv1, :e1), 'permission denied'));
select guardar_ligacao(:conv1, 1::smallint, array[:e2, :e3]);
insert into resultados (nome, ok) values ('guardar substitui', (select count(*) from ligacoes where convocatoria_id = :conv1 and numero = 1) = 2);
select guardar_ligacao(:conv1, 1::smallint, '{}');
insert into resultados (nome, ok) values ('vazia apaga', (select count(*) from ligacoes where convocatoria_id = :conv1) = 0);
set app.uid = '00000000-0000-0000-0000-00000000000a';
select guardar_ligacao(:conv2, 4::smallint, array[:e1, :e2]);
set app.uid = '00000000-0000-0000-0000-00000000000b';
insert into resultados (nome, ok) values ('clube não vê ligações de outro clube', (select count(*) from ligacoes where convocatoria_id = :conv2) = 0);
set app.uid = '00000000-0000-0000-0000-00000000000c';
insert into resultados (nome, ok) values ('dono vê a ligação do selecionador', (select count(*) from ligacoes where convocatoria_id = :conv2) = 2);

-- 3. Dificuldades encontradas
set app.uid = '00000000-0000-0000-0000-00000000000b';
select guardar_dificuldades_encontradas(:conv1, '  Medo no 8-1 <  ');
insert into resultados (nome, ok) values
  ('clube escreve dificuldades', (select dificuldades_encontradas from convocatorias where id = :conv1) = 'Medo no 8-1 <'),
  ('clube não escreve noutro clube', pg_temp.espera_erro(format('select guardar_dificuldades_encontradas(%s, %L)', :conv2, 'x'), 'Sem permissão')),
  ('texto longo recusado', pg_temp.espera_erro(format('select guardar_dificuldades_encontradas(%s, %L)', :conv1, repeat('x', 4001)), '4000'));
select guardar_dificuldades_encontradas(:conv1, '   ');
insert into resultados (nome, ok) values ('vazio apaga', (select dificuldades_encontradas from convocatorias where id = :conv1) is null);
set app.uid = '00000000-0000-0000-0000-00000000000a';
select guardar_dificuldades_encontradas(:conv2, 'Nota do selecionador');
insert into resultados (nome, ok) values ('admin escreve', (select dificuldades_encontradas from convocatorias where id = :conv2) = 'Nota do selecionador');

-- Retirar a convocatória apaga as ligações
select guardar_ligacao(:conv2, 1::smallint, array[:e1, :e2]);
select retirar_convocatoria(:conv2);
reset role;
insert into resultados (nome, ok) values ('retirar apaga ligações', (select count(*) from ligacoes where convocatoria_id = :conv2) = 0);

select n, case when ok then 'ok' else 'FALHOU' end as estado, nome from resultados order by n;
select count(*) filter (where ok) || '/' || count(*) as total from resultados;
