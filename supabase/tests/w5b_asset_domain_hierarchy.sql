begin;

set local search_path = public, extensions, pg_catalog;
select no_plan();

select has_table('public', 'asset_types', 'W5B.1 creates asset types');
select has_table(
  'public', 'asset_type_revisions', 'W5B.1 creates asset type revisions'
);
select has_table('public', 'assets', 'W5B.1 creates assets');
select has_table(
  'public', 'asset_identifiers', 'W5B.1 creates the identifier registry'
);
select has_table(
  'private', 'asset_code_allocators', 'W5B.1 creates the private allocator'
);
select is(
  (
    select count(*)
    from public.permission_catalog
    where resource_code in ('asset_types', 'assets', 'asset_files')
  ),
  19::bigint,
  'W5B.1 creates no new permission'
);
select hasnt_function(
  'public', 'create_asset', array[]::text[],
  'W5B.1 does not anticipate Asset commands'
);
select is(
  (
    select count(*)
    from pg_catalog.pg_class class
    join pg_catalog.pg_namespace namespace
      on namespace.oid = class.relnamespace
    where (namespace.nspname, class.relname) in (
      ('public', 'asset_types'),
      ('public', 'asset_type_revisions'),
      ('public', 'assets'),
      ('public', 'asset_identifiers'),
      ('private', 'asset_code_allocators')
    )
      and class.relrowsecurity
      and class.relforcerowsecurity
  ),
  5::bigint,
  'all W5B.1 tables enforce RLS'
);
select is(
  (
    select count(*)
    from information_schema.table_privileges
    where (table_schema, table_name) in (
      ('public', 'asset_types'),
      ('public', 'asset_type_revisions'),
      ('public', 'assets'),
      ('public', 'asset_identifiers'),
      ('private', 'asset_code_allocators')
    )
      and grantee in ('PUBLIC', 'anon', 'service_role', 'cw_worker')
  ),
  0::bigint,
  'PUBLIC anon service_role and cw_worker have no W5B.1 table grants'
);
select is(
  (
    select count(*)
    from information_schema.table_privileges
    where table_schema = 'public'
      and table_name in (
        'asset_types', 'asset_type_revisions', 'assets', 'asset_identifiers'
      )
      and grantee = 'authenticated'
      and privilege_type <> 'SELECT'
  ),
  0::bigint,
  'authenticated receives no direct W5B.1 mutation grants'
);
select is(
  (
    select count(*)
    from information_schema.table_privileges
    where table_schema = 'private'
      and table_name = 'asset_code_allocators'
      and grantee = 'authenticated'
  ),
  0::bigint,
  'authenticated cannot read the private allocator'
);
select is(
  (
    select count(*)
    from pg_catalog.pg_policies
    where schemaname = 'public'
      and tablename in (
        'asset_types', 'asset_type_revisions', 'assets', 'asset_identifiers'
      )
      and cmd = 'SELECT'
  ),
  4::bigint,
  'W5B.1 exposes exactly one read policy per public table'
);
select is(
  (
    select count(*)
    from information_schema.routine_privileges
    where specific_schema = 'private'
      and routine_name in (
        'normalize_asset_identifier',
        'validate_asset_specification_definition',
        'validate_asset_specifications',
        'can_access_w5b_asset_domain'
      )
      and grantee in (
        'PUBLIC', 'anon', 'authenticated', 'service_role', 'cw_worker'
      )
  ),
  0::bigint,
  'private W5B.1 helpers are not client or worker RPCs'
);

insert into auth.users (
  id, aud, role, email, email_confirmed_at, created_at, updated_at
) values
  (
    '5b000000-0000-4000-8000-000000000001', 'authenticated',
    'authenticated', 'w5b-a@example.invalid',
    statement_timestamp(), statement_timestamp(), statement_timestamp()
  ),
  (
    '5b000000-0000-4000-8000-000000000002', 'authenticated',
    'authenticated', 'w5b-b@example.invalid',
    statement_timestamp(), statement_timestamp(), statement_timestamp()
  );

insert into public.tenants (id, tenant_ref, display_name, status, created_by)
values
  (
    '5b100000-0000-4000-8000-000000000001',
    '5b200000-0000-4000-8000-000000000001',
    'W5B Tenant A', 'active',
    '5b000000-0000-4000-8000-000000000001'
  ),
  (
    '5b100000-0000-4000-8000-000000000002',
    '5b200000-0000-4000-8000-000000000002',
    'W5B Tenant B', 'active',
    '5b000000-0000-4000-8000-000000000002'
  );

create function pg_temp.w5b_definition(
  target_asset_type_id uuid,
  target_revision integer,
  target_fields jsonb
)
returns jsonb
language sql
immutable
as $$
  select pg_catalog.jsonb_build_object(
    'definition_schema_version', 1,
    'asset_type_id', target_asset_type_id::text,
    'revision', target_revision,
    'fields', target_fields
  );
$$;

create temporary table w5b_fields as
select $json$[
  {
    "key": "serial",
    "label": "Serial",
    "type": "STRING",
    "required": true,
    "nullable": false,
    "min_length": 3,
    "max_length": 20,
    "pattern": "UPPER_ASSET_IDENTIFIER"
  },
  {
    "key": "phase",
    "label": "Phase",
    "type": "ENUM",
    "required": false,
    "nullable": true,
    "options": ["MONO", "TRI"]
  },
  {
    "key": "power",
    "label": "Power",
    "type": "DECIMAL",
    "required": false,
    "nullable": false,
    "minimum": 0,
    "maximum": 100
  },
  {
    "key": "count",
    "label": "Count",
    "type": "INTEGER",
    "required": false,
    "nullable": false,
    "minimum": 0
  },
  {
    "key": "installed",
    "label": "Installed",
    "type": "DATE",
    "required": false,
    "nullable": true
  },
  {
    "key": "enabled",
    "label": "Enabled",
    "type": "BOOLEAN",
    "required": false,
    "nullable": false
  },
  {
    "key": "note",
    "label": "Note",
    "type": "STRING",
    "required": false,
    "nullable": true,
    "pattern": "ASSET_IDENTIFIER"
  }
]$json$::jsonb as fields;

insert into public.asset_types (
  id, tenant_id, name, description, created_by, updated_by
) values
  (
    '5b300000-0000-4000-8000-000000000001',
    '5b100000-0000-4000-8000-000000000001',
    'Bomba', 'Bomba de recalque',
    '5b000000-0000-4000-8000-000000000001',
    '5b000000-0000-4000-8000-000000000001'
  ),
  (
    '5b300000-0000-4000-8000-000000000002',
    '5b100000-0000-4000-8000-000000000002',
    'Bomba', null,
    '5b000000-0000-4000-8000-000000000002',
    '5b000000-0000-4000-8000-000000000002'
  );

insert into public.asset_type_revisions (
  tenant_id, asset_type_id, revision, specification_definition, created_by
)
select
  '5b100000-0000-4000-8000-000000000001'::uuid,
  '5b300000-0000-4000-8000-000000000001'::uuid,
  1,
  pg_temp.w5b_definition(
    '5b300000-0000-4000-8000-000000000001', 1, fields
  ),
  '5b000000-0000-4000-8000-000000000001'::uuid
from w5b_fields
union all
select
  '5b100000-0000-4000-8000-000000000002'::uuid,
  '5b300000-0000-4000-8000-000000000002'::uuid,
  1,
  pg_temp.w5b_definition(
    '5b300000-0000-4000-8000-000000000002', 1, '[]'::jsonb
  ),
  '5b000000-0000-4000-8000-000000000002'::uuid;

select throws_ok(
  $$insert into public.asset_types (
      tenant_id, name, created_by, updated_by
    ) values (
      '5b100000-0000-4000-8000-000000000001', 'bomba',
      '5b000000-0000-4000-8000-000000000001',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23505', null,
  'asset type name is unique case-insensitively per tenant'
);

insert into public.asset_types (
  id, tenant_id, name, status, inactivated_at, created_by, updated_by
) values (
  '5b300000-0000-4000-8000-000000000003',
  '5b100000-0000-4000-8000-000000000001',
  'Motor', 'INACTIVE', statement_timestamp(),
  '5b000000-0000-4000-8000-000000000001',
  '5b000000-0000-4000-8000-000000000001'
);
insert into public.asset_type_revisions (
  tenant_id, asset_type_id, revision, specification_definition, created_by
) values (
  '5b100000-0000-4000-8000-000000000001',
  '5b300000-0000-4000-8000-000000000003',
  1,
  pg_temp.w5b_definition(
    '5b300000-0000-4000-8000-000000000003', 1, '[]'::jsonb
  ),
  '5b000000-0000-4000-8000-000000000001'
);
select throws_ok(
  $$insert into public.asset_types (
      tenant_id, name, created_by, updated_by
    ) values (
      '5b100000-0000-4000-8000-000000000001', 'MOTOR',
      '5b000000-0000-4000-8000-000000000001',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23505', null,
  'inactivating an asset type does not release its name'
);

select throws_ok(
  format(
    'insert into public.asset_type_revisions (
       tenant_id, asset_type_id, revision, specification_definition,
       created_by
     ) values (%L, %L, 90, %L::jsonb, %L)',
    '5b100000-0000-4000-8000-000000000001',
    '5b300000-0000-4000-8000-000000000001',
    pg_temp.w5b_definition(
      '5b300000-0000-4000-8000-000000000001', 90,
      '[{"key":"serial","label":"Serial","type":"STRING",
         "required":true,"nullable":false,"pattern":"ANYTHING"}]'::jsonb
    )::text,
    '5b000000-0000-4000-8000-000000000001'
  ),
  '23514', null,
  'specification pattern outside the allowlist is rejected'
);
select throws_ok(
  format(
    'insert into public.asset_type_revisions (
       tenant_id, asset_type_id, revision, specification_definition,
       created_by
     ) values (%L, %L, 91, %L::jsonb, %L)',
    '5b100000-0000-4000-8000-000000000001',
    '5b300000-0000-4000-8000-000000000001',
    pg_temp.w5b_definition(
      '5b300000-0000-4000-8000-000000000001', 91,
      '[{"key":"count","label":"Count","type":"INTEGER",
         "required":true,"nullable":false,"pattern":"DIGITS_ONLY"}]'::jsonb
    )::text,
    '5b000000-0000-4000-8000-000000000001'
  ),
  '23514', null,
  'specification pattern on a non-STRING field is rejected'
);
select throws_ok(
  format(
    'insert into public.asset_type_revisions (
       tenant_id, asset_type_id, revision, specification_definition,
       created_by
     ) values (%L, %L, 92, %L::jsonb, %L)',
    '5b100000-0000-4000-8000-000000000001',
    '5b300000-0000-4000-8000-000000000001',
    (
      pg_temp.w5b_definition(
        '5b300000-0000-4000-8000-000000000001', 92, '[]'::jsonb
      ) || '{"unknown":true}'::jsonb
    )::text,
    '5b000000-0000-4000-8000-000000000001'
  ),
  '23514', null,
  'specification definition is a closed object'
);
select throws_ok(
  format(
    'insert into public.asset_type_revisions (
       tenant_id, asset_type_id, revision, specification_definition,
       created_by
     ) values (%L, %L, 93, %L::jsonb, %L)',
    '5b100000-0000-4000-8000-000000000001',
    '5b300000-0000-4000-8000-000000000001',
    pg_temp.w5b_definition(
      '5b300000-0000-4000-8000-000000000001', 93,
      (
        select pg_catalog.jsonb_agg(
          pg_catalog.jsonb_build_object(
            'key', 'field_' || ordinal,
            'label', 'Field ' || ordinal,
            'type', 'STRING',
            'required', false,
            'nullable', true
          )
        )
        from pg_catalog.generate_series(1, 201) as ordinal
      )
    )::text,
    '5b000000-0000-4000-8000-000000000001'
  ),
  '23514', null,
  'specification definition rejects more than 200 fields'
);
select throws_ok(
  format(
    'insert into public.asset_type_revisions (
       tenant_id, asset_type_id, revision, specification_definition,
       created_by
     ) values (%L, %L, 94, %L::jsonb, %L)',
    '5b100000-0000-4000-8000-000000000001',
    '5b300000-0000-4000-8000-000000000001',
    pg_temp.w5b_definition(
      '5b300000-0000-4000-8000-000000000001', 94,
      '[
         {"key":"phase","label":"Phase","type":"ENUM",
          "required":false,"nullable":true,"options":["MONO","MONO"]},
         {"key":"phase","label":"Phase again","type":"STRING",
          "required":false,"nullable":true}
       ]'::jsonb
    )::text,
    '5b000000-0000-4000-8000-000000000001'
  ),
  '23514', null,
  'duplicate specification keys and ENUM options are rejected'
);

insert into public.asset_type_revisions (
  tenant_id, asset_type_id, revision, specification_definition, created_by
)
select
  '5b100000-0000-4000-8000-000000000001',
  '5b300000-0000-4000-8000-000000000001',
  2,
  pg_temp.w5b_definition(
    '5b300000-0000-4000-8000-000000000001', 2, fields
  ),
  '5b000000-0000-4000-8000-000000000001'
from w5b_fields;
update public.asset_types
set current_revision = 2,
    updated_by = '5b000000-0000-4000-8000-000000000001'
where id = '5b300000-0000-4000-8000-000000000001';
select throws_ok(
  $$update public.asset_types set current_revision = 1
    where id = '5b300000-0000-4000-8000-000000000001'$$,
  '23514', 'ASSET_TYPE_CURRENT_REVISION_REGRESSION',
  'asset type current revision cannot regress'
);
select throws_ok(
  $$update public.asset_type_revisions set revision = 99
    where asset_type_id = '5b300000-0000-4000-8000-000000000001'
      and revision = 1$$,
  '42501', 'ASSET_TYPE_REVISION_IMMUTABLE',
  'asset type revisions cannot be updated'
);
select throws_ok(
  $$delete from public.asset_type_revisions
    where asset_type_id = '5b300000-0000-4000-8000-000000000001'
      and revision = 1$$,
  '42501', 'ASSET_TYPE_REVISION_IMMUTABLE',
  'asset type revisions cannot be deleted'
);

insert into public.asset_types (
  id, tenant_id, name, current_revision, created_by, updated_by
) values (
  '5b300000-0000-4000-8000-000000000004',
  '5b100000-0000-4000-8000-000000000001',
  'Sem revisão', 7,
  '5b000000-0000-4000-8000-000000000001',
  '5b000000-0000-4000-8000-000000000001'
);
select throws_ok(
  'set constraints asset_types_current_revision_fk immediate',
  '23503', null,
  'asset type current revision must reference an existing revision'
);
set constraints asset_types_current_revision_fk deferred;
insert into public.asset_type_revisions (
  tenant_id, asset_type_id, revision, specification_definition, created_by
) values (
  '5b100000-0000-4000-8000-000000000001',
  '5b300000-0000-4000-8000-000000000004',
  7,
  pg_temp.w5b_definition(
    '5b300000-0000-4000-8000-000000000004', 7, '[]'::jsonb
  ),
  '5b000000-0000-4000-8000-000000000001'
);

insert into public.assets (
  id, tenant_id, code, name, asset_type_id, asset_type_revision,
  operational_condition, specifications, created_by, updated_by
) values (
  '5b500000-0000-4000-8000-000000000001',
  '5b100000-0000-4000-8000-000000000001',
  'AT-00001', 'Bomba principal',
  '5b300000-0000-4000-8000-000000000001', 1,
  'OPERATIONAL',
  '{"serial":"ABC-123","phase":"TRI","power":10.5,"count":2,
    "installed":"2026-01-31","enabled":true}'::jsonb,
  '5b000000-0000-4000-8000-000000000001',
  '5b000000-0000-4000-8000-000000000001'
);
insert into public.asset_identifiers (
  tenant_id, asset_id, kind, identifier, created_by
) values (
  '5b100000-0000-4000-8000-000000000001',
  '5b500000-0000-4000-8000-000000000001',
  'CANONICAL', 'AT-00001',
  '5b000000-0000-4000-8000-000000000001'
);

insert into public.assets (
  id, tenant_id, code, name, asset_type_id, asset_type_revision,
  parent_asset_id, operational_condition, specifications,
  created_by, updated_by
) values (
  '5b500000-0000-4000-8000-000000000002',
  '5b100000-0000-4000-8000-000000000001',
  'AT-00002', 'Motor da bomba',
  '5b300000-0000-4000-8000-000000000001', 1,
  '5b500000-0000-4000-8000-000000000001',
  'PARTIAL', '{"serial":"MOT-1","phase":null}'::jsonb,
  '5b000000-0000-4000-8000-000000000001',
  '5b000000-0000-4000-8000-000000000001'
);
insert into public.asset_identifiers (
  tenant_id, asset_id, kind, identifier, created_by
) values (
  '5b100000-0000-4000-8000-000000000001',
  '5b500000-0000-4000-8000-000000000002',
  'CANONICAL', 'AT-00002',
  '5b000000-0000-4000-8000-000000000001'
);

insert into public.assets (
  id, tenant_id, code, name, asset_type_id, asset_type_revision,
  operational_condition, created_by, updated_by
) values (
  '5b500000-0000-4000-8000-000000000101',
  '5b100000-0000-4000-8000-000000000002',
  'AT-00001', 'Bomba tenant B',
  '5b300000-0000-4000-8000-000000000002', 1,
  'OPERATIONAL',
  '5b000000-0000-4000-8000-000000000002',
  '5b000000-0000-4000-8000-000000000002'
);
insert into public.asset_identifiers (
  tenant_id, asset_id, kind, identifier, created_by
) values (
  '5b100000-0000-4000-8000-000000000002',
  '5b500000-0000-4000-8000-000000000101',
  'CANONICAL', 'AT-00001',
  '5b000000-0000-4000-8000-000000000002'
);
select ok(
  exists (
    select 1 from public.assets
    where tenant_id = '5b100000-0000-4000-8000-000000000002'
      and code = 'AT-00001'
  ),
  'another tenant may reuse the same asset code'
);

select throws_ok(
  $$insert into public.assets (
      tenant_id, code, name, asset_type_id, asset_type_revision,
      operational_condition, specifications, created_by, updated_by
    ) values (
      '5b100000-0000-4000-8000-000000000001', 'AT-00001', 'Duplicado',
      '5b300000-0000-4000-8000-000000000001', 1, 'OPERATIONAL',
      '{"serial":"DUP-1"}'::jsonb,
      '5b000000-0000-4000-8000-000000000001',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23505', null,
  'asset code is unique per tenant'
);
select throws_ok(
  $$insert into public.assets (
      tenant_id, code, name, asset_type_id, asset_type_revision,
      operational_condition, specifications, created_by, updated_by
    ) values (
      '5b100000-0000-4000-8000-000000000001', 'AT-1', 'Código inválido',
      '5b300000-0000-4000-8000-000000000001', 1, 'OPERATIONAL',
      '{"serial":"BAD-1"}'::jsonb,
      '5b000000-0000-4000-8000-000000000001',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23514', null,
  'asset code requires the AT-00001 format'
);
select throws_ok(
  $$update public.assets set code = 'AT-99999'
    where id = '5b500000-0000-4000-8000-000000000001'$$,
  '42501', 'ASSET_PROTECTED_FIELD',
  'asset code is immutable'
);

select throws_ok(
  $$insert into public.assets (
      tenant_id, code, name, asset_type_id, asset_type_revision,
      operational_condition, specifications, created_by, updated_by
    ) values (
      '5b100000-0000-4000-8000-000000000001', 'AT-00010', 'Spec inválida',
      '5b300000-0000-4000-8000-000000000001', 1, 'OPERATIONAL',
      '{"serial":"abc-123"}'::jsonb,
      '5b000000-0000-4000-8000-000000000001',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23514', 'ASSET_SPECIFICATIONS_INVALID',
  'specification pattern semantics are enforced server-side'
);
select throws_ok(
  $$insert into public.assets (
      tenant_id, code, name, asset_type_id, asset_type_revision,
      operational_condition, specifications, created_by, updated_by
    ) values (
      '5b100000-0000-4000-8000-000000000001', 'AT-00011', 'Spec inválida',
      '5b300000-0000-4000-8000-000000000001', 1, 'OPERATIONAL',
      '{"serial":"ABC-1","unknown":true}'::jsonb,
      '5b000000-0000-4000-8000-000000000001',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23514', 'ASSET_SPECIFICATIONS_INVALID',
  'unknown specification keys are rejected'
);
select throws_ok(
  $$insert into public.assets (
      tenant_id, code, name, asset_type_id, asset_type_revision,
      operational_condition, specifications, created_by, updated_by
    ) values (
      '5b100000-0000-4000-8000-000000000001', 'AT-00012', 'Spec inválida',
      '5b300000-0000-4000-8000-000000000001', 1, 'OPERATIONAL',
      '{"phase":"TRI"}'::jsonb,
      '5b000000-0000-4000-8000-000000000001',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23514', 'ASSET_SPECIFICATIONS_INVALID',
  'required specification absence is rejected'
);
select throws_ok(
  $$insert into public.assets (
      tenant_id, code, name, asset_type_id, asset_type_revision,
      operational_condition, specifications, created_by, updated_by
    ) values (
      '5b100000-0000-4000-8000-000000000001', 'AT-00013', 'Spec inválida',
      '5b300000-0000-4000-8000-000000000001', 1, 'OPERATIONAL',
      '{"serial":null}'::jsonb,
      '5b000000-0000-4000-8000-000000000001',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23514', 'ASSET_SPECIFICATIONS_INVALID',
  'required specification null is rejected'
);
select throws_ok(
  $$insert into public.assets (
      tenant_id, code, name, asset_type_id, asset_type_revision,
      operational_condition, specifications, created_by, updated_by
    ) values (
      '5b100000-0000-4000-8000-000000000001', 'AT-00014', 'Spec inválida',
      '5b300000-0000-4000-8000-000000000001', 1, 'OPERATIONAL',
      '{"serial":"ABC-1","phase":"QUAD","count":1.5,
        "installed":"2026-02-30"}'::jsonb,
      '5b000000-0000-4000-8000-000000000001',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23514', 'ASSET_SPECIFICATIONS_INVALID',
  'ENUM INTEGER and DATE specification values are validated'
);

insert into public.location_types (
  id, tenant_id, code, name, created_by, updated_by
) values (
  '5b600000-0000-4000-8000-000000000002',
  '5b100000-0000-4000-8000-000000000002',
  'AREA', 'Área',
  '5b000000-0000-4000-8000-000000000002',
  '5b000000-0000-4000-8000-000000000002'
);
insert into public.locations (
  id, tenant_id, location_type_id, name, created_by, updated_by
) values (
  '5b610000-0000-4000-8000-000000000002',
  '5b100000-0000-4000-8000-000000000002',
  '5b600000-0000-4000-8000-000000000002',
  'Casa de máquinas B',
  '5b000000-0000-4000-8000-000000000002',
  '5b000000-0000-4000-8000-000000000002'
);
insert into public.cost_centers (
  id, tenant_id, code, name, created_by, updated_by
) values (
  '5b620000-0000-4000-8000-000000000002',
  '5b100000-0000-4000-8000-000000000002',
  'CC-B', 'Centro B',
  '5b000000-0000-4000-8000-000000000002',
  '5b000000-0000-4000-8000-000000000002'
);

select throws_ok(
  $$insert into public.assets (
      tenant_id, code, name, asset_type_id, asset_type_revision,
      operational_condition, created_by, updated_by
    ) values (
      '5b100000-0000-4000-8000-000000000001', 'AT-00015', 'Cross type',
      '5b300000-0000-4000-8000-000000000002', 1, 'OPERATIONAL',
      '5b000000-0000-4000-8000-000000000001',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23503', null,
  'asset type revision reference is tenant-aware'
);
select throws_ok(
  $$insert into public.assets (
      tenant_id, code, name, asset_type_id, asset_type_revision,
      parent_asset_id, operational_condition, specifications,
      created_by, updated_by
    ) values (
      '5b100000-0000-4000-8000-000000000001', 'AT-00016', 'Cross parent',
      '5b300000-0000-4000-8000-000000000001', 1,
      '5b500000-0000-4000-8000-000000000101', 'OPERATIONAL',
      '{"serial":"CROSS-1"}'::jsonb,
      '5b000000-0000-4000-8000-000000000001',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23503', null,
  'asset parent reference is tenant-aware'
);
select throws_ok(
  $$insert into public.assets (
      tenant_id, code, name, asset_type_id, asset_type_revision,
      location_id, operational_condition, specifications,
      created_by, updated_by
    ) values (
      '5b100000-0000-4000-8000-000000000001', 'AT-00017', 'Cross location',
      '5b300000-0000-4000-8000-000000000001', 1,
      '5b610000-0000-4000-8000-000000000002', 'OPERATIONAL',
      '{"serial":"CROSS-2"}'::jsonb,
      '5b000000-0000-4000-8000-000000000001',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23503', null,
  'asset location reference is tenant-aware'
);
select throws_ok(
  $$insert into public.assets (
      tenant_id, code, name, asset_type_id, asset_type_revision,
      cost_center_id, operational_condition, specifications,
      created_by, updated_by
    ) values (
      '5b100000-0000-4000-8000-000000000001', 'AT-00018', 'Cross center',
      '5b300000-0000-4000-8000-000000000001', 1,
      '5b620000-0000-4000-8000-000000000002', 'OPERATIONAL',
      '{"serial":"CROSS-3"}'::jsonb,
      '5b000000-0000-4000-8000-000000000001',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23503', null,
  'asset cost center reference is tenant-aware'
);

select throws_ok(
  $$update public.assets
    set parent_asset_id = '5b500000-0000-4000-8000-000000000001'
    where id = '5b500000-0000-4000-8000-000000000001'$$,
  '23514', null,
  'asset cannot be its own parent'
);
select throws_ok(
  $$update public.assets
    set parent_asset_id = '5b500000-0000-4000-8000-000000000002'
    where id = '5b500000-0000-4000-8000-000000000001'$$,
  '23514', 'ASSET_HIERARCHY_CYCLE',
  'asset hierarchy cycle is rejected'
);

do $$
declare
  ordinal integer;
  asset_id uuid;
  parent_id uuid := null;
begin
  for ordinal in 1..32 loop
    asset_id := (
      '5b400000-0000-4000-8000-'
      || pg_catalog.lpad(ordinal::text, 12, '0')
    )::uuid;
    insert into public.assets (
      id, tenant_id, code, name, asset_type_id, asset_type_revision,
      parent_asset_id, operational_condition, specifications,
      created_by, updated_by
    ) values (
      asset_id,
      '5b100000-0000-4000-8000-000000000001',
      'AT-' || pg_catalog.lpad((100 + ordinal)::text, 5, '0'),
      'Chain ' || ordinal,
      '5b300000-0000-4000-8000-000000000001', 1,
      parent_id, 'OPERATIONAL',
      pg_catalog.jsonb_build_object('serial', 'CHAIN-' || ordinal),
      '5b000000-0000-4000-8000-000000000001',
      '5b000000-0000-4000-8000-000000000001'
    );
    insert into public.asset_identifiers (
      tenant_id, asset_id, kind, identifier, created_by
    ) values (
      '5b100000-0000-4000-8000-000000000001',
      asset_id, 'CANONICAL',
      'AT-' || pg_catalog.lpad((100 + ordinal)::text, 5, '0'),
      '5b000000-0000-4000-8000-000000000001'
    );
    parent_id := asset_id;
  end loop;
end;
$$;
select ok(
  exists (
    select 1 from public.assets
    where id = '5b400000-0000-4000-8000-000000000032'
  ),
  'hierarchy depth 32 is accepted'
);
select throws_ok(
  $$insert into public.assets (
      tenant_id, code, name, asset_type_id, asset_type_revision,
      parent_asset_id, operational_condition, specifications,
      created_by, updated_by
    ) values (
      '5b100000-0000-4000-8000-000000000001', 'AT-00133', 'Chain 33',
      '5b300000-0000-4000-8000-000000000001', 1,
      '5b400000-0000-4000-8000-000000000032', 'OPERATIONAL',
      '{"serial":"CHAIN-33"}'::jsonb,
      '5b000000-0000-4000-8000-000000000001',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23514', 'ASSET_HIERARCHY_DEPTH_EXCEEDED',
  'hierarchy depth 33 is rejected'
);

insert into public.assets (
  id, tenant_id, code, name, asset_type_id, asset_type_revision,
  operational_condition, specifications, created_by, updated_by
) values (
  '5b500000-0000-4000-8000-000000000004',
  '5b100000-0000-4000-8000-000000000001',
  'AT-00004', 'Subtree root',
  '5b300000-0000-4000-8000-000000000001', 1,
  'OPERATIONAL', '{"serial":"SUB-1"}'::jsonb,
  '5b000000-0000-4000-8000-000000000001',
  '5b000000-0000-4000-8000-000000000001'
);
insert into public.asset_identifiers (
  tenant_id, asset_id, kind, identifier, created_by
) values (
  '5b100000-0000-4000-8000-000000000001',
  '5b500000-0000-4000-8000-000000000004',
  'CANONICAL', 'AT-00004',
  '5b000000-0000-4000-8000-000000000001'
);
insert into public.assets (
  id, tenant_id, code, name, asset_type_id, asset_type_revision,
  parent_asset_id, operational_condition, specifications,
  created_by, updated_by
) values (
  '5b500000-0000-4000-8000-000000000005',
  '5b100000-0000-4000-8000-000000000001',
  'AT-00005', 'Subtree child',
  '5b300000-0000-4000-8000-000000000001', 1,
  '5b500000-0000-4000-8000-000000000004',
  'OPERATIONAL', '{"serial":"SUB-2"}'::jsonb,
  '5b000000-0000-4000-8000-000000000001',
  '5b000000-0000-4000-8000-000000000001'
);
insert into public.asset_identifiers (
  tenant_id, asset_id, kind, identifier, created_by
) values (
  '5b100000-0000-4000-8000-000000000001',
  '5b500000-0000-4000-8000-000000000005',
  'CANONICAL', 'AT-00005',
  '5b000000-0000-4000-8000-000000000001'
);
select throws_ok(
  $$update public.assets
    set parent_asset_id = '5b400000-0000-4000-8000-000000000031'
    where id = '5b500000-0000-4000-8000-000000000004'$$,
  '23514', 'ASSET_HIERARCHY_DEPTH_EXCEEDED',
  'move validates the whole subtree depth'
);
update public.assets
set parent_asset_id = '5b400000-0000-4000-8000-000000000030'
where id = '5b500000-0000-4000-8000-000000000004';
update public.assets
set parent_asset_id = null
where id = '5b500000-0000-4000-8000-000000000004';
select is(
  (
    select parent_asset_id from public.assets
    where id = '5b500000-0000-4000-8000-000000000004'
  ),
  null::uuid,
  'subtree can move back to root after a depth-valid move'
);

insert into public.assets (
  id, tenant_id, code, name, asset_type_id, asset_type_revision,
  operational_condition, specifications, created_by, updated_by
) values (
  '5b500000-0000-4000-8000-000000000006',
  '5b100000-0000-4000-8000-000000000001',
  'AT-00006', 'Lifecycle parent',
  '5b300000-0000-4000-8000-000000000001', 1,
  'OPERATIONAL', '{"serial":"LIFE-1"}'::jsonb,
  '5b000000-0000-4000-8000-000000000001',
  '5b000000-0000-4000-8000-000000000001'
);
insert into public.asset_identifiers (
  tenant_id, asset_id, kind, identifier, created_by
) values (
  '5b100000-0000-4000-8000-000000000001',
  '5b500000-0000-4000-8000-000000000006',
  'CANONICAL', 'AT-00006',
  '5b000000-0000-4000-8000-000000000001'
);
insert into public.assets (
  id, tenant_id, code, name, asset_type_id, asset_type_revision,
  parent_asset_id, operational_condition, specifications,
  created_by, updated_by
) values (
  '5b500000-0000-4000-8000-000000000007',
  '5b100000-0000-4000-8000-000000000001',
  'AT-00007', 'Lifecycle child',
  '5b300000-0000-4000-8000-000000000001', 1,
  '5b500000-0000-4000-8000-000000000006',
  'OPERATIONAL', '{"serial":"LIFE-2"}'::jsonb,
  '5b000000-0000-4000-8000-000000000001',
  '5b000000-0000-4000-8000-000000000001'
);
insert into public.asset_identifiers (
  tenant_id, asset_id, kind, identifier, created_by
) values (
  '5b100000-0000-4000-8000-000000000001',
  '5b500000-0000-4000-8000-000000000007',
  'CANONICAL', 'AT-00007',
  '5b000000-0000-4000-8000-000000000001'
);

select throws_ok(
  $$update public.assets
    set registration_status = 'INACTIVE',
        inactivated_at = statement_timestamp()
    where id = '5b500000-0000-4000-8000-000000000006'$$,
  '23514', 'ASSET_ACTIVE_CHILD_DEPENDENCY',
  'parent with a direct ACTIVE child cannot be inactivated'
);
update public.assets
set registration_status = 'INACTIVE',
    inactivated_at = statement_timestamp()
where id = '5b500000-0000-4000-8000-000000000007';
update public.assets
set registration_status = 'INACTIVE',
    inactivated_at = statement_timestamp()
where id = '5b500000-0000-4000-8000-000000000006';
select throws_ok(
  $$update public.assets
    set registration_status = 'ACTIVE', inactivated_at = null
    where id = '5b500000-0000-4000-8000-000000000007'$$,
  '23514', 'ASSET_PARENT_NOT_ACTIVE',
  'child cannot reactivate under an inactive parent'
);
select throws_ok(
  $$insert into public.assets (
      tenant_id, code, name, asset_type_id, asset_type_revision,
      parent_asset_id, operational_condition, specifications,
      created_by, updated_by
    ) values (
      '5b100000-0000-4000-8000-000000000001', 'AT-00019', 'New child',
      '5b300000-0000-4000-8000-000000000001', 1,
      '5b500000-0000-4000-8000-000000000006', 'OPERATIONAL',
      '{"serial":"LIFE-3"}'::jsonb,
      '5b000000-0000-4000-8000-000000000001',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23514', 'ASSET_PARENT_NOT_ACTIVE',
  'inactive parent does not receive a new child'
);
update public.assets
set parent_asset_id = null
where id = '5b500000-0000-4000-8000-000000000007';
update public.assets
set registration_status = 'ACTIVE', inactivated_at = null
where id = '5b500000-0000-4000-8000-000000000007';
select is(
  (
    select registration_status from public.assets
    where id = '5b500000-0000-4000-8000-000000000007'
  ),
  'ACTIVE',
  'child can reactivate after moving to root'
);

insert into public.assets (
  id, tenant_id, code, name, asset_type_id, asset_type_revision,
  operational_condition, specifications, created_by, updated_by
) values (
  '5b500000-0000-4000-8000-000000000008',
  '5b100000-0000-4000-8000-000000000001',
  'AT-00008', 'Decommissioned asset',
  '5b300000-0000-4000-8000-000000000001', 1,
  'OUT_OF_OPERATION', '{"serial":"OLD-1"}'::jsonb,
  '5b000000-0000-4000-8000-000000000001',
  '5b000000-0000-4000-8000-000000000001'
);
insert into public.asset_identifiers (
  tenant_id, asset_id, kind, identifier, created_by
) values (
  '5b100000-0000-4000-8000-000000000001',
  '5b500000-0000-4000-8000-000000000008',
  'CANONICAL', 'AT-00008',
  '5b000000-0000-4000-8000-000000000001'
);
select throws_ok(
  $$update public.assets
    set registration_status = 'DECOMMISSIONED',
        decommissioned_at = statement_timestamp(),
        operational_condition = 'OPERATIONAL'
    where id = '5b500000-0000-4000-8000-000000000008'$$,
  '23514', 'ASSET_OPERATIONAL_CONDITION_FROZEN',
  'operational condition cannot change while decommissioning'
);
update public.assets
set registration_status = 'DECOMMISSIONED',
    decommissioned_at = statement_timestamp()
where id = '5b500000-0000-4000-8000-000000000008';
select throws_ok(
  $$update public.assets set name = 'Changed after decommission'
    where id = '5b500000-0000-4000-8000-000000000008'$$,
  '23514', 'ASSET_DECOMMISSIONED_TERMINAL',
  'decommissioned asset is terminal'
);
select throws_ok(
  $$delete from public.assets
    where id = '5b500000-0000-4000-8000-000000000001'$$,
  '42501', 'ASSET_DELETE_FORBIDDEN',
  'assets cannot be physically deleted'
);

insert into public.asset_identifiers (
  id, tenant_id, asset_id, kind, identifier, created_by
) values (
  '5b700000-0000-4000-8000-000000000001',
  '5b100000-0000-4000-8000-000000000001',
  '5b500000-0000-4000-8000-000000000001',
  'ALIAS', 'Pump  Main',
  '5b000000-0000-4000-8000-000000000001'
);
select is(
  (
    select normalized_identifier from public.asset_identifiers
    where id = '5b700000-0000-4000-8000-000000000001'
  ),
  'pump main',
  'identifier normalization trims collapses whitespace and lowercases'
);
select throws_ok(
  $$insert into public.asset_identifiers (
      tenant_id, asset_id, kind, identifier, created_by
    ) values (
      '5b100000-0000-4000-8000-000000000001',
      '5b500000-0000-4000-8000-000000000002',
      'LEGACY_ALIAS', 'pump   main',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23505', null,
  'alias and legacy alias share one normalized namespace'
);
select throws_ok(
  $$insert into public.asset_identifiers (
      tenant_id, asset_id, kind, identifier, created_by
    ) values (
      '5b100000-0000-4000-8000-000000000001',
      '5b500000-0000-4000-8000-000000000002',
      'ALIAS', 'at-00001',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23505', null,
  'alias cannot collide with a canonical code'
);
update public.asset_identifiers
set retired_at = statement_timestamp(),
    retired_by = '5b000000-0000-4000-8000-000000000001'
where id = '5b700000-0000-4000-8000-000000000001';
select throws_ok(
  $$insert into public.asset_identifiers (
      tenant_id, asset_id, kind, identifier, created_by
    ) values (
      '5b100000-0000-4000-8000-000000000001',
      '5b500000-0000-4000-8000-000000000002',
      'ALIAS', 'PUMP MAIN',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23505', null,
  'retired identifier remains reserved'
);
select throws_ok(
  $$update public.asset_identifiers
    set retired_at = statement_timestamp(),
        retired_by = '5b000000-0000-4000-8000-000000000001'
    where tenant_id = '5b100000-0000-4000-8000-000000000001'
      and asset_id = '5b500000-0000-4000-8000-000000000001'
      and kind = 'CANONICAL'$$,
  '42501', 'ASSET_CANONICAL_IDENTIFIER_IMMUTABLE',
  'canonical identifier cannot be retired'
);
select throws_ok(
  $$insert into public.asset_identifiers (
      tenant_id, asset_id, kind, identifier, created_by
    ) values (
      '5b100000-0000-4000-8000-000000000001',
      '5b500000-0000-4000-8000-000000000001',
      'CANONICAL', 'AT-00001',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23505', null,
  'asset has at most one canonical identifier'
);
select throws_ok(
  $$delete from public.asset_identifiers
    where id = '5b700000-0000-4000-8000-000000000001'$$,
  '42501', 'ASSET_IDENTIFIER_DELETE_FORBIDDEN',
  'identifiers cannot be physically deleted'
);

insert into public.assets (
  id, tenant_id, code, name, asset_type_id, asset_type_revision,
  operational_condition, specifications, created_by, updated_by
) values (
  '5b500000-0000-4000-8000-000000000009',
  '5b100000-0000-4000-8000-000000000001',
  'AT-00009', 'Canonical pending',
  '5b300000-0000-4000-8000-000000000001', 1,
  'OPERATIONAL', '{"serial":"PEND-1"}'::jsonb,
  '5b000000-0000-4000-8000-000000000001',
  '5b000000-0000-4000-8000-000000000001'
);
select throws_ok(
  'set constraints assets_canonical_identifier_required immediate',
  '23514', 'ASSET_CANONICAL_IDENTIFIER_REQUIRED',
  'asset requires a canonical identifier by commit'
);
set constraints assets_canonical_identifier_required deferred;
select throws_ok(
  $$insert into public.asset_identifiers (
      tenant_id, asset_id, kind, identifier, created_by
    ) values (
      '5b100000-0000-4000-8000-000000000001',
      '5b500000-0000-4000-8000-000000000009',
      'CANONICAL', 'AT-99999',
      '5b000000-0000-4000-8000-000000000001'
    )$$,
  '23514', 'ASSET_CANONICAL_IDENTIFIER_MISMATCH',
  'canonical identifier must equal the asset code'
);
insert into public.asset_identifiers (
  tenant_id, asset_id, kind, identifier, created_by
) values (
  '5b100000-0000-4000-8000-000000000001',
  '5b500000-0000-4000-8000-000000000009',
  'CANONICAL', 'AT-00009',
  '5b000000-0000-4000-8000-000000000001'
);

insert into private.asset_code_allocators (tenant_id, next_number)
values ('5b100000-0000-4000-8000-000000000001', 10);
select throws_ok(
  $$update private.asset_code_allocators set next_number = 9
    where tenant_id = '5b100000-0000-4000-8000-000000000001'$$,
  '23514', 'ASSET_CODE_ALLOCATOR_REGRESSION',
  'allocator next number cannot regress'
);
update private.asset_code_allocators
set next_number = 11
where tenant_id = '5b100000-0000-4000-8000-000000000001';
select is(
  (
    select next_number from private.asset_code_allocators
    where tenant_id = '5b100000-0000-4000-8000-000000000001'
  ),
  11::bigint,
  'allocator advances monotonically'
);
select throws_ok(
  $$delete from private.asset_code_allocators
    where tenant_id = '5b100000-0000-4000-8000-000000000001'$$,
  '42501', 'ASSET_CODE_ALLOCATOR_DELETE_FORBIDDEN',
  'allocator cannot be physically deleted'
);

select * from finish();
rollback;
