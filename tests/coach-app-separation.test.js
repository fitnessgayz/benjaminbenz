const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const root = path.resolve(__dirname, "..");
const coachLogin = fs.readFileSync(path.join(root, "coach-login.html"), "utf8");
const trainerWorkspace = fs.readFileSync(path.join(root, "trainer-workspace.html"), "utf8");
const clientLogin = fs.readFileSync(path.join(root, "client-login.html"), "utf8");
const coachAdmin = fs.readFileSync(path.join(root, "coach-admin.html"), "utf8");
const coachWorkout = fs.readFileSync(path.join(root, "coach-workout-log.html"), "utf8");
const coachExerciseLibrary = fs.readFileSync(path.join(root, "coach-exercise-library.html"), "utf8");
const coachDocs = ["coach-community-wall.html", "fwb-coach-support.html", "fwb-coach-privacy.html"]
  .map((filename) => fs.readFileSync(path.join(root, filename), "utf8"));
const coachManifest = JSON.parse(fs.readFileSync(path.join(root, "coach.webmanifest"), "utf8"));
const clientManifest = JSON.parse(fs.readFileSync(path.join(root, "client.webmanifest"), "utf8"));
const adminScript = fs.readFileSync(path.join(root, "js/coach-admin.js"), "utf8");
const workoutScript = fs.readFileSync(path.join(root, "js/coach-workout-log.js"), "utf8");
const pagesWorkflow = fs.readFileSync(path.join(root, ".github/workflows/pages.yml"), "utf8");

test("coach app has a distinct install identity and coach entry point", () => {
  assert.equal(coachManifest.id, "/coach-app");
  assert.equal(coachManifest.name, "G Coach web");
  assert.equal(coachManifest.start_url, "/coach-login.html");
  assert.ok(coachManifest.shortcuts.every(({ url }) => url.startsWith("/trainer-workspace.html")));
  assert.equal(clientManifest.name, "GRUNTR");
  assert.notEqual(coachManifest.name, clientManifest.name);
  assert.match(coachLogin, /rel="manifest" href="\/coach\.webmanifest\?v=coach-lockup-1"/);
  assert.match(coachLogin, /id="coach-login-form"/);
  assert.doesNotMatch(coachLogin, /id="client-login-form"/);
  assert.match(clientLogin, /id="client-login-form"/);
  assert.doesNotMatch(clientLogin, /id="coach-login-form"/);
  assert.match(clientLogin, /href="coach-login\.html">Open G Coach web/);
  assert.match(pagesWorkflow, /client\.webmanifest coach\.webmanifest/);
});

test("every coach surface stays inside the coach app install identity", () => {
  for (const html of [coachLogin, coachAdmin, coachWorkout, coachExerciseLibrary, ...coachDocs]) {
    assert.match(html, /rel="manifest" href="\/coach\.webmanifest\?v=coach-lockup-1"/);
    assert.match(html, /apple-mobile-web-app-title" content="G Coach web"/);
    assert.match(html, /application-name" content="G Coach web"/);
    assert.match(html, /rel="icon" type="image\/png" sizes="32x32" href="\/images\/gruntr\/coach-logo\/ivory-32\.png"/);
    assert.match(html, /data-dark-icon="\/images\/gruntr\/coach-logo\/charcoal-32\.png"/);
    assert.match(html, /data-dark-icon="\/images\/gruntr\/coach-logo\/charcoal-180\.png"/);
    assert.match(html, /rel="apple-touch-icon" sizes="180x180" href="\/images\/gruntr\/coach-logo\/ivory-180\.png"/);
    assert.match(html, /class="coach-brand-logo" src="\/images\/gruntr\/coach-logo\/ivory-192\.png" alt=""[^>]*data-dark-icon="\/images\/gruntr\/coach-logo\/charcoal-192\.png"/);
  }
  assert.match(trainerWorkspace, /rel="manifest" href="\/coach\.webmanifest\?v=coach-lockup-1"/);
  assert.match(trainerWorkspace, /rel="apple-touch-icon" sizes="180x180" href="\/images\/gruntr\/coach-logo\/ivory-180\.png"/);
  assert.match(trainerWorkspace, /data-light-icon="\/images\/gruntr\/coach-logo\/ivory-192\.png"/);
  assert.match(trainerWorkspace, /data-dark-icon="\/images\/gruntr\/coach-logo\/charcoal-192\.png"/);
  assert.match(trainerWorkspace, /id="trainer-name" class="trainer-identity" hidden/);
  assert.equal((coachAdmin.match(/class="coach-brand-logo"/g) || []).length, 2);
  assert.equal(coachManifest.short_name, "G Coach web");
  assert.ok(coachManifest.icons.every(({ src }) => src.startsWith("/images/gruntr/coach-logo/")));
  assert.ok(clientManifest.icons.every(({ src }) => src.startsWith("/images/gruntr/wave-barbell-dark/")));
  assert.notDeepEqual(coachManifest.icons, clientManifest.icons);
  assert.match(adminScript, /const coachLoginUrl = "coach-login\.html/);
  assert.match(workoutScript, /const coachWorkoutLoginUrl = "coach-login\.html/);
});

test("coach app remains connected to the shared Supabase client", () => {
  assert.match(coachLogin, /js\/supabase-config\.js/);
  assert.match(coachLogin, /js\/auth-session\.js/);
  assert.match(coachLogin, /js\/client-portal\.js/);
  assert.match(coachLogin, /Connected to GRUNTR/);
});
