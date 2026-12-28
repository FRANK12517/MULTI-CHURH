-- Member, governance and tenant RPCs. Requires 202612280002_phase1_finance_rpcs.sql.
begin;

alter table public.tenant_member_status_history
  add column effective_at timestamptz not null default clock_timestamp();

create table public.governance_assignments (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete restrict,
  member_id uuid not null,
  assignment_type text not null check (assignment_type in ('class_leader','organizational_head')),
  leader_user_id uuid not null,
  scope_name text not null check (length(trim(scope_name)) between 1 and 160),
  responsibility text,
  active boolean not null default true,
  assigned_by uuid not null references auth.users(id) on delete restrict,
  assigned_at timestamptz not null default clock_timestamp(),
  removed_by uuid references auth.users(id) on delete restrict,
  removed_at timestamptz,
  removal_reason text,
  foreign key (tenant_id,member_id) references public.tenant_member_records(tenant_id,id) on delete restrict,
  foreign key (tenant_id,leader_user_id) references public.tenant_memberships(tenant_id,user_id) on delete restrict,
  check ((active and removed_by is null and removed_at is null) or (not active and removed_by is not null and removed_at is not null))
);
create unique index governance_one_active_assignment_uq
  on public.governance_assignments(tenant_id,member_id,assignment_type) where active;
create index governance_leader_scope_idx
  on public.governance_assignments(tenant_id,leader_user_id,assignment_type) where active;
alter table public.governance_assignments enable row level security;
revoke all on public.governance_assignments from anon,authenticated;
create policy governance_assignment_read on public.governance_assignments for select to authenticated using (
 tenant_id in (select public.current_tenant_ids())
 and public.phase1_can_access_tenant(tenant_id)
 and public.phase1_can_see_member(tenant_id,member_id)
);

create function public.phase1_guard_member_update()
returns trigger language plpgsql set search_path = '' as $$
begin
 if new.tenant_id is distinct from old.tenant_id then
   raise exception using errcode='55000',message='Member tenant assignment is immutable';
 end if;
 if new.status is distinct from old.status and current_setting('app.phase1_status_actor',true) is distinct from auth.uid()::text then
   raise exception using errcode='55000',message='Member status must be changed through members_change_status';
 end if;
 return new;
end $$;
create trigger tenant_member_update_guard before update on public.tenant_member_records
 for each row execute function public.phase1_guard_member_update();

create function public.phase1_guard_status_history()
returns trigger language plpgsql set search_path = '' as $$
begin
 raise exception using errcode='55000',message='Member status history is append-only';
end $$;
create trigger tenant_member_status_history_immutable before update or delete on public.tenant_member_status_history
 for each row execute function public.phase1_guard_status_history();

create function public.members_list(p_tenant uuid,p_filters jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_result jsonb;
begin
 perform public.phase1_authorize(p_tenant);
 select coalesce(jsonb_agg(to_jsonb(m) order by m.display_name),'[]'::jsonb) into v_result
 from public.tenant_member_records m where m.tenant_id=p_tenant
  and public.phase1_can_see_member(p_tenant,m.id)
  and (nullif(p_filters->>'status','') is null or m.status::text=p_filters->>'status')
  and (nullif(p_filters->>'className','') is null or m.class_name=p_filters->>'className')
  and (nullif(p_filters->>'organizationName','') is null or m.organization_name=p_filters->>'organizationName')
  and (nullif(p_filters->>'search','') is null or m.display_name ilike '%'||trim(p_filters->>'search')||'%' or m.member_code ilike '%'||trim(p_filters->>'search')||'%');
 return v_result;
end $$;

create function public.members_get(p_tenant uuid,p_member_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_row public.tenant_member_records%rowtype;
begin
 perform public.phase1_authorize(p_tenant);
 if not public.phase1_can_see_member(p_tenant,p_member_id) then raise exception using errcode='42501',message='Member is outside caller scope'; end if;
 select * into strict v_row from public.tenant_member_records where tenant_id=p_tenant and id=p_member_id;
 return to_jsonb(v_row);
end $$;

create function public.members_create(p_tenant uuid,p_input jsonb,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_replay jsonb; v_row public.tenant_member_records%rowtype; v_result jsonb; v_code text; v_name text;
begin
 perform public.phase1_authorize(p_tenant,array['administrator','steward']);
 v_replay:=public.phase1_begin_operation(p_tenant,'member.create',p_idempotency_key); if v_replay is not null then return v_replay; end if;
 v_code:=upper(trim(coalesce(p_input->>'memberCode',''))); v_name:=trim(coalesce(p_input->>'displayName',p_input->>'name',''));
 if length(v_code) not between 1 and 80 or length(v_name) not between 1 and 200 then raise exception using errcode='22023',message='Member code and display name are required'; end if;
 if p_input ? 'tenantId' or p_input ? 'tenant_id' or p_input ? 'status' or p_input ? 'id' or p_input ? 'classLeaderUserId' or p_input ? 'organizationHeadUserId' then raise exception using errcode='22023',message='Tenant, status, ID and leadership assignments are server controlled'; end if;
 if p_input ? 'profile' and jsonb_typeof(p_input->'profile')<>'object' then raise exception using errcode='22023',message='Member profile must be a JSON object'; end if;
 if nullif(p_input->>'linkedUserId','') is not null and not exists(select 1 from public.tenant_memberships x where x.tenant_id=p_tenant and x.user_id=(p_input->>'linkedUserId')::uuid and x.enabled and not x.platform_suspended) then
  raise exception using errcode='22023',message='Linked user must have an active membership in this tenant';
 end if;
 insert into public.tenant_member_records(tenant_id,member_code,display_name,linked_user_id,class_name,organization_name,profile)
 values(p_tenant,v_code,v_name,nullif(p_input->>'linkedUserId','')::uuid,nullif(trim(p_input->>'className'),''),nullif(trim(p_input->>'organizationName'),''),coalesce(p_input->'profile','{}'::jsonb))
 returning * into v_row;
 insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,entity_id,details)
 values(p_tenant,auth.uid(),'member.created','tenant_member_records',v_row.id,jsonb_build_object('memberCode',v_code));
 v_result:=to_jsonb(v_row); return public.phase1_finish_operation(p_tenant,'member.create',p_idempotency_key,v_result);
end $$;

create function public.members_update(p_tenant uuid,p_member_id uuid,p_input jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_row public.tenant_member_records%rowtype;
begin
 perform public.phase1_authorize(p_tenant,array['administrator','steward']);
 if p_input ? 'tenantId' or p_input ? 'tenant_id' or p_input ? 'status' or p_input ? 'id' or p_input ? 'linkedUserId' or p_input ? 'linked_user_id' or p_input ? 'classLeaderUserId' or p_input ? 'organizationHeadUserId' then
  raise exception using errcode='22023',message='Tenant, status, ID and leadership assignments cannot be changed through members_update';
 end if;
 select * into strict v_row from public.tenant_member_records where tenant_id=p_tenant and id=p_member_id for update;
 if p_input ? 'profile' and jsonb_typeof(p_input->'profile')<>'object' then raise exception using errcode='22023',message='Member profile must be a JSON object'; end if;
 if (p_input ? 'className' and nullif(trim(p_input->>'className'),'') is distinct from v_row.class_name)
    or (p_input ? 'organizationName' and nullif(trim(p_input->>'organizationName'),'') is distinct from v_row.organization_name) then
  if exists(select 1 from public.governance_assignments g where g.tenant_id=p_tenant and g.member_id=p_member_id and g.active) then
   raise exception using errcode='55000',message='Remove active leadership assignments before changing member class or organization';
  end if;
 end if;
 update public.tenant_member_records set
  member_code=case when p_input ? 'memberCode' then upper(trim(p_input->>'memberCode')) else member_code end,
  display_name=case when p_input ? 'displayName' then trim(p_input->>'displayName') else display_name end,
  class_name=case when p_input ? 'className' then nullif(trim(p_input->>'className'),'') else class_name end,
  organization_name=case when p_input ? 'organizationName' then nullif(trim(p_input->>'organizationName'),'') else organization_name end,
  profile=case when p_input ? 'profile' then p_input->'profile' else profile end,
  updated_at=clock_timestamp()
 where tenant_id=p_tenant and id=p_member_id returning * into v_row;
 if length(trim(v_row.member_code)) not between 1 and 80 or length(trim(v_row.display_name)) not between 1 and 200 then raise exception using errcode='22023',message='Member code and display name are required'; end if;
 insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,entity_id)
 values(p_tenant,auth.uid(),'member.updated','tenant_member_records',p_member_id);
 return to_jsonb(v_row);
end $$;

create function public.members_change_status(p_tenant uuid,p_member_id uuid,p_status public.member_status,p_reason text,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_replay jsonb; v_old public.member_status; v_row public.tenant_member_records%rowtype; v_result jsonb;
begin
 perform public.phase1_authorize(p_tenant,array['administrator','steward']);
 v_replay:=public.phase1_begin_operation(p_tenant,'member.status:'||p_member_id::text,p_idempotency_key); if v_replay is not null then return v_replay; end if;
 if length(trim(coalesce(p_reason,''))) not between 3 and 1000 then raise exception using errcode='22023',message='A status change reason between 3 and 1000 characters is required'; end if;
 select status into strict v_old from public.tenant_member_records where tenant_id=p_tenant and id=p_member_id for update;
 if v_old='deceased' and p_status<>'deceased' then raise exception using errcode='55000',message='Deceased status is terminal'; end if;
 if v_old='transferred' and p_status<>'transferred' then raise exception using errcode='55000',message='Transferred status is terminal'; end if;
 if v_old=p_status then raise exception using errcode='22023',message='Member already has the requested status'; end if;
 perform set_config('app.phase1_status_actor',auth.uid()::text,true);
 update public.tenant_member_records set status=p_status,updated_at=clock_timestamp() where tenant_id=p_tenant and id=p_member_id returning * into v_row;
 insert into public.tenant_member_status_history(tenant_id,member_id,prior_status,new_status,reason,actor_id,effective_at)
 values(p_tenant,p_member_id,v_old,p_status,trim(p_reason),auth.uid(),clock_timestamp());
 insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,entity_id,details)
 values(p_tenant,auth.uid(),'member.status_changed','tenant_member_records',p_member_id,jsonb_build_object('priorStatus',v_old,'newStatus',p_status,'reason',trim(p_reason)));
 v_result:=to_jsonb(v_row); return public.phase1_finish_operation(p_tenant,'member.status:'||p_member_id::text,p_idempotency_key,v_result);
end $$;

create function public.members_status_history(p_tenant uuid,p_member_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_role text; v_result jsonb;
begin
 v_role:=public.phase1_authorize(p_tenant);
 if v_role not in ('administrator','steward','minister') then raise exception using errcode='42501',message='Member status history is protected from this role'; end if;
 select coalesce(jsonb_agg(to_jsonb(h) order by h.effective_at desc),'[]'::jsonb) into v_result
 from public.tenant_member_status_history h where h.tenant_id=p_tenant and h.member_id=p_member_id;
 return v_result;
end $$;

create function public.governance_list_assignments(p_tenant uuid,p_filters jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_result jsonb;
begin
 perform public.phase1_authorize(p_tenant);
 select coalesce(jsonb_agg(to_jsonb(g) order by g.assigned_at desc),'[]'::jsonb) into v_result
 from public.governance_assignments g where g.tenant_id=p_tenant
  and public.phase1_can_see_member(p_tenant,g.member_id)
  and (coalesce((p_filters->>'activeOnly')::boolean,false)=false or g.active)
  and (nullif(p_filters->>'memberId','') is null or g.member_id=(p_filters->>'memberId')::uuid)
  and (nullif(p_filters->>'assignmentType','') is null or g.assignment_type=p_filters->>'assignmentType');
 return v_result;
end $$;

create function public.governance_assign(p_tenant uuid,p_input jsonb,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_replay jsonb; v_member public.tenant_member_records%rowtype; v_assignment public.governance_assignments%rowtype; v_kind text; v_leader uuid; v_scope text; v_required_role text; v_result jsonb;
begin
 perform public.phase1_authorize(p_tenant,array['administrator','steward']);
 v_replay:=public.phase1_begin_operation(p_tenant,'governance.assign',p_idempotency_key); if v_replay is not null then return v_replay; end if;
 v_kind:=p_input->>'assignmentType'; v_leader:=(p_input->>'leaderUserId')::uuid;
 if v_kind not in ('class_leader','organizational_head') then raise exception using errcode='22023',message='Unsupported leadership assignment type'; end if;
 select * into strict v_member from public.tenant_member_records where tenant_id=p_tenant and id=(p_input->>'memberId')::uuid for update;
 if v_member.status<>'active' then raise exception using errcode='22023',message='Leadership can only be assigned to active members'; end if;
 if v_kind='class_leader' then v_scope:=v_member.class_name; v_required_role:='class_leader'; else v_scope:=v_member.organization_name; v_required_role:='organizational_head'; end if;
 if nullif(trim(v_scope),'') is null then raise exception using errcode='22023',message='Member must have a class or organization before leadership can be assigned'; end if;
 if not exists(select 1 from public.tenant_memberships m where m.tenant_id=p_tenant and m.user_id=v_leader and m.role::text=v_required_role and m.enabled and not m.platform_suspended) then
  raise exception using errcode='42501',message='Leader must hold the matching active role in this tenant';
 end if;
 insert into public.governance_assignments(tenant_id,member_id,assignment_type,leader_user_id,scope_name,responsibility,assigned_by)
 values(p_tenant,v_member.id,v_kind,v_leader,trim(v_scope),nullif(trim(p_input->>'responsibility'),''),auth.uid()) returning * into v_assignment;
 if v_kind='class_leader' then update public.tenant_member_records set class_leader_user_id=v_leader,updated_at=clock_timestamp() where tenant_id=p_tenant and id=v_member.id;
 else update public.tenant_member_records set organization_head_user_id=v_leader,updated_at=clock_timestamp() where tenant_id=p_tenant and id=v_member.id; end if;
 insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,entity_id,details)
 values(p_tenant,auth.uid(),'governance.assigned','governance_assignments',v_assignment.id,jsonb_build_object('memberId',v_member.id,'assignmentType',v_kind,'leaderUserId',v_leader,'scopeName',v_scope));
 v_result:=to_jsonb(v_assignment); return public.phase1_finish_operation(p_tenant,'governance.assign',p_idempotency_key,v_result);
end $$;

create function public.governance_remove_assignment(p_tenant uuid,p_assignment_id uuid,p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_assignment public.governance_assignments%rowtype;
begin
 perform public.phase1_authorize(p_tenant,array['administrator','steward']);
 if length(trim(coalesce(p_reason,''))) not between 3 and 1000 then raise exception using errcode='22023',message='A removal reason is required'; end if;
 select * into strict v_assignment from public.governance_assignments where tenant_id=p_tenant and id=p_assignment_id and active for update;
 update public.governance_assignments set active=false,removed_by=auth.uid(),removed_at=clock_timestamp(),removal_reason=trim(p_reason)
  where tenant_id=p_tenant and id=p_assignment_id returning * into v_assignment;
 if v_assignment.assignment_type='class_leader' then update public.tenant_member_records set class_leader_user_id=null,updated_at=clock_timestamp() where tenant_id=p_tenant and id=v_assignment.member_id and class_leader_user_id=v_assignment.leader_user_id;
 else update public.tenant_member_records set organization_head_user_id=null,updated_at=clock_timestamp() where tenant_id=p_tenant and id=v_assignment.member_id and organization_head_user_id=v_assignment.leader_user_id; end if;
 insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,entity_id,details)
 values(p_tenant,auth.uid(),'governance.assignment_removed','governance_assignments',v_assignment.id,jsonb_build_object('reason',trim(p_reason),'memberId',v_assignment.member_id));
 return to_jsonb(v_assignment);
end $$;

create function public.governance_audit_history(p_tenant uuid,p_filters jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_role text; v_result jsonb;
begin
 v_role:=public.phase1_authorize(p_tenant);
 if v_role not in ('administrator','steward','minister') then raise exception using errcode='42501',message='Governance audit history is restricted'; end if;
 select coalesce(jsonb_agg(to_jsonb(a) order by a.occurred_at desc),'[]'::jsonb) into v_result
 from public.finance_audit_events a where a.tenant_id=p_tenant and a.entity_type in ('governance_assignments','tenant_member_records')
  and (nullif(p_filters->>'entityId','') is null or a.entity_id=(p_filters->>'entityId')::uuid)
  and (nullif(p_filters->>'action','') is null or a.action=p_filters->>'action');
 return v_result;
end $$;

create function public.tenant_current(p_tenant uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_row public.tenants%rowtype;
begin
 perform public.phase1_authorize(p_tenant);
 select * into strict v_row from public.tenants where id=p_tenant;
 return to_jsonb(v_row);
end $$;

create function public.tenant_update_profile(p_tenant uuid,p_input jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_row public.tenants%rowtype;
begin
 perform public.phase1_authorize(p_tenant,array['administrator']);
 if p_input ? 'id' or p_input ? 'tenantId' or p_input ? 'tenant_id' or p_input ? 'activation' or p_input ? 'access_lock' then
  raise exception using errcode='22023',message='Tenant identity and access controls cannot be changed through profile update';
 end if;
 update public.tenants set
  society_name=case when p_input ? 'societyName' then trim(p_input->>'societyName') else society_name end,
  diocese=case when p_input ? 'diocese' then trim(p_input->>'diocese') else diocese end,
  circuit=case when p_input ? 'circuit' then nullif(trim(p_input->>'circuit'),'') else circuit end,
  town=case when p_input ? 'town' then nullif(trim(p_input->>'town'),'') else town end,
  region=case when p_input ? 'region' then nullif(trim(p_input->>'region'),'') else region end,
  updated_at=clock_timestamp()
 where id=p_tenant returning * into strict v_row;
 insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,entity_id)
 values(p_tenant,auth.uid(),'tenant.profile_updated','tenants',p_tenant);
 return to_jsonb(v_row);
end $$;

create function public.subscription_history(p_tenant uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_result jsonb; v_entitlement jsonb;
begin
 perform public.phase1_authorize(p_tenant);
 select to_jsonb(e) into v_entitlement from public.current_tenant_entitlement(p_tenant) e;
 select jsonb_build_object('current',v_entitlement,'extensions',coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc),'[]'::jsonb)) into v_result
 from public.subscription_extensions x where x.tenant_id=p_tenant;
 return coalesce(v_result,jsonb_build_object('current',v_entitlement,'extensions','[]'::jsonb));
end $$;

do $$
declare f record;
begin
 for f in select p.proname,pg_get_function_identity_arguments(p.oid) args
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname in (
   'members_list','members_get','members_create','members_update','members_change_status','members_status_history',
   'governance_list_assignments','governance_assign','governance_remove_assignment','governance_audit_history',
   'tenant_current','tenant_update_profile','subscription_history')
 loop
  execute format('revoke all on function public.%I(%s) from public,anon',f.proname,f.args);
  execute format('grant execute on function public.%I(%s) to authenticated',f.proname,f.args);
 end loop;
end $$;

revoke all on function public.phase1_guard_member_update() from public,anon,authenticated;
revoke all on function public.phase1_guard_status_history() from public,anon,authenticated;

commit;
