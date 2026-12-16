(() => {
  "use strict";

  const root = document.querySelector(".gruntr-owner");
  if (!root) return;

  const config = window.FWB_SUPABASE_CONFIG;
  const client = config?.url && config.anonKey && window.supabase && window.FWB_AUTH_SESSION
    ? window.supabase.createClient(config.url, config.anonKey, {
        auth: { storage: window.FWB_AUTH_SESSION.storage, persistSession: true, autoRefreshToken: true, detectSessionInUrl: true }
      })
    : null;
  const tabs = new Set(["trainers", "groups", "reports", "approvals", "studio"]);
  const tabLinks = [...root.querySelectorAll("[data-owner-tab]")];
  const panels = [...root.querySelectorAll("[data-owner-panel]")];
  const element = (name) => root.querySelector(`[data-owner-${name}]`);
  const cityPicker = element("city-picker");
  const cityOptions = new Map();
  const studioForm = element("studio-form");
  const studioClient = element("studio-client");
  const studioTrainer = element("studio-trainer");
  const trainerForm = element("trainer-form");
  const trainerList = element("trainer-list");
  const date = new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" });
  const joinedDate = new Intl.DateTimeFormat(undefined, { dateStyle: "medium" });
  const clubNames = {
    running: "Run Club", pickleball: "Pickleball", volleyball: "Volleyball", tennis: "Tennis",
    hiking: "Hiking", cycling: "Cycling", basketball: "Basketball", soccer: "Soccer", frisbee: "Frisbee",
    swimming: "Swim Club"
  };
  const reportLabels = { open: "Open", resolved: "Resolved", dismissed: "Dismissed" };
  let ownerId = null;
  let authVersion = 0;
  let activeTab = null;
  let approvals = null;
  let squadApprovals = null;
  let selectedCity = null;
  let selectedClub = null;
  let cityOptionsRequest = 0;
  let cityRequest = 0;
  let usersRequest = 0;
  let usersCursor = null;
  const userCities = new Map();
  let groupRows = [];
  let pendingAction = false;
  let studioSession = null;
  let trainerSession = null;

  function create(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text != null) node.textContent = text;
    return node;
  }

  function button(text, className = "button button-ghost") {
    const node = create("button", className, text);
    node.type = "button";
    return node;
  }

  function cityName(city) {
    return [city.name, city.region, city.country === "US" ? "" : city.country].filter(Boolean).join(", ");
  }

  function counts(row) {
    const members = row.member_count || 0;
    const posts = row.post_count || 0;
    const reports = row.open_report_count || 0;
    return `${members} ${members === 1 ? "member" : "members"} · ${posts} ${posts === 1 ? "post" : "posts"} · ${reports} open ${reports === 1 ? "report" : "reports"}`;
  }

  function timestamp(value) {
    const time = new Date(value);
    return value && !Number.isNaN(time.valueOf()) ? date.format(time) : "";
  }

  function requestedTab() {
    const value = new URLSearchParams(window.location.search).get("tab");
    return tabs.has(value) ? value : "groups";
  }

  function loginDestination(tab) {
    const returnTo = `/gruntr-admin.html?tab=${tab}`;
    return `/coach-login.html?return_to=${encodeURIComponent(returnTo)}`;
  }

  function resetBoard() {
    selectedClub = null;
    posts.clear();
    element("board").hidden = true;
  }

  function clearWorkspace() {
    authVersion++;
    cityRequest++;
    ownerId = null;
    activeTab = null;
    const previous = [approvals, squadApprovals];
    approvals = null;
    squadApprovals = null;
    previous.forEach((queue) => queue?.destroy());
    selectedCity = null;
    groupRows = [];
    pendingAction = false;
    clearCityOptions();
    clearSpotterUsers();
    clearStudio();
    clearTrainers();
    reports.clear();
    resetBoard();
    element("group-list").replaceChildren();
    element("workspace").hidden = true;
    element("sign-out").hidden = true;
    element("access").hidden = false;
  }

  function showAccess(message, { login = false, retry = false, signOut = false } = {}) {
    clearWorkspace();
    element("access-status").textContent = message;
    element("login").href = loginDestination(requestedTab());
    element("login").hidden = !login;
    element("retry-access").hidden = !retry;
    element("sign-out").hidden = !signOut;
  }

  async function rpc(name, parameters) {
    const version = authVersion;
    if (!ownerId) throw new DOMException("Owner session closed", "AbortError");
    const { data, error } = await client.rpc(name, parameters);
    if (version !== authVersion) throw new DOMException("Owner session changed", "AbortError");
    if (error) throw error;
    return data;
  }

  function displayError(error, status, fallback) {
    if (error?.name === "AbortError") return;
    if (error?.code === "42501" || error?.code === "PGRST301") {
      showAccess("This workspace requires your GRUNTR owner account.", { login: true, signOut: true });
    } else if (error?.code === "PGRST202") {
      status.textContent = "This tool is unavailable right now.";
    } else {
      status.textContent = fallback;
    }
  }

  function clearTrainers() {
    trainerSession = null;
    trainerForm.reset();
    trainerForm.closest("details").open = false;
    trainerList.replaceChildren();
    element("trainer-fields").disabled = true;
    element("trainer-refresh").disabled = false;
    element("trainer-list-status").textContent = "";
    element("trainer-form-status").textContent = "";
    element("trainer-assignment-status").textContent = "";
  }

  async function withTrainerControls(run) {
    const session = trainerSession;
    if (!session || session.busy) return;
    function setBusy(busy) {
      session.busy = busy;
      element("trainer-fields").disabled = busy || !session.ready;
      element("trainer-refresh").disabled = busy;
      trainerList.querySelectorAll("button").forEach((action) => { action.disabled = busy; });
    }
    setBusy(true);
    try {
      await run(session);
    } finally {
      if (trainerSession === session) setBusy(false);
    }
  }

  function renderTrainerDirectory({ trainers, assignments }) {
    const byTrainer = new Map();
    for (const assignment of assignments) {
      const clients = byTrainer.get(assignment.trainer_id) ?? [];
      clients.push(assignment);
      byTrainer.set(assignment.trainer_id, clients);
    }

    trainerList.replaceChildren(...trainers.map((trainer) => {
      const row = create("li", "owner-trainer-row");
      const heading = create("div", "owner-heading-row");
      heading.append(create("h3", "", trainer.display_name),
        create("span", "owner-trainer-state", trainer.enabled ? "Enabled" : "Disabled"));
      const identity = create("p", "owner-meta", trainer.email);
      const studio = create("p", "owner-trainer-studio", trainer.studio_name || "No studio on file");
      const clients = byTrainer.get(trainer.id) ?? [];
      const count = create("p", "owner-meta owner-trainer-client-count", clients.length
        ? `${clients.length} assigned ${clients.length === 1 ? "client" : "clients"}`
        : "No assigned clients");
      row.append(heading, identity, studio, count);
      if (clients.length) {
        const list = create("ul", "owner-list owner-trainer-clients");
        list.setAttribute("aria-label", `Clients assigned to ${trainer.display_name}`);
        for (const assignment of clients) {
          const item = create("li", "owner-trainer-client");
          const details = create("div");
          details.append(create("strong", "", assignment.client_email));
          const assigned = timestamp(assignment.assigned_at);
          if (assigned) details.append(create("p", "owner-meta", `Assigned ${assigned}`));
          const end = button("End assignment");
          end.setAttribute("aria-label", `End assignment for ${assignment.client_email}`);
          end.addEventListener("click", () => endTrainerAssignment(trainer, assignment));
          item.append(details, end);
          list.append(item);
        }
        row.append(list);
      }
      return row;
    }));
  }

  async function loadTrainers(session) {
    const status = element("trainer-list-status");
    status.textContent = "Loading trainers…";
    try {
      const directory = await rpc("gruntr_owner_trainers");
      if (trainerSession !== session) return;
      const trainers = directory.trainers.filter((trainer) => trainer.id !== ownerId);
      renderTrainerDirectory({ trainers, assignments: directory.assignments });
      session.ready = true;
      status.textContent = trainers.length ? "" : "No trainer accounts have been enabled yet.";
    } catch (error) {
      if (trainerSession !== session) return;
      session.ready = false;
      trainerList.replaceChildren();
      displayError(error, status, "Couldn’t load trainers. Refresh to try again.");
    }
  }

  function enableTrainer(event) {
    event.preventDefault();
    if (!trainerSession?.ready || trainerSession.busy) return;
    const fields = new FormData(trainerForm);
    const name = fields.get("display_name").trim();
    const status = element("trainer-form-status");
    if (!name) {
      status.textContent = "Enter a display name.";
      trainerForm.elements.display_name.focus();
      return;
    }
    withTrainerControls(async (session) => {
      status.textContent = "Checking the account…";
      try {
        const trainer = await rpc("gruntr_owner_set_trainer", {
          p_email: fields.get("email").trim(),
          p_display_name: name,
          p_studio_name: fields.get("studio_name").trim() || null,
          p_enabled: true
        });
        if (trainerSession !== session) return;
        trainerForm.reset();
        status.textContent = `${trainer.display_name} is enabled.`;
      } catch (error) {
        if (trainerSession !== session) return;
        displayError(error, status, error?.code === "22023"
          ? "Use a separate, verified GRUNTR account with no active client assignment. Check the email and try again."
          : "Couldn’t enable the trainer. Try again.");
        return;
      }
      await loadTrainers(session);
    });
  }

  function endTrainerAssignment(trainer, assignment) {
    if (!trainerSession?.ready || trainerSession.busy) return;
    if (!window.confirm(`End ${trainer.display_name}’s assignment with ${assignment.client_email}? The trainer will lose access to this client.`)) return;
    const status = element("trainer-assignment-status");
    withTrainerControls(async (session) => {
      status.textContent = "Ending assignment…";
      try {
        const ended = await rpc("gruntr_trainer_end_assignment", { p_assignment_id: assignment.id });
        if (trainerSession !== session) return;
        status.textContent = ended ? `Assignment ended for ${assignment.client_email}.` : "This assignment has already ended.";
      } catch (error) {
        if (trainerSession === session) displayError(error, status, "Couldn’t end the assignment. Try again.");
        return;
      }
      await loadTrainers(session);
      if (trainerSession === session && activeTab === "trainers") element("trainer-directory-title").focus();
    });
  }

  function paginatedList(key, pageSize, request, rowElement, empty, errorMessage) {
    const list = element(`${key}-list`);
    const status = element(`${key}-status`);
    const more = element(`more-${key}s`);
    let version = 0;
    let length = 0;

    function clear() {
      version++;
      length = 0;
      list.replaceChildren();
      status.textContent = "";
      more.hidden = true;
      more.disabled = false;
    }

    async function load(append = false) {
      if (!append) clear();
      const current = ++version;
      more.disabled = true;
      status.textContent = append ? "Loading more…" : "Loading…";
      try {
        const rows = await request(pageSize, length);
        if (current !== version) return;
        if (!Array.isArray(rows)) throw new Error("Expected a list.");
        list.append(...rows.map(rowElement));
        length += rows.length;
        status.textContent = length ? "" : empty();
        more.hidden = rows.length < pageSize;
      } catch (error) {
        if (current === version) displayError(error, status, errorMessage);
      } finally {
        if (current === version) more.disabled = false;
      }
    }

    more.addEventListener("click", () => load(true));
    return { clear, load };
  }

  function clearCityOptions() {
    cityOptionsRequest++;
    cityOptions.clear();
    cityPicker.length = 1;
    cityPicker.value = "";
    cityPicker.disabled = true;
    element("city-status").textContent = "";
  }

  async function loadCityOptions() {
    clearCityOptions();
    const current = cityOptionsRequest;
    const status = element("city-status");
    status.textContent = "Loading cities…";
    try {
      const rows = await rpc("gruntr_admin_spotter_city_options");
      if (current !== cityOptionsRequest) return;
      if (!Array.isArray(rows)) throw new Error("Expected a city list.");
      const options = document.createDocumentFragment();
      for (const city of rows) {
        cityOptions.set(city.id, city);
        options.append(new Option(cityName(city), city.id));
      }
      cityPicker.append(options);
      cityPicker.disabled = rows.length === 0;
      status.textContent = rows.length ? "" : "City options will appear when Spotter has profiles or club activity.";
    } catch (error) {
      if (current === cityOptionsRequest) displayError(error, status, "Couldn’t load cities. Refresh to try again.");
    }
  }

  function clearSpotterUsers() {
    usersRequest++;
    usersCursor = null;
    userCities.clear();
    const list = element("user-list");
    list.replaceChildren();
    list.hidden = true;
    element("user-status").textContent = "";
    element("user-more").hidden = true;
    element("user-more").disabled = false;
  }

  function appendSpotterUser(user) {
    let cityList = userCities.get(user.city_id);
    if (!cityList) {
      const city = cityName({ name: user.city_name, region: user.city_region, country: user.city_country });
      const group = create("section", "owner-user-city");
      cityList = create("ul");
      group.append(create("h3", "", city), cityList);
      element("user-list").append(group);
      userCities.set(user.city_id, cityList);
    }
    const row = create("li", "owner-user-row");
    const joined = new Date(user.accepted_at);
    const metadata = [
      user.clubs_only === true ? "Clubs only" : user.active === false ? "Inactive" : "",
      user.accepted_at && !Number.isNaN(joined.valueOf()) ? `Joined ${joinedDate.format(joined)}` : ""
    ].filter(Boolean);
    row.append(create("strong", "", user.display_name || "Spotter member"));
    if (metadata.length) row.append(create("span", "owner-meta", metadata.join(" · ")));
    cityList.append(row);
  }

  async function loadSpotterUsers(append = false) {
    if (!append) clearSpotterUsers();
    const current = ++usersRequest;
    const status = element("user-status");
    const more = element("user-more");
    more.disabled = true;
    status.textContent = append ? "Loading more users…" : "Loading Spotter users…";
    try {
      const params = {
        p_limit: 50,
        p_after_city: usersCursor?.city ?? null,
        p_after_name: usersCursor?.name ?? null,
        p_after_id: usersCursor?.id ?? null
      };
      const result = selectedCity
        ? await rpc("gruntr_admin_spotter_users_in_city", { ...params, p_city_id: selectedCity.id })
        : await rpc("gruntr_admin_spotter_users", params);
      if (current !== usersRequest) return;
      if (!Array.isArray(result?.users)) throw new Error("Expected a Spotter user list.");
      result.users.forEach(appendSpotterUser);
      usersCursor = result.next_cursor;
      element("user-list").hidden = userCities.size === 0;
      status.textContent = userCities.size ? "" :
        selectedCity ? "No Spotter profiles in this city." : "No Spotter profiles yet.";
      more.hidden = !usersCursor;
    } catch (error) {
      if (current === usersRequest) {
        displayError(error, status, "Couldn’t load Spotter users. Refresh to try again.");
      }
    } finally {
      if (current === usersRequest) more.disabled = false;
    }
  }

  async function selectCity(city) {
    selectedCity = city;
    const current = ++cityRequest;
    resetBoard();
    element("group-list").replaceChildren();
    groupRows = [];
    loadSpotterUsers();
    const status = element("group-status");
    element("board-title").textContent = city && city.id !== "unassigned" ? cityName(city) : "Club boards";
    if (!city || city.id === "unassigned") {
      status.textContent = city ? "Club boards are organized by city." : "Choose a city to see its clubs.";
      return;
    }
    status.textContent = "Loading clubs…";
    try {
      const rows = await rpc("gruntr_admin_spotter_groups", { p_city_id: city.id });
      if (cityRequest !== current || activeTab !== "groups") return;
      if (!Array.isArray(rows)) throw new Error("Expected a list.");
      groupRows = rows;
      renderGroups();
      status.textContent = rows.length ? "" : "No clubs in this city.";
    } catch (error) {
      if (cityRequest === current) displayError(error, status, "Couldn’t load clubs. Choose the city to try again.");
    }
  }

  function renderGroups() {
    element("group-list").replaceChildren(...groupRows.map((club) => {
      const control = button("", "owner-club");
      control.setAttribute("aria-pressed", String(club.id === selectedClub?.id));
      control.append(create("strong", "", clubNames[club.id] || club.id), create("span", "owner-meta", counts(club)));
      control.addEventListener("click", () => {
        selectedClub = club;
        const title = element("post-title");
        title.textContent = `${clubNames[club.id] || club.id} posts`;
        element("board").hidden = false;
        for (const node of element("group-list").querySelectorAll("button")) node.setAttribute("aria-pressed", String(node === control));
        posts.load();
      });
      return control;
    }));
  }

  async function save(button, call, parameters, reload, failure) {
    const current = ownerId;
    const tab = activeTab;
    if (!current || pendingAction) return;
    pendingAction = true;
    button.disabled = true;
    try {
      const changed = await rpc(call, parameters);
      if (changed !== true) throw new Error("Action was not confirmed.");
      if (activeTab === tab) await reload();
    } catch (error) {
      if (ownerId === current && activeTab === tab) {
        displayError(error, element(tab === "reports" ? "report-status" : "post-status"), failure);
      }
    } finally {
      if (ownerId === current) pendingAction = false;
      if (button.isConnected) button.disabled = false;
    }
  }

  function postVisibilityButton(id, hidden, reload) {
    const control = button(hidden ? "Restore post" : "Hide post");
    control.addEventListener("click", () => save(
      control, "gruntr_admin_set_spotter_post_hidden", { p_post_id: id, p_hidden: !hidden },
      reload, "Couldn’t update the post. Refresh and try again."
    ));
    return control;
  }

  function postRow(post) {
    const row = create("li", "owner-post-card");
    const state = post.deleted_at ? "Deleted by author" : post.hidden_at ? "Hidden" : "Visible";
    const reportCount = post.open_report_count || 0;
    row.append(
      create("strong", "", post.author_name || "Spotter member"),
      create("p", "owner-meta", [
        timestamp(post.created_at), state, post.legacy ? "Earlier ZIP board" : null,
        reportCount ? `${reportCount} open ${reportCount === 1 ? "report" : "reports"}` : null
      ].filter(Boolean).join(" · ")),
      create("p", "owner-post-text", post.body || "Post text unavailable.")
    );
    if (!post.deleted_at) {
      const actions = create("div", "owner-actions");
      actions.append(postVisibilityButton(post.id, Boolean(post.hidden_at), () => posts.load()));
      row.append(actions);
    }
    return row;
  }

  function reportRow(report) {
    const row = create("li", "owner-post-card");
    const location = cityName({ name: report.city_name, region: report.city_region, country: report.city_country });
    const group = clubNames[report.club_id] || report.club_id;
    row.append(create("strong", "", report.reason || "Reported post"), create("p", "owner-meta",
      [reportLabels[report.status], location, group, timestamp(report.created_at)].filter(Boolean).join(" · ")));
    if (report.details) row.append(create("p", "owner-post-text", report.details));
    if (report.post_body) {
      const content = create("blockquote");
      content.append(create("strong", "", report.author_name || "Spotter member"),
        create("p", "owner-post-text", report.post_body));
      row.append(content);
    }
    if (report.post_hidden_at || report.post_deleted_at) {
      row.append(create("p", "owner-meta", report.post_deleted_at ? "Post deleted by author" : "Post hidden"));
    }
    const actions = create("div", "owner-actions");
    if (report.post_id && !report.post_deleted_at) {
      actions.append(postVisibilityButton(report.post_id, Boolean(report.post_hidden_at), () => reports.load()));
    }
    if (report.status === "open") {
      for (const [label, status] of [["Resolve", "resolved"], ["Dismiss", "dismissed"]]) {
        const control = button(label);
        control.addEventListener("click", () => save(
          control, "gruntr_admin_resolve_spotter_report", { p_report_id: report.id, p_status: status },
          () => reports.load(), "Couldn’t update the report. Refresh and try again."
        ));
        actions.append(control);
      }
    }
    if (actions.childElementCount) row.append(actions);
    return row;
  }

  function clearStudioKey() {
    if (studioSession) studioSession.visibleLinkId = null;
    element("studio-token").value = "";
    element("studio-key").hidden = true;
    element("studio-copy-status").textContent = "";
  }

  function clearStudio() {
    studioSession = null;
    clearStudioKey();
    studioForm.reset();
    studioClient.length = 1;
    studioClient.disabled = true;
    studioTrainer.disabled = true;
    element("studio-create").disabled = true;
    element("studio-create-status").textContent = "";
    element("studio-links-status").textContent = "";
    element("studio-links").replaceChildren();
    element("studio-refresh").disabled = false;
  }

  function updateStudioControls(session) {
    const disabled = session.busy || !session.hasCandidates || !element("studio-key").hidden;
    studioClient.disabled = disabled;
    studioTrainer.disabled = disabled;
    element("studio-create").disabled = disabled || !studioClient.value || !studioTrainer.value.trim();
    for (const control of element("studio-links").querySelectorAll("button")) control.disabled = session.busy;
  }

  async function loadStudioCandidates(session) {
    const status = element("studio-create-status");
    status.textContent = "Loading coaching clients…";
    try {
      const rows = await rpc("studio_program_link_candidates");
      if (studioSession !== session) return;
      if (!Array.isArray(rows)) throw new Error("Expected a coaching client list.");
      const options = document.createDocumentFragment();
      for (const row of rows) {
        const label = [row.display_name, row.email].filter(Boolean).join(" · ");
        options.append(new Option(label || "Coaching client", row.client_id));
      }
      studioClient.append(options);
      session.hasCandidates = rows.length > 0;
      status.textContent = session.hasCandidates ? "" : "No eligible coaching clients.";
      updateStudioControls(session);
    } catch (error) {
      if (studioSession === session) displayError(error, status, "Couldn’t load coaching clients. Reload to try again.");
    }
  }

  function studioLinkRow(row, session) {
    const item = create("li", "owner-studio-link");
    const clientName = row.client_name || "Coaching client";
    const details = create("div");
    const status = row.revoked_at ? "Revoked" : "Active";
    details.append(
      create("strong", "", clientName),
      create("p", "owner-meta", [row.trainer_label, status, timestamp(row.revoked_at || row.created_at)].filter(Boolean).join(" · "))
    );
    item.append(details);
    if (!row.revoked_at) {
      const revoke = button("Revoke");
      revoke.disabled = session.busy;
      revoke.setAttribute("aria-label", `Revoke ${row.trainer_label} link for ${clientName}`);
      revoke.addEventListener("click", () => revokeStudioLink(session, row.id, clientName));
      item.append(revoke);
    }
    return item;
  }

  async function loadStudioLinks(session) {
    const request = ++session.linksRequest;
    const status = element("studio-links-status");
    const refresh = element("studio-refresh");
    refresh.disabled = true;
    status.textContent = "Loading program links…";
    try {
      const rows = await rpc("studio_program_links");
      if (studioSession !== session || request !== session.linksRequest) return;
      if (!Array.isArray(rows)) throw new Error("Expected a program link list.");
      element("studio-links").replaceChildren(...rows.map(row => studioLinkRow(row, session)));
      status.textContent = rows.length ? "" : "No Studio program links yet.";
    } catch (error) {
      if (studioSession === session && request === session.linksRequest) {
        displayError(error, status, "Couldn’t load program links. Refresh to try again.");
      }
    } finally {
      if (studioSession === session && request === session.linksRequest) refresh.disabled = false;
    }
  }

  function openStudio() {
    clearStudio();
    studioSession = { busy: false, hasCandidates: false, linksRequest: 0, visibleLinkId: null };
    loadStudioCandidates(studioSession);
    loadStudioLinks(studioSession);
  }

  async function createStudioLink(event) {
    event.preventDefault();
    const session = studioSession;
    const clientId = studioClient.value;
    const trainerLabel = studioTrainer.value.trim();
    if (!session || element("studio-create").disabled || !clientId || !trainerLabel) return;
    const status = element("studio-create-status");
    session.busy = true;
    updateStudioControls(session);
    status.textContent = "Approving the link…";
    try {
      const result = await rpc("create_studio_program_link", { p_client_id: clientId, p_trainer_label: trainerLabel });
      if (studioSession !== session) return;
      if (!result?.id || typeof result.token !== "string" || !result.token) throw new Error("Expected an access key.");
      studioForm.reset();
      session.visibleLinkId = result.id;
      element("studio-token").value = result.token;
      element("studio-key").hidden = false;
      status.textContent = "Studio link approved.";
      element("studio-copy").focus();
      loadStudioLinks(session);
    } catch (error) {
      if (studioSession === session) {
        const message = error?.code === "P0002" ? "This coaching client is no longer eligible. Reload to choose another."
          : "Couldn’t approve the Studio link. Try again.";
        displayError(error, status, message);
      }
    } finally {
      if (studioSession === session) {
        session.busy = false;
        updateStudioControls(session);
      }
    }
  }

  async function revokeStudioLink(session, linkId, clientName) {
    if (studioSession !== session || session.busy) return;
    if (!window.confirm(`Revoke Studio program access for ${clientName}?`)) return;
    session.busy = true;
    updateStudioControls(session);
    const status = element("studio-links-status");
    status.textContent = "Revoking the link…";
    try {
      const revoked = await rpc("revoke_studio_program_link", { p_link_id: linkId });
      if (studioSession !== session) return;
      if (revoked !== true) throw new Error("The link could not be revoked.");
      if (session.visibleLinkId === linkId) clearStudioKey();
      await loadStudioLinks(session);
    } catch (error) {
      if (studioSession === session) displayError(error, status, "Couldn’t revoke the link. Refresh to try again.");
    } finally {
      if (studioSession === session) {
        session.busy = false;
        updateStudioControls(session);
      }
    }
  }

  async function copyStudioKey() {
    const session = studioSession;
    const field = element("studio-token");
    const token = field.value;
    if (!session || !token) return;
    const status = element("studio-copy-status");
    try {
      await navigator.clipboard.writeText(token);
      if (studioSession === session && field.value === token) status.textContent = "Key copied.";
    } catch {
      if (studioSession !== session || field.value !== token) return;
      field.focus();
      field.select();
      status.textContent = "The key is selected. Copy it manually.";
    }
  }

  const posts = paginatedList(
    "post", 40, (limit, offset) => rpc("gruntr_admin_spotter_group_posts", {
      p_city_id: selectedCity.id, p_club_id: selectedClub.id, p_limit: limit, p_offset: offset
    }), postRow, () => "No posts in this club yet.", "Couldn’t load posts. Refresh to try again."
  );
  const reports = paginatedList(
    "report", 40, (limit, offset) => rpc("gruntr_admin_spotter_reports", {
      p_status: element("report-filter").value, p_limit: limit, p_offset: offset
    }), reportRow, () => "No reports match this status.", "Couldn’t load reports. Refresh to try again."
  );

  function changeTab(tab, updateHistory = false) {
    if (!ownerId || activeTab === tab) return;
    if (activeTab === "groups") {
      cityRequest++;
      clearCityOptions();
      clearSpotterUsers();
      resetBoard();
      selectedCity = null;
      groupRows = [];
    }
    if (activeTab === "reports") reports.clear();
    if (activeTab === "studio") clearStudio();
    activeTab = tab;
    if (updateHistory) window.history.pushState(null, "", `?tab=${tab}`);
    for (const link of tabLinks) {
      if (link.dataset.ownerTab === tab) link.setAttribute("aria-current", "page");
      else link.removeAttribute("aria-current");
    }
    for (const panel of panels) panel.hidden = panel.dataset.ownerPanel !== tab;
    approvals?.setActive(tab === "approvals");
    squadApprovals?.setActive(tab === "approvals");
    if (tab === "groups") {
      loadCityOptions();
      selectCity(null);
    }
    if (tab === "reports") reports.load();
    if (tab === "studio") openStudio();
    if (tab === "trainers") {
      trainerSession ??= { busy: false, ready: false };
      withTrainerControls(loadTrainers);
    }
    if (updateHistory) panels.find((panel) => panel.dataset.ownerPanel === tab)?.querySelector("h1, h2")?.focus();
  }

  // App-wide numbers that used to sit on the FWB coach Home.
  async function loadSummary() {
    const counts = [...root.querySelectorAll("[data-owner-summary-count]")];
    const status = element("summary-status");
    if (!client || !counts.length) return;
    try {
      const { data, error } = await client.rpc("gruntr_admin_spotter_summary");
      const values = counts.map((count) => data?.[count.dataset.ownerSummaryCount]);
      if (error || !values.every((value) => Number.isSafeInteger(value) && value >= 0)) throw error || new Error();
      counts.forEach((count, index) => { count.textContent = values[index].toLocaleString(); });
      status.hidden = true;
    } catch {
      counts.forEach((count) => { count.textContent = "—"; });
      status.textContent = "Spotter summary is unavailable.";
      status.hidden = false;
    }
  }

  async function verifyOwner() {
    if (!client) {
      showAccess("GRUNTR Admin couldn’t connect. Reload to try again.");
      return;
    }
    const current = ++authVersion;
    element("access-status").textContent = "Checking owner access…";
    element("retry-access").hidden = true;
    try {
      const { data, error } = await client.auth.getUser();
      if (current !== authVersion) return;
      if (error || !data?.user?.id) {
        showAccess("Sign in with your GRUNTR owner account.", { login: true });
        return;
      }
      const permission = await client.rpc("spotter_can_review_photos");
      if (current !== authVersion) return;
      if (permission.error) {
        showAccess("Owner access couldn’t be checked. Try again.", { retry: true, signOut: true });
        return;
      }
      if (permission.data !== true) {
        showAccess("This workspace requires your GRUNTR owner account.", { login: true, signOut: true });
        return;
      }
      ownerId = data.user.id;
      if (window.FWBSpotterApprovals) {
        const verifiedOwner = ownerId;
        const onAccessLost = () => {
          if (ownerId === verifiedOwner) showAccess("Your owner access has ended.", { login: true });
        };
        approvals = window.FWBSpotterApprovals.create({
          root: root.querySelector('[data-photo-source="spotter"]'), client, userId: verifiedOwner, onAccessLost
        });
        squadApprovals = window.FWBSpotterApprovals.create({
          root: root.querySelector('[data-photo-source="squad"]'), client, userId: verifiedOwner, onAccessLost,
          source: "squad"
        });
        await Promise.all([approvals.checkAccess(), squadApprovals.checkAccess()]);
      }
      if (current !== authVersion) return;
      element("access").hidden = true;
      element("workspace").hidden = false;
      changeTab(requestedTab());
      void loadSummary();
    } catch {
      if (current === authVersion) showAccess("Owner access couldn’t be checked. Try again.", { retry: true });
    }
  }

  tabLinks.forEach((link) => link.addEventListener("click", (event) => {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || event.button !== 0) return;
    event.preventDefault();
    changeTab(link.dataset.ownerTab, true);
  }));
  window.addEventListener("popstate", () => changeTab(requestedTab()));
  window.addEventListener("pagehide", clearWorkspace);
  window.addEventListener("pageshow", (event) => { if (event.persisted) verifyOwner(); });
  cityPicker.addEventListener("change", () => selectCity(cityOptions.get(cityPicker.value) ?? null));
  trainerForm.addEventListener("submit", enableTrainer);
  element("trainer-refresh").addEventListener("click", () => withTrainerControls(loadTrainers));
  studioForm.addEventListener("submit", createStudioLink);
  studioClient.addEventListener("change", () => { if (studioSession) updateStudioControls(studioSession); });
  studioTrainer.addEventListener("input", () => { if (studioSession) updateStudioControls(studioSession); });
  element("studio-refresh").addEventListener("click", () => { if (studioSession) loadStudioLinks(studioSession); });
  element("studio-copy").addEventListener("click", copyStudioKey);
  element("studio-done").addEventListener("click", () => {
    if (!studioSession) return;
    clearStudioKey();
    element("studio-create-status").textContent = "";
    updateStudioControls(studioSession);
    studioClient.focus();
  });
  element("user-more").addEventListener("click", () => loadSpotterUsers(true));
  element("refresh-posts").addEventListener("click", () => posts.load());
  element("refresh-reports").addEventListener("click", () => reports.load());
  element("report-filter").addEventListener("change", () => reports.load());
  element("retry-access").addEventListener("click", verifyOwner);
  element("sign-out").addEventListener("click", async () => {
    showAccess("Signing out…");
    try {
      const { error } = await client.auth.signOut({ scope: "local" });
      if (error) throw error;
      showAccess("Sign in with your GRUNTR owner account.", { login: true });
    } catch {
      showAccess("Couldn’t sign out. Try again.", { signOut: true });
    }
  });
  client?.auth.onAuthStateChange((event, session) => {
    if (event === "SIGNED_OUT" || (ownerId && session?.user?.id && session.user.id !== ownerId)) {
      showAccess("Sign in with your GRUNTR owner account.", { login: true });
    }
  });
  verifyOwner();
})();
