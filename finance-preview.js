(function (root, factory) {
  'use strict';
  var api = factory();
  if (typeof module === 'object' && module.exports) module.exports = api;
  if (root && root.document) api.install(root, root.document);
})(typeof window !== 'undefined' ? window : null, function () {
  'use strict';

  var currencies = Object.freeze({
    GHS: Object.freeze({ name: 'Ghana Cedi', symbol: 'GH₵', digits: 2, locale: 'en-GH' }),
    USD: Object.freeze({ name: 'United States Dollar', symbol: '$', digits: 2, locale: 'en-US' }),
    GBP: Object.freeze({ name: 'British Pound Sterling', symbol: '£', digits: 2, locale: 'en-GB' }),
    EUR: Object.freeze({ name: 'Euro', symbol: '€', digits: 2, locale: 'en-IE' }),
    NGN: Object.freeze({ name: 'Nigerian Naira', symbol: '₦', digits: 2, locale: 'en-NG' }),
    ZAR: Object.freeze({ name: 'South African Rand', symbol: 'R', digits: 2, locale: 'en-ZA' }),
    CAD: Object.freeze({ name: 'Canadian Dollar', symbol: 'CA$', digits: 2, locale: 'en-CA' }),
    AUD: Object.freeze({ name: 'Australian Dollar', symbol: 'A$', digits: 2, locale: 'en-AU' }),
    XOF: Object.freeze({ name: 'CFA Franc BCEAO', symbol: 'CFA', digits: 0, locale: 'fr-SN' }),
    XAF: Object.freeze({ name: 'CFA Franc BEAC', symbol: 'FCFA', digits: 0, locale: 'fr-CM' }),
    KES: Object.freeze({ name: 'Kenyan Shilling', symbol: 'KSh', digits: 2, locale: 'en-KE' }),
    JPY: Object.freeze({ name: 'Japanese Yen', symbol: '¥', digits: 0, locale: 'ja-JP' })
  });

  var DEMO_TENANT = 'DEMO-TENANT';
  var PREVIEW_NOTICE = 'PREVIEW MODE — Financial changes are not saved to the live database.';
  var MUTATION_METHODS = /^(add|allocate|approve|assign|create|delete|edit|insert|mark|record|reconcile|remove|reject|replace|review|revoke|save|set|submit|sync|update|write|clear|restore|snapshot|retry)/i;
  var FINANCIAL_COLLECTION = /(?:finance|payment|receipt|ledger|levy|allocation|obligation|settlement|revenue|currency|reconcil|funeral)/i;
  var wrappedObjects = typeof WeakMap === 'function' ? new WeakMap() : null;

  function clone(value) {
    if (value == null || typeof value !== 'object') return value;
    if (typeof structuredClone === 'function') {
      try { return structuredClone(value); } catch (e) {}
    }
    return JSON.parse(JSON.stringify(value));
  }

  function codeOf(code) {
    var codeValue = String(code || '').toUpperCase();
    if (!currencies[codeValue]) throw new Error('Choose a supported ISO 4217 currency.');
    return codeValue;
  }

  function amountToMinorUnits(amount, code) {
    var currency = currencies[codeOf(code)];
    var value = typeof amount === 'string' ? Number(amount.trim()) : Number(amount);
    if (!Number.isFinite(value) || value < 0) throw new Error('Enter a valid non-negative amount.');
    var factor = Math.pow(10, currency.digits);
    var scaled = Math.abs(value) * factor;
    var rounded = Math.floor(scaled + 0.5 + Number.EPSILON * Math.max(1, scaled));
    if (!Number.isSafeInteger(rounded)) throw new Error('Amount is too large to represent safely.');
    return value < 0 ? -rounded : rounded;
  }

  function minorUnitsToAmount(minor, code) {
    var currency = currencies[codeOf(code)];
    var value = Number(minor);
    if (!Number.isSafeInteger(value)) throw new Error('Minor-unit amount must be a safe integer.');
    return value / Math.pow(10, currency.digits);
  }

  function formatAmount(amount, code, locale) {
    var currencyCode = codeOf(code);
    var currency = currencies[currencyCode];
    var value = Number(amount);
    if (!Number.isFinite(value)) return 'Currency verification required';
    var formatted = new Intl.NumberFormat(locale || currency.locale, {
      minimumFractionDigits: currency.digits,
      maximumFractionDigits: currency.digits
    }).format(value);
    return currency.digits === 0 ? currency.symbol + ' ' + formatted : currency.symbol + formatted;
  }

  function makeSimulated(result) {
    return Object.assign({ mode: 'preview', persisted: false, simulated: true }, result || {});
  }

  function obligationStatus(row) {
    row = row && typeof row === 'object' ? row : {};
    var expected = Number(row.expectedMinor);
    var paid = Number(row.paidMinor);
    if (Number.isSafeInteger(expected) && expected >= 0 && Number.isSafeInteger(paid) && paid >= 0) {
      var balance = Math.max(0, expected - paid);
      return balance === 0 ? 'DEMO PAID' : paid > 0 ? 'DEMO PARTIAL' : 'DEMO UNPAID';
    }
    var legacy = String(row.status || '').trim().toLowerCase();
    if (/^(demo\s+)?paid$/.test(legacy)) return 'DEMO PAID';
    if (/^(demo\s+)?partial$/.test(legacy)) return 'DEMO PARTIAL';
    if (/^(demo\s+)?unpaid$/.test(legacy)) return 'DEMO UNPAID';
    if (/^(demo\s+)?outstanding$/.test(legacy)) return 'DEMO OUTSTANDING';
    if (/^(demo\s+)?pending$/.test(legacy)) return 'DEMO PENDING';
    var legacyBalance = Number(row.balanceMinor);
    if (Number.isSafeInteger(legacyBalance) && legacyBalance >= 0) return legacyBalance === 0 ? 'DEMO PAID' : 'DEMO OUTSTANDING';
    return 'DEMO STATUS UNVERIFIED';
  }

  function emptyIdempotencyKey(key) {
    return String(key || '').trim();
  }

  function requireIdempotencyKey(key) {
    var value = emptyIdempotencyKey(key);
    if (!value) throw new Error('A request key is required for this simulated finance action.');
    return value;
  }

  function createPreviewRepository(seed) {
    var data = seed ? clone(seed) : {
      currencySettings: { tenantId: DEMO_TENANT, currencyCode: 'GHS', locale: 'en-GH' },
      members: [
        { id: 'DEMO-MEM-001', name: 'Demo Member A' },
        { id: 'DEMO-MEM-002', name: 'Demo Member B' },
        { id: 'DEMO-MEM-003', name: 'Demo Member C' }
      ],
      paymentSetups: [
        { id: 'DEMO-SETUP-DUES', title: 'Monthly Dues', category: 'Monthly Dues', currencyCode: 'GHS', expectedMinor: 12000, memberIds: ['DEMO-MEM-001', 'DEMO-MEM-002'] },
        { id: 'DEMO-SETUP-FUNERAL', title: 'Funeral Contribution', category: 'Funeral', currencyCode: 'GHS', expectedMinor: 5000, memberIds: ['DEMO-MEM-001', 'DEMO-MEM-003'] }
      ],
      payments: [
        { id: 'DEMO-PAY-001', tenantId: DEMO_TENANT, memberId: 'DEMO-MEM-001', amountMinor: 12000, currencyCode: 'GHS', status: 'DEMO APPROVED', date: '2026-12-01', reference: 'SAMPLE-001', allocations: [] },
        { id: 'DEMO-PAY-002', tenantId: DEMO_TENANT, memberId: 'DEMO-MEM-002', amountMinor: 3500, currencyCode: 'GHS', status: 'DEMO PENDING', date: '2026-12-02', reference: 'SAMPLE-002', allocations: [] },
        { id: 'DEMO-PAY-003', tenantId: DEMO_TENANT, memberId: 'DEMO-MEM-003', amountMinor: 2500, currencyCode: 'USD', status: 'DEMO APPROVED', date: '2026-12-03', reference: 'SAMPLE-003', allocations: [] }
      ],
      obligations: [
        { id: 'DEMO-OBL-DUES-A', setupId: 'DEMO-SETUP-DUES', tenantId: DEMO_TENANT, memberId: 'DEMO-MEM-001', expectedMinor: 12000, paidMinor: 0, currencyCode: 'GHS', fund: 'Dues', settlements: [] },
        { id: 'DEMO-OBL-DUES-B', setupId: 'DEMO-SETUP-DUES', tenantId: DEMO_TENANT, memberId: 'DEMO-MEM-002', expectedMinor: 12000, paidMinor: 0, currencyCode: 'GHS', fund: 'Dues', settlements: [] },
        { id: 'DEMO-OBL-FUNERAL-A', setupId: 'DEMO-SETUP-FUNERAL', tenantId: DEMO_TENANT, memberId: 'DEMO-MEM-001', expectedMinor: 5000, paidMinor: 0, currencyCode: 'GHS', fund: 'Funeral', settlements: [] },
        { id: 'DEMO-OBL-FUNERAL-C', setupId: 'DEMO-SETUP-FUNERAL', tenantId: DEMO_TENANT, memberId: 'DEMO-MEM-003', expectedMinor: 5000, paidMinor: 0, currencyCode: 'GHS', fund: 'Funeral', settlements: [] }
      ],
      receipts: [
        { id: 'DEMO-RCP-001', paymentId: 'DEMO-PAY-001', memberId: 'DEMO-MEM-001', amountMinor: 12000, currencyCode: 'GHS', status: 'DEMONSTRATION RECEIPT', date: '2026-12-01' }
      ],
      idempotency: {},
      sequence: 1
    };
    data.idempotency = data.idempotency || {};
    data.sequence = Number(data.sequence || 1);
    var selectedCurrency = codeOf(data.currencySettings.currencyCode || 'GHS');

    function nextId(prefix) {
      var id = 'DEMO-' + prefix + '-' + String(data.sequence++).padStart(4, '0');
      return id;
    }
    function findPayment(id) { return data.payments.find(function (row) { return row.id === id; }); }
    function findObligation(id) { return data.obligations.find(function (row) { return row.id === id; }); }
    function outstanding(obligation) { return Math.max(0, obligation.expectedMinor - obligation.paidMinor); }
    function remember(key, value) { if (key) data.idempotency[key] = clone(value); }
    function replay(key) { return key && data.idempotency[key] ? makeSimulated(Object.assign({}, clone(data.idempotency[key]), { replayed: true })) : null; }

    var repository = {
      mode: 'preview',
      authoritative: false,
      persistent: false,
      capabilities: Object.freeze({ reads: true, simulatedWrites: true, persistedWrites: false, liveAuth: false }),
      currencyCodes: Object.freeze(Object.keys(currencies)),

      async getCurrencySettings() {
        return clone(Object.assign({}, data.currencySettings, { currencyCode: selectedCurrency, currency: currencies[selectedCurrency] }));
      },
      async setCurrencySettings(input) {
        var next = codeOf(typeof input === 'string' ? input : input && input.currencyCode);
        selectedCurrency = next;
        data.currencySettings.currencyCode = next;
        data.currencySettings.locale = currencies[next].locale;
        return makeSimulated({ settings: await this.getCurrencySettings(), message: 'Preview display default changed in memory only.' });
      },
      async listMembers() { return clone(data.members); },
      async listFinancialRecords(filters) {
        var rows = data.payments.slice();
        if (filters && filters.currencyCode) rows = rows.filter(function (row) { return row.currencyCode === codeOf(filters.currencyCode); });
        if (filters && filters.memberId) rows = rows.filter(function (row) { return row.memberId === filters.memberId; });
        return clone(rows);
      },
      async submitPayment(input, idempotencyKey) {
        var key = requireIdempotencyKey(idempotencyKey || input && input.idempotencyKey);
        var prior = replay(key);
        if (prior) return prior;
        var amountMinor = input && input.amountMinor != null ? Number(input.amountMinor) : amountToMinorUnits(input && input.amount, input && input.currencyCode);
        var currencyCode = codeOf(input && input.currencyCode || selectedCurrency);
        if (!Number.isSafeInteger(amountMinor) || amountMinor <= 0) throw new Error('Enter a positive payment amount.');
        if (currencyCode !== selectedCurrency) throw new Error('New preview submissions must match the selected society preview currency.');
        if (!data.members.some(function (member) { return member.id === input.memberId; })) throw new Error('Choose a demonstration member.');
        var payment = { id: nextId('PAY'), tenantId: DEMO_TENANT, memberId: input.memberId, amountMinor: amountMinor, currencyCode: currencyCode, status: 'SIMULATED PENDING', date: input.date || new Date().toISOString().slice(0, 10), reference: String(input.reference || 'PREVIEW').slice(0, 60), allocations: [], simulated: true };
        data.payments.push(payment);
        var result = makeSimulated({ payment: clone(payment), message: 'Submission simulated in memory. It was not saved or sent for real review.' });
        remember(key, result);
        return result;
      },
      async reviewPayment(paymentId, decision, reason, idempotencyKey) {
        var key = requireIdempotencyKey(idempotencyKey);
        var prior = replay(key);
        if (prior) return prior;
        var payment = findPayment(paymentId);
        if (!payment || payment.tenantId !== DEMO_TENANT) throw new Error('Demonstration payment not found.');
        if (payment.status !== 'DEMO PENDING' && payment.status !== 'SIMULATED PENDING') throw new Error('Only a pending demonstration payment can be reviewed.');
        if (decision !== 'approve' && decision !== 'reject') throw new Error('Choose approve or reject.');
        if (decision === 'reject' && String(reason || '').trim().length < 3) throw new Error('Enter a demonstration rejection reason.');
        payment.status = decision === 'approve' ? 'SIMULATED APPROVED' : 'SIMULATED REJECTED';
        payment.reviewReason = String(reason || (decision === 'approve' ? 'Preview approval' : '')).slice(0, 200);
        payment.simulated = true;
        var receipt = null;
        if (decision === 'approve') {
          receipt = { id: nextId('RCP'), paymentId: payment.id, memberId: payment.memberId, amountMinor: payment.amountMinor, currencyCode: payment.currencyCode, status: 'SIMULATED RECEIPT PREVIEW', date: payment.date, simulated: true };
          data.receipts.push(receipt);
        }
        var result = makeSimulated({ payment: clone(payment), receipt: clone(receipt), message: 'Review simulated in memory only. No real approval or receipt was created.' });
        remember(key, result);
        return result;
      },
      async allocatePayment(paymentId, entries, idempotencyKey) {
        var key = requireIdempotencyKey(idempotencyKey);
        var prior = replay(key);
        if (prior) return prior;
        var payment = findPayment(paymentId);
        if (!payment || payment.tenantId !== DEMO_TENANT) throw new Error('Demonstration payment not found.');
        if (payment.status !== 'DEMO APPROVED' && payment.status !== 'SIMULATED APPROVED') throw new Error('Only a demonstrated approved payment may be allocated.');
        if (!Array.isArray(entries) || entries.length === 0) throw new Error('Select at least one demonstration obligation.');
        var seen = Object.create(null), staged = [], total = 0;
        entries.forEach(function (entry) {
          var obligation = findObligation(entry.obligationId);
          var amountMinor = Number(entry.amountMinor);
          if (!obligation || obligation.tenantId !== payment.tenantId || obligation.memberId !== payment.memberId) throw new Error('Allocation must match the payment tenant and member.');
          if (obligation.currencyCode !== payment.currencyCode) throw new Error('Allocation currency must match the payment currency.');
          if (seen[obligation.id]) throw new Error('Duplicate obligation in allocation.');
          if (!Number.isSafeInteger(amountMinor) || amountMinor <= 0 || amountMinor > outstanding(obligation)) throw new Error('Allocation exceeds the demonstration obligation balance.');
          seen[obligation.id] = true;
          staged.push({ obligation: obligation, amountMinor: amountMinor });
          total += amountMinor;
        });
        var alreadyAllocated = payment.allocations.reduce(function (sum, item) { return sum + item.amountMinor; }, 0);
        if (alreadyAllocated + total > payment.amountMinor) throw new Error('Allocation exceeds the demonstration payment amount.');
        staged.forEach(function (item) {
          payment.allocations.push({ obligationId: item.obligation.id, amountMinor: item.amountMinor, currencyCode: payment.currencyCode, simulated: true });
          item.obligation.paidMinor += item.amountMinor;
          item.obligation.settlements.push({ paymentId: payment.id, amountMinor: item.amountMinor, currencyCode: payment.currencyCode, simulated: true });
        });
        var result = makeSimulated({ payment: clone(payment), message: 'Allocation simulated in memory only. No financial record was saved.' });
        remember(key, result);
        return result;
      },
      async listPaymentSetups() { return clone(data.paymentSetups); },
      async assignPaymentSetup(setupId, memberIds, idempotencyKey) {
        var key = requireIdempotencyKey(idempotencyKey);
        var prior = replay(key);
        if (prior) return prior;
        var setup = data.paymentSetups.find(function (row) { return row.id === setupId; });
        if (!setup) throw new Error('Demonstration Payment Setup not found.');
        var ids = Array.from(new Set((memberIds || setup.memberIds || []).map(String)));
        var created = [];
        ids.forEach(function (memberId) {
          if (!data.members.some(function (member) { return member.id === memberId; })) throw new Error('Payment Setup assignment includes an unknown demonstration member.');
          var existing = data.obligations.find(function (row) { return row.setupId === setup.id && row.memberId === memberId; });
          if (existing) return;
          var id = 'DEMO-OBL-' + encodeURIComponent(setup.id) + '-' + encodeURIComponent(memberId);
          var row = { id: id, setupId: setup.id, tenantId: DEMO_TENANT, memberId: memberId, expectedMinor: setup.expectedMinor, paidMinor: 0, currencyCode: setup.currencyCode, fund: setup.category, settlements: [], simulated: true };
          data.obligations.push(row);
          created.push(row);
        });
        var result = makeSimulated({ obligations: clone(created), message: 'Assignments simulated in memory only. No setup or obligation was saved.' });
        remember(key, result);
        return result;
      },
      async listObligations(filters) {
        var rows = data.obligations.slice();
        if (filters && filters.fund) rows = rows.filter(function (row) { return row.fund === filters.fund; });
        if (filters && filters.setupId) rows = rows.filter(function (row) { return row.setupId === filters.setupId; });
        if (filters && filters.memberId) rows = rows.filter(function (row) { return row.memberId === filters.memberId; });
        return clone(rows);
      },
      async settlePaymentSetup(obligationId, amountMinor, currencyCode, idempotencyKey) {
        var key = requireIdempotencyKey(idempotencyKey);
        var prior = replay(key);
        if (prior) return prior;
        var obligation = findObligation(obligationId);
        var value = Number(amountMinor);
        var code = codeOf(currencyCode || obligation && obligation.currencyCode);
        if (!obligation || obligation.tenantId !== DEMO_TENANT) throw new Error('Demonstration obligation not found.');
        if (code !== obligation.currencyCode) throw new Error('Settlement currency must match the obligation currency.');
        if (!Number.isSafeInteger(value) || value <= 0 || value > outstanding(obligation)) throw new Error('Settlement exceeds the demonstration obligation balance.');
        var payment = { id: nextId('PAY'), tenantId: DEMO_TENANT, memberId: obligation.memberId, amountMinor: value, currencyCode: code, status: 'SIMULATED APPROVED', date: new Date().toISOString().slice(0, 10), reference: 'PREVIEW-SETTLEMENT', allocations: [{ obligationId: obligation.id, amountMinor: value, currencyCode: code, simulated: true }], simulated: true };
        var settlement = { paymentId: payment.id, amountMinor: value, currencyCode: code, simulated: true };
        data.payments.push(payment);
        obligation.paidMinor += value;
        obligation.settlements.push(settlement);
        var result = makeSimulated({ payment: clone(payment), obligation: clone(obligation), message: 'Paired settlement simulated atomically in memory only; nothing was saved.' });
        remember(key, result);
        return result;
      },
      async getSettlementSummary(filters) {
        var rows = data.obligations.filter(function (row) {
          return (!filters || !filters.obligationId || row.id === filters.obligationId) && (!filters || !filters.memberId || row.memberId === filters.memberId) && (!filters || !filters.fund || row.fund === filters.fund);
        });
        return clone(rows.map(function (row) { return { obligationId: row.id, setupId: row.setupId, memberId: row.memberId, expectedMinor: row.expectedMinor, paidMinor: row.paidMinor, balanceMinor: outstanding(row), currencyCode: row.currencyCode, status: outstanding(row) === 0 ? 'DEMO PAID' : row.paidMinor ? 'DEMO PARTIAL' : 'DEMO UNPAID', settlements: row.settlements }; }));
      },
      async listReceipts(filters) {
        var rows = data.receipts.slice();
        if (filters && filters.paymentId) rows = rows.filter(function (row) { return row.paymentId === filters.paymentId; });
        return clone(rows);
      },
      async createReceiptPreview(paymentId) {
        var payment = findPayment(paymentId);
        if (!payment || (payment.status !== 'DEMO APPROVED' && payment.status !== 'SIMULATED APPROVED')) throw new Error('A receipt preview needs a demonstrated approved payment.');
        var existing = data.receipts.find(function (row) { return row.paymentId === payment.id; });
        if (existing) return makeSimulated({ receipt: clone(existing), replayed: true, message: 'The existing demonstration receipt preview was returned; no second preview was created.' });
        var receipt = { id: nextId('RCP'), paymentId: payment.id, memberId: payment.memberId, amountMinor: payment.amountMinor, currencyCode: payment.currencyCode, status: 'SIMULATED RECEIPT PREVIEW', date: payment.date, simulated: true };
        data.receipts.push(receipt);
        return makeSimulated({ receipt: clone(receipt), message: 'Receipt preview only. No receipt was persisted or issued.' });
      },
      async getFinancialReport(filters) {
        var rows = data.payments.filter(function (row) { return row.status === 'DEMO APPROVED' || row.status === 'SIMULATED APPROVED'; });
        if (filters && filters.currencyCode) rows = rows.filter(function (row) { return row.currencyCode === codeOf(filters.currencyCode); });
        var totals = Object.create(null);
        rows.forEach(function (row) { totals[row.currencyCode] = (totals[row.currencyCode] || 0) + row.amountMinor; });
        return clone({ totalsByCurrency: totals, transactionCount: rows.length, conversionApplied: false, demonstrationData: true });
      },
      async listFuneralObligations() {
        return clone(data.obligations.filter(function (row) { return row.fund === 'Funeral'; }).map(function (row) {
          return Object.assign({}, row, { status: obligationStatus(row) });
        }));
      },
      async recordFuneralPayment(obligationId, amountMinor, currencyCode, idempotencyKey) {
        var obligation = findObligation(obligationId);
        if (!obligation || obligation.fund !== 'Funeral') throw new Error('Demonstration funeral obligation not found.');
        return this.settlePaymentSetup(obligationId, amountMinor, currencyCode, idempotencyKey);
      },
      snapshot() { return clone(data); }
    };
    return Object.freeze(repository);
  }

  var contractMethods = Object.freeze([
    'getCurrencySettings', 'setCurrencySettings', 'listMembers', 'listFinancialRecords',
    'submitPayment', 'reviewPayment', 'allocatePayment', 'listPaymentSetups',
    'assignPaymentSetup', 'listObligations', 'settlePaymentSetup', 'getSettlementSummary',
    'listReceipts', 'createReceiptPreview', 'getFinancialReport', 'listFuneralObligations',
    'recordFuneralPayment'
  ]);

  function assertRepositoryContract(repository) {
    var missing = contractMethods.filter(function (name) { return !repository || typeof repository[name] !== 'function'; });
    if (missing.length) throw new Error('Finance repository is missing operations: ' + missing.join(', '));
    return repository;
  }

  function visibleSectionsForRole(role) {
    if (role === 'Member') return ['overview', 'receipts'];
    if (role === 'Class Leader' || role === 'Organizational Head') return ['overview', 'payments', 'receipts'];
    if (role === 'Minister') return ['overview', 'payments', 'receipts', 'reports', 'funerals'];
    if (role === 'Church Administrator') return ['overview', 'payments', 'receipts', 'reports', 'setups', 'currency'];
    if (role === 'Steward') return ['overview', 'payments', 'review', 'allocations', 'setups', 'funerals', 'receipts', 'reports', 'currency'];
    return ['overview'];
  }

  function previewError(message) {
    var error = new Error(message || 'Preview Mode blocks persistent financial changes.');
    error.code = 'FINANCE_PREVIEW_NO_PERSISTENCE';
    error.persisted = false;
    return error;
  }

  function isFinancialStorageKey(key) {
    return /(?:frankit_offline_state|frankit_fallback_db|frankit_revenue|frankit_receipt|frankit_payment|fkg_ledger|fkg_lev|mc_payment|finance|settlement|allocation|obligation|currency|receipt|payment|revenue|ledger|levy|workspace)/i.test(String(key || ''));
  }

  function collectionName(value) {
    if (!value || typeof value !== 'object') return '';
    var inner = value.value && typeof value.value === 'object' ? value.value : value;
    return String(value.collection || inner.collection || value.store || inner.store || '');
  }

  function isFinancialValue(value) {
    var name = collectionName(value);
    if (name && FINANCIAL_COLLECTION.test(name)) return true;
    var row = value && value.value && typeof value.value === 'object' ? value.value : value;
    return !!(row && typeof row === 'object' && (
      row.currencyCode || row.amountMinor != null || row.paymentSetupId || row.obligationId ||
      row.allocations || row.settlements || row.receiptNumber
    ));
  }

  function blockMutation() { return Promise.reject(previewError()); }

  function guardedObject(name, value) {
    if (!value || (typeof value !== 'object' && typeof value !== 'function')) return value;
    if (wrappedObjects && wrappedObjects.has(value)) return wrappedObjects.get(value);
    var proxy = new Proxy(value, {
      get: function (target, property, receiver) {
        var method = Reflect.get(target, property, receiver);
        if (name === 'FkDB') {
          if (property === 'action') return function (action, args) {
            var actionName = String(action || '').toLowerCase();
            var collection = args && args.collection || '';
            if (actionName !== 'records.list' && actionName !== 'records.get') return blockMutation();
            if (collection && FINANCIAL_COLLECTION.test(String(collection))) return Promise.resolve({ records: [], preview: true, persisted: false });
            return Reflect.apply(method, target, [action, args]);
          };
          if (property === 'stateLoad') return function () { return null; };
          if (property === 'stateSave') return blockMutation;
          if (property === 'flush' || property === 'persist' || property === 'snapshotNow') return function () { return Promise.resolve(false); };
        }
        if (typeof method === 'function' && MUTATION_METHODS.test(String(property))) return blockMutation;
        return typeof method === 'function' ? method.bind(target) : method;
      }
    });
    if (wrappedObjects) { wrappedObjects.set(value, proxy); wrappedObjects.set(proxy, proxy); }
    return proxy;
  }

  function watchGlobal(target, name) {
    var descriptor = Object.getOwnPropertyDescriptor(target, name);
    if (descriptor && descriptor.configurable === false) return;
    var current = guardedObject(name, target[name]);
    try {
      Object.defineProperty(target, name, {
        configurable: true,
        enumerable: descriptor ? descriptor.enumerable : true,
        get: function () { return current; },
        set: function (value) { current = guardedObject(name, value); }
      });
    } catch (e) { target[name] = current; }
  }

  function installStorageGuards(root) {
    var proto = root.Storage && root.Storage.prototype;
    if (proto && !proto.__financePreviewGuard) {
      try {
        proto.setItem = function () { throw previewError('Preview Mode blocks browser storage writes.'); };
        proto.removeItem = function () { throw previewError('Preview Mode blocks browser storage deletion.'); };
        proto.clear = function () { throw previewError('Preview Mode blocks clearing browser storage.'); };
        Object.defineProperty(proto, '__financePreviewGuard', { value: true, configurable: false });
      } catch (e) {}
    }
    var storeProto = root.IDBObjectStore && root.IDBObjectStore.prototype;
    if (storeProto && !storeProto.__financePreviewGuard) {
      try {
        storeProto.put = function () { throw previewError('Preview Mode blocks IndexedDB writes.'); };
        storeProto.add = function () { throw previewError('Preview Mode blocks IndexedDB writes.'); };
        storeProto.delete = function () { throw previewError('Preview Mode blocks IndexedDB deletion.'); };
        storeProto.clear = function () { throw previewError('Preview Mode blocks clearing IndexedDB stores.'); };
        Object.defineProperty(storeProto, '__financePreviewGuard', { value: true, configurable: false });
      } catch (e) {}
    }
  }

  function announceBlocked(root) {
    var doc = root.document;
    if (!doc || !doc.body || doc.getElementById('finance-preview-toast')) return;
    var toast = doc.createElement('div');
    toast.id = 'finance-preview-toast';
    toast.setAttribute('role', 'status');
    toast.textContent = 'PREVIEW MODE — this operation was not saved.';
    doc.body.appendChild(toast);
    root.setTimeout(function () { if (toast.parentNode) toast.parentNode.removeChild(toast); }, 4000);
  }

  function install(root, doc) {
    if (!root || !doc || root.__financePreviewInstalled) return root && root.FinancePreview;
    root.__financePreviewInstalled = true;
    root.FK_FINANCE_PREVIEW_MODE = true;
    root.FK_FINANCE_REPOSITORY_MODE = 'preview';
    installStorageGuards(root);
    ['FkDB', 'FkGov', 'FkReceipts', 'RevDB', 'McPaymentConfigRepository', 'McPaymentSetup', 'McPaymentExemptionStore'].forEach(function (name) {
      watchGlobal(root, name);
    });
    root.FinanceRepository = assertRepositoryContract(createPreviewRepository());
    root.FinancePreview = apiReference;

    if (doc.readyState === 'loading') doc.addEventListener('DOMContentLoaded', function () { mount(root, doc); }, { once: true });
    else mount(root, doc);
    return root.FinancePreview;
  }

  var apiReference;

  function node(doc, tag, text, className) {
    var element = doc.createElement(tag);
    if (text != null) element.textContent = String(text);
    if (className) element.className = className;
    return element;
  }

  function button(doc, label, action, className) {
    var element = node(doc, 'button', label, className || 'fp-button');
    element.type = 'button';
    element.dataset.previewAction = action;
    return element;
  }

  function field(doc, labelText, type, value, name) {
    var label = node(doc, 'label', labelText, 'fp-field');
    var input = doc.createElement(type === 'select' ? 'select' : 'input');
    if (type !== 'select') input.type = type || 'text';
    input.name = name;
    input.dataset.previewField = name;
    if (value != null) input.value = value;
    label.appendChild(input);
    return { label: label, input: input };
  }

  function mount(root, doc) {
    if (!doc.body || doc.getElementById('finance-preview-banner')) return;
    var repository = root.FinanceRepository;
    var role = 'Member';
    var section = 'overview';
    var message = '';
    var restoreFocus = null;

    var style = node(doc, 'style');
    style.textContent = [
      '#finance-preview-banner{position:fixed;z-index:2147483647;top:0;left:0;right:0;box-sizing:border-box;background:#7c2d12;color:#fff;padding:9px 14px;text-align:center;font:700 14px/1.3 system-ui,sans-serif;box-shadow:0 2px 10px #0003}',
      '#finance-preview-banner small{display:block;font-weight:500;margin-top:2px}',
      '#finance-preview-dialog #finance-preview-banner{position:relative;z-index:auto;top:auto;left:auto;right:auto;flex:none;box-shadow:none}',
      '#finance-preview-launch{position:fixed;z-index:2147483647;right:16px;bottom:16px;border:0;border-radius:999px;background:#0f766e;color:white;padding:13px 18px;font:700 14px system-ui;box-shadow:0 4px 14px #0004;cursor:pointer}',
      '#finance-preview-dialog{position:fixed;z-index:2147483002;inset:52px 3vw 3vh;border:0;border-radius:18px;padding:0;max-width:none;max-height:none;width:auto;height:auto;background:#f4f7fb;color:#132238;box-shadow:0 22px 80px #0008;font:15px/1.45 system-ui,sans-serif}',
      '#finance-preview-dialog[open]{display:flex;flex-direction:column}',
      '.fp-head{display:flex;align-items:center;justify-content:space-between;gap:16px;padding:18px 22px;background:#0b2542;color:white;border-radius:18px 18px 0 0}',
      '.fp-title{margin:0;font-size:22px}.fp-demo{display:inline-block;margin-left:10px;border-radius:20px;background:#facc15;color:#422006;padding:4px 9px;font-size:11px;font-weight:800;vertical-align:middle}',
      '.fp-head p{margin:5px 0 0;color:#dce8f5;font-size:13px}.fp-close{background:transparent;border:1px solid #91a8bf;border-radius:8px;color:white;padding:8px 12px;cursor:pointer}',
      '.fp-toolbar{display:flex;gap:12px;align-items:end;flex-wrap:wrap;padding:12px 22px;background:white;border-bottom:1px solid #dbe4ef}',
      '.fp-field{display:flex;flex-direction:column;gap:4px;font-weight:650;font-size:12px;color:#334155}.fp-field input,.fp-field select{min-width:130px;max-width:280px;border:1px solid #b9c7d6;border-radius:7px;padding:8px 10px;background:white;color:#102238;font:14px system-ui}',
      '.fp-role-warning{font-size:12px;color:#7c2d12;font-weight:700}',
      '.fp-nav{display:flex;flex-wrap:wrap;gap:6px;overflow:visible;padding:9px 18px;background:#e9eff6;border-bottom:1px solid #d2dce8}',
      '.fp-tab{white-space:nowrap;border:1px solid #b9c7d6;border-radius:7px;background:white;color:#18314c;padding:8px 11px;font-weight:700;cursor:pointer}.fp-tab[aria-current=true]{background:#0f766e;border-color:#0f766e;color:white}',
      '.fp-content{overflow:auto;padding:18px 22px 28px;flex:1}.fp-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(220px,1fr));gap:12px}.fp-card{background:white;border:1px solid #d8e1eb;border-radius:12px;padding:14px;margin:0 0 12px}.fp-card h3{margin:0 0 9px;color:#163451}.fp-card p{margin:5px 0}.fp-muted{color:#61748a}.fp-status{display:inline-block;background:#fff7d6;color:#774700;border-radius:6px;padding:3px 7px;font-size:11px;font-weight:800}.fp-actions{display:flex;gap:8px;flex-wrap:wrap;margin-top:10px}',
      '.fp-button{border:0;border-radius:7px;background:#0f766e;color:white;padding:8px 12px;font-weight:700;cursor:pointer}.fp-button.secondary{background:#e5edf4;color:#18314c}.fp-button:disabled{opacity:.55;cursor:not-allowed}',
      '.fp-notice{margin:8px 0 14px;padding:11px 13px;border-left:4px solid #d97706;border-radius:5px;background:#fff7ed;color:#7c2d12;font-weight:650}.fp-table-wrap{overflow:auto} .fp-table{border-collapse:collapse;width:100%;background:white}.fp-table th,.fp-table td{padding:8px 10px;border-bottom:1px solid #e2e8f0;text-align:left;white-space:nowrap}.fp-table th{background:#eef3f8;color:#344b63}',
      '#finance-preview-toast{position:fixed;z-index:2147483003;bottom:75px;left:50%;transform:translateX(-50%);background:#7c2d12;color:white;padding:11px 16px;border-radius:8px;font:700 13px system-ui;box-shadow:0 4px 20px #0005}',
      '@media(max-width:700px){#finance-preview-dialog{inset:48px 6px 6px;border-radius:12px}.fp-head{padding:13px 15px;align-items:flex-start}.fp-toolbar{padding:10px 14px}.fp-content{min-height:0;padding:14px}.fp-title{font-size:18px}}',
      '@media(max-width:480px){.fp-nav{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:6px;padding:8px;max-height:28vh;overflow-y:auto;overscroll-behavior:contain}.fp-tab{box-sizing:border-box;min-width:0;min-height:42px;padding:8px 6px;white-space:normal;overflow-wrap:anywhere;font-size:12px}}'
    ].join('\n');
    doc.head.appendChild(style);

    var banner = node(doc, 'div', null);
    banner.id = 'finance-preview-banner';
    banner.setAttribute('role', 'status');
    banner.appendChild(node(doc, 'span', PREVIEW_NOTICE));
    banner.appendChild(node(doc, 'small', 'DEMONSTRATION DATA — sample values only; not real church records. Simulated actions are temporary and are not approvals or receipts.'));
    var launcher = button(doc, 'Open Finance Preview', 'open', '');
    launcher.id = 'finance-preview-launch';
    doc.body.appendChild(launcher);

    var dialog = doc.createElement('dialog');
    dialog.id = 'finance-preview-dialog';
    dialog.setAttribute('aria-labelledby', 'finance-preview-title');
    var head = node(doc, 'header', null, 'fp-head');
    var titleWrap = node(doc, 'div');
    var title = node(doc, 'h1', 'Finance workspace', 'fp-title');
    title.id = 'finance-preview-title';
    title.appendChild(node(doc, 'span', 'DEMO', 'fp-demo'));
    titleWrap.appendChild(title);
    titleWrap.appendChild(node(doc, 'p', 'No live database is connected. Every write shown here is simulated in memory and disappears when this page reloads.'));
    var close = button(doc, 'Close preview', 'close', 'fp-close');
    head.append(titleWrap, close);
    dialog.appendChild(head);
    dialog.appendChild(banner);

    var toolbar = node(doc, 'div', null, 'fp-toolbar');
    var roleField = field(doc, 'Demo role (visual preview only)', 'select', role, 'role');
    ['Member', 'Class Leader', 'Organizational Head', 'Steward', 'Minister', 'Church Administrator'].forEach(function (item) {
      var option = doc.createElement('option'); option.value = item; option.textContent = item; roleField.input.appendChild(option);
    });
    roleField.input.value = role;
    toolbar.appendChild(roleField.label);
    toolbar.appendChild(node(doc, 'span', 'Role simulation does not authenticate or grant real permissions.', 'fp-role-warning'));
    dialog.appendChild(toolbar);

    var nav = node(doc, 'nav', null, 'fp-nav');
    nav.setAttribute('aria-label', 'Finance preview sections');
    var content = node(doc, 'main', null, 'fp-content');
    dialog.append(nav, content);
    doc.body.appendChild(dialog);

    function notice(text) { message = text; render(); }
    function allowed(sectionName) { return visibleSectionsForRole(role).indexOf(sectionName) >= 0; }
    function card(titleText, bodyText) {
      var box = node(doc, 'section', null, 'fp-card');
      box.appendChild(node(doc, 'h3', titleText));
      if (bodyText) box.appendChild(node(doc, 'p', bodyText));
      return box;
    }
    function status(text) { return node(doc, 'span', text, 'fp-status'); }
    function addMoneyLine(parent, label, minor, code) {
      parent.appendChild(node(doc, 'p', label + ': ' + formatAmount(minorUnitsToAmount(minor, code), code)));
    }
    function currentPayments() { return repository.listFinancialRecords(); }

    async function renderOverview() {
      var report = await repository.getFinancialReport();
      var grid = node(doc, 'div', null, 'fp-grid');
      Object.keys(report.totalsByCurrency).sort().forEach(function (code) {
        var box = card(code + ' demonstration total', formatAmount(minorUnitsToAmount(report.totalsByCurrency[code], code), code));
        box.appendChild(status('DEMO TOTAL · NO CONVERSION'));
        grid.appendChild(box);
      });
      content.appendChild(grid);
      content.appendChild(node(doc, 'p', 'Each amount is grouped by its recorded currency. The preview does not convert currencies or estimate exchange rates.', 'fp-muted'));
      var rows = await currentPayments();
      rows.slice().reverse().forEach(function (payment) {
        var box = card(payment.id, payment.memberId + ' · ' + payment.date);
        addMoneyLine(box, 'Amount', payment.amountMinor, payment.currencyCode);
        box.appendChild(status(payment.status));
        content.appendChild(box);
      });
    }

    async function renderCurrency() {
      var settings = await repository.getCurrencySettings();
      var box = card('Society currency setting preview', 'Changing this setting only changes the in-memory demonstration default. Existing sample transactions keep their own currency codes.');
      var selectField = field(doc, 'Preview default currency', 'select', settings.currencyCode, 'currencyCode');
      Object.keys(currencies).forEach(function (code) { var opt = doc.createElement('option'); opt.value = code; opt.textContent = code + ' — ' + currencies[code].name + ' (' + currencies[code].symbol + ')'; selectField.input.appendChild(opt); });
      selectField.input.value = settings.currencyCode;
      box.appendChild(selectField.label);
      var save = button(doc, 'Change preview default', 'currency-save');
      if (role !== 'Steward' && role !== 'Church Administrator') save.disabled = true;
      box.appendChild(save);
      box.appendChild(node(doc, 'p', 'Supported display precision: ' + Object.keys(currencies).map(function (code) { return code + ' ' + currencies[code].digits + ' dp'; }).join(' · '), 'fp-muted'));
      content.appendChild(box);
    }

    async function renderPayments() {
      var canSubmit = role === 'Class Leader' || role === 'Organizational Head' || role === 'Steward';
      var canView = canSubmit || role === 'Minister' || role === 'Church Administrator';
      if (!canView) {
        content.appendChild(node(doc, 'p', 'Payment submission preview is unavailable for this demo role.'));
        return;
      }
      var box = card(canSubmit ? 'Submit a demonstration payment' : 'Demonstration payment records', canSubmit ? 'The action below creates a temporary preview row only. It is not submitted to a Steward or database.' : 'Read-only demonstration view. This role cannot submit a payment in the Preview.');
      if (canSubmit) {
        var memberField = field(doc, 'Demonstration member', 'select', '', 'memberId');
        var members = await repository.listMembers();
        memberField.input.appendChild(new Option('Choose member', '', true, true));
        members.forEach(function (member) { memberField.input.appendChild(new Option(member.name, member.id)); });
        memberField.input.value = '';
        var amountField = field(doc, 'Amount', 'number', '25.00', 'amount'); amountField.input.min = '0.01'; amountField.input.step = 'any';
        var settings = await repository.getCurrencySettings();
        var currencyField = field(doc, 'Transaction currency', 'select', settings.currencyCode, 'currencyCode');
        Object.keys(currencies).forEach(function (code) { currencyField.input.appendChild(new Option(code + ' · ' + currencies[code].symbol, code)); });
        currencyField.input.value = settings.currencyCode;
        var referenceField = field(doc, 'Reference (sample)', 'text', 'PREVIEW-REF', 'reference');
        [memberField.label, amountField.label, currencyField.label, referenceField.label].forEach(function (el) { box.appendChild(el); });
        box.appendChild(button(doc, 'Simulate submission', 'payment-submit'));
      }
      content.appendChild(box);
      (await currentPayments()).slice().reverse().forEach(function (payment) {
        var row = card(payment.id, payment.memberId + ' · ' + payment.date + ' · ' + payment.status);
        addMoneyLine(row, 'Amount', payment.amountMinor, payment.currencyCode);
        content.appendChild(row);
      });
    }

    async function renderReview() {
      if (role !== 'Steward') { content.appendChild(node(doc, 'p', 'Payment review is visible only in the simulated Steward role.')); return; }
      var payments = await currentPayments();
      var pending = payments.filter(function (row) { return row.status === 'DEMO PENDING' || row.status === 'SIMULATED PENDING'; });
      if (!pending.length) { content.appendChild(node(doc, 'p', 'No pending demonstration payments.')); return; }
      pending.forEach(function (payment) {
        var box = card(payment.id, payment.memberId + ' · ' + payment.status);
        addMoneyLine(box, 'Amount', payment.amountMinor, payment.currencyCode);
        box.appendChild(button(doc, 'Simulate approval', 'review-approve:' + payment.id));
        box.appendChild(button(doc, 'Simulate rejection', 'review-reject:' + payment.id, 'fp-button secondary'));
        content.appendChild(box);
      });
    }

    async function renderAllocations() {
      if (role !== 'Steward') { content.appendChild(node(doc, 'p', 'Allocation preview is visible only in the simulated Steward role.')); return; }
      var payments = (await currentPayments()).filter(function (row) { return row.status === 'DEMO APPROVED' || row.status === 'SIMULATED APPROVED'; });
      var obligations = await repository.listObligations();
      var box = card('Allocate a demonstration payment', 'Allocations must match the exact demo member, obligation, currency, payment cap, and outstanding obligation cap.');
      var paymentField = field(doc, 'Approved demo payment', 'select', payments[0] && payments[0].id || '', 'paymentId');
      payments.forEach(function (row) { paymentField.input.appendChild(new Option(row.id + ' · ' + row.currencyCode + ' · ' + formatAmount(minorUnitsToAmount(row.amountMinor, row.currencyCode), row.currencyCode), row.id)); });
      paymentField.input.value = payments[0] && payments[0].id || '';
      var obligationField = field(doc, 'Exact obligation', 'select', obligations[0] && obligations[0].id || '', 'obligationId');
      obligations.forEach(function (row) { obligationField.input.appendChild(new Option(row.id + ' · ' + row.memberId + ' · ' + row.currencyCode, row.id)); });
      obligationField.input.value = obligations[0] && obligations[0].id || '';
      var amountField = field(doc, 'Allocation amount', 'number', '10.00', 'allocationAmount'); amountField.input.min = '0.01'; amountField.input.step = 'any';
      [paymentField.label, obligationField.label, amountField.label].forEach(function (el) { box.appendChild(el); });
      box.appendChild(button(doc, 'Simulate allocation', 'allocation-submit'));
      content.appendChild(box);
      (await repository.getSettlementSummary()).forEach(function (row) {
        var item = card(row.obligationId, row.memberId + ' · ' + row.status);
        addMoneyLine(item, 'Expected', row.expectedMinor, row.currencyCode);
        addMoneyLine(item, 'Paid', row.paidMinor, row.currencyCode);
        addMoneyLine(item, 'Balance', row.balanceMinor, row.currencyCode);
        content.appendChild(item);
      });
    }

    async function renderSetups() {
      if (role !== 'Steward' && role !== 'Church Administrator') { content.appendChild(node(doc, 'p', 'Payment Setup assignment is unavailable for this demo role.')); return; }
      var setups = await repository.listPaymentSetups();
      for (var setup of setups) {
        var box = card(setup.title, setup.category + ' · ' + setup.currencyCode + ' · ' + formatAmount(minorUnitsToAmount(setup.expectedMinor, setup.currencyCode), setup.currencyCode) + ' per member');
        box.appendChild(node(doc, 'p', 'Assignment IDs are stable in this temporary demo. No live obligation is created.'));
        box.appendChild(button(doc, 'Simulate assignment to sample members', 'setup-assign:' + setup.id));
        content.appendChild(box);
      }
      (await repository.getSettlementSummary()).forEach(function (row) {
        var box = card(row.obligationId, row.status);
        addMoneyLine(box, 'Expected', row.expectedMinor, row.currencyCode);
        addMoneyLine(box, 'Paid', row.paidMinor, row.currencyCode);
        addMoneyLine(box, 'Balance', row.balanceMinor, row.currencyCode);
        content.appendChild(box);
      });
    }

    async function renderFunerals() {
      var rows = await repository.listFuneralObligations();
      rows.forEach(function (row) {
        var box = card(row.id, row.memberId + ' · ' + obligationStatus(row));
        addMoneyLine(box, 'Expected', row.expectedMinor, row.currencyCode);
        addMoneyLine(box, 'Paid', row.paidMinor, row.currencyCode);
        addMoneyLine(box, 'Balance', Math.max(0, row.expectedMinor - row.paidMinor), row.currencyCode);
        if (role === 'Steward') box.appendChild(button(doc, 'Simulate funeral payment', 'funeral-pay:' + row.id));
        content.appendChild(box);
      });
    }

    async function renderReceipts() {
      (await repository.listReceipts()).forEach(function (receipt) {
        var box = card(receipt.id, receipt.memberId + ' · ' + receipt.status + ' · ' + receipt.date);
        addMoneyLine(box, 'Amount', receipt.amountMinor, receipt.currencyCode);
        content.appendChild(box);
      });
      content.appendChild(node(doc, 'p', 'A simulated receipt is a visual preview only. It is not issued, numbered in the live system, or saved.', 'fp-muted'));
    }

    async function renderReports() {
      var report = await repository.getFinancialReport();
      var box = card('Demonstration report', 'Totals are partitioned by transaction currency. Conversion applied: no.');
      Object.keys(report.totalsByCurrency).sort().forEach(function (code) { addMoneyLine(box, code + ' total', report.totalsByCurrency[code], code); });
      box.appendChild(node(doc, 'p', report.transactionCount + ' sample or simulated approved row(s).', 'fp-muted'));
      content.appendChild(box);
    }

    var renderers = { overview: renderOverview, currency: renderCurrency, payments: renderPayments, review: renderReview, allocations: renderAllocations, setups: renderSetups, funerals: renderFunerals, receipts: renderReceipts, reports: renderReports };
    var labels = { overview: 'Overview', payments: 'Payments', review: 'Review', allocations: 'Allocations', setups: 'Payment Setups', funerals: 'Funerals', receipts: 'Receipts', reports: 'Reports', currency: 'Currency' };

    async function render() {
      nav.replaceChildren();
      var sections = visibleSectionsForRole(role);
      Object.keys(labels).filter(function (name) { return sections.indexOf(name) >= 0; }).forEach(function (name) {
        var tab = button(doc, labels[name], 'tab:' + name, 'fp-tab');
        tab.setAttribute('aria-current', name === section ? 'true' : 'false');
        nav.appendChild(tab);
      });
      if (sections.indexOf(section) < 0) section = sections[0] || 'overview';
      nav.querySelectorAll('[data-preview-action^="tab:"]').forEach(function (tab) { tab.setAttribute('aria-current', tab.dataset.previewAction === 'tab:' + section ? 'true' : 'false'); });
      content.replaceChildren();
      content.appendChild(node(doc, 'div', 'DEMONSTRATION DATA — every row is synthetic. Preview Mode does not authenticate, persist, or issue financial records.', 'fp-notice'));
      if (message) { content.appendChild(node(doc, 'div', message, 'fp-notice')); message = ''; }
      try { await (renderers[section] || renderOverview)(); }
      catch (error) { content.appendChild(node(doc, 'p', 'Preview could not render this section: ' + error.message, 'fp-notice')); }
    }

    function readField(name) {
      var element = dialog.querySelector('[data-preview-field="' + name + '"]');
      return element ? element.value : '';
    }
    function openDialog() {
      restoreFocus = doc.activeElement;
      if (banner.parentNode !== dialog) dialog.insertBefore(banner, toolbar);
      if (typeof dialog.showModal === 'function' && !dialog.open) dialog.showModal();
      else dialog.setAttribute('open', '');
      close.focus();
    }
    function closeDialog() {
      if (dialog.open && typeof dialog.close === 'function') dialog.close(); else dialog.removeAttribute('open');
      if (banner.parentNode !== doc.body) doc.body.insertBefore(banner, launcher);
      if (restoreFocus && typeof restoreFocus.focus === 'function') restoreFocus.focus();
      launcher.focus();
    }

    launcher.addEventListener('click', openDialog);
    close.addEventListener('click', closeDialog);
    roleField.input.addEventListener('change', function () { role = roleField.input.value; if (!allowed(section)) section = visibleSectionsForRole(role)[0]; render(); });
    nav.addEventListener('click', function (event) {
      var action = event.target && event.target.closest ? event.target.closest('[data-preview-action]') : null;
      if (!action) return;
      var name = action.dataset.previewAction.slice(4);
      if (!allowed(name)) return;
      section = name;
      render();
    });
    content.addEventListener('click', async function (event) {
      var action = event.target && event.target.closest ? event.target.closest('[data-preview-action]') : null;
      if (!action) return;
      var value = action.dataset.previewAction;
      try {
        if (value === 'currency-save') {
          var resultCurrency = await repository.setCurrencySettings(readField('currencyCode'));
          notice(resultCurrency.message);
        } else if (value === 'payment-submit') {
          var resultPayment = await repository.submitPayment({ memberId: readField('memberId'), amount: readField('amount'), currencyCode: readField('currencyCode'), reference: readField('reference') }, 'preview-submit:' + readField('memberId') + ':' + readField('reference'));
          notice(resultPayment.message);
        } else if (value.indexOf('review-approve:') === 0 || value.indexOf('review-reject:') === 0) {
          var decision = value.indexOf('review-approve:') === 0 ? 'approve' : 'reject';
          var paymentId = value.slice(value.indexOf(':') + 1);
          var resultReview = await repository.reviewPayment(paymentId, decision, decision === 'reject' ? 'Demonstration rejection' : 'Demonstration review', 'preview-review:' + paymentId);
          notice(resultReview.message);
        } else if (value === 'allocation-submit') {
          var paymentIdValue = readField('paymentId');
          var obligationId = readField('obligationId');
          var amountValue = readField('allocationAmount');
          var selectedPayment = (await repository.listFinancialRecords()).find(function (row) { return row.id === paymentIdValue; });
          var allocation = await repository.allocatePayment(paymentIdValue, [{ obligationId: obligationId, amountMinor: amountToMinorUnits(amountValue, selectedPayment.currencyCode) }], 'preview-allocation:' + paymentIdValue + ':' + obligationId + ':' + amountValue);
          notice(allocation.message);
        } else if (value.indexOf('setup-assign:') === 0) {
          var assignment = await repository.assignPaymentSetup(value.slice(13), null, 'preview-assignment:' + value.slice(13));
          notice(assignment.message);
        } else if (value.indexOf('funeral-pay:') === 0) {
          var funeralId = value.slice(12);
          var obligation = (await repository.listFuneralObligations()).find(function (row) { return row.id === funeralId; });
          if (!obligation) throw new Error('Demonstration funeral obligation not found.');
          var amountMinor = Math.min(1000, obligation.expectedMinor - obligation.paidMinor);
          var funeralResult = await repository.recordFuneralPayment(funeralId, amountMinor, obligation.currencyCode, 'preview-funeral:' + funeralId + ':' + obligation.paidMinor);
          notice(funeralResult.message);
        }
      } catch (error) { announceBlocked(root); notice(error.message); }
    });
    dialog.addEventListener('cancel', function (event) { event.preventDefault(); closeDialog(); });
    render();
    openDialog();
  }

  var apiReference = Object.freeze({
    currencies: currencies,
    notice: PREVIEW_NOTICE,
    contractMethods: contractMethods,
    amountToMinorUnits: amountToMinorUnits,
    minorUnitsToAmount: minorUnitsToAmount,
    formatAmount: formatAmount,
    obligationStatus: obligationStatus,
    createPreviewRepository: createPreviewRepository,
    assertRepositoryContract: assertRepositoryContract,
    visibleSectionsForRole: visibleSectionsForRole,
    previewError: previewError,
    isFinancialStorageKey: isFinancialStorageKey,
    isFinancialValue: isFinancialValue,
    installStorageGuards: installStorageGuards,
    guardedObject: guardedObject,
    install: install
  });
  return apiReference;
});
