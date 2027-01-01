import assert from "node:assert/strict";
import { test } from "node:test";
import { programInput, programRequest, swapInput, swapRequest, validatePlan, validateRanking } from "./inputs.mjs";
import { anthropicBody, classifyPhoto, cleanPortrait, generateProgram, anthropicSwapBody, photoModerationBody, rankSwap } from "./providers.mjs";

const ids = [1, 2, 3, 4, 5].map((value) => `12000000-0000-0000-0000-00000000000${value}`);
const library = [
  { id: ids[0], name: "Barbell Press", equipment: "barbell", movekit_slug: "barbell-press", primary_muscle: "shoulders", movement_pattern: "push" },
  { id: ids[1], name: "Dumbbell Press", equipment: "dumbbell", movekit_slug: "dumbbell-press", primary_muscle: "shoulders", movement_pattern: "push" },
  { id: ids[2], name: "Cable Press", equipment: "cable", movekit_slug: "cable-press", primary_muscle: "shoulders", movement_pattern: "push" },
  { id: ids[3], name: "Cable Curl", equipment: "cable", movekit_slug: "cable-curl", primary_muscle: "arms", movement_pattern: "pull" },
];
const program = { goal: "strength", days: 2, session_minutes: 45, equipment: ["full_gym"], experience: "some" };
const swap = { reason: "no_barbell", exercise_id: ids[0], equipment: ["dumbbell", "cable"], candidate_ids: ids.slice(1, 3) };
const samplePlan = { days: [0, 3].map((day) => ({ day, exercises: [{
  exercise_id: ids[1], sets: 3, rep_min: 8, rep_max: 12, rest_seconds: 60,
}] })) };
const sortedKeys = (value) => Object.keys(value).sort();

test("builder sends only structured selections and IDs and names from the catalog", () => {
  assert.equal(programRequest({ ...program, health: "not allowed" }), null);
  assert.equal(programRequest({ ...program, goal: "a person's name" }), null);
  assert.equal(programRequest({ ...program, equipment: ["full_gym", "cable"] }), null);
  const input = programInput(programRequest(program), library.map((entry) => ({ ...entry, notes: "not sent" })));
  const outbound = JSON.parse(anthropicBody("test-model", input, false).messages[0].content);
  assert.deepEqual(sortedKeys(outbound), ["candidates", "days", "equipment", "experience", "goal", "session_minutes"]);
  outbound.candidates.forEach((item) => assert.deepEqual(sortedKeys(item), ["id", "name"]));
  assert.equal(programInput(programRequest({ ...program, equipment: ["machine"] }), library), null);
});

test("swap rejects arbitrary text, forged IDs, mismatched muscle and unavailable equipment", () => {
  assert.equal(swapRequest({ ...swap, text: "not sent" }), null);
  assert.equal(swapRequest({ ...swap, reason: "my shoulder hurts" }), null);
  assert.equal(swapInput(swapRequest({ ...swap, candidate_ids: [ids[3]] }), library), null);
  assert.equal(swapInput(swapRequest({ ...swap, equipment: ["machine"] }), library), null);
  const input = swapInput(swapRequest(swap), library);
  const outbound = JSON.parse(anthropicSwapBody("test-model", input).messages[0].content);
  assert.deepEqual(sortedKeys(outbound), ["candidates", "equipment", "exercise_id", "exercise_name", "reason"]);
  assert.deepEqual(outbound.candidates, [
    { id: ids[1], name: "Dumbbell Press", equipment: ["dumbbell"] },
    { id: ids[2], name: "Cable Press", equipment: ["cable"] },
  ]);
  assert.equal(validateRanking({ exercise_ids: [ids[4]] }, input), null);
  assert.equal(validateRanking({ exercise_ids: [ids[1], ids[1]] }, input), null);
});

test("equipment taken excludes candidates that still use the bench and ranks no-bench alternatives", async () => {
  const chestPress = { primary_muscle: "chest", movement_pattern: "push" };
  const benchLibrary = [
    { ...chestPress, id: ids[0], name: "Barbell Bench Press", equipment: "barbell", movekit_slug: "barbell-bench-press" },
    { ...chestPress, id: ids[1], name: "Dumbbell Bench Press", equipment: "dumbbell", movekit_slug: "dumbbell-bench-press" },
    { ...chestPress, id: ids[2], name: "Dumbbell Floor Press", equipment: "dumbbell", movekit_slug: "dumbbell-floor-press" },
    { ...chestPress, id: ids[3], name: "Push-Up", equipment: "bodyweight", movekit_slug: "push-up" },
  ];
  const request = { ...swap, reason: "taken", equipment: ["full_gym"] };
  assert.equal(swapInput(swapRequest(request), benchLibrary), null);
  const input = swapInput(swapRequest({ ...request, candidate_ids: [ids[2], ids[3]] }), benchLibrary);
  assert.ok(input);
  const result = await rankSwap(async (url, request) => {
    assert.equal(url, "https://api.anthropic.com/v1/messages");
    assert.equal(request.headers["x-api-key"], "fake");
    assert.equal(request.headers["anthropic-version"], "2023-06-01");
    const body = JSON.parse(request.body);
    assert.equal(body.model, "claude-haiku-5-5");
    assert.equal(body.output_config.format.type, "json_schema");
    const { reason, candidates } = JSON.parse(body.messages[0].content);
    assert.equal(reason, "taken");
    assert.deepEqual(candidates, [
      { id: ids[2], name: "Dumbbell Floor Press", equipment: ["dumbbell"] },
      { id: ids[3], name: "Push-Up", equipment: ["bodyweight"] },
    ]);
    return Response.json({ stop_reason: "end_turn", content: [
      { type: "text", text: JSON.stringify({ exercise_ids: [ids[3], ids[2]] }) },
    ] });
  }, "fake", "claude-haiku-5-5", input, async () => true);
  assert.deepEqual(result, { exercise_ids: [ids[3], ids[2]] });
  assert.equal(validateRanking({ exercise_ids: [ids[1]] }, input), null);
});

test("Claude swap rejects refusals, truncated answers and exercises outside the vetted list", async () => {
  const input = swapInput(swapRequest(swap), library);
  for (const [stop_reason, exercise_ids] of [
    ["refusal", [ids[1]]], ["max_tokens", [ids[1]]], ["end_turn", [ids[4]]],
  ]) {
    const content = [{ type: "text", text: JSON.stringify({ exercise_ids }) }];
    await assert.rejects(() => rankSwap(async () => Response.json({ stop_reason, content }),
      "fake", "fake", input, async () => true), /Invalid provider ranking/);
  }
});

test("validated program rejects outside IDs, bad volumes, extra keys, and repeated days", () => {
  const input = programInput(programRequest(program), library);
  assert.deepEqual(validatePlan(samplePlan, input), samplePlan);
  for (const edit of [
    (plan) => { plan.days[0].exercises[0].exercise_id = ids[4]; },
    (plan) => { plan.days[0].exercises[0].rep_max = 99; },
    (plan) => { plan.days[0].exercises[0].weight = 300; },
    (plan) => { plan.days[0].day = plan.days[1].day; },
  ]) {
    const plan = structuredClone(samplePlan);
    edit(plan);
    assert.equal(validatePlan(plan, input), null);
  }
});

test("Anthropic retries invalid JSON exactly once after checking consent again", async () => {
  const input = programInput(programRequest(program), library);
  let calls = 0;
  let checks = 0;
  const provider = async (_url, request) => {
    assert.equal(JSON.parse(request.body).messages.length, 1);
    const text = ++calls === 1 ? "invalid" : JSON.stringify(samplePlan);
    return Response.json({ content: [{ type: "text", text }] });
  };
  const first = await generateProgram(provider, "fake", "fake", input, async () => ++checks <= 1);
  assert.equal(first, null);
  assert.equal(calls, 1);
  calls = 0;
  const next = await generateProgram(provider, "fake", "fake", input, async () => true);
  assert.deepEqual(next, samplePlan);
  assert.equal(calls, 2);
});

test("provider calls do not run with consent off", async () => {
  const noFetch = () => assert.fail("provider was called");
  assert.equal(await generateProgram(noFetch, "fake", "fake", null, async () => false), null);
  assert.equal(await rankSwap(noFetch, "fake", "fake", null, async () => false), null);
  assert.equal(await classifyPhoto(noFetch, "fake", "fake", async () => false), null);
});

test("moderation sends only image data and returns allowed labels", async () => {
  const outbound = photoModerationBody("YWJj");
  assert.deepEqual(sortedKeys(outbound), ["input", "model"]);
  assert.deepEqual(Object.keys(outbound.input[0]).sort(), ["image_url", "type"]);
  assert.deepEqual(outbound.input[0].image_url, { url: "data:image/jpeg;base64,YWJj" });
  const replies = { results: [{ flagged: true, categories: { violence: true, fake: true, sexual: false } }] };
  const result = await classifyPhoto(async () => Response.json(replies), "fake", "YWJj", async () => true);
  assert.deepEqual(result, { flagged: true, categories: ["violence"] });
});

test("metadata and bytes after the image terminator are stripped", () => {
  const jpeg = Uint8Array.of(255, 216, 255, 225, 0, 6, 65, 66, 67, 68,
    255, 192, 0, 11, 8, 0, 100, 0, 100, 1, 1, 17, 0,
    255, 218, 0, 8, 1, 1, 0, 0, 63, 0, 42, 255, 217, 65);
  const clean = cleanPortrait(jpeg);
  assert.deepEqual(Array.from(clean), [255, 216, ...jpeg.slice(10, -1)]);
  assert.equal(cleanPortrait(jpeg.slice(0, -3)), null);
});
