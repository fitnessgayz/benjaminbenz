const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { stripTypeScriptTypes } = require("node:module");
const vm = require("node:vm");

const source = readFileSync(path.join(__dirname, "../supabase/functions/request-client-access/index.ts"), "utf8");
const handlerSource = stripTypeScriptTypes(source.replace(/^import[^\n]+\n/gm, ""));

const functionFile = (name) => path.join(__dirname, "../supabase/functions/request-client-access", name);
let verifySignupTurnstile;
let adultBirthday;
test.before(async () => {
  ({ verifySignupTurnstile } = await import(functionFile("turnstile.mjs")));
  ({ adultBirthday } = await import(functionFile("signup-age-policy.mjs")));
});

function edge({ reservation = "reserved", inviteError = null, env = () => "test", challenge = null } = {}) {
  const rpcCalls = [];
  const emails = [];
  const updates = [];
  let handle;
  const admin = {
    rpc: async (name, args) => {
      rpcCalls.push({ name, args });
      const data = name === "reserve_gruntr_member_invite" ? "sent" : reservation;
      return { data, error: null };
    },
    auth: { admin: { inviteUserByEmail: async (email, options) => {
      emails.push({ email, options });
      return inviteError ? { data: { user: null }, error: inviteError }
        : { data: { user: { id: "user-1", app_metadata: { provider: "email" } } }, error: null };
    }, updateUserById: async (id, change) => { updates.push({ id, change }); return { error: null }; } } }
  };
  vm.runInNewContext(handlerSource, {
    serve: (listener) => { handle = listener; },
    createClient: () => admin,
    Deno: { env: { get: env } },
    verifySignupTurnstile, adultBirthday,
    fetch: async () => ({ ok: true, json: async () => challenge }),
    crypto, TextEncoder, Response
  });
  const signup = (extra = {}) => handle(new Request("https://example.invalid/signup", {
    method: "POST",
    headers: { Origin: "https://gruntr.app" },
    body: JSON.stringify({ name: "Sample Member", email: "MEMBER@example.invalid", ...extra })
  }));
  const send = (body, origin = "https://gruntr.app") => handle(new Request("https://example.invalid/signup", {
    method: "POST", headers: origin ? { Origin: origin } : {}, body: JSON.stringify(body)
  }));
  return { signup, send, rpcCalls, emails, updates };
}

test("public signup sends an email setup invitation using a bound claim", async () => {
  const { signup, rpcCalls, emails } = edge();
  const code = "a".repeat(32);
  const result = await signup({ referralCode: code, goals: "Build strength" });
  assert.equal(result.status, 200);
  assert.equal((await result.json()).signupAccepted, true);
  assert.equal(result.headers.get("Access-Control-Allow-Origin"), "https://gruntr.app");
  assert.equal(rpcCalls[0].name, "reserve_gruntr_public_signup");
  assert.equal(rpcCalls[0].args.p_referral_code, code);
  assert.equal(rpcCalls[0].args.p_goals, "Build strength");
  assert.equal(emails[0].email, "member@example.invalid");
  assert.equal(emails[0].options.redirectTo, "https://benjaminbenz.com/client-invite.html");
  const claim = emails[0].options.data.gruntr_public_signup_claim;
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(claim));
  assert.equal(rpcCalls[0].args.p_claim_hash, Buffer.from(digest).toString("hex"));
});

test("existing accounts and duplicate submissions get the same response without a second email", async () => {
  const { signup, emails } = edge({ reservation: "check_email" });
  const result = await signup();
  assert.equal(result.status, 200);
  assert.equal((await result.json()).signupAccepted, true);
  assert.equal(emails.length, 0);
});

test("invalid referral links and email delivery errors leave signup retryable", async () => {
  const badReferral = edge({ reservation: "invalid_referral" });
  const invalid = await badReferral.signup({ referralCode: "a".repeat(32) });
  assert.equal(invalid.status, 400);
  assert.equal((await invalid.json()).code, "invalid_referral_code");
  assert.equal(badReferral.emails.length, 0);
  const mailFailure = edge({ inviteError: { code: "over_email_send_rate_limit" } });
  const retry = await mailFailure.signup();
  assert.equal(retry.status, 503);
  assert.match((await retry.json()).error, /try again/i);
});

test("one-use member links still use the existing invite reservation", async () => {
  const { signup, rpcCalls, emails } = edge();
  const result = await signup({ inviteToken: "a".repeat(64) });
  assert.equal((await result.json()).inviteAccepted, true);
  assert.equal(rpcCalls[0].name, "reserve_gruntr_member_invite");
  assert.equal(emails.length, 0);
});

// These are the exact request shapes the released apps and gruntr.app send. None includes a name.
const email = "member@example.invalid";

test("older app builds can sign up with only an email", async () => {
  const { send, emails, updates } = edge();
  assert.equal((await send({ email }, null)).status, 200);
  assert.equal(emails.length, 1);
  assert.equal(updates.length, 0);
});

test("the current App Store build can sign up with an email and birthday", async () => {
  const { send, emails, updates } = edge();
  assert.equal((await send({ email, dateOfBirth: "1965-04-12" }, null)).status, 200);
  assert.equal(emails.length, 1);
  assert.equal(updates[0].id, "user-1");
  assert.ok(updates[0].change.app_metadata.gruntr_adult_verified_at);
  assert.equal(updates[0].change.app_metadata.provider, "email");
});

test("the gruntr.app form can sign up with a birthday and a passed security check", async () => {
  const body = { email, dateOfBirth: "1990-01-01", turnstileToken: "token", website: "" };
  const passed = edge({ challenge: { success: true, action: "signup", hostname: "gruntr.app" } });
  assert.equal((await passed.send(body)).status, 200);
  assert.equal(passed.emails.length, 1);
  const failed = edge({ challenge: { success: false } });
  assert.equal((await failed.send(body)).status, 403);
  assert.equal(failed.emails.length, 0);
});

test("the web security check can be required without affecting the apps", async () => {
  const env = (key) => key === "GRUNTR_TURNSTILE_ENFORCE_WEB" ? "true" : "test";
  assert.equal((await edge({ env }).send({ email })).status, 403);
  assert.equal((await edge({ env }).send({ email }, null)).status, 200);
});

test("under-18 and invalid birthdays never create an account", async () => {
  const year = new Date().getUTCFullYear();
  for (const dateOfBirth of [`${year - 17}-01-01`, "1990-02-31", "1899-12-31", "", 5]) {
    const { send, rpcCalls, emails } = edge();
    assert.equal((await send({ email, dateOfBirth }, null)).status, 403);
    assert.equal(rpcCalls.length + emails.length, 0);
  }
});

test("the 18+ checkbox can sign up and marks the account as an adult", async () => {
  const { send, emails, updates } = edge();
  assert.equal((await send({ email, ageConfirmed: true }, null)).status, 200);
  assert.equal(emails.length, 1);
  assert.ok(updates[0].change.app_metadata.gruntr_adult_verified_at);
  assert.equal(updates[0].change.app_metadata.provider, "email");
});

test("an unticked checkbox or an under-18 birthday beside it never creates an account", async () => {
  const birthday = `${new Date().getUTCFullYear() - 17}-01-01`;
  for (const extra of [{ ageConfirmed: false }, { ageConfirmed: "true" }, { ageConfirmed: null },
    { ageConfirmed: true, dateOfBirth: birthday }]) {
    const { send, rpcCalls, emails } = edge();
    assert.equal((await send({ email, ...extra }, null)).status, 403);
    assert.equal(rpcCalls.length + emails.length, 0);
  }
});

test("apps can send the security check token and pass", async () => {
  const challenge = { success: true, action: "signup", hostname: "gruntr.app" };
  const { send, emails } = edge({ challenge });
  const result = await send({ email: "member@example.invalid", ageConfirmed: true, turnstileToken: "app-token" }, null);
  assert.equal(result.status, 200);
  assert.equal(emails.length, 1);
});

test("a failed app security check never creates an account", async () => {
  const challenge = { success: false };
  const { send, emails } = edge({ challenge });
  const result = await send({ email: "member@example.invalid", ageConfirmed: true, turnstileToken: "bad" }, null);
  assert.equal(result.status, 403);
  assert.equal(emails.length, 0);
});

test("app builds without the check keep signing up until the app switch is on", async () => {
  const off = edge();
  assert.equal((await off.send({ email: "member@example.invalid", ageConfirmed: true }, null)).status, 200);
  const on = edge({ env: (key) => key === "GRUNTR_TURNSTILE_ENFORCE_APPS" ? "true" : "test" });
  const blocked = await on.send({ email: "member@example.invalid", ageConfirmed: true }, null);
  assert.equal(blocked.status, 403);
  assert.equal(on.emails.length, 0);
  const web = await on.send({ email: "member@example.invalid", ageConfirmed: true });
  assert.equal(web.status, 200);
});
