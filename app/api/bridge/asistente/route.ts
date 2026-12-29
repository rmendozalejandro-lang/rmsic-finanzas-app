import { NextRequest, NextResponse } from 'next/server'
import { createClient } from '@supabase/supabase-js'
import { GET as verifyContext } from '../context/route'
import { loadVivaAssistantCaseData, validateVivaAssistantCaseData } from '@/lib/ot/viva-assistant-context'
import { generateVivaAssistantReply } from '@/lib/ot/viva-assistant-engine'
import { pilotDailyQuota, pilotFixture, parsePilotQuery, matchesPilotFixture, isSyntheticEvidence, parsePilotAudioForm, parsePilotConfirmedText, pilotAudioQuestion, transcribeSyntheticPilotAudio } from '@/lib/ot/bridge-pilot-assistant'

export const runtime = 'nodejs'
export const dynamic = 'force-dynamic'
export const maxDuration = 60

function reply(body: unknown, status = 200) {
  return NextResponse.json(body, { status, headers: { 'Cache-Control': 'no-store' } })
}

export async function POST(request: NextRequest) {
  // Separate, preview-only entrypoint; never fall back to the production DB.
  if (process.env.TRALIXIA_BRIDGE_PILOT !== 'true' || process.env.VERCEL_ENV !== 'preview')
    return reply({ error: 'Piloto no habilitado.' }, 404)
  const url = process.env.BRIDGE_SUPABASE_URL
  const key = process.env.BRIDGE_SUPABASE_PUBLISHABLE_KEY
  if (url !== 'https://epxtdmmggsqwpcmlykoq.supabase.co' || !key?.startsWith('sb_publishable_'))
    return reply({ error: 'Configuración del piloto no disponible.' }, 503)
  const token = request.headers.get('authorization')?.match(/^Bearer ([^\s]+)$/i)?.[1]
  if (!token) return reply({ error: 'Sesión requerida.' }, 401)
  try {
    const started = performance.now()
    const multipart = request.headers.get('content-type')?.toLowerCase().startsWith('multipart/form-data;') === true
    let body: { empresa_id: string; ot_id: string; caso_id: string }
    let audio: File | null = null
    let priorTurn: { pregunta: string; respuesta: string } | undefined
    let query: ReturnType<typeof parsePilotQuery> = null
    if (multipart) {
      const length = Number(request.headers.get('content-length') || 0)
      if (length > 2_000_000) return reply({ error: 'Audio ficticio supera el límite.' }, 413)
      const parsed = await parsePilotAudioForm(await request.formData())
      if (!parsed) return reply({ error: 'Audio ficticio no autorizado o formato no válido.' }, 400)
      const { audio: recording, priorTurn: previous, ...scope } = parsed
      priorTurn = previous
      audio = recording
      body = scope
    } else {
      const raw = await request.text()
      if (raw.length > 16000) return reply({ error: 'Consulta no permitida.' }, 400)
      let candidate
      try { candidate = JSON.parse(raw) } catch { return reply({ error: 'Consulta no válida.' }, 400) }
      if (!matchesPilotFixture(candidate?.empresa_id, candidate?.ot_id, candidate?.caso_id))
        return reply({ error: 'IA solo disponible en la OT 71 ficticia del piloto.' }, 403)
      if (Object.hasOwn(candidate, 'texto_consentido')) {
        const parsed = parsePilotConfirmedText(candidate)
        if (parsed) { query = parsed.query; priorTurn = parsed.priorTurn }
      } else if (raw.length <= 4096) {
        query = parsePilotQuery(candidate)
      }
      if (!query) return reply({ error: 'Consulta de prueba no permitida. Usa solo datos ficticios, sin datos personales ni credenciales.' }, 400)
      body = {empresa_id:candidate.empresa_id, ot_id:candidate.ot_id, caso_id:candidate.caso_id}
    }
    const { empresa_id: empresaId, ot_id: otId, caso_id: casoId } = body
    const authorizationStarted = performance.now()
    // Reuse the established authorization and RLS-scoped dry run.
    const checkURL = new URL('/api/bridge/context', request.url)
    checkURL.search = new URLSearchParams({ empresa: empresaId, ot: otId, validar_asistente: '1' }).toString()
    const checked = await verifyContext(new NextRequest(checkURL, { headers: { Authorization: 'Bearer ' + token } }))
    if (!checked.ok) return checked
    const scope = await checked.json()
    if (!scope.usuario || scope.empresaId !== empresaId || scope.otId !== otId || scope.casoId !== casoId ||
        scope.estado !== 'contexto_validado' || scope.iaInvocada !== false)
      return reply({ error: 'Contexto no autorizado.' }, 403)

    const authorizationMs = Math.round(performance.now() - authorizationStarted)
    const evidenceStarted = performance.now()
    const db = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false },
      global: { headers: { Authorization: 'Bearer ' + token } } })
    const capacity = await db.from('empresa_capacidades').select('habilitado,configuracion')
      .eq('empresa_id', empresaId).eq('capacidad','bridge_asistente_ia').maybeSingle()
    const config = capacity.data?.configuracion
    if (capacity.error || capacity.data?.habilitado !== true || config?.usuario_id !== scope.usuario ||
        config?.ot_id !== otId || config?.caso_id !== casoId)
      return reply({ error: 'Asistente ficticio no habilitado para esta sesión.' }, 403)
    const data = await loadVivaAssistantCaseData(db, empresaId, casoId)
    const [caso, , eventos, decisiones, relaciones] = data
    if (!validateVivaAssistantCaseData(data, casoId) || !caso.data || !eventos.data || !decisiones.data || !relaciones.data ||
        caso.data.titulo !== pilotFixture.title || caso.data.estado !== 'activo' ||
        !isSyntheticEvidence(eventos.data, decisiones.data, relaciones.data))
      return reply({ error: 'El caso ficticio cambió. No se enviarán antecedentes a IA.' }, 409)
    const evidenceMs = Math.round(performance.now() - evidenceStarted)
    const openAiKey = process.env.OPENAI_API_KEY
    if (!openAiKey) return reply({ error: 'La clave de IA del entorno de pruebas no está configurada.' }, 503)
    // Unique daily slots remain effective under concurrency or serverless restarts.
    // No quota is restored after a provider failure (a request may have been billed).
    const quotaStarted = performance.now()
    const dailyQuota = pilotDailyQuota()
    let reserved = false
    for (let slot = 1; slot <= dailyQuota; slot++) {
      const claim = await db.from('bridge_ai_quota').insert({ usuario_id: scope.usuario, slot })
      if (!claim.error) { reserved = true; break }
      if (claim.error.code !== '23505') return reply({ error: 'No se pudo verificar el límite del piloto.' }, 503)
    }
    if (!reserved) return reply({ error: `Límite de ${dailyQuota} consultas diarias del piloto alcanzado.` }, 429)
    // The same daily attempt covers one transcription + one central reply.
    // No audio leaves the pilot until all scope/evidence/quota checks succeeded.
    const quotaMs = Math.round(performance.now() - quotaStarted)
    const transcriptionStarted = performance.now()
    let transcripcion: string | undefined
    if (audio) {
      try { transcripcion = await transcribeSyntheticPilotAudio({ ...body, audio, consent: true }, openAiKey, process.env) }
      catch { return reply({ error: 'No se pudo transcribir la pregunta ficticia. No se registró ningún evento.' }, 502) }
      query = pilotAudioQuestion(body, transcripcion)
      if (!query) return reply({ error: 'Transcripción no apta para la consulta ficticia. No se consultó al asistente.' }, 400)
    }
    if (!query) return reply({ error: 'Consulta no permitida.' }, 400)
    const { pregunta } = query
    const transcriptionMs = audio ? Math.round(performance.now() - transcriptionStarted) : 0
    const modelStarted = performance.now()
    const respuesta = await generateVivaAssistantReply({
      ot: { id: otId, empresa_id: empresaId, folio: 71, titulo: pilotFixture.title,
        descripcion_solicitud: 'Ejercicio sintético sin equipos ni clientes reales.' },
      pregunta, caso: caso.data, eventos: eventos.data, decisiones: [], relaciones: [],
      // The exact fixture has already been verified: both predefined and open
      // questions use all two events, avoiding a redundant evidence-selection call.
      syntheticPilot: true,
      // The Bridge text path is also read through the lenses; reuse the
      // existing oral-response policy without changing the central OT route.
      voiceBrief: true,
      priorTurn,
      openAiKey, openAiModel: process.env.OPENAI_MODEL || 'gpt-5.5'
    })
    // Only elapsed milliseconds; never include text, identifiers, audio or token.
    console.info('bridge_pilot_timing', JSON.stringify({ authorizationMs, evidenceMs, quotaMs, transcriptionMs,
      modelMs: Math.round(performance.now() - modelStarted), totalMs: Math.round(performance.now() - started) }))
    return reply({ usuario: scope.usuario, empresaId, otId, casoId, respuesta, iaInvocada: true, ...(transcripcion === undefined ? {} : { transcripcion }) })
  } catch {
    // Never return provider internals, credentials or text to diagnostic logs.
    return reply({ error: 'La consulta al asistente no pudo completarse. Tus observaciones no se modificaron.' }, 502)
  }
}
