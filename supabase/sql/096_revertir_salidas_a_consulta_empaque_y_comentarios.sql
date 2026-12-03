-- Reversa de 096 (BORRA los comentarios de las salidas y quita la consulta de Empaque).
begin;

do $$
begin
  if exists (
    select 1 from pg_publication_tables
     where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'salida_a_comentarios'
  ) then
    alter publication supabase_realtime drop table public.salida_a_comentarios;
  end if;
end
$$;

drop function if exists public.agregar_comentario_salida_a(uuid, text);
drop function if exists public.eliminar_comentario_salida_a(uuid);
drop table if exists public.salida_a_comentarios;
drop function if exists public.fn_salida_a_comentarios_inmutable();

do $$
declare
  t text;
begin
  foreach t in array array['salidas_a', 'salida_a_ordenes', 'salida_a_bultos', 'salida_a_orden_bultos', 'salida_a_orden_items']
  loop
    execute format('drop policy if exists %I on public.%I', t || '_select', t);
    execute format(
      'create policy %I on public.%I for select to authenticated using (exists (select 1 from public.profiles pr where pr.auth_id = auth.uid() and lower(pr.role) in (''acabado'', ''validador'')))',
      t || '_select', t);
  end loop;
end
$$;

commit;
