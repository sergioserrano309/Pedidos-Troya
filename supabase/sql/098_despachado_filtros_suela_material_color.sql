-- =====================================================================
-- 098_despachado_filtros_suela_material_color.sql
--
-- Despachos > Despachado: filtros Nombre Suela, Material y Color (tambien para los
-- despachos eliminados que se intercalan en la lista).
--   - Un despacho aparece si alguna de sus ordenes cumple TODOS los elegidos.
--   - Las dos funciones son las de 068 y 078 con tres parametros nuevos al final,
--     con valor por defecto: el programa publicado sigue funcionando igual.
--
-- Reversa: 098_revertir_despachado_filtros_suela_material_color.sql
-- Todo va en UNA transaccion.
-- =====================================================================

begin;

drop function if exists public.listar_despachos_registro(text, text, text, text, text, integer, integer);

create or replace function public.listar_despachos_registro(
  p_orden text default '',
  p_fecha text default '',
  p_consecutivo text default '',
  p_cliente text default '',
  p_factura text default '',
  p_offset integer default 0,
  p_limit integer default 31,
  p_nombre_suela text default '',
  p_material text default '',
  p_color text default ''
)
returns table (
  id uuid,
  numero_despacho integer,
  consecutivo text,
  created_at timestamptz,
  created_by uuid,
  creado_por_nombre text,
  total_bultos integer,
  peso_total numeric,
  numero_ordenes bigint,
  order_numbers text[],
  total_unidades bigint,
  pedidos_completos bigint,
  asignacion_confirmada boolean,
  confirmed_at timestamptz,
  revisado boolean,
  revisado_at timestamptz,
  revisado_por_nombre text,
  comentario text,
  numero_factura text
)
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v_orden text := btrim(coalesce(p_orden, ''));
  v_fecha_txt text := btrim(coalesce(p_fecha, ''));
  v_fecha date;
  v_consecutivo text := btrim(coalesce(p_consecutivo, ''));
  v_cliente text := coalesce(p_cliente, '');
  v_factura text := btrim(coalesce(p_factura, ''));
  v_offset integer := greatest(0, coalesce(p_offset, 0));
  v_limit integer := greatest(1, least(coalesce(p_limit, 31), 100));
  v_suela text := coalesce(p_nombre_suela, '');
  v_material text := coalesce(p_material, '');
  v_color text := coalesce(p_color, '');
begin
  if v_fecha_txt <> '' then
    v_fecha := v_fecha_txt::date;
  end if;

  return query
  with filtrados as materialized (
    select d.id,
           d.numero_despacho,
           d.consecutivo,
           d.created_at,
           d.created_by,
           d.total_bultos,
           d.asignacion_confirmada,
           d.confirmed_at,
           d.revisado,
           d.revisado_at,
           d.revisado_por,
           d.comentario,
           d.numero_factura
      from public.despachos d
     where (v_orden = '' or exists (
             select 1
               from public.despacho_ordenes o
              where o.despacho_id = d.id
                and o.order_number = v_orden
           ))
       and (v_fecha_txt = '' or (
             d.created_at >= v_fecha::timestamp
             and d.created_at < (v_fecha + 1)::timestamp
           ))
       and (v_consecutivo = '' or d.consecutivo ilike '%' || v_consecutivo || '%')
       and (btrim(v_cliente) = '' or d.id in (
             select oc.despacho_id
               from public.p_pedidosh ph
               join public.despacho_ordenes oc
                 on oc.order_number = ph."PedidoNo"::text
              where ph."Cliente" = v_cliente
           ))
       and (v_factura = '' or d.numero_factura = v_factura)
       -- Nombre suela / material / color (098): alguna orden del despacho cumple TODOS los elegidos.
       and ((v_suela = '' and v_material = '' and v_color = '') or d.id in (
             select oa.despacho_id
               from public.despacho_ordenes oa
               join public.p_pedidosh pa on pa."PedidoNo"::text = oa.order_number
              where (v_suela = '' or pa."NombreR" = v_suela)
                and (v_material = '' or pa."MaterialP" = v_material)
                and (v_color = '' or pa."ColorP" = v_color)
           ))
     order by d.created_at desc
     limit v_limit
    offset v_offset
  ),
  pedidos_pagina as (
    select distinct o.order_number
      from public.despacho_ordenes o
     where o.despacho_id in (select f.id from filtrados f)
  ),
  solicitado as (
    select ph."PedidoNo"::text as order_number,
           ph.item_id,
           coalesce(ph."CantidadP", 0) as solicitada
      from public.p_pedidosh ph
     where ph."PedidoNo"::text in (select p.order_number from pedidos_pagina p)
       and coalesce(ph."Cancelado", false) = false
  ),
  despachado as (
    select doi.item_id,
           sum(doi.cantidad) as despachada
      from public.despacho_orden_items doi
     where doi.order_number in (select p.order_number from pedidos_pagina p)
     group by doi.item_id
  ),
  estado as (
    select s.order_number,
           (bool_and(coalesce(des.despachada, 0) >= s.solicitada)
            and sum(coalesce(des.despachada, 0)) > 0) as pedido_completo
      from solicitado s
      left join despachado des on des.item_id = s.item_id
     group by s.order_number
  ),
  ordenes as (
    select o.despacho_id,
           count(*) as numero_ordenes,
           array_agg(o.order_number order by o.order_number) as order_numbers,
           count(*) filter (where coalesce(e.pedido_completo, false)) as pedidos_completos
      from public.despacho_ordenes o
      left join estado e on e.order_number = o.order_number
     where o.despacho_id in (select f.id from filtrados f)
     group by o.despacho_id
  ),
  bultos as (
    select db.despacho_id,
           sum(db.peso) as peso_total
      from public.despacho_bultos db
     where db.despacho_id in (select f.id from filtrados f)
     group by db.despacho_id
  ),
  unidades as (
    select doi.despacho_id,
           sum(doi.cantidad)::bigint as total_unidades
      from public.despacho_orden_items doi
     where doi.despacho_id in (select f.id from filtrados f)
     group by doi.despacho_id
  )
  select f.id,
         f.numero_despacho,
         f.consecutivo,
         f.created_at,
         f.created_by,
         pr.name as creado_por_nombre,
         f.total_bultos,
         coalesce(b.peso_total, 0)::numeric as peso_total,
         coalesce(ord.numero_ordenes, 0) as numero_ordenes,
         coalesce(ord.order_numbers, array[]::text[]) as order_numbers,
         coalesce(u.total_unidades, 0) as total_unidades,
         coalesce(ord.pedidos_completos, 0) as pedidos_completos,
         f.asignacion_confirmada,
         f.confirmed_at,
         f.revisado,
         f.revisado_at,
         rv.name as revisado_por_nombre,
         f.comentario,
         f.numero_factura
    from filtrados f
    left join public.profiles pr on pr.id = f.created_by
    left join public.profiles rv on rv.id = f.revisado_por
    left join ordenes ord on ord.despacho_id = f.id
    left join bultos b on b.despacho_id = f.id
    left join unidades u on u.despacho_id = f.id
   order by f.created_at desc;
end;
$$;

revoke all on function public.listar_despachos_registro(text, text, text, text, text, integer, integer, text, text, text) from public, anon;
grant execute on function public.listar_despachos_registro(text, text, text, text, text, integer, integer, text, text, text) to authenticated;

drop function if exists public.listar_despachos_eliminados(text, text, text, text, text);

create or replace function public.listar_despachos_eliminados(
  p_orden text default '',
  p_fecha text default '',
  p_consecutivo text default '',
  p_cliente text default '',
  p_factura text default '',
  p_nombre_suela text default '',
  p_material text default '',
  p_color text default ''
)
returns table (
  log_id uuid,
  despacho_id uuid,
  consecutivo text,
  created_at timestamptz,
  total_bultos integer,
  peso_total numeric,
  numero_ordenes integer,
  order_numbers text[],
  total_unidades bigint,
  numero_factura text,
  eliminado_en timestamptz,
  eliminado_por_nombre text,
  motivo text,
  snapshot jsonb
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_rol text;
  v_orden text := btrim(coalesce(p_orden, ''));
  v_fecha_txt text := btrim(coalesce(p_fecha, ''));
  v_fecha date;
  v_consecutivo text := btrim(coalesce(p_consecutivo, ''));
  v_cliente text := btrim(coalesce(p_cliente, ''));
  v_factura text := btrim(coalesce(p_factura, ''));
  v_suela text := coalesce(p_nombre_suela, '');
  v_material text := coalesce(p_material, '');
  v_color text := coalesce(p_color, '');
begin
  select lower(pr.role) into v_rol
    from public.profiles pr where pr.auth_id = auth.uid();

  if v_rol is null or v_rol not in ('empaque', 'validador') then
    raise exception 'Solo Empaque o Validador pueden consultar los despachos eliminados.';
  end if;

  if v_fecha_txt <> '' then
    v_fecha := v_fecha_txt::date;
  end if;

  return query
  select le.id,
         le.registro_id,
         coalesce(le.snapshot -> 'despacho' ->> 'consecutivo', '—'),
         (le.snapshot -> 'despacho' ->> 'created_at')::timestamptz,
         jsonb_array_length(coalesce(le.snapshot -> 'bultos', '[]'::jsonb)),
         coalesce((select sum((b ->> 'peso')::numeric)
                     from jsonb_array_elements(coalesce(le.snapshot -> 'bultos', '[]'::jsonb)) b), 0),
         jsonb_array_length(coalesce(le.snapshot -> 'ordenes', '[]'::jsonb)),
         coalesce((select array_agg(o ->> 'order_number' order by o ->> 'order_number')
                     from jsonb_array_elements(coalesce(le.snapshot -> 'ordenes', '[]'::jsonb)) o),
                  array[]::text[]),
         coalesce((select sum((i ->> 'cantidad')::numeric)
                     from jsonb_array_elements(coalesce(le.snapshot -> 'items', '[]'::jsonb)) i), 0)::bigint,
         le.snapshot -> 'despacho' ->> 'numero_factura',
         le.eliminado_en,
         pr.name,
         le.motivo,
         le.snapshot
    from public.log_eliminaciones le
    left join public.profiles pr on pr.id = le.eliminado_por
   where le.tabla_origen = 'despachos'
     and not public.fn_snapshot_despacho_oculto(le.snapshot)
     and (v_orden = '' or exists (
           select 1 from jsonb_array_elements(coalesce(le.snapshot -> 'ordenes', '[]'::jsonb)) o
            where o ->> 'order_number' = v_orden))
     and (v_fecha_txt = '' or (
           (le.snapshot -> 'despacho' ->> 'created_at')::timestamptz >= v_fecha::timestamp
           and (le.snapshot -> 'despacho' ->> 'created_at')::timestamptz < (v_fecha + 1)::timestamp))
     and (v_consecutivo = '' or (le.snapshot -> 'despacho' ->> 'consecutivo') ilike '%' || v_consecutivo || '%')
     and (v_cliente = '' or exists (
           select 1
             from jsonb_array_elements(coalesce(le.snapshot -> 'ordenes', '[]'::jsonb)) o
             join public.p_pedidosh ph on ph."PedidoNo"::text = o ->> 'order_number'
            where ph."Cliente" = v_cliente))
     and (v_factura = '' or (le.snapshot -> 'despacho' ->> 'numero_factura') = v_factura)
     and ((v_suela = '' and v_material = '' and v_color = '') or exists (
           select 1
             from jsonb_array_elements(coalesce(le.snapshot -> 'ordenes', '[]'::jsonb)) o
             join public.p_pedidosh pa on pa."PedidoNo"::text = o ->> 'order_number'
            where (v_suela = '' or pa."NombreR" = v_suela)
              and (v_material = '' or pa."MaterialP" = v_material)
              and (v_color = '' or pa."ColorP" = v_color)))
   order by (le.snapshot -> 'despacho' ->> 'created_at')::timestamptz desc;
end;
$$;

revoke all on function public.listar_despachos_eliminados(text, text, text, text, text, text, text, text) from public, anon;
grant execute on function public.listar_despachos_eliminados(text, text, text, text, text, text, text, text) to authenticated;

commit;
