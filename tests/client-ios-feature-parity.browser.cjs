// Production client dashboard with synthetic data and no network access.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { chromium, webkit } = require("playwright");

const root = path.resolve(__dirname, "..");
const origin = "https://gruntr-parity.example.test";

function fixture() {
  const date = new Date();
  const day = [date.getFullYear(), String(date.getMonth() + 1).padStart(2, "0"), String(date.getDate()).padStart(2, "0")].join("-");
  const user = { id: "47be049d-0c57-4da3-9056-dc3974a619b7", email: "client@example.test", user_metadata: { full_name: "Sample Athlete" } };
  const previous = {
    id: "previous", client_email: user.email, entry_date: day, workout_title: "Previous strength session",
    exercise_name: "Bench Press", exercise_code: "A1", weight_used: 30, reps: 12, set_number: 1,
    completed_at: date.toISOString()
  };
  const program = { id: "test-program", client_email: user.email, client_name: "Sample Athlete", workouts: [] };
  const workouts = [previous];
  window.paritySaves = [];
  window.parityShares = [];
  window.parityGym = "Fixture Gym";
  Object.defineProperty(navigator, "share", { configurable: true, value: async payload => window.parityShares.push(payload) });
  window.supabase = {
    createClient() {
      const auth = {
        async getSession() { return { data: { session: { user, access_token: "fixture" } } }; },
        async getUser() { return { data: { user } }; },
        async updateUser() { return { data: { user } }; },
        onAuthStateChange() { return { data: { subscription: { unsubscribe() {} } } }; }
      };
      return {
        auth,
        storage: { from() { return {}; } },
        rpc: async () => ({ data: [] }),
        channel() { return { on() { return this; }, subscribe() { return this; } }; },
        removeChannel() {},
        from(table) {
          let write;
          const respond = () => {
            if (table === "client_programs" && !sessionStorage.getItem("ready")) {
              return new Promise(resolve => {
                window.releasePlan = () => {
                  sessionStorage.setItem("ready", "true");
                  resolve({ data: [program] });
                };
              });
            }
            if (write) {
              const completed = write.some(row => row.completed_at);
              window.paritySaves.push(write);
              if (completed && window.failParityFinish) return { error: { message: "Synthetic failure" } };
              const saved = write.map((row, index) => ({ ...row, id: `saved-${index}` }));
              workouts.push(...saved);
              return { data: saved };
            }
            const values = {
              client_programs: [program], client_workout_logs: workouts,
              exercise_library: ["Bird Dog", "Hip Flexor Stretch", "Arm Circles", "Bench Press"].map(name => ({
                name, primary_muscle: "Shoulders", default_sets: 1, default_reps: 8, is_active: true, is_approved: true
              }))
            };
            return { data: values[table] || [] };
          };
          const query = {
            upsert(rows) { write = rows; return this; },
            then(resolve, reject) { return Promise.resolve(respond()).then(resolve, reject); }
          };
          for (const method of ["select", "order", "ilike", "eq", "neq", "is", "not", "in", "gte", "lte", "lt",
            "or", "limit", "range", "single", "maybeSingle", "setHeader", "delete"]) query[method] = () => query;
          return query;
        }
      };
    }
  };
}

(async () => {
  const browser = await (process.env.GRUNTR_WEBKIT ? webkit : chromium).launch({ headless: true });
  try {
    const width = process.env.GRUNTR_WEBKIT ? 390 : 320;
    const context = await browser.newContext({ viewport: { width, height: 844 }, isMobile: true, hasTouch: true, colorScheme: "light" });
    await context.route("**/*", route => {
      const url = new URL(route.request().url());
      if (url.hostname === "cdn.jsdelivr.net" && url.pathname.includes("@supabase")) {
        return route.fulfill({ body: `(${fixture})();`, contentType: "text/javascript" });
      }
      if (url.origin !== origin) return route.abort();
      const file = path.join(root, url.pathname);
      if (!fs.existsSync(file) || !fs.statSync(file).isFile()) return route.fulfill({ status: 404 });
      const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".png": "image/png" };
      return route.fulfill({ path: file, contentType: types[path.extname(file)] });
    });
    const page = await context.newPage();
    page.setDefaultTimeout(10000);
    page.on("dialog", dialog => dialog.accept());
    const errors = [];
    page.on("pageerror", error => errors.push(error.message));
    await page.goto(origin + "/client-dashboard.html");
    const planLoading = page.getByRole("status").filter({ hasText: "Loading your training plan" });
    await planLoading.waitFor({ timeout: 7000 }).catch(async error => {
      throw new Error(JSON.stringify({ errors, loading: await page.locator("#dashboard-loading").textContent(), url: page.url() }), { cause: error });
    });
    await page.getByRole("heading", { name: "Welcome back, Sample." }).waitFor();
    assert.equal(await page.locator(".client-home-workouts-card").isVisible(), false);
    const toggle = page.locator("[data-client-home-theme-toggle]");
    await toggle.click();
    assert.equal(await toggle.getAttribute("aria-label"), "Switch to light mode");
    assert.equal(await toggle.locator("[data-client-theme-sun]").isVisible(), true);
    assert.equal(await toggle.locator("[data-client-theme-moon]").isVisible(), false);
    await toggle.click();
    await page.evaluate(() => releasePlan());
    await planLoading.waitFor({ state: "hidden" });
    await page.locator("[data-client-last-title]").getByText("Previous strength session").waitFor();
    assert.equal(await page.locator(".client-home-workouts-card > section:visible").count(), 2);
    const gymButton = await page.locator("[data-client-home-gym-action]").boundingBox();
    assert.ok(Math.abs(gymButton.x + gymButton.width / 2 - width / 2) <= 3);

    await page.evaluate(() => setClientDashboardTab("notifications"));
    const invite = page.getByRole("link", { name: /Invite a friend/ });
    await invite.click();
    assert.deepEqual(await page.evaluate(() => window.parityShares), [{
      title: "GRUNTR", text: "Join me on GRUNTR.", url: "https://gruntr.app/"
    }]);

    const enterWorkout = async () => {
      await page.evaluate(() => setClientDashboardTab("workouts"));
      await page.locator("#workout-start-title").click();
      await page.locator("[data-session-warmup] summary").waitFor();
    };
    await enterWorkout();
    const warmup = page.locator("[data-session-warmup]:visible");
    const add = warmup.getByRole("button", { name: /Add warm-up exercise/ });
    for (const [exercise, values] of [
      ["Bird Dog", { Sets: "2", Reps: "12" }],
      ["Hip Flexor Stretch", { Minutes: "1", Seconds: "15" }],
      ["Arm Circles", { Sets: "0", Reps: "0" }]
    ]) {
      await add.click();
      const picker = page.getByRole("dialog", { name: "Add exercise" });
      await picker.getByRole("searchbox").fill(exercise);
      await picker.getByRole("button", { name: new RegExp(`^Add ${exercise},`, "i") }).click().catch(async error => {
        throw new Error(await picker.innerText(), { cause: error });
      });
      await warmup.getByRole("button", { name: new RegExp(exercise, "i") }).click();
      for (const [field, value] of Object.entries(values)) await warmup.getByLabel(field, { exact: true }).fill(value);
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
      await warmup.getByRole("button", { name: "Done" }).click();
    }

    await page.reload();
    await page.waitForFunction(() => clientAchievementHistoryStatus !== "loading");
    await enterWorkout();
    await warmup.getByRole("button", { name: "Bird Dog 2 sets · 12 reps" }).waitFor();
    await warmup.getByRole("button", { name: "Hip Flexor Stretch 1 min 15 sec" }).waitFor();
    await warmup.getByRole("button", { name: "Arm Circles Add details" }).waitFor();

    // Exercise the production finish-save path with one synthetic working set.
    await page.evaluate(() => {
      const panel = document.querySelector(".client-workout-panel.is-active");
      panel.insertAdjacentHTML("beforeend", '<div data-test-log></div>');
      const element = panel.querySelector("[data-test-log]");
      const dates = workoutCompletionFields();
      const working = { client_email: activeClientEmail, entry_date: todayDate(), workout_title: panel.dataset.customWorkoutTitle,
        exercise_name: "Bench Press", exercise_code: "EX1", set_type: "working", set_number: 1, weight_used: 30, reps: 8, gym_name: parityGym };
      window.finishParityWorkout = async () => {
        const originalRows = rowsForTrainingLog;
        rowsForTrainingLog = () => [working];
        panel.querySelector("[data-workout-gym]").value = parityGym;
        try {
          return await saveTrainingLogRows(null, [element], null, {
            skipRemovedSetDelete: true, skipLogRefresh: true, workoutCompletion: dates
          });
        } finally {
          rowsForTrainingLog = originalRows;
        }
      };
    });

    assert.equal(await page.evaluate(async () => { window.failParityFinish = true; return (await finishParityWorkout()).saved; }), false);
    assert.equal(await warmup.getByRole("button", { name: /Bird Dog/ }).isVisible(), true);
    assert.equal(await page.evaluate(async () => { window.failParityFinish = false; return (await finishParityWorkout()).saved; }), true);
    const rows = await page.evaluate(() => paritySaves.at(-1));
    const [working, ...warmups] = rows;
    assert.equal(working.exercise_code, "EX1");
    assert.deepEqual(warmups.map(row => [row.exercise_code, row.set_type, row.exercise_name, row.reps, row.duration_seconds, row.notes]), [
      ["WARMUP", "warm_up", "Bird Dog", 12, null, "2 sets · 12 reps"],
      ["WARMUP", "warm_up", "Hip Flexor Stretch", null, 75, "1 min 15 sec"],
      ["WARMUP", "warm_up", "Arm Circles", null, null, null]
    ]);
    assert.ok(warmups.every(row => row.completed_at === working.completed_at));
    await warmup.getByText("0 exercises").waitFor();
    const history = page.locator("#client-training-log-history");
    assert.equal(await history.locator(".client-saved-set-values").filter({ hasText: "2 sets · 12 reps" }).count(), 1);
    assert.equal(await history.locator(".client-saved-set-values").filter({ hasText: "1 min 15 sec" }).count(), 1);
    assert.equal(await history.locator(".client-saved-set-values").filter({ hasText: "Warm-up saved" }).count(), 1);
    assert.deepEqual(errors, []);
    console.log(`PASS dashboard startup, appearance, invite, and workout warm-up at ${width}px`);
  } finally {
    await browser.close();
  }
})().catch(error => { console.error(error); process.exitCode = 1; });
