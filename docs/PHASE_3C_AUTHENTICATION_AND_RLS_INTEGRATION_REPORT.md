# Phase 3C Authentication & RLS Integration Report

- **Generated (UTC):** 2026-12-25 10:07:00
- **Target Project:** `methodist-church-finance-test` (`hysbhtdjasgpcieutyeg`, `eu-west-1`)
- **Production Exclusion:** `jjtkndjbodyiklvxehh` — not accessed
- **Migrations In Scope:** `202612180001`, `202612180002`
- **Excluded Migrations:** `202612230001`, `202612240001` — not applied
- **Current Status:** TLS verified; environment preflight pending in Codex; cross-tenant RLS testing on hold
- **Transaction Mode:** Read-only / rolled back (`ROLLBACK`); no `p3c_test_` fixtures created, modified, or deleted

## Identity Mapping
- `p3c-owner`: `acquahk50@gmail.com` (`e4e375d4-0ae5-4a5a-9472-1d9636484b0e`) — platform owner mapping retained untouched
- `p3c-tenant`: `abbanfrank38@gmail.com` (`92ab7706-97b1-4d82-9fe3-5441e8524579`) — tenant member

## TLS & Transport Verification
| Verification | Result |
| --- | --- |
| Client-to-pooler TLS | PASS |
| TLS protocol | TLS 1.3 |
| CA verification | PASS |
| rejectUnauthorized | true |
| PostgreSQL backend SSL from pg_stat_ssl | false, not conclusive evidence about client-side TLS |

## Authenticated RPC Matrix (PostgREST)
| Actor | RPC | Result | Detail |
| --- | --- | --- | --- |
| anon | is_platform_owner | REJECTED (401) | Unauthorized |
| owner | is_platform_owner | ALLOWED | `true` |
| tenant | is_platform_owner | ALLOWED | `false` |
| anon | owner_platform_overview | REJECTED (401) | Unauthorized |
| owner | owner_platform_overview | ALLOWED | Overview JSON returned |
| tenant | owner_platform_overview | REJECTED (403) | Forbidden |
| tenant | current_tenant_ids | ALLOWED | Scoped check succeeded |
| owner | current_tenant_ids | ALLOWED | Scoped check succeeded |

## Rolled-Back SQL Verification (Supabase SQL Editor)
| Metric | Value |
| --- | --- |
| `owner_is_platform_owner` | `true` |
| `owner_visible_records` | `0` |
| `tenant_is_platform_owner` | `false` |
| `tenant_visible_records` | `0` |
| `owner_overview` | `{"server_time":"2026-12-25T00:07:25.331957+00:00","trial_count":0,...}` |

## Guardrails & Limitations
- Active hold overrides earlier fixture authorization; no provisioning, `p3c_test_` fixtures, or Phase 3B migrations applied.
- App/migration source files untouched; no `git commit`, `git push`, or deploy.
- Cross-tenant row-level isolation remains unverified until fixtures are explicitly cleared and executed.
