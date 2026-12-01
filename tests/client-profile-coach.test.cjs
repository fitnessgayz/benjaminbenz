const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const root = path.resolve(__dirname, "..");
const script = fs.readFileSync(path.join(root, "js/client-portal.js"), "utf8");
const profileFunctions = script.slice(
  script.indexOf("function clearClientProfileCoach()"),
  script.indexOf("function setClientDashboardTab(")
);

function fixture() {
  const coachName = { textContent: "" };
  const studio = { textContent: "", hidden: true };
  const row = {
    hidden: true,
    querySelector(selector) {
      if (selector === "[data-client-profile-coach-name]") return coachName;
      if (selector === "[data-client-profile-coach-studio]") return studio;
      throw new Error("Unexpected profile selector");
    }
  };
  let calls = 0;
  let resolve;
  const context = vm.createContext({
    clientProfileCoachRequest: 0,
    activeDashboardUser: { id: "client", email: "client@example.invalid" },
    activeClientEmail: "client@example.invalid",
    isCoachDashboardPreview: false,
    isCoachPortalEmail: email => email === "owner@example.invalid",
    normalizeClientEmail: email => String(email || "").trim().toLowerCase(),
    withTimeout: request => request,
    document: {
      querySelector(selector) {
        assert.equal(selector, "[data-client-profile-coach]");
        return row;
      }
    },
    supabaseClient: {
      rpc(name, ...args) {
        calls++;
        assert.equal(name, "gruntr_client_profile_coach");
        assert.deepEqual(args, []);
        return new Promise(finish => { resolve = finish; });
      }
    }
  });
  vm.runInContext(profileFunctions, context);
  return { context, coachName, studio, row, calls: () => calls, finish: value => resolve(value) };
}

test("shows the assigned name and optional studio as text on the client's Profile", async () => {
  const source = fs.readFileSync(path.join(root, "client-dashboard.html"), "utf8");
  assert.match(source, /data-client-dashboard-panel="profile"[\s\S]*?data-client-profile-coach hidden/);
  const { context, row, coachName, studio, finish } = fixture();
  const request = context.refreshClientProfileCoach();
  assert.equal(row.hidden, true);
  finish({ data: { coach_name: "Coach <i>Jordan</i>", studio_name: "Union Studio" } });
  await request;
  assert.equal(row.hidden, false);
  assert.equal(coachName.textContent, "Coach <i>Jordan</i>");
  assert.deepEqual(studio, { textContent: "Union Studio", hidden: false });

  const unassigned = context.refreshClientProfileCoach();
  assert.equal(row.hidden, true);
  finish({ data: null });
  await unassigned;
  assert.equal(coachName.textContent, "");
  assert.deepEqual(studio, { textContent: "", hidden: true });
  assert.equal(row.hidden, true);
});

test("skips coach preview and drops an old result after sign-out", async () => {
  const { context, row, coachName, calls, finish } = fixture();
  context.isCoachDashboardPreview = true;
  await context.refreshClientProfileCoach();
  assert.equal(calls(), 0);
  context.isCoachDashboardPreview = false;
  const request = context.refreshClientProfileCoach();
  assert.equal(calls(), 1);
  context.clearClientProfileCoach();
  finish({ data: { coach_name: "Previous Coach" } });
  await request;
  assert.equal(coachName.textContent, "");
  assert.equal(row.hidden, true);
});
