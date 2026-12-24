import { randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { spawn, spawnSync } from 'node:child_process'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const config = readFileSync(path.join(root, 'supabase', 'config.toml'), 'utf8')
const projectId = /^project_id\s*=\s*"([a-z0-9-]+)"\s*$/mu.exec(config)?.[1]
if (projectId === undefined) fail('W5B2_CONCURRENCY_BLOCKER: projeto Supabase local não identificado.')
const container = `supabase_db_${projectId}`
const suffix = randomUUID().replaceAll('-', '')
const users = Array.from({ length: 2 }, () => randomUUID())
const tenants = Array.from({ length: 2 }, () => randomUUID())
const tenantRefs = Array.from({ length: 2 }, () => randomUUID())
const memberships = Array.from({ length: 2 }, () => randomUUID())
const correlations = Array.from({ length: 24 }, () => randomUUID())

function fail(message) { process.stderr.write(`${message}\n`); process.exit(1) }
function args(sql) { return ['exec','-i',container,'psql','-X','-q','-A','-t','-v','ON_ERROR_STOP=1','-U','postgres','-d','postgres','-c',sql] }
function run(sql) {
  const result = spawnSync('docker', args(sql), { cwd: root, encoding: 'utf8', stdio: 'pipe' })
  if (result.error !== undefined || result.status !== 0) fail(`W5B2_CONCURRENCY_BLOCKER: ${result.error?.message ?? result.stderr.trim()}`)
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
function auth(sql,index=0,hold=false) {
  return `begin; set local "request.jwt.claim.sub"='${users[index]}'; set local role authenticated; ${sql}; ${hold?'select pg_catalog.pg_sleep(1);':''} commit;`
}
function json(output) { return output.split(/\r?\n/u).map((line)=>line.trim()).find((line)=>line.startsWith('{')&&line.endsWith('}')) }
function oneSuccessOneFailure(results,error,label) {
  const ok=results.filter((result)=>result.status==='fulfilled')
  const bad=results.filter((result)=>result.status==='rejected')
  if(ok.length!==1||bad.length!==1||!String(bad[0].reason).includes(error))
    fail(`W5B2_CONCURRENCY_FAIL: ${label} (${results.map((result)=>result.status).join(',')}).`)
}
async function stagger(first,second) {
  const firstRun=runAsync(first)
  await new Promise((resolve)=>setTimeout(resolve,100))
  const secondRun=runAsync(second)
  return Promise.allSettled([firstRun,secondRun])
}

const running=spawnSync('docker',['inspect','--format','{{.State.Running}}',container],{cwd:root,encoding:'utf8',stdio:'pipe'})
if(running.status!==0||running.stdout.trim()!=='true') fail('W5B2_CONCURRENCY_BLOCKER: PostgreSQL do Supabase LOCAL não está em execução.')

run(`
insert into auth.users(id,aud,role,email,email_confirmed_at,created_at,updated_at)
select id,'authenticated','authenticated','w5b2-race-'||id||'@example.invalid',statement_timestamp(),statement_timestamp(),statement_timestamp()
from pg_catalog.unnest(array[${users.map((id)=>`'${id}'::uuid`).join(',')}]) fixture(id);
${tenants.map((tenant,index)=>`insert into public.tenants(id,tenant_ref,display_name,status,created_by) values('${tenant}','${tenantRefs[index]}','W5B2 Race ${suffix} ${index}','active','${users[index]}');
select * from private.provision_tenant_authorization('${tenant}',null,'${users[index]}','${randomUUID()}');
insert into public.tenant_memberships(id,tenant_id,user_id,status,joined_at,created_by,profile_id,profile_assigned_at,profile_assigned_by)
select '${memberships[index]}','${tenant}','${users[index]}','active',statement_timestamp(),'${users[index]}',id,statement_timestamp(),'${users[index]}'
from public.tenant_profiles where tenant_id='${tenant}' and template_key='manager';`).join('\n')}`)

const fields=`'[{"key":"serial","label":"Série","type":"STRING","required":true,"nullable":false}]'::jsonb`

// 1. Same-key create is one stable command and one revision.
const sameKey=`w5b2-same-${suffix}`
const same=await Promise.all([
  runAsync(auth(`select public.create_asset_type('Bomba',null,${fields},'same key','${correlations[0]}','${sameKey}')::text`,0,true)),
  (async()=>{await new Promise((resolve)=>setTimeout(resolve,100)); return runAsync(auth(`select public.create_asset_type('Bomba',null,${fields},'same key','${correlations[1]}','${sameKey}')::text`,0))})(),
])
if(json(same[0])===undefined||json(same[0])!==json(same[1])) fail('W5B2_CONCURRENCY_FAIL: same-key create não foi estável.')
const pump=JSON.parse(json(same[0]))
if(run(`select count(*) from public.asset_type_revisions where asset_type_id='${pump.id}'`)!=='1')
  fail('W5B2_CONCURRENCY_FAIL: same-key create duplicou a revisão inicial.')

// 2. Different keys cannot duplicate the name case-insensitively in one tenant.
oneSuccessOneFailure(await Promise.allSettled([0,1].map((index)=>runAsync(auth(
  `select public.create_asset_type('${index===0?'Motor':'MOTOR'}',null,'[]'::jsonb,'uniqueness','${correlations[2+index]}','w5b2-dup-${suffix}-${index}')`,0,true)))),
  'asset_types_tenant_name_uq','Asset Type name uniqueness')

// 3. The same name remains independently valid in another tenant.
const otherTenant=JSON.parse(run(auth(
  `select public.create_asset_type('Bomba',null,'[]'::jsonb,'other tenant','${correlations[4]}','w5b2-other-${suffix}')::text`,1)))
if(otherTenant.id===pump.id) fail('W5B2_CONCURRENCY_FAIL: tenants compartilharam o Asset Type.')

// 4. Two definition updates with one expected version have one winner and one new revision.
oneSuccessOneFailure(await Promise.allSettled([0,1].map((index)=>runAsync(auth(
  `select public.update_asset_type('${pump.id}',1,'Bomba',null,
   '[{"key":"serial","label":"Série ${index}","type":"STRING","required":true,"nullable":false}]'::jsonb,
   'definition race','${correlations[5+index]}','w5b2-update-${suffix}-${index}')`,0,true)))),
  'ASSET_TYPE_STATE_OR_VERSION_CONFLICT','Asset Type definition race')
if(run(`select current_revision from public.asset_types where id='${pump.id}'`)!=='2')
  fail('W5B2_CONCURRENCY_FAIL: corrida de definição não avançou exatamente uma revisão.')
if(run(`select count(*) from public.asset_type_revisions where asset_type_id='${pump.id}'`)!=='2')
  fail('W5B2_CONCURRENCY_FAIL: corrida de definição deixou revisões duplicadas.')

// 5. A held update makes concurrent inactivation stale.
const version=run(`select version from public.asset_types where id='${pump.id}'`)
oneSuccessOneFailure(await stagger(
  auth(`select public.update_asset_type('${pump.id}',${version},'Bomba','held',null,'update first','${correlations[7]}','w5b2-held-${suffix}')`,0,true),
  auth(`select public.inactivate_asset_type('${pump.id}',${version},'inactivate second','${correlations[8]}','w5b2-off-${suffix}')`,0)),
  'ASSET_TYPE_STATE_OR_VERSION_CONFLICT','Asset Type update versus inactivate')

run(`set session_replication_role=replica;
delete from public.asset_type_revisions where tenant_id=any(array[${tenants.map((id)=>`'${id}'::uuid`).join(',')}]);
delete from public.asset_types where tenant_id=any(array[${tenants.map((id)=>`'${id}'::uuid`).join(',')}]);
delete from private.command_idempotency where tenant_id=any(array[${tenants.map((id)=>`'${id}'::uuid`).join(',')}]);
delete from private.outbox_events where tenant_id=any(array[${tenants.map((id)=>`'${id}'::uuid`).join(',')}]);
delete from public.history_entries where tenant_id=any(array[${tenants.map((id)=>`'${id}'::uuid`).join(',')}]);
delete from public.audit_events where tenant_id=any(array[${tenants.map((id)=>`'${id}'::uuid`).join(',')}]);
delete from private.authorization_profile_rollouts where tenant_id=any(array[${tenants.map((id)=>`'${id}'::uuid`).join(',')}]);
delete from public.tenant_permission_overrides where tenant_id=any(array[${tenants.map((id)=>`'${id}'::uuid`).join(',')}]);
delete from public.tenant_profile_permissions where tenant_id=any(array[${tenants.map((id)=>`'${id}'::uuid`).join(',')}]);
delete from public.tenant_memberships where tenant_id=any(array[${tenants.map((id)=>`'${id}'::uuid`).join(',')}]);
delete from public.tenant_profiles where tenant_id=any(array[${tenants.map((id)=>`'${id}'::uuid`).join(',')}]);
delete from public.tenant_entitlements where tenant_id=any(array[${tenants.map((id)=>`'${id}'::uuid`).join(',')}]);
delete from public.tenants where id=any(array[${tenants.map((id)=>`'${id}'::uuid`).join(',')}]);
delete from public.app_users where id=any(array[${users.map((id)=>`'${id}'::uuid`).join(',')}]);
delete from auth.users where id=any(array[${users.map((id)=>`'${id}'::uuid`).join(',')}]);`)

process.stdout.write('W5B2_CONCURRENCY_OK: 5 casos cobrem replay, unicidade case-insensitive, isolamento de tenant, revisão atômica e optimistic locking sob concorrência real.\n')
