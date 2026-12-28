import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createSupabaseRepositories } from '../backend-repositories.js';

const financeSql = await readFile(new URL('../backend/supabase/migrations/202612280002_phase1_finance_rpcs.sql', import.meta.url), 'utf8');
const memberSql = await readFile(new URL('../backend/supabase/migrations/202612280003_phase1_member_governance_rpcs.sql', import.meta.url), 'utf8');
test('member, governance, tenant and subscription RPC adapters resolve to migration functions', async () => {
  const calls = [];
  const auth = {
    requireSession: async () => {},
    getActiveContext: () => ({ tenantId: '00000000-0000-0000-0000-0000000000aa', role: 'Steward' }),
    rpc: async (name, args) => { calls.push({ name, args }); return { data: {} }; },
    resolveMemberships: async () => [],
    checkTenantEntitlement: async () => ({ allowed: true }),
  };
  const repositories = createSupabaseRepositories(auth);
  const cases = [
    [repositories.MemberRepository, 'list', [{}], 'members_list', memberSql],
    [repositories.MemberRepository, 'get', ['00000000-0000-0000-0000-000000000001'], 'members_get', memberSql],
    [repositories.MemberRepository, 'create', [{ memberCode: 'M-1', displayName: 'Member' }, 'request-key-member-1'], 'members_create', memberSql],
    [repositories.MemberRepository, 'update', ['00000000-0000-0000-0000-000000000001', { displayName: 'Updated' }], 'members_update', memberSql],
    [repositories.MemberRepository, 'changeStatus', ['00000000-0000-0000-0000-000000000001', 'inactive', 'Moved away', 'request-key-member-2'], 'members_change_status', memberSql],
    [repositories.MemberRepository, 'statusHistory', ['00000000-0000-0000-0000-000000000001'], 'members_status_history', memberSql],
    [repositories.GovernanceRepository, 'listAssignments', [{}], 'governance_list_assignments', memberSql],
    [repositories.GovernanceRepository, 'assign', [{ assignmentType: 'class_leader' }, 'request-key-governance-1'], 'governance_assign', memberSql],
    [repositories.GovernanceRepository, 'removeAssignment', ['00000000-0000-0000-0000-000000000001', 'Leadership ended'], 'governance_remove_assignment', memberSql],
    [repositories.GovernanceRepository, 'auditHistory', [{}], 'governance_audit_history', memberSql],
    [repositories.TenantRepository, 'current', [], 'tenant_current', memberSql],
    [repositories.TenantRepository, 'updateProfile', [{ societyName: 'Ebenezer' }], 'tenant_update_profile', memberSql],
    [repositories.SubscriptionRepository, 'history', [], 'subscription_history', memberSql],
  ];
  for (const [repository, method, args, rpcName, migration] of cases) {
    await repository[method](...args);
    assert.equal(calls.at(-1).name, rpcName);
    assert.equal(calls.at(-1).args.p_tenant, '00000000-0000-0000-0000-0000000000aa');
    assert.match(migration, new RegExp(`create function public\\.${rpcName}\\s*\\(`, 'i'));
  }
  assert.deepEqual(await repositories.TenantRepository.listMemberships(), []);
  assert.deepEqual(await repositories.SubscriptionRepository.current(), { allowed: true });
});

test('member status and tenant identity cannot be changed through direct update paths', () => {
  assert.match(memberSql, /Member tenant assignment is immutable/i);
  assert.match(memberSql, /must be changed through members_change_status/i);
  assert.match(memberSql, /status history is append-only/i);
  assert.match(memberSql, /set_config\('app\.phase1_status_actor'/i);
  assert.match(memberSql, /effective_at timestamptz not null/i);
  assert.match(memberSql, /tenant, status, ID and leadership assignments cannot be changed/i);
});

test('governance assignments validate tenant role and scope before updating member access fields', () => {
  assert.match(memberSql, /m\.tenant_id=p_tenant and m\.user_id=v_leader and m\.role::text=v_required_role and m\.enabled and not m\.platform_suspended/i);
  assert.match(memberSql, /where m\.tenant_id=p_tenant and m\.user_id=v_leader and m\.role::text=v_required_role/i);
  assert.match(memberSql, /foreign key \(tenant_id,leader_user_id\) references public\.tenant_memberships\(tenant_id,user_id\)/i);
  assert.match(memberSql, /create unique index governance_one_active_assignment_uq/i);
  assert.match(memberSql, /set class_leader_user_id=v_leader/i);
  assert.match(memberSql, /set organization_head_user_id=v_leader/i);
  assert.match(financeSql, /set search_path = ''/i);
  assert.match(memberSql, /set search_path = ''/i);
});
