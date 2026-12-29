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

// V74 accepts exactly our bounded mono PCM WAV format. Nothing is stored.
// Maximum 20 seconds at 48 kHz; 1,920,044 bytes + small multipart overhead.
export const MAX_PILOT_AUDIO_BYTES = 1_920_044

export function validPilotWav(bytes: Uint8Array): boolean {
  if (bytes.length <= 44 || bytes.length > MAX_PILOT_AUDIO_BYTES) return false
  const d = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength)
  const four = (offset: number) => String.fromCharCode(...bytes.subarray(offset, offset + 4))
  const rate = d.getUint32(24, true)
  const size = d.getUint32(40, true)
  return four(0) === 'RIFF' && d.getUint32(4, true) === bytes.length - 8 &&
    four(8) === 'WAVE' && four(12) === 'fmt ' && d.getUint32(16, true) === 16 &&
    d.getUint16(20, true) === 1 && d.getUint16(22, true) === 1 &&
    rate >= 8000 && rate <= 48000 && d.getUint32(28, true) === 2 * rate &&
    d.getUint16(32, true) === 2 && d.getUint16(34, true) === 16 &&
    four(36) === 'data' && size === bytes.length - 44 && size % 2 === 0 && size <= rate * 40
}

export type PilotPriorTurn = { pregunta: string; respuesta: string }

// Only one small, explicitly authorized textual exchange; never trusted as evidence.
export function parsePilotPriorTurn(raw: unknown): PilotPriorTurn | null {
  if (typeof raw !== 'string' || raw.length > 12_000) return null
  let value: unknown
  try { value = JSON.parse(raw) } catch { return null }
  if (!value || typeof value !== 'object' || Array.isArray(value)) return null
  const v = value as Record<string, unknown>
  if (Object.keys(v).length !== 2 || typeof v.pregunta !== 'string' || typeof v.respuesta !== 'string') return null
  const pregunta = v.pregunta.trim(), respuesta = v.respuesta.trim()
  if (!pregunta || pregunta.length > 990 || !respuesta || respuesta.length > 2000) return null
  if (!pilotAudioQuestion({empresa_id:pilotFixture.company,ot_id:pilotFixture.order,caso_id:pilotFixture.case}, pregunta)) return null
  if (/[\u0000-\u0008\u000B-\u001F\u007F]/.test(respuesta) || /[\w.+-]+@[\w.-]+\.[a-z]{2,}|\b\d{1,2}\.\d{3}\.\d{3}-[\dkK]\b|\+56[\s-]*9(?:[\s-]*\d){8}\b|\b(?:contrase(?:ña|na)|password|api[ _-]?key|token|clave secreta)\s*[:=]/i.test(respuesta)) return null
  return { pregunta, respuesta }
}

export async function parsePilotAudioForm(form: FormData) {
  const keys = ['empresa_id','ot_id','caso_id','consulta_ficticia','audio_consentido','audio']
  const hasPrior = form.has('turno_anterior') || form.has('contexto_consentido')
  if (hasPrior) keys.push('turno_anterior','contexto_consentido')
  if ([...form.keys()].length !== keys.length || keys.some(key => form.getAll(key).length !== 1)) return null
  const empresa_id = form.get('empresa_id'), ot_id = form.get('ot_id'), caso_id = form.get('caso_id')
  const audio = form.get('audio')
  if (typeof empresa_id !== 'string' || typeof ot_id !== 'string' || typeof caso_id !== 'string' ||
    !matchesPilotFixture(empresa_id, ot_id, caso_id) ||
    form.get('consulta_ficticia') !== 'true' || form.get('audio_consentido') !== 'true' ||
    !(audio instanceof File) || audio.type !== 'audio/wav' || audio.size > MAX_PILOT_AUDIO_BYTES ||
    !validPilotWav(new Uint8Array(await audio.arrayBuffer()))) return null
  const priorTurn = hasPrior ? parsePilotPriorTurn(form.get('turno_anterior')) : null
  if (hasPrior && (form.get('contexto_consentido') !== 'true' || !priorTurn)) return null
  return { empresa_id, ot_id, caso_id, audio, ...(priorTurn ? { priorTurn } : {}) }
}

// The explicit per-recording button is a directed invocation in this experiment.
// Keep the actual provider transcript unchanged for display. Never dispatch local
// actions from cloud transcription; this path can only ask a read-only question.
export function pilotAudioQuestion(scope: {empresa_id:string; ot_id:string; caso_id:string}, transcript: string) {
  const clean = transcript.trim()
  if (!clean || clean.length > 990) return null
  const directed = /^(?:(?:hey|oye)[\s,]+)?tralixia\b[\s,.:;!?¿¡]+\S/i.test(clean)
    ? clean : 'Tralixia, ' + clean
  return parsePilotQuery({...scope, pregunta: directed, consulta_ficticia: true})
}

// This provider adapter is deliberately confined to Bridge's exact synthetic
// case and isolated preview. The existing general OT Viva route is untouched.
// Caller must first perform authenticated RLS/fixture/capability/quota checks.
export async function transcribeSyntheticPilotAudio(
  input: {empresa_id: string; ot_id: string; caso_id: string; audio: File; consent: boolean},
  openAiKey: string,
  env: { [key: string]: string | undefined },
): Promise<string> {
  if (env.VERCEL_ENV !== 'preview' || env.TRALIXIA_BRIDGE_PILOT !== 'true' ||
      env.BRIDGE_SUPABASE_URL !== 'https://epxtdmmggsqwpcmlykoq.supabase.co' ||
      input.consent !== true || !matchesPilotFixture(input.empresa_id, input.ot_id, input.caso_id) ||
      input.audio.type !== 'audio/wav' || input.audio.size > MAX_PILOT_AUDIO_BYTES ||
      !validPilotWav(new Uint8Array(await input.audio.arrayBuffer()))) throw Error('Audio ficticio no autorizado.')
  const form = new FormData()
  form.append('file', input.audio, 'pregunta.wav')
  form.append('model', 'gpt-4o-mini-transcribe') // same model as OT Viva
  form.append('language', 'es')
  // Same literal-transcription policy as OT Viva: no vocabulary prompt.
  const response = await fetch('https://api.openai.com/v1/audio/transcriptions', {
    method: 'POST', headers: { Authorization: `Bearer ${openAiKey}` }, body: form,
  })
  if (!response.ok) throw Error('Transcripción ficticia no disponible.')
  const data = await response.json()
  const text = typeof data?.text === 'string' ? data.text.trim() : ''
  if (!text) throw Error('No se detectó voz clara.')
  return text
}

// V79 temporary quota extension: UTC day only; automatically returns to five.
export function pilotDailyQuota(now = new Date()): number {
  return now.toISOString().slice(0, 10) === '2026-12-29' ? 25 : 5
}

// V84: explicitly confirmed local transcript only. The same central engine
// receives the natural question, without the audio provider or fixed intents.
export function parsePilotConfirmedText(body: unknown): { query: PilotQuery; priorTurn?: PilotPriorTurn } | null {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return null
  const b = body as Record<string, unknown>
  const keys = ['empresa_id','ot_id','caso_id','consulta_ficticia','texto_consentido','pregunta']
  const hasPrior = Object.hasOwn(b,'turno_anterior') || Object.hasOwn(b,'contexto_consentido')
  if (hasPrior) keys.push('turno_anterior','contexto_consentido')
  if (Object.keys(b).length !== keys.length || keys.some(k => !Object.hasOwn(b,k)) ||
      b.consulta_ficticia !== true || b.texto_consentido !== true ||
      typeof b.empresa_id !== 'string' || typeof b.ot_id !== 'string' || typeof b.caso_id !== 'string' ||
      !matchesPilotFixture(b.empresa_id,b.ot_id,b.caso_id) || typeof b.pregunta !== 'string') return null
  const command = b.pregunta.normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase()
    .replace(/[^a-z0-9 ]/g,' ').trim().replace(/\s+/g,' ').replace(/^(?:(?:hey|oye) )?tralixia /,'')
  if (/^(?:nueva consulta|enviar consulta|si autorizo|si envia la consulta|no autorizo|no cancelar|descartar consulta|cancelar consulta|finalizar conversacion)$/.test(command)) return null
  const query = pilotAudioQuestion({empresa_id:b.empresa_id,ot_id:b.ot_id,caso_id:b.caso_id}, b.pregunta)
  if (!query) return null
  const priorTurn = hasPrior ? parsePilotPriorTurn(b.turno_anterior) : null
  if (hasPrior && (b.contexto_consentido !== true || !priorTurn)) return null
  return { query, ...(priorTurn ? { priorTurn } : {}) }
}
