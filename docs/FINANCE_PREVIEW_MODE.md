# Finance Preview Mode

## User-facing behavior

The page shows this persistent banner:

> PREVIEW MODE — Financial changes are not saved to the live database.

The Finance Preview workspace opens with synthetic demonstration data. Rows and role selectors are explicitly labelled as demo values; they do not represent church members, actual transactions, authentication, or real authorization.

Payment submission, review, allocation, Payment Setup assignment, settlement, currency changes, and funeral payments update only an in-memory demonstration repository. Results say `SIMULATED`, include `persisted: false`, and disappear when the page reloads. Simulated approvals do not create live approvals. Receipt previews are not issued receipts.

Currency reports partition totals by recorded ISO code. The preview performs no exchange-rate conversion. Existing sample records retain their own recorded currency when the demonstration default changes.

## Persistence boundary

`finance-preview.js` does not read or write financial data through `localStorage` or IndexedDB. It creates a fresh in-memory demonstration repository on page load and sets `window.FK_FINANCE_PREVIEW_MODE` before application startup. Preview Mode blocks browser storage writes, deletions, and clears for all keys and IndexedDB stores, so legacy UI code cannot silently save Preview actions there. Reads are not globally blocked; pre-existing browser data may still be visible in legacy screens and is not verified as current or authoritative.

The Preview guard blocks the legacy app's generic database mutations and all browser-storage writes. Existing legacy screens remain outside the new repository interface and may still read pre-existing browser data; they must not be treated as authoritative. The preview workspace is the supported finance review surface for this phase. Any operation outside that surface that is blocked by the guard must be treated as unavailable, not as a failed live transaction.

No Supabase SDK is initialized by the page in this phase. No generated Supabase configuration asset is referenced. Reconnection must be implemented as a separate adapter for `window.FinanceRepository` after backend contract and security verification.

## Known limits

- Demo role selection is visual only and does not authenticate or grant permissions.
- The in-memory workflows validate currency, allocation, obligation, and idempotency behavior for review, but do not prove database atomicity, RLS, membership, entitlement, or cross-session persistence.
- The legacy application still contains non-preview data and UI code. Preview Mode blocks supported legacy finance mutations, but no backend operation is enabled here.
- Reloading the page discards every simulated change by design.
