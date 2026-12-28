-- Phase 1 financial transactions. Apply after 202612280001_phase1_domain_tables.sql.
-- Every SECURITY DEFINER entry point re-resolves auth.uid(), tenant membership,
-- suspension, entitlement and role. No browser table write grants are added.
begin;

create table public.finance_revenue_analysis (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  payment_id uuid not null,
  analysis_kind text not null check (analysis_kind = 'tithe'),
  created_at timestamptz not null default clock_timestamp(),
  foreign key (tenant_id,payment_id) references public.finance_payments(tenant_id,id) on delete restrict,
  unique (tenant_id,payment_id),
  unique (tenant_id,id)
);
create index finance_revenue_analysis_date_idx on public.finance_revenue_analysis(tenant_id,created_at desc);
create unique index finance_payment_external_reference_uq
  on public.finance_payments(tenant_id,lower(channel),lower(reference)) where nullif(trim(reference),'') is not null;
create unique index finance_setup_member_obligation_uq
  on public.member_obligations(tenant_id,setup_id,member_id,coalesce(due_on,date '0001-01-01')) where setup_id is not null;
create unique index finance_allocation_once_uq
  on public.finance_payment_allocations(tenant_id,payment_id,obligation_id);

create table public.funeral_payment_allocations (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  payment_id uuid not null,
  funeral_obligation_id uuid not null,
  amount_minor bigint not null check (amount_minor > 0),
  currency_code char(3) not null check(currency_code ~ '^[A-Z]{3}$'),
  currency_exponent smallint not null check(currency_exponent between 0 and 4),
  allocated_by uuid not null references auth.users(id) on delete restrict,
  allocated_at timestamptz not null default clock_timestamp(),
  foreign key (tenant_id,payment_id) references public.finance_payments(tenant_id,id) on delete restrict,
  foreign key (tenant_id,funeral_obligation_id) references public.funeral_obligations(tenant_id,id) on delete restrict,
  unique (tenant_id,payment_id,funeral_obligation_id)
);
create index funeral_allocations_obligation_idx on public.funeral_payment_allocations(tenant_id,funeral_obligation_id);
alter table public.finance_revenue_analysis enable row level security;
alter table public.funeral_payment_allocations enable row level security;
revoke all on public.finance_revenue_analysis,public.funeral_payment_allocations from anon,authenticated;

create function public.phase1_authorize(p_tenant uuid,p_roles text[] default null)
returns text language plpgsql stable security definer set search_path = '' as $$
declare v_role text; v_entitled boolean;
begin
  if auth.uid() is null then raise exception using errcode='28000',message='Authentication required'; end if;
  select m.role::text into v_role from public.tenant_memberships m
   where m.tenant_id=p_tenant and m.user_id=auth.uid() and m.enabled and not m.platform_suspended;
  if v_role is null then raise exception using errcode='42501',message='Active, unsuspended tenant membership required'; end if;
  select e.allowed into v_entitled from public.current_tenant_entitlement(p_tenant) e;
  if coalesce(v_entitled,false) is not true then raise exception using errcode='42501',message='Tenant subscription does not permit access'; end if;
  if p_roles is not null and not (v_role=any(p_roles)) then raise exception using errcode='42501',message='This tenant role cannot perform the requested operation'; end if;
  return v_role;
end $$;

-- PostgreSQL grants EXECUTE on new functions to PUBLIC by default. Close the
-- helper immediately so only its owner and authorized SECURITY DEFINER callers
-- can invoke it; client RPCs perform their own authorization before calling.
revoke all on function public.phase1_authorize(uuid,text[]) from public,anon,authenticated,service_role;

create function public.phase1_can_see_member(p_tenant uuid,p_member uuid)
returns boolean language sql stable security definer set search_path = '' as $$
 select coalesce((select e.allowed from public.current_tenant_entitlement(p_tenant) e),false) and exists(
   select 1 from public.tenant_member_records x
   left join public.tenant_memberships m on m.tenant_id=x.tenant_id and m.user_id=auth.uid() and m.enabled and not m.platform_suspended
   where x.tenant_id=p_tenant and x.id=p_member and m.user_id is not null and (
     m.role in ('administrator','steward','minister') or x.linked_user_id=auth.uid()
     or (m.role='class_leader' and x.class_leader_user_id=auth.uid())
     or (m.role='organizational_head' and x.organization_head_user_id=auth.uid())
   )
 )
$$;

create function public.phase1_begin_operation(p_tenant uuid,p_operation text,p_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_saved jsonb; v_actor uuid:=auth.uid(); v_owner uuid;
begin
  if v_actor is null then raise exception using errcode='28000',message='Authentication required'; end if;
  if p_key is null or length(p_key) not between 12 and 200 then raise exception using errcode='22023',message='Valid idempotency key required'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_tenant::text||':'||p_operation||':'||p_key,0));
  select actor_id,response into v_owner,v_saved from public.finance_operation_keys
   where tenant_id=p_tenant and operation=p_operation and idempotency_key=p_key;
  if found then
    if v_owner<>v_actor then raise exception using errcode='42501',message='Idempotency key belongs to another actor'; end if;
    if v_saved is null then raise exception using errcode='40001',message='Matching operation is still in progress'; end if;
    return v_saved;
  end if;
  insert into public.finance_operation_keys(tenant_id,operation,idempotency_key,actor_id)
   values(p_tenant,p_operation,p_key,v_actor);
  return null;
end $$;

create function public.phase1_finish_operation(p_tenant uuid,p_operation text,p_key text,p_result jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  update public.finance_operation_keys set response=p_result
   where tenant_id=p_tenant and operation=p_operation and idempotency_key=p_key and actor_id=auth.uid();
  if not found then raise exception using errcode='40001',message='Could not persist idempotency result'; end if;
  return p_result;
end $$;

create function public.phase1_issue_receipt(p_tenant uuid,p_payment uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_payment public.finance_payments%rowtype; v_member public.tenant_member_records%rowtype; v_receipt public.finance_receipts%rowtype;
begin
  select * into strict v_payment from public.finance_payments where tenant_id=p_tenant and id=p_payment;
  if v_payment.status<>'approved' then raise exception using errcode='22023',message='Receipt requires an approved payment'; end if;
  select * into strict v_member from public.tenant_member_records where tenant_id=p_tenant and id=v_payment.member_id;
  insert into public.finance_receipts(tenant_id,payment_id,receipt_number,snapshot,issued_by)
   values(p_tenant,p_payment,'R-'||to_char(v_payment.received_at at time zone 'UTC','YYYYMMDD')||'-'||upper(substr(replace(p_payment.id::text,'-',''),1,12)),
    jsonb_build_object('paymentId',v_payment.id,'memberId',v_member.id,'memberCode',v_member.member_code,'memberName',v_member.display_name,
      'amountMinor',v_payment.amount_minor,'currencyCode',v_payment.currency_code,'currencyExponent',v_payment.currency_exponent,
      'channel',v_payment.channel,'reference',v_payment.reference,'receivedAt',v_payment.received_at),auth.uid())
   on conflict (tenant_id,payment_id) do nothing;
  select * into strict v_receipt from public.finance_receipts where tenant_id=p_tenant and payment_id=p_payment;
  return to_jsonb(v_receipt);
end $$;

create function public.finance_get_currency_settings(p_tenant uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_role text; v_row public.tenant_currency_settings%rowtype;
begin
  v_role:=public.phase1_authorize(p_tenant);
  if v_role='class_leader' or v_role='organizational_head' then raise exception using errcode='42501',message='Finance access required'; end if;
  select * into v_row from public.tenant_currency_settings where tenant_id=p_tenant;
  if not found then return jsonb_build_object('currencyCode','GHS','minorUnitExponent',2,'locale','en-GH','effectiveAt',null); end if;
  return jsonb_build_object('currencyCode',trim(v_row.currency_code),'minorUnitExponent',v_row.minor_unit_exponent,'locale',v_row.locale,'effectiveAt',v_row.effective_at);
end $$;

create function public.finance_set_currency_settings(p_tenant uuid,p_input jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_role text; v_code text; v_exp integer; v_locale text; v_row public.tenant_currency_settings%rowtype;
begin
  v_role:=public.phase1_authorize(p_tenant,array['administrator','steward']);
  v_code:=upper(trim(coalesce(p_input->>'currencyCode',''))); v_locale:=coalesce(nullif(trim(p_input->>'locale'),''),'en-GH');
  if v_code !~ '^[A-Z]{3}$' or coalesce(p_input->>'minorUnitExponent','') !~ '^[0-4]$' then raise exception using errcode='22023',message='Currency code and integer minor unit exponent are invalid'; end if;
  v_exp:=(p_input->>'minorUnitExponent')::integer;
  insert into public.tenant_currency_settings(tenant_id,currency_code,minor_unit_exponent,locale,effective_at,updated_by)
   values(p_tenant,v_code,v_exp,v_locale,clock_timestamp(),auth.uid())
  on conflict(tenant_id) do update set currency_code=excluded.currency_code,minor_unit_exponent=excluded.minor_unit_exponent,
   locale=excluded.locale,effective_at=clock_timestamp(),updated_by=auth.uid(),updated_at=clock_timestamp()
  returning * into v_row;
  insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,details)
   values(p_tenant,auth.uid(),'currency.updated','tenant_currency_settings',jsonb_build_object('currencyCode',v_code,'minorUnitExponent',v_exp));
  return jsonb_build_object('currencyCode',trim(v_row.currency_code),'minorUnitExponent',v_row.minor_unit_exponent,'locale',v_row.locale,'effectiveAt',v_row.effective_at);
end $$;

create function public.finance_list_members(p_tenant uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_role text; v_result jsonb;
begin
  v_role:=public.phase1_authorize(p_tenant);
  select coalesce(jsonb_agg(to_jsonb(x) order by x.display_name),'[]'::jsonb) into v_result
   from public.tenant_member_records x where x.tenant_id=p_tenant and public.phase1_can_see_member(p_tenant,x.id);
  return v_result;
end $$;

create function public.finance_list_records(p_tenant uuid,p_filters jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_role text; v_result jsonb;
begin
 v_role:=public.phase1_authorize(p_tenant);
 select coalesce(jsonb_agg(jsonb_build_object('payment',to_jsonb(p),'allocations',coalesce(a.rows,'[]'::jsonb),'revenueAnalysis',to_jsonb(r)) order by p.received_at desc),'[]'::jsonb)
 into v_result from public.finance_payments p
 left join lateral (select jsonb_agg(to_jsonb(x) order by x.allocated_at) rows from public.finance_payment_allocations x where x.tenant_id=p.tenant_id and x.payment_id=p.id) a on true
 left join public.finance_revenue_analysis r on r.tenant_id=p.tenant_id and r.payment_id=p.id
 where p.tenant_id=p_tenant and public.phase1_can_see_member(p_tenant,p.member_id)
   and (nullif(p_filters->>'memberId','') is null or p.member_id=(p_filters->>'memberId')::uuid)
   and (nullif(p_filters->>'status','') is null or p.status::text=p_filters->>'status')
   and (nullif(p_filters->>'from','') is null or p.received_at >= (p_filters->>'from')::timestamptz)
   and (nullif(p_filters->>'to','') is null or p.received_at < (p_filters->>'to')::timestamptz + interval '1 day');
 return v_result;
end $$;

create function public.finance_submit_payment(p_tenant uuid,p_input jsonb,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_role text; v_replay jsonb; v_currency public.tenant_currency_settings%rowtype; v_member public.tenant_member_records%rowtype; v_payment public.finance_payments%rowtype; v_result jsonb; v_amount bigint; v_kind text;
begin
 v_role:=public.phase1_authorize(p_tenant,array['administrator','steward','class_leader','organizational_head','member']);
 v_replay:=public.phase1_begin_operation(p_tenant,'payment.submit',p_idempotency_key); if v_replay is not null then return v_replay; end if;
 if coalesce(p_input->>'amountMinor','') !~ '^[1-9][0-9]{0,17}$' then raise exception using errcode='22023',message='amountMinor must be a positive integer'; end if;
 v_amount:=(p_input->>'amountMinor')::bigint; v_kind:=lower(coalesce(p_input->>'kind',p_input->>'category','giving'));
 select * into strict v_member from public.tenant_member_records where tenant_id=p_tenant and id=(p_input->>'memberId')::uuid for share;
 if v_member.status<>'active' then raise exception using errcode='22023',message='Payments cannot be submitted for an inactive member'; end if;
 if v_role='member' and v_member.linked_user_id is distinct from auth.uid() then raise exception using errcode='42501',message='Members may submit only their own payments'; end if;
 if v_role='class_leader' and v_member.class_leader_user_id is distinct from auth.uid() then raise exception using errcode='42501',message='Class Leaders may submit only for members assigned to their class'; end if;
 if v_role='organizational_head' and v_member.organization_head_user_id is distinct from auth.uid() then raise exception using errcode='42501',message='Organizational Heads may submit only for members assigned to their organization'; end if;
 select * into v_currency from public.tenant_currency_settings where tenant_id=p_tenant;
 if not found then v_currency.currency_code:='GHS'; v_currency.minor_unit_exponent:=2; end if;
 if p_input ? 'currencyCode' and upper(p_input->>'currencyCode')<>trim(v_currency.currency_code) then raise exception using errcode='22023',message='Payment currency must match current tenant currency'; end if;
 insert into public.finance_payments(tenant_id,member_id,amount_minor,currency_code,currency_exponent,received_at,channel,reference,note,status,actor_id)
 values(p_tenant,v_member.id,v_amount,trim(v_currency.currency_code),v_currency.minor_unit_exponent,coalesce(nullif(p_input->>'receivedAt','')::timestamptz,clock_timestamp()),
  coalesce(nullif(trim(p_input->>'channel'),''),'other'),nullif(trim(p_input->>'reference'),''),nullif(trim(p_input->>'note'),''),
  case when v_role in ('administrator','steward') then 'approved'::public.finance_payment_status else 'pending_review'::public.finance_payment_status end,auth.uid()) returning * into v_payment;
 if v_kind='tithe' then insert into public.finance_revenue_analysis(tenant_id,payment_id,analysis_kind) values(p_tenant,v_payment.id,'tithe'); end if;
 if v_payment.status='approved' then perform public.phase1_issue_receipt(p_tenant,v_payment.id); end if;
 insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,entity_id,details)
 values(p_tenant,auth.uid(),'payment.submitted','finance_payments',v_payment.id,jsonb_build_object('status',v_payment.status,'amountMinor',v_amount,'kind',v_kind));
 v_result:=jsonb_build_object('payment',to_jsonb(v_payment),'revenueAnalysis',case when v_kind='tithe' then (select to_jsonb(r) from public.finance_revenue_analysis r where r.tenant_id=p_tenant and r.payment_id=v_payment.id) else null end);
 return public.phase1_finish_operation(p_tenant,'payment.submit',p_idempotency_key,v_result);
end $$;

create function public.finance_review_payment(p_tenant uuid,p_payment_id uuid,p_decision text,p_reason text,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_replay jsonb; v_payment public.finance_payments%rowtype; v_result jsonb;
begin
 perform public.phase1_authorize(p_tenant,array['steward']);
 v_replay:=public.phase1_begin_operation(p_tenant,'payment.review:'||p_payment_id::text,p_idempotency_key); if v_replay is not null then return v_replay; end if;
 if p_decision not in ('approve','reject') then raise exception using errcode='22023',message='Decision must be approve or reject'; end if;
 if p_decision='reject' and length(trim(coalesce(p_reason,'')))<3 then raise exception using errcode='22023',message='A reason is required to reject a payment'; end if;
 select * into strict v_payment from public.finance_payments where tenant_id=p_tenant and id=p_payment_id for update;
 if v_payment.status<>'pending_review' then raise exception using errcode='55000',message='Payment is not awaiting review'; end if;
 update public.finance_payments set status=case when p_decision='approve' then 'approved'::public.finance_payment_status else 'rejected'::public.finance_payment_status end,
  reviewed_by=auth.uid(),reviewed_at=clock_timestamp(),review_reason=nullif(trim(p_reason),'') where tenant_id=p_tenant and id=p_payment_id returning * into v_payment;
 if p_decision='approve' then perform public.phase1_issue_receipt(p_tenant,p_payment_id); end if;
 insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,entity_id,details)
 values(p_tenant,auth.uid(),'payment.'||p_decision,'finance_payments',p_payment_id,jsonb_build_object('reason',p_reason));
 v_result:=to_jsonb(v_payment); return public.phase1_finish_operation(p_tenant,'payment.review:'||p_payment_id::text,p_idempotency_key,v_result);
end $$;

create function public.finance_allocate_payment(p_tenant uuid,p_payment_id uuid,p_entries jsonb,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_replay jsonb; v_payment public.finance_payments%rowtype; v_item record; v_obligation public.member_obligations%rowtype; v_amount bigint; v_remaining bigint; v_total bigint:=0; v_result jsonb:='[]'::jsonb; v_row public.finance_payment_allocations%rowtype;
begin
 perform public.phase1_authorize(p_tenant,array['administrator','steward']);
 v_replay:=public.phase1_begin_operation(p_tenant,'payment.allocate:'||p_payment_id::text,p_idempotency_key); if v_replay is not null then return v_replay; end if;
 if jsonb_typeof(p_entries)<>'array' or jsonb_array_length(p_entries)=0 then raise exception using errcode='22023',message='At least one allocation is required'; end if;
 select * into strict v_payment from public.finance_payments where tenant_id=p_tenant and id=p_payment_id for update;
 if v_payment.status<>'approved' then raise exception using errcode='55000',message='Only approved payments can be allocated'; end if;
 if exists(select 1 from jsonb_array_elements(p_entries) e group by e->>'obligationId' having count(*)>1) then raise exception using errcode='22023',message='Duplicate obligation allocation in request'; end if;
 select v_payment.amount_minor-coalesce(sum(a.amount_minor),0) into v_remaining from public.finance_payment_allocations a where a.tenant_id=p_tenant and a.payment_id=p_payment_id;
 select coalesce(sum((e->>'amountMinor')::bigint),0) into v_total from jsonb_array_elements(p_entries) e
  where coalesce(e->>'amountMinor','') ~ '^[1-9][0-9]{0,17}$';
 if v_total<=0 or v_total>v_remaining then raise exception using errcode='22023',message='Allocation exceeds available payment balance or contains invalid amounts'; end if;
 for v_item in select value from jsonb_array_elements(p_entries) order by value->>'obligationId' loop
  if coalesce(v_item.value->>'amountMinor','') !~ '^[1-9][0-9]{0,17}$' then raise exception using errcode='22023',message='Allocation amount must be a positive integer'; end if;
  v_amount:=(v_item.value->>'amountMinor')::bigint;
  select * into strict v_obligation from public.member_obligations where tenant_id=p_tenant and id=(v_item.value->>'obligationId')::uuid for update;
  if v_obligation.member_id<>v_payment.member_id then raise exception using errcode='42501',message='Payment and obligation must belong to the same member'; end if;
  if v_obligation.currency_code<>v_payment.currency_code or v_obligation.currency_exponent<>v_payment.currency_exponent then raise exception using errcode='22023',message='Payment and obligation currency snapshots must match'; end if;
  if v_amount>v_obligation.amount_minor-v_obligation.settled_minor then raise exception using errcode='22023',message='Allocation exceeds outstanding obligation amount'; end if;
  insert into public.finance_payment_allocations(tenant_id,payment_id,obligation_id,amount_minor,currency_code,currency_exponent,allocated_by)
   values(p_tenant,p_payment_id,v_obligation.id,v_amount,v_payment.currency_code,v_payment.currency_exponent,auth.uid()) returning * into v_row;
  update public.member_obligations set settled_minor=settled_minor+v_amount where tenant_id=p_tenant and id=v_obligation.id;
  v_result:=v_result||jsonb_build_array(to_jsonb(v_row));
 end loop;
 insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,entity_id,details)
 values(p_tenant,auth.uid(),'payment.allocated','finance_payments',p_payment_id,jsonb_build_object('allocationCount',jsonb_array_length(p_entries),'amountMinor',v_total,'unallocatedMinor',v_remaining-v_total));
 return public.phase1_finish_operation(p_tenant,'payment.allocate:'||p_payment_id::text,p_idempotency_key,v_result);
end $$;

create function public.finance_create_payment_setup(p_tenant uuid,p_input jsonb,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_replay jsonb; v_currency public.tenant_currency_settings%rowtype; v_setup public.payment_setups%rowtype; v_amount bigint; v_result jsonb;
begin
 perform public.phase1_authorize(p_tenant,array['administrator','steward']);
 v_replay:=public.phase1_begin_operation(p_tenant,'setup.create',p_idempotency_key); if v_replay is not null then return v_replay; end if;
 if length(trim(coalesce(p_input->>'name',''))) not between 1 and 160 then raise exception using errcode='22023',message='Setup name is required and must be at most 160 characters'; end if;
 if coalesce(p_input->>'amountMinor','') !~ '^[1-9][0-9]{0,17}$' then raise exception using errcode='22023',message='Setup amount must be a positive integer minor-unit amount'; end if;
 v_amount:=(p_input->>'amountMinor')::bigint;
 if coalesce(p_input->>'cadence','') not in ('once','monthly','quarterly','annual','custom') then raise exception using errcode='22023',message='Unsupported setup cadence'; end if;
 select * into v_currency from public.tenant_currency_settings where tenant_id=p_tenant;
 if not found then v_currency.currency_code:='GHS'; v_currency.minor_unit_exponent:=2; end if;
 if p_input ? 'currencyCode' and upper(p_input->>'currencyCode')<>trim(v_currency.currency_code) then raise exception using errcode='22023',message='Setup currency must match tenant currency'; end if;
 insert into public.payment_setups(tenant_id,name,amount_minor,currency_code,currency_exponent,cadence,created_by)
 values(p_tenant,trim(p_input->>'name'),v_amount,trim(v_currency.currency_code),v_currency.minor_unit_exponent,p_input->>'cadence',auth.uid()) returning * into v_setup;
 insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,entity_id,details)
 values(p_tenant,auth.uid(),'setup.created','payment_setups',v_setup.id,jsonb_build_object('name',v_setup.name,'amountMinor',v_amount,'cadence',v_setup.cadence));
 v_result:=to_jsonb(v_setup); return public.phase1_finish_operation(p_tenant,'setup.create',p_idempotency_key,v_result);
end $$;

create function public.finance_list_payment_setups(p_tenant uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_role text; v_result jsonb;
begin
 v_role:=public.phase1_authorize(p_tenant);
 select coalesce(jsonb_agg(to_jsonb(s) order by s.created_at desc),'[]'::jsonb) into v_result from public.payment_setups s
  where s.tenant_id=p_tenant and (v_role in ('administrator','steward','minister') or exists(select 1 from public.member_obligations o where o.tenant_id=s.tenant_id and o.setup_id=s.id and public.phase1_can_see_member(p_tenant,o.member_id)));
 return v_result;
end $$;

create function public.finance_assign_payment_setup(p_tenant uuid,p_setup_id uuid,p_member_ids uuid[],p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_role text; v_replay jsonb; v_setup public.payment_setups%rowtype; v_member uuid; v_result jsonb:='[]'::jsonb; v_row public.member_obligations%rowtype; v_due date;
begin
 v_role:=public.phase1_authorize(p_tenant,array['administrator','steward','class_leader','organizational_head']);
 v_replay:=public.phase1_begin_operation(p_tenant,'setup.assign:'||p_setup_id::text,p_idempotency_key); if v_replay is not null then return v_replay; end if;
 if coalesce(array_length(p_member_ids,1),0)=0 then raise exception using errcode='22023',message='At least one member is required'; end if;
 select * into strict v_setup from public.payment_setups where tenant_id=p_tenant and id=p_setup_id and active for share;
 v_due:=case v_setup.cadence
  when 'once' then null
  when 'monthly' then date_trunc('month',current_date)::date
  when 'quarterly' then date_trunc('quarter',current_date)::date
  when 'annual' then date_trunc('year',current_date)::date
  else current_date end;
 if cardinality(p_member_ids)<>(select count(distinct x) from unnest(p_member_ids) x) then raise exception using errcode='22023',message='Duplicate members are not allowed'; end if;
 foreach v_member in array p_member_ids loop
  if not public.phase1_can_see_member(p_tenant,v_member) then raise exception using errcode='42501',message='Member is outside the caller assignment scope'; end if;
  if not exists(select 1 from public.tenant_member_records m where m.tenant_id=p_tenant and m.id=v_member and m.status='active') then raise exception using errcode='22023',message='New obligations may only be assigned to active members'; end if;
  insert into public.member_obligations(tenant_id,member_id,setup_id,description,amount_minor,currency_code,currency_exponent,due_on)
   values(p_tenant,v_member,p_setup_id,v_setup.name,v_setup.amount_minor,v_setup.currency_code,v_setup.currency_exponent,v_due)
   on conflict do nothing;
  select * into strict v_row from public.member_obligations where tenant_id=p_tenant and setup_id=p_setup_id and member_id=v_member and due_on is not distinct from v_due;
  v_result:=v_result||jsonb_build_array(to_jsonb(v_row));
 end loop;
 insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,entity_id,details)
 values(p_tenant,auth.uid(),'setup.assigned','payment_setups',p_setup_id,jsonb_build_object('memberCount',cardinality(p_member_ids)));
 return public.phase1_finish_operation(p_tenant,'setup.assign:'||p_setup_id::text,p_idempotency_key,v_result);
end $$;

create function public.finance_list_obligations(p_tenant uuid,p_filters jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_role text; v_result jsonb;
begin
 v_role:=public.phase1_authorize(p_tenant);
 select coalesce(jsonb_agg(to_jsonb(o) order by o.due_on nulls last,o.created_at),'[]'::jsonb) into v_result from public.member_obligations o
  where o.tenant_id=p_tenant and public.phase1_can_see_member(p_tenant,o.member_id)
   and (nullif(p_filters->>'memberId','') is null or o.member_id=(p_filters->>'memberId')::uuid)
   and (nullif(p_filters->>'setupId','') is null or o.setup_id=(p_filters->>'setupId')::uuid)
   and (coalesce((p_filters->>'outstandingOnly')::boolean,false)=false or o.settled_minor<o.amount_minor);
 return v_result;
end $$;

create function public.finance_settle_payment_setup(p_tenant uuid,p_obligation_id uuid,p_amount_minor bigint,p_currency_code text,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_replay jsonb; v_ob public.member_obligations%rowtype; v_cur public.tenant_currency_settings%rowtype; v_payment public.finance_payments%rowtype; v_alloc public.finance_payment_allocations%rowtype; v_result jsonb;
begin
 perform public.phase1_authorize(p_tenant,array['administrator','steward']);
 v_replay:=public.phase1_begin_operation(p_tenant,'obligation.settle:'||p_obligation_id::text,p_idempotency_key); if v_replay is not null then return v_replay; end if;
 if p_amount_minor is null or p_amount_minor<=0 or p_amount_minor>9000000000000000000 then raise exception using errcode='22023',message='Settlement amount must be a positive integer minor-unit amount'; end if;
 select * into strict v_ob from public.member_obligations where tenant_id=p_tenant and id=p_obligation_id for update;
 if p_amount_minor>v_ob.amount_minor-v_ob.settled_minor then raise exception using errcode='22023',message='Settlement exceeds outstanding amount'; end if;
 if upper(trim(p_currency_code))<>trim(v_ob.currency_code) then raise exception using errcode='22023',message='Settlement currency does not match obligation snapshot'; end if;
 insert into public.finance_payments(tenant_id,member_id,amount_minor,currency_code,currency_exponent,channel,note,status,actor_id)
 values(p_tenant,v_ob.member_id,p_amount_minor,v_ob.currency_code,v_ob.currency_exponent,'payment_setup','Payment setup settlement','approved',auth.uid()) returning * into v_payment;
 insert into public.finance_payment_allocations(tenant_id,payment_id,obligation_id,amount_minor,currency_code,currency_exponent,allocated_by)
 values(p_tenant,v_payment.id,v_ob.id,p_amount_minor,v_ob.currency_code,v_ob.currency_exponent,auth.uid()) returning * into v_alloc;
 update public.member_obligations set settled_minor=settled_minor+p_amount_minor where tenant_id=p_tenant and id=v_ob.id;
 perform public.phase1_issue_receipt(p_tenant,v_payment.id);
 insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,entity_id,details) values(p_tenant,auth.uid(),'obligation.settled','member_obligations',v_ob.id,jsonb_build_object('paymentId',v_payment.id,'amountMinor',p_amount_minor));
 v_result:=jsonb_build_object('payment',to_jsonb(v_payment),'allocation',to_jsonb(v_alloc));
 return public.phase1_finish_operation(p_tenant,'obligation.settle:'||p_obligation_id::text,p_idempotency_key,v_result);
end $$;

create function public.finance_settlement_summary(p_tenant uuid,p_filters jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_role text; v_result jsonb;
begin
 v_role:=public.phase1_authorize(p_tenant);
 select jsonb_build_object('obligationCount',count(*),'amountMinor',coalesce(sum(o.amount_minor),0),'settledMinor',coalesce(sum(o.settled_minor),0),'outstandingMinor',coalesce(sum(o.amount_minor-o.settled_minor),0),'currencyCode',min(trim(o.currency_code))) into v_result
 from public.member_obligations o where o.tenant_id=p_tenant and public.phase1_can_see_member(p_tenant,o.member_id)
  and (nullif(p_filters->>'memberId','') is null or o.member_id=(p_filters->>'memberId')::uuid);
 return v_result;
end $$;

create function public.finance_list_receipts(p_tenant uuid,p_filters jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_role text; v_result jsonb;
begin
 v_role:=public.phase1_authorize(p_tenant);
 select coalesce(jsonb_agg(to_jsonb(r) order by r.issued_at desc),'[]'::jsonb) into v_result from public.finance_receipts r
  join public.finance_payments p on p.tenant_id=r.tenant_id and p.id=r.payment_id
  where r.tenant_id=p_tenant and public.phase1_can_see_member(p_tenant,p.member_id)
   and (nullif(p_filters->>'memberId','') is null or p.member_id=(p_filters->>'memberId')::uuid);
 return v_result;
end $$;

create function public.finance_receipt_preview(p_tenant uuid,p_payment_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_role text; v_payment public.finance_payments%rowtype; v_member public.tenant_member_records%rowtype;
begin
 v_role:=public.phase1_authorize(p_tenant); select * into strict v_payment from public.finance_payments where tenant_id=p_tenant and id=p_payment_id;
 if not public.phase1_can_see_member(p_tenant,v_payment.member_id) then raise exception using errcode='42501',message='Payment is outside caller scope'; end if;
 select * into strict v_member from public.tenant_member_records where tenant_id=p_tenant and id=v_payment.member_id;
 return jsonb_build_object('simulated',true,'issued',exists(select 1 from public.finance_receipts where tenant_id=p_tenant and payment_id=p_payment_id),
  'paymentId',v_payment.id,'memberCode',v_member.member_code,'memberName',v_member.display_name,'amountMinor',v_payment.amount_minor,
  'currencyCode',v_payment.currency_code,'currencyExponent',v_payment.currency_exponent,'receivedAt',v_payment.received_at,'status',v_payment.status);
end $$;

create function public.finance_report(p_tenant uuid,p_filters jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_role text; v_result jsonb;
begin
 v_role:=public.phase1_authorize(p_tenant);
 select jsonb_build_object('paymentCount',count(*),'approvedCount',count(*) filter(where p.status='approved'),'pendingCount',count(*) filter(where p.status='pending_review'),
  'rejectedCount',count(*) filter(where p.status='rejected'),'receivedMinor',coalesce(sum(p.amount_minor) filter(where p.status='approved'),0),
  'pendingMinor',coalesce(sum(p.amount_minor) filter(where p.status='pending_review'),0),'allocatedMinor',coalesce((select sum(a.amount_minor) from public.finance_payment_allocations a join public.finance_payments p2 on p2.tenant_id=a.tenant_id and p2.id=a.payment_id where a.tenant_id=p_tenant and p2.status='approved' and public.phase1_can_see_member(p_tenant,p2.member_id)),0),
  'byCurrency',coalesce((select jsonb_agg(jsonb_build_object('currencyCode',z.currency_code,'minorUnitExponent',z.currency_exponent,'amountMinor',z.total_minor)) from (select p3.currency_code,p3.currency_exponent,sum(p3.amount_minor) total_minor from public.finance_payments p3 where p3.tenant_id=p_tenant and p3.status='approved' group by p3.currency_code,p3.currency_exponent) z),'[]'::jsonb))
 into v_result from public.finance_payments p where p.tenant_id=p_tenant and public.phase1_can_see_member(p_tenant,p.member_id)
  and (nullif(p_filters->>'from','') is null or p.received_at >= (p_filters->>'from')::timestamptz)
  and (nullif(p_filters->>'to','') is null or p.received_at < (p_filters->>'to')::timestamptz + interval '1 day');
 return v_result;
end $$;

create function public.finance_list_funeral_obligations(p_tenant uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_role text; v_result jsonb;
begin
 v_role:=public.phase1_authorize(p_tenant);
 select coalesce(jsonb_agg(to_jsonb(f) order by f.due_on nulls last,f.created_at),'[]'::jsonb) into v_result from public.funeral_obligations f
  where f.tenant_id=p_tenant and public.phase1_can_see_member(p_tenant,f.member_id);
 return v_result;
end $$;

create function public.finance_record_funeral_payment(p_tenant uuid,p_obligation_id uuid,p_amount_minor bigint,p_currency_code text,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_replay jsonb; v_ob public.funeral_obligations%rowtype; v_pay public.finance_payments%rowtype; v_alloc public.funeral_payment_allocations%rowtype; v_result jsonb;
begin
 perform public.phase1_authorize(p_tenant,array['administrator','steward']);
 v_replay:=public.phase1_begin_operation(p_tenant,'funeral.settle:'||p_obligation_id::text,p_idempotency_key); if v_replay is not null then return v_replay; end if;
 if p_amount_minor is null or p_amount_minor<=0 or p_amount_minor>9000000000000000000 then raise exception using errcode='22023',message='Funeral payment must be a positive integer minor-unit amount'; end if;
 select * into strict v_ob from public.funeral_obligations where tenant_id=p_tenant and id=p_obligation_id for update;
 if p_amount_minor>v_ob.amount_minor-v_ob.settled_minor then raise exception using errcode='22023',message='Payment exceeds outstanding funeral obligation'; end if;
 if upper(trim(p_currency_code))<>trim(v_ob.currency_code) then raise exception using errcode='22023',message='Payment currency does not match obligation snapshot'; end if;
 insert into public.finance_payments(tenant_id,member_id,amount_minor,currency_code,currency_exponent,channel,note,status,actor_id)
 values(p_tenant,v_ob.member_id,p_amount_minor,v_ob.currency_code,v_ob.currency_exponent,'funeral_obligation','Funeral obligation payment','approved',auth.uid()) returning * into v_pay;
 insert into public.funeral_payment_allocations(tenant_id,payment_id,funeral_obligation_id,amount_minor,currency_code,currency_exponent,allocated_by)
 values(p_tenant,v_pay.id,v_ob.id,p_amount_minor,v_ob.currency_code,v_ob.currency_exponent,auth.uid()) returning * into v_alloc;
 update public.funeral_obligations set settled_minor=settled_minor+p_amount_minor where tenant_id=p_tenant and id=v_ob.id;
 perform public.phase1_issue_receipt(p_tenant,v_pay.id);
 insert into public.finance_audit_events(tenant_id,actor_id,action,entity_type,entity_id,details) values(p_tenant,auth.uid(),'funeral_obligation.settled','funeral_obligations',v_ob.id,jsonb_build_object('paymentId',v_pay.id,'amountMinor',p_amount_minor));
 v_result:=jsonb_build_object('payment',to_jsonb(v_pay),'allocation',to_jsonb(v_alloc));
 return public.phase1_finish_operation(p_tenant,'funeral.settle:'||p_obligation_id::text,p_idempotency_key,v_result);
end $$;

-- This trigger protects snapshots even from future privileged maintenance code.
create function public.phase1_guard_financial_snapshots()
returns trigger language plpgsql set search_path = '' as $$
begin
 if tg_table_name='finance_payments' and (new.tenant_id,new.member_id,new.amount_minor,new.currency_code,new.currency_exponent,new.received_at)
    is distinct from (old.tenant_id,old.member_id,old.amount_minor,old.currency_code,old.currency_exponent,old.received_at) then
   raise exception using errcode='55000',message='Payment financial snapshots are immutable';
 end if;
 if tg_table_name='member_obligations' and (new.tenant_id,new.member_id,new.setup_id,new.amount_minor,new.currency_code,new.currency_exponent)
    is distinct from (old.tenant_id,old.member_id,old.setup_id,old.amount_minor,old.currency_code,old.currency_exponent) then
   raise exception using errcode='55000',message='Obligation financial snapshots are immutable';
 end if;
 return new;
end $$;
create trigger finance_payment_snapshot_immutable before update on public.finance_payments for each row execute function public.phase1_guard_financial_snapshots();
create trigger member_obligation_snapshot_immutable before update on public.member_obligations for each row execute function public.phase1_guard_financial_snapshots();

-- No direct browser writes. Revenue and funeral allocations are readable only
-- to managers or the linked member; every write is through the RPCs above.
grant select on public.finance_revenue_analysis,public.funeral_payment_allocations to authenticated;
create policy phase1_revenue_read on public.finance_revenue_analysis for select to authenticated using (
 tenant_id in (select public.current_tenant_ids()) and public.phase1_can_access_tenant(tenant_id) and exists(
  select 1 from public.finance_payments p where p.tenant_id=finance_revenue_analysis.tenant_id and p.id=finance_revenue_analysis.payment_id and
   (exists(select 1 from public.tenant_memberships m where m.tenant_id=p.tenant_id and m.user_id=auth.uid() and m.role in ('administrator','steward','minister')) or public.phase1_can_see_member(p.tenant_id,p.member_id)))
);
create policy phase1_funeral_allocations_read on public.funeral_payment_allocations for select to authenticated using (
 tenant_id in (select public.current_tenant_ids()) and public.phase1_can_access_tenant(tenant_id) and exists(
  select 1 from public.tenant_memberships m where m.tenant_id=funeral_payment_allocations.tenant_id and m.user_id=auth.uid() and m.role in ('administrator','steward','minister'))
);

-- Lock the helper surface down; clients execute only the public transaction RPCs.
revoke all on function public.phase1_authorize(uuid,text[]) from public,anon,authenticated,service_role;
revoke all on function public.phase1_can_see_member(uuid,uuid) from public,anon;
revoke all on function public.phase1_begin_operation(uuid,text,text) from public,anon,authenticated;
revoke all on function public.phase1_finish_operation(uuid,text,text,jsonb) from public,anon,authenticated;
revoke all on function public.phase1_issue_receipt(uuid,uuid) from public,anon,authenticated;
revoke all on function public.phase1_guard_financial_snapshots() from public,anon,authenticated;
grant execute on function public.phase1_can_see_member(uuid,uuid) to authenticated;

do $$ declare f record; begin
 for f in select p.proname,pg_get_function_identity_arguments(p.oid) args from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where n.nspname='public' and p.proname in (
    'finance_get_currency_settings','finance_set_currency_settings','finance_list_members','finance_list_records','finance_submit_payment','finance_review_payment','finance_allocate_payment','finance_create_payment_setup','finance_list_payment_setups','finance_assign_payment_setup','finance_list_obligations','finance_settle_payment_setup','finance_settlement_summary','finance_list_receipts','finance_receipt_preview','finance_report','finance_list_funeral_obligations','finance_record_funeral_payment')
 loop
  execute format('revoke all on function public.%I(%s) from public,anon',f.proname,f.args);
  execute format('grant execute on function public.%I(%s) to authenticated',f.proname,f.args);
 end loop;
end $$;

commit;
