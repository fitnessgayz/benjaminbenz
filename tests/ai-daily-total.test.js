const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const helper = () => import("../supabase/functions/_shared/ai-daily-total.mjs");
const env = (values = {}) => ({ get: (key) => values[key] });

function service(results) {
  const calls = [];
  return { calls, rpc: async (name, args) => { calls.push({ name, args }); return results.shift() ?? { data: true, error: null }; } };
}

test("uses 200 a day unless a valid setting says otherwise", async () => {
  const { aiDailyTotal } = await helper();
  assert.equal(aiDailyTotal(undefined), 200);
  assert.equal(aiDailyTotal("0"), 200);
  assert.equal(aiDailyTotal("abc"), 200);
  assert.equal(aiDailyTotal("350"), 350);
});

test("counts every AI call against one shared total", async () => {
  const { takeAIDailyTotal } = await helper();
  const db = service([{ data: true, error: null }]);
  assert.equal(await takeAIDailyTotal(db, env()), true);
  assert.deepEqual(db.calls[0], { name: "consume_daily_allowance",
    args: { p_feature: "ai_all_members", p_subject: "all", p_daily_limit: 200 } });
});

test("refuses once the total is reached and emails the owner only the first time", async () => {
  const { takeAIDailyTotal } = await helper();
  const sent = [];
  const fetcher = async (url, options) => { sent.push({ url, body: JSON.parse(options.body) }); return { ok: true }; };
  const settings = env({ RESEND_API_KEY: "k", GRUNTR_ALERT_FROM: "alerts@example.test", GRUNTR_ALERT_EMAILS: "owner@example.test" });
  const db = service([{ data: false, error: null }, { data: true, error: null }, { data: false, error: null }, { data: false, error: null }]);
  assert.equal(await takeAIDailyTotal(db, settings, fetcher), false);
  assert.equal(await takeAIDailyTotal(db, settings, fetcher), false);
  assert.equal(sent.length, 1);
  assert.equal(sent[0].url, "https://api.resend.com/emails");
  assert.deepEqual(sent[0].body.to, ["owner@example.test"]);
});

test("a broken counter never blocks members", async () => {
  const { takeAIDailyTotal } = await helper();
  assert.equal(await takeAIDailyTotal(service([{ data: null, error: { message: "down" } }]), env()), true);
  assert.equal(await takeAIDailyTotal({ rpc: async () => { throw new Error("down"); } }, env()), true);
});

test("the three AI functions use the total, and photo checks stay outside it", () => {
  const dir = path.join(__dirname, "../supabase/functions");
  for (const name of ["gruntr-ai", "gruntr-workout-recap", "extract-apple-workout"]) {
    const source = fs.readFileSync(path.join(dir, name, "index.ts"), "utf8");
    assert.match(source, /takeAIDailyTotal\(/, name);
    assert.match(source, /AI_TOTAL_MESSAGE/, name);
  }
  const ai = fs.readFileSync(path.join(dir, "gruntr-ai/index.ts"), "utf8");
  assert.match(ai, /feature !== "photo_moderation" && !await takeAIDailyTotal/);
  for (const name of ["photo-check", "story-photos"]) {
    const file = path.join(dir, name, "index.ts");
    if (fs.existsSync(file)) assert.doesNotMatch(fs.readFileSync(file, "utf8"), /takeAIDailyTotal/, name);
  }
});
