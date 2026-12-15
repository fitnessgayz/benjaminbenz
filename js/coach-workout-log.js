const coachWorkoutConfig = window.FWB_SUPABASE_CONFIG || {};
const coachWorkoutEmails = ["benjaminbenz.fit@gmail.com"];
const coachWorkoutLoginUrl = "coach-login.html?return_to=%2Fcoach-workout-log.html";
const coachWorkoutAutosaveDelayMs = 10000;
const coachWorkoutWarmUpSetNumberBase = 1000;
const coachWorkoutWarmUpSetType = "warm_up";
const coachWorkoutWorkingSetType = "working";
const coachWorkoutDraftMaxAgeMs = 7 * 24 * 60 * 60 * 1000;
const coachWorkoutDraftStorageKey = "fwb_coach_session_logger_draft_v1";
const coachWorkoutDraftVersion = 2;
const coachWorkoutActiveContextStorageKey = "fwb_coach_session_logger_active_context_v2";
const hasCoachWorkoutConfig = Boolean(
  coachWorkoutConfig.url &&
  coachWorkoutConfig.anonKey &&
  !coachWorkoutConfig.url.includes("PASTE_") &&
  !coachWorkoutConfig.anonKey.includes("PASTE_")
);
const coachWorkoutSupabase = hasCoachWorkoutConfig && window.supabase
  ? window.supabase.createClient(coachWorkoutConfig.url, coachWorkoutConfig.anonKey, {
      auth: { storage: window.FWB_AUTH_SESSION.storage, persistSession: true, autoRefreshToken: true, detectSessionInUrl: true }
    })
  : null;

let coachWorkoutPrograms = [];
let coachWorkoutExerciseLibrary = [];
let coachWorkoutLibraryLimit = 40;
let coachWorkoutLibraryTrigger = null;
let coachWorkoutLibraryScroll = 0;
let coachWorkoutExerciseId = 0;
let coachWorkoutGroupId = 0;
let coachWorkoutAutosaveTimer = null;
let coachWorkoutAutosaveInFlight = false;
let coachWorkoutAutosaveQueued = false;
let coachWorkoutAutosaveQueuedEpoch = null;
let coachWorkoutChangeRevision = 0;
let coachWorkoutLastSavedSignature = "";
let coachWorkoutPendingDeletes = [];
let coachWorkoutPendingDeleteRevision = 0;
let coachWorkoutSaveEpoch = 0;
let coachWorkoutDraftOwner = "";
let coachWorkoutActiveContext = { clientEmail: "", entryDate: "" };
const coachWorkoutDraftMemory = new Map();
let coachWorkoutPreviousHistory = new Map();
let coachWorkoutPersonalBests = new Map();
let coachWorkoutPreviousHistoryStatus = "idle";
let coachWorkoutPreviousHistoryRequest = 0;
const coachWorkoutRestRowIds = new WeakMap();
const coachWorkoutWeightCopies = new WeakMap();
let coachWorkoutRestRowId = 0;
const coachWorkoutElapsedStorageKey = "fwb_coach_logger_started_v1";
let coachWorkoutElapsedTimer = null;

function normalizeCoachWorkoutEmail(value) {
  return String(value || "").trim().toLowerCase();
}

function coachWorkoutGymValue() {
  return String(document.getElementById("coach-workout-gym")?.value || "")
    .trim().replace(/\s+/g, " ").slice(0, 80);
}

function isCoachWorkoutEmail(email) {
  return coachWorkoutEmails.includes(normalizeCoachWorkoutEmail(email));
}

function escapeCoachWorkoutHtml(value) {
  return String(value ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#039;");
}

function coachWorkoutToday() {
  const now = new Date();
  const localDate = new Date(now.getTime() - now.getTimezoneOffset() * 60000);

  return localDate.toISOString().slice(0, 10);
}

function setCoachWorkoutAccessStatus(message, isError = false) {
  const status = document.getElementById("coach-workout-access-status");

  if (!status) {
    return;
  }

  status.textContent = message;
  status.classList.toggle("is-error", isError);
}

function setCoachWorkoutStatus(message, isError = false) {
  const status = document.getElementById("coach-workout-status");

  if (!status) {
    return;
  }

  status.textContent = message;
  status.classList.toggle("is-error", isError);
}

function redirectToCoachWorkoutLogin() {
  window.location.replace(coachWorkoutLoginUrl);
}

async function restoreCoachWorkoutUser() {
  try {
    const { data, error } = await coachWorkoutSupabase.auth.getUser();
    if (error) throw error;

    const user = data?.user;
    if (!user) redirectToCoachWorkoutLogin();
    return user || null;
  } catch (error) {
    if (window.FWB_AUTH_SESSION.requiresLogin(error)) {
      redirectToCoachWorkoutLogin();
    } else {
      setCoachWorkoutAccessStatus(
        "We couldn't confirm your sign-in. Check your connection and refresh this page to try again.",
        true
      );
    }
    return null;
  }
}

function activeCoachWorkoutClients() {
  const clientsByEmail = new Map();

  coachWorkoutPrograms
    .filter((program) => program.active !== false && program.client_archived !== true)
    .forEach((program) => {
      const email = normalizeCoachWorkoutEmail(program.client_email);

      if (!email) {
        return;
      }

      const existing = clientsByEmail.get(email);
      const programDate = String(program.updated_at || program.created_at || "");
      const existingDate = String(existing?.updated_at || existing?.created_at || "");

      if (!existing || programDate > existingDate) {
        clientsByEmail.set(email, program);
      }
    });

  return Array.from(clientsByEmail.values())
    .sort((a, b) => String(a.client_name || a.client_email).localeCompare(String(b.client_name || b.client_email)));
}

function coachWorkoutClientNameOptions() {
  const clients = activeCoachWorkoutClients();
  return clients.map(client => {
    const name = String(client.client_name || client.client_email).trim();
    const duplicates = clients.filter(item => String(item.client_name || item.client_email).trim().toLowerCase() === name.toLowerCase()).length;
    return { email: normalizeCoachWorkoutEmail(client.client_email), name,
      value: duplicates > 1 ? `${name} — ${client.client_email}` : name };
  });
}

function updateCoachWorkoutClientViewLink() {
  const link = document.getElementById("coach-workout-client-view");
  if (!link) return;
  const email = normalizeCoachWorkoutEmail(document.getElementById("coach-workout-client")?.value);
  const client = activeCoachWorkoutClients().find((program) => normalizeCoachWorkoutEmail(program.client_email) === email);
  link.hidden = !client;
  if (client) {
    link.href = `client-dashboard.html?v=manual-sessions-1&client=${encodeURIComponent(email)}`;
    link.setAttribute("aria-label", `View ${client.client_name || email}'s client page (opens in a new tab)`);
  } else {
    link.removeAttribute("href");
    link.removeAttribute("aria-label");
  }
}

function syncCoachWorkoutClientName() {
  updateCoachWorkoutClientViewLink();
  const input = document.getElementById("coach-workout-client-name");
  if (!input) return;
  const email = normalizeCoachWorkoutEmail(document.getElementById("coach-workout-client")?.value);
  input.value = coachWorkoutClientNameOptions().find(client => client.email === email)?.value || "";
  input.setCustomValidity("");
}

function handleCoachWorkoutClientNameInput(input) {
  const select = document.getElementById("coach-workout-client");
  if (!select) return;
  const query = input.value.trim().toLowerCase();
  const match = coachWorkoutClientNameOptions().find(client => client.value.toLowerCase() === query || client.email === query);
  input.setCustomValidity(query && !match ? "Choose an active client from the suggestions to save this workout." : "");
  const email = match?.email || "";
  if (select.value !== email) {
    select.value = email;
    // Clear the old client immediately so typing cannot save to the previous client.
    switchCoachWorkoutContext();
  }
}

function renderCoachWorkoutClients() {
  const select = document.getElementById("coach-workout-client");

  if (!select) {
    return;
  }

  const currentEmail = normalizeCoachWorkoutEmail(select.value);
  const clients = activeCoachWorkoutClients();
  const options = clients.map((program) => new Option(
    `${program.client_name || "Client"} — ${program.client_email}`,
    normalizeCoachWorkoutEmail(program.client_email)
  ));

  select.replaceChildren(new Option("Choose a client", ""), ...options);
  select.value = clients.some((program) => normalizeCoachWorkoutEmail(program.client_email) === currentEmail)
    ? currentEmail
    : "";
  const suggestions = document.getElementById("coach-workout-client-suggestions");
  suggestions?.replaceChildren(...coachWorkoutClientNameOptions().map(client => new Option(client.email, client.value)));
  syncCoachWorkoutClientName();
}

function closeCoachWorkoutSuggestions(exceptInput = null) {
  document.querySelectorAll("[data-coach-workout-suggestions]").forEach((menu) => {
    const editor = menu.closest("[data-coach-workout-exercise], [data-coach-grouped-name-row]");
    const input = editor?.querySelector("[data-coach-workout-name], [data-coach-grouped-name]");

    if (input === exceptInput) {
      return;
    }

    menu.hidden = true;
    input?.setAttribute("aria-expanded", "false");
  });
}

function coachWorkoutMuscleLabel(exercise) {
  const secondaryMuscles = Array.isArray(exercise?.secondary_muscles)
    ? exercise.secondary_muscles : [];
  const seen = new Set();

  return [exercise?.primary_muscle, ...secondaryMuscles]
    .map((muscle) => String(muscle || "").trim())
    .filter((muscle) => {
      const key = muscle.toLowerCase();
      if (!key || seen.has(key)) return false;
      seen.add(key);
      return true;
    })
    .map((muscle) => muscle
      .replace(/[_-]+/g, " ")
      .replace(/\b\w/g, (letter) => letter.toUpperCase()))
    .join(" · ");
}

function coachWorkoutApprovedMedia(value, motion = false) {
  try {
    const url = new URL(value);
    const storage = new URL(coachWorkoutConfig.url);
    const approved = motion
      ? /^\/storage\/v1\/object\/public\/exercise-images\/approved\/\d{4}-\d{2}-\d{2}\/motion-webp\/[a-z0-9-]+\.webp$/i
      : /^\/storage\/v1\/object\/public\/exercise-images\/(?:anatomy\/\d{4}-\d{2}-\d{2}|approved\/\d{4}-\d{2}-\d{2}\/webp-768)\/[a-z0-9-]+\.webp$/i;
    return url.protocol === "https:" && url.origin === storage.origin && !url.username && !url.password
      && approved.test(url.pathname) ? url.href : "";
  } catch { return ""; }
}

function coachWorkoutMediaForGroup(group) {
  return group.flatMap(({ exercise }) => {
    const name = exercise.querySelector("[data-coach-workout-name]")?.value.trim();
    const entry = name && coachWorkoutExerciseLibrary.find((item) => item.is_active !== false &&
      normalizeCoachWorkoutHistoryName(item.name) === normalizeCoachWorkoutHistoryName(name));
    if (!entry) return [];
    return [{ name, image: coachWorkoutApprovedMedia(entry.image_url), motion: coachWorkoutApprovedMedia(entry.motion_url, true), guide: String(entry.instructions || "").trim() }];
  });
}

function refreshCoachWorkoutMedia(card, group) {
  const artwork = card.querySelector("[data-coach-gcoach-art]");
  const guide = card.querySelector("[data-coach-gcoach-guide]");
  if (!artwork || !guide) return;
  const media = coachWorkoutMediaForGroup(group);
  const key = JSON.stringify(media);
  if (artwork.dataset.mediaKey === key) return;
  artwork.dataset.mediaKey = key;
  const photos = media.filter((item) => item.image);
  artwork.hidden = !photos.length;
  artwork.innerHTML = photos.map(({ image, name }) => `<img src="${escapeCoachWorkoutHtml(image)}" alt="${escapeCoachWorkoutHtml(`${name} exercise illustration`)}" loading="lazy" decoding="async">`).join("");
  const guides = media.filter(({ guide: text, motion }) => text || motion);
  guide.hidden = !guides.length;
  guide.querySelector("div").innerHTML = guides.map(({ name, guide: text, motion }) =>
    `<section><strong>${escapeCoachWorkoutHtml(name)}</strong>${text ? `<p>${escapeCoachWorkoutHtml(text)}</p>` : ""}${motion ? `<a href="${escapeCoachWorkoutHtml(motion)}" target="_blank" rel="noopener">Watch demo</a>` : ""}</section>`
  ).join("");
}

function renderCoachWorkoutSuggestions(input) {
  const editor = input?.closest("[data-coach-workout-exercise], [data-coach-grouped-name-row]");
  const menu = editor?.querySelector("[data-coach-workout-suggestions]");

  if (!input || !menu) {
    return;
  }

  const query = input.value.trim().toLowerCase();
  const matches = coachWorkoutExerciseLibrary
    .filter((item) => item.is_active !== false && (!query || String(item.name || "").toLowerCase().includes(query)))
    .sort((a, b) => {
      const aName = String(a.name || "").toLowerCase();
      const bName = String(b.name || "").toLowerCase();
      const aStarts = query && aName.startsWith(query) ? 0 : 1;
      const bStarts = query && bName.startsWith(query) ? 0 : 1;

      return aStarts - bStarts || aName.localeCompare(bName);
    })
    .slice(0, 16);

  menu.innerHTML = matches.map((item) => {
    const muscleLabel = coachWorkoutMuscleLabel(item);
    return `
      <button type="button" role="option" data-coach-workout-suggestion="${escapeCoachWorkoutHtml(item.name)}">
        <strong>${escapeCoachWorkoutHtml(item.name)}</strong>
        ${muscleLabel ? `<span>${escapeCoachWorkoutHtml(muscleLabel)}</span>` : ""}
      </button>
    `;
  }).join("");
  menu.hidden = matches.length === 0;
  input.setAttribute("aria-expanded", String(matches.length > 0));
  closeCoachWorkoutSuggestions(input);
}

function coachWorkoutFormatValue() {
  return document.querySelector('input[name="coach_workout_format"]:checked')?.value || "single";
}

function syncCoachWorkoutToolLabels() {
  const gym = document.querySelector("[data-coach-gym-label]");
  const format = document.querySelector("[data-coach-format-label]");
  if (gym) gym.textContent = coachWorkoutGymValue() || "Gym";
  if (format) format.textContent = { single: "Straight Sets", superset: "Superset", circuit: "Circuit" }[coachWorkoutFormatValue()] || "Format";
}

function coachWorkoutLibraryMatches(catalog, query) {
  const words = normalizeCoachWorkoutHistoryName(query).split(" ").filter(Boolean);
  return catalog.filter((entry) => {
    if (entry.is_active === false || !String(entry.name || "").trim()) return false;
    const search = normalizeCoachWorkoutHistoryName(`${entry.name} ${coachWorkoutMuscleLabel(entry)}`);
    return words.every((word) => search.includes(word));
  }).sort((a, b) => a.name.localeCompare(b.name));
}

function renderCoachWorkoutLibrary() {
  const search = document.getElementById("coach-workout-library-search");
  const list = document.getElementById("coach-workout-library-results");
  if (!search || !list) return;
  const results = coachWorkoutLibraryMatches(coachWorkoutExerciseLibrary, search.value);
  const visible = results.slice(0, coachWorkoutLibraryLimit);
  const panel = list.closest("#coach-workout-library-panel");
  panel.querySelector("[data-coach-workout-library-status]").textContent = results.length
    ? `${visible.length === results.length ? results.length : `${visible.length} of ${results.length}`} exercises`
    : "No matching exercises";
  panel.querySelector("[data-coach-workout-library-more]").hidden = visible.length === results.length;
  list.innerHTML = visible.map(({ name, primary_muscle, secondary_muscles }) => {
    const muscles = coachWorkoutMuscleLabel({ primary_muscle, secondary_muscles });
    return `<li><button type="button" data-coach-library-add="${escapeCoachWorkoutHtml(name)}" aria-label="Add ${escapeCoachWorkoutHtml(name)}"><span><strong>${escapeCoachWorkoutHtml(name)}</strong>${muscles ? `<small>${escapeCoachWorkoutHtml(muscles)}</small>` : ""}</span><span aria-hidden="true">＋</span></button></li>`;
  }).join("");
}

function showCoachWorkoutExercisePicker(open, trigger = null) {
  const workout = document.getElementById("coach-workout-main-panel");
  const picker = document.getElementById("coach-workout-library-panel");
  const scroll = workout?.querySelector(".coach-gcoach-workout-scroll");
  if (!workout || !picker || !scroll) return;
  if (open) {
    coachWorkoutLibraryTrigger = trigger;
    coachWorkoutLibraryScroll = scroll.scrollTop;
  }
  workout.hidden = open;
  picker.hidden = !open;
  document.getElementById("coach-workout-save").hidden = open;
  if (open) {
    renderCoachWorkoutLibrary();
    picker.scrollTop = 0;
    document.getElementById("coach-workout-library-close")?.focus({ preventScroll: true });
  } else {
    scroll.scrollTop = coachWorkoutLibraryScroll;
    coachWorkoutLibraryTrigger?.focus({ preventScroll: true });
    coachWorkoutLibraryTrigger = null;
  }
}

function addCoachWorkoutLibraryExercise(name = "") {
  const items = coachWorkoutExerciseElements();
  const nameField = (exercise) => exercise.querySelector("[data-coach-workout-name]");
  const duplicate = name && items.find((exercise) => normalizeCoachWorkoutHistoryName(nameField(exercise)?.value) === normalizeCoachWorkoutHistoryName(name));
  showCoachWorkoutExercisePicker(false);
  const carousel = document.getElementById("coach-workout-carousel");
  if (carousel) carousel.dataset.coachWorkoutStarted = "true";
  let target = duplicate;
  if (!target) {
    target = items.find((exercise) => !nameField(exercise)?.value.trim());
    if (target) nameField(target).value = name;
    else target = addCoachWorkoutExercise({ name });
    renderCoachWorkoutCardLayout();
    scheduleCoachWorkoutAutosave();
    if (name) setCoachWorkoutStatus(`Added ${name}.`);
  } else setCoachWorkoutStatus(`${name} is already in this workout. Add a set to its existing card.`);
  const index = coachWorkoutExerciseElements().indexOf(target);
  if (!name) focusCoachWorkoutVisibleField(index, "name");
  else Array.from(document.querySelectorAll("[data-coach-workout-group-card]"))
    .find((card) => coachWorkoutGroupedExerciseIndexes(card).includes(index))
    ?.querySelector("[data-coach-grouped-name-toggle]")?.focus();
}

function handleCoachWorkoutExercisePicker() {
  const search = document.getElementById("coach-workout-library-search");
  const panel = document.getElementById("coach-workout-library-panel");
  if (!panel || !search) return;
  document.getElementById("coach-workout-library-close")?.addEventListener("click", () => showCoachWorkoutExercisePicker(false));
  panel.addEventListener("keydown", (event) => {
    if (event.key !== "Escape") return;
    event.preventDefault();
    showCoachWorkoutExercisePicker(false);
  });
  search.addEventListener("input", () => { coachWorkoutLibraryLimit = 40; renderCoachWorkoutLibrary(); });
  search.addEventListener("keydown", (event) => { if (event.key === "Enter") event.preventDefault(); });
  panel.addEventListener("click", (event) => {
    const add = event.target.closest("[data-coach-library-add]");
    if (add) addCoachWorkoutLibraryExercise(add.dataset.coachLibraryAdd);
    if (event.target.closest("[data-coach-workout-custom-exercise]")) addCoachWorkoutLibraryExercise();
    if (event.target.closest("[data-coach-workout-library-more]")) {
      const firstNewIndex = coachWorkoutLibraryLimit;
      coachWorkoutLibraryLimit += 40;
      renderCoachWorkoutLibrary();
      panel.querySelectorAll("[data-coach-library-add]")[firstNewIndex]?.focus();
    }
  });
}

function coachWorkoutFormatMarker(format, index) {
  if (format === "superset") {
    const pair = Math.floor(index / 2) + 1;
    const position = index % 2 === 0 ? "A" : "B";

    return `Superset ${pair}${position}`;
  }

  if (format === "circuit") {
    return `Station ${index + 1}`;
  }

  return `Exercise ${index + 1}`;
}

function coachWorkoutSetType(value, setNumber = 0) {
  if (value === coachWorkoutWarmUpSetType) {
    return coachWorkoutWarmUpSetType;
  }

  if (value === coachWorkoutWorkingSetType) {
    return coachWorkoutWorkingSetType;
  }

  return Number(setNumber) > coachWorkoutWarmUpSetNumberBase
    ? coachWorkoutWarmUpSetType
    : coachWorkoutWorkingSetType;
}

function coachWorkoutSetMarkup(values = {}, index = 0) {
  const setType = coachWorkoutSetType(
    values.setType || (index === 0 ? coachWorkoutWarmUpSetType : coachWorkoutWorkingSetType),
    values.setNumber
  );
  const defaultLabel = setType === coachWorkoutWarmUpSetType ? "" : String(index);
  const setLabel = String(values.label ?? defaultLabel);
  const rir = String(values.rir ?? "");

  return `
    <div class="coach-workout-set-row${setType === coachWorkoutWarmUpSetType ? " is-warm-up" : ""}" data-coach-workout-set-row data-coach-workout-set-type="${setType}" data-coach-workout-set-number="${escapeCoachWorkoutHtml(values.setNumber || (setType === coachWorkoutWarmUpSetType ? coachWorkoutWarmUpSetNumberBase + 1 : Math.max(index, 1)))}"${values.logged === true ? ' data-coach-workout-explicit-log="true"' : ""}>
      <label class="coach-workout-set-label">
        <span>Set</span>
        <input type="text" value="${escapeCoachWorkoutHtml(setLabel)}" maxlength="3" inputmode="text" autocomplete="off" aria-label="${setType === coachWorkoutWarmUpSetType ? "Warm-up set label" : `Set ${Math.max(index, 1)} label`}" placeholder="W" data-coach-workout-set-label />
      </label>
      <label>
        <span>Weight</span>
        <input type="number" value="${escapeCoachWorkoutHtml(values.weight ?? "")}" min="0" step="0.5" inputmode="decimal" placeholder="0" data-coach-workout-weight />
      </label>
      <label>
        <span>Reps</span>
        <input type="number" value="${escapeCoachWorkoutHtml(values.reps ?? "")}" min="0" step="1" inputmode="numeric" placeholder="0" data-coach-workout-reps />
      </label>
      <label>
        <span>RIR</span>
        <select data-coach-workout-rir aria-label="Reps in reserve">
          <option value=""${rir === "" ? " selected" : ""}>—</option>
          ${[0, 1, 2, 3, 4].map((value) => `<option value="${value}"${rir === String(value) ? " selected" : ""}>${value}</option>`).join("")}
        </select>
      </label>
    </div>
  `;
}

function coachWorkoutExerciseMarkup(values = {}) {
  const id = `coach-workout-exercise-${++coachWorkoutExerciseId}`;
  const suggestionsId = `${id}-suggestions`;
  const sets = Array.isArray(values.sets) && values.sets.length > 0 ? values.sets : [{}];

  return `
    <article class="coach-workout-exercise is-open" data-coach-workout-exercise data-coach-workout-code="${escapeCoachWorkoutHtml(values.code || "")}" data-coach-workout-code-context="${escapeCoachWorkoutHtml(values.codeContext || "")}" data-coach-workout-group-id="${escapeCoachWorkoutHtml(values.groupId || "")}" data-coach-workout-group-format="${escapeCoachWorkoutHtml(values.groupFormat || "")}">
      <div class="coach-workout-exercise-heading">
        <label class="coach-workout-exercise-name">
          <span class="coach-workout-name-field-label">Exercise name</span>
          <input type="text" value="${escapeCoachWorkoutHtml(values.name || "")}" placeholder="Input exercise name here" autocomplete="off" role="combobox" aria-autocomplete="list" aria-controls="${suggestionsId}" aria-expanded="false" data-coach-workout-name required />
        </label>
        <button class="coach-workout-remove-exercise" type="button" data-coach-workout-remove aria-label="Remove exercise">
          <svg viewBox="0 0 24 24" aria-hidden="true" focusable="false">
            <path d="M4 7h16M9 7V4h6v3m-9 0 1 13h10l1-13M10 11v5m4-5v5" />
          </svg>
        </button>
        <button class="coach-workout-exercise-toggle" type="button" data-coach-workout-toggle aria-expanded="true" aria-controls="${id}" aria-label="Collapse exercise">
          <span aria-hidden="true">›</span>
        </button>
        <div class="coach-workout-suggestion-menu" id="${suggestionsId}" role="listbox" data-coach-workout-suggestions hidden></div>
      </div>
      <p class="coach-workout-set-progress" data-coach-workout-progress>0 / ${sets.length} working sets completed</p>
      <div class="coach-workout-exercise-detail" id="${id}">
        <div class="coach-workout-set-table">
          <div class="coach-workout-set-header">
            <span>Set</span><button class="one-rm-trigger" type="button" data-one-rm-open aria-label="Open estimated 1RM calculator from this set">Weight <svg viewBox="0 0 24 24" aria-hidden="true" focusable="false"><rect x="5" y="2.5" width="14" height="19" rx="2"/><path d="M8 6.5h8M8.5 11h1M12 11h1M15.5 11h1M8.5 14.5h1M12 14.5h1M15.5 14.5h1M8.5 18h1M12 18h1M15.5 18h1"/></svg></button><span>Reps</span><span>RIR</span>
          </div>
          <div class="coach-workout-set-rows" data-coach-workout-set-rows>
            ${sets.map((set, index) => coachWorkoutSetMarkup(set, index)).join("")}
          </div>
          <div class="coach-workout-set-actions">
            <button type="button" data-coach-workout-add-set>+ Add Set</button>
            <button type="button" data-coach-workout-delete-set>Delete Set</button>
          </div>
          <button class="coach-workout-add-superset" type="button" data-coach-workout-add-superset hidden>Add Superset</button>
        </div>
        <div class="coach-workout-notes">
          <button type="button" data-coach-workout-notes-toggle aria-expanded="false" aria-controls="${id}-notes">
            <strong>Notes</strong><small data-coach-workout-notes-state></small><span aria-hidden="true">+</span>
          </button>
          <label id="${id}-notes" hidden>
            <span class="sr-only">Exercise notes</span>
            <textarea rows="3" placeholder="Any exercise modifications?" data-coach-workout-notes>${escapeCoachWorkoutHtml(values.notes || "")}</textarea>
          </label>
        </div>
        <p class="coach-workout-previous" data-coach-workout-previous>Previous: none</p>
      </div>
    </article>
  `;
}

function coachWorkoutExerciseElements() {
  return Array.from(document.querySelectorAll("[data-coach-workout-exercise]"));
}

function updateCoachWorkoutSetRows(exercise) {
  const rows = Array.from(exercise?.querySelectorAll("[data-coach-workout-set-row]") || []);
  let completed = 0;
  let warmUpIndex = 0;
  let workingIndex = 0;

  rows.forEach((row) => {
    const label = row.querySelector("[data-coach-workout-set-label]");
    const normalizedLabel = String(label?.value || "").trim().toUpperCase().replace(/[^W0-9]/g, "").slice(0, 3);
    const wasWarmUp = coachWorkoutSetType(row.dataset.coachWorkoutSetType, row.dataset.coachWorkoutSetNumber) === coachWorkoutWarmUpSetType;
    const setType = normalizedLabel.startsWith("W") || (!normalizedLabel && wasWarmUp)
      ? coachWorkoutWarmUpSetType
      : coachWorkoutWorkingSetType;
    const weight = row.querySelector("[data-coach-workout-weight]")?.value.trim() || "";
    const reps = row.querySelector("[data-coach-workout-reps]")?.value.trim() || "";
    const setNumber = setType === coachWorkoutWarmUpSetType
      ? coachWorkoutWarmUpSetNumberBase + (warmUpIndex += 1)
      : (workingIndex += 1);

    if (label) {
      label.value = setType === coachWorkoutWarmUpSetType
        ? normalizedLabel
        : String(workingIndex);
      label.setAttribute("aria-label", setType === coachWorkoutWarmUpSetType
        ? `Warm-up set ${warmUpIndex} label`
        : `Set ${workingIndex} label`);
    }

    row.dataset.coachWorkoutSetType = setType;
    row.dataset.coachWorkoutSetNumber = String(setNumber);
    row.classList.toggle("is-warm-up", setType === coachWorkoutWarmUpSetType);

    if (setType === coachWorkoutWorkingSetType && weight !== "" && reps !== "") {
      completed += 1;
    }
  });

  const progress = exercise?.querySelector("[data-coach-workout-progress]");
  const deleteSet = exercise?.querySelector("[data-coach-workout-delete-set]");

  if (progress) {
    progress.textContent = `${completed} / ${workingIndex} working sets completed`;
  }

  if (deleteSet) {
    deleteSet.disabled = rows.length <= 1;
  }
}

function coachWorkoutDefaultExerciseCount(format = coachWorkoutFormatValue()) {
  if (format === "superset") return 2;
  if (format === "circuit") return 3;
  return 1;
}

function coachWorkoutExerciseHasEnteredContent(exercise) {
  if (!exercise) return false;

  const name = exercise.querySelector("[data-coach-workout-name]")?.value.trim() || "";
  const notes = exercise.querySelector("[data-coach-workout-notes]")?.value.trim() || "";
  const hasSetValue = Array.from(exercise.querySelectorAll("[data-coach-workout-set-row]")).some((row) => (
    Boolean(row.querySelector("[data-coach-workout-weight]")?.value.trim()) ||
    Boolean(row.querySelector("[data-coach-workout-reps]")?.value.trim()) ||
    Boolean(row.querySelector("[data-coach-workout-rir]")?.value.trim())
  ));

  return Boolean(name || notes || hasSetValue);
}

function resizeUntouchedCoachWorkoutExercises(format, target = coachWorkoutDefaultExerciseCount(format)) {
  const list = document.getElementById("coach-workout-exercises");
  const exercises = coachWorkoutExerciseElements();
  const hasEnteredContent = exercises.some(coachWorkoutExerciseHasEnteredContent);

  if (!list) {
    return false;
  }

  while (list.querySelectorAll("[data-coach-workout-exercise]").length < target) {
    list.insertAdjacentHTML("beforeend", coachWorkoutExerciseMarkup());
  }

  if (!hasEnteredContent) {
    while (list.querySelectorAll("[data-coach-workout-exercise]").length > target) {
      list.querySelector("[data-coach-workout-exercise]:last-child")?.remove();
    }

    if (format === "single") {
      const firstExercise = list.querySelector("[data-coach-workout-exercise]");
      const rows = firstExercise?.querySelector("[data-coach-workout-set-rows]");
      if (rows) rows.innerHTML = coachWorkoutSetMarkup({}, 0);
      updateCoachWorkoutSetRows(firstExercise);
    }
  }

  return true;
}

function coachWorkoutSetRowsByType(exercise, setType) {
  return Array.from(exercise?.querySelectorAll("[data-coach-workout-set-row]") || [])
    .filter((row) => coachWorkoutSetType(
      row.dataset.coachWorkoutSetType,
      row.dataset.coachWorkoutSetNumber
    ) === setType);
}

function normalizeCoachWorkoutGroupedRows(exercises) {
  const target = Math.max(
    1,
    ...exercises.map((exercise) => coachWorkoutSetRowsByType(exercise, coachWorkoutWorkingSetType).length)
  );

  exercises.forEach((exercise) => {
    const rows = exercise.querySelector("[data-coach-workout-set-rows]");
    let workingRows = coachWorkoutSetRowsByType(exercise, coachWorkoutWorkingSetType);

    while (rows && workingRows.length < target) {
      rows.insertAdjacentHTML("beforeend", coachWorkoutSetMarkup({ setType: coachWorkoutWorkingSetType }, rows.children.length));
      workingRows = coachWorkoutSetRowsByType(exercise, coachWorkoutWorkingSetType);
    }

    updateCoachWorkoutSetRows(exercise);
  });

  return target;
}

function coachWorkoutGroupedExerciseCode(groupIndex, exerciseIndex) {
  const groupLetter = String.fromCharCode(65 + Math.min(Math.max(Number(groupIndex) || 0, 0), 25));
  return `${groupLetter}${Number(exerciseIndex) + 1}`;
}

function coachWorkoutGroupedRoundCode(roundNumber, exerciseIndex) {
  const roundLetter = String.fromCharCode(64 + Math.min(Math.max(Number(roundNumber) || 1, 1), 26));
  return `${roundLetter}${Number(exerciseIndex) + 1}`;
}

function coachWorkoutGroupedFieldMarkup(field, value, context, exerciseIndex, setType, setIndex, placeholder = "") {
  const label = field === "weight" ? "Weight" : field === "reps" ? "Reps" : "RIR";
  const step = field === "weight" ? "0.5" : "1";
  const attributes = `data-coach-grouped-field="${field}" data-coach-grouped-exercise-index="${exerciseIndex}" data-coach-grouped-set-type="${setType}" data-coach-grouped-set-index="${setIndex}" aria-label="${escapeCoachWorkoutHtml(`${label}, ${context}`)}"`;

  if (field === "rir") {
    return `
      <label class="coach-workout-grouped-field">
        <span>${label}</span>
        <select ${attributes}>
          <option value=""${String(value) === "" ? " selected" : ""}>—</option>
          ${[0, 1, 2, 3, 4].map((option) => `<option value="${option}"${String(value) === String(option) ? " selected" : ""}>${option}</option>`).join("")}
        </select>
      </label>
    `;
  }

  return `
    <label class="coach-workout-grouped-field">
      <span>${label}</span>
      <input
        type="number"
        min="0"
        step="${step}"
        inputmode="decimal"
        value="${escapeCoachWorkoutHtml(value)}"
        placeholder="${escapeCoachWorkoutHtml(placeholder)}"
        ${attributes}
      />
    </label>
  `;
}

function coachWorkoutGroupedSetRowMarkup(row, code, exerciseIndex, setType, setIndex, context, compact = false) {
  return `
    <div class="coach-workout-grouped-row${setType === coachWorkoutWarmUpSetType ? " is-warm-up" : ""}" data-coach-grouped-row>
      <span class="coach-workout-grouped-code">${escapeCoachWorkoutHtml(code)}</span>
      ${compact ? '<span class="coach-gcoach-pr" data-coach-gcoach-pr>—</span>' : ""}
      ${coachWorkoutGroupedFieldMarkup("weight", row?.querySelector("[data-coach-workout-weight]")?.value || "", context, exerciseIndex, setType, setIndex, row?.querySelector("[data-coach-workout-weight]")?.placeholder || "0")}
      ${coachWorkoutGroupedFieldMarkup("reps", row?.querySelector("[data-coach-workout-reps]")?.value || "", context, exerciseIndex, setType, setIndex, row?.querySelector("[data-coach-workout-reps]")?.placeholder || "0")}
      ${compact
        ? `<span class="coach-gcoach-rir">${coachWorkoutGroupedFieldMarkup("rir", row?.querySelector("[data-coach-workout-rir]")?.value || "", context, exerciseIndex, setType, setIndex)}</span>`
        : coachWorkoutGroupedFieldMarkup("rir", row?.querySelector("[data-coach-workout-rir]")?.value || "", context, exerciseIndex, setType, setIndex)}
    </div>
  `;
}

function coachWorkoutGroupedColumnLabelsMarkup() {
  return `
    <div class="coach-workout-grouped-columns">
      <span>Set</span><button class="one-rm-trigger" type="button" data-one-rm-open aria-label="Open estimated 1RM calculator from this set">Weight <svg viewBox="0 0 24 24" aria-hidden="true" focusable="false"><rect x="5" y="2.5" width="14" height="19" rx="2"/><path d="M8 6.5h8M8.5 11h1M12 11h1M15.5 11h1M8.5 14.5h1M12 14.5h1M15.5 14.5h1M8.5 18h1M12 18h1M15.5 18h1"/></svg></button><span>Reps</span><span>RIR</span>
    </div>
  `;
}

function coachWorkoutGroupedNameRowMarkup(exercise, groupIndex, position, exerciseIndex) {
  const code = coachWorkoutGroupedExerciseCode(groupIndex, position);
  const input = exercise.querySelector("[data-coach-workout-name]");
  const suggestionId = `coach-grouped-exercise-${groupIndex}-${position}-suggestions`;

  return `
    <div class="coach-workout-group-name-row" data-coach-grouped-name-row>
      <strong>${escapeCoachWorkoutHtml(code)}</strong>
      <span class="coach-workout-group-name-input">
        <input
          type="text"
          value="${escapeCoachWorkoutHtml(input?.value || "")}"
          placeholder="Input exercise name here"
          autocomplete="off"
          role="combobox"
          aria-autocomplete="list"
          aria-controls="${suggestionId}"
          aria-expanded="false"
          data-coach-grouped-name
          data-coach-grouped-name-input
          data-coach-grouped-exercise-index="${exerciseIndex}"
        />
        <span class="coach-workout-suggestion-menu" id="${suggestionId}" role="listbox" data-coach-workout-suggestions hidden></span>
      </span>
      <button type="button" data-coach-grouped-delete-exercise="${exerciseIndex}" aria-label="Delete ${escapeCoachWorkoutHtml(code)}"${coachWorkoutExerciseElements().length <= 1 ? " disabled" : ""}>
        <svg viewBox="0 0 24 24" aria-hidden="true" focusable="false">
          <path d="M4 7h16M9 7V4h6v3m-9 0 1 13h10l1-13M10 11v5m4-5v5" />
        </svg>
      </button>
    </div>
  `;
}

function coachWorkoutGroupedNameEditorMarkup(group, groupIndex, format) {
  const codes = group.map((_, index) => coachWorkoutGroupedExerciseCode(groupIndex, index));
  const fieldsId = `coach-workout-group-names-${groupIndex}`;
  const title = format === "single"
    ? group[0]?.exercise.querySelector("[data-coach-workout-name]")?.value.trim() || `Exercise ${groupIndex + 1}`
    : format === "circuit" ? "Circuit" : "Superset";
  const editing = group.some(({ exercise }) => !exercise.querySelector("[data-coach-workout-name]")?.value.trim());

  return `
    <section class="coach-workout-group-name-section">
      <button class="coach-workout-group-name-toggle" type="button" data-coach-grouped-name-toggle aria-expanded="${editing}" aria-controls="${fieldsId}">
        <span><strong data-coach-grouped-title>${escapeCoachWorkoutHtml(title)}</strong><small>${escapeCoachWorkoutHtml(codes.join(" · "))}</small></span>
        <i aria-hidden="true">${editing ? "−" : "⋯"}</i>
      </button>
      <div class="coach-workout-group-name-fields" id="${fieldsId}" data-coach-grouped-name-fields${editing ? "" : " hidden"}>
        ${group.map(({ exercise, exerciseIndex }, position) => coachWorkoutGroupedNameRowMarkup(exercise, groupIndex, position, exerciseIndex)).join("")}
      </div>
    </section>
  `;
}

function normalizeCoachWorkoutHistoryName(value) {
  return String(value || "").trim().toLowerCase().replace(/\s+/g, " ");
}

function coachWorkoutHistorySessionKey(row) {
  return String(row?.workout_session_id || "").trim()
    || `${String(row?.entry_date || "")}|${String(row?.workout_title || "")}`;
}

function coachWorkoutHistoryTimestamp(row) {
  const timestamp = Date.parse(row?.completed_at || row?.created_at || `${row?.entry_date || ""}T00:00:00`);
  return Number.isFinite(timestamp) ? timestamp : 0;
}

function buildCoachWorkoutPreviousHistory(rows = []) {
  const sessionsByExercise = new Map();

  rows.forEach((row) => {
    const exerciseName = String(row?.exercise_name || "").trim();
    const exerciseKey = normalizeCoachWorkoutHistoryName(exerciseName);
    const sessionKey = coachWorkoutHistorySessionKey(row);

    if (!exerciseKey || !row?.entry_date || !sessionKey) return;

    if (!sessionsByExercise.has(exerciseKey)) {
      sessionsByExercise.set(exerciseKey, new Map());
    }

    const exerciseSessions = sessionsByExercise.get(exerciseKey);
    const session = exerciseSessions.get(sessionKey) || {
      exerciseName,
      entryDate: String(row.entry_date),
      workoutTitle: String(row.workout_title || "Workout"),
      timestamp: 0,
      rows: []
    };

    session.timestamp = Math.max(session.timestamp, coachWorkoutHistoryTimestamp(row));
    session.rows.push(row);
    exerciseSessions.set(sessionKey, session);
  });

  const history = new Map();

  sessionsByExercise.forEach((sessions, exerciseKey) => {
    const latest = Array.from(sessions.values()).sort((first, second) => (
      second.entryDate.localeCompare(first.entryDate) || second.timestamp - first.timestamp
    ))[0];

    if (!latest) return;

    latest.rows.sort((first, second) => {
      const firstWarmUp = coachWorkoutSetType(first.set_type, first.set_number) === coachWorkoutWarmUpSetType;
      const secondWarmUp = coachWorkoutSetType(second.set_type, second.set_number) === coachWorkoutWarmUpSetType;

      return Number(secondWarmUp) - Number(firstWarmUp)
        || Number(first.set_number || 0) - Number(second.set_number || 0);
    });
    history.set(exerciseKey, latest);
  });

  return history;
}

function buildCoachWorkoutPersonalBests(rows = []) {
  const personalBests = new Map();

  (Array.isArray(rows) ? rows : []).forEach((row) => {
    const exerciseKey = normalizeCoachWorkoutHistoryName(row?.exercise_name);
    const exerciseCode = String(row?.exercise_code || "").trim().toUpperCase();
    const entryDate = String(row?.entry_date || "").trim();
    const rawWeight = row?.weight_used;
    const weight = Number(rawWeight);

    if (
      !exerciseKey || !entryDate || ["WARMUP", "CARDIO"].includes(exerciseCode) ||
      coachWorkoutSetType(row?.set_type, row?.set_number) === coachWorkoutWarmUpSetType ||
      rawWeight === null || rawWeight === undefined || String(rawWeight).trim() === "" ||
      !Number.isFinite(weight) || weight < 0
    ) return;

    const best = personalBests.get(exerciseKey);
    if (!best || weight > Number(best.weight_used) ||
      (weight === Number(best.weight_used) && entryDate < String(best.entry_date))) {
      personalBests.set(exerciseKey, row);
    }
  });

  return personalBests;
}

function coachWorkoutHistoryDateLabel(value) {
  const date = new Date(`${String(value || "")}T12:00:00`);

  if (Number.isNaN(date.getTime())) return String(value || "Previous session");

  return new Intl.DateTimeFormat("en-US", {
    month: "short",
    day: "numeric",
    year: "numeric"
  }).format(date);
}

function updateCoachWorkoutHistoryPlaceholders(exercise) {
  const name = exercise.querySelector("[data-coach-workout-name]")?.value || "";
  const history = coachWorkoutPreviousHistoryStatus === "ready"
    ? coachWorkoutPreviousHistory.get(normalizeCoachWorkoutHistoryName(name))
    : null;

  [coachWorkoutWarmUpSetType, coachWorkoutWorkingSetType].forEach((setType) => {
    const previousRows = (history?.rows || []).filter((row) => (
      coachWorkoutSetType(row.set_type, row.set_number) === setType
    ));
    coachWorkoutSetRowsByType(exercise, setType).forEach((row, index) => {
      const previous = previousRows.find((entry) => Number(entry.set_number) === Number(row.dataset.coachWorkoutSetNumber))
        || previousRows[Math.min(index, previousRows.length - 1)];
      [["weight", previous?.weight_used], ["reps", previous?.reps]].forEach(([field, value]) => {
        const input = row.querySelector(`[data-coach-workout-${field}]`);
        if (input) input.placeholder = value === null || value === undefined || value === "" ? "0" : String(value);
      });
    });
  });
}

function coachWorkoutHistoryValue(value) {
  const number = Number(value);

  return Number.isFinite(number) ? String(Number(number.toFixed(2))) : "—";
}

function coachWorkoutPreviousExerciseMarkup(exercise, groupIndex, position) {
  const exerciseName = exercise.querySelector("[data-coach-workout-name]")?.value.trim() || "";
  const history = coachWorkoutPreviousHistory.get(normalizeCoachWorkoutHistoryName(exerciseName));
  const code = coachWorkoutGroupedExerciseCode(groupIndex, position);

  if (!exerciseName) {
    return `<p class="coach-workout-history-empty">Enter an exercise name to see its previous workout.</p>`;
  }

  if (coachWorkoutPreviousHistoryStatus === "loading") {
    return `<p class="coach-workout-history-empty">Checking previous workout history…</p>`;
  }

  if (coachWorkoutPreviousHistoryStatus === "error") {
    return `<p class="coach-workout-history-empty">Previous workout history is temporarily unavailable.</p>`;
  }

  if (!history) {
    return `<p class="coach-workout-history-empty"><strong>${escapeCoachWorkoutHtml(code)} · ${escapeCoachWorkoutHtml(exerciseName)}</strong><span>No earlier workout found.</span></p>`;
  }

  return `
    <article class="coach-workout-history-exercise">
      <header>
        <strong>${escapeCoachWorkoutHtml(code)} · ${escapeCoachWorkoutHtml(exerciseName)}</strong>
        <span>${escapeCoachWorkoutHtml(coachWorkoutHistoryDateLabel(history.entryDate))} · ${escapeCoachWorkoutHtml(history.workoutTitle)}</span>
      </header>
      <div class="coach-workout-history-sets">
        ${history.rows.map((row, index) => {
          const isWarmUp = coachWorkoutSetType(row.set_type, row.set_number) === coachWorkoutWarmUpSetType;
          const setLabel = isWarmUp ? `W${index + 1}` : String(row.set_number || index + 1);
          const rir = row.effort_scale === "rir" && row.effort_value !== null && row.effort_value !== undefined
            ? `RIR ${coachWorkoutHistoryValue(row.effort_value)}`
            : "RIR —";

          return `<div><b>${escapeCoachWorkoutHtml(setLabel)}</b><span>${escapeCoachWorkoutHtml(coachWorkoutHistoryValue(row.weight_used))} lb</span><span>${escapeCoachWorkoutHtml(coachWorkoutHistoryValue(row.reps))} reps</span><span>${escapeCoachWorkoutHtml(rir)}</span></div>`;
        }).join("")}
      </div>
    </article>
  `;
}

function coachWorkoutGroupedHistoryMarkup(group, groupIndex) {
  return `
    <details class="coach-workout-grouped-history" data-coach-grouped-history>
      <summary><span aria-hidden="true">◷</span> History</summary>
      <div><header><strong>Previous workout</strong><span>Latest earlier session</span></header>
      ${group.map(({ exercise }, position) => coachWorkoutPreviousExerciseMarkup(exercise, groupIndex, position)).join("")}</div>
    </details>
  `;
}

function coachWorkoutRestOwner(rows, format = coachWorkoutFormatValue()) {
  // Keep the timer attached to the actual sets across card re-renders and reordering.
  const ids = rows.map(({ row }) => {
    if (!row) return "missing";
    if (!coachWorkoutRestRowIds.has(row)) coachWorkoutRestRowIds.set(row, ++coachWorkoutRestRowId);
    return coachWorkoutRestRowIds.get(row);
  });
  return `${format}:${ids.sort((a, b) => a - b).join(",")}`;
}

function renderCoachWorkoutInlineRest(state = window.CoachRestTimer?.getState()) {
  document.querySelectorAll("[data-coach-rest-owner]").forEach((section) => {
    const logButton = section.querySelector("[data-coach-grouped-log-round]");
    const controls = section.querySelector("[data-coach-inline-rest]");
    const toggle = section.querySelector("[data-coach-rest-toggle]");
    const status = section.querySelector("[data-coach-rest-status]");
    const isActive = Boolean(state?.active && state.inline && state.owner === section.dataset.coachRestOwner);
    const moveFocus = isActive && document.activeElement === logButton;
    const restoreFocus = !isActive && controls.contains(document.activeElement);
    logButton.hidden = isActive;
    controls.hidden = !isActive;
    if (!isActive) {
      if (status.textContent) status.textContent = "";
      if (restoreFocus) logButton.focus({ preventScroll: true });
      return;
    }

    const time = `${String(Math.floor(state.remaining / 60)).padStart(2, "0")}:${String(state.remaining % 60).padStart(2, "0")}`;
    const label = state.complete ? "Rest complete · Restart" : `Rest ${time} · ${state.running ? "Pause" : "Resume"}`;
    const message = state.complete ? "Rest complete. Ready for the next set." : state.running ? "Rest timer running." : "Rest timer paused.";
    if (toggle.textContent !== label) toggle.textContent = label;
    const timeLabel = section.querySelector("[data-coach-rest-time]");
    if (timeLabel) timeLabel.textContent = state.complete ? "Done" : time;
    if (toggle.dataset) toggle.dataset.restState = state.complete ? "complete" : state.running ? "running" : "paused";
    toggle.setAttribute("aria-label", state.complete ? "Restart rest timer" : `${state.running ? "Pause" : "Resume"} rest timer, ${time} remaining`);
    if (status.textContent !== message) status.textContent = message;
    if (moveFocus) toggle.focus({ preventScroll: true });
  });
}

function coachWorkoutCopyEntries(section) {
  return Array.from(section?.querySelectorAll('[data-coach-grouped-field="weight"]') || []).map((visible) => {
    const exerciseIndex = Number(visible.dataset.coachGroupedExerciseIndex);
    const exercise = coachWorkoutExerciseElements()[exerciseIndex];
    const row = coachWorkoutCanonicalGroupedRow(exerciseIndex, visible.dataset.coachGroupedSetType, visible.dataset.coachGroupedSetIndex);
    const input = row?.querySelector("[data-coach-workout-weight]");
    return { exercise, row, input, visible };
  }).filter(({ exercise, row, input, visible }) => exercise && row && input && visible.dataset.coachGroupedSetType === coachWorkoutWorkingSetType);
}

function coachWorkoutCopyContext(exercise, row) {
  const context = currentCoachWorkoutContext();
  return JSON.stringify([
    coachWorkoutDraftOwner, context.clientEmail, context.entryDate,
    normalizeCoachWorkoutHistoryName(exercise.querySelector("[data-coach-workout-name]")?.value),
    row.dataset.coachWorkoutSetType, row.dataset.coachWorkoutSetNumber
  ]);
}

function previousCoachWorkoutSetWeight(exercise, row) {
  const workingRows = coachWorkoutSetRowsByType(exercise, coachWorkoutWorkingSetType);
  const index = workingRows.indexOf(row);
  if (index <= 0) return null;
  const value = String(workingRows[index - 1]?.querySelector("[data-coach-workout-weight]")?.value ?? "").trim();
  return value !== "" && Number.isFinite(Number(value)) && Number(value) >= 0 ? String(Number(value)) : null;
}

function coachWorkoutPersonalBestForExercise(exercise) {
  if (coachWorkoutPreviousHistoryStatus !== "ready") return null;
  const name = normalizeCoachWorkoutHistoryName(exercise?.querySelector("[data-coach-workout-name]")?.value);
  return coachWorkoutPersonalBests.get(name) || null;
}

function coachWorkoutPersonalBestLabel(exercise, best) {
  if (!best) return "";
  const name = exercise.querySelector("[data-coach-workout-name]")?.value.trim() || "Exercise";
  const reps = Number(best.reps);
  return `${name}: ${Number(best.weight_used)} lb${Number.isFinite(reps) && reps > 0 ? ` × ${reps} reps` : ""} · ${coachWorkoutHistoryDateLabel(best.entry_date)}`;
}

function clearCoachWorkoutWeightCopy(row) {
  if (row) coachWorkoutWeightCopies.delete(row);
}

function refreshCoachWorkoutCopyControls(card) {
  card?.querySelectorAll("[data-coach-grouped-round]").forEach((section) => {
    const entries = coachWorkoutCopyEntries(section);
    const oneRepMaxSources = entries.map(({ exercise }) => {
      const best = coachWorkoutPersonalBestForExercise(exercise);
      return {
        label: exercise.querySelector("[data-coach-workout-name]")?.value.trim() || "Exercise",
        weight: best?.weight_used,
        reps: best?.reps
      };
    }).filter((source, index, sources) => (
      Number(source.weight) > 0 && Number.isInteger(Number(source.reps)) && Number(source.reps) >= 1 && Number(source.reps) <= 30 &&
      sources.findIndex((candidate) => candidate.label === source.label) === index
    ));
    section.querySelectorAll('[data-one-rm-source="pr"]').forEach((button) => {
      button.dataset.oneRmSources = JSON.stringify(oneRepMaxSources);
      button.disabled = oneRepMaxSources.length === 0;
    });
    const copies = entries.filter(({ exercise, row, input, visible }) => {
      const copy = coachWorkoutWeightCopies.get(row);
      if (!copy) return false;
      if (copy.context !== coachWorkoutCopyContext(exercise, row) || copy.value !== input.value || copy.value !== visible.value) {
        clearCoachWorkoutWeightCopy(row);
        return false;
      }
      return true;
    });
    section.querySelectorAll("[data-coach-copy-weights]").forEach((button) => {
      const usePR = button.dataset.coachCopyWeights === "pr";
      button.disabled = !entries.some(({ exercise, row, input, visible }) => (
        String(input.value).trim() === "" && String(visible.value).trim() === "" &&
        (usePR ? Boolean(coachWorkoutPersonalBestForExercise(exercise)) : previousCoachWorkoutSetWeight(exercise, row) !== null)
      ));
    });
    const preview = section.querySelector("[data-coach-pr-preview]");
    if (preview) {
      const labels = entries.map(({ exercise }) => coachWorkoutPersonalBestLabel(exercise, coachWorkoutPersonalBestForExercise(exercise))).filter(Boolean);
      preview.textContent = labels.length ? `Personal records: ${labels.join("; ")}` : "";
      preview.hidden = labels.length === 0;
    }
    const inlinePR = section.querySelector("[data-coach-gcoach-pr]");
    if (inlinePR) {
      const best = entries[0] && coachWorkoutPersonalBestForExercise(entries[0].exercise);
      inlinePR.textContent = best ? `${Number(best.weight_used)} lb × ${Number(best.reps)}` : "—";
    }
    const status = section.querySelector("[data-coach-copy-status]");
    const message = section.querySelector("[data-coach-copy-message]");
    const undo = section.querySelector("[data-coach-undo-weights]");
    if (status) status.hidden = copies.length === 0;
    if (undo) undo.hidden = copies.length === 0;
    if (message && copies.length) {
      const labels = [...new Set(copies.map(({ row }) => coachWorkoutWeightCopies.get(row).label))];
      message.textContent = `${copies.length === 1 ? "Weight copied" : "Weights copied"} · ${labels.join("; ")}`;
    }
  });
}

function copyCoachWorkoutWeights(button) {
  const card = button?.closest("[data-coach-workout-group-card]");
  const section = button?.closest("[data-coach-grouped-round]");
  if (!card || !section || button.disabled) return;
  const source = button.dataset.coachCopyWeights;
  if (!["previous", "pr"].includes(source)) return;
  const unit = card.dataset.coachWorkoutFormat === "single" ? "Set" : "Round";
  let count = 0;
  coachWorkoutCopyEntries(section).forEach(({ exercise, row, input, visible }) => {
    if (String(input.value).trim() || String(visible.value).trim()) return;
    const best = source === "pr" ? coachWorkoutPersonalBestForExercise(exercise) : null;
    const value = source === "pr" ? (best ? String(Number(best.weight_used)) : null) : previousCoachWorkoutSetWeight(exercise, row);
    if (value === null) return;
    input.value = value;
    visible.value = value;
    input.removeAttribute("aria-invalid");
    visible.removeAttribute("aria-invalid");
    coachWorkoutWeightCopies.set(row, {
      value, source, context: coachWorkoutCopyContext(exercise, row), revision: coachWorkoutChangeRevision + 1,
      label: source === "pr" ? `PR · ${coachWorkoutPersonalBestLabel(exercise, best)}` : `${unit} ${Number(section.dataset.coachGroupedRound) - 1}`
    });
    updateCoachWorkoutSetRows(exercise);
    count += 1;
  });
  if (count) scheduleCoachWorkoutAutosave();
  refreshCoachWorkoutGroupedProgress(card);
  refreshCoachWorkoutCopyControls(card);
  const undo = section.querySelector("[data-coach-undo-weights]");
  if (count && undo) {
    undo.dataset.coachCopySource = source;
    undo.focus();
  }
}

function undoCoachWorkoutWeights(button) {
  const card = button?.closest("[data-coach-workout-group-card]");
  const section = button?.closest("[data-coach-grouped-round]");
  if (!card || !section) return;
  let count = 0;
  coachWorkoutCopyEntries(section).forEach(({ exercise, row, input, visible }) => {
    const copy = coachWorkoutWeightCopies.get(row);
    if (copy && copy.context === coachWorkoutCopyContext(exercise, row) && copy.value === input.value && copy.value === visible.value) {
      input.value = "";
      visible.value = "";
      updateCoachWorkoutSetRows(exercise);
      count += 1;
    }
    clearCoachWorkoutWeightCopy(row);
  });
  if (count) scheduleCoachWorkoutAutosave();
  refreshCoachWorkoutGroupedProgress(card);
  refreshCoachWorkoutCopyControls(card);
  const buttons = Array.from(section.querySelectorAll("[data-coach-copy-weights]"));
  const target = buttons.find((copy) => !copy.disabled && copy.dataset.coachCopyWeights === button.dataset.coachCopySource)
    || buttons.find((copy) => !copy.disabled);
  target?.focus();
}

function coachWorkoutGroupedSectionsMarkup(group, format = coachWorkoutGroupFormat(group)) {
  const compact = format === "single";
  const warmUps = group.flatMap(({ exercise, exerciseIndex }, position) => (
    coachWorkoutSetRowsByType(exercise, coachWorkoutWarmUpSetType).map((row, warmUpIndex) => ({
      row,
      exerciseIndex,
      position,
      setIndex: warmUpIndex,
      name: exercise.querySelector("[data-coach-workout-name]")?.value.trim() || `Exercise ${exerciseIndex + 1}`
    }))
  ));
  const warmUpMarkup = warmUps.length > 0 ? `
    <section class="coach-workout-grouped-section is-warm-up" data-coach-grouped-section="warm-up">
      <header><h4>Warm-up</h4><p>Excluded from working volume</p></header>
      ${coachWorkoutGroupedColumnLabelsMarkup()}
      ${warmUps.map((item, index) => coachWorkoutGroupedSetRowMarkup(
        item.row,
        `W${index + 1}`,
        item.exerciseIndex,
        coachWorkoutWarmUpSetType,
        item.setIndex,
        `warm-up, ${item.name}`
      )).join("")}
    </section>
  ` : "";
  const roundCount = Math.max(
    1,
    ...group.map(({ exercise }) => coachWorkoutSetRowsByType(exercise, coachWorkoutWorkingSetType).length)
  );
  const roundsMarkup = Array.from({ length: roundCount }, (_, roundIndex) => {
    const roundNumber = roundIndex + 1;
    const rows = group.map(({ exercise, exerciseIndex }, position) => ({
      row: coachWorkoutSetRowsByType(exercise, coachWorkoutWorkingSetType)[roundIndex],
      exerciseIndex,
      position,
      name: exercise.querySelector("[data-coach-workout-name]")?.value.trim() || `Exercise ${exerciseIndex + 1}`
    }));

    return `
      <section class="coach-workout-grouped-section${compact ? " coach-gcoach-set" : ""}" data-coach-grouped-section="round" data-coach-grouped-round="${roundNumber}" data-coach-rest-owner="${coachWorkoutRestOwner(rows, format)}">
        ${compact ? '<details class="coach-gcoach-set-options"><summary>Set options</summary>' : ""}<header>
          <h4>${format === "single" ? "Set" : "Round"} ${roundNumber}</h4>
          <p>${rows.map((item) => coachWorkoutGroupedRoundCode(roundNumber, item.position)).join(" + ")}</p>
          <div class="coach-workout-copy-actions">
            <button type="button" class="coach-workout-copy-button" data-coach-copy-weights="previous"${roundNumber === 1 ? " disabled" : ""}>Copy previous ${format === "single" ? "set" : "round"}</button>
            <button type="button" class="coach-workout-copy-button" data-coach-copy-weights="pr" disabled>Use PR weight</button>
            <button type="button" class="one-rm-pr-trigger" data-one-rm-open data-one-rm-source="pr" aria-label="Estimate 1RM from personal record" disabled><svg viewBox="0 0 24 24" aria-hidden="true" focusable="false"><rect x="5" y="2.5" width="14" height="19" rx="2"/><path d="M8 6.5h8M8.5 11h1M12 11h1M15.5 11h1M8.5 14.5h1M12 14.5h1M15.5 14.5h1M8.5 18h1M12 18h1M15.5 18h1"/></svg><span>Estimate 1RM</span></button>
          </div>
        </header>
        <p class="coach-workout-pr-preview" data-coach-pr-preview hidden></p>
        <div class="coach-workout-copy-status" data-coach-copy-status role="status" aria-live="polite" hidden>
          <span data-coach-copy-message></span>
          <button type="button" class="coach-workout-copy-undo" data-coach-undo-weights hidden>Undo</button>
        </div>
        ${compact ? "</details>" : coachWorkoutGroupedColumnLabelsMarkup()}
        ${rows.map((item) => coachWorkoutGroupedSetRowMarkup(
          item.row,
          compact ? String(roundNumber) : coachWorkoutGroupedRoundCode(roundNumber, item.position),
          item.exerciseIndex,
          coachWorkoutWorkingSetType,
          roundIndex,
          `${compact ? "set" : "round"} ${roundNumber}, ${item.name}`,
          compact
        )).join("")}
        <div class="coach-workout-round-action">
          <button class="coach-workout-log-round" type="button" data-coach-grouped-log-round${compact ? ` data-coach-gcoach-log aria-label="Log set ${roundNumber}"` : ""}>${compact ? '<span aria-hidden="true">✓</span>' : "Log Round"}</button>
          <div class="coach-workout-inline-rest" data-coach-inline-rest role="group" aria-label="Rest timer" hidden>
            <span class="coach-1439-rest-time" data-coach-rest-time aria-hidden="true">01:00</span>
            <button class="coach-workout-inline-rest-toggle" type="button" data-coach-rest-toggle>Rest 01:00 · Pause</button>
            <button type="button" data-coach-rest-adjust="-15" aria-label="Subtract 15 seconds from rest">−15</button>
            <button type="button" data-coach-rest-adjust="15" aria-label="Add 15 seconds to rest">+15</button>
            <button type="button" data-coach-rest-skip aria-label="Skip rest">Skip</button>
          </div>
          <span data-coach-rest-status role="status" aria-live="polite"></span>
        </div>
      </section>
    `;
  }).join("");

  if (!compact) return `${warmUpMarkup}${roundsMarkup}`;
  // 1439 layout: warm-up rows sit inline above the working sets once the coach adds or fills one.
  const shownWarmUps = warmUps.filter((item) => (
    group[item.position]?.exercise.dataset.coachWarmupShown === "true" ||
    ["weight", "reps"].some((field) => item.row?.querySelector(`[data-coach-workout-${field}]`)?.value.trim())
  ));
  const cardio = coachWorkoutGroupIsCardio(group);
  const columns = `<div class="coach-gcoach-columns" aria-hidden="true"><span>Set</span><span>${cardio ? "Min" : "Lb"}</span><span>${cardio ? "Mi" : "Reps"}</span><span>✓</span></div>`;
  const inlineWarmUps = shownWarmUps.length ? `
    <section class="coach-workout-grouped-section is-warm-up coach-1439-warmups" data-coach-grouped-section="warm-up" aria-label="Warm-up sets">
      ${shownWarmUps.map((item, index) => coachWorkoutGroupedSetRowMarkup(
        item.row, `W${index + 1}`, item.exerciseIndex, coachWorkoutWarmUpSetType, item.setIndex, `warm-up ${index + 1}, ${item.name}`, true
      )).join("")}
    </section>` : "";
  return `${columns}${inlineWarmUps}${roundsMarkup}`;
}

function coachWorkoutGroupIsCardio(group) {
  return group.length === 1 && String(group[0]?.exercise?.dataset.coachWorkoutCode || "").toUpperCase() === "CARDIO";
}

function coachWorkout1439LastTime(exercise) {
  const name = exercise?.querySelector("[data-coach-workout-name]")?.value.trim();
  const history = name && coachWorkoutPreviousHistory.get(normalizeCoachWorkoutHistoryName(name));
  if (!history?.rows?.length) return "";
  const sets = history.rows
    .filter((row) => coachWorkoutSetType(row.set_type, row.set_number) !== coachWorkoutWarmUpSetType)
    .map((row) => `${coachWorkoutHistoryValue(row.weight_used)} × ${coachWorkoutHistoryValue(row.reps)}`);
  const date = new Date(`${history.entryDate}T12:00:00`);
  const day = Number.isNaN(date.getTime()) ? coachWorkoutHistoryDateLabel(history.entryDate)
    : new Intl.DateTimeFormat("en-US", { month: "short", day: "numeric" }).format(date);
  return sets.length ? `Last time (${day}): ${sets.join(" · ")}` : "";
}

function refreshCoachWorkout1439Meta(card, group) {
  const badge = card.querySelector("[data-coach-1439-pr]");
  const last = card.querySelector("[data-coach-1439-last]");
  const exercise = group[0]?.exercise;
  if (badge) {
    const best = !coachWorkoutGroupIsCardio(group) && coachWorkoutPersonalBestForExercise(exercise);
    badge.textContent = best ? `PR ${Number(best.weight_used)} × ${Number(best.reps)}` : "";
    badge.hidden = !best;
  }
  if (last) {
    last.textContent = coachWorkout1439LastTime(exercise);
    last.hidden = !last.textContent;
  }
}

function coachWorkoutGroupedCardMarkup(format, group, groupIndex) {
  const exercises = group.map(({ exercise }) => exercise);
  const roundCount = normalizeCoachWorkoutGroupedRows(exercises);
  exercises.forEach(updateCoachWorkoutHistoryPlaceholders);
  const title = format === "circuit"
    ? `Circuit ${groupIndex + 1}`
    : format === "superset"
      ? `Superset ${groupIndex + 1}`
      : `Straight set ${groupIndex + 1}`;
  const indexes = group.map(({ exerciseIndex }) => exerciseIndex).join(",");

  return `
    <section class="coach-workout-group-shell" data-coach-workout-group-card data-coach-workout-grouped="true" data-coach-workout-format="${format}" data-coach-workout-group-index="${groupIndex}" data-coach-workout-group-indexes="${indexes}">
      <figure class="coach-gcoach-art" data-coach-gcoach-art hidden></figure>
      ${coachWorkoutGroupedNameEditorMarkup(group, groupIndex, format)}
      ${format === "single" ? '<div class="coach-1439-meta"><span class="coach-1439-pr" data-coach-1439-pr hidden></span><p class="coach-1439-last" data-coach-1439-last hidden></p></div>' : ""}
      ${format === "circuit" || (format === "superset" && group.length < 2) ? `<button class="coach-workout-group-add-exercise" type="button" data-coach-grouped-add-exercise>${format === "circuit" ? "Add exercise to circuit" : "Add paired exercise"}</button>` : ""}
      <article class="coach-workout-grouped-card">
        <header class="coach-workout-grouped-card-heading">
          <h3>${escapeCoachWorkoutHtml(title)}</h3>
          <p data-coach-grouped-progress>0 / 0 complete</p>
        </header>
        <div class="coach-workout-grouped-exercise-key" role="list" aria-label="Exercises in ${escapeCoachWorkoutHtml(title)}">
          ${group.map(({ exercise }, position) => `
            <div role="listitem"><span>${position + 1}</span><strong data-coach-grouped-exercise-name="${position}">${escapeCoachWorkoutHtml(exercise.querySelector("[data-coach-workout-name]")?.value.trim() || `Exercise ${position + 1}`)}</strong></div>
          `).join("")}
        </div>
        <div class="coach-workout-round-stepper" role="group" aria-label="Number of ${format === "single" ? "sets" : "rounds"}">
          <button type="button" data-coach-grouped-delete-round aria-label="Remove last ${format === "single" ? "set" : "round"}"${roundCount <= 1 ? " disabled" : ""}>−</button>
          <output><span>${format === "single" ? "Sets" : "Rounds"}</span> <strong>${roundCount}</strong></output>
          <button type="button" data-coach-grouped-add-round aria-label="Add ${format === "single" ? "set" : "round"}">+</button>
        </div>
        <div class="coach-gcoach-exercise-tools">
          <details class="coach-gcoach-guide" data-coach-gcoach-guide hidden><summary><span aria-hidden="true">ⓘ</span> Guide</summary><div></div></details>
          <details class="coach-workout-grouped-notes">
            <summary><span aria-hidden="true">▤</span> Note</summary>
            <div>
              ${group.map(({ exercise, exerciseIndex }, position) => `
                <label><span>${escapeCoachWorkoutHtml(coachWorkoutGroupedExerciseCode(groupIndex, position))}</span><textarea rows="2" placeholder="Any exercise modifications?" aria-label="Exercise note for ${escapeCoachWorkoutHtml(coachWorkoutGroupedExerciseCode(groupIndex, position))}" data-coach-grouped-notes data-coach-grouped-exercise-index="${exerciseIndex}">${escapeCoachWorkoutHtml(exercise.querySelector("[data-coach-workout-notes]")?.value || "")}</textarea></label>
              `).join("")}
            </div>
          </details>
          <details class="coach-gcoach-card-format"><summary>Card options</summary>
            <div class="coach-workout-card-format" role="group" aria-label="Workout card format">
              ${[["single", "Straight sets"], ["superset", "Superset"], ["circuit", "Circuit"]].map(([value, label]) => `<button type="button" data-coach-grouped-format="${value}" aria-pressed="${format === value}">${label}</button>`).join("")}
            </div>
            ${format === "single" && roundCount > 1 ? '<button class="coach-gcoach-add-set" type="button" data-coach-grouped-delete-round>Remove last set</button>' : ""}
          </details>
        </div>
        <div data-coach-grouped-sections>${coachWorkoutGroupedSectionsMarkup(group, format)}</div>
        <div class="coach-gcoach-set-actions">
          ${format === "single" ? '<button class="coach-gcoach-add-set" type="button" data-coach-grouped-add-round><span aria-hidden="true">⊕</span> Add set</button>' : ""}
          ${coachWorkoutGroupedHistoryMarkup(group, groupIndex)}
        </div>
      </article>
    </section>
  `;
}

function coachWorkoutGroups(format, exercises = coachWorkoutExerciseElements()) {
  if (exercises.some((exercise) => exercise.dataset?.coachWorkoutGroupId)) {
    const groups = [];
    let pending = [];
    const flush = () => {
      if (!pending.length) return;
      const offset = pending[0].exerciseIndex;
      groups.push(...coachWorkoutGroups(format, pending.map((item) => item.exercise))
        .map((group) => group.map((item) => ({ ...item, exerciseIndex: item.exerciseIndex + offset }))));
      pending = [];
    };
    exercises.forEach((exercise, exerciseIndex) => {
      const id = exercise.dataset?.coachWorkoutGroupId;
      if (!id) {
        pending.push({ exercise, exerciseIndex });
        return;
      }
      flush();
      const previous = groups[groups.length - 1];
      if (previous?.[0].exercise.dataset?.coachWorkoutGroupId === id) previous.push({ exercise, exerciseIndex });
      else groups.push([{ exercise, exerciseIndex }]);
    });
    flush();
    return groups;
  }

  if (format === "circuit") {
    return [exercises.map((exercise, exerciseIndex) => ({ exercise, exerciseIndex }))];
  }

  if (format === "single") {
    return exercises.map((exercise, exerciseIndex) => [{ exercise, exerciseIndex }]);
  }

  return Array.from({ length: Math.ceil(exercises.length / 2) }, (_, groupIndex) => (
    exercises.slice(groupIndex * 2, (groupIndex * 2) + 2).map((exercise, position) => ({
      exercise,
      exerciseIndex: (groupIndex * 2) + position
    }))
  ));
}

function coachWorkoutGroupFormat(group, fallback = coachWorkoutFormatValue()) {
  const format = group[0]?.exercise.dataset?.coachWorkoutGroupFormat;
  return ["single", "superset", "circuit"].includes(format) ? format : fallback;
}

function nextCoachWorkoutGroupId() {
  const used = new Set(coachWorkoutExerciseElements().map((exercise) => exercise.dataset.coachWorkoutGroupId));
  let id;
  do { id = `coach-group-${++coachWorkoutGroupId}`; } while (used.has(id));
  return id;
}

function setCoachWorkoutGroup(exercises, format, id = nextCoachWorkoutGroupId()) {
  exercises.forEach((exercise) => {
    exercise.dataset.coachWorkoutGroupId = id;
    exercise.dataset.coachWorkoutGroupFormat = format;
  });
}

function materializeCoachWorkoutGroups() {
  coachWorkoutGroups(coachWorkoutFormatValue()).forEach((group) => {
    if (!group[0].exercise.dataset.coachWorkoutGroupId) {
      setCoachWorkoutGroup(group.map((item) => item.exercise), coachWorkoutGroupFormat(group));
    }
  });
}

function changeCoachWorkoutGroupFormat(card, format) {
  if (!["single", "superset", "circuit"].includes(format) || card.dataset.coachWorkoutFormat === format) return;
  const exercises = coachWorkoutGroupedExerciseIndexes(card).map((index) => coachWorkoutExerciseElements()[index]).filter(Boolean);
  if (!exercises.length) return;
  materializeCoachWorkoutGroups();
  let added = null;
  if (format === "single") {
    exercises.forEach((exercise) => setCoachWorkoutGroup([exercise], "single"));
  } else {
    const members = format === "superset" ? exercises.slice(0, 2) : exercises;
    const id = nextCoachWorkoutGroupId();
    setCoachWorkoutGroup(members, format, id);
    if (format === "superset") exercises.slice(2).forEach((exercise) => setCoachWorkoutGroup([exercise], "single"));
    while (members.length < coachWorkoutDefaultExerciseCount(format)) {
      const last = members[members.length - 1];
      last.insertAdjacentHTML("afterend", coachWorkoutExerciseMarkup({ groupId: id, groupFormat: format }));
      const partner = last.nextElementSibling;
      added ||= partner;
      members.push(partner);
    }
  }
  renumberCoachWorkoutExercises();
  scheduleCoachWorkoutAutosave();
  if (added) focusCoachWorkoutVisibleField(coachWorkoutExerciseElements().indexOf(added), "name", "", 0);
  else {
    const index = coachWorkoutExerciseElements().indexOf(exercises[0]);
    document.querySelector(`[data-coach-grouped-name-input][data-coach-grouped-exercise-index="${index}"]`)
      ?.closest("[data-coach-workout-group-card]")?.querySelector(`[data-coach-grouped-format="${format}"]`)?.focus({ preventScroll: true });
  }
}

function addCoachWorkoutGroupExercise(card) {
  const format = card.dataset.coachWorkoutFormat;
  const exercises = coachWorkoutGroupedExerciseIndexes(card).map((index) => coachWorkoutExerciseElements()[index]).filter(Boolean);
  if (!exercises.length || (format !== "circuit" && !(format === "superset" && exercises.length < 2))) return;
  materializeCoachWorkoutGroups();
  const last = exercises[exercises.length - 1];
  const added = addCoachWorkoutExercise({ groupId: last.dataset.coachWorkoutGroupId, groupFormat: format }, last);
  scheduleCoachWorkoutAutosave();
  focusCoachWorkoutVisibleField(coachWorkoutExerciseElements().indexOf(added), "name", "", 0);
}

function refreshCoachWorkoutGroupedProgress(card) {
  const rows = Array.from(card?.querySelectorAll("[data-coach-grouped-row]") || []);
  const completed = rows.filter((row) => (
    Boolean(row.querySelector('[data-coach-grouped-field="weight"]')?.value.trim()) &&
    Boolean(row.querySelector('[data-coach-grouped-field="reps"]')?.value.trim())
  )).length;
  const buttons = Array.from(card?.querySelectorAll("[data-coach-gcoach-log]") || []);
  let checked = 0;
  buttons.forEach((button) => {
    const section = button.closest("[data-coach-grouped-round]");
    const field = section?.querySelector('[data-coach-grouped-field="weight"]');
    const row = field && coachWorkoutCanonicalGroupedRow(field.dataset.coachGroupedExerciseIndex, field.dataset.coachGroupedSetType, field.dataset.coachGroupedSetIndex);
    const logged = row?.dataset.coachWorkoutExplicitLog === "true";
    if (logged) checked += 1;
    button.dataset.logged = String(logged);
    button.setAttribute("aria-label", logged ? `Set ${section.dataset.coachGroupedRound} logged. Start rest timer` : `Log set ${section.dataset.coachGroupedRound}`);
  });
  const progress = card?.querySelector("[data-coach-grouped-progress]");
  if (progress) progress.textContent = `${buttons.length ? checked : completed} / ${buttons.length || rows.length} complete`;
  refreshCoachWorkoutCopyControls(card);
}

function refreshCoachWorkoutPreviousHistoryCards() {
  coachWorkoutExerciseElements().forEach(updateCoachWorkoutHistoryPlaceholders);
  document.querySelectorAll("[data-coach-workout-group-card]").forEach((card) => {
    const indexes = coachWorkoutGroupedExerciseIndexes(card);
    const group = indexes.map((exerciseIndex) => ({
      exercise: coachWorkoutExerciseElements()[exerciseIndex],
      exerciseIndex
    })).filter(({ exercise }) => exercise);
    const visibleGroupIndex = Number(card.dataset.coachWorkoutGroupIndex || 0);
    const history = card.querySelector("[data-coach-grouped-history]");
    refreshCoachWorkoutMedia(card, group);

    card.querySelectorAll('[data-coach-grouped-field="weight"], [data-coach-grouped-field="reps"]').forEach((input) => {
      const row = coachWorkoutCanonicalGroupedRow(
        input.dataset.coachGroupedExerciseIndex,
        input.dataset.coachGroupedSetType,
        input.dataset.coachGroupedSetIndex
      );
      input.placeholder = row?.querySelector(`[data-coach-workout-${input.dataset.coachGroupedField}]`)?.placeholder || "0";
    });

    refreshCoachWorkout1439Meta(card, group);
    if (history && group.length > 0) {
      history.querySelector("div").innerHTML = `<header><strong>Previous workout</strong><span>Latest earlier session</span></header>${group.map(({ exercise }, position) => coachWorkoutPreviousExerciseMarkup(exercise, visibleGroupIndex, position)).join("")}`;
    }
    refreshCoachWorkoutCopyControls(card);
  });
  renderCoachWorkout1439Page();
}

async function loadCoachWorkoutPreviousHistory(context = currentCoachWorkoutContext()) {
  const normalizedContext = normalizeCoachWorkoutContext(context);
  const requestId = ++coachWorkoutPreviousHistoryRequest;

  coachWorkoutPreviousHistory = new Map();
  coachWorkoutPersonalBests = new Map();

  if (!coachWorkoutSupabase || !normalizedContext.clientEmail || !normalizedContext.entryDate) {
    coachWorkoutPreviousHistoryStatus = "idle";
    refreshCoachWorkoutPreviousHistoryCards();
    return { rows: 0, skipped: true };
  }

  coachWorkoutPreviousHistoryStatus = "loading";
  refreshCoachWorkoutPreviousHistoryCards();

  const isCurrentRequest = () => (
    requestId === coachWorkoutPreviousHistoryRequest &&
    coachWorkoutContextsMatch(normalizedContext, currentCoachWorkoutContext())
  );
  const staleResult = () => {
    if (requestId === coachWorkoutPreviousHistoryRequest) {
      coachWorkoutPreviousHistory = new Map();
      coachWorkoutPersonalBests = new Map();
      coachWorkoutPreviousHistoryStatus = "idle";
      refreshCoachWorkoutPreviousHistoryCards();
    }
    return { rows: 0, stale: true };
  };
  const rows = [];
  const pageSize = 1000;

  try {
    for (let offset = 0; ; offset += pageSize) {
      if (!isCurrentRequest()) return staleResult();
      const { data, error } = await coachWorkoutSupabase
        .from("client_workout_logs")
        .select("id,entry_date,workout_title,workout_session_id,exercise_code,exercise_name,set_number,weight_used,reps,effort_scale,effort_value,set_type,completed_at,created_at")
        .eq("client_email", normalizedContext.clientEmail)
        .lte("entry_date", normalizedContext.entryDate)
        .order("entry_date", { ascending: false })
        .order("id", { ascending: false })
        .range(offset, offset + pageSize - 1);

      if (!isCurrentRequest()) return staleResult();
      if (error) throw error;
      const page = Array.isArray(data) ? data : [];
      rows.push(...page);
      if (page.length < pageSize) break;
    }
  } catch (error) {
    if (!isCurrentRequest()) return staleResult();
    coachWorkoutPreviousHistoryStatus = "error";
    coachWorkoutPreviousHistory = new Map();
    coachWorkoutPersonalBests = new Map();
    refreshCoachWorkoutPreviousHistoryCards();
    return { rows: 0, error };
  }

  coachWorkoutPreviousHistory = buildCoachWorkoutPreviousHistory(
    rows.filter((row) => String(row.entry_date || "") < normalizedContext.entryDate)
  );
  coachWorkoutPersonalBests = buildCoachWorkoutPersonalBests(rows);
  coachWorkoutPreviousHistoryStatus = "ready";
  refreshCoachWorkoutPreviousHistoryCards();
  return { rows: rows.length };
}

function renderCoachWorkoutCardLayout() {
  const carousel = document.getElementById("coach-workout-carousel");
  const list = document.getElementById("coach-workout-exercises");
  const stack = document.getElementById("coach-workout-group-stack");
  const firstExerciseButton = document.getElementById("coach-workout-first-exercise");
  const exercises = coachWorkoutExerciseElements();
  const format = coachWorkoutFormatValue();
  const usesWorkoutCards = ["single", "superset", "circuit"].includes(format);

  if (!carousel) return;
  syncCoachWorkoutToolLabels();

  carousel.dataset.coachWorkoutFormat = format;
  carousel.dataset.carouselEnabled = "false";
  const firstExercise = exercises[0];
  const awaitingFirstExercise = exercises.length === 1 &&
    !firstExercise?.querySelector("[data-coach-workout-name]")?.value.trim() &&
    !Array.from(firstExercise?.querySelectorAll("[data-coach-workout-weight], [data-coach-workout-reps], [data-coach-workout-rir]") || [])
      .some((input) => input.value.trim()) &&
    carousel.dataset.coachWorkoutStarted !== "true";
  if (firstExerciseButton) firstExerciseButton.hidden = !awaitingFirstExercise;
  list?.classList.toggle("is-grouped-source", usesWorkoutCards);
  if (stack) stack.hidden = !usesWorkoutCards || awaitingFirstExercise;
  if (stack && usesWorkoutCards) {
    stack.innerHTML = coachWorkoutGroups(format, exercises)
      .filter((group) => group.length > 0)
      .map((group, groupIndex) => coachWorkoutGroupedCardMarkup(coachWorkoutGroupFormat(group, format), group, groupIndex))
      .join("");
    stack.querySelectorAll("[data-coach-workout-group-card]").forEach(refreshCoachWorkoutGroupedProgress);
    refreshCoachWorkoutPreviousHistoryCards();
  } else if (stack) {
    stack.innerHTML = "";
  }

  const restState = window.CoachRestTimer?.getState();
  if (restState?.active && restState.inline && !Array.from(stack?.querySelectorAll("[data-coach-rest-owner]") || []).some((section) => section.dataset.coachRestOwner === restState.owner)) {
    window.CoachRestTimer.stop();
  } else {
    renderCoachWorkoutInlineRest(restState);
  }

  exercises.forEach((exercise, index) => {
    const nameInput = exercise.querySelector("[data-coach-workout-name]");
    if (nameInput) nameInput.required = !usesWorkoutCards;
    exercise.setAttribute("aria-label", `Exercise ${index + 1} of ${exercises.length}`);
    exercise.setAttribute("aria-roledescription", "exercise");
  });
  renderCoachWorkout1439Page();
}

// ---- 1439 page layout: title, elapsed time, quick add, warm-up and cardio shortcuts ----

function coachWorkoutElapsedKey(context = currentCoachWorkoutContext()) {
  const normalized = normalizeCoachWorkoutContext(context);
  return normalized.clientEmail && normalized.entryDate
    ? `${coachWorkoutElapsedStorageKey}:${coachWorkoutDraftOwner}:${normalized.clientEmail}:${normalized.entryDate}` : "";
}

function coachWorkoutElapsedStart(create = false) {
  const key = coachWorkoutElapsedKey();
  if (!key) return null;
  try {
    const stored = Number(window.localStorage.getItem(key));
    if (Number.isFinite(stored) && stored > 0) return stored;
    if (!create) return null;
    const now = Date.now();
    window.localStorage.setItem(key, String(now));
    return now;
  } catch (_) {
    return null;
  }
}

function clearCoachWorkoutElapsed(context = coachWorkoutActiveContext) {
  const key = coachWorkoutElapsedKey(context);
  try { if (key) window.localStorage.removeItem(key); } catch (_) { /* Private mode keeps the timer in memory only. */ }
  renderCoachWorkoutElapsed();
}

function formatCoachWorkoutElapsed(milliseconds) {
  const total = Math.max(0, Math.floor(milliseconds / 1000));
  const hours = Math.floor(total / 3600);
  const minutes = Math.floor((total % 3600) / 60);
  const seconds = String(total % 60).padStart(2, "0");
  return hours ? `${hours}:${String(minutes).padStart(2, "0")}:${seconds}` : `${minutes}:${seconds}`;
}

function renderCoachWorkoutElapsed() {
  const output = document.querySelector("[data-coach-workout-elapsed]");
  if (!output) return;
  const started = coachWorkoutElapsedStart(coachWorkoutExerciseElements().some((exercise) =>
    exercise.querySelector("[data-coach-workout-name]")?.value.trim()));
  output.textContent = formatCoachWorkoutElapsed(started ? Date.now() - started : 0);
  if (!coachWorkoutElapsedTimer) coachWorkoutElapsedTimer = window.setInterval(renderCoachWorkoutElapsed, 1000);
}

function coachWorkoutDayTitle(entryDate = document.getElementById("coach-workout-date")?.value) {
  const date = new Date(`${String(entryDate || "")}T12:00:00`);
  if (Number.isNaN(date.getTime())) return "Today's Workout";
  return `${new Intl.DateTimeFormat("en-US", { weekday: "long" }).format(date)} Workout`;
}

function coachWorkoutRecentExercises(limit = 5) {
  const added = new Set(coachWorkoutExerciseElements()
    .map((exercise) => normalizeCoachWorkoutHistoryName(exercise.querySelector("[data-coach-workout-name]")?.value)));
  return Array.from(coachWorkoutPreviousHistory.entries())
    .filter(([key, history]) => key && !added.has(key) && history?.rows?.length)
    .map(([, history]) => {
      const working = history.rows.filter((row) => coachWorkoutSetType(row.set_type, row.set_number) !== coachWorkoutWarmUpSetType);
      const last = working[working.length - 1] || history.rows[history.rows.length - 1];
      const date = new Date(`${history.entryDate}T12:00:00`);
      const day = Number.isNaN(date.getTime()) ? "" : new Intl.DateTimeFormat("en-US", { month: "short", day: "numeric" }).format(date);
      return {
        name: String(history.rows[0]?.exercise_name || "").trim(),
        entryDate: history.entryDate,
        summary: `Last time ${coachWorkoutHistoryValue(last.weight_used)} × ${coachWorkoutHistoryValue(last.reps)}${day ? ` · ${day}` : ""}`
      };
    })
    .filter((item) => item.name)
    .sort((first, second) => String(second.entryDate).localeCompare(String(first.entryDate)) || first.name.localeCompare(second.name))
    .slice(0, limit);
}

function renderCoachWorkout1439Page() {
  const title = document.querySelector("[data-coach-workout-day-title]");
  if (title) title.textContent = coachWorkoutDayTitle();
  const recent = document.querySelector("[data-coach-recent]");
  const list = recent?.querySelector("[data-coach-recent-list]");
  const hasExercises = coachWorkoutExerciseElements().some((exercise) =>
    exercise.querySelector("[data-coach-workout-name]")?.value.trim());
  const items = hasExercises ? [] : coachWorkoutRecentExercises();
  if (recent && list) {
    recent.hidden = items.length === 0;
    list.innerHTML = items.map((item) => `
      <li>
        <span><strong>${escapeCoachWorkoutHtml(item.name)}</strong><small>${escapeCoachWorkoutHtml(item.summary)}</small></span>
        <button type="button" data-coach-recent-add="${escapeCoachWorkoutHtml(item.name)}" aria-label="Add ${escapeCoachWorkoutHtml(item.name)}">+</button>
      </li>`).join("");
  }
  const cardio = document.querySelector("[data-coach-add-cardio]");
  if (cardio) cardio.textContent = coachWorkoutCardioExercise() ? "View Cardio" : "Add Cardio";
  renderCoachWorkoutElapsed();
}

function coachWorkoutCardioExercise() {
  return coachWorkoutExerciseElements().find((exercise) =>
    String(exercise.dataset.coachWorkoutCode || "").toUpperCase() === "CARDIO") || null;
}

function coachWorkoutCardForExercise(exercise) {
  const index = coachWorkoutExerciseElements().indexOf(exercise);
  return Array.from(document.querySelectorAll("[data-coach-workout-group-card]"))
    .find((card) => coachWorkoutGroupedExerciseIndexes(card).includes(index)) || null;
}

function addCoachWorkoutCardio() {
  const existing = coachWorkoutCardioExercise();
  if (existing) {
    coachWorkoutCardForExercise(existing)?.scrollIntoView({ block: "start", behavior: "smooth" });
    return;
  }
  const context = currentCoachWorkoutContext();
  const codeContext = `${context.clientEmail}|${context.entryDate}`;
  const carousel = document.getElementById("coach-workout-carousel");
  if (carousel) carousel.dataset.coachWorkoutStarted = "true";
  let target = coachWorkoutExerciseElements().find((exercise) => !exercise.querySelector("[data-coach-workout-name]")?.value.trim());
  if (target) {
    target.querySelector("[data-coach-workout-name]").value = "Cardio";
    target.dataset.coachWorkoutCode = "CARDIO";
    target.dataset.coachWorkoutCodeContext = codeContext;
  } else {
    target = addCoachWorkoutExercise({ name: "Cardio", code: "CARDIO", codeContext, sets: [{ setType: coachWorkoutWorkingSetType }] });
  }
  renderCoachWorkoutCardLayout();
  scheduleCoachWorkoutAutosave();
  setCoachWorkoutStatus("Added cardio. Log minutes and miles.");
  coachWorkoutCardForExercise(target)?.querySelector('[data-coach-grouped-field="weight"]')?.focus();
}

function addCoachWorkoutWarmUp() {
  const named = coachWorkoutExerciseElements().filter((exercise) =>
    exercise.querySelector("[data-coach-workout-name]")?.value.trim() &&
    String(exercise.dataset.coachWorkoutCode || "").toUpperCase() !== "CARDIO");
  const exercise = named[named.length - 1];
  if (!exercise) {
    setCoachWorkoutStatus("Add an exercise first, then add its warm-up sets.");
    showCoachWorkoutExercisePicker(true, document.querySelector("[data-coach-add-warmup]"));
    return;
  }
  const rows = exercise.querySelector("[data-coach-workout-set-rows]");
  const warmUps = coachWorkoutSetRowsByType(exercise, coachWorkoutWarmUpSetType);
  const shown = exercise.dataset.coachWarmupShown === "true" ||
    warmUps.some((row) => row.querySelector("[data-coach-workout-weight]")?.value.trim());
  const reuse = !shown && warmUps.length > 0;
  if (!reuse && rows) {
    const markup = coachWorkoutSetMarkup({ setType: coachWorkoutWarmUpSetType }, 0);
    const last = warmUps[warmUps.length - 1];
    if (last) last.insertAdjacentHTML("afterend", markup);
    else rows.insertAdjacentHTML("afterbegin", markup);
    updateCoachWorkoutSetRows(exercise);
  }
  exercise.dataset.coachWarmupShown = "true";
  renderCoachWorkoutCardLayout();
  scheduleCoachWorkoutAutosave();
  const fields = coachWorkoutCardForExercise(exercise)?.querySelectorAll(`[data-coach-grouped-set-type="${coachWorkoutWarmUpSetType}"][data-coach-grouped-field="weight"]`);
  fields?.[fields.length - 1]?.focus();
}

function handleCoachWorkout1439Page() {
  document.querySelector("[data-coach-workout-finish-top]")?.addEventListener("click", () => {
    document.getElementById("coach-workout-finish")?.click();
  });
  document.querySelector("[data-coach-gym-change]")?.addEventListener("click", () => {
    const gym = document.getElementById("coach-workout-gym");
    gym?.focus();
    gym?.select();
  });
  document.querySelector("[data-coach-add-warmup]")?.addEventListener("click", addCoachWorkoutWarmUp);
  document.querySelector("[data-coach-add-cardio]")?.addEventListener("click", addCoachWorkoutCardio);
  document.querySelector("[data-coach-recent-search]")?.addEventListener("click", (event) => {
    showCoachWorkoutExercisePicker(true, event.currentTarget);
  });
  document.querySelector("[data-coach-recent]")?.addEventListener("click", (event) => {
    const add = event.target.closest("[data-coach-recent-add]");
    if (add) addCoachWorkoutLibraryExercise(add.dataset.coachRecentAdd);
  });
  document.getElementById("coach-workout-date")?.addEventListener("change", renderCoachWorkout1439Page);
  renderCoachWorkout1439Page();
}

function renderCoachWorkoutCarousel() {
  renderCoachWorkoutCardLayout();
}

function coachWorkoutGroupedExerciseIndexes(card) {
  return String(card?.dataset.coachWorkoutGroupIndexes || "")
    .split(",")
    .map((value) => Number(value))
    .filter((value) => Number.isInteger(value) && value >= 0);
}

function coachWorkoutCanonicalGroupedRow(exerciseIndex, setType, setIndex) {
  const exercise = coachWorkoutExerciseElements()[Number(exerciseIndex)];
  return coachWorkoutSetRowsByType(exercise, setType)[Number(setIndex)] || null;
}

function addCoachWorkoutGroupedRound(card) {
  coachWorkoutGroupedExerciseIndexes(card).forEach((exerciseIndex) => {
    const exercise = coachWorkoutExerciseElements()[exerciseIndex];
    const rows = exercise?.querySelector("[data-coach-workout-set-rows]");
    const workingRows = coachWorkoutSetRowsByType(exercise, coachWorkoutWorkingSetType);
    const last = workingRows[workingRows.length - 1];
    const values = {
      setType: coachWorkoutWorkingSetType,
      weight: last?.querySelector("[data-coach-workout-weight]")?.value || "",
      reps: last?.querySelector("[data-coach-workout-reps]")?.value || "",
      rir: last?.querySelector("[data-coach-workout-rir]")?.value || ""
    };

    rows?.insertAdjacentHTML("beforeend", coachWorkoutSetMarkup(values, rows.children.length));
    updateCoachWorkoutSetRows(exercise);
  });
  renderCoachWorkoutCardLayout();
}

function deleteCoachWorkoutGroupedRound(card) {
  const indexes = coachWorkoutGroupedExerciseIndexes(card);
  const canDelete = indexes.every((exerciseIndex) => (
    coachWorkoutSetRowsByType(coachWorkoutExerciseElements()[exerciseIndex], coachWorkoutWorkingSetType).length > 1
  ));

  if (!canDelete) return false;

  indexes.forEach((exerciseIndex) => {
    const exercise = coachWorkoutExerciseElements()[exerciseIndex];
    const workingRows = coachWorkoutSetRowsByType(exercise, coachWorkoutWorkingSetType);
    workingRows[workingRows.length - 1]?.remove();
    updateCoachWorkoutSetRows(exercise);
  });
  renderCoachWorkoutCardLayout();
  return true;
}

function renumberCoachWorkoutExercises() {
  const exercises = coachWorkoutExerciseElements();
  const format = coachWorkoutFormatValue();

  exercises.forEach((exercise, index) => {
    const removeButton = exercise.querySelector("[data-coach-workout-remove]");
    const addSuperset = exercise.querySelector("[data-coach-workout-add-superset]");

    if (removeButton) {
      removeButton.disabled = exercises.length === 1;
      removeButton.setAttribute("aria-label", `Remove exercise ${index + 1}`);
    }

    if (addSuperset) {
      addSuperset.hidden = !(format === "superset" && index % 2 === 0 && index === exercises.length - 1);
    }

    updateCoachWorkoutSetRows(exercise);
  });

  renderCoachWorkoutCarousel();
}

function addCoachWorkoutExercise(values = {}, afterExercise = null) {
  const list = document.getElementById("coach-workout-exercises");

  if (!list) {
    return;
  }

  if (!values.groupId && coachWorkoutExerciseElements().some((exercise) => exercise.dataset.coachWorkoutGroupId)) {
    values = { ...values, groupId: nextCoachWorkoutGroupId(), groupFormat: "single" };
  }

  if (afterExercise) {
    afterExercise.insertAdjacentHTML("afterend", coachWorkoutExerciseMarkup(values));
  } else {
    list.insertAdjacentHTML("beforeend", coachWorkoutExerciseMarkup(values));
  }
  renumberCoachWorkoutExercises();
  return afterExercise?.nextElementSibling || list.lastElementChild;
}

function coachWorkoutExerciseDrafts() {
  return Array.from(document.querySelectorAll("[data-coach-workout-exercise]")).map((row) => ({
    code: String(row.dataset.coachWorkoutCode || "").trim().toUpperCase(),
    codeContext: String(row.dataset.coachWorkoutCodeContext || ""),
    groupId: row.dataset.coachWorkoutGroupId || "",
    groupFormat: row.dataset.coachWorkoutGroupFormat || "",
    name: row.querySelector("[data-coach-workout-name]")?.value || "",
    sets: Array.from(row.querySelectorAll("[data-coach-workout-set-row]")).map((setRow) => ({
      label: setRow.querySelector("[data-coach-workout-set-label]")?.value ?? "",
      setType: coachWorkoutSetType(setRow.dataset.coachWorkoutSetType, setRow.dataset.coachWorkoutSetNumber),
      setNumber: Number(setRow.dataset.coachWorkoutSetNumber || 1),
      weight: setRow.querySelector("[data-coach-workout-weight]")?.value ?? "",
      reps: setRow.querySelector("[data-coach-workout-reps]")?.value ?? "",
      rir: setRow.querySelector("[data-coach-workout-rir]")?.value ?? "",
      ...(setRow.dataset.coachWorkoutExplicitLog === "true" ? { logged: true } : {})
    })),
    notes: row.querySelector("[data-coach-workout-notes]")?.value || ""
  }));
}

function normalizeCoachWorkoutContext(context = {}) {
  return {
    clientEmail: normalizeCoachWorkoutEmail(context.clientEmail),
    entryDate: String(context.entryDate || "")
  };
}

function currentCoachWorkoutContext() {
  return normalizeCoachWorkoutContext({
    clientEmail: document.getElementById("coach-workout-client")?.value,
    entryDate: document.getElementById("coach-workout-date")?.value
  });
}

function coachWorkoutContextId(context = {}) {
  const normalized = normalizeCoachWorkoutContext(context);

  return `${normalized.clientEmail}|${normalized.entryDate}`;
}

function coachWorkoutContextsMatch(first, second) {
  return coachWorkoutContextId(first) === coachWorkoutContextId(second);
}

function coachWorkoutDraftKey(context = coachWorkoutActiveContext) {
  const normalized = normalizeCoachWorkoutContext(context);

  return [
    coachWorkoutDraftStorageKey,
    encodeURIComponent(coachWorkoutDraftOwner),
    encodeURIComponent(normalized.clientEmail || "unassigned"),
    encodeURIComponent(normalized.entryDate || "undated")
  ].join(":");
}

function coachWorkoutOwnerContextKey() {
  return `${coachWorkoutActiveContextStorageKey}:${encodeURIComponent(coachWorkoutDraftOwner)}`;
}

function coachWorkoutDraftPayload(extra = {}, context = coachWorkoutActiveContext) {
  const normalized = normalizeCoachWorkoutContext(context);

  return {
    version: coachWorkoutDraftVersion,
    ownerEmail: coachWorkoutDraftOwner,
    updatedAt: new Date().toISOString(),
    clientEmail: normalized.clientEmail,
    entryDate: normalized.entryDate,
    gymName: coachWorkoutGymValue(),
    format: coachWorkoutFormatValue(),
    exercises: coachWorkoutExerciseDrafts(),
    pendingDeletes: coachWorkoutPendingDeletes,
    syncedSignature: coachWorkoutLastSavedSignature,
    ...extra
  };
}

function storeCoachWorkoutActiveContext(context = coachWorkoutActiveContext) {
  if (!coachWorkoutDraftOwner) {
    return false;
  }

  try {
    window.localStorage.setItem(coachWorkoutOwnerContextKey(), JSON.stringify({
      version: coachWorkoutDraftVersion,
      ownerEmail: coachWorkoutDraftOwner,
      updatedAt: new Date().toISOString(),
      ...normalizeCoachWorkoutContext(context)
    }));
    return true;
  } catch (_error) {
    return false;
  }
}

function storeCoachWorkoutDraft(extra = {}, options = {}) {
  if (!coachWorkoutDraftOwner) {
    return false;
  }

  const context = normalizeCoachWorkoutContext(options.context || coachWorkoutActiveContext);
  const draftKey = coachWorkoutDraftKey(context);
  const payload = coachWorkoutDraftPayload(extra, context);

  coachWorkoutDraftMemory.set(draftKey, payload);

  try {
    window.localStorage.setItem(
      draftKey,
      JSON.stringify(payload)
    );

    if (options.markActive !== false && !storeCoachWorkoutActiveContext(context)) {
      return false;
    }

    return true;
  } catch (_error) {
    return false;
  }
}

function clearCoachWorkoutDraft(context = coachWorkoutActiveContext) {
  if (!coachWorkoutDraftOwner) {
    return false;
  }

  const draftKey = coachWorkoutDraftKey(context);

  coachWorkoutDraftMemory.delete(draftKey);

  try {
    window.localStorage.removeItem(draftKey);
    return true;
  } catch (_error) {
    return false;
  }
}

function isValidCoachWorkoutDraftRecord(record) {
  const updatedAt = new Date(record?.updatedAt || "");

  return Boolean(
    record &&
    record.version === coachWorkoutDraftVersion &&
    normalizeCoachWorkoutEmail(record.ownerEmail) === coachWorkoutDraftOwner &&
    !Number.isNaN(updatedAt.getTime()) &&
    Date.now() - updatedAt.getTime() <= coachWorkoutDraftMaxAgeMs
  );
}

function readCoachWorkoutActiveContext() {
  if (!coachWorkoutDraftOwner) {
    return null;
  }

  try {
    const context = JSON.parse(window.localStorage.getItem(coachWorkoutOwnerContextKey()) || "null");

    if (!isValidCoachWorkoutDraftRecord(context)) {
      return null;
    }

    return normalizeCoachWorkoutContext(context);
  } catch (_error) {
    return null;
  }
}

function readCoachWorkoutDraft(context = coachWorkoutActiveContext) {
  if (!coachWorkoutDraftOwner) {
    return null;
  }

  const normalizedContext = normalizeCoachWorkoutContext(context);
  const draftKey = coachWorkoutDraftKey(normalizedContext);

  try {
    const draft = coachWorkoutDraftMemory.get(draftKey) || JSON.parse(
      window.localStorage.getItem(draftKey) || "null"
    );

    if (
      !isValidCoachWorkoutDraftRecord(draft) ||
      !coachWorkoutContextsMatch(draft, normalizedContext)
    ) {
      if (draft) {
        clearCoachWorkoutDraft(normalizedContext);
      }
      return null;
    }

    coachWorkoutDraftMemory.set(draftKey, draft);
    return draft;
  } catch (_error) {
    return null;
  }
}

function resetCoachWorkoutEditor() {
  const exerciseList = document.getElementById("coach-workout-exercises");
  const carousel = document.getElementById("coach-workout-carousel");
  const singleFormat = document.querySelector('input[name="coach_workout_format"][value="single"]');
  const gymInput = document.getElementById("coach-workout-gym");
  if (gymInput) gymInput.value = "";

  if (singleFormat) {
    singleFormat.checked = true;
  }

  if (exerciseList) {
    exerciseList.innerHTML = "";
  }
  if (carousel) delete carousel.dataset.coachWorkoutStarted;

  coachWorkoutPendingDeletes = [];
  coachWorkoutLastSavedSignature = "";
  addCoachWorkoutExercise();
  renumberCoachWorkoutExercises();
}

function restoreCoachWorkoutDraft(options = {}) {
  const context = normalizeCoachWorkoutContext(
    options.context || readCoachWorkoutActiveContext() || currentCoachWorkoutContext()
  );
  const draft = readCoachWorkoutDraft(context);
  const clientSelect = document.getElementById("coach-workout-client");
  const dateInput = document.getElementById("coach-workout-date");
  const exerciseList = document.getElementById("coach-workout-exercises");
  const clientExists = !context.clientEmail || Array.from(clientSelect?.options || [])
    .some((option) => option.value === context.clientEmail);

  if (!draft || !exerciseList || !clientExists) {
    return false;
  }

  if (options.updateFields !== false) {
    if (clientSelect) {
      clientSelect.value = context.clientEmail;
      syncCoachWorkoutClientName();
    }

    if (dateInput && context.entryDate) {
      dateInput.value = context.entryDate;
    }
  }

  const gymInput = document.getElementById("coach-workout-gym");
  if (gymInput) gymInput.value = String(draft.gymName || "");

  const formatInput = document.querySelector(
    `input[name="coach_workout_format"][value="${String(draft.format || "single").replace(/[^a-z_]/gi, "")}"]`
  );

  if (formatInput) {
    formatInput.checked = true;
  }

  exerciseList.innerHTML = "";
  const exercises = Array.isArray(draft.exercises) ? draft.exercises : [];

  (exercises.length > 0 ? exercises : [{}]).forEach((values) => {
    addCoachWorkoutExercise(values);
  });
  coachWorkoutPendingDeletes = (Array.isArray(draft.pendingDeletes) ? draft.pendingDeletes : [])
    .filter((item) => coachWorkoutContextsMatch(item, context))
    .map((item) => ({
      ...item,
      mutationId: Number(item.mutationId) || ++coachWorkoutPendingDeleteRevision
    }));
  coachWorkoutPendingDeleteRevision = coachWorkoutPendingDeletes.reduce((maximum, item) => (
    Math.max(maximum, Number(item.mutationId) || 0)
  ), coachWorkoutPendingDeleteRevision);
  coachWorkoutLastSavedSignature = String(draft.syncedSignature || "");
  coachWorkoutActiveContext = context;
  storeCoachWorkoutActiveContext(context);
  renumberCoachWorkoutExercises();
  setCoachWorkoutStatus("Draft restored. Autosave is on.");
  return true;
}

function switchCoachWorkoutContext() {
  updateCoachWorkoutClientViewLink();
  const nextContext = currentCoachWorkoutContext();
  const previousContext = normalizeCoachWorkoutContext(coachWorkoutActiveContext);
  const isAssigningFirstClient = Boolean(
    !previousContext.clientEmail &&
    nextContext.clientEmail &&
    previousContext.entryDate === nextContext.entryDate
  );

  if (coachWorkoutContextsMatch(previousContext, nextContext)) {
    return false;
  }

  window.CoachRestTimer?.stop();
  cancelCoachWorkoutAutosave();
  const previousDraftStored = storeCoachWorkoutDraft({}, {
    context: previousContext,
    markActive: false
  });
  coachWorkoutSaveEpoch += 1;
  coachWorkoutChangeRevision += 1;
  coachWorkoutAutosaveQueued = false;
  coachWorkoutAutosaveQueuedEpoch = null;
  coachWorkoutActiveContext = nextContext;

  const restored = restoreCoachWorkoutDraft({ context: nextContext, updateFields: false });

  if (!restored) {
    if (isAssigningFirstClient) {
      coachWorkoutLastSavedSignature = "";
      coachWorkoutPendingDeletes = [];
    } else {
      resetCoachWorkoutEditor();
    }
    storeCoachWorkoutActiveContext(nextContext);
    const draftStored = storeCoachWorkoutDraft();
    setCoachWorkoutStatus(
      draftStored
        ? isAssigningFirstClient
          ? "Session assigned to this client. Autosave is on."
          : "New session ready. Autosave is on."
        : "This session could not be backed up on this device. Keep this page open or use Save Workout.",
      !draftStored
    );

    if (isAssigningFirstClient) {
      scheduleCoachWorkoutAutosave({ recordChange: false });
    }
  } else {
    scheduleCoachWorkoutAutosave({ recordChange: false });
  }

  if (!previousDraftStored) {
    setCoachWorkoutStatus(
      "The previous session is kept only while this page stays open because this device could not store its draft.",
      true
    );
  }

  void loadCoachWorkoutPreviousHistory(nextContext);

  return true;
}

function cancelCoachWorkoutAutosave() {
  if (coachWorkoutAutosaveTimer) {
    window.clearTimeout(coachWorkoutAutosaveTimer);
    coachWorkoutAutosaveTimer = null;
  }
}

function focusCoachWorkoutVisibleField(exerciseIndex, field, setType = "", setIndex = 0, fallback = null) {
  const stack = document.getElementById("coach-workout-group-stack");
  const selector = field === "name"
    ? `[data-coach-grouped-name-input][data-coach-grouped-exercise-index="${exerciseIndex}"]`
    : `[data-coach-grouped-field="${field}"][data-coach-grouped-exercise-index="${exerciseIndex}"][data-coach-grouped-set-type="${setType}"][data-coach-grouped-set-index="${setIndex}"]`;
  const visible = stack?.querySelector(selector);

  if (visible) {
    const fields = visible.closest("[data-coach-grouped-name-fields]");
    const card = visible.closest("[data-coach-workout-group-card]");
    const toggle = card?.querySelector("[data-coach-grouped-name-toggle]");
    if (fields?.hidden) {
      fields.hidden = false;
      toggle?.setAttribute("aria-expanded", "true");
      const icon = toggle?.querySelector("i");
      if (icon) icon.textContent = "−";
    }
    if (field === "rir") {
      const options = visible.closest(".coach-gcoach-set")?.querySelector(".coach-gcoach-set-options");
      if (options) options.open = true;
    }
    const warmUp = visible.closest(".coach-gcoach-warmup");
    if (warmUp) warmUp.open = true;
    visible.focus();
    visible.scrollIntoView({ block: "center", behavior: "smooth" });
  } else {
    fallback?.focus();
  }
}

function coachWorkoutExerciseValues(options = {}) {
  const exerciseRows = Array.from(document.querySelectorAll("[data-coach-workout-exercise]"));
  const clientEmail = normalizeCoachWorkoutEmail(document.getElementById("coach-workout-client")?.value);
  const entryDate = document.getElementById("coach-workout-date")?.value || "";
  const codeContext = `${clientEmail}|${entryDate}`;
  const groupDetails = new Map();
  coachWorkoutGroups(coachWorkoutFormatValue(), exerciseRows).forEach((group, groupIndex) => {
    group.forEach(({ exercise }, groupPosition) => groupDetails.set(exercise, {
      groupId: exercise.dataset.coachWorkoutGroupId || "",
      groupFormat: coachWorkoutGroupFormat(group),
      groupIndex,
      groupPosition
    }));
  });

  if (exerciseRows.length === 0) {
    throw new Error("Add at least one exercise.");
  }

  const exercises = exerciseRows.map((row, index) => {
    const nameInput = row.querySelector("[data-coach-workout-name]");
    const name = nameInput?.value.trim() || "";

    if (!name) {
      if (options.focusInvalid) {
        focusCoachWorkoutVisibleField(index, "name", "", 0, nameInput);
      }
      throw new Error(`Exercise ${index + 1} needs a name.`);
    }

    const setRows = Array.from(row.querySelectorAll("[data-coach-workout-set-row]"));
    const sets = setRows.map((setRow, setIndex) => {
      const weightInput = setRow.querySelector("[data-coach-workout-weight]");
      const repsInput = setRow.querySelector("[data-coach-workout-reps]");
      const rirInput = setRow.querySelector("[data-coach-workout-rir]");
      const setType = coachWorkoutSetType(setRow.dataset.coachWorkoutSetType, setRow.dataset.coachWorkoutSetNumber);
      const setNumber = Number(setRow.dataset.coachWorkoutSetNumber || setIndex + 1);
      const typeIndex = coachWorkoutSetRowsByType(row, setType).indexOf(setRow);
      const weightText = weightInput?.value.trim() || "";
      const repsText = repsInput?.value.trim() || "";
      // Empty weight and reps save as zero; RIR remains optional.
      const weight = Number(weightText);
      const reps = Number(repsText);
      const rir = rirInput?.value === "" ? null : Number(rirInput?.value);

      if (weightInput?.validity?.badInput || !Number.isFinite(weight) || weight < 0) {
        if (options.focusInvalid) {
          focusCoachWorkoutVisibleField(index, "weight", setType, typeIndex, weightInput);
        }
        throw new Error(`${name} set ${setIndex + 1} needs a valid non-negative weight.`);
      }

      if (repsInput?.validity?.badInput || !Number.isInteger(reps) || reps < 0) {
        if (options.focusInvalid) {
          focusCoachWorkoutVisibleField(index, "reps", setType, typeIndex, repsInput);
        }
        throw new Error(`${name} set ${setIndex + 1} needs a non-negative whole-number rep count.`);
      }

      if (rir !== null && (!Number.isInteger(rir) || rir < 0 || rir > 4)) {
        if (options.focusInvalid) {
          focusCoachWorkoutVisibleField(index, "rir", setType, typeIndex, rirInput);
        }
        throw new Error(`${name} set ${setIndex + 1} RIR must be between 0 and 4.`);
      }

      return { setType, setNumber, weight, reps, rir };
    });

    return {
      ...groupDetails.get(row),
      code: row.dataset.coachWorkoutCodeContext === codeContext
        ? String(row.dataset.coachWorkoutCode || "").trim().toUpperCase()
        : "",
      name,
      sets,
      notes: row.querySelector("[data-coach-workout-notes]")?.value.trim() || ""
    };
  });
  const normalizedNames = exercises.map((exercise) => exercise.name.toLowerCase());

  if (new Set(normalizedNames).size !== normalizedNames.length) {
    throw new Error("Each exercise name must be unique. Combine repeated sets in one exercise card.");
  }

  return exercises;
}

function coachWorkoutExerciseNote(format, index, exercise) {
  format = exercise.groupFormat || format;
  if (Number.isInteger(exercise.groupIndex)) {
    const marker = format === "superset"
      ? `Superset ${exercise.groupIndex + 1}${String.fromCharCode(65 + exercise.groupPosition)}`
      : format === "circuit"
        ? `Circuit ${exercise.groupIndex + 1} · Station ${exercise.groupPosition + 1}`
        : "Straight sets";
    return [marker, exercise.notes].filter(Boolean).join("\n");
  }
  const formatNote = format === "superset"
    ? coachWorkoutFormatMarker(format, index)
    : format === "circuit"
      ? `Circuit training · ${coachWorkoutFormatMarker(format, index)}`
      : "Straight sets";
  const notes = [formatNote];

  if (exercise.notes) {
    notes.push(exercise.notes);
  }

  return notes.join("\n");
}

function coachWorkoutCodeNumber(code) {
  const match = String(code || "").match(/^CW(\d+)$/i);

  return match ? Number(match[1]) : 0;
}

function coachWorkoutCode(number) {
  return `CW${String(number).padStart(2, "0")}`;
}

function coachWorkoutSaveSignature(data) {
  return JSON.stringify({
    clientEmail: data.clientEmail,
    entryDate: data.entryDate,
    gymName: data.gymName,
    format: data.format,
    exercises: data.exercises.map((exercise) => ({
      code: exercise.code || "",
      groupId: exercise.groupId || "",
      groupFormat: exercise.groupFormat || data.format,
      groupIndex: exercise.groupIndex,
      groupPosition: exercise.groupPosition,
      name: exercise.name,
      sets: exercise.sets.map((set) => ({
        setType: set.setType,
        setNumber: set.setNumber,
        weight: set.weight,
        reps: set.reps,
        rir: set.rir
      })),
      notes: exercise.notes
    }))
  });
}

function coachWorkoutAutosaveData() {
  const form = document.getElementById("coach-workout-log-form");
  const clientEmail = normalizeCoachWorkoutEmail(document.getElementById("coach-workout-client")?.value);
  const entryDate = document.getElementById("coach-workout-date")?.value || "";

  if (!form?.checkValidity() || !clientEmail || !entryDate) {
    return null;
  }

  try {
    return {
      clientEmail,
      entryDate,
      gymName: coachWorkoutGymValue(),
      format: coachWorkoutFormatValue(),
      exercises: coachWorkoutExerciseValues()
    };
  } catch (_error) {
    return null;
  }
}

function coachWorkoutHasPendingDeletes(clientEmail, entryDate) {
  return coachWorkoutPendingDeletes.some((item) => (
    item.clientEmail === clientEmail && item.entryDate === entryDate
  ));
}

function queueCoachWorkoutPendingDelete(code, clientEmail, entryDate) {
  coachWorkoutPendingDeletes = coachWorkoutPendingDeletes.filter((item) => !(
    item.code === code && item.clientEmail === clientEmail && item.entryDate === entryDate
  ));
  coachWorkoutPendingDeleteRevision += 1;
  coachWorkoutPendingDeletes.push({
    code,
    clientEmail,
    entryDate,
    mutationId: coachWorkoutPendingDeleteRevision
  });
}

function queueCoachWorkoutExerciseRemoval(exercise) {
  const code = String(exercise?.dataset.coachWorkoutCode || "").trim().toUpperCase();
  const clientEmail = normalizeCoachWorkoutEmail(document.getElementById("coach-workout-client")?.value);
  const entryDate = document.getElementById("coach-workout-date")?.value || "";
  const codeContext = `${clientEmail}|${entryDate}`;

  if (!code || !clientEmail || !entryDate || exercise?.dataset.coachWorkoutCodeContext !== codeContext) {
    return;
  }

  queueCoachWorkoutPendingDelete(code, clientEmail, entryDate);
}

function scheduleCoachWorkoutAutosave(options = {}) {
  const recordChange = options.recordChange !== false;
  const delayMs = Number.isFinite(options.delayMs) ? options.delayMs : coachWorkoutAutosaveDelayMs;

  if (recordChange) {
    coachWorkoutChangeRevision += 1;
  }

  const draftStored = storeCoachWorkoutDraft();
  cancelCoachWorkoutAutosave();

  const autosaveData = coachWorkoutAutosaveData();

  if (!autosaveData) {
    setCoachWorkoutStatus(
      draftStored
        ? "Draft saved on this device. Complete the required fields to sync it."
        : "This draft could not be saved on this device. Keep this page open or use Save Workout.",
      !draftStored
    );
    return;
  }

  const signature = coachWorkoutSaveSignature(autosaveData);
  const hasPendingDeletes = coachWorkoutHasPendingDeletes(autosaveData.clientEmail, autosaveData.entryDate);

  if (signature === coachWorkoutLastSavedSignature && !hasPendingDeletes) {
    setCoachWorkoutStatus("Autosaved.");
    return;
  }

  if (coachWorkoutAutosaveInFlight) {
    coachWorkoutAutosaveQueued = true;
    coachWorkoutAutosaveQueuedEpoch = coachWorkoutSaveEpoch;
    setCoachWorkoutStatus("Saving the latest changes…");
    return;
  }

  setCoachWorkoutStatus(
    delayMs === 0
      ? "Autosaving…"
      : draftStored
        ? "Changes saved as a draft. Autosaving soon…"
        : "Changes could not be backed up on this device. Autosaving soon…",
    !draftStored
  );
  coachWorkoutAutosaveTimer = window.setTimeout(() => {
    coachWorkoutAutosaveTimer = null;
    saveCoachWorkout(null, { automatic: true });
  }, Math.max(delayMs, 0));
}

function withCoachWorkoutSaveLock(clientEmail, entryDate, operation) {
  const lockManager = window.navigator?.locks;

  if (!lockManager || typeof lockManager.request !== "function") {
    return operation();
  }

  return lockManager.request(
    `fwb-coach-session-logger:${clientEmail}|${entryDate}`,
    operation
  );
}

async function saveCoachWorkout(event, options = {}) {
  event?.preventDefault();

  const automatic = options.automatic === true;

  const form = document.getElementById("coach-workout-log-form");
  const saveButton = document.getElementById("coach-workout-save");
  const finishButton = document.getElementById("coach-workout-finish");
  const clientEmail = normalizeCoachWorkoutEmail(document.getElementById("coach-workout-client")?.value);
  const entryDate = document.getElementById("coach-workout-date")?.value || "";
  const gymName = coachWorkoutGymValue();
  const exerciseElements = Array.from(document.querySelectorAll("[data-coach-workout-exercise]"));

  if (!automatic) {
    cancelCoachWorkoutAutosave();
  }

  if (coachWorkoutAutosaveInFlight) {
    coachWorkoutAutosaveQueued = true;
    coachWorkoutAutosaveQueuedEpoch = coachWorkoutSaveEpoch;
    setCoachWorkoutStatus(automatic ? "Saving the latest changes…" : "Finishing the current autosave, then saving again…");
    return { saved: false, queued: true };
  }

  const isFormValid = automatic ? form?.checkValidity() : form?.reportValidity();

  if (!isFormValid) {
    const draftStored = automatic ? storeCoachWorkoutDraft() : false;

    setCoachWorkoutStatus(
      automatic
        ? draftStored
          ? "Draft saved on this device. Complete the required fields to sync it."
          : "This draft could not be saved on this device. Keep this page open or use Save Workout."
        : "Complete every required field before saving.",
      !automatic || !draftStored
    );
    return { saved: false, incomplete: true };
  }

  if (!clientEmail || !entryDate) {
    const draftStored = automatic ? storeCoachWorkoutDraft() : false;

    setCoachWorkoutStatus(
      automatic
        ? draftStored
          ? "Draft saved on this device. Choose a client and workout date to sync it."
          : "This draft could not be saved on this device. Keep this page open or use Save Workout."
        : "Choose a client and workout date first.",
      !automatic || !draftStored
    );
    return { saved: false, incomplete: true };
  }

  let exercises;

  try {
    exercises = coachWorkoutExerciseValues({ focusInvalid: !automatic });
  } catch (error) {
    const draftStored = automatic ? storeCoachWorkoutDraft() : false;

    setCoachWorkoutStatus(
      automatic
        ? draftStored
          ? "Draft saved on this device. Complete the exercise details to sync it."
          : "This draft could not be saved on this device. Keep this page open or use Save Workout."
        : error.message || "Check the exercise fields and try again.",
      !automatic || !draftStored
    );
    return { saved: false, incomplete: true };
  }

  const format = coachWorkoutFormatValue();
  const requestedData = { clientEmail, entryDate, gymName, format, exercises };
  const requestedSignature = coachWorkoutSaveSignature(requestedData);
  const requestedContext = { clientEmail, entryDate };
  const requestedPendingDeletes = coachWorkoutPendingDeletes
    .filter((item) => coachWorkoutContextsMatch(item, requestedContext))
    .map((item) => ({ ...item }));

  if (
    automatic &&
    requestedSignature === coachWorkoutLastSavedSignature &&
    !coachWorkoutHasPendingDeletes(clientEmail, entryDate)
  ) {
    setCoachWorkoutStatus("Autosaved.");
    return { saved: true, unchanged: true };
  }

  coachWorkoutAutosaveInFlight = true;
  const saveRevision = coachWorkoutChangeRevision;
  const saveEpoch = coachWorkoutSaveEpoch;

  if (saveButton) {
    saveButton.disabled = true;
  }
  if (finishButton) {
    finishButton.disabled = true;
  }
  setCoachWorkoutStatus(automatic ? "Autosaving…" : "Saving the workout…");

  try {
    const { planned, rows } = await withCoachWorkoutSaveLock(clientEmail, entryDate, async () => {
      const { data: existingRows, error: existingError } = await coachWorkoutSupabase
        .from("client_workout_logs")
        .select("exercise_code,exercise_name,set_number,set_type")
        .eq("client_email", clientEmail)
        .eq("entry_date", entryDate)
        .eq("workout_title", "Custom workout");

      if (existingError) {
        throw existingError;
      }

      const existing = existingRows || [];
      const existingCodeByName = new Map();
      let nextCodeNumber = existing.reduce((maximum, row) => (
        Math.max(maximum, coachWorkoutCodeNumber(row.exercise_code))
      ), 0) + 1;

      existing.forEach((row) => {
        const normalizedName = String(row.exercise_name || "").trim().toLowerCase();

        if (normalizedName && !existingCodeByName.has(normalizedName)) {
          existingCodeByName.set(normalizedName, row.exercise_code);
        }
      });

      const usedCodes = new Set();
      const plannedExercises = exercises.map((exercise) => {
        let code = exercise.code || existingCodeByName.get(exercise.name.toLowerCase()) || "";

        if (usedCodes.has(code)) {
          code = "";
        }

        while (!code || usedCodes.has(code)) {
          code = coachWorkoutCode(nextCodeNumber++);
        }

        usedCodes.add(code);

        return { ...exercise, code };
      });
      const plannedCodes = new Set(plannedExercises.map((exercise) => exercise.code));
      const pendingDeletes = requestedPendingDeletes.filter((item) => !plannedCodes.has(item.code));
      const plannedRows = plannedExercises.flatMap((exercise, exerciseIndex) => (
        exercise.sets.map((set, setIndex) => ({
          client_email: clientEmail,
          entry_date: entryDate,
          workout_title: "Custom workout",
          gym_name: gymName || null,
          exercise_code: exercise.code,
          exercise_name: exercise.name,
          set_number: set.setNumber,
          weight_used: set.weight,
          reps: set.reps,
          effort_scale: set.rir === null ? null : "rir",
          effort_value: set.rir,
          notes: coachWorkoutExerciseNote(format, exerciseIndex, exercise),
          source: "website",
          set_type: set.setType,
          exercise_order: exerciseIndex
        }))
      ));
      const { error: saveError } = await coachWorkoutSupabase
        .from("client_workout_logs")
        .upsert(plannedRows, { onConflict: "client_email,entry_date,workout_title,exercise_code,set_number" });

      if (saveError) {
        throw saveError;
      }

      for (const pendingDelete of pendingDeletes) {
        const { error: deleteError } = await coachWorkoutSupabase
          .from("client_workout_logs")
          .delete()
          .eq("client_email", pendingDelete.clientEmail)
          .eq("entry_date", pendingDelete.entryDate)
          .eq("workout_title", "Custom workout")
          .eq("exercise_code", pendingDelete.code);

        if (deleteError) {
          throw deleteError;
        }
      }

      for (const exercise of plannedExercises) {
        const plannedSetNumbers = new Set(exercise.sets.map((set) => Number(set.setNumber)));
        const staleSetNumbers = existing
          .filter((row) => row.exercise_code === exercise.code && !plannedSetNumbers.has(Number(row.set_number)))
          .map((row) => Number(row.set_number));

        if (staleSetNumbers.length > 0) {
          const { error: deleteError } = await coachWorkoutSupabase
            .from("client_workout_logs")
            .delete()
            .eq("client_email", clientEmail)
            .eq("entry_date", entryDate)
            .eq("workout_title", "Custom workout")
            .eq("exercise_code", exercise.code)
            .in("set_number", staleSetNumbers);

          if (deleteError) {
            throw deleteError;
          }
        }
      }

      return { planned: plannedExercises, rows: plannedRows };
    });
    const saveIsCurrent = (
      saveEpoch === coachWorkoutSaveEpoch &&
      coachWorkoutContextsMatch(coachWorkoutActiveContext, requestedContext)
    );

    if (!saveIsCurrent) {
      return { saved: true, rows: rows.length, stale: true };
    }

    const settledDeleteIds = new Set(requestedPendingDeletes.map((item) => item.mutationId));

    coachWorkoutPendingDeletes = coachWorkoutPendingDeletes.filter((item) => (
      !settledDeleteIds.has(item.mutationId)
    ));
    exerciseElements.forEach((exercise, index) => {
      if (document.body.contains(exercise) && planned[index]?.code) {
        exercise.dataset.coachWorkoutCode = planned[index].code;
        exercise.dataset.coachWorkoutCodeContext = `${clientEmail}|${entryDate}`;
      } else if (!document.body.contains(exercise) && planned[index]?.code) {
        queueCoachWorkoutPendingDelete(planned[index].code, clientEmail, entryDate);
      }
      exercise.querySelectorAll("[data-coach-workout-set-row]").forEach((row) => {
        const copy = coachWorkoutWeightCopies.get(row);
        const savedSet = planned[index]?.sets.find((set) => set.setNumber === Number(row.dataset.coachWorkoutSetNumber));
        if (copy && copy.revision <= saveRevision && savedSet && String(savedSet.weight) === copy.value) {
          clearCoachWorkoutWeightCopy(row);
        }
      });
    });
    void loadCoachWorkoutPreviousHistory(requestedContext);

    coachWorkoutLastSavedSignature = coachWorkoutSaveSignature({
      clientEmail,
      entryDate,
      gymName,
      format,
      exercises: planned
    });
    storeCoachWorkoutDraft({
      syncedAt: new Date().toISOString(),
      syncedSignature: coachWorkoutLastSavedSignature
    });

    setCoachWorkoutStatus(
      automatic
        ? `${rows.length} set${rows.length === 1 ? "" : "s"} autosaved.`
        : `${rows.length} set${rows.length === 1 ? "" : "s"} saved to ${planned.length} exercise${planned.length === 1 ? "" : "s"}. Autosave remains on.`
    );
    return { saved: true, rows: rows.length };
  } catch (error) {
    const saveIsCurrent = (
      saveEpoch === coachWorkoutSaveEpoch &&
      coachWorkoutContextsMatch(coachWorkoutActiveContext, requestedContext)
    );

    if (saveIsCurrent) {
      const draftStored = storeCoachWorkoutDraft();

      setCoachWorkoutStatus(
        automatic
          ? draftStored
            ? "Autosave could not sync. Your draft is safe on this device; use Save Workout to retry."
            : "Autosave could not sync and this device could not back up the draft. Keep this page open and use Save Workout to retry."
          : error.message || "The workout could not be saved. Try again.",
        true
      );
    }
    return { saved: false, error, stale: !saveIsCurrent };
  } finally {
    coachWorkoutAutosaveInFlight = false;

    if (saveButton) {
      saveButton.disabled = false;
    }
    if (finishButton) {
      finishButton.disabled = false;
    }

    const queuedSave = (
      coachWorkoutAutosaveQueued &&
      coachWorkoutAutosaveQueuedEpoch === coachWorkoutSaveEpoch
    );
    const sameEpochChanged = (
      saveEpoch === coachWorkoutSaveEpoch &&
      coachWorkoutChangeRevision !== saveRevision
    );

    coachWorkoutAutosaveQueued = false;
    coachWorkoutAutosaveQueuedEpoch = null;

    if (queuedSave || sameEpochChanged) {
      scheduleCoachWorkoutAutosave({ recordChange: false, delayMs: 0 });
    }
  }
}

async function finishCoachWorkout() {
  if (coachWorkoutAutosaveInFlight) {
    setCoachWorkoutStatus("An autosave is finishing. Tap Finish Workout again in a moment.");
    return;
  }

  const finishButton = document.getElementById("coach-workout-finish");

  if (finishButton) {
    finishButton.disabled = true;
  }

  const result = await saveCoachWorkout();

  if (result.saved && !result.stale) {
    clearCoachWorkoutElapsed();
    resetCoachWorkoutForm();
    setCoachWorkoutStatus("Workout finished and saved. The logger is ready for the next session.");
  }

  if (finishButton) {
    finishButton.disabled = false;
  }
}

function resetCoachWorkoutForm(options = {}) {
  window.CoachRestTimer?.stop();
  const form = document.getElementById("coach-workout-log-form");
  const selectedClient = document.getElementById("coach-workout-client")?.value || "";
  const previousContext = normalizeCoachWorkoutContext(coachWorkoutActiveContext);

  cancelCoachWorkoutAutosave();
  coachWorkoutAutosaveQueued = false;
  coachWorkoutAutosaveQueuedEpoch = null;
  coachWorkoutSaveEpoch += 1;
  coachWorkoutChangeRevision += 1;

  if (options.clearDraft !== false) {
    clearCoachWorkoutDraft(previousContext);
  }

  form?.reset();
  renderCoachWorkoutClients();
  const clientSelect = document.getElementById("coach-workout-client");

  if (clientSelect && Array.from(clientSelect.options).some((option) => option.value === selectedClient)) {
    clientSelect.value = selectedClient;
    syncCoachWorkoutClientName();
  }

  const dateInput = document.getElementById("coach-workout-date");

  if (dateInput) {
    dateInput.value = coachWorkoutToday();
  }

  resetCoachWorkoutEditor();
  coachWorkoutActiveContext = currentCoachWorkoutContext();

  if (
    options.clearDraft !== false &&
    !coachWorkoutContextsMatch(previousContext, coachWorkoutActiveContext)
  ) {
    clearCoachWorkoutDraft(coachWorkoutActiveContext);
  }

  if (options.persistContext !== false) {
    storeCoachWorkoutActiveContext(coachWorkoutActiveContext);
  }
  if (options.refreshHistory !== false) {
    void loadCoachWorkoutPreviousHistory(coachWorkoutActiveContext);
  }
  setCoachWorkoutStatus("Autosave is on. Choose a client and add the exercises completed today.");
}

function handleCoachWorkoutForm() {
  const form = document.getElementById("coach-workout-log-form");
  const exerciseList = document.getElementById("coach-workout-exercises");
  const groupStack = document.getElementById("coach-workout-group-stack");

  if (!form || !exerciseList) {
    return;
  }

  window.CoachRestTimer?.subscribe(renderCoachWorkoutInlineRest);
  document.getElementById("coach-workout-start-rest")?.addEventListener("click", () => window.CoachRestTimer?.start());
  form.addEventListener("invalid", (event) => {
    const disclosure = event.target.closest(".coach-gcoach-tool, .coach-gcoach-set-options");
    if (disclosure) disclosure.open = true;
  }, true);
  form.querySelectorAll(".coach-gcoach-tool").forEach((tool) => tool.addEventListener("toggle", () => {
    if (!tool.open) return;
    form.querySelectorAll(".coach-gcoach-tool[open]").forEach((open) => { if (open !== tool) open.open = false; });
  }));
  const updateKeyboard = () => {
    const viewport = window.visualViewport;
    const textField = document.activeElement?.matches('textarea, input:not([type="radio"]):not([type="checkbox"])');
    const keyboard = Boolean(textField && viewport && viewport.scale === 1 &&
      document.documentElement.clientHeight - viewport.height > 130);
    document.body.classList.toggle("coach-gcoach-keyboard", keyboard);
    if (keyboard) document.body.style.setProperty("--cw-visible-height", `${Math.round(viewport.height)}px`);
    else document.body.style.removeProperty("--cw-visible-height");
  };
  window.visualViewport?.addEventListener("resize", updateKeyboard);
  document.addEventListener("focusin", updateKeyboard);
  document.addEventListener("focusout", () => requestAnimationFrame(updateKeyboard));

  document.getElementById("coach-workout-first-exercise")?.addEventListener("click", (event) => {
    showCoachWorkoutExercisePicker(true, event.currentTarget);
  });

  document.getElementById("coach-workout-add-exercise")?.addEventListener("click", (event) => {
    showCoachWorkoutExercisePicker(true, event.currentTarget);
  });
  document.getElementById("coach-workout-reset")?.addEventListener("click", () => {
    if (window.confirm("Discard this workout? Unsaved sets on this device will be cleared.")) {
      clearCoachWorkoutElapsed();
      resetCoachWorkoutForm();
    }
  });
  document.getElementById("coach-workout-finish")?.addEventListener("click", finishCoachWorkout);
  form.addEventListener("submit", saveCoachWorkout);
  form.addEventListener("input", (event) => {
    if (event.target.matches("#coach-workout-library-search, #coach-rest-timer-duration")) return;
    if (event.target.matches("#coach-workout-gym")) syncCoachWorkoutToolLabels();
    if (event.target.matches("#coach-workout-client-name")) {
      handleCoachWorkoutClientNameInput(event.target);
      return;
    }
    if (event.target.matches("#coach-workout-client, #coach-workout-date")) {
      return;
    }

    scheduleCoachWorkoutAutosave();
  });
  form.addEventListener("change", (event) => {
    if (event.target.matches("#coach-workout-library-search, #coach-rest-timer-duration")) return;
    if (event.target.matches("#coach-workout-client-name")) return;
    if (event.target.matches("#coach-workout-client, #coach-workout-date")) {
      switchCoachWorkoutContext();
      return;
    }

    if (event.target.matches('input[name="coach_workout_format"]')) return;

    scheduleCoachWorkoutAutosave();
  });
  form.addEventListener("click", (event) => {
    if (!event.target.matches('input[name="coach_workout_format"]')) return;
    // Clicking the already-selected starting format also resets individual card overrides.
    const format = event.target.value;
    event.target.closest(".coach-gcoach-tool")?.removeAttribute("open");
    coachWorkoutExerciseElements().forEach((exercise) => {
      delete exercise.dataset.coachWorkoutGroupId;
      delete exercise.dataset.coachWorkoutGroupFormat;
    });
    resizeUntouchedCoachWorkoutExercises(format, coachWorkoutDefaultExerciseCount(format));
    renumberCoachWorkoutExercises();
    scheduleCoachWorkoutAutosave();
  });
  exerciseList.addEventListener("input", (event) => {
    const exercise = event.target.closest("[data-coach-workout-exercise]");

    if (event.target.matches("[data-coach-workout-name]")) {
      refreshCoachWorkoutPreviousHistoryCards();
      renderCoachWorkoutSuggestions(event.target);
      return;
    }

    if (exercise && event.target.matches("[data-coach-workout-set-label], [data-coach-workout-weight], [data-coach-workout-reps], [data-coach-workout-notes]")) {
      if (event.target.matches("[data-coach-workout-weight]")) {
        clearCoachWorkoutWeightCopy(event.target.closest("[data-coach-workout-set-row]"));
      }
      updateCoachWorkoutSetRows(exercise);
      const notesState = exercise.querySelector("[data-coach-workout-notes-state]");
      if (notesState) notesState.textContent = exercise.querySelector("[data-coach-workout-notes]")?.value.trim() ? "Added" : "";
    }
  });
  exerciseList.addEventListener("click", (event) => {
    const suggestionButton = event.target.closest("[data-coach-workout-suggestion]");
    const removeButton = event.target.closest("[data-coach-workout-remove]");
    const toggleButton = event.target.closest("[data-coach-workout-toggle]");
    const addSetButton = event.target.closest("[data-coach-workout-add-set]");
    const deleteSetButton = event.target.closest("[data-coach-workout-delete-set]");
    const addSupersetButton = event.target.closest("[data-coach-workout-add-superset]");
    const notesButton = event.target.closest("[data-coach-workout-notes-toggle]");
    const exercise = event.target.closest("[data-coach-workout-exercise]");

    if (suggestionButton && exercise) {
      const input = exercise.querySelector("[data-coach-workout-name]");
      if (input) input.value = suggestionButton.dataset.coachWorkoutSuggestion || "";
      closeCoachWorkoutSuggestions();
      scheduleCoachWorkoutAutosave();
      input?.focus();
      return;
    }

    if (toggleButton && exercise) {
      const detail = exercise.querySelector(".coach-workout-exercise-detail");
      const expanded = toggleButton.getAttribute("aria-expanded") !== "false";
      toggleButton.setAttribute("aria-expanded", String(!expanded));
      toggleButton.setAttribute("aria-label", expanded ? "Expand exercise" : "Collapse exercise");
      exercise.classList.toggle("is-open", !expanded);
      if (detail) detail.hidden = expanded;
      return;
    }

    if (addSetButton && exercise) {
      const rows = exercise.querySelector("[data-coach-workout-set-rows]");
      const currentRows = Array.from(rows?.querySelectorAll("[data-coach-workout-set-row]") || []);
      const last = currentRows[currentRows.length - 1];
      const values = {
        weight: last?.querySelector("[data-coach-workout-weight]")?.value || "",
        reps: last?.querySelector("[data-coach-workout-reps]")?.value || "",
        rir: last?.querySelector("[data-coach-workout-rir]")?.value || ""
      };
      rows?.insertAdjacentHTML("beforeend", coachWorkoutSetMarkup(values, currentRows.length));
      updateCoachWorkoutSetRows(exercise);
      scheduleCoachWorkoutAutosave();
      rows?.querySelector("[data-coach-workout-set-row]:last-child [data-coach-workout-weight]")?.focus();
      return;
    }

    if (deleteSetButton && exercise) {
      const rows = exercise.querySelectorAll("[data-coach-workout-set-row]");
      if (rows.length > 1) rows[rows.length - 1].remove();
      updateCoachWorkoutSetRows(exercise);
      scheduleCoachWorkoutAutosave();
      return;
    }

    if (addSupersetButton && exercise) {
      const pairedExercise = addCoachWorkoutExercise({}, exercise);
      scheduleCoachWorkoutAutosave();
      pairedExercise?.querySelector("[data-coach-workout-name]")?.focus();
      return;
    }

    if (notesButton && exercise) {
      const content = document.getElementById(notesButton.getAttribute("aria-controls"));
      const icon = notesButton.querySelector("span[aria-hidden]");
      const expanded = notesButton.getAttribute("aria-expanded") === "true";
      notesButton.setAttribute("aria-expanded", String(!expanded));
      if (content) content.hidden = expanded;
      if (icon) icon.textContent = expanded ? "+" : "−";
      if (!expanded) content?.querySelector("textarea")?.focus();
      return;
    }

    if (!removeButton || !exercise || exerciseList.querySelectorAll("[data-coach-workout-exercise]").length <= 1) {
      return;
    }

    queueCoachWorkoutExerciseRemoval(exercise);
    exercise.remove();
    renumberCoachWorkoutExercises();
    scheduleCoachWorkoutAutosave();
  });
  exerciseList.addEventListener("focusin", (event) => {
    if (event.target.matches("[data-coach-workout-name]")) {
      renderCoachWorkoutSuggestions(event.target);
    }
  });
  exerciseList.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && event.target.matches("[data-coach-workout-name]")) {
      closeCoachWorkoutSuggestions();
      event.target.setAttribute("aria-expanded", "false");
    }
  });
  groupStack?.addEventListener("input", (event) => {
    const card = event.target.closest("[data-coach-workout-group-card]");
    const exerciseIndex = Number(event.target.dataset.coachGroupedExerciseIndex);
    const exercise = coachWorkoutExerciseElements()[exerciseIndex];

    if (event.target.matches("[data-coach-grouped-name-input]")) {
      const canonicalName = exercise?.querySelector("[data-coach-workout-name]");
      const nameRows = Array.from(card?.querySelectorAll("[data-coach-grouped-name-row]") || []);
      const position = nameRows.indexOf(event.target.closest("[data-coach-grouped-name-row]"));
      const keyName = card?.querySelector(`[data-coach-grouped-exercise-name="${position}"]`);

      if (canonicalName) canonicalName.value = event.target.value;
      if (keyName) keyName.textContent = event.target.value.trim() || `Exercise ${exerciseIndex + 1}`;
      if (card?.dataset.coachWorkoutFormat === "single") {
        const title = card.querySelector("[data-coach-grouped-title]");
        if (title) title.textContent = event.target.value.trim() || `Exercise ${exerciseIndex + 1}`;
      }
      refreshCoachWorkoutPreviousHistoryCards();
      renderCoachWorkoutSuggestions(event.target);
      return;
    }

    if (event.target.matches("[data-coach-grouped-notes]")) {
      const canonicalNotes = exercise?.querySelector("[data-coach-workout-notes]");
      if (canonicalNotes) canonicalNotes.value = event.target.value;
      return;
    }

    if (event.target.matches("[data-coach-grouped-field]")) {
      const row = coachWorkoutCanonicalGroupedRow(
        exerciseIndex,
        event.target.dataset.coachGroupedSetType,
        event.target.dataset.coachGroupedSetIndex
      );
      const field = event.target.dataset.coachGroupedField;
      const canonicalField = field === "weight"
        ? row?.querySelector("[data-coach-workout-weight]")
        : field === "reps"
          ? row?.querySelector("[data-coach-workout-reps]")
          : row?.querySelector("[data-coach-workout-rir]");

      if (field === "weight") clearCoachWorkoutWeightCopy(row);
      if (row && canonicalField && canonicalField.value !== event.target.value) delete row.dataset.coachWorkoutExplicitLog;
      if (canonicalField) canonicalField.value = event.target.value;
      updateCoachWorkoutSetRows(exercise);
      refreshCoachWorkoutGroupedProgress(card);
    }
  });
  groupStack?.addEventListener("change", (event) => {
    if (event.target.matches('[data-coach-grouped-field="rir"]')) {
      event.target.dispatchEvent(new Event("input", { bubbles: true }));
    }
  });
  groupStack?.addEventListener("click", (event) => {
    const card = event.target.closest("[data-coach-workout-group-card]");
    const copy = event.target.closest("[data-coach-copy-weights]");
    const undoCopy = event.target.closest("[data-coach-undo-weights]");
    if (copy || undoCopy) {
      if (copy) copyCoachWorkoutWeights(copy);
      else undoCoachWorkoutWeights(undoCopy);
      return;
    }
    const suggestion = event.target.closest("[data-coach-workout-suggestion]");
    const toggle = event.target.closest("[data-coach-grouped-name-toggle]");
    const remove = event.target.closest("[data-coach-grouped-delete-exercise]");
    const addRound = event.target.closest("[data-coach-grouped-add-round]");
    const deleteRound = event.target.closest("[data-coach-grouped-delete-round]");
    const logRound = event.target.closest("[data-coach-grouped-log-round]");
    const groupFormat = event.target.closest("[data-coach-grouped-format]");
    const addGroupExercise = event.target.closest("[data-coach-grouped-add-exercise]");

    if (groupFormat && card) {
      changeCoachWorkoutGroupFormat(card, groupFormat.dataset.coachGroupedFormat);
      return;
    }
    if (addGroupExercise && card) {
      addCoachWorkoutGroupExercise(card);
      return;
    }
    const restToggle = event.target.closest("[data-coach-rest-toggle]");
    const restAdjust = event.target.closest("[data-coach-rest-adjust]");
    const restSkip = event.target.closest("[data-coach-rest-skip]");

    if (restToggle || restAdjust || restSkip) {
      const section = event.target.closest("[data-coach-rest-owner]");
      const state = window.CoachRestTimer?.getState();
      if (state?.active && state.inline && state.owner === section?.dataset.coachRestOwner) {
        if (restSkip) window.CoachRestTimer.stop();
        else if (restToggle) window.CoachRestTimer.toggle();
        else window.CoachRestTimer.adjust(Number(restAdjust.dataset.coachRestAdjust));
      }
      return;
    }

    if (logRound && card) {
      const section = logRound.closest("[data-coach-grouped-section]");
      const missingName = coachWorkoutGroupedExerciseIndexes(card).find((index) =>
        !coachWorkoutExerciseElements()[index]?.querySelector("[data-coach-workout-name]")?.value.trim());
      if (missingName !== undefined) {
        focusCoachWorkoutVisibleField(missingName, "name");
        setCoachWorkoutStatus("Choose an exercise before logging a set.", true);
        return;
      }
      const fields = Array.from(section.querySelectorAll('input[data-coach-grouped-field]'));
      const invalid = fields.find((field) => !field.checkValidity());
      if (invalid) {
        invalid.focus();
        setCoachWorkoutStatus("Enter valid weight and reps for each exercise before logging this set or round.", true);
        return;
      }
      fields.forEach((field) => {
        if (field.value !== "") return;
        field.value = "0";
        field.dispatchEvent(new Event("input", { bubbles: true }));
      });
      coachWorkoutCopyEntries(section).forEach(({ row }) => {
        clearCoachWorkoutWeightCopy(row);
        if (logRound.hasAttribute?.("data-coach-gcoach-log")) row.dataset.coachWorkoutExplicitLog = "true";
      });
      refreshCoachWorkoutGroupedProgress(card);
      scheduleCoachWorkoutAutosave({ delayMs: 0 });
      window.CoachRestTimer?.start({ inline: true, owner: section.dataset.coachRestOwner });
      return;
    }

    if (suggestion) {
      const input = suggestion.closest("[data-coach-grouped-name-row]")?.querySelector("[data-coach-grouped-name-input]");
      if (input) {
        input.value = suggestion.dataset.coachWorkoutSuggestion || "";
        input.dispatchEvent(new Event("input", { bubbles: true }));
        closeCoachWorkoutSuggestions();
        const editorToggle = card?.querySelector("[data-coach-grouped-name-toggle]");
        if (card?.dataset.coachWorkoutFormat === "single" && editorToggle) {
          editorToggle.click();
          editorToggle.focus({ preventScroll: true });
        } else input.focus();
      }
      return;
    }

    if (toggle) {
      const fields = card?.querySelector("[data-coach-grouped-name-fields]");
      const expanded = toggle.getAttribute("aria-expanded") !== "false";
      toggle.setAttribute("aria-expanded", String(!expanded));
      if (fields) fields.hidden = expanded;
      const icon = toggle.querySelector("i");
      if (icon) icon.textContent = expanded ? "⋯" : "−";
      return;
    }

    if (remove && coachWorkoutExerciseElements().length > 1) {
      const exerciseIndex = Number(remove.dataset.coachGroupedDeleteExercise);
      const exercise = coachWorkoutExerciseElements()[exerciseIndex];
      if (exercise) {
        queueCoachWorkoutExerciseRemoval(exercise);
        exercise.remove();
        renumberCoachWorkoutExercises();
        scheduleCoachWorkoutAutosave();
      }
      return;
    }

    if (addRound && card) {
      addCoachWorkoutGroupedRound(card);
      scheduleCoachWorkoutAutosave();
      return;
    }

    if (deleteRound && card) {
      if (deleteCoachWorkoutGroupedRound(card)) scheduleCoachWorkoutAutosave();
    }
  });
  groupStack?.addEventListener("focusin", (event) => {
    if (event.target.matches("[data-coach-grouped-name-input]")) {
      renderCoachWorkoutSuggestions(event.target);
    }
  });
  groupStack?.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && event.target.matches("[data-coach-grouped-name-input]")) {
      closeCoachWorkoutSuggestions();
      event.target.setAttribute("aria-expanded", "false");
    }
  });
  document.addEventListener("click", (event) => {
    if (!event.target.closest(".coach-workout-exercise-name, .coach-workout-group-name-input, [data-coach-workout-suggestions]")) {
      closeCoachWorkoutSuggestions();
    }
  });
  window.addEventListener("pagehide", () => storeCoachWorkoutDraft());
}

async function loadCoachWorkoutData() {
  const [programResult, exerciseResult] = await Promise.all([
    coachWorkoutSupabase
      .from("client_programs")
      .select("id,client_email,client_name,active,client_archived,updated_at,created_at")
      .order("client_name", { ascending: true }),
    loadCoachWorkoutExerciseCatalog()
  ]);

  if (programResult.error) {
    throw new Error(`Clients could not be loaded: ${programResult.error.message}`);
  }

  if (exerciseResult.error) {
    throw new Error(`Exercise suggestions could not be loaded: ${exerciseResult.error.message}`);
  }

  coachWorkoutPrograms = programResult.data || [];
  coachWorkoutExerciseLibrary = exerciseResult.data || [];
  renderCoachWorkoutClients();
}

async function loadCoachWorkoutExerciseCatalog() {
  const data = [];
  const size = 500;
  for (let offset = 0; ; offset += size) {
    const result = await coachWorkoutSupabase.from("exercise_library")
      .select("name,primary_muscle,secondary_muscles,is_active,sort_order,image_url,motion_url,instructions")
      .setHeader("x-fwb-recovery-catalog", "1")
      .order("sort_order", { ascending: true })
      .order("name", { ascending: true })
      .order("id", { ascending: true })
      .range(offset, offset + size - 1);
    if (result.error) return result;
    const page = Array.isArray(result.data) ? result.data : [];
    data.push(...page);
    if (page.length < size) return { data };
  }
}

async function signOutCoachWorkout() {
  window.CoachRestTimer?.stop();
  cancelCoachWorkoutAutosave();
  coachWorkoutSaveEpoch += 1;
  coachWorkoutAutosaveQueued = false;
  coachWorkoutAutosaveQueuedEpoch = null;

  if (coachWorkoutSupabase) {
    await coachWorkoutSupabase.auth.signOut();
  }

  redirectToCoachWorkoutLogin();
}

async function bootCoachWorkoutPage() {
  if (!document.querySelector(".coach-workout-log-page")) {
    return;
  }

  handleCoachWorkoutForm();
  handleCoachWorkoutExercisePicker();
  handleCoachWorkout1439Page();
  document.querySelector("[data-coach-workout-sign-out]")?.addEventListener("click", signOutCoachWorkout);

  if (!coachWorkoutSupabase) {
    setCoachWorkoutAccessStatus("The private coach portal is not configured.", true);
    return;
  }

  const user = await restoreCoachWorkoutUser();

  if (!user) {
    return;
  }

  if (!isCoachWorkoutEmail(user.email)) {
    await coachWorkoutSupabase.auth.signOut();
    redirectToCoachWorkoutLogin();
    return;
  }

  coachWorkoutDraftOwner = normalizeCoachWorkoutEmail(user.email);

  try {
    await loadCoachWorkoutData();
    resetCoachWorkoutForm({ clearDraft: false, persistContext: false, refreshHistory: false });
    // Reopen on the current local date; older drafts remain available by selecting their date.
    const initialContext = {
      clientEmail: "",
      entryDate: coachWorkoutToday()
    };
    const clientSelect = document.getElementById("coach-workout-client");
    if (Array.from(clientSelect?.options || []).some((option) => option.value === initialContext.clientEmail)) {
      clientSelect.value = initialContext.clientEmail;
    }
    const restoredDraft = restoreCoachWorkoutDraft({ context: initialContext });

    if (restoredDraft) {
      scheduleCoachWorkoutAutosave({ recordChange: false });
    } else {
      coachWorkoutActiveContext = currentCoachWorkoutContext();
      storeCoachWorkoutActiveContext(coachWorkoutActiveContext);
    }
    void loadCoachWorkoutPreviousHistory(coachWorkoutActiveContext);
    document.getElementById("coach-workout-access-status")?.setAttribute("hidden", "");
    document.getElementById("coach-workout-log-form")?.removeAttribute("hidden");
    document.getElementById("coach-workout-save")?.removeAttribute("hidden");
    const signOutButton = document.querySelector("[data-coach-workout-sign-out]");

    if (signOutButton) {
      signOutButton.hidden = false;
    }
  } catch (loadError) {
    setCoachWorkoutAccessStatus(loadError.message || "The workout logger could not be loaded.", true);
  }
}

bootCoachWorkoutPage();
