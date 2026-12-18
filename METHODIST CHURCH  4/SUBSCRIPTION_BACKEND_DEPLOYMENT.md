# Secure Subscription Backend: Deployment Requirements

## Current status

The delivered application is static HTML. Its System Owner registry, subscriptions, notices, payments, and access gates are browser-local demo state. They are editable by the user, are not shared across devices, and cannot enforce access against other sessions. No secure central subscription service is included.

## Required production components

1. **Identity and authorization:** authenticate System Owners on a trusted server; store password hashes using a modern password-hashing scheme; use MFA for owner accounts; authorize every owner and society request server-side. Never trust a tenant ID, role, or subscription status supplied by the browser.
2. **Shared persistence:** use a server database with records for societies/tenants, subscription periods, payment references and verification, manual access decisions and reasons, notices, and append-only audit events. Scope every query by the authenticated tenant or an authorized System Owner.
3. **Access checks:** derive the tenant from the authenticated session and check active status and entitlement on every protected API request. Revoking a tenant must invalidate or re-check existing sessions, not merely hide the client UI. Return a clear forbidden/expired response while preserving read-only support flows only if explicitly designed.
4. **Trial and time:** create the one-month period in the server transaction at registration, using UTC timestamps and a defined calendar-month policy. Use server time for expiry. Run a scheduled worker for expiry and advance notices; make it idempotent and record each state transition.
5. **Payments:** record submitted references as pending. A System Owner or verified payment provider must confirm them before extending access. Keep reference, amount, currency, period, verifier, and timestamps in an auditable record. The HTML demo's manual payment entry is not proof of funds received.
6. **Security and operations:** use HTTPS, CSRF protection for cookie sessions, rate limiting, secure secret storage, least-privilege database credentials, backups, retention rules, monitoring, and tested restore procedures. Avoid putting member or financial data in notification payloads unless needed.

## Suggested API surface (not implemented)

- `POST /api/owner/session` — authenticate an owner and establish a secure session.
- `GET /api/owner/societies` — search/filter paginated societies and current server-calculated subscription state.
- `POST /api/owner/societies/{id}/extensions` — extend an entitlement with required amount/period/reason and payment verification metadata.
- `POST /api/owner/societies/{id}/access` — activate, deactivate, lock, or unlock with actor, reason, and audit event.
- `GET /api/owner/notices` and `POST /api/owner/notices/{id}/read` — retrieve and acknowledge persistent notices.
- `GET /api/session/entitlement` — return current server-calculated access state for the signed-in tenant; invoke again on focus/resume and before protected operations.

All endpoints need server-derived identity and authorization, input validation, tenant-scoped database access, and audit logging. The browser should treat its cached subscription status as display-only.

## Data model and migration

Before writing a migration, select the production database and inspect the existing backend schema. The supplied app has no server or database schema, so there is no safe existing schema to migrate and no SQL migration is included. A target schema should use stable society IDs, UTC period start/end timestamps, separate manual suspension and active/deactivated state, payment verification status, idempotency keys, and append-only audit records. Import existing localStorage only through a supervised, validated migration tool; do not accept browser claims as authoritative payment or access history.

## Rollout sequence

1. Choose backend framework, database, hosting, identity provider, and payment verification process.
2. Design and review the schema and migration/import plan against the real deployment data.
3. Implement server-side sessions, owner APIs, entitlement middleware, audit logging, and the expiry worker.
4. Add API calls to the existing HTML while retaining an explicitly labeled offline demo mode only where required.
5. Test tenant isolation, roles, concurrent changes, expiry boundaries, payment verification, lock propagation to existing sessions, backup/restore, and failure recovery.
6. Deploy behind HTTPS, provision secrets and scheduled jobs, import reviewed data, then monitor and reconcile subscriptions before enabling enforcement.

The current deliverable implements none of those server components. Production access control remains unimplemented until a backend and deployment environment are provided.
