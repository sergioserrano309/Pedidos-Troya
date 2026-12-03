-- =====================================================================
-- 097_salidas_a_peso_total.sql
--
-- Salidas(A) de Acabado: un solo PESO TOTAL, sin peso por bulto y sin asignar
-- bultos a cada pedido. SOLO Salidas(A); Despachos no se toca.
--
-- REGLAS (decididas con el usuario, 2026-12-03)
--   - Aplica a toda salida nueva de Acabado (la cree Acabado o el Validador).
--   - Numero de bultos y peso total: ambos obligatorios, enteros mayores a 0.
--   - Las salidas ya creadas se conservan con su detalle por bulto.
--
-- Es ADITIVO: columna nueva y funcion NUEVA. La funcion anterior (crear_salida_a)
-- se deja tal cual, para que el programa publicado siga funcionando entre que se
-- ejecuta este SQL y se publica el codigo.
--
-- Reversa: 097_revertir_salidas_a_peso_total.sql
-- Todo va en UNA transaccion.
-- =====================================================================

begin;

alter table public.salidas_a add column if not exists peso_total numeric(10,2);
alter table public.salidas_a drop constraint if exists salidas_a_peso_total_positivo;
alter table public.salidas_a
  add constraint salidas_a_peso_total_positivo check (peso_total is null or peso_total > 0);

comment on column public.salidas_a.peso_total is
  'Peso total declarado (097). NULL en las salidas anteriores, cuyo peso es la suma de salida_a_bultos.';

-- Listado: el peso es la suma de bultos (salidas anteriores) o el peso total (nuevas).
create or replace view public.vw_salidas_a_registro
with (security_invoker = true) as
select
  s.id,
  s.numero_salida,
  s.consecutivo,
  s.created_at,
  s.total_bultos,
  s.comentario,
  s.revisado,
  s.revisado_por,
  pr.name                              as revisado_por_nombre,
  s.revisado_at,
  coalesce(o.order_numbers, '{}')      as order_numbers,
  coalesce(o.numero_ordenes, 0)        as numero_ordenes,
  coalesce(c.clientes, '{}')           as clientes,
  coalesce(b.peso_total, s.peso_total, 0) as peso_total,
  coalesce(i.total_unidades, 0)        as total_unidades
from public.salidas_a s
left join public.profiles pr on pr.id = s.revisado_por
left join (
  select salida_id, array_agg(order_number order by order_number) as order_numbers, count(*) as numero_ordenes
  from public.salida_a_ordenes
  group by salida_id
) o on o.salida_id = s.id
left join (
  select so.salida_id, array_agg(distinct p."Cliente") filter (where p."Cliente" is not null) as clientes
  from public.salida_a_ordenes so
  join public.p_pedidosh p on p."PedidoNo"::text = so.order_number
  group by so.salida_id
) c on c.salida_id = s.id
left join (
  select salida_id, sum(peso) as peso_total from public.salida_a_bultos group by salida_id
) b on b.salida_id = s.id
left join (
  select salida_id, sum(cantidad) as total_unidades from public.salida_a_orden_items group by salida_id
) i on i.salida_id = s.id;

grant select on public.vw_salidas_a_registro to authenticated;

-- Crear salida con peso total (mismas reglas de pedidos, tallas y saldo que 092).
create or replace function public.crear_salida_a_peso_total(
  p_order_numbers text[],
  p_total_bultos integer,
  p_peso_total integer,
  p_items jsonb,
  p_comentario text default null
)
returns table (
  id uuid,
  numero_salida integer,
  consecutivo text,
  total_bultos integer,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_perfil_id uuid;
  v_rol text;
  v_ordenes text[];
  v_id uuid;
  v_numero integer;
  v_consecutivo text;
  v_created_at timestamptz;
  v_item_invalido text;
  v_sin_saldo text;
  v_ordenes_sin_items text[];
  v_comentario text;
begin
  select pr.id, lower(pr.role) into v_perfil_id, v_rol
    from public.profiles pr where pr.auth_id = auth.uid();

  if v_perfil_id is null or v_rol not in ('acabado', 'validador') then
    raise exception 'No tienes permiso para crear salidas de Acabado.';
  end if;

  v_comentario := nullif(trim(coalesce(p_comentario, '')), '');
  if v_comentario is not null and char_length(v_comentario) > 255 then
    raise exception 'El comentario no puede superar 255 caracteres (tiene %).', char_length(v_comentario);
  end if;

  select array_agg(distinct x) into v_ordenes
    from unnest(p_order_numbers) x
    where x is not null and trim(x) <> '';

  if v_ordenes is null or array_length(v_ordenes, 1) = 0 then
    raise exception 'Debes seleccionar al menos un pedido.';
  end if;

  -- Mismo candado por pedido que 092.
  perform pg_advisory_xact_lock(hashtext('salida_a:' || t.x))
     from (select unnest(v_ordenes) as x order by 1) t;

  if p_total_bultos is null or p_total_bultos <= 0 then
    raise exception 'Debes indicar al menos 1 bulto.';
  end if;
  if p_peso_total is null or p_peso_total <= 0 then
    raise exception 'Debes indicar el peso total (mayor a 0).';
  end if;

  if p_items is null or jsonb_array_length(p_items) = 0 then
    raise exception 'Debes indicar cuantas unidades salen de cada talla.';
  end if;

  select elem->>'item_id' into v_item_invalido
    from jsonb_array_elements(p_items) elem
    where not exists (
      select 1 from public.vw_item_salida_a_saldo s
      where s.item_id = elem->>'item_id' and s.order_number = any(v_ordenes)
    )
    limit 1;
  if v_item_invalido is not null then
    raise exception 'La talla % no pertenece a ninguno de los pedidos de esta salida o no tiene unidades procesadas por Acabado.', v_item_invalido;
  end if;

  if exists (
    select 1 from jsonb_array_elements(p_items) elem
    where coalesce((elem->>'cantidad')::integer, 0) <= 0
  ) then
    raise exception 'Las cantidades de la salida deben ser mayores a 0.';
  end if;

  select string_agg(
           format('pedido %s talla %s (pide %s, disponible %s)',
                  s.order_number, s.talla, (elem->>'cantidad')::integer, s.cantidad_disponible),
           '; ' order by s.order_number, s.talla)
    into v_sin_saldo
    from jsonb_array_elements(p_items) elem
    join public.vw_item_salida_a_saldo s on s.item_id = elem->>'item_id'
    where (elem->>'cantidad')::integer > s.cantidad_disponible;

  if v_sin_saldo is not null then
    raise exception 'No hay saldo suficiente para la salida: %', v_sin_saldo;
  end if;

  select array_agg(x) into v_ordenes_sin_items
    from unnest(v_ordenes) x
    where not exists (
      select 1
      from jsonb_array_elements(p_items) elem
      join public.vw_item_salida_a_saldo s on s.item_id = elem->>'item_id'
      where s.order_number = x
    );
  if v_ordenes_sin_items is not null and array_length(v_ordenes_sin_items, 1) > 0 then
    raise exception 'Los siguientes pedidos no tienen unidades asignadas: %', array_to_string(v_ordenes_sin_items, ', ');
  end if;

  insert into public.salidas_a (total_bultos, peso_total, created_by, comentario)
  values (p_total_bultos, p_peso_total, v_perfil_id, v_comentario)
  returning salidas_a.id, salidas_a.numero_salida, salidas_a.consecutivo, salidas_a.created_at
    into v_id, v_numero, v_consecutivo, v_created_at;

  insert into public.salida_a_ordenes (salida_id, order_number)
  select v_id, x from unnest(v_ordenes) x;

  insert into public.salida_a_orden_items (salida_id, order_number, item_id, talla, cantidad)
  select v_id, s.order_number, s.item_id, s.talla, (elem->>'cantidad')::integer
  from jsonb_array_elements(p_items) elem
  join public.vw_item_salida_a_saldo s on s.item_id = elem->>'item_id';

  return query select v_id, v_numero, v_consecutivo, p_total_bultos, v_created_at;
end;
$$;

revoke all on function public.crear_salida_a_peso_total(text[], integer, integer, jsonb, text) from public, anon;
grant execute on function public.crear_salida_a_peso_total(text[], integer, integer, jsonb, text) to authenticated;

commit;

-- =====================================================================
-- PRUEBAS SEGURAS (despues de ejecutar)
--   select consecutivo, total_bultos, peso_total from public.vw_salidas_a_registro order by numero_salida desc limit 5;
--   (las salidas anteriores deben mostrar el mismo peso de antes)
-- =====================================================================
