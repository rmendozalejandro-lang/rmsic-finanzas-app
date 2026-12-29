import type { SupabaseClient } from '@supabase/supabase-js'

// One read contract for the established assistant and an isolated read-only
// integration check. The caller must validate membership, OT and case first.
// The caller supplies its own authorized client; this helper never constructs
// a privileged client, invokes a provider or writes any data.
export async function loadVivaAssistantCaseData(db: SupabaseClient, empresaId: string, casoId: string) {
  return Promise.all([
    db
      .from('asistente_casos')
      .select('id,titulo,descripcion_inicial,estado')
      .eq('id', casoId)
      .eq('empresa_id', empresaId)
      .maybeSingle(),
    db
      .from('asistente_sesiones')
      .select('id,estado,iniciado_at')
      .eq('caso_id', casoId)
      .eq('empresa_id', empresaId)
      .eq('estado', 'en_curso')
      .order('iniciado_at', { ascending: false })
      .limit(1)
      .maybeSingle(),
    db
      .from('asistente_eventos')
      .select('id,tipo_evento,nivel_certeza,autor_tipo,texto_original,ocurrido_at,estado_validacion')
      .eq('caso_id', casoId)
      .eq('empresa_id', empresaId)
      .eq('estado', 'activo')
      // Las respuestas anteriores de IA se mantienen en la trazabilidad, no como evidencia de entrada.
      .neq('tipo_evento', 'respuesta_ia')
      .order('ocurrido_at', { ascending: false })
      .limit(30),
    db
      .from('asistente_decisiones')
      .select('id,evento_id,actor_tipo,actor_nombre_snapshot,decision,motivo,decidido_at')
      .eq('caso_id', casoId)
      .eq('empresa_id', empresaId)
      .order('decidido_at', { ascending: true }),
    db
      .from('asistente_evento_relaciones')
      .select('id,evento_origen_id,evento_destino_id,tipo_relacion,observacion,created_at,activo')
      .eq('caso_id', casoId)
      .eq('empresa_id', empresaId)
      .eq('activo', true)
      .order('created_at', { ascending: true }),
  ])
}

export function validateVivaAssistantCaseData(data: Awaited<ReturnType<typeof loadVivaAssistantCaseData>>, caseID: string) {
  const [caso, sesion, eventos, decisiones, relaciones] = data
  if (caso.error || sesion.error || eventos.error || decisiones.error || relaciones.error ||
      !caso.data || caso.data.id !== caseID || !eventos.data || !decisiones.data || !relaciones.data) return null
  return {
    eventos: eventos.data.length,
    decisiones: decisiones.data.length,
    relaciones: relaciones.data.length,
    limite_eventos: 30,
  }
}
