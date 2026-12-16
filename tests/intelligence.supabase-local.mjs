/**
 * Real Supabase Auth + PostgREST + PostgreSQL integration on a disposable local stack.
 * No project linking, no remote credentials, no existing project/containers reused.
 * Requires the repository's installed Supabase CLI and a LOCAL Docker Engine.
 */
import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, dirname } from 'node:path'
import { createRequire } from 'node:module'
import { fileURLToPath } from 'node:url'
import { spawnSync } from 'node:child_process'
import { createClient } from '@supabase/supabase-js'

const root = fileURLToPath(new URL('../', import.meta.url))
// Resolve the actual platform binary from the installed, lockfile-pinned CLI.
// No shell/npx, no remote downloads on invocation, no CLI override.
const lock = JSON.parse(readFileSync(join(root, 'package-lock.json'), 'utf8'))
const expectedCli = lock.packages['node_modules/supabase']?.version
const resolveCli = () => {
  const packagePath = join(root, 'node_modules', 'supabase', 'package.json')
  assert.ok(existsSync(packagePath), 'CLI Supabase no instalada; ejecuta npm ci desde esta rama.')
  const manifest = JSON.parse(readFileSync(packagePath, 'utf8'))
  assert.equal(manifest.version, expectedCli, 'La CLI instalada no coincide con el lockfile.')
  assert.equal(expectedCli, '2.122.1', 'Versión de CLI distinta de esta propuesta de validación.')
  const platform = `${process.platform}-${process.arch}`.replace(/^win32-/, 'windows-')
  const variants = process.platform === 'linux' ? [platform, `${platform}-musl`] : [platform]
  const req = createRequire(packagePath)
  for (const variant of variants) {
    const name = `@supabase/cli-${variant}`
    if (manifest.optionalDependencies?.[name] !== expectedCli) continue
    let pkg
    try { pkg = req.resolve(`${name}/package.json`) } catch { continue }
    assert.equal(JSON.parse(readFileSync(pkg, 'utf8')).version, expectedCli, 'Binario de CLI no coincide con el lockfile.')
    const binary = join(dirname(pkg), 'bin', process.platform === 'win32' ? 'supabase.exe' : 'supabase')
    if (existsSync(binary)) return binary
  }
  throw new Error('Binario local de Supabase CLI para esta plataforma no disponible; ejecuta npm ci sin omitir dependencias opcionales.')
}
let cli
const fixture = readFileSync(new URL('./fixtures/intelligence-supabase-local.sql', import.meta.url), 'utf8')
const migration = readFileSync(new URL('../supabase/proposed-migrations/intelligence_macro_v1.sql', import.meta.url), 'utf8')
const project = `intelligence-local-${randomUUID().replaceAll('-', '').slice(0, 16)}`
const container = `supabase_db_${project}`
const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !/^(SUPABASE_|NEXT_PUBLIC_SUPABASE_|PG[A-Z_]*$|DATABASE_URL$|DB_URL$)/i.test(k)))
// CLI and Docker never read .env or config from the repository: cwd is disposable.
// Docker Desktop for Windows reports npipe:////./pipe/dockerDesktopLinuxEngine.
const isLocalDocker = host => /^unix:\/\/\//.test(host) || /^npipe:\/{3,4}\.\/pipe\/[\w.-]+$/i.test(host)
const isLocalApi = value => {
  try { const u = new URL(value); return u.protocol === 'http:' && ['127.0.0.1', 'localhost', '[::1]'].includes(u.hostname) && u.port === '54321' && u.pathname === '/' && !u.username && !u.password && !u.search && !u.hash } catch { return false }
}
const table = 'intelligence_macro_observaciones'
const uuid = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`
const A = uuid(1), B = uuid(2), inactive = uuid(3), disabled = uuid(4)
const payload = (company, value = 4.75) => ({ empresa_id: company, indicador: 'tpm', periodo: '2024-11-01', valor: value, fecha_publicacion: '2024-12-01', referencia: 'Fuente ficticia de prueba' })
const checked = (result, label) => { assert.ok(!result.error, `${label}: ${result.error?.code ?? result.error?.status ?? 'error'}`); return result.data }
// bcrypt accepts at most 72 bytes. Two UUIDs plus the prefix were 77 bytes.
const fixturePassword = () => `Test!${randomUUID()}`
const summarizeAuthLogs = logs => {
  const labels = [
    [/bcrypt|hash(?:ing)? password|password.{0,35}(?:too long|72 bytes|72 characters)/i, 'hash de contraseña / bcrypt'],
    [/invalid email|email.{0,30}invalid/i, 'dirección de correo no válida'],
    [/permission denied|insufficient privilege/i, 'permiso SQL insuficiente'],
    [/relation.{0,120}does not exist|undefined table/i, 'relación SQL no disponible'],
    [/foreign key|violates.{0,50}constraint/i, 'restricción SQL'],
    [/duplicate key|already exists/i, 'registro duplicado'],
    [/connection refused|connection reset|connection timeout/i, 'conexión DB de Auth'],
    [/database error creating new user/i, 'error de base de datos al crear usuario'],
  ]
  const found = labels.filter(([pattern]) => pattern.test(logs)).map(([, label]) => label)
  const codes = [...new Set([...logs.matchAll(/SQLSTATE[ :]+([0-9A-Z]{5})/gi)].map(m => m[1]))]
  return [...found, ...codes.map(code => `SQLSTATE ${code}`)]
}
function authDiagnostics() {
  // Read only the ephemeral Auth container. Output categories/codes, not raw logs.
  const result = spawnSync('docker', ['logs', '--tail', '80', `supabase_auth_${project}`], { cwd: workdir, env, encoding: 'utf8', maxBuffer: 4 * 1024 * 1024, timeout: 30_000, windowsHide: true })
  if (result.error || result.status !== 0) { console.error('Diagnóstico Auth local no disponible.'); return }
  const summary = summarizeAuthLogs(`${result.stdout}\n${result.stderr}`)
  console.error(`Diagnóstico Auth local (sin secretos): ${summary.join('; ') || 'sin categoría reconocida'}.`)
}
const checkedAuth = (result, label) => {
  if (result.error) authDiagnostics()
  return checked(result, label)
}
const rejected = (result, label) => { assert.ok(result.error, `${label}: la operación debía rechazarse`); assert.ok(['42501','23514'].includes(result.error.code), `${label}: código inesperado ${result.error.code}`) }
let workdir, started = false, passed = 0
const docker = (args, opts = {}) => run('docker', args, opts)
function run(bin, args, { input, timeout = 60_000 } = {}) {
  const result = spawnSync(bin, args, { cwd: workdir ?? tmpdir(), env, input, encoding: 'utf8', maxBuffer: 16 * 1024 * 1024, timeout, windowsHide: true })
  // Never print stdout or stderr wholesale: CLI status includes local secret keys.
  if (result.error || result.status !== 0) throw new Error(`${bin === cli ? 'Supabase CLI' : bin} ${args[0]} falló (${result.error?.code ?? result.status ?? 'sin estado'}).`)
  return result.stdout.trim()
}
const supa = (args, opts) => run(cli, workdir ? ['--workdir', workdir, ...args] : args, opts)
const sql = query => docker(['exec', '-i', container, 'psql', '-X', '-v', 'ON_ERROR_STOP=1', '-U', 'postgres', '-d', 'postgres'], { input: query })
const pass = label => { passed++; console.log(`PASS ${label}`) }
function statement(value) { assert.match(value, /^[a-z0-9_-]+$/i); return `'${value}'` }
async function main() {
  assert.ok(process.argv.length === 2 || (process.argv.length === 3 && process.argv[2] === '--check-cli'), 'Argumento no reconocido.')
  cli = resolveCli()
  assert.equal(supa(['--version']).split(/\r?\n/)[0].trim(), expectedCli, 'Versión del binario distinta del lockfile')
  console.log(`CLI Supabase verificada: ${expectedCli}`)
  if (process.argv[2] === '--check-cli') return
  // Fail BEFORE starting resources if Docker is unavailable or its endpoint is remote.
  if (env.DOCKER_HOST && !isLocalDocker(env.DOCKER_HOST)) throw new Error('DOCKER_HOST no es un socket local; prueba cancelada.')
  let host
  try { host = docker(['context', 'inspect', '--format', '{{.Endpoints.docker.Host}}']) } catch { throw new Error('Docker local no disponible. Instala/inicia un motor Docker local; no se ha contactado ninguna base de datos.') }
  assert.ok(isLocalDocker(host), 'El contexto Docker no utiliza un socket local; prueba cancelada.')
  docker(['info', '--format', '{{.ServerVersion}}'])
  workdir = mkdtempSync(join(tmpdir(), 'tralixia-intelligence-'))
  supa(['init'])
  const configPath = join(workdir, 'supabase', 'config.toml')
  const config = readFileSync(configPath, 'utf8')
  assert.match(config, /^project_id\s*=\s*"[^"\r\n]+"/m)
  writeFileSync(configPath, config.replace(/^project_id\s*=\s*"[^"\r\n]+"/m, `project_id = "${project}"`))
  assert.ok(!docker(['ps', '-a', '--format', '{{.Names}}']).split(/\r?\n/).some(name => name.endsWith(`_${project}`)), 'Ya existe un contenedor con el ID temporal; cancelado.')
  assert.ok(!docker(['volume', 'ls', '--format', '{{.Name}}']).split(/\r?\n/).some(name => name.endsWith(`_${project}`)), 'Ya existe un volumen con ID temporal; cancelado.')
  console.log('Iniciando Supabase local efímero (las imágenes pueden tardar en descargarse).')
  started = true
  supa(['start'], { timeout: 20 * 60_000 })
  const status = JSON.parse(supa(['status', '-o', 'json']))
  const url = status.API_URL
  assert.ok(isLocalApi(url), 'URL API ajena a localhost:54321; prueba cancelada.')
  const anonKey = status.ANON_KEY || status.PUBLISHABLE_KEY
  const serviceKey = status.SERVICE_ROLE_KEY || status.SECRET_KEY
  assert.ok(anonKey && serviceKey && anonKey !== serviceKey, 'Claves locales diferenciadas no disponibles.')
  // No redirects, no requests to non-local URLs; no keys printed or stored in repo.
  const safeFetch = (resource, init) => {
    const target = new URL(typeof resource === 'string' || resource instanceof URL ? resource : resource.url)
    assert.equal(target.origin, new URL(url).origin, 'Solicitud fuera del origen local bloqueada.')
    return fetch(resource, { ...init, redirect: 'error', signal: AbortSignal.timeout(30_000) })
  }
  const client = key => createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false }, global: { fetch: safeFetch } })
  const admin = client(serviceKey) // only for creating fake Auth accounts, never used by app tests
  const anon = client(anonKey)
  assert.equal(docker(['inspect', '--format', '{{.Name}}', container]), `/${container}`)
  sql(fixture)
  sql(migration)
  sql(`insert into public.empresas values ('${A}','Ficticia A',true),('${B}','Ficticia B',true),('${inactive}','Ficticia inactiva',false),('${disabled}','Ficticia sin módulo',true);\ninsert into public.empresa_modulos values ('${A}','financiero',true),('${B}','financiero',true),('${inactive}','financiero',true),('${disabled}','financiero',false);`)
  const users = {}
  for (const [name, company, role, active] of [
    ['admin_a', A, 'admin', true], ['finance_a', A, 'finanzas', true], ['accounting_a', A, 'administracion_financiera', true], ['admin_b', B, 'admin', true], ['manager', A, 'gerencia', true], ['tech', A, 'tecnico_ot', true], ['inactive_member', A, 'admin', false], ['inactive_company', inactive, 'admin', true], ['disabled_module', disabled, 'admin', true], ['outsider', null, null, false],
  ]) {
    const email = `${name}.${project}@example.invalid`
    const password = fixturePassword()
    assert.ok(Buffer.byteLength(password, 'utf8') <= 72, 'Contraseña ficticia superior al límite bcrypt.')
    const created = checkedAuth(await admin.auth.admin.createUser({ email, password, email_confirm: true }), `Crear usuario ${name}`).user
    assert.ok(created?.id)
    if (company) sql(`insert into public.usuario_empresas values (${statement(created.id)},${statement(company)},${statement(role)},${active});`)
    const c = client(anonKey)
    const session = checkedAuth(await c.auth.signInWithPassword({ email, password }), `Login ${name}`)
    assert.ok(session.session?.access_token)
    assert.equal(checkedAuth(await c.auth.getUser(), `Auth getUser ${name}`).user.id, created.id)
    users[name] = { c, id: created.id }
  }
  pass('Auth real: diez usuarios ficticios, inicio de sesión y getUser')
  sql(`insert into public.intelligence_macro_observaciones(empresa_id,indicador,periodo,valor,fecha_publicacion,referencia,created_by) values ('${inactive}','tpm','2024-11-01',5,'2024-12-01','Dato ficticio previo','${users.inactive_company.id}'),('${disabled}','tpm','2024-11-01',5,'2024-12-01','Dato ficticio previo','${users.disabled_module.id}'); notify pgrst, 'reload schema';`)
  const read = c => c.from(table).select('id,empresa_id,valor,created_by,created_at').order('valor')
  const insert = (c, company, value) => c.from(table).insert(payload(company, value)).select('id,empresa_id,valor,created_by,created_at').single()
  const { c: a, id: aid } = users.admin_a, { c: b, id: bid } = users.admin_b
  assert.equal(checked(await insert(a, A, 4.5), 'Insert A').created_by, aid)
  assert.equal(checked(await insert(b, B, 6.5), 'Insert B').created_by, bid)
  pass('PostgREST real: INSERT y auditoría por defecto en ambas empresas')
  assert.deepEqual(checked(await read(a), 'Read A').map(x => x.empresa_id), [A])
  assert.deepEqual(checked(await read(b), 'Read B').map(x => x.empresa_id), [B])
  assert.deepEqual(checked(await a.from(table).select('*').eq('empresa_id', B), 'Read B desde A'), [])
  rejected(await insert(a, B), 'Insert cruzado A→B'); rejected(await insert(b, A), 'Insert cruzado B→A')
  pass('Aislamiento multiempresa incluso sin filtro y escritura cruzada')
  for (const key of ['manager','finance_a','accounting_a']) assert.equal(checked(await read(users[key].c), `Lectura ${key}`).length, 1)
  rejected(await insert(users.manager.c, A), 'Gerencia escritura')
  pass('Gerencia solo lectura')
  assert.equal(checked(await insert(users.finance_a.c, A, 4.75), 'Finanzas INSERT').created_by, users.finance_a.id)
  assert.equal(checked(await insert(users.accounting_a.c, A, 5), 'Administración INSERT').created_by, users.accounting_a.id)
  assert.deepEqual(checked(await read(a), 'Historial A').map(x => Number(x.valor)), [4.5, 4.75, 5])
  pass('Finanzas y administración registran correcciones preservando versiones')
  for (const [name, company] of [['tech', A], ['inactive_member', A], ['inactive_company', inactive], ['disabled_module', disabled], ['outsider', A]]) {
    assert.deepEqual(checked(await read(users[name].c), `Lectura ${name}`), [])
    rejected(await insert(users[name].c, company), `Escritura ${name}`)
    pass(`Acceso denegado: ${name}`)
  }
  rejected(await read(anon), 'Anónimo SELECT'); rejected(await insert(anon, A), 'Anónimo INSERT')
  pass('Anónimo: sin lectura ni escritura')
  const rowId = checked(await read(a), 'Historial antes de alteración')[0].id
  rejected(await a.from(table).update({ valor: 9 }).eq('id', rowId), 'UPDATE')
  rejected(await a.from(table).delete().eq('id', rowId), 'DELETE')
  for (const [field, value] of [['id', uuid(99)], ['created_by', bid], ['created_at', '2024-01-01T00:00:00Z']]) rejected(await a.from(table).insert({ ...payload(A), [field]: value }), `Falsificar ${field}`)
  assert.equal(checked(await read(a), 'Historial íntegro').length, 3)
  pass('UPDATE, DELETE y falsificación de auditoría rechazados')
  for (const patch of [{ valor: 101 }, { valor: -1 }, { periodo: '2024-11-02' }, { fecha_publicacion: '2024-10-31' }, { fecha_publicacion: '2099-12-01' }]) rejected(await a.from(table).insert({ ...payload(A), ...patch }), 'Restricción de valor o fecha')
  pass('Restricciones de valor y fecha')
  sql(`update public.empresa_modulos set habilitado=false where empresa_id='${A}' and modulo='financiero';`)
  assert.deepEqual(checked(await read(a), 'Módulo revocado'), [])
  rejected(await insert(a, A), 'Escritura tras revocación')
  sql(`update public.empresa_modulos set habilitado=true where empresa_id='${A}' and modulo='financiero';`)
  assert.equal(checked(await read(a), 'Módulo restaurado').length, 3)
  sql(`update public.empresas set activa=false where id='${A}';`)
  assert.deepEqual(checked(await read(a), 'Empresa desactivada'), [])
  rejected(await insert(a, A), 'Escritura empresa desactivada')
  sql(`update public.empresas set activa=true where id='${A}';`)
  assert.equal(checked(await read(a), 'Empresa reactivada').length, 3)
  pass('Revocación dinámica de módulo y empresa sin perder historial')
  console.log(`Integración local real: ${passed}/${passed} grupos aprobados.`)
}
try { await main() } catch (e) { console.error(`VALIDACIÓN NO COMPLETADA: ${e.message}`); process.exitCode = 1 }
finally {
  if (started) {
    try { supa(['stop', '--project-id', project, '--no-backup'], { timeout: 180_000 }); console.log('Stack efímero eliminado.') }
    catch { console.error(`No se confirmó la limpieza; revisar exclusivamente el proyecto local ${project} en ${workdir}.`); process.exitCode = 1; workdir = undefined }
  }
  if (workdir) rmSync(workdir, { recursive: true, force: true })
}
