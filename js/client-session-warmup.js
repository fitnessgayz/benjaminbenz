(() => {
  const fields = [["sets", "Sets"], ["reps", "Reps"], ["minutes", "Minutes"], ["seconds", "Seconds"]];
  const memory = new Map();
  const storageKey = (key) => `gruntr.web-warm-up.v1:${key}`;
  const editors = new WeakMap();

  function entries(key) {
    if (!key) return [];
    if (memory.has(key)) return memory.get(key);
    try {
      const stored = JSON.parse(localStorage.getItem(storageKey(key)) || "[]");
      return Array.isArray(stored) ? stored.filter((item) => typeof item?.name === "string" && item.name.trim()) : [];
    } catch {
      return [];
    }
  }

  function store(key, exercises) {
    if (!key) return;
    try {
      if (exercises.length) localStorage.setItem(storageKey(key), JSON.stringify(exercises));
      else localStorage.removeItem(storageKey(key));
      memory.delete(key);
    } catch {
      memory.set(key, exercises);
    }
  }

  function count(value) {
    return Number.isSafeInteger(Number(value)) ? Math.max(0, Math.min(32767, Number(value))) : 0;
  }

  function description(entry) {
    const sets = count(entry.sets);
    const reps = count(entry.reps);
    const minutes = count(entry.minutes);
    const seconds = Math.min(59, count(entry.seconds));
    return [
      sets && `${sets} ${sets === 1 ? "set" : "sets"}`,
      reps && `${reps} ${reps === 1 ? "rep" : "reps"}`,
      [minutes && `${minutes} min`, seconds && `${seconds} sec`].filter(Boolean).join(" ")
    ].filter(Boolean).join(" · ");
  }

  function markup() {
    return `<details class="client-session-warmup" data-session-warmup open>
      <summary><strong>Warm-up</strong><span data-session-warmup-count>0 exercises</span></summary>
      <div class="client-session-warmup-content">
        <ul data-session-warmup-list aria-label="Warm-up exercises"></ul>
        <button type="button" data-session-warmup-add>+ Add warm-up exercise</button>
        <p data-session-warmup-status role="status" hidden></p>
      </div>
    </details>`;
  }

  function editor(entry, index) {
    const form = document.createElement("form");
    form.dataset.sessionWarmupEditor = index;
    form.setAttribute("aria-label", `Edit ${entry.name}`);
    form.innerHTML = `<div class="client-session-warmup-fields">${fields.map(([field, label]) =>
      `<label>${label}<input name="${field}" type="number" min="0" max="${field === "seconds" ? 59 : 32767}" step="1" inputmode="numeric" placeholder="0"></label>`
    ).join("")}</div>
    <div class="client-session-warmup-actions">
      <button type="button" data-session-warmup-remove>Remove</button>
      <button type="submit">Done</button>
    </div>`;
    for (const [field] of fields) form.elements[field].value = count(entry[field]) || "";
    return form;
  }

  function render(panel, key) {
    const section = panel?.querySelector("[data-session-warmup]");
    if (!section) return;
    if (section.dataset.warmupContext !== key) {
      editors.delete(section);
      section.dataset.warmupContext = key;
    }
    const exercises = entries(key);
    section.querySelector("[data-session-warmup-count]").textContent =
      `${exercises.length} ${exercises.length === 1 ? "exercise" : "exercises"}`;
    section.querySelector("[data-session-warmup-add]").disabled = !key;
    const status = section.querySelector("[data-session-warmup-status]");
    status.hidden = true;
    status.textContent = "";
    section.querySelector("[data-session-warmup-list]").replaceChildren(...exercises.map((entry, index) => {
      const item = document.createElement("li");
      const button = document.createElement("button");
      const name = document.createElement("strong");
      const values = document.createElement("span");
      const expanded = editors.get(section) === index;
      button.type = "button";
      button.dataset.sessionWarmupEdit = index;
      button.setAttribute("aria-expanded", String(expanded));
      name.textContent = entry.name;
      values.textContent = description(entry) || "Add details";
      button.append(name, values);
      item.append(button);
      if (expanded) item.append(editor(entry, index));
      return item;
    }));
  }

  function install({ keyForPanel, openLibrary }) {
    function context(target) {
      const section = target.closest("[data-session-warmup]");
      const panel = section?.closest(".client-workout-panel");
      if (!panel) return {};
      return { section, panel, key: keyForPanel(panel) };
    }

    document.addEventListener("click", (event) => {
      const button = event.target.closest("[data-session-warmup-add], [data-session-warmup-edit], [data-session-warmup-remove]");
      if (!button) return;
      const { section, panel, key } = context(button);
      if (!key || panel.dataset.workoutFinishing === "true") return;

      function showStatus(message) {
        const status = section.querySelector("[data-session-warmup-status]");
        status.hidden = false;
        status.textContent = message;
      }

      if (button.hasAttribute("data-session-warmup-add")) {
        const opened = openLibrary(button, (selection) => {
          if (!panel.isConnected || keyForPanel(panel) !== key || panel.dataset.workoutFinishing === "true") return;
          const name = String(selection || "").trim();
          if (!name) return;
          const exercises = entries(key);
          if (exercises.some((entry) => entry.name.toLowerCase() === name.toLowerCase())) {
            showStatus(`${name} is already in this warm-up.`);
            return;
          }
          store(key, [...exercises, { name }]);
          render(panel, key);
          section.querySelector(`[data-session-warmup-edit="${exercises.length}"]`)?.focus();
        });
        if (!opened) showStatus("The exercise library is unavailable. Try again in a moment.");
        return;
      }

      const index = Number(button.dataset.sessionWarmupEdit ??
        button.closest("form").dataset.sessionWarmupEditor);
      if (button.hasAttribute("data-session-warmup-remove")) {
        store(key, entries(key).filter((_, position) => position !== index));
        editors.delete(section);
        render(panel, key);
        (section.querySelector(`[data-session-warmup-edit="${index}"]`) ||
          section.querySelector("[data-session-warmup-add]")).focus();
        return;
      }

      if (editors.get(section) === index) editors.delete(section);
      else editors.set(section, index);
      render(panel, key);
      section.querySelector(`[data-session-warmup-edit="${index}"]`)?.focus();
    });

    function saveEditor(form, key) {
      const index = Number(form.dataset.sessionWarmupEditor);
      const values = Object.fromEntries(fields.map(([field]) => [field, count(form.elements[field].value)]));
      store(key, entries(key).map((entry, position) => position === index ? { ...entry, ...values } : entry));
      return index;
    }

    document.addEventListener("input", (event) => {
      const form = event.target.closest("form[data-session-warmup-editor]");
      if (!form || ![...form.elements].every((control) => control.validity.valid)) return;
      const { key, panel } = context(form);
      if (key && panel.dataset.workoutFinishing !== "true") saveEditor(form, key);
    });

    document.addEventListener("submit", (event) => {
      const form = event.target.closest("form[data-session-warmup-editor]");
      if (!form) return;
      event.preventDefault();
      const { section, panel, key } = context(form);
      if (!key || panel.dataset.workoutFinishing === "true") return;
      const index = saveEditor(form, key);
      editors.delete(section);
      render(panel, key);
      section.querySelector(`[data-session-warmup-edit="${index}"]`)?.focus();
    });
  }

  function rows(key, source, { code, setType, setNumberBase }) {
    const { client_email, entry_date, workout_title, gym_name, session_id } = source;
    return entries(key).map((entry, index) => ({
      client_email, entry_date, workout_title, gym_name,
      ...(session_id ? { session_id } : {}),
      exercise_code: code,
      exercise_name: entry.name,
      set_type: setType,
      set_number: setNumberBase + index + 1,
      weight_used: 0,
      reps: count(entry.reps) || null,
      duration_seconds: count(entry.minutes) * 60 + Math.min(59, count(entry.seconds)) || null,
      notes: description(entry) || null
    }));
  }

  globalThis.GRUNTR_WORKOUT_WARMUP = {
    markup, render, install, rows,
    hasEntries: (key) => entries(key).length > 0,
    clear: (panel, key) => {
      store(key, []);
      render(panel, key);
    }
  };
})();
