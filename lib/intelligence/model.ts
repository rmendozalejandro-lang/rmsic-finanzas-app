export const INDICATORS = [
  { code: 'tpm', label: 'TPM', unit: '%', definition: 'Última tasa vigente al cierre del mes', institution: 'Banco Central de Chile', url: 'https://si3.bcentral.cl/Indicadoressiete/secure/IndicadoresDiarios.aspx?Idioma=es-es', min: 0, max: 100 },
  { code: 'ipc_mensual', label: 'IPC mensual', unit: '%', definition: 'Variación mensual del IPC nacional', institution: 'INE', url: 'https://www.ine.gob.cl/estadisticas-por-tema/precios-e-inflacion/indice-de-precios-al-consumidor', min: -100, max: 1000 },
  { code: 'ipc_anual', label: 'Inflación anual', unit: '%', definition: 'Variación del IPC nacional a 12 meses', institution: 'INE', url: 'https://www.ine.gob.cl/estadisticas-por-tema/precios-e-inflacion/indice-de-precios-al-consumidor', min: -100, max: 1000 },
  { code: 'uf', label: 'UF', unit: 'CLP/UF', definition: 'Valor del último día calendario del mes', institution: 'Banco Central de Chile', url: 'https://si3.bcentral.cl/Indicadoressiete/secure/IndicadoresDiarios.aspx?Idioma=es-es', min: 0.01, max: 100000000 },
  { code: 'usd', label: 'Dólar observado', unit: 'CLP/USD', definition: 'Último valor publicado del mes', institution: 'Banco Central de Chile', url: 'https://si3.bcentral.cl/Indicadoressiete/secure/IndicadoresDiarios.aspx?Idioma=es-es', min: 0.01, max: 100000000 },
  { code: 'imacec', label: 'Imacec anual', unit: '%', definition: 'Variación interanual del Imacec total original', institution: 'Banco Central de Chile', url: 'https://si3.bcentral.cl/Indicadoressiete/secure/IndicadoresDiarios.aspx?Idioma=es-es', min: -100, max: 1000 },
  { code: 'desempleo', label: 'Desempleo nacional', unit: '%', definition: 'Tasa del trimestre móvil que termina en el mes', institution: 'INE', url: 'https://www.ine.gob.cl/estadisticas-por-tema/mercado-laboral/ocupacion-y-desocupacion', min: 0, max: 100 },
  { code: 'credito_comercial', label: 'Crédito comercial', unit: '%', definition: 'Tasa anual promedio ponderada de créditos comerciales en pesos', institution: 'Banco Central de Chile', url: 'https://www.bcentral.cl/areas/estadisticas/tasas-de-interes', min: 0, max: 1000 },
  { code: 'diesel_rm', label: 'Diésel RM', unit: 'CLP/litro', definition: 'Precio promedio mensual al público en la Región Metropolitana', institution: 'CNE', url: 'https://www.cne.cl/estadisticas/hidrocarburo/', min: 0.01, max: 100000000 },
  { code: 'expectativa_ipc', label: 'Expectativa de inflación', unit: '%', definition: 'Mediana EEE de inflación a 12 meses, encuesta del mes', institution: 'Banco Central de Chile', url: 'https://www.bcentral.cl/es/areas/encuestas-economicas', min: -100, max: 1000 },
] as const

export type IndicatorCode = typeof INDICATORS[number]['code']
export type Observation = {
  id: string
  empresa_id: string
  indicador: IndicatorCode
  periodo: string
  valor: number
  fecha_publicacion: string
  referencia: string
  created_at: string
  created_by: string
}

export function monthStart(value: string): string | null {
  return /^\d{4}-(0[1-9]|1[0-2])$/.test(value) && value >= '1990-01' && value <= '2099-12'
    ? value + '-01' : null
}

export function shiftMonth(month: string, offset: number): string {
  if (!monthStart(month) || !Number.isInteger(offset)) throw new Error('Mes inválido')
  const [year, m] = month.split('-').map(Number)
  const date = new Date(Date.UTC(year, m - 1 + offset, 1))
  return date.toISOString().slice(0, 7)
}

export function chileMonth(now: Date = new Date()): string {
  const parts = new Intl.DateTimeFormat('en-GB', { timeZone: 'America/Santiago', year: 'numeric', month: '2-digit' }).formatToParts(now)
  return parts.find(p=>p.type==='year')!.value + '-' + parts.find(p=>p.type==='month')!.value
}

export function validDate(date: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) return false
  const parsed = new Date(date + 'T00:00:00Z')
  return Number.isFinite(parsed.getTime()) && parsed.toISOString().slice(0,10) === date
}

export function validateObservation(code: string, month: string, rawValue: string, published: string, reference: string, maxMonth: string, today: string): string | null {
  const indicator = INDICATORS.find(i => i.code === code)
  const period = monthStart(month)
  if (!indicator) return 'Indicador inválido.'
  if (!period || month > maxMonth) return 'Seleccione un mes completo válido.'
  if (!/^-?\d+(?:[.,]\d{1,6})?$/.test(rawValue.trim())) return 'Ingrese un valor numérico sin separador de miles (hasta 6 decimales).'
  const value = Number(rawValue.replace(',', '.'))
  if (!Number.isFinite(value) || value < indicator.min || value > indicator.max) return 'Valor fuera del rango del indicador.'
  if (!validDate(published) || published < period || published > today) return 'Fecha de publicación inválida.'
  if (reference.trim().length < 5 || reference.trim().length > 1000) return 'Identifique el boletín, serie o documento de fuente (5–1000 caracteres).'
  return null
}

// Orden determinista: una corrección crea una nueva versión, nunca modifica la anterior.
export function latest(rows: Observation[], code: IndicatorCode, month: string): Observation | null {
  return rows.filter(r => r.indicador === code && r.periodo === monthStart(month))
    .sort((a,b) => b.created_at.localeCompare(a.created_at) || b.id.localeCompare(a.id))[0] ?? null
}

export function change(current: number | null, previous: number | null, unit: string): { value: number, unit: string } | null {
  if (current === null || previous === null) return null
  if (unit === '%') return { value: current - previous, unit: 'pp' }
  if (previous === 0) return null
  return { value: (current / previous - 1) * 100, unit: '%' }
}

export function canWrite(role: string | null | undefined): boolean {
  return ['admin','administracion_financiera','finanzas'].includes(role ?? '')
}
