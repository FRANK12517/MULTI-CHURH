const test = require('node:test');
const assert = require('node:assert/strict');
const source = require('node:fs').readFileSync(require('node:path').join(__dirname, 'finance-preview.js'), 'utf8');
const Preview = new Function('module', 'exports', source + '\nreturn module.exports;')({ exports: {} }, {});

test('supports the configured currency set, symbols, and exponent rules', () => {
  assert.deepEqual(Object.keys(Preview.currencies), ['GHS', 'USD', 'GBP', 'EUR', 'NGN', 'ZAR', 'CAD', 'AUD', 'XOF', 'XAF', 'KES', 'JPY']);
  assert.equal(Preview.currencies.GHS.digits, 2);
  assert.equal(Preview.currencies.XOF.digits, 0);
  assert.equal(Preview.currencies.JPY.digits, 0);
  assert.equal(Preview.currencies.GHS.symbol, 'GH₵');
  assert.equal(Preview.currencies.USD.symbol, '$');
});

test('formats each amount using its own currency locale and precision', () => {
  assert.match(Preview.formatAmount(1234.5, 'GHS'), /GH₵/);
  assert.match(Preview.formatAmount(1234.5, 'USD', 'en-US'), /^\$1,234\.50$/);
  assert.match(Preview.formatAmount(1234, 'JPY'), /^¥/);
  assert.equal(Preview.formatAmount(Number.NaN, 'GHS'), 'Currency verification required');
});

test('converts amounts to and from minor units with half-up rounding', () => {
  assert.equal(Preview.amountToMinorUnits('1.005', 'USD'), 101);
  assert.equal(Preview.amountToMinorUnits('1.004', 'USD'), 100);
  assert.equal(Preview.amountToMinorUnits(1.5, 'JPY'), 2);
  assert.equal(Preview.minorUnitsToAmount(101, 'USD'), 1.01);
  assert.throws(() => Preview.amountToMinorUnits('not-money', 'GHS'), /valid non-negative/);
  assert.throws(() => Preview.amountToMinorUnits(1, 'ZZZ'), /supported ISO 4217/);
});

test('exposes the complete repository contract and an explicitly non-authoritative adapter', async () => {
  const repo = Preview.createPreviewRepository();
  assert.equal(Preview.assertRepositoryContract(repo), repo);
  assert.equal(repo.mode, 'preview');
  assert.equal(repo.authoritative, false);
  assert.equal(repo.persistent, false);
  assert.equal(repo.capabilities.persistedWrites, false);
  assert.equal(Preview.contractMethods.length, 17);
});

test('changing the preview default does not reinterpret existing transaction currency', async () => {
  const repo = Preview.createPreviewRepository();
  const before = await repo.listFinancialRecords();
  const result = await repo.setCurrencySettings('USD');
  const after = await repo.listFinancialRecords();
  assert.equal(result.persisted, false);
  assert.equal(result.simulated, true);
  assert.equal((await repo.getCurrencySettings()).currencyCode, 'USD');
  assert.deepEqual(after.map(row => row.currencyCode), before.map(row => row.currencyCode));
  assert.equal((await repo.getCurrencySettings()).currencyCode, 'USD');
  assert.deepEqual((await repo.getFinancialReport()).totalsByCurrency, { GHS: 12000, USD: 2500 });
});

test('financial report totals are partitioned by currency with no conversion', async () => {
  const report = await Preview.createPreviewRepository().getFinancialReport();
  assert.deepEqual(Object.keys(report.totalsByCurrency).sort(), ['GHS', 'USD']);
  assert.equal(report.conversionApplied, false);
  assert.equal(report.demonstrationData, true);
});

test('payment submissions are simulated and replay-safe in memory', async () => {
  const repo = Preview.createPreviewRepository();
  const first = await repo.submitPayment({ memberId: 'DEMO-MEM-001', amount: '5.00', currencyCode: 'GHS', reference: 'TEST-1' }, 'key-submit-1');
  const replay = await repo.submitPayment({ memberId: 'DEMO-MEM-001', amount: '5.00', currencyCode: 'GHS', reference: 'TEST-1' }, 'key-submit-1');
  assert.equal(first.persisted, false);
  assert.equal(first.payment.status, 'SIMULATED PENDING');
  assert.equal(replay.replayed, true);
  assert.equal((await repo.listFinancialRecords()).filter(row => row.id === first.payment.id).length, 1);
  await assert.rejects(repo.submitPayment({ memberId: 'DEMO-MEM-001', amount: '5.00', currencyCode: 'USD' }, 'wrong-default'), /match the selected society preview currency/);
});

test('review is simulation-only and receipt preview follows simulated approval', async () => {
  const repo = Preview.createPreviewRepository();
  const submitted = await repo.submitPayment({ memberId: 'DEMO-MEM-001', amount: '10', currencyCode: 'GHS' }, 'review-submit');
  const result = await repo.reviewPayment(submitted.payment.id, 'approve', '', 'review-key');
  const replay = await repo.reviewPayment(submitted.payment.id, 'approve', '', 'review-key');
  assert.equal(result.payment.status, 'SIMULATED APPROVED');
  assert.equal(result.persisted, false);
  assert.equal(result.receipt.status, 'SIMULATED RECEIPT PREVIEW');
  assert.equal(replay.replayed, true);
  const firstReceipt = await repo.createReceiptPreview(submitted.payment.id);
  const secondReceipt = await repo.createReceiptPreview(submitted.payment.id);
  assert.equal(firstReceipt.receipt.id, secondReceipt.receipt.id);
  assert.equal(secondReceipt.replayed, true);
  assert.equal((await repo.listReceipts({ paymentId: submitted.payment.id })).length, 1);
});

test('finance mutations require a request key and workspace settings are protected from browser persistence', async () => {
  const repo = Preview.createPreviewRepository();
  await assert.rejects(repo.submitPayment({ memberId: 'DEMO-MEM-001', amount: '1', currencyCode: 'GHS' }), /request key is required/);
  await assert.rejects(repo.reviewPayment('DEMO-PAY-002', 'approve'), /request key is required/);
  assert.equal(Preview.isFinancialStorageKey('fk_workspaces_v1'), true);
});

test('allocation validates exact member, currency, obligation and payment caps; replay is idempotent', async () => {
  const repo = Preview.createPreviewRepository();
  const result = await repo.allocatePayment('DEMO-PAY-001', [{ obligationId: 'DEMO-OBL-DUES-A', amountMinor: 5000 }], 'alloc-1');
  const summary = await repo.getSettlementSummary({ obligationId: 'DEMO-OBL-DUES-A' });
  const replay = await repo.allocatePayment('DEMO-PAY-001', [{ obligationId: 'DEMO-OBL-DUES-A', amountMinor: 5000 }], 'alloc-1');
  assert.equal(result.persisted, false);
  assert.equal(summary[0].paidMinor, 5000);
  assert.equal(summary[0].balanceMinor, 7000);
  assert.equal(replay.replayed, true);
  assert.equal((await repo.getSettlementSummary({ obligationId: 'DEMO-OBL-DUES-A' }))[0].paidMinor, 5000);
  await assert.rejects(repo.allocatePayment('DEMO-PAY-001', [{ obligationId: 'DEMO-OBL-FUNERAL-C', amountMinor: 100 }], 'alloc-wrong-member'), /tenant and member/);
});

test('Payment Setup assignment uses stable per-member IDs without duplicate obligations', async () => {
  const seed = Preview.createPreviewRepository().snapshot();
  seed.members.push({ id: 'DEMO-MEM-004', name: 'Demo Member D' });
  const repo = Preview.createPreviewRepository(seed);
  const result = await repo.assignPaymentSetup('DEMO-SETUP-DUES', ['DEMO-MEM-004'], 'assign-1');
  const replayWithNewRequestKey = await repo.assignPaymentSetup('DEMO-SETUP-DUES', ['DEMO-MEM-004'], 'assign-2');
  const after = await repo.listObligations({ setupId: 'DEMO-SETUP-DUES', memberId: 'DEMO-MEM-004' });
  assert.equal(result.persisted, false);
  assert.equal(after.length, 1);
  assert.equal(after[0].id, 'DEMO-OBL-DEMO-SETUP-DUES-DEMO-MEM-004');
  assert.equal(replayWithNewRequestKey.obligations.length, 0);
  assert.equal(new Set(after.map(row => row.id)).size, after.length);
});

test('Payment Setup paired settlement updates sample payment and exact obligation together', async () => {
  const repo = Preview.createPreviewRepository();
  const result = await repo.settlePaymentSetup('DEMO-OBL-DUES-B', 2500, 'GHS', 'settle-1');
  const summary = (await repo.getSettlementSummary({ obligationId: 'DEMO-OBL-DUES-B' }))[0];
  const replay = await repo.settlePaymentSetup('DEMO-OBL-DUES-B', 2500, 'GHS', 'settle-1');
  assert.equal(result.persisted, false);
  assert.equal(result.payment.allocations[0].obligationId, 'DEMO-OBL-DUES-B');
  assert.equal(summary.paidMinor, 2500);
  assert.equal(summary.balanceMinor, 9500);
  assert.equal(replay.replayed, true);
  assert.equal((await repo.getSettlementSummary({ obligationId: 'DEMO-OBL-DUES-B' }))[0].paidMinor, 2500);
  await assert.rejects(repo.settlePaymentSetup('DEMO-OBL-DUES-B', 1, 'USD', 'settle-wrong-currency'), /currency must match/);
});

test('funeral payment and settlement summary stay within a currency-specific obligation', async () => {
  const repo = Preview.createPreviewRepository();
  const result = await repo.recordFuneralPayment('DEMO-OBL-FUNERAL-A', 1000, 'GHS', 'funeral-1');
  const summary = (await repo.getSettlementSummary({ obligationId: 'DEMO-OBL-FUNERAL-A' }))[0];
  assert.equal(result.persisted, false);
  assert.equal(summary.paidMinor, 1000);
  assert.equal(summary.currencyCode, 'GHS');
  assert.equal((await repo.listFuneralObligations()).length, 2);
});

test('funeral status is derived from obligation amounts and safely handles legacy rows', async () => {
  const repo = Preview.createPreviewRepository();
  const rows = await repo.listFuneralObligations();
  assert.deepEqual(rows.map(row => row.status), ['DEMO UNPAID', 'DEMO UNPAID']);
  assert.equal(Preview.obligationStatus({ expectedMinor: 5000, paidMinor: 1000 }), 'DEMO PARTIAL');
  assert.equal(Preview.obligationStatus({ expectedMinor: 5000, paidMinor: 5000 }), 'DEMO PAID');
  assert.equal(Preview.obligationStatus({ status: 'paid' }), 'DEMO PAID');
  assert.equal(Preview.obligationStatus({ status: 'partial' }), 'DEMO PARTIAL');
  assert.equal(Preview.obligationStatus({ status: 'outstanding' }), 'DEMO OUTSTANDING');
  assert.equal(Preview.obligationStatus({ status: 'pending' }), 'DEMO PENDING');
  assert.equal(Preview.obligationStatus({ balanceMinor: 0 }), 'DEMO PAID');
  assert.equal(Preview.obligationStatus({ balanceMinor: 2500 }), 'DEMO OUTSTANDING');
  assert.equal(Preview.obligationStatus({}), 'DEMO STATUS UNVERIFIED');
});

test('role simulation exposes only the documented demonstration sections', () => {
  assert.deepEqual(Preview.visibleSectionsForRole('Member'), ['overview', 'receipts']);
  assert.deepEqual(Preview.visibleSectionsForRole('Class Leader'), ['overview', 'payments', 'receipts']);
  assert.deepEqual(Preview.visibleSectionsForRole('Organizational Head'), ['overview', 'payments', 'receipts']);
  assert.deepEqual(Preview.visibleSectionsForRole('Minister'), ['overview', 'payments', 'receipts', 'reports', 'funerals']);
  assert.deepEqual(Preview.visibleSectionsForRole('Church Administrator'), ['overview', 'payments', 'receipts', 'reports', 'setups', 'currency']);
  const steward = Preview.visibleSectionsForRole('Steward');
  for (const section of ['payments', 'review', 'allocations', 'setups', 'funerals', 'currency', 'reports']) assert.ok(steward.includes(section));
  assert.ok(!Preview.visibleSectionsForRole('Member').includes('review'));
  assert.ok(!Preview.visibleSectionsForRole('Class Leader').includes('review'));
});

test('Preview UI keeps its role and notice outside replaced navigation content', () => {
  const source = require('node:fs').readFileSync(require('node:path').join(__dirname, 'finance-preview.js'), 'utf8');
  assert.match(source, /var role = 'Member'/);
  assert.match(source, /roleField\.input\.value = role/);
  assert.match(source, /selectField\.input\.value = settings\.currencyCode/);
  assert.doesNotMatch(source, /finance-preview-banner|PREVIEW MODE ? Financial changes/);
  assert.match(source, /inset:12px 3vw 3vh/);
  assert.match(source, /root\.FinancePreviewRepository = assertRepositoryContract/);
  assert.match(source, /var repository = root\.FinancePreviewRepository/);
  assert.doesNotMatch(source, /root\.FK_FINANCE_PREVIEW_MODE = true/);
  assert.doesNotMatch(source, /^\s*installStorageGuards\(root\)|^\s*watchGlobal\(root/m);
  assert.match(source, /grid-template-columns:repeat\(2,minmax\(0,1fr\)\)/);
  assert.match(source, /max-height:28vh;overflow-y:auto/);
  assert.match(source, /function closeDialog\(\)/);
  assert.match(source, /function openDialog\(\)/);
});

test('browser storage guards block financial localStorage and IndexedDB writes', () => {
  function Storage() { this.values = new Map(); }
  Storage.prototype.setItem = function (key, value) { this.values.set(key, value); };
  Storage.prototype.removeItem = function (key) { this.values.delete(key); };
  Storage.prototype.clear = function () { this.values.clear(); };
  function IDBObjectStore(name) { this.name = name; this.values = []; }
  IDBObjectStore.prototype.put = function (value) { this.values.push(value); return value; };
  IDBObjectStore.prototype.add = IDBObjectStore.prototype.put;
  IDBObjectStore.prototype.delete = function () { return true; };
  IDBObjectStore.prototype.clear = function () { this.values.length = 0; };
  Preview.installStorageGuards({ Storage, IDBObjectStore });
  const storage = new Storage();
  assert.throws(() => storage.setItem('theme', 'dark'), error => error.code === 'FINANCE_PREVIEW_NO_PERSISTENCE');
  assert.throws(() => storage.setItem('frankit_offline_state_v1', '{}'), error => error.code === 'FINANCE_PREVIEW_NO_PERSISTENCE');
  assert.throws(() => storage.removeItem('theme'), error => error.code === 'FINANCE_PREVIEW_NO_PERSISTENCE');
  const records = new IDBObjectStore('records');
  assert.throws(() => records.put({ collection: 'frankit_payments', value: { amountMinor: 100 } }), error => error.code === 'FINANCE_PREVIEW_NO_PERSISTENCE');
  assert.throws(() => records.clear(), error => error.code === 'FINANCE_PREVIEW_NO_PERSISTENCE');
  assert.equal(records.values.length, 0);
});

test('legacy repository facade rejects writes and hides local finance reads', async () => {
  let writes = 0;
  const raw = {
    action: async name => { if (name === 'records.list') return { records: [{ id: 'old' }] }; writes++; return { ok: true }; },
    stateLoad: () => ({ led: [{ amount: 100 }] }),
    stateSave: () => { writes++; },
    memberName: id => id
  };
  const guarded = Preview.guardedObject('FkDB', raw);
  assert.deepEqual(await guarded.action('records.list', { collection: 'fkg_ledger_entries' }), { records: [], preview: true, persisted: false });
  await assert.rejects(guarded.action('records.create', { collection: 'fkg_ledger_entries' }), error => error.code === 'FINANCE_PREVIEW_NO_PERSISTENCE');
  assert.equal(guarded.stateLoad(), null);
  await assert.rejects(guarded.stateSave({}), error => error.code === 'FINANCE_PREVIEW_NO_PERSISTENCE');
  assert.equal(guarded.memberName('DEMO-MEM-001'), 'DEMO-MEM-001');
  assert.equal(writes, 0);
});
