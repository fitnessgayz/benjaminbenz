const test = require("node:test");
const assert = require("node:assert/strict");
const vm = require("node:vm");
const fs = require("node:fs");
const path = require("node:path");
const source = fs.readFileSync(path.join(__dirname, "../js/client-portal.js"), "utf8");

const owner = "client@example.test";
const program = (type, fields = {}) => ({
  id: type, client_email: owner, membership_type: type, active: true,
  workouts: [], program_title: "Fixture " + type, ...fields
});
const panels = new Map();
const tabs = ["routines", "trainer"].map(name => ({
  name, dataset: { clientWorkoutHubTab: name }, state: {},
  setAttribute(key, value) { this.state[key] = value; },
  getAttribute() { return name; }
}));
const scope = vm.createContext({
  normalizeClientEmail: value => String(value || "").trim().toLowerCase(),
  activeDashboardUser: { email: owner }, activeClientEmail: owner, currentProgram: null,
  isCoachDashboardPreview: false, clientAvailablePrograms: [],
  clientWorkoutHubSection: "routines", clientPreviewProgramSelected: false,
  document: { querySelectorAll: () => tabs, getElementById: id => panels.get(id) },
  escapeHtml: value => String(value), clientWorkoutChoiceContent: ({title}) => title,
  clientWorkoutChoiceDialogMarkup: () => ""
});
for (const tab of tabs) panels.set(tab.name, {hidden: false});
const start = source.indexOf("function clientCoachingMembership(");
const htmlEnd = source.indexOf("  const assigned = workouts.filter", start);
assert.ok(start >= 0 && htmlEnd > start);
vm.runInContext(source.slice(start, htmlEnd) + "return '';\n}", scope);

test("canonical current ownership, membership, beta, archive and loading checks", () => {
  const pt = program("personal_training");
  const online = program("online_training");
  const beta = program("personal_training", {account_type: " BETA_TESTER "});
  const app = program("app_access_only", {workouts: [{title: "not entitlement evidence"}]});
  const unknown = program("other", {membership_requested_type: "personal_training"});
  const foreign = program("personal_training", {client_email: "other@example.test"});
  assert.equal(scope.clientPersonalTrainingAccess([pt], owner.toUpperCase()).state, "available");
  assert.equal(scope.clientPersonalTrainingAccess([online], owner).state, "available");
  assert.equal(scope.clientPersonalTrainingAccess([beta, app], owner).state, "app-only");
  assert.equal(scope.clientPersonalTrainingAccess([unknown, foreign, program("personal_training",{client_archived:true}), program("personal_training",{active:false})], owner).state, "unverified");
  assert.equal(scope.clientPersonalTrainingAccess([pt], "").state, "unverified");
  assert.equal(scope.clientPersonalTrainingAccess([pt, app], owner).programs.length, 1);
});

test("personal route opens the nested Trainer Program only for entitled clients", () => {
  scope.clientAvailablePrograms = [program("app_access_only")];
  scope.currentProgram = scope.clientAvailablePrograms[0];
  scope.clientPreviewProgramSelected = true;
  scope.selectClientWorkoutHubSection("personal");
  assert.equal(panels.get("routines").hidden, false);
  const html = scope.clientWorkoutListMarkup([]);
  assert.match(source, /Requires a coaching membership\./);
  assert.match(html, /<button[^>]*disabled[^>]*aria-labelledby="workout-personal-title"/);
  assert.doesNotMatch(html, /data-preview-program=/);
  scope.selectClientWorkoutHubSection("trainer");
  assert.equal(panels.get("trainer").hidden, false);
  scope.clientAvailablePrograms = [program("app_access_only"), program("online_training")];
  scope.selectClientWorkoutHubSection("personal");
  assert.equal(panels.get("trainer").hidden, false);
  assert.match(scope.clientWorkoutListMarkup([]), /data-preview-program="1"/);
});
test("an accepted trainer connection enables only its assigned owned program", () => {
  const assigned = program("app_access_only", {id: "assigned"});
  const unrelated = program("app_access_only", {id: "unrelated"});
  const foreign = program("app_access_only", {id: "foreign", client_email: "someone-else@example.test"});
  scope.clientAvailablePrograms = [unrelated, assigned, foreign];
  scope.activeDashboardUser = {email: owner, trainerProgramId: assigned.id};
  const access = scope.currentClientPersonalTrainingAccess();
  assert.equal(access.state, "available");
  assert.deepEqual(Array.from(access.programs, row => row.id), ["assigned"]);
  assert.equal(scope.clientPersonalTrainingAccess(scope.clientAvailablePrograms, owner, foreign.id).state, "app-only");
  scope.activeDashboardUser = {email: owner};
  assert.equal(scope.currentClientPersonalTrainingAccess().state, "app-only");
});
