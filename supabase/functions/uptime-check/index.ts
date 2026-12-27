// One address for the outside uptime monitor (Sentry project gruntr-uptime).
// Answers 200 when everything members use is up, 503 naming what is down.
// If Supabase itself is down, this address fails too, so the monitor still sees it.
//
// Deploy with verify_jwt = false: the monitor has no member login. It takes no
// input and returns no member data.

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY") ?? "";

const TIMEOUT_MS = 6_000;
const RETRY_WAIT_MS = 1_500;
// A good answer is reused briefly so repeated visits cannot create extra load.
const REUSE_MS = 30_000;

type Check = { name: string; url: string; headers?: Record<string, string> };

const key = { apikey: ANON_KEY };
const CHECKS: Check[] = [
  { name: "gruntr.app", url: "https://gruntr.app/" },
  { name: "benjaminbenz.com", url: "https://benjaminbenz.com/" },
  { name: "sign-in", url: `${SUPABASE_URL}/auth/v1/health`, headers: key },
  // Row security gives signed-out callers no rows, but the database has to answer.
  {
    name: "database",
    url: `${SUPABASE_URL}/rest/v1/client_workout_logs?select=id&limit=1`,
    headers: key,
  },
];

async function answers(check: Check): Promise<boolean> {
  try {
    const response = await fetch(check.url, {
      headers: { "User-Agent": "GRUNTR-uptime-check", ...check.headers },
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
    await response.body?.cancel();
    return response.ok;
  } catch {
    return false;
  }
}

async function isUp(check: Check): Promise<boolean> {
  if (await answers(check)) return true;
  await new Promise((resolve) => setTimeout(resolve, RETRY_WAIT_MS));
  return answers(check);
}

let lastGoodAt = 0;

Deno.serve(async (request: Request) => {
  if (request.method !== "GET" && request.method !== "HEAD") {
    return new Response("Method not allowed", { status: 405 });
  }

  let down: string[] = [];
  if (Date.now() - lastGoodAt >= REUSE_MS) {
    const results = await Promise.all(CHECKS.map(isUp));
    down = CHECKS.filter((_, i) => !results[i]).map((check) => check.name);
    if (down.length === 0) lastGoodAt = Date.now();
  }

  return new Response(JSON.stringify({ ok: down.length === 0, down }), {
    status: down.length === 0 ? 200 : 503,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
});
