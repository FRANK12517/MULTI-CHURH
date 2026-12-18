# Platform Owner Backend Foundation: Implementation Report

## Repository assessment

The supplied repository contains many standalone HTML revisions, including the requested `church-finance_49.html`. It has no backend runtime, package manifest, database schema, migrations, deployment configuration, or automated test suite. In the target HTML, `FkTenant`'s owner portal and the `fk_platform_v1` / `fk_workspaces_v1` registries use browser storage. Society registration creates a local workspace and seeds its subscription locally. Client-side PIN checks and local role/subscription state cannot enforce access across devices or resist browser modification. Existing finance, membership, receipts, governance, backup, and Meth AI functionality remains frontend/local-data functionality.

## Changes

- Updated the target HTML's **new-society trial** to one calendar month, using UTC month-end-safe arithmetic and the same registration timestamp for its local workspace and trial. Existing trial expiry dates are preserved. The demo reset path and registration/fee copy now say one month.
- Added a visible local-demo warning in the System Owner portal. It no longer implies administrative changes synchronize to every society.
- Added a Supabase/PostgreSQL backend foundation under `backend/`: schema and RLS migration, authenticated Edge Function routes for registry/audit/payment reads and provisioning/access/subscription operations, plus a tenant entitlement route.
- Added platform/tenant tables, owner-only administrative RPC checks, tenant membership scoping, separate activation/lock/subscription fields, idempotency for provisioning/extensions, audit entries, and a scheduled expiry reconciliation RPC.
- Added architecture and deployment notes. No existing data was uploaded or deleted.
- Added a second additive database migration for pricing history/changes, tenant payment submission and owner verification, overview metrics, notification acknowledgment, limited support-grant records, health and migration-run status.
- Expanded the authenticated owner API routes and added a server-only scheduled-expiry worker source. The worker requires the Supabase service role kept in server secrets.

## Verification performed

- **Passed:** Node syntax check for 17 executable inline JavaScript blocks in the updated target HTML (0 syntax errors).
- **Passed:** HTML parser check found no unclosed elements, duplicate static IDs, or unresolved static fragment links.
- **Passed:** Calendar-month helper checks for Jan 31 in leap and non-leap years and Dec 31 year rollover. Time-of-day was preserved.
- **Passed:** Static checks confirmed the backend migration contains RLS, provisioning, owner access/extension, expiry reconciliation, and entitlement routines.
- **Passed:** `git diff --check` reports no whitespace errors in the pending changes.
- **Not run:** PostgreSQL migration application, RLS integration/security tests, Edge Function type-check/deployment, Supabase Auth/payment tests, browser login/workflow tests, and backup/restore. `psql`, Supabase CLI, Deno, and a configured Supabase project are unavailable in the workspace.
- **Not run:** Detailed financial/member/governance regressions; the repository has no automated suite and no live browser test was completed.

## Important scope and security status

The backend is a **foundation only**, not the complete enterprise platform described in the specification. The HTML still uses browser-local owner authentication, tenant registry, and data operations; it is not connected to the backend. The SQL and Edge Functions have not been applied or deployed. There is no production owner enrollment workflow, complete relational migration for finance/member/governance records, frontend Auth/API migration, payment provider reconciliation/webhooks, support data-access workflow, backup/restore service, platform Meth AI, real infrastructure probes, or configured scheduled worker. Support grants only record authorized time-limited requests; they do not impersonate users or expose private tenant records. The database expiration RPC requires a trusted scheduled invocation. Existing records need an inspected, tenant-aware export/import and reconciliation before migration.

Therefore the HTML remains demo-only for System Owner and subscription administration, and this deliverable is not production-ready or production-secure. See [backend/README.md](backend/README.md) for deployment steps and remaining blockers.
