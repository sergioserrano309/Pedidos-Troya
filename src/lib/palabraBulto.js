import { getState } from '../state/appState.js';

/**
 * En Salidas(A) el usuario Acabado le dice "Canasto" a lo que los demás ven como "Bulto".
 * Es solo la palabra en pantalla y en el PDF: los datos son los mismos. No aplica a Despachos.
 */
export function nombreBulto() {
  return getState().user?.role === 'acabado'
    ? { uno: 'Canasto', varios: 'Canastos' }
    : { uno: 'Bulto', varios: 'Bultos' };
}

/**
 * Cambia la palabra en los textos FIJOS de una parte de la pantalla (títulos, etiquetas, avisos).
 * Se aplica en los dos sentidos, porque otro usuario puede iniciar sesión en la misma pestaña.
 */
export function ajustarPalabraBulto(raiz) {
  if (!raiz) return;
  const aCanasto = nombreBulto().uno === 'Canasto';
  const recorrido = document.createTreeWalker(raiz, NodeFilter.SHOW_TEXT);
  while (recorrido.nextNode()) {
    const nodo = recorrido.currentNode;
    const nuevo = aCanasto
      ? nodo.nodeValue.replace(/Bulto/g, 'Canasto').replace(/bulto/g, 'canasto').replace(/BULTO/g, 'CANASTO')
      : nodo.nodeValue.replace(/Canasto/g, 'Bulto').replace(/canasto/g, 'bulto').replace(/CANASTO/g, 'BULTO');
    if (nuevo !== nodo.nodeValue) nodo.nodeValue = nuevo;
  }
}
