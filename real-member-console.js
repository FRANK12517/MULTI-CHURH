const PIN_ROLE = Object.freeze({ Member: 'member', ClassLeader: 'class_leader', OrgHead: 'organizational_head' });

function idempotencyKey() {
  if (!globalThis.crypto?.randomUUID) throw new Error('Secure idempotency support is unavailable in this browser.');
  return globalThis.crypto.randomUUID();
}

function esc(value) {
  return String(value ?? '').replace(/[&<>"']/g, character => ({
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;',
  })[character]);
}

function memberRows(value) {
  if (Array.isArray(value)) return value;
  if (Array.isArray(value?.records)) return value.records;
  throw new Error('The member RPC returned an unexpected response.');
}

function oneTimePinNotice(name, pin) {
  return `Hello "${name}", your Access PIN is ${pin}`;
}

export function createRealMemberConsole(repositories, auth, documentObject = globalThis.document) {
  if (!repositories?.MemberRepository || !repositories?.TenantRepository || !auth?.signOut || !documentObject) {
    throw new Error('Authenticated tenant repositories are required.');
  }
  const members = repositories.MemberRepository;
  const tenant = repositories.TenantRepository;

  function show(container, role, gate) {
    gate?.querySelector('.fkr-real')?.setAttribute('hidden', '');
    gate?.querySelector('#fkgo')?.setAttribute('hidden', '');
    gate?.querySelector('#fkreq')?.setAttribute('hidden', '');
    const backendRole = auth.getActiveContext()?.membership?.role || role;
    const admin = backendRole === 'administrator' || role === 'Admin';
    const canCreate = admin || backendRole === 'steward' || role === 'Steward';
    const heading = auth.getActiveContext()?.societyName || 'Authorized Society';
    container.innerHTML = `<section aria-label="Authenticated Society Workspace" style="margin-top:14px;padding:14px;border:1px solid #cbd5e1;border-radius:12px;background:#fff;color:#0f172a">
      <h2 style="margin:0 0 6px">${esc(heading)}</h2><p>Authenticated ${esc(role)} access. Business records below come only from authorized Supabase RPCs.</p>
      ${canCreate ? `<form id="fk-remote-create"><h3>Register a member</h3><label>Member code <input name="memberCode" required maxlength="80"></label><label>Full name <input name="displayName" required maxlength="200"></label><label>Class <input name="className" maxlength="160"></label><label>Organization <input name="organizationName" maxlength="160"></label><button type="submit">Register member</button></form>` : ''}
      <p id="fk-remote-message" role="status" aria-live="polite"></p><div id="fk-remote-once" hidden></div>
      <h3>Members</h3><button type="button" id="fk-remote-refresh">Refresh remote members</button><div id="fk-remote-list">Loading remote members…</div>
      <button type="button" id="fk-remote-signout">Sign out</button>
    </section>`;
    const message = container.querySelector('#fk-remote-message');
    const oneTime = container.querySelector('#fk-remote-once');
    function report(text, bad = false) { message.textContent = text; message.style.color = bad ? '#b91c1c' : '#166534'; }
    function showPin(name, pin) {
      oneTime.hidden = false;
      oneTime.innerHTML = `<strong>${esc(oneTimePinNotice(name, pin))}</strong> <button type="button" id="fk-pin-copy">Copy PIN</button><p>Save this PIN securely. It is shown only once.</p>`;
      oneTime.querySelector('#fk-pin-copy').onclick = async () => {
        try { await globalThis.navigator.clipboard.writeText(oneTimePinNotice(name, pin)); report('Access PIN copied.'); }
        catch { report('Clipboard access is unavailable. Select and copy the PIN above.', true); }
      };
    }
    async function reload() {
      const list = container.querySelector('#fk-remote-list');
      list.textContent = 'Loading remote members…';
      try {
        const rows = memberRows(await members.list({}));
        if (!rows.length) { list.textContent = 'No members are visible in this authorized scope.'; return; }
        list.innerHTML = `<ul>${rows.map(row => `<li><strong>${esc(row.display_name || row.displayName || row.name || 'Member')}</strong> · ${esc(row.member_code || row.memberCode || '')} · ${esc(row.status || '')}${admin ? ` <button type="button" data-pin-change="${esc(row.id)}" data-pin-name="${esc(row.display_name || row.displayName || row.name || 'Member')}">Change PIN</button><button type="button" data-pin-reset="${esc(row.id)}" data-pin-name="${esc(row.display_name || row.displayName || row.name || 'Member')}">Reset PIN</button><button type="button" data-pin-reset="${esc(row.id)}" data-pin-name="${esc(row.display_name || row.displayName || row.name || 'Member')}">Regenerate PIN</button>` : ''}</li>`).join('')}</ul>`;
        if (admin) {
          list.querySelectorAll('[data-pin-change]').forEach(button => button.onclick = async () => {
            const pin = globalThis.prompt('Enter a unique 4–16 character PIN containing a letter or symbol:');
            if (pin === null) return;
            try {
              const result = await members.setAccessPin(button.dataset.pinChange, pin, idempotencyKey());
              showPin(button.dataset.pinName, result.accessPin); await reload();
            } catch (error) { report(error.message || 'PIN change failed.', true); }
          });
          list.querySelectorAll('[data-pin-reset]').forEach(button => button.onclick = async () => {
            try {
              const result = await members.setAccessPin(button.dataset.pinReset, null, idempotencyKey());
              if (!result?.accessPin) throw new Error('The backend did not issue a new PIN.');
              showPin(button.dataset.pinName, result.accessPin); await reload();
            } catch (error) { report(error.message || 'PIN reset failed.', true); }
          });
        }
      } catch (error) {
        list.textContent = error.message || 'Remote members could not be loaded.';
        report('No local demo fallback was used.', true);
      }
    }

    container.querySelector('#fk-remote-refresh').onclick = reload;
    container.querySelector('#fk-remote-signout').onclick = async () => {
      try { await auth.signOut(); globalThis.location.reload(); }
      catch (error) { report(error.message || 'Sign out failed.', true); }
    };
    const form = container.querySelector('#fk-remote-create');
    if (form) form.onsubmit = async event => {
      event.preventDefault();
      const submit = form.querySelector('[type="submit"]');
      if (submit.disabled) return;
      submit.disabled = true;
      const data = new FormData(form);
      const displayName = String(data.get('displayName') || '').trim();
      const memberCode = String(data.get('memberCode') || '').trim();
      if (!memberCode || !displayName) { report('Member code and full name are required.', true); submit.disabled = false; return; }
      try {
        const result = await members.createWithAccessPin({
          memberCode, displayName,
          className: String(data.get('className') || '').trim() || null,
          organizationName: String(data.get('organizationName') || '').trim() || null,
        }, idempotencyKey());
        if (!result?.accessPin) throw new Error('Member registration returned no one-time PIN. Check the operation before retrying.');
        form.reset(); showPin(displayName, result.accessPin); await reload();
      } catch (error) { report(error.message || 'Remote registration failed. The local records were not changed.', true); }
      finally { submit.disabled = false; }
    };
    reload();
  }

  async function open(container, role, gate) {
    const context = auth.getActiveContext();
    if (!context) throw new Error('Verified tenant context is required.');
    const closeGate = () => {
      gate?.querySelector('.fkr-real')?.setAttribute('hidden', '');
      gate?.querySelector('#fkgo')?.setAttribute('hidden', '');
      gate?.querySelector('#fkreq')?.setAttribute('hidden', '');
    };
    const pinRole = PIN_ROLE[role];
    if (!pinRole) { show(container, role, gate); return ''; }
    let scopes = [];
    if (pinRole !== 'member') {
      try { scopes = await tenant.listMemberScopes(pinRole); }
      catch (error) { throw new Error(`Could not load authorized ${pinRole === 'class_leader' ? 'classes' : 'organizations'}: ${error.message}`); }
      if (!Array.isArray(scopes) || !scopes.length) throw new Error(`No active ${pinRole === 'class_leader' ? 'class' : 'organization'} assignment is available for this account.`);
    }
    closeGate();
    container.innerHTML = `<section style="margin-top:14px;padding:14px;border:1px solid #cbd5e1;border-radius:12px;background:#fff;color:#0f172a"><h2>Verify your Access PIN</h2>
      ${pinRole === 'member' ? '' : `<label>${pinRole === 'class_leader' ? 'Select your Class' : 'Select your Organization'}<select id="fk-role-scope"><option value="">Select one</option>${scopes.map(scope => `<option value="${esc(scope)}">${esc(scope)}</option>`).join('')}</select></label>`}
      <label>Access PIN <input id="fk-role-pin" type="password" autocomplete="one-time-code" maxlength="16"></label>
      <button type="button" id="fk-role-verify">Verify and continue</button><p id="fk-role-error" role="alert"></p></section>`;
    container.querySelector('#fk-role-verify').onclick = async () => {
      const pin = container.querySelector('#fk-role-pin').value;
      const scope = container.querySelector('#fk-role-scope')?.value || null;
      const errorBox = container.querySelector('#fk-role-error');
      if (pin.length < 4) { errorBox.textContent = 'Enter your Access PIN.'; return; }
      if (pinRole !== 'member' && !scope) { errorBox.textContent = 'Select your assigned scope first.'; return; }
      try {
        const result = await repositories.TenantRepository.verifyRolePin(pinRole, pin, scope);
        if (!result?.verified) { errorBox.textContent = 'That PIN is invalid or the account is not assigned to the selected scope in this society.'; return; }
        show(container, role, gate);
      } catch (error) { errorBox.textContent = error.message || 'Verification failed. No protected records were opened.'; }
    };
    return 'Enter your Access PIN to verify your account and scope.';
  }

  return Object.freeze({ open });
}

export { oneTimePinNotice };
