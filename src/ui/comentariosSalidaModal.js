import { supabase } from '../config/supabaseClient.js';
import { getState } from '../state/appState.js';
import { mostrarToast } from './toast.js';
import { confirmarEnApp } from './confirmModal.js';
import {
  fetchHistorialComentariosSalida,
  agregarComentarioSalida,
  eliminarComentarioSalida
} from '../services/comentariosSalidaService.js';

/**
 * Comentarios de una salida de Acabado (096), tipo chat. Escriben Empaque y Validador;
 * Acabado solo lee. No se editan; solo el Validador puede eliminar (queda marcado).
 * Arriba se muestra el comentario propio de la salida (el que edita el Validador).
 */

const MAX = 255;
const ROL_ETIQUETA = { acabado: 'Acabado', empaque: 'Despachos', validador: 'Validador' };

function escapeHtml(value) {
  return String(value ?? '').replace(/[&<>"']/g, (c) => ({
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
  }[c]));
}

function formatearMarca(iso) {
  return new Date(iso).toLocaleString('es-CO', {
    day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: true
  });
}

/**
 * @param {{ salidaId: string, consecutivo: string, notaSalida?: string, alCambiar?: () => void }} datos
 */
export async function abrirComentariosSalida({ salidaId, consecutivo, notaSalida = '', alCambiar }) {
  const usuario = getState().user;
  const esVal = usuario?.role === 'validador';
  const puedeEscribir = esVal || usuario?.role === 'empaque';

  const modal = document.createElement('div');
  modal.className = 'modal open';
  modal.style.zIndex = '1050';
  modal.innerHTML = `
    <div class="modal-content" role="dialog" aria-modal="true" style="max-width:560px;">
      <div class="modal-header">
        <div class="modal-title">Comentarios — Salida ${escapeHtml(consecutivo)}</div>
        <button class="modal-close" type="button" data-accion="cerrar" aria-label="Cerrar">×</button>
      </div>
      ${notaSalida ? `
      <div style="border:1px solid var(--border2); border-radius:var(--r); padding:8px 12px; margin-bottom:0.75rem;">
        <div style="font-size:11px; color:var(--text3); font-weight:600; margin-bottom:2px;">COMENTARIO DE LA SALIDA</div>
        <div style="font-size:13px; white-space:pre-wrap; word-break:break-word;">${escapeHtml(notaSalida)}</div>
      </div>` : ''}
      <div id="csm-historial" style="max-height:45vh; overflow-y:auto; display:flex; flex-direction:column; gap:10px; padding:4px 2px; margin-bottom:1rem;">
        <div style="color:var(--text3); font-size:13px; text-align:center;">Cargando...</div>
      </div>
      ${puedeEscribir ? `
      <div style="display:flex; align-items:flex-end; gap:10px;">
        <textarea id="csm-texto" maxlength="${MAX}" rows="2" placeholder="Escribe un comentario..."
          style="flex:1; min-width:0; box-sizing:border-box; padding:8px 12px; border:1.5px solid var(--border2); border-radius:var(--r); font-size:13px; font-family:inherit; resize:none;"></textarea>
        <button class="btn btn-primary" type="button" id="csm-enviar" disabled style="flex-shrink:0;">Enviar</button>
      </div>
      <div style="margin-top:6px; text-align:right;"><span id="csm-contador" style="font-size:12px; color:var(--text3);">0 / ${MAX}</span></div>
      ` : ''}
    </div>`;

  const historial = modal.querySelector('#csm-historial');
  const campo = modal.querySelector('#csm-texto');
  const contador = modal.querySelector('#csm-contador');
  const botonEnviar = modal.querySelector('#csm-enviar');

  const canal = supabase
    .channel(`comentarios-salida-${salidaId}-${Date.now()}`)
    .on('postgres_changes', { event: '*', schema: 'public', table: 'salida_a_comentarios' }, () => cargar())
    .subscribe();

  const cerrar = () => {
    document.removeEventListener('keydown', alTeclear, true);
    supabase.removeChannel(canal);
    modal.remove();
  };
  const alTeclear = (e) => {
    if (e.key === 'Escape') {
      e.stopPropagation();
      cerrar();
    }
  };

  function burbuja(c) {
    const rol = ROL_ETIQUETA[String(c.autor_rol).toLowerCase()] || c.autor_rol;
    const propio = c.created_by === usuario?.id;
    const lado = propio ? 'align-self:flex-end;' : 'align-self:flex-start;';
    const fondo = propio ? 'background:var(--blue-bg); border-color:transparent;' : 'background:var(--bg); border-color:var(--border);';
    const base = `${lado} max-width:88%; min-width:55%; box-sizing:border-box; border:1px solid; border-radius:12px; padding:8px 12px;`;
    const cabecera = `
      <div style="font-size:11px; color:var(--text2); margin-bottom:4px;">
        <strong style="color:var(--text);">${escapeHtml(c.autor_nombre)}</strong> (${escapeHtml(rol)}) · ${formatearMarca(c.created_at)}
      </div>`;
    if (c.eliminado) {
      return `
        <div style="${base} background:transparent; border-style:dashed; border-color:var(--border2);">
          ${cabecera}
          <div style="font-size:13px; color:var(--text3); text-decoration:line-through; white-space:pre-wrap; word-break:break-word;">${escapeHtml(c.texto)}</div>
          <div style="font-size:11px; color:var(--red-text); margin-top:4px;">Eliminado por ${escapeHtml(c.eliminado_nombre || '—')} · ${formatearMarca(c.eliminado_at)}</div>
        </div>`;
    }
    return `
      <div style="${base} ${fondo}">
        ${cabecera}
        <div style="display:flex; justify-content:space-between; align-items:flex-start; gap:8px;">
          <div style="font-size:13px; white-space:pre-wrap; word-break:break-word;">${escapeHtml(c.texto)}</div>
          ${esVal ? `<button type="button" class="btn-eliminar-registro" data-eliminar-com="${escapeHtml(c.id)}" title="Eliminar comentario" aria-label="Eliminar comentario" style="width:22px; height:22px; padding:0; font-size:14px; flex-shrink:0;">×</button>` : ''}
        </div>
      </div>`;
  }

  async function cargar() {
    try {
      const filas = await fetchHistorialComentariosSalida(salidaId);
      const alFinal = historial.scrollTop + historial.clientHeight >= historial.scrollHeight - 40;
      historial.innerHTML = filas.length
        ? filas.map(burbuja).join('')
        : '<div style="color:var(--text3); font-size:13px; text-align:center;">Aún no hay comentarios en esta salida.</div>';
      if (alFinal) historial.scrollTop = historial.scrollHeight;
    } catch (err) {
      historial.innerHTML = `<div style="color:var(--red-text); font-size:13px; text-align:center;">${escapeHtml(err.message)}</div>`;
    }
  }

  function actualizarEntrada() {
    if (!campo) return;
    contador.textContent = `${campo.value.length} / ${MAX}`;
    botonEnviar.disabled = campo.value.trim() === '';
  }

  async function enviar() {
    const texto = campo.value.trim();
    if (!texto) return;
    botonEnviar.disabled = true;
    try {
      await agregarComentarioSalida(salidaId, texto);
      campo.value = '';
      actualizarEntrada();
      await cargar();
      historial.scrollTop = historial.scrollHeight;
      alCambiar?.();
    } catch (err) {
      mostrarToast(err.message, 'error');
      actualizarEntrada();
    }
  }

  async function eliminar(id) {
    const ok = await confirmarEnApp({
      titulo: 'Eliminar comentario',
      detalle: 'El comentario no se borra: queda en el historial marcado como eliminado, con tu nombre y la fecha.',
      textoConfirmar: 'Eliminar',
      estiloConfirmar: 'danger'
    });
    if (!ok) return;
    try {
      await eliminarComentarioSalida(id);
      await cargar();
      alCambiar?.();
    } catch (err) {
      mostrarToast(err.message, 'error');
    }
  }

  modal.addEventListener('click', (e) => {
    if (e.target === modal) return cerrar();
    const boton = e.target.closest?.('button');
    if (!boton) return;
    if (boton.dataset.accion === 'cerrar') cerrar();
    else if (boton.id === 'csm-enviar') enviar();
    else if (boton.dataset.eliminarCom) eliminar(boton.dataset.eliminarCom);
  });
  campo?.addEventListener('input', actualizarEntrada);
  campo?.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) {
      e.preventDefault();
      enviar();
    }
  });
  document.addEventListener('keydown', alTeclear, true);

  document.body.appendChild(modal);
  campo?.focus();
  await cargar();
  historial.scrollTop = historial.scrollHeight;
}
