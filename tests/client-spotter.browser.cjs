const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { chromium, webkit } = require("playwright");

const site = path.resolve(__dirname, "..");
const host = "https://gruntr.example.test";
const user = { id: "web-client", email: "client@example.test" };
const partner = {
  id: "07c11fc1-586c-40dd-944b-ff7792e6640f",
  name: "Taylor <member>",
  goals: ["Build strength"],
  availability: ["Weekday mornings"],
  level: "Advanced",
  preferences: ["Accountability"],
  gender: "woman",
  about: "Safety-first gym sessions.",
  portrait_path: "synthetic/main.jpg"
};
const activeProfile = { active: true, name: "Synthetic client", goals: [], preferences: [], availability: [], zip: "94103" };

async function useFixtures(page, profile, signedIn = true, pilotEnabled = false) {
  await page.addInitScript(({ account, partner, profile, signedIn, pilotEnabled }) => {
    window.spotterFixture = { calls: [], profile, signedIn, members: [partner], connections: [], joined: false };
    const holder = window.spotterFixture;
    const farther = { ...partner, id: "second-member", name: "Jordan", portrait_path: null };
    if (profile?.active) holder.members.push(farther);
    holder.photoDownloads = [];
    holder.details = { body_type: "mixed", current_program: "Strength 3× a week", height_inches: 72,
      weight_lb: 175, activities: "Hiking", joined_clubs: ["San Francisco Run Club"],
      availability_schedule: ["mon", "tue", "wed", "thu", "fri"].map(day => ({day, periods: ["morning"]})),
      shared_stats: { workouts: 1, working_sets: 27, streak_weeks: 1 }, photos: [
        { slot: 0, path: partner.portrait_path, status: "approved" },
        { slot: 1, path: "synthetic/approved.jpg", status: "approved" },
        { slot: 2, path: "synthetic/under-review.jpg", status: "pending" }
      ] };
    const session = { access_token: "synthetic", user: account };
    const auth = {
      getSession: async () => ({ data: { session: holder.signedIn ? session : null }, error: null }),
      refreshSession: async () => ({ data: { session }, error: null }),
      getUser: async () => ({ data: { user: holder.signedIn ? account : null }, error: null }),
      onAuthStateChange: fn => { holder.authChange = fn; }
    };
    window.fixtureSupabase = { createClient: () => ({
      auth,
      storage: { from() { return { download: async (path) => {
        holder.photoDownloads.push(path);
        return { data: await (await fetch("/images/spotter/demo-mateo.jpg")).blob() };
      } }; } },
      async rpc(name, args) {
        holder.calls.push({ name, args });
        switch (name) {
          case "spotter_get_profile": return { data: holder.profile };
          case "spotter_matching_eligibility":
            if (!pilotEnabled) return { error: { code: "PGRST202" } };
            return { data: { "94510": "outside_pilot", "94103": "eligible" }[args.p_zip] || "invalid_zip" };
          case "spotter_enable_clubs":
            if (!args.p_adult || args.p_waiver_version !== "spotter-waiver-v1") throw new Error("Missing fixture consent");
            holder.profile = { zip: args.p_zip, name: args.p_display_name, clubs_only: true, active: false };
            return { data: holder.profile };
          case "spotter_set_active":
            holder.profile = { ...holder.profile, active: args.p_active };
            return { data: holder.profile };
          case "spotter_discover_filtered": {
            if (args.p_offset > 0) return { data: holder.extraPage || [] };
            const matches = args.p_filters?.gender ? holder.members.filter(member => member.gender === args.p_filters.gender) : holder.members;
            return { data: matches };
          }
          case "spotter_save_profile":
            holder.profile = args.p_profile;
            return { data: holder.profile };
          case "spotter_profile_details": return { data: holder.details };
          case "spotter_connect_intent":
            holder.members = holder.members.filter(member => member.id !== args.p_member_id);
            holder.connections.push({ id: "request-1", status: "pending", direction: "outgoing", member: partner });
            return { data: "saved" };
          case "spotter_connections": return { data: holder.connections };
          case "spotter_cancel_request":
            if (holder.failCancellation) return { error: { message: "Request could not be canceled" } };
            holder.connections = holder.connections.filter(row => row.id !== args.p_connection_id);
            holder.members = [partner];
            return { data: true };
          case "spotter_group_cities": {
            const city = holder.profile?.clubs_only
              ? { id: "benicia", name: "Benicia", region: "CA", country: "US" }
              : { id: "sf", name: "San Francisco", region: "CA", country: "US" };
            return { data: { default_city: city, cities: [] } };
          }
          case "spotter_accept_club_waiver_and_join": holder.joined = true; return { data: true };
          case "spotter_set_club_membership": holder.joined = args.p_joined; return { data: true };
          case "spotter_local_clubs": return { data: [{ id: "running", member_count: 2, joined: holder.joined, waiver_accepted: holder.joined }] };
          case "spotter_club_posts":
          case "spotter_messages": return { data: [] };
          case "spotter_joined_city_clubs": return { data: [] };
          default: return { error: { message: "Unexpected fixture RPC " + name } };
        }
      }
    }) };
  }, { account: user, partner, profile, signedIn, pilotEnabled });

  await page.route("**/*", async route => {
    const url = new URL(route.request().url());
    if (url.protocol === "blob:") return route.continue();
    if (url.hostname === "cdn.jsdelivr.net" && url.pathname.includes("supabase")) {
      return route.fulfill({ contentType: "text/javascript", body: "window.supabase = window.fixtureSupabase;" });
    }
    if (url.origin !== host) return route.abort();
    if (url.pathname === "/test-appearance") {
      return route.fulfill({ contentType: "text/html", body: [
        '<script src="/js/client-theme.js"></script>',
        '<label><input type="radio" name="client-theme" value="light">Light</label>',
        '<label><input type="radio" name="client-theme" value="dark">Dark</label>'
      ].join("") });
    }
    if (url.pathname === "/client-login.html") return route.fulfill({ contentType: "text/html", body: "<h1>Sign in</h1>" });
    const file = path.join(site, url.pathname);
    if (!fs.existsSync(file) || !fs.statSync(file).isFile()) return route.fulfill({ status: 404 });
    const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css",
      ".jpg": "image/jpeg", ".png": "image/png", ".webmanifest": "application/manifest+json" };
    return route.fulfill({ path: file, contentType: types[path.extname(file)] || "text/plain" });
  });
}

(async () => {
  const browser = await (process.env.GRUNTR_WEBKIT ? webkit : chromium)
    .launch({ executablePath: process.env.GRUNTR_BROWSER, headless: true });
  try {
    for (const [width, height, theme] of [[320, 568, "light"], [390, 730, "dark"], [1200, 840, "dark"]]) {
      const page = await browser.newPage({ viewport: { width, height }, isMobile: width < 500, hasTouch: width < 500 });
      const errors = [];
      page.on("pageerror", error => errors.push(error.message));
      await useFixtures(page, activeProfile);
      await page.goto(host + "/test-appearance");
      await page.getByLabel(theme === "light" ? "Light" : "Dark").check();
      await page.goto(host + "/client-spotter.html");
      const heading = value => page.getByRole("heading", { name: value, exact: true });
      const button = value => page.getByRole("button", { name: value, exact: true });
      await button("View profile for " + partner.name).waitFor();
      assert.equal(await page.locator("html").getAttribute("data-client-theme"), theme);
      const expectedCanvas = theme === "light" ? "rgb(244, 244, 240)" : "rgb(25, 25, 27)";
      assert.deepEqual(await page.evaluate(() => [
        getComputedStyle(document.documentElement).backgroundColor, getComputedStyle(document.body).backgroundColor
      ]), [expectedCanvas, expectedCanvas]);
      assert.equal(await page.locator('meta[name="theme-color"]').getAttribute("content"),
        theme === "light" ? "#f4f4f0" : "#19191b");
      assert.equal(await page.locator('link[rel="icon"]').getAttribute("href"),
        "/images/gruntr/wave-barbell-dark/icon-32.png?v=wave-barbell-1");
      assert.equal(await page.locator('link[rel="apple-touch-icon"]').getAttribute("href"),
        "/images/gruntr/wave-barbell-dark/icon-180.png?v=wave-barbell-1");
      assert.equal(await page.locator(".spotter-header h1").innerText(), "Spotter");
      assert.equal(await page.locator(".spotter-header img").count(), 0);
      assert.equal(await page.getByLabel("Light").count(), 0);
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
      const navigation = page.getByRole("navigation", { name: "Spotter sections" });
      const navNames = ["Discover", "Groups", "Matches", "Profile"];
      for (const name of navNames) assert.equal(await navigation.getByRole("button", { name, exact: true }).count(), 1);
      assert.equal(await navigation.getByRole("link", { name: "Back to GRUNTR" }).getAttribute("href"), "/client-dashboard.html?tab=home");
      await navigation.evaluate(nav => {
        const assert = (ok, message) => { if (!ok) throw new Error(message); };
        const tabs = [...nav.querySelectorAll("button")].map(button => button.getBoundingClientRect());
        const dock = nav.getBoundingClientRect();
        assert(dock.bottom <= innerHeight, "The Spotter dock fits above the viewport edge");
        assert(dock.left > 0 && Math.abs(dock.left - (innerWidth - dock.right)) < 1, "Spotter dock should float in the center");
        assert(tabs.every(button => button.top === tabs[0].top), "All four Spotter tabs should share one row");
        assert(tabs.every(button => button.width >= 44 && button.height >= 44), "Spotter tabs should keep 44px touch targets");
        assert(document.querySelector("main").getBoundingClientRect().bottom <= dock.top, "The dock must never cover content");
      });
      await heading("Nearby").waitFor();
      assert.deepEqual(await page.locator("#spotter-discover li strong").allTextContents(), [partner.name, "Jordan"]);
      await page.getByText("Closest first", { exact: true }).waitFor();
      await page.locator("#spotter-discover .spotter-row-portrait img").first().evaluate(image => image.decode());
      await button("View profile for " + partner.name).click();
      const preview = page.getByRole("dialog");
      await preview.getByText("San Francisco Run Club", { exact: true }).waitFor();
      await preview.locator(".spotter-preview-photo img").evaluate(image => image.decode());
      assert.equal(await preview.getByText("Strength 3× a week", { exact: true }).count(), 0);
      assert.equal(await preview.getByText("Safety-first gym sessions.", { exact: true }).count(), 0);
      assert.equal(await preview.getByText("Availability", { exact: true }).count(), 1);
      assert.equal(await preview.getByText("Looking for", { exact: true }).count(), 1);
      await preview.evaluate(dialog => {
        const rect = dialog.getBoundingClientRect();
        const footer = dialog.querySelector("footer").getBoundingClientRect();
        if (rect.bottom > innerHeight || footer.bottom > rect.bottom) throw new Error("Connect must fit inside the preview on mobile");
        const training = dialog.querySelector(".spotter-preview-training").getBoundingClientRect();
        if (innerHeight >= 700 && training.bottom > footer.top) throw new Error("Preview details and Connect should fit together on screen");
      });
      assert.equal(await page.evaluate(() => spotterFixture.photoDownloads.includes("synthetic/approved.jpg")), false);
      const trigger = button("View profile for " + partner.name);
      const back = preview.getByRole("button", {name: "Back", exact: true});
      assert.equal(await preview.getByRole("button", {name: "Close", exact: true}).count(), 0);
      const backBounds = await back.boundingBox();
      const titleBounds = await preview.getByRole("heading", {name: partner.name}).boundingBox();
      assert.ok(backBounds.width >= 44 && backBounds.x < titleBounds.x);
      await back.click();
      await preview.waitFor({state: "hidden"});
      await trigger.waitFor();
      assert.equal(await trigger.evaluate(node => node === document.activeElement), true);
      await button("Browse demo profiles").click();
      await heading("Demo profiles").waitFor();
      await button("View profile for Mateo").waitFor();
      await button("Back to nearby profiles").click();
      await button("Filters").click();
      await page.getByLabel("Partner gender").selectOption("woman");
      await page.getByLabel("Search radius").selectOption("10");
      await button("Apply filters").click();
      await button("Search area, Within 10 mi").waitFor();
      await button("View profile for " + partner.name).click();
      await button("Connect").click();
      await page.getByText("Interest saved. They’ll only know if you both connect.", { exact: true }).waitFor();
      assert.equal(await page.evaluate(() => spotterFixture.calls.filter(call => call.name === "spotter_connect_intent").length), 1);

      await button("Groups").click();
      const join = button("Join San Francisco Run Club");
      await join.waitFor();
      await page.locator(".spotter-city-picker summary").click();
      await page.getByLabel("Find a city").fill("San Francisco");
      await button("Search").click();
      await page.getByText("No cities found.").waitFor();
      await join.click();
      await button("Agree and join").waitFor();
      await page.getByLabel("I’ve read and agree to this club waiver.").check();
      await button("Agree and join").click();
      await button("Open club board for San Francisco Run Club").click();
      await page.getByText("No posts yet. Start the conversation with your club.").waitFor();
      await page.getByText("Club options", { exact: true }).click();
      await button("Leave").waitFor();

      await button("Matches").click();
      await heading("Matches").waitFor();
      await button("Saved interests").click();
      await heading("Saved interests").waitFor();
      assert.equal(await button("Matches").getAttribute("aria-current"), "page");
      const cancel = button("Remove interest in " + partner.name);
      await cancel.waitFor();
      await page.evaluate(() => {
        spotterFixture.connections.push({
          id: "incoming-1", status: "pending", direction: "incoming", member: { id: "another-member", name: "Incoming member" }
        });
        spotterFixture.failCancellation = true;
      });
      await button("Refresh").click();
      await cancel.waitFor();
      assert.equal(await page.getByText("Incoming member").count(), 0);
      await cancel.click();
      await page.getByRole("alert").filter({ hasText: "couldn’t remove your interest" }).waitFor();
      await page.evaluate(() => { spotterFixture.failCancellation = false; });
      await cancel.click();
      await page.getByText("Interest removed.", { exact: true }).waitFor();
      await page.evaluate(partner => {
        spotterFixture.connections.push({ id: "accepted-1", status: "accepted", member: partner, unread_count: 3 });
      }, partner);
      await button("Matches").click();
      await heading("Build strength").waitFor();
      await button("Message " + partner.name + ", 3 unread").waitFor();
      await button("View profile for " + partner.name).click();
      await page.getByText("Shared training stats", { exact: true }).waitFor();
      const headings = await page.locator(".spotter-member-profile dt").allTextContents();
      assert(headings.indexOf("Height") < headings.indexOf("Training goals"));
      assert(headings.indexOf("Activities") < headings.indexOf("Strength workouts · last 30 days"));
      await page.getByText("1 of 2", { exact: true }).waitFor();
      await page.locator(".spotter-member-profile .spotter-photo-track img").first().evaluate(image => image.decode());
      if (width === 390) {
        await page.locator(".spotter-photo-track").evaluate(track => track.scrollTo({left: track.clientWidth}));
      } else {
        await button("Next photo").click();
      }
      await page.getByText("2 of 2", { exact: true }).waitFor();
      assert.equal(await page.evaluate(() => spotterFixture.photoDownloads.includes("synthetic/approved.jpg")), true);
      assert.equal(await page.evaluate(() => spotterFixture.photoDownloads.includes("synthetic/under-review.jpg")), false);
      await button("Message").evaluate(control => {
        control.scrollIntoView({ block: "end" });
        const content = document.querySelector(".spotter-member-summary").getBoundingClientRect();
        const button = control.getBoundingClientRect();
        if (button.top < content.bottom || button.bottom > innerHeight) throw new Error("Message must stay below the scrollable profile");
      });
      await button("Back").click();
      await button("Inbox").click();
      await heading("Inbox").waitFor();
      await button("Profile").click();
      await heading("Synthetic client").waitFor();
      await page.getByRole("switch", { name: "Workout partner matching", exact: true }).waitFor();
      await button("Open profile photo").click();
      await page.getByRole("dialog", { name: "Profile photo" }).getByRole("img").evaluate(image => image.decode());
      await button("Close").click();
      await button("Open photo 2").waitFor();
      await button("Manage photos").click();
      await heading("Photos").waitFor();
      await button("Back to profile").click();
      await heading("Synthetic client").waitFor();
      if (width === 320) {
        await page.addStyleTag({ content: "html { font-size: 200%; }" });
        const pageOverflow = await page.evaluate(() => {
          if (document.documentElement.scrollWidth <= innerWidth) return "";
          return [...document.querySelectorAll("body *")].filter(element =>
            element.getBoundingClientRect().right > innerWidth + 1
          ).slice(0, 12).map(element => `${element.parentElement.className}: ${element.textContent.trim()}`).join(", ")
            || `${document.documentElement.scrollWidth}px wider than ${innerWidth}px`;
        });
        assert.equal(pageOverflow, "", "Spotter profile stays within the viewport at 200% text size");
        await button("Discover").click();
        await button("Filters").waitFor();
      }
      assert.deepEqual(errors, []);
      console.log("PASS Spotter controls, identity, privacy projections and " + theme + " theme at " + width + " px");
      await page.close();
    }

    const welcome = await browser.newPage();
    await useFixtures(welcome, null);
    await welcome.goto(host + "/client-spotter.html#inbox");
    await welcome.getByRole("button", { name: "Join groups only" }).click();
    assert.equal(await welcome.getByRole("navigation", { name: "Spotter sections" }).count(), 0);
    assert.equal(await welcome.getByRole("button", { name: "Agree and continue" }).isDisabled(), true);
    assert.deepEqual(await welcome.evaluate(() => spotterFixture.calls.map(call => call.name)), ["spotter_get_profile"]);

    await welcome.getByLabel("I’m 18 or older").check();
    await welcome.getByLabel("I have read and agree to the Spotter waiver.").check();
    await welcome.getByRole("button", { name: "Agree and continue" }).click();
    await welcome.getByLabel("Training ZIP code").fill("94103");
    await welcome.getByLabel("Display name for city clubs").fill("New group member");
    await welcome.getByRole("button", { name: "Continue to city clubs" }).click();
    await welcome.getByRole("navigation", { name: "Spotter sections" }).getByRole("button", { name: "Groups" }).waitFor();
    assert.deepEqual(await welcome.evaluate(() => spotterFixture.calls.map(call => call.name).slice(0, 2)),
      ["spotter_get_profile", "spotter_enable_clubs"]);
    assert.equal(await welcome.getByRole("button", { name: "Discover", exact: true }).count(), 0);

    const togglePage = await browser.newPage();
    await useFixtures(togglePage, activeProfile);
    await togglePage.goto(host + "/client-spotter.html#profile");
    const matching = togglePage.getByLabel("Workout partner matching", { exact: true });
    const toggleNav = togglePage.getByRole("navigation", { name: "Spotter sections" });
    await matching.uncheck();
    await togglePage.getByText("Workout partner matching is off.", { exact: true }).waitFor();
    assert.equal(await toggleNav.getByRole("button", { name: "Matches" }).count(), 0);
    await toggleNav.getByRole("button", { name: "Groups" }).click();
    await togglePage.getByRole("heading", { name: "Groups", exact: true }).waitFor();
    await toggleNav.getByRole("button", { name: "Profile" }).click();
    await matching.check();
    await toggleNav.getByRole("button", { name: "Matches" }).waitFor();
    console.log("PASS groups-only onboarding and toggling matching without losing Groups");

    const pilot = await browser.newPage({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true });
    if (!process.env.GRUNTR_WEBKIT) {
      const session = await pilot.context().newCDPSession(pilot);
      await session.send("Emulation.setEmulatedMedia", { features: [{ name: "display-mode", value: "standalone" }] });
    }
    await useFixtures(pilot, null, true, true);
    await pilot.goto(host + "/client-spotter.html");
    const pilotButton = name => pilot.getByRole("button", {name, exact: true});
    await pilotButton("Set up workout partner matching").click();
    await pilot.getByLabel("I’m 18 or older").check();
    await pilot.getByLabel("I have read and agree to the Spotter waiver.").check();
    await pilotButton("Agree and continue").click();
    await pilot.getByLabel("Training ZIP code").fill("99999");
    await pilotButton("Continue").click();
    await pilot.getByRole("alert").filter({ hasText: "Enter a valid U.S. training ZIP." }).waitFor();
    await pilot.getByLabel("Training ZIP code").fill("94510");
    await pilotButton("Continue").click();
    await pilot.getByText("Workout partner matching isn’t available in your area yet. You can still join city clubs.", {exact: true}).waitFor();
    assert.equal(await pilotButton("Continue to city clubs").isDisabled(), true);
    await pilot.getByLabel("Display name for city clubs").fill("Synthetic club member");
    await pilotButton("Continue to city clubs").click();
    await pilotButton("Join Benicia Run Club").waitFor();
    const pilotNav = pilot.getByRole("navigation", {name: "Spotter sections"});
    assert.deepEqual(await pilotNav.getByRole("button").evaluateAll(tabs => tabs.map(tab => tab.getAttribute("aria-label"))), ["Groups", "Profile"]);
    assert.equal(await pilot.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
    await pilotButton("Join Benicia Run Club").click();
    assert.equal(await pilotButton("Agree and join").isDisabled(), true);
    await pilot.getByLabel("I’ve read and agree to this club waiver.").check();
    await pilotButton("Agree and join").click();
    await pilotButton("Open club board for Benicia Run Club").click();
    await pilot.getByText("No posts yet. Start the conversation with your club.").waitFor();
    assert.equal(await pilot.evaluate(() => spotterFixture.calls.some(call => ["spotter_save_profile", "spotter_discover_filtered"].includes(call.name))), false);
    await pilotNav.getByRole("button", {name: "Profile"}).click();
    await pilotButton("Set up workout partner matching").click();
    assert.equal(await pilot.getByLabel("Training ZIP code").inputValue(), "94510");
    await pilot.getByLabel("Training ZIP code").fill("94103");
    await pilotButton("Continue").click();
    await pilot.getByRole("heading", {name: "Training goals", exact: true}).waitFor();
    console.log("PASS Spotter pilot eligibility, club-only enrollment and waiver at mobile width" + (process.env.GRUNTR_WEBKIT ? "" : " in standalone emulation"));

    const signedOut = await browser.newPage();
    await useFixtures(signedOut, null, false);
    await signedOut.goto(host + "/client-spotter.html#groups");
    await signedOut.getByText(/turn on Discover and Matches later/).waitFor();
    assert.equal(await signedOut.getByRole("link", { name: "Request a GRUNTR account" }).getAttribute("href"), "/client-access-request.html");
    assert.deepEqual(await signedOut.evaluate(() => spotterFixture.calls), []);
    await signedOut.getByRole("link", { name: "Sign in", exact: true }).click();
    await signedOut.waitForURL("**/client-login.html?return_to=*");
    assert.equal(new URL(signedOut.url()).searchParams.get("return_to"), "/client-spotter.html#groups");
    console.log("PASS Spotter consent gate and login return path");
  } finally {
    await browser.close();
  }
})().catch(error => { console.error(error); process.exitCode = 1; });
