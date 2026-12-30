const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { openAIModel } = require("../supabase/functions/_shared/openai-model.mjs");

const functions = path.join(__dirname, "../supabase/functions");
const luna = { model: "gpt-6-luna", reasoning: { effort: "none" } };

test("uses gpt-6-luna without reasoning when no setting, or a retired one, is present", () => {
  for (const setting of [undefined, "", " ", "gpt-6-luna", "gpt-4o-mini", "gpt-4o-mini-2024-07-18", "gpt-4.1-mini",
    "gpt-4.1-mini-2025-04-14", "gpt-5", "gpt-5-mini"]) assert.deepEqual(openAIModel(setting), luna, String(setting));
});

test("respects a setting for another current model and leaves its reasoning alone", () => {
  assert.deepEqual(openAIModel("gpt-6.2-sol"), { model: "gpt-6.2-sol" });
  assert.deepEqual(openAIModel("gpt-5.4-nano"), { model: "gpt-5.4-nano" });
});

test("every server function that writes with OpenAI picks its model in the shared place", () => {
  let callers = 0;
  for (const name of fs.readdirSync(functions).filter((entry) => entry !== "_shared")) {
    const files = fs.readdirSync(path.join(functions, name)).filter((file) => /\.(ts|mjs)$/.test(file) && !file.includes(".test."));
    const source = files.map((file) => fs.readFileSync(path.join(functions, name, file), "utf8")).join("\n");
    assert.doesNotMatch(source, /["'`]gpt-/, `${name} names a model directly`);
    if (!source.includes("api.openai.com/v1/responses")) continue;
    callers += 1;
    assert.match(source, /openAIModel\(Deno\.env\.get\(/, name);
  }
  assert.equal(callers, 6);
});
