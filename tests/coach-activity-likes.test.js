const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const root = path.resolve(__dirname, "..");
const notificationsSource = fs.readFileSync(path.join(root, "js/web-notifications.js"), "utf8");
const migration = fs.readFileSync(path.join(root, "supabase/migrations/20261003172116_coach_activity_likes.sql"), "utf8");
const compatibilityMigration = fs.readFileSync(path.join(root, "supabase/migrations/20261005154941_fix_deployed_coach_activity_likes.sql"), "utf8");
const propsMigration = fs.readFileSync(path.join(root, "supabase/migrations/20261005160628_rename_coach_reactions_to_props.sql"), "utf8");
const coach = fs.readFileSync(path.join(root, "coach-admin.html"), "utf8");
const client = fs.readFileSync(path.join(root, "client-dashboard.html"), "utf8");
const portal = fs.readFileSync(path.join(root, "js/client-portal.js"), "utf8");
const styles = fs.readFileSync(path.join(root, "css/style.css"), "utf8");
const modernPush = fs.readFileSync(path.join(root, "supabase/functions/send-web-push/index.ts"), "utf8");

function element(tag = "div") {
  const classes = new Set();
  return {
    tag,
    children: [],
    dataset: {},
    hidden: false,
    disabled: false,
    textContent: "",
    className: "",
    classList: { toggle(name, enabled) { if (enabled) classes.add(name); else classes.delete(name); } },
    addEventListener(name, callback) { this[name] = callback; },
    append(...children) { this.children.push(...children); },
    replaceChildren(...children) { this.children = children; },
    setAttribute(name, value) { this[name] = value; },
    getAttribute(name) { return this[name]; }
  };
}

function coachHarness({ deployedBackend = false, noticeOverrides = {}, controllerOptions = {} } = {}) {
  const list = element("ol");
  const empty = element("p");
  const badge = element("span");
  const markAll = element("button");
  const status = element("p");
  const settingsStatus = element("p");
  const unreadSummary = element("strong");
  const workoutSummary = element("strong");
  const checkInSummary = element("strong");
  const selectors = new Map([
    ["[data-web-notification-list]", list],
    ["[data-web-notification-empty]", empty],
    ["[data-web-notification-unread]", badge],
    ["[data-web-notification-mark-all]", markAll],
    ["[data-web-notification-status]", status],
    ["[data-web-notification-settings-status]", settingsStatus],
    ['[data-web-notification-summary="unread"]', unreadSummary],
    ['[data-web-notification-summary="workouts"]', workoutSummary],
    ['[data-web-notification-summary="checkins"]', checkInSummary]
  ]);
  const listeners = new Map();
  const rootElement = element("section");
  rootElement.querySelector = (selector) => selectors.get(selector) || null;
  rootElement.querySelectorAll = () => [];
  rootElement.addEventListener = (type, listener) => listeners.set(type, listener);
  rootElement.removeEventListener = () => {};
  const notice = {
    id: "notice-1",
    recipient_role: "coach",
    kind: "workout_completed",
    title: "A client completed a workout",
    body: "Open the log.",
    action_url: "/coach-admin.html?tab=logs",
    metadata: { client_email: "client@example.com" },
    created_at: "2026-10-03T12:00:00Z",
    read_at: null,
    ...noticeOverrides,
    metadata: { client_email: "client@example.com", ...(noticeOverrides.metadata || {}) }
  };
  const rpcCalls = [];
  const selectCalls = [];
  const supabaseClient = {
    rpc: async (name, args) => {
      rpcCalls.push({ name, args });
      if (name === "coach_activity_feed") {
        return { data: [{ ...notice, can_like: true, liked: false }], error: null };
      }
      return { data: [{ liked: true, reaction_id: "reaction-1" }], error: null };
    },
    from(table) {
      const query = {
        select(columns) { selectCalls.push({ table, columns }); return this; },
        eq() { return this; },
        order() { return this; },
        in() { return Promise.resolve({ data: [], error: null }); },
        maybeSingle() {
          if (table === "client_notification_preferences" && deployedBackend) {
            return Promise.resolve({ data: null, error: { code: "PGRST204" } });
          }
          if (table === "fwb_notification_settings") {
            return Promise.resolve({ data: { user_id: "coach-1", push_enabled: false, categories: {} }, error: null });
          }
          assert.equal(table, "client_notification_preferences");
          return Promise.resolve({ data: { user_id: "coach-1", push_enabled: false }, error: null });
        },
        single() {
          assert.equal(table, "client_notification_preferences");
          return Promise.resolve({ data: { user_id: "coach-1", push_enabled: false }, error: null });
        },
        limit() {
          assert.equal(table, "client_notifications");
          return Promise.resolve({ data: [notice], error: null });
        }
      };
      assert.ok(["client_notification_preferences", "fwb_notification_settings", "client_notifications", "coach_activity_likes"].includes(table));
      return query;
    }
  };
  const document = {
    visibilityState: "visible",
    createElement: (tag) => element(tag),
    addEventListener() {},
    removeEventListener() {}
  };
  const sandbox = { window: { document, navigator: {}, location: { origin: "https://fitness.test" }, URL,
    addEventListener() {}, removeEventListener() {}, atob: (value) => Buffer.from(value, "base64").toString("binary") },
  URL, Intl, Uint8Array, Buffer };
  vm.runInNewContext(notificationsSource, sandbox);
  const controller = sandbox.window.FWBWebNotifications.createController({
    supabaseClient, user: { id: "coach-1" }, role: "coach", root: rootElement, ...controllerOptions
  });
  return { controller, list, status, settingsStatus, listeners, rpcCalls, selectCalls, unreadSummary, workoutSummary, checkInSummary };
}

test("coach activity likes are source-bound, account-scoped, and notify the client", () => {
  assert.match(migration, /create table public\.coach_activity_likes/);
  assert.match(migration, /source_notification_id uuid not null references public\.client_notifications\(id\)/);
  assert.match(migration, /unique \(coach_user_id, source_notification_id\)/);
  assert.match(migration, /notification\.user_id = actor_id[\s\S]*notification\.recipient_role = 'coach'/);
  assert.match(migration, /notification\.kind in \('workout_completed', 'check_in_submitted', 'achievement'\)/);
  assert.match(migration, /target_user_id := private\.fwb_notification_user_id\(target_email\)/);
  assert.match(migration, /if actor_id is null or not coalesce\(public\.is_coach_admin\(\), false\)/);
  assert.match(migration, /revoke all on function public\.toggle_client_activity_like\(uuid\) from public, anon/);
  assert.match(migration, /'coach_reaction'/);
  assert.match(migration, /Benjamin liked your workout/);
});

test("new badges become durable coach activity without trusting another account", () => {
  assert.match(migration, /create table public\.client_achievement_events/);
  assert.match(migration, /\(select auth\.uid\(\)\) = user_id/);
  assert.match(migration, /client_email = lower\(btrim\(coalesce\(\(select auth\.jwt\(\)\) ->> 'email'/);
  assert.match(migration, /create trigger fwb_achievement_event_notifications/);
  assert.match(portal, /recordClientAchievementEvents\(celebration\?\.events\)/);
  assert.match(portal, /from\("client_achievement_events"\)\.insert\(badge\)/);
  assert.match(portal, /error\.code \|\| ""\) !== "23505"/);
});

test("coach inbox presents an accessible like control and persists the toggle", async () => {
  const harness = coachHarness();
  assert.equal(await harness.controller.init(), true);
  const firstItem = harness.list.children[0];
  const notificationLink = firstItem.children[0];
  const header = notificationLink.children.find((child) => child.className === "coach-activity-entry-head");
  const [typeIcon, author, date] = header.children;
  const likeButton = firstItem.children[1].children.find((child) => child.dataset.webNotificationLike);
  assert.equal(firstItem.dataset.webNotificationKind, "workout_completed");
  assert.equal(typeIcon.dataset.webNotificationIcon, "workout");
  assert.match(typeIcon.innerHTML, /<rect x="6" y="4"/);
  assert.equal(typeIcon["aria-hidden"], "true");
  assert.equal(author.textContent, "A client");
  assert.equal(date.tag, "time");
  assert.notEqual(date["aria-label"], date.textContent);
  assert.equal(notificationLink.children.find((child) => child.className === "coach-activity-entry-detail").textContent, "Open the log.");
  assert.equal(notificationLink.children.some((child) => child.className === "coach-activity-workout-metrics"), false);
  assert.equal(harness.unreadSummary.textContent, "1");
  assert.equal(harness.workoutSummary.textContent, "1");
  assert.equal(harness.checkInSummary.textContent, "0");
  assert.ok(likeButton);
  assert.equal(likeButton.children[0].className, "web-notification-like-icon");
  assert.equal(likeButton.children[0]["aria-hidden"], "true");
  assert.match(likeButton.children[0].innerHTML, /<svg.*coach-feed-actions\.svg#props/);
  assert.equal(likeButton.children.length, 1);
  assert.equal(likeButton.title, "Give props");
  assert.equal(likeButton["aria-pressed"], "false");
  assert.equal(likeButton["aria-label"], "Give props for this client update");

  await harness.listeners.get("click")({
    preventDefault() {},
    target: { closest: (selector) => selector === "[data-web-notification-like]" ? likeButton : null }
  });

  assert.equal(harness.rpcCalls.length, 1);
  assert.equal(harness.rpcCalls[0].name, "toggle_client_activity_like");
  assert.equal(harness.rpcCalls[0].args.p_notification_id, "notice-1");
  const updatedButton = harness.list.children[0].children[1].children.find((child) => child.dataset.webNotificationLike);
  assert.equal(updatedButton["aria-pressed"], "true");
  assert.equal(updatedButton.title, "Remove props");
  assert.match(harness.status.textContent, /Client notified/);
});

test("coach Feed shows clean web-generated names without merging sessions or changing saved titles", async () => {
  const { controller, list } = coachHarness({
    noticeOverrides: { metadata: { session_id: "first-session" } },
    controllerOptions: { coachWorkoutLogsUrl: () => "/coach-admin.html?tab=logs" }
  });
  assert.equal(await controller.init(), true);
  const first = Object.freeze({
    workout_title: "Custom workout · Lower Body A · 1797457946088-abcd1234",
    client_email: "client@example.com", client_name: "Sample Athlete", session_id: "first-session",
    exercise_count: 7, set_count: 25, completed_at: "2026-10-03T11:00:00Z"
  });
  controller.setCoachWorkouts([
    first,
    { ...first, session_id: "second-session", workout_title: "Custom workout · Lower Body A · 1797457946090-efgh5678" },
    { ...first, session_id: "third-session", workout_title: "Phase 2 · Leg Day - 8" }
  ]);
  const links = list.children.map((item) => item.children[0]);
  const names = links.map((link) => link.children.find((child) =>
    child.className === "coach-activity-workout-heading").children[0].textContent);
  assert.deepEqual(names, ["Lower Body A", "Lower Body A", "Phase 2 · Leg Day - 8"]);
  const metrics = links[0].children.find((child) => child.className === "coach-activity-workout-metrics");
  assert.deepEqual(metrics.children.map((metric) => metric.children[1].textContent), ["7", "25"]);
  assert.equal(first.workout_title, "Custom workout · Lower Body A · 1797457946088-abcd1234");
});

test("browser-alert guidance stays in Settings, leaving Activity clear", async () => {
  const { controller, status, settingsStatus } = coachHarness();
  assert.equal(await controller.init(), true);
  assert.equal(status.textContent, "");
  assert.match(settingsStatus.textContent, /alert|notifications/i);
});

test("deployed notification fallback keeps activity metadata and like controls", async () => {
  const harness = coachHarness({ deployedBackend: true });
  assert.equal(await harness.controller.init(), true);

  assert.ok(harness.rpcCalls.some(({ name }) => name === "coach_activity_feed"));
  assert.equal(harness.selectCalls.some(({ table }) => table === "client_notifications"), false);

  const firstItem = harness.list.children[0];
  const likeButton = firstItem.children[1].children.find((child) => child.dataset.webNotificationLike);
  assert.ok(likeButton);
  assert.match(likeButton.children[0].innerHTML, /<svg/);
  assert.equal(likeButton.title, "Give props");
});

test("Comment opens a private notification composer only for a resolved client", async () => {
  const client = { id: "program-1", client_email: "client@example.com" };
  const opened = [];
  let eligible = true;
  const harness = coachHarness({ controllerOptions: {
    coachActivityCommentClient: (notice, url) => {
      assert.equal(notice.id, "notice-1");
      assert.equal(url, "/coach-admin.html?tab=logs");
      return eligible ? client : null;
    },
    openCoachActivityComment: (...args) => opened.push(args)
  } });
  await harness.controller.init();
  const [props, comment] = harness.list.children[0].children[1].children;
  assert.equal(props.title, "Give props");
  assert.equal(comment.children.length, 1);
  assert.match(comment.children[0].innerHTML, /coach-feed-actions\.svg#comment/);
  assert.equal(comment["aria-label"], "Comment privately");
  assert.equal(opened.length, 0);
  comment.click();
  assert.equal(opened[0][0], client);
  assert.equal(opened[0][1].notificationId, "notice-1");
  assert.equal(opened[0][1].workoutLogId, null);
  assert.match(opened[0][1].context, /^A client completed a workout · /);
  assert.equal(opened[0][2], comment);
  eligible = false;
  await harness.controller.refresh();
  assert.equal(harness.list.children[0].children[1].children.length, 1);
});

test("coach activity cards distinguish challenges from workouts and check-ins", async () => {
  const challengeHarness = coachHarness({
    noticeOverrides: {
      kind: "achievement",
      title: "A client completed a daily challenge",
      body: "Mobility challenge complete."
    }
  });
  assert.equal(await challengeHarness.controller.init(), true);
  const challengeIcon = challengeHarness.list.children[0].children[0].children[0].children[0];
  assert.equal(challengeIcon.dataset.webNotificationIcon, "challenge");
  assert.match(challengeIcon.innerHTML, /M8 4h8/);

  const checkInHarness = coachHarness({
    noticeOverrides: {
      kind: "check_in_submitted",
      title: "A client checked in at the gym",
      metadata: { activity_type: "gym_checkin" }
    }
  });
  assert.equal(await checkInHarness.controller.init(), true);
  const checkInLink = checkInHarness.list.children[0].children[0];
  const [checkInHeader, checkInSummary] = checkInLink.children;
  const [checkInIcon, checkInAuthor] = checkInHeader.children;
  assert.equal(checkInIcon.dataset.webNotificationIcon, "checkin");
  assert.match(checkInIcon.innerHTML, /M6 7v10/);
  assert.equal(checkInAuthor.textContent, "A client");
  assert.equal(checkInSummary.textContent, "Checked in at the gym");
});

test("production compatibility feed resolves legacy activity without exposing arbitrary recipients", () => {
  assert.match(compatibilityMigration, /create or replace function public\.coach_activity_feed\(\)/);
  assert.match(compatibilityMigration, /notice\.user_id = actor_id/);
  assert.match(compatibilityMigration, /if actor_id is null or not coalesce\(public\.is_coach_admin\(\), false\)/);
  assert.match(compatibilityMigration, /to_jsonb\(p_notice\)/);
  assert.match(compatibilityMigration, /web_dedupe_key/);
  assert.match(compatibilityMigration, /web_url/);
  assert.match(compatibilityMigration, /revoke all on function public\.coach_activity_feed\(\) from public, anon/);
  assert.match(compatibilityMigration, /notification\.id = p_notification_id[\s\S]*notification\.user_id = actor_id/);
  assert.match(compatibilityMigration, /web_category, web_url, web_dedupe_key/);
});

test("customer-facing reaction copy uses props without renaming stable database identifiers", () => {
  assert.match(propsMigration, /Benjamin gave you props for your workout/);
  assert.match(notificationsSource, /Give props for this client update/);
  assert.match(notificationsSource, /likeIcon\.innerHTML = '<svg/);
  assert.match(notificationsSource, /likeButton\.title = liked \? "Remove props" : "Give props"/);
  assert.doesNotMatch(notificationsSource, /Like this client update|♥ Liked|Client notified that you liked/);
  assert.match(client, /Coach replies, props \+ form reviews/);
});

test("shared branding exposes activity likes on responsive web surfaces", () => {
  assert.match(coach, /Recent activity/);
  assert.match(coach, /data-web-notification-preference="client_achievements"/);
  assert.match(coach, /web-notifications\.js\?v=coach-activity-likes-5/);
  assert.match(client, /Coach replies, props \+ form reviews/);
  assert.match(client, /web-notifications\.js\?v=coach-activity-likes-5/);
  assert.match(styles, /\.web-notification-like\s*\{[\s\S]*?min-height:\s*44px/);
  assert.match(styles, /@media \(max-width: 600px\)[\s\S]*?\.web-notification-item\s*\{[\s\S]*?grid-template-columns:\s*minmax\(0, 1fr\)/);
  assert.match(modernPush, /coach_reaction:\s*"coach_replies"/);
  assert.match(modernPush, /achievement:\s*"client_achievements"/);
  assert.match(modernPush, /adminClient\.rpc\("fwb_push_config"\)/);
  assert.match(modernPush, /pushConfig\?\.fwb_vapid_public/);
});
