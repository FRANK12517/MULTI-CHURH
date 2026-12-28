# Finance Preview Mode

## User-facing behavior

The Finance Preview workspace opens from its launcher without a page-top warning banner. Synthetic demo records and simulation-only actions are identified inside the workspace.

The Finance Preview workspace opens with synthetic demonstration data. Rows and role selectors are explicitly labelled as demo values; they do not represent church members, actual transactions, authentication, or real authorization.

Payment submission, review, allocation, Payment Setup assignment, settlement, currency changes, and funeral payments update only an in-memory demonstration repository. Results say `SIMULATED`, include `persisted: false`, and disappear when the page reloads. Simulated approvals do not create live approvals. Receipt previews are not issued receipts.

Currency reports partition totals by recorded ISO code. The preview performs no exchange-rate conversion. Existing sample records retain their own recorded currency when the demonstration default changes.

## Persistence boundary

`finance-preview.js` creates a fresh in-memory `FinancePreviewRepository` for the overlay. It does not read or write financial data through `localStorage` or IndexedDB, and it does not replace the application `FinanceRepository`, wrap `FkDB`, or block browser storage. The overlay's simulated actions remain isolated from the authenticated tenant repositories and the application's Demo storage.

Reloading discards overlay changes. Other application screens retain their own storage and authentication behavior; records in the overlay remain synthetic and are not authoritative.

## Known limits

- Demo role selection is visual only and does not authenticate or grant permissions.
- The in-memory workflows validate currency, allocation, obligation, and idempotency behavior for review, but do not prove database atomicity, RLS, membership, entitlement, or cross-session persistence.
- The overlay remains a visual demonstration workspace and does not authorize or execute business operations on behalf of the signed-in application user.
- Reloading the page discards every simulated change by design.
