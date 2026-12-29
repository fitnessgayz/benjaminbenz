const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");
const { stripTypeScriptTypes } = require("node:module");

const source = stripTypeScriptTypes(fs.readFileSync(
  path.resolve(__dirname, "../supabase/functions/update-client-profile/index.ts"), "utf8"
)).replace(/^import .*$/gm, "").replace(/^export /gm, "");

const august = { label: "August", used: 8, total: 8, dates: ["2026-08-13", "2026-08-21"], archived_at: "2026-10-01", charged_only_dates: ["2026-08-27"] };
const july = { label: "July", used: 1, total: 8, dates: ["2026-07-13"], archived_at: "2026-08-10", note: "Late cancellation counted." };
const plain = ({ label, used, total, dates, archived_at }) => ({ label, used, total, dates, archived_at });

// Runs the real request handler against an in-memory client_programs table.
async function save(history, rows, emailOnPage = "client@example.com") {
  let handler;
  const table = (name) => {
    const state = {};
    const query = {
      select: () => query,
      ilike: (_column, email) => { state.rows = name === "client_programs" ? rows.filter((row) => row.client_email === email) : []; return query; },
      update: (payload) => { state.payload = payload; return query; },
      in: (_column, ids) => { state.rows = rows.filter((row) => ids.includes(row.id)); return query; },
      eq: (_column, id) => { state.rows = rows.filter((row) => row.id === id); return query; },
      single: async () => ({ data: state.rows[0] }),
      then: (resolve) => {
        if (state.payload) state.rows.forEach((row) => Object.assign(row, structuredClone(state.payload)));
        resolve({ data: structuredClone(state.rows) });
      }
    };
    return query;
  };
  const env = { SUPABASE_URL: "https://x.test", SUPABASE_ANON_KEY: "a", SUPABASE_SERVICE_ROLE_KEY: "b", COACH_ADMIN_EMAILS: "coach@example.com" };
  vm.runInNewContext(source, {
    Response, Date, JSON, atob, structuredClone,
    Deno: { env: { get: (key) => env[key] } },
    serve: (value) => { handler = value; },
    createClient: () => ({ from: table, auth: { getUser: async () => ({ data: { user: { email: "coach@example.com" } } }) } })
  });
  const response = await handler(new Request("https://x.test", {
    method: "POST",
    headers: { Authorization: `Bearer a.${btoa("{}")}.c` },
    body: JSON.stringify({ program_id: "p1", old_email: "client@example.com", client_email: emailOnPage, client_name: "Client",
      membership_type: "personal_training", session_count_used: 1, session_count_total: 8, session_package_history: history })
  }));
  assert.equal(response.status, 200, await response.clone().text());
  return JSON.parse(JSON.stringify(rows.find((row) => row.id === "p1").session_package_history));
}
const row = (history, id = "p1") => ({ id, client_email: "client@example.com", membership_type: "personal_training", session_package_history: history });

test("a page that sends only the shown fields can't erase notes or charged dates", async () => {
  assert.deepEqual(await save([plain(august), plain(july)], [row([august, july])]), [august, july]);
});

test("details that are sent are saved, and win over the stored copy", async () => {
  const edited = { ...july, note: "Edited" };
  assert.deepEqual(await save([august, edited], [row([august, july])]), [august, edited]);
});

test("starting a new package keeps the older ones whole and invents nothing", async () => {
  const fresh = { label: "Package 3", used: 4, total: 8, dates: ["2026-12-01"], archived_at: "2026-12-29" };
  assert.deepEqual(await save([fresh, plain(august), plain(july)], [row([august, july])]), [fresh, august, july]);
});

test("a package that was really changed or removed isn't mixed with the old one", async () => {
  const changed = { ...plain(july), used: 2 };
  assert.deepEqual(await save([changed], [row([august, july])]), [changed]);
});

test("the selected program's details win over an older copy's, which can fill a gap", async () => {
  const older = row([{ ...july, note: "Old copy" }, august], "p0");
  assert.deepEqual(await save([plain(august), plain(july)], [older, row([plain(august), july])]), [august, july]);
});

test("a client without any old packages can still be saved", async () => {
  assert.deepEqual(await save([], [row(null)]), []);
});
