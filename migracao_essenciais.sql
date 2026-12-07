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

-- Escalões do trampolim (idade a 31/12 do ano em que a época termina; a época vai de setembro a agosto).
-- Infantis: divisão única. Iniciados a Seniores: Base e 1.ª Divisão. Elite Juniores (13-16) e Elite Seniores (17+).
update escaloes set idade_min = 11, idade_max = 12 where modalidade = 'TRI' and nome = 'Iniciados';
update escaloes set idade_min = 13, idade_max = 14 where modalidade = 'TRI' and nome = 'Juvenis';
update escaloes set idade_min = 15, idade_max = 16 where modalidade = 'TRI' and nome = 'Juniores';
update escaloes set idade_min = 17, idade_max = null where modalidade = 'TRI' and nome = 'Seniores';
insert into escaloes (modalidade, nome, idade_min, idade_max) values
  ('TRI', 'Infantis', 9, 10),
  ('TRI', 'Elite Juniores', 13, 16),
  ('TRI', 'Elite Seniores', 17, null)
on conflict (modalidade, nome) do update set idade_min = excluded.idade_min, idade_max = excluded.idade_max;

-- Idade que conta para o escalão: a 31/12 do ano em que termina a época.
create or replace function idade_epoca(p_nascimento date, p_hoje date default current_date)
returns integer
language sql
stable
set search_path = public
as $$
  select (extract(year from p_hoje)::int + case when extract(month from p_hoje) >= 9 then 1 else 0 end)
         - extract(year from p_nascimento)::int
$$;

-- No trampolim, uma inscrição só entra num escalão se o ginasta tiver a idade certa (sem data de nascimento, passa).
create or replace function validar_escalao_idade()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  e escaloes;
  nasc date;
  idade integer;
begin
  if new.modalidade <> 'TRI' then
    return new;
  end if;
  select * into e from escaloes where modalidade = new.modalidade and nome = new.escalao;
  if not found or e.idade_min is null then
    return new;
  end if;
  select data_nascimento into nasc from ginastas where id = new.ginasta_id;
  if nasc is null then
    return new;
  end if;
  idade := idade_epoca(nasc);
  if idade < e.idade_min or (e.idade_max is not null and idade > e.idade_max) then
    raise exception 'O escalão % é para % anos e este ginasta tem % anos nesta época.',
      e.nome,
      case when e.idade_max is null then e.idade_min || ' ou mais' else e.idade_min || ' a ' || e.idade_max end,
      idade;
  end if;
  return new;
end;
$$;

drop trigger if exists inscricoes_escalao_idade on inscricoes;
create trigger inscricoes_escalao_idade
  before insert or update of escalao on inscricoes
  for each row execute function validar_escalao_idade();
