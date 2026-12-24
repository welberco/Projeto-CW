begin;

set local search_path = public, extensions, pg_catalog;
select no_plan();

select has_function('public','create_asset_type',array['text','text','jsonb','text','uuid','text'],'asset type create exists');
select has_function('public','update_asset_type',array['uuid','bigint','text','text','jsonb','text','uuid','text'],'asset type update exists');
select has_function('public','inactivate_asset_type',array['uuid','bigint','text','uuid','text'],'asset type inactivate exists');
select has_function('public','reactivate_asset_type',array['uuid','bigint','text','uuid','text'],'asset type reactivate exists');
select has_function('public','list_asset_types',array['text','text','integer','integer'],'asset type list exists');
select has_function('public','get_asset_type',array['uuid'],'asset type detail exists');
select has_function('public','lookup_asset_types',array['text','integer'],'asset type lookup exists');
select is((select count(*) from information_schema.routine_privileges
  where routine_schema='private' and routine_name in ('execute_asset_type_command','assert_w5b_asset_type_access')
    and grantee in ('PUBLIC','anon','authenticated','service_role','cw_worker')),0::bigint,
  'private W5B.2 helpers expose no execution grant to client or technical API roles');
select is((select count(*) from information_schema.routine_privileges
  where routine_schema='public' and routine_name in (
    'create_asset_type','update_asset_type','inactivate_asset_type','reactivate_asset_type',
    'list_asset_types','get_asset_type','lookup_asset_types')
    and grantee='authenticated' and privilege_type='EXECUTE'),7::bigint,
  'authenticated can execute exactly the seven W5B.2 boundaries');
select is((select count(*) from public.permission_catalog
  where resource_code='asset_types'),6::bigint,
  'W5B.2 creates no new asset type permission');

insert into auth.users(id,aud,role,email,email_confirmed_at,created_at,updated_at) values
('5b200000-0000-4000-8000-000000000001','authenticated','authenticated','w5b2-manager-a@example.invalid',statement_timestamp(),statement_timestamp(),statement_timestamp()),
('5b200000-0000-4000-8000-000000000002','authenticated','authenticated','w5b2-technician-a@example.invalid',statement_timestamp(),statement_timestamp(),statement_timestamp()),
('5b200000-0000-4000-8000-000000000003','authenticated','authenticated','w5b2-requester-a@example.invalid',statement_timestamp(),statement_timestamp(),statement_timestamp()),
('5b200000-0000-4000-8000-000000000004','authenticated','authenticated','w5b2-manager-b@example.invalid',statement_timestamp(),statement_timestamp(),statement_timestamp());

create temporary table w5b2_tenant_a as select * from public.bootstrap_initial_tenant(
  '5b200000-0000-4000-8000-000000000001','W5B.2 Tenant A','5b210000-0000-4000-8000-000000000001');
insert into public.tenant_memberships(id,tenant_id,user_id,status,joined_at,created_by,profile_id,profile_assigned_at,profile_assigned_by)
select ('5b220000-0000-4000-8000-00000000000'||fixture.n)::uuid,b.tenant_id,fixture.user_id,'active',statement_timestamp(),
  '5b200000-0000-4000-8000-000000000001',p.id,statement_timestamp(),'5b200000-0000-4000-8000-000000000001'
from w5b2_tenant_a b
join (values
  (2,'5b200000-0000-4000-8000-000000000002'::uuid,'technician'),
  (3,'5b200000-0000-4000-8000-000000000003'::uuid,'requester')
) fixture(n,user_id,template_key) on true
join public.tenant_profiles p on p.tenant_id=b.tenant_id and p.template_key=fixture.template_key;

insert into public.tenants(id,tenant_ref,display_name,status,created_by) values
('5b230000-0000-4000-8000-000000000002','5b240000-0000-4000-8000-000000000002','W5B.2 Tenant B','active','5b200000-0000-4000-8000-000000000004');
do $$ declare manager_profile_id uuid; begin
  perform * from private.provision_tenant_authorization('5b230000-0000-4000-8000-000000000002',null,
    '5b200000-0000-4000-8000-000000000004','5b210000-0000-4000-8000-000000000002');
  select id into strict manager_profile_id from public.tenant_profiles
  where tenant_id='5b230000-0000-4000-8000-000000000002' and template_key='manager';
  insert into public.tenant_memberships(id,tenant_id,user_id,status,joined_at,created_by,profile_id,profile_assigned_at,profile_assigned_by)
  values('5b220000-0000-4000-8000-000000000004','5b230000-0000-4000-8000-000000000002','5b200000-0000-4000-8000-000000000004',
    'active',statement_timestamp(),'5b200000-0000-4000-8000-000000000004',manager_profile_id,statement_timestamp(),'5b200000-0000-4000-8000-000000000004');
end $$;

create temporary table w5b2_results(kind text primary key,result jsonb not null);
grant select,insert,update on table w5b2_results to authenticated;
grant select on table w5b2_tenant_a to authenticated;
set local "request.jwt.claim.sub"='5b200000-0000-4000-8000-000000000001';
set local role authenticated;

insert into w5b2_results values('pump',public.create_asset_type('Bomba','Bomba centrífuga',
  '[{"key":"serial","label":"Número de série","type":"STRING","required":true,"nullable":false,"pattern":"ASSET_IDENTIFIER"},{"key":"power_kw","label":"Potência (kW)","type":"DECIMAL","required":false,"nullable":true,"minimum":0}]'::jsonb,
  'cadastro inicial','5b250000-0000-4000-8000-000000000001','w5b2-pump-create-0001'));
select is((select array_agg(k order by k) from jsonb_object_keys((select result from w5b2_results where kind='pump')) k),
  array['command_correlation_id','current_revision','id','status','version']::text[],'asset type command result is strict');
select is((select (result->>'current_revision')::integer from w5b2_results where kind='pump'),1,
  'create starts at specification revision 1');
select is(public.create_asset_type('Bomba','Bomba centrífuga',
  '[{"key":"serial","label":"Número de série","type":"STRING","required":true,"nullable":false,"pattern":"ASSET_IDENTIFIER"},{"key":"power_kw","label":"Potência (kW)","type":"DECIMAL","required":false,"nullable":true,"minimum":0}]'::jsonb,
  'cadastro inicial','5b250000-0000-4000-8000-000000000099','w5b2-pump-create-0001'),
  (select result from w5b2_results where kind='pump'),'same idempotency key replays the stable result');
select throws_ok($$select public.create_asset_type('Outra bomba',null,'[]'::jsonb,'conflito',
  '5b250000-0000-4000-8000-000000000002','w5b2-pump-create-0001')$$,
  'P0001','IDEMPOTENCY_FINGERPRINT_CONFLICT','same key with another payload conflicts');
select throws_ok($$select public.create_asset_type('bomba',null,'[]'::jsonb,'duplicado',
  '5b250000-0000-4000-8000-000000000003','w5b2-pump-duplicate-0001')$$,
  '23505',null,'asset type name is unique per tenant case-insensitively');
select throws_ok($$select public.create_asset_type('Motor',null,
  '[{"key":"serial","label":"Série","type":"STRING","required":true,"nullable":false,"pattern":"^[A-Z]+$"}]'::jsonb,
  'definição inválida','5b250000-0000-4000-8000-000000000004','w5b2-motor-invalid-0001')$$,
  '22023','INVALID_ASSET_SPECIFICATION_DEFINITION','raw regex pattern is rejected server-side');
select throws_ok($$select public.create_asset_type('Motor',null,
  '[{"key":"serial","label":"Série","type":"STRING","required":true,"nullable":false},{"key":"serial","label":"Outra","type":"STRING","required":false,"nullable":true}]'::jsonb,
  'chave duplicada','5b250000-0000-4000-8000-000000000005','w5b2-motor-dupkey-0001')$$,
  '22023','INVALID_ASSET_SPECIFICATION_DEFINITION','duplicate specification keys are rejected server-side');

select is((select count(*) from public.list_asset_types(null,null,50,0)),1::bigint,
  'administrative list returns the tenant asset type');
select is((select current_revision from public.get_asset_type(
  (select (result->>'id')::uuid from w5b2_results where kind='pump'))),1,
  'detail returns the current revision');
select is((select jsonb_array_length(revisions) from public.get_asset_type(
  (select (result->>'id')::uuid from w5b2_results where kind='pump'))),1,
  'detail returns revision history');
select is((select specification_definition->>'asset_type_id' from public.get_asset_type(
  (select (result->>'id')::uuid from w5b2_results where kind='pump'))),
  (select result->>'id' from w5b2_results where kind='pump'),
  'server builds the definition identity, never the payload');

-- Metadata-only update keeps revision 1.
select lives_ok($$select public.update_asset_type(
  (select (result->>'id')::uuid from w5b2_results where kind='pump'),1,'Bomba','Descrição revisada',null,
  'metadata','5b250000-0000-4000-8000-000000000006','w5b2-pump-meta-0001')$$,
  'metadata-only update works');
select is((select current_revision from public.get_asset_type(
  (select (result->>'id')::uuid from w5b2_results where kind='pump'))),1,
  'metadata-only update creates no revision');
-- Resubmitting identical fields keeps revision 1.
select lives_ok($$select public.update_asset_type(
  (select (result->>'id')::uuid from w5b2_results where kind='pump'),2,'Bomba','Descrição revisada',
  '[{"key":"serial","label":"Número de série","type":"STRING","required":true,"nullable":false,"pattern":"ASSET_IDENTIFIER"},{"key":"power_kw","label":"Potência (kW)","type":"DECIMAL","required":false,"nullable":true,"minimum":0}]'::jsonb,
  'mesma definição','5b250000-0000-4000-8000-000000000007','w5b2-pump-same-0001')$$,
  'identical definition update works');
select is((select current_revision from public.get_asset_type(
  (select (result->>'id')::uuid from w5b2_results where kind='pump'))),1,
  'identical fields create no revision');
-- Changed fields create revision 2; revision 1 stays immutable and readable.
select lives_ok($$select public.update_asset_type(
  (select (result->>'id')::uuid from w5b2_results where kind='pump'),3,'Bomba','Descrição revisada',
  '[{"key":"serial","label":"Número de série","type":"STRING","required":true,"nullable":false,"pattern":"ASSET_IDENTIFIER"},{"key":"power_kw","label":"Potência (kW)","type":"DECIMAL","required":false,"nullable":true,"minimum":0},{"key":"voltage","label":"Tensão","type":"ENUM","required":false,"nullable":true,"options":["220V","380V"]}]'::jsonb,
  'nova definição','5b250000-0000-4000-8000-000000000008','w5b2-pump-rev2-0001')$$,
  'changed definition update works');
select is((select current_revision from public.get_asset_type(
  (select (result->>'id')::uuid from w5b2_results where kind='pump'))),2,
  'changed fields advance current_revision');
select is((select jsonb_array_length(revisions) from public.get_asset_type(
  (select (result->>'id')::uuid from w5b2_results where kind='pump'))),2,
  'both revisions remain readable');
select is((select jsonb_array_length(revisions->0->'specification_definition'->'fields') from public.get_asset_type(
  (select (result->>'id')::uuid from w5b2_results where kind='pump'))),2,
  'revision 1 definition is preserved unchanged');
select throws_ok($$select public.update_asset_type(
  (select (result->>'id')::uuid from w5b2_results where kind='pump'),3,'Bomba',null,null,
  'stale','5b250000-0000-4000-8000-000000000009','w5b2-pump-stale-0001')$$,
  'P0001','ASSET_TYPE_STATE_OR_VERSION_CONFLICT','optimistic locking rejects stale versions');

select lives_ok($$select public.inactivate_asset_type(
  (select (result->>'id')::uuid from w5b2_results where kind='pump'),4,'fora de uso',
  '5b250000-0000-4000-8000-000000000010','w5b2-pump-off-0001')$$,'asset type can be inactivated');
select is((select count(*) from public.lookup_asset_types(null,20)),0::bigint,
  'inactive asset type leaves lookup');
select is((select count(*) from public.list_asset_types(null,'INACTIVE',50,0)),1::bigint,
  'administrative list still returns inactive asset types');
select throws_ok($$select public.create_asset_type('BOMBA',null,'[]'::jsonb,'nome liberado?',
  '5b250000-0000-4000-8000-000000000011','w5b2-pump-name-0001')$$,
  '23505',null,'inactivation does not free the asset type name');
select throws_ok($$select public.update_asset_type(
  (select (result->>'id')::uuid from w5b2_results where kind='pump'),5,'Bomba',null,null,
  'update inativo','5b250000-0000-4000-8000-000000000012','w5b2-pump-upd-off-0001')$$,
  'P0001','ASSET_TYPE_STATE_OR_VERSION_CONFLICT','inactive asset type cannot be updated');
select lives_ok($$select public.reactivate_asset_type(
  (select (result->>'id')::uuid from w5b2_results where kind='pump'),5,'volta ao uso',
  '5b250000-0000-4000-8000-000000000013','w5b2-pump-on-0001')$$,'asset type can be reactivated');
select is((select count(*) from public.lookup_asset_types(null,20)),1::bigint,
  'reactivated asset type returns to lookup');
reset role;

select throws_ok($$update public.asset_type_revisions set revision=99
  where asset_type_id=(select (result->>'id')::uuid from w5b2_results where kind='pump')$$,
  '42501','ASSET_TYPE_REVISION_IMMUTABLE','revisions remain immutable even to the migration owner');
select throws_ok($$delete from public.asset_types
  where id=(select (result->>'id')::uuid from w5b2_results where kind='pump')$$,
  '42501','ASSET_TYPE_DELETE_FORBIDDEN','asset types cannot be physically deleted');

-- Technician: lookup only for asset types.
set local "request.jwt.claim.sub"='5b200000-0000-4000-8000-000000000002';
set local role authenticated;
select is((select count(*) from public.lookup_asset_types(null,20)),1::bigint,
  'Technician baseline can lookup active asset types');
select is((select array_agg(k order by k) from (
  select jsonb_object_keys(pg_catalog.to_jsonb(lookup)) k from public.lookup_asset_types(null,20) lookup) keys),
  array['id','name']::text[],'lookup projection is minimal');
select throws_ok($$select * from public.list_asset_types(null,null,50,0)$$,
  '42501','AUTHORIZATION_DENIED','lookup does not imply administrative read');
select throws_ok($$select * from public.get_asset_type(
  (select (result->>'id')::uuid from w5b2_results where kind='pump'))$$,
  '42501','AUTHORIZATION_DENIED','lookup does not imply detail read');
select throws_ok($$select public.create_asset_type('Negado',null,'[]'::jsonb,'sem autoridade',
  '5b250000-0000-4000-8000-000000000014','w5b2-denied-create-0001')$$,
  '42501','AUTHORIZATION_DENIED','lookup does not imply mutation authority');
select throws_ok($$select private.execute_asset_type_command('create',null,null,'Negado',null,'[]'::jsonb,'x',
  '5b250000-0000-4000-8000-000000000015','w5b2-denied-private-0001')$$,
  '42501',null,'private W5B.2 command is not client callable');
reset role;

-- Requester: no asset type lookup at all (only assets.lookup).
set local "request.jwt.claim.sub"='5b200000-0000-4000-8000-000000000003';
set local role authenticated;
select throws_ok($$select * from public.lookup_asset_types(null,20)$$,
  '42501','AUTHORIZATION_DENIED','Requester has no asset type lookup');
reset role;

-- Cross-tenant anti-enumeration and name independence.
set local "request.jwt.claim.sub"='5b200000-0000-4000-8000-000000000004';
set local role authenticated;
select is((select count(*) from public.get_asset_type(
  (select (result->>'id')::uuid from w5b2_results where kind='pump'))),0::bigint,
  'cross-tenant detail is anti-enumerating');
select is((select count(*) from public.list_asset_types(null,null,50,0)),0::bigint,
  'cross-tenant list is empty');
select lives_ok($$select public.create_asset_type('Bomba',null,'[]'::jsonb,'mesmo nome outro tenant',
  '5b250000-0000-4000-8000-000000000016','w5b2-tenant-b-0001')$$,
  'another tenant may reuse the same asset type name');
reset role;

select is((select count(*) from public.audit_events
  where entity_type='asset_type' and event_type like 'shared.asset_type.%'
    and entity_id=(select (result->>'id')::uuid from w5b2_results where kind='pump')),6::bigint,
  'each successful asset type command emits exactly one Audit fact');
select is((select count(*) from public.history_entries
  where aggregate_type='asset_type'
    and aggregate_id=(select (result->>'id')::uuid from w5b2_results where kind='pump')),6::bigint,
  'each successful asset type command emits exactly one History fact');
select is((select count(*) from private.outbox_events
  where aggregate_type='asset_type'
    and aggregate_id=(select (result->>'id')::uuid from w5b2_results where kind='pump')),6::bigint,
  'each successful asset type command emits exactly one Outbox fact');
select is((select count(*) from private.command_idempotency
  where command_name like 'shared.%_asset_type'),7::bigint,
  'asset type commands persist idempotency state per tenant command');

select * from finish();
rollback;
