const ROLE_MAP = Object.freeze({
  'Rev Minister': 'minister',
  'Society Steward': 'steward',
  Administrator: 'administrator',
  'Organizational Head': 'organizational_head',
  'Class Leader': 'class_leader',
  Member: 'member',
});

const PIN_LETTERS = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
const PIN_CHARS = `${PIN_LETTERS}23456789-#@!$%*+`;

export function backendRoleForSelection(label) {
  return ROLE_MAP[label] ?? null;
}

export function generateMemberAccessPin(existingPins = [], cryptoApi = globalThis.crypto) {
  if (!cryptoApi || typeof cryptoApi.getRandomValues !== 'function') {
    throw new Error('A cryptographically secure random source is required to issue an access PIN.');
  }
  const used = new Set(existingPins.map(value => String(value).toUpperCase()));
  for (let attempt = 0; attempt < 128; attempt += 1) {
    const bytes = cryptoApi.getRandomValues(new Uint8Array(8));
    let pin = PIN_LETTERS[bytes[0] % PIN_LETTERS.length];
    for (let i = 1; i < bytes.length; i += 1) pin += PIN_CHARS[bytes[i] % PIN_CHARS.length];
    if (!used.has(pin.toUpperCase())) return pin;
  }
  throw new Error('Could not issue a unique access PIN. Try again.');
}

export function verifyLeaderScope({ role, authUserId, tenantId, assignmentType, scopeName, assignments }) {
  const expectedRole = assignmentType === 'class_leader' ? 'class_leader'
    : assignmentType === 'organizational_head' ? 'organizational_head' : null;
  if (!expectedRole || role !== expectedRole || !authUserId || !tenantId || !scopeName) return false;
  return (assignments || []).some(assignment => assignment
    && assignment.tenant_id === tenantId
    && assignment.assignment_type === assignmentType
    && assignment.leader_user_id === authUserId
    && assignment.scope_name === scopeName
    && assignment.active === true);
}

export const societyRoleOptions = Object.freeze(Object.keys(ROLE_MAP));
