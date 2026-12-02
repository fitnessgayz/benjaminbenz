const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const read = file => fs.readFileSync(path.resolve(__dirname, "..", file), "utf8");
const dashboard = read("client-dashboard.html");
const portal = read("js/client-portal.js");

test("does not render or initialize the retired client food logger", () => {
  assert.doesNotMatch(dashboard, /food log|client-food|food-barcode|Open Food Facts|@zxing/i);
  assert.doesNotMatch(portal, /client_food_logs|shared_food_library|extract-food-label|food-search|handleFood|food-history|Log food today/i);
  assert.match(dashboard, /client-portal\.js[^"]*&amp;no-food-log=1/);
});

test("keeps nutrition targets, the calculator, and workout history available", () => {
  assert.match(dashboard, /id="client-nutrition-targets"/);
  assert.match(dashboard, /id="save-client-nutrition-button"/);
  assert.match(dashboard, /id="client-training-log-history"/);
  assert.match(dashboard, /data-client-dashboard-panel="progress"/);
  assert.match(portal, /handleClientNutritionSave\(\)/);
  assert.match(portal, /loadClientWorkoutLogHistory\(activeClientEmail\)/);
});

test("does not remove the separate coach archive or database setup", () => {
  assert.match(read("coach-admin.html"), /Recent food entries/i);
  assert.match(read("supabase/migrations/20260729123000_add_client_food_logs.sql"), /create table if not exists public\.client_food_logs/i);
});
