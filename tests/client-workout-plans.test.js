const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const generator = require('../js/workout-generator.js');
const plans = require('../js/client-workout-plans.js');

function seededLibrary() {
  const files = ['20260822053131_create_shared_exercise_library.sql', '20260904042044_refine_ambiguous_exercise_names.sql', '20260926050807_add_recovery_exercise_library.sql'];
  return files.flatMap((file) => {
    const source = fs.readFileSync(path.join(__dirname, '../supabase/migrations', file), 'utf8');
    const insert = source.match(/insert into public\.exercise_library\s*\(([^)]+)\)\s*values\s*([\s\S]*?)(?:;|on conflict)/i);
    const columns = insert[1].split(',').map((value) => value.trim());
    return [...insert[2].matchAll(/\(([^()]+)\)/g)].map((match) => {
      const tokens = match[1].match(/array\[[^\]]*\]|'(?:[^']|'')*'|\b(?:true|false)\b|\d+/g);
      const values = tokens.map((token) => token.startsWith('array') ? [...token.matchAll(/'([^']+)'/g)].map((item) => item[1])
        : token.startsWith("'") ? token.slice(1, -1).replace(/''/g, "'") : token === 'true' ? true : token === 'false' ? false : Number(token));
      return { default_sets: 3, aliases: [], is_active: true, is_approved: true, instructions: '', demo_url: null,
        ...Object.fromEntries(columns.map((column, index) => [column, values[index]])),
        id: `${file}-${match.index}` };
    });
  });
}

const library = seededLibrary();

test('generates a reusable weekly plan with individual workouts that can be started later', () => {
  const plan = plans.build({ days: 3, split: 'balanced', minutes: 30, intensity: 'moderate',
    equipment: ['full_gym'], library, history: [], seed: 'weekly-plan-test' }, generator);
  assert.equal(plan.days, 3);
  assert.deepEqual(plan.workouts.map((workout) => workout.focus), ['full_body', 'upper_body', 'lower_body']);
  assert.ok(plan.workouts.every((workout) => workout.exercises.length > 0 && workout.estimatedMinutes <= 30));
  assert.ok(plans.validPlan(JSON.parse(JSON.stringify(plan))));
  assert.equal(plans.validPlan({ ...plan, workouts: [] }), false);
  assert.equal(plans.validPlan({ ...plan, workouts: [{ exercises: [{ name: '' }] }] }), false);
});

test('rejects unsupported schedules and reports which day cannot be generated', () => {
  const base = { days: 3, split: 'balanced', minutes: 30, intensity: 'moderate', equipment: [], library, history: [] };
  assert.throws(() => plans.build({ ...base, days: 7 }, generator), /Choose your schedule/);
  assert.throws(() => plans.build(base, { generate(input) {
    if (input.focus === 'upper_body') throw new Error('No exercises available');
    return { title: 'Workout', estimatedMinutes: 20, exercises: [{ name: 'Squat' }] };
  } }), /Day 2: No exercises available/);
});

test('opens programs synced by native clients and preserves their prescriptions and grouping', () => {
  const id = '6f6adc4d-bcea-4afb-b0f2-a50d78d8786a';
  const launch = { title: 'From iPhone', formatRaw: 'superset', workingSetCount: 2, exercises: [
    { code: 'CARDIO', name: 'Cardio' },
    { name: 'Squat', prescription: '2 × 8–12', groupID: 'A', groupKind: 'superset', instructions: ['Stand tall.', 'Bend at the knees.'] },
    { name: 'Press', prescription: '2 × 8–12', groupID: 'A', groupKind: 'superset' }
  ] };
  const snapshot = { id: id.toUpperCase(), sessions: [{ launch }, { launch }], answers: { minutes: 30, formatRaw: 'superset' } };
  const row = { id, title: 'Weekly plan', plan_kind: 'program', plan: {}, snapshot_json: JSON.stringify(snapshot) };
  const saved = plans.readSavedPlan(row);
  assert.equal(saved.plan.title, 'Weekly plan');
  assert.equal(saved.canSoftDelete, true);
  assert.equal(saved.plan.workouts[0].cardioPlacement, 'before');
  assert.deepEqual(saved.plan.workouts[0].exercises[0], { ...launch.exercises[1], instructions: 'Stand tall. Bend at the knees.' });
  assert.equal(plans.readSavedPlan({ ...row, plan_kind: 'session' }), null);
  assert.equal(plans.readSavedPlan({ ...row, plan: { ...snapshot, sessions: [null] } }), null);
});

test('weekly formats and selected set counts reach every generated day', () => {
  const calls = [];
  const engine = { generate(input) {
    calls.push(input);
    return { title: 'Workout', format: input.format, warmUpCount: input.warmUpCount,
      workingSetCount: input.workingSetCount, exercises: [{ name: 'Squat', sets: 3 }] };
  } };
  for (const format of ['superset', 'circuit']) {
    const plan = plans.build({ days: 2, split: 'balanced', minutes: 30, intensity: 'moderate',
      equipment: ['full_gym'], format, warmUpCount: 3, workingSetCount: 10 }, engine);
    assert.equal(plan.format, format);
    assert.equal(plan.warmUpCount, 3);
    assert.equal(plan.workingSetCount, 10);
    assert.ok(plan.workouts.every((day) => day.format === format && day.warmUpCount === 3 && day.workingSetCount === 10));
  }
  assert.equal(calls.length, 4);
  assert.ok(calls.every((input) => input.warmUpCount === 3 && input.workingSetCount === 10));
  assert.deepEqual(calls.map((input) => input.format), ['superset', 'superset', 'circuit', 'circuit']);
});

test('a weekly plan keeps the chosen fitness goal and uses it for each day', () => {
  const plan = plans.build({ days: 3, split: 'balanced', minutes: 45, experience: 'intermediate',
    trainingGoal: 'endurance', equipment: ['full_gym'], library, history: [], seed: 'weekly-goal-test' }, generator);
  assert.equal(plan.trainingGoal, 'endurance');
  assert.equal(plan.experience, 'intermediate');
  assert.ok(plan.workouts.every((workout) => workout.trainingGoal === 'endurance'));
  assert.ok(plan.workouts.every((workout) => workout.exercises.some((exercise) => /^12–18/.test(exercise.reps))));
  assert.equal(JSON.parse(JSON.stringify(plan)).trainingGoal, 'endurance');
});
