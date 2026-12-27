import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const productionOrigins = new Set([
  "https://benjaminbenz.com",
  "https://gruntr.app",
  "https://www.benjaminbenz.com"
]);

function allowedOriginFor(request: Request) {
  const origin = request.headers.get("Origin") || "https://benjaminbenz.com";

  try {
    const url = new URL(origin);

    if (
      productionOrigins.has(origin) ||
      url.hostname === "127.0.0.1" ||
      url.hostname === "localhost"
    ) {
      return origin;
    }
  } catch {
    return "https://benjaminbenz.com";
  }

  return "https://benjaminbenz.com";
}

function corsHeaders(request: Request) {
  return {
    "Access-Control-Allow-Origin": allowedOriginFor(request),
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin"
  };
}

function jsonResponse(request: Request, body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders(request),
      "Content-Type": "application/json",
      "Cache-Control": "no-store"
    }
  });
}

function coachEmails() {
  return (Deno.env.get("COACH_ADMIN_EMAILS") || "benjaminbenz.fit@gmail.com")
    .split(",")
    .map((email) => email.trim().toLowerCase())
    .filter(Boolean);
}

function stringValue(value: unknown) {
  return typeof value === "string" ? value.trim() : "";
}

function normalizeEmail(value: unknown) {
  return stringValue(value).toLowerCase();
}

function booleanValue(value: unknown, fallback = true) {
  return typeof value === "boolean" ? value : fallback;
}

function objectValue(value: unknown) {
  return value && typeof value === "object" && !Array.isArray(value)
    ? value as Record<string, unknown>
    : {};
}

function arrayValue(value: unknown) {
  return Array.isArray(value) ? value : [];
}

function youtubeExerciseSearchUrl(exerciseName: unknown) {
  const name = stringValue(exerciseName) || "workout";

  return `https://www.youtube.com/results?search_query=${encodeURIComponent(`${name} exercise demo`)}`;
}

function youtubeExerciseDemoUrl(exercise: Record<string, unknown>) {
  let rawUrl = stringValue(
    exercise.video ||
    exercise.videoUrl ||
    exercise.video_url ||
    exercise.youtube_url
  );

  if (/^(www\.|m\.)?(youtube\.com|youtube-nocookie\.com|youtu\.be)\//i.test(rawUrl)) {
    rawUrl = `https://${rawUrl}`;
  }

  try {
    const url = new URL(rawUrl);
    const host = url.hostname.replace(/^www\./i, "").toLowerCase();
    const allowedHosts = new Set(["youtube.com", "youtube-nocookie.com", "m.youtube.com", "youtu.be"]);

    if (url.protocol === "https:" && !url.username && !url.password
        && url.origin === new URL(Deno.env.get("SUPABASE_URL") || "https://invalid.local").origin
        && /^\/storage\/v1\/object\/public\/exercise-videos\/[a-z0-9/-]+\.(mp4|mov|m4v|webm)$/i.test(url.pathname)) {
      return url.href;
    }

    if (["http:", "https:"].includes(url.protocol) && allowedHosts.has(host)) {
      return url.href;
    }
  } catch {
    // Missing and invalid URLs are replaced with a YouTube demo search.
  }

  return youtubeExerciseSearchUrl(exercise.name);
}

function cleanWorkout(value: unknown) {
  const workout = objectValue(value);

  return {
    ...workout,
    exercises: arrayValue(workout.exercises).map((value) => {
      const exercise = objectValue(value);

      return {
        ...exercise,
        video: youtubeExerciseDemoUrl(exercise)
      };
    })
  };
}

function cleanProgramPayload(value: unknown) {
  const source = objectValue(value);
  const clientEmail = normalizeEmail(source.client_email);
  const clientName = stringValue(source.client_name);
  const membershipType = stringValue(source.membership_type);

  return {
    client_email: clientEmail,
    client_name: clientName || (clientEmail ? clientEmail.split("@")[0] : "Client"),
    membership_type: membershipType,
    client_phone: stringValue(source.client_phone),
    initials: stringValue(source.initials),
    program_title: stringValue(source.program_title) || "Client Program",
    program_summary: stringValue(source.program_summary),
    session_count_used: Number.isFinite(Number(source.session_count_used)) ? Number(source.session_count_used) : 0,
    session_count_total: Number.isFinite(Number(source.session_count_total)) ? Number(source.session_count_total) : 0,
    session_dates: arrayValue(source.session_dates),
    sheet_url: stringValue(source.sheet_url) || null,
    session_package_history: arrayValue(source.session_package_history),
    fitness_goal: stringValue(source.fitness_goal),
    focus_target: stringValue(source.focus_target),
    height: stringValue(source.height) || "Not set",
    starting_weight: stringValue(source.starting_weight) || "Not set",
    starting_bodyfat: stringValue(source.starting_bodyfat) || "Not set",
    nutrition_plan: objectValue(source.nutrition_plan),
    coach_note_title: stringValue(source.coach_note_title),
    coach_note_body: stringValue(source.coach_note_body),
    workouts: arrayValue(source.workouts).map(cleanWorkout),
    active: booleanValue(source.active, true),
    client_archived: booleanValue(source.client_archived, false)
  };
}


// Tokens that Supabase's OAuth server issues to connected apps (ChatGPT and
// any other registered client) carry a client_id claim. Coach-admin actions
// are only for the coach's own sign-in, so those tokens are refused here.
// getUser() has already verified the token's signature before this runs.
function isConnectedAppToken(authHeader: string): boolean {
  const token = authHeader.replace(/^Bearer\s+/i, "");
  const payload = token.split(".")[1];
  if (!payload) return true;
  try {
    const json = atob(payload.replace(/-/g, "+").replace(/_/g, "/").padEnd(Math.ceil(payload.length / 4) * 4, "="));
    const claims = JSON.parse(json) as Record<string, unknown>;
    return claims.client_id != null && claims.client_id !== "";
  } catch {
    return true;
  }
}

serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders(request) });
  }

  if (request.method !== "POST") {
    return jsonResponse(request, { error: "Use POST." }, 405);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const authHeader = request.headers.get("Authorization") || "";

  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    return jsonResponse(request, { error: "Client save function is missing Supabase secrets." }, 500);
  }

  if (!authHeader.startsWith("Bearer ")) {
    return jsonResponse(request, { error: "Sign in as coach first." }, 401);
  }

  const userClient = createClient(supabaseUrl, anonKey, {
    auth: { persistSession: false },
    global: { headers: { Authorization: authHeader } }
  });
  const { data: userData, error: userError } = await userClient.auth.getUser();
  const callerEmail = userData.user?.email?.toLowerCase();

  if (userError || !callerEmail) {
    return jsonResponse(request, { error: "Could not verify coach login." }, 401);
  }

  if (!coachEmails().includes(callerEmail)) {
    return jsonResponse(request, { error: "This login is not set up as a coach admin." }, 403);
  }

  if (isConnectedAppToken(authHeader)) {
    return jsonResponse(request, { error: "Connected apps can't use coach admin actions. Sign in to FWB Coach directly." }, 403);
  }

  const body = await request.json().catch(() => ({}));
  const safeBody = objectValue(body);
  const programId = stringValue(safeBody.program_id);
  const payload = cleanProgramPayload(safeBody.program);

  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(payload.client_email)) {
    return jsonResponse(request, { error: "Add a valid client email." }, 400);
  }

  const adminClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false }
  });

  let existingProgram: { membership_type: string; membership_requested_type: string | null; membership_confirmed_at: string | null; account_type: string } | null = null;
  if (programId) {
    const { data, error: membershipLookupError } = await adminClient
      .from("client_programs").select("membership_type,membership_requested_type,membership_confirmed_at,account_type").eq("id", programId).maybeSingle();
    if (membershipLookupError || !data) return jsonResponse(request, { error: "Client membership could not be verified." }, 400);
    existingProgram = data;
  }
  if (!payload.membership_type) payload.membership_type = existingProgram?.membership_type || "app_access_only";
  if (!["personal_training", "online_training", "app_access_only"].includes(payload.membership_type)) {
    return jsonResponse(request, { error: "Choose a valid membership type." }, 400);
  }
  if (existingProgram?.account_type === "beta_tester" && payload.membership_type !== "app_access_only") {
    return jsonResponse(request, { error: "Beta testers have app access only." }, 403);
  }
  if (existingProgram?.membership_requested_type === payload.membership_type && payload.membership_type !== "app_access_only" &&
      (existingProgram.membership_type !== payload.membership_type || !existingProgram.membership_confirmed_at)) {
    (payload as Record<string, unknown>).membership_confirmed_at = new Date().toISOString();
  }

  if (payload.active) {
    let archiveQuery = adminClient
      .from("client_programs")
      .update({ active: false })
      .eq("client_email", payload.client_email)
      .eq("active", true);

    if (programId) {
      archiveQuery = archiveQuery.neq("id", programId);
    }

    const { error: archiveError } = await archiveQuery;

    if (archiveError) {
      return jsonResponse(request, { error: archiveError.message }, 400);
    }
  }

  const query = programId
    ? adminClient.from("client_programs").update(payload).eq("id", programId).select("*").single()
    : adminClient.from("client_programs").insert(payload).select("*").single();

  const { data: program, error } = await query;

  if (error) {
    return jsonResponse(request, { error: error.message }, 400);
  }

  return jsonResponse(request, {
    message: "Client saved.",
    program
  });
});
