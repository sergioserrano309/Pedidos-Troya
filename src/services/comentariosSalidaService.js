import { supabase } from '../config/supabaseClient.js';

/** Comentarios tipo chat de las Salidas(A) (SQL 096). */

/**
 * Cuántos comentarios activos tiene cada salida de la página visible.
 * @returns {Promise<Map<string, number>>} vacío si la consulta falla (p. ej. falta el SQL 096)
 */
export async function contarComentariosSalidas(salidaIds) {
  const conteo = new Map();
  if (!salidaIds?.length) return conteo;
  const { data, error } = await supabase
    .from('salida_a_comentarios')
    .select('salida_id')
    .eq('eliminado', false)
    .in('salida_id', salidaIds)
    .range(0, 4999);
  if (error) {
    console.error('[comentariosSalidaService] Error contando comentarios:', error);
    return conteo;
  }
  (data || []).forEach((f) => conteo.set(f.salida_id, (conteo.get(f.salida_id) || 0) + 1));
  return conteo;
}

export async function fetchHistorialComentariosSalida(salidaId) {
  const { data, error } = await supabase
    .from('salida_a_comentarios')
    .select('id, texto, created_by, autor_nombre, autor_rol, created_at, eliminado, eliminado_nombre, eliminado_at')
    .eq('salida_id', salidaId)
    .order('created_at', { ascending: true });
  if (error) {
    console.error('[comentariosSalidaService] Error leyendo el historial:', error);
    throw new Error(error.message || 'No se pudo cargar el historial de comentarios.');
  }
  return data || [];
}

export async function agregarComentarioSalida(salidaId, texto) {
  const { error } = await supabase.rpc('agregar_comentario_salida_a', {
    p_salida_id: salidaId,
    p_texto: String(texto ?? '').trim()
  });
  if (error) {
    console.error('[comentariosSalidaService] Error agregando el comentario:', error);
    throw new Error(error.message || 'No se pudo guardar el comentario.');
  }
}

export async function eliminarComentarioSalida(comentarioId) {
  const { error } = await supabase.rpc('eliminar_comentario_salida_a', { p_comentario_id: comentarioId });
  if (error) {
    console.error('[comentariosSalidaService] Error eliminando el comentario:', error);
    throw new Error(error.message || 'No se pudo eliminar el comentario.');
  }
}
