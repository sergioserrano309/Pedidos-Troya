-- =====================================================================
-- 096_salidas_a_consulta_empaque_y_comentarios.sql
--
-- Salidas(A): Empaque (Despachos) puede CONSULTAR las salidas y comentar.
--
-- REGLAS (decididas con el usuario, 2026-12-03)
--   - Empaque ve las salidas (lista, detalle, PDF). NO crea, NO elimina, NO revisa,
--     NO edita el comentario propio de la salida (eso sigue siendo del Validador).
--     Las funciones de 092 no cambian: ya rechazan a Empaque.
--   - Comentarios tipo chat por salida (tabla nueva, aparte del comentario de la
--     salida): escriben Empaque y Validador; leen Acabado, Validador y Empaque.
--   - No se editan. Eliminar (marcar) solo el Validador; Empaque no elimina nada.
--   - Maximo 255 caracteres.
--   - Si se elimina una salida, sus comentarios se conservan en la tabla.
--
-- Reversa: 096_revertir_salidas_a_consulta_empaque_y_comentarios.sql
-- Todo va en UNA transaccion.
-- =====================================================================

begin;

-- 1. Empaque puede LEER las salidas (escribir sigue bloqueado: solo por funciones).
do $$
declare
  t text;
begin
  foreach t in array array['salidas_a', 'salida_a_ordenes', 'salida_a_bultos', 'salida_a_orden_bultos', 'salida_a_orden_items']
  loop
    execute format('drop policy if exists %I on public.%I', t || '_select', t);
    execute format(
      'create policy %I on public.%I for select to authenticated using (exists (select 1 from public.profiles pr where pr.auth_id = auth.uid() and lower(pr.role) in (''acabado'', ''validador'', ''empaque'')))',
      t || '_select', t);
  end loop;
end
$$;

-- 2. Comentarios tipo chat de cada salida.
create table if not exists public.salida_a_comentarios (
  id uuid primary key default gen_random_uuid(),
  salida_id uuid not null,
  texto text not null,
  created_by uuid not null references public.profiles(id),
  autor_nombre text not null,
  autor_rol text not null,
  created_at timestamptz not null default now(),
  eliminado boolean not null default false,
  eliminado_por uuid references public.profiles(id),
  eliminado_nombre text,
  eliminado_at timestamptz,
  constraint salida_a_comentarios_texto_valido check (char_length(texto) between 1 and 255)
);

create index if not exists idx_salida_a_comentarios_salida
  on public.salida_a_comentarios(salida_id, created_at);

comment on table public.salida_a_comentarios is
  'Comentarios tipo chat de las Salidas(A) (096). No se editan; eliminar = marcar (solo Validador).';

alter table public.salida_a_comentarios enable row level security;
drop policy if exists "salida_a_comentarios_select" on public.salida_a_comentarios;
create policy "salida_a_comentarios_select" on public.salida_a_comentarios
  for select to authenticated
  using (exists (
    select 1 from public.profiles pr
     where pr.auth_id = auth.uid() and lower(pr.role) in ('acabado', 'validador', 'empaque')
  ));
grant select on public.salida_a_comentarios to authenticated;
revoke insert, update, delete on public.salida_a_comentarios from authenticated, anon;

create or replace function public.fn_salida_a_comentarios_inmutable()
returns trigger
language plpgsql
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Los comentarios no se borran: se marcan como eliminados.';
  end if;
  if new.salida_id is distinct from old.salida_id
     or new.texto is distinct from old.texto
     or new.created_by is distinct from old.created_by
     or new.autor_nombre is distinct from old.autor_nombre
     or new.autor_rol is distinct from old.autor_rol
     or new.created_at is distinct from old.created_at then
    raise exception 'Los comentarios no se pueden editar.';
  end if;
  if old.eliminado and not new.eliminado then
    raise exception 'Un comentario eliminado no se puede restaurar.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_salida_a_comentarios_inmutable on public.salida_a_comentarios;
create trigger trg_salida_a_comentarios_inmutable
  before update or delete on public.salida_a_comentarios
  for each row execute function public.fn_salida_a_comentarios_inmutable();

create or replace function public.agregar_comentario_salida_a(p_salida_id uuid, p_texto text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_perfil_id uuid;
  v_nombre text;
  v_rol text;
  v_texto text;
  v_id uuid;
begin
  select pr.id, pr.name, lower(pr.role) into v_perfil_id, v_nombre, v_rol
    from public.profiles pr where pr.auth_id = auth.uid();

  if v_perfil_id is null or v_rol not in ('empaque', 'validador') then
    raise exception 'Tu rol no puede comentar en las salidas.';
  end if;

  v_texto := trim(coalesce(p_texto, ''));
  if v_texto = '' then
    raise exception 'Escribe el comentario.';
  end if;
  if char_length(v_texto) > 255 then
    raise exception 'El comentario no puede superar 255 caracteres (tiene %).', char_length(v_texto);
  end if;
  if not exists (select 1 from public.salidas_a s where s.id = p_salida_id) then
    raise exception 'La salida no existe o ya fue eliminada.';
  end if;

  insert into public.salida_a_comentarios (salida_id, texto, created_by, autor_nombre, autor_rol)
  values (p_salida_id, v_texto, v_perfil_id, v_nombre, v_rol)
  returning id into v_id;

  return v_id;
end;
$$;

revoke all on function public.agregar_comentario_salida_a(uuid, text) from public, anon;
grant execute on function public.agregar_comentario_salida_a(uuid, text) to authenticated;

create or replace function public.eliminar_comentario_salida_a(p_comentario_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_perfil_id uuid;
  v_nombre text;
  v_rol text;
  v_eliminado boolean;
begin
  select pr.id, pr.name, lower(pr.role) into v_perfil_id, v_nombre, v_rol
    from public.profiles pr where pr.auth_id = auth.uid();

  if v_perfil_id is null or v_rol <> 'validador' then
    raise exception 'Solo el Validador puede eliminar comentarios de las salidas.';
  end if;

  select c.eliminado into v_eliminado
    from public.salida_a_comentarios c where c.id = p_comentario_id for update;
  if not found then
    raise exception 'El comentario no existe.';
  end if;
  if v_eliminado then
    raise exception 'El comentario ya estaba eliminado.';
  end if;

  update public.salida_a_comentarios
     set eliminado = true, eliminado_por = v_perfil_id, eliminado_nombre = v_nombre, eliminado_at = now()
   where id = p_comentario_id;
end;
$$;

revoke all on function public.eliminar_comentario_salida_a(uuid) from public, anon;
grant execute on function public.eliminar_comentario_salida_a(uuid) to authenticated;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
     where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'salida_a_comentarios'
  ) then
    alter publication supabase_realtime add table public.salida_a_comentarios;
  end if;
end
$$;

commit;

-- =====================================================================
-- PRUEBAS SEGURAS (despues de ejecutar)
--   select count(*) from public.salida_a_comentarios;  -- 0
-- Luego, desde la app con Empaque: ver Salidas(A), comentar; no debe poder eliminar ni revisar.
-- =====================================================================
