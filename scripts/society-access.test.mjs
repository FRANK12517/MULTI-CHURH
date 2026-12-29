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
  const html = (await readFile(new URL('../index.html', import.meta.url), 'utf8')).replace(/\r\n/g, '\n');
  const picker = html.slice(html.indexOf('function renderPick('), html.indexOf('function renderReg()'));
  for (const label of societyRoleOptions) assert.match(picker, new RegExp(label.replace(/[.*+?^${}()|[\\]\\]/g, '\\$&')));
  assert.match(picker, /id="fkt-role"/);
  assert.doesNotMatch(picker, /id="fkt-so"|>Continue</);
  assert.match(picker, /placeholder="Enter your registered society code"/);
  assert.doesNotMatch(picker, /id="fkt-oc"[^>]*value="1111"/);
  assert.match(picker, /id="fkt-oc-go" type="button">Open society/);
  assert.match(picker, /\$\('#fkt-oc', box\)\.onkeydown.*ev\.key === 'Enter'/);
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

test('Demo gate shows all six roles and enters directly without a PIN or password', async () => {
  const html = (await readFile(new URL('../index.html', import.meta.url), 'utf8')).replace(/\r\n/g, '\n');
  const start = html.indexOf("if(window.FK_DEMO){\n gate.querySelector('.fkr-real').hidden=true;");
  const end = html.indexOf("var pick='';", start);
  assert.ok(start >= 0 && end > start);
  const demoGate = html.slice(start, end);
  for (const role of ['Rev Minister', 'Steward (Society Steward)', 'Administrator', 'Organizational Head', 'Class Leader', 'Member']) {
    assert.ok(demoGate.includes(role), `missing Demo role ${role}`);
  }
  assert.match(demoGate, /data-q/);
  assert.match(demoGate, /No password or Access PIN is needed/);
  assert.doesNotMatch(demoGate, /type=['\"]password|Verify and continue/);
  const submit = html.slice(html.indexOf('function submitDemoLogin('), html.indexOf('async function submitLogin('));
  assert.match(submit, /if\(!window\.FK_DEMO\)/);
  assert.match(submit, /enter\(role\)/);
  assert.doesNotMatch(submit, /FkTenant\.signIn|checkPin|verify/);
  assert.match(html, /function enter\(roleOverride\).*?!window\.FK_DEMO&&denyBlockedSession/);
});

test('Real Society role sign-in still requires Supabase Auth and active tenant entitlement', async () => {
  const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');
  const start = html.indexOf('async function submitLogin(');
  const end = html.indexOf("gate.querySelectorAll('[data-r]')", start);
  const realGate = html.slice(start, end);
  assert.match(realGate, /FkSupabase\.signIn/);
  assert.match(realGate, /resolveMemberships/);
  assert.match(realGate, /activateMembership/);
  assert.match(realGate, /realMemberConsole/);
  assert.match(realGate, /!email\.trim\(\)\|\|!password/);
  assert.match(html, /function dispatch\(first\).*?!window\.FK_DEMO&&denyBlockedSession/);
});

test('duplicate legal footer is removed while the sidebar About & Legal modal remains available', async () => {
  const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');
  const start = html.indexOf('function ensureUi(){');
  const end = html.indexOf('window.FkOpenConnexioLegal=open;', start);
  const ensure = html.slice(start, end);
  assert.match(ensure, /querySelectorAll\('\.connexio-legal-bar,\.connexio-copyright'\)/);
  assert.doesNotMatch(ensure, /function legalBar|appendChild\(gb\)|appendChild\(eb\)|#root footer/);
  assert.match(ensure, /if\(window\.FK_DEMO\)\{if\(notice\)notice\.remove\(\)\}/);
  assert.match(ensure, /else if\(sign&&!notice\)/);
  assert.match(ensure, /about\.textContent='i About & Legal'/);
  assert.match(html, /data-connexio-legal=\"about\"/);
  assert.match(html, /function open\(kind\)/);
  assert.match(html, /terms:\{title:'Terms of Use'/);
  assert.match(html, /privacy:\{title:'Privacy Policy'/);
  assert.match(html, /copyright:\{title:'Copyright Notice'/);
  assert.match(html, /closest\('\[data-connexio-legal\]'\)/);
});

test('shared Society header has one responsive logo and one location/year line', async () => {
  const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');
  const sealStart = html.indexOf('window.fkChurchSeal=function');
  const linesStart = html.indexOf('window.fkLines=function', sealStart);
  const documentWrite = html.indexOf("document.write('<style>'+window.fkCSS+'</style>');", linesStart);
  const logo = html.slice(sealStart, linesStart);
  const shared = html.slice(linesStart, documentWrite);
  const previewStart = html.indexOf('function pvHTML(p)');
  const previewEnd = html.indexOf('function processLogo', previewStart);
  const preview = html.slice(previewStart, previewEnd);
  const cssStart = html.indexOf('window.fkCSS=');
  const cssEnd = html.indexOf("window.FK_CHURCH_SEAL=", cssStart);
  const headerCss = html.slice(cssStart, cssEnd);
  assert.doesNotMatch(logo, /Official seal of The Methodist Church Ghana/);
  assert.match(logo, /alt=\\?"Methodist Church Ghana emblem/);
  assert.match(logo, /onerror=\\?"this.remove\\?\(\\?\)/);
  assert.equal((shared.match(/class=\\?"fk-doc-sub/g) || []).length, 1);
  assert.match(shared, /region_or_state\|\|p\.region/);
  assert.match(shared, /fkChurchSeal\(p\.logo\)/);
  assert.match(shared, /fk-official-document-row/);
  assert.match(preview, /fkLines\(p\)/);
  assert.doesNotMatch(preview, /church-sub|church-logo-slot/);
  assert.match(headerCss, /aspect-ratio:1\/1/);
  assert.match(headerCss, /object-fit:contain/);
  assert.match(headerCss, /grid-template-areas/);
  assert.match(headerCss, /church-head \.church-sub,\.church-head \.church-sub span\{grid-area:sub/);
  assert.match(headerCss, /color:#FACC15!important/);
  assert.match(headerCss, /\.fk-doc-sub\{[^}]*color:#FACC15!important/);
  assert.match(headerCss, /\.fk-doc-sub b\{font-weight:800;color:#FACC15!important/);
  assert.match(html, /children:\[t\.town,", ",t\.region_or_state\|\|t\.region,"/);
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
