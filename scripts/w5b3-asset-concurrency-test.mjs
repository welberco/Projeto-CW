import { randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { spawn, spawnSync } from 'node:child_process'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const config = readFileSync(path.join(root, 'supabase', 'config.toml'), 'utf8')
const projectId = /^project_id\s*=\s*"([a-z0-9-]+)"\s*$/mu.exec(config)?.[1]
if (projectId === undefined) fail('W5B3_CONCURRENCY_BLOCKER: projeto Supabase local não identificado.')
const container = `supabase_db_${projectId}`
const suffix = randomUUID().replaceAll('-', '')
const user = randomUUID()
const tenant = randomUUID()
const tenantRef = randomUUID()
const membership = randomUUID()
const correlations = Array.from({ length: 24 }, () => randomUUID())

function fail(message) { process.stderr.write(`${message}\n`); process.exit(1) }
function args(sql) { return ['exec','-i',container,'psql','-X','-q','-A','-t','-v','ON_ERROR_STOP=1','-U','postgres','-d','postgres','-c',sql] }
function run(sql) {
  const result = spawnSync('docker', args(sql), { cwd: root, encoding: 'utf8', stdio: 'pipe' })
  if (result.error !== undefined || result.status !== 0) fail(`W5B3_CONCURRENCY_BLOCKER: ${result.error?.message ?? result.stderr.trim()}`)
  return result.stdout.trim()
}
function runAsync(sql) {
  return new Promise((resolve,reject) => {
    const child = spawn('docker', args(sql), { cwd: root, stdio: ['ignore','pipe','pipe'] })
    let out=''; let err=''
    child.stdout.setEncoding('utf8'); child.stderr.setEncoding('utf8')
    child.stdout.on('data',(chunk)=>{out+=chunk}); child.stderr.on('data',(chunk)=>{err+=chunk})
    child.on('error',reject); child.on('close',(code)=>code===0?resolve(out.trim()):reject(new Error(err.trim()||`psql exited ${code}`)))
  })
}
function auth(sql,hold=false) {
  return `begin; set local "request.jwt.claim.sub"='${user}'; set local role authenticated; ${sql}; ${hold?'select pg_catalog.pg_sleep(1);':''} commit;`
}
function json(output) { return output.split(/\r?\n/u).map((line)=>line.trim()).find((line)=>line.startsWith('{')&&line.endsWith('}')) }
function oneSuccessOneFailure(results,error,label) {
  const ok=results.filter((result)=>result.status==='fulfilled')
  const bad=results.filter((result)=>result.status==='rejected')
  if(ok.length!==1||bad.length!==1||!String(bad[0].reason).includes(error))
    fail(`W5B3_CONCURRENCY_FAIL: ${label} (${results.map((result)=>result.status).join(',')}).`)
}

const running=spawnSync('docker',['inspect','--format','{{.State.Running}}',container],{cwd:root,encoding:'utf8',stdio:'pipe'})
if(running.status!==0||running.stdout.trim()!=='true') fail('W5B3_CONCURRENCY_BLOCKER: PostgreSQL do Supabase LOCAL não está em execução.')

run(`
insert into auth.users(id,aud,role,email,email_confirmed_at,created_at,updated_at)
values('${user}','authenticated','authenticated','w5b3-race-${suffix}@example.invalid',statement_timestamp(),statement_timestamp(),statement_timestamp());
insert into public.tenants(id,tenant_ref,display_name,status,created_by) values('${tenant}','${tenantRef}','W5B3 Race ${suffix}','active','${user}');
select * from private.provision_tenant_authorization('${tenant}',null,'${user}','${randomUUID()}');
insert into public.tenant_memberships(id,tenant_id,user_id,status,joined_at,created_by,profile_id,profile_assigned_at,profile_assigned_by)
select '${membership}','${tenant}','${user}','active',statement_timestamp(),'${user}',id,statement_timestamp(),'${user}'
from public.tenant_profiles where tenant_id='${tenant}' and template_key='manager';`)

const type=JSON.parse(run(auth(
  `select public.create_asset_type('Bomba',null,'[{"key":"serial","label":"Série","type":"STRING","required":true,"nullable":false}]'::jsonb,'race type','${correlations[0]}','w5b3-type-${suffix}')::text`)))
const createAsset=(index,key,hold=false)=>auth(
  `select public.create_asset('Bomba ${index}',null,'${type.id}',null,null,null,'OPERATIONAL','{"serial":"SN-${index}"}'::jsonb,array[]::text[],'race create','${correlations[1+index]}','${key}')::text`,hold)

// 1. Concurrent creates receive unique monotonic codes.
const created=await Promise.all([0,1,2,3].map((index)=>
  runAsync(createAsset(index,`w5b3-create-${suffix}-${index}`,true))))
const assets=created.map((output)=>JSON.parse(json(output)))
const codes=assets.map((asset)=>asset.code).sort()
if(JSON.stringify(codes)!==JSON.stringify(['AT-00001','AT-00002','AT-00003','AT-00004']))
  fail(`W5B3_CONCURRENCY_FAIL: códigos concorrentes não únicos/monotônicos (${codes.join(',')}).`)
if(run(`select next_number from private.asset_code_allocators where tenant_id='${tenant}'`)!=='5')
  fail('W5B3_CONCURRENCY_FAIL: allocator não avançou exatamente quatro números.')

// 2. Same-key concurrent create replays one stable asset and burns no code.
const sameKey=`w5b3-same-${suffix}`
const same=await Promise.all([
  runAsync(createAsset(9,sameKey,true)),
  (async()=>{await new Promise((resolve)=>setTimeout(resolve,100)); return runAsync(createAsset(9,sameKey))})(),
])
if(json(same[0])===undefined||json(same[0])!==json(same[1]))
  fail('W5B3_CONCURRENCY_FAIL: same-key create não foi estável.')
const replayed=JSON.parse(json(same[0]))
if(replayed.code!=='AT-00005')
  fail('W5B3_CONCURRENCY_FAIL: same-key create não recebeu o próximo código único.')
if(run(`select count(*) from public.assets where tenant_id='${tenant}'`)!=='5')
  fail('W5B3_CONCURRENCY_FAIL: same-key create duplicou o Asset.')
if(run(`select next_number from private.asset_code_allocators where tenant_id='${tenant}'`)!=='6')
  fail('W5B3_CONCURRENCY_FAIL: replay consumiu outro código.')

// 3. Two assets disputing one alias: exactly one wins the namespace.
oneSuccessOneFailure(await Promise.allSettled([0,1].map((index)=>runAsync(auth(
  `select public.update_asset('${assets[index].id}',1,'Bomba ${index}',null,null,null,'OPERATIONAL','{"serial":"SN-${index}"}'::jsonb,array['DISPUTED-${suffix}'],array[]::uuid[],'alias race','${correlations[10+index]}','w5b3-alias-${suffix}-${index}')`,true)))),
  'ASSET_IDENTIFIER_CONFLICT','Asset alias dispute')
if(run(`select count(*) from public.asset_identifiers where tenant_id='${tenant}' and normalized_identifier='disputed-${suffix}'`)!=='1')
  fail('W5B3_CONCURRENCY_FAIL: alias disputado não ficou único no registry.')

run(`set session_replication_role=replica;
delete from public.asset_identifiers where tenant_id='${tenant}';
delete from public.assets where tenant_id='${tenant}';
delete from private.asset_code_allocators where tenant_id='${tenant}';
delete from public.asset_type_revisions where tenant_id='${tenant}';
delete from public.asset_types where tenant_id='${tenant}';
delete from private.command_idempotency where tenant_id='${tenant}';
delete from private.outbox_events where tenant_id='${tenant}';
delete from public.history_entries where tenant_id='${tenant}';
delete from public.audit_events where tenant_id='${tenant}';
delete from private.authorization_profile_rollouts where tenant_id='${tenant}';
delete from public.tenant_permission_overrides where tenant_id='${tenant}';
delete from public.tenant_profile_permissions where tenant_id='${tenant}';
delete from public.tenant_memberships where tenant_id='${tenant}';
delete from public.tenant_profiles where tenant_id='${tenant}';
delete from public.tenant_entitlements where tenant_id='${tenant}';
delete from public.tenants where id='${tenant}';
delete from public.app_users where id='${user}';
delete from auth.users where id='${user}';`)

process.stdout.write('W5B3_CONCURRENCY_OK: 3 casos cobrem códigos únicos/monotônicos sob creates simultâneos, replay same-key sem queimar código e alias disputado sob concorrência real.\n')
