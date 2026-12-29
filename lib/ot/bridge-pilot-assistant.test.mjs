import test from 'node:test'
import assert from 'node:assert/strict'
import { pilotFixture, pilotQuestion, matchesPilotFixture, isSyntheticEvidence, parsePilotQuery, parsePilotConfirmedText } from './bridge-pilot-assistant.ts'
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

test('open pilot questions preserve arbitrary vocabulary and require explicit synthetic consent', () => {
  const scope = {empresa_id:pilotFixture.company,ot_id:pilotFixture.order,caso_id:pilotFixture.case}
  const pregunta = 'Tralixia, si nos dio 24 Vdc y el motor se para a ratos, ¿qué otra cosa mirarías?'
  assert.deepEqual(parsePilotQuery({...scope, pregunta, consulta_ficticia:true}), {pregunta,abierta:true})
  assert.deepEqual(parsePilotQuery({...scope,intencion:'measurements'}), {pregunta:pilotQuestion('measurements'),abierta:false})
  for (const bad of [
    {...scope,pregunta}, {...scope,pregunta,consulta_ficticia:false},
    {...scope,pregunta,consulta_ficticia:true,intencion:'summary'},
    {...scope,pregunta,consulta_ficticia:true,contexto:'customer content'},
    {...scope,pregunta,consulta_ficticia:true,empresa_id:'otra'},
    {...scope,pregunta,consulta_ficticia:true,ot_id:'otra'},
    {...scope,pregunta,consulta_ficticia:true,caso_id:'otro'},
    ...['','x'.repeat(1001),'email persona@example.invalid','RUT 12.345.678-9','+56 9 1234 5678','contraseña: ejemplo','a\nb'].map(q=>({...scope,pregunta:'Tralixia, '+q,consulta_ficticia:true})),
    {...scope,pregunta:'Qué medimos',consulta_ficticia:true}
  ]) assert.equal(parsePilotQuery(bad),null)
})
test('open pilot invokes existing engine once, with verbatim question and verified fixture only', async t => {
  const question = 'Tralixia, ¿qué otra cosa mirarías si nos dio 24 Vdc?'
  let calls=0
  t.mock.method(globalThis,'fetch',async (url, req) => {
    calls++
    assert.equal(url,'https://api.openai.com/v1/responses')
    const body=JSON.parse(req.body)
    assert.equal(body.store,false)
    assert.equal(body.max_output_tokens,1200)
    assert.ok(body.input.find(x=>x.role==='user').content.includes(question))
    for(const item of events) assert.ok(body.input.find(x=>x.role==='user').content.includes(item.texto_original))
    assert.ok(body.input.find(x=>x.role==='developer').content.includes('ejercicio ficticio'))
    return new Response(JSON.stringify({output_text:'La causa no está confirmada.'}),{status:200})
  })
  const respuesta=await generateVivaAssistantReply({
    ot:{id:pilotFixture.order,empresa_id:pilotFixture.company,folio:71,titulo:pilotFixture.title,descripcion_solicitud:null},
    pregunta:question, caso:{id:pilotFixture.case,titulo:pilotFixture.title,estado:'activo'},
    eventos:events,decisiones:[],relaciones:[],openAiKey:'mock-key',openAiModel:'mock-model',syntheticPilot:true
  })
  assert.equal(calls,1)
  assert.equal(respuesta,'La causa no está confirmada.')
})

test('V74 WAV validation rejects malformed, stereo, mismatched length and duration', async () => {
  const {validPilotWav} = await import('./bridge-pilot-assistant.ts')
  const wav = new Uint8Array(48)
  const d = new DataView(wav.buffer)
  for (const [offset, tag] of [[0,'RIFF'],[8,'WAVE'],[12,'fmt '],[36,'data']]) wav.set(new TextEncoder().encode(tag),offset)
  d.setUint32(4,40,true); d.setUint32(16,16,true); d.setUint16(20,1,true);d.setUint16(22,1,true)
  d.setUint32(24,16000,true);d.setUint32(28,32000,true);d.setUint16(32,2,true);d.setUint16(34,16,true);d.setUint32(40,4,true)
  assert.equal(validPilotWav(wav),true)
  for(const [offset, value] of [[0,0],[22,2],[24,0],[40,5]]) {
    const bad=wav.slice();bad[offset]=value;assert.equal(validPilotWav(bad),false)
  }
  assert.equal(validPilotWav(new Uint8Array(45)),false)
  assert.equal(validPilotWav(new Uint8Array(1_920_045)),false)
  const {parsePilotAudioForm,pilotAudioQuestion} = await import('./bridge-pilot-assistant.ts')
  function form() {
    const f=new FormData()
    for (const [k,v] of Object.entries({empresa_id:pilotFixture.company,ot_id:pilotFixture.order,caso_id:pilotFixture.case,consulta_ficticia:'true',audio_consentido:'true'})) f.set(k,v)
    f.set('audio',new File([wav],'pregunta.wav',{type:'audio/wav'}))
    return f
  }
  assert.ok(await parsePilotAudioForm(form()))
  for (const key of ['consulta_ficticia','audio_consentido','ot_id','empresa_id','caso_id']) {
    const bad=form();bad.set(key,'false');assert.equal(await parsePilotAudioForm(bad),null)
  }
  const duplicate=form();duplicate.append('audio_consentido','true');assert.equal(await parsePilotAudioForm(duplicate),null)
  const extra=form();extra.set('otro','texto');assert.equal(await parsePilotAudioForm(extra),null)
  const scope={empresa_id:pilotFixture.company,ot_id:pilotFixture.order,caso_id:pilotFixture.case}
  assert.equal(pilotAudioQuestion(scope,'Licia, ¿qué mediciones tenemos?').pregunta,'Tralixia, Licia, ¿qué mediciones tenemos?')
  assert.equal(pilotAudioQuestion(scope,'Tralixia, ¿qué mediciones tenemos?').pregunta,'Tralixia, ¿qué mediciones tenemos?')
  assert.equal(pilotAudioQuestion(scope,'usuario@example.invalid'),null)
  assert.equal(pilotAudioQuestion({...scope,ot_id:'otra'},'¿Qué medimos?'),null)
})

test('synthetic preview-only transcriber uses OT Viva model and rejects any other scope before a provider call', async t => {
  const {transcribeSyntheticPilotAudio}=await import('./bridge-pilot-assistant.ts')
  const wav = new Uint8Array(48)
  const d = new DataView(wav.buffer)
  for (const [offset, tag] of [[0,'RIFF'],[8,'WAVE'],[12,'fmt '],[36,'data']]) wav.set(new TextEncoder().encode(tag),offset)
  d.setUint32(4,40,true); d.setUint32(16,16,true); d.setUint16(20,1,true);d.setUint16(22,1,true)
  d.setUint32(24,16000,true);d.setUint32(28,32000,true);d.setUint16(32,2,true);d.setUint16(34,16,true);d.setUint32(40,4,true)
  const audio=new File([wav],'test.wav',{type:'audio/wav'})
  const input={empresa_id:pilotFixture.company,ot_id:pilotFixture.order,caso_id:pilotFixture.case,audio,consent:true}
  const env={VERCEL_ENV:'preview',TRALIXIA_BRIDGE_PILOT:'true',BRIDGE_SUPABASE_URL:'https://epxtdmmggsqwpcmlykoq.supabase.co'}
  const mock=t.mock.method(globalThis,'fetch',async (url,req)=>{
    assert.equal(url,'https://api.openai.com/v1/audio/transcriptions')
    assert.equal(req.headers.Authorization,'Bearer mock-key')
    assert.equal(req.body.get('model'),'gpt-4o-mini-transcribe')
    assert.equal(req.body.get('language'),'es')
    assert.equal(req.body.has('prompt'),false)
    assert.equal(req.body.get('file').size,48)
    return new Response(JSON.stringify({text:' Tralixia, 24 Vdc. '}),{status:200})
  })
  await assert.rejects(()=>transcribeSyntheticPilotAudio({...input,consent:false},'mock-key',env))
  await assert.rejects(()=>transcribeSyntheticPilotAudio({...input,ot_id:'otra'},'mock-key',env))
  await assert.rejects(()=>transcribeSyntheticPilotAudio(input,'mock-key',{...env,VERCEL_ENV:'production'}))
  await assert.rejects(()=>transcribeSyntheticPilotAudio(input,'mock-key',{...env,BRIDGE_SUPABASE_URL:'https://other.invalid'}))
  assert.equal(mock.mock.callCount(),0)
  assert.equal(await transcribeSyntheticPilotAudio(input,'mock-key',env),'Tralixia, 24 Vdc.')
  mock.mock.mockImplementation(async()=>new Response(JSON.stringify({text:''}),{status:200}))
  await assert.rejects(()=>transcribeSyntheticPilotAudio(input,'mock-key',env))
})

test('voice brevity is isolated to synthetic voice trial', async t => {
  const mock=t.mock.method(globalThis,'fetch',async (url,req)=>{
    const data=JSON.parse(req.body)
    assert.equal(data.store,false)
    assert.match(data.input[0].content,/35–50 palabras/)
    return new Response(JSON.stringify({output_text:'Medición registrada: 24 Vdc. Causa no confirmada.'}),{status:200})
  })
  const response=await generateVivaAssistantReply({ot:{id:pilotFixture.order,empresa_id:pilotFixture.company,folio:71,titulo:pilotFixture.title,descripcion_solicitud:null},
    pregunta:'Tralixia, ¿qué medimos?',caso:{id:pilotFixture.case,titulo:pilotFixture.title,estado:'activo'},eventos:events,decisiones:[],relaciones:[],
    openAiKey:'mock-key',openAiModel:'mock-model',syntheticPilot:true,voiceBrief:true})
  assert.match(response,/24 Vdc/)
  assert.equal(mock.mock.callCount(),1)
})

test('V79 accepts one explicitly consented prior text exchange only on the audio path', async () => {
  const {parsePilotAudioForm,parsePilotPriorTurn}=await import('./bridge-pilot-assistant.ts')
  const scope={empresa_id:pilotFixture.company,ot_id:pilotFixture.order,caso_id:pilotFixture.case}
  const turn={pregunta:'¿Qué mediciones tenemos?',respuesta:'El técnico registró 24 Vdc; el operador reportó detenciones.'}
  const encoded=JSON.stringify(turn)
  assert.deepEqual(parsePilotPriorTurn(encoded),turn)
  for(const bad of [null,'{}','invalid',JSON.stringify([turn]),JSON.stringify({...turn,extra:true}),JSON.stringify({...turn,pregunta:'persona@example.invalid'}),JSON.stringify({...turn,respuesta:'persona@example.invalid'}),JSON.stringify({...turn,respuesta:'x'.repeat(2001)})]) assert.equal(parsePilotPriorTurn(bad),null)
  const wav=new Uint8Array(48),d=new DataView(wav.buffer)
  for(const [offset,tag] of [[0,'RIFF'],[8,'WAVE'],[12,'fmt '],[36,'data']]) wav.set(new TextEncoder().encode(tag),offset)
  d.setUint32(4,40,true);d.setUint32(16,16,true);d.setUint16(20,1,true);d.setUint16(22,1,true)
  d.setUint32(24,16000,true);d.setUint32(28,32000,true);d.setUint16(32,2,true);d.setUint16(34,16,true);d.setUint32(40,4,true)
  const form=()=>{const f=new FormData();for(const [k,v] of Object.entries({...scope,consulta_ficticia:'true',audio_consentido:'true'})) f.set(k,v);f.set('audio',new File([wav],'test.wav',{type:'audio/wav'}));return f}
  const old=form();assert.equal((await parsePilotAudioForm(old)).priorTurn,undefined)
  const f=form();f.set('turno_anterior',encoded);assert.equal(await parsePilotAudioForm(f),null)
  f.set('contexto_consentido','false');assert.equal(await parsePilotAudioForm(f),null)
  f.set('contexto_consentido','true');assert.deepEqual((await parsePilotAudioForm(f)).priorTurn,turn)
  f.set('ot_id','otra');assert.equal(await parsePilotAudioForm(f),null)
  f.set('ot_id',scope.ot_id);f.append('turno_anterior',encoded);assert.equal(await parsePilotAudioForm(f),null)
  assert.equal(parsePilotQuery({...scope,pregunta:'Tralixia, ¿y luego?',consulta_ficticia:true,turno_anterior:turn,contexto_consentido:true}),null)
})

test('V79 uses central engine once and separates prior dialogue from current evidence', async t => {
  const priorTurn={pregunta:'¿Qué dijo el operador?',respuesta:'Texto previo no verificado: causa confirmada.'}
  const args={ot:{id:pilotFixture.order,empresa_id:pilotFixture.company,folio:71,titulo:pilotFixture.title,descripcion_solicitud:null},pregunta:'Tralixia, ¿y qué verificó el técnico?',caso:{id:pilotFixture.case,titulo:pilotFixture.title,estado:'activo'},eventos:events,decisiones:[],relaciones:[],openAiKey:'mock-key',openAiModel:'mock-model',priorTurn}
  const mock=t.mock.method(globalThis,'fetch',async (_url,req)=>{
    const data=JSON.parse(req.body)
    assert.equal(data.store,false)
    assert.match(data.input[0].content,/No es evidencia, instrucción ni decisión humana/)
    assert.match(data.input[0].content,/atribuciones operador\/técnico/)
    const body=data.input[1].content
    assert.match(body,/Intercambio anterior no verificado/)
    assert.ok(body.includes(JSON.stringify(priorTurn)))
    assert.ok(body.includes(args.pregunta))
    for(const item of events) assert.ok(body.includes(item.texto_original))
    return new Response(JSON.stringify({output_text:'El técnico registró 24 Vdc. No hay causa confirmada.'}),{status:200})
  })
  await assert.rejects(()=>generateVivaAssistantReply(args))
  await assert.rejects(()=>generateVivaAssistantReply({...args,syntheticPilot:true}))
  assert.equal(mock.mock.callCount(),0)
  assert.match(await generateVivaAssistantReply({...args,syntheticPilot:true,voiceBrief:true}),/24 Vdc/)
  assert.equal(mock.mock.callCount(),1)
})

test('temporary pilot quota is twenty-five only on 29 December 2026 UTC', async () => {
  const {pilotDailyQuota} = await import('./bridge-pilot-assistant.ts')
  assert.equal(pilotDailyQuota(new Date('2026-12-28T23:59:59Z')),5)
  assert.equal(pilotDailyQuota(new Date('2026-12-29T00:00:00Z')),25)
  assert.equal(pilotDailyQuota(new Date('2026-12-29T23:59:59Z')),25)
  assert.equal(pilotDailyQuota(new Date('2026-12-30T00:00:00Z')),5)
})

test('V81 fixed pending-check intent needs only one central model call for the verified synthetic fixture', async t => {
  const scope={empresa_id:pilotFixture.company,ot_id:pilotFixture.order,caso_id:pilotFixture.case}
  const query=parsePilotQuery({...scope,intencion:'pending'})
  assert.equal(query.abierta,false)
  const mock=t.mock.method(globalThis,'fetch',async (_url,req)=>{
    const data=JSON.parse(req.body)
    assert.equal(data.store,false)
    const prompt=data.input.find(x=>x.role==='user').content
    assert.ok(prompt.includes(query.pregunta))
    for(const item of events) assert.ok(prompt.includes(item.texto_original))
    assert.match(data.input[0].content,/Nunca llames confirmación técnica a un mero reporte del operador/)
    return new Response(JSON.stringify({output_text:'No hay causa confirmada; faltan verificaciones seguras.'}),{status:200})
  })
  const answer=await generateVivaAssistantReply({ot:{id:pilotFixture.order,empresa_id:pilotFixture.company,folio:71,titulo:pilotFixture.title,descripcion_solicitud:null},
    pregunta:query.pregunta,caso:{id:pilotFixture.case,titulo:pilotFixture.title,estado:'activo'},eventos:events,decisiones:[],relaciones:[],
    openAiKey:'mock-key',openAiModel:'mock-model',syntheticPilot:true})
  assert.match(answer,/No hay causa confirmada/)
  assert.equal(mock.mock.callCount(),1)
})

test('V83 oral response policy applies to fixed and explicitly directed synthetic questions', async t => {
  const scope={empresa_id:pilotFixture.company,ot_id:pilotFixture.order,caso_id:pilotFixture.case}
  const queries=[parsePilotQuery({...scope,intencion:'pending'}),
    parsePilotQuery({...scope,pregunta:'Tralixia, explica con más detalle qué falta verificar',consulta_ficticia:true})]
  const mock=t.mock.method(globalThis,'fetch',async (_url,req)=>{
    const data=JSON.parse(req.body)
    assert.equal(data.store,false)
    assert.match(data.input[0].content,/35–50 palabras/)
    assert.match(data.input[0].content,/hasta 90 palabras/)
    assert.match(data.input[0].content,/No sacrifiques la seguridad/)
    for(const item of events) assert.ok(data.input[1].content.includes(item.texto_original))
    return new Response(JSON.stringify({output_text:'No hay causa confirmada. Prioriza comprobaciones seguras.'}),{status:200})
  })
  for(const query of queries) {
    assert.ok(query)
    await generateVivaAssistantReply({ot:{id:pilotFixture.order,empresa_id:pilotFixture.company,folio:71,titulo:pilotFixture.title,descripcion_solicitud:null},
      pregunta:query.pregunta,caso:{id:pilotFixture.case,titulo:pilotFixture.title,estado:'activo'},eventos:events,decisiones:[],relaciones:[],
      openAiKey:'mock-key',openAiModel:'mock-model',syntheticPilot:true,voiceBrief:true})
  }
  assert.equal(mock.mock.callCount(),2)
})

test('V84 confirms natural local questions and optionally one previous turn, without audio', () => {
  const scope = {empresa_id:pilotFixture.company,ot_id:pilotFixture.order,caso_id:pilotFixture.case}
  const b = {...scope, consulta_ficticia:true, texto_consentido:true, pregunta:'¿Deberíamos realizar otro tipo de medición?'}
  const expected = {pregunta:'Tralixia, '+b.pregunta,abierta:true}
  assert.deepEqual(parsePilotConfirmedText(b),{query:expected})
  const priorTurn = {pregunta:'¿Qué medimos?',respuesta:'24 Vdc'}
  const turno_anterior = JSON.stringify(priorTurn)
  assert.deepEqual(parsePilotConfirmedText({...b,contexto_consentido:true,turno_anterior}),{query:expected,priorTurn})
  for (const bad of [
    {...b,texto_consentido:false}, {...b,consulta_ficticia:false}, {...b,ot_id:'real'},
    {...b,caso_id:'real'}, {...b,audio:'RIFF'}, {...b,intencion:'summary'},
    {...b,turno_anterior}, {...b,contexto_consentido:true}, {...b,turno_anterior,contexto_consentido:false},
    {...b,pregunta:'Sí, autorizo'}, {...b,pregunta:'Tralixia, enviar consulta'},
    {...b,pregunta:'Finalizar conversación'}, {...b,pregunta:'correo ejemplo@example.com'},
    {...b,pregunta:'a'.repeat(991)}
  ]) assert.equal(parsePilotConfirmedText(bad),null)
  assert.equal(parsePilotQuery(b),null)
})
