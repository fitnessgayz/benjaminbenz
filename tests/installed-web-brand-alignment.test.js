const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const root = path.resolve(__dirname, "..");
const read = (file) => fs.readFileSync(path.join(root, file), "utf8");

test("installed apps keep distinct product identities and useful launch shortcuts", () => {
  const client = JSON.parse(read("client.webmanifest"));
  const coach = JSON.parse(read("coach.webmanifest"));

  assert.equal(client.name, "GRUNTR");
  assert.equal(coach.name, "GRUNTR Coach");
  assert.notEqual(client.id, coach.id);
  assert.notEqual(client.start_url, coach.start_url);
  assert.equal(client.background_color, "#19191b");
  assert.equal(coach.background_color, "#f4f8ff");
  assert.equal(client.theme_color, "#19191b");
  assert.equal(coach.theme_color, "#f4f8ff");
  assert.ok(client.shortcuts.length >= 3);
  assert.ok(coach.shortcuts.length >= 3);
});

test("auth, support, and privacy surfaces preserve install-to-launch identity", () => {
  const clientPages = [
    "client-login.html",
    "client-signup.html",
    "client-invite.html",
    "fwb-training-support.html",
    "fwb-training-privacy.html",
  ];
  const coachPages = [
    "coach-login.html",
    "coach-admin.html",
    "coach-workout-log.html",
    "coach-exercise-library.html",
    "fwb-coach-support.html",
    "fwb-coach-privacy.html",
  ];

  for (const file of clientPages) {
    const html = read(file);
    assert.match(html, /rel="manifest" href="\/client\.webmanifest\?v=charcoal-2"/);
    assert.match(html, /rel="apple-touch-icon"[^>]*href="\/images\/gruntr\/wave-barbell-dark\/icon-180\.png\?v=wave-barbell-1"/);
    assert.match(html, /apple-mobile-web-app-title" content="GRUNTR"/);
    assert.match(html, /application-name" content="GRUNTR"/);
    assert.doesNotMatch(html, /user-scalable=no|maximum-scale=1/);
  }

  for (const file of coachPages) {
    const html = read(file);
    assert.match(html, /rel="manifest" href="\/coach\.webmanifest\?v=wave-barbell-1&amp;blue-gold=1"/);
    assert.match(html, /apple-mobile-web-app-title" content="GRUNTR Coach"/);
    assert.match(html, /application-name" content="GRUNTR Coach"/);
    assert.doesNotMatch(html, /user-scalable=no|maximum-scale=1/);
  }
});

test("shared app styles use the approved palette beneath the color bridges", () => {
  const css = read("css/fwb-design-system.css");
  for (const [token, value] of Object.entries({
    "brand-primary": "#ffd400",
    ink: "#F2F0E8",
    "ink-deep": "#050806",
    canvas: "#050806",
    "surface-soft": "#112219",
    surface: "#0B1811",
    "text-muted": "#A8B9AC",
    border: "#263C2E",
    focus: "#ffd400",
  })) {
    assert.match(css, new RegExp(`--${token}: ${value};`, "i"));
  }
  assert.match(css, /:focus-visible[\s\S]*?var\(--focus\)/);

  const clientLinks = [...read("client-dashboard.html").matchAll(/<link[^>]+rel="stylesheet"[^>]+href="([^"]+)"[^>]*>/g)];
  assert.ok(clientLinks.some((link) => /fwb-design-system\.css\?v=web-app-brand-1/.test(link[1])));
  assert.ok(clientLinks.some((link) => /fwb-dark-theme\.css\?v=deep-forest-10/.test(link[1])));

  const coachLinks = [...read("coach-admin.html").matchAll(/<link[^>]+rel="stylesheet"[^>]+href="([^"]+)"[^>]*>/g)];
  assert.ok(coachLinks.some((link) => /fwb-design-system\.css\?v=web-app-brand-1/.test(link[1])));
  assert.ok(coachLinks.some((link) => /fwb-dark-theme\.css\?v=coach-blue-gold-1/.test(link[1])));
});

test("Coach workspace keeps its independent light and dark palettes", () => {
  const css = read("css/coach-theme.css");
  for (const [token, value] of Object.entries({
    canvas: "#f4f8ff",
    surface: "#fff",
    "secondary-accent": "#075ce8",
    "brand-primary": "#ffb800",
  })) {
    assert.match(css, new RegExp(`--${token}: ${value};`, "i"));
  }
  assert.match(css, /--canvas: #19191b;/i);
  assert.match(read("css/coach-workspace.css"), /background: var\(--canvas\)/);

  for (const file of [
    "coach-login.html",
    "coach-admin.html",
    "coach-workout-log.html",
    "coach-exercise-library.html",
    "coach-community-wall.html",
  ]) {
    assert.match(read(file), /coach-workspace\.css\?v=\d+\b/);
    assert.match(read(file), /coach-theme\.css\?v=blue-gold-1&amp;canvas=2/);
    assert.match(read(file), /theme-color" content="#f4f8ff"/);
  }
});

test("user-facing application copy uses product names instead of admin labels", () => {
  const scripts = `${read("js/client-portal.js")}\n${read("js/coach-admin.js")}`;
  for (const retiredCopy of [
    "Use Coach Admin to make changes",
    "available in the iOS app and Coach Admin",
    "not set up as a coach admin",
    "Open Client View from the coach admin",
    "Coach admin is not connected yet",
    "deleted from coach admin",
  ]) {
    assert.doesNotMatch(scripts, new RegExp(retiredCopy, "i"));
  }
  assert.match(read("client-dashboard.html"), /Help &amp; support[\s\S]*Contact GRUNTR support/);
  assert.match(read("coach-admin.html"), /GRUNTR Coach help and policies/);
});

test("health-support copy accurately describes read and write synchronization", () => {
  const support = read("fwb-training-support.html");
  assert.match(support, /save completed workouts to Apple Health and read selected workout/i);
  assert.doesNotMatch(support, /write-only/i);
  assert.match(support, /Sharing any selected category[\s\S]*?starts off/i);
});
