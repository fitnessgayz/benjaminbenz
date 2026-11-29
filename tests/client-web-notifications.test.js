const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const root = path.resolve(__dirname, "..");
const dashboard = fs.readFileSync(path.join(root, "client-dashboard.html"), "utf8");
const portal = fs.readFileSync(path.join(root, "js/client-portal.js"), "utf8");
const notifications = fs.readFileSync(path.join(root, "js/web-notifications.js"), "utf8");
const worker = fs.readFileSync(path.join(root, "timer-notifications-sw.js"), "utf8");
const styles = fs.readFileSync(path.join(root, "css/style.css"), "utf8");
const notificationMigration = fs.readFileSync(
  path.join(root, "supabase/migrations/20260917124828_add_web_push_notifications.sql"),
  "utf8"
);

function fakeElement() {
  const classes = new Set();
  return {
    children: [],
    dataset: {},
    hidden: false,
    textContent: "",
    classList: {
      toggle(name, enabled) {
        if (enabled) {
          classes.add(name);
        } else {
          classes.delete(name);
        }
      }
    },
    append(...children) {
      this.children.push(...children);
    },
    replaceChildren(...children) {
      this.children = children;
    },
    setAttribute(name, value) {
      this[name] = value;
    }
  };
}

function createClientNotificationHarness({ deferredPreferences = false, permission = null, pushEnabled = false, inboxError = null, missingSubscription = false, deployedSchema = false, recoverSession = false } = {}) {
  const internalBadge = fakeElement();
  const externalBadges = [fakeElement(), fakeElement()];
  const unreadStatus = fakeElement();
  const list = fakeElement();
  const empty = fakeElement();
  const markAll = fakeElement();
  const rows = [{
    id: "notice-1",
    title: "New workout",
    body: "Your coach updated your plan.",
    action_url: "/client-dashboard.html?tab=workouts",
    created_at: "2026-09-17T12:00:00.000Z",
    read_at: null
  }];
  let preferenceProbeCount = 0;
  let sessionRefreshes = 0;
  let deniedPreferences = recoverSession;
  let releasePreferences = () => {};
  const preferenceGate = deferredPreferences
    ? new Promise((resolve) => {
      releasePreferences = resolve;
    })
    : Promise.resolve();
  const preferences = { user_id: "client-1", push_enabled: pushEnabled };
  const enableButton = fakeElement();
  const help = fakeElement();
  const status = fakeElement();
  let subscriptionSaves = 0;
  let subscriptionCreations = 0;
  let permissionRequests = 0;
  const lifecycle = new Map();
  const pushSubscription = { endpoint: "https://push.test/client", toJSON: () => ({ endpoint: "https://push.test/client", keys: { p256dh: "key", auth: "auth" } }) };
  let browserSubscription = missingSubscription ? null : pushSubscription;
  const selectorElements = new Map([
    ["[data-web-notification-enable]", enableButton],
    ["[data-web-notification-help]", help],
    ["[data-web-notification-status]", status],
    ["[data-web-notification-list]", list],
    ["[data-web-notification-empty]", empty],
    ["[data-web-notification-unread]", internalBadge],
    ["[data-web-notification-mark-all]", markAll]
  ]);
  const rootElement = fakeElement();
  rootElement.querySelector = (selector) => selectorElements.get(selector) || null;
  rootElement.querySelectorAll = () => [];
  rootElement.addEventListener = () => {};
  rootElement.removeEventListener = () => {};
  const supabaseClient = {
    auth: {
      getSession: async () => ({ data: { session: { access_token: "test", user: { id: "client-1" } } } }),
      refreshSession: async () => { sessionRefreshes++; return { data: { session: { access_token: "renewed", user: { id: "client-1" } } } }; }
    },
    functions: { invoke: async () => ({ data: { publicKey: "a2V5" }, error: null }) },
    from(table) {
      const query = {
        async upsert() { subscriptionSaves += 1; return { error: null }; },
        update(updates) { Object.assign(preferences, updates); return this; },
        select() {
          return this;
        },
        eq() {
          return this;
        },
        order() {
          return this;
        },
        async maybeSingle() {
          preferenceProbeCount += 1;
          await preferenceGate;
          if (deployedSchema && table === "client_notification_preferences") return { error: { code: "42703" } };
          if (table === "fwb_notification_settings" && deniedPreferences) {
            deniedPreferences = false; return { error: { code: "42501", status: 401 } };
          }
          return { data: preferences, error: null };
        },
        async single() {
          return { data: preferences, error: null };
        },
        async limit() {
          return { data: rows, error: inboxError };
        }
      };
      assert.ok(["client_notification_preferences", "client_notifications", "web_push_subscriptions", "fwb_notification_settings"].includes(table));
      return query;
    }
  };
  const document = { createElement: () => fakeElement(), visibilityState: "visible",
    addEventListener: (type, listener) => lifecycle.set(type, listener),
    removeEventListener: (type) => lifecycle.delete(type) };
  const sandbox = {
    window: {
      document,
      navigator: permission === null ? {} : { serviceWorker: {
        register: async () => registration, ready: Promise.resolve().then(() => registration)
      } },
      isSecureContext: permission !== null,
      ...(permission === null ? {} : { Notification: { permission, requestPermission: async () => { permissionRequests += 1; return "granted"; } }, PushManager: function () {} }),
      addEventListener: (type, listener) => lifecycle.set(type, listener),
      removeEventListener: (type) => lifecycle.delete(type),
      location: { origin: "https://fitness.test" },
      URL,
      atob(value) {
        return Buffer.from(value, "base64").toString("binary");
      }
    },
    URL,
    Intl,
    Uint8Array,
    Buffer
  };
  const registration = { pushManager: {
    getSubscription: async () => browserSubscription,
    subscribe: async () => { subscriptionCreations += 1; browserSubscription = pushSubscription; return pushSubscription; }
  } };
  if (recoverSession) vm.runInNewContext(fs.readFileSync(path.join(root, "js/auth-session.js"), "utf8"), sandbox);
  vm.runInNewContext(notifications, sandbox);
  const controller = sandbox.window.FWBWebNotifications.createController({
    supabaseClient,
    user: { id: "client-1" },
    role: "client",
    root: rootElement,
    unreadBadges: externalBadges,
    unreadStatus
  });

  return {
    controller,
    list,
    badges: [internalBadge, ...externalBadges],
    unreadStatus,
    rows,
    releasePreferences,
    preferenceProbeCount: () => preferenceProbeCount,
    sessionRefreshes: () => sessionRefreshes,
    enableButton, help, status, lifecycle,
    removeSubscription: () => { browserSubscription = null; },
    counts: () => ({ subscriptionSaves, subscriptionCreations, permissionRequests })
  };
}

test("deployed notification preferences reconnect after a rejected session token", async () => {
  const h = createClientNotificationHarness({ deployedSchema: true, recoverSession: true });
  assert.equal(await h.controller.init(), true);
  assert.equal(h.sessionRefreshes(), 1);
  assert.equal(h.unreadStatus.textContent, "1 unread notification");
  assert.doesNotMatch(h.status.textContent, /being connected|expired/i);
});

test("client Supabase auth explicitly persists and refreshes the session", () => {
  assert.match(portal, /createClient\(config\.url, config\.anonKey,\s*\{[\s\S]*?persistSession:\s*true/);
  assert.match(portal, /autoRefreshToken:\s*true/);
  assert.match(portal, /detectSessionInUrl:\s*!window\.FWB_GOOGLE_HEALTH\?\.isCallbackUrl\(window\.location\.href\)/);
});

test("client Settings keeps every notification feature together", () => {
  const homePanel = dashboard.match(/data-client-dashboard-panel="home"[\s\S]*?data-client-dashboard-panel="workouts"/)?.[0] || "";
  const settingsStart = dashboard.indexOf('data-client-dashboard-panel="notifications"');
  const settingsEnd = dashboard.indexOf('<dialog class="client-monthly-report-dialog"', settingsStart);
  const settingsPanel = dashboard.slice(settingsStart, settingsEnd);

  assert.doesNotMatch(homePanel, /data-web-notifications/);
  assert.ok(settingsStart >= 0);
  assert.match(settingsPanel, /<p class="kicker">Settings<\/p>/);
  assert.match(settingsPanel, /<h2 id="client-notification-settings-title">Settings<\/h2>/);
  assert.match(settingsPanel, /data-web-notifications hidden/);
  assert.match(settingsPanel, /data-web-notification-enable/);
  assert.match(settingsPanel, /data-web-notification-test/);
  assert.match(settingsPanel, /data-web-notification-list[^>]*aria-live="polite"/);
  assert.match(settingsPanel, /data-web-notification-mark-all/);
  assert.match(settingsPanel, /data-rest-timer-notifications/);
  assert.match(settingsPanel, /class="web-notification-settings" open/);

  [
    "coach_replies",
    "program_updates",
    "workout_reminders",
    "weekly_check_ins",
    "monthly_reports",
    "session_reminders",
    "session_balance",
    "nutrition_reminders",
    "progress_reminders",
    "achievements"
  ].forEach((preference) => {
    assert.match(settingsPanel, new RegExp(`data-web-notification-preference="${preference}"`));
  });
  assert.match(styles, /\.client-home-card-notifications\s*\{[\s\S]*?grid-column:\s*1 \/ -1/);
  assert.match(styles, /\.web-notification-preference-grid\s*\{[\s\S]*?grid-template-columns:\s*repeat\(2/);
  assert.match(styles, /\.client-dashboard-nav-unread\s*\{[^}]*position:\s*absolute/s);
});

test("client initializes the shared controller after authentication and disconnects on sign out", () => {
  assert.match(portal, /initializeClientWebNotifications\(user\)/);
  assert.match(portal, /data-client-dashboard-panel="notifications".*data-web-notifications/);
  assert.match(portal, /role:\s*"client"/);
  assert.match(portal, /unreadBadges:\s*document\.querySelectorAll\("\[data-client-notification-unread\]"\)/);
  assert.match(portal, /unreadStatus:\s*document\.querySelector\("\[data-client-notification-unread-status\]"\)/);
  assert.match(portal, /nextTab === "notifications" && clientWebNotificationController/);
  assert.match(portal, /clientWebNotificationController\.refresh\(\)/);
  assert.match(portal, /setClientNotificationSettingsAvailable\(!isCoachDashboardPreview\)/);
  assert.match(portal, /clientWebNotificationController\?\.prepareForSignOut\?\.\(\)/);
  const prepareIndex = portal.indexOf("clientWebNotificationController?.prepareForSignOut?.()");
  const signOutIndex = portal.indexOf("supabaseClient.auth.signOut()", prepareIndex);
  assert.ok(prepareIndex >= 0 && signOutIndex > prepareIndex, "push subscription should be deactivated before signing out");
});

test("push permission remains user initiated and subscriptions are stored per signed-in user", () => {
  assert.match(notifications, /async function enableAlerts\(\)[\s\S]*?Notification\.requestPermission\(\)/);
  assert.match(notifications, /async function restoreAlertsByDefault\(\)/);
  assert.match(notifications, /global\.Notification\.permission !== "granted"/);
  assert.match(notifications, /preferences\?\.push_enabled === false/);
  assert.match(notifications, /return await enableAlerts\(\)/);
  assert.match(notifications, /if \(!subscription\) \{\s*await restoreAlertsByDefault\(\);\s*\}/);
  assert.match(notifications, /pushManager\.subscribe\(\{[\s\S]*?userVisibleOnly:\s*true/);
  assert.match(notifications, /"fwb_web_push_subscriptions"/);
  assert.match(notifications, /"web_push_subscriptions"/);
  assert.match(notifications, /\.upsert\(subscriptionPayload/);
  assert.match(notifications, /user_id:\s*user\.id/);
  assert.match(notifications, /backend === "deployed" \? "endpoint" : "user_id,endpoint"/);
  assert.match(notifications, /from\("client_notification_preferences"\)/);
  assert.match(notifications, /from\("fwb_notification_settings"\)/);
  assert.match(notifications, /web_url/);
  assert.match(notifications, /functions\.invoke\(functionName/);
  assert.match(notifications, /const externalUnreadBadges = Array\.from\(options\.unreadBadges/);
  assert.match(notifications, /unreadBadges\.forEach\(\(unreadBadge\) =>/);
  assert.match(notifications, /if \(!refreshPromise\)[\s\S]*?const pendingRefresh = refreshPromise/);
  assert.match(notifications, /if \(refreshPromise === pendingRefresh\)[\s\S]*?refreshPromise = null/);
  assert.match(notifications, /setBusy\(true\)[\s\S]*?const loaded = await refresh\(\)[\s\S]*?setBusy\(false\)/);
});

test("notification categories and database preferences default on without forcing permission", () => {
  assert.match(notifications, /input\.checked = preferences\?\.\[key\] !== false/);
  assert.match(notifications, /preferences\?\.push_enabled !== false/);
  assert.doesNotMatch(notifications, /init\(\)[\s\S]*?Notification\.requestPermission\(\)/);
  assert.match(dashboard, /src="js\/web-notifications\.js\?v=coach-activity-likes-5(?:&amp;[^"]*)?"/);
  [
    "push_enabled",
    "coach_replies",
    "program_updates",
    "workout_reminders",
    "achievements",
    "weekly_check_ins",
    "session_reminders",
    "monthly_reports",
    "session_balance",
    "nutrition_reminders",
    "progress_reminders"
  ].forEach((column) => {
    assert.match(
      notificationMigration,
      new RegExp(`${column}\\s+boolean\\s+not null\\s+default true`),
      `${column} should default on for new notification preference rows`
    );
  });
});

test("client unread badges stay synchronized and refresh initialization is deduplicated", async () => {
  const harness = createClientNotificationHarness({ deferredPreferences: true });
  const initialization = harness.controller.init();
  const overlappingRefresh = harness.controller.refresh();

  assert.equal(harness.preferenceProbeCount(), 1);
  harness.releasePreferences();
  assert.equal(await initialization, true);
  assert.equal(await overlappingRefresh, true);
  assert.equal(harness.preferenceProbeCount(), 1);
  harness.badges.forEach((badge) => {
    assert.equal(badge.textContent, "1");
    assert.equal(badge.hidden, false);
    assert.equal(badge["aria-label"], "1 unread notification");
  });
  assert.equal(harness.unreadStatus.textContent, "1 unread notification");

  harness.rows[0].read_at = "2026-09-17T12:05:00.000Z";
  assert.equal(await harness.controller.refresh(), true);
  harness.badges.forEach((badge) => {
    assert.equal(badge.textContent, "");
    assert.equal(badge.hidden, true);
    assert.equal(badge["aria-label"], "0 unread notifications");
  });
  assert.equal(harness.unreadStatus.textContent, "0 unread notifications");
});

test("the client bell exposes unread Spotter connection requests and their deep link", async () => {
  const h = createClientNotificationHarness({deployedSchema: true});
  h.rows[0] = {
    id: "spotter-request",
    kind: "general",
    title: "New Spotter connection request",
    body: "Open Spotter to review your connection requests.",
    web_url: "/client-spotter.html#requests",
    created_at: "2026-11-29T12:00:00.000Z",
    read_at: null
  };
  assert.equal(await h.controller.init(), true);
  const [notification] = h.list.children;
  const [link] = notification.children;
  assert.equal(link.href, "/client-spotter.html#requests");
  assert.equal(link.dataset.webNotificationOpen, "spotter-request");
  assert.equal(h.unreadStatus.textContent, "1 unread notification");
  h.controller.destroy();
});

test("shared notification URL helper rejects cross-origin and protocol-relative destinations", () => {
  const sandbox = {
    window: {
      navigator: {},
      location: { origin: "https://fitness.test" },
      URL,
      atob(value) {
        return Buffer.from(value, "base64").toString("binary");
      }
    },
    URL,
    Intl,
    Uint8Array,
    Buffer
  };
  vm.runInNewContext(notifications, sandbox);
  const { safeActionUrl } = sandbox.window.FWBWebNotifications;

  assert.equal(safeActionUrl("/client-dashboard.html?tab=logs", "client"), "/client-dashboard.html?tab=logs");
  assert.equal(safeActionUrl("https://attacker.test/redirect", "client"), "/client-dashboard.html?tab=home");
  assert.equal(safeActionUrl("//attacker.test/redirect", "coach"), "/coach-admin.html");
});

test("service worker renders generic payload copy while retaining timer Workouts behavior", () => {
  assert.match(worker, /value\?\.title/);
  assert.match(worker, /value\?\.body/);
  assert.match(worker, /value\?\.tag/);
  assert.match(worker, /value\?\.data\?\.url/);
  assert.match(worker, /destination\.origin === self\.location\.origin/);
  assert.match(worker, /searchParams\.get\("tab"\) === "workouts"/);
  assert.match(worker, /postMessage\(\{ type: "FWB_OPEN_WORKOUTS" \}\)/);
  assert.match(worker, /dashboard\.navigate\(destination\)/);
});


test("background alerts reconnect even when loading the inbox fails", async () => {
  const harness = createClientNotificationHarness({ permission: "granted", pushEnabled: true, inboxError: new Error("Inbox unavailable") });
  assert.equal(await harness.controller.init(), false);
  assert.equal(harness.counts().subscriptionSaves, 1);
  assert.equal(harness.enableButton["aria-pressed"], "true");
  assert.match(harness.help.textContent, /Background alerts are on/);
});

test("returning to the app restores an expired subscription without another permission prompt", async () => {
  const harness = createClientNotificationHarness({ permission: "granted", pushEnabled: true });
  assert.equal(await harness.controller.init(), true);
  harness.removeSubscription();
  assert.ok(harness.lifecycle.has("visibilitychange"));
  await harness.lifecycle.get("visibilitychange")();
  assert.equal(harness.counts().subscriptionCreations, 1);
  assert.equal(harness.counts().permissionRequests, 0);
  assert.equal(harness.enableButton["aria-pressed"], "true");
  harness.controller.destroy();
  assert.equal(harness.lifecycle.size, 0);
});

test("background recovery respects explicit off and never prompts on page load", async () => {
  for (const options of [
    { permission: "granted", pushEnabled: false, missingSubscription: true },
    { permission: "default", pushEnabled: true, missingSubscription: true },
    { permission: "denied", pushEnabled: true, missingSubscription: true }
  ]) {
    const harness = createClientNotificationHarness(options);
    await harness.controller.init();
    assert.equal(harness.counts().subscriptionCreations, 0);
    assert.equal(harness.counts().permissionRequests, 0);
    assert.equal(harness.enableButton["aria-pressed"], "false");
  }
});

test("client alert initialization is independent of the workout-plan request", () => {
  const load = portal.slice(portal.indexOf("async function loadDashboard("));
  assert.ok(load.indexOf("void initializeClientWebNotifications(user)") < load.indexOf('.from("client_programs")'));
});


test("destroying the client controller cancels recovery before preferences finish loading", async () => {
  const harness = createClientNotificationHarness({ deferredPreferences: true, permission: "granted", pushEnabled: true });
  const loading = harness.controller.init();
  harness.controller.destroy();
  harness.releasePreferences();
  assert.equal(await loading, false);
  assert.equal(harness.counts().subscriptionSaves, 0);
  assert.equal(harness.lifecycle.size, 0);
});
