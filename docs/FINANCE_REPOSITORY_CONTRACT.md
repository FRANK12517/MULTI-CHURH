# Finance repository contract

## Status

This document defines the frontend boundary for finance data. The browser implementation in `finance-preview.js` is an in-memory Preview Mode adapter only. No Supabase adapter, schema, RPC, RLS policy, or live persistence is claimed to be verified by this document.

The UI depends on domain operations exposed as `window.FinanceRepository`. A future adapter must implement the same methods without requiring presentation code to import a Supabase client or understand PostgREST responses.

## Frontend operations

The adapter contract is asynchronous and tenant scoped by the authenticated adapter. The browser must not supply a trusted actor role or treat a browser-supplied tenant ID as authorization.

- `getCurrencySettings()` and `setCurrencySettings(input)` — read or change the tenant's default currency for future activity.
- `listMembers()` — return the minimum member identity fields needed by an authorized finance workflow.
- `listFinancialRecords(filters)` — list payment/financial rows with their recorded currency snapshots.
- `submitPayment(input, idempotencyKey)` — submit a payment request and return its canonical status and replay marker.
- `reviewPayment(paymentId, decision, reason, idempotencyKey)` — approve or reject a pending payment with actor, timestamp, reason, and replay metadata.
- `allocatePayment(paymentId, entries, idempotencyKey)` — allocate an approved payment to exact obligation IDs.
- `listPaymentSetups()` and `assignPaymentSetup(setupId, memberIds, idempotencyKey)` — manage setup definitions and create deterministic per-member obligations.
- `listObligations(filters)`, `settlePaymentSetup(obligationId, amountMinor, currencyCode, idempotencyKey)`, and `getSettlementSummary(filters)` — read and settle exact obligation balances.
- `listReceipts(filters)` and `createReceiptPreview(paymentId)` — retrieve canonical receipts or build a non-issued visual preview. A live adapter must issue a receipt only from a canonical approved payment operation.
- `getFinancialReport(filters)` — return totals partitioned by currency. It must never combine unlike currencies without an independently approved conversion contract.
- `listFuneralObligations()` and `recordFuneralPayment(obligationId, amountMinor, currencyCode, idempotencyKey)` — read and settle funeral obligations using the same tenant, member, currency, and idempotency rules.

The Preview adapter adds `mode`, `persistent`, and `capabilities` metadata. Mutations return `persisted: false` and `simulated: true`; a future authoritative adapter must return an explicit canonical result and must not reuse Preview success messages.

## Required backend data model

The following are logical data requirements, not confirmed names of deployed objects:

- Tenant identity and membership records that map the authenticated Supabase user to one or more tenants and database-verified roles.
- Tenant currency settings with an ISO 4217 code, locale, exponent, and effective date.
- Financial payment records with tenant, member, amount in integer minor units, currency snapshot, date, channel, reference, status, and immutable actor/review metadata.
- Payment Setup definitions and per-member obligation rows with expected, paid, and outstanding minor-unit amounts.
- Exact payment-to-obligation allocation or settlement rows. A text label or category match is not an obligation relationship.
- Receipt records tied to canonical approved payments.
- Funeral obligation and payment records with the same immutable currency and tenant/member references.
- An idempotency ledger scoped by tenant, operation, and client key, with a stable response for a replay.

An implementation may use normalized tables or a tenant-record store, but the database contract must preserve these invariants. It must be reviewed against the actual migration set before connection.

## Required RPC or transactional operations

These are required capabilities; these function names are not asserted to exist in Supabase today:

1. Read and update tenant currency settings, with tenant-admin authorization and future-write-only semantics.
2. Submit a payment with server-derived actor/role, tenant membership checks, category/scope validation, integer amount validation, and idempotency.
3. Review a pending payment with role separation, reason validation for rejection, canonical status transition, and idempotent replay.
4. Allocate an approved payment to exact obligation IDs while locking/checking payment and obligation balances, tenant/member/currency equality, and both amount caps.
5. Assign Payment Setup obligations with stable IDs and replay-safe behavior.
6. Settle a Payment Setup payment and its obligation in one database transaction. A partial failure must not save one side only.
7. Return exact settlement history and summaries derived from canonical payment references, not editable cached balance fields.
8. Create/return an immutable receipt snapshot only after canonical approval.
9. Return finance records and reports with every aggregate partitioned by recorded currency.
10. Submit funeral payments against exact funeral obligations with the same atomicity and idempotency rules.

The existing [Phase 3A frontend/backend contract](PHASE_3A_FRONTEND_BACKEND_CONTRACT.md) records that the current transport is not approved for cutover: payment submission validates the requested enabled currency but persists the tenant default currency instead. The current backend contract also lacks Payment Setup, allocation, settlement, expense-ledger, and receipt operations. Those defects and the remaining operations must be validated against the current backend and tests before an adapter is enabled.

## Authorization and RLS requirements

- Every read and write derives `auth.uid()` from the verified Supabase session.
- Tenant access is checked against active membership and database-owned role mappings for every operation.
- Request tenant IDs and role strings are selectors only; SQL/RPC logic verifies them against the authenticated user.
- RLS denies cross-tenant reads and writes on all tenant data, settings, allocations, settlements, and receipts.
- Payment submission, review, allocation, setup assignment, and funeral payment enforce their own operation-specific role and scope rules in a transaction-safe database path.
- Service-role credentials remain server-only. The browser adapter receives only the project's public publishable key through a deployment-time public configuration channel after project identity is verified.
- Suspended/expired entitlement checks must be enforced server-side for the operations that require active entitlement.

## Currency, consistency, and idempotency rules

- Store amounts as safe integer minor units with the exponent resolved from an approved ISO currency registry.
- Snapshot the currency code on each payment, obligation, allocation, settlement, and receipt. Changing a tenant default affects future records only.
- Reject a payment/obligation currency mismatch. Do not silently reinterpret legacy rows with missing currency; mark them unverified and exclude them from verified totals.
- Do not add, compare, or aggregate amounts across currencies. Do not invent or fetch exchange rates in this frontend contract.
- Write a payment and its exact allocation/settlement effects atomically. Verify payment and obligation caps while holding the necessary transaction locks.
- Unique idempotency keys must be tenant- and operation-scoped. Replays return the original canonical result and must not create revenue, receipts, or allocations twice.
- Receipts are immutable snapshots associated with approved payment IDs. A retry must not issue a duplicate receipt.
