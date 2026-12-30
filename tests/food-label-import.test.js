const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const root = path.resolve(__dirname, "..");
const foodSearchFunction = fs.readFileSync(path.join(root, "supabase/functions/food-search/index.ts"), "utf8");
const supabaseConfig = fs.readFileSync(path.join(root, "supabase/config.toml"), "utf8");
const privacy = fs.readFileSync(path.join(root, "fwb-training-privacy.html"), "utf8");
const migrationsDirectory = path.join(root, "supabase/migrations");
const migrationName = fs.readdirSync(migrationsDirectory)
  .find((name) => name.endsWith("_add_shared_food_label_library.sql"));

assert.ok(migrationName, "Expected the shared food-label library migration");
const migration = fs.readFileSync(path.join(migrationsDirectory, migrationName), "utf8");

test("the retired food-label scanner is gone from the server code", () => {
  assert.equal(fs.existsSync(path.join(root, "supabase/functions/extract-food-label")), false);
  assert.doesNotMatch(supabaseConfig, /extract-food-label/);
});

test("shares reviewed food details read-only with authenticated clients", () => {
  assert.match(migration, /create table if not exists public\.shared_food_library/);
  assert.match(migration, /created_by_user_id uuid not null references auth\.users\(id\)/);
  assert.match(migration, /alter table public\.shared_food_library enable row level security/);
  assert.match(migration, /revoke all on public\.shared_food_library from public, anon, authenticated/);
  assert.match(migration, /grant select on public\.shared_food_library to authenticated/);
  assert.match(migration, /for select\s+to authenticated\s+using \(true\)/i);
  assert.doesNotMatch(migration, /grant\s+(?:insert|update|delete|all)[^;]*shared_food_library[^;]*authenticated/i);
  assert.match(migration, /Source photos are processed transiently and are not stored/i);
});

test("preserves shared label lookup in the backend", () => {
  assert.match(foodSearchFunction, /\.from\("shared_food_library"\)/);
  assert.match(foodSearchFunction, /source:\s*"Shared food label"/);
});

test("discloses transient label processing and the shared reviewed-food library", () => {
  assert.match(privacy, /food-label photos?/i);
  assert.match(privacy, /sent to OpenAI/i);
  assert.match(privacy, /processed transiently/i);
  assert.match(privacy, /review and editing before the food log is saved/i);
  assert.match(privacy, /shared food-label library available to authenticated clients/i);
});
