const assert = require("node:assert/strict");
const fs = require("node:fs");
const test = require("node:test");
const vm = require("node:vm");

const html = fs.readFileSync(require.resolve("../coach-admin.html"), "utf8");
const script = fs.readFileSync(require.resolve("../js/coach-admin.js"), "utf8");
const assignmentLoader = script.match(/^async function loadSelectedClientCoachAssignment\([\s\S]*?\n\}/m)[0];
const owner = { id: "owner-id", email: "owner@example.test", email_confirmed_at: "2026-11-01" };
const client = { id: "current", client_email: " Client@Example.Test ", active: true, account_type: "client" };
const unavailableRegistry = { error: { code: "PGRST202" } };

function setup({ legacy = { data: null }, registry = unavailableRegistry, user = owner } = {}) {
  const field = { hidden: true };
  const label = { textContent: "Previous trainer" };
  const workspace = { hidden: false };
  const emailInput = { value: client.client_email };
  const calls = [];
  const context = {
    document: { getElementById: (id) => ({
      "client-assigned-coach-field": field,
      "client-assigned-coach": label,
      "coach-admin-workspace": workspace,
      "program-editor": { elements: { client_email: emailInput } }
    })[id] },
    ownerCoach: { email: owner.email, displayName: "Benjamin" },
    activeAdminTab: "profile",
    selectedProgramId: client.id,
    clientCoachAssignmentRequest: 0,
    normalizeEmail: (value) => String(value || "").trim().toLowerCase(),
    withRequestTimeout: (promise) => promise,
    coachSupabase: {
      auth: { getUser: async () => ({ data: { user } }) },
      from(table) {
        assert.equal(table, "training_coach_client_assignments");
        return { select(columns) {
          assert.equal(columns, "coach_user_id");
          return { eq(column, email) {
            assert.equal(column, "client_email");
            calls.push(email);
            return { maybeSingle: () => typeof legacy === "function" ? legacy(email) : legacy };
          } };
        } };
      },
      rpc(name) {
        assert.equal(name, "gruntr_owner_trainers");
        calls.push(name);
        return registry;
      }
    }
  };
  vm.runInNewContext(assignmentLoader, context);
  return { context, field, label, emailInput, calls, load: (record = client) => context.loadSelectedClientCoachAssignment(record) };
}

test("the assigned coach field is visible in the client profile when populated", () => {
  assert.match(html, /<h2>Client profile<\/h2>\s*<p id="client-assigned-coach-field" hidden>Assigned coach <strong id="client-assigned-coach" role="status">/);
});

test("a verified roster match displays Benjamin without using the optional trainer registry", async () => {
  const f = setup({ legacy: { data: { coach_user_id: owner.id } } });
  await f.load();
  assert.equal(f.field.hidden, false);
  assert.equal(f.label.textContent, "Benjamin");
  assert.deepEqual(f.calls, ["client@example.test"]);
});

test("unassigned and other trainer records do not display Benjamin", async () => {
  const empty = setup();
  await empty.load();
  assert.equal(empty.label.textContent, "Unassigned");

  const other = setup({ legacy: { data: { coach_user_id: "other" } } });
  await other.load();
  assert.equal(other.label.textContent, "Another trainer");

  const registry = setup({ registry: { data: { assignments: [
    { client_email: "unrelated@example.test", trainer_id: owner.id },
    { client_email: "client@example.test", trainer_id: "other" }
  ] } } });
  await registry.load();
  assert.equal(registry.label.textContent, "Another trainer");
});

test("no assignment is shown for a beta tester, draft, inactive or archived client", async () => {
  const f = setup();
  for (const program of [
    { ...client, account_type: "beta_tester" }, { ...client, id: "" },
    { ...client, active: false }, { ...client, client_archived: true }
  ]) {
    await f.load(program);
    assert.equal(f.field.hidden, true);
    assert.equal(f.label.textContent, "");
  }
  assert.deepEqual(f.calls, []);
});

test("verification and database failures are distinct from an unassigned client", async () => {
  const unverified = setup({ user: { ...owner, email_confirmed_at: null }, legacy: { data: { coach_user_id: owner.id } } });
  await unverified.load();
  assert.equal(unverified.label.textContent, "Assignment unavailable");

  const databaseFailure = setup({ legacy: { error: { code: "42501" } } });
  await databaseFailure.load();
  assert.equal(databaseFailure.label.textContent, "Assignment unavailable");
});

test("changing clients or editing the saved email clears stale results", async () => {
  const requests = new Map();
  const f = setup({ legacy: (email) => new Promise((resolve) => requests.set(email, resolve)) });
  const old = f.load();
  const nextClient = { ...client, id: "next", client_email: "next@example.test" };
  f.context.selectedProgramId = nextClient.id;
  f.emailInput.value = nextClient.client_email;
  const next = f.load(nextClient);
  requests.get("next@example.test")({ data: { coach_user_id: "other-id" } });
  await next;
  requests.get("client@example.test")({ data: { coach_user_id: owner.id } });
  await old;
  assert.equal(f.label.textContent, "Another trainer");

  f.emailInput.value = "draft@example.test";
  await f.load(nextClient);
  assert.equal(f.field.hidden, true);
  assert.equal(f.label.textContent, "");
});
