import test from 'node:test'
import assert from 'node:assert/strict'
import { loadVivaAssistantCaseData, validateVivaAssistantCaseData } from './viva-assistant-context.ts'

const scope = { empresa: 'pilot-company', caso: 'pilot-case' }
const tables = ['asistente_casos', 'asistente_sesiones', 'asistente_eventos', 'asistente_decisiones', 'asistente_evento_relaciones']

function mockDb(overrides = {}) {
  const calls = []
  const data = {
    asistente_casos: { data: { id: scope.caso }, error: null },
    asistente_sesiones: { data: null, error: null },
    asistente_eventos: { data: [{ id: 'ficticio' }], error: null },
    asistente_decisiones: { data: [], error: null },
    asistente_evento_relaciones: { data: [], error: null },
    ...overrides
  }
  const db = {
    from(table) {
      const ops = []
      calls.push({ table, ops })
      const chain = { then(resolve) { resolve(data[table]) } }
      for (const method of ['select','eq','neq','order','limit','maybeSingle']) {
        chain[method] = (...args) => { ops.push([method, ...args]); return chain }
      }
      return chain
    }
  }
  return { db, calls }
}

test('same central context read queries are scoped to the supplied company and case', async () => {
  const { db, calls } = mockDb()
  const result = await loadVivaAssistantCaseData(db, scope.empresa, scope.caso)
  assert.deepEqual(calls.map(x => x.table), tables)
  for (const {table, ops} of calls) {
    assert.ok(ops.some(x => x[0] === 'eq' && x[1] === 'empresa_id' && x[2] === scope.empresa))
    assert.ok(ops.some(x => x[0] === 'eq' && x[1] === (table === 'asistente_casos' ? 'id' : 'caso_id') && x[2] === scope.caso))
  }
  const events = calls.find(x => x.table === 'asistente_eventos').ops
  assert.deepEqual(events.find(x => x[0] === 'neq'), ['neq','tipo_evento','respuesta_ia'])
  assert.deepEqual(events.find(x => x[0] === 'limit'), ['limit',30])
  assert.deepEqual(validateVivaAssistantCaseData(result, scope.caso), {eventos:1,decisiones:0,relaciones:0,limite_eventos:30})
})

test('read failures in any table do not produce a successful dry run', async () => {
  for (const table of tables) {
    const { db } = mockDb({ [table]: {data:null,error:{message:'fictitious read error'}} })
    assert.equal(validateVivaAssistantCaseData(await loadVivaAssistantCaseData(db, scope.empresa, scope.caso), scope.caso), null)
  }
})

test('case mismatch and missing context do not validate', async () => {
  for (const data of [null, {id:'other-case'}]) {
    const { db } = mockDb({asistente_casos:{data,error:null}})
    assert.equal(validateVivaAssistantCaseData(await loadVivaAssistantCaseData(db, scope.empresa, scope.caso), scope.caso), null)
  }
})
