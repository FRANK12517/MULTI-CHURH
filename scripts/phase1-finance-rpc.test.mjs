import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createSupabaseRepositories } from '../backend-repositories.js';

const sql = await readFile(new URL('../backend/supabase/migrations/202612280002_phase1_finance_rpcs.sql', import.meta.url), 'utf8');

const methods = [
  ['getCurrencySettings', 'finance_get_currency_settings', []],
  ['setCurrencySettings', 'finance_set_currency_settings', [{ currencyCode: 'GHS', minorUnitExponent: 2 }]],
  ['listMembers', 'finance_list_members', []],
  ['listFinancialRecords', 'finance_list_records', [{ status: 'approved' }]],
  ['createPaymentSetup', 'finance_create_payment_setup', [{ name: 'Annual conference levy', amountMinor: 10000, cadence: 'annual' }, 'request-key-0007']],
  ['submitPayment', 'finance_submit_payment', [{ amountMinor: 2500, memberId: '00000000-0000-0000-0000-000000000001' }, 'request-key-0001']],
  ['reviewPayment', 'finance_review_payment', ['00000000-0000-0000-0000-000000000001', 'approve', '', 'request-key-0002']],
  ['allocatePayment', 'finance_allocate_payment', ['00000000-0000-0000-0000-000000000001', [], 'request-key-0003']],
  ['listPaymentSetups', 'finance_list_payment_setups', []],
  ['assignPaymentSetup', 'finance_assign_payment_setup', ['00000000-0000-0000-0000-000000000001', [], 'request-key-0004']],
  ['listObligations', 'finance_list_obligations', [{}]],
  ['settlePaymentSetup', 'finance_settle_payment_setup', ['00000000-0000-0000-0000-000000000001', 100, 'GHS', 'request-key-0005']],
  ['getSettlementSummary', 'finance_settlement_summary', [{}]],
  ['listReceipts', 'finance_list_receipts', [{}]],
  ['createReceiptPreview', 'finance_receipt_preview', ['00000000-0000-0000-0000-000000000001']],
  ['getFinancialReport', 'finance_report', [{}]],
  ['listFuneralObligations', 'finance_list_funeral_obligations', []],
  ['recordFuneralPayment', 'finance_record_funeral_payment', ['00000000-0000-0000-0000-000000000001', 100, 'GHS', 'request-key-0006']],
];

test('every finance adapter method has a matching migration RPC and preserves its argument contract', async () => {
  const calls = [];
  const auth = {
    requireSession: async () => {},
    getActiveContext: () => ({ tenantId: '00000000-0000-0000-0000-0000000000aa', role: 'Steward' }),
    rpc: async (name, args) => { calls.push({ name, args }); return { data: {} }; },
  };
  const finance = createSupabaseRepositories(auth).FinanceRepository;
  for (const [method, expectedRpc, args] of methods) {
    await finance[method](...args);
    assert.equal(calls.at(-1).name, expectedRpc, `${method} RPC name`);
    assert.equal(calls.at(-1).args.p_tenant, '00000000-0000-0000-0000-0000000000aa');
    assert.match(sql, new RegExp(`create function public\\.${expectedRpc}\\s*\\(`, 'i'), `${expectedRpc} exists in forward migration`);
  }
});

test('forward migration makes financial writes atomic, scoped and auditable', () => {
  assert.match(sql, /^begin;$/im);
  assert.match(sql, /commit;\s*$/i);
  assert.match(sql, /auth\.uid\(\)/i);
  assert.match(sql, /current_tenant_entitlement\(p_tenant\)/i);
  assert.match(sql, /platform_suspended/i);
  assert.match(sql, /pg_advisory_xact_lock/i);
  assert.match(sql, /for update/i);
  assert.match(sql, /finance_audit_events/i);
  assert.match(sql, /set search_path = ''/i);
  assert.match(sql, /revoke all on function public\.phase1_begin_operation[\s\S]*?from public,anon,authenticated/i);
  assert.doesNotMatch(sql, /grant\s+(?:insert|update|delete|all)\s+on\s+public\.(?:finance_|member_|tenant_)/i);
});

test('allocation and settlement code enforces credit, obligation and currency snapshots', () => {
  assert.match(sql, /v_total>v_remaining/i);
  assert.match(sql, /v_amount>v_obligation\.amount_minor-v_obligation\.settled_minor/i);
  assert.match(sql, /currency snapshots must match/i);
  assert.match(sql, /settlement exceeds outstanding amount/i);
  assert.match(sql, /'payment_setup','Payment setup settlement'/i);
  assert.match(sql, /finance_revenue_analysis[\s\S]*analysis_kind text not null check \(analysis_kind = 'tithe'\)/i);
  assert.match(sql, /phase1_guard_financial_snapshots/i);
});

test('SQL dollar-quoted bodies are paired and migration transaction is closed', () => {
  const tokens = sql.match(/\$\$/g) || [];
  assert.equal(tokens.length % 2, 0, 'each SQL function body has a closing $$');
  assert.equal((sql.match(/^create function public\./gim) || []).length, methods.length + 6);
});
