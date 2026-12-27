const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const read = (file) => fs.readFileSync(path.join(__dirname, "..", file), "utf8");
const page = read("coaching-questionnaire.html");
const source = read("js/coaching-questionnaire.js");
const migrationName = "20261227003000_coaching_questionnaire_links.sql";
const migration = read(`supabase/migrations/${migrationName}`);

test("the coaching questionnaire is unlisted, untracked, and hidden until its link is checked", () => {
  assert.match(page, /<meta name="robots" content="noindex, nofollow, noarchive"/);
  assert.match(page, /<meta name="referrer" content="no-referrer"/);
  assert.doesNotMatch(page, /googletagmanager|gtag\(/);
  assert.match(page, /id="cq-status" role="status">Checking your link…/);
  assert.match(source, /if \(data !== "open"\) \{[\s\S]*?return;\s*\}[\s\S]*?showStart\(\);/);
  for (const file of ["index.html", "app-preview.html", "questionnaire.html"]) {
    assert.doesNotMatch(read(file), /coaching-questionnaire\.html/);
  }
});

test("health answers go only to the database and never into browser storage", () => {
  assert.match(source, /persistSession: false/);
  assert.match(source, /rpc\("coaching_questionnaire_submit"/);
  assert.doesNotMatch(source, /localStorage|sessionStorage|script\.google|fetch\(/);
  assert.match(source, /if \(!consent\.checked\) \{[\s\S]*?return;/);
});

test("only the coach with two-step sign-in can make links or read answers", () => {
  const guard = migration.match(/create function coaching_private\.require_coach[\s\S]*?\$\$;/)[0];
  assert.match(guard, /public\.is_coach_admin\(\)/);
  assert.match(guard, /'aal'\) is distinct from 'aal2'/);
  assert.match(guard, /'client_id' is not null/);
  for (const name of ["create", "list", "answers", "delete"]) {
    const body = migration.match(new RegExp(`create function public\\.coach_questionnaire_${name}\\([\\s\\S]*?\\$\\$;`))[0];
    assert.match(body, /perform coaching_private\.require_coach\(\);/);
  }
  const anonymous = migration.match(/grant execute on function([^;]*)to anon, authenticated;/g).at(-1);
  assert.doesNotMatch(anonymous.slice(anonymous.lastIndexOf("grant")), /public\.coach_questionnaire_/);
  assert.ok(JSON.parse(read("supabase/storage-assets/manifest.json")).migrations.includes(migrationName));
});
