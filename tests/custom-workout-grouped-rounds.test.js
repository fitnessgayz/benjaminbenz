const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const root = path.resolve(__dirname, "..");
const portal = fs.readFileSync(path.join(root, "js/client-portal.js"), "utf8");
const mobileStyles = fs.readFileSync(path.join(root, "css/custom-workout-mobile-fix.css"), "utf8");

function sourceForFunction(name) {
  const plainStart = portal.indexOf(`function ${name}(`);
  const asyncStart = portal.indexOf(`async function ${name}(`);
  const start = plainStart >= 0 ? plainStart : asyncStart;

  assert.ok(start >= 0, `Expected ${name} to exist`);

  const signatureEnd = portal.indexOf("\n", start);
  const bodyStart = portal.lastIndexOf("{", signatureEnd);
  let depth = 0;
  let quote = "";
  let escaped = false;
  let templateDepth = 0;

  for (let index = bodyStart; index < portal.length; index += 1) {
    const character = portal[index];
    const next = portal[index + 1];

    if (escaped) {
      escaped = false;
      continue;
    }
    if (character === "\\") {
      escaped = true;
      continue;
    }
    if (quote) {
      if (quote === "`" && character === "$" && next === "{") {
        templateDepth += 1;
        index += 1;
        continue;
      }
      if (quote === "`" && character === "}" && templateDepth > 0) {
        templateDepth -= 1;
        continue;
      }
      if (character === quote && templateDepth === 0) quote = "";
      continue;
    }
    if (character === "'" || character === '"' || character === "`") {
      quote = character;
      continue;
    }
    if (character === "{") depth += 1;
    if (character === "}") {
      depth -= 1;
      if (depth === 0) return portal.slice(start, index + 1);
    }
  }

  assert.fail(`Could not read ${name}`);
}

test("renders grouped custom workouts as one full-width card instead of a swipe deck", () => {
  const groupedMarkup = sourceForFunction("customWorkoutGroupedRoundCardMarkup");
  const groupBranch = sourceForFunction("customWorkoutCarouselGroupMarkup");

  assert.match(groupedMarkup, /data-custom-workout-grouped="true"/);
  assert.equal((groupedMarkup.match(/class="custom-workout-grouped-card"/g) || []).length, 1);
  assert.doesNotMatch(groupedMarkup, /data-workout-next-exercise/);
  assert.match(groupedMarkup, /data-custom-workout-grouped-source hidden aria-hidden="true"/);
  assert.doesNotMatch(groupedMarkup, /data-custom-workout-exercise-deck|data-workout-group-next-card/);
  assert.match(
    groupBranch,
    /return customWorkoutGroupedRoundCardMarkup\(/,
  );
  assert.match(
    mobileStyles,
    /\[data-custom-workout-grouped="true"\] \.custom-workout-grouped-card \{[\s\S]*?width: 100%;[\s\S]*?max-width: 100%;[\s\S]*?min-width: 0;[\s\S]*?overflow: hidden;/,
  );
  assert.match(
    mobileStyles,
    /\[data-custom-workout-grouped="true"\] \.custom-workout-grouped-source \{[\s\S]*?display: none !important;/,
  );
});

test("exercise menu changes the custom workout format through its existing editor", () => {
  const panel = { dataset: { customWorkoutFormat: "superset" },
    classList: { contains: (name) => name === "client-workout-panel-custom" } };
  const carousel = { closest: () => panel };
  const block = { querySelector: () => ({ removeAttribute() {}, querySelector: () => null }) };
  let reversed = false;
  const context = vm.createContext({
    iosLogExerciseContext: () => ({ block, carousel, logElement: {} }),
    updateCustomWorkoutFormat: (target, value) => { reversed = target === panel && value === "single"; },
  });
  vm.runInContext(sourceForFunction("handleIosLogExerciseAction"), context);
  context.handleIosLogExerciseAction({ dataset: { iosLogAction: "format", iosLogFormat: "single" } });
  assert.equal(reversed, true);
});

test("uses a compact collapsible EXERCISES editor with per-exercise delete controls", () => {
  const editorMarkup = sourceForFunction("customWorkoutGroupNameEditorMarkup");
  const rowMarkup = sourceForFunction("customWorkoutGroupNameRowMarkup");

  assert.match(editorMarkup, /<strong>Exercises<\/strong>/);
  assert.doesNotMatch(editorMarkup, /<strong>Exercise names<\/strong>/i);
  assert.match(editorMarkup, /data-custom-workout-group-name-toggle/);
  assert.match(editorMarkup, /data-custom-workout-group-name-fields/);
  assert.match(rowMarkup, /data-custom-workout-group-delete="\$\{index\}"/);
  assert.match(rowMarkup, /aria-label="Delete \$\{escapeHtml\(position\)\}"/);
  assert.match(
    mobileStyles,
    /\[data-custom-workout-grouped="true"\] \.custom-workout-group-name-toggle i \{[\s\S]*?width: 44px;[\s\S]*?height: 44px;/,
  );
});

test("renders exercise-first cards with a PR column and per-exercise Rest and Note", () => {
  const groupedMarkup = sourceForFunction("customWorkoutGroupedRoundCardMarkup");
  const sections = sourceForFunction("customWorkoutGroupedSectionsMarkup");
  const rowMarkup = sourceForFunction("customWorkoutGroupedSetRowMarkup");

  assert.match(sections, /return logElements\.map\(\(logElement, exerciseIndex\)/);
  assert.match(sections, /class="ios-log-exercise-card"/);
  assert.match(sections, /class="ios-log-exercise-header"/);
  assert.match(sections, /class="ios-log-exercise-menu"/);
  assert.match(sections, /data-ios-log-action="format"/);
  assert.match(sections, /hideInfo: true/);
  assert.match(sections, /data-ios-log-action="collapse"/);
  assert.doesNotMatch(sections, /data-ios-log-exercise-collapse|data-ios-log-action="add-warmup"|data-ios-log-action="remove-set"/);
  assert.match(sections, /warmUpRows\.map\(\(row, index\) => rowMarkup\(row, warmUpSetType, index\)\)/);
  assert.match(sections, /workingRows\.map\(\(row, index\) => rowMarkup\(row, workingSetType, index\)\)/);
  assert.doesNotMatch(sections, /data-custom-grouped-skip-warmup|data-custom-grouped-log-warmup/);
  assert.match(sections, /<span>Set<\/span><span>PR<\/span><span>Weight<\/span><span>Reps \/ sec<\/span><span>Log<\/span>/);
  assert.equal(
    (sections.match(/\$\{columnLabelsMarkup\}/g) || []).length,
    1,
    "Column labels should appear once per exercise card, above warm-up and working rows",
  );
  assert.doesNotMatch(groupedMarkup, /custom-workout-grouped-columns/);
  assert.doesNotMatch(sections, /data-custom-grouped-log-round=/);
  assert.doesNotMatch(sections, /data-one-rm-open|one-rm-pr-trigger|custom-workout-grouped-copy-weights/);
  assert.match(sections, /data-ios-log-rest/);
  assert.match(sections, /data-ios-log-note-toggle/);
  assert.match(rowMarkup, /data-custom-grouped-set-toggle/);
  assert.match(rowMarkup, /class="ios-log-previous"[^>]*>\$\{escapeHtml\(row\?\.dataset.personalRecordLabel/);
  assert.match(groupedMarkup, /data-custom-grouped-remove-round/);
  assert.match(groupedMarkup, /data-custom-grouped-round-count/);
  assert.match(groupedMarkup, /data-custom-grouped-add-round/);
  assert.match(groupedMarkup, /data-custom-grouped-finish-workout>Finish workout<\/button>/);
});

test("visible grouped markup gives each exercise one card and PR column without a PR calculator", () => {
  const render = Function("deps", `
    const { logElements, customWorkoutGroupedRows } = deps;
    const warmUpSetType = "warm_up", workingSetType = "working";
    const customWorkoutGroupedLogElements = () => logElements;
    const currentExerciseLabel = (log) => log.name;
    const exerciseMediaButtonMarkup = () => '<img alt="" src="exercise.png">';
    const exerciseLibraryMetaLabel = () => "Chest | Barbell";
    const customWorkoutGroupedRoundIsLogged = () => false;
    const customWorkoutGroupedRoundCode = (round, exercise) => "A" + (exercise + 1) + "-" + round;
    const customWorkoutGroupedSetRowMarkup = (_row, code) => '<div data-visible-set="' + code + '"></div>';
    const escapeHtml = (value) => String(value);
    const workoutExerciseRestOptions = [0,30,60,90];
    const selectedWorkoutExerciseRestSeconds = () => null;
    ${sourceForFunction("customWorkoutGroupedSectionsMarkup")}
    return customWorkoutGroupedSectionsMarkup;
  `)({
    logElements: ["Bench Press", "Dumbbell Row"].map((name) => ({
      name,
      dataset: {},
      querySelector: () => null,
      warmups: [],
      working: [{ classList: { contains: () => false } }]
    })),
    customWorkoutGroupedRows: (log, type) => type === "warm_up" ? log.warmups : log.working
  });
  const markup = render({ dataset: { customWorkoutFormat: "superset", customWorkoutGroup: "0" }, closest: () => null });

  assert.equal((markup.match(/class="ios-log-exercise-card"/g) || []).length, 2);
  assert.equal((markup.match(/<span>PR<\/span>/g) || []).length, 2);
  assert.equal((markup.match(/class="ios-log-exercise-menu"/g) || []).length, 2);
  assert.match(markup, /A1<\/span><span class="ios-log-exercise-name">Bench Press<\/span>/);
  assert.match(markup, /A2<\/span><span class="ios-log-exercise-name">Dumbbell Row<\/span>/);
  assert.doesNotMatch(markup, /data-one-rm-open|one-rm-pr-trigger|Estimate 1RM|data-custom-grouped-history/);
});

test("custom straight sets, supersets, and circuits use compact warm-up and sets selectors", () => {
  const groupedMarkup = sourceForFunction("customWorkoutGroupedRoundCardMarkup");
  const cardMarkup = sourceForFunction("customWorkoutCardMarkup");
  const logFields = sourceForFunction("exerciseLogFields");
  const rowMarkup = sourceForFunction("setRows");
  const interactions = sourceForFunction("handleWorkoutInteractions");

  assert.match(groupedMarkup, /setCountControls = !options\.assigned/);
  assert.match(groupedMarkup, /data-custom-grouped-warmup-count/);
  assert.match(groupedMarkup, /Array\.from\(\{ length: 4 \}/);
  assert.match(groupedMarkup, /data-custom-grouped-working-count/);
  assert.match(groupedMarkup, /Array\.from\(\{ length: 10 \}/);
  assert.match(cardMarkup, /includeWarmUp: Boolean\(exercise.generated\) && cardFormat !== "single"/);
  assert.match(logFields, /data-omit-warmup="true"/);
  assert.match(rowMarkup, /options\.includeWarmUp === false \? \[\]/);
  assert.match(interactions, /changeCustomWorkoutGroupedSetCount\(groupedSetCount\)/);
  assert.match(mobileStyles, /\.custom-workout-grouped-set-selectors \{[\s\S]*?grid-template-columns: repeat\(2, minmax\(0, 1fr\)\);[\s\S]*?gap: 6px;/);
  assert.match(mobileStyles, /\.custom-workout-grouped-count-field\.is-working select \{[\s\S]*?background: #ffd400 !important;/);
});

test("grouped set count changes apply to every exercise without deleting entered rows", () => {
  const change = sourceForFunction("changeCustomWorkoutGroupedSetCount");
  const makeLog = () => {
    const log = { dataset: {}, rows: [] };
    log.querySelector = () => ({
      querySelector: () => ({ dataset: { defaultPlaceholder: "0" } }),
      insertAdjacentHTML(_position, markup) {
        log.rows.push(makeRow(log, markup.split("|")[0]));
      }
    });
    return log;
  };
  const makeRow = (log, type, values = {}) => ({
    dataset: { setType: type },
    values: { weightRaw: "", repsRaw: "", ...values },
    classList: { contains: () => false },
    remove() { log.rows.splice(log.rows.indexOf(this), 1); }
  });
  const logs = [makeLog(), makeLog()];
  logs.forEach((log) => log.rows.push(makeRow(log, "working"), makeRow(log, "working"), makeRow(log, "working")));
  const carousel = { dataset: { customWorkoutFormat: "superset" }, closest: () => ({}) };
  const select = { value: "4", closest: () => carousel, matches: () => false };
  const status = { textContent: "" };
  const changeCount = Function(
    "customWorkoutGroupedLogElements", "warmUpSetType", "workingSetType", "customWorkoutGroupedRows",
    "setRowInputValues", "customWorkoutGroupedStatus", "warmUpSetNumberBase", "setRowMarkup",
    "renumberSetRows", "updateSetHistoryPlaceholders", "syncVisibleSetTarget", "updateVisibleSetProgress",
    "persistCustomWorkoutDraftForElement", "renderCustomWorkoutGroupedCard",
    `${change}; return changeCustomWorkoutGroupedSetCount;`
  )(
    () => logs, "warm_up", "working", (log, type) => log.rows.filter((row) => row.dataset.setType === type),
    (row) => row.values, () => status, 1000, (number, reps, type) => `${type}|${number}|${reps}`,
    () => {}, () => {}, () => {}, () => {}, () => {}, () => {}
  );
  assert.equal(changeCount(select), true);
  assert.deepEqual(logs.map((log) => log.rows.length), [4, 4]);
  logs[1].rows[3].values.weightRaw = "45";
  select.value = "3";
  assert.equal(changeCount(select), false);
  assert.deepEqual(logs.map((log) => log.rows.length), [4, 4]);
  assert.equal(select.value, "4");
  logs[1].rows[3].values.weightRaw = "";
  assert.equal(changeCount({ ...select, value: "3" }), true);
  assert.deepEqual(logs.map((log) => log.rows.length), [3, 3]);
});

test("changing set counts preserves entered rows and blocks destructive reductions", () => {
  const change = sourceForFunction("changeCustomWorkoutGroupedSetCount");
  const row = (type, values = {}) => ({
    dataset: { setType: type },
    values: { weightRaw: "", repsRaw: "", ...values },
    classList: { contains: () => false },
    remove() { log.rows.splice(log.rows.indexOf(this), 1); }
  });
  const log = { dataset: { omitWarmup: "true" }, rows: [], querySelector: () => rows };
  const rows = {
    querySelector: () => ({ dataset: { defaultPlaceholder: "0" } }),
    insertAdjacentHTML(_position, markup) {
      const [type] = markup.split("|");
      log.rows.push(row(type));
    }
  };
  const first = row("working", { weightRaw: "20", repsRaw: "10" });
  const second = row("working");
  const third = row("working", { weightRaw: "35", repsRaw: "" });
  log.rows.push(first, second, third);
  const status = { textContent: "" };
  const carousel = { dataset: { customWorkoutFormat: "single" }, closest: () => ({}) };
  const selects = {
    warm: { value: "1", closest: () => carousel, matches: () => true },
    working: { value: "2", closest: () => carousel, matches: () => false }
  };
  const saved = [];
  const changeCount = Function(
    "customWorkoutGroupedLogElements", "warmUpSetType", "workingSetType", "customWorkoutGroupedRows",
    "setRowInputValues", "customWorkoutGroupedStatus", "warmUpSetNumberBase", "setRowMarkup",
    "renumberSetRows", "updateSetHistoryPlaceholders", "syncVisibleSetTarget", "updateVisibleSetProgress",
    "persistCustomWorkoutDraftForElement", "renderCustomWorkoutGroupedCard",
    `${change}; return changeCustomWorkoutGroupedSetCount;`
  )(
    () => [log], "warm_up", "working", (element, type) => element.rows.filter((item) => item.dataset.setType === type),
    (item) => item.values, () => status, 1000, (number, reps, type) => `${type}|${number}|${reps}`,
    () => {}, () => {}, () => {}, () => {},
    () => saved.push(log.rows.map((item) => item.dataset.setType)), () => {}
  );

  assert.equal(changeCount(selects.warm), true);
  assert.equal(log.rows.filter((item) => item.dataset.setType === "warm_up").length, 1);
  assert.equal(log.dataset.omitWarmup, undefined);

  assert.equal(changeCount(selects.working), false);
  assert.equal(selects.working.value, "3");
  assert.equal(log.rows.includes(third), true);
  assert.match(status.textContent, /Clear or reopen/);

  third.values.weightRaw = "";
  selects.working.value = "2";
  assert.equal(changeCount(selects.working), true);
  selects.warm.value = "2";
  assert.equal(changeCount(selects.warm), true);
  assert.equal(log.rows.length, 4, "same-total warm-up/sets redistribution keeps four rows");
  assert.equal(log.rows.includes(first), true, "entered working row is preserved");
  assert.equal(log.rows.includes(second), true);

  const warmRows = log.rows.filter((item) => item.dataset.setType === "warm_up");
  warmRows[1].values.repsRaw = "5";
  selects.warm.value = "0";
  assert.equal(changeCount(selects.warm), false);
  assert.equal(selects.warm.value, "2");
  assert.equal(log.rows.includes(warmRows[1]), true);
  warmRows[1].values.repsRaw = "";
  assert.equal(changeCount({ ...selects.warm, value: "0" }), true);
  assert.equal(log.dataset.omitWarmup, "true");
  assert.deepEqual(saved.at(-1), ["working", "working"]);
});

test("accepts optional warm-ups while validating working reps", () => {
  const fieldMarkup = sourceForFunction("customWorkoutGroupedFieldMarkup");
  const validate = sourceForFunction("validateCustomWorkoutGroupedSection");
  const placeholder = sourceForFunction("numericSetPlaceholder");
  const applyPlaceholder = sourceForFunction("applyNumericSetPlaceholder");
  const validateSection = Function(
    "customWorkoutGroupedStatus",
    "warmUpSetType",
    `const setCustomWorkoutGroupedRowError = () => {}; ${placeholder}; ${applyPlaceholder}; ${validate}; return validateCustomWorkoutGroupedSection;`,
  )(() => null, "warm_up");
  const input = (value) => ({
    value,
    invalid: false,
    setAttribute(name) { if (name === "aria-invalid") this.invalid = true; },
    removeAttribute(name) { if (name === "aria-invalid") this.invalid = false; },
    focus() {},
  });
  const row = (setType, weight, reps, rir) => {
    const fields = { weight: input(weight), reps: input(reps), rir: input(rir) };
    return {
      dataset: { customGroupedSetType: setType },
      fields,
      querySelector(selector) {
        return fields[selector.match(/="([^"]+)"/)?.[1]] || null;
      },
    };
  };
  const section = (rows) => ({
    querySelectorAll: () => rows,
    closest: () => null,
  });

  assert.match(fieldMarkup, /min="0"/);
  assert.doesNotMatch(fieldMarkup, /RIR|rir/);
  assert.match(validate, /data-custom-grouped-field/);
  assert.match(validate, /aria-invalid/);
  assert.match(validate, /weight/);
  assert.match(validate, /reps/);
  assert.doesNotMatch(validate, /RIR|rir/);
  assert.match(validate, /< 0/);
  assert.match(validate, /<= 0/);
  assert.doesNotMatch(validate, /field === "weight"[^\n]*<= 0/);

  const skippedWarmUp = row("warm_up", "0", "0", "");
  assert.equal(validateSection(section([skippedWarmUp]), { focus: false }).valid, true);

  const workingSet = row("working", "0", "1", "");
  assert.equal(validateSection(section([workingSet]), { focus: false }).valid, true);

  const zeroRepWorkingSet = row("working", "0", "0", "");
  assert.equal(validateSection(section([zeroRepWorkingSet]), { focus: false }).valid, false);
  assert.equal(zeroRepWorkingSet.fields.reps.invalid, true);

});

test("grey numeric set values become logged inputs, with zero allowed only for weight", () => {
  const source = ["numericSetPlaceholder", "applyNumericSetPlaceholder", "validateCustomWorkoutGroupedSection"]
    .map(sourceForFunction).join("\n");
  const canonical = { weight: { value: "" }, reps: { value: "" }, querySelector(selector) {
    return this[selector.includes("weight") ? "weight" : "reps"];
  } };
  const validate = Function("canonical", "warmUpSetType", `
    const customWorkoutGroupedStatus = () => null;
    const customWorkoutGroupedCanonicalRow = () => canonical;
    const setCustomWorkoutGroupedRowError = () => {};
    ${source}
    return validateCustomWorkoutGroupedSection;
  `)(canonical, "warm_up");
  const input = (placeholder) => ({ value: "", placeholder, setAttribute() {}, removeAttribute() {}, focus() {} });
  const row = (weightPlaceholder, repsPlaceholder) => {
    const fields = { weight: input(weightPlaceholder), reps: input(repsPlaceholder) };
    return { dataset: { customGroupedSetType: "working", customGroupedExerciseIndex: "0", customGroupedSetNumber: "1" },
      fields, closest: () => ({}), querySelector(selector) {
        return fields[selector.includes('="weight"') ? "weight" : "reps"];
      } };
  };
  const section = (item) => ({ querySelectorAll: () => [item], closest: () => null });

  const valid = row("0", "8");
  assert.equal(validate(section(valid), { focus: false }).valid, true);
  assert.equal(valid.fields.weight.value, "0");
  assert.equal(valid.fields.reps.value, "8");
  assert.equal(canonical.weight.value, "0");
  assert.equal(canonical.reps.value, "8");

  const zeroReps = row("0", "0");
  assert.equal(validate(section(zeroReps), { focus: false }).valid, false);
  assert.equal(zeroReps.fields.weight.value, "0");
  assert.equal(zeroReps.fields.reps.value, "");

  const range = row("45", "8–12");
  assert.equal(validate(section(range), { focus: false }).valid, false);
  assert.equal(range.fields.reps.value, "");
});

test("explicit warm-up Log accepts grey numeric values without auto-logging optional warm-ups", () => {
  const source = ["numericSetPlaceholder", "completeEnteredCustomWorkoutWarmUps"].map(sourceForFunction).join("\n");
  const canonical = { classList: { contains: () => false } };
  const run = Function("rows", "canonical", `
    const warmUpSetType = "warm_up";
    const customWorkoutGroupedStatus = () => null;
    const validateCustomWorkoutGroupedSection = () => ({ valid: true });
    const customWorkoutGroupedCanonicalRow = () => canonical;
    const setCustomWorkoutGroupedRowComplete = () => {};
    ${source}
    const section = { querySelectorAll: () => rows };
    const carousel = { querySelector: () => section };
    return (options) => completeEnteredCustomWorkoutWarmUps(carousel, options);
  `)([{ querySelectorAll: () => [
    { value: "", placeholder: "0" }, { value: "", placeholder: "10" }
  ], querySelector(selector) { return selector.includes('="weight"')
    ? { value: "", placeholder: "0" } : { value: "", placeholder: "10" }; },
  dataset: { customGroupedExerciseIndex: "0", customGroupedSetType: "warm_up", customGroupedSetNumber: "1001" } }], canonical);
  assert.equal(run({}).rows.length, 1);
  assert.equal(run({ optional: true }).rows.length, 0);
});

test("starts the persistent workout timer and rest timer after a successful round log", () => {
  const logRound = sourceForFunction("logCustomWorkoutGroupedRound");
  const readTimer = sourceForFunction("readWorkoutElapsedTimerState");
  const startTimer = sourceForFunction("startWorkoutElapsedTimer");
  const renderTimer = sourceForFunction("renderWorkoutElapsedTimer");

  assert.match(logRound, /validateCustomWorkoutGroupedSection/);
  assert.match(logRound, /saveTrainingLogRows/);
  assert.match(logRound, /if \(!workoutElapsedTimerState\)/);
  assert.match(logRound, /startWorkoutElapsedTimer\([\s\S]*?startedAfterRound: roundNumber/);
  assert.match(logRound, /customWorkoutGroupedRestAction/);
  assert.match(logRound, /startAutomaticRestTimer\(/);
  assert.match(sourceForFunction("startAutomaticRestTimer"), /setRestTimerDuration\(seconds\)[\s\S]*?startOrPauseRestTimer\(\)/);
  assert.match(readTimer, /startedAfterRound/);
  assert.match(startTimer, /context\.startedAfterRound/);
  assert.match(renderTimer, /renderCustomWorkoutGroupedTimerPanels\(\)/);
});

test("logging or skipping a grouped warm-up leaves automatic rest stopped", () => {
  const logWarmUp = sourceForFunction("logCustomWorkoutGroupedWarmUp");
  const skipWarmUp = sourceForFunction("skipCustomWorkoutGroupedWarmUp");
  const interactions = sourceForFunction("handleWorkoutInteractions");

  assert.match(logWarmUp, /if \(!result\.saved\) return result/);
  assert.match(logWarmUp, /customWorkoutGroupedRestAction = null/);
  assert.doesNotMatch(logWarmUp, /startAutomaticRestTimer|resetRestTimer\(\)|startOrPauseRestTimer\(\)/);
  assert.match(logWarmUp, /renderCustomWorkoutGroupedRestControls\(\)/);
  assert.match(skipWarmUp, /Warm-up skipped\. Start the first round when you’re ready\./);
  assert.match(skipWarmUp, /data-custom-grouped-round="1"/);
  assert.doesNotMatch(skipWarmUp, /RestTimer|restTimer|startOrPause/);
  assert.match(interactions, /data-custom-grouped-skip-warmup/);
  assert.match(interactions, /skipCustomWorkoutGroupedWarmUp\(customGroupedSkipWarmUpButton\)/);
  assert.match(mobileStyles, /\.custom-workout-grouped-warmup-actions \{[\s\S]*?grid-template-columns:/);
});

test("routes grouped controls through explicit round, add, finish, and edit handlers", () => {
  const interactions = sourceForFunction("handleWorkoutInteractions");
  const addRound = sourceForFunction("addCustomWorkoutGroupedRound");
  const removeRound = sourceForFunction("removeCustomWorkoutGroupedRound");
  const adjustRest = sourceForFunction("adjustRestTimer");
  const finishPrompt = sourceForFunction("ensureCustomWorkoutGroupedFinishPanel");

  assert.match(interactions, /data-custom-grouped-log-round/);
  assert.match(interactions, /data-custom-grouped-add-round/);
  assert.match(interactions, /data-custom-grouped-remove-round/);
  assert.match(interactions, /data-custom-grouped-rest-adjust/);
  assert.match(interactions, /data-custom-grouped-rest-toggle/);
  assert.match(interactions, /data-custom-grouped-finish-workout/);
  assert.match(interactions, /data-custom-grouped-set-toggle/);
  assert.match(interactions, /data-custom-grouped-field/);
  assert.match(addRound, /addSetRow/);
  assert.match(addRound, /renderCustomWorkoutGroupedCard/);
  assert.match(removeRound, /roundCount <= 1/);
  assert.match(removeRound, /customWorkoutGroupedRoundIsLogged/);
  assert.match(removeRound, /window\.confirm/);
  assert.match(removeRound, /row\.remove\(\)/);
  assert.match(adjustRest, /restTimerRemainingSeconds \+ adjustment/);
  assert.match(adjustRest, /Date\.now\(\) \+ restTimerRemainingSeconds \* 1000/);
  assert.match(finishPrompt, /Start new workout/i);
  assert.match(finishPrompt, /Workout done/i);
});

test("saves only explicitly completed grouped rows without deleting future rounds", () => {
  const isLogged = sourceForFunction("isSetRowLogged");
  const logRound = sourceForFunction("logCustomWorkoutGroupedRound");
  const saveRows = sourceForFunction("saveTrainingLogRows");

  assert.match(isLogged, /closest\("\[data-custom-workout-grouped-source\]"\)/);
  assert.match(isLogged, /!setRow\.classList\.contains\("is-complete"\)/);
  assert.match(logRound, /skipRemovedSetDelete: true/);
  assert.match(logRound, /skipLogRefresh: true/);
  assert.match(saveRows, /options\.skipRemovedSetDelete/);
  assert.match(saveRows, /options\.skipLogRefresh/);
});

test("starts a fresh custom session with a unique storage title after completion", () => {
  const defaultCount = sourceForFunction("customWorkoutDefaultExerciseCount");
  const defaultGroup = sourceForFunction("customWorkoutDefaultExerciseGroup");
  const addConfig = sourceForFunction("customWorkoutExerciseAddConfig");
  const restartConfig = sourceForFunction("groupedCustomWorkoutRestartConfig");
  const freshTitle = sourceForFunction("freshCustomWorkoutStorageTitle");
  const restart = sourceForFunction("startFreshGroupedCustomWorkout");
  const finishSave = sourceForFunction("handleTrainingLogSave");
  const storedDrafts = [];
  const panel = {
    dataset: { customWorkoutFormat: "superset" },
    querySelector(selector) {
      return selector === "[data-workout-date]" ? { value: "2026-09-17" } : null;
    }
  };
  const restartApi = Function(
    "normalizeCustomWorkoutFormat",
    "activeCustomWorkoutFormat",
    "todayDate",
    "document",
    "customWorkoutDefaultWorkingSetCount",
    "warmUpSetType",
    "workingSetType",
    "storeCustomWorkoutFormat",
    "storeCustomWorkoutDraft",
    "freshCustomWorkoutStorageTitle",
    "customExerciseCode",
    "replaceCustomWorkoutPanelFromDraft",
    "activateClientWorkoutPanel",
    `${addConfig}; ${defaultCount}; ${defaultGroup}; ${restartConfig}; ${restart}; return { groupedCustomWorkoutRestartConfig, startFreshGroupedCustomWorkout };`
  )(
    (value) => ["superset", "circuit"].includes(value) ? value : "single",
    "single",
    () => "2026-09-17",
    { querySelectorAll: () => [panel] },
    2,
    "warm_up",
    "working",
    () => {},
    (draft) => storedDrafts.push(draft),
    () => `Custom workout · New · ${storedDrafts.length}`,
    (index) => `CW${String(index + 1).padStart(2, "0")}`,
    () => ({}),
    () => {}
  );

  assert.match(freshTitle, /Custom workout|customWorkoutTitle/);
  assert.match(freshTitle, /getMilliseconds/);
  assert.match(restart, /storeCustomWorkoutDraft/);
  assert.match(restart, /workoutTitle: freshCustomWorkoutStorageTitle\(\)/);
  assert.match(restart, /emptyExercises: true/);
  assert.match(finishSave, /startFreshGroupedCustomWorkout\(groupedRestart\)/);

  const supersetConfig = restartApi.groupedCustomWorkoutRestartConfig(panel);
  assert.equal(Object.hasOwn(supersetConfig, "exerciseCount"), false);
  restartApi.startFreshGroupedCustomWorkout({ ...supersetConfig, exerciseCount: 8 });
  assert.equal(storedDrafts[0].format, "superset");
  assert.equal(storedDrafts[0].date, "2026-09-17");
  assert.deepEqual(storedDrafts[0].exercises, []);
  assert.equal(storedDrafts[0].emptyExercises, true);

  panel.dataset.customWorkoutFormat = "circuit";
  const circuitConfig = restartApi.groupedCustomWorkoutRestartConfig(panel);
  restartApi.startFreshGroupedCustomWorkout({ ...circuitConfig, exerciseCount: 8 });
  assert.equal(storedDrafts[1].format, "circuit");
  assert.deepEqual(storedDrafts[1].exercises, []);
  assert.equal(storedDrafts[1].emptyExercises, true);

});

test("shares the grouped round renderer with assigned workouts", () => {
  const customGroup = sourceForFunction("customWorkoutCarouselGroupMarkup");
  const customRender = sourceForFunction("renderCustomWorkoutCarousel");
  const assignedGroup = sourceForFunction("assignedWorkoutCarouselMarkup");

  assert.match(customGroup, /customWorkoutGroupedRoundCardMarkup/);
  assert.match(customRender, /carousel\.dataset\.customWorkoutGrouped === "true"/);
  assert.match(customRender, /renderCustomWorkoutGroupedCard\(carousel\)/);
  assert.match(assignedGroup, /customWorkoutCarouselGroupMarkup/);
  assert.match(assignedGroup, /assigned: true/);
  assert.match(mobileStyles, /\[data-custom-workout-grouped="true"\]/);
});

test("trainer prescribed workouts use the same compact exercise-first cards", () => {
  const assignedMarkup = sourceForFunction("assignedWorkoutCarouselMarkup");
  const sharedMarkup = sourceForFunction("customWorkoutCarouselGroupMarkup");
  const groupedMarkup = sourceForFunction("customWorkoutGroupedRoundCardMarkup");
  const renderer = sourceForFunction("renderCustomWorkoutGroupedCard");
  const exerciseCards = sourceForFunction("customWorkoutGroupedSectionsMarkup");
  const compactStyles = fs.readFileSync(path.join(__dirname, "../css/client-workout-compact-log.css"), "utf8");
  assert.match(assignedMarkup, /customWorkoutCarouselGroupMarkup/);
  assert.match(assignedMarkup, /assigned: true/);
  assert.match(sharedMarkup, /customWorkoutGroupedRoundCardMarkup/);
  assert.match(groupedMarkup, /data-custom-workout-grouped="true"/);
  assert.match(renderer, /sections\.innerHTML = customWorkoutGroupedSectionsMarkup\(carousel\)/);
  assert.match(exerciseCards, /class="ios-log-exercise-card"/);
  assert.match(compactStyles, /#client-workout-panels \[data-custom-workout-grouped="true"\] \.ios-log-exercise-card/);
});

test("shows the grouped session timer and finish action on the last group only", () => {
  const groupedMarkup = sourceForFunction("customWorkoutGroupedRoundCardMarkup");
  const initialGroups = sourceForFunction("customWorkoutCarouselMarkup");
  const regroup = sourceForFunction("regroupCustomWorkoutCarousels");

  assert.doesNotMatch(groupedMarkup, /custom-workout-group-format-button|data-custom-grouped-gym/);
  assert.match(groupedMarkup, /const showSessionControls = format !== "single" && options\.isLastGroup !== false/);
  assert.match(groupedMarkup, /\$\{showSessionControls \? `[\s\S]*?data-custom-grouped-timer[\s\S]*?` : ""\}/);
  assert.match(
    groupedMarkup,
    /\$\{showSessionControls \? `<footer class="custom-workout-grouped-actions"\$\{options\.assigned \? "" : " hidden"\}>[\s\S]*?data-custom-grouped-finish-workout[\s\S]*?data-workout-finish-later[\s\S]*?<\/footer>` : ""\}/,
  );
  assert.match(initialGroups, /isLastGroup: index === groups\.length - 1/);
  assert.match(regroup, /isLastGroup: index === desiredGroups\.length - 1/);
  assert.match(
    regroup,
    /hasExpectedSessionControls[\s\S]*?data-custom-grouped-finish-workout[\s\S]*?index === desiredGroups\.length - 1/,
  );
});

test("moves current round focus across exercise cards in round order", () => {
  const focus = Function(`${sourceForFunction("refreshCustomWorkoutGroupedFocus")}; return refreshCustomWorkoutGroupedFocus;`)();
  const section = (logged, roundNumber, exerciseIndex) => {
    const classes = new Set();
    const attributes = {};
    return {
      dataset: { customGroupedRoundLogged: String(logged), customGroupedRound: String(roundNumber) },
      closest: () => ({ dataset: { iosLogExerciseIndex: String(exerciseIndex) } }),
      classList: { toggle: (name, enabled) => enabled ? classes.add(name) : classes.delete(name), contains: (name) => classes.has(name) },
      setAttribute: (name, value) => { attributes[name] = value; },
      removeAttribute: (name) => { delete attributes[name]; },
      getAttribute: (name) => attributes[name]
    };
  };
  const rounds = [section(false, 1, 0), section(false, 2, 0), section(false, 1, 1)];
  const carousels = [
    { querySelectorAll: () => rounds.slice(0, 2) },
    { querySelectorAll: () => rounds.slice(2) }
  ];
  const panel = { querySelectorAll: () => carousels };

  focus(panel);
  assert.equal(rounds[0].getAttribute("aria-current"), "step");
  rounds[0].dataset.customGroupedRoundLogged = "true";
  focus(panel);
  assert.equal(rounds[2].getAttribute("aria-current"), "step");
  rounds[2].dataset.customGroupedRoundLogged = "true";
  focus(panel);
  assert.equal(rounds[1].getAttribute("aria-current"), "step");
  assert.equal(rounds[2].classList.contains("is-current-step"), false);
  assert.match(mobileStyles, /\.custom-workout-grouped-section\.is-current-step\s*\{[\s\S]*?box-shadow:\s*inset 0 0 0 3px var\(--grouped-focus\)/);
});

test("pending working rows include entries and reopened sets while optional warm-ups never block finishing", () => {
  const pendingRows = sourceForFunction("customWorkoutGroupedPendingRows");
  const canonicalRows = [];
  const row = (type, values, { complete = false, reopened = false } = {}) => {
    const index = canonicalRows.length;
    canonicalRows.push({ classList: { contains: () => complete }, dataset: { customGroupedReopened: String(reopened) } });
    return {
      dataset: { customGroupedSetType: type, customGroupedExerciseIndex: String(index), customGroupedSetNumber: "1" },
      querySelectorAll: () => values.map((value) => ({ value })), closest: () => null
    };
  };
  const warmup = row("warm_up", ["0", "0", ""], { reopened: true });
  const partialWarmup = row("warm_up", ["20", "", ""]);
  const entered = row("working", ["0", "8", ""]);
  const reopened = row("working", ["", "", ""], { reopened: true });
  const untouched = row("working", ["", "", ""]);
  const complete = row("working", ["20", "8", ""], { complete: true });
  const pending = Function("warmUpSetType", "customWorkoutGroupedCanonicalRow", `${pendingRows}; return customWorkoutGroupedPendingRows;`)(
    "warm_up", (_carousel, index) => canonicalRows[Number(index)]
  );
  assert.deepEqual(pending({ querySelectorAll: () => [warmup, partialWarmup, entered, reopened, untouched, complete] }), [entered, reopened]);
});

test("validates before saving and protects the grouped final save from deleting or rerendering future rows", () => {
  const finishSave = sourceForFunction("handleTrainingLogSave");

  assert.match(finishSave, /const groupedCustomWorkout = Boolean\(section\?\.querySelector\("\[data-custom-workout-grouped='true'\]"\)\)/);
  assert.match(
    finishSave,
    /const groupedSaveOptions = groupedCustomWorkout[\s\S]*?skipRemovedSetDelete: true, skipLogRefresh: true/,
  );
  assert.match(
    finishSave,
    /saveTrainingLogRows\(workoutButton, logElements, status, \{[\s\S]*?workoutCompletion,[\s\S]*?\.\.\.groupedSaveOptions/,
  );
  assert.ok(finishSave.indexOf("showWorkoutFinishIssues(difficultyTrigger, issues)") < finishSave.indexOf("await saveTrainingLogRows"),
    "Invalid fields must be explained before a persistence attempt");
});

test("keeps the primary Start or Finish action visible after grouped exercise selection", () => {
  const panelMarkup = sourceForFunction("customWorkoutPanelMarkup");

  assert.match(
    panelMarkup,
    /<div data-custom-workout-start-control>/,
  );
  assert.match(panelMarkup, /\$\{workoutStartControlMarkup\(workoutStorageTitle\)\}/);
});

test("persists the grouped-round-required marker through draft save and restore", () => {
  const renderGrouped = sourceForFunction("renderCustomWorkoutGroupedCard");
  const serializeRow = sourceForFunction("serializeSetRowDraft");
  const applyRow = sourceForFunction("applyCustomSetDraft");
  const isLogged = sourceForFunction("isSetRowLogged");

  assert.match(renderGrouped, /row\.dataset\.groupedRoundRequired = "true"/);
  assert.match(serializeRow, /groupedRoundRequired: row\.dataset\.groupedRoundRequired === "true"/);
  assert.match(applyRow, /if \(draftSet\?\.groupedRoundRequired\)[\s\S]*?row\.dataset\.groupedRoundRequired = "true"/);
  assert.match(isLogged, /setRow\?\.dataset\.groupedRoundRequired === "true"/);
  assert.match(isLogged, /!setRow\.classList\.contains\("is-complete"\)[\s\S]*?return false/);
});

test("blocks round logging until every grouped exercise has a name", () => {
  const validateNames = sourceForFunction("validateCustomWorkoutGroupedExerciseNames");
  const logRound = sourceForFunction("logCustomWorkoutGroupedRound");

  assert.match(validateNames, /\[data-custom-workout-group-name-input\]/);
  assert.match(validateNames, /const firstBlank = inputs\.find/);
  assert.match(validateNames, /input\.setAttribute\("aria-invalid", "true"\)/);
  assert.match(validateNames, /carousel\.dataset\.groupNamesExpanded = "true"/);
  assert.match(validateNames, /toggle\?\.setAttribute\("aria-expanded", "true"\)/);
  assert.match(validateNames, /sectionLabel = "round"/);
  assert.match(validateNames, /Name every exercise before logging the \$\{sectionLabel\}/);
  assert.match(validateNames, /firstBlank\.focus\(\)/);
  assert.ok(
    logRound.indexOf("validateCustomWorkoutGroupedExerciseNames") <
      logRound.indexOf("validateCustomWorkoutGroupedSection"),
    "Exercise names should be validated before any round values are accepted",
  );
});

test("rolls warm-up completion back to its prior state when a grouped save fails", () => {
  const warmUps = sourceForFunction("completeEnteredCustomWorkoutWarmUps");
  const logRound = sourceForFunction("logCustomWorkoutGroupedRound");

  assert.match(warmUps, /const previousStates = canonicalRows\.map\(\(row\) => row\.classList\.contains\("is-complete"\)\)/);
  assert.match(warmUps, /return \{ valid: true, rows: canonicalRows, previousStates \}/);
  assert.match(logRound, /\.\.\.warmUps\.previousStates/);
  assert.match(logRound, /const changedRows = \[\.\.\.warmUps\.rows, \.\.\.roundRows\]/);
  assert.match(
    logRound,
    /if \(!result\.saved\) \{[\s\S]*?changedRows\.forEach\(\(row, index\) => setCustomWorkoutGroupedRowComplete\(row, previousStates\[index\]\)\)/,
  );
});

test("keeps other grouped Log boxes available during a save and marks queued taps", () => {
  const rowMarkup = sourceForFunction("customWorkoutGroupedSetRowMarkup");
  const refresh = sourceForFunction("refreshCustomWorkoutGroupedCompletion");

  assert.match(rowMarkup, /aria-label="\$\{escapeHtml\(complete \? `Edit \$\{context\}` : `Log \$\{context\}`\)\}"/);
  assert.match(rowMarkup, /data-custom-grouped-set-toggle/);
  assert.match(refresh, /code\.disabled = queued \|\| \(carousel\.dataset\.customGroupedRowSaving === "true" && complete\)/);
  assert.match(refresh, /code\.setAttribute\("aria-busy", String\(queued\)\)/);
  assert.match(refresh, /`Log \$\{context\}`/);
});

test("switching back to Straight keeps the current custom panel and exercise cards", () => {
  const updateFormat = sourceForFunction("updateCustomWorkoutFormat");
  const panelMarkup = sourceForFunction("customWorkoutPanelMarkup");

  assert.doesNotMatch(updateFormat, /replaceCustomWorkoutPanelFromDraft|\.replaceWith\(/);
  assert.match(updateFormat, /currentCards\.forEach\(\(card, index\) => \{/);
  assert.match(updateFormat, /syncCustomWorkoutCarousel\(panel,/);
  assert.match(
    panelMarkup,
    /<div data-custom-workout-default-finish hidden>/,
  );
});

test("validates the entire assigned or custom panel and stops before opening Finish when another card has an issue", () => {
  const finishPrompt = sourceForFunction("openCustomWorkoutGroupedFinishPanel");
  for (const assigned of [false, true]) {
    const panel = {
      querySelectorAll: () => [{}],
      classList: { contains: (name) => name === (assigned ? "client-workout-panel-assigned" : "client-workout-panel-custom") },
      querySelector: () => { throw new Error("Invalid assigned workout must not invoke the final save"); }
    };
    const carousel = { closest: () => panel };
    const button = { closest: () => carousel };
    const issues = [{ message: "Exercise 3 · Set 1: enter the exercise name.", target: {} }];
    let validated = 0, shown = 0;
    const open = Function("customWorkoutGroupedStatus", "customWorkoutGroupedTimerConflict", "workoutFinishIssues", "showWorkoutFinishIssues", "ensureCustomWorkoutGroupedFinishPanel",
      `${finishPrompt}; return openCustomWorkoutGroupedFinishPanel;`)(
      () => ({}), () => false,
      (actualPanel, options) => { assert.equal(actualPanel, panel); assert.equal(options.allowUnstarted, !assigned); validated += 1; return issues; },
      (actualButton, actualIssues) => { assert.equal(actualButton, button); assert.equal(actualIssues, issues); shown += 1; return false; },
      () => { throw new Error("The completion dialog must stay closed while fields are invalid"); }
    );
    open(button);
    assert.equal(validated, 1); assert.equal(shown, 1);
  }
});

test("keys grouped timer rendering, conflicts, and start-resume behavior by title and date", () => {
  const renderTimer = sourceForFunction("renderCustomWorkoutGroupedTimerPanels");
  const timerConflict = sourceForFunction("customWorkoutGroupedTimerConflict");
  const interactions = sourceForFunction("handleWorkoutInteractions");

  assert.match(renderTimer, /const workoutTitle = String\(panel\?\.dataset\.customWorkoutTitle/);
  assert.match(renderTimer, /const workoutDate = panel\?\.querySelector\("\[data-workout-date\]"\)\?\.value \|\| todayDate\(\)/);
  assert.match(
    renderTimer,
    /workoutTitle === String\(workoutElapsedTimerState\.workoutTitle \|\| ""\)\.trim\(\) &&[\s\S]*?workoutDate === String\(workoutElapsedTimerState\.workoutDate \|\| ""\)/,
  );
  assert.match(
    timerConflict,
    /String\(workoutElapsedTimerState\.workoutTitle \|\| ""\)\.trim\(\) !== workoutTitle \|\|[\s\S]*?String\(workoutElapsedTimerState\.workoutDate \|\| ""\) !== workoutDate/,
  );
  assert.match(
    interactions,
    /const isActiveWorkout = Boolean\([\s\S]*?workoutTitle === String\(workoutElapsedTimerState\.workoutTitle \|\| ""\)\.trim\(\) &&[\s\S]*?workoutDate === String\(workoutElapsedTimerState\.workoutDate \|\| ""\)[\s\S]*?\)/,
  );
  assert.match(interactions, /startWorkoutElapsedTimer\(workoutTitle, \{ workoutDate, panelIndex \}\)/);
});

test("grouped Log advances through unfinished exercises and wraps to the next round", () => {
  const source = sourceForFunction("nextCustomWorkoutGroupedExerciseIndex");
  const logs = [
    { rows: [true, false] },
    { rows: [false] },
    { rows: [false, false] },
  ];
  const next = Function("logs", "workingSetType", `
    const customWorkoutGroupedLogElements = () => logs;
    const customWorkoutGroupedRows = (log) => log.rows.map((complete) => ({
      classList: { contains: () => complete }
    }));
    ${source}
    return nextCustomWorkoutGroupedExerciseIndex;
  `)(logs, "working");
  const carousel = { dataset: { customWorkoutFormat: "circuit" } };

  assert.equal(next(carousel, 0), 1);
  logs[1].rows[0] = true;
  assert.equal(next(carousel, 1), 2);
  logs[2].rows = [true, true];
  assert.equal(next(carousel, 2), 0);
  logs[0].rows[1] = true;
  assert.equal(next(carousel, 0), -1);
  carousel.dataset.customWorkoutFormat = "single";
  logs[1].rows[0] = false;
  assert.equal(next(carousel, 0), -1);
});

test("set options expose every supported set type and persist drop or failure", () => {
  const menu = sourceForFunction("openCustomWorkoutGroupedSetOptions");
  const serialize = sourceForFunction("serializeSetRowDraft");
  const save = sourceForFunction("rowsForTrainingLog");
  assert.match(menu, /\[workingSetType, "Working"\]/);
  assert.match(menu, /\[warmUpSetType, "Warm-up"\]/);
  assert.match(menu, /\["drop", "Drop"\]/);
  assert.match(menu, /\["failure", "Failure"\]/);
  assert.match(menu, /\["timed", "Timed"\]/);
  assert.match(menu, /data-set-option="delete"/);
  assert.match(serialize, /specialSetType: row\.dataset\.specialSetType/);
  assert.match(save, /\["drop", "failure"\]\.includes\(setRow\.dataset\.specialSetType\)/);
});

test("queued grouped Log taps run in order after a save", async () => {
  const source = sourceForFunction("drainCustomWorkoutGroupedLogQueue").replace(/^function /, "async function ");
  const queue = new WeakMap();
  const logged = [];
  const rows = ["0|working|1", "1|working|1"].map((identity) => ({
    identity,
    querySelector: () => ({ identity, disabled: false })
  }));
  const carousel = {
    dataset: {},
    isConnected: true,
    querySelector: () => carousel.promptOpen ? {} : null,
    querySelectorAll: () => rows
  };
  queue.set(carousel, rows.map((row) => row.identity));
  const drain = Function("queue", "logged", `
    const customWorkoutGroupedLogQueues = queue;
    const customWorkoutGroupedRowIdentity = (row) => row.identity;
    const refreshCustomWorkoutGroupedCompletion = () => {};
    const toggleCustomWorkoutGroupedSet = async (button) => { logged.push(button.identity); };
    ${source}
    return drainCustomWorkoutGroupedLogQueue;
  `)(queue, logged);

  carousel.promptOpen = true;
  await drain(carousel);
  assert.deepEqual(logged, []);
  carousel.promptOpen = false;
  await drain(carousel);
  assert.deepEqual(logged, ["0|working|1", "1|working|1"]);
  assert.deepEqual(queue.get(carousel), []);
  assert.equal(carousel.dataset.customGroupedQueueDraining, undefined);
});
