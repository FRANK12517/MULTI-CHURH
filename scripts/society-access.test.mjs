import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import {
  backendRoleForSelection,
  generateMemberAccessPin,
  societyRoleOptions,
  verifyLeaderScope,
} from '../society-access.js';
import { oneTimePinNotice } from '../real-member-console.js';

function sequenceCrypto(sequences) {
  let index = 0;
  return {
    getRandomValues(bytes) {
      bytes.set(sequences[index++]);
      return bytes;
    },
  };
}

test('the six society role labels map to supported tenant membership roles', () => {
  assert.deepEqual(societyRoleOptions, [
    'Rev Minister', 'Society Steward', 'Administrator',
    'Organizational Head', 'Class Leader', 'Member',
  ]);
  assert.deepEqual(societyRoleOptions.map(backendRoleForSelection), [
    'minister', 'steward', 'administrator', 'organizational_head', 'class_leader', 'member',
  ]);
  assert.equal(backendRoleForSelection('Platform Owner'), null);
});

test('society picker exposes the six requested role choices without a direct-open action', async () => {
  const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');
  const picker = html.slice(html.indexOf('function renderPick('), html.indexOf('function renderReg()'));
  for (const label of societyRoleOptions) assert.match(picker, new RegExp(label.replace(/[.*+?^${}()|[\\]\\]/g, '\\$&')));
  assert.match(picker, /id="fkt-role"/);
  assert.match(picker, /Continue/);
  assert.doesNotMatch(picker, /Open Selected Society/);
});

test('society registration provides all Ghana regions and stores region/state metadata', async () => {
  const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');
  const expected = [
    'Ahafo', 'Ashanti', 'Bono', 'Bono East', 'Central', 'Eastern', 'Greater Accra',
    'North East', 'Northern', 'Oti', 'Savannah', 'Upper East', 'Upper West', 'Volta',
    'Western', 'Western North',
  ];
  const form = html.slice(html.indexOf('var GHANA_REGIONS'), html.indexOf('function renderPick('));
  for (const region of expected) assert.ok(form.includes(`'${region}'`), `missing ${region}`);
  assert.match(form, /location_type:\s*locationType/);
  assert.match(form, /region_or_state:\s*regionOrState/);
  assert.doesNotMatch(form, /Member access PIN \*/i);
});

test('demo role gate lists scopes and rejects leaders without a linked assigned member PIN', async () => {
  const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');
  const gate = html.slice(html.indexOf('function demoScopeFields('), html.indexOf("var pill=document.createElement('button')"));
  assert.match(gate, /Select your Class/);
  assert.match(gate, /Select your Organization/);
  assert.match(gate, /FkTenant\.leaders/);
  assert.match(gate, /not assigned to the selected/);
  assert.match(gate, /linked to a registered member/);
  assert.match(gate, /Member Access PIN/);
});

test('member PIN generation always includes a letter and retries tenant duplicates', () => {
  const bytes = Array.from({ length: 16 }, () => new Uint8Array(8).fill(0));
  bytes[8] = new Uint8Array(8).fill(1);
  const pin = generateMemberAccessPin(['AAAAAAAA'], sequenceCrypto(bytes));
  assert.equal(pin, 'BBBBBBBB');
  assert.match(pin, /[A-Za-z]/);
  assert.equal(pin.length, 8);
});

test('PIN generation fails closed without cryptographic randomness', () => {
  assert.throws(() => generateMemberAccessPin([], {}), /cryptographically secure random source/);
});

test('remote registration confirmation names the member and shows the one-time PIN format', () => {
  assert.equal(oneTimePinNotice('Ama Mensah', 'A-7392'), 'Hello "Ama Mensah", your Access PIN is A-7392');
});

test('class and organization login requires the authenticated leader assignment in the selected tenant and scope', () => {
  const assignments = [
    { tenant_id: 'tenant-a', assignment_type: 'class_leader', leader_user_id: 'user-a', scope_name: 'Class 1', active: true },
    { tenant_id: 'tenant-a', assignment_type: 'organizational_head', leader_user_id: 'user-b', scope_name: 'Women Fellowship', active: true },
  ];
  const base = { tenantId: 'tenant-a', authUserId: 'user-a', assignments };
  assert.equal(verifyLeaderScope({ ...base, role: 'class_leader', assignmentType: 'class_leader', scopeName: 'Class 1' }), true);
  assert.equal(verifyLeaderScope({ ...base, role: 'class_leader', assignmentType: 'class_leader', scopeName: 'Class 2' }), false);
  assert.equal(verifyLeaderScope({ ...base, tenantId: 'tenant-b', role: 'class_leader', assignmentType: 'class_leader', scopeName: 'Class 1' }), false);
  assert.equal(verifyLeaderScope({ ...base, role: 'organizational_head', assignmentType: 'organizational_head', scopeName: 'Women Fellowship' }), false);
});
