const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const projectRoot = path.resolve(__dirname, "..");
const adminHtml = fs.readFileSync(path.join(projectRoot, "coach-admin.html"), "utf8");
const adminSource = fs.readFileSync(path.join(projectRoot, "js/coach-admin.js"), "utf8");
const styleSource = fs.readFileSync(path.join(projectRoot, "css/style.css"), "utf8");
const workspaceStyles = fs.readFileSync(path.join(projectRoot, "css/coach-workspace.css"), "utf8");

test("puts Home first in the coach admin sidebar", () => {
  const navigationStart = adminHtml.indexOf('id="coach-admin-sidebar-nav"');
  const home = adminHtml.indexOf('data-admin-tab="home"', navigationStart);
  const clients = adminHtml.indexOf('data-admin-tab="clients"', navigationStart);
  const sessionLogger = adminHtml.indexOf('href="coach-workout-log.html"', navigationStart);

  assert.ok(navigationStart >= 0);
  assert.ok(home > navigationStart);
  assert.ok(home < clients);
  assert.ok(clients < sessionLogger);
  assert.ok(sessionLogger > navigationStart);
  assert.doesNotMatch(adminHtml, /href="coach-workout-log\.html"[^>]*target="_blank"/);
});

test("coach admin sidebar can collapse and remembers the preference", () => {
  assert.match(adminHtml, /data-admin-sidebar-toggle/);
  assert.match(adminSource, /coachAdminSidebarStorageKey/);
  assert.match(adminSource, /classList\.toggle\("is-sidebar-collapsed", isCollapsed\)/);
  assert.match(adminSource, /localStorage\.setItem\(coachAdminSidebarStorageKey/);
  assert.match(styleSource, /\.coach-admin-page \.admin-workspace\.is-sidebar-collapsed\s*\{[^}]*grid-template-columns:\s*78px minmax\(0, 1fr\)/s);
});

test("coach admin navigation becomes a fixed non-scrolling bottom dock on smaller screens", () => {
  assert.match(adminSource, /matchMedia\("\(max-width: 900px\)"\)/);
  assert.match(styleSource, /@media \(max-width: 900px\)[\s\S]*?body\.coach-admin-page\s*\{[^}]*--coach-mobile-dock-height:\s*90px[^}]*padding-bottom:\s*calc\(var\(--coach-mobile-dock-height\) \+ env\(safe-area-inset-bottom\) \+ 24px\)/s);
  assert.match(styleSource, /@media \(max-width: 900px\)[\s\S]*?\.coach-admin-sidebar\s*\{[\s\S]*?position:\s*fixed[\s\S]*?inset:\s*auto 0 0[\s\S]*?width:\s*100%[\s\S]*?border-radius:\s*0/);
  assert.match(styleSource, /@media \(max-width: 900px\)[\s\S]*?\.coach-admin-sidebar\s*\{[\s\S]*?background:\s*rgba\(247, 248, 245, \.64\)[\s\S]*?backdrop-filter:\s*blur\(20px\) saturate\(175%\)/);
  assert.match(styleSource, /@media \(max-width: 900px\)[\s\S]*?\.coach-admin-page \.admin-tabs\s*\{[\s\S]*?display:\s*flex[\s\S]*?overflow-x:\s*hidden[\s\S]*?touch-action:\s*manipulation/);
  assert.match(styleSource, /\.coach-admin-page \.admin-tabs::-webkit-scrollbar\s*\{[^}]*display:\s*none/s);
  assert.match(styleSource, /html:has\(> body\.coach-admin-page\)\s*\{[^}]*overflow-x:\s*clip[^}]*overscroll-behavior-y:\s*none/s);
});

test("collapsed sidebar controls retain accessible names and navigation state semantics", () => {
  const navStart = adminHtml.indexOf('id="coach-admin-sidebar-nav"');
  const navEnd = adminHtml.indexOf("</nav>", navStart);
  const navMarkup = adminHtml.slice(navStart, navEnd);

  assert.doesNotMatch(navMarkup, /aria-selected=/);
  assert.match(navMarkup, /data-admin-tab="home"[^>]*aria-label="Home"/);
  assert.match(navMarkup, /data-admin-tab="clients"[^>]*aria-label="Clients"/);
  assert.match(navMarkup, /data-admin-tab="home"[^>]*aria-label="Home"[^>]*aria-current="page"/);
  assert.doesNotMatch(navMarkup, /data-admin-tab="(?:profile|program|workouts|nutrition|progress|notes|logs|sessions)"/);
  assert.match(adminSource, /button\.setAttribute\("aria-current", "page"\)/);
  assert.match(adminSource, /button\.removeAttribute\("aria-current"\)/);
});

test("mobile coach tabs use client-style icons, labels, and selected state", () => {
  const navStart = adminHtml.indexOf('id="coach-admin-sidebar-nav"');
  const navEnd = adminHtml.indexOf("</nav>", navStart);
  const navMarkup = adminHtml.slice(navStart, navEnd);

  const ownerToolsMarkup = navMarkup.match(/<a[^>]+admin-tab-owner-tools[\s\S]*?<\/a>/)?.[0];
  assert.match(ownerToolsMarkup || "", /href="\/gruntr-admin\.html"[^>]*aria-label="GRUNTR Admin"/);
  assert.match(ownerToolsMarkup, /src="\/images\/gruntr\/wave-barbell-light\/icon-32\.png\?v=wave-barbell-1"/);
  assert.match(navMarkup, /Coaching<\/p>[\s\S]*?data-admin-tab="home"[\s\S]*?Updates<\/p>[\s\S]*?data-admin-tab="notifications"[\s\S]*?Owner tools<\/p>[\s\S]*?href="\/gruntr-admin\.html\?tab=trainers"[\s\S]*?admin-tab-owner-tools/);
  assert.equal((navMarkup.replace(ownerToolsMarkup, "").match(/<svg class="admin-nav-icon/g) || []).length, 9);
  assert.match(navMarkup, /data-admin-tab="inbox"[^>]*aria-label="Inbox"/);
  assert.doesNotMatch(navMarkup, /<span class="admin-nav-icon"[^>]*>(?:SL|CL|PR|PG|WO|EX|AL|FD|PS|NT|LG|SE)<\/span>/);
  assert.match(styleSource, /\.coach-admin-page \.admin-tab\.is-active \.admin-nav-icon\s*\{[\s\S]*?background:\s*var\(--lime\)[\s\S]*?border-radius:\s*13px[\s\S]*?box-shadow:\s*none[\s\S]*?transform:\s*none/);
  assert.match(styleSource, /\.coach-admin-page \.admin-tab\.is-active::after\s*\{[^}]*background:\s*var\(--lime\)[^}]*box-shadow:\s*none/s);
  assert.match(styleSource, /\.coach-admin-page \.admin-tab\.is-active \.admin-nav-label\s*\{[^}]*color:\s*#344000[^}]*font-weight:\s*900[^}]*text-shadow:\s*none/s);
  assert.match(styleSource, /\.coach-admin-page \.admin-workspace\.is-sidebar-collapsed \.admin-nav-label,[\s\S]*?display:\s*block/);
});

test("coach desktop sidebar uses the client rail measurements", () => {
  assert.match(styleSource, /\.coach-admin-page \.admin-workspace\s*\{[^}]*grid-template-columns:\s*240px minmax\(0, 1fr\)[^}]*gap:\s*24px/s);
  assert.match(styleSource, /\.coach-admin-sidebar\s*\{[^}]*top:\s*88px[^}]*max-height:\s*calc\(100dvh - 104px\)/s);
  assert.match(styleSource, /\.coach-admin-page \.admin-tabs\s*\{[^}]*gap:\s*5px/s);
});

test("coach mobile dock uses the same final surface and compact breakpoint as the client dock", () => {
  assert.match(styleSource, /\.coach-admin-sidebar\s*\{[\s\S]*?z-index:\s*1000[\s\S]*?box-shadow:\s*0 -10px 30px rgba\(20, 24, 20, \.08\)/);
  assert.match(styleSource, /@media \(max-width: 420px\)\s*\{[\s\S]*?body\.coach-admin-page\s*\{[^}]*--coach-mobile-dock-height:\s*88px/);
  assert.match(styleSource, /@media \(max-width: 420px\)[\s\S]*?\.coach-admin-page \.admin-nav-icon,[\s\S]*?width:\s*30px[^}]*height:\s*30px[^}]*padding:\s*2px/s);
});

test("Session Logger has a distinct tool accent in the desktop navigation", () => {
  const sessionStyle = workspaceStyles.match(/\.admin-tabs \.admin-tab-session-logger\s*\{([^}]*)\}/)?.[1] || "";
  assert.match(sessionStyle, /background:\s*var\(--secondary-surface\)/);
  assert.match(sessionStyle, /border-color:\s*var\(--secondary-border\)/);
});

test("selected client summary reserves readable identity space beside its actions", () => {
  assert.match(styleSource, /\.selected-client-panel\s*\{[^}]*grid-template-columns:\s*minmax\(280px, \.8fr\) minmax\(420px, 1\.2fr\)[^}]*grid-template-areas:\s*"identity actions"\s*"meta actions"\s*"tools tools"/s);
  assert.match(styleSource, /\.selected-client-copy\s*\{[^}]*grid-area:\s*identity[^}]*min-width:\s*0/s);
  assert.match(styleSource, /\.selected-client-copy h2\s*\{[^}]*overflow-wrap:\s*normal[^}]*word-break:\s*normal/s);
  assert.match(styleSource, /@media \(max-width: 1180px\)[\s\S]*?\.selected-client-panel\s*\{[^}]*grid-template-columns:\s*1fr[^}]*grid-template-areas:\s*"identity"\s*"meta"\s*"tools"\s*"actions"/s);
});

test("desktop navigation stays light and keeps client tools only in the selected-client hub", () => {
  assert.match(styleSource, /\.coach-admin-sidebar\s*\{[^}]*background:\s*rgba\(247, 248, 245, \.96\)/s);
  assert.match(styleSource, /\.coach-admin-page \.admin-tab\s*\{[^}]*color:\s*#555a52[^}]*background:\s*transparent/s);
  const navStart = adminHtml.indexOf('id="coach-admin-sidebar-nav"');
  const navEnd = adminHtml.indexOf("</nav>", navStart);
  const navMarkup = adminHtml.slice(navStart, navEnd);
  assert.doesNotMatch(navMarkup, /data-admin-tab="(?:profile|program|workouts|nutrition|progress|notes|logs|sessions)"/);
  for (const destination of ["overview", "training", "training-history", "progress", "sessions", "nutrition", "notes", "profile"]) {
    assert.match(adminHtml, new RegExp(`data-client-mobile-destination="${destination}"`));
  }
  assert.match(styleSource, /\.coach-admin-page \.admin-workspace:not\(\[data-active-tab="clients"\]\) \.admin-client-list\s*\{[^}]*display:\s*none/s);
  assert.match(adminSource, /destination === menuTab/);
});

test("mobile dock exposes workout logging and sessions and moves owner tools into More", () => {
  const navStart = adminHtml.indexOf('id="coach-admin-sidebar-nav"');
  const dock = adminHtml.slice(navStart, adminHtml.indexOf("</nav>", navStart));
  assert.match(dock, /data-admin-tab="home"[\s\S]*?data-admin-tab="clients"[\s\S]*?href="coach-workout-log\.html" aria-label="Log workout"[\s\S]*?data-admin-tab="session-counts"[\s\S]*?data-admin-tab="notifications"[\s\S]*?data-coach-mobile-more-open/);
  assert.match(workspaceStyles, /@media \(max-width: 900px\)[\s\S]*?\.admin-tabs \.admin-tab-owner-tools,\s*[^{}]*\.admin-tabs \.admin-tab-trainers,\s*[^{}]*\.admin-tabs \.admin-tab-exercise-library,\s*[^{}]*\.admin-tabs \.admin-tab\[data-admin-tab="inbox"\]\s*\{[^}]*display: none !important/);
  assert.match(workspaceStyles, /@media \(max-width: 900px\)[\s\S]*?\.admin-tabs \.admin-tab-mobile-more\s*\{[^}]*display: flex !important/);
  const tools = adminHtml.slice(adminHtml.indexOf('data-coach-mobile-more-dialog'), adminHtml.indexOf("</dialog>"));
  for (const file of ["/gruntr-admin.html?tab=trainers", "/gruntr-admin.html", "coach-community-wall.html"]) {
    assert.ok(tools.includes(`href="${file}"`));
  }
  assert.match(tools, /href="coach-exercise-library\.html\?v=coach-workspace-2"[\s\S]*?Exercise Library/);
  assert.match(tools, /data-admin-tab="inbox" data-coach-mobile-inbox[\s\S]*?data-coach-message-unread/);
  assert.match(adminSource, /querySelector\("\[data-coach-mobile-inbox\]"\)\?\.addEventListener\("click", \(\) => \{\s*closeMoreDialog\(\{ restoreFocus: false \}\)/);
  assert.match(tools, /data-coach-mobile-settings/);
});

test("mobile Home keeps a compact Settings shortcut and moves the unread badge to Activity", () => {
  assert.match(adminHtml, /data-coach-home-settings/);
  assert.match(adminHtml, /aria-label="Open coach settings"/);
  assert.match(styleSource, /@media \(max-width: 900px\)[\s\S]*?\.coach-home-notification-button\s*\{[^}]*width:\s*44px[^}]*height:\s*44px[^}]*padding:\s*0[^}]*border-radius:\s*50%/s);
  assert.match(styleSource, /\.coach-home-notification-button > span:not\(\.admin-nav-unread-count\)\s*\{[^}]*display:\s*none/s);
  assert.match(adminHtml, /data-admin-tab="notifications"[\s\S]*?data-web-notification-unread[^>]*>[\s\S]*?<\/button>/);
});

test("mobile Clients becomes the selector and selected-client tool hub", () => {
  for (const destination of ["overview", "training", "training-history", "progress", "sessions", "nutrition", "notes", "profile"]) {
    assert.match(adminHtml, new RegExp(`data-client-mobile-destination="${destination}"`));
  }
  assert.match(adminSource, /setAdminTab\(useMobileClientHub \? "clients" : "overview"\)/);
  assert.match(adminSource, /workspace\.dataset\.activeTab = nextTab/);
  assert.match(styleSource, /\.admin-workspace:not\(\[data-active-tab="clients"\]\) \.admin-client-list\s*\{[^}]*display:\s*none/s);
  assert.match(styleSource, /\.selected-client-mobile-menu\s*\{[^}]*grid-area:\s*tools[^}]*display:\s*grid !important/s);
});

test("client tools group Program, Workouts and Logs under Training with an Overview first", () => {
  const menu = adminHtml.slice(adminHtml.indexOf('class="selected-client-mobile-menu"'), adminHtml.indexOf("</nav>", adminHtml.indexOf('class="selected-client-mobile-menu"')));
  const order = [...menu.matchAll(/data-client-mobile-destination="([^"]+)"/g)].map((match) => match[1]);
  assert.deepEqual(order, ["overview", "training", "progress", "sessions", "nutrition", "notes", "profile"]);
  assert.match(adminHtml, /data-admin-panel="overview"/);
  assert.match(adminHtml, /data-admin-panel="training-nav"[\s\S]*?data-client-mobile-destination="training">Plan[\s\S]*?data-client-mobile-destination="training-history">History/);
  assert.match(adminSource, /training: \["training-nav", "program", "workouts"\]/);
  assert.match(adminSource, /"training-history": \["training-nav", "logs"\]/);
});
