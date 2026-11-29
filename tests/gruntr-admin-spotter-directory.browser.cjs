// Run with NODE_PATH set to the node_modules directory containing Playwright.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright");

const root = path.resolve(__dirname, "..");
const origin = "https://gruntr-admin.example.test";
const directoryRpc = "gruntr_admin_spotter_users";
const nextCursor = { city: "city:san-francisco", name: "fixture avery", id: "profile-2" };
const contentTypes = {
  ".html": "text/html",
  ".css": "text/css",
  ".js": "text/javascript",
  ".png": "image/png"
};

async function fixturePage(browser, width, owner = true) {
  const page = await browser.newPage({ viewport: { width, height: 844 } });
  page.setDefaultTimeout(10_000);
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  await page.addInitScript(({ owner, directoryRpc, nextCursor }) => {
    const makeUser = (id, display_name, city_id, city_name, { active = true, clubs_only = false } = {}) => ({
      id, display_name, city_id, city_name, city_region: city_id === "unassigned" ? null : "CA",
      city_country: city_id === "unassigned" ? null : "US", active, clubs_only,
      accepted_at: "2026-11-29T15:00:00Z"
    });
    const oakland = makeUser("profile-1", "Fixture Rowan", "oakland", "Oakland");
    const sfAvery = makeUser("profile-2", "Fixture Avery", "san-francisco", "San Francisco");
    const sfBailey = makeUser("profile-3", "Fixture Bailey", "san-francisco", "San Francisco", { active: false });
    const unassigned = makeUser("profile-4", "Fixture Ellis", "unassigned", "City not available", { clubs_only: true });
    const stale = makeUser("profile-5", "Fixture stale result", "lagging", "Lagging city");
    const city = { id: "san-francisco", name: "San Francisco", region: "CA", country: "US", member_count: 2, post_count: 0, open_report_count: 0 };

    window.FWB_SUPABASE_CONFIG = { url: "https://fixture.invalid", anonKey: "fixture-key" };
    window.FWB_AUTH_SESSION = { storage: localStorage };
    window.fixtureCalls = [];
    window.supabase = {
      createClient: () => ({
        auth: {
          getUser: async () => ({ data: { user: { id: owner ? "fixture-owner" : "fixture-coach" } } }),
          onAuthStateChange(handler) {
            window.endFixtureSession = () => handler("SIGNED_OUT", null);
          }
        },
        async rpc(name, args = {}) {
          window.fixtureCalls.push({ name, args });
          if (name === "spotter_can_review_photos") return { data: owner };
          if (name === "gruntr_admin_spotter_cities") return { data: args.p_query ? [] : [city] };
          if (name === "gruntr_admin_spotter_groups") return { data: [{ id: "running", member_count: 2 }] };
          if (name === "gruntr_admin_spotter_group_posts" || name === "gruntr_admin_spotter_reports") return { data: [] };
          if (name !== directoryRpc) throw new Error("Unexpected fixture RPC " + name);
          const query = (args.p_city_query || "").toLowerCase();
          if (query === "lagging") {
            return new Promise(resolve => {
              window.finishFixtureSearch = () => resolve({ data: { users: [stale], next_cursor: null } });
            });
          }
          if (query === "oakland") return { data: { users: [oakland], next_cursor: null } };
          if (args.p_after_id) return { data: { users: [sfBailey, unassigned], next_cursor: null } };
          return { data: { users: [oakland, sfAvery], next_cursor: nextCursor } };
        }
      })
    };
  }, { owner, directoryRpc, nextCursor });

  await page.route("**/*", route => {
    const url = new URL(route.request().url());
    if (url.origin !== origin) return route.abort();
    if (url.pathname.startsWith("/js/") && url.pathname !== "/js/gruntr-owner-admin.js") {
      return route.fulfill({ body: "", contentType: "text/javascript" });
    }
    const file = path.join(root, url.pathname);
    if (!fs.existsSync(file) || !fs.statSync(file).isFile()) return route.fulfill({ status: 404 });
    return route.fulfill({ path: file, contentType: contentTypes[path.extname(file)] || "application/octet-stream" });
  });
  await page.goto(origin + "/gruntr-admin.html");
  return { page, errors };
}

async function search(page, query) {
  await page.getByRole("searchbox", { name: "Find a city" }).fill(query);
  await page.getByRole("button", { name: "Search", exact: true }).click();
}

async function verifyOwner(browser) {
  const { page, errors } = await fixturePage(browser, 390);
  const directory = page.locator("[data-owner-spotter-users]");
  const cities = page.locator("[data-owner-city-list]");
  const name = text => directory.getByText(text, { exact: true });
  const more = directory.getByRole("button", { name: "Load more users", exact: true });
  await directory.getByRole("heading", { name: "Spotter users", exact: true }).waitFor();
  await name("Fixture Avery").waitFor();
  await name("Oakland, CA").waitFor();
  assert.equal(await cities.getByText("Oakland, CA", { exact: true }).count(), 0);
  assert.ok((await directory.boundingBox()).y < (await page.locator(".owner-boards").boundingBox()).y);
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);

  await more.click();
  await name("Fixture Bailey").waitFor();
  await name("City not available").waitFor();
  await directory.getByText(/^Inactive · Joined /).waitFor();
  await directory.getByText(/^Clubs only · Joined /).waitFor();
  await more.waitFor({ state: "hidden" });
  assert.equal(await name("San Francisco, CA").count(), 1);
  const pageArgs = await page.evaluate(rpc => window.fixtureCalls.filter(call => call.name === rpc)[1].args, directoryRpc);
  assert.deepEqual(
    { city: pageArgs.p_after_city, name: pageArgs.p_after_name, id: pageArgs.p_after_id },
    nextCursor
  );

  await cities.getByRole("button").filter({ hasText: "San Francisco, CA" }).click();
  await page.getByRole("button", { name: /Run Club/ }).click();
  await page.getByRole("heading", { name: "Run Club posts", exact: true }).waitFor();
  await name("Fixture Avery").waitFor();
  await page.getByRole("link", { name: "Reported posts", exact: true }).click();
  await page.getByRole("heading", { name: "Reported posts", exact: true }).waitFor();
  await directory.waitFor({ state: "hidden" });
  await page.goBack();
  await name("Fixture Avery").waitFor();

  await search(page, "lagging");
  await page.waitForFunction(() => typeof window.finishFixtureSearch === "function");
  await search(page, "Oakland");
  await name("Fixture Rowan").waitFor();
  await page.evaluate(() => window.finishFixtureSearch());
  assert.equal(await name("Fixture Avery").count(), 0);
  assert.equal(await name("Fixture stale result").count(), 0);
  assert.equal(await page.evaluate(() => window.fixtureCalls.some(call =>
    call.name === "gruntr_admin_spotter_cities" && call.args.p_query === "Oakland")), true);

  await page.evaluate(() => window.endFixtureSession());
  await directory.waitFor({ state: "hidden" });
  assert.equal(await name("Fixture Rowan").count(), 0);
  assert.deepEqual(errors, []);
  await page.close();
}

async function verifyNonOwner(browser) {
  const { page, errors } = await fixturePage(browser, 1280, false);
  await page.getByText("This workspace requires your GRUNTR owner account.", { exact: true }).waitFor();
  assert.equal(await page.locator("[data-owner-spotter-users]").isVisible(), false);
  assert.equal(await page.evaluate(rpc => window.fixtureCalls.some(call => call.name === rpc), directoryRpc), false);
  assert.deepEqual(errors, []);
  await page.close();
}

(async () => {
  const browser = await chromium.launch({ executablePath: process.env.GRUNTR_BROWSER, headless: true });
  try {
    await verifyOwner(browser);
    await verifyNonOwner(browser);
    console.log("Spotter directory groups, paging, city search, club boards and owner access passed.");
  } finally {
    await browser.close();
  }
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
