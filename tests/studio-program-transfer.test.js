const assert = require("node:assert/strict");
const { createHash } = require("node:crypto");
const test = require("node:test");
const { createHandler } = require("../supabase/functions/studio-program-transfer/handler.ts");

const url = "https://gruntr.example/functions/v1/studio-program-transfer";
const token = "gr_studio_" + "a".repeat(64);
const revision = "b".repeat(64);
const nextRevision = "c".repeat(64);
const assignmentId = "f56cd2bd-52c5-41f5-87b2-abfb4a997632";
const exercise = { name: "Goblet squat", sets: 3, reps: { min: 8, max: 12 }, rest_seconds: 90 };
const program = { title: "Strength block", workouts: [{ title: "Lower body", exercises: [exercise] }] };

function post(body, override = {}) {
  const headers = new Headers({
    Authorization: "Bearer " + token,
    "If-Match": '"' + revision + '"',
    "Idempotency-Key": "send-001",
    "Content-Type": "application/json",
    ...override
  });
  return new Request(url, { method: "POST", headers, body: JSON.stringify(body) });
}

test("scope the state request to a hash of the approved client's key", async () => {
  const rpcCalls = [];
  const handle = createHandler(async (name, params) => {
    rpcCalls.push([name, params]);
    return { revision, display_name: "Private client name" };
  });

  assert.equal((await handle(new Request(url))).status, 401);
  const wrongBearer = await handle(new Request(url, { headers: { Authorization: "Bearer abc.def.ghi" } }));
  assert.equal(wrongBearer.status, 401);
  assert.deepEqual(rpcCalls, []);

  const result = await handle(new Request(url, { headers: { Authorization: "Bearer " + token } }));
  assert.equal(result.status, 200);
  assert.equal(result.headers.get("etag"), '"' + revision + '"');
  assert.equal(result.headers.get("cache-control"), "no-store");
  assert.equal(result.headers.has("access-control-allow-origin"), false);
  assert.deepEqual(await result.json(), { revision });
  assert.deepEqual(rpcCalls, [["studio_program_transfer_state", {
    p_token_hash: createHash("sha256").update(token).digest("hex")
  }]]);
});

test("assign supported workouts in GRUNTR format and reuse deterministic IDs on retries", async () => {
  const calls = [];
  const handle = createHandler(async (name, params) => {
    calls.push([name, params]);
    return { assignment_id: assignmentId, revision: nextRevision, replayed: calls.length > 1 };
  });
  const body = {
    ...program,
    workouts: [
      ...program.workouts,
      { title: "Lower body", exercises: [exercise] },
      { title: "Superset", format: "superset", groups: [[exercise, { ...exercise, name: "Cable row", reps: 10 }]] }
    ]
  };
  let result = await handle(post(body));
  assert.equal(result.status, 201);
  assert.deepEqual(await result.json(), { assignment_id: assignmentId, revision: nextRevision, replayed: false });
  assert.equal(result.headers.get("etag"), '"' + nextRevision + '"');
  const [name, params] = calls[0];
  assert.equal(name, "studio_program_transfer_apply");
  assert.equal(params.p_idempotency_key, "send-001");
  assert.equal(params.p_expected_revision, revision);
  assert.match(params.p_program.workouts[0].id, /^[a-f0-9-]{36}$/);
  assert.notEqual(params.p_program.workouts[0].id, params.p_program.workouts[1].id);
  assert.deepEqual(params.p_program.workouts[0].exercises[0], {
    code: "A1", name: "Goblet squat", prescription: "3 × 8–12", rest: "90 sec", instructions: []
  });
  assert.deepEqual(params.p_program.workouts[2].exercises.map(({ code, prescription }) => ({ code, prescription })), [
    { code: "A1", prescription: "3 × 8–12" },
    { code: "A2", prescription: "3 × 10" }
  ]);
  result = await handle(post(body));
  assert.equal(result.status, 200);
  assert.equal((await result.json()).replayed, true);
  assert.deepEqual(calls[0], calls[1]);
});

test("rejects oversized, unversioned, and malformed input before invoking the database", async () => {
  let count = 0;
  const handle = createHandler(async () => { count++; });
  assert.equal((await handle(post(program, { "If-Match": "" }))).status, 428);
  assert.equal((await handle(post(program, { "If-Match": "*" }))).status, 400);
  assert.equal((await handle(post(program, { "Idempotency-Key": "" }))).status, 400);
  assert.equal((await handle(post(program, { "Content-Type": "text/plain" }))).status, 415);
  assert.equal((await handle(post({ ...program, client_id: "cannot-change-destination" }))).status, 400);
  assert.equal((await handle(post({ ...program, workouts: [{ title: "Bad", exercises: [{ ...exercise, sets: 0 }] }] }))).status, 400);
  assert.equal((await handle(post({ ...program, summary: "x".repeat(128 * 1024) }))).status, 413);
  assert.equal((await handle(new Request(url, { method: "DELETE" }))).status, 405);
  assert.equal(count, 0);
});

test("maps revocation, revision conflicts, and replay conflicts without returning internal details", async () => {
  for (const [code, status, problem] of [
    ["28000", 401, "invalid_link"], ["P0002", 409, "client_unavailable"],
    ["40001", 412, "program_changed"], ["23505", 409, "idempotency_conflict"],
    ["unexpected", 503, "service_unavailable"]
  ]) {
    const handle = createHandler(async () => { throw { code, message: "private db details" }; });
    const result = await handle(post(program));
    assert.equal(result.status, status);
    const body = await result.json();
    assert.equal(body.error, problem);
    assert.doesNotMatch(body.message, /private db details/);
  }
});
