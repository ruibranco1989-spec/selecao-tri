-- Ficha individual do ginasta: informação pessoal resumida (nº de filiado, nº licença FIG)
-- e informação técnica (anos de prática, participações em provas distritais, nacionais e internacionais).
-- Os clubes preenchem estes campos nos seus ginastas, pelo mesmo caminho seguro dos dados do ginasta.

alter table ginastas add column if not exists numero_filiado text;
alter table ginastas add column if not exists licenca_fig text;
alter table ginastas add column if not exists anos_pratica integer
  check (anos_pratica is null or anos_pratica between 0 and 60);
alter table ginastas add column if not exists participacoes_distritais integer
  check (participacoes_distritais is null or participacoes_distritais >= 0);
alter table ginastas add column if not exists participacoes_nacionais integer
  check (participacoes_nacionais is null or participacoes_nacionais >= 0);
alter table ginastas add column if not exists participacoes_internacionais integer
  check (participacoes_internacionais is null or participacoes_internacionais >= 0);

-- Não há política de UPDATE direta para os clubes: a alteração faz-se só por esta função, que verifica a permissão.
create or replace function atualizar_ficha_ginasta(
  p_id                          integer,
  p_nome                        text,
  p_genero                      text,
  p_data_nascimento             date    default null,
  p_numero_filiado              text    default null,
  p_licenca_fig                 text    default null,
  p_anos_pratica                integer default null,
  p_participacoes_distritais    integer default null,
  p_participacoes_nacionais     integer default null,
  p_participacoes_internacionais integer default null,
  p_observacoes                 text    default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (
    select 1
    from perfis p
    join ginastas g on g.id = p_id
    where p.user_id = auth.uid()
      and (p.papel = 'admin' or p.clube = g.clube)
  ) then
    raise exception 'Sem permissão para alterar este ginasta.';
  end if;

  if p_nome is null or btrim(p_nome) = '' then
    raise exception 'O nome é obrigatório.';
  end if;

  if p_genero not in ('Feminino', 'Masculino') then
    raise exception 'Género inválido.';
  end if;

  if p_anos_pratica is not null and (p_anos_pratica < 0 or p_anos_pratica > 60) then
    raise exception 'Os anos de prática têm de estar entre 0 e 60.';
  end if;

  if coalesce(p_participacoes_distritais, 0) < 0
     or coalesce(p_participacoes_nacionais, 0) < 0
     or coalesce(p_participacoes_internacionais, 0) < 0 then
    raise exception 'As participações não podem ser negativas.';
  end if;

  update ginastas
     set nome                         = btrim(p_nome),
         genero                       = p_genero,
         data_nascimento              = p_data_nascimento,
         numero_filiado               = nullif(btrim(p_numero_filiado), ''),
         licenca_fig                  = nullif(btrim(p_licenca_fig), ''),
         anos_pratica                 = p_anos_pratica,
         participacoes_distritais     = p_participacoes_distritais,
         participacoes_nacionais      = p_participacoes_nacionais,
         participacoes_internacionais = p_participacoes_internacionais,
         observacoes                  = nullif(btrim(p_observacoes), '')
   where id = p_id;
end;
$$;

revoke execute on function atualizar_ficha_ginasta(integer, text, text, date, text, text, integer, integer, integer, integer, text) from public;
grant execute on function atualizar_ficha_ginasta(integer, text, text, date, text, text, integer, integer, integer, integer, text) to authenticated;
