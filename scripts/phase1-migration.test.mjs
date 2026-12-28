import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const migration = await readFile(new URL('../backend/supabase/migrations/202612280001_phase1_domain_tables.sql', import.meta.url), 'utf8');

test('forward migration defines financial integrity storage and immutable currency snapshots', () => {
  for (const table of ['tenant_member_records','tenant_member_status_history','tenant_currency_settings','finance_payments','payment_setups','member_obligations','finance_payment_allocations','finance_receipts','funeral_obligations','finance_operation_keys','finance_audit_events']) {
    assert.match(migration, new RegExp(`create table public\\.${table}\\b`, 'i'));
  }
  assert.match(migration, /amount_minor bigint not null check \(amount_minor > 0\)/i);
  assert.match(migration, /currency_exponent smallint not null/i);
  assert.match(migration, /primary key \(tenant_id,operation,idempotency_key\)/i);
});

test('domain tables expose scoped reads but no direct browser write grants', () => {
  assert.match(migration, /ENABLE ROW LEVEL SECURITY/i);
  assert.match(migration, /REVOKE ALL ON public\.%I FROM anon, authenticated/i);
  assert.match(migration, /phase1_can_access_tenant\(tenant_id\)/i);
  assert.doesNotMatch(migration, /GRANT (INSERT|UPDATE|DELETE|ALL) ON public\.(finance_|member_|tenant_)/i);
});
