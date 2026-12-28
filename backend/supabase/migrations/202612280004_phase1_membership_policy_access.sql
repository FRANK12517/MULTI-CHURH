-- Migration 001 establishes this policy before exposing Phase 1 tables whose
-- RLS expressions inspect memberships. Verify it here before granting the
-- application membership SELECT required for membership resolution.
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
    raise exception 'Tenant membership self-read policy must exist before authenticated access is granted';
  end if;
end
$migration$;

revoke all privileges on table public.tenant_memberships from public, anon, authenticated;
revoke all privileges (tenant_id,user_id,role,enabled,platform_suspended,created_at)
  on table public.tenant_memberships from public, anon, authenticated;
grant select on public.tenant_memberships to authenticated;

commit;
