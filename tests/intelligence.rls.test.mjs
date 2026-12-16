import { after, before, test } from 'node:test'
import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { PGlite } from '@electric-sql/pglite'

/**
 * Offline PostgreSQL integration tests. No Supabase credentials, network calls,
 * production data, or permanent database. The fixture mimics the relevant
 * membership/module SELECT policies for ordinary authenticated users; auth.uid()
 * emulates the verified JWT subject supplied by Supabase (not its HTTP gateway).
 */
const db = new PGlite()
const uuid = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0')
const A=uuid(1), B=uuid(2), inactive=uuid(3), disabled=uuid(4)
const adminA=uuid(11), financeA=uuid(12), adminB=uuid(13), manager=uuid(14)
const inactiveMember=uuid(15), technician=uuid(16), outsider=uuid(17)
const accounting=uuid(18), adminInactive=uuid(19), adminDisabled=uuid(20)
const table = 'public.intelligence_macro_observaciones'
const insert = (company, value=4.75, period='2024-11-01', published='2024-12-01') =>
  db.query(`insert into ${table} (empresa_id,indicador,periodo,valor,fecha_publicacion,referencia)
    values ($1,'tpm',$2,$3,$4,'Fuente ficticia de prueba') returning id,empresa_id,valor,created_by,created_at`,
    [company,period,value,published])

async function asRole(user, fn, role='authenticated') {
  await db.query("select set_config('request.jwt.claim.sub',$1,false)",[user??''])
  await db.exec('set role '+role)
  try { return await fn() }
  finally { await db.exec('reset role'); await db.query("select set_config('request.jwt.claim.sub','',false)") }
}
const visible = () => db.query(`select empresa_id,valor,created_by from ${table} order by empresa_id,valor`)
const denied = fn => assert.rejects(fn, e=>e.code==='42501')
const constraint = fn => assert.rejects(fn, e=>e.code==='23514')

before(async () => {
  await db.exec(`
    create role authenticated nologin;
    create role anon nologin;
    create schema auth;
    create function auth.uid() returns uuid language sql stable as $$
      select nullif(current_setting('request.jwt.claim.sub', true),'')::uuid
    $$;
    grant usage on schema auth,public to authenticated,anon;
    grant execute on function auth.uid() to authenticated,anon;
    create table public.empresas(id uuid primary key,nombre text not null,activa boolean not null);
    create table public.usuario_empresas(usuario_id uuid not null,empresa_id uuid not null references public.empresas(id),rol text not null,activo boolean not null,primary key(usuario_id,empresa_id));
    create table public.empresa_modulos(empresa_id uuid not null references public.empresas(id),modulo text not null,habilitado boolean not null,primary key(empresa_id,modulo));
    alter table public.empresas enable row level security;
    alter table public.usuario_empresas enable row level security;
    alter table public.empresa_modulos enable row level security;
    grant select on public.empresas,public.usuario_empresas,public.empresa_modulos to authenticated;
    create policy fixture_membership_select on public.usuario_empresas for select to authenticated
      using (usuario_id=auth.uid() and activo=true);
    create policy fixture_company_select on public.empresas for select to authenticated
      using (exists(select 1 from public.usuario_empresas ue where ue.usuario_id=auth.uid() and ue.empresa_id=empresas.id and ue.activo=true));
    create policy fixture_module_select on public.empresa_modulos for select to authenticated
      using (exists(select 1 from public.usuario_empresas ue where ue.usuario_id=auth.uid() and ue.empresa_id=empresa_modulos.empresa_id and ue.activo=true));
  `)
  for(const [id,name,active,enabled] of [[A,'Ficticia A',true,true],[B,'Ficticia B',true,true],[inactive,'Ficticia inactiva',false,true],[disabled,'Ficticia sin módulo',true,false]]) {
    await db.query('insert into public.empresas values($1,$2,$3)',[id,name,active])
    await db.query("insert into public.empresa_modulos values($1,'financiero',$2)",[id,enabled])
  }
  for(const row of [[adminA,A,'admin',true],[financeA,A,'finanzas',true],[accounting,A,'administracion_financiera',true],[adminB,B,'admin',true],[manager,A,'gerencia',true],[inactiveMember,A,'admin',false],[technician,A,'tecnico_ot',true],[adminInactive,inactive,'admin',true],[adminDisabled,disabled,'admin',true]]) {
    await db.query('insert into public.usuario_empresas values($1,$2,$3,$4)',row)
  }
  await db.exec(await readFile(new URL('../supabase/proposed-migrations/intelligence_macro_v1.sql',import.meta.url),'utf8'))
  await asRole(adminA,()=>insert(A,4.5))
  await asRole(adminB,()=>insert(B,6.5))
  // Historical rows exist even if a company later becomes inactive or loses a module.
  for(const company of [inactive,disabled]) {
    await db.query(`insert into ${table}(empresa_id,indicador,periodo,valor,fecha_publicacion,referencia,created_by)
      values ($1,'tpm','2024-11-01',7,'2024-12-01','Dato histórico ficticio',$2)`,[company,adminInactive])
  }
})
after(async()=>{await db.close()})

test('administrador A no lee B ni empresas no autorizadas, aun sin filtro',async()=>{
  const {rows}=await asRole(adminA,visible)
  assert.equal(rows.length,1); assert.equal(rows[0].empresa_id,A)
})
test('administrador B solo lee B',async()=>{
  const {rows}=await asRole(adminB,visible)
  assert.equal(rows.length,1); assert.equal(rows[0].empresa_id,B)
})
test('aislamiento: administrador A no inserta en B',()=>asRole(adminA,()=>denied(()=>insert(B))))
test('gerencia lee su empresa pero no puede registrar',()=>asRole(manager,async()=>{
  assert.equal((await visible()).rows.length,1)
  await denied(()=>insert(A))
}))
test('usuario financiero registra y conserva versión anterior',()=>asRole(financeA,async()=>{
  const {rows:[created]}=await insert(A,4.75)
  assert.equal(created.created_by,financeA)
  assert.ok(created.created_at)
  assert.deepEqual((await visible()).rows.map(r=>Number(r.valor)),[4.5,4.75])
}))
test('administración financiera puede insertar',()=>asRole(accounting,async()=>{
  const {rows}=await insert(A,5)
  assert.equal(rows[0].created_by,accounting)
}))
for(const [name,user,company] of [
  ['membresía inactiva',inactiveMember,A],
  ['rol técnico',technician,A],
  ['sin membresía',outsider,A],
  ['empresa inactiva',adminInactive,inactive],
  ['módulo deshabilitado',adminDisabled,disabled],
  ['sesión sin sujeto',null,A],
]) {
  test(name+': no lee ni escribe',()=>asRole(user,async()=>{
    assert.equal((await visible()).rows.length,0)
    await denied(()=>insert(company))
  }))
}
test('anónimo sin privilegios de lectura ni escritura',()=>asRole(null,async()=>{
  await denied(visible)
  await denied(()=>insert(A))
},'anon'))
test('historial no modificable por usuarios: UPDATE y DELETE bloqueados',()=>asRole(adminA,async()=>{
  await denied(()=>db.exec(`update ${table} set valor=42`))
  await denied(()=>db.exec(`delete from ${table}`))
  assert.deepEqual((await visible()).rows.map(r=>Number(r.valor)),[4.5,4.75,5])
}))
test('columnas de auditoría e ID no se pueden falsear en el INSERT',()=>asRole(adminA,async()=>{
  for(const [column,value] of [['created_by',outsider],['created_at','2024-01-01'],['id',uuid(99)]]) {
    await denied(()=>db.query(`insert into ${table}(empresa_id,indicador,periodo,valor,fecha_publicacion,referencia,${column})
      values($1,'tpm','2024-11-01',4.75,'2024-12-01','Fuente ficticia',$2)`,[A,value]))
  }
}))
test('valores fuera del rango y períodos no mensuales rechazados por restricciones',()=>asRole(adminA,async()=>{
  await constraint(()=>insert(A,101))
  await constraint(()=>insert(A,-1))
  await constraint(()=>insert(A,4.75,'2024-11-02'))
  await constraint(()=>insert(A,4.75,'2024-11-01','2024-10-30'))
}))
test('mes en curso y publicación futura rechazados por RLS',()=>asRole(adminA,async()=>{
  const {rows:[{month}]}=await db.query("select to_char(now() at time zone 'America/Santiago','YYYY-MM') as month")
  await denied(()=>insert(A,4.75,month+'-01',month+'-01'))
  await denied(()=>insert(A,4.75,'2024-11-01','2099-12-01'))
}))
test('deshabilitar empresa o módulo revoca acceso sin eliminar historial',async()=>{
  await db.query('update public.empresas set activa=false where id=$1',[A])
  await asRole(adminA,async()=>{
    assert.equal((await visible()).rows.length,0)
    await denied(()=>insert(A))
  })
  await db.query('update public.empresas set activa=true where id=$1',[A])
  await db.query("update public.empresa_modulos set habilitado=false where empresa_id=$1 and modulo='financiero'",[A])
  await asRole(adminA,async()=>{
    assert.equal((await visible()).rows.length,0)
    await denied(()=>insert(A))
  })
  await db.query("update public.empresa_modulos set habilitado=true where empresa_id=$1 and modulo='financiero'",[A])
  assert.equal((await asRole(adminA,visible)).rows.length,3)
})
