# Native PostgreSQL Phase 1 verification

These files prepare a disposable local PostgreSQL cluster and test fixture. They do not install PostgreSQL, contact hosted Supabase, or change application migrations.

## Version and requirements

Use PostgreSQL 17, matching the current Supabase default major. Use the newest PostgreSQL 17 minor available from the PostgreSQL Windows downloads page. The migrations use PostgreSQL 10+ features (`GENERATED ... AS IDENTITY`, `hashtextextended`) and built-in RLS, JSONB, UUID, and PL/pgSQL. PostgreSQL 17 is the verification target for closer Supabase compatibility.

Required extension: `pgcrypto`, installed by the prerequisite platform migration in the `extensions` schema. PostgreSQL 17 also supplies `gen_random_uuid()` in core; no `uuid-ossp`, `citext`, or other extension is referenced by the Phase 1 migrations.

The PostgreSQL EDB Windows installer requires Administrator privileges. Select PostgreSQL Server and Command Line Tools (including `initdb`, `pg_ctl`, `psql`, and `createdb`). Do not select a pre-existing cluster's data directory. A binary ZIP can avoid system installation, but must be from the official PostgreSQL Windows download page and unpacked into a new user-writable directory. No installer or archive is included here.

## Compatibility shim boundary

`bootstrap.sql` runs only in the disposable test database. It creates the database roles `anon`, `authenticated`, and `service_role`; `auth.users`; `auth.uid()` and `auth.role()` reading request-claim GUCs; and the `auth` and `extensions` schemas.

The unchanged `202612180001_platform_core.sql` migration is applied first because it defines `tenants`, `tenant_memberships`, `subscriptions`, `current_tenant_ids()`, and `current_tenant_entitlement()` required by the three Phase 1 migrations. The modified local `202612180002_owner_billing_ops.sql` is deliberately not used as a prerequisite; Phase 1 does not depend on its objects.

This shim is adequate for exercising SQL authorization branches when tests `SET ROLE authenticated` and provide synthetic claims. It does not authenticate JWTs, reproduce PostgREST claim injection, emulate GoTrue, or reproduce Supabase's role ownership and default grants exactly. Native PostgreSQL can test actual grants, RLS, triggers, constraints, transaction rollback, and function bodies, but not hosted Supabase Auth end-to-end behavior.

## Prepare and apply

After an authorized PostgreSQL 17 binary installation or portable ZIP is available, use a fresh, disposable cluster. The script binds only to loopback, uses trust authentication only for that temporary cluster, and keeps its data under `%TEMP%`.

From the repository root, supply the directory containing the PostgreSQL binaries:

```powershell
.\scripts\native-pg-phase1\prepare.ps1 -PostgresBinDirectory 'C:\path\to\postgresql\17\bin'
```

The script initializes a new cluster, creates `phase1_native_verify`, loads the compatibility shim, then applies `202612180001_platform_core.sql` followed by the eight Phase 1 migrations with `ON_ERROR_STOP`. It refuses to use an existing data directory because it always creates a GUID-named directory under `%TEMP%`. It does not automatically delete the data directory.

The disposable bootstrap deliberately mirrors the hosted `postgres` defaults observed for objects in `public`: broad table privileges, `USAGE`/`SELECT`/`UPDATE` on sequences, and `EXECUTE` on functions for client roles and `service_role`. It changes defaults only for objects created by local `phase1_admin`; it does not alter hosted or global defaults. Phase 1 migration 001 explicitly revokes all sequence privileges from `PUBLIC`, `anon`, and `authenticated` on every identity sequence it creates. The verification resolves actual sequence names with `pg_get_serial_sequence()` and checks both ACL entries and effective privileges. `service_role` and the sequence owner retain access.

## Migration owner requirement for hosted execution

All Phase 1 migrations that create tables, sequences, policies, triggers, or `SECURITY DEFINER` functions must run under one approved effective migration owner, preferably `postgres`. The role that executes `CREATE FUNCTION ... SECURITY DEFINER` becomes that function's owner and is the identity used by the intended internal helper calls. Use one migration session and verify `SELECT session_user, current_user` before execution and `current_user` remains the intended role for every migration. The role must be able to create objects in the target database and `public` schema (`has_database_privilege(current_user,current_database(),'CREATE')` and `has_schema_privilege(current_user,'public','CREATE')`). After execution, inspect ownership of Phase 1 tables, identity sequences, and all `phase1_%` functions; confirm the intended owner retains `EXECUTE` on `phase1_authorize(uuid,text[])`, while `PUBLIC`, `anon`, `authenticated`, and `service_role` do not. Also verify effective ACLs on the actual identity sequences and tenant membership table. A different object owner or migration role across migrations 002 and 003 can prevent the governance `SECURITY DEFINER` functions from invoking the owner-restricted helper, so a role change between migrations is not acceptable without a separately reviewed ownership design.

Before any future hosted authorization, repeat a read-only preflight of the exact project identity, role memberships/inheritance, applicable `postgres` default privileges, ownership, and administrative dependencies. No hosted inspection or migration is performed by this local bundle.

If any command fails, the script reports the migration and retains the cluster and log for inspection. It does not skip statements or continue to later migrations.

Run the verification SQL shown by the script. When finished, stop the disposable server with the exact `pg_ctl -D <temporary data directory> -m fast -w stop` command printed by the script. Keep or manually remove the disposable temp directory only after review.

## Test limits

`verify.sql` uses synthetic users, tenants, memberships, and records. It covers role grants, RLS, tenant isolation, expired and suspended memberships, member status history, Payment Setup and obligation behavior, payment idempotency, duplicate references, multi-obligation allocation, rollback, tithe analysis, receipts, report output, and funeral payment settlement. The full script was executed against native PostgreSQL 17.12 on 2026-12-28.

The Phase 1 migrations install the new `tenant_member_records` and related governance and finance schema without dropping, renaming, copying, or reconciling legacy `members`, `member_status_history`, class, or organization records. Schema installation is separate from legacy-data reconciliation. Existing records remain in their legacy tables; a separately reviewed reconciliation plan is required before application workflows cut over to the new member model.

It is a single-session script. Separate two-session local checks exercised concurrent payment idempotency and allocation row locking. The status/GUC shim is not a substitute for Supabase Auth integration testing. Logs remain in the local disposable cluster directory and are not application data.
