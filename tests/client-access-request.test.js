const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const root = path.resolve(__dirname, '..');
const source = fs.readFileSync(path.join(root, 'js/client-access-request.js'), 'utf8');

function requestForm({ hash = '', result = {}, ok = true } = {}) {
  const requests = [];
  const button = { disabled: false };
  const status = { textContent: '' };
  const optionalFields = [{ hidden: false }, { hidden: false }];
  const reviewLink = { hidden: true };
  const installLink = { hidden: true };
  const copy = { status };
  const form = {
    handler: null,
    resetCalled: false,
    elements: {
      name: { value: 'Ben Tester' },
      email: { value: 'BEN@example.com', validity: { valid: true } },
      phone: { value: '' },
      goals: { value: 'Get stronger' },
      website: { value: '' }
    },
    querySelector() { return button; },
    querySelectorAll() { return optionalFields; },
    addEventListener(_name, handler) { this.handler = handler; },
    reset() { this.resetCalled = true; }
  };
  const document = {
    getElementById(id) {
      if (id === 'client-access-request-form') return form;
      if (id === 'client-access-request-status') return status;
      return copy[id] ||= { textContent: '' };
    },
    querySelector(selector) { return selector.includes('install') ? installLink : reviewLink; }
  };
  const window = {
    document,
    location: { hash },
    FWB_SUPABASE_CONFIG: { url: 'https://qukdfjeupjhpthfbaonv.supabase.co', anonKey: 'publishable-key' },
    setTimeout() { return 1; },
    clearTimeout() {},
    async fetch(url, options) { requests.push({ url, options }); return { ok, async json() { return result; } }; }
  };
  vm.runInNewContext(source, { window, AbortController, URLSearchParams });
  return { requests, button, status, optionalFields, reviewLink, installLink, form };
}

test('public signup prompts for email verification after account setup starts', async () => {
  const { requests, button, status, form, installLink } = requestForm({ result: { signupAccepted: true } });
  await form.handler({ preventDefault() {} });
  await form.handler({ preventDefault() {} });
  assert.equal(requests.length, 1);
  assert.match(requests[0].url, /\/functions\/v1\/request-client-access$/);
  assert.equal(requests[0].options.method, 'POST');
  assert.deepEqual(JSON.parse(requests[0].options.body), {
    name: 'Ben Tester', email: 'ben@example.com', phone: '', goals: 'Get stronger', website: ''
  });
  assert.equal(form.resetCalled, true);
  assert.match(status.textContent, /check your email.*secure setup link/i);
  assert.equal(installLink.hidden, false);
  assert.equal(button.disabled, true);
});

test('a valid member link opens invite signup and uses its secure email setup', async () => {
  const token = 'a'.repeat(64);
  const { requests, button, status, optionalFields, installLink, form } = requestForm({
    hash: `#invite=${token}`, result: { inviteAccepted: true }
  });
  assert.equal(button.textContent, 'Accept invite');
  assert.ok(optionalFields.every(field => field.hidden));
  await form.handler({ preventDefault() {} });
  await form.handler({ preventDefault() {} });
  assert.equal(requests.length, 1);
  assert.deepEqual(JSON.parse(requests[0].options.body), {
    name: 'Ben Tester', email: 'ben@example.com', website: '', inviteToken: token
  });
  assert.match(status.textContent, /check your email/i);
  assert.equal(installLink.hidden, false);
  assert.equal(button.disabled, true);
});

test('a malformed or expired member link does not turn into a public signup', async () => {
  const malformed = requestForm({ hash: '#invite=bad' });
  assert.equal(malformed.button.disabled, true);
  assert.equal(malformed.form.handler, null);
  const expired = requestForm({
    hash: `#invite=${'a'.repeat(64)}`, result: { error: 'This invite has expired.' }, ok: false
  });
  await expired.form.handler({ preventDefault() {} });
  assert.equal(expired.requests.length, 1);
  assert.match(expired.status.textContent, /expired/);
  assert.equal(expired.form.resetCalled, false);
});

test('a member reaching their limit offers public signup as a separate action', async () => {
  const { form, requests, reviewLink } = requestForm({
    hash: `#invite=${'b'.repeat(64)}`, result: { code: 'invite_limit_reached' }, ok: false
  });
  await form.handler({ preventDefault() {} });
  assert.equal(requests.length, 1);
  assert.equal(reviewLink.hidden, false);
});

test('the signed-out client login links to signup with email verification', () => {
  const login = fs.readFileSync(path.join(root, 'client-login.html'), 'utf8');
  const request = fs.readFileSync(path.join(root, 'client-access-request.html'), 'utf8');
  assert.match(login, /href="client-access-request\.html"[^>]*>Sign up/);
  assert.match(request, /verify your email and finish setting up your account/);
  assert.match(request, /js\/client-access-request\.js/);
});
