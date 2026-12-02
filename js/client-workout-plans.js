/* Weekly workout plans for the signed-in client dashboard. */
(function attachWorkoutPlans(root, factory) {
  const api = factory(root);
  if (typeof module === "object" && module.exports) module.exports = api;
  root.FWB_CLIENT_WORKOUT_PLANS = api;
}(typeof globalThis !== "undefined" ? globalThis : this, function createWorkoutPlans(root) {
  "use strict";

  const table = "client_saved_workout_plans";
  const focusSchedules = {
    balanced: {
      2: ["full_body", "full_body"],
      3: ["full_body", "upper_body", "lower_body"],
      4: ["upper_body", "lower_body", "upper_body", "lower_body"],
      5: ["full_body", "upper_body", "lower_body", "upper_body", "lower_body"]
    },
    full_body: {
      2: ["full_body", "full_body"],
      3: ["full_body", "full_body", "full_body"],
      4: ["full_body", "full_body", "full_body", "full_body"],
      5: ["full_body", "full_body", "full_body", "full_body", "full_body"]
    },
    upper_lower: {
      2: ["upper_body", "lower_body"],
      3: ["upper_body", "lower_body", "full_body"],
      4: ["upper_body", "lower_body", "upper_body", "lower_body"],
      5: ["upper_body", "lower_body", "full_body", "upper_body", "lower_body"]
    }
  };
  const focusLabels = { full_body: "Full body", upper_body: "Upper body", lower_body: "Lower body" };
  const experienceIntensity = { beginner: "easy", intermediate: "moderate", advanced: "challenging" };
  const cardioLabels = { before: "Cardio before lifting", after: "Cardio after lifting" };
  let dialog;
  let context;
  let preview;
  let saved = [];
  let busy = false;
  let returnFocus;
  let currentView = "saved";

  function escape(value) {
    return String(value ?? "").replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;")
      .replaceAll('"', "&quot;").replaceAll("'", "&#39;");
  }

  function build(input, generator) {
    const days = Number(input.days);
    const schedule = focusSchedules[input.split]?.[days];
    const format = input.format || "single";
    const intensity = experienceIntensity[input.experience] || input.intensity;
    const cardioPlacement = Object.hasOwn(cardioLabels, input.cardioPlacement) ? input.cardioPlacement : "";
    const warmUpCount = input.warmUpCount === undefined ? 1 : Number(input.warmUpCount);
    const workingSetCount = input.workingSetCount === undefined ? 3 : Number(input.workingSetCount);
    if (!schedule || ![20, 30, 45, 60].includes(Number(input.minutes))
      || !["easy", "moderate", "challenging"].includes(intensity)
      || !["single", "superset", "circuit"].includes(format)
      || !Number.isInteger(warmUpCount) || warmUpCount < 0 || warmUpCount > 3
      || !Number.isInteger(workingSetCount) || workingSetCount < 1 || workingSetCount > 10
      || !Array.isArray(input.equipment) || !generator?.generate) {
      throw new Error("Choose your schedule, format, set counts, time, and equipment.");
    }
    const workouts = schedule.map((focus, index) => {
      try {
        const workout = generator.generate({ ...input, focus, intensity,
          trainingExperience: input.experience === "beginner" ? "new" : "regular", minutes: Number(input.minutes),
          format, ...(input.warmUpCount === undefined ? {} : { warmUpCount }),
          ...(input.workingSetCount === undefined ? {} : { workingSetCount }),
          seed: `${input.seed || Date.now()}:${index}` });
        return { ...workout, day: index + 1, title: `${focusLabels[focus]} · Day ${index + 1}`,
          ...(cardioPlacement ? { cardioPlacement } : {}) };
      } catch (error) {
        throw new Error(`Day ${index + 1}: ${error?.message || "This workout could not be generated."}`);
      }
    });
    return { version: 1, title: `${days}-day ${input.split === "upper_lower" ? "Upper / Lower" : input.split === "full_body" ? "Full Body" : "Balanced Strength"} Plan`,
      days, split: input.split, minutes: Number(input.minutes), intensity,
      equipment: [...input.equipment], format,
      ...(input.trainingGoal && workouts[0]?.trainingGoal ? { trainingGoal: workouts[0].trainingGoal, experience: input.experience } : {}),
      ...(cardioPlacement ? { cardioPlacement } : {}),
      ...(input.warmUpCount === undefined ? {} : { warmUpCount }),
      ...(input.workingSetCount === undefined ? {} : { workingSetCount }), workouts };
  }

  function validPlan(plan) {
    return plan && plan.version === 1 && typeof plan.title === "string"
      && Number.isInteger(plan.days) && plan.days >= 2 && plan.days <= 5
      && Array.isArray(plan.workouts) && plan.workouts.length === plan.days
      && plan.workouts.every((workout) => workout && typeof workout.title === "string"
        && Array.isArray(workout.exercises) && workout.exercises.length > 0
        && workout.exercises.every((exercise) => typeof exercise?.name === "string" && exercise.name.length > 0));
  }

  function readSavedPlan(row) {
    if (validPlan(row.plan)) return { ...row, canSoftDelete: row.plan.source === "gruntr_chatgpt" };
    if (row.plan_kind !== "program") return null;
    let snapshot = row.plan;
    if (!Array.isArray(snapshot?.sessions)) {
      try { snapshot = JSON.parse(row.snapshot_json); } catch { return null; }
    }
    if (!snapshot || String(snapshot.id).toLowerCase() !== String(row.id).toLowerCase() ||
        !Array.isArray(snapshot.sessions) || snapshot.sessions.length < 1 || snapshot.sessions.length > 7) return null;
    const workouts = snapshot.sessions.map(session => {
      const launch = session?.launch;
      if (typeof launch?.title !== "string" || !Array.isArray(launch.exercises) || !launch.exercises.length ||
          launch.exercises.some((exercise) => typeof exercise?.name !== "string" || !exercise.name.trim())) return null;
      const cardioIndex = launch.exercises.findIndex(exercise => exercise.code === "CARDIO");
      const exercises = launch.exercises.filter(exercise => exercise.code !== "CARDIO").map(exercise => ({
        ...exercise, instructions: Array.isArray(exercise.instructions) ? exercise.instructions.join(" ") : exercise.instructions
      }));
      if (!exercises.length) return null;
      return { ...launch, exercises, format: launch.formatRaw || "single", nativeSavedPlan: true,
        ...(cardioIndex === -1 ? {} : {cardioPlacement: cardioIndex === 0 ? "before" : "after"}) };
    });
    if (workouts.some(workout => !workout)) return null;
    const { answers } = snapshot;
    return { ...row, canSoftDelete: true, plan: { title: row.title, days: workouts.length, workouts,
      minutes: Number(answers?.minutes) || 0, format: answers?.formatRaw || "single",
      warmUpCount: answers?.warmUpCount, workingSetCount: answers?.workingSetCount,
      cardioPlacement: answers?.cardioPlacementRaw } };
  }

  function status(message, error = false) {
    const node = dialog?.querySelector("[data-plan-status]");
    if (node) { node.textContent = message; node.classList.toggle("is-error", error); }
  }

  function setBusy(value) {
    busy = value;
    dialog?.setAttribute("aria-busy", String(value));
    dialog?.querySelectorAll("button, input, select").forEach((node) => { node.disabled = value; });
  }

  function formMarkup() {
    return `<form data-plan-form>
      <div class="fwb-plan-progress"><span data-fwb-plan-step-label>Step 1 of 3</span><progress data-fwb-plan-progress max="3" value="1" aria-label="Setup progress"></progress></div>
      <section data-fwb-plan-page>
      <h3 tabindex="-1">Training experience</h3>
      <label>Fitness experience<select name="experience"><option value="beginner">Beginner</option><option value="intermediate" selected>Intermediate</option><option value="advanced">Advanced</option></select></label>
      <label>Fitness goal<select name="trainingGoal"><option value="">Use exercise defaults</option>${(root.FWB_CLIENT_FITNESS_GOALS?.goalOptions || [])
        .map(option => `<option value="${escape(option.value)}">${escape(option.label)}</option>`).join("")}</select></label>
      <label>Current body weight (optional)<input name="bodyWeight" type="number" inputmode="decimal" min="0.1" step="0.1" placeholder="Weight in lb" /><small>Shown in this preview only.</small></label>
      <button type="button" data-fwb-plan-step="1">Continue</button>
      </section>
      <section data-fwb-plan-page hidden>
      <h3 tabindex="-1">Your training week</h3>
      <label>Workouts per week<select name="days"><option value="2">2 days</option><option value="3" selected>3 days</option><option value="4">4 days</option><option value="5">5 days</option></select></label>
      <label>Training focus<select name="split"><option value="balanced">Balanced strength</option><option value="full_body">Full body</option><option value="upper_lower">Upper / lower</option></select></label>
      <label>Strength training time<select name="minutes"><option value="20">20 minutes</option><option value="30" selected>30 minutes</option><option value="45">45 minutes</option><option value="60">60 minutes</option></select></label>
      <label>Add cardio?<select name="cardioPlacement"><option value="">No cardio</option><option value="before">Before the workout</option><option value="after">After the workout</option></select></label>
      <label>Workout format<select name="format"><option value="single">Straight Sets</option><option value="superset">Superset</option><option value="circuit">Circuit</option></select></label>
      <div class="plan-set-counts"><label>Warm-up<select name="warmUpCount">${Array.from({ length: 4 }, (_, count) => `<option value="${count}" ${count === 1 ? "selected" : ""}>${count}</option>`).join("")}</select></label>
      <label>Sets<select name="workingSetCount">${Array.from({ length: 10 }, (_, index) => `<option value="${index + 1}" ${index === 2 ? "selected" : ""}>${index + 1}</option>`).join("")}</select></label></div>
      <fieldset><legend>Equipment available</legend>${(root.FWB_WORKOUT_GENERATOR?.EQUIPMENT_OPTIONS || [])
        .map((item) => `<label class="plan-equipment"><input type="checkbox" name="equipment" value="${escape(item.value)}" ${item.value === "full_gym" ? "checked" : ""}>${escape(item.label)}</label>`).join("")}</fieldset>
      <div class="fwb-plan-step-actions"><button type="button" data-fwb-plan-step="0">Back</button><button type="button" data-fwb-plan-step="2">Continue</button></div>
      </section>
      <section data-fwb-plan-page hidden>
      <h3 tabindex="-1">Health terms and policy</h3>
      <p>GRUNTR Trainer provides exercise guidance. Choose activity appropriate to your health and consult a qualified professional if you have an injury or health condition.</p>
      <a href="fwb-training-privacy.html" target="_blank" rel="noopener">GRUNTR Privacy Policy</a>
      <label class="plan-equipment fwb-plan-health-terms"><input type="checkbox" name="acceptedHealthTerms" required /> I have read and accept the health terms.</label>
      <div class="fwb-plan-step-actions"><button type="button" data-fwb-plan-step="1">Back</button><button class="plan-primary" type="submit">Preview my plan</button></div>
      </section>
    </form><div data-plan-preview></div>`;
  }

  function planMarkup(plan, savedId = "", bodyWeight = "") {
    return `<article class="saved-plan-detail"><h3>${escape(plan.title)}</h3><p>${plan.days} workouts per week · ${escape(({ single: "Straight Sets", superset: "Superset", circuit: "Circuit" })[plan.format] || "Straight Sets")}${plan.workingSetCount === undefined ? "" : ` · ${escape(plan.warmUpCount ?? 1)} warm-up sets · ${escape(plan.workingSetCount)} working sets`}</p>
      ${Object.hasOwn(cardioLabels, plan.cardioPlacement) ? `<p>${cardioLabels[plan.cardioPlacement]}</p>` : ""}
      ${bodyWeight ? `<p>Current body weight: ${escape(bodyWeight)} lb</p>` : ""}
      <div class="saved-plan-days">${plan.workouts.map((workout, index) => `<section class="saved-plan-day"><h4>Day ${index + 1}: ${escape(workout.title.replace(/ · Day \d+$/, ""))}</h4>
        <p>${workout.exercises.length} exercises · About ${Math.round(Number(workout.estimatedMinutes) || plan.minutes)} minutes</p>
        <ul>${workout.exercises.map((exercise) => `<li>${escape(exercise.name)} <span>${escape(workout.workingSetCount === undefined ? (exercise.prescription || `${exercise.sets} sets`) : String(exercise.prescription || `${exercise.sets} sets`).replace(/ x \d+ sets$/i, ` x ${workout.workingSetCount} sets`))}</span></li>`).join("")}</ul>
        ${savedId ? `<button type="button" data-plan-start="${escape(savedId)}" data-plan-day="${index}">Start this workout</button>` : ""}</section>`).join("")}</div>
      ${savedId ? `<button type="button" class="plan-delete" data-plan-delete="${escape(savedId)}">Delete this plan</button>` : '<button type="button" class="plan-primary" data-plan-save>Save Plan</button>'}</article>`;
  }

  function ensureDialog() {
    if (dialog?.isConnected) return dialog;
    dialog = document.createElement("dialog");
    dialog.className = "client-workout-plan-dialog";
    dialog.setAttribute("aria-labelledby", "client-workout-plan-heading");
    dialog.innerHTML = `<div class="plan-dialog-top"><div><p class="plan-kicker">Your training</p><h2 id="client-workout-plan-heading">Workout plans</h2></div><button type="button" data-plan-close aria-label="Close">×</button></div>
      <nav aria-label="Workout plan views"><button type="button" data-plan-view="saved">Saved Plans</button><button type="button" data-plan-view="generate">GRUNTR Trainer</button></nav>
      <p data-plan-status role="status" aria-live="polite"></p><div data-plan-body></div>`;
    dialog.addEventListener("close", () => { returnFocus?.focus?.({ preventScroll: true }); context = null; preview = null; });
    dialog.addEventListener("cancel", (event) => { if (busy) event.preventDefault(); });
    dialog.addEventListener("click", handleClick);
    dialog.addEventListener("submit", handleSubmit);
    dialog.addEventListener("change", (event) => {
      if (!event.target.closest("[data-plan-form]")) return;
      if (event.target.matches('input[name="equipment"]') && event.target.checked) {
        const all = dialog.querySelectorAll('input[name="equipment"]');
        all.forEach((input) => {
          if (input !== event.target && (input.value === "full_gym" || event.target.value === "full_gym")) input.checked = false;
        });
      }
      preview = null;
      const review = dialog.querySelector("[data-plan-preview]");
      if (review) review.innerHTML = "";
      status("Preferences changed. Generate your updated plan before saving.");
    });
    document.body.append(dialog);
    return dialog;
  }

  function showView(view) {
    currentView = view;
    const body = dialog.querySelector("[data-plan-body]");
    dialog.querySelectorAll("[data-plan-view]").forEach((button) => button.classList.toggle("is-active", button.dataset.planView === view));
    if (view === "generate") {
      body.innerHTML = formMarkup();
      const form = body.querySelector("[data-plan-form]");
      const goals = context?.fitnessGoals;
      if (goals?.experience === "new") form.elements.experience.value = "beginner";
      if (root.FWB_CLIENT_FITNESS_GOALS?.repRange(goals?.goal, goals?.experience)) form.elements.trainingGoal.value = goals.goal;
      preview = null;
      status("Choose your schedule to build a reusable weekly plan.");
    } else {
      body.innerHTML = saved.length ? `<div class="saved-plan-list">${saved.map((row) => `<button type="button" data-plan-open="${escape(row.id)}"><strong>${escape(row.title)}</strong><span>${escape(row.plan.days)} workouts per week</span><span aria-hidden="true">→</span></button>`).join("")}</div><div data-plan-detail></div>`
        : '<p class="plan-empty">No saved plans yet. Generate a weekly plan to see it here.</p>';
      status(saved.length ? `${saved.length} saved ${saved.length === 1 ? "plan" : "plans"}` : "Your saved workout plans will appear here.");
    }
  }

  async function load() {
    const current = context;
    const userId = current?.userId;
    if (!userId) throw new Error("Sign in to open your saved workout plans.");
    const loaded = [];
    for (let start = 0; ; start += 100) {
      const { data, error } = await current.supabase.from(table).select("id,title,plan,snapshot_json,plan_kind,created_at")
        .eq("user_id", userId).eq("is_deleted", false).order("created_at", { ascending: false }).order("id")
        .range(start, start + 99);
      if (context !== current || !dialog.open) return;
      if (error) throw error;
      loaded.push(...(data || []).map(readSavedPlan).filter(Boolean));
      if (!data || data.length < 100) break;
    }
    saved = loaded;
  }

  async function open(view, options) {
    ensureDialog();
    if (dialog.open) return;
    context = options;
    returnFocus = options.returnFocus;
    saved = [];
    preview = null;
    dialog.showModal();
    showView(view);
    if (view === "saved") {
      status("Loading saved plans…");
      try { await load(); if (context === options && currentView === "saved") showView("saved"); }
      catch (error) { if (context === options) status(`Could not load plans: ${error.message}`, true); }
    }
  }

  function readForm(form) {
    const data = new FormData(form);
    return { days: Number(data.get("days")), split: data.get("split"), minutes: Number(data.get("minutes")),
      experience: data.get("experience"), trainingGoal: data.get("trainingGoal"), cardioPlacement: data.get("cardioPlacement"),
      format: data.get("format"), warmUpCount: Number(data.get("warmUpCount")),
      workingSetCount: Number(data.get("workingSetCount")), equipment: data.getAll("equipment"),
      library: context.library, history: context.history, seed: `${Date.now()}-${Math.random()}` };
  }

  function handleSubmit(event) {
    if (!event.target.matches("[data-plan-form]") || busy) return;
    event.preventDefault();
    if (event.target.elements.acceptedHealthTerms.closest("[hidden]") || !event.target.elements.acceptedHealthTerms.checked) return;
    try {
      preview = build(readForm(event.target), root.FWB_WORKOUT_GENERATOR);
      dialog.querySelector("[data-plan-preview]").innerHTML = planMarkup(preview, "", event.target.elements.bodyWeight.value);
      status("Review your plan before saving it to Plan Your Routine.");
      dialog.querySelector("[data-plan-preview]").scrollIntoView({ block: "start", behavior: "smooth" });
    } catch (error) { preview = null; dialog.querySelector("[data-plan-preview]").innerHTML = ""; status(error.message, true); }
  }

  async function handleClick(event) {
    if (busy) return;
    if (event.target.closest("[data-plan-close]")) { dialog.close(); return; }
    const step = event.target.closest("[data-fwb-plan-step]");
    if (step) {
      const form = step.form;
      const pages = Array.from(form.querySelectorAll("[data-fwb-plan-page]"));
      const target = Number(step.dataset.fwbPlanStep);
      const current = pages.findIndex(page => !page.hidden);
      if (target > current && Array.from(pages[current].querySelectorAll("input, select")).some(input => !input.reportValidity())) return;
      pages.forEach((page, index) => { page.hidden = index !== target; });
      form.querySelector("[data-fwb-plan-step-label]").textContent = `Step ${target + 1} of ${pages.length}`;
      form.querySelector("[data-fwb-plan-progress]").value = target + 1;
      pages[target].querySelector("h3")?.focus();
      return;
    }
    const viewButton = event.target.closest("[data-plan-view]");
    if (viewButton) {
      const view = viewButton.dataset.planView;
      showView(view);
      if (view === "saved") {
        status("Loading saved plans…");
        try { await load(); if (dialog.open && currentView === "saved") showView("saved"); }
        catch (error) { status(`Could not load plans: ${error.message}`, true); }
      }
      return;
    }
    if (event.target.closest("[data-plan-save]")) {
      if (!validPlan(preview) || !context?.userId) return;
      setBusy(true); status("Saving your plan…");
      try {
        const { data, error } = await context.supabase.from(table)
          .insert({ user_id: context.userId, title: preview.title, plan: preview })
          .select("id,title,plan,created_at").single();
        if (error || !data) throw error || new Error("The plan was not saved.");
        saved.unshift(data); preview = null;
        setBusy(false); showView("saved");
        dialog.querySelector(`[data-plan-open="${data.id}"]`)?.click();
        status("Plan saved. Find it in Workouts → Routines → Plan Your Routine → Saved Plans.");
      } catch (error) { setBusy(false); status(`Could not save plan: ${error.message}`, true); }
      return;
    }
    const openButton = event.target.closest("[data-plan-open]");
    if (openButton) {
      const row = saved.find((item) => item.id === openButton.dataset.planOpen);
      const detail = dialog.querySelector("[data-plan-detail]");
      if (row && detail) { detail.innerHTML = planMarkup(row.plan, row.id); detail.scrollIntoView({ block: "nearest" }); }
      return;
    }
    const startButton = event.target.closest("[data-plan-start]");
    if (startButton) {
      const row = saved.find((item) => item.id === startButton.dataset.planStart);
      const workout = row?.plan?.workouts?.[Number(startButton.dataset.planDay)];
      if (!workout) return;
      try {
        const accepted = await context.onStart(workout);
        if (accepted) { returnFocus = null; dialog.close(); }
      } catch (error) { status(error.message, true); }
      return;
    }
    const deleteButton = event.target.closest("[data-plan-delete]");
    if (deleteButton) {
      const row = saved.find((item) => item.id === deleteButton.dataset.planDelete);
      if (!row || !root.confirm(`Delete ${row.title}? This cannot be undone.`)) return;
      setBusy(true); status("Deleting plan…");
      try {
        const tableQuery = context.supabase.from(table);
        const deletion = row.canSoftDelete ? tableQuery.update({ is_deleted: true }) : tableQuery.delete();
        const { error } = await deletion.eq("id", row.id).eq("user_id", context.userId);
        if (error) throw error;
        saved = saved.filter((item) => item.id !== row.id);
        setBusy(false); showView("saved"); status("Plan deleted.");
      } catch (error) { setBusy(false); status(`Could not delete plan: ${error.message}`, true); }
    }
  }

  return { build, validPlan, readSavedPlan, open };
}));
