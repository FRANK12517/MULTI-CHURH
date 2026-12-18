-- Additive owner billing, payment verification, notification and operations APIs.
begin;

create table public.platform_price_history (
  id bigint generated always as identity primary key,
  currency char(3) not null,
  monthly_amount numeric(12,2) not null check(monthly_amount >= 0),
  grace_days integer not null check(grace_days between 0 and 90),
  changed_by uuid not null references auth.users(id) on delete restrict,
  changed_at timestamptz not null default now()
);

create table public.support_grants (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete restrict,
  owner_id uuid not null references auth.users(id) on delete restrict,
  reason text not null check(length(trim(reason)) between 10 and 1000),
  mode text not null check(mode in ('read_only','approved_write')),
  starts_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  check(expires_at > starts_at and expires_at <= starts_at + interval '60 minutes')
);

create table public.platform_health_checks (
  id bigint generated always as identity primary key,
  component text not null,
  status text not null check(status in ('healthy','warning','critical','unknown')),
  detail text not null,
  checked_at timestamptz not null default now()
);

create table public.tenant_migration_runs (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete restrict,
  status text not null check(status in ('pending','running','verified','failed','needs_review')),
  source_label text not null,
  source_count integer,
  imported_count integer,
  error_summary text,
  started_by uuid not null references auth.users(id) on delete restrict,
  started_at timestamptz not null default now(),
  completed_at timestamptz,
  check(source_count is null or source_count>=0),
  check(imported_count is null or imported_count>=0)
);

alter table public.platform_price_history enable row level security;
alter table public.support_grants enable row level security;
alter table public.platform_health_checks enable row level security;
alter table public.tenant_migration_runs enable row level security;
create policy owner_prices_read on public.platform_price_history for select to authenticated using(public.is_platform_owner());
create policy owner_support_read on public.support_grants for select to authenticated using(public.is_platform_owner());
create policy owner_health_read on public.platform_health_checks for select to authenticated using(public.is_platform_owner());
create policy owner_migration_read on public.tenant_migration_runs for select to authenticated using(public.is_platform_owner());
revoke insert,update,delete on public.platform_price_history,public.support_grants,public.platform_health_checks,public.tenant_migration_runs from anon,authenticated;

create function public.owner_update_pricing(p_currency char(3),p_monthly_amount numeric,p_grace_days integer)
returns void language plpgsql security definer set search_path = '' as $$
declare v_old public.global_pricing%rowtype;
begin
  if not public.is_platform_owner() then raise exception using errcode='42501',message='System Owner authorization required'; end if;
  if p_currency !~ '^[A-Z]{3}$' or p_monthly_amount<0 or p_grace_days not between 0 and 90 then raise exception using errcode='22023',message='Invalid pricing settings'; end if;
  select * into v_old from public.global_pricing where id for update;
  insert into public.platform_price_history(currency,monthly_amount,grace_days,changed_by) values(v_old.currency,v_old.monthly_amount,v_old.grace_days,auth.uid());
  update public.global_pricing set currency=p_currency,monthly_amount=p_monthly_amount,grace_days=p_grace_days,updated_by=auth.uid(),updated_at=clock_timestamp() where id;
  insert into public.platform_audit_log(actor_id,action,reason,details) values(auth.uid(),'pricing.updated','Global pricing changed',jsonb_build_object('previous_currency',v_old.currency,'previous_amount',v_old.monthly_amount,'currency',p_currency,'amount',p_monthly_amount,'grace_days',p_grace_days));
end $$;

create function public.tenant_submit_payment(p_tenant uuid,p_amount numeric,p_currency char(3),p_reference text,p_months integer)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if auth.uid() is null or not exists(select 1 from public.tenant_memberships m where m.tenant_id=p_tenant and m.user_id=auth.uid() and m.enabled) then raise exception using errcode='42501',message='Tenant administrator authorization required'; end if;
  if not exists(select 1 from public.tenant_memberships m where m.tenant_id=p_tenant and m.user_id=auth.uid() and m.enabled and m.role='administrator') then raise exception using errcode='42501',message='Tenant administrator role required'; end if;
  if p_amount<=0 or p_currency !~ '^[A-Z]{3}$' or length(trim(p_reference))<4 or p_months not between 1 and 120 then raise exception using errcode='22023',message='Invalid payment details'; end if;
  insert into public.platform_payments(tenant_id,amount,currency,reference,period_months,submitted_by)
    values(p_tenant,p_amount,p_currency,trim(p_reference),p_months,auth.uid()) returning id into v_id;
  insert into public.platform_audit_log(actor_id,tenant_id,action,details) values(auth.uid(),p_tenant,'payment.submitted',jsonb_build_object('payment_id',v_id,'amount',p_amount,'currency',p_currency,'months',p_months));
  return v_id;
end $$;

create function public.owner_verify_payment(p_payment uuid,p_approve boolean,p_reason text,p_idempotency_key text)
returns void language plpgsql security definer set search_path = '' as $$
declare v public.platform_payments%rowtype; v_sub public.subscriptions%rowtype; v_end timestamptz;
begin
  if not public.is_platform_owner() then raise exception using errcode='42501',message='System Owner authorization required'; end if;
  if length(trim(coalesce(p_reason,'')))<3 or length(trim(coalesce(p_idempotency_key,'')))<12 then raise exception using errcode='22023',message='Reason and idempotency key required'; end if;
  select * into v from public.platform_payments where id=p_payment for update;
  if not found then raise exception using errcode='P0002',message='Payment not found'; end if;
  if v.status<>'pending' then
    if v.status=case when p_approve then 'verified'::public.platform_payment_status else 'rejected'::public.platform_payment_status end then return; end if;
    raise exception using errcode='23514',message='Payment has already been processed';
  end if;
  if p_approve then
    select * into v_sub from public.subscriptions where tenant_id=v.tenant_id for update;
    v_end := public.add_calendar_months(greatest(clock_timestamp(),v_sub.current_period_ends_at),v.period_months);
    update public.subscriptions set current_period_starts_at=greatest(clock_timestamp(),v_sub.current_period_ends_at),current_period_ends_at=v_end,entitlement='active',updated_at=clock_timestamp() where tenant_id=v.tenant_id;
    update public.tenant_memberships m set platform_suspended=not exists(select 1 from public.tenants t where t.id=m.tenant_id and t.activation='active' and t.access_lock='unlocked') where m.tenant_id=v.tenant_id;
  end if;
  update public.platform_payments set status=case when p_approve then 'verified'::public.platform_payment_status else 'rejected'::public.platform_payment_status end,verified_by=auth.uid(),verified_at=clock_timestamp() where id=p_payment;
  insert into public.platform_audit_log(actor_id,tenant_id,action,reason,details) values(auth.uid(),v.tenant_id,case when p_approve then 'payment.verified' else 'payment.rejected' end,trim(p_reason),jsonb_build_object('payment_id',v.id,'idempotency_key',p_idempotency_key,'extended_until',v_end));
  insert into public.platform_notifications(tenant_id,kind,message,dedupe_key) values(v.tenant_id,case when p_approve then 'payment_verified' else 'payment_rejected' end,case when p_approve then 'Payment verified; usage extended through '||v_end::text else 'Payment reference was not verified' end,'payment:'||v.id::text||':'||case when p_approve then 'verified' else 'rejected' end) on conflict(dedupe_key) do nothing;
end $$;

create function public.mark_platform_notification_read(p_notification uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v_tenant uuid;
begin
  if auth.uid() is null then raise exception using errcode='28000',message='Authentication required'; end if;
  update public.platform_notifications n set read_at=coalesce(n.read_at,clock_timestamp()) where n.id=p_notification and (public.is_platform_owner() or exists(select 1 from public.tenant_memberships m where m.tenant_id=n.tenant_id and m.user_id=auth.uid() and m.enabled));
  if not found then raise exception using errcode='42501',message='Notification access denied'; end if;
end $$;

create function public.owner_platform_overview()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  if not public.is_platform_owner() then raise exception using errcode='42501',message='System Owner authorization required'; end if;
  select jsonb_build_object(
    'server_time',clock_timestamp(),
    'society_count',(select count(*) from public.tenants),
    'active_count',(select count(*) from public.tenants where activation='active' and access_lock='unlocked'),
    'locked_count',(select count(*) from public.tenants where access_lock<>'unlocked'),
    'deactivated_count',(select count(*) from public.tenants where activation='deactivated'),
    'trial_count',(select count(*) from public.subscriptions where entitlement='trial' and current_period_ends_at>clock_timestamp()),
    'expired_count',(select count(*) from public.subscriptions where current_period_ends_at<=clock_timestamp() and (grace_ends_at is null or grace_ends_at<=clock_timestamp())),
    'expiring_7d_count',(select count(*) from public.subscriptions where current_period_ends_at>clock_timestamp() and current_period_ends_at<=clock_timestamp()+interval '7 days'),
    'verified_revenue_by_currency',(select coalesce(jsonb_object_agg(currency,amount_total),'{}'::jsonb) from (select currency,sum(amount) as amount_total from public.platform_payments where status='verified' group by currency) totals),
    'pending_payment_count',(select count(*) from public.platform_payments where status='pending'),
    'failed_provisioning_count',(select count(*) from public.tenants where provisioning_status in ('failed','recovery_required')),
    'unread_notice_count',(select count(*) from public.platform_notifications where read_at is null),
    'latest_audit',(select coalesce(jsonb_agg(to_jsonb(a)),'[]'::jsonb) from (select action,tenant_id,occurred_at,reason from public.platform_audit_log order by occurred_at desc limit 10) a)
  ) into result;
  return result;
end $$;

create function public.owner_create_support_grant(p_tenant uuid,p_reason text,p_mode text,p_minutes integer)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not public.is_platform_owner() then raise exception using errcode='42501',message='System Owner authorization required'; end if;
  if length(trim(coalesce(p_reason,'')))<10 or p_mode not in ('read_only','approved_write') or p_minutes not between 1 and 60 then raise exception using errcode='22023',message='Invalid support grant'; end if;
  if not exists(select 1 from public.tenants where id=p_tenant) then raise exception using errcode='P0002',message='Society not found'; end if;
  insert into public.support_grants(tenant_id,owner_id,reason,mode,expires_at) values(p_tenant,auth.uid(),trim(p_reason),p_mode,clock_timestamp()+make_interval(mins=>p_minutes)) returning id into v_id;
  insert into public.platform_audit_log(actor_id,tenant_id,action,reason,details) values(auth.uid(),p_tenant,'support.grant_created',trim(p_reason),jsonb_build_object('grant_id',v_id,'mode',p_mode,'minutes',p_minutes));
  return v_id;
end $$;

create function public.add_calendar_months(p_time timestamptz,p_months integer)
returns timestamptz language plpgsql immutable set search_path = '' as $$
declare v_local timestamp; v_month date; v_day integer; v_last integer;
begin
  v_local := p_time at time zone 'UTC';
  v_month := date_trunc('month',v_local)::date + make_interval(months=>p_months);
  v_day := extract(day from v_local)::integer;
  v_last := extract(day from (v_month + interval '1 month - 1 day'))::integer;
  return ((v_month + (least(v_day,v_last)-1) + (v_local::time)) at time zone 'UTC');
end $$;

revoke all on function public.owner_update_pricing(char,numeric,integer) from public,anon,authenticated;
grant execute on function public.owner_update_pricing(char,numeric,integer) to authenticated;
revoke all on function public.tenant_submit_payment(uuid,numeric,char,text,integer) from public,anon;
grant execute on function public.tenant_submit_payment(uuid,numeric,char,text,integer) to authenticated;
revoke all on function public.owner_verify_payment(uuid,boolean,text,text) from public,anon,authenticated;
grant execute on function public.owner_verify_payment(uuid,boolean,text,text) to authenticated;
revoke all on function public.mark_platform_notification_read(uuid) from public,anon;
grant execute on function public.mark_platform_notification_read(uuid) to authenticated;
revoke all on function public.owner_platform_overview() from public,anon,authenticated;
grant execute on function public.owner_platform_overview() to authenticated;
revoke all on function public.owner_create_support_grant(uuid,text,text,integer) from public,anon,authenticated;
grant execute on function public.owner_create_support_grant(uuid,text,text,integer) to authenticated;
revoke all on function public.add_calendar_months(timestamptz,integer) from public,anon,authenticated;
grant execute on function public.add_calendar_months(timestamptz,integer) to authenticated,service_role;
commit;
