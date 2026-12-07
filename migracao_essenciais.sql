-- Elementos essenciais da FGP (Plano de desenvolvimento, Trampolim 2027).
-- O «Ball out» passa a «5 - 1 o» (salto à frente): é o essencial «5 - - 1 o» do documento.
-- Mantém o id, por isso as marcas já dadas ao Ball out passam a contar para o 5 - 1 o.
-- A lista de essenciais e o cálculo da percentagem ficam na aplicação.
-- Pode correr-se mais de uma vez.

update elementos_tecnicos
set codigo = '5 - 1 o', dificuldade = dificuldade_fig('5 - 1 o', 'frente')
where nivel = 1 and direcao = 'frente' and codigo = 'Ball out'
  and not exists (select 1 from elementos_tecnicos where nivel = 1 and direcao = 'frente' and codigo = '5 - 1 o');

select id, codigo, dificuldade from elementos_tecnicos where nivel = 1 and direcao = 'frente' and codigo in ('5 - 1 o', 'Ball out');
