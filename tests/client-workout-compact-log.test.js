const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const source = fs.readFileSync(path.join(__dirname, "../js/client-portal.js"), "utf8");
const html = fs.readFileSync(path.join(__dirname, "../client-dashboard.html"), "utf8");
const logStyles = fs.readFileSync(path.join(__dirname, "../css/client-logs-compact.css"), "utf8");

test("custom and Start Quick log titles are blue even when renamed; Apple Health stays warm white", () => {
  assert.match(source, /client-logs-session\$\{isCustomWorkoutHistoryTitle\(workout\.workout_title\)/);
  assert.match(source, /client-logs-session client-logs-health-session/);
  assert.match(logStyles, /client-logs-session\.is-custom-workout \.client-logs-session-copy strong[\s\S]*?color: #5aa9e8/);
  assert.match(logStyles, /client-logs-health-session \.client-logs-session-copy strong \{ color: #f7f3e9/);
});

function functionSource(name) {
  const match = new RegExp(`(?:async\\s+)?function\\s+${name}\\s*\\(`).exec(source);
  assert.ok(match, `${name} exists`);
  const start = match.index;
  const next = source.slice(start + match[0].length).search(/\n(?:async\s+)?function\s+[A-Za-z_$][\w$]*\s*\(/);
  assert.ok(next >= 0, `${name} has a following declaration`);
  return source.slice(start, start + match[0].length + next);
}

test("exercise titles open details and the Replace action keeps entered sets", () => {
  const keyMarkup = functionSource("customWorkoutGroupedExerciseKeyMarkup");
  const logMarkup = functionSource("customWorkoutGroupedSectionsMarkup");
  assert.match(keyMarkup, /<button type="button" data-change-custom-exercise="\$\{index\}"/);
  assert.match(logMarkup, /<button class="ios-log-exercise-title" type="button" data-ios-log-exercise-detail/);
  assert.match(logMarkup, /data-ios-log-action="change">Replace exercise/);

  const input = {
    value: "Leg Press",
    events: [],
    dispatchEvent(event) { this.events.push(event.type); }
  };
  const set = { weight: "180", reps: "10", classList: { contains: () => false } };
  const logElement = {};
  const carousel = { closest: () => null };
  const card = {};
  const block = { querySelector: () => null };
  let pickerSelect;
  let rendered = 0;
  const changeExercise = Function("deps", `
    const { input, set, logElement, carousel, card, block } = deps;
    const iosLogExerciseContext = () => ({ block, carousel, logElement, card });
    const customWorkoutEditableNameInput = () => input;
    const customWorkoutGroupedRows = () => [set];
    const workingSetType = "working";
    const openClientExerciseLibrary = (_input, onSelect) => { deps.setPickerSelect(onSelect); };
    const persistCustomWorkoutDraftForElement = () => {};
    const renderCustomWorkoutGroupedCard = () => { deps.rendered(); };
    const customWorkoutGroupedStatus = () => null;
    ${functionSource("handleIosLogExerciseAction")}
    return handleIosLogExerciseAction;
  `)({ input, set, logElement, carousel, card, block,
    setPickerSelect: (callback) => { pickerSelect = callback; },
    rendered: () => { rendered += 1; }
  });
  changeExercise({ dataset: { iosLogAction: "change" } });
  assert.equal(typeof pickerSelect, "function");
  pickerSelect("Hack Squat");
  assert.equal(input.value, "Hack Squat");
  assert.deepEqual(input.events, ["input", "change"]);
  assert.deepEqual([set.weight, set.reps], ["180", "10"]);
  assert.equal(rendered, 1);
});

test("all strength logger rows use a four-column Log box and only logged rows are saved", () => {
  const markup = functionSource("setRowMarkup");
  const fields = functionSource("exerciseLogFields");
  const grouped = functionSource("customWorkoutGroupedSetRowMarkup");
  const groupedSections = functionSource("customWorkoutGroupedSectionsMarkup");
  assert.match(markup, /data-complete-set aria-label="Log/);
  assert.doesNotMatch(markup, /data-set-rir|data-set-rest/);
  assert.match(fields, /<span>Set<\/span>[\s\S]*?<span>Weight<\/span>[\s\S]*?<span>Reps<\/span>[\s\S]*?<span>Log<\/span>/);
  assert.doesNotMatch(fields, /data-rir-help/);
  assert.match(grouped, /data-custom-grouped-set-toggle/);
  assert.doesNotMatch(grouped, /data-custom-grouped-field="rir"/);
  assert.doesNotMatch(groupedSections, /data-custom-grouped-(?:skip-warmup|log-warmup|log-round)/);
  assert.match(html, /client-workout-compact-log\.css/);

  const row = {
    dataset: {},
    classList: { contains: () => false },
    closest: () => null,
    querySelector(selector) { return { value: selector === "[data-set-weight]" ? "135" : "10" }; }
  };
  const check = Function("row", `
    const warmUpSetType = "warm_up";
    const setRowInputValues = (row) => ({ weightRaw: "135", repsRaw: "10", weightValue: 135, repsValue: 10 });
    ${functionSource("isSetRowLogged")}
    return isSetRowLogged(row);
  `);
  assert.equal(check(row), false);
  row.classList.contains = (name) => name === "is-complete";
  assert.equal(check(row), true);
});

test("logging a working set copies valid weight and reps into empty next-row fields", () => {
  const input = (value) => ({ value });
  const makeRow = (weight, reps, complete) => ({
    values: { weight: input(weight), reps: input(reps) },
    classList: { contains: () => complete },
    querySelector(selector) { return this.values[selector.match(/data-set-(weight|reps)/)[1]]; }
  });
  const first = makeRow("135", "10", true);
  const second = makeRow("", "", false);
  const third = makeRow("145", "", false);
  const rows = [first, second, third];
  const log = { querySelectorAll: () => rows };
  let drafts = 0;
  const prefill = Function("persist", `
    const warmUpSetType = "warm_up", workingSetType = "working";
    const setTypeForRow = () => workingSetType;
    const persistCustomWorkoutDraftForElement = persist;
    ${functionSource("customWorkoutGroupedCopyValue")}
    ${functionSource("prefillNextWorkingSet")}
    return prefillNextWorkingSet;
  `)(() => drafts++);
  assert.equal(prefill(log, first), 2);
  assert.deepEqual([second.values.weight.value, second.values.reps.value], ["135", "10"]);
  assert.equal(prefill(log, second), 1);
  assert.deepEqual([third.values.weight.value, third.values.reps.value], ["145", "10"]);
  assert.equal(drafts, 2);
});

test("grouped Log starts inline rest for an enabled exercise and prompts after its final set", async () => {
  const states = [new Set(), new Set()];
  const logs = [{ dataset: { workoutRestSeconds: "45" } }, { dataset: { workoutRestSeconds: "0" } }];
  const canonical = states.map((state, index) => ({ classList: { contains: (name) => name === "is-complete" && state.has(name) },
    dataset: {}, closest: () => logs[index] }));
  const panel = { dataset: { customWorkoutTitle: "Custom Workout" }, querySelector: () => ({ value: "2026-10-29" }) };
  const section = { dataset: { customGroupedRound: "1" } };
  const visible = canonical.map((_, index) => ({ dataset: { customGroupedSetType: "working", customGroupedExerciseIndex: String(index), customGroupedSetNumber: "1" }, closest: () => section }));
  const inlineAction = {};
  const carousel = { dataset: { customWorkoutFormat: "superset" }, closest: () => panel,
    querySelector: () => ({ querySelector: () => inlineAction }), querySelectorAll: () => [] };
  const button = visible.map((row) => ({ disabled: false, closest: (selector) => selector === ".custom-workout-grouped-row" ? row : carousel }));
  const status = { textContent: "" };
  const calls = { saved: 0, copied: 0, rest: 0, started: 0, prompted: 0 };
  const toggle = Function("deps", `
    const { canonical, carousel, panel, status, calls, logs } = deps;
    const warmUpSetType = "warm_up", workingSetType = "working", customWorkoutTitle = "Custom Workout";
    const workoutElapsedTimerState = null;
    const customWorkoutGroupedCanonicalRow = (_carousel, index) => canonical[Number(index)];
    const customWorkoutGroupedStatus = () => status;
    const setCustomWorkoutGroupedRowComplete = (row, complete) => complete ? deps.states[canonical.indexOf(row)].add("is-complete") : deps.states[canonical.indexOf(row)].delete("is-complete");
    const persistCustomWorkoutDraftForElement = () => {};
    const refreshCustomWorkoutGroupedCompletion = () => {};
    const requireWorkoutGymLocation = () => true;
    const customWorkoutGroupedTimerConflict = () => false;
    const validateCustomWorkoutGroupedExerciseNames = () => true;
    const validateCustomWorkoutGroupedSection = () => ({ valid: true });
    const customWorkoutGroupedLogElements = () => logs;
    const saveTrainingLogRows = async () => { calls.saved++; return { saved: true }; };
    const autoCopyCustomWorkoutGroupedNextRound = () => { calls.copied++; };
    const startWorkoutElapsedTimer = () => { calls.started++; };
    const renderCustomWorkoutGroupedCard = () => {};
    const automaticRestSeconds = () => 0;
    const customWorkoutGroupedRows = (log) => log === logs[0]
      ? [canonical[0], { classList: { contains: () => false } }] : [canonical[1]];
    const startAutomaticRestTimer = (_button, seconds, action) => {
      assert.equal(seconds, 45);
      assert.equal(action, deps.inlineAction);
      calls.rest++;
    };
    const openCustomWorkoutCompletedExercise = (_carousel, row, index, action, seconds) => {
      assert.equal(row, canonical[1]);
      assert.equal(index, 1);
      assert.equal(action, deps.inlineAction);
      assert.equal(seconds, 0);
      calls.prompted++;
    };
    const setCustomWorkoutGroupedRowError = () => {};
    const customWorkoutGroupedLogQueues = new WeakMap();
    const scrollToNextCustomWorkoutGroupedExercise = () => {};
    const drainCustomWorkoutGroupedLogQueue = () => {};
    const todayDate = () => "2026-10-29";
    const document = { querySelectorAll: () => [panel] };
    const assert = deps.assert;
    const selectedWorkoutExerciseRestSeconds = log => log.dataset.workoutRestSeconds === undefined ? null : Number(log.dataset.workoutRestSeconds);
    ${functionSource("workoutExerciseRestSeconds")}
    ${functionSource("toggleCustomWorkoutGroupedSet")}
    return toggleCustomWorkoutGroupedSet;
  `)({ canonical, carousel, panel, status, calls, states, logs, inlineAction, assert });
  const first = await toggle(button[0]);
  assert.equal(first.saved, true);
  assert.equal(calls.rest, 1);
  assert.equal(calls.prompted, 0);
  const last = await toggle(button[1]);
  assert.equal(last.saved, true);
  assert.deepEqual(calls, { saved: 2, copied: 2, rest: 1, started: 2, prompted: 1 });
  assert(canonical.every((row) => row.classList.contains("is-complete")));
  assert.equal(carousel.dataset.customGroupedRowSaving, undefined);
});

test("grouped rows show the same personal record and letter badges for special sets", () => {
  const render = Function(`
    const warmUpSetType = "warm_up";
    const escapeHtml = String;
    const setRowInputValues = () => ({ weightRaw: "", repsRaw: "" });
    const customWorkoutGroupedFieldMarkup = () => "";
    ${functionSource("customWorkoutGroupedSetRowMarkup")}
    return customWorkoutGroupedSetRowMarkup;
  `)();
  const cases = [
    [{ specialSetType: "drop" }, "D", "Drop set"],
    [{ specialSetType: "failure" }, "F", "Failure set"],
    [{ timedSet: "true" }, "T", "Timed set"],
    [{}, "A4", "round 4"]
  ];
  cases.forEach(([dataset, marker, label]) => {
    const markup = render({
      dataset: { ...dataset, personalRecordLabel: "205 lb × 5", personalRecordDescription: "Personal record, 205 lb × 5 reps" },
      classList: { contains: () => false },
      querySelector: () => null,
    }, "A4", 0, "working", 4, "Bench press");
    assert.match(markup, new RegExp(`Options for ${label}[^>]*>${marker}</button>`));
    if (dataset.timedSet) {
      assert.match(markup, /class="ios-log-previous" aria-label="Personal record, 205 lb × 5 reps">205 lb × 5<\/span>/);
      assert.doesNotMatch(markup, /data-client-pr-loads/);
    } else {
      assert.match(markup, /class="ios-log-previous"[^>]*data-client-pr-loads[^>]*aria-label="Personal record, 205 lb × 5 reps">205 lb × 5<\/button>/);
    }
  });
});
