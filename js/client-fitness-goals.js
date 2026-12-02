(function (root) {
  "use strict";

  const goalRanges = { strength: [5, 8], muscle: [8, 12], endurance: [12, 18], general: [8, 12] };
  function config(goals, name, workingSets, engine) {
    const range = Object.hasOwn(goalRanges, goals?.goal) && goalRanges[goals.goal];
    if (!range || !["new", "regular"].includes(goals.experience) || !engine?.supportsExercise(name)) return null;
    const [repMin, repMax] = goals.goal === "strength" && goals.experience === "new" ? [8, 12] : range;
    return engine.normalizeConfig({
      enabled: true, exercise_key: engine.exerciseKey(name), rep_min: repMin, rep_max: repMax,
      planned_sets: workingSets, target_rir: goals.experience === "new" ? 3 : 2,
      increment: 2.5, unit: "lb", required_sessions: 2
    });
  }

  function attach(client, user, onUpdate) {
    const dialog = document.getElementById("client-fitness-goals");
    if (!dialog || !user?.id) return null;
    const form = dialog.querySelector("form");
    const dismiss = dialog.querySelector("[data-fitness-goals-dismiss]");
    const shortcuts = document.querySelectorAll("[data-fitness-goals-open]");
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
      if (!loaded || signal.aborted) return;
      form.elements.goal.value = goals?.goal || "";
      form.elements.experience.value = goals?.experience || "";
      feedback.textContent = "";
      dismiss.hidden = mandatory;
      if (!dialog.open) dialog.showModal();
    }

    for (const button of shortcuts) {
      button.addEventListener("click", open, { signal });
    }
    dismiss.addEventListener("click", () => { if (!pending && !mandatory) dialog.close(); }, { signal });
    dialog.addEventListener("cancel", event => { if (pending || mandatory) event.preventDefault(); }, { signal });
    form.addEventListener("submit", async event => {
      event.preventDefault();
      if (pending || !loaded) return;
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
        dialog.close();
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
        for (const button of shortcuts) button.hidden = false;
        onUpdate(goals);
        if (mandatory || new URLSearchParams(location.search).get("fitness_goals") === "1") {
          open();
          const url = new URL(location.href);
          url.searchParams.delete("fitness_goals");
          history.replaceState(history.state, "", url.pathname + url.search + url.hash);
        }
      } catch (_) { /* Opening the dashboard remains available offline. */ }
    })();

    return { ready, destroy() {
      controller.abort();
      for (const button of shortcuts) button.hidden = true;
      if (dialog.open) dialog.close();
    } };
  }

  const api = { attach, config };
  if (typeof module === "object" && module.exports) module.exports = api;
  else root.FWB_CLIENT_FITNESS_GOALS = api;
}(globalThis));
