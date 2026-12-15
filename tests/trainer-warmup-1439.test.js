// iOS 1439 parity: trainer workouts warm up the first exercise for each muscle.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const source = fs.readFileSync(path.join(__dirname, "../js/client-portal.js"), "utf8");
function block(startText, endText) {
  const start = source.indexOf(startText);
  assert.ok(start >= 0, `${startText} must exist`);
  const end = source.indexOf(endText, start);
  return source.slice(start, end);
}

function context(library = {}) {
  const sandbox = {
    cardioExerciseCode: "CARDIO", warmupExerciseCode: "WARMUP",
    approvedExerciseForName: (name) => library[name] || null,
    normalizeMuscle: (value) => String(value || "").toLowerCase().trim() || "",
    inferExerciseMuscles: ({ name }) => /curl/i.test(name) ? ["biceps"] : /press|push/i.test(name) ? ["chest"] : []
  };
  vm.createContext(sandbox);
  vm.runInContext(block("const trainerWarmUpMajorPatterns", "function exerciseLogFields("), sandbox);
  return sandbox;
}

test("first exercise per muscle gets 3 warm-ups for major lifts and 2 otherwise", () => {
  const { trainerWarmUpCounts } = context({
    "Barbell Back Squat": { primary_muscle: "quads", movement_pattern: "squat" },
    "Leg Extension": { primary_muscle: "quads", movement_pattern: "" },
    "Cable Fly": { primary_muscle: "chest", movement_pattern: "" },
    "Bench Press": { primary_muscle: "chest", movement_pattern: "horizontal_push" },
    "Bicep Curl": { primary_muscle: "biceps", movement_pattern: "" },
    "Treadmill Run": { primary_muscle: "quads", movement_pattern: "cardio" }
  });
  const counts = trainerWarmUpCounts([
    { code: "A1", name: "Barbell Back Squat" }, { code: "B1", name: "Leg Extension" },
    { code: "C1", name: "Cable Fly" }, { code: "D1", name: "Bench Press" },
    { code: "E1", name: "Bicep Curl" }, { code: "F1", name: "Treadmill Run" }, { code: "CARDIO", name: "Bike" }
  ]);
  assert.deepEqual(Object.fromEntries(counts), { A1: 3, B1: 0, C1: 2, D1: 0, E1: 2, F1: 0, CARDIO: 0 });
});

test("lats and back share one warm-up and deadlifts count as hamstrings", () => {
  const { trainerWarmUpCounts } = context({
    "Lat Pulldown": { primary_muscle: "lats", movement_pattern: "vertical_pull" },
    "Seated Row": { primary_muscle: "back", movement_pattern: "horizontal_pull" },
    "Romanian Deadlift": { primary_muscle: "glutes", movement_pattern: "hinge" },
    "Leg Curl": { primary_muscle: "hamstrings", movement_pattern: "" }
  });
  const counts = trainerWarmUpCounts([
    { code: "A1", name: "Lat Pulldown" }, { code: "A2", name: "Seated Row" },
    { code: "B1", name: "Romanian Deadlift" }, { code: "B2", name: "Leg Curl" }
  ]);
  assert.deepEqual(Object.fromEntries(counts), { A1: 3, A2: 0, B1: 3, B2: 0 });
});
