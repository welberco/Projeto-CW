begin;

set local search_path = public, extensions, pg_catalog;
select no_plan();

select has_function('public','create_asset',array['text','text','uuid','uuid','uuid','uuid','text','jsonb','text[]','text','uuid','text'],'asset create exists');
select has_function('public','update_asset',array['uuid','bigint','text','text','uuid','uuid','text','jsonb','text[]','uuid[]','text','uuid','text'],'asset update exists');
select has_function('public','list_assets',array['text','text','uuid','integer','integer'],'asset list exists');
select has_function('public','get_asset',array['uuid'],'asset detail exists');
select has_function('public','lookup_assets',array['text','integer'],'asset lookup exists');
select is((select count(*) from information_schema.routine_privileges
  where routine_schema='private' and routine_name in ('execute_asset_command','assert_w5b_asset_access')
    and grantee in ('PUBLIC','anon','authenticated','service_role','cw_worker')),0::bigint,
  'private W5B.3 helpers expose no execution grant to client or technical API roles');
select is((select count(*) from information_schema.routine_privileges
  where routine_schema='public' and routine_name in (
    'create_asset','update_asset','list_assets','get_asset','lookup_assets')
    and grantee='authenticated' and privilege_type='EXECUTE'),5::bigint,
  'authenticated can execute exactly the five W5B.3 boundaries');
select is((select count(*) from public.permission_catalog
  where resource_code='assets'),8::bigint,
  'W5B.3 creates no new asset permission');

insert into auth.users(id,aud,role,email,email_confirmed_at,created_at,updated_at) values
('5b300000-0000-4000-8000-000000000001','authenticated','authenticated','w5b3-manager-a@example.invalid',statement_timestamp(),statement_timestamp(),statement_timestamp()),
('5b300000-0000-4000-8000-000000000002','authenticated','authenticated','w5b3-technician-a@example.invalid',statement_timestamp(),statement_timestamp(),statement_timestamp()),
('5b300000-0000-4000-8000-000000000003','authenticated','authenticated','w5b3-assistant-a@example.invalid',statement_timestamp(),statement_timestamp(),statement_timestamp()),
('5b300000-0000-4000-8000-000000000004','authenticated','authenticated','w5b3-requester-a@example.invalid',statement_timestamp(),statement_timestamp(),statement_timestamp()),
('5b300000-0000-4000-8000-000000000005','authenticated','authenticated','w5b3-manager-b@example.invalid',statement_timestamp(),statement_timestamp(),statement_timestamp());

create temporary table w5b3_tenant_a as select * from public.bootstrap_initial_tenant(
  '5b300000-0000-4000-8000-000000000001','W5B.3 Tenant A','5b310000-0000-4000-8000-000000000001');
insert into public.tenant_memberships(id,tenant_id,user_id,status,joined_at,created_by,profile_id,profile_assigned_at,profile_assigned_by)
select ('5b320000-0000-4000-8000-00000000000'||fixture.n)::uuid,b.tenant_id,fixture.user_id,'active',statement_timestamp(),
  '5b300000-0000-4000-8000-000000000001',p.id,statement_timestamp(),'5b300000-0000-4000-8000-000000000001'
from w5b3_tenant_a b
join (values
  (2,'5b300000-0000-4000-8000-000000000002'::uuid,'technician'),
  (3,'5b300000-0000-4000-8000-000000000003'::uuid,'assistant'),
  (4,'5b300000-0000-4000-8000-000000000004'::uuid,'requester')
) fixture(n,user_id,template_key) on true
join public.tenant_profiles p on p.tenant_id=b.tenant_id and p.template_key=fixture.template_key;

insert into public.tenants(id,tenant_ref,display_name,status,created_by) values
('5b330000-0000-4000-8000-000000000002','5b340000-0000-4000-8000-000000000002','W5B.3 Tenant B','active','5b300000-0000-4000-8000-000000000005');
do $$ declare manager_profile_id uuid; begin
  perform * from private.provision_tenant_authorization('5b330000-0000-4000-8000-000000000002',null,
    '5b300000-0000-4000-8000-000000000005','5b310000-0000-4000-8000-000000000002');
  select id into strict manager_profile_id from public.tenant_profiles
  where tenant_id='5b330000-0000-4000-8000-000000000002' and template_key='manager';
  insert into public.tenant_memberships(id,tenant_id,user_id,status,joined_at,created_by,profile_id,profile_assigned_at,profile_assigned_by)
  values('5b320000-0000-4000-8000-000000000005','5b330000-0000-4000-8000-000000000002','5b300000-0000-4000-8000-000000000005',
    'active',statement_timestamp(),'5b300000-0000-4000-8000-000000000005',manager_profile_id,statement_timestamp(),'5b300000-0000-4000-8000-000000000005');
end $$;

-- Reference fixtures: active/inactive location and cost center in tenant A,
-- plus a location in tenant B for cross-tenant reference checks.
insert into public.location_types(id,tenant_id,code,name,created_by,updated_by)
select '5b360000-0000-4000-8000-000000000001',tenant_id,'AREA','Área',
  '5b300000-0000-4000-8000-000000000001','5b300000-0000-4000-8000-000000000001' from w5b3_tenant_a;
insert into public.locations(id,tenant_id,location_type_id,name,status,inactivated_at,created_by,updated_by)
select fixture.id,b.tenant_id,'5b360000-0000-4000-8000-000000000001',fixture.name,fixture.status,
  case when fixture.status='inactive' then statement_timestamp() end,
  '5b300000-0000-4000-8000-000000000001','5b300000-0000-4000-8000-000000000001'
from w5b3_tenant_a b join (values
  ('5b361000-0000-4000-8000-000000000001'::uuid,'Casa de máquinas','active'),
  ('5b361000-0000-4000-8000-000000000002'::uuid,'Área desativada','inactive')
) fixture(id,name,status) on true;
insert into public.cost_centers(id,tenant_id,code,name,status,created_by,updated_by)
select '5b362000-0000-4000-8000-000000000001',tenant_id,'CC-01','Manutenção','active',
  '5b300000-0000-4000-8000-000000000001','5b300000-0000-4000-8000-000000000001' from w5b3_tenant_a;
insert into public.location_types(id,tenant_id,code,name,created_by,updated_by) values
('5b360000-0000-4000-8000-000000000002','5b330000-0000-4000-8000-000000000002','AREA','Área',
 '5b300000-0000-4000-8000-000000000005','5b300000-0000-4000-8000-000000000005');
insert into public.locations(id,tenant_id,location_type_id,name,status,created_by,updated_by) values
('5b361000-0000-4000-8000-000000000003','5b330000-0000-4000-8000-000000000002',
 '5b360000-0000-4000-8000-000000000002','Casa B','active',
 '5b300000-0000-4000-8000-000000000005','5b300000-0000-4000-8000-000000000005');

create temporary table w5b3_results(kind text primary key,result jsonb not null);
grant select,insert,update on table w5b3_results to authenticated;
grant select on table w5b3_tenant_a to authenticated;
set local "request.jwt.claim.sub"='5b300000-0000-4000-8000-000000000001';
set local role authenticated;

insert into w5b3_results values('pump_type',public.create_asset_type('Bomba',null,
  '[{"key":"serial","label":"Número de série","type":"STRING","required":true,"nullable":false,"pattern":"ASSET_IDENTIFIER"},{"key":"power_kw","label":"Potência (kW)","type":"DECIMAL","required":false,"nullable":true,"minimum":0}]'::jsonb,
  'tipo inicial','5b350000-0000-4000-8000-000000000001','w5b3-type-create-0001'));

insert into w5b3_results values('asset1',public.create_asset('Bomba 01',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),null,
  '5b361000-0000-4000-8000-000000000001','5b362000-0000-4000-8000-000000000001',
  'OPERATIONAL','{"serial":"SN-1","power_kw":7.5}'::jsonb,array['BOMBA-01'],
  'cadastro inicial','5b350000-0000-4000-8000-000000000002','w5b3-asset1-create-0001'));
select is((select array_agg(k order by k) from jsonb_object_keys((select result from w5b3_results where kind='asset1')) k),
  array['asset_type_id','asset_type_revision','code','command_correlation_id','id','operational_condition','registration_status','version']::text[],
  'asset command result is strict');
select is((select result->>'code' from w5b3_results where kind='asset1'),'AT-00001',
  'first asset receives AT-00001');
select is((select result->>'asset_type_revision' from w5b3_results where kind='asset1'),'1',
  'asset is born bound to the current type revision');
select is(public.create_asset('Bomba 01',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),null,
  '5b361000-0000-4000-8000-000000000001','5b362000-0000-4000-8000-000000000001',
  'OPERATIONAL','{"serial":"SN-1","power_kw":7.5}'::jsonb,array['BOMBA-01'],
  'cadastro inicial','5b350000-0000-4000-8000-000000000099','w5b3-asset1-create-0001'),
  (select result from w5b3_results where kind='asset1'),
  'same idempotency key replays the stable result without allocating again');
select throws_ok($$select public.create_asset('Outra bomba',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),null,null,null,
  'OPERATIONAL','{"serial":"SN-X"}'::jsonb,array[]::text[],'conflito',
  '5b350000-0000-4000-8000-000000000003','w5b3-asset1-create-0001')$$,
  'P0001','IDEMPOTENCY_FINGERPRINT_CONFLICT','same key with another payload conflicts');

insert into w5b3_results values('asset2',public.create_asset('Motor da bomba 01',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),
  (select (result->>'id')::uuid from w5b3_results where kind='asset1'),null,null,
  'OPERATIONAL','{"serial":"SN-2"}'::jsonb,array[]::text[],
  'componente','5b350000-0000-4000-8000-000000000004','w5b3-asset2-create-0001'));
select is((select result->>'code' from w5b3_results where kind='asset2'),'AT-00002',
  'allocator advances monotonically after replay');

select throws_ok($$select public.create_asset('Sem série',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),null,null,null,
  'OPERATIONAL','{"power_kw":1}'::jsonb,array[]::text[],'spec inválida',
  '5b350000-0000-4000-8000-000000000005','w5b3-invalid-spec-0001')$$,
  '22023','ASSET_SPECIFICATIONS_INVALID','missing required specification is rejected server-side');
select throws_ok($$select public.create_asset('Chave desconhecida',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),null,null,null,
  'OPERATIONAL','{"serial":"SN-3","unknown":1}'::jsonb,array[]::text[],'spec inválida',
  '5b350000-0000-4000-8000-000000000006','w5b3-unknown-spec-0001')$$,
  '22023','ASSET_SPECIFICATIONS_INVALID','unknown specification key is rejected server-side');
insert into w5b3_results values('asset3',public.create_asset('Bomba 03',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),null,null,null,
  'UNDER_MAINTENANCE','{"serial":"SN-3"}'::jsonb,array[]::text[],
  'cadastro','5b350000-0000-4000-8000-000000000007','w5b3-asset3-create-0001'));
select is((select result->>'code' from w5b3_results where kind='asset3'),'AT-00003',
  'failed validation before allocation does not burn a code');

select throws_ok($$select public.create_asset('Alias duplicado',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),null,null,null,
  'OPERATIONAL','{"serial":"SN-4"}'::jsonb,array['Bomba-01'],'alias',
  '5b350000-0000-4000-8000-000000000008','w5b3-alias-dup-0001')$$,
  'P0001','ASSET_IDENTIFIER_CONFLICT','alias collision is normalized case-insensitively');
select throws_ok($$select public.create_asset('Alias reservado',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),null,null,null,
  'OPERATIONAL','{"serial":"SN-4"}'::jsonb,array['AT-00009'],'alias',
  '5b350000-0000-4000-8000-000000000009','w5b3-alias-reserved-0001')$$,
  '22023','ASSET_IDENTIFIER_RESERVED','alias cannot occupy the canonical AT namespace');
select throws_ok($$select public.create_asset('Local inativo',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),null,
  '5b361000-0000-4000-8000-000000000002',null,
  'OPERATIONAL','{"serial":"SN-4"}'::jsonb,array[]::text[],'referência',
  '5b350000-0000-4000-8000-000000000010','w5b3-location-off-0001')$$,
  'P0001','ASSET_REFERENCE_UNAVAILABLE','inactive location reference is rejected');
select throws_ok($$select public.create_asset('Local outro tenant',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),null,
  '5b361000-0000-4000-8000-000000000003',null,
  'OPERATIONAL','{"serial":"SN-4"}'::jsonb,array[]::text[],'referência',
  '5b350000-0000-4000-8000-000000000011','w5b3-location-cross-0001')$$,
  'P0001','ASSET_REFERENCE_UNAVAILABLE','cross-tenant location reference is rejected');

-- Inactive type cannot receive new assets.
insert into w5b3_results values('off_type',public.create_asset_type('Gerador',null,'[]'::jsonb,
  'tipo temporário','5b350000-0000-4000-8000-000000000012','w5b3-off-type-0001'));
select lives_ok($$select public.inactivate_asset_type(
  (select (result->>'id')::uuid from w5b3_results where kind='off_type'),1,'fora de uso',
  '5b350000-0000-4000-8000-000000000013','w5b3-off-type-off-0001')$$,'fixture type inactivated');
select throws_ok($$select public.create_asset('Gerador 01',null,
  (select (result->>'id')::uuid from w5b3_results where kind='off_type'),null,null,null,
  'OPERATIONAL','{}'::jsonb,array[]::text[],'tipo inativo',
  '5b350000-0000-4000-8000-000000000014','w5b3-off-type-asset-0001')$$,
  'P0001','ASSET_TYPE_UNAVAILABLE','inactive asset type is rejected at create');
reset role;

-- Inactive parent cannot receive a new child (lifecycle command is W5B.4;
-- the fixture flips registration directly as owner).
update public.assets set registration_status='INACTIVE',inactivated_at=statement_timestamp()
where id=(select (result->>'id')::uuid from w5b3_results where kind='asset3');
set local role authenticated;
select throws_ok($$select public.create_asset('Filho de inativo',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),
  (select (result->>'id')::uuid from w5b3_results where kind='asset3'),null,null,
  'OPERATIONAL','{"serial":"SN-5"}'::jsonb,array[]::text[],'pai inativo',
  '5b350000-0000-4000-8000-000000000015','w5b3-parent-off-0001')$$,
  'P0001','ASSET_PARENT_NOT_ACTIVE','inactive parent is rejected at create');
reset role;
update public.assets set registration_status='ACTIVE',inactivated_at=null
where id=(select (result->>'id')::uuid from w5b3_results where kind='asset3');
set local role authenticated;

-- Update: fields, condition and alias add under optimistic locking.
select lives_ok($$select public.update_asset(
  (select (result->>'id')::uuid from w5b3_results where kind='asset1'),1,
  'Bomba principal 01',null,'5b361000-0000-4000-8000-000000000001',
  '5b362000-0000-4000-8000-000000000001','PARTIAL',
  '{"serial":"SN-1","power_kw":7.5}'::jsonb,array['PUMP-01'],array[]::uuid[],
  'correção cadastral','5b350000-0000-4000-8000-000000000016','w5b3-asset1-update-0001')$$,
  'asset update works');
select throws_ok($$select public.update_asset(
  (select (result->>'id')::uuid from w5b3_results where kind='asset1'),1,
  'Stale',null,null,null,'OPERATIONAL','{"serial":"SN-1"}'::jsonb,
  array[]::text[],array[]::uuid[],'stale',
  '5b350000-0000-4000-8000-000000000017','w5b3-asset1-stale-0001')$$,
  'P0001','ASSET_STATE_OR_VERSION_CONFLICT','optimistic locking rejects stale versions');
select is((select code from public.get_asset(
  (select (result->>'id')::uuid from w5b3_results where kind='asset1'))),'AT-00001',
  'update never changes the canonical code');
select is((select jsonb_array_length(identifiers) from public.get_asset(
  (select (result->>'id')::uuid from w5b3_results where kind='asset1'))),3,
  'detail returns canonical plus aliases');

-- Retire an alias; the retired value stays reserved for every asset.
select lives_ok($$select public.update_asset(
  (select (result->>'id')::uuid from w5b3_results where kind='asset1'),2,
  'Bomba principal 01',null,'5b361000-0000-4000-8000-000000000001',
  '5b362000-0000-4000-8000-000000000001','PARTIAL',
  '{"serial":"SN-1","power_kw":7.5}'::jsonb,array[]::text[],
  array[(select (identifier->>'id')::uuid from public.get_asset(
    (select (result->>'id')::uuid from w5b3_results where kind='asset1')) detail,
    jsonb_array_elements(detail.identifiers) identifier
    where identifier->>'identifier'='PUMP-01')],
  'aposentar alias','5b350000-0000-4000-8000-000000000018','w5b3-alias-retire-0001')$$,
  'alias can be retired through update');
select throws_ok($$select public.update_asset(
  (select (result->>'id')::uuid from w5b3_results where kind='asset2'),1,
  'Motor da bomba 01',null,null,null,'OPERATIONAL','{"serial":"SN-2"}'::jsonb,
  array['pump-01'],array[]::uuid[],'reuso de aposentado',
  '5b350000-0000-4000-8000-000000000019','w5b3-alias-reuse-0001')$$,
  'P0001','ASSET_IDENTIFIER_CONFLICT','retired alias stays reserved');
select throws_ok($$select public.update_asset(
  (select (result->>'id')::uuid from w5b3_results where kind='asset1'),3,
  'Bomba principal 01',null,null,null,'PARTIAL',
  '{"serial":"SN-1","power_kw":7.5}'::jsonb,array[]::text[],
  array[(select (identifier->>'id')::uuid from public.get_asset(
    (select (result->>'id')::uuid from w5b3_results where kind='asset1')) detail,
    jsonb_array_elements(detail.identifiers) identifier
    where identifier->>'kind'='CANONICAL')],
  'aposentar canônico','5b350000-0000-4000-8000-000000000020','w5b3-canonical-retire-0001')$$,
  'P0001','ASSET_IDENTIFIER_STATE_CONFLICT','canonical identifier cannot be retired');

-- A new type revision never reinterprets existing assets.
select lives_ok($$select public.update_asset_type(
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),1,'Bomba',null,
  '[{"key":"serial","label":"Número de série","type":"STRING","required":true,"nullable":false,"pattern":"ASSET_IDENTIFIER"},{"key":"voltage","label":"Tensão","type":"ENUM","required":true,"nullable":false,"options":["220V","380V"]}]'::jsonb,
  'nova revisão','5b350000-0000-4000-8000-000000000021','w5b3-type-rev2-0001')$$,
  'type revision 2 created');
select lives_ok($$select public.update_asset(
  (select (result->>'id')::uuid from w5b3_results where kind='asset1'),3,
  'Bomba principal 01',null,'5b361000-0000-4000-8000-000000000001',
  '5b362000-0000-4000-8000-000000000001','OPERATIONAL',
  '{"serial":"SN-1","power_kw":7.5}'::jsonb,array[]::text[],array[]::uuid[],
  'spec da revisão vinculada','5b350000-0000-4000-8000-000000000022','w5b3-asset1-rev1-0001')$$,
  'existing asset still validates against its bound revision');
select is((select asset_type_revision from public.get_asset(
  (select (result->>'id')::uuid from w5b3_results where kind='asset1'))),1,
  'existing asset keeps revision 1 after type evolution');
select throws_ok($$select public.create_asset('Bomba 04',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),null,null,null,
  'OPERATIONAL','{"serial":"SN-4"}'::jsonb,array[]::text[],'sem tensão',
  '5b350000-0000-4000-8000-000000000023','w5b3-asset4-invalid-0001')$$,
  '22023','ASSET_SPECIFICATIONS_INVALID','new asset must satisfy the current revision');
insert into w5b3_results values('asset4',public.create_asset('Bomba 04',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),null,null,null,
  'OPERATIONAL','{"serial":"SN-4","voltage":"380V"}'::jsonb,array[]::text[],
  'cadastro','5b350000-0000-4000-8000-000000000024','w5b3-asset4-create-0001'));
select is((select result->>'code' from w5b3_results where kind='asset4'),'AT-00004',
  'allocator stayed monotonic across rejected creates');
select is((select result->>'asset_type_revision' from w5b3_results where kind='asset4'),'2',
  'new asset binds the current revision 2');

select is((select count(*) from public.list_assets(null,null,null,50,0)),4::bigint,
  'administrative list returns tenant assets');
select is((select count(*) from public.list_assets('bomba-01',null,null,50,0)),1::bigint,
  'list search matches an active alias');
select is((select count(*) from public.lookup_assets('AT-00002',20)),1::bigint,
  'lookup search matches the canonical code');
reset role;

-- Technician and Assistant: read + lookup, no mutation.
set local "request.jwt.claim.sub"='5b300000-0000-4000-8000-000000000002';
set local role authenticated;
select is((select count(*) from public.list_assets(null,null,null,50,0)),4::bigint,
  'Technician baseline can read assets');
select throws_ok($$select public.create_asset('Negado',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),null,null,null,
  'OPERATIONAL','{"serial":"SN-9","voltage":"220V"}'::jsonb,array[]::text[],'sem autoridade',
  '5b350000-0000-4000-8000-000000000025','w5b3-tech-create-0001')$$,
  '42501','AUTHORIZATION_DENIED','Technician read does not imply create');
select throws_ok($$select public.update_asset(
  (select (result->>'id')::uuid from w5b3_results where kind='asset1'),4,
  'Negado',null,null,null,'OPERATIONAL','{"serial":"SN-1"}'::jsonb,
  array[]::text[],array[]::uuid[],'sem autoridade',
  '5b350000-0000-4000-8000-000000000026','w5b3-tech-update-0001')$$,
  '42501','AUTHORIZATION_DENIED','Technician read does not imply update');
reset role;
set local "request.jwt.claim.sub"='5b300000-0000-4000-8000-000000000003';
set local role authenticated;
select is((select count(*) from public.lookup_assets(null,20)),4::bigint,
  'Assistant baseline can lookup active assets');
select throws_ok($$select public.create_asset('Negado',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),null,null,null,
  'OPERATIONAL','{"serial":"SN-9","voltage":"220V"}'::jsonb,array[]::text[],'sem autoridade',
  '5b350000-0000-4000-8000-000000000027','w5b3-assistant-create-0001')$$,
  '42501','AUTHORIZATION_DENIED','Assistant lookup does not imply create');
reset role;

-- Requester: lookup only, minimal projection, active assets only.
update public.assets set registration_status='INACTIVE',inactivated_at=statement_timestamp()
where id=(select (result->>'id')::uuid from w5b3_results where kind='asset3');
set local "request.jwt.claim.sub"='5b300000-0000-4000-8000-000000000004';
set local role authenticated;
select is((select count(*) from public.lookup_assets(null,20)),3::bigint,
  'Requester lookup returns only active assets');
select is((select array_agg(k order by k) from (
  select jsonb_object_keys(pg_catalog.to_jsonb(lookup)) k from public.lookup_assets(null,1) lookup) keys),
  array['code','id','name','operational_condition','registration_status']::text[],
  'Requester lookup projection is minimal');
select throws_ok($$select * from public.list_assets(null,null,null,50,0)$$,
  '42501','AUTHORIZATION_DENIED','lookup does not imply administrative read');
select throws_ok($$select * from public.get_asset(
  (select (result->>'id')::uuid from w5b3_results where kind='asset1'))$$,
  '42501','AUTHORIZATION_DENIED','lookup does not imply detail read');
select throws_ok($$select public.create_asset('Negado',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),null,null,null,
  'OPERATIONAL','{"serial":"SN-9","voltage":"220V"}'::jsonb,array[]::text[],'sem autoridade',
  '5b350000-0000-4000-8000-000000000028','w5b3-requester-create-0001')$$,
  '42501','AUTHORIZATION_DENIED','lookup does not imply mutation authority');
select throws_ok($$select private.execute_asset_command('create',null,null,'Negado',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type'),null,null,null,
  'OPERATIONAL','{"serial":"SN-9","voltage":"220V"}'::jsonb,array[]::text[],null,'x',
  '5b350000-0000-4000-8000-000000000029','w5b3-denied-private-0001')$$,
  '42501',null,'private W5B.3 command is not client callable');
reset role;

-- Cross-tenant anti-enumeration, independent allocator and alias namespace.
set local "request.jwt.claim.sub"='5b300000-0000-4000-8000-000000000005';
set local role authenticated;
select is((select count(*) from public.get_asset(
  (select (result->>'id')::uuid from w5b3_results where kind='asset1'))),0::bigint,
  'cross-tenant detail is anti-enumerating');
select is((select count(*) from public.list_assets(null,null,null,50,0)),0::bigint,
  'cross-tenant list is empty');
insert into w5b3_results values('pump_type_b',public.create_asset_type('Bomba',null,'[]'::jsonb,
  'tipo tenant B','5b350000-0000-4000-8000-000000000030','w5b3-type-b-0001'));
insert into w5b3_results values('asset_b',public.create_asset('Bomba B',null,
  (select (result->>'id')::uuid from w5b3_results where kind='pump_type_b'),null,null,null,
  'OPERATIONAL','{}'::jsonb,array['BOMBA-01'],
  'cadastro tenant B','5b350000-0000-4000-8000-000000000031','w5b3-asset-b-0001'));
select is((select result->>'code' from w5b3_results where kind='asset_b'),'AT-00001',
  'another tenant has an independent allocator and alias namespace');
reset role;

select is((select next_number from private.asset_code_allocators
  where tenant_id=(select tenant_id from w5b3_tenant_a)),5::bigint,
  'allocator next number is monotonic and replay-safe');
select is((select count(*) from public.audit_events
  where entity_type='asset' and event_type like 'shared.asset.%'
    and entity_id=(select (result->>'id')::uuid from w5b3_results where kind='asset1')),4::bigint,
  'each successful asset command emits exactly one Audit fact');
select is((select count(*) from public.history_entries
  where aggregate_type='asset'
    and aggregate_id=(select (result->>'id')::uuid from w5b3_results where kind='asset1')),4::bigint,
  'each successful asset command emits exactly one History fact');
select is((select count(*) from private.outbox_events
  where aggregate_type='asset'
    and aggregate_id=(select (result->>'id')::uuid from w5b3_results where kind='asset1')),4::bigint,
  'each successful asset command emits exactly one Outbox fact');
select is((select count(*) from private.command_idempotency
  where command_name in ('shared.create_asset','shared.update_asset')),8::bigint,
  'asset commands persist idempotency state per tenant command');

select * from finish();
rollback;
