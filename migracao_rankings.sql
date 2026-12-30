-- Rankings: a melhor marca de cada ginasta aceite, por disciplina, em cada ranking.
-- Quem vê o quê: TT, Dirigente e clubes veem o ranking completo; o SN, só o da sua disciplina.
-- É security definer porque os clubes não podem ler as fichas nem os resultados dos outros clubes:
-- daqui só recebem nome, clube, género, escalão e a melhor marca. O lugar é calculado na página.
-- Cálculo: os resultados vêm da tabela resultados (coluna rotinas), por isso atualiza-se sozinho.
-- Pode correr-se mais do que uma vez.
-- Precisa da coluna resultados.ano (migracao_ano_resultados.sql).
--
-- Chaves: S3 (ranking geral: soma das 3 melhores Q1, no máximo uma por prova), Q1 (soma das duas rotinas), R1 e R2 (melhor 1.ª e 2.ª rotina), Q2, F1 (final), F2 (Final 2 do DMT),
--   D (dificuldade), T (tempo de voo), H (deslocamento horizontal), E (execução), P (pontos por classificação).
-- S3, Q1, R1 e R2 só contam provas em que as duas rotinas somam e, no TRI, com tempo de voo medido:
--   na Taça de Portugal, por exemplo, conta só a melhor rotina, e as notas não se comparam.
-- S3: quem tem menos de 3 provas soma as que tem.
--   Em evento vai uma linha por prova: «85,11 Nome da prova»; em P, «85,5 7.º/71 Nome da prova».
--   S3D e S3T (só no DMT) desempatam: a maior dificuldade numa rotina das provas somadas e, depois, a soma
--   das dificuldades dessas provas.
-- P = 100 × (participantes − lugar + 1) ÷ (participantes + 5), somando as 3 melhores provas. O lugar é o
--   da última fase a que o ginasta chegou; os participantes são os da qualificação.

create or replace function rankings(p_modalidade text)
returns table (
  ginasta_id integer, nome text, clube text, genero text, escalao text,
  chave text, valor numeric, evento text, resultado_id integer
)
language sql stable security definer set search_path = public as $$
  with aceites as (
    select g.id, g.nome, g.clube, g.genero, i.escalao
    from inscricoes i
    join ginastas g on g.id = i.ginasta_id
    where i.modalidade = p_modalidade
      and (i.confirmado_em is not null or i.nivel_confirmado is not null)
  ),
  res as (
    select r.*
    from resultados r
    join aceites a on a.id = r.ginasta_id
    where r.modalidade = p_modalidade and r.estado is distinct from 'dns'
      and r.ano = 2026 -- a época dos rankings; resultados de outros anos só aparecem na ficha
  ),
  rot as (
    select r.id, r.ginasta_id, r.evento, x.ordem,
           (x.j ->> 'e')::numeric e, (x.j ->> 'd')::numeric d, (x.j ->> 'h')::numeric h,
           (x.j ->> 't')::numeric t, (x.j ->> 'n')::numeric n
    from res r
    cross join lateral jsonb_array_elements(coalesce(r.rotinas, '[]'::jsonb)) with ordinality x(j, ordem)
  ),
  -- Qualificações em que a pontuação é a soma de duas rotinas comparáveis
  somadas as (
    select r.id
    from res r
    join rot on rot.id = r.id
    where r.fase = 'Qualificação' and r.pontuacao is not null
    group by r.id, r.pontuacao
    having count(*) = 2
      and abs(sum(rot.n) - r.pontuacao) < 0.011
      and (p_modalidade <> 'TRI' or count(rot.t) = 2)
  ),
  -- Última fase com classificação em cada prova, e quantos começaram a qualificação
  lugares as (
    select distinct on (r.ginasta_id, r.evento)
           r.ginasta_id, r.evento, r.classificacao lugar, q.participantes total
    from res r
    join lateral (
      select max(q.participantes) participantes
      from res q
      where q.ginasta_id = r.ginasta_id and q.evento = r.evento
        and q.categoria is not distinct from r.categoria and q.fase = 'Qualificação'
    ) q on q.participantes is not null
    where r.classificacao is not null
      and r.fase in ('Qualificação', 'Qualificação 2', 'Final', 'Final 1', 'Final 2')
    order by r.ginasta_id, r.evento,
      case r.fase when 'Final 2' then 4 when 'Final' then 3 when 'Final 1' then 3 when 'Qualificação 2' then 2 else 1 end desc
  ),
  pontos as (
    select l.*, 100.0 * (l.total - l.lugar + 1) / (l.total + 5) valor,
           row_number() over (partition by l.ginasta_id
             order by (l.total - l.lugar + 1)::numeric / (l.total + 5) desc, l.evento) n
    from lugares l
  ),
  -- As melhores Q1 de cada ginasta, uma por prova
  q1_provas as (
    select x.*, row_number() over (partition by x.ginasta_id
             order by x.pontuacao desc, x.d_max desc nulls last, x.d_soma desc nulls last, x.evento) n
    from (
      select distinct on (r.ginasta_id, r.evento) r.ginasta_id, r.evento, r.pontuacao, d.d_max, d.d_soma
      from res r
      join somadas s on s.id = r.id
      cross join lateral (select max(rot.d) d_max, sum(rot.d) d_soma from rot where rot.id = r.id) d
      order by r.ginasta_id, r.evento, r.pontuacao desc, d.d_max desc nulls last, d.d_soma desc nulls last
    ) x
  ),
  marcas as (
    select r.ginasta_id, 'Q1' chave, r.pontuacao valor, r.evento, r.id resultado_id from res r join somadas s on s.id = r.id
    union all
    select x.ginasta_id, 'R' || x.ordem, x.n, x.evento, x.id from rot x join somadas s on s.id = x.id
    union all
    select r.ginasta_id,
           case r.fase when 'Qualificação 2' then 'Q2' when 'Final 2' then 'F2' else 'F1' end,
           r.pontuacao, r.evento, r.id
    from res r
    where r.fase in ('Qualificação 2', 'Final', 'Final 1', 'Final 2') and r.pontuacao is not null
    union all
    select x.ginasta_id, m.chave, m.valor, x.evento, x.id
    from rot x
    -- Execução de 20,0 é a máxima possível: no Sporttech só aparece por erro de registo.
    cross join lateral (values ('D', x.d), ('T', x.t), ('H', x.h), ('E', case when x.e < 20 then x.e end)) m(chave, valor)
    where m.valor is not null
  ),
  melhores as (
    select distinct on (m.ginasta_id, m.chave) m.*
    from marcas m
    order by m.ginasta_id, m.chave, m.valor desc, m.evento, m.resultado_id
  ),
  todas as (
    select * from melhores
    union all
    select p.ginasta_id, 'P', round(sum(p.valor), 1),
           string_agg(replace(round(p.valor, 1)::text, '.', ',') || ' ' || p.lugar || '.º/' || p.total || ' ' || p.evento, E'\n' order by p.n), null
    from pontos p
    where p.n <= 3
    group by p.ginasta_id
    union all
    select q.ginasta_id, 'S3', sum(q.pontuacao),
           string_agg(replace(round(q.pontuacao, 2)::text, '.', ',') || ' ' || q.evento, E'\n' order by q.n), null
    from q1_provas q
    where q.n <= 3
    group by q.ginasta_id
    union all
    select q.ginasta_id, m.chave, m.valor, null, null
    from (
      select ginasta_id, max(d_max) d_max, sum(d_soma) d_soma from q1_provas where n <= 3 group by ginasta_id
    ) q
    cross join lateral (values ('S3D', q.d_max), ('S3T', q.d_soma)) m(chave, valor)
    where p_modalidade = 'DMT' and m.valor is not null
  )
  -- Ginastas sem nenhuma marca saem com chave a null, para a página os poder indicar.
  select a.id, a.nome, a.clube, a.genero, a.escalao, t.chave, t.valor, t.evento, t.resultado_id
  from aceites a
  left join todas t on t.ginasta_id = a.id
  where exists (
    select 1 from perfis p
    where p.user_id = auth.uid()
      and (p.papel in ('admin', 'dirigente', 'clube') or (p.papel = 'sn' and p.modalidade = p_modalidade))
  )
$$;

revoke all on function rankings(text) from public, anon;
grant execute on function rankings(text) to authenticated;
