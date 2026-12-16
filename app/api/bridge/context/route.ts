import { NextRequest, NextResponse } from 'next/server'
import { createClient } from '@supabase/supabase-js'
import { canAccessModuleByRoleAndCompany } from '@/lib/auth/permissions'

export const dynamic = 'force-dynamic'
export const runtime = 'nodejs'

function reply(body: unknown, status = 200) {
  return NextResponse.json(body, { status, headers: { 'Cache-Control': 'no-store' } })
}

export async function GET(request: NextRequest) {
  // Explicit opt-in for an isolated test deployment only.
  if (process.env.TRALIXIA_BRIDGE_PILOT !== 'true' || process.env.VERCEL_ENV !== 'preview') {
    return reply({ error: 'Piloto no habilitado.' }, 404)
  }
  const url = process.env.BRIDGE_SUPABASE_URL
  const key = process.env.BRIDGE_SUPABASE_PUBLISHABLE_KEY
  if (url !== 'https://epxtdmmggsqwpcmlykoq.supabase.co' || !key?.startsWith('sb_publishable_')) return reply({ error: 'Configuración no disponible.' }, 503)
  const token = request.headers.get('authorization')?.match(/^Bearer ([^\s]+)$/i)?.[1]
  if (!token) return reply({ error: 'Sesión requerida.' }, 401)
  const db = createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: 'Bearer ' + token } },
  })
  const { data: { user }, error: authError } = await db.auth.getUser(token)
  if (authError || !user) return reply({ error: 'Sesión no válida.' }, 401)
  const memberships = await db.from('usuario_empresas')
    .select('empresa_id,rol').eq('usuario_id', user.id).eq('activo', true)
  if (memberships.error) return reply({ error: 'No se pudieron verificar permisos.' }, 503)
  const ids = (memberships.data || []).map(m => m.empresa_id)
  if (!ids.length) return reply({ usuario: user.id, empresas: [], ordenes: [] })
  const [companies, modules] = await Promise.all([
    db.from('empresas').select('id,nombre').in('id', ids).eq('activa', true),
    db.from('empresa_modulos').select('empresa_id,modulo').in('empresa_id', ids).eq('habilitado', true),
  ])
  if (companies.error || modules.error) return reply({ error: 'No se pudieron verificar empresas.' }, 503)
  const allowed = (companies.data || []).flatMap(company => {
    const membership = memberships.data?.find(m => m.empresa_id === company.id)
    const enabled = (modules.data || []).filter(m => m.empresa_id === company.id).map(m => m.modulo)
    return membership && canAccessModuleByRoleAndCompany(membership.rol, 'ot', enabled)
      ? [{ id: company.id, nombre: company.nombre, rol: membership.rol }] : []
  })
  const companyID = request.nextUrl.searchParams.get('empresa')
  if (!companyID) return request.nextUrl.searchParams.has('ot') ? reply({ error: 'Selecciona una empresa.' }, 400) : reply({ usuario: user.id, empresas: allowed, ordenes: [] })
  const selected = allowed.find(c => c.id === companyID)
  if (!selected) return reply({ error: 'Empresa no autorizada.' }, 403)
  let query = db.from('ot_ordenes_trabajo').select('id,folio,titulo,estado').eq('empresa_id', selected.id)
  if (selected.rol === 'tecnico_ot') {
    query = query.or('tecnico_responsable_id.eq.' + user.id + ',created_by.eq.' + user.id)
  }
  const orders = await query.order('created_at', { ascending: false }).limit(50)
  if (orders.error) return reply({ error: 'No se pudieron consultar las OT.' }, 503)
  const orderID = request.nextUrl.searchParams.get('ot')
  if (!orderID) return reply({ usuario: user.id, empresas: allowed, ordenes: orders.data || [] })
  if (!orders.data?.some(o => o.id === orderID)) return reply({ error: 'OT no autorizada.' }, 403)
  const link = await db.from('asistente_caso_ots').select('caso_id').eq('empresa_id', selected.id).eq('ot_id', orderID).maybeSingle()
  if (link.error) return reply({ error: 'No se pudo consultar OT Viva.' }, 503)
  if (!link.data) return reply({ usuario: user.id, empresas: allowed, ordenes: orders.data || [], viva: { caso: null, sesion: null, eventos: [] } })
  const caseID = link.data.caso_id
  const [caso, sesion, eventos] = await Promise.all([
    db.from('asistente_casos').select('id,titulo,estado').eq('empresa_id', selected.id).eq('id', caseID).maybeSingle(),
    db.from('asistente_sesiones').select('id,estado,iniciado_at').eq('empresa_id', selected.id).eq('caso_id', caseID).eq('estado','en_curso').maybeSingle(),
    db.from('asistente_eventos').select('id,tipo_evento,texto_original,texto_depurado,ocurrido_at').eq('empresa_id', selected.id).eq('caso_id', caseID).order('ocurrido_at', {ascending:false}).limit(10)
  ])
  if (caso.error || sesion.error || eventos.error || !caso.data) return reply({ error: 'No se pudo consultar OT Viva.' }, 503)
  return reply({ usuario: user.id, empresas: allowed, ordenes: orders.data || [], viva: { caso: caso.data, sesion: sesion.data, eventos: eventos.data || [] } })
}
