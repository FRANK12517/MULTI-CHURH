# AI Backend Implementation and Deployment Guide

## Current application state

The delivered HTML application is a client-side application. Its existing Meth AI is an offline, rule-based reporting and Q&A feature that reads the signed-in society's local records and applies role and tenant scope in the browser. Birthday Intelligence is also computed locally from member records. The delivered application does not include an AI server, model credentials, or a deployed generative AI service.

Do not put provider API keys in this HTML file or browser storage. A browser-only integration would expose credentials and could send sensitive church and member data to an external provider.

## Recommended backend architecture

Use a same-origin server-side AI gateway between the application and any model provider:

1. The browser sends an authenticated request to the church application's backend.
2. The backend validates the user's session, active tenant, role, and permitted data scope. It must derive these values from trusted server-side identity and authorization records, not accept them as authoritative request fields.
3. The backend retrieves or receives only the minimum data needed for the selected analysis and applies tenant filtering before any model call.
4. The backend calls the selected model provider using a secret held in server-side secret management.
5. The backend validates and bounds the response, records an appropriately minimized audit event, and returns a clearly labeled advisory response.
6. The browser renders the response as untrusted text. It must not execute model output as HTML or as an instruction.

Keep deterministic financial totals, receipt state changes, governance records, role enforcement, and tenant isolation in the existing application/backend business logic. AI output must not post transactions, issue receipts, approve users, or mutate records automatically.

## Suggested API contract

The following is a proposed integration contract; it is not implemented by the delivered HTML:

- `POST /api/ai/insights`
  - Request: a bounded question, report kind, date range, and an optional in-scope group identifier.
  - Authentication: the application's normal authenticated session (prefer secure, HttpOnly, SameSite cookies or an equivalent established mechanism).
  - Authorization: re-check role and tenant scope on every request.
  - Response: `{ "answer": "...", "scope": "...", "generatedAt": "...", "advisory": true }`.
  - Errors: return generic client-safe errors; never include provider credentials, raw prompts containing private data, stack traces, or internal database details.
- Use request-size limits, rate limits, timeouts, and provider spend limits. Treat model output and user prompts as untrusted input.
- Provide an explicit configuration flag to disable the feature and a deterministic fallback to current offline Meth AI behavior when the service is unavailable.

## Privacy and security requirements

- Keep provider credentials on the server and rotate them through a secret manager.
- Require TLS, authenticated sessions, CSRF protection where cookie authentication is used, and server-side authorization on every request.
- Enforce tenant scope in server-side data access; never rely on client-supplied tenant IDs or browser-only checks.
- Minimize, redact, or aggregate personal, financial, pastoral-care, and attendance data before sending any provider request. Obtain church approval for the chosen data processing arrangement and provider retention settings before enabling external processing.
- Avoid logging member-level prompts or responses by default. Define retention and access controls for any operational audit logs.
- Escape model output and render it as text. Do not allow model output to trigger application actions.
- Test cross-tenant isolation, role restrictions, prompt injection handling, provider failures, rate limiting, and audit behavior before deployment.

## Deployment sequence

1. Select a backend runtime and hosting environment already compatible with the church application's authentication and data store.
2. Implement the authenticated gateway and server-side authorization before enabling provider access.
3. Configure the model provider, secret storage, data minimization policy, limits, and feature-disable switch in the deployment environment.
4. Verify the API contract and security requirements in a non-production environment using synthetic test records only.
5. Review privacy, retention, and operational ownership with the church before production activation.
6. Enable for a limited authorized group, monitor errors and costs without collecting unnecessary member details, and retain a quick disable path.

## Not included in this delivery

No backend service, model provider integration, API route, credential management, deployment configuration, or production AI connectivity was added. This guide describes the secure integration work required for genuine server-backed generative AI.
