'use client'

import { useEffect, useState } from 'react'
import type { FormEvent } from 'react'
import { supabase } from '@/lib/supabase/client'
import { canAccessModuleByRoleAndCompany } from '@/lib/auth/permissions'
import { INDICATORS, canWrite, change, chileMonth, latest, monthStart, shiftMonth, validateObservation } from '@/lib/intelligence/model'
import type { IndicatorCode, Observation } from '@/lib/intelligence/model'

const format = (n: number) => n.toLocaleString('es-CL', { maximumFractionDigits: 6 })
const field = 'w-full rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm'
const panel = 'rounded-2xl border border-slate-200 bg-white p-5 shadow-sm'

function chileToday() {
  const p = new Intl.DateTimeFormat('en-GB', { timeZone: 'America/Santiago', year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(new Date())
  return ['year','month','day'].map(type => p.find(x=>x.type===type)?.value).join('-')
}

function CompanyIntelligence({ companyId }: { companyId: string }) {
  const maxMonth = shiftMonth(chileMonth(), -1)
  const [month, setMonth] = useState(maxMonth)
  const [code, setCode] = useState<IndicatorCode>('tpm')
  const [context, setContext] = useState<{ name: string, role: string } | null>(null)
  const [rows, setRows] = useState<Observation[]>([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [permissionError, setPermissionError] = useState('')
  const [reload, setReload] = useState(0)
  const [value, setValue] = useState('')
  const [published, setPublished] = useState('')
  const [reference, setReference] = useState('')
  const [saving, setSaving] = useState(false)
  const [notice, setNotice] = useState('')
  const indicator = INDICATORS.find(i=>i.code===code)!

  useEffect(() => {
    let cancelled = false
    async function loadContext() {
      const { data: { user }, error: authError } = await supabase.auth.getUser()
      if (cancelled) return
      if (authError || !user) { setPermissionError('Sesión no válida.'); return }
      const [membership, modules, company] = await Promise.all([
        supabase.from('usuario_empresas').select('rol').eq('usuario_id', user.id).eq('empresa_id', companyId).eq('activo', true).maybeSingle(),
        supabase.from('empresa_modulos').select('modulo').eq('empresa_id', companyId).eq('habilitado', true),
        supabase.from('empresas').select('nombre').eq('id', companyId).eq('activa', true).maybeSingle(),
      ])
      if (cancelled) return
      const role = membership.data?.rol
      if (membership.error || modules.error || company.error || !company.data || !canAccessModuleByRoleAndCompany(role, 'intelligence', modules.data?.map(m=>m.modulo))) {
        setPermissionError('No tienes acceso a Inteligencia Financiera en la empresa activa.')
        return
      }
      setContext({ name: company.data.nombre, role })
    }
    void loadContext().catch(()=>{ if (!cancelled) setPermissionError('No fue posible verificar los permisos.') })
    return () => { cancelled = true }
  }, [companyId])

  useEffect(() => {
    if (!context) return
    let cancelled = false
    async function loadHistory() {
      setLoading(true)
      setError('')
      setRows([])
      const from = monthStart(shiftMonth(month, -11))
      const until = monthStart(month)
      if (!from || !until) { setError('Período inválido.'); setLoading(false); return }
      const result: Observation[] = []
      const pageSize = 200
      for (let offset = 0; ; offset += pageSize) {
        const response = await supabase.from('intelligence_macro_observaciones')
          .select('id,empresa_id,indicador,periodo,valor,fecha_publicacion,referencia,created_at,created_by')
          .eq('empresa_id', companyId).gte('periodo', from).lte('periodo', until)
          .order('periodo', { ascending: false }).order('created_at', { ascending: false }).order('id', { ascending: false })
          .range(offset, offset + pageSize - 1)
        if (cancelled) return
        if (response.error) {
          setError('Historial no disponible. Verifica que la migración de desarrollo esté instalada y que tengas acceso.')
          setLoading(false)
          return
        }
        const page = (response.data ?? []) as Observation[]
        result.push(...page.filter(r => r.empresa_id === companyId).map(r=>({...r, valor: Number(r.valor)})))
        if (page.length < pageSize) break
      }
      if (cancelled) return
      setRows(result)
      setLoading(false)
    }
    void loadHistory().catch(()=>{ if (!cancelled) { setError('No fue posible cargar el historial.'); setLoading(false) } })
    return () => { cancelled = true }
  }, [companyId, context, month, reload])

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!context || !canWrite(context.role) || saving || loading || error) return
    const validation = validateObservation(code, month, value, published, reference, maxMonth, chileToday())
    setNotice('')
    if (validation) { setNotice(validation); return }
    setSaving(true)
    try {
      const { error: insertError } = await supabase.from('intelligence_macro_observaciones').insert({
        empresa_id: companyId, indicador: code, periodo: monthStart(month), valor: Number(value.replace(',', '.')),
        fecha_publicacion: published, referencia: reference.trim(),
      })
      if (insertError) { setNotice('No se guardó el registro. Revisa permisos, conexión y migración.'); return }
      setNotice('Registro incorporado al historial. Las versiones anteriores se conservan.')
      setValue('')
      setPublished('')
      setReference('')
      setReload(v=>v+1)
    } catch { setNotice('No fue posible registrar la observación.') }
    finally { setSaving(false) }
  }

  if (permissionError) return <div className={panel} role="alert">{permissionError}</div>
  if (!context) return <div className={panel} role="status">Verificando empresa y permisos…</div>

  const previous = shiftMonth(month,-1)
  const available = INDICATORS.filter(i=>latest(rows,i.code,month)).length
  const historyMonths = Array.from({length:12}, (_,i)=>shiftMonth(month,-i))
  const versions = rows.filter(r=>r.indicador===code && r.periodo===monthStart(month))
  const selected = latest(rows,code,month)

  return (
    <main className="space-y-5">
      <header className="rounded-2xl bg-[#163A5F] p-6 text-white">
        <p className="text-xs font-medium text-blue-100">Financiero · {context.name}</p>
        <h1 className="mt-1 text-2xl font-semibold">Tralixia Intelligence</h1>
        <p className="mt-2 text-sm text-blue-100">Panorama económico de Chile · Historial mensual</p>
      </header>
      <section className={panel}>
        <div className="flex flex-wrap items-end justify-between gap-4">
          <div>
            <label htmlFor="periodo" className="block text-sm font-medium">Mes de referencia</label>
            <input id="periodo" type="month" className={field} value={month} min="1990-12" max={maxMonth} disabled={saving} onChange={e=>{if(monthStart(e.target.value)&&e.target.value>='1990-12'&&e.target.value<=maxMonth){setMonth(e.target.value);setRows([]);setLoading(true);setNotice('');setValue('');setPublished('');setReference('')}}}/>
          </div>
          <div className="text-sm text-slate-600">{loading ? 'Cargando…' : error ? 'Datos no disponibles' : available + ' de ' + INDICATORS.length + ' indicadores registrados'}</div>
          <button type="button" disabled={saving} onClick={()=>setReload(v=>v+1)} className="rounded-lg border border-slate-300 px-4 py-2 text-sm">Actualizar vista</button>
        </div>
        <p className="mt-3 text-sm text-slate-600">Carga manual basada en fuentes oficiales. No es una conexión automática ni una validación independiente del dato. Los meses faltantes no se sustituyen por cero.</p>
      </section>
      {error && <div className="rounded-lg border border-amber-300 bg-amber-50 p-4 text-sm text-amber-900" role="alert">{error}</div>}
      <section className={panel}>
        <h2 className="text-lg font-semibold">Indicadores del mes</h2>
        <div className="mt-4 grid gap-3 sm:grid-cols-2 xl:grid-cols-3">
          {INDICATORS.map(i=>{
            const curr=latest(rows,i.code,month)
            const prev=latest(rows,i.code,previous)
            const delta=change(curr?.valor??null,prev?.valor??null,i.unit)
            return <button type="button" key={i.code} aria-pressed={code===i.code} disabled={saving} onClick={()=>{setCode(i.code);setValue('');setPublished('');setReference('');setNotice('')}} className={'rounded-xl border p-4 text-left '+(code===i.code?'border-blue-600 bg-blue-50':'border-slate-200 bg-white')}>
              <span className="block text-sm text-slate-600">{i.label}</span>
              <span className="mt-1 block text-xl font-semibold">{loading || error ? '—' : curr ? format(curr.valor)+' '+i.unit : 'Sin dato'}</span>
              <span className="mt-2 block text-xs text-slate-600">{delta ? 'Respecto a '+previous+': '+(delta.value>0?'+':'')+format(delta.value)+' '+delta.unit : 'Sin comparación mensual'}</span>
              <span className="mt-2 block text-xs text-slate-500">{i.institution}</span>
            </button>
          })}
        </div>
      </section>
      <div className="grid gap-5 xl:grid-cols-2">
        <section className={panel}>
          <h2 className="text-lg font-semibold">{indicator.label} · últimos 12 meses</h2>
          <p className="mt-1 text-sm text-slate-600">{indicator.definition}</p>
          <a className="mt-2 inline-block text-sm font-medium text-blue-700 underline" href={indicator.url} target="_blank" rel="noreferrer">{indicator.institution} — fuente oficial</a>
          <div className="mt-4 overflow-x-auto">
            <table className="w-full text-left text-sm">
              <thead><tr className="border-b text-slate-500"><th className="p-2">Mes</th><th className="p-2">Valor</th><th className="p-2">Publicación</th></tr></thead>
              <tbody>{historyMonths.map(m=>{const row=latest(rows,code,m);return <tr key={m} className="border-b border-slate-100"><td className="p-2">{m}</td><td className="p-2">{loading || error ? '—' : row ? format(row.valor)+' '+indicator.unit : 'Sin dato'}</td><td className="p-2">{row?.fecha_publicacion??'—'}</td></tr>})}</tbody>
            </table>
          </div>
        </section>
        <section className={panel}>
          <h2 className="text-lg font-semibold">{canWrite(context.role) ? 'Registrar observación' : 'Detalle del indicador'}</h2>
          <p className="mt-1 text-sm text-slate-600">{indicator.label} · {month} · {indicator.unit}</p>
          {selected && <div className="mt-3 rounded-lg bg-slate-50 p-3 text-sm break-words">Última referencia registrada: {selected.referencia}</div>}
          {canWrite(context.role) ? <form onSubmit={save} className="mt-4 space-y-4">
            <p className="text-sm text-slate-600">Correcciones: ingresa un nuevo registro con la fuente correspondiente. Se conservarán las versiones anteriores.</p>
            <label className="block text-sm font-medium">Valor ({indicator.unit})<input className={field} inputMode="decimal" value={value} onChange={e=>setValue(e.target.value)} required disabled={saving}/></label>
            <label className="block text-sm font-medium">Fecha de publicación<input className={field} type="date" min={month+'-01'} max={chileToday()} value={published} onChange={e=>setPublished(e.target.value)} required disabled={saving}/></label>
            <label className="block text-sm font-medium">Referencia de la serie o boletín<textarea className={field} rows={3} maxLength={1000} value={reference} onChange={e=>setReference(e.target.value)} required disabled={saving}/></label>
            <button type="submit" disabled={saving||loading||Boolean(error)} className="rounded-lg bg-[#163A5F] px-4 py-2 text-sm font-medium text-white disabled:opacity-50">{saving?'Guardando…':'Guardar observación'}</button>
            {notice && <p role="status" className="text-sm text-slate-700">{notice}</p>}
          </form> : <p className="mt-4 text-sm text-slate-600">Tu rol tiene acceso de consulta.</p>}
          <h3 className="mt-6 text-sm font-semibold">Versiones registradas · {month}</h3>
          {versions.length===0 ? <p className="mt-2 text-sm text-slate-500">Sin versiones disponibles.</p> : <ul className="mt-2 max-h-80 space-y-2 overflow-y-auto">{versions.map(r=><li key={r.id} className="rounded-lg border p-3 text-sm break-words"><strong>{format(r.valor)} {indicator.unit}</strong><div>Publicación: {r.fecha_publicacion}</div><div>{r.referencia}</div><div className="text-xs text-slate-500">Registro: {new Date(r.created_at).toLocaleString('es-CL',{timeZone:'America/Santiago'})}</div></li>)}</ul>}
        </section>
      </div>
    </main>
  )
}

export default function IntelligencePage() {
  const [companyId,setCompanyId]=useState('')
  useEffect(()=>{
    const sync=()=>setCompanyId(window.localStorage.getItem('empresa_activa_id')||'')
    sync()
    window.addEventListener('empresa-activa-cambiada',sync)
    window.addEventListener('storage',sync)
    return ()=>{window.removeEventListener('empresa-activa-cambiada',sync);window.removeEventListener('storage',sync)}
  },[])
  return companyId ? <CompanyIntelligence key={companyId} companyId={companyId}/> : <div className={panel}>Selecciona una empresa activa.</div>
}
