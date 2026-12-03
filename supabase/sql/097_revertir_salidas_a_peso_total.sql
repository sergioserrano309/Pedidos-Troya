-- Reversa de 097. OJO: las salidas creadas con peso total PIERDEN ese peso (se veran con 0 kg).
-- Se conservan sus pedidos, unidades y numero de bultos. Volver tambien al codigo anterior.
begin;

drop function if exists public.crear_salida_a_peso_total(text[], integer, integer, jsonb, text);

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
  coalesce(b.peso_total, 0)            as peso_total,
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

alter table public.salidas_a drop constraint if exists salidas_a_peso_total_positivo;
alter table public.salidas_a drop column if exists peso_total;

commit;
