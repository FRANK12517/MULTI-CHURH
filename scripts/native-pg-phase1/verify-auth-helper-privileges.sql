-- Run immediately after migrations 002 and 007 in the disposable database.
-- This verifies effective ACLs and an authenticated transaction RPC's nested
-- SECURITY DEFINER call to phase1_authorize.
DO $test$
DECLARE
  v_function oid := 'public.phase1_authorize(uuid,text[])'::regprocedure;
  v_owner name;
BEGIN
  SELECT proowner::regrole::name INTO v_owner FROM pg_catalog.pg_proc WHERE oid=v_function;

  IF has_function_privilege('anon',v_function,'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL anon can execute phase1_authorize';
  END IF;
  IF has_function_privilege('authenticated',v_function,'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL authenticated can execute phase1_authorize';
  END IF;
  IF has_function_privilege('service_role',v_function,'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL service_role can directly execute internal phase1_authorize';
  END IF;
  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_proc p,
      LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
    WHERE p.oid=v_function AND a.grantee=0 AND a.privilege_type='EXECUTE'
  ) THEN
    RAISE EXCEPTION 'FAIL PUBLIC has direct EXECUTE on phase1_authorize';
  END IF;
  IF NOT has_function_privilege(v_owner,v_function,'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL function owner lost helper EXECUTE';
  END IF;
END
$test$;

BEGIN;
INSERT INTO auth.users(id) VALUES ('91000000-0000-4000-8000-000000000001')
ON CONFLICT (id) DO NOTHING;
INSERT INTO public.tenants(id,tenant_code,society_name,diocese)
VALUES ('91000000-0000-4000-8000-000000000002','RPC-CHECK','RPC privilege checkpoint','Local test')
ON CONFLICT (id) DO NOTHING;
INSERT INTO public.tenant_memberships(tenant_id,user_id,role)
VALUES ('91000000-0000-4000-8000-000000000002','91000000-0000-4000-8000-000000000001','steward')
ON CONFLICT (tenant_id,user_id) DO NOTHING;
INSERT INTO public.subscriptions(tenant_id,registered_at,trial_started_at,original_trial_ends_at,
  current_period_starts_at,current_period_ends_at,entitlement)
VALUES ('91000000-0000-4000-8000-000000000002',now(),now(),now()+interval '30 days',
  now(),now()+interval '30 days','trial')
ON CONFLICT (tenant_id) DO NOTHING;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000001',false);
SELECT set_config('request.jwt.claim.role','authenticated',false);
DO $test$
DECLARE v_result jsonb;
BEGIN
  v_result := public.finance_get_currency_settings('91000000-0000-4000-8000-000000000002');
  IF v_result->>'currencyCode' <> 'GHS' THEN
    RAISE EXCEPTION 'FAIL authorized finance RPC could not invoke internal helper: %',v_result;
  END IF;
END
$test$;
RESET ROLE;
ROLLBACK;

\echo 'PASS: helper ACL excludes PUBLIC, anon, authenticated and service_role; owner and authorized RPC invocation remain functional.'
