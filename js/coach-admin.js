const coachConfig = window.FWB_SUPABASE_CONFIG || {};
const coachEmails = ["benjaminbenz.fit@gmail.com"];
const hasCoachConfig = Boolean(
  coachConfig.url &&
  coachConfig.anonKey &&
  !coachConfig.url.includes("PASTE_") &&
  !coachConfig.anonKey.includes("PASTE_")
);
const coachSupabase = hasCoachConfig && window.supabase
  ? window.supabase.createClient(coachConfig.url, coachConfig.anonKey, {
      auth: {
        storage: window.FWB_AUTH_SESSION.storage,
        persistSession: true,
        autoRefreshToken: true,
        detectSessionInUrl: true
      }
    })
  : null;
const workoutSlots = [1, 2, 3, 4, 5, 6, 7];
const coachLoginUrl = "coach-login.html";
const warmupExerciseCode = "WARMUP";
const cardioExerciseCode = "CARDIO";
const warmUpSetNumberBase = 1000;
const coachAdminSidebarStorageKey = "fwb_coach_admin_sidebar_collapsed";
// Pack capacity is not part of the history snapshot. Only show a remaining balance for a verified pack.
const coachAlexVerifiedPackSizes = new Map([[5, 100]]);
const coachAdminTabNames = new Set([
  "home",
  "inbox",
  "clients",
  "session-counts",
  "profile",
  "program",
  "workouts",
  "library",
  "notifications",
  "settings",
  "nutrition",
  "progress",
  "notes",
  "logs",
  "sessions",
  "overview",
  "training",
  "training-history"
]);

// Client views that show several existing panels together.
const coachClientPanelGroups = Object.freeze({
  training: ["training-nav", "program", "workouts"],
  program: ["training-nav", "program", "workouts"],
  workouts: ["training-nav", "program", "workouts"],
  "training-history": ["training-nav", "logs"],
  logs: ["training-nav", "logs"]
});
const coachClientMenuAliases = Object.freeze({
  program: "training", workouts: "training", logs: "training", "training-history": "training"
});

function requestedCoachAdminTab() {
  const requestedTab = new URLSearchParams(window.location.search).get("tab") || "home";
  return coachAdminTabNames.has(requestedTab) ? requestedTab : "home";
}

function requestedCoachClientsSection() {
  const section = new URLSearchParams(window.location.search).get("section");
  return section === "sessions" ? "sessions" : "roster";
}

function isWarmUpWorkoutSet(set) {
  return set?.set_type === "warm_up" || (!set?.set_type && Number(set?.set_number) > warmUpSetNumberBase);
}

function workoutSetLabel(set) {
  if (isWarmUpWorkoutSet(set)) {
    return `Warm-up W${Math.max(1, Number(set?.set_number || 0) - warmUpSetNumberBase)}`;
  }
  return `Set ${Number(set?.set_number || 1)}`;
}

let programs = [];
let selectedProgramId = "";
let coachAppleHealthController = null;
let progressEntries = [];
let progressPhotos = [];
let dexaReports = [];
let trainingLogs = [];
let coachTrainingLogLoadVersion = 0;
let foodLogs = [];
let recentTrainingLogs = [];
let clientFitnessQuestionnaires = [];
let trainingLogDateFilter = "";
let trainingLogSearchFilter = "";
let workoutAnalysis = null;
let workoutAnalysisStatusText = "Choose a client to analyze workout logs.";
let isWorkoutAnalysisLoading = false;
let showingArchivedClients = false;
let coachClientsView = "personal_training";
let coachClientDeviceFilter = "all";
let coachClientDeviceRows = new Map();
let coachClientDeviceState = "loading";
let coachClientDeviceLoad = 0;
let coachClientDeviceSaving = false;
const coachClientDeviceLabels = Object.freeze({
  iphone: "iPhone", android: "Android", both: "iPhone + Android", unknown: "Not confirmed"
});
let coachFwbSessionMonth = "";
let coachFwbSessionRequest = 0;
let coachAlexPacks = new Map();
let coachAlexPack = null;
let coachAlexPage = 0;
let coachAlexHistoryRequest = 0;
let coachAlexSnapshotAt = null;
let coachAlexHistoryState = "loading";
const coachAlexHistoryPageSize = 25;
let clientSearchTerm = "";
let clientSuggestionsOpen = false;
let activeClientSuggestion = -1;
let activeAdminTab = requestedCoachAdminTab();
let pendingProgramCopy = null;
let exerciseLibraryRecords = [];
let selectedExerciseLibraryId = "";
let exerciseLibrarySearchTerm = "";
let exerciseLibraryView = "cards";
let isExerciseLibrarySaving = false;
let exerciseVideoPreviewUrl = "";
let clientCustomExerciseLogs = [];
let clientExerciseNameClientEmail = "";
let selectedClientExerciseNameKey = "";
let clientExerciseNameLoadToken = 0;
let isClientExerciseNameLoading = false;
let clientExerciseNameLoadError = "";
let isClientExerciseNameMutating = false;
let allClientAddedExerciseLogs = [];
let clientAddedExerciseSearchTerm = "";
let clientAddedExerciseLoadToken = 0;
let clientAddedExerciseLoaded = false;
let isClientAddedExerciseLoading = false;
let clientAddedExerciseLoadError = "";
let editingClientAddedExerciseKey = "";
let isClientAddedExerciseMutating = false;
let coachNotificationsController = null;
let coachMessagesController = null;
let openCoachActivityComment = null;
let inviteClientReturnFocus = null;
let inviteClientSavedProgram = null;
let pendingSignupApproval = null;
let clientAccessRequestsLoadVersion = 0;
let clientWorkoutScheduleLoadToken = 0;

function adminStatus(message) {
  const status = document.getElementById("admin-save-status");

  if (status) {
    status.textContent = message;
  }
}

async function withSlowStatus(promise, message, onSlow, delayMs = 12000) {
  const delayId = window.setTimeout(() => {
    if (typeof onSlow === "function") {
      onSlow(message);
    }
  }, delayMs);

  try {
    return await promise;
  } finally {
    window.clearTimeout(delayId);
  }
}

function withRequestTimeout(promise, message, timeoutMs = 15000) {
  let timeoutId;
  const timeout = new Promise((_, reject) => {
    timeoutId = window.setTimeout(() => {
      reject(new Error(message));
    }, timeoutMs);
  });

  return Promise.race([promise, timeout]).finally(() => {
    window.clearTimeout(timeoutId);
  });
}

async function fetchWithTimeout(url, options = {}, timeoutMs = 20000) {
  const controller = new AbortController();
  const timeoutId = window.setTimeout(() => {
    controller.abort();
  }, timeoutMs);

  try {
    return await fetch(url, {
      ...options,
      signal: controller.signal
    });
  } finally {
    window.clearTimeout(timeoutId);
  }
}

function setClientInviteBusy(isBusy) {
  const saveButton = document.getElementById("save-client-button");
  const inviteButton = document.getElementById("send-invite-button");
  const textButton = document.getElementById("text-invite-button");
  const closeButtons = document.querySelectorAll("[data-close-invite-client]");

  if (saveButton) {
    saveButton.disabled = isBusy || Boolean(pendingSignupApproval);
  }

  if (inviteButton) {
    inviteButton.disabled = isBusy;
  }

  if (textButton) {
    textButton.disabled = isBusy || Boolean(pendingSignupApproval);
  }

  const form = document.getElementById("program-editor");
  ["invite_client_email", "invite_client_name", "invite_client_phone"].forEach((name) => {
    if (form?.elements[name]) {
      form.elements[name].disabled = isBusy;
    }
  });

  closeButtons.forEach((button) => {
    button.disabled = isBusy;
  });
}

function errorMentionsMissingColumn(error, columnName) {
  const message = String(error?.message || error?.details || "");

  return message.includes(columnName) && (
    message.includes("column") ||
    message.includes("schema cache") ||
    message.includes("Could not find")
  );
}

async function insertCopiedProgram(payload) {
  const insertPayload = { ...payload };
  let result = await coachSupabase
    .from("client_programs")
    .insert(insertPayload)
    .select("*")
    .single();

  if (result.error && errorMentionsMissingColumn(result.error, "client_phone")) {
    delete insertPayload.client_phone;
    result = await coachSupabase
      .from("client_programs")
      .insert(insertPayload)
      .select("*")
      .single();
  }

  return result;
}

function sendToCoachLogin({ preserveDestination = false } = {}) {
  const workspace = document.getElementById("coach-admin-workspace");
  if (workspace) workspace.hidden = true;
  ++coachAlexHistoryRequest;
  coachAlexPacks = new Map();
  coachAlexSnapshotAt = null;
  coachAlexHistoryState = "loading";
  syncCoachAdminMobileNavigationMount();
  const tab = preserveDestination ? requestedCoachAdminTab() : "";
  let returnTo = "";
  if (document.querySelector(".coach-exercise-library-page")) {
    returnTo = "/coach-exercise-library.html";
  } else if (tab === "inbox") {
    returnTo = "/coach-admin.html?tab=inbox";
  }
  window.location.href = returnTo
    ? `${coachLoginUrl}${coachLoginUrl.includes("?") ? "&" : "?"}return_to=${encodeURIComponent(returnTo)}`
    : coachLoginUrl;
}

function showCoachAccessError() {
  let status = document.getElementById("coach-access-status");

  const exerciseLibraryStatus = document.getElementById("coach-exercise-library-access-status");
  if (exerciseLibraryStatus) {
    exerciseLibraryStatus.textContent = "We couldn't confirm your sign-in. Check your connection and refresh this page to try again.";
    exerciseLibraryStatus.hidden = false;
    return;
  }

  if (!status) {
    const workspace = document.getElementById("coach-admin-workspace");
    if (!workspace) return;
    status = document.createElement("section");
    status.id = "coach-access-status";
    status.className = "admin-card";
    status.setAttribute("role", "status");
    workspace.before(status);
  }

  status.textContent = "We couldn't confirm your sign-in. Check your connection and refresh this page to try again.";
  status.hidden = false;
}

async function restoreCoachAdminUser() {
  try {
    const { data, error } = await withRequestTimeout(
      coachSupabase.auth.getSession(),
      "GRUNTR Coach access check timed out."
    );
    if (error) throw error;

    const user = data?.session?.user;
    if (!user) sendToCoachLogin({ preserveDestination: true });
    return user || null;
  } catch (error) {
    if (window.FWB_AUTH_SESSION.requiresLogin(error)) {
      sendToCoachLogin({ preserveDestination: true });
    } else {
      showCoachAccessError();
    }
    return null;
  }
}

function inviteRedirectUrl() {
  if (window.location.hostname === "benjaminbenz.com" || window.location.hostname === "www.benjaminbenz.com") {
    return `${window.location.origin}/client-invite.html`;
  }

  return "https://benjaminbenz.com/client-invite.html";
}

function normalizeEmail(value) {
  return String(value || "").trim().toLowerCase();
}

function programsForClientRecord(program) {
  const normalizedEmail = normalizeEmail(program?.client_email);

  if (!normalizedEmail) {
    return program?.id ? [program] : [];
  }

  const matches = programs.filter((item) => normalizeEmail(item.client_email) === normalizedEmail);

  return matches.length > 0 ? matches : (program?.id ? [program] : []);
}

function clientProgramIds(program) {
  return programsForClientRecord(program)
    .map((item) => item.id)
    .filter(Boolean);
}

function escapeHtml(value) {
  return String(value ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#039;");
}

function normalizeLogSearch(value) {
  return String(value || "").trim().toLowerCase();
}

function logFieldsMatchSearch(fields, query) {
  const term = normalizeLogSearch(query);

  if (!term) {
    return true;
  }

  const haystack = fields.map((value) => normalizeLogSearch(value)).join(" ");
  const tokens = term.split(/\s+/).filter(Boolean);

  return tokens.every((token) => haystack.includes(token));
}

function trainingLogMatchesSearch(log, query) {
  return logFieldsMatchSearch([
    log.entry_date,
    log.workout_title,
    log.exercise_code,
    log.exercise_name,
    log.notes
  ], query);
}

function parseCardioNotes(notes = "") {
  const text = String(notes || "");
  const caloriesMatch = text.match(/(?:^|\n)Calories:\s*(\d+(?:\.\d+)?)/i);
  const noteText = text
    .replace(/(?:^|\n)Calories:\s*\d+(?:\.\d+)?\.?/i, "")
    .trim();

  return {
    calories: caloriesMatch ? caloriesMatch[1] : "",
    notes: noteText
  };
}

function cardioDisplay(log) {
  const parts = [];

  if (log.weight_used !== null && log.weight_used !== undefined && log.weight_used !== "") {
    parts.push(`${log.weight_used} min`);
  }

  if (log.reps !== null && log.reps !== undefined && log.reps !== "") {
    parts.push(`${log.reps} mi`);
  }

  const parsedNotes = parseCardioNotes(log.notes);

  if (parsedNotes.calories) {
    parts.push(`${parsedNotes.calories} cal`);
  }

  return parts.join(" · ") || "Cardio saved";
}

function warmupDisplay(log) {
  const parts = [];

  if (log.weight_used !== null && log.weight_used !== undefined && log.weight_used !== "") {
    parts.push(`${log.weight_used} min`);
  }

  if (log.notes) {
    parts.push(log.notes);
  }

  return parts.join(" · ") || "Warm-up saved";
}

function exerciseNoteSummary(sets = []) {
  const notes = sets
    .map((set) => ({
      setNumber: set.set_number,
      note: String(set.notes || "").trim()
    }))
    .filter((set) => set.note);
  const uniqueNotes = Array.from(new Set(notes.map((set) => set.note)));

  if (uniqueNotes.length <= 1) {
    return uniqueNotes[0] || "";
  }

  return notes
    .map((set) => `${set.setNumber ? `Set ${set.setNumber}: ` : ""}${set.note}`)
    .join("  |  ");
}

function toUtcIsoDateString(date) {
  return [
    date.getUTCFullYear(),
    String(date.getUTCMonth() + 1).padStart(2, "0"),
    String(date.getUTCDate()).padStart(2, "0")
  ].join("-");
}

function normalizeSessionDate(value) {
  const text = String(value || "").trim();

  if (!text) {
    return "";
  }

  let match = text.match(/^(\d{4})-(\d{1,2})-(\d{1,2})$/);

  if (match) {
    const [, year, month, day] = match;
    return `${year}-${month.padStart(2, "0")}-${day.padStart(2, "0")}`;
  }

  match = text.match(/^(\d{1,2})\/(\d{1,2})\/(\d{2,4})$/);

  if (match) {
    let [, month, day, year] = match;
    const resolvedYear = year.length === 2 ? `20${year}` : year;
    return `${resolvedYear}-${month.padStart(2, "0")}-${day.padStart(2, "0")}`;
  }

  match = text.match(/^(\d{1,2})-(\d{1,2})-(\d{2,4})$/);

  if (match) {
    let [, month, day, year] = match;
    const resolvedYear = year.length === 2 ? `20${year}` : year;
    return `${resolvedYear}-${month.padStart(2, "0")}-${day.padStart(2, "0")}`;
  }

  if (/^\d+(\.\d+)?$/.test(text)) {
    const serial = Number(text);

    if (Number.isFinite(serial) && serial >= 20000 && serial <= 80000) {
      const roundedSerial = Math.floor(serial);
      const utcMs = Date.UTC(1899, 11, 30) + roundedSerial * 86400000;
      const date = new Date(utcMs);

      return toUtcIsoDateString(date);
    }

    return "";
  }

  if (!/[a-z]/i.test(text)) {
    return "";
  }

  const parsed = new Date(text);

  if (Number.isNaN(parsed.getTime())) {
    return "";
  }

  return toUtcIsoDateString(parsed);
}

function formatSessionDate(value) {
  const normalized = normalizeSessionDate(value);

  if (!normalized) {
    return "";
  }

  const [year, month, day] = normalized.split("-").map(Number);
  const date = new Date(Date.UTC(year, month - 1, day));

  return date.toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
    year: "numeric",
    timeZone: "UTC"
  });
}

function normalizeSessionCount(value) {
  const number = Number(String(value ?? "").trim());

  return Number.isFinite(number) && number >= 0 ? Math.floor(number) : 0;
}

function trustedSheetUrl(value) {
  const text = String(value || "").trim();

  if (!text) {
    return "";
  }

  try {
    const url = new URL(text);
    const isGoogleSheet = url.hostname === "docs.google.com" && url.pathname.startsWith("/spreadsheets/");

    return isGoogleSheet ? url.toString() : "";
  } catch (error) {
    return "";
  }
}

function sessionDatesFromText(value) {
  return Array.from(new Set(
    String(value || "")
      .split(/\n|;/)
      .map((item) => normalizeSessionDate(item))
      .filter(Boolean)
  ));
}

function sessionDatesFromProgram(program = {}) {
  if (!Array.isArray(program.session_dates)) {
    return [];
  }

  return Array.from(new Set(
    program.session_dates
      .map((item) => normalizeSessionDate(item))
      .filter(Boolean)
  ));
}

function sessionPackageDatesFromText(value) {
  return Array.from(new Set(
    String(value || "")
      .split(/\n|;/)
      .map((item) => normalizeSessionDate(item))
      .filter(Boolean)
  ));
}

function sessionDatesToText(dates) {
  return (Array.isArray(dates) ? dates : [])
    .map((date) => formatSessionDate(date) || String(date || "").trim())
    .filter(Boolean)
    .join("\n");
}

function sessionPackageHistoryFromProgram(program = {}) {
  if (!Array.isArray(program.session_package_history)) {
    return [];
  }

  return program.session_package_history
    .map((item, index) => {
      const source = item && typeof item === "object" ? item : {};
      const used = normalizeSessionCount(source.used);
      const total = normalizeSessionCount(source.total);
      const archivedAt = normalizeSessionDate(source.archived_at || source.archivedAt);
      const recentDates = Array.isArray(source.dates)
        ? Array.from(new Set(source.dates.map((date) => normalizeSessionDate(date)).filter(Boolean)))
        : [];

      return {
        label: String(source.label || `Package ${index + 1}`).trim(),
        used,
        total,
        dates: recentDates,
        archived_at: archivedAt || new Date().toISOString().slice(0, 10)
      };
    })
    .filter((item) => item.used > 0 || item.total > 0 || item.dates.length > 0)
    .slice(0, 20);
}

function sessionPackageHistoryToFormValue(history) {
  return JSON.stringify(sessionPackageHistoryFromProgram({ session_package_history: history }));
}

function sessionPackageHistoryFromForm(form) {
  try {
    return sessionPackageHistoryFromProgram({
      session_package_history: JSON.parse(formValue(form, "session_package_history") || "[]")
    });
  } catch (error) {
    return [];
  }
}

function sessionSummaryFromProgram(program = {}) {
  const used = normalizeSessionCount(program.session_count_used);
  const total = normalizeSessionCount(program.session_count_total);
  const recentDates = sessionDatesFromProgram(program);
  const countDisplay = total > 0 ? `${used}/${total}` : (used > 0 ? String(used) : "--");

  return {
    used,
    total,
    countDisplay,
    recentDates
  };
}

function syncSessionEditor(program = {}) {
  const usedInput = document.getElementById("session-count-used-input");
  const totalInput = document.getElementById("session-count-total-input");
  const datesInput = document.getElementById("session-dates-input");
  const sheetUrlInput = document.getElementById("session-sheet-url-input");

  if (usedInput && document.activeElement !== usedInput) {
    usedInput.value = program.session_count_used || "";
  }

  if (totalInput && document.activeElement !== totalInput) {
    totalInput.value = program.session_count_total || "";
  }

  if (datesInput && document.activeElement !== datesInput) {
    datesInput.value = sessionDatesToText(sessionDatesFromProgram(program));
  }

  if (sheetUrlInput && document.activeElement !== sheetUrlInput) {
    sheetUrlInput.value = trustedSheetUrl(program.sheet_url);
  }
}

function renderSessionManualState(program = {}, options = {}) {
  const isExistingClient = options.isExistingClient !== false;
  const summary = sessionSummaryFromProgram(program);
  const summaryCard = document.getElementById("selected-session-count");
  const summaryValue = document.getElementById("selected-session-count-value");
  const programCount = document.getElementById("program-session-count");
  const panelCount = document.getElementById("session-sheet-count-value");
  const panelStatus = document.getElementById("session-sheet-count-status");
  const panelDatesStatus = document.getElementById("session-sheet-dates-status");
  const panelDateList = document.getElementById("session-sheet-date-list");
  const sheetLinkCard = document.getElementById("session-sheet-link-card");
  const sheetLink = document.getElementById("session-sheet-link-text");
  const historyStatus = document.getElementById("session-package-history-status");
  const historyList = document.getElementById("session-package-history-list");
  const sheetUrl = trustedSheetUrl(program.sheet_url);
  const packageHistory = sessionPackageHistoryFromProgram(program);

  if (summaryCard) {
    summaryCard.hidden = !isExistingClient || summary.countDisplay === "--";
  }

  if (summaryValue) {
    summaryValue.textContent = isExistingClient ? summary.countDisplay : "--";
  }

  if (programCount) {
    programCount.textContent = isExistingClient
      ? (summary.countDisplay === "--" ? "No sessions entered yet." : `${summary.countDisplay} sessions`)
      : "Save the client first, then add sessions.";
  }

  if (panelCount) {
    panelCount.textContent = isExistingClient ? summary.countDisplay : "--";
  }

  if (panelStatus) {
    if (!isExistingClient) {
      panelStatus.textContent = "Save the client first to track sessions.";
    } else if (summary.countDisplay === "--") {
      panelStatus.textContent = "No sessions entered yet.";
    } else if (summary.total > 0) {
      panelStatus.textContent = `${summary.used} used out of ${summary.total} sessions.`;
    } else {
      panelStatus.textContent = `${summary.used} sessions used.`;
    }
  }

  if (panelDatesStatus) {
    panelDatesStatus.textContent = summary.recentDates.length > 0
      ? "Session dates added manually."
      : "Add session dates manually.";
  }

  if (panelDateList) {
    if (summary.recentDates.length > 0) {
      panelDateList.innerHTML = summary.recentDates.map((date) => (
        `<span class="session-date-chip">${escapeHtml(formatSessionDate(date))}</span>`
      )).join("");
    } else {
      panelDateList.innerHTML = `<p class="empty-state">${isExistingClient ? "No session dates yet." : "No client selected."}</p>`;
    }
  }

  if (sheetLinkCard) {
    sheetLinkCard.hidden = !isExistingClient || !sheetUrl;
  }

  if (sheetLink && sheetUrl) {
    sheetLink.href = sheetUrl;
  }

  if (historyStatus) {
    historyStatus.textContent = packageHistory.length > 0
      ? `${packageHistory.length} old package${packageHistory.length === 1 ? "" : "s"} archived.`
      : "Old packages appear after starting a new package.";
  }

  if (historyList) {
    if (packageHistory.length > 0) {
      historyList.innerHTML = packageHistory.map((item, index) => {
        const count = item.total > 0 ? `${item.used}/${item.total}` : `${item.used} used`;
        const dates = item.dates.length > 0
          ? `<div class="session-date-list">${item.dates.map((date) => (
            `<span class="session-date-chip">${escapeHtml(formatSessionDate(date))}</span>`
          )).join("")}</div>`
          : '<p class="empty-state">No dates archived for this package.</p>';

        return `
          <article class="session-package-history-card">
            <header>
              <div>
                <strong>${escapeHtml(item.label || `Package ${index + 1}`)}</strong>
                <small>Archived ${escapeHtml(formatSessionDate(item.archived_at))}</small>
              </div>
              <span>${escapeHtml(count)}</span>
            </header>
            ${dates}
          </article>
        `;
      }).join("");
    } else {
      historyList.innerHTML = `<p class="empty-state">${isExistingClient ? "No archived packages yet." : "No client selected."}</p>`;
    }
  }

  syncSessionEditor(program);
}

function isValidEmail(value) {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(normalizeEmail(value));
}

function readableInviteMessage(message, manualInviteUrl = "") {
  const text = String(message || "").trim();
  const unhelpfulMessages = new Set(["{}", "[]", "null", "undefined", "[object Object]"]);

  if (!text || unhelpfulMessages.has(text)) {
    return manualInviteUrl
      ? "Email did not send automatically. Copy the invite link and send it to the client."
      : "Could not send invite. Check Supabase Auth logs for the exact email error.";
  }

  return text;
}

function readableClientRequestError(error, fallbackMessage) {
  const message = String(error?.message || error || "").trim();
  const lowerMessage = message.toLowerCase();

  if (
    !message ||
    lowerMessage === "load failed" ||
    lowerMessage.includes("failed to fetch") ||
    lowerMessage.includes("networkerror")
  ) {
    return fallbackMessage;
  }

  return message;
}

function invitePhoneNumber(value) {
  const phone = String(value || "").trim();

  if (!/^[+\d\s().-]+$/.test(phone)) {
    return "";
  }

  const normalized = phone.replace(/[\s().-]/g, "");
  return /^\+?\d{7,15}$/.test(normalized) ? normalized : "";
}

function textInviteHref(phone, clientName, inviteUrl) {
  const recipient = invitePhoneNumber(phone);

  if (!recipient || !inviteUrl) {
    return "";
  }

  const greeting = String(clientName || "").trim();
  const body = `${greeting ? `Hi ${greeting}!` : "Hi!"} You're invited to Fitness with Benjamin. Set up your account here: ${inviteUrl}`;
  const appleMessages = /iPad|iPhone|iPod|Macintosh/.test(navigator.userAgent || "");
  return `sms:${recipient}${appleMessages ? "&" : "?"}body=${encodeURIComponent(body)}`;
}

function inviteStatus(message, manualInviteUrl = "", contact = {}) {
  const status = document.getElementById("invite-status");

  if (status) {
    status.textContent = "";

    const messageNode = document.createElement("span");
    messageNode.textContent = readableInviteMessage(message, manualInviteUrl);
    status.append(messageNode);

    if (manualInviteUrl) {
      const link = document.createElement("a");
      const copyButton = document.createElement("button");

      link.href = manualInviteUrl;
      link.target = "_blank";
      link.rel = "noopener";
      link.textContent = "Open invite link";
      copyButton.className = "text-button";
      copyButton.type = "button";
      copyButton.textContent = "Copy invite link";
      copyButton.addEventListener("click", async () => {
        try {
          await navigator.clipboard.writeText(manualInviteUrl);
          messageNode.textContent = "Invite link copied. Paste it into a text or email to send it to the client.";
        } catch {
          messageNode.textContent = "Could not copy automatically. Open the invite link and copy it from the address bar.";
        }
      });

      const actions = document.createElement("span");
      actions.className = "invite-link-actions";
      const smsHref = textInviteHref(contact.phone, contact.clientName, manualInviteUrl);

      if (smsHref) {
        const textLink = document.createElement("a");
        textLink.href = smsHref;
        textLink.textContent = "Open text message";
        actions.append(textLink);
      }

      actions.append(copyButton, link);
      status.append(actions);
    }
  }
}

function progressStatus(message) {
  const status = document.getElementById("progress-status");

  if (status) {
    status.textContent = message;
  }
}

function coachNotesStatus(message) {
  const status = document.getElementById("coach-notes-status");

  if (status) {
    status.textContent = message;
  }
}

function trainingBlockStatus(message) {
  const status = document.getElementById("training-block-status");

  if (status) {
    status.textContent = message;
  }
}

function nutritionStatus(message) {
  const status = document.getElementById("nutrition-save-status");

  if (status) {
    status.textContent = message;
  }
}

function workoutsStatus(message) {
  const status = document.getElementById("workouts-status");

  if (status) {
    status.textContent = message;
  }
}

function trainingLogStatus(message) {
  const history = document.getElementById("training-log-history");

  if (history) {
    history.innerHTML = `<p class="empty-state">${message}</p>`;
  }
}

function workoutAnalysisStatus(message) {
  workoutAnalysisStatusText = message;
  const status = document.getElementById("workout-analysis-status");

  if (status) {
    status.textContent = message;
  }
}

function profileManagementStatus(message) {
  const status = document.getElementById("profile-management-status");

  if (status) {
    status.textContent = message;
  }
}

function programHistoryStatus(message) {
  const status = document.getElementById("program-history-status");

  if (status) {
    status.textContent = message;
  }
}

function selectedProgram() {
  return programs.find((program) => program.id === selectedProgramId);
}

function clientViewUrl(program = selectedProgram()) {
  const email = normalizeEmail(program?.client_email);
  const baseUrl = "client-dashboard.html?v=manual-sessions-1";

  return email ? `${baseUrl}&client=${encodeURIComponent(email)}` : baseUrl;
}

function coachPasswordResetRedirectUrl() {
  return `${window.location.origin}/client-invite.html`;
}

function updateClientViewLink(program = selectedProgram()) {
  const email = normalizeEmail(program?.client_email);
  const messageButton = document.getElementById("selected-client-message-button");
  if (messageButton) messageButton.hidden = !email;
  const passwordResetButton = document.getElementById("selected-client-password-reset-button");
  if (passwordResetButton) {
    passwordResetButton.hidden = !email;
    passwordResetButton.disabled = !email;
    if (email) {
      passwordResetButton.setAttribute("aria-label", `Send a password reset link to ${program.client_name || email}`);
    } else {
      passwordResetButton.removeAttribute("aria-label");
    }
  }
  ["client-view-link", "selected-client-view-link"].forEach((id) => {
    const link = document.getElementById(id);
    if (!link) return;
    if (id === "selected-client-view-link") link.hidden = !email;
    link.setAttribute("aria-disabled", email ? "false" : "true");
    if (email) {
      link.href = clientViewUrl(program);
      link.removeAttribute("tabindex");
      link.setAttribute("aria-label", `View ${program.client_name || email}'s client page${link.target === "_blank" ? " (opens in a new tab)" : ""}`);
    } else {
      link.removeAttribute("href");
      link.removeAttribute("aria-label");
      link.setAttribute("tabindex", "-1");
    }
  });
}

function setAdminTab(tabName, { clientSection = "roster" } = {}) {
  const nextTab = coachAdminTabNames.has(tabName) ? tabName : "home";
  const workspace = document.getElementById("coach-admin-workspace");
  const isClientTool = ["overview", "training", "training-history", "profile", "program", "workouts", "nutrition", "progress", "logs", "notes"].includes(nextTab);
  const visiblePanels = coachClientPanelGroups[nextTab] || [nextTab];
  const menuTab = coachClientMenuAliases[nextTab] || nextTab;

  activeAdminTab = nextTab;
  if (workspace) workspace.dataset.activeTab = nextTab;
  document.querySelectorAll("[data-admin-tab]").forEach((button) => {
    const isActive = button.dataset.adminTab === nextTab ||
      (button.dataset.adminTab === "clients" && isClientTool) ||
      (button.dataset.adminTab === "session-counts" && nextTab === "sessions");

    button.classList.toggle("is-active", isActive);
    if (isActive) {
      button.setAttribute("aria-current", "page");
    } else {
      button.removeAttribute("aria-current");
    }
  });

  document.querySelectorAll("[data-client-mobile-destination]").forEach((button) => {
    const destination = button.dataset.clientMobileDestination;
    const isActive = button.closest(".coach-training-subtabs")
      ? destination === nextTab || (destination === "training" && ["program", "workouts"].includes(nextTab)) ||
        (destination === "training-history" && nextTab === "logs")
      : !button.closest(".coach-client-overview") && destination === menuTab;

    button.classList.toggle("is-active", isActive);
    if (isActive) {
      button.setAttribute("aria-current", "page");
    } else {
      button.removeAttribute("aria-current");
    }
  });

  document.querySelectorAll("[data-admin-panel]").forEach((panel) => {
    panel.hidden = !visiblePanels.includes(panel.dataset.adminPanel);
  });
  if (nextTab === "overview") renderClientOverview();

  document.querySelectorAll("[data-admin-client-context]").forEach((panel) => {
    panel.hidden = ["notifications", "settings", "home", "inbox", "session-counts"].includes(nextTab);
  });
  if (nextTab === "clients") setCoachClientsSection(clientSection);

  coachMessagesController?.setActive(nextTab === "inbox");

  if (nextTab === "home") {
    renderCoachHome();
    void refreshCoachAlexHistory();
    void loadCoachSpotterSummary();
    if (workspace && !workspace.hidden) void loadClientAccessRequests();
  }

  if (["notifications", "settings"].includes(nextTab) && coachNotificationsController) {
    coachNotificationsController.refresh().catch(() => {
      // The controller renders a user-facing retry message.
    });
  }

  if (nextTab === "clients") {
    loadRecentTrainingLogs();
  }
  if (nextTab === "session-counts") {
    renderCoachSessionCounts();
    refreshSelectedCoachSessions();
  }

  if (nextTab === "library") {
    renderExerciseLibrary();
    loadClientCustomExerciseNames(selectedProgram()?.client_email);
    loadAllClientAddedExercises();
  }

  if (nextTab === "progress") {
    const email = normalizeEmail(selectedProgram()?.client_email);

    if (email) {
      loadTrainingLogsForEmail(email);
    } else {
      renderSelectedClientTrainingLogs();
    }
  }

  if (nextTab === "logs") {
    const email = normalizeEmail(selectedProgram()?.client_email);

    if (email) {
      loadTrainingLogsForEmail(email);
    } else {
      trainingLogs = [];
      workoutAnalysis = null;
      workoutAnalysisStatus("Choose a client to analyze workout logs.");
      renderTrainingLogs();
      renderWorkoutAnalysisPanel();
    }
  }

  if (nextTab === "nutrition") {
    const email = normalizeEmail(selectedProgram()?.client_email);

    if (email) {
      loadFoodLogsForEmail(email);
    } else {
      foodLogs = [];
      renderCoachFoodLogs();
    }
  }
}

function isCoachAdminSidebarMobile() {
  return window.matchMedia("(max-width: 900px)").matches;
}

function syncCoachAdminMobileNavigationMount() {
  const workspace = document.getElementById("coach-admin-workspace");
  const sidebar = document.querySelector(".coach-admin-sidebar");
  if (!workspace || !sidebar) return;

  if (!syncCoachAdminMobileNavigationMount.anchor) {
    const anchor = document.createComment("coach-mobile-dock");
    sidebar.before(anchor);
    syncCoachAdminMobileNavigationMount.anchor = anchor;
  }

  const anchor = syncCoachAdminMobileNavigationMount.anchor;
  const useViewportDock = isCoachAdminSidebarMobile() && !workspace.hidden;
  const parent = useViewportDock ? document.body : anchor.parentNode;
  if (sidebar.parentNode === parent) return;

  const focusedControl = document.activeElement;
  const hadFocus = sidebar.contains(focusedControl);
  const navigation = sidebar.querySelector(".admin-tabs");
  const scrollLeft = navigation?.scrollLeft || 0;
  const scrollTop = navigation?.scrollTop || 0;

  // Keep Safari's fixed dock layer outside the page's nested overflow container.
  // Reuse the node so tab listeners and the notification badge stay attached.
  if (useViewportDock) document.body.append(sidebar);
  else anchor.after(sidebar);

  if (navigation) {
    navigation.scrollLeft = scrollLeft;
    navigation.scrollTop = scrollTop;
  }
  if (hadFocus && !workspace.hidden && document.activeElement !== focusedControl) {
    focusedControl.focus({ preventScroll: true });
  }
}

function setCoachAdminSidebarCollapsed(collapsed, options = {}) {
  const workspace = document.getElementById("coach-admin-workspace");
  const sidebar = document.querySelector(".coach-admin-sidebar");
  const toggle = document.querySelector("[data-admin-sidebar-toggle]");
  const toggleIcon = document.querySelector("[data-admin-sidebar-toggle-icon]");
  const backdrop = document.querySelector("[data-admin-sidebar-backdrop]");
  const isCollapsed = Boolean(collapsed);
  const drawerOpen = isCoachAdminSidebarMobile() && !isCollapsed;

  if (!workspace || !toggle) {
    return;
  }

  workspace.classList.toggle("is-sidebar-collapsed", isCollapsed);
  workspace.classList.toggle("is-sidebar-drawer-open", drawerOpen);
  document.body.classList.toggle("is-coach-admin-drawer-open", drawerOpen);
  toggle.setAttribute("aria-expanded", String(!isCollapsed));
  toggle.setAttribute("aria-label", isCollapsed ? "Expand navigation" : "Collapse navigation");

  if (backdrop) {
    backdrop.hidden = !drawerOpen;
  }

  if (sidebar) {
    if (drawerOpen) {
      sidebar.setAttribute("role", "dialog");
      sidebar.setAttribute("aria-modal", "true");
    } else {
      sidebar.removeAttribute("role");
      sidebar.removeAttribute("aria-modal");
    }
  }

  if (toggleIcon) {
    toggleIcon.textContent = isCollapsed ? "›" : "‹";
  }

  if (isCollapsed && options.restoreFocus) {
    window.requestAnimationFrame(() => toggle.focus());
  }
}

function closeCoachAdminSidebarDrawer(options = {}) {
  const workspace = document.getElementById("coach-admin-workspace");

  if (!workspace || !isCoachAdminSidebarMobile() || workspace.classList.contains("is-sidebar-collapsed")) {
    return false;
  }

  setCoachAdminSidebarCollapsed(true, { restoreFocus: options.restoreFocus !== false });
  return true;
}

function handleCoachAdminSidebar() {
  const workspace = document.getElementById("coach-admin-workspace");
  const sidebar = document.querySelector(".coach-admin-sidebar");
  const toggle = document.querySelector("[data-admin-sidebar-toggle]");
  const backdrop = document.querySelector("[data-admin-sidebar-backdrop]");

  if (!workspace || !sidebar || !toggle) {
    return;
  }

  let storedPreference = null;

  try {
    storedPreference = window.localStorage.getItem(coachAdminSidebarStorageKey);
  } catch (_error) {
    storedPreference = null;
  }

  const mobileQuery = window.matchMedia("(max-width: 900px)");
  const collapsed = mobileQuery.matches
    ? true
    : storedPreference === "true";

  setCoachAdminSidebarCollapsed(collapsed);
  syncCoachAdminMobileNavigationMount();

  toggle.addEventListener("click", () => {
    const nextCollapsed = !workspace.classList.contains("is-sidebar-collapsed");

    setCoachAdminSidebarCollapsed(nextCollapsed);

    if (!mobileQuery.matches) {
      try {
        window.localStorage.setItem(coachAdminSidebarStorageKey, String(nextCollapsed));
      } catch (_error) {
        // Sidebar preference persistence is best-effort only.
      }
    }
  });

  backdrop?.addEventListener("click", () => {
    closeCoachAdminSidebarDrawer({ restoreFocus: true });
  });

  document.addEventListener("keydown", (event) => {
    if (!workspace.classList.contains("is-sidebar-drawer-open")) {
      return;
    }

    if (event.key === "Escape") {
      event.preventDefault();
      closeCoachAdminSidebarDrawer({ restoreFocus: true });
      return;
    }

    if (event.key !== "Tab") {
      return;
    }

    const focusable = Array.from(sidebar.querySelectorAll('a[href], button:not([disabled])'))
      .filter((element) => !element.hidden && element.getClientRects().length > 0);

    if (focusable.length === 0) {
      return;
    }

    const first = focusable[0];
    const last = focusable[focusable.length - 1];

    if (event.shiftKey && document.activeElement === first) {
      event.preventDefault();
      last.focus();
    } else if (!event.shiftKey && document.activeElement === last) {
      event.preventDefault();
      first.focus();
    }
  });

  const handleMobileChange = (event) => {
    syncCoachAdminMobileNavigationMount();
    if (event.matches) {
      setCoachAdminSidebarCollapsed(true);
      return;
    }

    let desktopCollapsed = false;

    try {
      desktopCollapsed = window.localStorage.getItem(coachAdminSidebarStorageKey) === "true";
    } catch (_error) {
      desktopCollapsed = false;
    }

    setCoachAdminSidebarCollapsed(desktopCollapsed);
  };

  if (typeof mobileQuery.addEventListener === "function") {
    mobileQuery.addEventListener("change", handleMobileChange);
  } else if (typeof mobileQuery.addListener === "function") {
    mobileQuery.addListener(handleMobileChange);
  }
}

function workoutSummaryFromForm(form, number) {
  const title = formValue(form, `workout_${number}_title`) || `Workout ${number}`;
  const exercises = parseExercises(formValue(form, `workout_${number}_exercises`)).length;
  const included = form.elements[`workout_${number}_include`]?.checked;
  const exerciseLabel = `${exercises} exercise${exercises === 1 ? "" : "s"}`;

  return [
    included ? "Included" : "Off",
    title,
    exerciseLabel
  ].filter(Boolean).join(" · ");
}

function updateWorkoutSummaries() {
  const form = document.getElementById("program-editor");

  if (!form) {
    return;
  }

  workoutSlots.forEach((number) => {
    const summary = document.querySelector(`[data-workout-summary="${number}"]`);

    if (summary) {
      summary.textContent = workoutSummaryFromForm(form, number);
    }
    renderWorkoutExerciseRows(number);
  });
}

function coachExercisesWithProgression(source) {
  const parsed = parseExercises(source?.value || "");
  let metadata = [];
  try { metadata = JSON.parse(source?.dataset.exerciseMetadata || "[]"); } catch (_) { /* Old drafts have six text fields only. */ }
  if (!Array.isArray(metadata)) metadata = [];
  return parsed.map((exercise) => {
    const exact = metadata.find((entry) => entry.code === exercise.code && entry.name === exercise.name);
    const sameCode = metadata.filter((entry) => entry.code === exercise.code);
    const sameName = metadata.filter((entry) => entry.name.trim().toLowerCase() === exercise.name.trim().toLowerCase());
    const original = exact || (sameCode.length === 1 ? sameCode[0] : null) || (sameName.length === 1 ? sameName[0] : null);
    const sameIdentity = original && window.FWB_WORKOUT_PROGRESSION.exerciseKey(original.name) === window.FWB_WORKOUT_PROGRESSION.exerciseKey(exercise.name);
    const preserved = sameIdentity ? { ...original, ...exercise } : exercise;
    if (!original?.progression) return preserved;
    const editedPrescription = original.prescription && original.prescription !== exercise.prescription;
    const derived = editedPrescription ? window.FWB_WORKOUT_PROGRESSION.deriveConfig({ name: exercise.name,
      prescription: exercise.prescription }, Number(WorkoutLayout.prescription(exercise.prescription).sets)) : null;
    const config = { ...original.progression,
      ...(!sameIdentity ? { enabled: false } : {}),
      ...(editedPrescription ? (derived ? { rep_min: derived.rep_min, rep_max: derived.rep_max } : { enabled: false }) : {}),
      exercise_key: window.FWB_WORKOUT_PROGRESSION.exerciseKey(exercise.name),
      planned_sets: Number(WorkoutLayout.prescription(exercise.prescription).sets) || original.progression.planned_sets };
    return { ...preserved, progression: config };
  });
}

function coachProgressionEditor(exercise) {
  const engine = window.FWB_WORKOUT_PROGRESSION;
  if (!engine) return "";
  const config = engine.normalizeConfig(exercise.progression) || engine.deriveConfig(exercise,
    Number(WorkoutLayout.prescription(exercise.prescription).sets)) || {
      enabled: false, rep_min: 8, rep_max: 12, target_rir: 2, increment: 2.5
    };
  return `<div class="builder-progression">
    <label><input type="checkbox" data-builder-progression="enabled" ${config.enabled ? "checked" : ""}>Enable suggested targets</label>
    <div class="builder-progression-grid">
      <label>Minimum reps<input type="number" min="1" max="50" data-builder-progression="rep_min" value="${escapeHtml(config.rep_min)}"></label>
      <label>Maximum reps<input type="number" min="1" max="50" data-builder-progression="rep_max" value="${escapeHtml(config.rep_max)}"></label>
      <label>Target RIR<input type="number" min="0" max="5" step="0.5" data-builder-progression="target_rir" value="${escapeHtml(config.target_rir)}"></label>
      <label>Weight increment (${escapeHtml(config.unit || "lb")})<input type="number" min="0.25" max="100" step="0.25" data-builder-progression="increment" value="${escapeHtml(config.increment)}"></label>
    </div>
    <small>Build reps first. Increase weight after ${config.required_sessions || 2} complete sessions reach the upper target at the planned effort. Set the increment to match available equipment.</small>
    <small data-builder-progression-status role="status"></small>
  </div>`;
}

function coachProgressionFromRow(row, exercise) {
  const field = (name) => row.querySelector(`[data-builder-progression="${name}"]`);
  return window.FWB_WORKOUT_PROGRESSION.normalizeConfig({
    enabled: field("enabled").checked,
    exercise_key: window.FWB_WORKOUT_PROGRESSION.exerciseKey(exercise.name),
    rep_min: Number(field("rep_min").value), rep_max: Number(field("rep_max").value),
    target_rir: Number(field("target_rir").value), increment: Number(field("increment").value),
    planned_sets: Number(WorkoutLayout.prescription(exercise.prescription).sets) || 3,
    unit: exercise.progression?.unit || "lb", required_sessions: exercise.progression?.required_sessions || 2
  });
}

function renderWorkoutExerciseRows(number) {
  const card = document.querySelector(`[data-workout-card="${number}"]`);
  const list = card?.querySelector("[data-builder-rows]");
  const source = card?.querySelector("textarea");
  if (!list || !source || list.contains(document.activeElement)) return;
  list.innerHTML = coachExercisesWithProgression(source).map((exercise, index) => {
    const target = WorkoutLayout.prescription(exercise.prescription);
    return `<div class="builder-exercise-row" data-builder-row="${index}">
      <div class="builder-exercise-line">
        <button type="button" class="workout-drag" data-builder-drag aria-label="Reorder ${escapeHtml(exercise.name)}. Use up and down arrow keys.">⠿</button>
        <input data-builder-field="name" aria-label="Exercise ${index + 1} name" value="${escapeHtml(exercise.name)}" placeholder="Exercise name" />
        <input data-builder-field="sets" aria-label="Exercise ${index + 1} sets" type="number" min="1" max="20" value="${escapeHtml(target.sets)}" placeholder="—" />
        <span aria-hidden="true">×</span>
        <input data-builder-field="reps" aria-label="Exercise ${index + 1} reps or duration" value="${escapeHtml(target.reps)}" placeholder="Reps" />
      </div>
      <details class="builder-exercise-details"><summary>Details</summary>
        ${["code", "prescription", "rest", "muscles", "video"].map(field => `<label>${field === "video" ? "Demo URL" : field}<input data-builder-field="${field}" value="${escapeHtml(exercise[field] || "")}" /></label>`).join("")}
        ${coachProgressionEditor(exercise)}
        <button type="button" data-builder-delete="${index}">Delete exercise</button>
      </details>
    </div>`;
  }).join("");
}

function handleWorkoutExerciseRows() {
  const container = document.getElementById("workout-fields");
  if (!container) return;
  const save = (card, exercises) => {
    const source = card.querySelector("textarea");
    source.dataset.exerciseMetadata = JSON.stringify(exercises);
    source.value = exercisesToText(exercises);
    source.dispatchEvent(new Event("input", { bubbles: true }));
  };
  container.addEventListener("input", event => {
    const input = event.target.closest("[data-builder-field], [data-builder-progression]");
    if (!input) return;
    const card = input.closest("[data-workout-card]");
    const row = input.closest("[data-builder-row]");
    const exercises = coachExercisesWithProgression(card.querySelector("textarea"));
    const exercise = exercises[Number(row.dataset.builderRow)];
    const field = input.dataset.builderField;
    if (input.dataset.builderProgression) {
      const config = coachProgressionFromRow(row, exercise);
      const status = row.querySelector("[data-builder-progression-status]");
      if (!config) {
        if (status) status.textContent = "Enter minimum and maximum reps (1–50), RIR (0–5), and a positive weight increment.";
        input.setCustomValidity("Check the progression targets.");
        return;
      }
      row.querySelectorAll("[data-builder-progression]").forEach((field) => field.setCustomValidity(""));
      if (status) status.textContent = "";
      exercise.progression = config;
    } else if (["sets", "reps"].includes(field)) {
      exercise.prescription = WorkoutLayout.compose(row.querySelector('[data-builder-field="sets"]').value, row.querySelector('[data-builder-field="reps"]').value);
      row.querySelector('[data-builder-field="prescription"]').value = exercise.prescription;
    } else {
      exercise[field] = input.value.replace(/[|\n]/g, " ");
      if (field === "prescription") {
        const parsed = WorkoutLayout.prescription(input.value);
        row.querySelector('[data-builder-field="sets"]').value = parsed.sets;
        row.querySelector('[data-builder-field="reps"]').value = parsed.reps;
      }
    }
    if (exercise.progression) {
      const engine = window.FWB_WORKOUT_PROGRESSION;
      const derived = ["sets", "reps", "prescription"].includes(field) ? engine.deriveConfig({ name: exercise.name,
        prescription: exercise.prescription }, Number(WorkoutLayout.prescription(exercise.prescription).sets)) : null;
      exercise.progression = { ...exercise.progression,
        ...(field === "name" ? { enabled: false } : {}),
        ...(["sets", "reps", "prescription"].includes(field) ? (derived ? { rep_min: derived.rep_min, rep_max: derived.rep_max } : { enabled: false }) : {}),
        exercise_key: engine.exerciseKey(exercise.name),
        planned_sets: Number(WorkoutLayout.prescription(exercise.prescription).sets) || exercise.progression.planned_sets };
    }
    save(card, exercises);
  });
  container.addEventListener("click", event => {
    const button = event.target.closest("[data-builder-add], [data-builder-delete]");
    if (!button) return;
    const card = button.closest("[data-workout-card]");
    const exercises = coachExercisesWithProgression(card.querySelector("textarea"));
    if (button.hasAttribute("data-builder-add")) {
      let code = 1;
      while (exercises.some(exercise => exercise.code === `A${code}`)) code++;
      exercises.push({ code: `A${code}`, name: "New exercise", prescription: "10 reps x 3 sets" });
    } else exercises.splice(Number(button.dataset.builderDelete), 1);
    button.blur();
    save(card, exercises);
  });
  WorkoutLayout.bindReorder(container, ".builder-exercise-row", "[data-builder-drag]", (from, to, row) => {
    const card = row.closest("[data-workout-card]");
    const exercises = coachExercisesWithProgression(card.querySelector("textarea"));
    exercises.splice(to, 0, exercises.splice(from, 1)[0]);
    document.activeElement?.blur();
    save(card, exercises);
    card.querySelectorAll("[data-builder-drag]")[to]?.focus();
  });
}

function updateSelectedClientSummary(program = selectedProgram()) {
  coachAppleHealthController?.destroy();
  coachAppleHealthController = window.FWB_APPLE_HEALTH?.createController({
    supabaseClient: coachSupabase, clientEmail: normalizeEmail(program?.client_email), isCoach: true
  }) || null;
  void coachAppleHealthController?.initialize();

  const form = document.getElementById("program-editor");
  const name = document.getElementById("selected-client-name");
  const clientStatus = document.getElementById("selected-client-status");
  const email = document.getElementById("selected-client-email");
  const meta = document.getElementById("selected-client-meta");
  const profileArchiveButton = document.getElementById("profile-archive-client-button");
  const profileDeleteButton = document.getElementById("profile-delete-client-button");
  const clientName = formValue(form, "client_name") || program?.client_name || "Choose a client";
  const clientEmail = formValue(form, "client_email") || program?.client_email || "Search or create a client to start editing.";
  const sessionProgram = {
    ...program,
    session_count_used: form?.elements.session_count_used?.value ?? program?.session_count_used,
    session_count_total: form?.elements.session_count_total?.value ?? program?.session_count_total,
    session_dates: form?.elements.session_dates
      ? sessionDatesFromText(formValue(form, "session_dates"))
      : sessionDatesFromProgram(program),
    sheet_url: form?.elements.sheet_url?.value ?? program?.sheet_url,
    session_package_history: form?.elements.session_package_history?.value
      ? sessionPackageHistoryFromForm(form)
      : sessionPackageHistoryFromProgram(program)
  };
  const isExistingClient = Boolean(form?.elements.id?.value || program?.id);
  const isActive = form?.elements.active ? form.elements.active.checked : program?.active !== false;
  const status = program?.client_archived
    ? "Archived"
    : !isActive
      ? "Inactive"
      : isExistingClient
        ? "Active"
        : "Draft";
  const programTitle = formValue(form, "program_title") || program?.program_title || "No program title";

  updateClientViewLink(program);

  if (name) {
    name.textContent = clientName;
  }
  if (clientStatus) clientStatus.textContent = isExistingClient ? status : "";

  if (email) {
    email.textContent = clientEmail;
  }

  if (meta) {
    meta.textContent = isExistingClient ? programTitle : "";
  }
  const clientPanel = document.querySelector("[data-admin-client-context]");
  if (clientPanel) clientPanel.dataset.clientInView = String(isExistingClient);

  document.querySelectorAll("[data-client-mobile-destination]").forEach((button) => {
    button.disabled = !isExistingClient;
  });

  if (profileArchiveButton) {
    profileArchiveButton.disabled = !isExistingClient;
    profileArchiveButton.textContent = program?.client_archived ? "Restore client" : "Archive client";
  }

  if (profileDeleteButton) {
    profileDeleteButton.disabled = !isExistingClient;
  }

  renderSessionManualState(sessionProgram, { isExistingClient });

  if (!isExistingClient) {
    profileManagementStatus("Save this client first, then archive or delete them.");
  } else if (program?.client_archived) {
    profileManagementStatus("This client is archived. Restore or delete them from this profile.");
  } else {
    profileManagementStatus("This client is active. Archive or delete them from this profile.");
  }
}

function programsForCurrentClientView() {
  return showingArchivedClients ? archivedClientPrograms() : activeClientPrograms();
}

function coachClientMembership(program) {
  return program.account_type === "beta_tester" ? "app_access_only" : program.membership_type || "app_access_only";
}

function coachClientRosterPrograms(view, candidates, archived = false) {
  return candidates.filter((program) =>
    (archived || program.active !== false) &&
    (view === "all" || coachClientMembership(program) === view)
  );
}

function coachClientPhoneSelection(filter, phone) {
  const device = ["iphone", "android", "both", "unknown"].includes(phone) ? phone : "unknown";
  return filter === "all" || device === filter ||
    (device === "both" && (filter === "iphone" || filter === "android"));
}

function coachClientPhoneRecord(program) {
  return coachClientDeviceRows.get(normalizeEmail(program?.client_email));
}

function coachVisibleRoster() {
  return coachClientRosterPrograms(coachClientsView, programsForCurrentClientView(), showingArchivedClients)
    .filter((program) => coachClientPhoneSelection(coachClientDeviceFilter, coachClientPhoneRecord(program)?.device));
}

function syncCoachClientDeviceEditor(program = selectedProgram()) {
  const editor = document.getElementById("coach-client-device-editor");
  if (!editor) return;
  editor.hidden = coachClientDeviceState !== "ready" || !program?.id ||
    program.active === false || program.client_archived === true;
  if (editor.hidden) return;
  const record = coachClientPhoneRecord(program);
  const field = document.getElementById("coach-client-device-value");
  const save = document.getElementById("coach-client-device-save");
  field.value = record?.device_override ?? "";
  field.disabled = coachClientDeviceSaving;
  save.disabled = coachClientDeviceSaving;
  document.getElementById("coach-client-device-status").textContent =
    `Current: ${coachClientDeviceLabels[record?.device] ?? coachClientDeviceLabels.unknown}.`;
}

async function loadCoachClientDevices() {
  if (!coachSupabase || !document.getElementById("coach-client-device-filter")) return;
  const request = ++coachClientDeviceLoad;
  let result;
  try {
    result = await coachSupabase.rpc("coach_client_devices");
  } catch {
    result = { error: true };
  }
  if (request !== coachClientDeviceLoad) return;
  coachClientDeviceState = result.error ? "unavailable" : "ready";
  coachClientDeviceRows = new Map((result.error ? [] : result.data ?? [])
    .map((item) => [normalizeEmail(item.client_email), item]));
  if (result.error) coachClientDeviceFilter = "all";
  syncCoachClientDeviceEditor();
  renderCoachClientWorkspace();
  renderClientSuggestions();
}

async function saveCoachClientDevice() {
  const program = selectedProgram();
  if (!program?.id || program.client_archived || program.active === false ||
      coachClientDeviceSaving || coachClientDeviceState !== "ready") return;
  const field = document.getElementById("coach-client-device-value");
  const save = document.getElementById("coach-client-device-save");
  const status = document.getElementById("coach-client-device-status");
  const value = field.value || null;
  if (value && !Object.hasOwn(coachClientDeviceLabels, value)) return;
  coachClientDeviceSaving = true;
  field.disabled = save.disabled = true;
  status.textContent = "Saving phone…";
  let failed;
  try {
    const result = await coachSupabase.rpc("coach_set_client_device", {
      p_program_id: program.id, p_device: value
    });
    failed = !!result.error;
    if (!failed) await loadCoachClientDevices();
  } catch {
    failed = true;
  } finally {
    coachClientDeviceSaving = false;
    syncCoachClientDeviceEditor();
    if (selectedProgram()?.id === program.id && (failed || coachClientDeviceState !== "ready")) {
      status.textContent = failed ? "Could not save phone. Please try again." :
        "Phone saved, but the roster could not reload.";
    }
  }
}

function coachClientSessionValues(usedCount, totalCount) {
  const used = normalizeSessionCount(usedCount);
  const total = normalizeSessionCount(totalCount);
  return {
    used: total > 0 || used > 0 ? used : null,
    total: total > 0 ? total : null,
    remaining: total > 0 ? Math.max(0, total - used) : null
  };
}

function coachSessionToday(now = new Date()) {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: "America/Los_Angeles", year: "numeric", month: "2-digit", day: "2-digit"
  }).formatToParts(now);
  const part = (type) => parts.find((item) => item.type === type).value;
  return `${part("year")}-${part("month")}-${part("day")}`;
}

function moveCoachSessionMonth(month, offset) {
  const date = new Date(`${month}-01T00:00:00Z`);
  date.setUTCMonth(date.getUTCMonth() + offset);
  return date.toISOString().slice(0, 7);
}

function matchingClientSuggestions() {
  if (!clientSearchTerm) return [];
  return coachVisibleRoster().filter((program) =>
    [program.client_name, program.client_email].join(" ").toLowerCase().includes(clientSearchTerm)
  );
}

function archivedClientPrograms() {
  const archivedByEmail = new Map();

  programs
    .filter((program) => program.client_archived === true)
    .forEach((program) => {
      const email = normalizeEmail(program.client_email);
      const existing = archivedByEmail.get(email);

      if (!existing) {
        archivedByEmail.set(email, program);
        return;
      }

      if (program.active && !existing.active) {
        archivedByEmail.set(email, program);
        return;
      }

      const programDate = String(program.updated_at || program.created_at || "");
      const existingDate = String(existing.updated_at || existing.created_at || "");

      if (programDate > existingDate) {
        archivedByEmail.set(email, program);
      }
    });

  return Array.from(archivedByEmail.values())
    .sort((a, b) => String(a.client_name).localeCompare(String(b.client_name)));
}

function activeClientPrograms() {
  const clientsByEmail = new Map();

  programs
    .filter((program) => program.client_archived !== true)
    .forEach((program) => {
      const email = normalizeEmail(program.client_email);

      if (!email) {
        return;
      }

      const existing = clientsByEmail.get(email);

      if (!existing) {
        clientsByEmail.set(email, program);
        return;
      }

      if (program.active !== false && existing.active === false) {
        clientsByEmail.set(email, program);
        return;
      }

      if (existing.active !== false && program.active === false) {
        return;
      }

      const programDate = String(program.updated_at || program.created_at || "");
      const existingDate = String(existing.updated_at || existing.created_at || "");

      if (programDate > existingDate) {
        clientsByEmail.set(email, program);
      }
    });

  return Array.from(clientsByEmail.values())
    .sort((a, b) => String(a.client_name || a.client_email).localeCompare(String(b.client_name || b.client_email)));
}

function activeClientOptionsForCopy(sourceEmail = "") {
  const source = normalizeEmail(sourceEmail);
  const clientsByEmail = new Map();

  activeClientPrograms()
    .forEach((program) => {
      const email = normalizeEmail(program.client_email);

      if (!email || email === source || clientsByEmail.has(email)) {
        return;
      }

      clientsByEmail.set(email, program);
    });

  return Array.from(clientsByEmail.values())
    .sort((a, b) => String(a.client_name || a.client_email).localeCompare(String(b.client_name || b.client_email)));
}

function isCoachEmail(email) {
  return coachEmails.includes(String(email || "").toLowerCase());
}

function initialsFromName(name) {
  return String(name || "")
    .split(" ")
    .filter(Boolean)
    .slice(0, 2)
    .map((part) => part.charAt(0))
    .join("")
    .toUpperCase();
}

function parseExercises(value) {
  return String(value || "")
    .split("\n")
    .map((line) => line.trim())
    .filter(Boolean)
    .map((line) => {
      const [code = "", name = "", prescription = "", rest = "", musclesOrVideo = "", videoUrl = ""] = line.split("|").map((part) => part.trim());
      const fifthFieldIsVideo = /^https?:\/\//i.test(musclesOrVideo) ||
        /^(www\.|m\.)?(youtube\.com|youtube-nocookie\.com|youtu\.be)\//i.test(musclesOrVideo);
      const muscles = fifthFieldIsVideo ? "" : musclesOrVideo;
      const video = youtubeExerciseDemoUrl(fifthFieldIsVideo ? musclesOrVideo : videoUrl, name);

      return { code, name, prescription, rest, muscles, video };
    });
}

function youtubeExerciseSearchUrl(exerciseName) {
  const name = String(exerciseName || "").trim();

  if (!name) {
    return "";
  }

  return `https://www.youtube.com/results?search_query=${encodeURIComponent(`${name} exercise demo`)}`;
}

function youtubeExerciseDemoUrl(value, exerciseName) {
  let rawUrl = String(value || "").trim();
  const uploadedUrl = uploadedExerciseDemoUrl(rawUrl);
  if (uploadedUrl) return uploadedUrl;

  if (/^(www\.|m\.)?(youtube\.com|youtube-nocookie\.com|youtu\.be)\//i.test(rawUrl)) {
    rawUrl = `https://${rawUrl}`;
  }

  try {
    const url = new URL(rawUrl);
    const host = url.hostname.replace(/^www\./i, "").toLowerCase();
    const allowedHosts = new Set(["youtube.com", "youtube-nocookie.com", "m.youtube.com", "youtu.be"]);

    if (["http:", "https:"].includes(url.protocol) && allowedHosts.has(host)) {
      return url.href;
    }
  } catch (_error) {
    // A missing or invalid link receives a dependable YouTube search below.
  }

  return youtubeExerciseSearchUrl(exerciseName || "workout");
}

function exercisesToText(exercises) {
  if (!Array.isArray(exercises)) {
    return "";
  }

  return exercises
    .map((exercise) => {
      const fields = [
        exercise.code || "",
        exercise.name || "",
        exercise.prescription || "",
        exercise.rest || ""
      ];
      const video = youtubeExerciseDemoUrl(
        exercise.video || exercise.videoUrl || exercise.video_url || exercise.youtube_url,
        exercise.name
      );

      fields.push(exercise.muscles || "");
      fields.push(video);

      return fields.join(" | ");
    })
    .join("\n");
}

function normalizeWorkoutFormat(value) {
  const format = String(value || "").toLowerCase();

  if (format.includes("super")) {
    return "superset";
  }

  if (format.includes("circuit")) {
    return "circuit";
  }

  return "single";
}

function formValue(form, name) {
  return form.elements[name]?.value?.trim() || "";
}

function todayDate() {
  return new Date().toISOString().slice(0, 10);
}

function coachWorkoutStatus(message, isError = false) {
  const status = document.getElementById("coach-workout-status");

  if (!status) {
    return;
  }

  status.textContent = message;
  status.classList.toggle("is-error", isError);
}

function coachWorkoutFormatValue() {
  return document.querySelector('input[name="coach_workout_format"]:checked')?.value || "single";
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

function coachWorkoutExerciseMarkup(values = {}) {
  return `
    <article class="coach-workout-exercise" data-coach-workout-exercise>
      <div class="coach-workout-exercise-heading">
        <span class="status-pill" data-coach-workout-marker>Exercise</span>
        <button class="coach-workout-remove-exercise" type="button" data-coach-workout-remove aria-label="Remove exercise">Remove</button>
      </div>
      <div class="coach-workout-exercise-grid">
        <label class="coach-workout-exercise-name">
          Exercise
          <input type="text" value="${escapeHtml(values.name || "")}" list="coach-workout-exercise-suggestions" placeholder="Exercise name" autocomplete="off" data-coach-workout-name required />
        </label>
        <label>
          Sets
          <input type="number" value="${escapeHtml(values.sets || 3)}" min="1" max="10" step="1" inputmode="numeric" data-coach-workout-sets required />
        </label>
        <label>
          Reps / range
          <input type="text" value="${escapeHtml(values.reps || "")}" placeholder="15 or 10–12" inputmode="numeric" data-coach-workout-reps required />
        </label>
        <label>
          Weight (lb)
          <input type="text" value="${escapeHtml(values.weight || "")}" placeholder="40 or 45, 75, 75" inputmode="decimal" data-coach-workout-weight required />
        </label>
        <label class="coach-workout-exercise-notes">
          Notes <span>optional</span>
          <textarea rows="2" placeholder="Tempo, setup, or coaching note" data-coach-workout-notes>${escapeHtml(values.notes || "")}</textarea>
        </label>
      </div>
    </article>
  `;
}

function renumberCoachWorkoutExercises() {
  const rows = Array.from(document.querySelectorAll("[data-coach-workout-exercise]"));
  const format = coachWorkoutFormatValue();

  rows.forEach((row, index) => {
    const marker = row.querySelector("[data-coach-workout-marker]");
    const removeButton = row.querySelector("[data-coach-workout-remove]");

    if (marker) {
      marker.textContent = coachWorkoutFormatMarker(format, index);
    }

    if (removeButton) {
      removeButton.disabled = rows.length === 1;
      removeButton.setAttribute("aria-label", `Remove exercise ${index + 1}`);
    }
  });
}

function addCoachWorkoutExercise(values = {}) {
  const list = document.getElementById("coach-workout-exercises");

  if (!list) {
    return;
  }

  list.insertAdjacentHTML("beforeend", coachWorkoutExerciseMarkup(values));
  renumberCoachWorkoutExercises();
}

function renderCoachWorkoutClientOptions() {
  const select = document.getElementById("coach-workout-client");

  if (!select) {
    return;
  }

  const currentValue = normalizeEmail(select.value);
  const selectedEmail = normalizeEmail(selectedProgram()?.client_email);
  const clients = activeClientPrograms();
  const options = clients.map((program) => new Option(
    `${program.client_name || "Client"} — ${program.client_email}`,
    normalizeEmail(program.client_email)
  ));

  select.replaceChildren(new Option("Choose a client", ""), ...options);
  const preferredValue = [currentValue, selectedEmail]
    .find((email) => clients.some((program) => normalizeEmail(program.client_email) === email));

  select.value = preferredValue || "";
}

function syncCoachWorkoutClient(program = selectedProgram()) {
  const select = document.getElementById("coach-workout-client");
  const email = normalizeEmail(program?.client_email);

  if (select && email && Array.from(select.options).some((option) => option.value === email)) {
    select.value = email;
  }
}

function renderCoachWorkoutExerciseSuggestions() {
  const datalist = document.getElementById("coach-workout-exercise-suggestions");

  if (!datalist) {
    return;
  }

  datalist.replaceChildren(...exerciseLibraryRecords
    .filter((exercise) => exercise.is_active !== false)
    .map((exercise) => new Option(exercise.name, exercise.name)));
}

function coachWorkoutNumericValues(rawValue, setCount, label, options = {}) {
  const text = String(rawValue || "").trim().replace(/[–—]/g, "-");
  const minimum = options.minimum ?? 0;

  if (!text) {
    throw new Error(`${label} is required.`);
  }

  if (options.allowRange) {
    const range = text.match(/^(\d+(?:\.\d+)?)\s*-\s*(\d+(?:\.\d+)?)$/);

    if (range) {
      const low = Number(range[1]);
      const high = Number(range[2]);

      if (low < minimum || high < low) {
        throw new Error(`${label} range must run from a smaller positive number to a larger one.`);
      }

      return {
        values: Array(setCount).fill(high),
        range: `${range[1]}-${range[2]}`
      };
    }
  }

  const parts = text.split(",").map((part) => part.trim()).filter(Boolean);

  if (parts.length !== 1 && parts.length !== setCount) {
    throw new Error(`${label} needs one value or exactly ${setCount} comma-separated values.`);
  }

  const values = parts.map(Number);

  if (values.some((value) => !Number.isFinite(value) || value < minimum)) {
    throw new Error(`${label} must contain valid ${minimum > 0 ? "positive " : "non-negative "}numbers.`);
  }

  return {
    values: parts.length === 1 ? Array(setCount).fill(values[0]) : values,
    range: ""
  };
}

function coachWorkoutExerciseValues() {
  const rows = Array.from(document.querySelectorAll("[data-coach-workout-exercise]"));

  if (rows.length === 0) {
    throw new Error("Add at least one exercise.");
  }

  const exercises = rows.map((row, index) => {
    const nameInput = row.querySelector("[data-coach-workout-name]");
    const setsInput = row.querySelector("[data-coach-workout-sets]");
    const name = nameInput?.value.trim() || "";
    const sets = Number(setsInput?.value || 0);

    if (!name) {
      nameInput?.focus();
      throw new Error(`Exercise ${index + 1} needs a name.`);
    }

    if (!Number.isInteger(sets) || sets < 1 || sets > 10) {
      setsInput?.focus();
      throw new Error(`${name} needs between 1 and 10 sets.`);
    }

    const reps = coachWorkoutNumericValues(
      row.querySelector("[data-coach-workout-reps]")?.value,
      sets,
      `${name} reps`,
      { minimum: 1, allowRange: true }
    );
    const weights = coachWorkoutNumericValues(
      row.querySelector("[data-coach-workout-weight]")?.value,
      sets,
      `${name} weight`,
      { minimum: 0 }
    );

    return {
      name,
      sets,
      reps: reps.values,
      repsRange: reps.range,
      weights: weights.values,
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
  const formatNote = format === "superset"
    ? coachWorkoutFormatMarker(format, index)
    : format === "circuit"
      ? `Circuit training · ${coachWorkoutFormatMarker(format, index)}`
      : "Straight sets";
  const notes = [formatNote];

  if (exercise.repsRange) {
    notes.push(`Target reps: ${exercise.repsRange}`);
  }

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

async function saveCoachWorkoutLog(event) {
  event.preventDefault();

  const form = document.getElementById("coach-workout-log-form");
  const saveButton = document.getElementById("coach-workout-save");
  const clientEmail = normalizeEmail(document.getElementById("coach-workout-client")?.value);
  const entryDate = document.getElementById("coach-workout-date")?.value || "";

  if (!form?.reportValidity()) {
    coachWorkoutStatus("Complete every required field before saving.", true);
    return;
  }

  if (!clientEmail || !entryDate) {
    coachWorkoutStatus("Choose a client and workout date first.", true);
    return;
  }

  let exercises;

  try {
    exercises = coachWorkoutExerciseValues();
  } catch (error) {
    coachWorkoutStatus(error.message || "Check the exercise fields and try again.", true);
    return;
  }

  if (!coachSupabase) {
    coachWorkoutStatus("The coach portal is not connected right now.", true);
    return;
  }

  saveButton.disabled = true;
  coachWorkoutStatus("Saving the workout…");

  try {
    const { data: existingRows, error: existingError } = await coachSupabase
      .from("client_workout_logs")
      .select("exercise_code,exercise_name,set_number,set_type")
      .ilike("client_email", clientEmail)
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

    const planned = exercises.map((exercise) => {
      const normalizedName = exercise.name.toLowerCase();
      const existingCode = existingCodeByName.get(normalizedName);
      const code = existingCode || coachWorkoutCode(nextCodeNumber++);

      return { ...exercise, code };
    });

    for (const exercise of planned) {
      const staleSets = existing.filter((row) => (
        row.exercise_code === exercise.code &&
        row.set_type !== "warm_up" &&
        Number(row.set_number) > exercise.sets
      ));

      if (staleSets.length > 0) {
        const { error: deleteError } = await coachSupabase
          .from("client_workout_logs")
          .delete()
          .ilike("client_email", clientEmail)
          .eq("entry_date", entryDate)
          .eq("workout_title", "Custom workout")
          .eq("exercise_code", exercise.code)
          .neq("set_type", "warm_up")
          .gt("set_number", exercise.sets);

        if (deleteError) {
          throw deleteError;
        }
      }
    }

    const format = coachWorkoutFormatValue();
    const rows = planned.flatMap((exercise, exerciseIndex) => (
      Array.from({ length: exercise.sets }, (_, setIndex) => ({
        client_email: clientEmail,
        entry_date: entryDate,
        workout_title: "Custom workout",
        exercise_code: exercise.code,
        exercise_name: exercise.name,
        set_number: setIndex + 1,
        weight_used: exercise.weights[setIndex],
        reps: exercise.reps[setIndex],
        notes: coachWorkoutExerciseNote(format, exerciseIndex, exercise),
        source: "website",
        set_type: "working",
        exercise_order: exerciseIndex
      }))
    ));
    const { error: saveError } = await coachSupabase
      .from("client_workout_logs")
      .upsert(rows, { onConflict: "client_email,entry_date,workout_title,exercise_code,set_number" });

    if (saveError) {
      throw saveError;
    }

    await Promise.all([loadTrainingLogsForEmail(clientEmail), loadRecentTrainingLogs()]);
    coachWorkoutStatus(`${rows.length} set${rows.length === 1 ? "" : "s"} saved to ${planned.length} exercise${planned.length === 1 ? "" : "s"} in Custom workout.`);
  } catch (error) {
    coachWorkoutStatus(error.message || "The workout could not be saved. Try again.", true);
  } finally {
    saveButton.disabled = false;
  }
}

function resetCoachWorkoutLogger() {
  const form = document.getElementById("coach-workout-log-form");
  const list = document.getElementById("coach-workout-exercises");
  const clientEmail = document.getElementById("coach-workout-client")?.value || "";

  form?.reset();

  if (list) {
    list.innerHTML = "";
  }

  renderCoachWorkoutClientOptions();
  const clientSelect = document.getElementById("coach-workout-client");

  if (clientSelect && Array.from(clientSelect.options).some((option) => option.value === clientEmail)) {
    clientSelect.value = clientEmail;
  }

  const dateInput = document.getElementById("coach-workout-date");

  if (dateInput) {
    dateInput.value = todayDate();
  }

  addCoachWorkoutExercise();
  coachWorkoutStatus("Choose a client and add the exercises completed today.");
}

function handleCoachWorkoutLogger() {
  const form = document.getElementById("coach-workout-log-form");
  const list = document.getElementById("coach-workout-exercises");

  if (!form || !list) {
    return;
  }

  document.getElementById("coach-workout-add-exercise")?.addEventListener("click", () => {
    addCoachWorkoutExercise();
    list.querySelector("[data-coach-workout-exercise]:last-child [data-coach-workout-name]")?.focus();
  });
  document.getElementById("coach-workout-reset")?.addEventListener("click", resetCoachWorkoutLogger);
  form.addEventListener("submit", saveCoachWorkoutLog);
  form.addEventListener("change", (event) => {
    if (event.target.matches('input[name="coach_workout_format"]')) {
      renumberCoachWorkoutExercises();
    }
  });
  list.addEventListener("click", (event) => {
    const removeButton = event.target.closest("[data-coach-workout-remove]");

    if (!removeButton || list.querySelectorAll("[data-coach-workout-exercise]").length <= 1) {
      return;
    }

    removeButton.closest("[data-coach-workout-exercise]")?.remove();
    renumberCoachWorkoutExercises();
  });

  resetCoachWorkoutLogger();
}

function numberOrNull(value) {
  const number = Number(value);

  return Number.isFinite(number) ? number : null;
}

function progressMeasurements(entry = {}) {
  const measurements = entry && typeof entry.measurements === "object" && !Array.isArray(entry.measurements)
    ? entry.measurements
    : {};

  return {
    ...measurements,
    arm: measurements.arm ?? measurements.arms ?? null,
    thigh: measurements.thigh ?? measurements.thighs ?? null
  };
}

function progressMeasurementPayload(form) {
  return {
    chest: numberOrNull(formValue(form, "progress_chest")),
    waist: numberOrNull(formValue(form, "progress_waist")),
    hips: numberOrNull(formValue(form, "progress_hips")),
    arm: numberOrNull(formValue(form, "progress_arm")),
    thigh: numberOrNull(formValue(form, "progress_thigh"))
  };
}

function progressMeasurementSummary(entry = {}) {
  const measurements = progressMeasurements(entry);
  const rows = [
    ["Chest", measurements.chest],
    ["Waist", measurements.waist],
    ["Hips / glutes", measurements.hips],
    ["Arm", measurements.arm],
    ["Thigh", measurements.thigh]
  ].filter(([, value]) => value !== null && value !== undefined && value !== "");

  if (rows.length === 0) {
    return "No measurements";
  }

  return rows.map(([label, value]) => `${label}: ${value} in`).join(" · ");
}

function buildWorkoutFromForm(form, number) {
  return {
    title: formValue(form, `workout_${number}_title`) || `Workout ${number}`,
    focus: formValue(form, `workout_${number}_focus`),
    format: formValue(form, `workout_${number}_format`) || "single",
    exercises: coachExercisesWithProgression(form.elements[`workout_${number}_exercises`])
  };
}

function workoutIsIncluded(form, number) {
  return Boolean(form.elements[`workout_${number}_include`]?.checked);
}

function programFromForm(form) {
  const clientName = formValue(form, "client_name");
  const clientEmail = formValue(form, "client_email").toLowerCase();
  const fallbackClientName = clientEmail ? clientEmail.split("@")[0] : "";
  const existingProgram = programs.find((program) => program.id === form.elements.id.value);
  const workouts = workoutSlots
    .filter((number) => workoutIsIncluded(form, number))
    .map((number) => buildWorkoutFromForm(form, number))
    .filter((workout) => workout.title || workout.focus || workout.exercises.length);

  return {
    client_email: clientEmail,
    client_name: clientName || fallbackClientName || "Client",
    client_phone: formValue(form, "client_phone"),
    membership_type: formValue(form, "membership_type") || "app_access_only",
    initials: formValue(form, "initials") || initialsFromName(clientName || fallbackClientName),
    program_title: formValue(form, "program_title") || "Client Program",
    program_summary: formValue(form, "program_summary"),
    session_count_used: normalizeSessionCount(formValue(form, "session_count_used")),
    session_count_total: normalizeSessionCount(formValue(form, "session_count_total")),
    session_dates: sessionDatesFromText(formValue(form, "session_dates")),
    sheet_url: trustedSheetUrl(formValue(form, "sheet_url")) || null,
    session_package_history: sessionPackageHistoryFromForm(form),
    fitness_goal: formValue(form, "fitness_goal"),
    focus_target: formValue(form, "focus_target"),
    height: formValue(form, "height") || "Not set",
    starting_weight: formValue(form, "starting_weight") || "Not set",
    starting_bodyfat: formValue(form, "starting_bodyfat") || "Not set",
    nutrition_plan: nutritionPlanFromForm(form),
    coach_note_title: formValue(form, "coach_note_title"),
    coach_note_body: formValue(form, "coach_note_body"),
    workouts,
    active: form.elements.active.checked,
    client_archived: Boolean(existingProgram?.client_archived)
  };
}

function newClientProgramFromInvite(form) {
  const clientEmail = normalizeEmail(formValue(form, "invite_client_email"));
  const clientName = formValue(form, "invite_client_name");
  const fallbackClientName = clientEmail ? clientEmail.split("@")[0] : "";

  return {
    client_email: clientEmail,
    client_name: clientName || fallbackClientName || "Client",
    client_phone: formValue(form, "invite_client_phone"),
    membership_type: "app_access_only",
    initials: initialsFromName(clientName || fallbackClientName),
    program_title: "Client Program",
    program_summary: "",
    session_count_used: 0,
    session_count_total: 0,
    session_dates: [],
    sheet_url: null,
    session_package_history: [],
    fitness_goal: "",
    focus_target: "",
    height: "Not set",
    starting_weight: "Not set",
    starting_bodyfat: "Not set",
    nutrition_plan: {
      calories: "",
      protein: "",
      carbs: "",
      fat: "",
      guide: ""
    },
    coach_note_title: "",
    coach_note_body: "",
    workouts: [{
      title: "Workout 1",
      focus: "",
      format: "single",
      exercises: []
    }],
    active: true,
    client_archived: false
  };
}

function profileFromForm(form) {
  const clientEmail = normalizeEmail(formValue(form, "client_email"));
  const clientName = formValue(form, "client_name");
  const fallbackClientName = clientEmail ? clientEmail.split("@")[0] : "";

  return {
    client_email: clientEmail,
    client_name: clientName || fallbackClientName || "Client",
    client_phone: formValue(form, "client_phone"),
    membership_type: formValue(form, "membership_type") || "app_access_only",
    initials: (formValue(form, "initials") || initialsFromName(clientName || fallbackClientName)).slice(0, 4).toUpperCase(),
    height: formValue(form, "height") || "Not set",
    starting_weight: formValue(form, "starting_weight") || "Not set",
    starting_bodyfat: formValue(form, "starting_bodyfat") || "Not set",
    session_count_used: normalizeSessionCount(formValue(form, "session_count_used")),
    session_count_total: normalizeSessionCount(formValue(form, "session_count_total")),
    session_dates: sessionDatesFromText(formValue(form, "session_dates")),
    sheet_url: trustedSheetUrl(formValue(form, "sheet_url")) || null,
    session_package_history: sessionPackageHistoryFromForm(form),
    nutrition_plan: nutritionPlanFromForm(form)
  };
}

function nutritionPlanFromProgram(program = {}) {
  const source = program.nutrition_plan && typeof program.nutrition_plan === "object"
    ? program.nutrition_plan
    : {};

  return {
    calories: String(source.calories || "").trim(),
    protein: String(source.protein || "").trim(),
    carbs: String(source.carbs || "").trim(),
    fat: String(source.fat || "").trim(),
    guide: String(source.guide || "").trim()
  };
}

function nutritionPlanFromForm(form) {
  return {
    calories: formValue(form, "nutrition_calories"),
    protein: formValue(form, "nutrition_protein"),
    carbs: formValue(form, "nutrition_carbs"),
    fat: formValue(form, "nutrition_fat"),
    guide: formValue(form, "nutrition_guide")
  };
}

function nutritionTargetLabel(value, fallback = "Not set") {
  const text = String(value || "").trim();

  return text || fallback;
}

function renderCoachNutritionPreview(form = document.getElementById("program-editor")) {
  const preview = document.getElementById("coach-nutrition-preview");

  if (!preview || !form) {
    return;
  }

  const nutritionPlan = nutritionPlanFromForm(form);
  const targets = [
    ["Calories", nutritionPlan.calories],
    ["Protein", nutritionPlan.protein],
    ["Carbs", nutritionPlan.carbs],
    ["Fat", nutritionPlan.fat]
  ];

  preview.innerHTML = targets.map(([label, value]) => `
    <article class="nutrition-macro-card">
      <span>${escapeHtml(label)}</span>
      <strong>${escapeHtml(nutritionTargetLabel(value))}</strong>
    </article>
  `).join("");
}

async function coachSessionToken() {
  if (!coachSupabase) {
    return "";
  }

  const { data } = await coachSupabase.auth.getSession();

  return data.session?.access_token || "";
}

async function manageClientProgram(program, action) {
  const token = await coachSessionToken();

  if (!token) {
    return { error: { message: "Sign in as coach first." } };
  }

  if (!program?.id) {
    return { error: { message: "Choose a saved client first." } };
  }

  const response = await fetch(`${coachConfig.url}/functions/v1/manage-client-program`, {
    method: "POST",
    headers: {
      "apikey": coachConfig.anonKey,
      "Authorization": `Bearer ${token}`,
      "Content-Type": "application/json"
    },
    body: JSON.stringify({
      program_id: program.id,
      action
    })
  });
  const result = await response.json().catch(() => ({}));
  const safeResult = result && typeof result === "object" ? result : {};

  if (!response.ok) {
    return {
      error: {
        message: safeResult.error || safeResult.message || "Could not update this client."
      }
    };
  }

  return { data: safeResult };
}

async function saveClientProgramWithCoachAccess(payload, id = "") {
  const token = await coachSessionToken();

  if (!token) {
    return { error: { message: "Sign in as coach first." } };
  }

  const response = await fetch(`${coachConfig.url}/functions/v1/save-client-program`, {
    method: "POST",
    headers: {
      "apikey": coachConfig.anonKey,
      "Authorization": `Bearer ${token}`,
      "Content-Type": "application/json"
    },
    body: JSON.stringify({
      program_id: id,
      program: payload
    })
  });
  const result = await response.json().catch(() => ({}));
  const safeResult = result && typeof result === "object" ? result : {};

  if (!response.ok) {
    return {
      error: {
        message: safeResult.error || safeResult.message || "Could not save client."
      }
    };
  }

  return { data: safeResult.program || safeResult.data };
}

function profileChanged(program, profile) {
  if (!program) {
    return false;
  }

  return normalizeEmail(program.client_email) !== profile.client_email ||
    String(program.client_name || "") !== profile.client_name ||
    String(program.client_phone || "") !== profile.client_phone ||
    String(program.membership_type || "app_access_only") !== profile.membership_type ||
    String(program.initials || "") !== profile.initials ||
    String(program.height || "") !== profile.height ||
    String(program.starting_weight || "") !== profile.starting_weight ||
    String(program.starting_bodyfat || "") !== profile.starting_bodyfat ||
    normalizeSessionCount(program.session_count_used) !== profile.session_count_used ||
    normalizeSessionCount(program.session_count_total) !== profile.session_count_total ||
    JSON.stringify(sessionDatesFromProgram(program)) !== JSON.stringify(profile.session_dates) ||
    trustedSheetUrl(program.sheet_url) !== profile.sheet_url ||
    JSON.stringify(sessionPackageHistoryFromProgram(program)) !== JSON.stringify(profile.session_package_history) ||
    JSON.stringify(nutritionPlanFromProgram(program)) !== JSON.stringify(profile.nutrition_plan);
}

async function saveProfileChangesFromForm(form, options = {}) {
  const id = form.elements.id.value;
  const currentProgram = programs.find((program) => program.id === id);
  const profile = profileFromForm(form);
  const shouldRefreshUi = options.refreshUi !== false;

  if (!id || !currentProgram) {
    return { error: { message: "Choose an existing client first. Use Save new client for new clients." } };
  }

  if (!profile.client_email) {
    return { error: { message: "Add the client email first." } };
  }

  if (!isValidEmail(profile.client_email)) {
    form.elements.client_email?.reportValidity();
    return { error: { message: "Add a valid client email." } };
  }

  const token = await coachSessionToken();

  if (!token) {
    return { error: { message: "Sign in as coach first." } };
  }

  const oldEmail = currentProgram.client_email || "";
  const oldEmailKey = normalizeEmail(oldEmail);
  const response = await fetch(`${coachConfig.url}/functions/v1/update-client-profile`, {
    method: "POST",
    headers: {
      "apikey": coachConfig.anonKey,
      "Authorization": `Bearer ${token}`,
      "Content-Type": "application/json"
    },
    body: JSON.stringify({
      program_id: id,
      old_email: oldEmail,
      ...profile
    })
  });
  const result = await response.json().catch(() => ({}));
  const safeResult = result && typeof result === "object" ? result : {};

  if (!response.ok) {
    return { error: { message: safeResult.error || safeResult.message || "Could not save profile changes." } };
  }

  const updatedProgram = safeResult.program || { ...currentProgram, ...profile };

  programs = programs.map((program) => (
    normalizeEmail(program.client_email) === oldEmailKey
      ? { ...program, ...profile, ...(program.id === updatedProgram.id ? updatedProgram : {}) }
      : program
  ));
  programs.sort((a, b) => String(a.client_name).localeCompare(String(b.client_name)));
  selectedProgramId = updatedProgram.id || id;
  updateCoachActivityWorkouts();

  if (shouldRefreshUi) {
    fillForm(updatedProgram);
    renderClientList();
    renderProgramHistory(profile.client_email);
    await loadProgressForEmail(profile.client_email);
    await loadTrainingLogsForEmail(profile.client_email);
  }

  return {
    data: updatedProgram,
    message: safeResult.message || "Profile changes saved."
  };
}

async function saveProgramFromForm(form) {
  const payload = programFromForm(form);
  const id = form.elements.id.value;
  const currentProgram = id ? programs.find((program) => program.id === id) : null;

  if (!payload.client_email) {
    return { error: { message: "Add the client email first." } };
  }

  if (currentProgram && profileChanged(currentProgram, profileFromForm(form))) {
    const profileResult = await saveProfileChangesFromForm(form, { refreshUi: false });

    if (profileResult.error) {
      return { error: profileResult.error };
    }
  }

  const { data, error } = await saveClientProgramWithCoachAccess(payload, id);

  if (error) {
    return { error };
  }

  if (payload.active) {
    programs = programs.map((program) => (
      normalizeEmail(program.client_email) === payload.client_email && program.id !== data.id
        ? { ...program, active: false }
        : program
    ));
  }

  const existingIndex = programs.findIndex((program) => program.id === data.id);

  if (existingIndex >= 0) {
    programs[existingIndex] = data;
  } else {
    programs.push(data);
  }

  selectedProgramId = data.id;
  programs.sort((a, b) => String(a.client_name).localeCompare(String(b.client_name)));
  fillForm(data);
  renderClientList();
  renderProgramHistory(data.client_email);

  return { data };
}

async function saveNewClientFromInvite(form) {
  const starter = newClientProgramFromInvite(form);
  const existing = inviteClientSavedProgram?.id && normalizeEmail(inviteClientSavedProgram.client_email) === starter.client_email
    ? inviteClientSavedProgram
    : programs.find((program) => program.active && !program.client_archived && normalizeEmail(program.client_email) === starter.client_email);
  const payload = existing ? {
    ...existing,
    client_name: starter.client_name,
    client_phone: starter.client_phone || existing.client_phone || "",
    initials: starter.initials
  } : starter;
  const { data, error } = await saveClientProgramWithCoachAccess(payload, existing?.id || "");

  if (error) {
    return { error };
  }

  inviteClientSavedProgram = data;
  const existingIndex = programs.findIndex((program) => program.id === data.id);

  if (existingIndex >= 0) {
    programs[existingIndex] = data;
  } else {
    programs.push(data);
  }

  selectedProgramId = data.id;
  programs.sort((a, b) => String(a.client_name).localeCompare(String(b.client_name)));
  fillForm(data);
  form.elements.invite_client_email.value = data.client_email || payload.client_email;
  form.elements.invite_client_name.value = data.client_name || payload.client_name;
  form.elements.invite_client_phone.value = data.client_phone || payload.client_phone;
  renderClientList();
  renderProgramHistory(data.client_email);

  return { data };
}

async function saveTrainingBlockFromForm(form) {
  return saveProgramFromForm(form);
}

function clearProgramFields(form) {
  form.elements.id.value = "";
  form.elements.program_title.value = "";
  form.elements.fitness_goal.value = "";
  form.elements.focus_target.value = "";
  form.elements.session_count_used.value = "";
  form.elements.session_count_total.value = "";
  form.elements.session_dates.value = "";
  form.elements.sheet_url.value = "";
  form.elements.session_package_history.value = "[]";
  form.elements.nutrition_calories.value = "";
  form.elements.nutrition_protein.value = "";
  form.elements.nutrition_carbs.value = "";
  form.elements.nutrition_fat.value = "";
  form.elements.nutrition_guide.value = "";
  renderCoachNutritionPreview(form);
  form.elements.program_summary.value = "";
  form.elements.coach_note_title.value = "";
  form.elements.coach_note_body.value = "";
  form.elements.active.checked = true;

  workoutSlots.forEach((number) => {
    form.elements[`workout_${number}_include`].checked = number === 1;
    form.elements[`workout_${number}_title`].value = "";
    form.elements[`workout_${number}_focus`].value = "";
    form.elements[`workout_${number}_format`].value = "single";
    form.elements[`workout_${number}_exercises`].value = "";
    form.elements[`workout_${number}_exercises`].dataset.exerciseMetadata = "[]";
  });

  selectedProgramId = "";
  renderProgramHistory("");
  updateSelectedClientSummary({});
  updateWorkoutSummaries();
}

function renderWorkoutFields() {
  const container = document.getElementById("workout-fields");

  if (!container) {
    return;
  }

  container.innerHTML = workoutSlots.map((number) => `
    <details class="admin-card workout-editor-card" data-workout-card="${number}"${number === 1 ? " open" : ""}>
      <summary class="workout-card-summary">
        <span>
          <strong>Workout ${number}</strong>
          <small data-workout-summary="${number}">Off · Workout ${number} · 0 exercises</small>
        </span>
        <label class="toggle-label workout-include-label">
          <input type="checkbox" name="workout_${number}_include" />
          Include
        </label>
      </summary>
      <div class="workout-card-body">
        <div class="admin-field-grid">
          <label>
            Workout title
            <input type="text" name="workout_${number}_title" placeholder="Workout ${number}" />
          </label>
        </div>
        <details class="builder-settings"><summary>Workout settings</summary><div class="admin-field-grid">
          <label>
            Focus
            <input type="text" name="workout_${number}_focus" placeholder="Upper strength" />
          </label>
          <label>
            Workout format
            <select name="workout_${number}_format">
              <option value="single">Single exercises</option>
              <option value="superset">Superset</option>
              <option value="circuit">Circuit training</option>
            </select>
          </label>
        </div></details>
        <div class="builder-column-head"><strong>Exercises</strong><span>Sets</span><span>Reps</span></div>
        <div data-builder-rows></div>
        <button class="button button-ghost" type="button" data-builder-add>+ Add exercise</button>
        <details class="builder-source"><summary>Advanced · bulk edit</summary><label>
          Exercise source
          <textarea class="exercise-textarea" name="workout_${number}_exercises" placeholder="A1 | Exercise name | 15 reps x 4 sets | 60-90s rest | glutes, hamstrings | https://youtu.be/demo"></textarea>
        </label></details>
      </div>
    </details>
  `).join("");
}

function renderClientOnboardingSummary(program = {}) {
  const summary = document.getElementById("client-onboarding-summary");
  const list = document.getElementById("client-onboarding-summary-list");
  const email = normalizeEmail(program.client_email);
  const questionnaire = clientFitnessQuestionnaires.find((item) => normalizeEmail(item.linked_client_email) === email);
  const profile = questionnaire?.answers && typeof questionnaire.answers === "object" ? questionnaire.answers : {};
  const rows = [
    ["Primary goal", profile.fitness_goals || profile.fitness_goal || program.fitness_goal],
    ["Training days", (profile.training_frequency || profile.training_days_per_week) ? `${profile.training_frequency || profile.training_days_per_week} per week` : ""],
    ["Experience", profile.training_experience],
    ["Equipment", profile.training_equipment || profile.available_equipment],
    ["Injuries / limitations", profile.pain_or_injuries || profile.limitations],
    ["Movements to avoid", profile.avoid_movements],
    ["Weak areas", profile.strengthen_weaknesses],
    ["Nutrition macros", [profile.macro_calories && `${profile.macro_calories} kcal`, profile.macro_protein && `${profile.macro_protein}g protein`, profile.macro_carbs && `${profile.macro_carbs}g carbs`, profile.macro_fat && `${profile.macro_fat}g fat`].filter(Boolean).join(" · ")]
  ].filter(([, value]) => String(value || "").trim());

  if (!summary || !list) return;

  summary.hidden = rows.length === 0;
  list.innerHTML = rows.map(([label, value]) => `
    <div>
      <dt>${escapeHtml(label)}</dt>
      <dd>${escapeHtml(value)}</dd>
    </div>
  `).join("");
}

function clientWorkoutScheduleRowsMarkup(rows) {
  if (!rows.length) return '<p class="empty-state">No workouts planned in the last 30 days or ahead.</p>';
  return rows.map((row) => {
    let completed = false;
    try { completed = Boolean(JSON.parse(row.snapshot_json || "{}").completedAt); } catch (_) { /* Keep the date and title visible. */ }
    const source = ({
      assigned: "Coach assigned",
      generated: "Generated plan",
      history: "From workout log",
      custom: "Custom workout",
    })[row.source_type] || "Workout plan";
    const date = /^\d{4}-\d{2}-\d{2}$/.test(row.planned_date || "")
      ? new Date(`${row.planned_date}T12:00:00`).toLocaleDateString(undefined, { weekday: "short", month: "short", day: "numeric", year: "numeric" })
      : row.planned_date;
    return `<article class="client-workout-schedule-row">
      <div><strong>${escapeHtml(row.title)}</strong><small>${escapeHtml(date)} · ${source}</small></div>
      <span class="client-workout-schedule-status${completed ? " is-complete" : ""}">${completed ? "Completed" : "Planned"}</span>
    </article>`;
  }).join("");
}

async function loadClientWorkoutScheduleForEmail(email) {
  const list = document.getElementById("client-workout-schedule-list");
  if (!list) return;
  const normalized = normalizeEmail(email);
  const token = ++clientWorkoutScheduleLoadToken;
  if (!normalized) {
    list.innerHTML = '<p class="empty-state">Choose a client to see their workout schedule.</p>';
    return;
  }
  list.textContent = "Loading planned workouts…";
  const since = new Date();
  since.setDate(since.getDate() - 30);
  const startDate = `${since.getFullYear()}-${String(since.getMonth() + 1).padStart(2, "0")}-${String(since.getDate()).padStart(2, "0")}`;
  const { data, error } = await coachSupabase.from("client_workout_schedule")
    .select("id,planned_date,source_type,title,snapshot_json")
    .eq("client_email", normalized)
    .eq("is_deleted", false)
    .gte("planned_date", startDate)
    .order("planned_date", { ascending: true })
    .limit(150);
  if (token !== clientWorkoutScheduleLoadToken || normalizeEmail(selectedProgram()?.client_email) !== normalized) return;
  list.innerHTML = error
    ? '<p class="empty-state">The workout schedule could not be loaded. Try Refresh.</p>'
    : clientWorkoutScheduleRowsMarkup(data || []);
}

function handleClientWorkoutSchedule() {
  document.getElementById("refresh-client-workout-schedule")?.addEventListener("click", () => {
    loadClientWorkoutScheduleForEmail(selectedProgram()?.client_email);
  });
}

function fillForm(program = {}) {
  const form = document.getElementById("program-editor");
  const workouts = Array.isArray(program.workouts) ? program.workouts : [];

  if (!form) {
    return;
  }

  form.reset();
  form.elements.id.value = program.id || "";
  form.elements.client_email.value = program.client_email || "";
  form.elements.client_name.value = program.client_name || "";
  form.elements.membership_type.value = program.account_type === "beta_tester"
    ? "app_access_only" : program.membership_type || "app_access_only";
  form.elements.membership_type.disabled = program.account_type === "beta_tester";
  const membershipRequestStatus = document.getElementById("client-membership-request-status");
  if (membershipRequestStatus) {
    const requested = ({ personal_training: "Personal training", online_training: "Online training", app_access_only: "App access only" })[program.membership_requested_type];
    membershipRequestStatus.textContent = requested && program.membership_requested_type !== program.membership_type
      ? `Client requested ${requested}. Select it and save this profile to confirm membership.`
      : requested ? `Client selected ${requested}; membership confirmed.` : "No first login membership request yet.";
  }
  form.elements.client_phone.value = program.client_phone || "";
  form.elements.initials.value = program.initials || "";
  form.elements.height.value = program.height || "";
  form.elements.starting_weight.value = program.starting_weight || "";
  form.elements.starting_bodyfat.value = program.starting_bodyfat || "";
  renderClientOnboardingSummary(program);
  form.elements.program_title.value = program.program_title || "";
  form.elements.fitness_goal.value = program.fitness_goal || "";
  form.elements.focus_target.value = program.focus_target || "";
  form.elements.session_count_used.value = program.session_count_used || "";
  form.elements.session_count_total.value = program.session_count_total || "";
  form.elements.session_dates.value = sessionDatesToText(sessionDatesFromProgram(program));
  form.elements.sheet_url.value = trustedSheetUrl(program.sheet_url);
  form.elements.session_package_history.value = sessionPackageHistoryToFormValue(program.session_package_history);
  const nutritionPlan = nutritionPlanFromProgram(program);

  form.elements.nutrition_calories.value = nutritionPlan.calories;
  form.elements.nutrition_protein.value = nutritionPlan.protein;
  form.elements.nutrition_carbs.value = nutritionPlan.carbs;
  form.elements.nutrition_fat.value = nutritionPlan.fat;
  form.elements.nutrition_guide.value = nutritionPlan.guide;
  renderCoachNutritionPreview(form);
  form.elements.program_summary.value = program.program_summary || "";
  form.elements.coach_note_title.value = program.coach_note_title || "";
  form.elements.coach_note_body.value = program.coach_note_body || "";
  workoutSlots.forEach((number, index) => {
    const workout = workouts[index] || {};

    form.elements[`workout_${number}_include`].checked = workouts.length > 0 ? index < workouts.length : number === 1;
    form.elements[`workout_${number}_title`].value = workout.title || "";
    form.elements[`workout_${number}_focus`].value = workout.focus || "";
    form.elements[`workout_${number}_format`].value = workout.format || "single";
    form.elements[`workout_${number}_exercises`].value = exercisesToText(workout.exercises);
    form.elements[`workout_${number}_exercises`].dataset.exerciseMetadata = JSON.stringify(workout.exercises || []);
  });
  form.elements.active.checked = program.active !== false;
  selectedProgramId = program.id || "";
  updateSelectedClientSummary(program);
  syncCoachClientDeviceEditor(program);
  syncCoachWorkoutClient(program);
  updateWorkoutSummaries();

  if (program.client_email) {
    loadClientWorkoutScheduleForEmail(program.client_email);
    renderProgramHistory(program.client_email);
    loadProgressForEmail(program.client_email);
    loadTrainingLogsForEmail(program.client_email);
    loadFoodLogsForEmail(program.client_email);
  } else {
    loadClientWorkoutScheduleForEmail("");
    renderProgramHistory("");
    coachTrainingLogLoadVersion += 1;
    configureCoachAppleWorkouts("");
    progressEntries = [];
    progressPhotos = [];
    dexaReports = [];
    trainingLogs = [];
    foodLogs = [];
    fillProgressForm();
    renderProgressHistory();
    renderCoachDexaReports();
    renderCoachProgressPhotos();
    renderTrainingLogs();
    renderSelectedClientTrainingLogs();
    renderCoachFoodLogs();
    progressStatus("Save the client first, then add progress check-ins.");
  }
}

function fillProgressForm(entry = {}) {
  const form = document.getElementById("program-editor");

  if (!form) {
    return;
  }

  const measurements = progressMeasurements(entry);
  form.elements.progress_date.value = entry.entry_date || todayDate();
  form.elements.progress_bodyweight.value = entry.bodyweight ?? "";
  form.elements.progress_bodyfat.value = entry.bodyfat ?? "";
  form.elements.progress_lean_mass.value = entry.lean_mass ?? "";
  form.elements.progress_muscle_mass.value = entry.muscle_mass ?? "";
  form.elements.progress_chest.value = measurements.chest ?? "";
  form.elements.progress_waist.value = measurements.waist ?? "";
  form.elements.progress_hips.value = measurements.hips ?? "";
  form.elements.progress_arm.value = measurements.arm ?? "";
  form.elements.progress_thigh.value = measurements.thigh ?? "";
  form.elements.progress_goal.value = entry.goal_note || "";
}

function renderProgressHistory() {
  const history = document.getElementById("progress-history");

  if (!history) {
    return;
  }

  if (progressEntries.length === 0) {
    history.innerHTML = '<p class="empty-state">No progress check-ins yet.</p>';
    return;
  }

  history.innerHTML = progressEntries
    .slice()
    .reverse()
    .map((entry) => {
      const measurements = progressMeasurements(entry);
      const values = [
        ["Weight", entry.bodyweight, "lb"],
        ["Body fat", entry.bodyfat, "%"],
        ["Lean mass", entry.lean_mass, "lb"],
        ["Muscle", entry.muscle_mass, "lb"],
        ["Chest", measurements.chest, "in"],
        ["Waist", measurements.waist, "in"],
        ["Hips", measurements.hips, "in"],
        ["Arm", measurements.arm, "in"],
        ["Thigh", measurements.thigh, "in"]
      ].filter(([, value]) => value !== null && value !== undefined && value !== "");

      return `
      <button class="progress-history-row" type="button" data-progress-id="${entry.id}">
        <strong>${escapeHtml(entry.entry_date)}</strong>
        <span class="coach-progress-history-values">${values.map(([label, value, unit]) => `<i>${escapeHtml(label)} ${escapeHtml(value)}${escapeHtml(unit)}</i>`).join("") || "No measurements"}</span>
        <em>${escapeHtml(entry.goal_note || "No goal note")}</em>
      </button>
    `;
    })
    .join("");

  history.querySelectorAll("[data-progress-id]").forEach((button) => {
    button.addEventListener("click", () => {
      const entry = progressEntries.find((item) => String(item.id) === button.dataset.progressId);

      fillProgressForm(entry);
      progressStatus("Editing selected check-in.");
    });
  });
}

function coachDexaReportSummary(report = {}) {
  const values = [
    report.extracted_bodyweight_lb === null || report.extracted_bodyweight_lb === undefined
      ? ""
      : `${report.extracted_bodyweight_lb} lb`,
    report.extracted_bodyfat_percent === null || report.extracted_bodyfat_percent === undefined
      ? ""
      : `${report.extracted_bodyfat_percent}% body fat`,
    report.extracted_lean_mass_lb === null || report.extracted_lean_mass_lb === undefined
      ? ""
      : `${report.extracted_lean_mass_lb} lb lean mass`
  ].filter(Boolean);

  return values.join(" · ") || "No measurements extracted";
}

function renderCoachDexaReports() {
  const list = document.getElementById("coach-dexa-report-list");
  const status = document.getElementById("coach-dexa-report-status");

  if (!list) {
    return;
  }

  if (!normalizeEmail(selectedProgram()?.client_email)) {
    list.innerHTML = '<p class="empty-state">Choose a client to view DEXA reports.</p>';
    if (status) {
      status.textContent = "Choose a client to view their private DEXA reports.";
    }
    return;
  }

  if (!dexaReports.length) {
    list.innerHTML = '<p class="empty-state">No private DEXA reports yet.</p>';
    if (status) {
      status.textContent = "New DEXA uploads are paused. Earlier reports stay private, and a report link is created only when you open it.";
    }
    return;
  }

  list.innerHTML = dexaReports.map((report) => {
    const reportDate = report.extracted_scan_date || String(report.created_at || "").slice(0, 10);
    const statusLabel = report.status === "confirmed"
      ? "Measurements confirmed"
      : report.status === "ready"
        ? "Ready for client review"
        : report.status === "failed"
          ? "Extraction needs attention"
          : "Processing";

    return `
      <article class="training-log-summary-row">
        <div class="training-log-summary-date">
          <strong>${escapeHtml(formatAdminDate(reportDate))}</strong>
          <span>${escapeHtml(statusLabel)}</span>
        </div>
        <div class="training-log-summary-body">
          <span class="coach-dexa-report-filename" title="${escapeHtml(report.original_filename || "DEXA report")}">${escapeHtml(report.original_filename || "DEXA report")}</span>
          <small>${escapeHtml(coachDexaReportSummary(report))}</small>
        </div>
        <button class="button button-ghost" type="button" data-coach-dexa-report-view="${escapeHtml(report.id)}" aria-label="Open private DEXA report ${escapeHtml(report.original_filename || "DEXA report")}">Open</button>
      </article>
    `;
  }).join("");

  if (status) {
    status.textContent = `${dexaReports.length} private DEXA report${dexaReports.length === 1 ? "" : "s"}. Links expire shortly after opening.`;
  }
}

async function openCoachDexaReport(reportId, button) {
  const status = document.getElementById("coach-dexa-report-status");
  const report = dexaReports.find((item) => String(item.id) === String(reportId));

  if (!coachSupabase || !report?.storage_path) {
    if (status) {
      status.textContent = "That private report is unavailable. Refresh and try again.";
    }
    return;
  }

  const reportWindow = window.open("about:blank", "_blank");

  if (reportWindow) {
    reportWindow.opener = null;
  }
  if (button) {
    button.disabled = true;
    button.textContent = "Opening...";
  }
  if (status) {
    status.textContent = "Creating a private report link...";
  }

  try {
    const { data, error } = await coachSupabase.storage
      .from("dexa-reports")
      .createSignedUrl(report.storage_path, 600);
    const signedUrl = data?.signedUrl || data?.signed_url || "";

    if (error || !signedUrl) {
      throw new Error("Private report link unavailable");
    }

    if (reportWindow) {
      reportWindow.location.replace(signedUrl);
      if (status) {
        status.textContent = "Private report opened. The link expires in 10 minutes.";
      }
    } else {
      window.location.assign(signedUrl);
    }
  } catch {
    reportWindow?.close();
    if (status) {
      status.textContent = "Could not open that private report. Refresh and try again.";
    }
  } finally {
    if (button) {
      button.disabled = false;
      button.textContent = "Open";
    }
  }
}

function handleCoachDexaReports() {
  const list = document.getElementById("coach-dexa-report-list");

  if (!list) {
    return;
  }

  list.addEventListener("click", (event) => {
    const button = event.target.closest("[data-coach-dexa-report-view]");

    if (button) {
      void openCoachDexaReport(button.dataset.coachDexaReportView, button);
    }
  });
}

async function signedCoachProgressPhotos(records) {
  if (!coachSupabase || !records.length) {
    return records;
  }

  return Promise.all(records.map(async (record) => {
    const { data, error } = await coachSupabase.storage
      .from("progress-photos")
      .createSignedUrl(record.storage_path, 3600);

    return {
      ...record,
      signed_url: error ? "" : data?.signedUrl || data?.signed_url || ""
    };
  }));
}

function renderCoachProgressPhotos() {
  const gallery = document.getElementById("coach-progress-photo-gallery");
  const status = document.getElementById("coach-progress-photo-status");

  if (!gallery) {
    return;
  }

  if (!progressPhotos.length) {
    gallery.innerHTML = '<p class="empty-state">No private progress photos yet.</p>';
    if (status) {
      status.textContent = "Clients upload photos from their profile. Only the client and coach can view them.";
    }
    return;
  }

  gallery.innerHTML = progressPhotos.map((photo) => `
    <article class="progress-photo-card">
      ${photo.signed_url
        ? `<img src="${escapeHtml(photo.signed_url)}" alt="Private client progress photo from ${escapeHtml(photo.captured_on)}" loading="lazy" />`
        : '<div class="progress-photo-unavailable">Photo unavailable</div>'}
      <div><strong>${escapeHtml(photo.captured_on)}</strong>${photo.note ? `<p>${escapeHtml(photo.note)}</p>` : ""}</div>
    </article>
  `).join("");
  if (status) {
    status.textContent = `${progressPhotos.length} private progress photo${progressPhotos.length === 1 ? "" : "s"}.`;
  }
}

async function loadProgressForEmail(email) {
  if (!coachSupabase || !email) {
    return;
  }

  const requestedEmail = normalizeEmail(email);

  dexaReports = [];
  renderCoachDexaReports();
  const dexaStatus = document.getElementById("coach-dexa-report-status");
  if (dexaStatus) {
    dexaStatus.textContent = "Loading private DEXA reports...";
  }
  progressStatus("Loading progress...");

  const [progressResult, photoResult, dexaResult] = await Promise.all([
    coachSupabase
      .from("client_progress")
      .select("*")
      .eq("client_email", requestedEmail)
      .order("entry_date", { ascending: true }),
    coachSupabase
      .from("client_progress_photos")
      .select("id, client_email, storage_path, captured_on, note, created_at")
      .eq("client_email", requestedEmail)
      .order("captured_on", { ascending: false })
      .order("created_at", { ascending: false }),
    coachSupabase
      .from("client_dexa_reports")
      .select("id, client_email, storage_path, original_filename, status, extracted_scan_date, extracted_bodyweight_lb, extracted_bodyfat_percent, extracted_lean_mass_lb, created_at")
      .eq("client_email", requestedEmail)
      .order("extracted_scan_date", { ascending: false, nullsFirst: false })
      .order("created_at", { ascending: false })
  ]);
  const { data, error } = progressResult;

  if (normalizeEmail(selectedProgram()?.client_email) !== requestedEmail) {
    return;
  }

  if (error) {
    progressEntries = [];
    progressPhotos = [];
    dexaReports = [];
    renderProgressHistory();
    renderCoachDexaReports();
    renderCoachProgressPhotos();
    progressStatus("Could not load progress. Run the progress SQL in Supabase.");
    return;
  }

  progressEntries = data || [];
  progressPhotos = photoResult.error ? [] : await signedCoachProgressPhotos(photoResult.data || []);
  dexaReports = dexaResult.error ? [] : dexaResult.data || [];
  renderProgressHistory();
  renderCoachDexaReports();
  renderCoachProgressPhotos();
  if (photoResult.error) {
    const photoStatus = document.getElementById("coach-progress-photo-status");
    if (photoStatus) {
      photoStatus.textContent = "Private progress photos could not be loaded. Refresh and try again.";
    }
  }
  if (dexaResult.error) {
    const dexaStatus = document.getElementById("coach-dexa-report-status");
    if (dexaStatus) {
      dexaStatus.textContent = "Private DEXA reports could not be loaded. Refresh and try again.";
    }
  }
  fillProgressForm();
  progressStatus("Ready for a new check-in.");
}

function workoutLogsForAnalysis() {
  return trainingLogs
    .filter((log) => log && typeof log === "object")
    .slice(0, 120)
    .map((log) => ({
      entry_date: log.entry_date || "",
      workout_title: log.workout_title || "Workout",
      exercise_code: log.exercise_code || "",
      exercise_name: log.exercise_name || "",
      set_number: log.set_number || "",
      weight_used: log.weight_used ?? "",
      reps: log.reps ?? "",
      notes: log.notes || ""
    }));
}

function renderWorkoutAnalysisPanel() {
  const button = document.getElementById("analyze-workout-button");
  const result = document.getElementById("workout-analysis-result");
  const email = normalizeEmail(selectedProgram()?.client_email);
  const logs = workoutLogsForAnalysis();

  if (button) {
    button.disabled = isWorkoutAnalysisLoading || !coachSupabase || !email || logs.length === 0;
    button.textContent = isWorkoutAnalysisLoading ? "Analyzing..." : "Analyze workouts";
  }

  workoutAnalysisStatus(workoutAnalysisStatusText);

  if (!result) {
    return;
  }

  if (!workoutAnalysis?.analysis_text) {
    result.innerHTML = '<p class="empty-state">Latest workout analysis will appear here.</p>';
    return;
  }

  const createdAt = workoutAnalysis.created_at ? formatAdminDate(workoutAnalysis.created_at) : "";
  const usageCount = Number(workoutAnalysis.usage_count);
  const usageLimit = Number(workoutAnalysis.usage_limit);
  const usageLabel = Number.isFinite(usageCount) && Number.isFinite(usageLimit)
    ? `AI uses this month: ${usageCount}/${usageLimit}`
    : "";
  const paragraphs = String(workoutAnalysis.analysis_text || "")
    .split(/\n+/)
    .map((line) => line.trim())
    .filter(Boolean)
    .map((line) => `<p>${escapeHtml(line)}</p>`)
    .join("");

  result.innerHTML = `
    <div class="workout-analysis-meta">
      ${createdAt ? `<span class="workout-analysis-chip">Analyzed ${escapeHtml(createdAt)}</span>` : ""}
      ${usageLabel ? `<span class="workout-analysis-chip">${escapeHtml(usageLabel)}</span>` : ""}
    </div>
    ${paragraphs || '<p class="empty-state">No recommendation text was saved.</p>'}
  `;
}

async function loadLatestWorkoutAnalysisForEmail(email) {
  if (!coachSupabase || !email) {
    workoutAnalysis = null;
    workoutAnalysisStatus("Choose a client to analyze workout logs.");
    renderWorkoutAnalysisPanel();
    return;
  }

  try {
    const data = await invokeWorkoutAnalysisFunction({
      action: "latest",
      client_email: normalizeEmail(email)
    }, 15000);

    workoutAnalysis = data?.analysis || null;
    workoutAnalysisStatus(workoutAnalysis
      ? "Latest saved AI workout review."
      : "Ready to analyze this client's recent workout logs.");
    renderWorkoutAnalysisPanel();
  } catch (error) {
    workoutAnalysis = null;
    workoutAnalysisStatus(error?.message || "Could not load the latest AI analysis right now.");
    renderWorkoutAnalysisPanel();
  }
}

async function invokeWorkoutAnalysisFunction(body, timeoutMs = 20000) {
  if (!coachSupabase || !coachConfig.url || !coachConfig.anonKey) {
    throw new Error("AI workout analysis is not set up yet.");
  }

  const { data } = await coachSupabase.auth.getSession();
  const accessToken = data?.session?.access_token;

  if (!accessToken) {
    throw new Error("Sign in as coach before using AI workout analysis.");
  }

  const functionUrl = `${coachConfig.url.replace(/\/$/, "")}/functions/v1/analyze-workout`;
  const response = await fetchWithTimeout(functionUrl, {
    method: "POST",
    headers: {
      "Authorization": `Bearer ${accessToken}`,
      "Content-Type": "application/json",
      "apikey": coachConfig.anonKey
    },
    body: JSON.stringify(body)
  }, timeoutMs);
  const payload = await response.json().catch(() => ({}));

  if (!response.ok) {
    throw new Error(payload?.error || "AI workout analysis is unavailable right now.");
  }

  return payload;
}

async function runWorkoutAnalysis() {
  const program = selectedProgram();
  const email = normalizeEmail(program?.client_email);
  const logs = workoutLogsForAnalysis();

  if (!coachSupabase || !email || logs.length === 0 || isWorkoutAnalysisLoading) {
    renderWorkoutAnalysisPanel();
    return;
  }

  isWorkoutAnalysisLoading = true;
  workoutAnalysisStatus("Analyzing recent workout logs...");
  renderWorkoutAnalysisPanel();

  try {
    const data = await invokeWorkoutAnalysisFunction({
      action: "analyze",
      client_email: email,
      client_name: program?.client_name || "",
      program_title: program?.program_title || "",
      logs
    }, 45000);

    workoutAnalysis = data?.analysis || null;
    const usageCount = data?.usage_count || workoutAnalysis?.usage_count;
    const usageLimit = data?.usage_limit || workoutAnalysis?.usage_limit;
    const usageLabel = usageCount && usageLimit ? ` ${usageCount}/${usageLimit} analyses used this month.` : "";
    workoutAnalysisStatus(`Workout analysis saved.${usageLabel}`);
  } catch (error) {
    workoutAnalysisStatus(error?.message || "Could not analyze workouts right now.");
  } finally {
    isWorkoutAnalysisLoading = false;
    renderWorkoutAnalysisPanel();
  }
}

function coachWorkoutHistorySessionKey(record = {}) {
  const sessionId = String(record.session_id || record.workout_session_id || "").trim().toLowerCase();
  if (sessionId) return `session:${sessionId}`;
  return `legacy:${String(record.entry_date || "").trim()}::${String(record.workout_title || "Workout").trim().toLowerCase()}`;
}

function configureCoachAppleWorkouts(email) {
  window.FWBAppleWorkout?.configure({
    supabaseClient: coachSupabase,
    clientEmail: normalizeEmail(email),
    readOnly: true,
    getWorkouts: () => [],
    onSaved: () => {
      renderTrainingLogs();
      renderSelectedClientTrainingLogs();
    }
  });
  window.FWBAppleWorkout?.attach();
}

function renderTrainingLogs() {
  window.FWBCoachWorkoutCorrections?.setRecords(trainingLogs);
  const history = document.getElementById("training-log-history");

  if (!history) {
    return;
  }

  const filteredLogs = trainingLogs.filter((log) => {
    const matchesDate = !trainingLogDateFilter || String(log.entry_date || "") === trainingLogDateFilter;

    return matchesDate && trainingLogMatchesSearch(log, trainingLogSearchFilter);
  });

  if (filteredLogs.length === 0) {
    history.innerHTML = trainingLogDateFilter || trainingLogSearchFilter
      ? '<p class="empty-state">No workout logs match that search.</p>'
      : '<p class="empty-state">No weights logged yet.</p>';
    return;
  }

  const workoutGroups = new Map();

  filteredLogs.forEach((log) => {
    const workoutKey = coachWorkoutHistorySessionKey(log);
    const exerciseCode = String(log.exercise_code || "");
    const supersetMatch = exerciseCode.match(/^([A-Za-z]+)/);
    const supersetKey = exerciseCode === warmupExerciseCode
      ? "WARMUP"
      : exerciseCode === cardioExerciseCode
        ? "CARDIO"
        : supersetMatch ? supersetMatch[1].toUpperCase() : "OTHER";

    if (!workoutGroups.has(workoutKey)) {
      workoutGroups.set(workoutKey, {
        history_key: workoutKey,
        entry_date: log.entry_date || "",
        workout_title: log.workout_title || "Workout",
        supersets: new Map()
      });
    }

    const workoutGroup = workoutGroups.get(workoutKey);

    if (!workoutGroup.supersets.has(supersetKey)) {
      workoutGroup.supersets.set(supersetKey, {
        key: supersetKey,
        exercises: new Map()
      });
    }

    const supersetGroup = workoutGroup.supersets.get(supersetKey);
    const exerciseKey = [
      log.exercise_code || "",
      log.exercise_name || ""
    ].join("::");

    if (!supersetGroup.exercises.has(exerciseKey)) {
      supersetGroup.exercises.set(exerciseKey, {
        exercise_code: log.exercise_code || "",
        exercise_name: log.exercise_name || "",
        sets: []
      });
    }

    supersetGroup.exercises.get(exerciseKey).sets.push({
      id: log.id,
      set_number: log.set_number,
      set_type: log.set_type,
      weight_used: log.weight_used,
      reps: log.reps,
      notes: log.notes
    });
  });

  const workoutSections = Array.from(workoutGroups.values()).sort((a, b) => {
    const left = `${b.entry_date} ${b.workout_title}`;
    const right = `${a.entry_date} ${a.workout_title}`;
    return left.localeCompare(right);
  });

  history.innerHTML = workoutSections.map((workout) => {
    const supersets = Array.from(workout.supersets.values()).sort((a, b) => a.key.localeCompare(b.key));

    return `
      <section class="training-log-workout-group">
        <div class="training-log-workout-heading">
          <strong>${escapeHtml(formatAdminDate(workout.entry_date))}</strong>
          <span>${escapeHtml(workout.workout_title)}</span>
        </div>
        ${window.FWBAppleWorkout?.markup(workout.history_key) || ""}
        <div class="training-log-superset-list">
          ${supersets.map((superset) => {
            const exercises = Array.from(superset.exercises.values()).sort((a, b) => {
              const left = `${a.exercise_code} ${a.exercise_name}`;
              const right = `${b.exercise_code} ${b.exercise_name}`;
              return left.localeCompare(right);
            });

            return `
              <section class="training-log-superset-group">
                <div class="training-log-superset-heading">${escapeHtml(
                  superset.key === "WARMUP"
                    ? "Warm up"
                    : superset.key === "CARDIO"
                      ? "Cardio"
                      : superset.key === "OTHER" ? "Other" : `Superset ${superset.key}`
                )}</div>
                <div class="training-log-exercise-list">
                  ${exercises.map((entry) => {
                    const noteSummary = exerciseNoteSummary(entry.sets);
                    const setSummary = entry.exercise_code === warmupExerciseCode
                      ? entry.sets
                        .sort((a, b) => Number(a.set_number || 0) - Number(b.set_number || 0))
                        .map((set) => warmupDisplay(set))
                        .filter(Boolean)
                        .join("  |  ")
                      : entry.exercise_code === cardioExerciseCode
                      ? entry.sets
                        .sort((a, b) => Number(a.set_number || 0) - Number(b.set_number || 0))
                        .map((set) => cardioDisplay(set))
                        .filter(Boolean)
                        .join("  |  ")
                      : entry.sets
                      .sort((a, b) => {
                        if (isWarmUpWorkoutSet(a) !== isWarmUpWorkoutSet(b)) {
                          return isWarmUpWorkoutSet(a) ? -1 : 1;
                        }
                        return Number(a.set_number || 0) - Number(b.set_number || 0);
                      })
                      .map((set) => {
                        const parts = [];

                        if (set.set_number) {
                          parts.push(workoutSetLabel(set));
                        }

                        if (set.weight_used !== null && set.weight_used !== undefined && set.weight_used !== "") {
                          parts.push(`${set.weight_used} lb${set.reps ? ` x ${set.reps}` : ""}`);
                        } else if (set.reps) {
                          parts.push(`${set.reps} reps`);
                        }

                        return parts.join(": ");
                      })
                      .filter(Boolean)
                      .join("  |  ");

                    return `
                      <article class="training-log-row training-log-row-compact training-log-row-nested">
                        <div class="training-log-row-main">
                          <span>${escapeHtml(
                            entry.exercise_code === warmupExerciseCode || entry.exercise_code === cardioExerciseCode
                              ? entry.exercise_name
                              : `${entry.exercise_code} ${entry.exercise_name}`
                          )}</span>
                          <em>${escapeHtml(setSummary || "Sets saved")}</em>
                          <div class="training-log-corrections">${window.FWBCoachWorkoutCorrections?.buttonsForSets(entry.sets) || ""}</div>
                          ${noteSummary ? `<small class="training-log-notes"><strong>Notes:</strong> ${escapeHtml(noteSummary)}</small>` : ""}
                        </div>
                      </article>
                    `;
                  }).join("")}
                </div>
              </section>
            `;
          }).join("")}
        </div>
      </section>
    `;
  }).join("");
}

function handleCoachWorkoutWeightCorrections() {
  window.FWBCoachWorkoutCorrections?.configure({
    client: coachSupabase,
    getEmail: () => selectedProgram()?.client_email,
    onSaved: async (row) => {
      await loadTrainingLogsForEmail(row.client_email);
      const status = document.getElementById("coach-weight-correction-status");
      if (status) status.textContent = "Weight corrected. Refresh the client’s workout history or progress to see the updated personal best.";
    }
  });
}

function handleTrainingLogDateFilter() {
  const input = document.getElementById("training-log-date-filter");
  const searchInput = document.getElementById("training-log-search-filter");
  const clearButton = document.getElementById("clear-training-log-date-filter");

  if (!input || !searchInput || !clearButton) {
    return;
  }

  input.addEventListener("input", () => {
    trainingLogDateFilter = input.value || "";
    renderTrainingLogs();
  });

  searchInput.addEventListener("input", () => {
    trainingLogSearchFilter = searchInput.value || "";
    renderTrainingLogs();
  });

  clearButton.addEventListener("click", () => {
    trainingLogDateFilter = "";
    trainingLogSearchFilter = "";
    input.value = "";
    searchInput.value = "";
    renderTrainingLogs();
  });
}

function handleWorkoutAnalysis() {
  const button = document.getElementById("analyze-workout-button");

  if (!button) {
    return;
  }

  button.addEventListener("click", runWorkoutAnalysis);
  renderWorkoutAnalysisPanel();
}

async function loadTrainingLogsForEmail(email) {
  const loadVersion = ++coachTrainingLogLoadVersion;
  configureCoachAppleWorkouts(email);
  if (!coachSupabase || !email) {
    trainingLogs = [];
    workoutAnalysis = null;
    workoutAnalysisStatus("Choose a client to analyze workout logs.");
    renderTrainingLogs();
    renderWorkoutAnalysisPanel();
    renderSelectedClientTrainingLogs();
    return;
  }

  const normalizedEmail = normalizeEmail(email);
  trainingLogs = [];
  renderTrainingLogs();
  renderSelectedClientTrainingLogs();
  trainingLogStatus("Loading weights...");
  workoutAnalysis = null;
  workoutAnalysisStatus("Loading workout logs...");
  renderWorkoutAnalysisPanel();

  try {
    const [{ data, error }] = await withRequestTimeout(
      Promise.all([window.FWBCoachWorkoutCorrections.loadHistory(coachSupabase, normalizedEmail)
        .then((data) => ({ data, error: null })),
        Promise.resolve(window.FWBAppleWorkout?.load()).catch(() => null)
      ]),
      "Could not load weights right now. Please refresh and try again."
    );

    if (loadVersion !== coachTrainingLogLoadVersion) return;

    if (error) {
      trainingLogs = [];
      renderTrainingLogs();
      trainingLogStatus("Could not load weights. Please refresh and try again.");
      workoutAnalysisStatus("Load workout logs first, then run an analysis.");
      renderWorkoutAnalysisPanel();
      renderSelectedClientTrainingLogs();
      return;
    }

    trainingLogs = data || [];
    renderTrainingLogs();
    if (activeAdminTab === "logs") {
      await loadLatestWorkoutAnalysisForEmail(normalizedEmail);
    } else {
      workoutAnalysisStatus("Ready to analyze this client's recent workout logs.");
      renderWorkoutAnalysisPanel();
    }
    renderSelectedClientTrainingLogs();
  } catch (error) {
    if (loadVersion !== coachTrainingLogLoadVersion) return;
    trainingLogs = [];
    renderTrainingLogs();
    trainingLogStatus(error?.message || "Could not load weights. Please refresh and try again.");
    workoutAnalysisStatus("Could not load workout logs for AI analysis.");
    renderWorkoutAnalysisPanel();
    renderSelectedClientTrainingLogs();
  }
}

function programsForEmail(email) {
  const normalizedEmail = normalizeEmail(email);

  if (!normalizedEmail) {
    return [];
  }

  return programs
    .filter((program) => normalizeEmail(program.client_email) === normalizedEmail)
    .sort((a, b) => {
      if (a.active !== b.active) {
        return a.active ? -1 : 1;
      }

      return String(b.updated_at || b.created_at || "").localeCompare(String(a.updated_at || a.created_at || ""));
    });
}

function clientNameForEmail(email) {
  const history = programsForEmail(email);
  const current = history.find((program) => program.active !== false && program.client_archived !== true);

  return current?.client_name || history[0]?.client_name || email || "Client";
}

function formatAdminDate(value) {
  if (!value) {
    return "No date";
  }

  const parsed = new Date(`${value}T12:00:00`);

  if (Number.isNaN(parsed.getTime())) {
    return String(value);
  }

  return parsed.toLocaleDateString(undefined, {
    month: "short",
    day: "numeric",
    year: "numeric"
  });
}

function formatAdminTime(value) {
  if (!value) {
    return "";
  }

  const parsed = new Date(value);

  if (Number.isNaN(parsed.getTime())) {
    return "";
  }

  return parsed.toLocaleTimeString([], {
    hour: "numeric",
    minute: "2-digit"
  });
}

function summarizeTrainingLogs(logs = []) {
  const grouped = new Map();

  logs.forEach((log) => {
    const clientEmail = normalizeEmail(log.client_email);
    const historyKey = coachWorkoutHistorySessionKey(log);
    const key = `${clientEmail}::${historyKey}`;
    const lastUpdated = String(log.updated_at || log.created_at || "");

    if (!grouped.has(key)) {
      grouped.set(key, {
        history_key: historyKey,
        source_log_id: log.id,
        session_id: log.session_id,
        workout_session_id: log.workout_session_id,
        client_email: clientEmail,
        entry_date: log.entry_date || "",
        workout_title: log.workout_title || "Workout",
        completed_at: String(log.completed_at || ""),
        last_updated: lastUpdated,
        exercise_codes: new Set(),
        set_count: 0
      });
    }

    const entry = grouped.get(key);
    const completedAt = String(log.completed_at || "");

    entry.exercise_codes.add(`${log.exercise_code || ""}:${log.exercise_name || ""}`);
    entry.set_count += 1;

    if (lastUpdated && String(entry.last_updated || "") < lastUpdated) {
      entry.last_updated = lastUpdated;
    }

    if (completedAt && String(entry.completed_at || "") < completedAt) {
      entry.completed_at = completedAt;
    }
  });

  return Array.from(grouped.values())
    .map((entry) => ({
      ...entry,
      exercise_count: entry.exercise_codes.size
    }))
    .sort((a, b) => String(b.completed_at || b.last_updated || b.entry_date || "").localeCompare(String(a.completed_at || a.last_updated || a.entry_date || "")));
}

function isoDateFromLocalDate(date = new Date()) {
  return [
    date.getFullYear(),
    String(date.getMonth() + 1).padStart(2, "0"),
    String(date.getDate()).padStart(2, "0")
  ].join("-");
}

function dateFromIsoDate(value) {
  const normalized = normalizeSessionDate(value);

  if (!normalized) {
    return null;
  }

  const [year, month, day] = normalized.split("-").map(Number);
  const date = new Date(Date.UTC(year, month - 1, day));

  return Number.isNaN(date.getTime()) ? null : date;
}

function daysSinceIsoDate(value, today = isoDateFromLocalDate()) {
  const date = dateFromIsoDate(value);
  const currentDate = dateFromIsoDate(today);

  if (!date || !currentDate) {
    return null;
  }

  return Math.floor((currentDate.getTime() - date.getTime()) / 86400000);
}

function latestWorkoutByClient(logs = recentTrainingLogs) {
  const latestByEmail = new Map();

  summarizeTrainingLogs(logs).filter((workout) => workout.completed_at).forEach((workout) => {
    const email = normalizeEmail(workout.client_email);

    if (email && !latestByEmail.has(email)) {
      latestByEmail.set(email, workout);
    }
  });

  return latestByEmail;
}

function coachHomeSessionAlerts() {
  return activeClientPrograms()
    .map((program) => {
      const used = normalizeSessionCount(program.session_count_used);
      const total = normalizeSessionCount(program.session_count_total);

      return {
        program,
        used,
        total,
        remaining: Math.max(0, total - used)
      };
    })
    .filter((entry) => entry.total > 0 && entry.remaining <= 3)
    .sort((a, b) => a.remaining - b.remaining || String(a.program.client_name).localeCompare(String(b.program.client_name)));
}

function coachHomeInactiveClients(latestByEmail = latestWorkoutByClient()) {
  return activeClientPrograms()
    .map((program) => {
      const workout = latestByEmail.get(normalizeEmail(program.client_email));
      const daysSince = workout ? daysSinceIsoDate(workout.entry_date) : null;

      return { program, workout, daysSince };
    })
    .filter((entry) => !entry.workout || entry.daysSince === null || entry.daysSince >= 14)
    .sort((a, b) => {
      if (!a.workout && b.workout) return -1;
      if (a.workout && !b.workout) return 1;
      return Number(b.daysSince || 0) - Number(a.daysSince || 0);
    });
}

async function loadCoachSpotterSummary() {
  const workspace = document.getElementById("coach-admin-workspace");
  const summary = workspace?.querySelector("[data-coach-spotter-summary]");
  if (!coachSupabase || workspace?.hidden || !summary || summary.hidden || summary.getAttribute("aria-busy") === "true") return;

  const photoShortcut = workspace.querySelector("[data-coach-home-photo-approvals]");
  const photoCount = photoShortcut?.querySelector("[data-spotter-count]");
  const metrics = [...summary.querySelectorAll("[data-spotter-count]"), ...(photoCount ? [photoCount] : [])];
  const status = summary.querySelector("[data-spotter-summary-status]");
  summary.setAttribute("aria-busy", "true");
  status.hidden = true;

  try {
    const { data, error } = await coachSupabase.rpc("gruntr_admin_spotter_summary");
    if (error?.code === "42501") {
      summary.hidden = true;
      if (photoShortcut) photoShortcut.hidden = true;
      return;
    }
    const values = metrics.map((metric) => data?.[metric.dataset.spotterCount]);
    if (error || !values.every((value) => Number.isSafeInteger(value) && value >= 0)) {
      throw new Error("Spotter summary unavailable");
    }
    metrics.forEach((metric, index) => { metric.textContent = values[index].toLocaleString(); });
    if (photoShortcut) photoShortcut.hidden = data.pending_photos === 0;
  } catch {
    if (photoShortcut) photoShortcut.hidden = true;
    for (const metric of metrics) metric.textContent = "—";
    status.textContent = "Spotter summary is unavailable.";
    status.hidden = false;
  } finally {
    summary.removeAttribute("aria-busy");
  }
}

function renderCoachHome() {
  const activeClients = activeClientPrograms();
  const pendingMembershipRequests = activeClients.filter((program) =>
    program.account_type !== "beta_tester" &&
    ["personal_training", "online_training"].includes(program.membership_requested_type) &&
    program.membership_requested_type !== program.membership_type);
  const latestByEmail = latestWorkoutByClient();
  const sessionAlerts = coachHomeSessionAlerts();
  const inactiveClients = coachHomeInactiveClients(latestByEmail);
  const recentSevenDayCount = summarizeTrainingLogs(recentTrainingLogs)
    .filter((workout) => workout.completed_at)
    .filter((workout) => {
      const daysSince = daysSinceIsoDate(workout.entry_date);
      return daysSince !== null && daysSince >= 0 && daysSince < 7;
    }).length;
  const attentionEmails = new Set([
    ...sessionAlerts.map((entry) => normalizeEmail(entry.program.client_email)),
    ...inactiveClients.map((entry) => normalizeEmail(entry.program.client_email)),
    ...pendingMembershipRequests.map((program) => normalizeEmail(program.client_email))
  ]);
  const setText = (id, value) => {
    const node = document.getElementById(id);
    if (node) node.textContent = String(value);
  };

  setText("coach-home-active-clients", activeClients.length);
  setText("coach-home-recent-workouts", recentSevenDayCount);
  renderCoachAlexSummary();
  setText("coach-home-needs-attention", attentionEmails.size);

  renderCoachHomeDoNext({ sessionAlerts, inactiveClients, pendingMembershipRequests });

  const membershipList = document.getElementById("coach-home-membership-requests");
  if (membershipList) {
    membershipList.innerHTML = pendingMembershipRequests.length
      ? pendingMembershipRequests.map((program) => `
          <article class="coach-home-list-row">
            <div class="coach-home-row-copy">
              <strong>${escapeHtml(program.client_name || program.client_email)}</strong>
              <span>Requests ${program.membership_requested_type === "personal_training" ? "Personal training" : "Online training"}</span>
            </div>
            <button class="coach-home-row-action" type="button" data-coach-home-open-membership="${escapeHtml(normalizeEmail(program.client_email))}">Review</button>
          </article>
        `).join("")
      : '<p class="empty-state">No membership requests are waiting.</p>';
  }

  const sheetList = document.getElementById("coach-home-sheet-list");

  if (sheetList) {
    const sheetPrograms = activeClients
      .filter((program) => trustedSheetUrl(program.sheet_url))
      .sort((a, b) => {
        const priority = (program) => /alex|b2|master|fitness/i.test(`${program.client_name || ""} ${program.program_title || ""}`) ? 0 : 1;
        return priority(a) - priority(b) || String(a.client_name).localeCompare(String(b.client_name));
      });

    sheetList.innerHTML = sheetPrograms.length > 0
      ? sheetPrograms.slice(0, 6).map((program) => {
          const summary = sessionSummaryFromProgram(program);
          const latestDate = summary.recentDates.slice().sort().at(-1);

          return `
            <article class="coach-home-sheet-card">
              <div>
                <span>${escapeHtml(program.program_title || "Master session")}</span>
                <strong>${escapeHtml(program.client_name || program.client_email || "Client")}</strong>
                <small>${summary.countDisplay === "--" ? "Session count not set" : `${summary.countDisplay} sessions`}${latestDate ? ` · Last ${escapeHtml(formatSessionDate(latestDate))}` : ""}</small>
              </div>
              <a href="${escapeHtml(trustedSheetUrl(program.sheet_url))}" target="_blank" rel="noopener noreferrer">Open Google Sheet</a>
            </article>
          `;
        }).join("")
      : '<p class="empty-state">Add a Google Sheet link in a client’s Sessions tab to see it here.</p>';
  }

  const alertList = document.getElementById("coach-home-session-alert-list");

  if (alertList) {
    alertList.innerHTML = sessionAlerts.length > 0
      ? sessionAlerts.slice(0, 8).map(({ program, used, total, remaining }) => `
          <article class="coach-home-list-row">
            <span class="coach-home-status-badge ${remaining === 0 ? "is-out" : "is-low"}">${remaining === 0 ? "Out" : `${remaining} left`}</span>
            <div class="coach-home-row-copy">
              <strong>${escapeHtml(program.client_name || program.client_email || "Client")}</strong>
              <span>${used} used of ${total} sessions</span>
            </div>
            <button class="coach-home-row-action" type="button" data-coach-home-open-sessions="${escapeHtml(normalizeEmail(program.client_email))}">Sessions</button>
          </article>
        `).join("")
      : '<p class="empty-state">No session packages are low or empty.</p>';
  }

  const inactiveList = document.getElementById("coach-home-inactive-list");

  if (inactiveList) {
    inactiveList.innerHTML = inactiveClients.length > 0
      ? inactiveClients.slice(0, 8).map(({ program, workout, daysSince }) => `
          <article class="coach-home-list-row">
            <span class="coach-home-status-badge is-inactive">${workout ? `${daysSince} days` : "No logs"}</span>
            <div class="coach-home-row-copy">
              <strong>${escapeHtml(program.client_name || program.client_email || "Client")}</strong>
              <span>${workout ? `Last trained ${escapeHtml(formatAdminDate(workout.entry_date))}` : "No saved workout yet"}</span>
            </div>
            <button class="coach-home-row-action" type="button" data-coach-home-open-logs="${escapeHtml(normalizeEmail(program.client_email))}">Training logs</button>
          </article>
        `).join("")
      : '<p class="empty-state">Every active client has logged a workout in the last 14 days.</p>';
  }
}

// One prioritized list of what the coach should act on next.
function coachHomeDoNextItems({ sessionAlerts = [], inactiveClients = [], pendingMembershipRequests = [] } = {}) {
  const items = [];
  const seen = new Set();
  const add = (program, item) => {
    const email = normalizeEmail(program?.client_email);
    const key = `${item.kind}:${email}`;
    if (!email || seen.has(key)) return;
    seen.add(key);
    items.push({ ...item, email, name: program.client_name || program.client_email || "Client" });
  };

  sessionAlerts
    .filter((entry) => entry.remaining === 0)
    .forEach(({ program, total }) => add(program, {
      kind: "sessions", priority: 0, badge: "Out", tone: "is-out",
      detail: `All ${total} sessions used`, action: "Renew package", attr: "data-coach-home-open-sessions"
    }));
  sessionAlerts
    .filter((entry) => entry.remaining > 0)
    .forEach(({ program, remaining, total }) => add(program, {
      kind: "sessions", priority: 1, badge: `${remaining} left`, tone: "is-low",
      detail: `${remaining} of ${total} sessions left`, action: "Sessions", attr: "data-coach-home-open-sessions"
    }));
  pendingMembershipRequests.forEach((program) => add(program, {
    kind: "membership", priority: 2, badge: "Membership", tone: "is-low",
    detail: `Picked ${program.membership_requested_type === "personal_training" ? "Personal training" : "Online training"}`,
    action: "Confirm", attr: "data-coach-home-open-membership"
  }));
  inactiveClients.forEach(({ program, workout, daysSince }) => add(program, {
    kind: "inactive", priority: 3, badge: workout ? `${daysSince} days` : "No logs", tone: "is-inactive",
    detail: workout ? `No workout since ${formatAdminDate(workout.entry_date)}` : "No saved workout yet",
    action: "Training logs", attr: "data-coach-home-open-logs"
  }));

  return items.sort((a, b) => a.priority - b.priority);
}

function renderCoachHomeDoNext(sources) {
  const list = document.getElementById("coach-home-do-next-list");
  if (!list) return;
  const items = coachHomeDoNextItems(sources);
  const count = document.getElementById("coach-home-do-next-count");
  if (count) count.textContent = items.length ? `${items.length} item${items.length === 1 ? "" : "s"}` : "";

  list.innerHTML = items.length
    ? items.slice(0, 8).map((item) => `
        <article class="coach-home-list-row">
          <span class="coach-home-status-badge ${item.tone}">${escapeHtml(item.badge)}</span>
          <div class="coach-home-row-copy">
            <strong>${escapeHtml(item.name)}</strong>
            <span>${escapeHtml(item.detail)}</span>
          </div>
          <button class="coach-home-row-action" type="button" ${item.attr}="${escapeHtml(item.email)}">${escapeHtml(item.action)}</button>
        </article>
      `).join("") + (items.length > 8
        ? `<button class="coach-home-row-action coach-home-do-next-more" type="button" data-coach-home-shortcut="attention">See all ${items.length}</button>`
        : "")
    : '<p class="empty-state">You’re all caught up. No sessions, memberships or inactive clients need you right now.</p>';
}

function renderTrainingLogSummaryList(targetId, logs = [], options = {}) {
  const history = document.getElementById(targetId);

  if (!history) {
    return;
  }

  if (logs.length === 0) {
    history.innerHTML = `<p class="empty-state">${options.emptyMessage || "No workout logs yet."}</p>`;
    return;
  }

  const summaries = summarizeTrainingLogs(logs);
  const showClient = options.showClient !== false;

  history.innerHTML = summaries.map((entry) => `
    <article class="training-log-summary-row">
      <div class="training-log-summary-date">
        <strong>${escapeHtml(formatAdminDate(entry.entry_date))}</strong>
        <span>${escapeHtml(showClient ? clientNameForEmail(entry.client_email) : "Saved workout")}</span>
      </div>
      <div class="training-log-summary-body">
        <span>${escapeHtml(entry.workout_title || "Workout")}</span>
        <small>${entry.exercise_count} exercise${entry.exercise_count === 1 ? "" : "s"} · ${entry.set_count} sets logged</small>
        ${!showClient ? window.FWBAppleWorkout?.markup(entry.history_key) || "" : ""}
      </div>
      <em>${escapeHtml(formatAdminTime(entry.last_updated) || "Saved")}</em>
    </article>
  `).join("");
}

function renderClientOverview() {
  const panel = document.getElementById("coach-client-overview");
  if (!panel) return;
  const program = selectedProgram();
  const email = normalizeEmail(program?.client_email);
  const set = (key, value) => {
    const node = panel.querySelector(`[data-client-overview="${key}"]`);
    if (node) node.textContent = value;
  };

  const sessions = sessionSummaryFromProgram(program || {});
  set("sessions-left", sessions.total > 0 ? String(Math.max(sessions.total - sessions.used, 0)) : "—");
  set("sessions-detail", sessions.total > 0 ? `${sessions.used} of ${sessions.total} used` : "No package set");

  const workouts = email ? summarizeTrainingLogs(trainingLogs) : [];
  const recentCount = workouts.filter((workout) => {
    const daysSince = daysSinceIsoDate(workout.entry_date);
    return daysSince !== null && daysSince >= 0 && daysSince < 30;
  }).length;
  set("workouts-30", email ? String(recentCount) : "—");
  set("last-workout", workouts[0] ? `Last: ${formatAdminDate(workouts[0].entry_date)}` : "No saved workouts yet");
  set("starting-weight", program?.starting_weight ? String(program.starting_weight) : "—");

  set("block-title", program?.program_title || "No program yet");
  set("block-meta", [program?.fitness_goal && `Goal: ${program.fitness_goal}`, program?.focus_target && `Focus: ${program.focus_target}`]
    .filter(Boolean).join(" · "));
  set("note-title", program?.coach_note_title || "");
  set("note-body", program?.coach_note_body || "No coach notes yet.");

  const recentKeys = new Set(workouts.slice(0, 3).map((workout) => workout.history_key));
  renderTrainingLogSummaryList("coach-client-overview-workouts",
    email ? trainingLogs.filter((log) => recentKeys.has(coachWorkoutHistorySessionKey(log))) : [], {
      showClient: false,
      emptyMessage: email ? "No saved workouts for this client yet." : "Choose a client to see recent workouts."
    });
}

function renderSelectedClientTrainingLogs() {
  renderClientOverview();
  const program = selectedProgram();
  const email = normalizeEmail(program?.client_email);

  renderTrainingLogSummaryList("progress-training-log-history", email ? trainingLogs : [], {
    showClient: false,
    emptyMessage: email
      ? "No saved workouts for this client yet."
      : "Choose a client to view saved workouts."
  });
}

function foodLogNumberLabel(value, suffix = "") {
  const number = Number(value);

  if (!Number.isFinite(number)) {
    return "--";
  }

  return `${Math.round(number * 10) / 10}${suffix}`;
}

function foodLogTotals(logs) {
  return logs.reduce((totals, log) => {
    totals.calories += Number(log.calories || 0);
    totals.protein += Number(log.protein || 0);
    totals.carbs += Number(log.carbs || 0);
    totals.fat += Number(log.fat || 0);
    return totals;
  }, {
    calories: 0,
    protein: 0,
    carbs: 0,
    fat: 0
  });
}

function renderCoachFoodLogs() {
  const summary = document.getElementById("coach-food-summary");
  const list = document.getElementById("coach-food-log-list");
  const program = selectedProgram();
  const email = normalizeEmail(program?.client_email);

  if (!summary || !list) {
    return;
  }

  if (!email) {
    summary.innerHTML = "";
    list.innerHTML = '<p class="empty-state">Choose a client to view food entries.</p>';
    return;
  }

  if (!foodLogs.length) {
    summary.innerHTML = "";
    list.innerHTML = '<p class="empty-state">No food entries for this client yet.</p>';
    return;
  }

  const latestDate = foodLogs[0]?.entry_date || "";
  const latestLogs = foodLogs.filter((log) => String(log.entry_date || "") === String(latestDate));
  const totals = foodLogTotals(latestLogs);

  summary.innerHTML = `
    <article class="food-log-summary-card">
      <span>${escapeHtml(formatAdminDate(latestDate))}</span>
      <strong>${escapeHtml(foodLogNumberLabel(totals.calories))}</strong>
      <small>calories</small>
    </article>
    <article class="food-log-summary-card">
      <span>Protein</span>
      <strong>${escapeHtml(foodLogNumberLabel(totals.protein, "g"))}</strong>
    </article>
    <article class="food-log-summary-card">
      <span>Carbs</span>
      <strong>${escapeHtml(foodLogNumberLabel(totals.carbs, "g"))}</strong>
    </article>
    <article class="food-log-summary-card">
      <span>Fat</span>
      <strong>${escapeHtml(foodLogNumberLabel(totals.fat, "g"))}</strong>
    </article>
  `;

  const grouped = foodLogs.reduce((groups, log) => {
    const date = log.entry_date || "";

    if (!groups.has(date)) {
      groups.set(date, []);
    }

    groups.get(date).push(log);
    return groups;
  }, new Map());

  list.innerHTML = Array.from(grouped.entries()).slice(0, 7).map(([date, logs]) => {
    const dateTotals = foodLogTotals(logs);

    return `
      <section class="food-log-day">
        <div class="food-log-day-heading">
          <strong>${escapeHtml(formatAdminDate(date))}</strong>
          <span>${escapeHtml(foodLogNumberLabel(dateTotals.calories))} calories</span>
        </div>
        ${logs.map((log) => `
          <article class="food-log-row">
            <div class="food-log-row-main">
              <strong>${escapeHtml(log.food_name || "Food")}</strong>
              <em>${escapeHtml([log.meal, log.serving].filter(Boolean).join(" · "))}</em>
              <div class="food-log-macros">
                <span>${escapeHtml(foodLogNumberLabel(log.calories))} cal</span>
                <span>${escapeHtml(foodLogNumberLabel(log.protein, "g"))} protein</span>
                <span>${escapeHtml(foodLogNumberLabel(log.carbs, "g"))} carbs</span>
                <span>${escapeHtml(foodLogNumberLabel(log.fat, "g"))} fat</span>
              </div>
              ${log.notes ? `<small>${escapeHtml(log.notes)}</small>` : ""}
            </div>
          </article>
        `).join("")}
      </section>
    `;
  }).join("");
}

async function loadFoodLogsForEmail(email) {
  if (!coachSupabase || !email) {
    foodLogs = [];
    renderCoachFoodLogs();
    return;
  }

  try {
    const { data, error } = await withRequestTimeout(
      coachSupabase
        .from("client_food_logs")
        .select("*")
        .ilike("client_email", normalizeEmail(email))
        .order("entry_date", { ascending: false })
        .order("created_at", { ascending: false })
        .limit(200),
      "Could not load food entries right now. Please refresh and try again."
    );

    if (error) {
      foodLogs = [];
      renderCoachFoodLogs();
      return;
    }

    foodLogs = data || [];
    renderCoachFoodLogs();
  } catch (error) {
    foodLogs = [];
    renderCoachFoodLogs();
  }
}

async function loadRecentTrainingLogs() {
  if (!coachSupabase) {
    recentTrainingLogs = [];
    renderCoachHome();
    updateCoachActivityWorkouts();
    return;
  }

  const { data, error } = await coachSupabase
    .from("client_workout_logs")
    .select("id, client_email, session_id, workout_session_id, entry_date, workout_title, exercise_code, exercise_name, set_number, completed_at, updated_at, created_at")
    .not("completed_at", "is", null)
    .order("completed_at", { ascending: false })
    .order("entry_date", { ascending: false })
    .limit(1000);

  if (error) {
    recentTrainingLogs = [];
    renderCoachHome();
    updateCoachActivityWorkouts();
    return;
  }

  recentTrainingLogs = data || [];
  renderCoachHome();
  updateCoachActivityWorkouts();
}

function programHistoryLabel(program) {
  if (program.client_archived) {
    return program.active === false ? "Archived client · old program" : "Archived client";
  }

  return program.active === false ? "Old program" : "Current program";
}

function renderProgramHistory(email = "") {
  const list = document.getElementById("program-history-list");

  if (!list) {
    return;
  }

  const historyPrograms = programsForEmail(email);

  if (historyPrograms.length === 0) {
    list.innerHTML = '<p class="empty-state">Save this client first to build program history.</p>';
    programHistoryStatus("Save old training blocks for reference.");
    return;
  }

  programHistoryStatus(`${historyPrograms.length} program${historyPrograms.length === 1 ? "" : "s"} saved for this client.`);
  list.innerHTML = historyPrograms.map((program) => `
    <article class="program-history-row${program.id === selectedProgramId ? " is-selected" : ""}">
      <div class="program-history-summary">
        <strong>${program.program_title || "Client Program"}</strong>
        <span>${programHistoryLabel(program)} · ${program.updated_at ? new Date(program.updated_at).toLocaleDateString() : "No date"}</span>
      </div>
      <div class="program-history-actions">
        <button class="button button-ghost" type="button" data-program-history-view="${program.id}">View</button>
        <button class="button button-ghost" type="button" data-program-history-copy="${program.id}">Copy to client</button>
        <button class="button button-ghost" type="button" data-program-history-restore="${program.id}"${program.active !== false && !program.client_archived ? " disabled" : ""}>Restore</button>
        <button class="button button-ghost danger-button" type="button" data-program-history-delete="${program.id}">Delete</button>
      </div>
    </article>
  `).join("");
}

function renderClientList() {
  const input = document.getElementById("client-search-input");
  const archiveButton = document.getElementById("archive-client-button");
  const archivedButton = document.getElementById("archived-clients-button");
  const deleteArchivedButton = document.getElementById("delete-archived-client-button");
  const currentProgram = selectedProgram();

  renderCoachHome();

  if (!input) {
    return;
  }

  if (archiveButton) {
    archiveButton.disabled = !selectedProgramId;
    archiveButton.textContent = currentProgram?.client_archived === true ? "Restore" : "Archive";
    archiveButton.hidden = showingArchivedClients && !selectedProgramId;
  }

  if (archivedButton) {
    archivedButton.textContent = showingArchivedClients ? "Active clients" : "Archived clients";
    archivedButton.classList.toggle("is-selected", showingArchivedClients);
    archivedButton.setAttribute("aria-pressed", String(showingArchivedClients));
  }

  if (deleteArchivedButton) {
    deleteArchivedButton.hidden = !showingArchivedClients;
    deleteArchivedButton.disabled = currentProgram?.client_archived !== true;
  }

  document.getElementById("client-search-label").textContent = showingArchivedClients ? "Archived client name" : "Client name";
  input.placeholder = showingArchivedClients ? "Search archived clients" : "Search by name or email";
  renderCoachClientWorkspace();
  renderCoachSessionCounts();
  renderClientSuggestions();
}

function renderCoachSessionCounts() {
  const counts = document.getElementById("coach-client-session-counts");
  if (!counts || counts.hidden) return;
  const clients = coachClientRosterPrograms("personal_training", activeClientPrograms());
  const rows = clients.map((program) => {
    const row = document.createElement("tr");
    const nameCell = document.createElement("th");
    nameCell.scope = "row";
    const button = document.createElement("button");
    button.type = "button";
    button.dataset.coachCountClient = program.id;
    button.textContent = program.client_name || program.client_email || "Client";
    button.setAttribute("aria-label", `Edit session count for ${button.textContent}`);
    nameCell.append(button);
    row.append(nameCell);
    const values = coachClientSessionValues(program.session_count_used, program.session_count_total);
    for (const value of [values.used, values.total, values.remaining]) {
      const cell = document.createElement("td");
      cell.textContent = value ?? "—";
      row.append(cell);
    }
    return row;
  });
  counts.querySelector("[data-coach-client-count-rows]").replaceChildren(...rows);
  counts.querySelector("[data-coach-count-empty]").hidden = rows.length > 0;
}

async function refreshCoachFwbMonthlySessions(today = coachSessionToday()) {
  const counts = document.getElementById("coach-client-session-counts");
  if (!coachSupabase || !counts || counts.hidden || document.getElementById("coach-admin-workspace")?.hidden) return;

  const request = ++coachFwbSessionRequest;
  const currentMonth = today.slice(0, 7);
  const month = coachFwbSessionMonth || currentMonth;
  const label = counts.querySelector("[data-coach-fwb-month-label]");
  const total = counts.querySelector("[data-coach-fwb-total]");
  const status = counts.querySelector("[data-coach-fwb-status]");
  const sync = counts.querySelector("[data-coach-fwb-sync]");
  label.textContent = new Intl.DateTimeFormat("en-US", {
    month: "long", year: "numeric", timeZone: "UTC"
  }).format(new Date(`${month}-01T00:00:00Z`));
  total.textContent = "—";
  status.textContent = "Completed + cancelled";
  sync.textContent = "Loading monthly total…";
  counts.querySelector('[data-coach-fwb-month="1"]').setAttribute("aria-disabled", String(month >= currentMonth));
  counts.querySelector('[data-coach-fwb-month="-1"]').setAttribute("aria-disabled", String(month <= "0001-01"));

  const { data, error } = await coachSupabase.from("coach_fwb_monthly_session_totals")
    .select("completed_count,cancelled_count,refreshed_at")
    .eq("month_start", `${month}-01`)
    .maybeSingle();
  if (request !== coachFwbSessionRequest || counts.hidden) return;
  if (error || !data) {
    sync.textContent = error ? "Could not load the monthly total" : "No sync for this month yet";
    return;
  }

  const count = data.completed_count + data.cancelled_count;
  total.textContent = `${count} ${count === 1 ? "session" : "sessions"}`;
  status.textContent = `${data.completed_count} completed · ${data.cancelled_count} cancelled`;
  const syncedOn = new Intl.DateTimeFormat("en-US", {
    month: "short", day: "numeric", year: "numeric", timeZone: "America/Los_Angeles"
  }).format(new Date(data.refreshed_at));
  sync.textContent = `Last synced ${syncedOn}`;
}

function refreshSelectedCoachSessions() {
  if (document.getElementById("coach-sessions-alex")?.hidden === false) {
    refreshCoachAlexHistory();
  } else {
    refreshCoachFwbMonthlySessions();
  }
}

function formatCoachAlexStartTime(value) {
  const match = /^(\d{2}):([0-5]\d)(?::[0-5]\d(?:\.\d+)?)?$/.exec(value || "");
  if (!match || Number(match[1]) >= 24) return "Time not recorded";
  const hour = Number(match[1]);
  return `${hour % 12 || 12}:${match[2]} ${hour < 12 ? "AM" : "PM"}`;
}

function renderCoachAlexPacks(panel, sessions) {
  const packs = new Map();
  for (const entry of sessions) {
    const pack = packs.get(entry.package_number) || [];
    pack.push(entry);
    packs.set(entry.package_number, pack);
  }
  coachAlexPacks = packs;

  const numbers = [...packs.keys()].sort((a, b) => b - a);
  if (!packs.has(coachAlexPack)) {
    coachAlexPack = numbers[0] ?? null;
    coachAlexPage = 0;
  }

  const picker = panel.querySelector("[data-coach-alex-packs]");
  const focusedPack = picker.contains(document.activeElement)
    ? Number(document.activeElement.dataset.coachAlexPack) : null;
  const buttons = numbers.map((number) => {
    const pack = packs.get(number);
    const startDate = pack.reduce((earliest, entry) =>
      entry.session_date < earliest ? entry.session_date : earliest, pack[0].session_date);
    const button = document.createElement("button");
    button.type = "button";
    button.dataset.coachAlexPack = String(number);
    const name = document.createElement("strong");
    name.textContent = `Pack ${number}`;
    const count = document.createElement("span");
    count.textContent = `${pack.length} recorded`;
    const start = document.createElement("span");
    start.textContent = "Started ";
    const date = document.createElement("time");
    date.dateTime = startDate;
    date.textContent = formatSessionDate(startDate);
    start.append(date);
    button.append(name, count, start);
    return button;
  });
  picker.replaceChildren(...buttons);
  picker.hidden = buttons.length === 0;
  renderCoachAlexHistory(panel);

  if (focusedPack !== null) {
    const button = buttons.find((control) => Number(control.dataset.coachAlexPack) === focusedPack)
      || buttons[0];
    button?.focus({ preventScroll: true });
  }
}

function renderCoachAlexHistory(panel) {
  const entries = coachAlexPacks.get(coachAlexPack) || [];
  panel.querySelector("[data-coach-alex-pack-history]").hidden = entries.length === 0;
  panel.querySelector("[data-coach-alex-pack-title]").textContent = entries.length ? `Pack ${coachAlexPack} history` : "";
  for (const button of panel.querySelectorAll("[data-coach-alex-pack]")) {
    button.setAttribute("aria-pressed", String(Number(button.dataset.coachAlexPack) === coachAlexPack));
  }
  const lastPage = Math.max(0, Math.ceil(entries.length / coachAlexHistoryPageSize) - 1);
  coachAlexPage = Math.min(lastPage, Math.max(0, coachAlexPage));
  const start = coachAlexPage * coachAlexHistoryPageSize;
  const page = entries.slice(start, start + coachAlexHistoryPageSize);
  const table = panel.querySelector(".coach-alex-history-table");
  const rows = page.map((entry) => {
    const row = document.createElement("tr");
    const date = document.createElement("td");
    const dateValue = document.createElement("time");
    dateValue.dateTime = entry.session_date;
    dateValue.textContent = formatSessionDate(entry.session_date);
    date.append(dateValue);
    const startTime = document.createElement("td");
    startTime.textContent = formatCoachAlexStartTime(entry.start_time);
    startTime.classList.toggle("coach-alex-unrecorded", !entry.start_time);
    const number = document.createElement("td");
    number.textContent = `#${entry.session_number}`;
    row.append(date, startTime, number);
    return row;
  });
  table.querySelector("[data-coach-alex-rows]").replaceChildren(...rows);
  panel.querySelector("[data-coach-alex-pagination]").hidden = lastPage === 0;
  panel.querySelector("[data-coach-alex-range]").textContent = rows.length ? `${start + 1}–${start + rows.length} of ${entries.length}` : "";
  panel.querySelector('[data-coach-alex-page="-1"]').setAttribute("aria-disabled", String(coachAlexPage === 0));
  panel.querySelector('[data-coach-alex-page="1"]').setAttribute("aria-disabled", String(coachAlexPage === lastPage));
}

function renderCoachAlexSummary(now = Date.now()) {
  // Always summarize the active pack, not the historical pack selected in Sessions.
  const packNumber = Math.max(0, ...coachAlexPacks.keys());
  const used = coachAlexPacks.get(packNumber)?.length;
  const syncedAt = Date.parse(coachAlexSnapshotAt);
  const hasSnapshot = Number.isFinite(syncedAt) && used !== undefined;
  const isOlder = hasSnapshot && now - syncedAt >= 24 * 60 * 60 * 1000;
  const failed = coachAlexHistoryState === "error";
  const capacity = coachAlexVerifiedPackSizes.get(packNumber);
  const left = hasSnapshot && capacity !== undefined ? String(Math.max(0, capacity - used)) : "—";
  const snapshotDate = hasSnapshot ? formatSessionDate(coachSessionToday(new Date(syncedAt))) : "";
  const summary = hasSnapshot ? (capacity !== undefined
    ? `Pack ${packNumber} · ${used}/${capacity} used · ${left} left`
    : `Pack ${packNumber} · ${used} recorded · capacity unverified`) : "";
  const status = hasSnapshot
    ? `${failed ? "Refresh failed · " : ""}${isOlder ? "Older snapshot" : "As of"} ${snapshotDate}`
    : coachAlexHistoryState === "loading" ? "Loading Alex Fitness history…" : failed
      ? "Alex Fitness history unavailable" : "Alex Fitness history has not been imported yet";
  const homeValue = document.getElementById("coach-home-sessions-left");
  const homeDetail = document.getElementById("coach-home-session-total");
  const panel = document.getElementById("coach-sessions-alex");
  const sessionBalance = panel?.querySelector("[data-coach-alex-balance]");
  const sessionStatus = panel?.querySelector("[data-coach-alex-status]");
  if (homeValue) homeValue.textContent = left;
  if (homeDetail) homeDetail.textContent = summary ? `${summary} · ${status}` : status;
  if (sessionBalance) sessionBalance.textContent = summary;
  if (sessionStatus) sessionStatus.textContent = status;
}

async function refreshCoachAlexHistory() {
  const panel = document.getElementById("coach-sessions-alex");
  const workspace = document.getElementById("coach-admin-workspace");
  if (!coachSupabase || !panel || !workspace || workspace.hidden) return;

  const request = ++coachAlexHistoryRequest;
  if (!coachAlexPacks.size) coachAlexHistoryState = "loading";
  renderCoachAlexSummary();
  try {
    const { data, error } = await coachSupabase.from("coach_alex_fitness_history")
      .select("source_read_at,sessions").eq("singleton", true).maybeSingle();
    if (request !== coachAlexHistoryRequest || workspace.hidden) return;
    if (error || (data && (!Array.isArray(data.sessions) || !Number.isFinite(Date.parse(data.source_read_at))))) {
      throw new Error("Alex Fitness history unavailable");
    }
    const sessions = data?.sessions ?? [];
    coachAlexSnapshotAt = sessions.length ? data.source_read_at : null;
    coachAlexHistoryState = sessions.length ? "ready" : "empty";
    renderCoachAlexPacks(panel, sessions);
  } catch {
    if (request !== coachAlexHistoryRequest || workspace.hidden) return;
    coachAlexHistoryState = "error";
  }
  renderCoachAlexSummary();
}

function renderCoachClientWorkspace() {
  const panel = document.getElementById("clients");
  const roster = document.getElementById("coach-client-roster");
  if (!panel || !roster) return;
  for (const tab of panel.querySelectorAll("[data-coach-clients-view]")) {
    const selected = tab.dataset.coachClientsView === coachClientsView;
    tab.setAttribute("aria-selected", String(selected));
    tab.tabIndex = selected ? 0 : -1;
    if (selected) roster.setAttribute("aria-labelledby", tab.id);
  }

  const names = (program) => program.client_name || program.client_email || "Client";
  const clients = coachVisibleRoster();
  const filter = document.getElementById("coach-client-device-filter");
  const count = document.getElementById("coach-client-device-count");
  if (filter) {
    const unfiltered = coachClientRosterPrograms(coachClientsView, programsForCurrentClientView(), showingArchivedClients);
    for (const option of filter.querySelectorAll("[data-coach-client-device]")) {
      const value = option.dataset.coachClientDevice;
      option.disabled = coachClientDeviceState !== "ready";
      option.setAttribute("aria-pressed", String(value === coachClientDeviceFilter));
      const optionCount = option.querySelector("[data-coach-client-device-count]");
      if (optionCount) {
        optionCount.textContent = coachClientDeviceState === "ready"
          ? String(unfiltered.filter((program) => coachClientPhoneSelection(value, coachClientPhoneRecord(program)?.device)).length)
          : "";
      }
    }
  }
  if (count) {
    const total = `${clients.length} ${clients.length === 1 ? "person" : "people"}`;
    count.textContent = coachClientDeviceState === "loading" ? "Checking phones…" :
      coachClientDeviceState === "unavailable" ? `${total} · Phone info unavailable` : total;
  }
  const labels = { personal_training: "Personal training", online_training: "Online training", app_access_only: "App only" };
  const rows = clients.map((program) => {
    const item = document.createElement("li");
    const button = document.createElement("button");
    button.type = "button";
    button.dataset.coachRosterClient = program.id;
    if (program.id === selectedProgramId) button.setAttribute("aria-current", "true");
    const name = document.createElement("strong");
    name.textContent = names(program);
    const membership = document.createElement("span");
    const membershipLabel = labels[coachClientMembership(program)] || "Membership not set";
    const device = coachClientPhoneRecord(program)?.device;
    membership.textContent = coachClientDeviceState === "ready"
      ? `${membershipLabel} · ${coachClientDeviceLabels[device] ?? coachClientDeviceLabels.unknown}`
      : membershipLabel;
    button.append(name, membership);
    item.append(button);
    return item;
  });
  roster.querySelector("[data-coach-client-rows]").replaceChildren(...rows);
  const empty = roster.querySelector("[data-coach-client-empty]");
  empty.hidden = rows.length > 0;
  empty.textContent = coachClientDeviceFilter !== "all" ? "No clients match this phone filter." :
    showingArchivedClients ? "No archived clients in this view." : "No active clients in this view.";
  const clientPanel = document.querySelector("[data-admin-client-context]");
  if (clientPanel) clientPanel.dataset.clientInView = String(clients.some((program) => program.id === selectedProgramId));
}

function setCoachClientsSection(section) {
  for (const tab of document.querySelectorAll("[data-coach-clients-section]")) {
    const selected = tab.dataset.coachClientsSection === section;
    tab.setAttribute("aria-selected", String(selected));
    tab.tabIndex = selected ? 0 : -1;
    document.getElementById(tab.getAttribute("aria-controls")).hidden = !selected;
  }
  document.querySelectorAll("[data-admin-client-context], #clients .client-list-actions").forEach((panel) => {
    panel.hidden = section !== "roster";
  });
}

function handleCoachClientWorkspace() {
  const panel = document.getElementById("clients");
  if (!panel) return;
  document.getElementById("coach-client-device-save")?.addEventListener("click", saveCoachClientDevice);
  document.getElementById("coach-client-device-filter")?.addEventListener("click", (event) => {
    const option = event.target.closest("[data-coach-client-device]");
    if (!option || coachClientDeviceState !== "ready") return;
    coachClientDeviceFilter = option.dataset.coachClientDevice;
    activeClientSuggestion = -1;
    renderCoachClientWorkspace();
    renderClientSuggestions();
  });
  const sections = [...panel.querySelectorAll("[data-coach-clients-section]")];
  for (const tab of sections) {
    tab.addEventListener("click", () => setCoachClientsSection(tab.dataset.coachClientsSection));
  }
  panel.querySelector(".coach-client-section-tabs").addEventListener("keydown", (event) => {
    const index = sections.indexOf(event.target);
    if (index < 0) return;
    const next = {
      Home: sections[0],
      End: sections.at(-1),
      ArrowLeft: sections[(index + sections.length - 1) % sections.length],
      ArrowRight: sections[(index + 1) % sections.length]
    }[event.key];
    if (!next) return;
    event.preventDefault();
    setCoachClientsSection(next.dataset.coachClientsSection);
    next.focus();
  });
  const tabs = [...panel.querySelectorAll("[data-coach-clients-view]")];
  const select = (tab) => {
    if (coachClientsView === tab.dataset.coachClientsView) return;
    coachClientsView = tab.dataset.coachClientsView;
    clientSearchTerm = "";
    document.getElementById("client-search-input").value = "";
    closeClientSuggestions();
    renderCoachClientWorkspace();
  };
  for (const tab of tabs) tab.addEventListener("click", () => select(tab));
  panel.querySelector(".coach-client-views").addEventListener("keydown", (event) => {
    const index = tabs.indexOf(event.target);
    if (index < 0) return;
    let next;
    if (event.key === "Home") next = tabs[0];
    if (event.key === "End") next = tabs.at(-1);
    if (event.key === "ArrowRight") next = tabs[(index + 1) % tabs.length];
    if (event.key === "ArrowLeft") next = tabs[(index + tabs.length - 1) % tabs.length];
    if (!next) return;
    event.preventDefault();
    select(next);
    next.focus();
  });
  panel.addEventListener("click", (event) => {
    const roster = event.target.closest("[data-coach-roster-client]");
    if (roster) {
      selectCoachRosterProgram(coachVisibleRoster().find((program) => program.id === roster.dataset.coachRosterClient));
    }
  });
  const sessions = document.getElementById("coach-client-session-counts");
  const sessionTabs = [...sessions.querySelectorAll("[data-coach-session-view]")];
  const selectSessionTab = (selected) => {
    if (selected.getAttribute("aria-selected") === "true") return;
    for (const tab of sessionTabs) {
      const active = tab === selected;
      tab.setAttribute("aria-selected", String(active));
      tab.tabIndex = active ? 0 : -1;
      document.getElementById(tab.getAttribute("aria-controls")).hidden = !active;
    }
    refreshSelectedCoachSessions();
  };
  sessions.querySelector(".coach-session-views").addEventListener("keydown", (event) => {
    const index = sessionTabs.indexOf(event.target);
    if (index < 0) return;
    const next = { Home: sessionTabs[0], End: sessionTabs.at(-1), ArrowLeft: sessionTabs[1 - index], ArrowRight: sessionTabs[1 - index] }[event.key];
    if (!next) return;
    event.preventDefault();
    selectSessionTab(next);
    next.focus();
  });
  sessions.addEventListener("click", (event) => {
    const tab = event.target.closest("[data-coach-session-view]");
    if (tab) {
      selectSessionTab(tab);
      return;
    }
    const pack = event.target.closest("[data-coach-alex-pack]");
    if (pack) {
      const number = Number(pack.dataset.coachAlexPack);
      if (number !== coachAlexPack) {
        coachAlexPack = number;
        coachAlexPage = 0;
        renderCoachAlexHistory(pack.closest('[role="tabpanel"]'));
      }
      return;
    }
    const page = event.target.closest("[data-coach-alex-page]");
    if (page && page.getAttribute("aria-disabled") !== "true") {
      coachAlexPage += Number(page.dataset.coachAlexPage);
      renderCoachAlexHistory(document.getElementById("coach-sessions-alex"));
      return;
    }
    const step = event.target.closest("[data-coach-fwb-month]");
    if (step) {
      const today = coachSessionToday();
      const currentMonth = today.slice(0, 7);
      const month = coachFwbSessionMonth || currentMonth;
      const offset = Number(step.dataset.coachFwbMonth);
      if ((offset === 1 && month < currentMonth) || (offset === -1 && month > "0001-01")) {
        const pickedMonth = moveCoachSessionMonth(month, offset);
        coachFwbSessionMonth = pickedMonth === currentMonth ? "" : pickedMonth;
        refreshCoachFwbMonthlySessions(today);
      }
      return;
    }
    const count = event.target.closest("[data-coach-count-client]");
    if (count) {
      const program = activeClientPrograms().find((item) => item.id === count.dataset.coachCountClient && item.active !== false);
      if (program) openCoachHomeClientSection(program.client_email, "sessions");
    }
  });
  document.addEventListener("visibilitychange", () => {
    if (document.hidden || document.getElementById("coach-admin-workspace")?.hidden) return;
    if (activeAdminTab === "session-counts") refreshSelectedCoachSessions();
    if (activeAdminTab === "home") {
      void loadClientAccessRequests();
      void loadCoachSpotterSummary();
    }
  });
  renderCoachClientWorkspace();
}

function closeClientSuggestions() {
  clientSuggestionsOpen = false;
  activeClientSuggestion = -1;
  renderClientSuggestions();
}

function renderClientSuggestions() {
  const input = document.getElementById("client-search-input");
  const list = document.getElementById("client-suggestions");
  const status = document.getElementById("client-selector-status");
  if (!input || !list) return;

  const matches = clientSuggestionsOpen ? matchingClientSuggestions() : [];
  const expanded = matches.length > 0;
  list.replaceChildren();
  list.hidden = !expanded;
  input.setAttribute("aria-expanded", String(expanded));
  input.removeAttribute("aria-activedescendant");
  if (activeClientSuggestion >= matches.length) activeClientSuggestion = -1;

  matches.forEach((program, index) => {
    const option = document.createElement("li");
    option.id = `client-suggestion-${index}`;
    option.setAttribute("role", "option");
    option.setAttribute("aria-selected", String(index === activeClientSuggestion));
    option.dataset.programId = program.id;
    const name = document.createElement("strong");
    name.textContent = program.client_name || program.client_email;
    const email = document.createElement("span");
    email.textContent = program.client_email;
    option.append(name, email);
    list.append(option);
    if (index === activeClientSuggestion) {
      input.setAttribute("aria-activedescendant", option.id);
      option.scrollIntoView({ block: "nearest" });
    }
  });
  if (status) {
    const type = showingArchivedClients ? "archived" : "active";
    status.textContent = !clientSuggestionsOpen || !clientSearchTerm ? "" : matches.length
      ? `${matches.length} matching ${type} client${matches.length === 1 ? "" : "s"}.`
      : `No ${type} clients match that name or email.`;
  }
}

function selectClientSuggestion(programId) {
  selectCoachRosterProgram(matchingClientSuggestions().find((program) => program.id === programId));
}

function selectCoachRosterProgram(program) {
  const useMobileClientHub = globalThis.matchMedia?.("(max-width: 900px)")?.matches === true;
  if (!program) return;
  document.getElementById("client-search-input").value = program.client_name || program.client_email;
  clientSearchTerm = "";
  closeClientSuggestions();
  if (selectedProgramId !== program.id) fillForm(program);
  renderClientList();
  setAdminTab(useMobileClientHub ? "clients" : "overview");
  adminStatus("Ready.");
  if (useMobileClientHub) {
    window.requestAnimationFrame(() => {
      const panel = document.querySelector("[data-admin-client-context]");
      panel?.scrollIntoView({ behavior: "smooth", block: "start" });
      panel?.querySelector("[data-client-mobile-destination]")?.focus({ preventScroll: true });
    });
  }
}

async function loadPrograms() {
  adminStatus("Loading clients...");

  const [programResult, questionnaireResult] = await Promise.all([
    coachSupabase
      .from("client_programs")
      .select("*")
      .order("client_name", { ascending: true }),
    coachSupabase
      .from("client_fitness_questionnaires")
      .select("linked_client_email, submitted_at, answers")
      .order("submitted_at", { ascending: false })
  ]);
  const { data, error } = programResult;

  if (error) {
    adminStatus("Could not load clients. Check the GRUNTR Coach Supabase policy.");
    return;
  }

  programs = data || [];
  clientFitnessQuestionnaires = questionnaireResult.error ? [] : (questionnaireResult.data || []);
  renderCoachWorkoutClientOptions();

  const visiblePrograms = programsForCurrentClientView();
  const useMobileClientHub = globalThis.matchMedia?.("(max-width: 900px)")?.matches === true;

  const requestedClientId = new URLSearchParams(window.location.search).get("client");
  const requestedClient = programs.find((program) => program.id === requestedClientId);
  if (requestedClient) {
    fillForm(requestedClient);
  } else if (requestedClientId) {
    // Never show another client's information for an expired notification link.
    fillForm();
  } else if (visiblePrograms.length > 0 && !useMobileClientHub) {
    fillForm(visiblePrograms[0]);
  } else {
    fillForm();
  }

  renderClientList();
  await Promise.all([loadRecentTrainingLogs(), loadCoachClientDevices()]);
  adminStatus(requestedClientId && !requestedClient ? "This client is no longer available. Choose a client to continue." : "Ready.");
}

function exerciseLibraryStatus(message) {
  const status = document.getElementById("exercise-library-status");

  if (status) {
    status.textContent = message;
  }
}

function exerciseLibraryLabel(value) {
  return String(value || "")
    .replaceAll("_", " ")
    .replace(/\b\w/g, (letter) => letter.toUpperCase());
}

function exerciseLibraryList(value) {
  return String(value || "")
    .split(",")
    .map((item) => item.trim().toLowerCase())
    .filter(Boolean)
    .filter((item, index, items) => items.indexOf(item) === index);
}

const exerciseLibraryArtworkByName = {
  "arnold press": "images/exercises/instruction-cards/2026-09-29/arnold-press.png",
  "barbell upright row": "images/exercises/instruction-cards/2026-09-30/barbell-upright-row.webp",
  "bulgarian split squat": "images/mockups/exercise-card-v2/bulgarian-split-squat.png",
  "chest supported dumbbell row": "images/mockups/exercise-card-v2/chest-supported-row.png",
  "double dumbbell front squat": "images/exercises/instruction-cards/2026-09-29/double-dumbbell-front-squat.png",
  "ez bar or dumbbell curl": "images/exercises/instruction-cards/2026-09-29/ez-bar-or-dumbbell-curl.png",
  "front foot elevated reverse lunge": "images/exercises/instruction-cards/2026-09-29/front-foot-elevated-reverse-lunge.png",
  "half kneeling landmine press": "images/exercises/instruction-cards/2026-09-29/half-kneeling-landmine-press.png",
  "incline dumbbell press": "images/mockups/exercise-card-v2/incline-dumbbell-press.png",
  "lateral step up": "images/exercises/instruction-cards/2026-09-29/lateral-step-up.png",
  "lean away lateral raise": "images/exercises/instruction-cards/2026-09-29/lean-away-lateral-raise.png",
  "overhead rope triceps extension": "images/exercises/instruction-cards/2026-09-29/overhead-rope-triceps-extension.png",
  "pec deck chest fly": "images/exercises/instruction-cards/2026-09-29/pec-deck-chest-fly.png",
  "step up": "images/exercises/instruction-cards/2026-09-29/step-up.png",
  "straight arm cable pulldown": "images/exercises/instruction-cards/2026-09-29/straight-arm-cable-pulldown.png",
  "supine ankle circles": "images/exercises/instruction-cards/2026-09-29/supine-ankle-circles.png"
};

function exerciseLibraryArtworkUrl(record) {
  const normalizedName = String(record?.name || "")
    .trim()
    .toLowerCase()
    .replace(/[–—-]/g, " ")
    .replace(/[^a-z0-9 ]/g, "")
    .replace(/\s+/g, " ");

  return exerciseLibraryArtworkByName[normalizedName] || "";
}

function exerciseLibraryYoutubeId(value) {
  try {
    const url = new URL(String(value || "").trim());
    const host = url.hostname.replace(/^www\./i, "").toLowerCase();
    let id = "";

    if (host === "youtu.be") {
      id = url.pathname.split("/").filter(Boolean)[0] || "";
    } else if (["youtube.com", "m.youtube.com", "youtube-nocookie.com"].includes(host)) {
      if (url.pathname === "/watch") id = url.searchParams.get("v") || "";
      if (url.pathname.startsWith("/shorts/") || url.pathname.startsWith("/embed/")) {
        id = url.pathname.split("/").filter(Boolean)[1] || "";
      }
    }

    return /^[a-zA-Z0-9_-]{6,15}$/.test(id) ? id : "";
  } catch {
    return "";
  }
}

function exerciseLibraryHasVideo(record) {
  return Boolean(exerciseLibraryAnimationUrl(record?.motion_url)
    || uploadedExerciseDemoUrl(record?.demo_url)
    || exerciseLibraryYoutubeId(record?.demo_url));
}

function exerciseLibraryMediaMarkup(record) {
  const name = String(record?.name || "Exercise");
  const animationUrl = exerciseLibraryAnimationUrl(record?.motion_url);
  const uploadedVideo = uploadedExerciseDemoUrl(record?.demo_url);
  const youtubeId = exerciseLibraryYoutubeId(record?.demo_url);
  const artworkUrl = trustedExerciseImageUrl(record?.image_url) || exerciseLibraryArtworkUrl(record);
  const instructionArtwork = artworkUrl.includes("/instruction-cards/");
  const artwork = artworkUrl
    ? `<img${instructionArtwork ? ' class="is-instruction-card"' : ""} src="${escapeHtml(artworkUrl)}" alt="${escapeHtml(name)} exercise demonstration" loading="lazy" />`
    : `<span class="exercise-library-card-placeholder" aria-hidden="true"><b>${escapeHtml(exerciseLibraryLabel(record?.primary_muscle || "Exercise"))}</b><i>Move well. Get stronger.</i></span>`;

  if (animationUrl && artworkUrl) {
    return `
      <div class="exercise-library-card-media has-video has-motion-card">
        <button type="button" class="exercise-library-card-video-button" data-exercise-library-motion-url="${escapeHtml(animationUrl)}" data-exercise-library-image-url="${escapeHtml(artworkUrl)}" aria-label="Play ${escapeHtml(name)} start and end animation" aria-pressed="false">
          ${artwork}
          <span class="exercise-library-card-play" aria-hidden="true"><i></i></span>
          <strong>Play start/end animation</strong>
        </button>
        <span class="exercise-library-card-brand" aria-hidden="true">FWB</span>
      </div>
    `;
  }

  if (uploadedVideo) {
    return `
      <div class="exercise-library-card-media has-video${instructionArtwork ? " has-instruction-card" : ""}">
        <video controls playsinline preload="metadata"${artworkUrl ? ` poster="${escapeHtml(artworkUrl)}"` : ""} aria-label="${escapeHtml(name)} demo video">
          <source src="${escapeHtml(uploadedVideo)}" />
        </video>
        <span class="exercise-library-card-brand" aria-hidden="true">FWB</span>
      </div>
    `;
  }

  if (youtubeId) {
    return `
      <div class="exercise-library-card-media has-video${instructionArtwork ? " has-instruction-card" : ""}">
        <button type="button" class="exercise-library-card-video-button" data-exercise-library-youtube-id="${escapeHtml(youtubeId)}" aria-label="Play ${escapeHtml(name)} demo video">
          ${artwork}
          <span class="exercise-library-card-play" aria-hidden="true"><i></i></span>
          <strong>Play demo</strong>
        </button>
        <span class="exercise-library-card-brand" aria-hidden="true">FWB</span>
      </div>
    `;
  }

  return `
    <div class="exercise-library-card-media${artworkUrl ? " has-artwork" : ""}${instructionArtwork ? " has-instruction-card" : ""}">
      ${artwork}
      <span class="exercise-library-card-brand" aria-hidden="true">FWB</span>
    </div>
  `;
}

function normalizeClientExerciseName(value) {
  return String(value || "")
    .trim()
    .replace(/\s+/g, " ")
    .toLowerCase();
}

function clientExerciseLibraryMatch(name) {
  const key = normalizeClientExerciseName(name);
  const resultFor = (record, matchType) => ({
    record,
    matchType,
    availableToClients: record.is_active !== false && record.is_approved !== false
  });
  const exactMatch = exerciseLibraryRecords.find((record) => (
    normalizeClientExerciseName(record.name) === key
  ));

  if (exactMatch) {
    return resultFor(exactMatch, "name");
  }

  const aliasMatch = exerciseLibraryRecords.find((record) => (
    (record.aliases || []).some((alias) => normalizeClientExerciseName(alias) === key)
  ));

  return aliasMatch ? resultFor(aliasMatch, "alias") : null;
}

function clientCustomExerciseNameGroups(logs = clientCustomExerciseLogs) {
  const groups = new Map();

  logs.forEach((log) => {
    const exerciseCode = String(log.exercise_code || "").trim().toUpperCase();
    const workoutTitle = String(log.workout_title || "").trim().toLowerCase();
    const exerciseName = String(log.exercise_name || "").trim().replace(/\s+/g, " ");
    const key = normalizeClientExerciseName(exerciseName);

    if (
      !key ||
      !workoutTitle.startsWith("custom workout") ||
      exerciseCode === warmupExerciseCode ||
      exerciseCode === cardioExerciseCode
    ) {
      return;
    }

    if (!groups.has(key)) {
      groups.set(key, {
        key,
        name: exerciseName,
        logs: [],
        workoutKeys: new Set(),
        latestDate: "",
        libraryMatch: clientExerciseLibraryMatch(exerciseName)
      });
    }

    const group = groups.get(key);
    const workoutKey = log.workout_session_id || [log.entry_date, log.workout_title].join("::");

    group.logs.push(log);
    group.workoutKeys.add(workoutKey);
    if (String(log.entry_date || "") > group.latestDate) {
      group.latestDate = String(log.entry_date || "");
    }
  });

  return Array.from(groups.values())
    .sort((left, right) => (
      right.latestDate.localeCompare(left.latestDate) || left.name.localeCompare(right.name)
    ));
}

function allClientAddedExerciseGroups(logs = allClientAddedExerciseLogs) {
  const groups = new Map();
  const clientNames = new Map(programs.map((program) => [
    normalizeEmail(program.client_email),
    program.client_name || normalizeEmail(program.client_email)
  ]));

  logs.forEach((log) => {
    const exerciseCode = String(log.exercise_code || "").trim().toUpperCase();
    const workoutTitle = String(log.workout_title || "").trim().toLowerCase();
    const exerciseName = String(log.exercise_name || "").trim().replace(/\s+/g, " ");
    const clientEmail = normalizeEmail(log.client_email);
    const key = normalizeClientExerciseName(exerciseName);

    if (
      !key ||
      !clientEmail ||
      !workoutTitle.startsWith("custom workout") ||
      exerciseCode === warmupExerciseCode ||
      exerciseCode === cardioExerciseCode
    ) {
      return;
    }

    if (!groups.has(key)) {
      groups.set(key, {
        key,
        name: exerciseName,
        logs: [],
        clients: new Map(),
        workoutKeys: new Set(),
        latestDate: ""
      });
    }

    const group = groups.get(key);
    const workoutKey = log.workout_session_id || [clientEmail, log.entry_date, log.workout_title].join("::");

    group.logs.push(log);
    group.clients.set(clientEmail, clientNames.get(clientEmail) || clientEmail);
    group.workoutKeys.add(workoutKey);
    if (String(log.entry_date || "") > group.latestDate) {
      group.latestDate = String(log.entry_date || "");
    }
  });

  return Array.from(groups.values())
    .map((group) => ({ ...group, libraryMatch: clientExerciseLibraryMatch(group.name) }))
    .sort((left, right) => (
      Number(Boolean(left.libraryMatch)) - Number(Boolean(right.libraryMatch)) ||
      right.latestDate.localeCompare(left.latestDate) ||
      left.name.localeCompare(right.name)
    ));
}

function renderAllClientAddedExercises() {
  const link = document.getElementById("client-added-exercises-link");
  const pendingCount = document.getElementById("client-added-exercise-pending-count");
  const status = document.getElementById("client-added-exercise-status");
  const list = document.getElementById("client-added-exercise-list");
  const searchInput = document.getElementById("client-added-exercise-search");

  if (!link || !pendingCount || !status || !list || !searchInput) return;

  const groups = allClientAddedExerciseGroups();
  const pendingGroups = groups.filter((group) => !group.libraryMatch?.availableToClients);
  const term = clientAddedExerciseSearchTerm.trim().toLowerCase();
  const visibleGroups = groups.filter((group) => (
    !term || [
      group.name,
      ...group.clients.values(),
      ...group.clients.keys()
    ].join(" ").toLowerCase().includes(term)
  ));

  pendingCount.textContent = isClientAddedExerciseLoading ? "…" : String(pendingGroups.length);
  pendingCount.setAttribute("aria-label", `${pendingGroups.length} exercise${pendingGroups.length === 1 ? "" : "s"} awaiting review`);
  searchInput.disabled = isClientAddedExerciseLoading || isClientAddedExerciseMutating || Boolean(clientAddedExerciseLoadError);

  if (isClientAddedExerciseLoading) {
    status.textContent = "Loading client-added exercises…";
    list.innerHTML = '<p class="exercise-library-empty">Checking custom workouts across all clients…</p>';
    return;
  }

  if (clientAddedExerciseLoadError) {
    status.textContent = clientAddedExerciseLoadError;
    list.innerHTML = '<p class="exercise-library-empty">Close and reopen this review list to try again.</p>';
    return;
  }

  status.textContent = `${visibleGroups.length} of ${groups.length} client-added exercise${groups.length === 1 ? "" : "s"} · ${pendingGroups.length} awaiting review`;
  list.innerHTML = visibleGroups.length > 0
    ? visibleGroups.map((group) => {
      const clientLabels = Array.from(group.clients.values());
      const clientSummary = clientLabels.length <= 2
        ? clientLabels.join(" · ")
        : `${clientLabels.slice(0, 2).join(" · ")} +${clientLabels.length - 2} more`;
      const available = group.libraryMatch?.availableToClients;
      const existingButUnavailable = group.libraryMatch && !available;
      const statusLabel = available
        ? "Shared library"
        : existingButUnavailable
          ? "Needs approval"
          : "Client-created";
      const actionLabel = existingButUnavailable ? "Review library entry" : "Approve & add to shared library";
      const isEditing = group.key === editingClientAddedExerciseKey;

      return `
        <article class="client-added-exercise-row${isEditing ? " is-editing" : ""}" data-client-added-exercise-row="${escapeHtml(group.key)}">
          <div>
            <span class="client-added-exercise-row-heading">
              <strong>${escapeHtml(group.name)}</strong>
              <small class="${available ? "is-shared" : "is-pending"}">${escapeHtml(statusLabel)}</small>
            </span>
            <p>${escapeHtml(clientSummary)} · ${group.logs.length} saved set${group.logs.length === 1 ? "" : "s"} · ${group.workoutKeys.size} workout${group.workoutKeys.size === 1 ? "" : "s"}</p>
          </div>
          <div class="client-added-exercise-actions">
            ${available ? "" : `<button class="button button-ghost" type="button" data-edit-client-added-exercise="${escapeHtml(group.key)}" ${isClientAddedExerciseMutating ? "disabled" : ""}>Edit name</button>`}
            <button class="button ${available ? "button-ghost" : "button-dark"}" type="button" data-approve-client-added-exercise="${escapeHtml(group.key)}" ${isClientAddedExerciseMutating ? "disabled" : ""}>${available ? "Edit shared exercise" : escapeHtml(actionLabel)}</button>
          </div>
          ${isEditing ? `
            <div class="client-added-exercise-edit-form">
              <label for="client-added-exercise-edit-${escapeHtml(group.key)}">Corrected exercise name</label>
              <input id="client-added-exercise-edit-${escapeHtml(group.key)}" type="text" value="${escapeHtml(group.name)}" minlength="2" maxlength="120" autocomplete="off" data-client-added-exercise-edit-input />
              <p>Updates this name for ${group.clients.size} client${group.clients.size === 1 ? "" : "s"} while preserving their workout history.</p>
              <div>
                <button class="button button-dark" type="button" data-save-client-added-exercise-name="${escapeHtml(group.key)}">Save name</button>
                <button class="button button-ghost" type="button" data-cancel-client-added-exercise-edit>Cancel</button>
              </div>
            </div>
          ` : ""}
        </article>
      `;
    }).join("")
    : `<p class="exercise-library-empty">${term ? "No client-added exercises match that search." : "No client-added exercises have been saved yet."}</p>`;
}

async function renameClientAddedExercise(group, correctedName) {
  const cleanedName = String(correctedName || "").trim().replace(/\s+/g, " ");

  if (!coachSupabase || !group || isClientAddedExerciseMutating) return;
  if (cleanedName.length < 2 || cleanedName.length > 120 || normalizeClientExerciseName(cleanedName) === group.key) {
    document.getElementById("client-added-exercise-status").textContent = "Enter a different exercise name between 2 and 120 characters.";
    return;
  }

  const confirmed = window.confirm(
    `Rename “${group.name}” to “${cleanedName}” for ${group.clients.size} client${group.clients.size === 1 ? "" : "s"}?\n\nSaved sets, weights, reps, dates, notes, and progress will be preserved.`
  );
  if (!confirmed) return;

  isClientAddedExerciseMutating = true;
  editingClientAddedExerciseKey = "";
  renderAllClientAddedExercises();
  document.getElementById("client-added-exercise-status").textContent = `Renaming ${group.name}…`;

  try {
    const results = await Promise.all(Array.from(group.clients.keys()).map(async (clientEmail) => {
      const { data, error } = await coachSupabase.rpc("correct_client_exercise_name", {
        target_client_email: clientEmail,
        previous_exercise_name: group.name,
        corrected_exercise_name: cleanedName
      });
      if (error) throw error;
      return Number(data || 0);
    }));
    const affectedCount = results.reduce((total, count) => total + count, 0);

    isClientAddedExerciseMutating = false;
    clientAddedExerciseLoaded = false;
    await loadAllClientAddedExercises({ force: true });
    document.getElementById("client-added-exercise-status").textContent = affectedCount > 0
      ? `${affectedCount} saved set${affectedCount === 1 ? "" : "s"} renamed to ${cleanedName}.`
      : "That exercise name was already updated.";
  } catch (error) {
    isClientAddedExerciseMutating = false;
    clientAddedExerciseLoaded = false;
    await loadAllClientAddedExercises({ force: true });
    document.getElementById("client-added-exercise-status").textContent = error?.message || "The client-added exercise could not be renamed.";
  }
}

async function loadAllClientAddedExercises({ force = false } = {}) {
  if (!coachSupabase || isClientAddedExerciseLoading || (clientAddedExerciseLoaded && !force)) {
    renderAllClientAddedExercises();
    return;
  }

  const loadToken = ++clientAddedExerciseLoadToken;
  isClientAddedExerciseLoading = true;
  clientAddedExerciseLoadError = "";
  renderAllClientAddedExercises();

  try {
    const rows = [];
    const pageSize = 1000;

    for (let from = 0; ; from += pageSize) {
      const { data, error } = await withRequestTimeout(
        coachSupabase
          .from("client_workout_logs")
          .select("client_email,entry_date,workout_title,workout_session_id,exercise_code,exercise_name,created_at")
          .ilike("workout_title", "Custom workout%")
          .order("entry_date", { ascending: false })
          .order("created_at", { ascending: false })
          .range(from, from + pageSize - 1),
        "Client-added exercises took too long to load."
      );

      if (error) throw error;
      rows.push(...(data || []));
      if ((data || []).length < pageSize) break;
    }

    if (loadToken !== clientAddedExerciseLoadToken) return;
    allClientAddedExerciseLogs = rows;
    clientAddedExerciseLoaded = true;
    isClientAddedExerciseLoading = false;
    renderAllClientAddedExercises();
  } catch (error) {
    if (loadToken !== clientAddedExerciseLoadToken) return;
    allClientAddedExerciseLogs = [];
    clientAddedExerciseLoaded = false;
    isClientAddedExerciseLoading = false;
    clientAddedExerciseLoadError = error?.message || "Client-added exercises could not be loaded.";
    renderAllClientAddedExercises();
  }
}

function handleAllClientAddedExercises() {
  const link = document.getElementById("client-added-exercises-link");
  const panel = document.getElementById("client-added-exercise-review");
  const closeButton = document.querySelector("[data-close-client-added-exercises]");
  const searchInput = document.getElementById("client-added-exercise-search");
  const list = document.getElementById("client-added-exercise-list");

  if (!link || !panel || !closeButton || !searchInput || !list) return;

  const setOpen = (open) => {
    panel.hidden = !open;
    link.setAttribute("aria-expanded", String(open));
    if (open) {
      loadAllClientAddedExercises({ force: Boolean(clientAddedExerciseLoadError) });
      window.requestAnimationFrame(() => searchInput.focus({ preventScroll: true }));
    } else {
      link.focus({ preventScroll: true });
    }
  };

  link.addEventListener("click", () => setOpen(panel.hidden));
  closeButton.addEventListener("click", () => setOpen(false));
  searchInput.addEventListener("input", () => {
    clientAddedExerciseSearchTerm = searchInput.value;
    renderAllClientAddedExercises();
  });
  list.addEventListener("click", (event) => {
    const editButton = event.target.closest("[data-edit-client-added-exercise]");
    if (editButton) {
      editingClientAddedExerciseKey = editButton.dataset.editClientAddedExercise || "";
      renderAllClientAddedExercises();
      window.requestAnimationFrame(() => (
        list.querySelector(`[data-client-added-exercise-row="${CSS.escape(editingClientAddedExerciseKey)}"] [data-client-added-exercise-edit-input]`)
          ?.focus({ preventScroll: true })
      ));
      return;
    }

    if (event.target.closest("[data-cancel-client-added-exercise-edit]")) {
      editingClientAddedExerciseKey = "";
      renderAllClientAddedExercises();
      return;
    }

    const saveNameButton = event.target.closest("[data-save-client-added-exercise-name]");
    if (saveNameButton) {
      const group = allClientAddedExerciseGroups().find((item) => item.key === saveNameButton.dataset.saveClientAddedExerciseName);
      const input = saveNameButton.closest("[data-client-added-exercise-row]")?.querySelector("[data-client-added-exercise-edit-input]");
      renameClientAddedExercise(group, input?.value);
      return;
    }

    const button = event.target.closest("[data-approve-client-added-exercise]");
    const group = allClientAddedExerciseGroups().find((item) => item.key === button?.dataset.approveClientAddedExercise);
    if (!group) return;

    if (group.libraryMatch) {
      fillExerciseLibraryEditor(group.libraryMatch.record);
    } else {
      fillExerciseLibraryEditor({
        name: group.name,
        primary_muscle: "full_body",
        equipment: "other",
        difficulty: "beginner",
        secondary_muscles: [],
        aliases: [],
        movement_pattern: "",
        substitution_group: "",
        default_sets: 3,
        default_reps: "8–12",
        default_rest_seconds: 90,
        demo_url: "",
        instructions: "",
        is_approved: true,
        is_active: true
      });
    }

    renderExerciseLibrary();
    exerciseLibraryStatus(group.libraryMatch
      ? `Review ${group.libraryMatch.record.name}, approve it for clients, then save.`
      : `Review the details for ${group.name}. Saving will approve it and add it to the shared library.`);
    showExerciseLibraryEditor({ focus: false });
    document.querySelector(".exercise-library-editor")?.scrollIntoView({ behavior: "smooth", block: "start" });
    window.requestAnimationFrame(() => document.getElementById("exercise-library-primary")?.focus({ preventScroll: true }));
  });
}

function clientExerciseNameStatus(message) {
  const status = document.getElementById("client-exercise-name-status");

  if (status) {
    status.textContent = message;
  }
}

function selectedClientExerciseNameGroup(groups = clientCustomExerciseNameGroups()) {
  return groups.find((group) => group.key === selectedClientExerciseNameKey) || null;
}

function renderClientExerciseNameCorrectionOptions() {
  const datalist = document.getElementById("client-exercise-name-correction-options");

  if (!datalist) {
    return;
  }

  datalist.replaceChildren(...exerciseLibraryRecords
    .filter((exercise) => exercise.is_active !== false && exercise.is_approved !== false)
    .map((exercise) => new Option(exercise.name, exercise.name)));
}

function syncClientExerciseNameCorrectionButton() {
  const input = document.getElementById("client-exercise-name-correction");
  const button = document.getElementById("correct-client-exercise-name");
  const group = selectedClientExerciseNameGroup();
  const correctedName = String(input?.value || "").trim().replace(/\s+/g, " ");

  if (button) {
    button.disabled = isClientExerciseNameMutating ||
      !group ||
      correctedName.length < 2 ||
      correctedName.length > 120 ||
      correctedName === group.name;
  }
}

function renderClientCustomExerciseNames() {
  const summary = document.getElementById("client-exercise-name-manager-summary");
  const pill = document.getElementById("client-exercise-name-manager-pill");
  const count = document.getElementById("client-exercise-name-count");
  const list = document.getElementById("client-exercise-name-list");
  const selectedName = document.getElementById("client-exercise-name-selected");
  const impact = document.getElementById("client-exercise-name-impact");
  const guidance = document.getElementById("client-exercise-name-guidance");
  const correctionInput = document.getElementById("client-exercise-name-correction");
  const deleteButton = document.getElementById("delete-client-exercise-name");
  const program = selectedProgram();
  const clientEmail = normalizeEmail(program?.client_email);

  if (!summary || !pill || !count || !list || !selectedName || !impact || !guidance || !correctionInput || !deleteButton) {
    return;
  }

  renderClientExerciseNameCorrectionOptions();

  if (!clientEmail) {
    summary.textContent = "Choose a client to review names saved from their custom workouts.";
    pill.textContent = "No client selected";
    count.textContent = "Choose a client first.";
    list.innerHTML = '<p class="exercise-library-empty">Custom workout names will appear here.</p>';
    selectedName.textContent = "Choose a name to manage";
    impact.textContent = "You can correct a typo without losing weights, reps, dates, or notes.";
    guidance.textContent = "Select a client exercise name to see its source and usage.";
    correctionInput.value = "";
    correctionInput.disabled = true;
    deleteButton.disabled = true;
    syncClientExerciseNameCorrectionButton();
    return;
  }

  const clientName = program?.client_name || "Client";
  summary.textContent = `${clientName} · ${clientEmail}`;

  if (isClientExerciseNameLoading) {
    pill.textContent = "Loading";
    count.textContent = "Loading custom workout names…";
    list.innerHTML = '<p class="exercise-library-empty">Checking saved custom workouts…</p>';
    selectedName.textContent = "Loading exercise names";
    impact.textContent = "Checking this client's saved custom workout history.";
    guidance.textContent = "The editing controls will be available after the names load.";
    correctionInput.value = "";
    correctionInput.disabled = true;
    deleteButton.disabled = true;
    syncClientExerciseNameCorrectionButton();
    return;
  }

  if (clientExerciseNameLoadError) {
    pill.textContent = "Unavailable";
    count.textContent = clientExerciseNameLoadError;
    list.innerHTML = '<p class="exercise-library-empty">Refresh or reopen the Exercise Library tab to try again.</p>';
    selectedName.textContent = "Exercise names unavailable";
    impact.textContent = "No client workout history was changed.";
    guidance.textContent = "Reopen this tab to try loading the names again.";
    correctionInput.value = "";
    correctionInput.disabled = true;
    deleteButton.disabled = true;
    syncClientExerciseNameCorrectionButton();
    return;
  }

  const allGroups = clientCustomExerciseNameGroups();
  const visibleGroups = allGroups;

  if (selectedClientExerciseNameKey && !allGroups.some((group) => group.key === selectedClientExerciseNameKey)) {
    selectedClientExerciseNameKey = "";
  }

  pill.textContent = `${allGroups.length} name${allGroups.length === 1 ? "" : "s"}`;
  count.textContent = `${visibleGroups.length} of ${allGroups.length} custom workout name${allGroups.length === 1 ? "" : "s"}`;
  list.innerHTML = visibleGroups.length > 0
    ? visibleGroups.map((group) => {
      const libraryLabel = !group.libraryMatch
        ? "Client-created"
        : !group.libraryMatch.record.is_active
          ? "Archived library"
          : !group.libraryMatch.record.is_approved
            ? "Hidden library"
            : group.libraryMatch.matchType === "alias"
              ? `Library alias for ${group.libraryMatch.record.name}`
              : "Shared library";
      const latestLabel = group.latestDate ? `Latest ${formatAdminDate(group.latestDate)}` : "No date";

      return `
        <button
          class="client-exercise-name-row${group.key === selectedClientExerciseNameKey ? " is-selected" : ""}"
          type="button"
          data-client-exercise-name-key="${escapeHtml(group.key)}"
          aria-pressed="${group.key === selectedClientExerciseNameKey ? "true" : "false"}"
          ${isClientExerciseNameMutating ? "disabled" : ""}
        >
          <span>
            <strong>${escapeHtml(group.name)}</strong>
            <small>${group.logs.length} saved set${group.logs.length === 1 ? "" : "s"} · ${group.workoutKeys.size} workout${group.workoutKeys.size === 1 ? "" : "s"} · ${escapeHtml(latestLabel)}</small>
          </span>
          <small class="${group.libraryMatch?.availableToClients ? "is-library-match" : "is-client-created"}">${escapeHtml(libraryLabel)}</small>
        </button>
      `;
    }).join("")
    : '<p class="exercise-library-empty">No custom exercise names yet.</p>';

  const group = selectedClientExerciseNameGroup(allGroups);

  if (!group) {
    selectedName.textContent = allGroups.length > 0 ? "Choose a name to manage" : "No custom exercise names yet";
    impact.textContent = allGroups.length > 0
      ? "Select a name to see how often it was used."
      : `${clientName} has no saved custom workout exercise names.`;
    guidance.textContent = "Fixing a spelling mistake keeps the client's complete workout history.";
    correctionInput.value = "";
    correctionInput.disabled = true;
    deleteButton.disabled = true;
    syncClientExerciseNameCorrectionButton();
    return;
  }

  selectedName.textContent = group.name;
  impact.textContent = `${group.logs.length} saved set${group.logs.length === 1 ? "" : "s"} across ${group.workoutKeys.size} custom workout${group.workoutKeys.size === 1 ? "" : "s"}.`;
  correctionInput.disabled = isClientExerciseNameMutating;
  correctionInput.value = group.libraryMatch?.matchType === "alias"
    ? group.libraryMatch.record.name
    : "";
  deleteButton.disabled = isClientExerciseNameMutating;

  if (group.libraryMatch && !group.libraryMatch.availableToClients) {
    guidance.textContent = `${group.libraryMatch.record.name} exists in the shared catalog but is ${group.libraryMatch.record.is_active === false ? "archived" : "hidden"}, so clients cannot currently choose it.`;
  } else if (group.libraryMatch?.matchType === "alias") {
    guidance.textContent = `This is an alias for ${group.libraryMatch.record.name}. Fix spelling will combine its progress under that library name.`;
  } else if (group.libraryMatch) {
    guidance.textContent = "This exact name already matches the shared exercise library.";
  } else {
    guidance.textContent = "This name came from the client's custom workout history and is not in the shared library.";
  }

  syncClientExerciseNameCorrectionButton();
}

async function loadClientCustomExerciseNames(email = selectedProgram()?.client_email) {
  const normalizedEmail = normalizeEmail(email);
  const loadToken = ++clientExerciseNameLoadToken;

  if (!coachSupabase || !normalizedEmail) {
    clientExerciseNameClientEmail = "";
    clientCustomExerciseLogs = [];
    selectedClientExerciseNameKey = "";
    isClientExerciseNameLoading = false;
    clientExerciseNameLoadError = "";
    clientExerciseNameStatus("No changes made.");
    renderClientCustomExerciseNames();
    return;
  }

  if (clientExerciseNameClientEmail !== normalizedEmail) {
    selectedClientExerciseNameKey = "";
    clientExerciseNameStatus("No changes made.");
  }

  clientExerciseNameClientEmail = normalizedEmail;
  clientCustomExerciseLogs = [];
  isClientExerciseNameLoading = true;
  clientExerciseNameLoadError = "";
  renderClientCustomExerciseNames();

  try {
    const rows = [];
    const pageSize = 1000;

    for (let from = 0; ; from += pageSize) {
      const { data, error } = await withRequestTimeout(
        coachSupabase
          .from("client_workout_logs")
          .select("id,client_email,entry_date,workout_title,workout_session_id,exercise_code,exercise_name,set_number,original_exercise_name,created_at")
          .eq("client_email", normalizedEmail)
          .ilike("workout_title", "Custom workout%")
          .order("entry_date", { ascending: false })
          .order("created_at", { ascending: false })
          .range(from, from + pageSize - 1),
        "Client custom workout names took too long to load."
      );

      if (error) {
        throw error;
      }

      rows.push(...(data || []));
      if ((data || []).length < pageSize) {
        break;
      }
    }

    if (loadToken !== clientExerciseNameLoadToken || normalizeEmail(selectedProgram()?.client_email) !== normalizedEmail) {
      return;
    }

    clientCustomExerciseLogs = rows;
    isClientExerciseNameLoading = false;
    renderClientCustomExerciseNames();
  } catch (error) {
    if (loadToken !== clientExerciseNameLoadToken) {
      return;
    }

    clientCustomExerciseLogs = [];
    isClientExerciseNameLoading = false;
    clientExerciseNameLoadError = error?.message || "Client custom workout names could not be loaded.";
    renderClientCustomExerciseNames();
  }
}

function setClientExerciseNameManagerBusy(isBusy) {
  isClientExerciseNameMutating = isBusy;
  const correctionInput = document.getElementById("client-exercise-name-correction");
  const correctButton = document.getElementById("correct-client-exercise-name");
  const deleteButton = document.getElementById("delete-client-exercise-name");

  document.querySelectorAll("[data-client-exercise-name-key]").forEach((button) => {
    button.disabled = isBusy;
  });
  if (correctionInput) {
    correctionInput.disabled = isBusy || !selectedClientExerciseNameKey;
  }
  if (correctButton) {
    correctButton.disabled = isBusy;
  }
  if (deleteButton) {
    deleteButton.disabled = isBusy || !selectedClientExerciseNameKey;
  }

  if (!isBusy) {
    syncClientExerciseNameCorrectionButton();
  }
}

async function correctSelectedClientExerciseName() {
  const program = selectedProgram();
  const clientEmail = normalizeEmail(program?.client_email);
  const group = selectedClientExerciseNameGroup();
  const input = document.getElementById("client-exercise-name-correction");
  const correctedName = String(input?.value || "").trim().replace(/\s+/g, " ");

  if (isClientExerciseNameMutating || isClientExerciseNameLoading) {
    return;
  }

  if (!coachSupabase || !clientEmail || !group) {
    clientExerciseNameStatus("Choose a client exercise name first.");
    return;
  }

  if (
    correctedName.length < 2 ||
    correctedName.length > 120 ||
    correctedName === group.name
  ) {
    clientExerciseNameStatus("Enter a different corrected exercise name.");
    return;
  }

  const clientName = program?.client_name || clientEmail;
  const confirmed = window.confirm(
    `Fix “${group.name}” to “${correctedName}” everywhere in ${clientName}'s saved workout history?\n\nWeights, reps, dates, notes, and progress will be preserved.`
  );

  if (!confirmed) {
    clientExerciseNameStatus("Spelling correction canceled.");
    return;
  }

  setClientExerciseNameManagerBusy(true);
  clientExerciseNameStatus(`Correcting ${group.name}…`);

  try {
    const { data, error } = await coachSupabase.rpc("correct_client_exercise_name", {
      target_client_email: clientEmail,
      previous_exercise_name: group.name,
      corrected_exercise_name: correctedName
    });

    if (error) {
      throw error;
    }

    const affectedCount = Number(data || 0);
    selectedClientExerciseNameKey = normalizeClientExerciseName(correctedName);
    await Promise.all([
      loadTrainingLogsForEmail(clientEmail),
      loadClientCustomExerciseNames(clientEmail)
    ]);
    clientExerciseNameStatus(
      affectedCount > 0
        ? `${affectedCount} saved set${affectedCount === 1 ? "" : "s"} corrected to ${correctedName}.`
        : "That spelling was already corrected."
    );
  } catch (error) {
    clientExerciseNameStatus(error?.message || "The exercise name could not be corrected.");
  } finally {
    setClientExerciseNameManagerBusy(false);
  }
}

async function deleteSelectedClientExerciseName() {
  const program = selectedProgram();
  const clientEmail = normalizeEmail(program?.client_email);
  const group = selectedClientExerciseNameGroup();

  if (isClientExerciseNameMutating || isClientExerciseNameLoading) {
    return;
  }

  if (!coachSupabase || !clientEmail || !group) {
    clientExerciseNameStatus("Choose a client exercise name first.");
    return;
  }

  const clientName = program?.client_name || clientEmail;
  const confirmed = window.confirm(
    `Permanently delete ${group.logs.length} saved custom-workout set${group.logs.length === 1 ? "" : "s"} named “${group.name}” for ${clientName}?\n\nThis removes their weights and reps from workout history and progress. It cannot be undone.`
  );

  if (!confirmed) {
    clientExerciseNameStatus("Permanent deletion canceled.");
    return;
  }

  setClientExerciseNameManagerBusy(true);
  clientExerciseNameStatus(`Deleting saved sets for ${group.name}…`);

  try {
    const { data, error } = await coachSupabase.rpc("delete_client_custom_exercise_history", {
      target_client_email: clientEmail,
      exercise_name_to_delete: group.name
    });

    if (error) {
      throw error;
    }

    const affectedCount = Number(data || 0);
    selectedClientExerciseNameKey = "";
    await Promise.all([
      loadTrainingLogsForEmail(clientEmail),
      loadClientCustomExerciseNames(clientEmail)
    ]);
    clientExerciseNameStatus(
      affectedCount > 0
        ? `${affectedCount} saved custom-workout set${affectedCount === 1 ? "" : "s"} permanently deleted.`
        : "Those saved sets were already removed."
    );
  } catch (error) {
    clientExerciseNameStatus(error?.message || "The saved exercise data could not be deleted.");
  } finally {
    setClientExerciseNameManagerBusy(false);
  }
}

function handleClientExerciseNameManager() {
  const list = document.getElementById("client-exercise-name-list");
  const correctionInput = document.getElementById("client-exercise-name-correction");
  const correctButton = document.getElementById("correct-client-exercise-name");
  const deleteButton = document.getElementById("delete-client-exercise-name");

  if (!list || !correctionInput || !correctButton || !deleteButton) {
    return;
  }

  list.addEventListener("click", (event) => {
    if (isClientExerciseNameMutating) {
      return;
    }

    const button = event.target.closest("[data-client-exercise-name-key]");

    if (!button) {
      return;
    }

    selectedClientExerciseNameKey = button.dataset.clientExerciseNameKey || "";
    renderClientCustomExerciseNames();
    Array.from(list.querySelectorAll("[data-client-exercise-name-key]"))
      .find((row) => row.dataset.clientExerciseNameKey === selectedClientExerciseNameKey)
      ?.focus();
    clientExerciseNameStatus(`Managing ${selectedClientExerciseNameGroup()?.name || "client exercise"}.`);
  });

  correctionInput.addEventListener("input", syncClientExerciseNameCorrectionButton);
  correctButton.addEventListener("click", correctSelectedClientExerciseName);
  deleteButton.addEventListener("click", deleteSelectedClientExerciseName);
}

function uploadedExerciseDemoUrl(value) {
  try {
    const url = new URL(value);
    const storageOrigin = new URL(window.FWB_SUPABASE_CONFIG.url).origin;
    return url.protocol === "https:" && url.origin === storageOrigin
      && !url.username && !url.password
      && /^\/storage\/v1\/object\/public\/exercise-videos\/[a-z0-9/-]+\.(mp4|mov|m4v|webm)$/i.test(url.pathname)
      ? url.href : "";
  } catch {
    return "";
  }
}

function trustedExerciseImageUrl(value) {
  try {
    const url = new URL(value);
    const storageOrigin = new URL(window.FWB_SUPABASE_CONFIG.url).origin;
    const storageImage = url.origin === storageOrigin
      && (/^\/storage\/v1\/object\/public\/exercise-images\/approved\/[a-z0-9/-]+\.(png|jpe?g|webp)$/i.test(url.pathname)
        || /^\/storage\/v1\/object\/public\/exercise-images\/anatomy\/\d{4}-\d{2}-\d{2}\/[a-z0-9-]+\.webp$/i.test(url.pathname));
    const siteImage = url.origin === "https://benjaminbenz.com"
      && /^\/images\/exercises\/[a-z0-9/-]+\.(png|jpe?g|webp)$/i.test(url.pathname);
    return url.protocol === "https:" && !url.username && !url.password && (storageImage || siteImage) ? url.href : "";
  } catch {
    return "";
  }
}

function exerciseLibraryAnimationUrl(value) {
  try {
    const url = new URL(value);
    const storageOrigin = new URL(window.FWB_SUPABASE_CONFIG.url).origin;
    return url.protocol === "https:" && url.origin === storageOrigin
      && !url.username && !url.password
      && /^\/storage\/v1\/object\/public\/exercise-images\/approved\/\d{4}-\d{2}-\d{2}\/motion-webp\/[a-z0-9-]+\.webp$/i.test(url.pathname)
      ? url.href : "";
  } catch {
    return "";
  }
}

function exerciseVideoFileDetails(file) {
  const types = { mp4: "video/mp4", mov: "video/quicktime", m4v: "video/x-m4v", webm: "video/webm" };
  const extension = String(file?.name || "").split(".").pop().toLowerCase();
  const contentType = types[extension];
  if (!contentType || (file.type && file.type !== "application/octet-stream" && !Object.values(types).includes(file.type))) {
    throw new Error("Choose an MP4, MOV, M4V, or WebM video.");
  }
  if (!file.size || file.size > 50 * 1024 * 1024) {
    throw new Error("Choose a video between 1 byte and 50 MB.");
  }
  return { extension, contentType };
}

function renderExerciseVideoPreview() {
  const input = document.getElementById("exercise-library-video");
  const preview = document.getElementById("exercise-library-video-preview");
  const imagePreview = document.getElementById("exercise-library-image-preview");
  const status = document.getElementById("exercise-library-video-status");
  const cancel = document.getElementById("clear-exercise-library-video");
  if (!input || !preview || !imagePreview || !status || !cancel) return;

  preview.pause();
  preview.removeAttribute("src");
  imagePreview.removeAttribute("src");
  imagePreview.hidden = true;
  if (exerciseVideoPreviewUrl) URL.revokeObjectURL(exerciseVideoPreviewUrl);
  exerciseVideoPreviewUrl = "";
  const file = input.files?.[0];
  const savedUrl = uploadedExerciseDemoUrl(document.getElementById("exercise-library-demo").value.trim());
  const savedImageUrl = trustedExerciseImageUrl(document.getElementById("exercise-library-image").value.trim());
  let src = savedUrl;
  let imageSrc = savedImageUrl;
  status.textContent = savedImageUrl ? "Exercise image attached." : savedUrl ? "Uploaded demo attached." : "";
  if (file) {
    try {
      exerciseVideoFileDetails(file);
      exerciseVideoPreviewUrl = URL.createObjectURL(file);
      src = exerciseVideoPreviewUrl;
      imageSrc = "";
      status.textContent = `${file.name} · ${(file.size / 1024 / 1024).toFixed(1)} MB · Ready to save`;
    } catch (error) {
      input.value = "";
      status.textContent = error.message;
    }
  }
  cancel.hidden = !input.files?.length;
  preview.hidden = !src || Boolean(imageSrc);
  imagePreview.hidden = !imageSrc;
  if (imageSrc) {
    imagePreview.src = imageSrc;
  } else {
    if (src) preview.src = src;
    preview.load();
  }
}

async function saveExerciseLibraryRecord(payload, id, file) {
  let uploadedPath = "";
  if (file) {
    const { extension, contentType } = exerciseVideoFileDetails(file);
    uploadedPath = `${id || crypto.randomUUID()}/${crypto.randomUUID()}.${extension}`;
    exerciseLibraryStatus("Uploading video… Keep this page open until saving finishes.");
    const bucket = coachSupabase.storage.from("exercise-videos");
    const { error } = await bucket.upload(uploadedPath, file, { contentType, upsert: false });
    if (error) throw new Error(`Video upload failed: ${error.message}. Your exercise has not been changed. Try saving again.`);
    payload.demo_url = bucket.getPublicUrl(uploadedPath).data.publicUrl;
  }

  exerciseLibraryStatus("Saving exercise…");
  const request = id
    ? coachSupabase.from("exercise_library").update(payload).eq("id", id)
    : coachSupabase.from("exercise_library").insert(payload);
  const { data, error } = await request.setHeader("x-fwb-recovery-catalog", "1").select("*").single();
  if (error) {
    // Only remove a new upload after a definite database rejection. A lost
    // response can still mean the save committed; keep that video's URL alive.
    if (uploadedPath && /^[0-9A-Z]{5}$/.test(error.code || "")) {
      await coachSupabase.storage.from("exercise-videos").remove([uploadedPath]).catch(() => {});
    }
    throw error;
  }
  // Keep older demos: previously saved workout plans may still link to them.
  return data;
}

function showExerciseLibraryEditor({ focus = true } = {}) {
  const editor = document.getElementById("coach-exercise-editor");
  if (editor) editor.open = true;
  if (focus) document.getElementById("exercise-library-name")?.focus();
}

function fillExerciseLibraryEditor(record = null) {
  const values = record || {
    name: "",
    primary_muscle: "chest",
    equipment: "bodyweight",
    difficulty: "beginner",
    secondary_muscles: [],
    aliases: [],
    movement_pattern: "",
    substitution_group: "",
    default_sets: 3,
    default_reps: "8–12",
    default_rest_seconds: 90,
    demo_url: "",
    image_url: "",
    instructions: "",
    is_approved: true,
    is_active: true
  };

  selectedExerciseLibraryId = record?.id || "";
  document.getElementById("exercise-library-name").value = values.name || "";
  document.getElementById("exercise-library-primary").value = values.primary_muscle || "chest";
  document.getElementById("exercise-library-equipment").value = values.equipment || "bodyweight";
  document.getElementById("exercise-library-difficulty").value = values.difficulty || "beginner";
  document.getElementById("exercise-library-secondary").value = (values.secondary_muscles || []).join(", ");
  document.getElementById("exercise-library-aliases").value = (values.aliases || []).join(", ");
  document.getElementById("exercise-library-pattern").value = values.movement_pattern || "";
  document.getElementById("exercise-library-substitution").value = values.substitution_group || "";
  document.getElementById("exercise-library-sets").value = values.default_sets || 3;
  document.getElementById("exercise-library-reps").value = values.default_reps || "8–12";
  document.getElementById("exercise-library-rest").value = Number.isFinite(Number(values.default_rest_seconds))
    ? Number(values.default_rest_seconds)
    : 90;
  document.getElementById("exercise-library-demo").value = values.demo_url || "";
  document.getElementById("exercise-library-image").value = values.image_url || "";
  document.getElementById("exercise-library-image-preview").alt = `${values.name || "Exercise"} demo preview`;
  document.getElementById("exercise-library-video").value = "";
  renderExerciseVideoPreview();
  document.getElementById("exercise-library-instructions").value = values.instructions || "";
  document.getElementById("exercise-library-approved").checked = values.is_approved !== false;
  document.getElementById("exercise-library-active").checked = values.is_active !== false;
  exerciseLibraryStatus(record ? `Editing ${record.name}.` : "New exercise ready.");
}

function exerciseLibraryPayload() {
  const name = document.getElementById("exercise-library-name").value.trim();
  const demoUrl = document.getElementById("exercise-library-demo").value.trim();
  const defaultSets = Number(document.getElementById("exercise-library-sets").value || 3);
  const restSeconds = Number(document.getElementById("exercise-library-rest").value || 0);

  if (!name) {
    throw new Error("Add an exercise name before saving.");
  }

  if (demoUrl && !document.getElementById("exercise-library-video").files?.length
      && !/^https:\/\/(www\.)?(youtube\.com|youtu\.be)\//i.test(demoUrl)
      && !uploadedExerciseDemoUrl(demoUrl)) {
    throw new Error("Use a YouTube link or upload a demo video.");
  }

  return {
    name,
    aliases: exerciseLibraryList(document.getElementById("exercise-library-aliases").value),
    primary_muscle: document.getElementById("exercise-library-primary").value,
    secondary_muscles: exerciseLibraryList(document.getElementById("exercise-library-secondary").value),
    equipment: document.getElementById("exercise-library-equipment").value,
    difficulty: document.getElementById("exercise-library-difficulty").value,
    movement_pattern: document.getElementById("exercise-library-pattern").value.trim().toLowerCase(),
    default_sets: Math.min(10, Math.max(1, defaultSets)),
    default_reps: document.getElementById("exercise-library-reps").value.trim() || "8–12",
    default_rest_seconds: Math.min(600, Math.max(0, restSeconds)),
    substitution_group: document.getElementById("exercise-library-substitution").value.trim().toLowerCase(),
    demo_url: demoUrl || null,
    instructions: document.getElementById("exercise-library-instructions").value.trim(),
    is_approved: document.getElementById("exercise-library-approved").checked,
    is_active: document.getElementById("exercise-library-active").checked,
    updated_at: new Date().toISOString()
  };
}

const exerciseLibraryBodyPartGroups = [
  { key: "chest", label: "Chest", muscles: ["chest"] },
  { key: "back", label: "Back", muscles: ["back", "lats"] },
  { key: "shoulders", label: "Shoulders", muscles: ["shoulders"] },
  { key: "arms", label: "Arms", muscles: ["biceps", "triceps"] },
  { key: "legs", label: "Legs", muscles: ["quads", "hamstrings", "glutes", "calves", "adductors"] },
  { key: "core", label: "Core", muscles: ["core"] },
  { key: "full-body", label: "Full body", muscles: ["full_body"] },
  { key: "other", label: "Other", muscles: [] }
];

function exerciseLibraryBodyParts(record = {}) {
  const muscles = [record.primary_muscle, ...(record.secondary_muscles || [])]
    .map((muscle) => String(muscle || "").trim().toLowerCase())
    .filter(Boolean);
  const groups = exerciseLibraryBodyPartGroups.filter((group) => (
    group.key !== "other" && group.muscles.some((muscle) => muscles.includes(muscle))
  ));

  return groups.length ? groups : [exerciseLibraryBodyPartGroups.at(-1)];
}

function exerciseLibraryCardMarkup(record) {
  return `
    <article class="exercise-library-card${record.id === selectedExerciseLibraryId ? " is-selected" : ""}">
      ${exerciseLibraryMediaMarkup(record)}
      <button class="exercise-library-card-select" type="button" data-exercise-library-id="${escapeHtml(record.id)}" aria-pressed="${record.id === selectedExerciseLibraryId}">
        <span class="exercise-library-card-heading">
          <span>
            <strong>${escapeHtml(record.name)}</strong>
            <small>${escapeHtml(exerciseLibraryLabel(record.primary_muscle))}</small>
          </span>
          <i aria-hidden="true">↗</i>
        </span>
        <span class="exercise-library-card-meta">
          <small>${escapeHtml(exerciseLibraryLabel(record.equipment))}</small>
          <small>${escapeHtml(exerciseLibraryLabel(record.difficulty))}</small>
          <small>${escapeHtml(record.default_sets || 3)} × ${escapeHtml(record.default_reps || "8–12")}</small>
        </span>
        ${record.instructions ? `<span class="exercise-library-card-instructions">${escapeHtml(record.instructions)}</span>` : ""}
        <span class="exercise-library-badges">
          ${exerciseLibraryAnimationUrl(record.motion_url) ? '<small class="has-demo">Animation</small>'
            : exerciseLibraryHasVideo(record) ? '<small class="has-demo">Video</small>' : ""}
          ${record.is_approved ? '<small class="is-approved">Approved</small>' : '<small>Hidden</small>'}
          ${record.is_active ? "" : '<small>Archived</small>'}
        </span>
      </button>
    </article>
  `;
}

function exerciseLibraryGroupedMarkup(records = []) {
  const grouped = new Map(exerciseLibraryBodyPartGroups.map((group) => [group.key, []]));

  records.forEach((record) => {
    exerciseLibraryBodyParts(record).forEach((group) => grouped.get(group.key).push(record));
  });

  return exerciseLibraryBodyPartGroups.map((group) => {
    const groupRecords = grouped.get(group.key);
    if (!groupRecords.length) return "";
    const headingId = `exercise-library-group-${group.key}`;

    return `
      <section class="exercise-library-group" aria-labelledby="${headingId}" data-exercise-library-group="${group.key}">
        <div class="exercise-library-group-heading">
          <h4 id="${headingId}">${group.label}</h4>
          <span>${groupRecords.length} ${groupRecords.length === 1 ? "exercise" : "exercises"}</span>
        </div>
        <div class="exercise-library-group-list">
          ${groupRecords.map(exerciseLibraryCardMarkup).join("")}
        </div>
      </section>
    `;
  }).join("");
}

function renderExerciseLibrary() {
  const list = document.getElementById("exercise-library-list");
  const count = document.getElementById("exercise-library-count");
  const title = document.getElementById("exercise-library-view-title");
  const videoCount = document.getElementById("exercise-library-video-count");
  const uploadVideoButton = document.getElementById("exercise-library-upload-video");
  const searchInput = document.getElementById("exercise-library-search");

  if (!list || !count) {
    return;
  }

  const videoRecords = exerciseLibraryRecords.filter(exerciseLibraryHasVideo);
  const catalog = exerciseLibraryView === "videos" ? videoRecords : exerciseLibraryRecords;
  const term = exerciseLibrarySearchTerm.trim().toLowerCase();
  const visible = catalog.filter((record) => {
    if (!term) {
      return true;
    }

    return [
      record.name,
      record.primary_muscle,
      record.equipment,
      record.difficulty,
      record.movement_pattern,
      ...(record.aliases || [])
    ].join(" ").toLowerCase().includes(term);
  });

  document.querySelectorAll("[data-exercise-library-view]").forEach((button) => {
    const selected = button.dataset.exerciseLibraryView === exerciseLibraryView;
    button.classList.toggle("is-selected", selected);
    button.setAttribute("aria-selected", String(selected));
    button.tabIndex = selected ? 0 : -1;
  });
  if (title) title.textContent = exerciseLibraryView === "videos" ? "Exercise videos" : "Exercise cards";
  if (videoCount) videoCount.textContent = String(videoRecords.length);
  if (uploadVideoButton) uploadVideoButton.hidden = exerciseLibraryView !== "videos";
  if (searchInput) searchInput.placeholder = exerciseLibraryView === "videos"
    ? "Search videos..."
    : "Name, muscle, equipment...";
  count.textContent = `${visible.length} of ${catalog.length} ${exerciseLibraryView === "videos" ? "videos" : "exercises"}`;
  list.innerHTML = visible.length > 0
    ? exerciseLibraryGroupedMarkup(visible)
    : `<p class="exercise-library-empty">${exerciseLibraryView === "videos"
      ? (term ? "No videos match that search." : "No exercise videos have been added yet.")
      : "No exercises match that search."}</p>`;
}

async function loadExerciseLibrary() {
  const count = document.getElementById("exercise-library-count");

  if (!coachSupabase || !count) {
    return;
  }

  count.textContent = "Loading exercises…";
  const { data, error } = await coachSupabase
    .from("exercise_library")
    .select("*")
    .setHeader("x-fwb-recovery-catalog", "1")
    .order("sort_order", { ascending: true })
    .order("name", { ascending: true });

  if (error) {
    count.textContent = "Exercise library unavailable.";
    exerciseLibraryStatus(error.message);
    return;
  }

  exerciseLibraryRecords = data || [];
  renderExerciseLibrary();
  renderAllClientAddedExercises();
  renderCoachWorkoutExerciseSuggestions();
  renderClientExerciseNameCorrectionOptions();
  renderClientCustomExerciseNames();
}

function handleExerciseLibraryEditor() {
  const saveButton = document.getElementById("save-exercise-library");
  const clearButton = document.getElementById("clear-exercise-library");
  const searchInput = document.getElementById("exercise-library-search");
  const list = document.getElementById("exercise-library-list");
  const viewTabs = document.querySelector(".exercise-library-view-tabs");
  const uploadVideoButton = document.getElementById("exercise-library-upload-video");

  if (!saveButton || !clearButton || !searchInput || !list || !viewTabs || !uploadVideoButton) {
    return;
  }

  clearButton.addEventListener("click", () => {
    if (isExerciseLibrarySaving) return;
    fillExerciseLibraryEditor();
    renderExerciseLibrary();
    showExerciseLibraryEditor();
  });

  searchInput.addEventListener("input", () => {
    exerciseLibrarySearchTerm = searchInput.value;
    renderExerciseLibrary();
  });

  viewTabs.addEventListener("click", (event) => {
    const button = event.target.closest("[data-exercise-library-view]");
    const nextView = button?.dataset.exerciseLibraryView;
    if (!["cards", "videos"].includes(nextView) || nextView === exerciseLibraryView) return;
    exerciseLibraryView = nextView;
    renderExerciseLibrary();
  });

  viewTabs.addEventListener("keydown", (event) => {
    if (!["ArrowLeft", "ArrowRight"].includes(event.key)) return;
    event.preventDefault();
    exerciseLibraryView = exerciseLibraryView === "cards" ? "videos" : "cards";
    renderExerciseLibrary();
    viewTabs.querySelector(`[data-exercise-library-view="${exerciseLibraryView}"]`)?.focus();
  });

  uploadVideoButton.addEventListener("click", () => {
    if (isExerciseLibrarySaving) return;
    if (!selectedExerciseLibraryId) {
      fillExerciseLibraryEditor();
      renderExerciseLibrary();
    }
    exerciseLibraryStatus(selectedExerciseLibraryId
      ? "Choose a replacement demo video, then save the exercise."
      : "Choose a demo video, finish the exercise details, then save.");
    showExerciseLibraryEditor({ focus: false });
    document.getElementById("exercise-library-video").click();
  });

  list.addEventListener("click", (event) => {
    if (isExerciseLibrarySaving) return;
    const motionButton = event.target.closest("[data-exercise-library-motion-url]");

    if (motionButton) {
      const animationUrl = exerciseLibraryAnimationUrl(motionButton.dataset.exerciseLibraryMotionUrl);
      const artworkUrl = trustedExerciseImageUrl(motionButton.dataset.exerciseLibraryImageUrl);
      const image = motionButton.querySelector("img");
      const media = motionButton.closest(".exercise-library-card-media");
      if (!animationUrl || !artworkUrl || !image || !media) return;
      const playing = motionButton.dataset.exerciseLibraryMotionPlaying !== "true";
      const name = motionButton.closest(".exercise-library-card")
        ?.querySelector(".exercise-library-card-heading strong")?.textContent || "exercise";
      motionButton.dataset.exerciseLibraryMotionPlaying = String(playing);
      motionButton.setAttribute("aria-pressed", String(playing));
      motionButton.setAttribute("aria-label", playing
        ? `Show full ${name} card` : `Play ${name} start and end animation`);
      motionButton.querySelector("strong").textContent = playing ? "Show full card" : "Play start/end animation";
      media.classList.toggle("is-motion-playing", playing);
      image.onerror = playing ? () => {
        image.onerror = null;
        image.src = artworkUrl;
        media.classList.remove("is-motion-playing");
        motionButton.dataset.exerciseLibraryMotionPlaying = "false";
        motionButton.setAttribute("aria-pressed", "false");
        motionButton.setAttribute("aria-label", `Play ${name} start and end animation`);
        motionButton.querySelector("strong").textContent = "Play start/end animation";
      } : null;
      image.src = playing ? animationUrl : artworkUrl;
      return;
    }

    const videoButton = event.target.closest("[data-exercise-library-youtube-id]");

    if (videoButton) {
      const youtubeId = videoButton.dataset.exerciseLibraryYoutubeId || "";
      const media = videoButton.closest(".exercise-library-card-media");
      if (!media || !/^[a-zA-Z0-9_-]{6,15}$/.test(youtubeId)) return;
      media.innerHTML = `
        <iframe
          src="https://www.youtube-nocookie.com/embed/${encodeURIComponent(youtubeId)}?autoplay=1&amp;rel=0"
          title="Exercise demo video"
          loading="lazy"
          allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
          allowfullscreen
        ></iframe>
        <span class="exercise-library-card-brand" aria-hidden="true">FWB</span>
      `;
      return;
    }

    const button = event.target.closest("[data-exercise-library-id]");
    const record = exerciseLibraryRecords.find((item) => item.id === button?.dataset.exerciseLibraryId);

    if (record) {
      fillExerciseLibraryEditor(record);
      renderExerciseLibrary();
      showExerciseLibraryEditor();
    }
  });

  document.getElementById("exercise-library-video").addEventListener("change", renderExerciseVideoPreview);
  document.getElementById("exercise-library-demo").addEventListener("input", renderExerciseVideoPreview);
  document.getElementById("clear-exercise-library-video").addEventListener("click", () => {
    document.getElementById("exercise-library-video").value = "";
    renderExerciseVideoPreview();
  });

  saveButton.addEventListener("click", async () => {
    if (isExerciseLibrarySaving) return;
    isExerciseLibrarySaving = true;
    const controls = [...document.querySelectorAll(".exercise-library-editor input, .exercise-library-editor textarea, .exercise-library-editor select, .exercise-library-editor button"), clearButton];
    const disabledStates = controls.map((control) => control.disabled);
    controls.forEach((control) => { control.disabled = true; });
    saveButton.textContent = "Saving…";
    exerciseLibraryStatus("Saving exercise…");

    try {
      const payload = exerciseLibraryPayload();
      const file = document.getElementById("exercise-library-video").files?.[0];
      const data = await saveExerciseLibraryRecord(payload, selectedExerciseLibraryId, file);

      selectedExerciseLibraryId = data.id;
      await loadExerciseLibrary();
      fillExerciseLibraryEditor(data);
      renderExerciseLibrary();
      exerciseLibraryStatus(`${data.name} is saved and shared with clients.`);
    } catch (error) {
      exerciseLibraryStatus(error.message || "The exercise could not be saved.");
    } finally {
      isExerciseLibrarySaving = false;
      controls.forEach((control, index) => { control.disabled = disabledStates[index]; });
      saveButton.textContent = "Save exercise";
    }
  });
}

async function loadClientAccessRequests() {
  const list = document.getElementById("coach-access-request-list");
  if (!list || !coachSupabase) return;
  const loadVersion = ++clientAccessRequestsLoadVersion;
  list.textContent = "Loading requests…";
  const { data, count, error } = await coachSupabase
    .from("client_access_requests")
    .select("id,name,email,phone,goals,created_at", { count: "exact" })
    .eq("status", "pending")
    .order("created_at", { ascending: false });
  if (loadVersion !== clientAccessRequestsLoadVersion) return;
  if (error) {
    list.textContent = "Sign-up requests are unavailable. Please refresh or try again later.";
    return;
  }
  const homeCount = document.getElementById("coach-home-pending-approvals-count");
  if (homeCount) {
    const pendingCount = count ?? data?.length ?? 0;
    homeCount.textContent = pendingCount;
    homeCount.closest("button").hidden = pendingCount === 0;
  }

  list.replaceChildren();
  if (!data?.length) {
    const empty = document.createElement("p");
    empty.className = "empty-state";
    empty.textContent = "No requests need review.";
    list.append(empty);
    return;
  }
  data.forEach((request) => {
    const row = document.createElement("article");
    row.className = "coach-access-request";
    const name = document.createElement("strong");
    name.textContent = request.name;
    const details = document.createElement("span");
    details.textContent = [request.email, request.phone, new Date(request.created_at).toLocaleDateString()]
      .filter(Boolean).join(" · ");
    row.append(name, details);
    if (request.goals) {
      const goals = document.createElement("p");
      goals.textContent = request.goals;
      row.append(goals);
    }
    const actions = document.createElement("div");
    actions.className = "coach-access-request-actions";
    const approve = document.createElement("button");
    approve.type = "button";
    approve.className = "button button-dark";
    approve.textContent = "Review & invite";
    approve.addEventListener("click", () => {
      pendingSignupApproval = request;
      openInviteClientModal(approve);
      const form = document.getElementById("program-editor");
      form.elements.invite_client_email.value = request.email;
      form.elements.invite_client_name.value = request.name;
      form.elements.invite_client_phone.value = request.phone || "";
      setClientInviteBusy(false);
      inviteStatus("Review the details, then send the email invitation to approve access.");
    });
    const decline = document.createElement("button");
    decline.type = "button";
    decline.className = "button button-ghost";
    decline.textContent = "Decline";
    decline.addEventListener("click", async () => {
      if (!window.confirm(`Decline ${request.name}'s sign-up request?`)) return;
      approve.disabled = true;
      decline.disabled = true;
      const { data: userData } = await coachSupabase.auth.getUser();
      const { data: updated, error: updateError } = await coachSupabase
        .from("client_access_requests")
        .update({ status: "declined", decided_at: new Date().toISOString(), decided_by: userData.user?.id })
        .eq("id", request.id).eq("status", "pending").select("id").maybeSingle();
      if (updateError || !updated) {
        adminStatus("Could not decline the request. Refresh and try again.");
        approve.disabled = false;
        decline.disabled = false;
        return;
      }
      adminStatus(`Declined ${request.name}'s request.`);
      await loadClientAccessRequests();
    });
    actions.append(approve, decline);
    row.append(actions);
    list.append(row);
  });
}

async function markSignupRequestApproved() {
  if (!pendingSignupApproval) return true;
  const request = pendingSignupApproval;
  const form = document.getElementById("program-editor");
  if (normalizeEmail(form.elements.invite_client_email.value) !== normalizeEmail(request.email)) {
    inviteStatus("The invite email changed. Use the original request email to approve this request.");
    return false;
  }
  const { data: userData } = await coachSupabase.auth.getUser();
  const { data, error } = await coachSupabase.from("client_access_requests")
    .update({ status: "approved", decided_at: new Date().toISOString(), decided_by: userData.user?.id })
    .eq("id", request.id).eq("status", "pending").select("id").maybeSingle();
  if (error || !data) {
    inviteStatus("Invite sent, but the request could not be marked approved. Refresh the queue before retrying.");
    adminStatus("Invite sent, but the sign-up request still needs a status update.");
    return false;
  }
  pendingSignupApproval = null;
  await loadClientAccessRequests();
  return true;
}

async function showAdminWorkspace(user) {
  const workspace = document.getElementById("coach-admin-workspace");
  const signOutButton = document.querySelector("[data-coach-sign-out]");

  if (!isCoachEmail(user.email)) {
    if (coachSupabase) {
      await coachSupabase.auth.signOut();
    }

    sendToCoachLogin();
    return;
  }

  if (workspace) {
    workspace.hidden = false;
    syncCoachAdminMobileNavigationMount();
  }

  if (activeAdminTab === "clients" && requestedCoachClientsSection() === "approvals") {
    document.getElementById("coach-access-requests-title")?.focus({ preventScroll: true });
  }

  if (signOutButton) {
    signOutButton.hidden = false;
  }

  initializeCoachMessages(user);
  if (activeAdminTab === "home") {
    void refreshCoachAlexHistory();
    void loadCoachSpotterSummary();
  }
  if (activeAdminTab === "session-counts") refreshSelectedCoachSessions();

  await Promise.all([
    loadPrograms(),
    loadClientAccessRequests(),
    loadExerciseLibrary(),
    initializeCoachNotifications(user)
  ]);
}

function initializeCoachMessages(user) {
  const root = document.querySelector("[data-coach-messages]");
  if (!root || !user?.id || !coachSupabase || !window.FWBCoachMessages) return;
  coachMessagesController?.destroy();
  coachMessagesController = window.FWBCoachMessages.createController({
    supabaseClient: coachSupabase, user, role: "coach", root,
    unreadBadges: document.querySelectorAll("[data-coach-message-unread]")
  });
  coachMessagesController.setActive(activeAdminTab === "inbox");
}

function updateCoachActivityWorkouts() {
  if (!coachNotificationsController) return;

  const clients = new Map(activeClientPrograms().map((program) => [normalizeEmail(program.client_email), program]));
  const workouts = [...latestWorkoutByClient().values()]
    .filter((workout) => clients.has(workout.client_email))
    .slice(0, 8)
    .map((workout) => ({
      ...workout,
      client_name: clients.get(workout.client_email).client_name || workout.client_email
    }));

  coachNotificationsController.setCoachWorkouts(workouts);
}

function resolveCoachActivityCommentClient(row, actionUrl) {
  const email = normalizeEmail(row.coach_workout_email || row.metadata?.client_email);
  const destination = new URL(actionUrl, window.location.origin);
  const id = destination.origin === window.location.origin && destination.pathname === "/coach-admin.html"
    ? destination.searchParams.get("client")
    : null;
  const linked = id ? programs.find((program) => String(program.id) === id) : null;
  const linkedEmail = normalizeEmail(linked?.client_email);
  if (id && (!linkedEmail || (email && linkedEmail !== email))) return null;
  const clientEmail = email || linkedEmail;
  return clientEmail ? activeClientPrograms().find((program) => normalizeEmail(program.client_email) === clientEmail) || null : null;
}

async function initializeCoachNotifications(user) {
  const root = document.querySelector("[data-web-notifications]");
  const feedStatus = root?.querySelector("[data-web-notification-status]");
  const settingsStatus = root?.querySelector("[data-web-notification-settings-status]");
  const factory = window.FWBWebNotifications?.createController;

  if (!root || !user?.id) {
    return;
  }

  if (!coachSupabase || typeof factory !== "function") {
    if (feedStatus) feedStatus.textContent = "Activity is temporarily unavailable. Refresh and try again.";
    if (settingsStatus) settingsStatus.textContent = "Notification settings are temporarily unavailable. Refresh and try again.";
    return;
  }

  coachNotificationsController = factory({
    supabaseClient: coachSupabase,
    user,
    role: "coach",
    root,
    unreadBadges: document.querySelectorAll("[data-web-notification-unread]"),
    coachWorkoutLogsUrl(email) {
      const program = activeClientPrograms().find((item) => normalizeEmail(item.client_email) === email);
      return program?.id ? `/coach-admin.html?tab=logs&client=${encodeURIComponent(program.id)}` : "";
    },
    openCoachWorkoutLogs(email) {
      openCoachHomeClientSection(email, "logs");
    },
    coachActivityCommentClient: openCoachActivityComment ? resolveCoachActivityCommentClient : null,
    openCoachActivityComment
  });
  updateCoachActivityWorkouts();

  try {
    await coachNotificationsController.init();
  } catch (_error) {
    if (feedStatus) feedStatus.textContent = "Could not load recent activity. Refresh and try again.";
    if (settingsStatus) settingsStatus.textContent = "Could not load notification settings. Refresh and try again.";
  }
}

function handleAdminTabs() {
  const tabs = document.querySelectorAll("[data-admin-tab]");

  if (tabs.length === 0) {
    return;
  }

  tabs.forEach((button) => {
    button.addEventListener("click", () => {
      closeCoachAdminSidebarDrawer({ restoreFocus: true });
      if (button.dataset.adminTab === "notifications") openCoachActivity();
      else if (button.dataset.adminTab === "session-counts") {
        setAdminTab("session-counts");
        const heading = document.getElementById("coach-session-count-title");
        heading?.focus({ preventScroll: true });
        heading?.scrollIntoView({ block: "start" });
      }
      else setAdminTab(button.dataset.adminTab);
    });
  });

  setAdminTab(activeAdminTab, { clientSection: requestedCoachClientsSection() });
}

function openCoachHomeClientSection(email, tabName) {
  const normalizedEmail = normalizeEmail(email);
  const program = activeClientPrograms().find((item) => normalizeEmail(item.client_email) === normalizedEmail);

  if (!program) {
    adminStatus("That client is no longer active.");
    renderCoachHome();
    return;
  }

  fillForm(program);
  renderClientList();
  setAdminTab(tabName);
  adminStatus("Ready.");
  window.requestAnimationFrame(() => {
    document.querySelector(`[data-admin-panel="${tabName}"]`)?.scrollIntoView({ behavior: "smooth", block: "start" });
  });
}

function openCoachActivity() {
  if (activeAdminTab !== "notifications") setAdminTab("notifications");
  const heading = document.getElementById("coach-notification-title");
  heading?.focus({ preventScroll: true });
  heading?.scrollIntoView({ block: "start" });
}

function openCoachSettings() {
  setAdminTab("settings");
  const heading = document.getElementById("coach-settings-title");
  heading?.focus({ preventScroll: true });
  heading?.scrollIntoView({ block: "start" });
}

function handleCoachActivityDesk() {
  const desk = document.querySelector(".coach-activity-desk");
  const list = desk?.querySelector("[data-web-notification-list]");
  if (!list) return;

  const filters = desk.querySelectorAll("[data-coach-activity-filter]");
  const empty = desk.querySelector("[data-coach-activity-filter-empty]");
  let selected = "all";

  const applyFilter = () => {
    let visible = 0;
    for (const item of list.children) {
      const kind = item.dataset.webNotificationKind;
      const matches = selected === "all"
        || (selected === "workouts" && kind === "workout_completed")
        || (selected === "checkins" && (
          kind === "weekly_check_in"
          || kind === "check_in_submitted"
          || item.querySelector('[data-web-notification-icon="checkin"]')
        ));
      item.hidden = !matches;
      if (!item.hidden) visible++;
    }
    empty.hidden = selected === "all" || !list.childElementCount || visible > 0;
  };

  filters.forEach((button) => {
    button.addEventListener("click", () => {
      selected = button.dataset.coachActivityFilter;
      filters.forEach((filter) => filter.setAttribute("aria-pressed", String(filter === button)));
      empty.textContent = selected === "workouts"
        ? "No workouts in recent activity."
        : "No check-ins in recent activity.";
      applyFilter();
    });
  });
  new MutationObserver(applyFilter).observe(list, { childList: true });
}

function openCoachHomeShortcut(destination) {
  if (destination === "clients") {
    showingArchivedClients = false;
    coachClientsView = "personal_training";
    clientSearchTerm = "";
    const input = document.getElementById("client-search-input");
    if (input) input.value = "";
    closeClientSuggestions();
    renderClientList();
    setAdminTab("clients");
    input?.focus();
    return;
  }

  if (destination === "workouts") {
    openCoachActivity();
    return;
  }

  const targetIds = {
    sessions: "coach-home-sheets-title",
    approvals: "coach-access-requests-title",
    attention: document.querySelector?.("#coach-home-membership-requests .coach-home-list-row") ? "coach-home-membership-title" : "coach-home-session-alert-title"
  };
  const target = document.getElementById(targetIds[destination]);
  if (!target) return;
  if (destination === "sessions") {
    setAdminTab("session-counts");
  } else {
    const clientSection = destination === "approvals" ? "approvals"
      : target.id === "coach-home-session-alert-title" ? "sessions"
        : "roster";
    setAdminTab("clients", { clientSection });
  }
  const disclosure = target.closest("details");
  if (disclosure) disclosure.open = true;
  target.focus({ preventScroll: true });
  target.scrollIntoView({
    behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth",
    block: "start"
  });
}

function handleCoachHomeActions() {
  const editor = document.getElementById("program-editor");
  editor?.addEventListener("click", (event) => {
    const shortcut = event.target.closest("[data-coach-home-shortcut]");
    if (shortcut) {
      openCoachHomeShortcut(shortcut.dataset.coachHomeShortcut);
      return;
    }
    const logsButton = event.target.closest("[data-coach-home-open-logs]");
    const sessionsButton = event.target.closest("[data-coach-home-open-sessions]");
    const membershipButton = event.target.closest("[data-coach-home-open-membership]");

    if (logsButton) {
      openCoachHomeClientSection(logsButton.dataset.coachHomeOpenLogs, "logs");
      return;
    }

    if (sessionsButton) {
      openCoachHomeClientSection(sessionsButton.dataset.coachHomeOpenSessions, "sessions");
      return;
    }
    if (membershipButton) {
      openCoachHomeClientSection(membershipButton.dataset.coachHomeOpenMembership, "profile");
    }
  });
}

function handleCoachMobileNavigation() {
  const moreButton = document.querySelector("[data-coach-mobile-more-open]");
  const moreDialog = document.querySelector("[data-coach-mobile-more-dialog]");
  const settingsButton = document.querySelector("[data-coach-home-settings]");
  let moreReturnFocus = null;

  const closeMoreDialog = ({ restoreFocus = true } = {}) => {
    if (!moreDialog?.open) return;
    if (typeof moreDialog.close === "function") moreDialog.close();
    else moreDialog.removeAttribute("open");
    if (restoreFocus) window.requestAnimationFrame(() => moreReturnFocus?.focus({ preventScroll: true }));
  };

  moreButton?.addEventListener("click", () => {
    moreReturnFocus = moreButton;
    if (typeof moreDialog?.showModal === "function") moreDialog.showModal();
    else moreDialog?.setAttribute("open", "");
    window.requestAnimationFrame(() => moreDialog?.querySelector("[data-coach-mobile-more-close]")?.focus({ preventScroll: true }));
  });

  moreDialog?.querySelector("[data-coach-mobile-more-close]")?.addEventListener("click", () => closeMoreDialog());
  moreDialog?.addEventListener("cancel", (event) => {
    event.preventDefault();
    closeMoreDialog();
  });
  moreDialog?.addEventListener("click", (event) => {
    if (event.target === moreDialog) closeMoreDialog();
  });
  moreDialog?.querySelector("[data-coach-mobile-inbox]")?.addEventListener("click", () => {
    closeMoreDialog({ restoreFocus: false });
    const inbox = document.querySelector('[data-admin-panel="inbox"]');
    inbox?.focus({ preventScroll: true });
    inbox?.scrollIntoView({ block: "start" });
  });
  moreDialog?.querySelector("[data-coach-mobile-settings]")?.addEventListener("click", () => {
    closeMoreDialog({ restoreFocus: false });
    openCoachSettings();
  });

  settingsButton?.addEventListener("click", openCoachSettings);

  document.querySelectorAll("[data-client-mobile-destination]").forEach((button) => {
    button.addEventListener("click", () => {
      if (!selectedProgram()) {
        adminStatus("Choose a client first.");
        return;
      }
      const destination = button.dataset.clientMobileDestination;
      setAdminTab(destination);
      const firstPanel = (coachClientPanelGroups[destination] || [destination]).find((name) => name !== "training-nav");
      window.requestAnimationFrame(() => {
        document.querySelector(`[data-admin-panel="${firstPanel}"]`)?.scrollIntoView({ behavior: "smooth", block: "start" });
      });
    });
  });
}

function handleSelectedClientActions() {
  document.getElementById("selected-client-message-button")?.addEventListener("click", () => {
    const program = selectedProgram();
    if (!program?.client_email) return;
    setAdminTab("inbox");
    coachMessagesController?.open(program.client_email, program.client_name);
  });
  const passwordResetButton = document.getElementById("selected-client-password-reset-button");

  passwordResetButton?.addEventListener("click", async () => {
    const program = selectedProgram();
    const email = normalizeEmail(program?.client_email);
    const clientName = program?.client_name || email;

    if (!coachSupabase || !email) {
      adminStatus("Choose a client with an email address first.");
      return;
    }

    if (!window.confirm(`Send a password reset link to ${clientName} at ${email}?`)) {
      return;
    }

    passwordResetButton.disabled = true;
    adminStatus(`Sending password reset link to ${email}...`);

    try {
      const { error } = await coachSupabase.auth.resetPasswordForEmail(email, {
        redirectTo: coachPasswordResetRedirectUrl()
      });

      if (error) {
        adminStatus(error.message || "Could not send the password reset link.");
        return;
      }

      adminStatus(`Password reset link sent to ${email}.`);
    } catch (error) {
      adminStatus(error?.message || "Could not send the password reset link.");
    } finally {
      passwordResetButton.disabled = false;
    }
  });
  const saveProfileButton = document.getElementById("selected-save-profile-button");

  saveProfileButton?.addEventListener("click", () => {
    setAdminTab("profile");
    document.getElementById("save-profile-changes-button")?.click();
  });
}

function handleNutritionEditor() {
  const form = document.getElementById("program-editor");
  const button = document.getElementById("save-nutrition-button");

  ["nutrition_calories", "nutrition_protein", "nutrition_carbs", "nutrition_fat", "nutrition_guide"].forEach((name) => {
    form?.elements[name]?.addEventListener("input", () => {
      renderCoachNutritionPreview(form);
    });
  });

  button?.addEventListener("click", async () => {
    if (!form) {
      return;
    }

    button.disabled = true;
    nutritionStatus("Saving nutrition...");

    const result = await saveProfileChangesFromForm(form);

    if (result.error) {
      nutritionStatus(result.error.message || "Could not save nutrition.");
      button.disabled = false;
      return;
    }

    nutritionStatus("Nutrition saved.");
    const savedId = result.data?.id || form.elements.id.value;
    const savedProgram = programs.find((program) => program.id === savedId);

    if (savedProgram) {
      fillForm(savedProgram);
      updateSelectedClientSummary(savedProgram);
    } else {
      renderCoachNutritionPreview(form);
    }
    button.disabled = false;
  });
}

function handleSessionManualEditor() {
  const form = document.getElementById("program-editor");
  const usedInput = document.getElementById("session-count-used-input");
  const totalInput = document.getElementById("session-count-total-input");
  const datesInput = document.getElementById("session-dates-input");
  const sheetUrlInput = document.getElementById("session-sheet-url-input");
  const button = document.getElementById("save-session-count-button");
  const newPackageButton = document.getElementById("start-new-session-package-button");
  const status = document.getElementById("session-sheet-save-status");

  if (!form || !usedInput || !totalInput || !datesInput || !sheetUrlInput || !button || !newPackageButton) {
    return;
  }

  const syncInputsToForm = () => {
    if (form.elements.session_count_used) {
      form.elements.session_count_used.value = usedInput.value;
    }

    if (form.elements.session_count_total) {
      form.elements.session_count_total.value = totalInput.value;
    }

    if (form.elements.session_dates) {
      form.elements.session_dates.value = datesInput.value;
    }

    if (form.elements.sheet_url) {
      form.elements.sheet_url.value = trustedSheetUrl(sheetUrlInput.value);
    }

    updateSelectedClientSummary(selectedProgram());
  };

  [usedInput, totalInput, datesInput, sheetUrlInput].forEach((input) => {
    input.addEventListener("input", syncInputsToForm);
  });

  button.addEventListener("click", async () => {
    const currentProgram = selectedProgram();

    if (!currentProgram?.id) {
      if (status) {
        status.textContent = "Choose a saved client first.";
      }
      adminStatus("Choose a saved client first.");
      return;
    }

    syncInputsToForm();

    button.disabled = true;
    if (status) {
      status.textContent = "Saving sessions...";
    }
    adminStatus("Saving sessions...");

    const { error } = await saveProfileChangesFromForm(form);

    if (error) {
      if (status) {
        status.textContent = error.message;
      }
      adminStatus(error.message);
      button.disabled = false;
      return;
    }

    if (status) {
      status.textContent = "Sessions saved.";
    }
    adminStatus("Sessions saved.");
    updateSelectedClientSummary(selectedProgram());
    button.disabled = false;
  });

  newPackageButton.addEventListener("click", async () => {
    const currentProgram = selectedProgram();
    const packageTotal = normalizeSessionCount(totalInput.value);

    if (!currentProgram?.id) {
      if (status) {
        status.textContent = "Choose a saved client first.";
      }
      adminStatus("Choose a saved client first.");
      return;
    }

    if (packageTotal <= 0) {
      if (status) {
        status.textContent = "Add the total sessions for the new package first.";
      }
      adminStatus("Add the total sessions for the new package first.");
      totalInput.focus();
      return;
    }

    const confirmed = window.confirm(
      "Start a new package for this client? This will reset sessions used to 0 and clear session dates."
    );

    if (!confirmed) {
      return;
    }

    const currentHistory = sessionPackageHistoryFromForm(form);
    const packageUsed = normalizeSessionCount(usedInput.value);
    const packageDates = sessionPackageDatesFromText(datesInput.value);
    const archivedPackage = {
      label: `Package ${currentHistory.length + 1}`,
      used: packageUsed,
      total: packageTotal,
      dates: packageDates,
      archived_at: new Date().toISOString().slice(0, 10)
    };

    if (form.elements.session_package_history) {
      form.elements.session_package_history.value = sessionPackageHistoryToFormValue([
        archivedPackage,
        ...currentHistory
      ]);
    }

    usedInput.value = "0";
    datesInput.value = "";
    syncInputsToForm();

    newPackageButton.disabled = true;
    button.disabled = true;
    if (status) {
      status.textContent = "Starting new package...";
    }
    adminStatus("Starting new package...");

    const { error } = await saveProfileChangesFromForm(form);

    if (error) {
      if (status) {
        status.textContent = error.message;
      }
      adminStatus(error.message);
      newPackageButton.disabled = false;
      button.disabled = false;
      return;
    }

    if (status) {
      status.textContent = `New ${packageTotal}-session package started.`;
    }
    adminStatus(`New ${packageTotal}-session package started.`);
    updateSelectedClientSummary(selectedProgram());
    newPackageButton.disabled = false;
    button.disabled = false;
  });
}

function handleAdminLiveUpdates() {
  const form = document.getElementById("program-editor");

  if (!form) {
    return;
  }

  form.addEventListener("input", (event) => {
    const name = event.target?.name || "";

    if (name.startsWith("workout_")) {
      updateWorkoutSummaries();
    }

    if ([
      "client_email",
      "client_name",
      "client_phone",
      "initials",
      "program_title",
      "session_count_used",
      "session_count_total",
      "session_dates",
      "sheet_url"
    ].includes(name)) {
      updateSelectedClientSummary();
    }
  });

  form.addEventListener("change", (event) => {
    const name = event.target?.name || "";

    if (name.startsWith("workout_")) {
      updateWorkoutSummaries();
    }

    if (name === "active") {
      updateSelectedClientSummary();
    }

    updateSelectedClientSummary();
  });
}

function handleWorkoutCards() {
  const container = document.getElementById("workout-fields");

  if (!container) {
    return;
  }

  container.addEventListener("click", (event) => {
    const includeLabel = event.target.closest(".workout-include-label");

    if (includeLabel) {
      const input = includeLabel.querySelector("input");

      event.preventDefault();
      event.stopPropagation();

      if (input) {
        input.checked = !input.checked;
        input.dispatchEvent(new Event("change", { bubbles: true }));
      }
    }
  });

  container.addEventListener("toggle", (event) => {
    const openedCard = event.target;

    if (!openedCard.matches?.("[data-workout-card]") || !openedCard.open) {
      return;
    }

    container.querySelectorAll("[data-workout-card]").forEach((card) => {
      if (card !== openedCard) {
        card.open = false;
      }
    });
  }, true);
}

function handleSaveWorkouts() {
  const button = document.getElementById("save-workouts-button");
  const form = document.getElementById("program-editor");

  if (!button || !form) {
    return;
  }

  button.addEventListener("click", async () => {
    button.disabled = true;
    workoutsStatus("Saving workouts...");
    adminStatus("Saving workouts...");

    const { error } = await saveProgramFromForm(form);

    if (error) {
      workoutsStatus(error.message);
      adminStatus(error.message);
      button.disabled = false;
      return;
    }

    workoutsStatus("Workouts saved.");
    adminStatus("Workouts saved.");
    button.disabled = false;
  });
}

function handleCopyWorkouts() {
  const button = document.getElementById("copy-workouts-button");
  const form = document.getElementById("program-editor");

  if (!button || !form) {
    return;
  }

  button.addEventListener("click", async () => {
    const sourceEmail = normalizeEmail(formValue(form, "client_email"));

    if (!sourceEmail) {
      workoutsStatus("Choose or create a client first.");
      return;
    }

    const sourceProgram = {
      ...programFromForm(form),
      id: form.elements.id.value || selectedProgramId
    };

    openCopyClientDialog(sourceProgram, button, {
      nextTab: "workouts",
      status: workoutsStatus,
      successMessage: "Workouts copied."
    });
  });
}

function validateClientDetails(form) {
  const clientEmail = normalizeEmail(formValue(form, "invite_client_email"));
  const clientName = formValue(form, "invite_client_name");

  if (!clientEmail) {
    form.elements.invite_client_email?.reportValidity();
    inviteStatus("Add the client email first.");
    adminStatus("Add the client email first.");
    return false;
  }

  if (!isValidEmail(clientEmail)) {
    form.elements.invite_client_email?.reportValidity();
    inviteStatus("Add a valid client email.");
    adminStatus("Add a valid client email.");
    return false;
  }

  if (!clientName) {
    form.elements.invite_client_name?.reportValidity();
    inviteStatus("Add the client name first.");
    adminStatus("Add the client name first.");
    return false;
  }

  return true;
}

function handleSaveClientDetails() {
  const button = document.getElementById("save-client-button");
  const form = document.getElementById("program-editor");

  if (!button || !form) {
    return;
  }

  button.addEventListener("click", async () => {
    if (!validateClientDetails(form)) {
      return;
    }

    setClientInviteBusy(true);
    inviteStatus("Saving client...");
    adminStatus("Saving client...");

    try {
      const { error } = await withSlowStatus(
        withRequestTimeout(
          saveNewClientFromInvite(form),
          "Saving the client is taking too long. Check your connection and try again.",
          45000
        ),
        "Still saving client...",
        inviteStatus,
        8000
      );

      if (error) {
        inviteStatus(error.message || "Could not save client.");
        adminStatus(error.message || "Could not save client.");
        return;
      }

      setAdminTab("clients");
      inviteStatus("Client saved. Send invite link when ready.");
      adminStatus("Client saved.");
      closeInviteClientModal({ completed: true });
    } catch (error) {
      const message = readableClientRequestError(
        error,
        "Could not connect while saving. Refresh and check the client list before trying again."
      );

      inviteStatus(message);
      adminStatus(message);
    } finally {
      setClientInviteBusy(false);
    }
  });
}

function handleSaveTrainingBlock() {
  const button = document.getElementById("save-training-block-button");
  const form = document.getElementById("program-editor");

  if (!button || !form) {
    return;
  }

  button.addEventListener("click", async () => {
    button.disabled = true;
    trainingBlockStatus("Saving training block...");
    adminStatus("Saving training block...");

    const { error } = await saveTrainingBlockFromForm(form);

    if (error) {
      trainingBlockStatus(error.message);
      adminStatus(error.message);
      button.disabled = false;
      return;
    }

    trainingBlockStatus("Training block saved.");
    adminStatus("Training block saved.");
    button.disabled = false;
  });
}

function handleSaveCoachNotes() {
  const button = document.getElementById("save-coach-notes-button");
  const form = document.getElementById("program-editor");

  if (!button || !form) {
    return;
  }

  button.addEventListener("click", async () => {
    button.disabled = true;
    coachNotesStatus("Saving notes...");
    adminStatus("Saving notes...");

    const { error } = await saveProgramFromForm(form);

    if (error) {
      coachNotesStatus(error.message);
      adminStatus(error.message);
      button.disabled = false;
      return;
    }

    coachNotesStatus("Notes saved.");
    adminStatus("Notes saved.");
    button.disabled = false;
  });
}

async function archiveClientProgram(program, button) {
  if (!program) {
    adminStatus("Choose a client first.");
    return;
  }

  const shouldRestore = program.client_archived === true;
  const label = program.client_name || program.client_email || "this client";
  const actionLabel = shouldRestore ? "restore" : "archive";
  const confirmed = window.confirm(`${shouldRestore ? "Restore" : "Archive"} ${label}?`);

  if (!confirmed) {
    return;
  }

  if (button) {
    button.disabled = true;
  }
  adminStatus(`${shouldRestore ? "Restoring" : "Archiving"} client...`);

  const ids = clientProgramIds(program);
  const { data: actionData, error } = await manageClientProgram(program, shouldRestore ? "restore" : "archive");

  if (error) {
    adminStatus(error.message);
    if (button) {
      button.disabled = false;
    }
    return;
  }

  const updatedRows = Array.isArray(actionData?.programs) ? actionData.programs : [];
  const updatedById = new Map(updatedRows.map((item) => [item.id, item]));
  programs = programs.map((item) => (
    ids.includes(item.id)
      ? (updatedById.get(item.id) || {
        ...item,
        client_archived: !shouldRestore
      })
      : item
  ));
  updatedRows.forEach((updatedProgram) => {
    if (!programs.some((item) => item.id === updatedProgram.id)) {
      programs.push(updatedProgram);
    }
  });
  const selectedAfterAction = actionData?.selected_program;
  const nextProgram = programsForCurrentClientView()[0] || {};

  selectedProgramId = selectedAfterAction?.id || nextProgram.id || "";
  fillForm(selectedAfterAction || nextProgram);
  renderClientList();
  adminStatus(`Client ${actionLabel}d.`);
  if (button) {
    button.disabled = false;
  }
}

async function deleteArchivedClientProgram(program, button) {
  if (!program || program.client_archived !== true) {
    adminStatus("Choose an archived client first.");
    return;
  }

  const label = program.client_name || program.client_email || "this archived client";
  const confirmed = window.confirm(`Permanently delete ${label} from archived clients?`);

  if (!confirmed) {
    return;
  }

  if (button) {
    button.disabled = true;
  }
  adminStatus("Deleting archived client...");

  const ids = programsForClientRecord(program)
    .filter((item) => item.client_archived === true)
    .map((item) => item.id)
    .filter(Boolean);
  const { data: actionData, error } = await manageClientProgram(program, "delete_archived");

  if (error) {
    adminStatus(error.message);
    if (button) {
      button.disabled = false;
    }
    return;
  }

  const deletedIds = Array.isArray(actionData?.deleted_ids) ? actionData.deleted_ids : ids;
  programs = programs.filter((item) => !deletedIds.includes(item.id));
  const nextProgram = programsForCurrentClientView()[0] || {};

  selectedProgramId = nextProgram.id || "";
  fillForm(nextProgram);
  renderClientList();
  adminStatus("Archived client deleted.");
  if (button) {
    button.disabled = false;
  }
}

async function deleteClientProgram(program, button) {
  if (!program) {
    adminStatus("Choose a client first.");
    profileManagementStatus("Choose a client first.");
    return;
  }

  const label = program.client_name || program.client_email || "this client";
  const expected = String(program.client_name || program.client_email || "").trim();
  const typed = window.prompt(`Delete ${label} from GRUNTR Coach? This removes their saved programs from this workspace and can't be undone.\n\nType ${expected || "DELETE"} to confirm.`);

  if (typed === null) {
    return;
  }

  if (typed.trim().toLowerCase() !== (expected || "DELETE").toLowerCase()) {
    adminStatus("Client not deleted: the name you typed didn't match.");
    profileManagementStatus("Client not deleted: the name you typed didn't match.");
    return;
  }

  if (button) {
    button.disabled = true;
  }
  adminStatus("Deleting client...");
  profileManagementStatus("Deleting client...");

  const ids = clientProgramIds(program);
  const { data: actionData, error } = await manageClientProgram(program, "delete");

  if (error) {
    adminStatus(error.message);
    profileManagementStatus(error.message);
    if (button) {
      button.disabled = false;
    }
    return;
  }

  const deletedIds = Array.isArray(actionData?.deleted_ids) ? actionData.deleted_ids : ids;
  programs = programs.filter((item) => !deletedIds.includes(item.id));
  const nextProgram = programsForCurrentClientView()[0] || {};

  selectedProgramId = nextProgram.id || "";
  fillForm(nextProgram);
  renderClientList();
  adminStatus("Client deleted from GRUNTR Coach.");
  profileManagementStatus("Client deleted from GRUNTR Coach.");
  if (button) {
    button.disabled = false;
  }
}

function handleSaveProfileChanges() {
  const button = document.getElementById("save-profile-changes-button");
  const form = document.getElementById("program-editor");

  if (!button || !form) {
    return;
  }

  button.addEventListener("click", async () => {
    button.disabled = true;
    adminStatus("Saving changes...");

    const { error } = await saveProgramFromForm(form);

    if (error) {
      adminStatus(error.message);
      button.disabled = false;
      return;
    }

    adminStatus("Changes saved.");
    button.disabled = false;
  });
}

function handleProfileClientManagement() {
  const archiveButton = document.getElementById("profile-archive-client-button");
  const deleteButton = document.getElementById("profile-delete-client-button");
  const form = document.getElementById("program-editor");

  archiveButton?.addEventListener("click", async () => {
    const id = form?.elements.id.value || selectedProgramId;
    const program = programs.find((item) => item.id === id);

    await archiveClientProgram(program, archiveButton);
    updateSelectedClientSummary(selectedProgram());
  });

  deleteButton?.addEventListener("click", async () => {
    const id = form?.elements.id.value || selectedProgramId;
    const program = programs.find((item) => item.id === id);

    await deleteClientProgram(program, deleteButton);
  });
}

async function handleArchiveClient() {
  const button = document.getElementById("archive-client-button");
  const form = document.getElementById("program-editor");

  if (!button || !form) {
    return;
  }

  button.addEventListener("click", async () => {
    const id = form.elements.id.value || selectedProgramId;
    const program = programs.find((item) => item.id === id);

    await archiveClientProgram(program, button);
  });
}

function handleArchivedClientsToggle() {
  const button = document.getElementById("archived-clients-button");

  if (!button) {
    return;
  }

  button.addEventListener("click", () => {
    showingArchivedClients = !showingArchivedClients;
    clientSearchTerm = "";
    document.getElementById("client-search-input").value = "";
    closeClientSuggestions();

    const visiblePrograms = programsForCurrentClientView();
    const selectedVisible = visiblePrograms.some((program) => program.id === selectedProgramId);

    if (!selectedVisible) {
      fillForm({});
    }
    renderClientList();
    adminStatus(showingArchivedClients ? "Showing archived clients." : "Showing active clients.");
  });
}

function handleClientSearch() {
  const input = document.getElementById("client-search-input");
  const list = document.getElementById("client-suggestions");
  const container = document.getElementById("client-autocomplete");
  if (!input || !list || !container) return;

  const search = () => {
    clientSearchTerm = input.value.trim().toLowerCase();
    clientSuggestionsOpen = Boolean(clientSearchTerm);
    activeClientSuggestion = -1;
    renderClientSuggestions();
  };
  input.addEventListener("input", search);
  input.addEventListener("focus", search);
  input.addEventListener("blur", closeClientSuggestions);
  input.addEventListener("keydown", (event) => {
    if (event.isComposing) return;
    if (event.key === "Escape") {
      closeClientSuggestions();
      return;
    }
    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault();
      clientSearchTerm = input.value.trim().toLowerCase();
      clientSuggestionsOpen = Boolean(clientSearchTerm);
      const count = matchingClientSuggestions().length;
      if (!count) return;
      activeClientSuggestion = event.key === "ArrowDown"
        ? (activeClientSuggestion + 1) % count
        : (activeClientSuggestion <= 0 ? count - 1 : activeClientSuggestion - 1);
      renderClientSuggestions();
    } else if (event.key === "Enter" && clientSuggestionsOpen) {
      event.preventDefault();
      const program = matchingClientSuggestions()[activeClientSuggestion];
      if (program) selectClientSuggestion(program.id);
    }
  });
  // Keep input focus while the option is selected.
  list.addEventListener("pointerdown", (event) => event.preventDefault());
  // iPhone Safari suppresses the synthetic click after a prevented touch pointerdown.
  // Select on release so a scroll gesture (which cancels the pointer) does not choose a client.
  list.addEventListener("pointerup", (event) => {
    if (event.pointerType !== "touch") return;
    const option = event.target.closest("[data-program-id]");
    if (option) selectClientSuggestion(option.dataset.programId);
  });
  list.addEventListener("click", (event) => {
    const option = event.target.closest("[data-program-id]");
    if (option) selectClientSuggestion(option.dataset.programId);
  });
  document.addEventListener("pointerdown", (event) => {
    if (!container.contains(event.target)) closeClientSuggestions();
  });
}

function handleDeleteArchivedClient() {
  const button = document.getElementById("delete-archived-client-button");
  const form = document.getElementById("program-editor");

  if (!button || !form) {
    return;
  }

  button.addEventListener("click", async () => {
    const id = form.elements.id.value || selectedProgramId;
    const program = programs.find((item) => item.id === id);

    await deleteArchivedClientProgram(program, button);
  });
}

function copyClientStatus(message) {
  const status = document.getElementById("copy-client-status");

  if (status) {
    status.textContent = message;
  }
}

function copyClientWarning(message = "") {
  const warning = document.getElementById("copy-client-warning");

  if (warning) {
    warning.textContent = message;
    warning.hidden = !message;
  }
}

function copyClientWarningForTarget(targetEmail) {
  const email = normalizeEmail(targetEmail);

  if (!email) {
    return "";
  }

  const targetCurrent = programsForEmail(email)
    .find((item) => item.active !== false && item.client_archived !== true);

  if (!targetCurrent) {
    return "";
  }

  const targetName = targetCurrent.client_name || email;

  return `${targetName} already has an active program. Copying will move that program to history and make this copied program active.`;
}

function closeCopyClientDialog() {
  const modal = document.getElementById("copy-client-modal");

  pendingProgramCopy = null;
  copyClientWarning("");
  if (modal) {
    modal.hidden = true;
  }
}

function openCopyClientDialog(program, button, options = {}) {
  if (!program) {
    const status = options.status || programHistoryStatus;

    status("Choose a saved program first.");
    return;
  }

  const modal = document.getElementById("copy-client-modal");
  const select = document.getElementById("copy-client-select");
  const confirmButton = document.getElementById("confirm-copy-client-button");
  const sourceEmail = normalizeEmail(program.client_email);
  const clients = activeClientOptionsForCopy(sourceEmail);

  if (!modal || !select || !confirmButton) {
    return;
  }

  pendingProgramCopy = {
    program,
    button,
    options
  };

  select.replaceChildren(new Option("Choose client", ""));
  copyClientWarning("");
  clients.forEach((client) => {
    const name = client.client_name || "Client";
    const email = normalizeEmail(client.client_email);

    select.append(new Option(`${name} - ${email}`, email));
  });
  select.disabled = clients.length === 0;
  confirmButton.disabled = clients.length === 0;
  modal.hidden = false;
  copyClientStatus(
    clients.length === 0
      ? "No other clients available."
      : "Choose who should receive this program."
  );
}

async function copyProgramToClient(program, button, targetEmail, options = {}) {
  const status = options.status || programHistoryStatus;
  const nextTab = options.nextTab || "program";
  const successMessage = options.successMessage || "Program copied.";
  const confirmButton = document.getElementById("confirm-copy-client-button");
  const cancelButton = document.getElementById("cancel-copy-client-button");
  const select = document.getElementById("copy-client-select");

  if (!program) {
    status("Choose a saved program first.");
    return;
  }

  if (!targetEmail) {
    copyClientStatus("Choose a client first.");
    return;
  }

  const sourceEmail = normalizeEmail(program.client_email);

  if (targetEmail === sourceEmail) {
    copyClientStatus("Choose a different client email.");
    return;
  }

  const targetPrograms = programsForEmail(targetEmail);
  const targetCurrent = targetPrograms.find((item) => item.active !== false && item.client_archived !== true);
  const targetProfile = targetCurrent || targetPrograms[0] || null;
  const targetName = targetProfile?.client_name || targetEmail.split("@")[0];
  let movedTargetToHistory = false;

  if (!targetName) {
    return;
  }

  if (!coachSupabase) {
    copyClientStatus("GRUNTR Coach is not connected yet.");
    status("GRUNTR Coach is not connected yet.");
    return;
  }

  if (button) {
    button.disabled = true;
  }
  if (confirmButton) {
    confirmButton.disabled = true;
  }
  if (cancelButton) {
    cancelButton.disabled = true;
  }
  if (select) {
    select.disabled = true;
  }
  copyClientStatus("Copying program...");
  status("Copying program...");
  adminStatus("Copying program...");

  try {
    if (targetCurrent) {
      const { error: archiveError } = await withSlowStatus(
        coachSupabase
          .from("client_programs")
          .update({ active: false })
          .eq("client_email", targetEmail)
          .eq("active", true),
        "Still moving the target client's current program to history...",
        (message) => {
          copyClientStatus(message);
          status(message);
          adminStatus(message);
        }
      );

      if (archiveError) {
        throw new Error(archiveError.message);
      }

      movedTargetToHistory = true;
      programs = programs.map((item) => (
        normalizeEmail(item.client_email) === targetEmail && item.active !== false
          ? { ...item, active: false }
          : item
      ));
    }

    const payload = {
      client_email: targetEmail,
      client_name: targetName,
      client_phone: targetProfile?.client_phone || "",
      initials: targetProfile?.initials || initialsFromName(targetName),
      program_title: program.program_title || "Client Program",
      program_summary: program.program_summary || "",
      session_count_used: normalizeSessionCount(targetProfile?.session_count_used),
      session_count_total: normalizeSessionCount(targetProfile?.session_count_total),
      session_dates: sessionDatesFromProgram(targetProfile),
      sheet_url: trustedSheetUrl(targetProfile?.sheet_url) || null,
      session_package_history: sessionPackageHistoryFromProgram(targetProfile),
      fitness_goal: program.fitness_goal || "",
      focus_target: program.focus_target || "",
      height: targetProfile?.height || "Not set",
      starting_weight: targetProfile?.starting_weight || "Not set",
      starting_bodyfat: targetProfile?.starting_bodyfat || "Not set",
      coach_note_title: program.coach_note_title || "",
      coach_note_body: program.coach_note_body || "",
      workouts: Array.isArray(program.workouts) ? program.workouts : [],
      active: true,
      client_archived: false
    };

    const { data, error } = await withSlowStatus(
      insertCopiedProgram(payload),
      "Still creating the copied program...",
      (message) => {
        copyClientStatus(message);
        status(message);
        adminStatus(message);
      }
    );

    if (error) {
      throw new Error(error.message);
    }

    programs.push(data);
    programs.sort((a, b) => String(a.client_name).localeCompare(String(b.client_name)));
    selectedProgramId = data.id;
    fillForm(data);
    renderClientList();
    renderProgramHistory(targetEmail);
    setAdminTab(nextTab);
    status(`Program copied to ${targetName}.`);
    copyClientStatus(`Program copied to ${targetName}.`);
    adminStatus(successMessage);
    closeCopyClientDialog();
  } catch (error) {
    let message = error?.message || "Could not copy program.";

    if (movedTargetToHistory && targetCurrent?.id) {
      const restoringMessage = "Copy failed. Restoring the target client's original active program...";

      copyClientStatus(restoringMessage);
      status(restoringMessage);
      adminStatus(restoringMessage);

      const { error: restoreError } = await coachSupabase
        .from("client_programs")
        .update({ active: true, client_archived: false })
        .eq("id", targetCurrent.id);

      if (restoreError) {
        message = `${message} The original program could not be restored automatically: ${restoreError.message}`;
      } else {
        programs = programs.map((item) => (
          item.id === targetCurrent.id
            ? { ...item, active: true, client_archived: false }
            : item
        ));
        renderClientList();
        message = `${message} The original active program was restored.`;
      }
    }

    copyClientStatus(message);
    status(message);
    adminStatus(message);
  } finally {
    if (button) {
      button.disabled = false;
    }
    if (!document.getElementById("copy-client-modal")?.hidden) {
      if (confirmButton) {
        confirmButton.disabled = !select?.value;
      }
      if (cancelButton) {
        cancelButton.disabled = false;
      }
      if (select) {
        select.disabled = false;
      }
    }
  }
}

function handleCopyClientDialog() {
  const cancelButton = document.getElementById("cancel-copy-client-button");
  const confirmButton = document.getElementById("confirm-copy-client-button");
  const select = document.getElementById("copy-client-select");
  const modal = document.getElementById("copy-client-modal");

  cancelButton?.addEventListener("click", closeCopyClientDialog);

  modal?.addEventListener("click", (event) => {
    if (event.target === modal) {
      closeCopyClientDialog();
    }
  });

  select?.addEventListener("change", () => {
    confirmButton.disabled = !select.value;
    copyClientWarning(copyClientWarningForTarget(select.value));
    copyClientStatus(select.value ? "Ready to copy." : "Choose who should receive this program.");
  });

  confirmButton?.addEventListener("click", async () => {
    if (!pendingProgramCopy) {
      copyClientStatus("Choose a program first.");
      return;
    }

    const targetEmail = normalizeEmail(select?.value);

    if (!targetEmail) {
      copyClientStatus("Choose a client first.");
      return;
    }

    await copyProgramToClient(
      pendingProgramCopy.program,
      pendingProgramCopy.button,
      targetEmail,
      pendingProgramCopy.options
    );
  });
}

async function deleteProgramHistoryItem(program, button) {
  if (!program) {
    programHistoryStatus("Could not find that saved program.");
    return;
  }

  const isCurrent = program.active !== false && program.client_archived !== true;
  const label = program.program_title || "this program";
  const confirmed = window.confirm(
    isCurrent
      ? `Delete ${label}? This is the client's current program, so they may have no active program afterward.`
      : `Delete ${label} from program history?`
  );

  if (!confirmed) {
    return;
  }

  if (button) {
    button.disabled = true;
  }
  programHistoryStatus("Deleting program...");
  adminStatus("Deleting program...");

  const deletedEmail = normalizeEmail(program.client_email);
  const { error } = await coachSupabase
    .from("client_programs")
    .delete()
    .eq("id", program.id);

  if (error) {
    programHistoryStatus(error.message);
    adminStatus(error.message);
    if (button) {
      button.disabled = false;
    }
    return;
  }

  programs = programs.filter((item) => item.id !== program.id);

  if (selectedProgramId === program.id) {
    const nextProgram = programsForEmail(deletedEmail)[0] || {};

    selectedProgramId = nextProgram.id || "";
    fillForm(nextProgram);
  }

  renderClientList();
  renderProgramHistory(deletedEmail);
  programHistoryStatus("Program deleted.");
  adminStatus("Program deleted.");
  if (button) {
    button.disabled = false;
  }
}

function handleProgramHistoryActions() {
  document.addEventListener("click", async (event) => {
    const viewButton = event.target.closest("[data-program-history-view]");
    const copyButton = event.target.closest("[data-program-history-copy]");
    const restoreButton = event.target.closest("[data-program-history-restore]");
    const deleteButton = event.target.closest("[data-program-history-delete]");
    const button = viewButton || copyButton || restoreButton || deleteButton;

    if (!button) {
      return;
    }

    const programId = button.dataset.programHistoryView || button.dataset.programHistoryCopy || button.dataset.programHistoryRestore || button.dataset.programHistoryDelete;
    const program = programs.find((item) => item.id === programId);

    if (!program) {
      programHistoryStatus("Could not find that saved program.");
      return;
    }

    if (viewButton) {
      fillForm(program);
      renderClientList();
      adminStatus("Viewing saved program.");
      programHistoryStatus("Viewing saved program.");
      return;
    }

    if (copyButton) {
      openCopyClientDialog(program, copyButton);
      return;
    }

    if (deleteButton) {
      await deleteProgramHistoryItem(program, deleteButton);
      return;
    }

    const confirmed = window.confirm(`Restore ${program.program_title || "this program"} as the current program for ${program.client_name || program.client_email}?`);

    if (!confirmed) {
      return;
    }

    restoreButton.disabled = true;
    adminStatus("Restoring program...");
    programHistoryStatus("Restoring program...");

    const { error: archiveError } = await coachSupabase
      .from("client_programs")
      .update({ active: false, client_archived: false })
      .eq("client_email", program.client_email);

    if (archiveError) {
      adminStatus(archiveError.message);
      programHistoryStatus(archiveError.message);
      restoreButton.disabled = false;
      return;
    }

    const { data, error } = await coachSupabase
      .from("client_programs")
      .update({ active: true, client_archived: false })
      .eq("id", program.id)
      .select("*")
      .single();

    if (error) {
      adminStatus(error.message);
      programHistoryStatus(error.message);
      restoreButton.disabled = false;
      return;
    }

    programs = programs.map((item) => {
      if (item.client_email !== program.client_email) {
        return item;
      }

      return {
        ...item,
        active: item.id === program.id,
        client_archived: false,
        ...(item.id === program.id ? data : {})
      };
    });

    fillForm(data);
    renderClientList();
    adminStatus("Program restored.");
    programHistoryStatus("Program restored as current.");
  });
}

async function handleSendInvite() {
  const emailButton = document.getElementById("send-invite-button");
  const textButton = document.getElementById("text-invite-button");
  const form = document.getElementById("program-editor");

  if (!emailButton || !form) {
    return;
  }

  async function sendInvite(delivery) {
    if (emailButton.disabled) {
      return;
    }

    if (!validateClientDetails(form)) {
      return;
    }

    const isText = delivery === "link";
    const requestedEmail = normalizeEmail(formValue(form, "invite_client_email"));
    const requestedPhone = invitePhoneNumber(formValue(form, "invite_client_phone"));

    if (!requestedEmail) {
      inviteStatus("Add the client email first.");
      return;
    }

    if (!isValidEmail(requestedEmail)) {
      form.elements.invite_client_email?.reportValidity();
      inviteStatus("Add a valid client email.");
      return;
    }

    if (pendingSignupApproval && requestedEmail !== normalizeEmail(pendingSignupApproval.email)) {
      inviteStatus("Use the original request email to approve this sign-up.");
      return;
    }

    if (isText && !requestedPhone) {
      inviteStatus("Add a valid client phone number to prepare a text invite.");
      form.elements.invite_client_phone?.focus();
      return;
    }

    if (!coachSupabase) {
      inviteStatus("GRUNTR Coach is not connected yet.");
      return;
    }

    setClientInviteBusy(true);
    inviteStatus(isText ? "Saving client, then preparing text invite..." : "Saving client, then sending email invite...");

    try {
      const { data } = await coachSupabase.auth.getSession();
      const token = data.session?.access_token;

      if (!token) {
        inviteStatus("Sign in as coach first.");
        return;
      }

      const saveResult = await withSlowStatus(
        withRequestTimeout(
          saveNewClientFromInvite(form),
          "Saving the client is taking too long. Check your connection and try again.",
          45000
        ),
        "Still saving client before sending invite...",
        inviteStatus,
        8000
      );

      if (saveResult.error) {
        inviteStatus(saveResult.error.message || "Could not save this client before sending invite.");
        return;
      }

      const savedProgram = saveResult.data || {};
      const inviteEmail = normalizeEmail(savedProgram.client_email || requestedEmail);
      const clientName = String(savedProgram.client_name || formValue(form, "invite_client_name")).trim();
      const clientPhone = invitePhoneNumber(savedProgram.client_phone || requestedPhone);

      if (!isValidEmail(inviteEmail)) {
        inviteStatus("Saved client email is not valid. Fix it, save, then send the invite again.");
        return;
      }

      if (isText && !clientPhone) {
        inviteStatus("Client saved. Add a valid phone number and try the text invite again.");
        return;
      }

      inviteStatus(isText ? "Client saved. Preparing text invite..." : "Client saved. Sending invite email...");

      const response = await fetchWithTimeout(
        `${coachConfig.url}/functions/v1/invite-client`,
        {
          method: "POST",
          headers: {
            "apikey": coachConfig.anonKey,
            "Authorization": `Bearer ${token}`,
            "Content-Type": "application/json"
          },
          body: JSON.stringify({
            email: inviteEmail,
            clientName,
            delivery,
            redirectTo: inviteRedirectUrl()
          })
        },
        90000
      );
      const result = await response.json().catch(() => ({}));
      const safeResult = result && typeof result === "object" ? result : {};
      const manualInviteUrl = typeof safeResult.manualInviteUrl === "string" ? safeResult.manualInviteUrl : "";

      if (!response.ok) {
        inviteStatus(
          safeResult.error || safeResult.message || (isText ? "Could not prepare the text invitation. Try again." : "Could not send the email invitation. Try again."),
          manualInviteUrl,
          { phone: clientPhone, clientName }
        );
        return;
      }

      if (isText) {
        if (!manualInviteUrl) {
          inviteStatus("Client saved, but the text invitation link was not returned. Try again or use the email invite.");
          return;
        }

        inviteStatus(
          `Text invite ready for ${clientPhone}. Open your messaging app to review and send it, or copy the link.`,
          manualInviteUrl,
          { phone: clientPhone, clientName }
        );
        adminStatus("Client saved. Text invite ready to send.");
        return;
      }

      const successMessage = safeResult.message || `Invite sent to ${inviteEmail}.`;

      inviteStatus(successMessage);
      adminStatus(successMessage);
      if (!await markSignupRequestApproved()) {
        pendingSignupApproval = null;
        closeInviteClientModal({ completed: true });
        return;
      }
      closeInviteClientModal({ completed: true });
    } catch (error) {
      const message = error.name === "AbortError"
        ? isText
          ? "Preparing the text invite is taking too long. The client was saved. Try again."
          : "Invite email is taking too long to send. The client was saved. Try sending the invite again."
        : error.message && error.message.includes("Saving the client")
          ? error.message
          : readableClientRequestError(
            error,
            isText
              ? "Could not prepare the text invite from this connection. Check your connection and try again."
              : "Could not send the invite email from this connection. Check your connection and try again."
          );

      inviteStatus(message);
    } finally {
      setClientInviteBusy(false);
    }
  }

  emailButton.addEventListener("click", () => sendInvite("email"));
  textButton?.addEventListener("click", () => sendInvite("link"));
}

async function handleSaveProgress() {
  const button = document.getElementById("save-progress-button");
  const form = document.getElementById("program-editor");

  if (!button || !form) {
    return;
  }

  button.addEventListener("click", async () => {
    const email = formValue(form, "client_email").toLowerCase();
    const entryDate = formValue(form, "progress_date");

    if (!email) {
      progressStatus("Add the client email first.");
      return;
    }

    if (!entryDate) {
      progressStatus("Choose a date first.");
      return;
    }

    button.disabled = true;
    progressStatus("Saving check-in...");

    const existing = progressEntries.find((entry) => entry.entry_date === entryDate) || {};
    const nextNumber = (fieldName, current) => {
      const raw = formValue(form, fieldName);
      return raw ? numberOrNull(raw) : current ?? null;
    };
    const existingMeasurements = progressMeasurements(existing);
    const measurements = {
      ...existingMeasurements,
      chest: nextNumber("progress_chest", existingMeasurements.chest),
      waist: nextNumber("progress_waist", existingMeasurements.waist),
      hips: nextNumber("progress_hips", existingMeasurements.hips),
      arm: nextNumber("progress_arm", existingMeasurements.arm),
      thigh: nextNumber("progress_thigh", existingMeasurements.thigh)
    };
    const goalNote = formValue(form, "progress_goal");

    const payload = {
      client_email: email,
      entry_date: entryDate,
      bodyweight: nextNumber("progress_bodyweight", existing.bodyweight),
      bodyfat: nextNumber("progress_bodyfat", existing.bodyfat),
      lean_mass: nextNumber("progress_lean_mass", existing.lean_mass),
      muscle_mass: nextNumber("progress_muscle_mass", existing.muscle_mass),
      measurements,
      goal_note: goalNote || existing.goal_note || ""
    };

    const { error } = await coachSupabase
      .from("client_progress")
      .upsert(payload, { onConflict: "client_email,entry_date" });

    if (error) {
      progressStatus(error.message);
      button.disabled = false;
      return;
    }

    await loadProgressForEmail(email);
    progressStatus("Check-in saved.");
    button.disabled = false;
  });
}

async function handleCoachSignOut() {
  const button = document.querySelector("[data-coach-sign-out]");

  if (!button) {
    return;
  }

  button.addEventListener("click", async () => {
    coachMessagesController?.destroy();
    coachMessagesController = null;
    if (coachNotificationsController) {
      try {
        await coachNotificationsController.prepareForSignOut();
      } catch (_error) {
        // Signing out should still work if notification cleanup is interrupted.
      }
    }

    if (coachSupabase) {
      await coachSupabase.auth.signOut();
    }

    sendToCoachLogin();
  });
}

function closeInviteClientModal(options = {}) {
  const modal = document.getElementById("invite-client-modal");

  if (!modal || modal.hidden) {
    return;
  }

  if (!options.completed && document.getElementById("send-invite-button")?.disabled) {
    return;
  }

  modal.hidden = true;
  document.body.classList.remove("is-invite-client-modal-open");

  if (!options.completed) {
    adminStatus(inviteClientSavedProgram ? "Client saved." : "Invite canceled.");
  }

  pendingSignupApproval = null;
  setClientInviteBusy(false);

  const returnFocus = inviteClientReturnFocus;

  inviteClientReturnFocus = null;
  window.requestAnimationFrame(() => returnFocus?.focus({ preventScroll: true }));
}

function openInviteClientModal(button) {
  const modal = document.getElementById("invite-client-modal");
  const form = document.getElementById("program-editor");
  const emailInput = form?.elements.invite_client_email;

  if (!modal || !form) {
    return;
  }

  inviteClientReturnFocus = button || document.activeElement;
  inviteClientSavedProgram = null;
  // The mobile dock is mounted on body; keep this dialog in the same layer.
  document.body.append(modal);
  form.elements.invite_client_email.value = "";
  form.elements.invite_client_name.value = "";
  form.elements.invite_client_phone.value = "";
  inviteStatus("Enter the client’s name and email to get started.");
  modal.hidden = false;
  document.body.classList.add("is-invite-client-modal-open");
  adminStatus("New client invite ready.");
  window.requestAnimationFrame(() => emailInput?.focus({ preventScroll: true }));
}

function handleNewClient() {
  const buttons = document.querySelectorAll("[data-open-invite-client]");
  const modal = document.getElementById("invite-client-modal");
  const closeButtons = document.querySelectorAll("[data-close-invite-client]");

  if (!modal) {
    return;
  }

  buttons.forEach((button) => {
    button.addEventListener("click", () => {
      pendingSignupApproval = null;
      openInviteClientModal(button);
      setClientInviteBusy(false);
    });
  });
  closeButtons.forEach((closeButton) => {
    closeButton.addEventListener("click", () => closeInviteClientModal());
  });
  modal.addEventListener("click", (event) => {
    if (event.target === modal) {
      closeInviteClientModal();
    }
  });
  document.addEventListener("keydown", (event) => {
    if (modal.hidden) {
      return;
    }

    if (event.key === "Escape") {
      event.preventDefault();
      closeInviteClientModal();
      return;
    }

    if (event.key !== "Tab") {
      return;
    }

    const focusable = Array.from(modal.querySelectorAll("button:not([disabled]), input:not([disabled]), a[href]"))
      .filter((element) => !element.hidden && element.getClientRects().length > 0);

    if (focusable.length === 0) {
      return;
    }

    const first = focusable[0];
    const last = focusable[focusable.length - 1];

    if (event.shiftKey && document.activeElement === first) {
      event.preventDefault();
      last.focus();
    } else if (!event.shiftKey && document.activeElement === last) {
      event.preventDefault();
      first.focus();
    }
  });
}

function handleStartNewProgram() {
  const button = document.getElementById("start-new-program-button");
  const form = document.getElementById("program-editor");

  if (!button || !form) {
    return;
  }

  button.addEventListener("click", async () => {
    const email = formValue(form, "client_email").toLowerCase();

    if (!email) {
      adminStatus("Choose or create a client first.");
      return;
    }

    button.disabled = true;
    adminStatus("Starting new program...");

    if (coachSupabase) {
      const { error } = await coachSupabase
        .from("client_programs")
        .update({ active: false })
        .eq("client_email", email)
        .eq("active", true);

      if (error) {
        adminStatus(error.message);
        button.disabled = false;
        return;
      }

      programs = programs.map((program) => (
        program.client_email === email ? { ...program, active: false } : program
      ));
    }

    clearProgramFields(form);
    renderClientList();
    adminStatus("New program ready. Fill it out, then save.");
    button.disabled = false;
  });
}

function forwardLegacyCoachApprovals() {
  if (!document.getElementById("coach-admin-workspace") ||
      new URLSearchParams(window.location.search).get("tab") !== "approvals") return false;
  window.location.replace("/gruntr-admin.html?tab=approvals");
  return true;
}

async function bootCoachAdmin() {
  if (!document.querySelector(".coach-admin-page") || forwardLegacyCoachApprovals()) {
    return;
  }

  renderWorkoutFields();
  handleAdminTabs();
  const openFeedComment = window.FWBCoachFeedComment?.create({
    dialog: document.getElementById("coach-activity-comment-dialog"),
    fallbackFocus: document.getElementById("coach-notification-title"),
    send: (payload) => coachSupabase.rpc("send_coach_activity_comment", payload),
    onSent() {
      const status = document.querySelector(".coach-activity-feed [data-web-notification-status]");
      if (status) status.textContent = "Comment sent to the client’s notifications.";
    }
  });
  openCoachActivityComment = openFeedComment ? (program, activity, button) => {
    const current = activeClientPrograms().find((client) => client.id === program.id && client.client_email === program.client_email);
    if (current) openFeedComment({ clientName: current.client_name || current.client_email, activity, button });
  } : null;
  handleCoachActivityDesk();
  handleCoachHomeActions();
  handleCoachMobileNavigation();
  handleCoachAdminSidebar();
  handleExerciseLibraryEditor();
  handleClientExerciseNameManager();
  handleAllClientAddedExercises();
  handleSelectedClientActions();
  handleNutritionEditor();
  handleSessionManualEditor();
  handleAdminLiveUpdates();
  handleWorkoutCards();
  handleClientWorkoutSchedule();
  handleWorkoutExerciseRows();
  handleSaveProfileChanges();
  handleProfileClientManagement();
  handleSaveClientDetails();
  handleSaveTrainingBlock();
  handleSaveWorkouts();
  handleCopyWorkouts();
  handleSaveCoachNotes();
  handleArchiveClient();
  handleArchivedClientsToggle();
  handleClientSearch();
  handleCoachClientWorkspace();
  handleDeleteArchivedClient();
  handleCopyClientDialog();
  handleProgramHistoryActions();
  handleSendInvite();
  handleSaveProgress();
  handleCoachDexaReports();
  handleTrainingLogDateFilter();
  handleCoachWorkoutWeightCorrections();
  handleWorkoutAnalysis();
  handleCoachSignOut();
  handleNewClient();
  document.getElementById("refresh-access-requests")?.addEventListener("click", loadClientAccessRequests);
  handleStartNewProgram();

  if (!coachSupabase) {
    sendToCoachLogin();
    return;
  }

  const user = await restoreCoachAdminUser();

  if (user) {
    await showAdminWorkspace(user);
  }
}

bootCoachAdmin();

async function loadStandaloneExerciseLibraryClients() {
  const { data, error } = await coachSupabase
    .from("client_programs")
    .select("*")
    .order("client_name", { ascending: true });

  if (error) throw error;

  programs = data || [];
  const clients = activeClientPrograms();
  const requestedClientId = new URLSearchParams(window.location.search).get("client");
  selectedProgramId = clients.some((program) => program.id === requestedClientId)
    ? requestedClientId
    : (clients[0]?.id || "");
  await loadClientCustomExerciseNames(selectedProgram()?.client_email);
}

async function bootCoachExerciseLibrary() {
  if (!document.querySelector(".coach-exercise-library-page")) return;

  const workspace = document.getElementById("coach-exercise-library-workspace");
  const accessStatus = document.getElementById("coach-exercise-library-access-status");
  const signOutButton = document.querySelector("[data-coach-sign-out]");

  handleExerciseLibraryEditor();
  handleClientExerciseNameManager();
  handleAllClientAddedExercises();
  handleCoachSignOut();

  if (!coachSupabase) {
    sendToCoachLogin();
    return;
  }

  const user = await restoreCoachAdminUser();
  if (!user) return;

  if (!isCoachEmail(user.email)) {
    await coachSupabase.auth.signOut();
    sendToCoachLogin();
    return;
  }

  try {
    await loadExerciseLibrary();
    await loadStandaloneExerciseLibraryClients();
    await loadAllClientAddedExercises();
    if (workspace) workspace.hidden = false;
    if (accessStatus) accessStatus.hidden = true;
    if (signOutButton) signOutButton.hidden = false;
  } catch (error) {
    if (accessStatus) {
      accessStatus.textContent = error?.message || "The exercise library could not be loaded.";
      accessStatus.classList.add("is-error");
    }
  }
}

bootCoachExerciseLibrary();
