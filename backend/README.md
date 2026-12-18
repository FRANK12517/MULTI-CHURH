# Backend Foundation (Supabase/PostgreSQL)

## Repository assessment

This repository is a collection of standalone HTML versions of the Methodist Church finance application. There is no existing server runtime, package manifest, database schema, migration system, deployment configuration, or test suite. `church-finance_49.html` is the target source named by the supplied specification. Its owner portal is embedded in the HTML and its platform registry/subscription values are browser-local. Existing finance, member, governance, receipt, role, and workspace state is also maintained by the frontend storage/repository layers. The browser cannot enforce tenant isolation against a modified client or make a registry visible on other devices.

The supplied deliverable adds a **backend foundation** under `backend/supabase/`: PostgreSQL schema/RLS, transactional provisioning and subscription/access RPCs, and authenticated Edge Function routes. This is not a deployed backend and the existing HTML is not yet migrated to it. Do not treat the local owner portal as production control-plane functionality.

## Architecture

- Supabase Auth authenticates users. Platform owner grants are rows in `platform_owners`; owners must be enrolled by a trusted project operator after identity verification.
- PostgreSQL is the authoritative control plane for tenants, memberships, subscription periods, extensions, payments, notifications, and audit events.
- `tenant_records` is a tenant-keyed JSON envelope for phased migration of current local records. RLS checks membership, active status, lock state, and entitlement for every row operation.
- `owner-api` routes requests with the caller JWT to Postgres; its owner RPCs re-check owner authorization. It does not use a service-role secret.
- `tenant-access` returns a server-time entitlement view for the authenticated tenant member. The frontend must call it and use the same server authorization for every protected data operation.

## Contents

- `supabase/migrations/202612180001_platform_core.sql` — types, tables, RLS, one-month trial provisioning, subscription extension, access control, entitlement RPCs.
- `supabase/functions/owner-api/index.ts` — authenticated registry, payment/audit read routes and owner/provisioning operations.
- `supabase/functions/tenant-access/index.ts` — server-side membership and entitlement check.
- `supabase/config.toml` — Edge Function JWT verification.
- `env.example` — public frontend/Edge Function configuration placeholders. Never put a service-role key in frontend code.

## Local deployment outline

1. Create a dedicated Supabase project and install the Supabase CLI.
2. Review the migration against the project and apply it with `supabase db push` after linking the intended project.
3. Create/authenticate a platform owner through Supabase Auth, then promote that exact verified `auth.users.id` using a trusted SQL session: `insert into public.platform_owners(user_id,display_name) values ('<verified-user-uuid>','<name>');`. Never expose SQL admin credentials to the browser.
4. Set `APP_ORIGIN`, `SUPABASE_URL`, and `SUPABASE_ANON_KEY` in Edge Function secrets and deploy the two functions. Configure Supabase Auth allowed origins and redirect URLs to the exact HTTPS application origin.
5. Wire a separately reviewed frontend authentication/API adapter into the existing HTML. Do not enable production access until owner sign-in, all write/read paths, registration, session revocation, and tenant scoping use the backend.
6. Back up the local data stores, export records per tenant, validate tenant identities and references, import to `tenant_records`, reconcile counts, and retain the source exports. No bulk importer is included because the existing local storage snapshots and mappings must be inspected and reconciled for each device first.

## Not implemented / production blockers

- This is a foundation, not the complete enterprise platform requested. The current HTML is not connected to these endpoints; its owner sign-in and localStorage mutations remain demo behavior.
- The migration does not yet cover detailed relational member, finance, receipt, governance, AI, backup, or report tables. `tenant_records` is a staging envelope and the source application's data model has not been migrated.
- Pricing writes, payment submission/verification, support impersonation, disaster recovery workflows, scheduled expiry execution, platform analytics/Meth AI, login rate limiting/MFA policy, and migration scripts are not complete.
- Supabase secrets, project, production owner identities, payment verification provider, hosting origin, and backup/retention policy are not available in this workspace. No migrations were applied to a live database.
- Until the application is integrated and deployed, do not make production security or availability claims. User-facing operations against the HTML continue to use local browser storage.
