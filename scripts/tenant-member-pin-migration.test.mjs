import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const migration = await readFile(new URL('../backend/supabase/migrations/202612280009_tenant_location_and_member_access_pins.sql', import.meta.url), 'utf8');

test('location and PIN migration matches the tenant-domain schema', () => {
  assert.match(migration, /alter table public\.tenants[\s\S]*location_type text not null default 'REGION'[\s\S]*region_or_state text/);
  assert.match(migration, /alter table public\.tenant_member_records[\s\S]*access_pin_hash text[\s\S]*pin_updated_at timestamptz/);
  assert.doesNotMatch(migration, /alter table public\.(societies|members)\b/);
});

test('PIN creation and rotation are tenant serialized, hashed, unique, and one-time returned', () => {
  assert.match(migration, /pg_advisory_xact_lock\(hashtextextended\(p_tenant::text\|\|':member-access-pin'/);
  assert.match(migration, /extensions\.crypt\(v_pin,extensions\.gen_salt\('bf',12\)\)/);
  assert.match(migration, /PIN must be 4–16 letters, digits or supported symbols and include a letter or symbol/);
  assert.match(migration, /accessPinAlreadyIssued/);
  assert.match(migration, /members_create_with_access_pin/);
  assert.match(migration, /members_access_pin_set/);
});

test('PIN hash is not granted to browser roles and is removed from member RPC responses', () => {
  assert.match(migration, /revoke select on public\.tenant_member_records from anon, authenticated/);
  assert.match(migration, /grant select \([\s\S]*pin_updated_at\s*\) on public\.tenant_member_records to authenticated/);
  assert.match(migration, /to_jsonb\(m\)-'access_pin_hash'/);
  assert.match(migration, /to_jsonb\(v_row\)-'access_pin_hash'/);
  assert.match(migration, /revoke all on function public\.members_access_pin_verify\([\s\S]*from public,anon,service_role/);
  assert.match(migration, /grant execute on function public\.members_access_pin_verify[\s\S]*to authenticated/);
});

test('PIN verification requires an authenticated member or assigned leader in the active tenant scope', () => {
  assert.match(migration, /v_role:=public\.phase1_authorize\(p_tenant\)/);
  assert.match(migration, /m\.linked_user_id=auth\.uid\(\)/);
  assert.match(migration, /g\.leader_user_id=auth\.uid\(\)/);
  assert.match(migration, /g\.assignment_type=p_assignment_type and g\.scope_name=trim\(p_scope_name\)/);
  assert.match(migration, /create function public\.tenant_verify_role_pin\(p_tenant uuid,p_role text,p_pin text,p_scope_name text default null\)/);
  assert.match(migration, /g\.assignment_type=p_role and g\.scope_name=trim\(p_scope_name\)/);
  assert.match(migration, /revoke all on function public\.tenant_verify_role_pin\([\s\S]*from public,anon,service_role/);
});
