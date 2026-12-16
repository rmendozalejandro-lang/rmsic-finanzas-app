import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import test from 'node:test'
import * as XLSX from 'xlsx'
import { parseCartolaExcel } from '../lib/bancos/importadores.ts'

const account = 'empresa-ficticia-cuenta-1'
function workbook(rows, bookType = 'xlsx', name = 'Cartola') {
  const wb = XLSX.utils.book_new()
  XLSX.utils.book_append_sheet(wb, XLSX.utils.aoa_to_sheet(rows), name)
  return XLSX.write(wb, { bookType, type: 'buffer' })
}
const bciRows = [
  ['Cartola ficticia'],
  ['Fecha', 'Sucursal', 'Documento', 'Descripción', 'Cheques y otros cargos', 'Depósitos y abonos', 'Saldo'],
  ['03/01/2026', 'Santiago', '123', 'Pago de insumos', '$ 125.000', '', '$ 875.000'],
  ['04/01/2026', 'Santiago', '456', 'Transferencia de Cliente Ficticio 12.345.678-5', '', '$ 200.000', '$ 1.075.000'],
  ['05/01/2026', '', '', 'Sin movimiento', 0, 0, 1075000],
]
const estadoRows = [
  ['Fecha', 'N Operación', 'Descripción', 'Cargo', 'Abono', 'Saldo'],
  ['06-01-2026', '007', 'Pago ficticio', '10.000', 0, '90.000'],
  ['07-01-2026', '008', 'Abono ficticio', 0, '50.000', '140.000'],
]
for (const type of ['xlsx', 'xls']) {
  test(`Importación BCI ${type}: fechas, cargos, abonos, saldos, número de documento y hash`, () => {
    const r = parseCartolaExcel({ buffer: workbook(bciRows, type), formato: 'auto', cuentaBancariaId: account })
    assert.equal(r.formatoDetectado, 'bci')
    assert.equal(r.filas.length, 2)
    assert.deepEqual(r.filas.map(x => [x.fecha,x.cargo,x.abono,x.saldo,x.numeroDocumento]), [
      ['2026-01-03',125000,0,875000,'123'], ['2026-01-04',0,200000,1075000,'456'],
    ])
    assert.equal(r.filas[0].hashMovimiento,createHash('sha256').update([account,'2026-01-03','Pago de insumos','123',125000,0,875000].join('|')).digest('hex'))
    assert.equal(r.filas[1].rutDetectado,'12345678-5')
  })
  test(`Importación BancoEstado ${type}: autodetección y preservación de documento`, () => {
    const r = parseCartolaExcel({ buffer: workbook(estadoRows,type,'Registros'), formato: 'auto', cuentaBancariaId: account })
    assert.equal(r.formatoDetectado,'bancoestado')
    assert.deepEqual(r.filas.map(x=>[x.fecha,x.numeroDocumento,x.cargo,x.abono,x.saldo]), [
      ['2026-01-06','007',10000,0,90000], ['2026-01-07','008',0,50000,140000],
    ])
  })
}
test('Hash estable para reimportación y diferente entre cuentas ficticias', () => {
  const buffer = workbook(bciRows)
  const read = cuentaBancariaId => parseCartolaExcel({ buffer, formato: 'auto', cuentaBancariaId })
  assert.deepEqual(read(account),read(account))
  assert.notEqual(read(account).filas[0].hashMovimiento,read('otra-cuenta-ficticia').filas[0].hashMovimiento)
})
test('Archivo sin encabezados de cartola rechazado', () => {
  assert.throws(() => parseCartolaExcel({buffer:workbook([['No es una cartola'],['dato ficticio']]),formato:'auto',cuentaBancariaId:account}), /encabezados/)
})
test('Exportación Excel de reportes: números, cero, acentos, vacíos y texto que empieza con =', () => {
  const rows = [{ Concepto:'Mantención eléctrica', Ingresos:125000, Egresos:0, Observacion:null },{Concepto:'=texto literal',Ingresos:0,Egresos:25000,Observacion:'Revisión'}]
  const normalized = rows.map(row=>Object.fromEntries(Object.entries(row).map(([k,v])=>[k,v??''])))
  const sheet = XLSX.utils.json_to_sheet(normalized)
  const wb = XLSX.utils.book_new()
  XLSX.utils.book_append_sheet(wb,sheet,'Reporte')
  const output = XLSX.read(XLSX.write(wb,{type:'buffer',bookType:'xlsx'}),{type:'buffer'})
  assert.deepEqual(XLSX.utils.sheet_to_json(output.Sheets.Reporte,{defval:''}),normalized)
  assert.equal(output.Sheets.Reporte.A3.f,undefined)
})

test('Resend: interfaz usada por invitaciones conservada, sin enviar correo real', async () => {
  const { Resend } = await import('resend')
  const originalFetch = globalThis.fetch
  let calls = 0
  globalThis.fetch = async (input, init) => {
    // Never allow any actual network request, even if the SDK changes its URL.
    calls += 1
    const url = new URL(typeof input === 'string' || input instanceof URL ? input : input.url)
    assert.equal(url.origin, 'https://api.resend.com')
    assert.equal(url.pathname, '/emails')
    const body = JSON.parse(init.body)
    assert.equal(body.to, 'prueba@example.invalid')
    assert.equal(body.subject, 'Invitación ficticia')
    return new Response(JSON.stringify({ id: 'respuesta-local-ficticia' }), { status: 200, headers: { 'Content-Type': 'application/json' } })
  }
  try {
    const result = await new Resend('re_test_local_only').emails.send({ from: 'prueba@example.invalid', to: 'prueba@example.invalid', subject: 'Invitación ficticia', html: '<p>Prueba sin envío real</p>' })
    assert.equal(calls, 1)
    assert.equal(result.error, null)
    assert.equal(result.data.id, 'respuesta-local-ficticia')
  } finally { globalThis.fetch = originalFetch }
})
