const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const root = path.resolve(__dirname, "..");
const privacy = fs.readFileSync(path.join(root, "fwb-training-privacy.html"), "utf8");
const migration = fs.readFileSync(
  path.join(root, "supabase/migrations/20260915142223_add_food_barcode_library.sql"),
  "utf8"
);

test("stores only reviewed barcode foods in the existing read-only shared library", () => {
  assert.match(migration, /add column if not exists barcode text/);
  assert.match(migration, /source in \('food_label', 'barcode'\)/);
  assert.match(migration, /create unique index if not exists shared_food_library_barcode_idx/);
  assert.match(migration, /where barcode is not null/);
});

test("attributes Open Food Facts and explains barcode processing", () => {
  assert.match(privacy, /barcode number is checked against the shared food library/i);
  assert.match(privacy, /sent to Open Food Facts/i);
  assert.match(privacy, /review and editing before the food log is saved/i);
});
