// Explicit synthetic scope. V73 adds opt-in open questions in this fixture only.
export const pilotFixture = {
  "company": "10000000-0000-4000-8000-000000000001",
  "order": "71000000-0000-4000-8000-000000000001",
  "case": "71000000-0000-4000-8000-000000000002",
  "title": "PILOTO IA FICTICIO - Banco de pruebas",
  "events": [
    {
      "id": "71000000-0000-4000-8000-000000000004",
      "text": "Ejercicio ficticio: el operador informa que el motor de demostración se detiene de forma intermitente."
    },
    {
      "id": "71000000-0000-4000-8000-000000000005",
      "text": "Ejercicio ficticio: el técnico registró 24 Vdc en la alimentación de control. No se ha confirmado una causa."
    }
  ]
} as const
export const pilotQuestions = {
  summary: 'Resume todos los problemas y antecedentes de esta OT ficticia. Distingue hechos y reportes; indica lo desconocido.',
  facts: '¿Qué hechos y hallazgos están registrados y cuáles son solo reportes?',
  measurements: '¿Qué mediciones se registraron? Conserva exactamente las unidades.',
  hypotheses: '¿Hay una causa confirmada? Distingue hipótesis de hechos.',
  decisions: '¿Qué decisiones humanas estructuradas hay? No inventes decisiones.',
  pending: '¿Qué verificaciones técnicas faltan? Propón solo verificaciones seguras y distingue propuestas de hechos.',
} as const

export function pilotQuestion(intent: unknown): string | null {
  return typeof intent === 'string' && Object.hasOwn(pilotQuestions, intent)
    ? pilotQuestions[intent as keyof typeof pilotQuestions] : null
}

export function matchesPilotFixture(empresa: unknown, ot: unknown, caso: unknown) {
  return empresa === pilotFixture.company && ot === pilotFixture.order && caso === pilotFixture.case
}

type Evidence = { id: string; texto_original: string; tipo_evento: string; autor_tipo: string; nivel_certeza: unknown; estado_validacion: unknown }
export function isSyntheticEvidence(events: readonly Evidence[], decisions: readonly unknown[], relations: readonly unknown[]) {
  return events.length === pilotFixture.events.length && decisions.length === 0 && relations.length === 0 &&
    pilotFixture.events.every(expected => events.some(e => e.id === expected.id && e.texto_original === expected.text &&
      e.tipo_evento === 'observacion' && e.autor_tipo === 'humano' && e.nivel_certeza === null && e.estado_validacion === null))
}

// The consent flag is explicit, never inferred from a voice transcript. These
// checks reduce accidental disclosure but cannot establish that arbitrary text
// is fictional; the informed pilot operator must use only synthetic questions.
export type PilotQuery = { pregunta: string; abierta: boolean }
export function parsePilotQuery(body: unknown): PilotQuery | null {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return null
  const b = body as Record<string, unknown>
  if (!matchesPilotFixture(b.empresa_id,b.ot_id,b.caso_id)) return null
  const common = ['empresa_id','ot_id','caso_id']
  if (Object.hasOwn(b, 'intencion')) {
    if (Object.keys(b).some(k => ![...common, 'intencion'].includes(k))) return null
    const pregunta = pilotQuestion(b.intencion)
    return pregunta ? { pregunta, abierta: false } : null
  }
  if (Object.keys(b).some(k => ![...common, 'pregunta', 'consulta_ficticia'].includes(k)) ||
      b.consulta_ficticia !== true || typeof b.pregunta !== 'string') return null
  const pregunta = b.pregunta.trim()
  if (!pregunta || pregunta.length > 1000 || /[\u0000-\u001F\u007F]/.test(pregunta)) return null
  if (!/^(?:(?:hey|oye)[\s,]+)?tralixia\b[\s,.:;!?¿¡]+\S/i.test(pregunta)) return null
  // Block common obvious personal identifiers and credential patterns.
  // No blanket number filter: voltage, current, units and measurements remain intact.
  if (/[\w.+-]+@[\w.-]+\.[a-z]{2,}/i.test(pregunta) ||
      /\b\d{1,2}\.\d{3}\.\d{3}-[\dkK]\b/.test(pregunta) ||
      /\+56[\s-]*9(?:[\s-]*\d){8}\b/.test(pregunta) ||
      /\b(?:contrase(?:ña|na)|password|api[ _-]?key|token|clave secreta)\s*[:=]/i.test(pregunta)) return null
  return { pregunta, abierta: true }
}
