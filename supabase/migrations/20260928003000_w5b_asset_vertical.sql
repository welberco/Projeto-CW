-- CW ERP V2 / W5B.3: Asset identity and domain commands and reads.
-- Create/update only: move and lifecycle transitions belong to W5B.4.
-- AUTH-02 with exact W5A ALL_TENANT permissions; idempotency is resolved
-- before code allocation, so a replay never consumes another AT number.
-- Alias add/retire is part of assets.update (and optional at create);
-- there is no alias endpoint outside that permission.

create function private.assert_w5b_asset_access(target_action_code text)
returns uuid language plpgsql security definer set search_path='' as $$
declare target_tenant_id uuid;
begin
  select membership.tenant_id into target_tenant_id from public.tenant_memberships membership
  where membership.user_id=auth.uid() and membership.status='active';
  if target_tenant_id is null
     or not private.can_access_w5b_asset_domain(target_tenant_id,'assets',target_action_code) then
    raise exception using errcode='42501',message='AUTHORIZATION_DENIED';
  end if;
  return target_tenant_id;
end $$;
revoke all on function private.assert_w5b_asset_access(text)
from public,anon,authenticated,service_role,cw_worker;
alter function private.assert_w5b_asset_access(text) owner to postgres;

create function private.execute_asset_command(
  target_action text,target_id uuid,expected_version bigint,
  target_name text,target_description text,target_asset_type_id uuid,
  target_parent_asset_id uuid,target_location_id uuid,target_cost_center_id uuid,
  target_operational_condition text,target_specifications jsonb,
  target_aliases_to_add text[],target_aliases_to_retire uuid[],
  command_reason text,command_correlation_id uuid,command_idempotency_key text
)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  actor record; idem record; fingerprint bytea; current_record record;
  type_record record; definition jsonb;
  entity_id uuid:=coalesce(target_id,pg_catalog.gen_random_uuid());
  correlation_id uuid:=coalesce(command_correlation_id,pg_catalog.gen_random_uuid());
  command_name text; event_type text;
  entity_code text; entity_version bigint; entity_status text;
  entity_condition text; entity_type_id uuid; entity_revision integer;
  allocated_number bigint; alias_value text; normalized_alias text;
  seen_aliases text[]:=array[]::text[];
  aliases_added integer:=0; aliases_retired integer:=0;
  retire_expected integer:=0; result jsonb;
begin
  if target_action not in ('create','update') then
    raise exception using errcode='22023',message='INVALID_ASSET_COMMAND';
  end if;
  if command_reason is null or command_reason<>pg_catalog.btrim(command_reason)
     or pg_catalog.char_length(command_reason) not between 1 and 500 then
    raise exception using errcode='22023',message='INVALID_COMMAND_REASON';
  end if;
  if target_name is null or target_name<>pg_catalog.btrim(target_name)
     or pg_catalog.char_length(target_name) not between 1 and 160 then
    raise exception using errcode='22023',message='INVALID_ASSET_NAME';
  end if;
  if target_description is not null
     and (target_description<>pg_catalog.btrim(target_description)
       or pg_catalog.char_length(target_description)>2000) then
    raise exception using errcode='22023',message='INVALID_ASSET_DESCRIPTION';
  end if;
  if target_operational_condition is null or target_operational_condition not in
     ('OPERATIONAL','PARTIAL','UNDER_MAINTENANCE','OUT_OF_OPERATION') then
    raise exception using errcode='22023',message='INVALID_ASSET_OPERATIONAL_CONDITION';
  end if;
  if target_specifications is null
     or pg_catalog.jsonb_typeof(target_specifications)<>'object' then
    raise exception using errcode='22023',message='ASSET_SPECIFICATIONS_INVALID';
  end if;
  if target_action='create' and (target_id is not null or target_asset_type_id is null) then
    raise exception using errcode='22023',message='INVALID_ASSET_CREATE_INPUT';
  end if;
  if target_action='update' and (target_id is null or expected_version is null) then
    raise exception using errcode='22023',message='INVALID_ASSET_UPDATE_INPUT';
  end if;
  -- Alias payload validation: trimmed, bounded, unique after normalization,
  -- and never in the reserved canonical AT-<number> namespace, so an alias
  -- can never block a future canonical code (retired values stay reserved).
  if target_aliases_to_add is not null then
    if pg_catalog.array_length(target_aliases_to_add,1)>50 then
      raise exception using errcode='22023',message='INVALID_ASSET_ALIAS';
    end if;
    foreach alias_value in array target_aliases_to_add loop
      if alias_value is null or alias_value<>pg_catalog.btrim(alias_value)
         or pg_catalog.char_length(alias_value) not between 1 and 160 then
        raise exception using errcode='22023',message='INVALID_ASSET_ALIAS';
      end if;
      normalized_alias:=private.normalize_asset_identifier(alias_value);
      if normalized_alias='' then
        raise exception using errcode='22023',message='INVALID_ASSET_ALIAS';
      end if;
      if normalized_alias ~ '^at-[0-9]{5,}$' then
        raise exception using errcode='22023',message='ASSET_IDENTIFIER_RESERVED';
      end if;
      if normalized_alias=any(seen_aliases) then
        raise exception using errcode='22023',message='INVALID_ASSET_ALIAS';
      end if;
      seen_aliases:=seen_aliases||normalized_alias;
    end loop;
  end if;
  if target_aliases_to_retire is not null then
    select pg_catalog.count(distinct retire_id) into retire_expected
    from pg_catalog.unnest(target_aliases_to_retire) retire_id;
    if retire_expected<>coalesce(pg_catalog.array_length(target_aliases_to_retire,1),0) then
      raise exception using errcode='22023',message='INVALID_ASSET_ALIAS';
    end if;
  end if;

  select * into actor from private.lock_authorization_actor('assets',target_action);
  -- Canonical lock order: tenant (actor) -> hierarchy -> identifiers ->
  -- allocator/rows -> references -> W3 effects.
  if target_action='create' and target_parent_asset_id is not null then
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
      'asset_hierarchy:'||actor.actor_tenant_id::text,0));
  end if;
  if coalesce(pg_catalog.array_length(target_aliases_to_add,1),0)>0
     or coalesce(pg_catalog.array_length(target_aliases_to_retire,1),0)>0 then
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
      'asset_identifiers:'||actor.actor_tenant_id::text,0));
  end if;
  command_name:='shared.'||target_action||'_asset';
  fingerprint:=private.semantic_fingerprint(pg_catalog.jsonb_strip_nulls(pg_catalog.jsonb_build_object(
    'action',target_action,'id',target_id,'expected_version',expected_version,
    'name',target_name,'description',target_description,
    'asset_type_id',target_asset_type_id,'parent_asset_id',target_parent_asset_id,
    'location_id',target_location_id,'cost_center_id',target_cost_center_id,
    'operational_condition',target_operational_condition,
    'specifications',target_specifications,
    'aliases_to_add',pg_catalog.to_jsonb(target_aliases_to_add),
    'aliases_to_retire',pg_catalog.to_jsonb(target_aliases_to_retire))));
  select * into idem from private.acquire_command_idempotency(actor.actor_tenant_id,'application_user','user_command',
    command_name,command_idempotency_key,fingerprint,actor.actor_user_id,null,null);
  if idem.replayed then return idem.stored_result; end if;
  event_type:='shared.asset.'||case target_action when 'create' then 'created' else 'updated' end;

  if target_action='create' then
    -- Type must exist in tenant and be ACTIVE; the Asset is born bound to
    -- the type's current revision. Row lock serializes against inactivate.
    select asset_type.id,asset_type.status,asset_type.current_revision,
      revision.specification_definition
    into type_record
    from public.asset_types asset_type
    join public.asset_type_revisions revision
      on revision.tenant_id=asset_type.tenant_id
     and revision.asset_type_id=asset_type.id
     and revision.revision=asset_type.current_revision
    where asset_type.tenant_id=actor.actor_tenant_id and asset_type.id=target_asset_type_id
    for update of asset_type;
    if not found or type_record.status<>'ACTIVE' then
      raise exception using errcode='P0001',message='ASSET_TYPE_UNAVAILABLE';
    end if;
    definition:=type_record.specification_definition;
    entity_type_id:=target_asset_type_id;
    entity_revision:=type_record.current_revision;
    if not private.validate_asset_specifications(definition,target_specifications) then
      raise exception using errcode='22023',message='ASSET_SPECIFICATIONS_INVALID';
    end if;
    if target_parent_asset_id is not null then
      perform 1 from public.assets parent
      where parent.tenant_id=actor.actor_tenant_id and parent.id=target_parent_asset_id
        and parent.registration_status='ACTIVE'
      for update;
      if not found then
        raise exception using errcode='P0001',message='ASSET_PARENT_NOT_ACTIVE';
      end if;
    end if;
    if target_location_id is not null and not exists (
      select 1 from public.locations location
      where location.tenant_id=actor.actor_tenant_id and location.id=target_location_id
        and location.status='active') then
      raise exception using errcode='P0001',message='ASSET_REFERENCE_UNAVAILABLE';
    end if;
    if target_cost_center_id is not null and not exists (
      select 1 from public.cost_centers cost_center
      where cost_center.tenant_id=actor.actor_tenant_id and cost_center.id=target_cost_center_id
        and cost_center.status='active') then
      raise exception using errcode='P0001',message='ASSET_REFERENCE_UNAVAILABLE';
    end if;
    -- Allocator: idempotency already resolved above, so replay never burns
    -- a number. Monotonic, never reused; gaps are acceptable.
    insert into private.asset_code_allocators(tenant_id) values(actor.actor_tenant_id)
    on conflict (tenant_id) do nothing;
    select allocator.next_number into allocated_number
    from private.asset_code_allocators allocator
    where allocator.tenant_id=actor.actor_tenant_id
    for update;
    update private.asset_code_allocators
    set next_number=allocated_number+1
    where tenant_id=actor.actor_tenant_id;
    entity_code:='AT-'||pg_catalog.lpad(allocated_number::text,5,'0');
    insert into public.assets(
      id,tenant_id,code,name,description,asset_type_id,asset_type_revision,
      parent_asset_id,location_id,cost_center_id,registration_status,
      operational_condition,specifications,created_by,updated_by)
    values(entity_id,actor.actor_tenant_id,entity_code,target_name,target_description,
      entity_type_id,entity_revision,target_parent_asset_id,target_location_id,
      target_cost_center_id,'ACTIVE',target_operational_condition,
      target_specifications,actor.actor_user_id,actor.actor_user_id)
    returning version,registration_status,operational_condition
      into entity_version,entity_status,entity_condition;
    insert into public.asset_identifiers(tenant_id,asset_id,kind,identifier,created_by)
    values(actor.actor_tenant_id,entity_id,'CANONICAL',entity_code,actor.actor_user_id);
  else
    select asset.id,asset.code,asset.version,asset.registration_status,
      asset.asset_type_id,asset.asset_type_revision,
      asset.location_id,asset.cost_center_id,
      revision.specification_definition
    into current_record
    from public.assets asset
    join public.asset_type_revisions revision
      on revision.tenant_id=asset.tenant_id
     and revision.asset_type_id=asset.asset_type_id
     and revision.revision=asset.asset_type_revision
    where asset.tenant_id=actor.actor_tenant_id and asset.id=target_id
    for update of asset;
    if not found or current_record.version<>expected_version
       or current_record.registration_status='DECOMMISSIONED' then
      raise exception using errcode='P0001',message='ASSET_STATE_OR_VERSION_CONFLICT';
    end if;
    entity_code:=current_record.code;
    entity_type_id:=current_record.asset_type_id;
    entity_revision:=current_record.asset_type_revision;
    definition:=current_record.specification_definition;
    -- Specifications are always validated against the revision already
    -- bound to the Asset, never against the type's newest revision.
    if not private.validate_asset_specifications(definition,target_specifications) then
      raise exception using errcode='22023',message='ASSET_SPECIFICATIONS_INVALID';
    end if;
    -- A changed reference must be active in tenant; an unchanged reference
    -- keeps its historical link even if the catalog was later inactivated.
    if target_location_id is not null
       and target_location_id is distinct from current_record.location_id
       and not exists (
      select 1 from public.locations location
      where location.tenant_id=actor.actor_tenant_id and location.id=target_location_id
        and location.status='active') then
      raise exception using errcode='P0001',message='ASSET_REFERENCE_UNAVAILABLE';
    end if;
    if target_cost_center_id is not null
       and target_cost_center_id is distinct from current_record.cost_center_id
       and not exists (
      select 1 from public.cost_centers cost_center
      where cost_center.tenant_id=actor.actor_tenant_id and cost_center.id=target_cost_center_id
        and cost_center.status='active') then
      raise exception using errcode='P0001',message='ASSET_REFERENCE_UNAVAILABLE';
    end if;
    update public.assets
    set name=target_name,description=target_description,
      location_id=target_location_id,cost_center_id=target_cost_center_id,
      operational_condition=target_operational_condition,
      specifications=target_specifications,updated_by=actor.actor_user_id
    where tenant_id=actor.actor_tenant_id and id=target_id
      and version=expected_version and registration_status<>'DECOMMISSIONED'
    returning version,registration_status,operational_condition
      into entity_version,entity_status,entity_condition;
    if not found then
      raise exception using errcode='P0001',message='ASSET_STATE_OR_VERSION_CONFLICT';
    end if;
  end if;

  if target_aliases_to_add is not null then
    foreach alias_value in array target_aliases_to_add loop
      begin
        insert into public.asset_identifiers(tenant_id,asset_id,kind,identifier,created_by)
        values(actor.actor_tenant_id,entity_id,'ALIAS',alias_value,actor.actor_user_id);
      exception when unique_violation then
        raise exception using errcode='P0001',message='ASSET_IDENTIFIER_CONFLICT';
      end;
      aliases_added:=aliases_added+1;
    end loop;
  end if;
  if retire_expected>0 then
    update public.asset_identifiers identifier
    set retired_at=pg_catalog.statement_timestamp(),retired_by=actor.actor_user_id
    where identifier.tenant_id=actor.actor_tenant_id
      and identifier.asset_id=entity_id
      and identifier.kind<>'CANONICAL'
      and identifier.retired_at is null
      and identifier.id=any(target_aliases_to_retire);
    get diagnostics aliases_retired=row_count;
    if aliases_retired<>retire_expected then
      raise exception using errcode='P0001',message='ASSET_IDENTIFIER_STATE_CONFLICT';
    end if;
  end if;

  perform private.append_audit(actor.actor_tenant_id,'application_user',event_type,'asset',correlation_id,'user_command',
    actor.actor_user_id,null,entity_id,idem.acquired_command_id,null,1,command_reason,
    pg_catalog.jsonb_build_object('code',entity_code,'version',entity_version,
      'registration_status',entity_status,'operational_condition',entity_condition,
      'asset_type_id',entity_type_id,'asset_type_revision',entity_revision,
      'aliases_added',aliases_added,'aliases_retired',aliases_retired));
  perform private.append_history(actor.actor_tenant_id,'asset',entity_id,event_type,'application_user',command_name,
    idem.acquired_command_id,correlation_id,'user_command',entity_version,null,1,actor.actor_user_id,null,null,
    pg_catalog.jsonb_build_object('code',entity_code,'name',target_name,
      'registration_status',entity_status,'operational_condition',entity_condition,
      'asset_type_revision',entity_revision,
      'aliases_added',aliases_added,'aliases_retired',aliases_retired));
  perform private.enqueue_event(actor.actor_tenant_id,event_type,'application_user','user_command',idem.acquired_command_id,correlation_id,
    'asset',entity_id,1,entity_version,actor.actor_user_id,null,null,
    pg_catalog.jsonb_build_object('id',entity_id,'code',entity_code,'version',entity_version,
      'registration_status',entity_status,'operational_condition',entity_condition,
      'asset_type_id',entity_type_id,'asset_type_revision',entity_revision),
    pg_catalog.jsonb_build_object('command',command_name));
  result:=pg_catalog.jsonb_build_object('id',entity_id,'code',entity_code,'version',entity_version,
    'registration_status',entity_status,'operational_condition',entity_condition,
    'asset_type_id',entity_type_id,'asset_type_revision',entity_revision,
    'command_correlation_id',correlation_id);
  perform private.complete_command_idempotency(idem.acquired_command_id,1,result);
  return result;
end $$;
revoke all on function private.execute_asset_command(text,uuid,bigint,text,text,uuid,uuid,uuid,uuid,text,jsonb,text[],uuid[],text,uuid,text)
from public,anon,authenticated,service_role,cw_worker;
alter function private.execute_asset_command(text,uuid,bigint,text,text,uuid,uuid,uuid,uuid,text,jsonb,text[],uuid[],text,uuid,text) owner to postgres;

create function public.create_asset(name text,description text,asset_type_id uuid,parent_asset_id uuid,location_id uuid,cost_center_id uuid,operational_condition text,specifications jsonb,aliases text[],reason text,correlation_id uuid,idempotency_key text) returns jsonb
language sql security definer set search_path='' as $$ select private.execute_asset_command('create',null,null,name,description,asset_type_id,parent_asset_id,location_id,cost_center_id,operational_condition,specifications,aliases,null,reason,correlation_id,idempotency_key) $$;
create function public.update_asset(id uuid,expected_version bigint,name text,description text,location_id uuid,cost_center_id uuid,operational_condition text,specifications jsonb,aliases_to_add text[],aliases_to_retire uuid[],reason text,correlation_id uuid,idempotency_key text) returns jsonb
language sql security definer set search_path='' as $$ select private.execute_asset_command('update',id,expected_version,name,description,null,null,location_id,cost_center_id,operational_condition,specifications,aliases_to_add,aliases_to_retire,reason,correlation_id,idempotency_key) $$;

create function public.list_assets(search_text text default null,registration_status_filter text default null,asset_type_id_filter uuid default null,result_limit integer default 50,result_offset integer default 0)
returns table(id uuid,code text,name text,description text,asset_type_id uuid,asset_type_revision integer,parent_asset_id uuid,location_id uuid,cost_center_id uuid,registration_status text,operational_condition text,version bigint,created_at timestamptz,updated_at timestamptz)
language plpgsql security definer set search_path='' as $$ declare t uuid; pattern text; begin t:=private.assert_w5b_asset_access('read');
if result_limit not between 1 and 100 or result_offset<0
   or (registration_status_filter is not null and registration_status_filter not in ('ACTIVE','INACTIVE','DECOMMISSIONED'))
  then raise exception using errcode='22023',message='INVALID_QUERY_INPUT'; end if;
pattern:=case when search_text is null then null else '%'||pg_catalog.replace(pg_catalog.replace(pg_catalog.replace(search_text,'\','\\'),'%','\%'),'_','\_')||'%' end;
return query select x.id,x.code,x.name,x.description,x.asset_type_id,x.asset_type_revision,x.parent_asset_id,x.location_id,x.cost_center_id,x.registration_status,x.operational_condition,x.version,x.created_at,x.updated_at
from public.assets x where x.tenant_id=t
  and (registration_status_filter is null or x.registration_status=registration_status_filter)
  and (asset_type_id_filter is null or x.asset_type_id=asset_type_id_filter)
  and (pattern is null or x.name ilike pattern or x.code ilike pattern
    or exists (select 1 from public.asset_identifiers identifier
      where identifier.tenant_id=x.tenant_id and identifier.asset_id=x.id
        and identifier.retired_at is null and identifier.identifier ilike pattern))
order by x.code,x.id limit result_limit offset result_offset; end $$;
create function public.get_asset(target_id uuid)
returns table(id uuid,code text,name text,description text,asset_type_id uuid,asset_type_revision integer,parent_asset_id uuid,location_id uuid,cost_center_id uuid,registration_status text,operational_condition text,specifications jsonb,specification_definition jsonb,identifiers jsonb,version bigint,created_at timestamptz,updated_at timestamptz)
language plpgsql security definer set search_path='' as $$ declare t uuid; begin t:=private.assert_w5b_asset_access('read');
return query select x.id,x.code,x.name,x.description,x.asset_type_id,x.asset_type_revision,x.parent_asset_id,x.location_id,x.cost_center_id,x.registration_status,x.operational_condition,x.specifications,
  revision.specification_definition,
  coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'id',identifier.id,'kind',identifier.kind,'identifier',identifier.identifier,
      'retired_at',identifier.retired_at) order by identifier.kind,identifier.identifier)
    from public.asset_identifiers identifier
    where identifier.tenant_id=x.tenant_id and identifier.asset_id=x.id),'[]'::jsonb),
  x.version,x.created_at,x.updated_at
from public.assets x
join public.asset_type_revisions revision
  on revision.tenant_id=x.tenant_id and revision.asset_type_id=x.asset_type_id
 and revision.revision=x.asset_type_revision
where x.tenant_id=t and x.id=target_id; end $$;
create function public.lookup_assets(search_text text default null,result_limit integer default 20)
returns table(id uuid,code text,name text,registration_status text,operational_condition text)
language plpgsql security definer set search_path='' as $$ declare t uuid; pattern text; begin t:=private.assert_w5b_asset_access('lookup');
if result_limit not between 1 and 100 then raise exception using errcode='22023',message='INVALID_QUERY_INPUT'; end if;
pattern:=case when search_text is null then null else '%'||pg_catalog.replace(pg_catalog.replace(pg_catalog.replace(search_text,'\','\\'),'%','\%'),'_','\_')||'%' end;
return query select x.id,x.code,x.name,x.registration_status,x.operational_condition
from public.assets x where x.tenant_id=t and x.registration_status='ACTIVE'
  and (pattern is null or x.name ilike pattern or x.code ilike pattern
    or exists (select 1 from public.asset_identifiers identifier
      where identifier.tenant_id=x.tenant_id and identifier.asset_id=x.id
        and identifier.retired_at is null and identifier.identifier ilike pattern))
order by x.code,x.id limit result_limit; end $$;

do $$ declare boundary record; begin
  for boundary in select p.oid from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname=any(array[
      'create_asset','update_asset','list_assets','get_asset','lookup_assets'])
  loop execute pg_catalog.format('revoke all on function %s from public,anon,service_role,cw_worker',boundary.oid::pg_catalog.regprocedure); end loop;
end $$;

grant execute on function public.create_asset(text,text,uuid,uuid,uuid,uuid,text,jsonb,text[],text,uuid,text) to authenticated;
grant execute on function public.update_asset(uuid,bigint,text,text,uuid,uuid,text,jsonb,text[],uuid[],text,uuid,text) to authenticated;
grant execute on function public.list_assets(text,text,uuid,integer,integer) to authenticated;
grant execute on function public.get_asset(uuid) to authenticated;
grant execute on function public.lookup_assets(text,integer) to authenticated;
