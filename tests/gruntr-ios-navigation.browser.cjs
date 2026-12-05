const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { chromium, devices } = require("playwright");

const root = path.join(__dirname, "..");
const dashboard = fs.readFileSync(path.join(root, "client-dashboard.html"), "utf8");
const styles = [...dashboard.matchAll(/<link[^>]+href="\/?(css\/[^"?]+)[^>]*>/g)]
  .map(([, file]) => fs.readFileSync(path.join(root, file), "utf8")).join("\n");
const fixture = dashboard.replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, "")
  .replace(/<link\b[^>]*rel="stylesheet"[^>]*>/gi, "")
  .replace("</head>", "<style>" + styles + "</style></head>");

async function show(page, name) {
  await page.evaluate((tab) => {
    document.querySelectorAll("[data-client-dashboard-panel]").forEach((panel) => {
      panel.hidden = panel.dataset.clientDashboardPanel !== tab;
    });
  }, name);
  return page.locator('[data-client-dashboard-panel="' + name + '"]');
}

async function aligned(header, title, back) {
  const bar = await header.boundingBox();
  const heading = await header.locator(title).boundingBox();
  assert.ok(bar && heading, title);
  assert.ok(Math.abs(bar.x + bar.width / 2 - heading.x - heading.width / 2) <= 1, title + " is centered");
  assert.ok(heading.height <= 45, title + " wraps at a phone width");
  if (!back) return;
  const leading = await header.locator(back).boundingBox();
  assert.ok(leading && leading.width >= 44 && leading.height >= 44, back + " has a touch target");
  assert.ok(leading.x + leading.width <= heading.x, back + " overlaps the title");
}

(async () => {
  const browser = await chromium.launch();
  try {
    for (const width of [320, 393]) {
      const page = await browser.newPage({ ...devices["Pixel 7"], viewport: { width, height: 800 } });
      await page.route("**/*", (route) => route.abort());
      await page.setContent(fixture);
      await page.evaluate(() => {
        document.documentElement.dataset.clientTheme = "dark";
        document.body.classList.remove("is-loading");
        document.getElementById("dashboard-loading").hidden = true;
        document.getElementById("dashboard-content").hidden = false;
      });

      const community = await show(page, "community");
      await aligned(community.locator(":scope > .client-social-top"), "h2");
      const sharing = community.getByText("Sharing options", { exact: true });
      assert.ok((await sharing.boundingBox()).y < (await community.getByRole("tab", { name: "Feed" }).boundingBox()).y);
      await community.locator("[data-community-connections]").evaluate((section) => { section.hidden = false; });
      await aligned(community.locator("[data-community-connections] .client-ios-bar"), "h3", "[data-community-circles-back]");

      const logs = await show(page, "logs");
      await aligned(logs.locator(".client-ios-logs-bar"), "[data-ios-title]", "[data-client-profile-back]");
      const close = logs.getByRole("button", { name: "Close", exact: true });
      assert.equal(await close.count(), 1);
      assert.equal(await close.evaluate((button) => getComputedStyle(button).whiteSpace), "nowrap");
      const search = logs.getByRole("searchbox", { name: "Search workouts or exercises" });
      assert.ok((await search.boundingBox()).width > 200);
      assert.equal(await search.evaluate((input) => getComputedStyle(input).backgroundColor), "rgba(0, 0, 0, 0)");

      const progress = await show(page, "progress");
      await aligned(progress.locator(".client-ios-bar"), "h2", "[data-client-profile-back]");
      const profile = await show(page, "profile");
      await aligned(profile.locator(".client-ios-bar"), "h2");
      assert.deepEqual(await page.locator("#client-dashboard-navigation [data-client-dashboard-tab]").evaluateAll(
        (tabs) => tabs.map((tab) => tab.getAttribute("aria-label"))
      ), ["Home", "Workout", "Social", "Profile", "Spotter"]);

      const workouts = await show(page, "workouts");
      await workouts.evaluate((panel) => {
        panel.classList.add("is-compact-workout-log");
        panel.querySelector(".client-workouts-back").hidden = false;
        panel.querySelector(".client-workouts-topbar h2").textContent = "Log Workout";
        panel.querySelector(".client-logger-later").hidden = false;
      });
      await aligned(workouts.locator(".client-workouts-topbar"), "h2", ".client-workouts-back");
      assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      console.log("Centered iOS-style headers and unobstructed back controls at " + width + "px");
      await page.close();
    }
  } finally {
    await browser.close();
  }
})().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
