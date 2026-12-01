const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright");

const site = path.resolve(__dirname, "..");
const host = "https://gruntr.example.test";
const user = { id: "web-client", email: "client@example.test" };
const partner = {
  id: "07c11fc1-586c-40dd-944b-ff7792e6640f",
  name: "Taylor <member>",
  goals: ["Build strength"],
  availability: ["Weekday mornings"],
  preferences: ["Accountability"],
  gender: "woman",
  about: "Safety-first gym sessions.",
  portrait_path: null
};
const activeProfile = { active: true, name: "Synthetic client", goals: [], preferences: [], availability: [], zip: "94103" };

async function useFixtures(page, profile, signedIn = true, pilotEnabled = false) {
  await page.addInitScript(({ account, partner, profile, signedIn, pilotEnabled }) => {
    window.spotterFixture = { calls: [], profile, signedIn, members: [partner], connections: [], joined: false };
    const holder = window.spotterFixture;
    const session = { access_token: "synthetic", user: account };
    const auth = {
      getSession: async () => ({ data: { session: holder.signedIn ? session : null }, error: null }),
      refreshSession: async () => ({ data: { session }, error: null }),
      getUser: async () => ({ data: { user: holder.signedIn ? account : null }, error: null }),
      onAuthStateChange: fn => { holder.authChange = fn; }
    };
    window.fixtureSupabase = { createClient: () => ({
      auth,
      storage: { from() { return { download: async () => ({ error: { status: 404 } }) }; } },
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
          case "spotter_discover_filtered": return { data: holder.members };
          case "spotter_profile_details": return { data: { body_type: "mixed", current_program: "Strength 3× a week", photos: [
            { slot: 1, path: "private/under-review.jpg", status: "pending" }
          ] } };
          case "spotter_connect":
            holder.members = [];
            holder.connections.push({ id: "request-1", status: "pending", direction: "outgoing", member: partner });
            return { data: true };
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
          case "spotter_local_clubs": return { data: [{ id: "running", member_count: 2, joined: holder.joined, waiver_accepted: holder.joined }] };
          case "spotter_club_posts": return { data: [] };
          case "spotter_joined_city_clubs": return { data: [] };
          default: return { error: { message: "Unexpected fixture RPC " + name } };
        }
      }
    }) };
  }, { account: user, partner, profile, signedIn, pilotEnabled });

  await page.route("**/*", async route => {
    const url = new URL(route.request().url());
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
  const browser = await chromium.launch({ executablePath: process.env.GRUNTR_BROWSER, headless: true });
  try {
    for (const [width, theme] of [[320, "light"], [1200, "dark"]]) {
      const page = await browser.newPage({ viewport: { width, height: 840 } });
      const errors = [];
      page.on("pageerror", error => errors.push(error.message));
      await useFixtures(page, activeProfile);
      await page.goto(host + "/test-appearance");
      await page.getByLabel(theme === "light" ? "Light" : "Dark").check();
      await page.goto(host + "/client-spotter.html");
      const heading = value => page.getByRole("heading", { name: value, exact: true });
      const button = value => page.getByRole("button", { name: value, exact: true });
      await heading(partner.name).waitFor();
      assert.equal(await page.locator("html").getAttribute("data-client-theme"), theme);
      const expectedCanvas = theme === "light" ? "rgb(244, 245, 239)" : "rgb(24, 25, 29)";
      assert.deepEqual(await page.evaluate(() => [
        getComputedStyle(document.documentElement).backgroundColor, getComputedStyle(document.body).backgroundColor
      ]), [expectedCanvas, expectedCanvas]);
      assert.equal(await page.locator('meta[name="theme-color"]').getAttribute("content"),
        theme === "light" ? "#f4f5ef" : "#18191d");
      assert.equal(await page.locator('link[rel="icon"]').getAttribute("href"),
        "/images/gruntr/wave-barbell-dark/icon-32.png?v=wave-barbell-1");
      assert.equal(await page.locator('link[rel="apple-touch-icon"]').getAttribute("href"),
        "/images/gruntr/wave-barbell-dark/icon-180.png?v=wave-barbell-1");
      const logo = page.locator(".spotter-header img");
      const iconMode = theme === "light" ? "light" : "dark";
      assert.equal(await logo.getAttribute("src"), `/images/gruntr/wave-barbell-${iconMode}/icon-192.png?v=wave-barbell-1`);
      await logo.evaluate(image => image.decode());
      assert.equal(await page.getByLabel("Light").count(), 0);
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
      const navigation = page.getByRole("navigation", { name: "Spotter sections" });
      const navNames = ["Discover", "Groups", "Matches", "Profile", "Inbox"];
      assert.deepEqual((await navigation.getByRole("button").allTextContents()).map(text => text.trim()), navNames);
      await navigation.evaluate(nav => {
        const assert = (ok, message) => { if (!ok) throw new Error(message); };
        const buttons = [...nav.querySelectorAll("button")].map(button => button.getBoundingClientRect());
        const dock = nav.getBoundingClientRect();
        assert(dock.bottom < innerHeight && innerHeight - dock.bottom < 24, "Spotter dock should float above the viewport bottom");
        assert(dock.left > 0 && Math.abs(dock.left - (innerWidth - dock.right)) < 1, "Spotter dock should float in the center");
        assert(buttons.every(button => button.top === buttons[0].top), "All five Spotter tabs should share one row");
        assert(buttons.every(button => button.width >= 44 && button.height >= 44), "Spotter tabs should keep 44px touch targets");
        assert(buttons.at(-1).right <= dock.right, "Inbox should fit on screen at default text size");
      });
      const expandedHeight = await navigation.evaluate(nav => nav.offsetHeight);
      await page.locator("#spotter-content").evaluate(main => { main.style.minHeight = "150vh"; });
      await page.evaluate(() => window.scrollTo(0, 240));
      await page.waitForFunction(height => document.querySelector("[data-spotter-navigation][data-compact]")?.offsetHeight <= height - 12, expandedHeight);
      assert.equal(await navigation.getByRole("button").count(), navNames.length);
      await page.evaluate(() => window.scrollTo(0, 100));
      await page.waitForFunction(height => document.querySelector("[data-spotter-navigation]:not([data-compact])")?.offsetHeight === height, expandedHeight);
      await page.evaluate(() => window.scrollTo(0, 240));
      await page.waitForFunction(() => !!document.querySelector("[data-spotter-navigation][data-compact]"));
      await navigation.getByRole("button", { name: "Inbox", exact: true }).click();
      await heading("Inbox").waitFor();
      assert.equal(await page.evaluate(() => scrollY), 0);
      assert.equal(await navigation.getAttribute("data-compact"), null);
      await navigation.getByRole("button", { name: "Discover", exact: true }).click();
      await heading(partner.name).waitFor();
      await page.locator("#spotter-content").evaluate(main => { main.style.minHeight = ""; });
      await button("View profile").click();
      await page.getByText("Strength 3× a week", { exact: true }).waitFor();
      assert.equal(await page.getByRole("button", { name: "Report photo" }).count(), 0);
      await button("Close").click();
      await button("Next").click();
      await heading("Mateo").waitFor();
      await button("Previous").click();
      await heading(partner.name).waitFor();
      await button("Filters").click();
      await page.getByLabel("Partner gender").selectOption("woman");
      await button("Apply filters").click();
      await button("Next").click();
      await heading("Janelle").waitFor();
      await button("Previous").click();
      await button("Connect").click();
      await page.getByText("Connection request sent.", { exact: true }).waitFor();
      assert.equal(await page.evaluate(() => spotterFixture.calls.filter(call => call.name === "spotter_connect").length), 1);
      await button("Groups").click();
      await heading("San Francisco Run Club").waitFor();
      await button("Matches").click();
      await heading("Matches").waitFor();
      await button("Requests").click();
      await heading("Requests").waitFor();
      assert.equal(await navigation.getByRole("button", { name: "Matches", exact: true }).getAttribute("aria-current"), "page");
      const cancel = button("Cancel request to " + partner.name);
      await cancel.waitFor();
      await page.evaluate(() => {
        spotterFixture.connections.push({
          id: "incoming-1", status: "pending", direction: "incoming", member: { id: "another-member", name: "Incoming member" }
        });
        spotterFixture.failCancellation = true;
      });
      await button("Refresh").click();
      await button("Accept").waitFor();
      assert.equal(await page.getByRole("button", { name: /^Cancel request/ }).count(), 1);
      await cancel.click();
      await page.getByRole("alert").filter({ hasText: "couldn’t cancel this request" }).waitFor();
      await page.evaluate(() => { spotterFixture.failCancellation = false; });
      await cancel.click();
      await page.getByText("Request canceled.", { exact: true }).waitFor();
      await button("Accept").waitFor();
      assert.equal(await cancel.count(), 0);
      assert.deepEqual(await page.evaluate(() =>
        spotterFixture.calls.filter(call => call.name === "spotter_cancel_request").map(call => call.args)
      ), [{ p_connection_id: "request-1" }, { p_connection_id: "request-1" }]);
      await page.locator("#spotter-network").getByRole("button", { name: "Back", exact: true }).click();
      await heading("Matches").waitFor();
      await button("Profile").click();
      await heading("Synthetic client").waitFor();
      assert.equal(await button("Requests").count(), 0);
      await page.goto(host + "/client-spotter.html#requests");
      await heading("Requests").waitFor();
      assert.equal(await navigation.getByRole("button", { name: "Matches", exact: true }).getAttribute("aria-current"), "page");
      await button("Discover").click();
      await heading(partner.name).waitFor();
      await button("Profile").click();
      await heading("Synthetic client").waitFor();
      await button("Inbox").click();
      await heading("Inbox").waitFor();
      if (width === 320) {
        await page.addStyleTag({ content: "html { font-size: 200%; }" });
        assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
        await navigation.getByRole("button", { name: "Discover", exact: true }).click();
        await heading("Discover").waitFor();
        await navigation.getByRole("button", { name: "Inbox", exact: true }).click();
        await heading("Inbox").waitFor();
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
    const session = await pilot.context().newCDPSession(pilot);
    await session.send("Emulation.setEmulatedMedia", { features: [{ name: "display-mode", value: "standalone" }] });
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
    await pilot.getByRole("heading", {name: "Benicia Run Club", exact: true}).waitFor();
    const pilotNav = pilot.getByRole("navigation", {name: "Spotter sections"});
    assert.deepEqual(await pilotNav.getByRole("button").allTextContents().then(labels => labels.map(label => label.trim())), ["Groups", "Profile"]);
    assert.equal(await pilot.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
    await pilotButton("Review waiver to join").first().click();
    assert.equal(await pilotButton("Agree and join").isDisabled(), true);
    await pilot.getByLabel("I’ve read and agree to this club waiver.").check();
    await pilotButton("Agree and join").click();
    await pilotButton("Open club board").click();
    await pilot.getByText("No posts yet. Start the conversation with your club.").waitFor();
    assert.equal(await pilot.evaluate(() => spotterFixture.calls.some(call => ["spotter_save_profile", "spotter_discover_filtered"].includes(call.name))), false);
    await pilotNav.getByRole("button", {name: "Profile"}).click();
    await pilotButton("Set up workout partner matching").click();
    assert.equal(await pilot.getByLabel("Training ZIP code").inputValue(), "94510");
    await pilot.getByLabel("Training ZIP code").fill("94103");
    await pilotButton("Continue").click();
    await pilot.getByRole("heading", {name: "Training goals", exact: true}).waitFor();
    console.log("PASS Spotter pilot eligibility, club-only enrollment and waiver at mobile width in standalone emulation");

    const signedOut = await browser.newPage();
    await useFixtures(signedOut, null, false);
    await signedOut.goto(host + "/client-spotter.html#groups");
    await signedOut.getByText(/keep workout partner matching off/).waitFor();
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
