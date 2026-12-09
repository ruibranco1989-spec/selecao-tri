-- Selecionadores com a mesma ficha dos treinadores (e-mail, telefone, grau, n.º de filiado, n.º de cédula) e foto.
alter table selecionadores
  add column if not exists grau integer,
  add column if not exists numero_filiado text,
  add column if not exists numero_cedula text,
  add column if not exists foto_path text;

drop function if exists guardar_selecionador(text, text, text, text);
create or replace function guardar_selecionador(
  p_modalidade text, p_nome text, p_telefone text, p_email text,
  p_grau integer default null, p_numero_filiado text default null, p_numero_cedula text default null,
  p_foto_path text default null
) returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from perfis where user_id = auth.uid() and papel = 'admin') then
    raise exception 'Só o selecionador pode alterar os selecionadores.';
  end if;
  if btrim(coalesce(p_nome, '')) = '' then
    delete from selecionadores where modalidade = p_modalidade;
    return;
  end if;
  insert into selecionadores (modalidade, nome, telefone, email, grau, numero_filiado, numero_cedula, foto_path, atualizado_em)
  values (p_modalidade, btrim(p_nome), nullif(btrim(p_telefone), ''), nullif(btrim(p_email), ''), p_grau,
          nullif(btrim(p_numero_filiado), ''), nullif(btrim(p_numero_cedula), ''), p_foto_path, now())
  on conflict (modalidade) do update set nome = excluded.nome, telefone = excluded.telefone, email = excluded.email,
    grau = excluded.grau, numero_filiado = excluded.numero_filiado, numero_cedula = excluded.numero_cedula,
    foto_path = coalesce(excluded.foto_path, selecionadores.foto_path), atualizado_em = now();
end;
$$;
revoke all on function guardar_selecionador(text, text, text, text, integer, text, text, text) from public, anon;
grant execute on function guardar_selecionador(text, text, text, text, integer, text, text, text) to authenticated;
