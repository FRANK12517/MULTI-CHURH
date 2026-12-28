-- Defense in depth for the membership boundary established atomically by
-- migration 001 and checked before the access grant in migration 004. This
-- migration does not replace the policy or widen access.
begin;

do $migration$
declare
  v_roles name[];
  v_command text;
  v_qual text;
begin
  select roles,cmd,qual into v_roles,v_command,v_qual
    from pg_catalog.pg_policies
    where schemaname='public'
      and tablename='tenant_memberships'
      and policyname='tenant_membership_read_self';

  if not found
     or v_command<>'SELECT'
     or v_roles<>array['authenticated']::name[]
     or position('user_id=auth.uid()' in replace(v_qual,' ',''))=0
     or position('is_platform_owner()' in v_qual)=0 then
    raise exception 'Tenant membership self-read policy is missing or has an unexpected definition';
  end if;

  if exists (
    select 1 from pg_catalog.pg_policies p
    where p.schemaname='public'
      and p.tablename='tenant_memberships'
      and p.policyname<>'tenant_membership_read_self'
      and (p.roles @> array['authenticated']::name[] or p.roles @> array['public']::name[])
  ) then
    raise exception 'Unexpected permissive membership policy could widen authenticated visibility';
  end if;
end
$migration$;

-- Reassert the exact client ACL after confirming the narrow policy. Preserve
-- service_role and table-owner access for trusted backend administration.
revoke all privileges on table public.tenant_memberships from public, anon, authenticated;
revoke all privileges (tenant_id,user_id,role,enabled,platform_suspended,created_at)
  on table public.tenant_memberships from public, anon, authenticated;
grant select on table public.tenant_memberships to authenticated;

commit;
