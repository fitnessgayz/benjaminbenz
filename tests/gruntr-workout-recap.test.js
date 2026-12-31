const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");
const { stripTypeScriptTypes } = require("node:module");
const { openAIModel } = require("../supabase/functions/_shared/openai-model.mjs");
const recapModule = require("../supabase/functions/gruntr-workout-recap/recap.mjs");

const source = fs.readFileSync(path.join(__dirname, "../supabase/functions/gruntr-workout-recap/index.ts"), "utf8");
const executable = stripTypeScriptTypes(source.replace(/^import .+;\n/gm, ""));
const session = "12000000-0000-4000-8000-000000000001";
const set = (set_number, reps) => ({
  id: `row-${set_number}`, session_id: session, exercise_code: "A", exercise_name: "Secret Barbell Bench Press",
  gym_name: "Secret Gym", notes: "secret note", set_type: "working", set_number, weight_used: 135, reps,
  gruntr_load_unit: "lb", entry_date: "2026-12-28", completed_at: `2026-12-28T18:0${set_number}:00Z`,
});

function fixture(options = {}) {
  const calls = { provider: [], updates: [] };
  const env = { SUPABASE_URL: "https://test.supabase.co", SUPABASE_ANON_KEY: "anon", SUPABASE_SERVICE_ROLE_KEY: "service",
    OPENAI_API_KEY: "provider", ...options.env };
  const answer = (data) => Promise.resolve({ data, error: null });
  const consent = [...(options.consent || [true, true])];
  let handler;
  const context = vm.createContext({
    ...recapModule, openAIModel, Response, URL, Set, Date, Uint8Array, TextEncoder, AbortSignal, crypto,
    AI_TOTAL_MESSAGE: "GRUNTR's AI features have reached today's limit. Try again tomorrow.",
    takeAIDailyTotal: async () => options.aiTotal !== false,
    Deno: { env: { get: (key) => env[key] }, serve: (fn) => { handler = fn; } },
    createClient: (_url, key) => key === "anon" ? {
      auth: { getUser: () => answer({ user: { id: "secret-user", email: "secret@example.com", email_confirmed_at: "2026-01-01" } }) },
      rpc: (name) => name === "gruntr_atari_consent" ? answer(consent.shift())
        : answer({ current: [set(1, 8), set(2, 7)], recent: [], history_complete: true, application_current: true }),
    } : {
      rpc: () => answer({ status: "reserved", reservation_id: "reservation" }),
      from: () => ({ update: (values) => {
        calls.updates.push(values);
        const query = { eq: () => query, select: () => query, maybeSingle: () => answer({ reservation_id: "reservation" }),
          then: (done) => done({ error: null }) };
        return query;
      } }),
    },
    fetch: async (url, init) => {
      calls.provider.push({ url, body: JSON.parse(init.body) });
      return new Response(JSON.stringify(options.payload || { status: "completed", output: [
        { type: "reasoning", summary: [] },
        { type: "message", content: [{ type: "output_text", text: JSON.stringify({ fact_ids: [1, 99], option_ids: [0] }) }] },
      ] }), { status: options.status || 200 });
    },
  });
  vm.runInContext(executable, context);
  const send = () => handler(new Request("https://test.supabase.co/functions/v1/gruntr-workout-recap", {
    method: "POST", headers: { Authorization: "Bearer token" }, body: JSON.stringify({ session_id: session }),
  }));
  return { calls, send };
}

test("asks gpt-6-luna without reasoning, even when an old setting names a retired model", async () => {
  for (const env of [{}, { GRUNTR_RECAP_OPENAI_MODEL: "gpt-4o-mini" }]) {
    const h = fixture({ env });
    assert.equal((await h.send()).status, 200);
    const { url, body } = h.calls.provider[0];
    assert.equal(url, "https://api.openai.com/v1/responses");
    assert.equal(body.model, "gpt-6-luna");
    assert.deepEqual(body.reasoning, { effort: "none" });
    assert.equal(body.store, false);
    assert.equal(body.max_output_tokens, 180);
  }
});

test("sends only what the privacy policy lists, never names, gyms, dates, notes or account details", async () => {
  const h = fixture();
  await h.send();
  const { body } = h.calls.provider[0];
  assert.doesNotMatch(JSON.stringify(body), /secret|2026-|12000000/i);
  assert.deepEqual(JSON.parse(body.input[1].content), {
    facts: [{ id: 0, type: "working_sets", sets: 2, exercises: 1 },
      { id: 1, type: "top_set", exercise_index: 0, weight: 135, reps: 8, unit: "lb" }],
    options: [{ id: 0, exercise_index: 0, comparable_previous: false, kind: "hold", last_reps: null, logged_reps: 8, rep_range: null }],
  });
});

test("writes the recap in GRUNTR's own words from the model's choices", async () => {
  const { recap } = await (await fixture().send()).json();
  assert.equal(recap.summary, "Your top Secret Barbell Bench Press set was 135 lb × 8.");
  assert.equal(recap.recommendations[0].kind, "hold");
});

test("does not call OpenAI once permission is withdrawn", async () => {
  const h = fixture({ consent: [true, false] });
  assert.equal((await h.send()).status, 403);
  assert.equal(h.calls.provider.length, 0);
});

test("a cut-off or refused answer gives a retry message and saves nothing", async () => {
  for (const options of [{ status: 404 }, { payload: { status: "incomplete", output: [] } }]) {
    const h = fixture(options);
    assert.equal((await h.send()).status, 503);
    assert.ok(h.calls.updates.every((values) => !values.recap));
  }
});

test("the all-members AI total stops the recap before OpenAI and frees the reservation", async () => {
  const h = fixture({ aiTotal: false });
  const response = await h.send();
  assert.equal(response.status, 429);
  assert.match((await response.json()).error, /Try again tomorrow/);
  assert.equal(h.calls.provider.length, 0);
  assert.equal(h.calls.updates.length, 1);
});
