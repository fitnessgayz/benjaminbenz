import assert from "node:assert/strict";
import test from "node:test";
import { routineImportRequest, validateRoutineImport } from "./inputs.mjs";
import { openAIModel } from "../_shared/openai-model.mjs";
import { improveRoutineImportWithOpenAI, openAIRoutineImportBody } from "./providers.mjs";

const input = { mode: "program", text: "LEG DAY\nfront squat 5x5\nbox squat 12x4" };
const result = { days: [{ title: "Leg Day", exercises: [
  { name: "Front Squat", prescription: "5 sets x 5 reps", rest: "" },
  { name: "Box Squat", prescription: "4 sets x 12 reps", rest: "" },
] }] };

test("routine import accepts a bounded editable text request", () => {
  assert.deepEqual(routineImportRequest(input), input);
  assert.equal(routineImportRequest({ ...input, image: "base64" }), null);
  assert.equal(routineImportRequest({ ...input, text: "a".repeat(2801) }), null);
});

test("routine import validates structured output", () => {
  assert.deepEqual(validateRoutineImport(result, input), result);
  assert.equal(validateRoutineImport({ days: [{ ...result.days[0], exercises: [
    { ...result.days[0].exercises[0], name: "https://example.com" },
  ] }] }, input), null);
  assert.equal(validateRoutineImport({ days: [...result.days, ...result.days] },
    { ...input, mode: "workout" }), null);
});

test("routine import sends reviewed text to OpenAI with no response storage", async () => {
  const body = openAIRoutineImportBody(openAIModel(), input);
  assert.equal(body.model, "gpt-6-luna");
  assert.deepEqual(body.reasoning, { effort: "none" });
  assert.equal(body.store, false);
  assert.equal(body.text.format.type, "json_schema");
  assert.equal(body.text.format.strict, true);
  assert.equal(body.input[0].content, JSON.stringify(input));
  assert.equal(JSON.stringify(body).includes("base64"), false);
});

test("routine import rejects refusal and incomplete OpenAI responses", async () => {
  for (const response of [
    { status: "incomplete", output: [{ content: [{ type: "output_text", text: JSON.stringify(result) }] }] },
    { status: "completed", output: [{ content: [{ type: "refusal", refusal: "No" }] }] },
  ]) {
    const fetcher = async () => ({ ok: true, json: async () => response });
    await assert.rejects(improveRoutineImportWithOpenAI(fetcher, "key", { model: "model" }, input, async () => true));
  }
});

test("routine import accepts only a validated OpenAI result", async () => {
  let sent;
  const fetcher = async (url, options) => {
    sent = { url, options };
    return { ok: true, json: async () => ({
      status: "completed",
      output: [{ type: "message", content: [{ type: "output_text", text: JSON.stringify(result) }] }],
    }) };
  };
  assert.deepEqual(await improveRoutineImportWithOpenAI(fetcher, "private-key",
    openAIModel(), input, async () => true), result);
  assert.equal(sent.url, "https://api.openai.com/v1/responses");
  assert.equal(sent.options.headers.Authorization, "Bearer private-key");
  assert.equal(JSON.parse(sent.options.body).store, false);
});

test("routine import does not call OpenAI after consent is revoked", async () => {
  let called = false;
  const output = await improveRoutineImportWithOpenAI(() => { called = true; }, "key", { model: "model" }, input, async () => false);
  assert.equal(output, null);
  assert.equal(called, false);
});
