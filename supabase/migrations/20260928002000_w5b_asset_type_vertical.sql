-- CW ERP V2 / W5B.2: Asset Type commands and reads.
-- Commands follow AUTH-02 with the exact W5A ALL_TENANT permissions.
-- Specification definitions are immutable revisions; update only creates a
-- new revision when the submitted fields differ from the current revision.

create function private.assert_w5b_asset_type_access(target_action_code text)
returns uuid language plpgsql security definer set search_path='' as $$
declare target_tenant_id uuid;
begin
  select membership.tenant_id into target_tenant_id from public.tenant_memberships membership
  where membership.user_id=auth.uid() and membership.status='active';
  if target_tenant_id is null
     or not private.can_access_w5b_asset_domain(target_tenant_id,'asset_types',target_action_code) then
    raise exception using errcode='42501',message='AUTHORIZATION_DENIED';
  end if;
  return target_tenant_id;
end $$;
revoke all on function private.assert_w5b_asset_type_access(text)
from public,anon,authenticated,service_role,cw_worker;
alter function private.assert_w5b_asset_type_access(text) owner to postgres;

create function private.execute_asset_type_command(
  target_action text,target_id uuid,expected_version bigint,
  target_name text,target_description text,target_fields jsonb,
  command_reason text,command_correlation_id uuid,command_idempotency_key text
)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  actor record; idem record; fingerprint bytea; current_record record;
  entity_id uuid:=coalesce(target_id,pg_catalog.gen_random_uuid());
  correlation_id uuid:=coalesce(command_correlation_id,pg_catalog.gen_random_uuid());
  command_name text; event_type text; event_action text;
  entity_version bigint; entity_status text; entity_name text;
  entity_revision integer; revision_created boolean:=false;
  definition jsonb; result jsonb;
begin
  if target_action not in ('create','update','inactivate','reactivate') then
    raise exception using errcode='22023',message='INVALID_ASSET_TYPE_COMMAND';
  end if;
  if command_reason is null or command_reason<>pg_catalog.btrim(command_reason)
     or pg_catalog.char_length(command_reason) not between 1 and 500 then
    raise exception using errcode='22023',message='INVALID_COMMAND_REASON';
  end if;
  if target_action in ('create','update')
     and (target_name is null or target_name<>pg_catalog.btrim(target_name)
       or pg_catalog.char_length(target_name) not between 1 and 160) then
    raise exception using errcode='22023',message='INVALID_ASSET_TYPE_NAME';
  end if;
  if target_action='create' and target_fields is null then
    raise exception using errcode='22023',message='INVALID_ASSET_SPECIFICATION_DEFINITION';
  end if;

  select * into actor from private.lock_authorization_actor('asset_types',target_action);
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(actor.actor_tenant_id::text||':asset_types',0)
  );
  command_name:='shared.'||target_action||'_asset_type';
  fingerprint:=private.semantic_fingerprint(pg_catalog.jsonb_strip_nulls(pg_catalog.jsonb_build_object(
    'action',target_action,'id',target_id,'expected_version',expected_version,
    'name',target_name,'description',target_description,'fields',target_fields)));
  select * into idem from private.acquire_command_idempotency(actor.actor_tenant_id,'application_user','user_command',
    command_name,command_idempotency_key,fingerprint,actor.actor_user_id,null,null);
  if idem.replayed then return idem.stored_result; end if;
  event_action:=case target_action when 'create' then 'created' when 'update' then 'updated'
    when 'inactivate' then 'inactivated' else 'reactivated' end;
  event_type:='shared.asset_type.'||event_action;

  if target_action='create' then
    definition:=pg_catalog.jsonb_build_object(
      'definition_schema_version',1,'asset_type_id',entity_id,'revision',1,'fields',target_fields);
    if not private.validate_asset_specification_definition(definition,entity_id,1) then
      raise exception using errcode='22023',message='INVALID_ASSET_SPECIFICATION_DEFINITION';
    end if;
    insert into public.asset_types(id,tenant_id,name,description,current_revision,created_by,updated_by)
    values(entity_id,actor.actor_tenant_id,target_name,target_description,1,actor.actor_user_id,actor.actor_user_id)
    returning version,status,name,current_revision
      into entity_version,entity_status,entity_name,entity_revision;
    insert into public.asset_type_revisions(
      tenant_id,asset_type_id,revision,definition_schema_version,specification_definition,created_by)
    values(actor.actor_tenant_id,entity_id,1,1,definition,actor.actor_user_id);
    revision_created:=true;
  elsif target_action='update' then
    if target_id is null or expected_version is null then
      raise exception using errcode='22023',message='INVALID_UPDATE_INPUT';
    end if;
    select asset_type.id,asset_type.status,asset_type.version,asset_type.current_revision,
      revision.specification_definition
    into current_record
    from public.asset_types asset_type
    join public.asset_type_revisions revision
      on revision.tenant_id=asset_type.tenant_id
     and revision.asset_type_id=asset_type.id
     and revision.revision=asset_type.current_revision
    where asset_type.tenant_id=actor.actor_tenant_id and asset_type.id=target_id
    for update of asset_type;
    if not found or current_record.version<>expected_version or current_record.status<>'ACTIVE' then
      raise exception using errcode='P0001',message='ASSET_TYPE_STATE_OR_VERSION_CONFLICT';
    end if;
    entity_revision:=current_record.current_revision;
    if target_fields is not null
       and target_fields is distinct from current_record.specification_definition->'fields' then
      entity_revision:=current_record.current_revision+1;
      definition:=pg_catalog.jsonb_build_object(
        'definition_schema_version',1,'asset_type_id',target_id,
        'revision',entity_revision,'fields',target_fields);
      if not private.validate_asset_specification_definition(definition,target_id,entity_revision) then
        raise exception using errcode='22023',message='INVALID_ASSET_SPECIFICATION_DEFINITION';
      end if;
      insert into public.asset_type_revisions(
        tenant_id,asset_type_id,revision,definition_schema_version,specification_definition,created_by)
      values(actor.actor_tenant_id,target_id,entity_revision,1,definition,actor.actor_user_id);
      revision_created:=true;
    end if;
    update public.asset_types
    set name=target_name,description=target_description,
      current_revision=entity_revision,updated_by=actor.actor_user_id
    where tenant_id=actor.actor_tenant_id and id=target_id and version=expected_version and status='ACTIVE'
    returning version,status,name,current_revision
      into entity_version,entity_status,entity_name,entity_revision;
    if not found then
      raise exception using errcode='P0001',message='ASSET_TYPE_STATE_OR_VERSION_CONFLICT';
    end if;
  else
    if target_id is null or expected_version is null then
      raise exception using errcode='22023',message='INVALID_STATUS_INPUT';
    end if;
    update public.asset_types
    set status=case target_action when 'inactivate' then 'INACTIVE' else 'ACTIVE' end,
      inactivated_at=case target_action when 'inactivate' then pg_catalog.statement_timestamp() else null end,
      updated_by=actor.actor_user_id
    where tenant_id=actor.actor_tenant_id and id=target_id and version=expected_version
      and status=case target_action when 'inactivate' then 'ACTIVE' else 'INACTIVE' end
    returning version,status,name,current_revision
      into entity_version,entity_status,entity_name,entity_revision;
    if not found then
      raise exception using errcode='P0001',message='ASSET_TYPE_STATE_OR_VERSION_CONFLICT';
    end if;
  end if;

  perform private.append_audit(actor.actor_tenant_id,'application_user',event_type,'asset_type',correlation_id,'user_command',
    actor.actor_user_id,null,entity_id,idem.acquired_command_id,null,1,command_reason,
    pg_catalog.jsonb_build_object('version',entity_version,'status',entity_status,
      'current_revision',entity_revision,'revision_created',revision_created));
  perform private.append_history(actor.actor_tenant_id,'asset_type',entity_id,event_type,'application_user',command_name,
    idem.acquired_command_id,correlation_id,'user_command',entity_version,null,1,actor.actor_user_id,null,null,
    pg_catalog.jsonb_build_object('name',entity_name,'status',entity_status,
      'current_revision',entity_revision,'revision_created',revision_created));
  perform private.enqueue_event(actor.actor_tenant_id,event_type,'application_user','user_command',idem.acquired_command_id,correlation_id,
    'asset_type',entity_id,1,entity_version,actor.actor_user_id,null,null,
    pg_catalog.jsonb_build_object('id',entity_id,'version',entity_version,'status',entity_status,
      'current_revision',entity_revision,'revision_created',revision_created),
    pg_catalog.jsonb_build_object('command',command_name));
  result:=pg_catalog.jsonb_build_object('id',entity_id,'version',entity_version,'status',entity_status,
    'current_revision',entity_revision,'command_correlation_id',correlation_id);
  perform private.complete_command_idempotency(idem.acquired_command_id,1,result);
  return result;
end $$;
revoke all on function private.execute_asset_type_command(text,uuid,bigint,text,text,jsonb,text,uuid,text)
from public,anon,authenticated,service_role,cw_worker;
alter function private.execute_asset_type_command(text,uuid,bigint,text,text,jsonb,text,uuid,text) owner to postgres;

create function public.create_asset_type(name text,description text,specification_fields jsonb,reason text,correlation_id uuid,idempotency_key text) returns jsonb
language sql security definer set search_path='' as $$ select private.execute_asset_type_command('create',null,null,name,description,specification_fields,reason,correlation_id,idempotency_key) $$;
create function public.update_asset_type(id uuid,expected_version bigint,name text,description text,specification_fields jsonb,reason text,correlation_id uuid,idempotency_key text) returns jsonb
language sql security definer set search_path='' as $$ select private.execute_asset_type_command('update',id,expected_version,name,description,specification_fields,reason,correlation_id,idempotency_key) $$;
create function public.inactivate_asset_type(id uuid,expected_version bigint,reason text,correlation_id uuid,idempotency_key text) returns jsonb
language sql security definer set search_path='' as $$ select private.execute_asset_type_command('inactivate',id,expected_version,null,null,null,reason,correlation_id,idempotency_key) $$;
create function public.reactivate_asset_type(id uuid,expected_version bigint,reason text,correlation_id uuid,idempotency_key text) returns jsonb
language sql security definer set search_path='' as $$ select private.execute_asset_type_command('reactivate',id,expected_version,null,null,null,reason,correlation_id,idempotency_key) $$;

create function public.list_asset_types(search_text text default null,status_filter text default null,result_limit integer default 50,result_offset integer default 0)
returns table(id uuid,name text,description text,status text,current_revision integer,version bigint,created_at timestamptz,updated_at timestamptz)
language plpgsql security definer set search_path='' as $$ declare t uuid; begin t:=private.assert_w5b_asset_type_access('read');
if result_limit not between 1 and 100 or result_offset<0 or (status_filter is not null and status_filter not in ('ACTIVE','INACTIVE')) then raise exception using errcode='22023',message='INVALID_QUERY_INPUT'; end if;
return query select x.id,x.name,x.description,x.status,x.current_revision,x.version,x.created_at,x.updated_at from public.asset_types x where x.tenant_id=t and (status_filter is null or x.status=status_filter) and (search_text is null or x.name ilike '%'||search_text||'%') order by pg_catalog.lower(x.name),x.id limit result_limit offset result_offset; end $$;
create function public.get_asset_type(target_id uuid)
returns table(id uuid,name text,description text,status text,current_revision integer,version bigint,created_at timestamptz,updated_at timestamptz,specification_definition jsonb,revisions jsonb)
language plpgsql security definer set search_path='' as $$ declare t uuid; begin t:=private.assert_w5b_asset_type_access('read');
return query select x.id,x.name,x.description,x.status,x.current_revision,x.version,x.created_at,x.updated_at,
  current_revision_row.specification_definition,
  coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'revision',r.revision,'definition_schema_version',r.definition_schema_version,
      'specification_definition',r.specification_definition,'created_at',r.created_at) order by r.revision)
    from public.asset_type_revisions r where r.tenant_id=x.tenant_id and r.asset_type_id=x.id),'[]'::jsonb)
from public.asset_types x
join public.asset_type_revisions current_revision_row
  on current_revision_row.tenant_id=x.tenant_id
 and current_revision_row.asset_type_id=x.id
 and current_revision_row.revision=x.current_revision
where x.tenant_id=t and x.id=target_id; end $$;
create function public.lookup_asset_types(search_text text default null,result_limit integer default 20)
returns table(id uuid,name text)
language plpgsql security definer set search_path='' as $$ declare t uuid; begin t:=private.assert_w5b_asset_type_access('lookup'); if result_limit not between 1 and 100 then raise exception using errcode='22023',message='INVALID_QUERY_INPUT'; end if; return query select x.id,x.name from public.asset_types x where x.tenant_id=t and x.status='ACTIVE' and (search_text is null or x.name ilike '%'||search_text||'%') order by pg_catalog.lower(x.name),x.id limit result_limit; end $$;

do $$ declare boundary record; begin
  for boundary in select p.oid from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname=any(array[
      'create_asset_type','update_asset_type','inactivate_asset_type','reactivate_asset_type',
      'list_asset_types','get_asset_type','lookup_asset_types'])
  loop execute pg_catalog.format('revoke all on function %s from public,anon,service_role,cw_worker',boundary.oid::pg_catalog.regprocedure); end loop;
end $$;

grant execute on function public.create_asset_type(text,text,jsonb,text,uuid,text) to authenticated;
grant execute on function public.update_asset_type(uuid,bigint,text,text,jsonb,text,uuid,text) to authenticated;
grant execute on function public.inactivate_asset_type(uuid,bigint,text,uuid,text) to authenticated;
grant execute on function public.reactivate_asset_type(uuid,bigint,text,uuid,text) to authenticated;
grant execute on function public.list_asset_types(text,text,integer,integer) to authenticated;
grant execute on function public.get_asset_type(uuid) to authenticated;
grant execute on function public.lookup_asset_types(text,integer) to authenticated;
