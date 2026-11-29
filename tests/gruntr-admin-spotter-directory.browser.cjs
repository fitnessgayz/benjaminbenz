// Run with NODE_PATH set to the node_modules directory containing Playwright.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright");

const root = path.resolve(__dirname, "..");
const origin = "https://gruntr-admin.example.test";
const cityOptionsRpc = "gruntr_admin_spotter_city_options";
const directoryRpc = "gruntr_admin_spotter_users_in_city";
const fullDirectoryRpc = "gruntr_admin_spotter_users";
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
  await page.addInitScript(({ owner, cityOptionsRpc, directoryRpc, fullDirectoryRpc, nextCursor }) => {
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
    const cities = [
      { id: "lagging", name: "Lagging city", region: "CA", country: "US" },
      { id: "oakland", name: "Oakland", region: "CA", country: "US" },
      { id: "san-francisco", name: "San Francisco", region: "CA", country: "US" },
      { id: "legacy-unmapped", name: "Unassigned legacy groups", region: null, country: null },
      { id: "unassigned", name: "City not available", region: null, country: null }
    ];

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
          if (name === cityOptionsRpc) return { data: cities };
          if (name === "gruntr_admin_spotter_groups") {
            if (args.p_city_id === "lagging") {
              return new Promise(resolve => {
                window.finishFixtureBoard = () => resolve({ data: [{ id: "cycling", member_count: 5 }] });
              });
            }
            if (args.p_city_id === "san-francisco") return { data: [{ id: "running", member_count: 2 }] };
            if (args.p_city_id === "legacy-unmapped") return { data: [{ id: "hiking", member_count: 1 }] };
            return { data: [] };
          }
          if (name === "gruntr_admin_spotter_group_posts" || name === "gruntr_admin_spotter_reports") return { data: [] };
          if (name === fullDirectoryRpc) {
            if (args.p_after_id) return { data: { users: [sfBailey, unassigned], next_cursor: null } };
            return { data: { users: [oakland, sfAvery], next_cursor: nextCursor } };
          }
          if (name !== directoryRpc) throw new Error("Unexpected fixture RPC " + name);
          if (args.p_city_id === "lagging") {
            return new Promise(resolve => {
              window.finishFixtureDirectory = () => resolve({ data: { users: [stale], next_cursor: null } });
            });
          }
          if (args.p_city_id === "oakland") return { data: { users: [oakland], next_cursor: null } };
          if (args.p_city_id === "san-francisco") return { data: { users: [sfAvery, sfBailey], next_cursor: null } };
          if (args.p_city_id === "unassigned") return { data: { users: [unassigned], next_cursor: null } };
          return { data: { users: [], next_cursor: null } };
        }
      })
    };
  }, { owner, cityOptionsRpc, directoryRpc, fullDirectoryRpc, nextCursor });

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

async function verifyOwner(browser) {
  const { page, errors } = await fixturePage(browser, 390);
  const directory = page.locator("[data-owner-spotter-users]");
  const cityPicker = page.getByRole("combobox", { name: "City", exact: true });
  const boards = page.locator(".owner-boards");
  const name = text => directory.getByText(text, { exact: true });
  const more = directory.getByRole("button", { name: "Load more users", exact: true });
  await directory.getByRole("heading", { name: "Spotter users", exact: true }).waitFor();
  await name("Fixture Avery").waitFor();
  await name("Oakland, CA").waitFor();
  await cityPicker.getByRole("option", { name: "Oakland, CA", exact: true }).waitFor({ state: "attached" });
  assert.equal(await cityPicker.inputValue(), "");
  assert.equal(await cityPicker.locator("option:checked").textContent(), "All cities");
  assert.ok((await directory.boundingBox()).y < (await boards.boundingBox()).y);
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);

  await more.click();
  await name("Fixture Bailey").waitFor();
  await name("City not available").waitFor();
  await directory.getByText(/^Inactive · Joined /).waitFor();
  await directory.getByText(/^Clubs only · Joined /).waitFor();
  await more.waitFor({ state: "hidden" });
  assert.equal(await name("San Francisco, CA").count(), 1);
  const [firstArgs, pageArgs] = await page.evaluate(rpc => window.fixtureCalls
    .filter(call => call.name === rpc).map(call => call.args), fullDirectoryRpc);
  assert.equal(firstArgs.p_after_id, null);
  assert.equal("p_city_id" in firstArgs, false);
  assert.deepEqual(
    { city: pageArgs.p_after_city, name: pageArgs.p_after_name, id: pageArgs.p_after_id },
    nextCursor
  );

  await cityPicker.selectOption("oakland");
  await name("Fixture Rowan").waitFor();
  assert.equal(await name("Fixture Avery").count(), 0);
  assert.equal(await name("Fixture Ellis").count(), 0);
  assert.equal(await page.evaluate(rpc => window.fixtureCalls
    .some(call => call.name === rpc && call.args.p_city_id === "oakland"), directoryRpc), true);

  await cityPicker.selectOption("san-francisco");
  await name("Fixture Avery").waitFor();
  assert.equal(await name("Fixture Rowan").count(), 0);
  await boards.getByRole("button", { name: /Run Club/ }).click();
  await page.getByRole("heading", { name: "Run Club posts", exact: true }).waitFor();
  await name("Fixture Avery").waitFor();
  await page.getByRole("link", { name: "Reported posts", exact: true }).click();
  await page.getByRole("heading", { name: "Reported posts", exact: true }).waitFor();
  await directory.waitFor({ state: "hidden" });
  await page.goBack();
  await cityPicker.getByRole("option", { name: "Lagging city, CA", exact: true }).waitFor({ state: "attached" });

  await cityPicker.selectOption("lagging");
  await page.waitForFunction(() => Boolean(window.finishFixtureDirectory && window.finishFixtureBoard));
  await cityPicker.selectOption("unassigned");
  await name("Fixture Ellis").waitFor();
  await page.evaluate(() => {
    window.finishFixtureDirectory();
    window.finishFixtureBoard();
  });
  assert.equal(await name("Fixture stale result").count(), 0);
  assert.equal(await boards.getByRole("button", { name: /Cycling/ }).count(), 0);
  assert.equal(await page.evaluate(() => window.fixtureCalls.some(call =>
    call.name === "gruntr_admin_spotter_groups" && call.args.p_city_id === "unassigned")), false);

  await cityPicker.selectOption("legacy-unmapped");
  await boards.getByRole("button", { name: /Hiking/ }).waitFor();
  assert.equal(await name("Fixture Ellis").count(), 0);

  await cityPicker.selectOption("");
  await name("Fixture Rowan").waitFor();
  await name("Fixture Avery").waitFor();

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
  assert.equal(await page.evaluate(rpcs => window.fixtureCalls.some(call => rpcs.includes(call.name)),
    [cityOptionsRpc, directoryRpc, fullDirectoryRpc]), false);
  assert.deepEqual(errors, []);
  await page.close();
}

(async () => {
  const browser = await chromium.launch({ executablePath: process.env.GRUNTR_BROWSER, headless: true });
  try {
    await verifyOwner(browser);
    await verifyNonOwner(browser);
    console.log("Spotter directory groups, paging, city dropdown, club boards and owner access passed.");
  } finally {
    await browser.close();
  }
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
