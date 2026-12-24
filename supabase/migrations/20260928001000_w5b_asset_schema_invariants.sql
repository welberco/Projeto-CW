-- CW ERP V2 / W5B.1: Asset domain schema and invariants.
-- Schema only: no Asset command, read RPC, gateway or UI is created here.
-- Commands and reads belong to W5B.2-W5B.4 and must reuse the W5A
-- authorization contract and the AUTH-02 protocol.

create function private.normalize_asset_identifier(identifier text)
returns text
language sql
immutable
set search_path = ''
as $$
  select pg_catalog.lower(
    pg_catalog.regexp_replace(
      pg_catalog.btrim(identifier),
      '\s+',
      ' ',
      'g'
    )
  );
$$;
revoke all on function private.normalize_asset_identifier(text)
  from public, anon, authenticated, service_role, cw_worker;
alter function private.normalize_asset_identifier(text) owner to postgres;

create function private.validate_asset_specification_definition(
  definition jsonb,
  expected_asset_type_id uuid,
  expected_revision integer
)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  field jsonb;
  field_keys text[];
  seen_keys text[] := array[]::text[];
  option_value jsonb;
begin
  if definition is null
     or pg_catalog.jsonb_typeof(definition) <> 'object'
     or expected_asset_type_id is null
     or expected_revision is null
     or expected_revision <= 0 then
    return false;
  end if;

  select pg_catalog.array_agg(key order by key)
    into field_keys
    from pg_catalog.jsonb_object_keys(definition) as key;
  if field_keys is distinct from array[
    'asset_type_id', 'definition_schema_version', 'fields', 'revision'
  ] then
    return false;
  end if;

  if pg_catalog.jsonb_typeof(definition -> 'definition_schema_version') <> 'number'
     or (definition ->> 'definition_schema_version')::numeric <> 1
     or pg_catalog.jsonb_typeof(definition -> 'asset_type_id') <> 'string'
     or definition ->> 'asset_type_id' <> expected_asset_type_id::text
     or pg_catalog.jsonb_typeof(definition -> 'revision') <> 'number'
     or (definition ->> 'revision')::numeric <> expected_revision
     or pg_catalog.jsonb_typeof(definition -> 'fields') <> 'array'
     or pg_catalog.jsonb_array_length(definition -> 'fields') > 200 then
    return false;
  end if;

  for field in
    select element
    from pg_catalog.jsonb_array_elements(definition -> 'fields') as element
  loop
    if pg_catalog.jsonb_typeof(field) <> 'object' then
      return false;
    end if;

    select pg_catalog.array_agg(key order by key)
      into field_keys
      from pg_catalog.jsonb_object_keys(field) as key;
    if field_keys is null
       or not (
         array['key', 'label', 'nullable', 'required', 'type']
           <@ field_keys
       )
       or exists (
         select 1
         from pg_catalog.unnest(field_keys) as key
         where key <> all (array[
           'key', 'label', 'max_length', 'maximum', 'min_length', 'minimum',
           'nullable', 'options', 'pattern', 'required', 'type'
         ])
       ) then
      return false;
    end if;

    if pg_catalog.jsonb_typeof(field -> 'key') <> 'string'
       or field ->> 'key' !~ '^[A-Za-z][A-Za-z0-9_]{0,63}$'
       or pg_catalog.jsonb_typeof(field -> 'label') <> 'string'
       or field ->> 'label' <> pg_catalog.btrim(field ->> 'label')
       or pg_catalog.char_length(field ->> 'label') not between 1 and 160
       or pg_catalog.jsonb_typeof(field -> 'type') <> 'string'
       or field ->> 'type' not in (
         'STRING', 'INTEGER', 'DECIMAL', 'BOOLEAN', 'DATE', 'ENUM'
       )
       or pg_catalog.jsonb_typeof(field -> 'required') <> 'boolean'
       or pg_catalog.jsonb_typeof(field -> 'nullable') <> 'boolean' then
      return false;
    end if;

    if field ->> 'key' = any (seen_keys) then
      return false;
    end if;
    seen_keys := seen_keys || (field ->> 'key');

    if (field ? 'min_length' or field ? 'max_length' or field ? 'pattern')
       and field ->> 'type' <> 'STRING' then
      return false;
    end if;
    if field ? 'min_length' and (
      pg_catalog.jsonb_typeof(field -> 'min_length') <> 'number'
      or (field ->> 'min_length')::numeric
        <> pg_catalog.trunc((field ->> 'min_length')::numeric)
      or (field ->> 'min_length')::numeric < 0
    ) then
      return false;
    end if;
    if field ? 'max_length' and (
      pg_catalog.jsonb_typeof(field -> 'max_length') <> 'number'
      or (field ->> 'max_length')::numeric
        <> pg_catalog.trunc((field ->> 'max_length')::numeric)
      or (field ->> 'max_length')::numeric < 0
    ) then
      return false;
    end if;
    if field ? 'min_length' and field ? 'max_length'
       and (field ->> 'min_length')::numeric
         > (field ->> 'max_length')::numeric then
      return false;
    end if;
    if field ? 'pattern' and (
      pg_catalog.jsonb_typeof(field -> 'pattern') <> 'string'
      or field ->> 'pattern' not in (
        'ASSET_IDENTIFIER', 'UPPER_ASSET_IDENTIFIER', 'DIGITS_ONLY'
      )
    ) then
      return false;
    end if;

    if (field ? 'minimum' or field ? 'maximum')
       and field ->> 'type' not in ('INTEGER', 'DECIMAL') then
      return false;
    end if;
    if field ? 'minimum'
       and pg_catalog.jsonb_typeof(field -> 'minimum') <> 'number' then
      return false;
    end if;
    if field ? 'maximum'
       and pg_catalog.jsonb_typeof(field -> 'maximum') <> 'number' then
      return false;
    end if;
    if field ? 'minimum' and field ? 'maximum'
       and (field ->> 'minimum')::numeric
         > (field ->> 'maximum')::numeric then
      return false;
    end if;

    if field ->> 'type' = 'ENUM' then
      if not (field ? 'options')
         or pg_catalog.jsonb_typeof(field -> 'options') <> 'array'
         or pg_catalog.jsonb_array_length(field -> 'options') < 1 then
        return false;
      end if;
      for option_value in
        select element
        from pg_catalog.jsonb_array_elements(field -> 'options') as element
      loop
        if pg_catalog.jsonb_typeof(option_value) <> 'string'
           or option_value #>> '{}'
             <> pg_catalog.btrim(option_value #>> '{}')
           or pg_catalog.char_length(option_value #>> '{}')
             not between 1 and 160 then
          return false;
        end if;
      end loop;
      if (
        select pg_catalog.count(*)
        from pg_catalog.jsonb_array_elements_text(field -> 'options')
      ) <> (
        select pg_catalog.count(distinct option_text)
        from pg_catalog.jsonb_array_elements_text(field -> 'options')
          as options(option_text)
      ) then
        return false;
      end if;
    elsif field ? 'options' then
      return false;
    end if;
  end loop;

  return true;
end;
$$;
revoke all on function private.validate_asset_specification_definition(jsonb, uuid, integer)
  from public, anon, authenticated, service_role, cw_worker;
alter function private.validate_asset_specification_definition(jsonb, uuid, integer)
  owner to postgres;

create function private.validate_asset_specifications(
  definition jsonb,
  specifications jsonb
)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  field jsonb;
  field_key text;
  field_type text;
  value jsonb;
  pattern_regex text;
begin
  if definition is null
     or pg_catalog.jsonb_typeof(definition) <> 'object'
     or pg_catalog.jsonb_typeof(definition -> 'fields') <> 'array'
     or specifications is null
     or pg_catalog.jsonb_typeof(specifications) <> 'object' then
    return false;
  end if;

  if exists (
    select 1
    from pg_catalog.jsonb_object_keys(specifications) as specification_key
    where not exists (
      select 1
      from pg_catalog.jsonb_array_elements(definition -> 'fields') as element
      where element ->> 'key' = specification_key
    )
  ) then
    return false;
  end if;

  for field in
    select element
    from pg_catalog.jsonb_array_elements(definition -> 'fields') as element
  loop
    field_key := field ->> 'key';
    field_type := field ->> 'type';

    if not (specifications ? field_key) then
      if (field ->> 'required')::boolean then
        return false;
      end if;
      continue;
    end if;

    value := specifications -> field_key;
    if value = 'null'::jsonb then
      if (field ->> 'required')::boolean
         or not (field ->> 'nullable')::boolean then
        return false;
      end if;
      continue;
    end if;

    if field_type = 'STRING' then
      if pg_catalog.jsonb_typeof(value) <> 'string' then
        return false;
      end if;
      if field ? 'min_length'
         and pg_catalog.char_length(value #>> '{}')
           < (field ->> 'min_length')::numeric then
        return false;
      end if;
      if field ? 'max_length'
         and pg_catalog.char_length(value #>> '{}')
           > (field ->> 'max_length')::numeric then
        return false;
      end if;
      if field ? 'pattern' then
        pattern_regex := case field ->> 'pattern'
          when 'ASSET_IDENTIFIER' then '^[A-Za-z0-9._/-]+$'
          when 'UPPER_ASSET_IDENTIFIER' then '^[A-Z0-9._/-]+$'
          when 'DIGITS_ONLY' then '^[0-9]+$'
          else null
        end;
        if pattern_regex is null
           or value #>> '{}' !~ pattern_regex then
          return false;
        end if;
      end if;
    elsif field_type = 'INTEGER' then
      if pg_catalog.jsonb_typeof(value) <> 'number'
         or (value #>> '{}')::numeric
           <> pg_catalog.trunc((value #>> '{}')::numeric) then
        return false;
      end if;
    elsif field_type = 'DECIMAL' then
      if pg_catalog.jsonb_typeof(value) <> 'number' then
        return false;
      end if;
    elsif field_type = 'BOOLEAN' then
      if pg_catalog.jsonb_typeof(value) <> 'boolean' then
        return false;
      end if;
    elsif field_type = 'DATE' then
      if pg_catalog.jsonb_typeof(value) <> 'string'
         or value #>> '{}' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
        return false;
      end if;
      begin
        perform (value #>> '{}')::date;
      exception when others then
        return false;
      end;
    elsif field_type = 'ENUM' then
      if pg_catalog.jsonb_typeof(value) <> 'string'
         or not exists (
           select 1
           from pg_catalog.jsonb_array_elements_text(field -> 'options')
             as options(option_text)
           where option_text = value #>> '{}'
         ) then
        return false;
      end if;
    else
      return false;
    end if;

    if field_type in ('INTEGER', 'DECIMAL') then
      if field ? 'minimum'
         and (value #>> '{}')::numeric
           < (field ->> 'minimum')::numeric then
        return false;
      end if;
      if field ? 'maximum'
         and (value #>> '{}')::numeric
           > (field ->> 'maximum')::numeric then
        return false;
      end if;
    end if;
  end loop;

  return true;
end;
$$;
revoke all on function private.validate_asset_specifications(jsonb, jsonb)
  from public, anon, authenticated, service_role, cw_worker;
alter function private.validate_asset_specifications(jsonb, jsonb)
  owner to postgres;

create table public.asset_types (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete restrict,
  name text not null,
  description text,
  status text not null default 'ACTIVE',
  current_revision integer not null default 1,
  version bigint not null default 1,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  updated_at timestamptz not null default pg_catalog.clock_timestamp(),
  created_by uuid not null references public.app_users (id) on delete restrict,
  updated_by uuid not null references public.app_users (id) on delete restrict,
  inactivated_at timestamptz,
  constraint asset_types_tenant_id_id_uq unique (tenant_id, id),
  constraint asset_types_name_ck check (
    name = pg_catalog.btrim(name)
    and pg_catalog.char_length(name) between 1 and 160
  ),
  constraint asset_types_description_ck check (
    description is null
    or (
      description = pg_catalog.btrim(description)
      and pg_catalog.char_length(description) <= 2000
    )
  ),
  constraint asset_types_status_ck check (status in ('ACTIVE', 'INACTIVE')),
  constraint asset_types_current_revision_ck check (current_revision > 0),
  constraint asset_types_version_ck check (version > 0),
  constraint asset_types_lifecycle_ck check (
    (status = 'ACTIVE' and inactivated_at is null)
    or (status = 'INACTIVE' and inactivated_at is not null)
  )
);
create unique index asset_types_tenant_name_uq
  on public.asset_types (tenant_id, pg_catalog.lower(name));
create index asset_types_tenant_status_name_idx
  on public.asset_types (tenant_id, status, pg_catalog.lower(name), id);

create table public.asset_type_revisions (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete restrict,
  asset_type_id uuid not null,
  revision integer not null,
  definition_schema_version integer not null default 1,
  specification_definition jsonb not null,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  created_by uuid not null references public.app_users (id) on delete restrict,
  constraint asset_type_revisions_tenant_id_id_uq unique (tenant_id, id),
  constraint asset_type_revisions_tenant_type_revision_uq
    unique (tenant_id, asset_type_id, revision),
  constraint asset_type_revisions_type_fk
    foreign key (tenant_id, asset_type_id)
    references public.asset_types (tenant_id, id) on delete restrict,
  constraint asset_type_revisions_revision_ck check (revision > 0),
  constraint asset_type_revisions_definition_schema_version_ck
    check (definition_schema_version = 1),
  constraint asset_type_revisions_definition_ck check (
    private.validate_asset_specification_definition(
      specification_definition, asset_type_id, revision
    )
  )
);
create index asset_type_revisions_tenant_type_revision_idx
  on public.asset_type_revisions (tenant_id, asset_type_id, revision desc);

alter table public.asset_types
  add constraint asset_types_current_revision_fk
  foreign key (tenant_id, id, current_revision)
  references public.asset_type_revisions (tenant_id, asset_type_id, revision)
  on delete restrict
  deferrable initially deferred;

create table public.assets (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete restrict,
  code text not null,
  name text not null,
  description text,
  asset_type_id uuid not null,
  asset_type_revision integer not null,
  parent_asset_id uuid,
  location_id uuid,
  cost_center_id uuid,
  registration_status text not null default 'ACTIVE',
  operational_condition text not null,
  specifications jsonb not null default '{}'::jsonb,
  version bigint not null default 1,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  updated_at timestamptz not null default pg_catalog.clock_timestamp(),
  created_by uuid not null references public.app_users (id) on delete restrict,
  updated_by uuid not null references public.app_users (id) on delete restrict,
  inactivated_at timestamptz,
  decommissioned_at timestamptz,
  constraint assets_tenant_id_id_uq unique (tenant_id, id),
  constraint assets_tenant_code_uq unique (tenant_id, code),
  constraint assets_type_revision_fk
    foreign key (tenant_id, asset_type_id, asset_type_revision)
    references public.asset_type_revisions (tenant_id, asset_type_id, revision)
    on delete restrict,
  constraint assets_parent_fk
    foreign key (tenant_id, parent_asset_id)
    references public.assets (tenant_id, id) on delete restrict,
  constraint assets_location_fk
    foreign key (tenant_id, location_id)
    references public.locations (tenant_id, id) on delete restrict,
  constraint assets_cost_center_fk
    foreign key (tenant_id, cost_center_id)
    references public.cost_centers (tenant_id, id) on delete restrict,
  constraint assets_not_self_parent_ck
    check (parent_asset_id is null or parent_asset_id <> id),
  constraint assets_code_ck check (
    code ~ '^AT-[0-9]{5,}$'
    and code !~ '^AT-0+$'
    and pg_catalog.char_length(code) <= 64
  ),
  constraint assets_name_ck check (
    name = pg_catalog.btrim(name)
    and pg_catalog.char_length(name) between 1 and 160
  ),
  constraint assets_description_ck check (
    description is null
    or (
      description = pg_catalog.btrim(description)
      and pg_catalog.char_length(description) <= 2000
    )
  ),
  constraint assets_asset_type_revision_ck check (asset_type_revision > 0),
  constraint assets_registration_status_ck check (
    registration_status in ('ACTIVE', 'INACTIVE', 'DECOMMISSIONED')
  ),
  constraint assets_operational_condition_ck check (
    operational_condition in (
      'OPERATIONAL', 'PARTIAL', 'UNDER_MAINTENANCE', 'OUT_OF_OPERATION'
    )
  ),
  constraint assets_specifications_ck check (
    pg_catalog.jsonb_typeof(specifications) = 'object'
  ),
  constraint assets_version_ck check (version > 0),
  constraint assets_lifecycle_ck check (
    (
      registration_status = 'ACTIVE'
      and inactivated_at is null
      and decommissioned_at is null
    )
    or (
      registration_status = 'INACTIVE'
      and inactivated_at is not null
      and decommissioned_at is null
    )
    or (
      registration_status = 'DECOMMISSIONED'
      and decommissioned_at is not null
    )
  )
);
create index assets_tenant_parent_idx
  on public.assets (tenant_id, parent_asset_id);
create index assets_tenant_type_idx
  on public.assets (tenant_id, asset_type_id, asset_type_revision);
create index assets_tenant_status_name_idx
  on public.assets (
    tenant_id, registration_status, pg_catalog.lower(name), id
  );
create index assets_tenant_location_idx
  on public.assets (tenant_id, location_id)
  where location_id is not null;
create index assets_tenant_cost_center_idx
  on public.assets (tenant_id, cost_center_id)
  where cost_center_id is not null;

create table public.asset_identifiers (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  tenant_id uuid not null references public.tenants (id) on delete restrict,
  asset_id uuid not null,
  kind text not null,
  identifier text not null,
  normalized_identifier text generated always as (
    private.normalize_asset_identifier(identifier)
  ) stored,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  created_by uuid not null references public.app_users (id) on delete restrict,
  retired_at timestamptz,
  retired_by uuid references public.app_users (id) on delete restrict,
  constraint asset_identifiers_tenant_id_id_uq unique (tenant_id, id),
  constraint asset_identifiers_tenant_normalized_uq
    unique (tenant_id, normalized_identifier),
  constraint asset_identifiers_asset_fk
    foreign key (tenant_id, asset_id)
    references public.assets (tenant_id, id) on delete restrict,
  constraint asset_identifiers_kind_ck check (
    kind in ('CANONICAL', 'ALIAS', 'LEGACY_ALIAS')
  ),
  constraint asset_identifiers_identifier_ck check (
    identifier = pg_catalog.btrim(identifier)
    and pg_catalog.char_length(identifier) between 1 and 160
    and private.normalize_asset_identifier(identifier) <> ''
  ),
  constraint asset_identifiers_retirement_ck check (
    (retired_at is null and retired_by is null)
    or (retired_at is not null and retired_by is not null)
  ),
  constraint asset_identifiers_canonical_not_retired_ck check (
    kind <> 'CANONICAL' or retired_at is null
  )
);
create unique index asset_identifiers_tenant_asset_canonical_uq
  on public.asset_identifiers (tenant_id, asset_id)
  where kind = 'CANONICAL';
create index asset_identifiers_tenant_asset_idx
  on public.asset_identifiers (tenant_id, asset_id, kind, id);

create table private.asset_code_allocators (
  tenant_id uuid primary key
    references public.tenants (id) on delete restrict,
  next_number bigint not null default 1,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  updated_at timestamptz not null default pg_catalog.clock_timestamp(),
  constraint asset_code_allocators_next_number_ck check (next_number > 0)
);

create function private.protect_asset_type_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception using
      errcode = '42501', message = 'ASSET_TYPE_DELETE_FORBIDDEN';
  end if;
  if new.id <> old.id
     or new.tenant_id <> old.tenant_id
     or new.created_at <> old.created_at
     or new.created_by <> old.created_by
     or new.version <> old.version then
    raise exception using
      errcode = '42501', message = 'ASSET_TYPE_PROTECTED_FIELD';
  end if;
  if new.current_revision < old.current_revision then
    raise exception using
      errcode = '23514', message = 'ASSET_TYPE_CURRENT_REVISION_REGRESSION';
  end if;
  return new;
end;
$$;
revoke all on function private.protect_asset_type_mutation()
  from public, anon, authenticated, service_role, cw_worker;

create trigger asset_types_protect_mutation
before update or delete on public.asset_types
for each row execute function private.protect_asset_type_mutation();
create trigger asset_types_set_updated_at_and_version
before update on public.asset_types
for each row execute function private.set_updated_at_and_version();

create function private.protect_asset_type_revision_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception using
    errcode = '42501', message = 'ASSET_TYPE_REVISION_IMMUTABLE';
end;
$$;
revoke all on function private.protect_asset_type_revision_mutation()
  from public, anon, authenticated, service_role, cw_worker;

create trigger asset_type_revisions_protect_mutation
before update or delete on public.asset_type_revisions
for each row execute function private.protect_asset_type_revision_mutation();

create function private.protect_asset_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception using
      errcode = '42501', message = 'ASSET_DELETE_FORBIDDEN';
  end if;
  if old.registration_status = 'DECOMMISSIONED' then
    raise exception using
      errcode = '23514', message = 'ASSET_DECOMMISSIONED_TERMINAL';
  end if;
  if new.id <> old.id
     or new.tenant_id <> old.tenant_id
     or new.code <> old.code
     or new.created_at <> old.created_at
     or new.created_by <> old.created_by
     or new.version <> old.version then
    raise exception using
      errcode = '42501', message = 'ASSET_PROTECTED_FIELD';
  end if;
  if new.registration_status <> old.registration_status
     and not (
       (old.registration_status = 'ACTIVE'
         and new.registration_status in ('INACTIVE', 'DECOMMISSIONED'))
       or (old.registration_status = 'INACTIVE'
         and new.registration_status in ('ACTIVE', 'DECOMMISSIONED'))
     ) then
    raise exception using
      errcode = '23514', message = 'ASSET_REGISTRATION_TRANSITION_INVALID';
  end if;
  if new.registration_status = 'DECOMMISSIONED'
     and new.operational_condition <> old.operational_condition then
    raise exception using
      errcode = '23514', message = 'ASSET_OPERATIONAL_CONDITION_FROZEN';
  end if;
  return new;
end;
$$;
revoke all on function private.protect_asset_mutation()
  from public, anon, authenticated, service_role, cw_worker;

create trigger assets_protect_mutation
before update or delete on public.assets
for each row execute function private.protect_asset_mutation();
create trigger assets_set_updated_at_and_version
before update on public.assets
for each row execute function private.set_updated_at_and_version();

create function private.validate_asset_hierarchy()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  parent_status text;
  parent_depth integer;
  subtree_height integer;
  cycle_detected boolean;
begin
  if tg_op = 'INSERT' and new.parent_asset_id is null then
    return new;
  end if;
  if tg_op = 'UPDATE'
     and new.parent_asset_id is not distinct from old.parent_asset_id
     and new.registration_status = old.registration_status then
    return new;
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(
      'asset_hierarchy:' || new.tenant_id::text, 0
    )
  );

  if tg_op = 'UPDATE'
     and new.registration_status in ('INACTIVE', 'DECOMMISSIONED')
     and new.registration_status <> old.registration_status
     and exists (
       select 1
       from public.assets child
       where child.tenant_id = new.tenant_id
         and child.parent_asset_id = new.id
         and child.registration_status = 'ACTIVE'
     ) then
    raise exception using
      errcode = '23514', message = 'ASSET_ACTIVE_CHILD_DEPENDENCY';
  end if;

  if new.parent_asset_id is null then
    return new;
  end if;

  select parent.registration_status
    into parent_status
    from public.assets parent
    where parent.tenant_id = new.tenant_id
      and parent.id = new.parent_asset_id;
  if parent_status is null then
    return new;
  end if;

  if tg_op = 'INSERT'
     or new.parent_asset_id is distinct from old.parent_asset_id then
    if parent_status <> 'ACTIVE' then
      raise exception using
        errcode = '23514', message = 'ASSET_PARENT_NOT_ACTIVE';
    end if;
  elsif new.registration_status = 'ACTIVE'
        and old.registration_status <> 'ACTIVE'
        and parent_status <> 'ACTIVE' then
    raise exception using
      errcode = '23514', message = 'ASSET_PARENT_NOT_ACTIVE';
  end if;

  with recursive ancestors(id, parent_asset_id, depth, path) as (
    select asset.id, asset.parent_asset_id, 1, array[asset.id]
    from public.assets asset
    where asset.tenant_id = new.tenant_id
      and asset.id = new.parent_asset_id
    union all
    select asset.id, asset.parent_asset_id,
      ancestors.depth + 1, ancestors.path || asset.id
    from public.assets asset
    join ancestors on asset.id = ancestors.parent_asset_id
    where asset.tenant_id = new.tenant_id
      and not asset.id = any (ancestors.path)
  )
  select pg_catalog.max(depth), pg_catalog.bool_or(id = new.id)
    into parent_depth, cycle_detected
    from ancestors;

  if cycle_detected then
    raise exception using
      errcode = '23514', message = 'ASSET_HIERARCHY_CYCLE';
  end if;

  if tg_op = 'INSERT' then
    subtree_height := 1;
  else
    with recursive subtree(id, depth, path) as (
      select new.id, 1, array[new.id]
      union all
      select asset.id, subtree.depth + 1, subtree.path || asset.id
      from public.assets asset
      join subtree on asset.parent_asset_id = subtree.id
      where asset.tenant_id = new.tenant_id
        and not asset.id = any (subtree.path)
    )
    select pg_catalog.max(depth) into subtree_height from subtree;
  end if;

  if parent_depth + subtree_height > 32 then
    raise exception using
      errcode = '23514', message = 'ASSET_HIERARCHY_DEPTH_EXCEEDED';
  end if;

  return new;
end;
$$;
revoke all on function private.validate_asset_hierarchy()
  from public, anon, authenticated, service_role, cw_worker;

create trigger assets_validate_hierarchy
before insert or update of parent_asset_id, registration_status
on public.assets
for each row execute function private.validate_asset_hierarchy();

create function private.validate_asset_specifications_trigger()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  definition jsonb;
begin
  select revision.specification_definition
    into definition
    from public.asset_type_revisions revision
    where revision.tenant_id = new.tenant_id
      and revision.asset_type_id = new.asset_type_id
      and revision.revision = new.asset_type_revision;
  if definition is null then
    return new;
  end if;
  if not private.validate_asset_specifications(
    definition, new.specifications
  ) then
    raise exception using
      errcode = '23514', message = 'ASSET_SPECIFICATIONS_INVALID';
  end if;
  return new;
end;
$$;
revoke all on function private.validate_asset_specifications_trigger()
  from public, anon, authenticated, service_role, cw_worker;

create trigger assets_validate_specifications
before insert or update of asset_type_id, asset_type_revision, specifications
on public.assets
for each row execute function private.validate_asset_specifications_trigger();

create function private.validate_asset_canonical_identifier()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  asset_code text;
begin
  if new.kind <> 'CANONICAL' then
    return new;
  end if;
  select asset.code into asset_code
  from public.assets asset
  where asset.tenant_id = new.tenant_id
    and asset.id = new.asset_id;
  if asset_code is not null and new.identifier <> asset_code then
    raise exception using
      errcode = '23514', message = 'ASSET_CANONICAL_IDENTIFIER_MISMATCH';
  end if;
  return new;
end;
$$;
revoke all on function private.validate_asset_canonical_identifier()
  from public, anon, authenticated, service_role, cw_worker;

create trigger asset_identifiers_validate_canonical
before insert on public.asset_identifiers
for each row execute function private.validate_asset_canonical_identifier();

create function private.protect_asset_identifier_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception using
      errcode = '42501', message = 'ASSET_IDENTIFIER_DELETE_FORBIDDEN';
  end if;
  if old.kind = 'CANONICAL' then
    raise exception using
      errcode = '42501', message = 'ASSET_CANONICAL_IDENTIFIER_IMMUTABLE';
  end if;
  if old.retired_at is not null then
    raise exception using
      errcode = '42501', message = 'ASSET_IDENTIFIER_RETIRED_IMMUTABLE';
  end if;
  if new.id <> old.id
     or new.tenant_id <> old.tenant_id
     or new.asset_id <> old.asset_id
     or new.kind <> old.kind
     or new.identifier <> old.identifier
     or new.created_at <> old.created_at
     or new.created_by <> old.created_by then
    raise exception using
      errcode = '42501', message = 'ASSET_IDENTIFIER_PROTECTED_FIELD';
  end if;
  return new;
end;
$$;
revoke all on function private.protect_asset_identifier_mutation()
  from public, anon, authenticated, service_role, cw_worker;

create trigger asset_identifiers_protect_mutation
before update or delete on public.asset_identifiers
for each row execute function private.protect_asset_identifier_mutation();

create function private.assert_asset_canonical_identifier()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if not exists (
    select 1
    from public.asset_identifiers identifier
    where identifier.tenant_id = new.tenant_id
      and identifier.asset_id = new.id
      and identifier.kind = 'CANONICAL'
  ) then
    raise exception using
      errcode = '23514', message = 'ASSET_CANONICAL_IDENTIFIER_REQUIRED';
  end if;
  return new;
end;
$$;
revoke all on function private.assert_asset_canonical_identifier()
  from public, anon, authenticated, service_role, cw_worker;

create constraint trigger assets_canonical_identifier_required
after insert on public.assets
deferrable initially deferred
for each row execute function private.assert_asset_canonical_identifier();

create function private.protect_asset_code_allocator_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception using
      errcode = '42501', message = 'ASSET_CODE_ALLOCATOR_DELETE_FORBIDDEN';
  end if;
  if new.tenant_id <> old.tenant_id
     or new.created_at <> old.created_at then
    raise exception using
      errcode = '42501', message = 'ASSET_CODE_ALLOCATOR_PROTECTED_FIELD';
  end if;
  if new.next_number < old.next_number then
    raise exception using
      errcode = '23514', message = 'ASSET_CODE_ALLOCATOR_REGRESSION';
  end if;
  new.updated_at := pg_catalog.clock_timestamp();
  return new;
end;
$$;
revoke all on function private.protect_asset_code_allocator_mutation()
  from public, anon, authenticated, service_role, cw_worker;

create trigger asset_code_allocators_protect_mutation
before update or delete on private.asset_code_allocators
for each row execute function private.protect_asset_code_allocator_mutation();

alter table public.asset_types enable row level security;
alter table public.asset_types force row level security;
alter table public.asset_type_revisions enable row level security;
alter table public.asset_type_revisions force row level security;
alter table public.assets enable row level security;
alter table public.assets force row level security;
alter table public.asset_identifiers enable row level security;
alter table public.asset_identifiers force row level security;
alter table private.asset_code_allocators enable row level security;
alter table private.asset_code_allocators force row level security;

revoke all on table public.asset_types, public.asset_type_revisions,
  public.assets, public.asset_identifiers, private.asset_code_allocators
  from public, anon, authenticated, service_role, cw_worker;
grant select on table public.asset_types, public.asset_type_revisions,
  public.assets, public.asset_identifiers
  to authenticated;

create function private.can_access_w5b_asset_domain(
  target_tenant_id uuid,
  target_resource_code text,
  target_action_code text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.tenant_memberships membership
    join public.app_users app_user
      on app_user.id = membership.user_id
     and app_user.status = 'active'
    join public.tenants tenant
      on tenant.id = membership.tenant_id
     and tenant.status = 'active'
    join public.tenant_profiles profile
      on profile.id = membership.profile_id
     and profile.tenant_id = membership.tenant_id
     and profile.status = 'active'
    where membership.user_id = auth.uid()
      and membership.tenant_id = target_tenant_id
      and membership.status = 'active'
      and private.has_effective_permission(
        target_resource_code,
        target_action_code,
        'ALL_TENANT'::public.authorization_scope
      )
  );
$$;
revoke all on function private.can_access_w5b_asset_domain(uuid, text, text)
  from public, anon, authenticated, service_role, cw_worker;
alter function private.can_access_w5b_asset_domain(uuid, text, text)
  owner to postgres;

create policy asset_types_read on public.asset_types
for select to authenticated
using (
  private.can_access_w5b_asset_domain(tenant_id, 'asset_types', 'read')
);
create policy asset_type_revisions_read on public.asset_type_revisions
for select to authenticated
using (
  private.can_access_w5b_asset_domain(tenant_id, 'asset_types', 'read')
);
create policy assets_read on public.assets
for select to authenticated
using (
  private.can_access_w5b_asset_domain(tenant_id, 'assets', 'read')
);
create policy asset_identifiers_read on public.asset_identifiers
for select to authenticated
using (
  private.can_access_w5b_asset_domain(tenant_id, 'assets', 'read')
);

comment on table public.asset_types is
  'W5B tenant-owned Asset types; current_revision points to an immutable specification revision.';
comment on table public.asset_type_revisions is
  'W5B immutable Asset Type specification revisions validated by meta-schema v1.';
comment on table public.assets is
  'W5B structural Assets with tenant-aware hierarchy, explicit Location/Cost Center and closed specifications.';
comment on table public.asset_identifiers is
  'W5B unique tenant identifier registry for canonical codes, aliases and legacy aliases; retired values stay reserved.';
comment on table private.asset_code_allocators is
  'W5B private per-tenant monotonic AT code allocator; allocation and idempotency belong to future commands.';
