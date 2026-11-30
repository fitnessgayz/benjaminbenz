(() => {
  "use strict";

  const get = (id) => document.getElementById("trainer-" + id);
  const config = window.FWB_SUPABASE_CONFIG;
  const api = config?.url && config?.anonKey && window.supabase
    ? window.supabase.createClient(config.url, config.anonKey, {
        auth: { storage: window.FWB_AUTH_SESSION?.storage }
      })
    : null;
  const state = { identity: null, workspaceAccessChecked: false, home: null, activity: null, inbox: null, client: null, details: null,
    tab: "home", section: "profile", open: 0, logOpen: 0, generation: 0 };
  const initialTarget = new URLSearchParams(window.location.search).get("open");
  const independentClientSections = new Set(["messages", "notes", "parq"]);
  let logSessionId;
  let libraryLoaded = false;
  let selectionRefresh;
  const body = get("client-content");
  const sessionTracker = window.FWBGCoachSessions.create({ api, get, rpc, bindForm, localDate, element });

  function element(tag, text, className) {
    const node = document.createElement(tag);
    if (text != null) node.textContent = text;
    if (className) node.className = className;
    return node;
  }

  function button(text, handler, className = "trainer-secondary") {
    const node = element("button", text, className);
    node.type = "button";
    node.addEventListener("click", handler);
    return node;
  }

  function submitButton(text) {
    const node = element("button", text, "trainer-primary");
    node.type = "submit";
    return node;
  }

  function field(label, type, attributes = {}, value = "") {
    const control = element(type === "textarea" ? "textarea" : "input");
    if (type !== "textarea") control.type = type;
    Object.entries(attributes).forEach(([key, val]) => control.setAttribute(key, val));
    control.value = value ?? "";
    const wrapper = element("label", label);
    wrapper.append(control);
    return [wrapper, control];
  }

  function renderList(list, records, empty, render) {
    list.replaceChildren();
    if (!records?.length) {
      list.append(element("li", empty, "trainer-muted"));
      return;
    }
    for (const record of records) list.append(render(record));
  }

  function date(value, time = false) {
    if (!value) return "";
    const parsed = new Date(/^\d{4}-\d{2}-\d{2}$/.test(value) ? value + "T12:00:00" : value);
    if (Number.isNaN(parsed.valueOf())) return "";
    return new Intl.DateTimeFormat(undefined, { dateStyle: "medium", ...(time ? { timeStyle: "short" } : {}) }).format(parsed);
  }

  function localDate() {
    const now = new Date();
    const local = new Date(now.valueOf() - now.getTimezoneOffset() * 60000);
    return local.toISOString().slice(0, 10);
  }

  async function rpc(name, args = {}) {
    const generation = state.generation;
    const result = await api.rpc(name, args);
    if (generation !== state.generation) throw new DOMException("Session changed", "AbortError");
    if (result.error) throw result.error;
    return result.data;
  }

  function message(error, fallback) {
    if (error?.code === "42501") return "Your access to this client changed. Refresh your client list.";
    if (error?.code === "23505") return "This client already has a pending connection or an assigned trainer.";
    if (error?.code === "40001") return "This program changed. Reopen the client profile before saving your updates.";
    if (error?.code === "PGRST202") return "This workspace feature is temporarily unavailable.";
    if (error?.code === "22023" || error?.code === "22001") return error.message || fallback;
    return fallback;
  }

  function bindForm(form, status, handler, fallback = "Couldn’t save. Please try again.") {
    form.addEventListener("submit", async (event) => {
      event.preventDefault();
      if (form.dataset.busy) return;
      const submit = event.submitter || form.querySelector("[type=submit]");
      const generation = state.generation;
      form.dataset.busy = "true";
      if (submit) submit.disabled = true;
      status.textContent = "";
      try {
        await handler(new FormData(form), submit);
      } catch (error) {
        if (error?.name !== "AbortError" && generation === state.generation) {
          status.textContent = message(error, fallback);
        }
      } finally {
        delete form.dataset.busy;
        if (submit) submit.disabled = false;
      }
    });
  }

  function navigate(tab, focus = true) {
    state.tab = tab;
    document.querySelectorAll("[data-view]").forEach((node) => {
      if (node.dataset.view === tab) node.setAttribute("aria-current", "page");
      else node.removeAttribute("aria-current");
    });
    document.querySelectorAll("[data-panel]").forEach((node) => { node.hidden = node.dataset.panel !== tab; });
    get("workspace-status").textContent = "";
    if (focus) get((tab === "log" ? "log" : tab) + "-title")?.focus();
    if (tab === "log") loadLibrary();
    if (tab === "sessions" && state.home) sessionTracker.open(state.home);
    if (tab === "home" && state.home) refreshHome();
  }

  function showClientSection(section) {
    if (!state.client) return;
    state.section = section;
    get("client-nav").querySelectorAll("[data-client-view]").forEach((node) => {
      node.setAttribute("aria-pressed", String(node.dataset.clientView === section));
    });
    renderClient();
  }

  function clearClient() {
    state.client = null;
    state.details = null;
    state.open++;
    get("client-title").textContent = "Client profile";
    get("client-subtitle").textContent = "";
    get("client-nav").hidden = true;
    body.replaceChildren(element("p", "Select an assigned client to get started."));
  }

  function openClient(id, section = "profile") {
    const client = state.home?.clients.find((item) => item.id === id);
    if (!client) return;
    navigate("clients", false);
    state.client = client;
    state.details = null;
    get("client-title").textContent = client.display_name || client.email;
    get("client-subtitle").textContent = client.email;
    get("client-nav").hidden = false;
    get("client-title").focus();
    refreshRoster();
    showClientSection(section);
    const current = ++state.open;
    rpc("trainer_get_client", { p_client_id: id }).then((detail) => {
      if (state.open !== current || state.client?.id !== id) return;
      state.details = detail;
      if (!independentClientSections.has(state.section)) renderClient();
    }).catch((error) => {
      if (state.open !== current || error.name === "AbortError") return;
      if (error.code === "42501") {
        clearClient();
        refreshHome();
      } else if (!independentClientSections.has(state.section)) {
        body.replaceChildren(element("p", message(error, "Couldn’t load this client. Select them again to retry.")));
      }
    });
  }

  function renderAffiliation(studioName) {
    get("studio").textContent = studioName || "";
    get("studio").hidden = !studioName;
    get("affiliation").defaultValue = studioName || "";
  }

  async function refreshHome() {
    const generation = state.generation;
    const current = (selectionRefresh ?? 0) + 1;
    selectionRefresh = current;
    try {
      if (!state.workspaceAccessChecked) {
        const owner = await rpc("spotter_can_review_photos");
        if (current !== selectionRefresh) return;
        if (owner) await rpc("gruntr_prepare_owner_gcoach");
        else await rpc("gruntr_claim_trainer_access");
        if (current !== selectionRefresh) return;
        state.workspaceAccessChecked = true;
      }

      const home = await rpc("gruntr_trainer_home");
      if (current !== selectionRefresh) return;
      get("switch-workspace").hidden = home.trainer.owner_workspace !== true;
      const firstOpen = !state.home;
      state.home = home;
      get("workspace").hidden = false;
      get("settings-button").hidden = false;
      get("access").hidden = true;
      get("name").textContent = home.trainer.display_name;
      get("identity").hidden = false;
      renderAffiliation(home.trainer.studio_name);
      get("client-count").textContent = home.clients.length;
      get("invite-count").textContent = home.invites.filter((invite) => invite.state === "pending").length;
      if (state.client && !home.clients.some((record) => record.assignment_id === state.client.assignment_id)) clearClient();
      refreshRoster();
      renderInvites(home.invites);
      if (state.tab === "sessions") sessionTracker.open(home);
      if (firstOpen) {
        if (["clients", "log", "sessions"].includes(initialTarget)) navigate(initialTarget);
        if (initialTarget === "inbox") get("inbox-title").focus();
        if (initialTarget === "exercises") {
          navigate("log");
          get("log-sets").querySelector('[name="exercise"]')?.focus();
        }
      }
    } catch (error) {
      if (generation !== state.generation || current !== selectionRefresh) return;
      clearWorkspace();
      get("auth-status").textContent = error.code === "42501"
        ? "Your trainer account needs approval. Ask your GRUNTR admin to enable this email, then check access again."
        : message(error, "Couldn’t open your workspace. Check your connection and try again.");
      get("recheck").hidden = false;
      return;
    }

    const [activity, inbox] = await Promise.allSettled([
      rpc("trainer_recent_activity"), rpc("gruntr_trainer_inbox")
    ]);
    if (generation !== state.generation || current !== selectionRefresh || !state.home) return;
    state.activity = activity.status === "fulfilled" ? activity.value : null;
    state.inbox = inbox.status === "fulfilled" ? inbox.value : null;
    const clients = state.home.clients;
    const unread = state.inbox?.reduce((count, row) => count + (Number(row.unread_count) || 0), 0);
    get("unread-count").textContent = unread ?? "—";
    renderList(get("activity"), state.activity, state.activity ? "No recent client activity." : "Couldn’t load recent activity.", (record) => {
      const row = element("li");
      row.append(button(record.display_name, () => openClient(record.client_id, record.kind === "workout" ? "history" : "checkins"), "trainer-text-button"),
        element("p", [record.title, date(record.date)].filter(Boolean).join(" · "), "trainer-small"));
      return row;
    });
    renderList(get("inbox"), state.inbox?.filter((item) => item.latest_at), state.inbox ? "No client messages yet." : "Couldn’t load the inbox.", (item) => {
      const client = clients.find((entry) => entry.assignment_id === item.assignment_id);
      const row = element("li");
      if (client) row.append(button(client.display_name || client.email, () => openClient(client.id, "messages"), "trainer-text-button"),
        element("p", item.unread_count ? String(item.unread_count) + " unread" : date(item.latest_at, true), "trainer-small"));
      return row;
    });
  }

  function refreshRoster() {
    const clients = state.home?.clients ?? [];
    renderList(get("clients"), clients, "No assigned clients yet.", (record) => {
      const row = element("li");
      const link = button(record.display_name || record.email, () => openClient(record.id), "trainer-text-button");
      if (record.id === state.client?.id) link.setAttribute("aria-current", "true");
      row.append(link);
      return row;
    });
    const select = get("log-client");
    const previous = select.value;
    select.replaceChildren(new Option("Select an assigned client", ""));
    clients.forEach((item) => select.add(new Option(item.display_name || item.email, item.id)));
    if (clients.some((item) => item.id === previous)) select.value = previous;
    else if (previous) updateLogTemplates();
    get("save-log").disabled = !clients.length;
  }

  function renderInvites(invites) {
    renderList(get("invites"), invites, "No invitations yet.", (record) => {
      const row = element("li", null, "trainer-row");
      const description = element("div");
      const label = { pending: "Pending", accepted: "Accepted", cancelled: "Cancelled", revoked: "Revoked", expired: "Expired" }[record.state] || "Closed";
      description.append(element("b", record.email), element("p", label + (record.state === "pending" ? " · Expires " + date(record.expires_at) : ""), "trainer-small"));
      row.append(description);
      if (record.state === "pending") {
        row.append(button("Cancel invite", async (event) => {
          const control = event.currentTarget;
          control.disabled = true;
          try {
            await rpc("gruntr_trainer_cancel_invite", { p_invite_id: record.id });
            clearInviteLink();
            await refreshHome();
          } catch (error) {
            if (error.name !== "AbortError") get("workspace-status").textContent = message(error, "Couldn’t cancel the invite.");
          } finally {
            control.disabled = false;
          }
        }));
      }
      return row;
    });
  }

  function renderRecords(records, empty, render) {
    const list = element("ul", null, "trainer-list");
    body.append(list);
    renderList(list, records, empty, render);
  }

  function record(title, details = []) {
    const row = element("li");
    row.append(element("strong", title));
    for (const detail of details.filter(Boolean)) row.append(element("p", detail, "trainer-small"));
    return row;
  }

  function renderClient() {
    body.replaceChildren();
    body.classList.add("trainer-content-stack");
    if (state.section === "messages") { loadConversation(); return; }
    if (state.section === "notes") { loadNote(); return; }
    if (state.section === "parq") { loadParqRequests(); return; }
    if (!state.details) {
      body.append(element("p", "Loading client…", "trainer-muted"));
      return;
    }
    const detail = state.details;
    switch (state.section) {
      case "profile":
        body.append(element("p", "Assigned coach · " + state.home.trainer.display_name));
        body.append(element("p", "Assigned " + date(state.client.assigned_at)));
        if (detail.profile?.fitness_goal) body.append(element("p", detail.profile.fitness_goal));
        body.append(button("End trainer connection", endConnection));
        break;
      case "program":
        renderProgram(detail.program);
        break;
      case "history":
        renderRecords(detail.workouts, "No workouts logged yet.", (workout) => {
          const summary = [date(workout.date), workout.logged_by ? "Logged by " + workout.logged_by : ""].filter(Boolean).join(" · ");
          const sets = (workout.sets || []).map((set) => set.exercise + " · " + set.reps + " reps" +
            (set.weight != null ? " · " + set.weight + " lb" : ""));
          return record(workout.title, [summary, ...sets]);
        });
        break;
      case "progress":
        renderRecords(detail.progress, "No progress entries yet.", (row) => record(date(row.date), [
          row.bodyweight != null ? "Body weight: " + row.bodyweight + " lb" : "",
          row.bodyfat != null ? "Body fat: " + row.bodyfat + "%" : ""
        ]));
        break;
      case "checkins":
        renderRecords(detail.check_ins, "No check-ins since this trainer connection began.", (row) => record(date(row.date), [
          row.energy != null ? "Energy: " + row.energy : "", row.sleep_hours != null ? "Sleep: " + row.sleep_hours + " hours" : "",
          row.stress != null ? "Stress: " + row.stress : "", row.soreness != null ? "Soreness: " + row.soreness : "",
          row.win ? "Win: " + row.win : "", row.challenge ? "Challenge: " + row.challenge : "", row.note
        ]));
        break;
    }
  }

  async function endConnection(event) {
    const connection = state.client;
    if (!connection || !window.confirm("End your trainer connection with " + (connection.display_name || connection.email) + "?")) return;
    const control = event.currentTarget;
    control.disabled = true;
    try {
      const ended = await rpc("gruntr_trainer_end_assignment", { p_assignment_id: connection.assignment_id });
      if (ended !== true) {
        get("workspace-status").textContent = "This connection has already changed. Refresh your client list.";
        return;
      }
      if (state.client?.id === connection.id) clearClient();
      await refreshHome();
      get("workspace-status").textContent = "Trainer connection ended.";
    } catch (error) {
      if (error.name !== "AbortError") get("workspace-status").textContent = message(error, "Couldn’t end this connection.");
    } finally {
      control.disabled = false;
    }
  }

  function loadLibrary() {
    if (libraryLoaded) return;
    const generation = state.generation;
    libraryLoaded = true;
    api.from("exercise_library").select("name").eq("is_active", true).eq("is_approved", true).order("name").then(({ data, error }) => {
      if (generation !== state.generation) return;
      if (error) { libraryLoaded = false; return; }
      const names = [...new Set((data || []).map((row) => row.name).filter(Boolean))];
      get("exercise-library").replaceChildren(...names.map((name) => new Option(name, name)));
    });
  }

  function addProgramExercise(container) {
    const row = element("div", null, "trainer-form-row");
    const [name] = field("Exercise", "text", { name: "exercise", required: "", maxlength: "120", list: "trainer-exercise-library" });
    const [sets] = field("Sets", "number", { name: "sets", required: "", min: "1", max: "20" }, 3);
    const [reps] = field("Reps", "number", { name: "reps", required: "", min: "1", max: "200" }, 10);
    row.append(name, sets, reps, button("Remove", () => row.remove()));
    container.append(row);
  }

  function appendProgramWorkout(container) {
    const block = element("fieldset", null, "trainer-program-block");
    block.append(element("legend", "New workout"));
    const [title] = field("Workout name", "text", { name: "workout", required: "", maxlength: "120" });
    const list = element("div", null, "trainer-form-list");
    addProgramExercise(list);
    block.append(title, list, button("Add exercise", () => addProgramExercise(list)), button("Remove workout", () => block.remove()));
    container.append(block);
  }

  function workoutExercises(workout) {
    if (Array.isArray(workout.exercises)) return workout.exercises;
    return (workout.groups || []).flatMap((group) => Array.isArray(group) ? group : (group.exercises || []));
  }

  function renderProgram(program) {
    const client = state.client;
    if (!program) {
      body.append(element("p", "No active program is available for this client."));
      return;
    }
    loadLibrary();
    const form = element("form");
    const [titleLabel, title] = field("Program title", "text", { maxlength: "120", required: "" }, program.title);
    const [descriptionLabel, description] = field("Summary", "textarea", { maxlength: "1500", rows: "3" }, program.summary);
    const kept = new Set(program.workouts || []);
    const current = element("div", null, "trainer-form-list");
    (program.workouts || []).forEach((workout) => {
      const block = element("div", null, "trainer-program-block");
      block.append(element("h3", workout.title || "Workout"));
      for (const exercise of workoutExercises(workout)) {
        block.append(element("p", [exercise.name, exercise.prescription].filter(Boolean).join(" · "), "trainer-small"));
      }
      const toggle = button("Remove workout", () => {
        if (kept.delete(workout)) toggle.textContent = "Undo removal";
        else {
          kept.add(workout);
          toggle.textContent = "Remove workout";
        }
      });
      block.append(toggle);
      current.append(block);
    });
    const additions = element("div", null, "trainer-form-list");
    const status = element("p", "", "trainer-status");
    status.setAttribute("role", "status");
    form.append(titleLabel, descriptionLabel, current, additions,
      button("Add workout", () => appendProgramWorkout(additions)), submitButton("Save workout program"), status);
    bindForm(form, status, async () => {
      const newWorkouts = [...additions.children].map((block) => ({
        title: block.querySelector('[name="workout"]').value.trim(),
        exercises: [...block.querySelectorAll(".trainer-form-row")].map((row) => ({
          name: row.querySelector('[name="exercise"]').value.trim(),
          sets: Number(row.querySelector('[name="sets"]').value),
          reps: Number(row.querySelector('[name="reps"]').value)
        }))
      }));
      const previous = (program.workouts || []).filter((workout) => kept.has(workout));
      const sameWorkouts = previous.length === (program.workouts || []).length && newWorkouts.length === 0;
      const saved = await rpc("trainer_save_program", {
        p_client_id: client.id, p_revision: program.revision,
        p_title: title.value.trim(), p_summary: description.value.trim(),
        p_workouts: sameWorkouts ? null : [...previous, ...newWorkouts]
      });
      if (state.client?.id === client.id && state.details) {
        state.details.program = saved;
        if (state.section === "program") {
          renderClient();
          get("workspace-status").textContent = "Workout program saved.";
        }
      }
    });
    body.append(form);
  }

  async function loadConversation() {
    const client = state.client;
    const current = () => state.client?.assignment_id === client.assignment_id && state.section === "messages" && list.isConnected;
    const list = element("ul", null, "trainer-list");
    const status = element("p", "Loading messages…", "trainer-status");
    status.setAttribute("role", "status");
    body.append(list, status);
    let oldest = null;
    const more = button("Load earlier messages", () => loadOlder(oldest));
    more.hidden = true;
    body.append(more);
    const form = element("form");
    const [label, input] = field("Message", "textarea", { maxlength: "2000", rows: "3", required: "" });
    form.append(label, submitButton("Send message"));
    body.append(form);
    let requestId = crypto.randomUUID();

    function messageRow(row) {
      const item = record(row.sender_role === "trainer" ? "You" : (client.display_name || "Client"), [date(row.created_at, true)]);
      item.append(element("p", row.body, "trainer-message"));
      return item;
    }

    async function loadOlder(before = null) {
      more.disabled = true;
      try {
        const page = await rpc("gruntr_trainer_messages", { p_assignment_id: client.assignment_id, p_before_id: before });
        if (!current()) return;
        const newest = page[0]?.id;
        if (!before) {
          renderList(list, [...page].reverse(), "No messages yet.", messageRow);
          list.querySelector(".trainer-muted")?.setAttribute("data-no-messages", "");
          if (newest) await rpc("gruntr_trainer_mark_messages_read", { p_assignment_id: client.assignment_id, p_through_id: newest });
        } else list.prepend(...[...page].reverse().map(messageRow));
        oldest = page.at(-1)?.id;
        more.hidden = page.length < 50;
        status.textContent = "";
      } catch (error) {
        if (current() && error.name !== "AbortError") status.textContent = message(error, "Couldn’t open messages. Try again.");
      } finally {
        more.disabled = false;
      }
    }

    bindForm(form, status, async () => {
      const value = input.value.trim();
      if (!value) return;
      const sent = await rpc("gruntr_trainer_send_message", { p_assignment_id: client.assignment_id, p_request_id: requestId, p_body: value });
      if (current()) {
        list.querySelector("[data-no-messages]")?.remove();
        list.append(messageRow(sent));
        input.value = "";
        requestId = crypto.randomUUID();
        status.textContent = "Message sent.";
      }
    });
    await loadOlder();
  }

  async function loadNote() {
    const client = state.client;
    const status = element("p", "Loading private notes…", "trainer-status");
    status.setAttribute("role", "status");
    body.append(status);
    try {
      const note = await rpc("gruntr_trainer_get_note", { p_assignment_id: client.assignment_id });
      if (state.client?.assignment_id !== client.assignment_id || state.section !== "notes" || !status.isConnected) return;
      const form = element("form");
      const [label, input] = field("Private trainer notes", "textarea", { maxlength: "8000", rows: "6" }, note?.body);
      form.append(label, element("p", "Only you can see these notes. Use Messages for anything you want the client to read.", "trainer-muted"), submitButton("Save notes"));
      status.textContent = "";
      body.prepend(form);
      bindForm(form, status, async () => {
        await rpc("gruntr_trainer_save_note", { p_assignment_id: client.assignment_id, p_body: input.value.trim() });
        status.textContent = "Notes saved.";
      });
    } catch (error) {
      if (error.name !== "AbortError") status.textContent = message(error, "Couldn’t load private notes.");
    }
  }

  async function loadParqRequests() {
    const client = state.client;
    const sectionTitle = element("h3", "PAR-Q fitness questionnaire");
    const list = element("ul", null, "trainer-list");
    const status = element("p", "", "trainer-status");
    status.setAttribute("role", "status");
    const current = () => list.isConnected && state.client?.assignment_id === client.assignment_id && state.section === "parq";
    const actions = element("div", null, "trainer-actions");
    const send = button("Send PAR-Q questionnaire", () => changeRequest(async () => {
      await rpc("gruntr_trainer_request_parq", { p_client_id: client.id });
      return "Questionnaire sent to " + (client.display_name || "your client") + " in GRUNTR.";
    }), "trainer-primary");
    const refresh = button("Refresh", () => load());
    actions.append(send, refresh);
    body.append(sectionTitle, actions, status, list);

    let requests = null;
    let busy = false;
    function updateControls() {
      send.disabled = busy || !requests || requests.some((request) => request.state === "pending");
      refresh.disabled = busy;
    }

    function renderRequest(request) {
      const statusLabel = { pending: "Awaiting response", completed: "Completed", cancelled: "Cancelled" }[request.state];
      const row = record(statusLabel || "Questionnaire", [
        "Client: " + request.client_name,
        "Coach: " + request.trainer_name,
        "Sent " + date(request.sent_at, true),
        request.completed_at ? "Completed " + date(request.completed_at, true) : ""
      ]);
      if (request.state === "pending") {
        const pendingActions = element("div", null, "trainer-actions");
        const url = new URL("/client-parq.html", window.location.origin);
        url.searchParams.set("request", request.id);
        const copy = button("Copy client link", async () => {
          try {
            await navigator.clipboard.writeText(url.href);
            if (current()) status.textContent = "Client link copied.";
          } catch {
            if (!current()) return;
            const [label, input] = field("Private client link", "text", { readonly: "" }, url.href);
            copy.replaceWith(label);
            input.focus();
            input.select();
          }
        });
        pendingActions.append(copy, button("Cancel request", () => changeRequest(async () => {
          const cancelled = await rpc("gruntr_trainer_cancel_parq", { p_request_id: request.id });
          return cancelled ? "Questionnaire request cancelled." : "This request was already updated.";
        })));
        row.append(pendingActions);
      } else if (request.state === "completed") {
        const details = element("div");
        const review = button("View answers", async () => {
          if (details.hasChildNodes()) {
            details.replaceChildren();
            review.textContent = "View answers";
            return;
          }
          review.disabled = true;
          try {
            const submission = await rpc("gruntr_trainer_parq_request", { p_request_id: request.id });
            if (!current() || !details.isConnected) return;
            details.append(parqAnswers(submission.answers));
            review.textContent = "Hide answers";
          } catch (error) {
            if (current() && error.name !== "AbortError") status.textContent = message(error, "Couldn’t open the completed form.");
          } finally {
            review.disabled = false;
          }
        });
        row.append(review, details);
      }
      return row;
    }

    async function load(success = "") {
      status.textContent = "Loading questionnaires…";
      requests = null;
      updateControls();
      refresh.disabled = true;
      try {
        const result = await rpc("gruntr_trainer_parq_requests", { p_client_id: client.id });
        if (!current()) return;
        requests = result;
        renderList(list, requests, "No questionnaires sent yet.", renderRequest);
        status.textContent = success;
      } catch (error) {
        if (current() && error.name !== "AbortError") {
          status.textContent = message(error, "Couldn’t load questionnaires. Try again.");
        }
      } finally {
        updateControls();
      }
    }

    async function changeRequest(operation) {
      if (busy) return;
      busy = true;
      updateControls();
      try {
        const feedback = await operation();
        if (current()) await load(feedback);
      } catch (error) {
        if (current() && error.name !== "AbortError") {
          status.textContent = message(error, "Couldn’t update the questionnaire request.");
        }
      } finally {
        busy = false;
        updateControls();
      }
    }

    await load();
  }

  function parqAnswers(answers) {
    if (!window.GRUNTR_PARQ_GROUPS) return element("p", "Reload this page to see the answers.");
    const details = element("div", null, "trainer-content-stack");
    for (const group of window.GRUNTR_PARQ_GROUPS) {
      const list = element("dl", null, "trainer-parq-answers");
      for (const { key, label } of group.fields) {
        const value = answers?.[key];
        if (value == null || value === "" || (Array.isArray(value) && !value.length)) continue;
        list.append(element("dt", label), element("dd", Array.isArray(value) ? value.join(", ") : String(value), "trainer-message"));
      }
      if (list.hasChildNodes()) {
        const section = element("section");
        section.append(element("h3", group.title), list);
        details.append(section);
      }
    }
    return details.hasChildNodes() ? details : element("p", "No answers are available for this request.");
  }

  function addLogSet(exercise = "", reps = "") {
    const list = get("log-sets");
    const row = element("div", null, "trainer-form-row");
    const [name] = field("Exercise", "text", { name: "exercise", required: "", maxlength: "120", list: "trainer-exercise-library" }, exercise);
    const [weight] = field("Weight (lb)", "number", { name: "weight", min: "0", max: "2500", step: "0.01", placeholder: "Optional" });
    const [rep] = field("Reps", "number", { name: "reps", min: "1", max: "999", required: "" }, reps);
    row.append(name, weight, rep, button("Remove", () => {
      row.remove();
      if (!list.children.length) addLogSet();
    }));
    list.append(row);
  }

  function resetLog() {
    logSessionId = crypto.randomUUID();
    get("log-form").reset();
    const date = get("log-date");
    date.value = localDate();
    date.max = date.value;
    get("log-sets").replaceChildren();
    addLogSet();
    updateLogTemplates();
  }

  async function updateLogTemplates() {
    const request = ++state.logOpen;
    const clientId = get("log-client").value;
    const control = get("log-template");
    control.replaceChildren(new Option("Blank workout", ""));
    control.disabled = true;
    if (!clientId) return;
    try {
      const detail = await rpc("trainer_get_client", { p_client_id: clientId });
      if (request !== state.logOpen || get("log-client").value !== clientId) return;
      (detail.program?.workouts || []).forEach((workout, index) => {
        const option = new Option(workout.title, String(index));
        option.workout = workout;
        control.add(option);
      });
      control.disabled = control.options.length <= 1;
    } catch (error) {
      if (request === state.logOpen && error.name !== "AbortError") {
        get("log-status").textContent = message(error, "Couldn’t load program workouts. You can still log a blank workout.");
      }
    }
  }

  function clearWorkspace() {
    state.generation++;
    state.home = null;
    sessionTracker.reset();
    state.activity = null;
    state.inbox = null;
    clearClient();
    for (const id of ["activity", "inbox", "invites", "clients", "exercise-library"]) get(id).replaceChildren();
    for (const id of ["name", "studio", "workspace-status", "log-status"]) get(id).textContent = "";
    get("identity").hidden = true;
    get("client-count").textContent = "0";
    get("invite-count").textContent = "0";
    get("unread-count").textContent = "0";
    get("invite-form").reset();
    get("affiliation").defaultValue = "";
    get("affiliation-form").reset();
    get("affiliation-status").textContent = "";
    clearInviteLink();
    get("invite-card").hidden = true;
    libraryLoaded = false;
    refreshRoster();
    resetLog();
    get("workspace").hidden = true;
    get("switch-workspace").hidden = true;
    get("settings-button").hidden = true;
    get("access").hidden = false;
    navigate("home", false);
  }

  function syncSession(session) {
    const user = session?.user;
    if (state.identity === (user?.id ?? null) && state.generation) return;
    state.identity = user?.id ?? null;
    state.workspaceAccessChecked = false;
    clearWorkspace();
    get("signout").hidden = !user;
    get("auth").hidden = Boolean(user);
    get("recheck").hidden = true;
    get("auth-status").textContent = user ? "Checking trainer access…" : "Use your approved trainer email to sign in.";
    if (user) refreshHome();
  }

  function clearInviteLink() {
    get("invite-url").value = "";
    get("invite-email").removeAttribute("href");
    get("invite-result").hidden = true;
  }

  document.querySelectorAll("[data-view], [data-open-view]").forEach((control) => {
    control.addEventListener("click", () => navigate(control.dataset.view || control.dataset.openView));
  });
  document.querySelectorAll("[data-home-section]").forEach((control) => {
    control.addEventListener("click", () => document.getElementById(control.dataset.homeSection)?.focus());
  });
  get("client-nav").querySelectorAll("[data-client-view]").forEach((control) => {
    control.addEventListener("click", () => showClientSection(control.dataset.clientView));
  });
  get("invite-start").addEventListener("click", () => {
    get("invite-card").hidden = false;
    get("invite-form").elements.email.focus();
  });
  bindForm(get("invite-form"), get("workspace-status"), async (data) => {
    const invite = await rpc("gruntr_trainer_create_invite", { p_email: String(data.get("email")).trim() });
    const url = new URL("/trainer-invite.html", window.location.origin);
    url.hash = "token=" + encodeURIComponent(invite.token);
    get("invite-url").value = url.href;
    get("invite-email").href = "mailto:" + encodeURIComponent(invite.email).replace("%40", "@")
      + "?subject=" + encodeURIComponent("Your GRUNTR trainer invitation")
      + "&body=" + encodeURIComponent("Hi,\n\nUse this link to confirm our trainer connection in GRUNTR:\n" + url.href);
    get("invite-result").hidden = false;
    get("invite-form").reset();
    get("invite-copy").focus();
    get("workspace-status").textContent = "Invite created for " + invite.email + ".";
    await refreshHome();
  });
  get("invite-copy").addEventListener("click", async () => {
    const field = get("invite-url");
    try {
      await navigator.clipboard.writeText(field.value);
      get("workspace-status").textContent = "Invite link copied.";
    } catch {
      field.focus();
      field.select();
      get("workspace-status").textContent = "Copy the selected link to share it.";
    }
  });
  get("recheck").addEventListener("click", () => {
    state.workspaceAccessChecked = false;
    refreshHome();
  });
  get("signout").addEventListener("click", async () => {
    const { error } = await api.auth.signOut({ scope: "local" });
    if (!error) syncSession(null);
    else (get("workspace").hidden ? get("auth-status") : get("workspace-status")).textContent = "Couldn’t sign out. Try again.";
  });
  bindForm(get("auth"), get("auth-status"), async (data, submit) => {
    const email = String(data.get("email")).trim();
    const password = String(data.get("password"));
    if (submit.value === "signup") {
      if (password.length < 8) {
        get("auth-status").textContent = "Choose a password with at least 8 characters.";
        return;
      }
      const { data, error } = await api.auth.signUp({
        email, password, options: { emailRedirectTo: new URL("/trainer-workspace.html", location.origin).href }
      });
      if (error) throw error;
      get("auth").reset();
      if (data.session) syncSession(data.session);
      else get("auth-status").textContent = "Check your email, then sign in with the same address your GRUNTR admin invited.";
      return;
    }
    const { data: result, error } = await api.auth.signInWithPassword({ email, password });
    if (error) {
      get("auth-status").textContent = "Check your email and password, then try again.";
      return;
    }
    get("auth").reset();
    syncSession(result.session);
  }, "Couldn’t create your trainer account. Please try again.");
  get("add-set").addEventListener("click", () => addLogSet());
  get("log-client").addEventListener("change", updateLogTemplates);
  get("log-template").addEventListener("change", (event) => {
    const workout = event.target.selectedOptions[0]?.workout;
    if (!workout) return;
    const form = get("log-form");
    if ([...get("log-sets").querySelectorAll("input")].some((input) => input.value) &&
      !window.confirm("Replace these sets with sets from the selected workout?")) {
      event.target.value = "";
      return;
    }
    form.elements.title.value = workout.title;
    get("log-sets").replaceChildren();
    for (const exercise of workoutExercises(workout)) {
      const match = String(exercise.prescription || "").match(/^(\d+)\s*[×x]\s*(\d+)/i);
      const count = Math.min(20, Number(match?.[1]) || 1);
      for (let index = 0; index < count; index++) addLogSet(exercise.name, match?.[2] || "");
    }
    if (!get("log-sets").children.length) addLogSet();
  });
  bindForm(get("affiliation-form"), get("affiliation-status"), async (data) => {
    const studioName = await rpc("gruntr_trainer_set_affiliation", {
      p_studio_name: String(data.get("studio") || "").trim() || null
    });
    // An earlier home request may still contain the previous company name.
    selectionRefresh = (selectionRefresh ?? 0) + 1;
    state.home.trainer.studio_name = studioName;
    renderAffiliation(studioName);
    get("affiliation-form").reset();
    get("affiliation-status").textContent = "Trainer profile saved.";
  }, "Couldn’t save the trainer profile. Try again.");

  bindForm(get("log-form"), get("log-status"), async (data) => {
    const rows = [...get("log-sets").children];
    if (rows.length > 200) {
      get("log-status").textContent = "Log up to 200 sets per workout. Remove some sets to continue.";
      return;
    }
    const sets = rows.map((row) => ({
      exercise: row.querySelector('[name="exercise"]').value.trim(),
      weight: row.querySelector('[name="weight"]').value === "" ? null : Number(row.querySelector('[name="weight"]').value),
      reps: Number(row.querySelector('[name="reps"]').value)
    }));
    await rpc("trainer_log_workout", {
      p_client_id: data.get("client"), p_session_id: logSessionId,
      p_title: String(data.get("title")).trim(), p_date: data.get("date"), p_sets: sets
    });
    resetLog();
    get("log-status").textContent = "Workout saved to the client’s history.";
  });

  if (!api) {
    get("auth-status").textContent = "Can’t connect to GRUNTR. Reload this page to try again.";
    return;
  }
  api.auth.onAuthStateChange((_event, session) => { setTimeout(() => syncSession(session), 0); });
  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "visible" && state.identity) refreshHome();
  });
})();
