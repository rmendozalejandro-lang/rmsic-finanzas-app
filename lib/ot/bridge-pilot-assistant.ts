// Explicit synthetic scope and fixed questions. Never forward a voice transcript to AI in v71.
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
