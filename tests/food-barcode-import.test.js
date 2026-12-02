const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const root = path.resolve(__dirname, "..");
const edgeFunction = fs.readFileSync(path.join(root, "supabase/functions/extract-food-label/index.ts"), "utf8");
const privacy = fs.readFileSync(path.join(root, "fwb-training-privacy.html"), "utf8");
const migration = fs.readFileSync(
  path.join(root, "supabase/migrations/20260915142223_add_food_barcode_library.sql"),
  "utf8"
);

test("checks the shared library before Open Food Facts and does not log sensitive output", () => {
  const lookupStart = edgeFunction.indexOf("async function lookupBarcode(");
  const publishStart = edgeFunction.indexOf("async function publishFoodLabel(");
  const lookupSource = edgeFunction.slice(lookupStart, publishStart);

  assert.match(lookupSource, /\.from\("shared_food_library"\)/);
  assert.match(lookupSource, /https:\/\/world\.openfoodfacts\.org\/api\/v3\/product\//);
  assert.ok(lookupSource.indexOf('.from("shared_food_library")') < lookupSource.indexOf("world.openfoodfacts.org"));
  assert.match(lookupSource, /"User-Agent":\s*OPEN_FOOD_FACTS_USER_AGENT/);
  assert.match(lookupSource, /AbortSignal\.timeout\(15_000\)/);
  assert.match(edgeFunction, /auth\.getUser\(\)/);
  assert.doesNotMatch(edgeFunction, /console\.(?:log|info|debug|warn|error)/);
});

test("stores only reviewed barcode foods in the existing read-only shared library", () => {
  assert.match(migration, /add column if not exists barcode text/);
  assert.match(migration, /source in \('food_label', 'barcode'\)/);
  assert.match(migration, /create unique index if not exists shared_food_library_barcode_idx/);
  assert.match(migration, /where barcode is not null/);
  assert.match(edgeFunction, /action === "publish"/);
  assert.match(edgeFunction, /source:\s*barcode \? "barcode" : "food_label"/);
});

test("attributes Open Food Facts and explains barcode processing", () => {
  assert.match(privacy, /barcode number is checked against the shared food library/i);
  assert.match(privacy, /sent to Open Food Facts/i);
  assert.match(privacy, /review and editing before the food log is saved/i);
});
