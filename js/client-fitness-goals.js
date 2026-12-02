(function (root) {
  "use strict";

  const goalOptions = [
    { value: "strength", label: "Build strength" },
    { value: "muscle", label: "Build muscle" },
    { value: "endurance", label: "Improve muscular endurance" },
    { value: "general", label: "General fitness" }
  ];
  function repRange(goal, experience) {
    switch (goal) {
      case "strength": return experience === "new" ? [8, 12] : [5, 8];
      case "muscle":
      case "general": return [8, 12];
      case "endurance": return [12, 18];
      default: return null;
    }
  }

  function config(goals, name, workingSets, engine) {
    if (!["new", "regular"].includes(goals?.experience) || !engine?.supportsExercise(name)) return null;
    const range = repRange(goals.goal, goals.experience);
    if (!range) return null;
    const [repMin, repMax] = range;
    return engine.normalizeConfig({
      enabled: true, exercise_key: engine.exerciseKey(name), rep_min: repMin, rep_max: repMax,
      planned_sets: workingSets, target_rir: goals.experience === "new" ? 3 : 2,
      increment: 2.5, unit: "lb", required_sessions: 2
    });
  }

  function attach(client, user, onUpdate, onCreateProgram) {
    const dialog = document.getElementById("client-fitness-goals");
    if (!dialog || !user?.id) return null;
    const questions = dialog.querySelector("[data-fitness-goals-questions]");
    const next = dialog.querySelector("[data-fitness-goals-next]");
    const nextTitle = document.getElementById("client-fitness-goals-next-title");
    const form = questions.querySelector("form");
    const dismiss = dialog.querySelector("[data-fitness-goals-dismiss]");
    const shortcuts = () => document.querySelectorAll("[data-fitness-goals-open]");
    const feedback = dialog.querySelector("[role=status]");
    const submit = form.querySelector('[type="submit"]');
    const controller = new AbortController();
    const { signal } = controller;
    const ownRow = () => client.from("client_fitness_goals");
    let goals = null;
    let loaded = false;
    let mandatory = false;
    let pending = false;

    function open() {
      if (!loaded || signal.aborted || dialog.open) return;
      questions.hidden = false;
      next.hidden = true;
      dialog.setAttribute("aria-labelledby", "client-fitness-goals-title");
      form.elements.goal.value = goals?.goal || "";
      form.elements.experience.value = goals?.experience || "";
      feedback.textContent = "";
      dismiss.hidden = mandatory;
      dialog.showModal();
    }

    function showShortcuts() {
      if (loaded) for (const button of shortcuts()) button.hidden = false;
    }

    document.addEventListener("click", event => {
      if (event.target.closest?.("[data-fitness-goals-open]")) open();
    }, { signal });
    dismiss.addEventListener("click", () => { if (!pending && !mandatory) dialog.close(); }, { signal });
    dialog.addEventListener("cancel", event => { if (pending || mandatory) event.preventDefault(); }, { signal });
    next.querySelector("[data-fitness-goals-later]").addEventListener("click", () => dialog.close(), { signal });
    next.querySelector("[data-fitness-goals-create]").addEventListener("click", () => {
      dialog.close();
      onCreateProgram?.();
    }, { signal });
    form.addEventListener("submit", async event => {
      event.preventDefault();
      if (pending || !loaded || questions.hidden) return;
      const firstSave = !goals?.goal;
      const values = { goal: form.elements.goal.value, experience: form.elements.experience.value };
      pending = true;
      submit.disabled = dismiss.disabled = true;
      try {
        let result = await ownRow().update(values).eq("user_id", user.id).select("user_id").maybeSingle();
        if (!result.error && !result.data) {
          result = await ownRow().insert(values);
          if (result.error?.code === "23505") result = await ownRow().update(values).eq("user_id", user.id);
        }
        if (result.error) throw result.error;
        if (signal.aborted) return;
        goals = values;
        mandatory = false;
        onUpdate(goals);
        if (firstSave && onCreateProgram) {
          questions.hidden = true;
          next.hidden = false;
          dialog.setAttribute("aria-labelledby", nextTitle.id);
          nextTitle.focus();
        } else {
          dialog.close();
        }
      } catch (_) {
        if (!signal.aborted) feedback.textContent = "Couldn’t save your fitness goals. Try again.";
      } finally {
        pending = false;
        submit.disabled = dismiss.disabled = false;
      }
    }, { signal });

    const ready = (async () => {
      try {
        const result = await ownRow().select("goal,experience,first_login_required").eq("user_id", user.id).maybeSingle();
        if (result.error || signal.aborted) return;
        goals = result.data;
        mandatory = (!goals || goals.first_login_required) && !goals?.goal;
        loaded = true;
        showShortcuts();
        onUpdate(goals);
        if (mandatory || new URLSearchParams(location.search).get("fitness_goals") === "1") {
          open();
          const url = new URL(location.href);
          url.searchParams.delete("fitness_goals");
          history.replaceState(history.state, "", url.pathname + url.search + url.hash);
        }
      } catch (_) { /* Opening the dashboard remains available offline. */ }
    })();

    return { ready, showShortcuts, destroy() {
      controller.abort();
      for (const button of shortcuts()) button.hidden = true;
      if (dialog.open) dialog.close();
    } };
  }

  const api = { attach, config, goalOptions, repRange };
  if (typeof module === "object" && module.exports) module.exports = api;
  else root.FWB_CLIENT_FITNESS_GOALS = api;
}(globalThis));
