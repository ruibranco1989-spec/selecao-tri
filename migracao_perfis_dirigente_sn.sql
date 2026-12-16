-- Perfis de Dirigente e de Selecionador Nacional (SN, um por disciplina), segundo o regulamento v15 (art. 18.º).
-- O TT (papel 'admin') e os clubes mantêm todas as permissões que tinham: aqui só se ACRESCENTAM políticas.

-- ---------- Perfis ----------
alter table perfis drop constraint if exists perfis_papel_check;
alter table perfis drop constraint if exists perfis_check;
alter table perfis add column if not exists modalidade text;
alter table perfis add column if not exists nome text;
alter table perfis add constraint perfis_papel_check check (papel in ('admin', 'clube', 'dirigente', 'sn'));
alter table perfis add constraint perfis_check check (
  (papel = 'admin' and clube is null)
  or (papel = 'clube' and clube is not null)
  or (papel = 'dirigente' and clube is null and modalidade is null)
  or (papel = 'sn' and clube is null and modalidade in ('TRI', 'DMT'))
);

-- ---------- Funções auxiliares (lidas pelas políticas) ----------
create or replace function meu_papel() returns text
language sql stable security definer set search_path = public as $$
  select papel from perfis where user_id = auth.uid()
$$;

create or replace function minha_modalidade_sn() returns text
language sql stable security definer set search_path = public as $$
  select modalidade from perfis where user_id = auth.uid() and papel = 'sn'
$$;

create or replace function eh_dirigente() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from perfis where user_id = auth.uid() and papel = 'dirigente')
$$;

-- Dirigente: todos os ginastas. SN: os ginastas inscritos na sua disciplina, de todos os clubes.
create or replace function pode_consultar_ginasta(p_ginasta integer) returns boolean
language sql stable security definer set search_path = public as $$
  select case meu_papel()
    when 'dirigente' then true
    when 'sn' then exists (select 1 from inscricoes i where i.ginasta_id = p_ginasta and i.modalidade = minha_modalidade_sn())
    else false
  end
$$;

-- Convocatórias: o Dirigente vê todas; o SN só as dos encontros da sua disciplina.
create or replace function pode_consultar_convocatoria(p_convocatoria bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select case meu_papel()
    when 'dirigente' then true
    when 'sn' then exists (
      select 1 from convocatorias c join encontros e on e.id = c.encontro_id
      where c.id = p_convocatoria and e.modalidade = minha_modalidade_sn())
    else false
  end
$$;

-- ---------- Políticas de consulta (só leitura) ----------
drop policy if exists "ginastas: consulta dirigente e SN" on ginastas;
create policy "ginastas: consulta dirigente e SN" on ginastas for select to authenticated
  using (pode_consultar_ginasta(id));

drop policy if exists "inscricoes: consulta dirigente e SN" on inscricoes;
create policy "inscricoes: consulta dirigente e SN" on inscricoes for select to authenticated
  using (eh_dirigente() or modalidade = minha_modalidade_sn());

drop policy if exists "avaliacoes tecnicas: consulta dirigente e SN" on avaliacoes_tecnicas;
create policy "avaliacoes tecnicas: consulta dirigente e SN" on avaliacoes_tecnicas for select to authenticated
  using (pode_consultar_ginasta(ginasta_id));

drop policy if exists "avaliacoes dmt: consulta dirigente e SN" on avaliacoes_dmt;
create policy "avaliacoes dmt: consulta dirigente e SN" on avaliacoes_dmt for select to authenticated
  using (eh_dirigente() or (minha_modalidade_sn() = 'DMT' and pode_consultar_ginasta(ginasta_id)));

drop policy if exists "declaracoes tri: consulta dirigente e SN" on declaracoes_tri;
create policy "declaracoes tri: consulta dirigente e SN" on declaracoes_tri for select to authenticated
  using (eh_dirigente() or (minha_modalidade_sn() = 'TRI' and pode_consultar_ginasta(ginasta_id)));

drop policy if exists "resultados: consulta dirigente e SN" on resultados;
create policy "resultados: consulta dirigente e SN" on resultados for select to authenticated
  using (eh_dirigente() or (modalidade = minha_modalidade_sn() and pode_consultar_ginasta(ginasta_id)));

drop policy if exists "progressoes: consulta dirigente e SN" on progressoes;
create policy "progressoes: consulta dirigente e SN" on progressoes for select to authenticated
  using (pode_consultar_ginasta(ginasta_id));

drop policy if exists "convocatorias: consulta dirigente e SN" on convocatorias;
create policy "convocatorias: consulta dirigente e SN" on convocatorias for select to authenticated
  using (pode_consultar_convocatoria(id));

drop policy if exists "observacoes: consulta dirigente e SN" on observacoes;
create policy "observacoes: consulta dirigente e SN" on observacoes for select to authenticated
  using (pode_consultar_convocatoria(convocatoria_id));

drop policy if exists "treinadores: consulta dirigente e SN" on treinadores;
create policy "treinadores: consulta dirigente e SN" on treinadores for select to authenticated
  using (meu_papel() in ('dirigente', 'sn'));

drop policy if exists "encontro_treinadores: consulta dirigente e SN" on encontro_treinadores;
create policy "encontro_treinadores: consulta dirigente e SN" on encontro_treinadores for select to authenticated
  using (meu_papel() in ('dirigente', 'sn'));

drop policy if exists "pedidos clube: dirigente" on pedidos_clube;
create policy "pedidos clube: dirigente" on pedidos_clube for select to authenticated
  using (eh_dirigente());

-- Fotos: o Dirigente vê todas; o SN vê as dos ginastas que pode consultar, dos treinadores e dos TT.
drop policy if exists "fotos ver (dirigente e SN)" on storage.objects;
create policy "fotos ver (dirigente e SN)" on storage.objects for select to authenticated
  using (bucket_id = 'fotos' and (
    public.eh_dirigente()
    or (public.meu_papel() = 'sn' and (
      exists (select 1 from public.ginastas g where g.foto_path = objects.name and public.pode_consultar_ginasta(g.id))
      or exists (select 1 from public.treinadores t where t.foto_path = objects.name)
      or exists (select 1 from public.selecionadores s where s.foto_path = objects.name)
    ))
  ));

-- ---------- Observações do SN ----------
alter table observacoes add column if not exists origem text not null default 'tt';
alter table observacoes drop constraint if exists observacoes_origem_check;
alter table observacoes add constraint observacoes_origem_check check (origem in ('tt', 'sn'));

create or replace function public.registar_observacao(p_convocatoria_id bigint, p_alvo text, p_elemento_id integer, p_serie_numero smallint, p_texto text, p_visibilidade text, p_ligacao_numero smallint DEFAULT NULL::smallint)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  novo_id bigint;
  v_papel text := meu_papel();
begin
  if not (v_papel = 'admin' or (v_papel = 'sn' and pode_consultar_convocatoria(p_convocatoria_id))) then
    raise exception 'Só o Treinador Territorial e o Selecionador Nacional da disciplina podem escrever observações.';
  end if;
  if not exists (select 1 from convocatorias where id = p_convocatoria_id) then
    raise exception 'Convocatória não encontrada.';
  end if;
  if btrim(coalesce(p_texto, '')) = '' then
    raise exception 'A observação precisa de texto.';
  end if;
  if p_visibilidade not in ('clube', 'privada') then
    raise exception 'A observação é para o clube ou privada.';
  end if;
  if p_alvo not in ('elemento', 'serie', 'ligacao', 'geral') then
    raise exception 'Alvo de observação desconhecido.';
  end if;
  if p_alvo = 'elemento' and (p_elemento_id is null or p_serie_numero is not null or p_ligacao_numero is not null) then
    raise exception 'A observação de um salto precisa de um elemento.';
  end if;
  if p_alvo = 'serie' and (p_serie_numero is null or p_elemento_id is not null or p_ligacao_numero is not null) then
    raise exception 'A observação de uma série precisa do número da série.';
  end if;
  if p_alvo = 'ligacao' and (p_ligacao_numero is null or p_elemento_id is not null or p_serie_numero is not null) then
    raise exception 'A observação de uma ligação precisa do número da ligação.';
  end if;
  if p_ligacao_numero is not null and p_ligacao_numero not between 1 and 20 then
    raise exception 'A ligação tem de ser da 1 à 20.';
  end if;
  if p_alvo = 'geral' and (p_elemento_id is not null or p_serie_numero is not null or p_ligacao_numero is not null) then
    raise exception 'A observação geral não leva elemento, série nem ligação.';
  end if;
  if p_elemento_id is not null and not exists (select 1 from elementos_tecnicos where id = p_elemento_id) then
    raise exception 'Elemento não encontrado.';
  end if;

  insert into observacoes (convocatoria_id, alvo, elemento_id, serie_numero, ligacao_numero, texto, visibilidade, autor, origem)
  values (p_convocatoria_id, p_alvo, p_elemento_id, p_serie_numero, p_ligacao_numero, btrim(p_texto), p_visibilidade, auth.uid(),
          case when v_papel = 'sn' then 'sn' else 'tt' end)
  returning id into novo_id;

  return novo_id;
end;
$function$;

-- O TT altera e apaga qualquer observação (como até aqui); o SN só as suas.
create or replace function public.editar_observacao(p_id bigint, p_texto text, p_visibilidade text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not exists (select 1 from observacoes where id = p_id) then
    raise exception 'Observação não encontrada.';
  end if;
  if not (meu_papel() = 'admin'
          or (meu_papel() = 'sn' and exists (select 1 from observacoes where id = p_id and autor = auth.uid()))) then
    raise exception 'Só quem escreveu a observação (ou o Treinador Territorial) a pode alterar.';
  end if;
  if btrim(coalesce(p_texto, '')) = '' then
    raise exception 'A observação precisa de texto.';
  end if;
  if p_visibilidade not in ('clube', 'privada') then
    raise exception 'A observação é para o clube ou privada.';
  end if;

  update observacoes set texto = btrim(p_texto), visibilidade = p_visibilidade where id = p_id;
end;
$function$;

create or replace function public.apagar_observacao(p_id bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not exists (select 1 from observacoes where id = p_id) then
    raise exception 'Observação não encontrada.';
  end if;
  if not (meu_papel() = 'admin'
          or (meu_papel() = 'sn' and exists (select 1 from observacoes where id = p_id and autor = auth.uid()))) then
    raise exception 'Só quem escreveu a observação (ou o Treinador Territorial) a pode apagar.';
  end if;

  delete from observacoes where id = p_id;
end;
$function$;

-- ---------- Pedidos de registo de clubes: também o Dirigente decide (art. 19.º) ----------
create or replace function public.decidir_pedido_clube(p_id bigint, p_aceitar boolean, p_motivo text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r pedidos_clube%rowtype;
begin
  if coalesce(meu_papel(), '') not in ('admin', 'dirigente') then
    raise exception 'Só o Treinador Territorial ou o Dirigente podem decidir pedidos de registo.';
  end if;

  select * into r from pedidos_clube where id = p_id for update;
  if not found then
    raise exception 'Pedido não encontrado.';
  end if;
  if r.estado <> 'pendente' then
    raise exception 'Este pedido já foi decidido.';
  end if;

  if p_aceitar then
    if exists (select 1 from clubes where upper(codigo) = upper(btrim(r.codigo))) then
      raise exception 'Já existe um clube com a sigla %.', btrim(r.codigo);
    end if;
    if exists (select 1 from perfis where user_id = r.user_id) then
      raise exception 'Esta conta já tem acesso configurado.';
    end if;

    insert into clubes (codigo, nome, morada)
    values (btrim(r.codigo), btrim(r.nome), nullif(btrim(r.morada), ''));
    insert into perfis (user_id, papel, clube)
    values (r.user_id, 'clube', btrim(r.codigo));

    update pedidos_clube set estado = 'aprovado', decidido_em = now() where id = p_id;
  else
    update pedidos_clube
      set estado = 'recusado', motivo_recusa = nullif(btrim(p_motivo), ''), decidido_em = now()
      where id = p_id;
  end if;
end;
$function$;

-- ---------- Gestão de utilizadores (ecrã «Utilizadores»: Dirigente e TT) ----------
create or replace function pode_gerir_utilizadores() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(meu_papel(), '') in ('admin', 'dirigente')
$$;

create or replace function public.listar_utilizadores()
 RETURNS TABLE(user_id uuid, utilizador text, papel text, modalidade text, nome text, clube text, ultimo_acesso timestamptz, chave_definida boolean)
 LANGUAGE plpgsql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not pode_gerir_utilizadores() then
    raise exception 'Só o Dirigente ou o Treinador Territorial podem ver os utilizadores.';
  end if;
  return query
    select p.user_id, split_part(u.email::text, '@', 1), p.papel, p.modalidade, p.nome, p.clube, u.last_sign_in_at,
           coalesce((u.raw_user_meta_data ->> 'chave_pessoal')::boolean, false)
    from perfis p join auth.users u on u.id = p.user_id
    order by case p.papel when 'dirigente' then 1 when 'admin' then 2 when 'sn' then 3 else 4 end, p.modalidade, u.email;
end;
$function$;

create or replace function public.criar_utilizador(p_utilizador text, p_papel text, p_modalidade text, p_nome text, p_chave text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_utilizador text := lower(btrim(coalesce(p_utilizador, '')));
  v_email text;
  v_id uuid;
  v_mod text := case when p_papel = 'sn' then p_modalidade else null end;
begin
  if not pode_gerir_utilizadores() then
    raise exception 'Só o Dirigente ou o Treinador Territorial podem criar utilizadores.';
  end if;
  if p_papel not in ('admin', 'dirigente', 'sn') then
    raise exception 'Perfil inválido. As contas de clube criam-se pelo pedido de registo.';
  end if;
  if p_papel = 'sn' and coalesce(p_modalidade, '') not in ('TRI', 'DMT') then
    raise exception 'Indique a disciplina do Selecionador Nacional (Trampolim ou DMT).';
  end if;
  if v_utilizador !~ '^[a-z0-9._-]{3,30}$' then
    raise exception 'O nome de utilizador tem de ter entre 3 e 30 caracteres: letras sem acentos, números, ponto, hífen ou _.';
  end if;
  if length(coalesce(p_chave, '')) < 8 then
    raise exception 'A chave provisória tem de ter pelo menos 8 caracteres.';
  end if;
  v_email := v_utilizador || '@selecao-tri.pt';

  select id into v_id from auth.users where email = v_email;
  if v_id is not null then
    if exists (select 1 from perfis where user_id = v_id) then
      raise exception 'Já existe uma conta com o nome de utilizador %.', v_utilizador;
    end if;
    -- Conta antiga sem acesso: volta a ter acesso, com a nova chave provisória.
    update auth.users
      set encrypted_password = extensions.crypt(p_chave, extensions.gen_salt('bf')),
          raw_user_meta_data = coalesce(raw_user_meta_data, '{}'::jsonb) - 'chave_pessoal',
          updated_at = now()
      where id = v_id;
  else
    v_id := gen_random_uuid();
    insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                            raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                            confirmation_token, recovery_token, email_change_token_new, email_change,
                            email_change_token_current, phone_change, phone_change_token, reauthentication_token)
    values ('00000000-0000-0000-0000-000000000000', v_id, 'authenticated', 'authenticated', v_email,
            extensions.crypt(p_chave, extensions.gen_salt('bf')), now(),
            '{"provider":"email","providers":["email"]}'::jsonb, '{"email_verified":true}'::jsonb, now(), now(),
            '', '', '', '', '', '', '', '');
    insert into auth.identities (id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
    values (gen_random_uuid(), v_id, v_id::text,
            jsonb_build_object('sub', v_id::text, 'email', v_email, 'email_verified', false, 'phone_verified', false),
            'email', null, now(), now());
  end if;

  insert into perfis (user_id, papel, clube, modalidade, nome)
  values (v_id, p_papel, null, v_mod, nullif(btrim(coalesce(p_nome, '')), ''));
  return v_id;
end;
$function$;

-- Retirar o acesso: apaga o perfil (a conta fica, sem acesso; pode voltar a ser criada com o mesmo nome).
create or replace function public.retirar_utilizador(p_user_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_papel text;
begin
  if not pode_gerir_utilizadores() then
    raise exception 'Só o Dirigente ou o Treinador Territorial podem retirar acessos.';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'Não pode retirar o seu próprio acesso.';
  end if;
  select papel into v_papel from perfis where user_id = p_user_id;
  if v_papel is null then
    raise exception 'Utilizador não encontrado.';
  end if;
  if v_papel = 'clube' then
    raise exception 'As contas de clube não se retiram aqui.';
  end if;
  if v_papel = 'admin' and (select count(*) from perfis where papel = 'admin') <= 1 then
    raise exception 'Tem de ficar pelo menos um Treinador Territorial.';
  end if;
  delete from perfis where user_id = p_user_id;
end;
$function$;

-- Nova chave provisória: a pessoa tem de a trocar na entrada seguinte.
create or replace function public.repor_chave_utilizador(p_user_id uuid, p_chave text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not pode_gerir_utilizadores() then
    raise exception 'Só o Dirigente ou o Treinador Territorial podem repor chaves.';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'Para a sua própria chave use «Alterar chave».';
  end if;
  if not exists (select 1 from perfis where user_id = p_user_id) then
    raise exception 'Utilizador não encontrado.';
  end if;
  if length(coalesce(p_chave, '')) < 8 then
    raise exception 'A chave provisória tem de ter pelo menos 8 caracteres.';
  end if;
  update auth.users
    set encrypted_password = extensions.crypt(p_chave, extensions.gen_salt('bf')),
        raw_user_meta_data = coalesce(raw_user_meta_data, '{}'::jsonb) - 'chave_pessoal',
        updated_at = now()
    where id = p_user_id;
end;
$function$;

revoke execute on function public.listar_utilizadores() from anon, public;
revoke execute on function public.criar_utilizador(text, text, text, text, text) from anon, public;
revoke execute on function public.retirar_utilizador(uuid) from anon, public;
revoke execute on function public.repor_chave_utilizador(uuid, text) from anon, public;
grant execute on function public.listar_utilizadores() to authenticated;
grant execute on function public.criar_utilizador(text, text, text, text, text) to authenticated;
grant execute on function public.retirar_utilizador(uuid) to authenticated;
grant execute on function public.repor_chave_utilizador(uuid, text) to authenticated;
