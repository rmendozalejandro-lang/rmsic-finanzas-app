import { NextRequest, NextResponse } from 'next/server'
import { createClient } from '@supabase/supabase-js'
import { canAccessModuleByRoleAndCompany } from '@/lib/auth/permissions'

export const dynamic = 'force-dynamic'
export const runtime = 'nodejs'

function reply(body: unknown, status = 200) {
  return NextResponse.json(body, { status, headers: { 'Cache-Control': 'no-store' } })
}
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

export async function POST(request: NextRequest) {
  if (process.env.TRALIXIA_BRIDGE_PILOT !== 'true' || process.env.VERCEL_ENV !== 'preview') return reply({ error: 'Piloto no habilitado.' }, 404)
  const url = process.env.BRIDGE_SUPABASE_URL
  const key = process.env.BRIDGE_SUPABASE_PUBLISHABLE_KEY
  if (url !== 'https://epxtdmmggsqwpcmlykoq.supabase.co' || !key?.startsWith('sb_publishable_')) return reply({ error: 'Configuración no disponible.' }, 503)
  const token = request.headers.get('authorization')?.match(/^Bearer ([^\s]+)$/i)?.[1]
  if (!token) return reply({ error: 'Sesión requerida.' }, 401)
  const db = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false }, global: { headers: { Authorization: 'Bearer ' + token } } })
  const { data: { user }, error: authError } = await db.auth.getUser(token)
  if (authError || !user) return reply({ error: 'Sesión no válida.' }, 401)
  const raw = await request.text()
  if (raw.length > 24000) return reply({ error: 'Solicitud demasiado extensa.' }, 413)
  let body
  try { body = JSON.parse(raw) } catch { return reply({ error: 'Solicitud inválida.' }, 400) }
  if (!body || typeof body !== 'object' || Array.isArray(body) || body.confirmado !== true) return reply({ error: 'Confirmación requerida.' }, 400)
  const { id, empresa_id, ot_id, caso_id, sesion_id } = body
  if (![id, empresa_id, ot_id, caso_id, sesion_id].every(v => typeof v === 'string' && uuid.test(v))) return reply({ error: 'Contexto inválido.' }, 400)
  const texto = typeof body.texto === 'string' ? body.texto.trim() : ''
  if (!texto || Array.from(texto).length > 4000) return reply({ error: 'Observación inválida.' }, 400)
  const depurado = body.texto_depurado === undefined ? null : typeof body.texto_depurado === 'string' ? body.texto_depurado.trim() : ''
  if (depurado !== null && (!depurado || Array.from(depurado).length > 4000)) return reply({ error: 'Texto depurado inválido.' }, 400)
  // Final report approval is a distinct workflow; never mark it validated here.
  const [membership, company, modules] = await Promise.all([
    db.from('usuario_empresas').select('rol').eq('usuario_id', user.id).eq('empresa_id', empresa_id).eq('activo', true).maybeSingle(),
    db.from('empresas').select('id').eq('id', empresa_id).eq('activa', true).maybeSingle(),
    db.from('empresa_modulos').select('modulo').eq('empresa_id', empresa_id).eq('habilitado', true)
  ])
  if (membership.error || company.error || modules.error) return reply({ error: 'No se pudieron verificar permisos.' }, 503)
  if (!membership.data || !company.data || !canAccessModuleByRoleAndCompany(membership.data.rol, 'ot', (modules.data || []).map(m => m.modulo))) return reply({ error: 'Acceso denegado.' }, 403)
  let orderQuery = db.from('ot_ordenes_trabajo').select('id').eq('id', ot_id).eq('empresa_id', empresa_id)
  if (membership.data.rol === 'tecnico_ot') orderQuery = orderQuery.or('tecnico_responsable_id.eq.' + user.id + ',created_by.eq.' + user.id)
  const [order, link] = await Promise.all([
    orderQuery.maybeSingle(),
    db.from('asistente_caso_ots').select('caso_id').eq('empresa_id', empresa_id).eq('ot_id', ot_id).eq('caso_id', caso_id).maybeSingle()
  ])
  if (order.error || link.error) return reply({ error: 'No se pudo verificar la OT.' }, 503)
  if (!order.data || !link.data) return reply({ error: 'OT o caso no autorizado.' }, 403)
  const columns = 'id,empresa_id,caso_id,sesion_id,tipo_evento,texto_original,texto_depurado,autor_usuario_id,ocurrido_at'
  const read = () => db.from('asistente_eventos').select(columns).eq('id', id).maybeSingle()
  const matches = (row: any) => row && row.id === id.toLowerCase() && row.empresa_id === empresa_id.toLowerCase() && row.caso_id === caso_id.toLowerCase() && row.sesion_id === sesion_id.toLowerCase() && row.autor_usuario_id === user.id && row.tipo_evento === 'observacion' && row.texto_original === texto && row.texto_depurado === depurado
  const existing = await read()
  if (existing.error) return reply({ error: 'No se pudo verificar el registro.' }, 503)
  if (existing.data) return matches(existing.data) ? reply({ guardado: true, id: existing.data.id, ocurrido_at: existing.data.ocurrido_at }) : reply({ error: 'Conflicto de identificador.' }, 409)
  const active = await db.from('asistente_sesiones').select('id').eq('id', sesion_id).eq('caso_id', caso_id).eq('empresa_id', empresa_id).eq('estado', 'en_curso').maybeSingle()
  if (active.error) return reply({ error: 'No se pudo verificar la sesión.' }, 503)
  if (!active.data) return reply({ error: 'La sesión técnica ya no está activa.' }, 409)
  const saved = await db.from('asistente_eventos').insert({ id, empresa_id, caso_id, sesion_id, tipo_evento: 'observacion', texto_original: texto, texto_depurado: depurado }).select(columns).single()
  if (!saved.error && matches(saved.data)) return reply({ guardado: true, id: saved.data.id, ocurrido_at: saved.data.ocurrido_at }, 201)
  if (saved.error?.code === '23505') {
    const retry = await read()
    if (!retry.error && retry.data && matches(retry.data)) return reply({ guardado: true, id: retry.data.id, ocurrido_at: retry.data.ocurrido_at })
    return reply({ error: 'Conflicto de identificador.' }, 409)
  }
  return reply({ error: 'No se pudo confirmar el guardado.' }, 503)
}
