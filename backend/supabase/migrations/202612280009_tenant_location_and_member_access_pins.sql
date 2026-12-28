-- Tenant location metadata and protected per-member access PINs.
-- PIN verification requires an authenticated, active, entitled tenant membership.
begin;

alter table public.tenants
  add column location_type text not null default 'REGION'
    check (location_type in ('REGION','STATE')),
  add column region_or_state text;

update public.tenants
set region_or_state = region
where region_or_state is null and nullif(trim(region),'') is not null;

alter table public.tenant_member_records
  add column access_pin_hash text,
  add column pin_updated_at timestamptz;

-- Keep the hash out of direct PostgREST SELECT responses. Existing domain reads
-- continue to use their authorized RPCs, which return the public member shape.
revoke select on public.tenant_member_records from anon, authenticated;
grant select (
  id,tenant_id,member_code,display_name,linked_user_id,class_name,organization_name,
  class_leader_user_id,organization_head_user_id,status,profile,created_at,updated_at,pin_updated_at
) on public.tenant_member_records to authenticated;

create function public.phase1_set_member_access_pin(p_tenant uuid,p_member_id uuid,p_pin text default null)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_pin text;
  v_byte integer;
  v_i integer;
  v_attempt integer;
  v_hash text;
  v_old_hash text;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_tenant::text||':member-access-pin',0));
  select access_pin_hash into v_old_hash from public.tenant_member_records
    where tenant_id=p_tenant and id=p_member_id for update;
  if not found then raise exception using errcode='P0002',message='Active member was not found in this tenant'; end if;

  if p_pin is not null then
    if length(p_pin) not between 4 and 16 or p_pin !~ '^[A-Za-z0-9!@#$%&*+._-]+$'
       or p_pin !~ '[A-Za-z!@#$%&*+._-]' then
      raise exception using errcode='22023',message='PIN must be 4–16 letters, digits or supported symbols and include a letter or symbol';
    end if;
    v_pin:=p_pin;
    if v_old_hash is not null and extensions.crypt(v_pin,v_old_hash)=v_old_hash then
      raise exception using errcode='22023',message='New PIN must differ from the current PIN';
    end if;
    if exists(select 1 from public.tenant_member_records m
      where m.tenant_id=p_tenant and m.id<>p_member_id and m.access_pin_hash is not null
        and extensions.crypt(v_pin,m.access_pin_hash)=m.access_pin_hash) then
      raise exception using errcode='23505',message='That PIN is already assigned in this tenant';
    end if;
  else
    for v_attempt in 1..128 loop
      v_pin:='';
      for v_i in 1..8 loop
        v_byte:=get_byte(extensions.gen_random_bytes(1),0);
        if v_i=1 then
          v_pin:=chr(65+(v_byte%26));
        else
          v_pin:=v_pin||substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789-#@!$%*+', (v_byte%length('ABCDEFGHJKLMNPQRSTUVWXYZ23456789-#@!$%*+'))+1, 1);
        end if;
      end loop;
      exit when not exists(select 1 from public.tenant_member_records m
        where m.tenant_id=p_tenant and m.id<>p_member_id and m.access_pin_hash is not null
          and extensions.crypt(v_pin,m.access_pin_hash)=m.access_pin_hash);
      v_pin:=null;
    end loop;
    if v_pin is null then raise exception using errcode='40001',message='Could not issue a unique PIN after repeated attempts'; end if;
  end if;

  v_hash:=extensions.crypt(v_pin,extensions.gen_salt('bf',12));
  update public.tenant_member_records
    set access_pin_hash=v_hash,pin_updated_at=clock_timestamp(),updated_at=clock_timestamp()
    where tenant_id=p_tenant and id=p_member_id;
  insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,entity_id,details)
    values(p_tenant,auth.uid(),'member.access_pin_changed','tenant_member_records',p_member_id,
      jsonb_build_object('pinUpdatedAt',clock_timestamp()));
  return v_pin;
end $$;
revoke all on function public.phase1_set_member_access_pin(uuid,uuid,text) from public,anon,authenticated,service_role;

create function public.members_access_pin_set(p_tenant uuid,p_member_id uuid,p_pin text,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_replay jsonb; v_pin text; v_result jsonb;
begin
  perform public.phase1_authorize(p_tenant,array['administrator']);
  v_replay:=public.phase1_begin_operation(p_tenant,'member.pin.set:'||p_member_id::text,p_idempotency_key);
  if v_replay is not null then
    return jsonb_build_object('memberId',p_member_id,'accessPin',null,'accessPinAlreadyIssued',true);
  end if;
  v_pin:=public.phase1_set_member_access_pin(p_tenant,p_member_id,p_pin);
  v_result:=jsonb_build_object('memberId',p_member_id,'pinUpdatedAt',clock_timestamp());
  perform public.phase1_finish_operation(p_tenant,'member.pin.set:'||p_member_id::text,p_idempotency_key,v_result);
  return v_result||jsonb_build_object('accessPin',v_pin,'accessPinAlreadyIssued',false);
end $$;
revoke all on function public.members_access_pin_set(uuid,uuid,text,text) from public,anon,service_role;
grant execute on function public.members_access_pin_set(uuid,uuid,text,text) to authenticated;

create function public.members_create_with_access_pin(p_tenant uuid,p_input jsonb,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_replay jsonb; v_member jsonb; v_id uuid; v_pin text; v_saved jsonb;
begin
  perform public.phase1_authorize(p_tenant,array['administrator','steward']);
  v_replay:=public.phase1_begin_operation(p_tenant,'member.create_with_pin',p_idempotency_key);
  if v_replay is not null then
    return v_replay||jsonb_build_object('accessPin',null,'accessPinAlreadyIssued',true);
  end if;
  v_member:=public.members_create(p_tenant,p_input,p_idempotency_key);
  v_id:=(v_member->>'id')::uuid;
  v_pin:=public.phase1_set_member_access_pin(p_tenant,v_id,null);
  v_member:=v_member-'access_pin_hash';
  v_saved:=public.phase1_finish_operation(p_tenant,'member.create_with_pin',p_idempotency_key,v_member);
  return v_saved||jsonb_build_object('accessPin',v_pin,'accessPinAlreadyIssued',false);
end $$;
revoke all on function public.members_create_with_access_pin(uuid,jsonb,text) from public,anon,service_role;
grant execute on function public.members_create_with_access_pin(uuid,jsonb,text) to authenticated;

create function public.members_access_pin_verify(
  p_tenant uuid,p_member_id uuid,p_pin text,p_assignment_type text default null,p_scope_name text default null
) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_role text; v_hash text; v_ok boolean:=false;
begin
  v_role:=public.phase1_authorize(p_tenant);
  if p_pin is null or length(p_pin) not between 4 and 16 then return jsonb_build_object('verified',false); end if;
  if v_role='member' then
    select m.access_pin_hash into v_hash from public.tenant_member_records m
      where m.tenant_id=p_tenant and m.id=p_member_id and m.linked_user_id=auth.uid() and m.status='active';
    v_ok:=v_hash is not null and extensions.crypt(p_pin,v_hash)=v_hash;
  elsif v_role in ('class_leader','organizational_head') then
    if p_assignment_type is distinct from (case when v_role='class_leader' then 'class_leader' else 'organizational_head' end)
       or nullif(trim(coalesce(p_scope_name,'')),'') is null then return jsonb_build_object('verified',false); end if;
    select m.access_pin_hash into v_hash
      from public.governance_assignments g
      join public.tenant_member_records m on m.tenant_id=g.tenant_id and m.id=g.member_id
      where g.tenant_id=p_tenant and g.member_id=p_member_id and g.active
        and g.assignment_type=p_assignment_type and g.scope_name=trim(p_scope_name)
        and g.leader_user_id=auth.uid() and m.status='active';
    v_ok:=v_hash is not null and extensions.crypt(p_pin,v_hash)=v_hash;
  end if;
  return jsonb_build_object('verified',coalesce(v_ok,false));
end $$;
revoke all on function public.members_access_pin_verify(uuid,uuid,text,text,text) from public,anon,service_role;
grant execute on function public.members_access_pin_verify(uuid,uuid,text,text,text) to authenticated;

-- Gate verification needs no browser-supplied member ID: resolve the PIN only
-- within the authenticated user's membership and, for leaders, their exact
-- active governance assignment and selected scope.
create function public.tenant_verify_role_pin(p_tenant uuid,p_role text,p_pin text,p_scope_name text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_role text; v_verified boolean:=false;
begin
  v_role:=public.phase1_authorize(p_tenant);
  if p_pin is null or length(p_pin) not between 4 and 16 then
    return jsonb_build_object('verified',false);
  end if;
  if p_role='member' and v_role='member' then
    select exists(select 1 from public.tenant_member_records m
      where m.tenant_id=p_tenant and m.linked_user_id=auth.uid() and m.status='active'
        and m.access_pin_hash is not null and extensions.crypt(p_pin,m.access_pin_hash)=m.access_pin_hash)
      into v_verified;
  elsif p_role in ('class_leader','organizational_head') and v_role=p_role
        and nullif(trim(coalesce(p_scope_name,'')),'') is not null then
    select exists(select 1 from public.governance_assignments g
      join public.tenant_member_records m on m.tenant_id=g.tenant_id and m.id=g.member_id
      where g.tenant_id=p_tenant and g.assignment_type=p_role and g.scope_name=trim(p_scope_name)
        and g.leader_user_id=auth.uid() and g.active and m.status='active'
        and m.access_pin_hash is not null and extensions.crypt(p_pin,m.access_pin_hash)=m.access_pin_hash)
      into v_verified;
  end if;
  return jsonb_build_object('verified',v_verified);
end $$;
revoke all on function public.tenant_verify_role_pin(uuid,text,text,text) from public,anon,service_role;
grant execute on function public.tenant_verify_role_pin(uuid,text,text,text) to authenticated;

create function public.tenant_list_member_scopes(p_tenant uuid,p_assignment_type text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_role text; v_result jsonb;
begin
  v_role:=public.phase1_authorize(p_tenant);
  if p_assignment_type not in ('class_leader','organizational_head') then
    raise exception using errcode='22023',message='Unsupported leadership assignment type';
  end if;
  if v_role not in ('administrator','steward','minister',p_assignment_type) then
    raise exception using errcode='42501',message='Role cannot list this tenant scope';
  end if;
  select coalesce(jsonb_agg(scopes.scope_name order by scopes.scope_name),'[]'::jsonb) into v_result
    from (select distinct g.scope_name from public.governance_assignments g
      where g.tenant_id=p_tenant and g.assignment_type=p_assignment_type and g.active
        and (v_role in ('administrator','steward','minister') or g.leader_user_id=auth.uid())) scopes;
  return v_result;
end $$;
revoke all on function public.tenant_list_member_scopes(uuid,text) from public,anon,service_role;
grant execute on function public.tenant_list_member_scopes(uuid,text) to authenticated;

create function public.tenant_set_location(p_tenant uuid,p_location_type text,p_region_or_state text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_row public.tenants%rowtype;
begin
  perform public.phase1_authorize(p_tenant,array['administrator']);
  if p_location_type not in ('REGION','STATE') or length(trim(coalesce(p_region_or_state,''))) not between 1 and 120 then
    raise exception using errcode='22023',message='Choose REGION or STATE and enter the corresponding location';
  end if;
  update public.tenants set location_type=p_location_type,region_or_state=trim(p_region_or_state),
    region=trim(p_region_or_state),updated_at=clock_timestamp() where id=p_tenant returning * into strict v_row;
  return to_jsonb(v_row);
end $$;
revoke all on function public.tenant_set_location(uuid,text,text) from public,anon,service_role;
grant execute on function public.tenant_set_location(uuid,text,text) to authenticated;

-- Public member list and write RPCs must never return the stored PIN hash.
create or replace function public.members_list(p_tenant uuid,p_filters jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_result jsonb;
begin
 perform public.phase1_authorize(p_tenant);
 select coalesce(jsonb_agg(to_jsonb(m)-'access_pin_hash' order by m.display_name),'[]'::jsonb) into v_result
 from public.tenant_member_records m where m.tenant_id=p_tenant
  and public.phase1_can_see_member(p_tenant,m.id)
  and (nullif(p_filters->>'status','') is null or m.status::text=p_filters->>'status')
  and (nullif(p_filters->>'className','') is null or m.class_name=p_filters->>'className')
  and (nullif(p_filters->>'organizationName','') is null or m.organization_name=p_filters->>'organizationName')
  and (nullif(p_filters->>'search','') is null or m.display_name ilike '%'||trim(p_filters->>'search')||'%' or m.member_code ilike '%'||trim(p_filters->>'search')||'%');
 return v_result;
end $$;

create or replace function public.members_get(p_tenant uuid,p_member_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_row public.tenant_member_records%rowtype;
begin
 perform public.phase1_authorize(p_tenant);
 if not public.phase1_can_see_member(p_tenant,p_member_id) then raise exception using errcode='42501',message='Member is outside caller scope'; end if;
 select * into strict v_row from public.tenant_member_records where tenant_id=p_tenant and id=p_member_id;
 return to_jsonb(v_row)-'access_pin_hash';
end $$;

create or replace function public.members_create(p_tenant uuid,p_input jsonb,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_replay jsonb; v_row public.tenant_member_records%rowtype; v_code text; v_name text;
begin
 perform public.phase1_authorize(p_tenant,array['administrator','steward']);
 v_replay:=public.phase1_begin_operation(p_tenant,'member.create',p_idempotency_key); if v_replay is not null then return v_replay-'access_pin_hash'; end if;
 v_code:=upper(trim(coalesce(p_input->>'memberCode',''))); v_name:=trim(coalesce(p_input->>'displayName',p_input->>'name',''));
 if length(v_code) not between 1 and 80 or length(v_name) not between 1 and 200 then raise exception using errcode='22023',message='Member code and display name are required'; end if;
 if p_input ? 'tenantId' or p_input ? 'tenant_id' or p_input ? 'status' or p_input ? 'id' or p_input ? 'classLeaderUserId' or p_input ? 'organizationHeadUserId' then raise exception using errcode='22023',message='Tenant, status, ID and leadership assignments are server controlled'; end if;
 if p_input ? 'profile' and jsonb_typeof(p_input->'profile')<>'object' then raise exception using errcode='22023',message='Member profile must be a JSON object'; end if;
 if nullif(p_input->>'linkedUserId','') is not null and not exists(select 1 from public.tenant_memberships x where x.tenant_id=p_tenant and x.user_id=(p_input->>'linkedUserId')::uuid and x.enabled and not x.platform_suspended) then raise exception using errcode='22023',message='Linked user must have an active membership in this tenant'; end if;
 insert into public.tenant_member_records(tenant_id,member_code,display_name,linked_user_id,class_name,organization_name,profile)
 values(p_tenant,v_code,v_name,nullif(p_input->>'linkedUserId','')::uuid,nullif(trim(p_input->>'className'),''),nullif(trim(p_input->>'organizationName'),''),coalesce(p_input->'profile','{}'::jsonb)) returning * into v_row;
 insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,entity_id,details) values(p_tenant,auth.uid(),'member.created','tenant_member_records',v_row.id,jsonb_build_object('memberCode',v_code));
 return public.phase1_finish_operation(p_tenant,'member.create',p_idempotency_key,to_jsonb(v_row)-'access_pin_hash');
end $$;

create or replace function public.members_update(p_tenant uuid,p_member_id uuid,p_input jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_row public.tenant_member_records%rowtype;
begin
 perform public.phase1_authorize(p_tenant,array['administrator','steward']);
 if p_input ? 'tenantId' or p_input ? 'tenant_id' or p_input ? 'status' or p_input ? 'id' or p_input ? 'linkedUserId' or p_input ? 'linked_user_id' or p_input ? 'classLeaderUserId' or p_input ? 'organizationHeadUserId' or p_input ? 'access_pin_hash' then raise exception using errcode='22023',message='Tenant, status, ID, PIN and leadership assignments cannot be changed through members_update'; end if;
 select * into strict v_row from public.tenant_member_records where tenant_id=p_tenant and id=p_member_id for update;
 if p_input ? 'profile' and jsonb_typeof(p_input->'profile')<>'object' then raise exception using errcode='22023',message='Member profile must be a JSON object'; end if;
 if (p_input ? 'className' and nullif(trim(p_input->>'className'),'') is distinct from v_row.class_name) or (p_input ? 'organizationName' and nullif(trim(p_input->>'organizationName'),'') is distinct from v_row.organization_name) then
  if exists(select 1 from public.governance_assignments g where g.tenant_id=p_tenant and g.member_id=p_member_id and g.active) then raise exception using errcode='55000',message='Remove active leadership assignments before changing member class or organization'; end if;
 end if;
 update public.tenant_member_records set member_code=case when p_input ? 'memberCode' then upper(trim(p_input->>'memberCode')) else member_code end,
  display_name=case when p_input ? 'displayName' then trim(p_input->>'displayName') else display_name end,
  class_name=case when p_input ? 'className' then nullif(trim(p_input->>'className'),'') else class_name end,
  organization_name=case when p_input ? 'organizationName' then nullif(trim(p_input->>'organizationName'),'') else organization_name end,
  profile=case when p_input ? 'profile' then p_input->'profile' else profile end,updated_at=clock_timestamp()
 where tenant_id=p_tenant and id=p_member_id returning * into v_row;
 if length(trim(v_row.member_code)) not between 1 and 80 or length(trim(v_row.display_name)) not between 1 and 200 then raise exception using errcode='22023',message='Member code and display name are required'; end if;
 insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,entity_id) values(p_tenant,auth.uid(),'member.updated','tenant_member_records',p_member_id);
 return to_jsonb(v_row)-'access_pin_hash';
end $$;

create or replace function public.members_change_status(p_tenant uuid,p_member_id uuid,p_status public.member_status,p_reason text,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_replay jsonb; v_old public.member_status; v_row public.tenant_member_records%rowtype; v_result jsonb;
begin
 perform public.phase1_authorize(p_tenant,array['administrator','steward']);
 v_replay:=public.phase1_begin_operation(p_tenant,'member.status:'||p_member_id::text,p_idempotency_key); if v_replay is not null then return v_replay-'access_pin_hash'; end if;
 if length(trim(coalesce(p_reason,''))) not between 3 and 1000 then raise exception using errcode='22023',message='A status change reason between 3 and 1000 characters is required'; end if;
 select status into strict v_old from public.tenant_member_records where tenant_id=p_tenant and id=p_member_id for update;
 if v_old='deceased' and p_status<>'deceased' then raise exception using errcode='55000',message='Deceased status is terminal'; end if;
 if v_old='transferred' and p_status<>'transferred' then raise exception using errcode='55000',message='Transferred status is terminal'; end if;
 if v_old=p_status then raise exception using errcode='22023',message='Member already has the requested status'; end if;
 perform set_config('app.phase1_status_actor',auth.uid()::text,true);
 update public.tenant_member_records set status=p_status,updated_at=clock_timestamp() where tenant_id=p_tenant and id=p_member_id returning * into v_row;
 insert into public.tenant_member_status_history(tenant_id,member_id,prior_status,new_status,reason,actor_id,effective_at) values(p_tenant,p_member_id,v_old,p_status,trim(p_reason),auth.uid(),clock_timestamp());
 insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,entity_id,details) values(p_tenant,auth.uid(),'member.status_changed','tenant_member_records',p_member_id,jsonb_build_object('priorStatus',v_old,'newStatus',p_status,'reason',trim(p_reason)));
 v_result:=to_jsonb(v_row)-'access_pin_hash'; return public.phase1_finish_operation(p_tenant,'member.status:'||p_member_id::text,p_idempotency_key,v_result);
end $$;

commit;
