import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { stripTypeScriptTypes } from "node:module";
import { webcrypto } from "node:crypto";
import vm from "node:vm";
import test from "node:test";

const migration = readFileSync(
  new URL("../supabase/migrations/20260926162410_add_native_apns_delivery.sql", import.meta.url),
  "utf8"
);
const worker = readFileSync(
  new URL("../supabase/functions/fwb-native-push/index.ts", import.meta.url),
  "utf8"
);
const splitMigration = readFileSync(
  new URL("../supabase/migrations/20261002051621_allow_separate_client_coach_native_push.sql", import.meta.url),
  "utf8"
);

const safeAlertSource = /function safeAlert\([\s\S]*?\n}/.exec(worker)?.[0];
assert.ok(safeAlertSource);
const safeAlert = vm.runInNewContext(`${stripTypeScriptTypes(safeAlertSource)}\nsafeAlert`);

test("separate native client and coach bundles preserve push ownership and privileges", () => {
  assert.match(splitMigration, /device\.bundle_identifier in\s*\(\s*'com\.benjaminbenz\.fwbcoach',\s*'com\.benjaminbenz\.fwb'\s*\)/);
  assert.match(splitMigration, /device\.user_id = new\.user_id/);
  assert.match(splitMigration, /device\.platform = 'ios'/);
  assert.match(splitMigration, /device\.is_active is true/);
  assert.match(splitMigration, /set search_path = ''/);
  assert.match(splitMigration, /on conflict \(notification_id, device_id\) do nothing/);
  assert.match(splitMigration, /revoke all on function private\.fwb_enqueue_native_push\(\) from public, anon, authenticated/);
  assert.match(worker, /"apns-topic": job\.bundle_identifier/);
});

test("native jobs are scoped to the notification owner and active FWB iOS devices", () => {
  assert.match(migration, /device\.user_id = new\.user_id/);
  assert.match(migration, /device\.is_active is true/);
  assert.match(migration, /device\.bundle_identifier = 'com\.benjaminbenz\.fwbcoach'/);
  assert.match(migration, /device\.user_id = notification\.user_id/);
});

test("native push payloads start from generic copy and never load message bodies", () => {
  assert.doesNotMatch(worker, /notification_body|message_body|\.body\b/);
  assert.match(worker, /let alert = safeAlert\(job\.notification_kind, job\.notification_title, job\.bundle_identifier\)/);
  assert.match(worker, /notification_id: job\.notification_id/);
});

test("native push uses GRUNTR copy for the client bundle and retains existing coach copy", () => {
  const categories = [
    ["general", null, "view your update."],
    ["program_update", null, "view your update."],
    ["monthly_report", "Monthly report ready", "view your private monthly report."],
    ["client_message", "New client message", "read and reply."],
    ["coach_reply", "New message from your coach", "read your coach's message."]
  ];
  for (const [bundle, brand] of [
    ["com.benjaminbenz.fwb", "GRUNTR"],
    ["com.benjaminbenz.fwbcoach", "FWB Training"],
    ["other.bundle", "FWB Training"]
  ]) {
    for (const [kind, title, action] of categories) {
      const alert = safeAlert(kind, "", bundle);
      assert.equal(alert.title, title ?? `${brand} notification`);
      assert.equal(alert.body, `Open ${brand} to ${action}`);
    }
    assert.equal(safeAlert("program_update", "  Workout   ready  ", bundle).title, "Workout ready");
  }
});

test("native push worker requires private authorization and protected APNs secrets", () => {
  assert.match(worker, /requestToken !== config\.fwb_push_worker_token/);
  assert.match(worker, /Deno\.env\.get\("APNS_TEAM_ID"\)/);
  assert.match(worker, /Deno\.env\.get\("APNS_KEY_ID"\)/);
  assert.match(worker, /Deno\.env\.get\("APNS_PRIVATE_KEY"\)/);
});

test("invalid APNs device tokens are deactivated", () => {
  assert.match(worker, /BadDeviceToken/);
  assert.match(worker, /DeviceTokenNotForTopic/);
  assert.match(worker, /Unregistered/);
  assert.match(worker, /update\(\{ is_active: false \}\)/);
});

// Runs the whole worker with a made-up database and a made-up Apple server.
async function deliver(overrides = {}, { key = null, lookupFails = false, settings = null } = {}) {
  const { privateKey } = await webcrypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const pem = Buffer.from(await webcrypto.subtle.exportKey("pkcs8", privateKey)).toString("base64");
  const job = {
    queue_id: 1, notification_id: "notice-1", device_id: "device-1", user_id: "member-1", device_token: "token-1",
    environment: "production", bundle_identifier: "com.benjaminbenz.fwb", notification_kind: "general",
    notification_title: "Alex Wants to Join Your Squad", notification_created_at: new Date().toISOString(),
    notification_read_at: null, attempts: 1, ...overrides
  };
  const lookups = [];
  const sent = [];
  const createClient = () => ({
    rpc: async (name) => ({ data: name === "fwb_push_config" ? { fwb_push_worker_token: "worker" } : [job], error: null }),
    from: (table) => ({
      update: () => ({ eq: async () => ({ error: null }) }),
      select: (columns) => ({
        eq: (column, value) => ({
          maybeSingle: async () => {
            if (table === "fwb_notification_settings") return { data: settings, error: null };
            lookups.push({ table, columns, column, value });
            return lookupFails ? { data: null, error: { message: "down" } } : { data: { web_dedupe_key: key }, error: null };
          }
        })
      })
    })
  });
  const env = { APNS_TEAM_ID: "team", APNS_KEY_ID: "key", APNS_PRIVATE_KEY: pem };
  let handler;
  vm.runInNewContext(stripTypeScriptTypes(worker.replace(/^import .*$/m, "")), {
    createClient, Response, TextEncoder, Uint8Array, crypto: webcrypto, btoa, atob,
    Deno: { env: { get: (name) => env[name] }, serve: (callback) => { handler = callback; } },
    fetch: async (url, options) => { sent.push(JSON.parse(options.body)); return new Response(null, { status: 200 }); }
  });
  const response = await handler(new Request("https://worker.test", { method: "POST", headers: { Authorization: "Bearer worker" } }));
  assert.equal(response.status, 200);
  return { sent, lookups };
}

const generic = { title: "GRUNTR notification", body: "Open GRUNTR to view your update." };

test("Squad requests and partner invites show the sender's name, club alerts the club", async () => {
  const request = await deliver({}, { key: "squad-request:1" });
  assert.deepEqual(request.sent[0].aps.alert, { title: "Alex Wants to Join Your Squad", body: "Open GRUNTR to accept or decline." });
  assert.deepEqual(request.lookups, [{ table: "client_notifications", columns: "web_dedupe_key", column: "id", value: "notice-1" }]);
  const invite = await deliver({ notification_title: "Alex Invited You to Train Together" }, { key: "partnered_workout:1" });
  assert.deepEqual(invite.sent[0].aps.alert, { title: "Alex Invited You to Train Together", body: "Open GRUNTR to see the program." });
  const poke = await deliver({ notification_title: "Alex Poked You" }, { key: "squad-poke:v1:sender:2026-12-27" });
  assert.deepEqual(poke.sent[0].aps.alert, { title: "Alex Poked You", body: "Time to work out?" });
  const club = await deliver({ notification_title: "New Message in Weightlifting" }, { key: "spotter-club:1" });
  assert.deepEqual(club.sent[0].aps.alert, { title: "New Message in Weightlifting", body: "Open GRUNTR to read it." });
  const other = await deliver({ notification_title: "Alex Poked You" }, { key: "something-else:1" });
  assert.equal(other.sent[0].aps.alert.title, "GRUNTR notification");
});

test("every other notification keeps its generic alert", async () => {
  for (const [overrides, options] of [
    [{}, { key: "weekly-coaching:1" }],
    [{}, { key: null }],
    [{}, { key: "partnered_workout:1" }],
    [{}, { lookupFails: true }],
    [{ notification_title: "PRIVATE title" }, { key: "squad-request:1" }],
    [{ notification_title: "New Squad request" }, { key: "squad-request:1" }],
    [{ notification_title: "Partnered Workout invitation" }, { key: "partnered_workout:1" }],
    [{ notification_title: "PRIVATE title" }, { key: "spotter-club:1" }]
  ]) {
    assert.deepEqual((await deliver(overrides, options)).sent[0].aps.alert, generic);
  }
  const coachApp = await deliver({ bundle_identifier: "com.benjaminbenz.fwbcoach" }, { key: "squad-request:1" });
  assert.equal(coachApp.sent[0].aps.alert.title, "FWB Training notification");
  const message = await deliver({ notification_kind: "client_message" }, { key: "squad-request:1" });
  assert.equal(message.sent[0].aps.alert.title, "New client message");
  assert.equal(message.lookups.length, 0);
});

test("named alerts still respect push settings and read notices", async () => {
  assert.equal((await deliver({}, { key: "squad-request:1", settings: { push_enabled: false } })).sent.length, 0);
  assert.equal((await deliver({}, { key: "squad-request:1", settings: { categories: { general: false } } })).sent.length, 0);
  assert.equal((await deliver({ notification_read_at: new Date().toISOString() }, { key: "squad-request:1" })).sent.length, 0);
});

test("a 60-character name fits and the phone's hidden-preview setting is left alone", async () => {
  const title = `${"A".repeat(60)} Invited You to Train Together`;
  const { sent } = await deliver({ notification_title: title }, { key: "partnered_workout:1" });
  assert.equal(sent[0].aps.alert.title, title);
  assert.deepEqual(Object.keys(sent[0].aps).sort(), ["alert", "badge", "sound"]);
});
