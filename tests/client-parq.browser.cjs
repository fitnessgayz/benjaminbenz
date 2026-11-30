const assert = require("node:assert/strict");
const fs = require("node:fs/promises");
const path = require("node:path");
const playwright = require("playwright");

const root = path.resolve(__dirname, "..");
const origin = "https://gruntr-parq.test";
const open = "20000000-0000-4000-8000-00000000000a";
const closed = "20000000-0000-4000-8000-00000000000b";
const canceled = "20000000-0000-4000-8000-00000000000c";
const fixture = `
  window.parqCalls = [];
  window.supabase = { createClient() {
    let session = sessionStorage.getItem("signed-in") ? { user: { id: "client" } } : null;
    const auth = {
      getSession: async () => ({ data: { session } }),
      onAuthStateChange(callback) { window.signOutFixture = () => { session = null; callback("SIGNED_OUT", null); }; }
    };
    const base = { trainer_name: "Trainer <img>", client_name: "Client <script>", sent_at: "2026-11-30T19:45:00Z" };
    const pending = { ...base, id: ${JSON.stringify(open)}, state: "pending", completed_at: null, answers: null };
    const done = { ...base, id: ${JSON.stringify(closed)}, state: "completed", completed_at: "2026-12-01T14:00:00Z", answers: { fitness_goals: "Training <img> history" } };
    const removed = { ...base, id: ${JSON.stringify(canceled)}, state: "cancelled" };
    const success = data => ({ data });
    return {
      auth,
      async rpc(name, parameters) {
        window.parqCalls.push({ name, parameters });
        if (name === "gruntr_client_parq_requests") return success([pending, done, removed]);
        if (name === "gruntr_client_parq_request") {
          const record = [pending, done, removed].find(row => row.id === parameters.p_request_id);
          return record ? success(record) : { error: { code: "42501" } };
        }
        if (name === "gruntr_client_submit_parq") {
          return success({ ...pending, state: "completed", completed_at: "2026-12-01T14:00:00Z", answers: parameters.p_answers });
        }
        throw new Error("Unexpected RPC");
      }
    };
  } };
`;

async function routeFixture(context) {
  await context.route("**/*", async route => {
    const url = new URL(route.request().url());
    if (url.host === "cdn.jsdelivr.net") return route.fulfill({ body: fixture, contentType: "text/javascript" });
    if (url.origin !== origin) return route.abort();
    if (url.pathname === "/client-login.html") return route.fulfill({ body: "Sign-in fixture", contentType: "text/html" });
    const contentType = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".png": "image/png" }[path.extname(url.pathname)];
    try {
      const body = await fs.readFile(path.join(root, url.pathname));
      return route.fulfill({ body, contentType });
    } catch (_) {
      return route.abort();
    }
  });
}

async function run() {
  const browserType = playwright[process.env.PARQ_BROWSER || "chromium"];
  const browser = await browserType.launch({ headless: true, executablePath: process.env.PARQ_BROWSER_EXECUTABLE });
  try {
    const context = await browser.newContext({ viewport: { width: 393, height: 851 }, isMobile: true, hasTouch: true });
    await routeFixture(context);
    const page = await context.newPage();
    const browserErrors = [];
    page.on("pageerror", error => browserErrors.push(error.message));

    await page.goto(origin + "/client-parq.html?request=" + open.toUpperCase());
    await page.waitForURL("**/client-login.html?*");
    assert.equal(new URL(page.url()).searchParams.get("return_to"), "/client-parq.html?request=" + open);
    await page.evaluate(() => sessionStorage.setItem("signed-in", "1"));

    await page.goto(origin + "/client-parq.html");
    await page.getByRole("link", { name: "Open questionnaire" }).waitFor();
    assert.equal(await page.getByRole("link", { name: "View your answers" }).count(), 1);
    assert.equal(await page.locator(".parq-requests li").filter({ hasText: "Canceled" }).locator("a").count(), 0);

    await page.getByRole("link", { name: "Open questionnaire" }).click();
    await page.getByRole("button", { name: "Submit questionnaire" }).waitFor();
    assert.equal(await page.getByText("Client <script>", { exact: true }).count(), 1);
    assert.equal(await page.getByText("Trainer <img>", { exact: true }).count(), 1);
    assert.equal(await page.locator("#parq-content script, #parq-content img").count(), 0);
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth), true);
    await page.getByRole("button", { name: "Submit questionnaire" }).click();
    assert.equal(await page.evaluate(() => window.parqCalls.length), 1);
    const required = {
      heart_condition: "No", chest_pain_activity: "No", chest_pain_rest: "Maybe",
      bone_joint_problem: "No", other_activity_reason: "No"
    };
    for (const [key, value] of Object.entries(required)) await page.locator(`[name="${key}"][value="${value}"]`).check();
    await page.getByText("Goals (optional)", { exact: true }).click();
    await page.locator('[name="fitness_goals"]').fill("Run comfortably <img>");
    await page.locator('[name="commitment_level"]').fill("4");
    await page.getByText("Training logistics (optional)", { exact: true }).click();
    await page.locator('[name="availability_days"][value="Monday"]').check();
    await page.getByRole("button", { name: "Submit questionnaire" }).click();
    await page.getByText("Your questionnaire was submitted to your trainer.").waitFor();
    assert.equal(await page.getByRole("button", { name: "Submit questionnaire" }).count(), 0);
    assert.equal(await page.getByText("Run comfortably <img>", { exact: true }).count(), 1);
    assert.deepEqual((await page.evaluate(() => window.parqCalls)).at(-1), {
      name: "gruntr_client_submit_parq",
      parameters: { p_request_id: open, p_answers: { ...required, fitness_goals: "Run comfortably <img>", commitment_level: 4, availability_days: ["Monday"] } }
    });

    await page.getByRole("link", { name: "All requests" }).click();
    await page.getByRole("link", { name: "View your answers" }).click();
    await page.getByText("Training <img> history", { exact: true }).waitFor();
    assert.equal(await page.getByRole("button", { name: "Submit questionnaire" }).count(), 0);
    await page.evaluate(() => window.signOutFixture());
    await page.waitForURL("**/client-login.html?*");
    assert.equal(await page.getByText("Training <img> history", { exact: true }).count(), 0);
    await page.evaluate(() => sessionStorage.setItem("signed-in", "1"));

    await page.goto(origin + "/client-parq.html?request=" + canceled);
    await page.getByText("This request was canceled.").waitFor();
    assert.equal(await page.getByRole("button", { name: "Submit questionnaire" }).count(), 0);

    await page.goto(origin + "/client-parq.html?request=not-a-request");
    await page.getByText("This request is no longer available. Check your trainer requests.").waitFor();
    assert.equal(await page.evaluate(() => window.parqCalls.length), 0);

    await page.goto(origin + "/client-parq.html?request=20000000-0000-4000-8000-000000000000");
    await page.getByText("This request is no longer available. Check your trainer requests.").waitFor();
    assert.equal(await page.getByText("Client <script>", { exact: true }).count(), 0);
    assert.equal(await page.getByRole("button", { name: "Submit questionnaire" }).count(), 0);
    assert.deepEqual(browserErrors, []);
  } finally {
    await browser.close();
  }
}

run().catch(error => { console.error(error); process.exitCode = 1; });
