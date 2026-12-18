-- Platform control plane for the Methodist Church finance application.
-- Apply only to a new Supabase project after reviewing backend/README.md.
begin;

create extension if not exists pgcrypto with schema extensions;

create type public.tenant_activation as enum ('active','deactivated');
create type public.tenant_lock as enum ('unlocked','manual','automatic');
create type public.subscription_entitlement as enum ('trial','active','grace','expired');
create type public.membership_role as enum ('administrator','steward','minister','class_leader','organizational_head','member');
create type public.platform_payment_status as enum ('pending','verified','rejected','refunded');

create table public.platform_owners (
  user_id uuid primary key references auth.users(id) on delete restrict,
  display_name text not null,
  enabled boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.tenants (
  id uuid primary key default gen_random_uuid(),
  tenant_code text not null unique check(length(trim(tenant_code)) between 2 and 40),
  society_name text not null check(length(trim(society_name)) between 2 and 160),
  denomination text not null default 'Methodist Church Ghana',
  diocese text not null,
  circuit text,
  town text,
  region text,
  activation public.tenant_activation not null default 'active',
  access_lock public.tenant_lock not null default 'unlocked',
  lock_reason text,
  locked_at timestamptz,
  provisioning_status text not null default 'ready' check (provisioning_status in ('pending','ready','failed','recovery_required')),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((access_lock = 'unlocked') or (lock_reason is not null and length(trim(lock_reason)) > 0))
);

create table public.tenant_memberships (
  tenant_id uuid not null references public.tenants(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  role public.membership_role not null,
  enabled boolean not null default true,
  platform_suspended boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (tenant_id,user_id)
);

create table public.provisioning_requests (
  actor_id uuid not null references auth.users(id) on delete restrict,
  idempotency_key text not null,
  tenant_id uuid not null references public.tenants(id) on delete restrict,
  created_at timestamptz not null default now(),
  primary key(actor_id,idempotency_key),
  unique(tenant_id)
);

create table public.subscriptions (
  tenant_id uuid primary key references public.tenants(id) on delete restrict,
  registered_at timestamptz not null,
  trial_started_at timestamptz not null,
  original_trial_ends_at timestamptz not null,
  current_period_starts_at timestamptz not null,
  current_period_ends_at timestamptz not null,
  entitlement public.subscription_entitlement not null default 'trial',
  grace_ends_at timestamptz,
  updated_at timestamptz not null default now(),
  check (original_trial_ends_at > trial_started_at),
  check (current_period_ends_at > current_period_starts_at)
);

create table public.subscription_extensions (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete restrict,
  prior_expiry timestamptz not null,
  new_expiry timestamptz not null,
  reason text not null check(length(trim(reason)) between 3 and 1000),
  actor_id uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  idempotency_key text not null,
  unique(actor_id,idempotency_key),
  check(new_expiry > prior_expiry)
);

create table public.global_pricing (
  id boolean primary key default true check (id),
  currency char(3) not null default 'GHS',
  monthly_amount numeric(12,2) not null default 50 check(monthly_amount >= 0),
  grace_days integer not null default 0 check(grace_days between 0 and 90),
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);
insert into public.global_pricing(id) values(true);

create table public.platform_payments (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete restrict,
  amount numeric(12,2) not null check(amount > 0),
  currency char(3) not null,
  reference text not null,
  status public.platform_payment_status not null default 'pending',
  period_months integer not null check(period_months between 1 and 120),
  submitted_by uuid references auth.users(id) on delete set null,
  verified_by uuid references auth.users(id) on delete set null,
  verified_at timestamptz,
  created_at timestamptz not null default now(),
  unique(tenant_id,reference),
  check ((status <> 'verified') or (verified_by is not null and verified_at is not null))
);

create table public.platform_notifications (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid references public.tenants(id) on delete cascade,
  kind text not null,
  message text not null,
  dedupe_key text unique,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

create table public.platform_audit_log (
  id bigint generated always as identity primary key,
  actor_id uuid references auth.users(id) on delete set null,
  tenant_id uuid references public.tenants(id) on delete set null,
  action text not null,
  reason text,
  details jsonb not null default '{}'::jsonb,
  occurred_at timestamptz not null default now()
);

-- Generic tenant data envelope for phased data migration. Existing HTML local
-- storage is NOT automatically copied; records must be validated and imported.
create table public.tenant_records (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete restrict,
  collection text not null,
  record_key text not null,
  payload jsonb not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(tenant_id,collection,record_key)
);
create index tenant_records_scope_idx on public.tenant_records(tenant_id,collection);
create index subscriptions_expiry_idx on public.subscriptions(current_period_ends_at);
create index platform_audit_tenant_time_idx on public.platform_audit_log(tenant_id,occurred_at desc);

create function public.is_platform_owner() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(select 1 from public.platform_owners o where o.user_id=auth.uid() and o.enabled)
$$;
create function public.current_tenant_ids() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select m.tenant_id from public.tenant_memberships m where m.user_id=auth.uid() and m.enabled and not m.platform_suspended
$$;

alter table public.platform_owners enable row level security;
alter table public.tenants enable row level security;
alter table public.tenant_memberships enable row level security;
alter table public.provisioning_requests enable row level security;
alter table public.subscriptions enable row level security;
alter table public.subscription_extensions enable row level security;
alter table public.global_pricing enable row level security;
alter table public.platform_payments enable row level security;
alter table public.platform_notifications enable row level security;
alter table public.platform_audit_log enable row level security;
alter table public.tenant_records enable row level security;

create policy owner_read_owners on public.platform_owners for select to authenticated using(public.is_platform_owner());
create policy tenant_member_read_tenant on public.tenants for select to authenticated using(id in (select public.current_tenant_ids()) or public.is_platform_owner());
create policy tenant_member_read_memberships on public.tenant_memberships for select to authenticated using(tenant_id in (select public.current_tenant_ids()) or public.is_platform_owner());
create policy tenant_member_read_subscription on public.subscriptions for select to authenticated using(tenant_id in (select public.current_tenant_ids()) or public.is_platform_owner());
create policy owner_read_extensions on public.subscription_extensions for select to authenticated using(public.is_platform_owner() or tenant_id in (select public.current_tenant_ids()));
create policy owner_manage_pricing_read on public.global_pricing for select to authenticated using(auth.uid() is not null);
create policy owner_read_payments on public.platform_payments for select to authenticated using(public.is_platform_owner() or tenant_id in (select public.current_tenant_ids()));
create policy tenant_read_notifications on public.platform_notifications for select to authenticated using(public.is_platform_owner() or tenant_id in (select public.current_tenant_ids()));
create policy tenant_read_audit on public.platform_audit_log for select to authenticated using(public.is_platform_owner() or tenant_id in (select public.current_tenant_ids()));
create policy tenant_scoped_records on public.tenant_records for all to authenticated
  using(tenant_id in (select public.current_tenant_ids()) and exists(select 1 from public.tenants t join public.subscriptions s on s.tenant_id=t.id where t.id=tenant_id and t.activation='active' and t.access_lock='unlocked' and (s.current_period_ends_at>clock_timestamp() or s.grace_ends_at>clock_timestamp())))
  with check(tenant_id in (select public.current_tenant_ids()) and exists(select 1 from public.tenants t join public.subscriptions s on s.tenant_id=t.id where t.id=tenant_id and t.activation='active' and t.access_lock='unlocked' and (s.current_period_ends_at>clock_timestamp() or s.grace_ends_at>clock_timestamp())));

-- Provision after Auth sign-up. One workspace per registering user by default;
-- owner override and invitations should be introduced through audited server operations.
create function public.provision_tenant(p_code text,p_society text,p_diocese text,p_circuit text default null,p_town text default null,p_region text default null,p_idempotency_key text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_now timestamptz := clock_timestamp(); v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception using errcode='28000', message='Authentication required'; end if;
  if p_idempotency_key is null or length(p_idempotency_key)<12 then raise exception using errcode='22023', message='Valid idempotency key required'; end if;
  perform pg_advisory_xact_lock(hashtextextended(v_uid::text||':'||p_idempotency_key,0));
  select tenant_id into v_id from public.provisioning_requests where actor_id=v_uid and idempotency_key=p_idempotency_key;
  if v_id is not null then return v_id; end if;
  insert into public.tenants(tenant_code,society_name,diocese,circuit,town,region,created_by)
  values(upper(trim(p_code)),trim(p_society),trim(p_diocese),nullif(trim(p_circuit),''),nullif(trim(p_town),''),nullif(trim(p_region),''),v_uid) returning id into v_id;
  insert into public.tenant_memberships(tenant_id,user_id,role) values(v_id,v_uid,'administrator');
  insert into public.subscriptions(tenant_id,registered_at,trial_started_at,original_trial_ends_at,current_period_starts_at,current_period_ends_at,entitlement)
  values(v_id,v_now,v_now,v_now + interval '1 month',v_now,v_now + interval '1 month','trial');
  insert into public.platform_audit_log(actor_id,tenant_id,action,details) values(v_uid,v_id,'tenant.provisioned',jsonb_build_object('tenant_code',upper(trim(p_code))));
  insert into public.platform_notifications(tenant_id,kind,message,dedupe_key) values(v_id,'trial_started','One-month free trial started','trial-start:'||v_id::text);
  insert into public.provisioning_requests(actor_id,idempotency_key,tenant_id) values(v_uid,p_idempotency_key,v_id);
  return v_id;
end $$;

create function public.owner_set_access(p_tenant uuid,p_activation public.tenant_activation,p_lock public.tenant_lock,p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_old record;
begin
  if not public.is_platform_owner() then raise exception using errcode='42501',message='System Owner authorization required'; end if;
  if p_reason is null or length(trim(p_reason))<3 then raise exception using errcode='22023',message='A reason is required'; end if;
  select activation,access_lock into v_old from public.tenants where id=p_tenant for update;
  if not found then raise exception using errcode='P0002',message='Society not found'; end if;
  update public.tenants set activation=p_activation,access_lock=p_lock,
    lock_reason=case when p_lock='unlocked' then null else trim(p_reason) end,
    locked_at=case when p_lock='unlocked' then null when access_lock<>p_lock then clock_timestamp() else locked_at end,
    updated_at=clock_timestamp() where id=p_tenant;
  insert into public.platform_audit_log(actor_id,tenant_id,action,reason,details)
  values(auth.uid(),p_tenant,'tenant.access_changed',trim(p_reason),jsonb_build_object('from_activation',v_old.activation,'from_lock',v_old.access_lock,'activation',p_activation,'lock',p_lock));
  update public.tenant_memberships m set platform_suspended=(p_activation<>'active' or p_lock<>'unlocked' or not exists(select 1 from public.subscriptions s where s.tenant_id=m.tenant_id and (s.current_period_ends_at>clock_timestamp() or s.grace_ends_at>clock_timestamp()))) where m.tenant_id=p_tenant;
end $$;

create function public.owner_extend_subscription(p_tenant uuid,p_new_expiry timestamptz,p_reason text,p_idempotency_key text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_sub public.subscriptions%rowtype;
begin
  if not public.is_platform_owner() then raise exception using errcode='42501',message='System Owner authorization required'; end if;
  if p_reason is null or length(trim(p_reason))<3 or p_idempotency_key is null or length(p_idempotency_key)<12 then raise exception using errcode='22023',message='Reason and idempotency key are required'; end if;
  if exists(select 1 from public.subscription_extensions where actor_id=auth.uid() and idempotency_key=p_idempotency_key) then return; end if;
  select * into v_sub from public.subscriptions where tenant_id=p_tenant for update;
  if not found then raise exception using errcode='P0002',message='Subscription not found'; end if;
  if p_new_expiry<=v_sub.current_period_ends_at then raise exception using errcode='22023',message='New expiry must extend the current usage limit'; end if;
  insert into public.subscription_extensions(tenant_id,prior_expiry,new_expiry,reason,actor_id,idempotency_key)
    values(p_tenant,v_sub.current_period_ends_at,p_new_expiry,trim(p_reason),auth.uid(),p_idempotency_key);
  update public.subscriptions set current_period_ends_at=p_new_expiry,entitlement='active',updated_at=clock_timestamp() where tenant_id=p_tenant;
  update public.tenant_memberships m set platform_suspended=not exists(select 1 from public.tenants t where t.id=m.tenant_id and t.activation='active' and t.access_lock='unlocked') where m.tenant_id=p_tenant;
  insert into public.platform_audit_log(actor_id,tenant_id,action,reason,details) values(auth.uid(),p_tenant,'subscription.extended',trim(p_reason),jsonb_build_object('previous_expiry',v_sub.current_period_ends_at,'new_expiry',p_new_expiry));
  insert into public.platform_notifications(tenant_id,kind,message,dedupe_key) values(p_tenant,'subscription_extended','Usage period extended through '||p_new_expiry::text,'extension:'||p_tenant::text||':'||p_idempotency_key) on conflict(dedupe_key) do nothing;
end $$;

-- Invoke from a trusted scheduled worker once per minute. Protected row access
-- is already denied by RLS at expiry; this function persists the admin state,
-- suspends memberships and emits a single audit/notification transition.
create function public.reconcile_expired_subscriptions()
returns integer language plpgsql security definer set search_path = '' as $$
declare v_count integer;
begin
  if coalesce(auth.role(),'')<>'service_role' then raise exception using errcode='42501',message='Service role required'; end if;
  with expired_subscriptions as (
    select s.tenant_id from public.subscriptions s
      where s.current_period_ends_at<=clock_timestamp() and (s.grace_ends_at is null or s.grace_ends_at<=clock_timestamp())
  ), marked as (
    update public.subscriptions s set entitlement='expired',updated_at=clock_timestamp()
      where s.tenant_id in (select tenant_id from expired_subscriptions) and s.entitlement<>'expired'
      returning s.tenant_id
  ), expired as (
    update public.tenants t set access_lock='automatic',lock_reason='Subscription expired',locked_at=clock_timestamp(),updated_at=clock_timestamp()
    from expired_subscriptions s where s.tenant_id=t.id and t.activation='active' and t.access_lock='unlocked'
    returning t.id
  ), suspended as (
    update public.tenant_memberships m set platform_suspended=true from expired e where m.tenant_id=e.id returning m.tenant_id
  ), audits as (
    insert into public.platform_audit_log(tenant_id,action,reason,details)
    select distinct tenant_id,'subscription.expired','Usage period expired','{}'::jsonb from suspended returning tenant_id
  )
  insert into public.platform_notifications(tenant_id,kind,message,dedupe_key)
    select tenant_id,'subscription_expired','Society usage period expired; access is restricted','expired:'||tenant_id::text from audits on conflict(dedupe_key) do nothing;
  get diagnostics v_count = row_count;
  return v_count;
end $$;

create function public.current_tenant_entitlement(p_tenant uuid)
returns table(tenant_id uuid,activation public.tenant_activation,lock_state public.tenant_lock,entitlement public.subscription_entitlement,expires_at timestamptz,allowed boolean,server_time timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or not exists(select 1 from public.tenant_memberships m where m.tenant_id=p_tenant and m.user_id=auth.uid() and m.enabled) then raise exception using errcode='42501',message='Tenant membership required'; end if;
  return query select t.id,t.activation,t.access_lock,
    case when s.current_period_ends_at>clock_timestamp() then (case when s.entitlement='trial' then 'trial'::public.subscription_entitlement else 'active'::public.subscription_entitlement end)
         when s.grace_ends_at>clock_timestamp() then 'grace'::public.subscription_entitlement else 'expired'::public.subscription_entitlement end,
    s.current_period_ends_at,
    t.activation='active' and t.access_lock='unlocked' and coalesce(s.current_period_ends_at>clock_timestamp() or s.grace_ends_at>clock_timestamp(),false),clock_timestamp()
  from public.tenants t join public.subscriptions s on s.tenant_id=t.id where t.id=p_tenant;
end $$;

revoke all on function public.is_platform_owner() from public,anon;
grant execute on function public.is_platform_owner() to authenticated;
revoke all on function public.current_tenant_ids() from public,anon;
grant execute on function public.current_tenant_ids() to authenticated;
revoke all on function public.provision_tenant(text,text,text,text,text,text,text) from public,anon;
grant execute on function public.provision_tenant(text,text,text,text,text,text,text) to authenticated;
revoke all on function public.owner_set_access(uuid,public.tenant_activation,public.tenant_lock,text) from public,anon,authenticated;
grant execute on function public.owner_set_access(uuid,public.tenant_activation,public.tenant_lock,text) to authenticated;
revoke all on function public.owner_extend_subscription(uuid,timestamptz,text,text) from public,anon,authenticated;
grant execute on function public.owner_extend_subscription(uuid,timestamptz,text,text) to authenticated;
revoke all on function public.reconcile_expired_subscriptions() from public,anon,authenticated;
grant execute on function public.reconcile_expired_subscriptions() to service_role;
revoke all on function public.current_tenant_entitlement(uuid) from public,anon;
grant execute on function public.current_tenant_entitlement(uuid) to authenticated;

revoke insert,update,delete on public.platform_owners,public.tenants,public.tenant_memberships,public.provisioning_requests,public.subscriptions,public.subscription_extensions,public.global_pricing,public.platform_payments,public.platform_notifications,public.platform_audit_log from anon,authenticated;
commit;
