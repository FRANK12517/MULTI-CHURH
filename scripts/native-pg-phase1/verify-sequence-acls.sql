-- Run after migration 001 and again with the complete verification suite.
-- Inventory names are resolved from PostgreSQL rather than assumed from text.
\echo 'Phase 1 identity sequence inventory and ACL checks'
SELECT n.nspname AS schema_name,
       s.relname AS sequence_name,
       t.relname AS owning_table,
       a.attname AS owning_column,
       '202612280001_phase1_domain_tables.sql' AS creating_migration,
       'migration owner and service_role' AS expected_legitimate_users
FROM (VALUES ('tenant_member_status_history','id'),
             ('finance_audit_events','id')) AS x(table_name,column_name)
CROSS JOIN LATERAL (SELECT pg_get_serial_sequence(format('public.%I',x.table_name),x.column_name) AS seq_name) q
JOIN pg_class s ON s.oid=q.seq_name::regclass AND s.relkind='S'
JOIN pg_namespace n ON n.oid=s.relnamespace
JOIN pg_class t ON t.oid=to_regclass(format('public.%I',x.table_name))
JOIN pg_attribute a ON a.attrelid=t.oid AND a.attname=x.column_name AND NOT a.attisdropped
ORDER BY t.relname;

DO $sequence_acl_test$
DECLARE
  v_table text;
  v_column text;
  v_sequence text;
  v_sequence_oid oid;
  v_privilege text;
  v_role text;
  v_expected integer := 0;
BEGIN
  FOR v_table,v_column IN
    SELECT * FROM (VALUES ('tenant_member_status_history','id'),('finance_audit_events','id')) AS expected(table_name,column_name)
  LOOP
    v_expected := v_expected + 1;
    v_sequence := pg_get_serial_sequence(format('public.%I',v_table),v_column);
    IF v_sequence IS NULL THEN
      RAISE EXCEPTION 'FAIL no identity sequence for public.%.%',v_table,v_column;
    END IF;
    v_sequence_oid := v_sequence::regclass;

    IF NOT EXISTS (SELECT 1 FROM pg_class WHERE oid=v_sequence_oid AND relkind='S') THEN
      RAISE EXCEPTION 'FAIL resolved object % is not a sequence',v_sequence;
    END IF;
    IF (SELECT relowner FROM pg_class WHERE oid=v_sequence_oid) <> 'phase1_admin'::regrole THEN
      RAISE EXCEPTION 'FAIL sequence % is not owned by the migration owner phase1_admin',v_sequence;
    END IF;

    FOREACH v_role IN ARRAY ARRAY['anon','authenticated'] LOOP
      FOREACH v_privilege IN ARRAY ARRAY['USAGE','SELECT','UPDATE'] LOOP
        IF has_sequence_privilege(v_role,v_sequence_oid,v_privilege) THEN
          RAISE EXCEPTION 'FAIL % has effective % on %',v_role,v_privilege,v_sequence;
        END IF;
      END LOOP;
    END LOOP;
    FOREACH v_privilege IN ARRAY ARRAY['USAGE','SELECT','UPDATE'] LOOP
      IF has_sequence_privilege('service_role',v_sequence_oid,v_privilege) IS NOT TRUE THEN
        RAISE EXCEPTION 'FAIL service_role lost % on %',v_privilege,v_sequence;
      END IF;
      IF has_sequence_privilege('phase1_admin',v_sequence_oid,v_privilege) IS NOT TRUE THEN
        RAISE EXCEPTION 'FAIL migration owner lost % on %',v_privilege,v_sequence;
      END IF;
      IF EXISTS (
        SELECT 1
        FROM pg_class s
        CROSS JOIN LATERAL aclexplode(coalesce(s.relacl,acldefault('S',s.relowner))) acl
        WHERE s.oid=v_sequence_oid
          AND acl.grantee IN (0,'anon'::regrole::oid,'authenticated'::regrole::oid)
          AND acl.privilege_type=v_privilege
      ) THEN
        RAISE EXCEPTION 'FAIL direct PUBLIC/anon/authenticated % ACL remains on %',v_privilege,v_sequence;
      END IF;
    END LOOP;
  END LOOP;
  IF v_expected <> 2 THEN RAISE EXCEPTION 'FAIL expected exactly two Phase 1 identity sequences, checked %',v_expected; END IF;
END
$sequence_acl_test$;

\echo 'PASS: every Phase 1 identity sequence denies PUBLIC, anon and authenticated while service_role and migration owner retain required access.'
