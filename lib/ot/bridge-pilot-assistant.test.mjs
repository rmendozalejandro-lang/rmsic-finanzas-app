import test from 'node:test'
import assert from 'node:assert/strict'
import { pilotFixture, pilotQuestion, matchesPilotFixture, isSyntheticEvidence } from './bridge-pilot-assistant.ts'
import { generateVivaAssistantReply } from './viva-assistant-engine.ts'
const events = pilotFixture.events.map(e => ({ id:e.id, texto_original:e.text, tipo_evento:'observacion', autor_tipo:'humano', nivel_certeza:null, estado_validacion:null }))
test('only predefined intents and exact synthetic scope are allowed', () => {
  for (const x of ['summary','facts','measurements','hypotheses','decisions','pending']) assert.ok(pilotQuestion(x))
  for (const x of ['__proto__','constructor','arbitrary customer transcript',null,{},'']) assert.equal(pilotQuestion(x),null)
  assert.ok(matchesPilotFixture(pilotFixture.company,pilotFixture.order,pilotFixture.case))
  assert.equal(matchesPilotFixture('other',pilotFixture.order,pilotFixture.case),false)
  assert.equal(matchesPilotFixture(pilotFixture.company,'other',pilotFixture.case),false)
  assert.equal(matchesPilotFixture(pilotFixture.company,pilotFixture.order,'other'),false)
})
test('reject changed, extra, missing or unverified synthetic evidence', () => {
  assert.ok(isSyntheticEvidence(events,[],[]))
  assert.equal(isSyntheticEvidence([...events,{...events[0],id:'new'}],[],[]),false)
  assert.equal(isSyntheticEvidence(events.slice(0,1),[],[]),false)
  assert.equal(isSyntheticEvidence([{...events[0],texto_original:'real data'},events[1]],[],[]),false)
  assert.equal(isSyntheticEvidence([{...events[0],nivel_certeza:'real data'},events[1]],[],[]),false)
  assert.equal(isSyntheticEvidence(events,[{}],[]),false)
  assert.equal(isSyntheticEvidence(events,[],[{}]),false)
})
test('existing central engine generates reply with fixed data, bounded calls and store false', async t => {
  const calls = []
  t.mock.method(globalThis,'fetch',async (url, req) => {
    assert.equal(url,'https://api.openai.com/v1/responses')
    const body=JSON.parse(req.body)
    calls.push(body)
    assert.equal(body.store,false)
    assert.ok(body.max_output_tokens <= 1600)
    return new Response(JSON.stringify({output_text:calls.length===1
      ? JSON.stringify({eventos_pertinentes:events.map(e=>e.id)})
      : 'Registro ficticio: 24 Vdc, causa no confirmada.'}),{status:200})
  })
  const response=await generateVivaAssistantReply({
    ot:{id:pilotFixture.order,empresa_id:pilotFixture.company,folio:71,titulo:pilotFixture.title,descripcion_solicitud:null},
    pregunta:pilotQuestion('measurements'), caso:{id:pilotFixture.case,titulo:pilotFixture.title,estado:'activo'},
    eventos:events,decisiones:[],relaciones:[],openAiKey:'mock-key',openAiModel:'mock-model'
  })
  assert.equal(calls.length,2)
  assert.match(response,/24 Vdc/)
})
