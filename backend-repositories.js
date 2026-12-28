export function createSupabaseRepositories(auth) {
  if (!auth || typeof auth.requireSession !== 'function' || typeof auth.getActiveContext !== 'function' || typeof auth.rpc !== 'function') {
    throw new Error('Authenticated Supabase context is required to create repositories.');
  }
  async function invoke(name, args = {}) {
    await auth.requireSession();
    const context = auth.getActiveContext();
    if (!context || !context.tenantId || !context.role) throw new Error('Select and verify an authorized society before accessing records.');
    // Never let a caller-provided argument replace the tenant selected from the
    // freshly verified in-memory membership context.
    const { data, error } = await auth.rpc(name, { ...args, p_tenant: context.tenantId });
    if (error) throw new Error(`${name} failed: ${error.message || 'backend operation unavailable'}`);
    return data;
  }
  const finance = Object.freeze({
    getCurrencySettings: () => invoke('finance_get_currency_settings'),
    setCurrencySettings: input => invoke('finance_set_currency_settings', { p_input: input }),
    listMembers: () => invoke('finance_list_members'),
    listFinancialRecords: filters => invoke('finance_list_records', { p_filters: filters || {} }),
    createPaymentSetup: (input, idempotencyKey) => invoke('finance_create_payment_setup', { p_input: input, p_idempotency_key: idempotencyKey }),
    submitPayment: (input, idempotencyKey) => invoke('finance_submit_payment', { p_input: input, p_idempotency_key: idempotencyKey }),
    reviewPayment: (paymentId, decision, reason, idempotencyKey) => invoke('finance_review_payment', { p_payment_id: paymentId, p_decision: decision, p_reason: reason || null, p_idempotency_key: idempotencyKey }),
    allocatePayment: (paymentId, entries, idempotencyKey) => invoke('finance_allocate_payment', { p_payment_id: paymentId, p_entries: entries, p_idempotency_key: idempotencyKey }),
    listPaymentSetups: () => invoke('finance_list_payment_setups'),
    assignPaymentSetup: (setupId, memberIds, idempotencyKey) => invoke('finance_assign_payment_setup', { p_setup_id: setupId, p_member_ids: memberIds, p_idempotency_key: idempotencyKey }),
    listObligations: filters => invoke('finance_list_obligations', { p_filters: filters || {} }),
    settlePaymentSetup: (obligationId, amountMinor, currencyCode, idempotencyKey) => invoke('finance_settle_payment_setup', { p_obligation_id: obligationId, p_amount_minor: amountMinor, p_currency_code: currencyCode, p_idempotency_key: idempotencyKey }),
    getSettlementSummary: filters => invoke('finance_settlement_summary', { p_filters: filters || {} }),
    listReceipts: filters => invoke('finance_list_receipts', { p_filters: filters || {} }),
    createReceiptPreview: paymentId => invoke('finance_receipt_preview', { p_payment_id: paymentId }),
    getFinancialReport: filters => invoke('finance_report', { p_filters: filters || {} }),
    listFuneralObligations: () => invoke('finance_list_funeral_obligations'),
    recordFuneralPayment: (obligationId, amountMinor, currencyCode, idempotencyKey) => invoke('finance_record_funeral_payment', { p_obligation_id: obligationId, p_amount_minor: amountMinor, p_currency_code: currencyCode, p_idempotency_key: idempotencyKey }),
  });
  const members = Object.freeze({
    list: filters => invoke('members_list', { p_filters: filters || {} }),
    get: memberId => invoke('members_get', { p_member_id: memberId }),
    create: (input, idempotencyKey) => invoke('members_create', { p_input: input, p_idempotency_key: idempotencyKey }),
    createWithAccessPin: (input, idempotencyKey) => invoke('members_create_with_access_pin', { p_input: input, p_idempotency_key: idempotencyKey }),
    setAccessPin: (memberId, pin, idempotencyKey) => invoke('members_access_pin_set', { p_member_id: memberId, p_pin: pin || null, p_idempotency_key: idempotencyKey }),
    verifyAccessPin: (memberId, pin, assignmentType = null, scopeName = null) => invoke('members_access_pin_verify', { p_member_id: memberId, p_pin: pin, p_assignment_type: assignmentType, p_scope_name: scopeName }),
    update: (memberId, input) => invoke('members_update', { p_member_id: memberId, p_input: input }),
    changeStatus: (memberId, status, reason, idempotencyKey) => invoke('members_change_status', { p_member_id: memberId, p_status: status, p_reason: reason, p_idempotency_key: idempotencyKey }),
    statusHistory: memberId => invoke('members_status_history', { p_member_id: memberId }),
  });
  const governance = Object.freeze({
    listAssignments: filters => invoke('governance_list_assignments', { p_filters: filters || {} }),
    assign: (input, idempotencyKey) => invoke('governance_assign', { p_input: input, p_idempotency_key: idempotencyKey }),
    removeAssignment: (assignmentId, reason) => invoke('governance_remove_assignment', { p_assignment_id: assignmentId, p_reason: reason }),
    auditHistory: filters => invoke('governance_audit_history', { p_filters: filters || {} }),
  });
  const tenant = Object.freeze({
    current: () => invoke('tenant_current'),
    updateProfile: input => invoke('tenant_update_profile', { p_input: input }),
    updateLocation: (locationType, regionOrState) => invoke('tenant_set_location', { p_location_type: locationType, p_region_or_state: regionOrState }),
    listMemberships: () => auth.resolveMemberships(),
    listMemberScopes: assignmentType => invoke('tenant_list_member_scopes', { p_assignment_type: assignmentType }),
    verifyRolePin: (role, pin, scopeName = null) => invoke('tenant_verify_role_pin', { p_role: role, p_pin: pin, p_scope_name: scopeName }),
  });
  const subscriptions = Object.freeze({
    current: () => auth.checkTenantEntitlement(auth.getActiveContext()?.tenantId),
    history: () => invoke('subscription_history'),
  });
  return Object.freeze({ FinanceRepository: finance, MemberRepository: members, GovernanceRepository: governance, TenantRepository: tenant, SubscriptionRepository: subscriptions });
}
