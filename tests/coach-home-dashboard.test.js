const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const projectRoot = path.resolve(__dirname, "..");
const adminHtml = fs.readFileSync(path.join(projectRoot, "coach-admin.html"), "utf8");
const adminSource = fs.readFileSync(path.join(projectRoot, "js/coach-admin.js"), "utf8");
const styleSource = fs.readFileSync(path.join(projectRoot, "css/style.css"), "utf8");
const workspaceStyles = fs.readFileSync(path.join(projectRoot, "css/coach-workspace.css"), "utf8");

function javascriptFunction(name) {
  const declaration = new RegExp(`(?:async\\s+)?function\\s+${name}\\s*\\(`);
  const match = declaration.exec(adminSource);

  assert.ok(match, `${name} should exist`);
  const start = match.index;
  const remainder = adminSource.slice(start + match[0].length);
  const nextDeclaration = remainder.search(/\n(?:async\s+)?function\s+[A-Za-z0-9_$]+\s*\(/);
  const end = nextDeclaration >= 0 ? start + match[0].length + nextDeclaration : adminSource.length;
  return adminSource.slice(start, end);
}

test("Coach Home remains first in the sidebar and is the default view", () => {
  const navStart = adminHtml.indexOf('id="coach-admin-sidebar-nav"');
  const navEnd = adminHtml.indexOf("</nav>", navStart);
  const navigation = adminHtml.slice(navStart, navEnd);

  assert.ok(navigation.indexOf('data-admin-tab="home"') < navigation.indexOf('href="coach-workout-log.html"'));
  assert.match(navigation, /data-admin-tab="home"[^>]*aria-label="Home"[^>]*aria-current="page"/);
  assert.doesNotMatch(navigation, /data-admin-tab="notifications"[^>]*aria-current="page"/);
  assert.match(adminSource, /get\("tab"\) \|\| "home"/);
  assert.match(adminSource, /coachAdminTabNames\.has\(tabName\) \? tabName : "home"/);
});

test("Home keeps the quick actions and summary while Clients and Sessions own their tools", () => {
  const home = adminHtml.slice(adminHtml.indexOf('data-admin-panel="home"'), adminHtml.indexOf('data-admin-panel="inbox"'));
  const clients = adminHtml.slice(adminHtml.indexOf('data-admin-panel="clients"'), adminHtml.indexOf('data-admin-panel="session-counts"'));
  const sessions = adminHtml.slice(adminHtml.indexOf('data-admin-panel="session-counts"'), adminHtml.indexOf('data-admin-panel="home"'));

  assert.match(home, /data-coach-home-shortcut="workouts"/);
  assert.match(home, /id="new-client-button"/);
  assert.doesNotMatch(home, /<summary>|coach-exercise-library\.html|coach-community-wall\.html|coach-home-destination/);
  assert.match(clients, /<summary>Client follow-ups<\/summary>/);
  const roster = clients.slice(clients.indexOf('id="coach-clients-roster-panel"'), clients.indexOf('id="coach-clients-sessions-panel"'));
  const lowSessions = clients.slice(clients.indexOf('id="coach-clients-sessions-panel"'));
  assert.match(roster, /id="coach-client-roster"/);
  assert.match(lowSessions, /id="coach-home-session-alert-list"/);
  assert.doesNotMatch(roster, /id="coach-home-session-alert-list"/);
  // Accounts no longer need approval: sign-up requests are gone from Home and Clients.
  assert.doesNotMatch(adminHtml, /id="coach-access-request-list"|data-coach-home-shortcut="approvals"|coach-clients-approvals-panel/);
  assert.match(clients, /id="coach-home-session-alert-list"/);
  assert.match(clients, /id="coach-home-inactive-list"/);
  assert.match(sessions, /<summary>Session sheets<\/summary>/);
  assert.match(sessions, /id="coach-home-sheet-list"/);
  assert.match(sessions, /Alex Fitness, B2 Master Session/);
});

test("home summaries come from current programs and bounded workout-log history", () => {
  const loader = javascriptFunction("loadRecentTrainingLogs");
  const renderer = javascriptFunction("renderCoachHome");

  assert.match(loader, /\.from\("client_workout_logs"\)/);
  assert.match(loader, /\.not\("completed_at", "is", null\)/);
  assert.match(loader, /\.order\("completed_at", \{ ascending: false \}\)/);
  assert.match(loader, /\.limit\(1000\)/);
  assert.match(loader, /renderCoachHome\(\)/);
  assert.match(renderer, /activeClientPrograms\(\)/);
  assert.match(renderer, /latestWorkoutByClient\(\)/);
  assert.match(renderer, /daysSinceIsoDate\(workout\.entry_date\)/);
  assert.match(renderer, /workout\.completed_at/);
  assert.match(renderer, /daysSince >= 0 && daysSince < 7/);
  assert.match(renderer, /trustedSheetUrl\(program\.sheet_url\)/);
});

test("Coach Home and Sessions share the active Alex pack and do not show a made-up balance", async () => {
  const nodes = Object.fromEntries(["coach-home-sessions-left", "coach-home-session-total", "balance", "status"].map(key => [key, {}]));
  const panel = { querySelector: selector => nodes[selector.includes("balance") ? "balance" : "status"] };
  let response = { data: null };
  const build = Function("document", "coachSupabase", `
    const coachAlexVerifiedPackSizes = new Map([[5, 100]]);
    let coachAlexHistoryRequest = 0, coachAlexHistoryState = "loading", coachAlexSnapshotAt = null;
    let coachAlexPacks = new Map();
    const formatSessionDate = date => date;
    const coachSessionToday = date => date.toISOString().slice(0, 10);
    function renderCoachAlexPacks(_panel, entries) {
      coachAlexPacks = new Map();
      for (const entry of entries) {
        const rows = coachAlexPacks.get(entry.package_number) || [];
        rows.push(entry); coachAlexPacks.set(entry.package_number, rows);
      }
    }
    ${javascriptFunction("renderCoachAlexSummary")}
    ${javascriptFunction("refreshCoachAlexHistory")}
    return refreshCoachAlexHistory;
  `);
  const refresh = build({ getElementById: id => id === "coach-sessions-alex" ? panel
    : id === "coach-admin-workspace" ? { hidden: false } : nodes[id] },
    { from: table => {
      assert.equal(table, "coach_alex_fitness_history");
      return { select: () => ({ eq: () => ({ maybeSingle: async () => response }) }) };
    } });
  await refresh();
  assert.equal(nodes["coach-home-sessions-left"].textContent, "—");
  assert.match(nodes.status.textContent, /has not been imported/);
  response = { data: { source_read_at: "2026-11-24T19:00:00Z",
    sessions: [...Array(100).fill({ package_number: 4 }), ...Array(65).fill({ package_number: 5 })] } };
  await refresh();
  assert.equal(nodes["coach-home-sessions-left"].textContent, "35");
  assert.equal(nodes.balance.textContent, "Pack 5 · 65/100 used · 35 left");
  assert.match(nodes["coach-home-session-total"].textContent, /Pack 5.*35 left.*Older snapshot 2026-11-24/);
  assert.match(nodes.status.textContent, /Older snapshot 2026-11-24/);
  response = { error: { code: "42501" } };
  await refresh();
  assert.equal(nodes["coach-home-sessions-left"].textContent, "35");
  assert.match(nodes.status.textContent, /Refresh failed/);
  response = { data: { source_read_at: "2026-11-24T19:00:00Z", sessions: [{ package_number: 6 }] } };
  await refresh();
  assert.equal(nodes["coach-home-sessions-left"].textContent, "—");
  assert.match(nodes.balance.textContent, /Pack 6.*capacity unverified/);
  assert.doesNotMatch(adminSource, /alexFitnessMasterSessions/);
  assert.match(javascriptFunction("renderCoachHome"), /renderCoachAlexSummary\(\)/);
  assert.match(javascriptFunction("showAdminWorkspace"), /refreshCoachAlexHistory\(\)/);
  assert.match(adminHtml, /id="coach-home-sessions-left">—/);
  assert.match(adminHtml, /data-coach-alex-balance/);
});

test("home flags empty or low packages and clients inactive for 14 days", () => {
  const alerts = javascriptFunction("coachHomeSessionAlerts");
  const inactive = javascriptFunction("coachHomeInactiveClients");

  assert.match(alerts, /remaining: Math\.max\(0, total - used\)/);
  assert.match(alerts, /entry\.total > 0 && entry\.remaining <= 3/);
  assert.match(inactive, /!entry\.workout \|\| entry\.daysSince === null \|\| entry\.daysSince >= 14/);
});

test("follow-up actions open the selected client's training logs, sessions, or profile", () => {
  const handler = javascriptFunction("handleCoachHomeActions");
  const opener = javascriptFunction("openCoachHomeClientSection");

  assert.match(handler, /data-coach-home-open-logs/);
  assert.match(handler, /data-coach-home-open-sessions/);
  assert.match(handler, /data-coach-home-open-membership/);
  assert.match(handler, /getElementById\("program-editor"\)/);
  assert.match(opener, /fillForm\(program\)/);
  assert.match(opener, /setAdminTab\(tabName\)/);
});

test("relocated tools remain compact on mobile", () => {
  assert.match(workspaceStyles, /\.coach-workspace-disclosure \.coach-home-module\s*\{[^}]*padding:\s*12px 0/s);
  assert.match(styleSource, /@media \(max-width: 480px\)[\s\S]*?\.coach-home-sheet-card\s*\{[^}]*grid-template-columns:\s*1fr/s);
});

test("summary metrics are four keyboard-accessible shortcuts", () => {
  const metrics = adminHtml.slice(adminHtml.indexOf('class="coach-home-metrics"'), adminHtml.indexOf('data-admin-panel="inbox"'));
  for (const destination of ["clients", "workouts", "sessions", "attention"]) {
    assert.match(metrics, new RegExp(`<button[^>]+type="button"[^>]+data-coach-home-shortcut="${destination}"`));
  }
  assert.doesNotMatch(metrics, /<article/);
});

test("summary shortcuts select active clients or open and focus the matching section", () => {
  const calls = [];
  const nodes = {};
  for (const id of ["client-search-input", "coach-home-sheets-title", "coach-home-session-alert-title", "coach-access-requests-title", "coach-home-membership-title"]) {
    const disclosure = { open: false };
    const insideDisclosure = id === "coach-home-sheets-title" || id === "coach-home-membership-title";
    nodes[id] = {
      id,
      value: "Old search",
      closest: (selector) => selector === "details" && insideDisclosure ? disclosure : null,
      focus: () => calls.push(["focus", id, disclosure.open]),
      scrollIntoView: options => calls.push(["scroll", id, options.behavior])
    };
  }
  let reducedMotion = false;
  let hasMembershipRequests = false;
  const api = Function("document", "window", "closeClientSuggestions", "renderClientList", "setAdminTab", "openCoachActivity", `
    let showingArchivedClients = true;
    let clientSearchTerm = "Old search";
    ${javascriptFunction("openCoachHomeShortcut")}
    return {openCoachHomeShortcut, state: () => ({showingArchivedClients, clientSearchTerm})};
  `)(
    {getElementById: id => nodes[id], querySelector: () => hasMembershipRequests},
    {matchMedia: () => ({matches: reducedMotion})},
    () => calls.push(["close"]), () => calls.push(["render"]), (tab, options = {}) => calls.push(["tab", tab, options.clientSection]), () => calls.push(["activity"])
  );
  api.openCoachHomeShortcut("clients");
  assert.deepEqual(api.state(), {showingArchivedClients:false, clientSearchTerm:""});
  assert.equal(nodes["client-search-input"].value, "");
  assert.ok(calls.some(call => call[0] === "tab" && call[1] === "clients"));
  calls.length = 0;
  api.openCoachHomeShortcut("workouts");
  assert.deepEqual(calls, [["activity"]]);
  const cases = [
    ["sessions", "coach-home-sheets-title", "session-counts", undefined, true],
    ["attention", "coach-home-session-alert-title", "clients", "sessions", false],
    ["approvals", "coach-access-requests-title", "clients", "approvals", false]
  ];
  for (const [destination, id, tab, section, expands] of cases) {
    calls.length = 0;
    api.openCoachHomeShortcut(destination);
    assert.deepEqual(calls, [["tab", tab, section], ["focus", id, expands], ["scroll", id, "smooth"]]);
  }
  hasMembershipRequests = true;
  calls.length = 0;
  api.openCoachHomeShortcut("attention");
  assert.deepEqual(calls, [["tab", "clients", "roster"], ["focus", "coach-home-membership-title", true], ["scroll", "coach-home-membership-title", "smooth"]]);
  reducedMotion = true;
  calls.length = 0;
  api.openCoachHomeShortcut("sessions");
  assert.equal(calls.at(-1)[2], "auto");
  calls.length = 0;
  api.openCoachHomeShortcut("unknown");
  assert.equal(calls.length, 0);
});

test("Coach Home exposes the exact photo review count only when the coach can open the queue", async () => {
  const vm = require("node:vm");
  assert.match(adminHtml, /href="\/gruntr-admin\.html\?tab=approvals" data-coach-home-photo-approvals hidden/);
  const photoCount = { dataset: { spotterCount: "pending_photos" }, textContent: "" };
  const shortcut = { hidden: true, querySelector: () => photoCount };
  const status = { hidden: true };
  const summaryMetrics = ["active_profiles", "open_group_reports"].map(spotterCount => ({ dataset: { spotterCount } }));
  const attributes = new Map();
  const summary = {
    hidden: false,
    querySelector: () => status,
    querySelectorAll: () => summaryMetrics,
    getAttribute: name => attributes.get(name),
    setAttribute: (name, value) => attributes.set(name, value),
    removeAttribute: name => attributes.delete(name)
  };
  const workspace = {
    hidden: false,
    querySelector: selector => selector === "[data-coach-spotter-summary]" ? summary : shortcut
  };
  let response = { data: { active_profiles: 10, open_group_reports: 0, pending_photos: 4 } };
  const load = vm.runInNewContext(javascriptFunction("loadCoachSpotterSummary") + "\nloadCoachSpotterSummary", {
    document: { getElementById: () => workspace },
    coachSupabase: { rpc: async () => response }
  });
  await load();
  assert.equal(shortcut.hidden, false);
  assert.equal(photoCount.textContent, "4");

  response.data.pending_photos = 0;
  await load();
  assert.equal(shortcut.hidden, true);

  response = { error: { code: "42501" } };
  shortcut.hidden = false;
  await load();
  assert.equal(shortcut.hidden, true);
  assert.equal(summary.hidden, true);
});

test("Home leads with a Do next queue ordered by urgency", () => {
  const vm = require("node:vm");
  const home = adminHtml.slice(adminHtml.indexOf('data-admin-panel="home"'), adminHtml.indexOf('data-admin-panel="inbox"'));
  assert.match(home, /<h3 id="coach-home-do-next-title" tabindex="-1">Do next<\/h3>/);
  assert.match(home, /id="coach-home-do-next-list"/);

  const context = {
    normalizeEmail: (value) => String(value || "").trim().toLowerCase(),
    formatAdminDate: (value) => `on ${value}`
  };
  vm.runInNewContext(javascriptFunction("coachHomeDoNextItems"), context);
  const client = (name) => ({ client_name: name, client_email: `${name.toLowerCase()}@example.invalid` });
  const items = context.coachHomeDoNextItems({
    inactiveClients: [{ program: client("Ivy"), workout: { entry_date: "2026-11-01" }, daysSince: 20 }],
    pendingMembershipRequests: [{ ...client("Mo"), membership_requested_type: "online_training" }],
    sessionAlerts: [
      { program: client("Lo"), remaining: 2, total: 20 },
      { program: client("Ox"), remaining: 0, total: 10 }
    ]
  });

  assert.deepEqual([...items].map((item) => item.name), ["Ox", "Lo", "Mo", "Ivy"]);
  assert.equal(items[0].attr, "data-coach-home-open-sessions");
  assert.equal(items[2].attr, "data-coach-home-open-membership");
  assert.equal(items[3].attr, "data-coach-home-open-logs");
});
