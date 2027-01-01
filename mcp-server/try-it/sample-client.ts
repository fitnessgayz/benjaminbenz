import type { SupabaseClient } from "@supabase/supabase-js";

// Made-up workouts for one made-up member. Nothing here reads a real account.
type Row = Record<string, unknown>;
export const sample = { id: "00000000-0000-4000-8000-000000000001", email: "sample@example.test" };

const lifts: Record<string, { alias: string; equipment: string; start: number; weekly: number; reps: number }> = {
  "Barbell Bench Press": { alias: "bench press", equipment: "Barbell", start: 155, weekly: 2.5, reps: 6 },
  "Dumbbell Shoulder Press": { alias: "shoulder press", equipment: "Dumbbell", start: 45, weekly: 0.9, reps: 9 },
  "Cable Triceps Pushdown": { alias: "triceps pushdown", equipment: "Cable", start: 50, weekly: 0.8, reps: 12 },
  "Barbell Row": { alias: "bent over row", equipment: "Barbell", start: 135, weekly: 2, reps: 8 },
  "Lat Pulldown": { alias: "pulldown", equipment: "Cable", start: 120, weekly: 1.5, reps: 10 },
  "Dumbbell Curl": { alias: "curl", equipment: "Dumbbell", start: 25, weekly: 0.5, reps: 11 },
  "Barbell Back Squat": { alias: "squat", equipment: "Barbell", start: 205, weekly: 4, reps: 5 },
  "Romanian Deadlift": { alias: "rdl", equipment: "Barbell", start: 165, weekly: 3, reps: 8 },
  "Leg Press": { alias: "leg press machine", equipment: "Machine", start: 270, weekly: 5, reps: 10 },
};
const days = [
  { title: "Push Day", names: ["Barbell Bench Press", "Dumbbell Shoulder Press", "Cable Triceps Pushdown"] },
  { title: "Pull Day", names: ["Barbell Row", "Lat Pulldown", "Dumbbell Curl"] },
  { title: "Leg Day", names: ["Barbell Back Squat", "Romanian Deadlift", "Leg Press"] },
];

export function sampleTables(now = new Date()): Record<string, Row[]> {
  const plan = days.map(({ title, names }, index) => ({ title, day: `Day ${index + 1}`,
    exercises: names.map((name) => ({ name, sets: 3, reps: String(lifts[name]!.reps), rest: "2 min" })) }));
  const logs: Row[] = [];
  const weeks = 16;
  for (let week = 0; week < weeks; week += 1) {
    for (const [index, day] of days.entries()) {
      const date = new Date(now);
      date.setUTCDate(date.getUTCDate() - (weeks - 1 - week) * 7 - (5 - index * 2));
      const entry_date = date.toISOString().slice(0, 10);
      for (const [order, name] of day.names.entries()) {
        const lift = lifts[name]!;
        for (let set = 1; set <= 3; set += 1) {
          logs.push({ id: `${week}-${index}-${order}-${set}`, session_id: `${week}-${index}`, entry_date, workout_title: day.title,
            exercise_name: name, exercise_order: order, set_number: set, set_type: "working",
            reps: lift.reps - (set === 3 && week % 3 === 0 ? 1 : 0), weight_used: Math.round((lift.start + lift.weekly * week) / 5) * 5,
            gruntr_exercise_id: name, gruntr_load_unit: "lb", gruntr_bodyweight: false, effort_scale: "rpe", effort_value: 6 + set,
            client_email: sample.email, completed_at: `${entry_date}T18:00:00Z` });
        }
      }
    }
  }
  return {
    client_community_profiles: [{ user_id: sample.id, display_name: "Sample Member" }],
    exercise_library: Object.entries(lifts).map(([name, { alias, equipment, reps }]) => ({ id: name, name, aliases: [alias], equipment,
      default_reps: String(reps), default_sets: 3, default_rest_seconds: 120, is_active: true, is_approved: true })),
    client_workout_logs: logs,
    client_programs: [{ client_email: sample.email, active: true, updated_at: "", program_title: "Push, Pull, Legs", workouts: plan }],
    client_saved_workout_plans: [{ user_id: sample.id, is_deleted: false, updated_at: "", title: "Quick Leg Day", plan: { workouts: [plan[2]] } }],
  };
}

// Just enough of the Supabase query builder for the read-only member tools.
export function sampleClient(tables = sampleTables()) {
  const from = (table: string) => {
    let rows = [...(tables[table] ?? [])];
    const keep = (test: (row: Row) => boolean) => { rows = rows.filter(test); return query; };
    const query = {
      select: () => query, or: () => query,
      eq: (key: string, value: unknown) => keep((row) => row[key] === value),
      gte: (key: string, value: string) => keep((row) => String(row[key]) >= value),
      lte: (key: string, value: string) => keep((row) => String(row[key]) <= value),
      gt: (key: string, value: number) => keep((row) => Number(row[key]) > value),
      order: (key: string, options?: { ascending?: boolean }) => {
        rows.sort((a, b) => String(a[key]).localeCompare(String(b[key])) * (options?.ascending === false ? -1 : 1));
        return query;
      },
      range: (start: number, end: number) => { rows = rows.slice(start, end + 1); return query; },
      limit: (count: number) => { rows = rows.slice(0, count); return query; },
      maybeSingle: async () => ({ data: rows[0] ?? null, error: null }),
      then: (resolve: (value: { data: Row[]; error: null }) => unknown) => Promise.resolve({ data: rows, error: null }).then(resolve),
    };
    return query;
  };
  return { from } as unknown as SupabaseClient;
}
