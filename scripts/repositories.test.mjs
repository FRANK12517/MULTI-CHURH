import test from 'node:test';
import assert from 'node:assert/strict';
import { createSupabaseRepositories } from '../backend-repositories.js';

test('repositories require an authenticated selected context before RPC access', async () => {
  let calls = 0;
  const auth = { requireSession: async () => {}, getActiveContext: () => null, rpc: async () => { calls++; } };
  const repos = createSupabaseRepositories(auth);
  await assert.rejects(repos.FinanceRepository.listFinancialRecords(), /Select and verify an authorized society/);
  assert.equal(calls, 0);
});

test('repository tenant scope comes only from verified active context', async () => {
  const calls = [];
  const auth = { requireSession: async () => {}, getActiveContext: () => ({ tenantId: 'tenant-a', role: 'Steward' }), rpc: async (name, args) => { calls.push({ name, args }); return { data: [] }; } };
  const repos = createSupabaseRepositories(auth);
  await repos.FinanceRepository.listFinancialRecords({ tenantId: 'attacker-tenant' });
  assert.equal(calls[0].args.p_tenant, 'tenant-a');
  assert.equal(calls[0].name, 'finance_list_records');
});

test('a supplied tenant argument cannot replace the verified tenant scope', async () => {
  const calls = [];
  const auth = { requireSession: async () => {}, getActiveContext: () => ({ tenantId: 'tenant-a', role: 'Steward' }), rpc: async (name, args) => { calls.push({ name, args }); return { data: [] }; } };
  const repos = createSupabaseRepositories(auth);
  await repos.FinanceRepository.listFinancialRecords({ tenantId: 'tenant-b', p_tenant: 'tenant-c' });
  assert.equal(calls[0].args.p_tenant, 'tenant-a');
});

test('backend errors are visible and not converted to local success', async () => {
  const auth = { requireSession: async () => {}, getActiveContext: () => ({ tenantId: 'tenant-a', role: 'Steward' }), rpc: async () => ({ error: { message: 'function missing' } }) };
  const repos = createSupabaseRepositories(auth);
  await assert.rejects(repos.FinanceRepository.submitPayment({ amountMinor: 100 }, 'request-key-123'), /finance_submit_payment failed: function missing/);
});

test('member PIN repositories use authenticated tenant RPCs and preserve verified tenant scope', async () => {
  const calls = [];
  const auth = {
    requireSession: async () => {},
    getActiveContext: () => ({ tenantId: 'tenant-a', role: 'Admin' }),
    rpc: async (name, args) => { calls.push({ name, args }); return { data: { verified: true } }; },
  };
  const repos = createSupabaseRepositories(auth);
  await repos.MemberRepository.createWithAccessPin({ displayName: 'Test Member' }, 'operation-create-001');
  await repos.MemberRepository.setAccessPin('member-a', null, 'operation-reset-001');
  await repos.MemberRepository.verifyAccessPin('member-a', 'A-12345', 'class_leader', 'Class 1');
  await repos.TenantRepository.verifyRolePin('class_leader', 'A-12345', 'Class 1');
  assert.deepEqual(calls.map(call => call.name), [
    'members_create_with_access_pin', 'members_access_pin_set', 'members_access_pin_verify', 'tenant_verify_role_pin',
  ]);
  assert.ok(calls.every(call => call.args.p_tenant === 'tenant-a'));
  assert.equal(calls[1].args.p_pin, null);
  assert.equal(calls[2].args.p_scope_name, 'Class 1');
  assert.equal(calls[3].args.p_tenant, 'tenant-a');
  assert.equal(calls[3].args.p_role, 'class_leader');
});

test('tenant scope listing and location writes are routed through authenticated tenant RPCs', async () => {
  const calls = [];
  const auth = {
    requireSession: async () => {},
    getActiveContext: () => ({ tenantId: 'tenant-b', role: 'Admin' }),
    rpc: async (name, args) => { calls.push({ name, args }); return { data: [] }; },
  };
  const repos = createSupabaseRepositories(auth);
  await repos.TenantRepository.listMemberScopes('organizational_head');
  await repos.TenantRepository.updateLocation('STATE', 'Texas');
  assert.deepEqual(calls, [
    { name: 'tenant_list_member_scopes', args: { p_assignment_type: 'organizational_head', p_tenant: 'tenant-b' } },
    { name: 'tenant_set_location', args: { p_location_type: 'STATE', p_region_or_state: 'Texas', p_tenant: 'tenant-b' } },
  ]);
});
