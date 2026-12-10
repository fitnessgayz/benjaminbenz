const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { stripTypeScriptTypes } = require("node:module");
const vm = require("node:vm");

const source = readFileSync(path.join(__dirname, "../supabase/functions/request-client-access/index.ts"), "utf8");
const handlerSource = stripTypeScriptTypes(source.replace(/^import[^\n]+\n/gm, ""));

function edge({ reservation = "reserved", inviteError = null } = {}) {
  const rpcCalls = [];
  const emails = [];
  let handle;
  const admin = {
    rpc: async (name, args) => {
      rpcCalls.push({ name, args });
      const data = name === "reserve_gruntr_member_invite" ? "sent" : reservation;
      return { data, error: null };
    },
    auth: { admin: { inviteUserByEmail: async (email, options) => {
      emails.push({ email, options });
      return { error: inviteError };
    } } }
  };
  vm.runInNewContext(handlerSource, {
    serve: (listener) => { handle = listener; },
    createClient: () => admin,
    Deno: { env: { get: () => "test" } },
    crypto, TextEncoder, Response
  });
  const signup = (extra = {}) => handle(new Request("https://example.invalid/signup", {
    method: "POST",
    headers: { Origin: "https://gruntr.app" },
    body: JSON.stringify({ name: "Sample Member", email: "MEMBER@example.invalid", ...extra })
  }));
  return { signup, rpcCalls, emails };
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
