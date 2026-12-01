const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const portal = fs.readFileSync(path.join(__dirname, "../js/client-portal.js"), "utf8");

function sourceForFunction(name) {
  const start = portal.indexOf(`function ${name}(`);
  assert.ok(start >= 0, `${name} exists`);
  const end = portal.indexOf("\nfunction ", start + 1);
  return portal.slice(start, end < 0 ? undefined : end);
}

test("previous exercise weights stay with the selected gym", () => {
  const history = [
    { exercise_name: "Chest Press", exercise_code: "A1", gym_name: "Gym A", entry_date: "2026-10-01", set_number: 1, weight_used: 100 },
    { exercise_name: "Chest Press", exercise_code: "A1", gym_name: "Gym B", entry_date: "2026-10-02", set_number: 1, weight_used: 150 },
    { exercise_name: "Chest Press", exercise_code: "A1", gym_name: null, entry_date: "2026-09-30", set_number: 1, weight_used: 80 }
  ];
  const names = ["normalizeWorkoutGymName", "sameWorkoutGym", "workoutGymLocationForElement",
    "logKey", "logsForExercise", "normalizeExerciseHistoryName", "currentExerciseHistoryName",
    "exerciseHistoryLookup", "logsForExerciseDisplay"];
  const api = Function("trainingLogs", "exerciseNameInputForLog", "warmupExerciseCode", "cardioExerciseCode",
    `${names.map(sourceForFunction).join("\n")}; return { logsForExerciseDisplay };`)(
    history, (log) => log.nameInput, "WU", "CARDIO"
  );
  const panel = { querySelector: () => ({ value: " gym a " }) };
  const log = {
    dataset: { exerciseName: "Chest Press" },
    nameInput: { value: "Chest Press" },
    closest: () => panel
  };

  assert.deepEqual(api.logsForExerciseDisplay(log).map((row) => row.weight_used), [100]);
  panel.querySelector = () => ({ value: "Gym B" });
  assert.deepEqual(api.logsForExerciseDisplay(log).map((row) => row.weight_used), [150]);
  panel.querySelector = () => ({ value: "Home" });
  assert.deepEqual(api.logsForExerciseDisplay(log), []);
});

test("recent exercise recommendations keep each gym's own sets and skip unrelated exercises", () => {
  const history = [
    { exercise_name: "Bench Press", gym_name: "Gym A", entry_date: "2026-10-01", session_id: "a", set_type: "working", set_number: 1, weight_used: 100, reps: 10 },
    { exercise_name: "Bench Press", gym_name: "Gym A", entry_date: "2026-10-01", session_id: "a", set_type: "working", set_number: 2, weight_used: 105, reps: 8 },
    { exercise_name: "Bench Press", gym_name: "Gym B", entry_date: "2026-10-03", session_id: "b", set_type: "working", set_number: 1, weight_used: 150, reps: 6 },
    { exercise_name: "Bench Press", gym_name: null, entry_date: "2026-09-30", session_id: "old", set_type: "working", set_number: 1, weight_used: 85, reps: 12 },
    { exercise_name: "Archer Push-Up", gym_name: "Gym A", entry_date: "2026-10-05", session_id: "other", set_type: "working", set_number: 1, weight_used: 205, reps: 15 }
  ];
  const names = ["normalizeWorkoutGymName", "workoutGymLocationForElement", "normalizeExerciseHistoryName",
    "currentExerciseHistoryName", "exerciseHistoryLookup", "repeatedWorkoutSourceKey",
    "clientWorkoutHistorySessionKey", "recentExerciseHistoryByGym"];
  const api = Function("trainingLogs", "exerciseNameInputForLog", "warmupExerciseCode", "cardioExerciseCode",
    "normalizedSetType", "workingSetType", "todayDate",
    `${names.map(sourceForFunction).join("\n")}; return { recentExerciseHistoryByGym };`)(
      history, (log) => log.nameInput, "WU", "CARDIO", (type) => type, "working", () => "2026-10-29"
    );
  const panel = { querySelector: () => ({ value: "Gym A" }) };
  const log = { dataset: { exerciseName: "Bench Press" }, nameInput: { value: "Bench Press" },
    querySelector: () => ({ value: "2026-10-29" }), closest: () => panel };
  const results = api.recentExerciseHistoryByGym(log);
  assert.deepEqual(results.map((item) => item.gym), ["Gym A", "Gym B", ""]);
  assert.deepEqual(results[0].rows.map((row) => row.weight_used), [100, 105]);
  assert.deepEqual(results[1].rows.map((row) => row.weight_used), [150]);
  log.querySelector = () => ({ value: "2026-10-03" });
  panel.dataset = { repeatWorkoutSource: "session:b" };
  assert.deepEqual(api.recentExerciseHistoryByGym(log, 1)[0].rows.map((row) => row.weight_used), [150]);
  panel.dataset.repeatWorkoutSource = "";
  assert.deepEqual(api.recentExerciseHistoryByGym(log).map((item) => item.gym), ["Gym A", ""]);
  log.nameInput.value = "Never Done";
  assert.deepEqual(api.recentExerciseHistoryByGym(log), []);
});

test("the compact gym picker collapses history and lets clients remove gyms", () => {
  const storage = new Map();
  const names = ["normalizeWorkoutGymName", "sameWorkoutGym", "workoutGymPreferenceKey",
    "storedWorkoutGymNames", "defaultWorkoutGymName", "setDefaultWorkoutGymName",
    "rememberWorkoutGymHistory", "forgetWorkoutGymHistory", "recentWorkoutGymLocations",
    "workoutGymHistoryMarkup", "workoutGymPickerMarkup"];
  const api = Function("trainingLogs", "escapeHtml", "activeClientEmail", "window",
    `${names.map(sourceForFunction).join("\n")}; return { workoutGymPickerMarkup, forgetWorkoutGymHistory, recentWorkoutGymLocations };`)(
      [{ gym_name: "Gym A" }], (value) => String(value || ""), "client@example.com",
      { localStorage: { getItem: key => storage.get(key) || null,
        setItem: (key, value) => storage.set(key, value), removeItem: key => storage.delete(key) } }
    );
  const markup = api.workoutGymPickerMarkup("", 2);
  assert.match(markup, /Gym location \(optional\)/);
  assert.match(markup, /Gym, Home, or Outdoors/);
  assert.match(markup, /<details class="workout-gym-history">/);
  assert.match(markup, /data-workout-gym-remove="Gym A"/);
  assert.doesNotMatch(markup, /Find nearby gyms|Choose once before you start/);
  api.forgetWorkoutGymHistory("Gym A");
  assert.deepEqual(api.recentWorkoutGymLocations(), []);
});

test("new workouts use today's confirmed gym before the default and preserve explicit or stored gym choices", () => {
  const current = "2026-10-07";
  let storage = null;
  const load = Function("window", "activeClientEmail", "trainingLogs", "workoutGymStorageKey", "normalizeClientEmail", "defaultWorkoutGymName", "todayDate",
    `${sourceForFunction("normalizeWorkoutGymName")}\n${sourceForFunction("storedWorkoutGymLocation")}; return storedWorkoutGymLocation;`)(
      { localStorage: { getItem: () => storage }, FWB_WEEKLY_ACTIVITY: { checkedInGym: (owner, date) => owner === "client@example.com" && date === current ? "Visited gym" : "" } },
      "Client@example.com", [{ workout_title: "Saved session", entry_date: current, gym_name: "Gym on saved log" }], () => "key", email => email.toLowerCase(), () => "Default gym", () => current
    );
  assert.equal(load("New session"), "Visited gym");
  assert.equal(load("New session", "2026-10-06"), "Default gym");
  assert.equal(load("Saved session"), "Gym on saved log");
  storage = "Selected manually";
  assert.equal(load("New session"), "Selected manually");
});

test("an exercise without a demo photo uses highlighted muscle artwork", () => {
  const render = Function("exerciseMedia", "approvedExerciseForName", "normalizeMuscle",
    "inferExerciseMuscles", "muscleMeta", "escapeHtml",
    `${sourceForFunction("exerciseMediaButtonMarkup")}; return exerciseMediaButtonMarkup;`)(
      () => ({ imageUrl: "" }), () => null, () => "",
      ({ name }) => name.includes("Pulldown") ? ["lats"] : [], { lats: { label: "Lats" } },
      (value) => String(value)
    );
  const markup = render({ name: "Iso-Lateral Front Lat Pulldown" }, { compact: true });
  assert.match(markup, /images\/muscle-highlights\/library\/lats\.png/);
  assert.match(markup, /Iso-Lateral Front Lat Pulldown highlighted muscles/);
  const defaultArtwork = render({ name: "Custom movement" }, { compact: true, defaultArtwork: true });
  assert.match(defaultArtwork, /images\/muscle-highlights\/library\/anatomy-base\.png/);
  assert.match(defaultArtwork, /alt=""/);
  assert.equal(render({ name: "Custom movement" }, { compact: true }), "");
});

test("a superset card lets the client choose the workout's gym without leaving the round", () => {
  const events = {};
  const calls = [];
  const attributes = new Map([["list", "gym-options"]]);
  const error = { hidden: true };
  const mirrorError = { hidden: true };
  const lockedHint = { hidden: true };
  const source = {
    value: "", readOnly: false, title: "",
    getAttribute: name => attributes.get(name) || null,
    setAttribute: (name, value) => attributes.set(name, String(value)),
    removeAttribute: name => attributes.delete(name)
  };
  const mirror = {
    value: "", readOnly: false,
    setAttribute(name, value) { this[name] = value; },
    closest: selector => selector === ".custom-workout-grouped-gym"
      ? { querySelector: child => child === "[data-custom-grouped-gym-error]" ? mirrorError : lockedHint } : panel,
    scrollIntoView() { calls.push("scroll-mirror"); },
    focus() { calls.push("focus-mirror"); }
  };
  const panel = {
    querySelector: selector => selector === "[data-workout-gym-error]" ? error
      : selector === "[data-custom-grouped-gym]" ? mirror : source,
    querySelectorAll: selector => selector === "[data-custom-grouped-gym]" ? [mirror] : [{ id: "exercise" }]
  };
  const api = Function("document", "rememberWorkoutGymLocation", "rememberWorkoutGymHistory", "refreshWorkoutGymControls", "persistCustomWorkoutDraftFromPanel",
    "renderPreviousExerciseWeights", "renderWorkoutProgression",
    `${["normalizeWorkoutGymName", "syncGroupedWorkoutGymInputs", "requireWorkoutGymLocation", "handleTrainingDateChange"]
      .map(sourceForFunction).join("\n")}; return { requireWorkoutGymLocation, handleTrainingDateChange };`)(
      { addEventListener(name, handler) { events[name] = handler; } },
      () => calls.push("remember"), () => calls.push("history"), () => {}, () => calls.push("draft"),
      () => calls.push("weights"), () => calls.push("progression")
    );
  api.handleTrainingDateChange();
  assert.equal(api.requireWorkoutGymLocation(panel), true);
  assert.equal(mirrorError.hidden, true);

  mirror.value = "  Gym A  ";
  events.input({ target: { closest: selector => selector === "[data-custom-grouped-gym]" ? mirror : null } });
  assert.equal(source.value, "  Gym A  ");
  events.change({ target: { closest: selector => selector === "[data-custom-grouped-gym]" ? mirror : null } });
  assert.equal(source.value, "Gym A");
  assert.equal(mirror.value, "Gym A");
  assert.equal(mirrorError.hidden, true);
  assert.ok(calls.includes("weights") && calls.includes("progression"));
  assert.equal(api.requireWorkoutGymLocation(panel), true);
});

test("superset and circuit cards use the workout-level gym selector", () => {
  const render = Function("normalizeCustomWorkoutFormat", "workoutCarouselExerciseCode", "setCountFromPrescription",
    "customWorkoutGroupNameEditorMarkup", "escapeHtml", "customWorkoutCardMarkup", "customWorkoutInlineGroupOptionsMarkup",
    `${sourceForFunction("customWorkoutGroupedRoundCardMarkup")}; return customWorkoutGroupedRoundCardMarkup;`)(
      value => value, (_format, _group, index) => `A${index + 1}`, () => 3,
      () => "", value => String(value), () => "", () => ""
    );
  for (const format of ["superset", "circuit"]) {
    const markup = render(format, [{ name: "Squat" }, { name: "Row" }], 0, 0, "Custom workout", { panelFormat: format });
    assert.doesNotMatch(markup, /data-custom-grouped-gym|Gym location \(optional\)/);
    assert.match(markup, /data-custom-workout-format="(?:superset|circuit)"/);
  }
  assert.match(portal, /<div class="custom-workout-launcher-gym">\$\{workoutGymPickerMarkup/);
});
