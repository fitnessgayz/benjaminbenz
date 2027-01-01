import "./workout-progression.js";

const progression = globalThis.FWB_WORKOUT_PROGRESSION;
const normal = value => typeof value === "string" ? value.trim().toLowerCase().replace(/\s+/g, " ") : "";
const positive = value => typeof value === "number" && Number.isFinite(value) && value > 0;
const fmt = value => new Intl.NumberFormat("en-US", { maximumFractionDigits: 4 }).format(value);
const groupKey = row => `${normal(row.exercise_code)}|${normal(row.exercise_name)}`;

const dayMs = 86_400_000;
const timestamp = row => Date.parse(row.completed_at);
const utcDay = time => new Date(time).toISOString().slice(0, 10);
const configFor = row => progression.normalizeConfig(row.progression_target);
const warmup = row => row.set_type === "warm_up" || row.set_number >= 1000;

function loadUnit(row) {
  const storedUnit = normal(row.gruntr_load_unit);
  const explicit = storedUnit === "lbs" ? "lb" : storedUnit;
  const configured = configFor(row)?.unit;
  const unit = explicit || configured;
  return ["lb", "kg"].includes(unit) && (!explicit || !configured || explicit === configured) ? unit : null;
}

function supported(row) {
  return normal(row.exercise_name) && normal(row.exercise_code) !== "cardio" &&
    row.gruntr_bodyweight !== true && !positive(row.duration_seconds) &&
    !/\b(assisted|assistance|body[ -]?weight|warm[ -]?up|mobility|stretch|cardio|foam roll|treadmill|elliptical|cycling|running|rowing machine|sprint|plank|hang|carry|sled|isometric|jump|throw|swing|clean|snatch|jerk|push press)\b/i.test(row.exercise_name) &&
    !(/\b(push[ -]?ups?|pull[ -]?ups?|chin[ -]?ups?|dips?|dead bug|bird dog|burpee|inverted row|glute bridge|leg raise|knee raise|ab wheel|bear crawl)\b/i.test(row.exercise_name) &&
      !/\b(weighted|dumbbell|barbell|cable|machine)\b/i.test(row.exercise_name));
}

function working(row) {
  return supported(row) && row.set_type === "working" && Number.isInteger(row.set_number) &&
    row.set_number > 0 && !warmup(row) && positive(row.weight_used) &&
    Number.isInteger(row.reps) && row.reps > 0 && row.reps <= 1000;
}

function controlledMovement(name) {
  return /\b(machine|cable|dumbbell)\b/i.test(name) &&
    /\b(press|curl|row|raise|extension|fly|flye|pulldown)\b/i.test(name);
}

function strongest(rows) {
  return rows.reduce((best, row) => !best || row.weight_used > best.weight_used ||
    (row.weight_used === best.weight_used && row.reps > best.reps) ? row : best, null);
}

function priorSessions(rows, current) {
  const start = Math.min(...current.map(timestamp));
  const finish = Math.max(...current.map(timestamp));
  const groups = new Map();
  for (const row of rows) {
    const key = row.session_id || row.id;
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(row);
  }
  return [...groups.values()].flatMap(sets => {
    const times = sets.map(timestamp).filter(Number.isFinite);
    const end = times.length ? Math.max(...times) : null;
    if (end !== null && end < finish - 42 * dayMs) return [];
    if (end === null && sets.every(row => row.entry_date > current[0].entry_date)) return [];
    const ambiguous = end === null || times.length !== sets.length || end >= start;
    if (end >= start && times.every(time => time > finish) &&
        sets.every(row => row.entry_date >= current[0].entry_date)) return [];
    return [{ sets, end, ambiguous }];
  }).sort((a, b) => Number(b.ambiguous) - Number(a.ambiguous) ||
    (b.end ?? 0) - (a.end ?? 0));
}

export function buildRecapEvidence(current, recent, historyComplete) {
  const currentAt = Math.max(...current.map(timestamp));
  const older = historyComplete ? priorSessions(recent, current) : [];
  const facts = [];
  const options = [];
  const groups = new Map();
  for (const row of current) {
    const key = groupKey(row);
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(row);
  }
  const weighted = [...groups.values()].map(rows => rows.filter(working)).filter(rows => rows.length);
  const setCount = weighted.reduce((sum, rows) => sum + rows.length, 0);
  facts.push(setCount ? { type: "working_sets", sets: setCount, exercises: weighted.length,
    text: `You logged ${fmt(setCount)} working ${setCount === 1 ? "set" : "sets"} across ${fmt(weighted.length)} weighted ${weighted.length === 1 ? "exercise" : "exercises"}.` }
    : { type: "baseline", text: "Your workout is saved. There aren’t comparable weighted working sets here for a load recommendation." });

  let exerciseIndex = 0;
  for (const [key, rows] of groups) {
    if (exerciseIndex >= 12) break;
    const local = rows.filter(row => !warmup(row));
    if (!local.length || !local.every(working)) continue;
    const top = strongest(local);
    const name = top.exercise_name.trim().slice(0, 100);
    const gym = normal(top.gym_name);
    const unit = loadUnit(top);
    if (!unit || !local.every(row => loadUnit(row) === unit && normal(row.gym_name) === gym)) continue;

    const index = exerciseIndex++;
    const config = configFor(top);
    const matching = older.map(({ sets, ambiguous }) => ({ ambiguous, sets: sets.filter(row => groupKey(row) === key && !warmup(row)) }))
      .filter(({ sets }) => sets.some(row => normal(row.gym_name) === gym));
    const verified = row => working(row) && loadUnit(row) === unit && normal(row.gym_name) === gym &&
      row.session_id && Number.isFinite(timestamp(row));
    const latest = matching[0];
    const previous = gym && latest && !latest.ambiguous && latest.sets.every(verified) ? strongest(latest.sets) : null;
    if (previous && top.weight_used === previous.weight_used && top.reps !== previous.reps) {
      facts.push({ type: "same_load_reps", exercise_index: index, current_reps: top.reps, previous_reps: previous.reps,
        text: `${name}: your best set at ${fmt(top.weight_used)} ${unit} went from ${previous.reps} to ${top.reps} reps.` });
    } else {
      facts.push({ type: "top_set", exercise_index: index, weight: top.weight_used, reps: top.reps, unit,
        text: `Your top ${name} set was ${fmt(top.weight_used)} ${unit} × ${top.reps}.` });
    }

    if (config?.enabled === false) continue;
    // Preserve uncertain sets as chronology barriers for the existing progression engine.
    const history = [...local, ...matching.flatMap(({ sets, ambiguous }) => ambiguous
      ? sets.map(row => ({ ...row, session_id: null, completed_at: new Date(currentAt).toISOString() }))
      : sets)].map(row => ({
      ...row,
      entry_date: Number.isFinite(timestamp(row)) ? utcDay(timestamp(row))
        : (row.entry_date > utcDay(currentAt) ? utcDay(currentAt) : row.entry_date),
      fwb_set_type_known: Boolean(verified(row)),
    }));
    const advice = previous && config?.unit === unit && config.exercise_key === progression.exerciseKey(name)
      ? progression.recommend({ config, history, now: new Date(currentAt), historyComplete }) : null;
    const option = { exercise_index: index, exercise_name: name, comparable_previous: Boolean(previous),
      last_reps: previous?.reps ?? null, logged_reps: top.reps,
      rep_range: config?.enabled && config.exercise_key === progression.exerciseKey(name) ? [config.rep_min, config.rep_max] : null };
    const recorded = [...local].sort((a, b) => a.set_number - b.set_number);
    const canApply = gym && current.every(row => normal(row.gym_name) === gym) &&
      recorded.every((row, index) => row.set_number === index + 1);
    const application = (targets, cue) => canApply ? { application: {
      exercise_code: top.exercise_code, exercise_key: normal(top.exercise_name), gym_name: top.gym_name.trim(), unit,
      sets: recorded.map((row, index) => ({
        set_number: row.set_number, source_weight: row.weight_used, source_reps: row.reps,
        weight: targets?.[index]?.weight ?? row.weight_used, reps: targets?.[index]?.reps ?? row.reps,
      })),
      ...(cue ? { cue } : {}),
    } } : {};
    if (advice?.kind === "increase" && advice.targets.length) {
      options.push({ ...option, ...application(advice.targets), kind: "increase",
        detail: `You met your rep and effort targets in ${config.required_sessions} comparable sessions. If the same setup feels controlled, try ${fmt(advice.targets[0].weight)} ${unit} for ${config.rep_min} reps per working set.` });
    } else if (advice?.kind === "reps" && advice.targets.length) {
      options.push({ ...option, ...application(advice.targets), kind: "reps",
        detail: `Keep the same weights. Aim for one extra rep across your working sets for this exercise, within your ${config.rep_min}–${config.rep_max} rep range and the same effort target.` });
    } else {
      const range = option.rep_range && advice?.kind === "hold"
        ? ` Stay within your ${config.rep_min}–${config.rep_max} rep range when it feels controlled.` : "";
      options.push({ ...option, ...application(), kind: "hold",
        detail: `If you repeat the same setup and it feels controlled, keep the working weights steady next time.${range}` });
      const usedLightWarmup = rows.some(row => row.set_type === "warm_up" && supported(row) &&
        loadUnit(row) === unit && normal(row.gym_name) === gym && positive(row.weight_used) &&
        row.weight_used < Math.min(...local.map(set => set.weight_used)));
      if (advice?.kind === "hold" && previous && usedLightWarmup && controlledMovement(name) &&
          local.every(row => row.reps >= config.rep_min && (
            row.effort_scale === "rir" && row.effort_value >= Math.max(2, config.target_rir) && row.effort_value <= 10 ||
            row.effort_scale === "rpe" && row.effort_value >= 1 && row.effort_value <= 10 - Math.max(2, config.target_rir)
          ))) {
        options.push({ ...option, ...application(null, "Light warm-up: lower a little more slowly if it feels comfortable."), kind: "tempo",
          detail: "If it feels comfortable, try a slightly slower, controlled lowering phase on a light warm-up set. Keep your working weights and rep targets steady." });
      }
    }
  }
  return { facts, options };
}

export function modelInput({ facts, options }) {
  const roundReps = value => Number.isFinite(value) ? Math.round(value) : null;
  return {
    facts: facts.map((fact, id) => {
      const { type, sets, exercises, exercise_index, current_reps, previous_reps, weight, reps, unit } = fact;
      switch (type) {
        case "working_sets": return { id, type, sets, exercises };
        case "same_load_reps": return { id, type, exercise_index, current_reps, previous_reps };
        case "top_set": return { id, type, exercise_index, weight, reps, unit };
        default: return { id, type: "baseline" };
      }
    }),
    options: options.map(({ exercise_index, comparable_previous, last_reps, logged_reps, rep_range, kind }, id) => ({
      id, exercise_index, comparable_previous, kind,
      last_reps: roundReps(last_reps), logged_reps: roundReps(logged_reps), rep_range: rep_range?.map(roundReps) ?? null,
    })),
  };
}

export function renderRecap(evidence, answer) {
  const uniqueIndexes = (values, max) => Array.isArray(values)
    ? [...new Set(values.filter(value => Number.isInteger(value) && value >= 0 && value < max))] : [];
  const chosenFacts = uniqueIndexes(answer?.fact_ids, evidence.facts.length).slice(0, 2);
  const chosenOptions = uniqueIndexes(answer?.option_ids, evidence.options.length);
  const exerciseIndexes = new Set();
  const recommendations = [];
  for (const id of chosenOptions) {
    const { exercise_index, exercise_name, kind, detail, application } = evidence.options[id];
    if (exerciseIndexes.has(exercise_index)) continue;
    exerciseIndexes.add(exercise_index);
    recommendations.push({ exercise_name, kind, detail, ...(application ? { application } : {}) });
    if (recommendations.length === 3) break;
  }
  const facts = chosenFacts.length ? chosenFacts.map(index => evidence.facts[index]) : evidence.facts.slice(0, 1);
  return { summary: facts.map(fact => fact.text).join(" "), recommendations };
}
