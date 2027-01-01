const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const validEquipment = new Set([
  "full_gym", "bodyweight", "dumbbell", "barbell", "bench", "cable", "machine", "smith_machine",
  "band", "kettlebell", "pull_up_bar", "suspension_straps", "box", "chair", "wall", "dip_bars",
  "landmine", "squat_rack", "weight_plate", "battle_ropes", "bicycle", "backpack", "dowel",
  "foam_roller", "medicine_ball", "pole", "sled", "slider", "stability_ball", "towel", "wrist_roller",
]);
const reasons = new Set(["taken", "no_barbell", "no_machine", "crowded", "variation"]);
const goals = new Set(["muscle", "strength", "fitness", "conditioning"]);
const experience = new Set(["new", "some", "experienced"]);
const integer = (value, min, max) => Number.isInteger(value) && value >= min && value <= max;

export function exactKeys(input, keys) {
  return input !== null && typeof input === "object" && !Array.isArray(input)
    && Object.keys(input).length === keys.length
    && keys.every((key) => Object.hasOwn(input, key));
}

function equipmentList(value) {
  if (!Array.isArray(value) || value.length === 0 || value.length > validEquipment.size
      || !value.every((item) => validEquipment.has(item)) || new Set(value).size !== value.length
      || (value.includes("full_gym") && value.length > 1)) return null;
  return [...value].sort();
}

export function programRequest(input) {
  if (!exactKeys(input, ["goal", "days", "session_minutes", "equipment", "experience"])
      || !goals.has(input.goal) || !integer(input.days, 2, 6)
      || ![30, 45, 60, 75].includes(input.session_minutes) || !experience.has(input.experience)) return null;
  const equipment = equipmentList(input.equipment);
  if (!equipment) return null;
  return { goal: input.goal, days: input.days, session_minutes: input.session_minutes,
    equipment, experience: input.experience };
}

export function swapRequest(input) {
  if (!exactKeys(input, ["reason", "exercise_id", "equipment", "candidate_ids"])
      || !reasons.has(input.reason) || typeof input.exercise_id !== "string" || !uuid.test(input.exercise_id)
      || !Array.isArray(input.candidate_ids) || !integer(input.candidate_ids.length, 1, 12)
      || !input.candidate_ids.every((id) => typeof id === "string" && uuid.test(id))) return null;
  const equipment = equipmentList(input.equipment);
  const exercise_id = input.exercise_id.toLowerCase();
  const candidate_ids = input.candidate_ids.map((id) => id.toLowerCase());
  if (!equipment || new Set(candidate_ids).size !== candidate_ids.length || candidate_ids.includes(exercise_id)) return null;
  return { reason: input.reason, exercise_id, equipment, candidate_ids };
}

export function routineImportRequest(input) {
  if (!exactKeys(input, ["mode", "text"]) || !["workout", "program"].includes(input.mode)
      || typeof input.text !== "string" || input.text.length < 10 || input.text.length > 2800
      || !/[a-z]{3}/i.test(input.text)) return null;
  return { mode: input.mode, text: input.text };
}

export function validateRoutineImport(value, input) {
  if (!exactKeys(value, ["days"]) || !Array.isArray(value.days)
      || !integer(value.days.length, 1, input.mode === "workout" ? 1 : 10)) return null;
  const days = [];
  for (const day of value.days) {
    if (!exactKeys(day, ["title", "exercises"]) || typeof day.title !== "string"
        || day.title.length < 2 || day.title.length > 60 || !Array.isArray(day.exercises)
        || !integer(day.exercises.length, 1, 30)) return null;
    const exercises = [];
    for (const move of day.exercises) {
      if (!exactKeys(move, ["name", "prescription", "rest"])
          || typeof move.name !== "string" || move.name.length < 3 || move.name.length > 70
          || typeof move.prescription !== "string" || move.prescription.length > 40
          || typeof move.rest !== "string" || move.rest.length > 30
          || /[<>\r\n]/.test(move.name + move.prescription + move.rest)
          || /(?:https?:\/\/|@)/i.test(move.name + move.prescription + move.rest)) return null;
      exercises.push(move);
    }
    days.push({ title: day.title, exercises });
  }
  return { days };
}

function tags(exercise) {
  const tags = new Set(String(exercise.equipment ?? "").toLowerCase().split(",").map((entry) => {
    const key = entry.trim().replaceAll("-", "_").replaceAll(" ", "_");
    switch (key) {
      case "cable_machine": return "cable";
      case "ez_bar": return "barbell";
      case "no_equipment": case "none": case "body_weight": return "bodyweight";
      case "resistance_band": return "band";
      default: return key;
    }
  }).filter(Boolean));
  if (exercise.name.toLowerCase().includes("bench press")) tags.add("bench");
  return [...tags].sort();
}

function fits(exercise, equipment) {
  if (equipment.includes("full_gym")) return true;
  const required = tags(exercise);
  return required.length > 0 && required.every((tag) => equipment.includes(tag));
}

function isCatalogItem(exercise) {
  return typeof exercise?.id === "string" && uuid.test(exercise.id) && typeof exercise.name === "string"
    && exercise.name.length > 0 && exercise.name.length <= 120 && typeof exercise.movekit_slug === "string"
    && /^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(exercise.movekit_slug);
}

export function programInput(input, library) {
  const excluded = new Set(["recovery", "assessment", "mobility", "flexibility", "stretch", "stretching", "locomotion", "cardio"]);
  const candidates = library.filter((exercise) => isCatalogItem(exercise) && fits(exercise, input.equipment)
      && !excluded.has(secondaryKey(exercise.movement_pattern)) && !/\b(test|stretch)\b/i.test(exercise.name))
    .map((exercise) => ({ id: exercise.id.toLowerCase(), name: exercise.name }));
  if (candidates.length < 3) return null;
  return { goal: input.goal, days: input.days, session_minutes: input.session_minutes,
    equipment: input.equipment, experience: input.experience, candidates };
}

function secondaryKey(value) {
  return typeof value === "string" ? value.trim().toLowerCase() : "";
}

export function swapInput(input, library) {
  const byID = new Map(library.filter(isCatalogItem).map((item) => [item.id.toLowerCase(), item]));
  const current = byID.get(input.exercise_id);
  if (!current) return null;
  const muscle = secondaryKey(current.primary_muscle);
  const movement = secondaryKey(current.movement_pattern);
  if (!muscle || !movement) return null;
  const occupied = tags(current).filter((tag) => tag !== "bodyweight");
  const candidates = [];
  for (const id of input.candidate_ids) {
    const exercise = byID.get(id);
    if (!exercise || !fits(exercise, input.equipment) || secondaryKey(exercise.primary_muscle) !== muscle
        || secondaryKey(exercise.movement_pattern) !== movement) return null;
    const needed = tags(exercise);
    if (!fitsSwapReason(input.reason, needed, occupied)) return null;
    candidates.push({ id, name: exercise.name, equipment: needed });
  }
  return { reason: input.reason, exercise_id: input.exercise_id, exercise_name: current.name,
    equipment: input.equipment, candidates };
}

function fitsSwapReason(reason, needed, occupied) {
  switch (reason) {
    case "taken":
      return needed.length > 0 && needed.every((tag) => validEquipment.has(tag) && !occupied.includes(tag));
    case "no_barbell": return !needed.includes("barbell");
    case "no_machine": return !needed.some((tag) => ["machine", "smith_machine", "cable"].includes(tag));
    case "crowded": return !needed.some((tag) => ["machine", "smith_machine", "cable", "bench"].includes(tag));
    default: return true;
  }
}

export function validatePlan(value, input) {
  if (!exactKeys(value, ["days"]) || !Array.isArray(value.days) || value.days.length !== input.days) return null;
  const candidateIDs = new Set(input.candidates.map((item) => item.id));
  const days = new Set();
  for (const day of value.days) {
    if (!exactKeys(day, ["day", "exercises"]) || !integer(day.day, 0, 6) || days.has(day.day)
        || !Array.isArray(day.exercises) || !integer(day.exercises.length, 1, 10)) return null;
    days.add(day.day);
    const used = new Set();
    let estimatedSeconds = 0;
    for (const move of day.exercises) {
      if (!exactKeys(move, ["exercise_id", "sets", "rep_min", "rep_max", "rest_seconds"])
          || !candidateIDs.has(move.exercise_id) || used.has(move.exercise_id)
          || !integer(move.sets, 1, 6) || !integer(move.rep_min, 1, 30)
          || !integer(move.rep_max, move.rep_min, 30) || !integer(move.rest_seconds, 15, 300)) return null;
      used.add(move.exercise_id);
      estimatedSeconds += move.sets * move.rep_max * 3 + (move.sets - 1) * move.rest_seconds + 60;
    }
    if (estimatedSeconds > input.session_minutes * 60) return null;
  }
  return { days: [...value.days].sort((first, second) => first.day - second.day) };
}

export function validateRanking(value, input) {
  const candidateIDs = new Set(input.candidates.map((item) => item.id));
  if (!exactKeys(value, ["exercise_ids"]) || !Array.isArray(value.exercise_ids)
      || !integer(value.exercise_ids.length, 1, Math.min(3, candidateIDs.size))
      || new Set(value.exercise_ids).size !== value.exercise_ids.length
      || !value.exercise_ids.every((id) => candidateIDs.has(id))) return null;
  return { exercise_ids: value.exercise_ids };
}
