import { test } from 'node:test'
import assert from 'node:assert/strict'
import { INDICATORS, monthStart, shiftMonth, chileMonth, validDate, validateObservation, latest, change, canWrite } from '../lib/intelligence/model.ts'

test('catálogo: códigos únicos y fuentes oficiales HTTPS', () => {
  assert.equal(new Set(INDICATORS.map(i=>i.code)).size, 10)
  for (const i of INDICATORS) {
    assert.match(i.url,/^https:\/\//)
    assert.ok(i.definition && i.institution && i.min < i.max)
  }
})
test('meses, cambio de año y huso horario chileno', () => {
  assert.equal(monthStart('2026-13'), null)
  assert.equal(monthStart('2026-02'), '2026-02-01')
  assert.equal(shiftMonth('2027-01', -1), '2026-12')
  assert.equal(chileMonth(new Date('2027-01-01T01:00:00Z')), '2026-12')
  assert.equal(validDate('2026-02-30'), false)
})
test('valores oficiales: cero, negativos, decimales, períodos y publicación', () => {
  const check=(code, value, month='2026-11', date='2026-12-10', ref='Boletín oficial 11')=>validateObservation(code,month,value,date,ref,'2026-11','2026-12-15')
  assert.equal(check('ipc_mensual','-0,3'), null)
  assert.equal(check('ipc_mensual','0'), null)
  assert.ok(check('uf','0'))
  assert.ok(check('tpm','NaN'))
  assert.ok(check('tpm','4.7500001'))
  assert.ok(check('tpm','4.75','2026-12'))
  assert.ok(check('tpm','4.75','2026-11','2026-12-16'))
  assert.ok(check('tpm','4.75','2026-11','2026-12-10',''))
})
test('revisión más reciente, sin confundir meses ni indicadores', () => {
  const base={empresa_id:'a',indicador:'tpm',periodo:'2026-11-01',fecha_publicacion:'2026-11-30',referencia:'fuente',created_by:'u'}
  const rows=[{...base,id:'1',valor:4.5,created_at:'2026-12-01'}, {...base,id:'2',valor:4.75,created_at:'2026-12-02'}, {...base,id:'3',indicador:'usd',valor:1000,created_at:'2026-12-03'}]
  assert.equal(latest(rows,'tpm','2026-11').valor,4.75)
  assert.equal(latest(rows,'tpm','2026-10'),null)
  assert.equal(rows[0].valor,4.5)
})
test('variaciones en puntos porcentuales o porcentajes; faltantes no son cero',()=>{
  assert.deepEqual(change(4.75,4.5,'%'),{value:0.25,unit:'pp'})
  assert.equal(change(110,100,'CLP/USD').value.toFixed(2),'10.00')
  assert.equal(change(null,100,'CLP/USD'),null)
  assert.equal(change(100,0,'CLP/USD'),null)
})
test('roles de edición limitados',()=>{
  for(const role of ['admin','administracion_financiera','finanzas']) assert.equal(canWrite(role),true)
  for(const role of ['gerencia','cobranzas','tecnico_ot','demo_cliente',null]) assert.equal(canWrite(role),false)
})
import { canAccessModuleByRoleAndCompany } from '../lib/auth/permissions.ts'
test('módulo financiero: roles y empresa habilitada',()=>{
  for (const role of ['admin','administracion_financiera','finanzas','gerencia']) {
    assert.equal(canAccessModuleByRoleAndCompany(role,'intelligence',['financiero']),true)
    assert.equal(canAccessModuleByRoleAndCompany(role,'intelligence',['contable']),false)
  }
  for (const role of ['cobranzas','cobranza','tecnico_ot','comercial','demo_cliente','seguridad_pts',null]) assert.equal(canAccessModuleByRoleAndCompany(role,'intelligence',['financiero']),false)
})
