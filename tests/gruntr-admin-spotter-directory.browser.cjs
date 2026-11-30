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

async function fixturePage(browser, width, owner = true, tab = "") {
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
    const studioLinks = [];
    const trainers = [{ id: "trainer-1", display_name: "Fixture trainer", email: "trainer@fixture.test", studio_name: "Fixture Studio", enabled: true }];
    const assignments = [{ id: "assignment-1", trainer_id: "trainer-1", client_email: "client@fixture.test", assigned_at: "2026-11-29T15:00:00Z" }];

    window.FWB_SUPABASE_CONFIG = { url: "https://fixture.invalid", anonKey: "fixture-key" };
    window.FWB_AUTH_SESSION = { storage: localStorage };
    window.fixtureCalls = [];
    Object.defineProperty(navigator, "clipboard", {
      value: { async writeText(value) { window.fixtureCopiedStudioKey = value; } }
    });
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
          if (name === "gruntr_owner_trainers") {
            const response = { data: { trainers: [...trainers], assignments: [...assignments] } };
            if (window.fixtureDelayTrainerRefresh) {
              return new Promise(resolve => { window.finishFixtureTrainerRefresh = () => resolve(response); });
            }
            return response;
          }
          if (name === "gruntr_owner_set_trainer") {
            if (args.p_email === "unverified@fixture.test") return { error: { code: "22023" } };
            const trainer = { id: "trainer-2", email: args.p_email, display_name: args.p_display_name,
              studio_name: args.p_studio_name, enabled: args.p_enabled };
            trainers.push(trainer);
            return { data: trainer };
          }
          if (name === "gruntr_trainer_end_assignment") {
            if (args.p_assignment_id !== assignments[0]?.id) return { data: false };
            assignments.shift();
            return { data: true };
          }
          if (name === "studio_program_link_candidates") {
            return { data: [{ client_id: "fixture-client", display_name: "Fixture Client", email: "client@fixture.test" }] };
          }
          if (name === "studio_program_links") return { data: studioLinks.map(row => ({ ...row })) };
          if (name === "create_studio_program_link") {
            const id = `link-${studioLinks.length + 1}`;
            studioLinks.unshift({ id, client_name: "Fixture Client", trainer_label: args.p_trainer_label,
              created_at: "2026-11-29T15:00:00Z", revoked_at: null });
            const response = { data: { id, token: `synthetic-studio-key-${id}` } };
            if (args.p_trainer_label === "Delayed trainer") {
              return new Promise(resolve => { window.finishFixtureStudioApproval = () => resolve(response); });
            }
            return response;
          }
          if (name === "revoke_studio_program_link") {
            const link = studioLinks.find(row => row.id === args.p_link_id);
            if (!link) return { data: false };
            link.revoked_at = "2026-11-29T15:01:00Z";
            return { data: true };
          }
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
  await page.goto(origin + "/gruntr-admin.html" + (tab ? "?tab=" + tab : ""));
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
  const { page, errors } = await fixturePage(browser, 1280, false, "trainers");
  await page.getByText("This workspace requires your GRUNTR owner account.", { exact: true }).waitFor();
  assert.equal(await page.locator("[data-owner-spotter-users]").isVisible(), false);
  assert.equal(await page.getByRole("link", { name: "Trainers", exact: true }).isVisible(), false);
  assert.equal(await page.locator("[data-owner-trainer-list]").textContent(), "");
  assert.deepEqual(await page.evaluate(() => window.fixtureCalls.map(call => call.name)), ["spotter_can_review_photos"]);
  const signIn = await page.getByRole("link", { name: "Sign in", exact: true }).getAttribute("href");
  assert.equal(new URL(signIn, origin).searchParams.get("return_to"), "/gruntr-admin.html?tab=trainers");
  assert.deepEqual(errors, []);
  await page.close();
}

async function verifyTrainers(browser) {
  const { page, errors } = await fixturePage(browser, 390, true, "trainers");
  const trainerList = page.locator("[data-owner-trainer-list]");
  const email = page.getByRole("textbox", { name: "Account email" });
  const enable = page.getByRole("button", { name: "Enable trainer", exact: true });
  await trainerList.getByText("Fixture Studio", { exact: true }).waitFor();
  await trainerList.getByText("client@fixture.test", { exact: true }).waitFor();
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
  assert.equal(await page.getByRole("link", { name: "Trainers", exact: true }).getAttribute("aria-current"), "page");
  assert.equal(await page.getByRole("link", { name: "Account approvals", exact: true }).getAttribute("href"),
    "/coach-admin.html?tab=clients&section=approvals");

  await page.getByText("Enable a verified trainer", { exact: true }).click();
  await email.fill("unverified@fixture.test");
  await page.getByRole("textbox", { name: "Display name" }).fill("New trainer");
  await page.getByRole("textbox", { name: "Studio or company (optional)", exact: true }).fill("East Studio");
  await enable.click();
  await page.getByText(/Use a separate, verified GRUNTR account/).waitFor();
  assert.equal(await email.inputValue(), "unverified@fixture.test");

  await email.fill("new@fixture.test");
  await enable.click();
  await page.getByText("New trainer is enabled.", { exact: true }).waitFor();
  await trainerList.getByText("East Studio", { exact: true }).waitFor();
  assert.equal(await email.inputValue(), "");
  assert.deepEqual(await page.evaluate(() => window.fixtureCalls.filter(call => call.name === "gruntr_owner_set_trainer").at(-1).args), {
    p_email: "new@fixture.test", p_display_name: "New trainer", p_studio_name: "East Studio", p_enabled: true
  });

  const end = page.getByRole("button", { name: "End assignment for client@fixture.test" });
  page.once("dialog", dialog => dialog.dismiss());
  await end.click();
  assert.equal(await page.evaluate(() => window.fixtureCalls.some(call => call.name === "gruntr_trainer_end_assignment")), false);
  page.once("dialog", dialog => dialog.accept());
  await end.click();
  await page.getByText("Assignment ended for client@fixture.test.", { exact: true }).waitFor();
  await end.waitFor({ state: "detached" });
  assert.deepEqual(await page.evaluate(() => window.fixtureCalls.find(call => call.name === "gruntr_trainer_end_assignment").args),
    { p_assignment_id: "assignment-1" });
  assert.equal(await trainerList.getByRole("heading", { name: "Fixture trainer" }).count(), 1);

  await page.evaluate(() => { window.fixtureDelayTrainerRefresh = true; });
  await page.getByRole("button", { name: "Refresh", exact: true }).click();
  await page.waitForFunction(() => Boolean(window.finishFixtureTrainerRefresh));
  await page.evaluate(() => {
    window.endFixtureSession();
    window.finishFixtureTrainerRefresh();
  });
  await page.getByText("Sign in with your GRUNTR owner account.", { exact: true }).waitFor();
  assert.equal(await trainerList.textContent(), "");
  assert.deepEqual(errors, []);
  await page.close();
}

async function verifyStudioLinks(browser) {
  const { page, errors } = await fixturePage(browser, 390, true, "studio");
  const heading = page.getByRole("heading", { name: "Studio program links", exact: true });
  const chooser = page.getByRole("combobox", { name: "GRUNTR client" });
  const trainer = page.getByRole("textbox", { name: "Studio trainer name or ID" });
  const approve = page.getByRole("button", { name: "Approve link", exact: true });
  const tokenField = page.locator("[data-owner-studio-token]");
  await heading.waitFor();
  await chooser.selectOption("fixture-client");
  assert.equal(await approve.isEnabled(), false);
  await trainer.fill("Studio trainer");
  await approve.click();
  await tokenField.waitFor();
  const key = await tokenField.inputValue();
  assert.equal(key, "synthetic-studio-key-link-1");
  assert.equal(await page.evaluate(value => !Object.values(localStorage).includes(value) &&
    !Object.values(sessionStorage).includes(value) && !location.href.includes(value), key), true);
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
  assert.deepEqual(await page.evaluate(() => window.fixtureCalls.find(call =>
    call.name === "create_studio_program_link").args),
    { p_client_id: "fixture-client", p_trainer_label: "Studio trainer" });
  await page.getByRole("button", { name: "Copy key", exact: true }).click();
  await page.getByText("Key copied.", { exact: true }).waitFor();
  assert.equal(await page.evaluate(() => window.fixtureCopiedStudioKey), key);

  await page.getByRole("link", { name: "City groups", exact: true }).click();
  assert.equal(await tokenField.inputValue(), "");
  await page.getByRole("link", { name: "Studio program links", exact: true }).click();
  await heading.waitFor();
  assert.equal(await tokenField.inputValue(), "");
  const revoke = page.getByRole("button", { name: "Revoke Studio trainer link for Fixture Client" });
  await revoke.waitFor();
  page.once("dialog", dialog => dialog.dismiss());
  await revoke.click();
  assert.equal(await page.evaluate(() => window.fixtureCalls.some(call => call.name === "revoke_studio_program_link")), false);
  page.once("dialog", dialog => dialog.accept());
  await revoke.click();
  await page.getByText(/Studio trainer · Revoked/).waitFor();
  assert.equal(await revoke.count(), 0);

  await chooser.selectOption("fixture-client");
  await trainer.fill("Delayed trainer");
  await approve.click();
  await page.waitForFunction(() => Boolean(window.finishFixtureStudioApproval));
  await page.getByRole("link", { name: "City groups", exact: true }).click();
  await page.evaluate(() => window.finishFixtureStudioApproval());
  assert.equal(await tokenField.inputValue(), "");

  await page.getByRole("link", { name: "Studio program links", exact: true }).click();
  await chooser.selectOption("fixture-client");
  await trainer.fill("Another trainer");
  await approve.click();
  await tokenField.waitFor();
  await page.evaluate(() => window.endFixtureSession());
  assert.equal(await tokenField.inputValue(), "");
  assert.equal(await heading.isVisible(), false);
  assert.deepEqual(errors, []);
  await page.close();
}

(async () => {
  const browser = await chromium.launch({ executablePath: process.env.GRUNTR_BROWSER, headless: true });
  try {
    await verifyOwner(browser);
    await verifyNonOwner(browser);
    await verifyStudioLinks(browser);
    await verifyTrainers(browser);
    console.log("City groups, Spotter directory, Studio program links, trainer management, and owner access passed.");
  } finally {
    await browser.close();
  }
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
