const test = require("node:test");
const assert = require("node:assert/strict");
const goals = require("../js/client-fitness-goals.js");
const progression = require("../js/workout-progression.js");

test("fitness goals use an experience-aware rep range for supported lifts", () => {
  const config = (goal, experience, name = "Dumbbell Bench Press") =>
    goals.config({ goal, experience }, name, 1, progression);
  assert.deepEqual([config("strength", "regular").rep_min, config("strength", "regular").rep_max], [5, 8]);
  assert.deepEqual([config("strength", "new").rep_min, config("strength", "new").rep_max], [8, 12]);
  assert.equal(config("strength", "new").target_rir, 3);
  assert.deepEqual([config("endurance", "regular").rep_min, config("endurance", "regular").rep_max], [12, 18]);
  assert.equal(config("strength", "regular", "Foam Roll Latissimus Dorsi"), null);
  assert.equal(config("invalid", "regular"), null);
});

test("a higher goal rep range does not suggest weights from recent low-rep sets", () => {
  const name = "Dumbbell Bench Press";
  const config = goals.config({ goal: "endurance", experience: "regular" }, name, 1, progression);
  const history = [{
    exercise_name: name, set_number: 1, set_type: "working",
    entry_date: "2026-12-01", completed_at: "2026-12-01T12:00:00Z", session_id: "legacy-set",
    weight_used: 60, reps: 5
  }];
  const now = new Date("2026-12-02T12:00:00Z");
  assert.deepEqual(progression.recommend({ config, history, now, goalBased: true }).targets, []);
  history[0].reps = 14;
  assert.equal(progression.recommend({ config, history, now, goalBased: true }).targets[0].weight, 60);
});
