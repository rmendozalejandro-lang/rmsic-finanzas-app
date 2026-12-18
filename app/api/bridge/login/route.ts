import { NextRequest, NextResponse } from 'next/server'
import { createClient } from '@supabase/supabase-js'

export const dynamic = 'force-dynamic'
export const runtime = 'nodejs'
function reply(body: unknown, status = 200) {
  return NextResponse.json(body, { status, headers: { 'Cache-Control': 'no-store' } })
}
export async function POST(request: NextRequest) {
  if (process.env.TRALIXIA_BRIDGE_PILOT !== 'true' || process.env.VERCEL_ENV !== 'preview') return reply({ error: 'Piloto no habilitado.' }, 404)
  const url = process.env.BRIDGE_SUPABASE_URL
  const key = process.env.BRIDGE_SUPABASE_PUBLISHABLE_KEY
  if (url !== 'https://epxtdmmggsqwpcmlykoq.supabase.co' || !key?.startsWith('sb_publishable_')) return reply({ error: 'Configuración no disponible.' }, 503)
  const body = await request.json().catch(() => null)
  if (!body || typeof body.email !== 'string' || typeof body.password !== 'string' || body.email.length > 254 || body.password.length > 1024 || !body.password) return reply({ error: 'Credenciales requeridas.' }, 400)
  const db = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } })
  const { data, error } = await db.auth.signInWithPassword({ email: body.email.trim(), password: body.password })
  if (error || !data.session) return reply({ error: 'No se pudo iniciar sesión.' }, error?.status === 429 ? 429 : 401)
  return reply({ access_token: data.session.access_token })
}
