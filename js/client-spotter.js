(() => {
  "use strict";

  const tabs = new Set(["discover", "groups", "matches", "profile", "inbox", "requests"]);
  const photoBucket = "spotter-profile-photos";
  const pageSize = 25;
  const genders = [["", "Everyone"], ["woman", "Women"], ["man", "Men"], ["nonbinary", "Nonbinary"]];
  const goals = ["Build strength", "Gain muscle", "Improve endurance", "Stay consistent", "Improve overall fitness", "Manage weight"];
  const days = [["mon", "Monday"], ["tue", "Tuesday"], ["wed", "Wednesday"], ["thu", "Thursday"], ["fri", "Friday"], ["sat", "Saturday"], ["sun", "Sunday"]];
  const periods = [["morning", "Morning"], ["afternoon", "Afternoon"], ["evening", "Evening"]];
  const radii = [5, 10, 25, 50];
  const demos = [
    ["Mateo", "man", "Build strength", "Intermediate", "demo-mateo.jpg", "A regular workout buddy", "M · W · F evenings, 6–8 PM", ["mon", "wed", "fri"], ["evening"]],
    ["Janelle", "woman", "Build strength", "Intermediate", "demo-janelle.jpg", "A training partner for meet prep", "T · Th mornings, 6:30–8 AM", ["tue", "thu"], ["morning"]],
    ["Ari", "nonbinary", "Improve overall fitness", "Intermediate", null, "Pick-up games and gym sessions", "W · F evenings, 6–8 PM", ["wed", "fri"], ["evening"]],
    ["Theo", "man", "Improve endurance", "Intermediate", null, "A weekend running partner", "Sa · Su mornings, 8–10 AM", ["sat", "sun"], ["morning"]]
  ].map(([name, gender, goal, level, image, preference, schedule, availabilityDays, availabilityPeriods]) => ({
    id: "demo-" + name.toLowerCase(),
    demo: true, name, gender, goals: [goal], level, image, schedule,
    preferences: [preference], availabilityDays, availabilityPeriods, availability: []
  }));

  const content = document.querySelector("#spotter-content");
  const discover = document.querySelector("[data-spotter-discover]");
  const profileRoot = document.querySelector("[data-spotter-profile]");
  const networkRoot = document.querySelector("[data-spotter-network]");
  const nav = document.querySelector("[data-spotter-navigation]");
  const status = document.querySelector("[data-spotter-loading]");
  const signedOutPreview = document.querySelector("[data-spotter-preview]");
  const notifications = document.querySelector("[data-spotter-notifications]");
  const notice = document.querySelector("[data-spotter-notice]");
  const dialog = document.querySelector("[data-spotter-dialog]");
  const dialogTitle = dialog.querySelector("[data-spotter-dialog-title]");
  const dialogContent = dialog.querySelector("[data-spotter-dialog-content]");
  const auth = window.FWB_AUTH_SESSION;
  let client, user, profile, preferences, profileView, networkView;
  let tab, members = [], nextOffset = 0, more = false, discoveryVersion = 0;
  let discoveryLoading = false, discoveryError = "", working = false, closed = false;
  let activeDialog = 0;
  let browsingDemos = false;
  const imageURLs = new Map();
  const nearbyPhotos = new IntersectionObserver(entries => {
    for (const {target, isIntersecting} of entries) {
      if (!isIntersecting) continue;
      nearbyPhotos.unobserve(target);
      void showStoredPhoto(target, target.dataset.photoPath);
    }
  }, {root: content, rootMargin: "160px 0px"});

  function element(tag, text, className) {
    const node = document.createElement(tag);
    if (text != null) node.textContent = text;
    if (className) node.className = className;
    return node;
  }

  function button(label, action, className = "spotter-secondary") {
    const node = element("button", label, className);
    node.type = "button";
    node.addEventListener("click", action);
    return node;
  }

  function iconButton(label, path, action, className) {
    const control = button("", action, className);
    control.setAttribute("aria-label", label);
    control.title = label;
    const namespace = "http://www.w3.org/2000/svg";
    const icon = document.createElementNS(namespace, "svg");
    icon.setAttribute("viewBox", "0 0 24 24");
    icon.setAttribute("aria-hidden", "true");
    const stroke = document.createElementNS(namespace, "path");
    stroke.setAttribute("d", path);
    icon.append(stroke);
    control.append(icon);
    return control;
  }

  function notify(message = "", error = false) {
    notice.textContent = message;
    notice.classList.toggle("spotter-error", error);
  }

  function cleanGender(value) {
    return genders.some(([key]) => key === value) ? value : "";
  }

  function readPreferences() {
    try {
      const saved = JSON.parse(localStorage.getItem("fwb-spotter-web-v1:" + user.id) || "{}");
      return {
        hidden: new Set(Array.isArray(saved.hidden) ? saved.hidden.filter(value => typeof value === "string") : []),
        demos: saved.demos !== false,
        gender: cleanGender(saved.gender || ""),
        filters: saved.filters && typeof saved.filters === "object" ? saved.filters : {}
      };
    } catch (_) {
      return { hidden: new Set(), demos: true, gender: "", filters: {} };
    }
  }

  function savePreferences() {
    try {
      localStorage.setItem("fwb-spotter-web-v1:" + user.id, JSON.stringify({
        hidden: [...preferences.hidden], demos: preferences.demos, gender: preferences.gender, filters: preferences.filters
      }));
    } catch (_) { /* Preferences still apply for this visit. */ }
  }

  function clearImages() {
    nearbyPhotos.disconnect();
    for (const url of imageURLs.values()) URL.revokeObjectURL(url);
    imageURLs.clear();
  }

  function closePage() {
    if (closed) return;
    closed = true;
    discoveryVersion++;
    activeDialog++;
    if (dialog.open) dialog.close();
    clearImages();
    profileView?.dispose?.();
    networkView?.dispose?.();
    for (const node of [discover, profileRoot, networkRoot]) node.replaceChildren();
    nav.hidden = true;
  }

  function loginURL() {
    const destination = "/client-spotter.html" + window.location.hash;
    return "/client-login.html?return_to=" + encodeURIComponent(destination);
  }

  function goToLogin() {
    closePage();
    window.location.replace(loginURL());
  }

  function showSignedOutPreview() {
    status.hidden = true;
    signedOutPreview.querySelector("[data-spotter-preview-login]").href = loginURL();
    signedOutPreview.hidden = false;
    document.querySelector("[data-spotter-preview-back]").hidden = false;
  }

  async function scoped(operation) {
    if (closed || !user) throw new Error("Spotter is closed.");
    const result = await auth.withAccount(client, { id: user.id }, operation);
    if (closed) throw new Error("Spotter is closed.");
    if (result.error) throw result.error;
    return result.data;
  }

  function rpc(name, parameters = {}) {
    return scoped(() => client.rpc(name, parameters));
  }

  async function loadWorkoutRows() {
    const email = user.email?.trim().toLowerCase();
    if (!email) return [];
    const rows = [];
    const limit = 500;
    const columns = "id,set_id,session_id,entry_date,completed_at,set_number,set_type,exercise_code,exercise_name,workout_title,reps,weight_used,duration_seconds";
    for (let from = 0; ; from += limit) {
      const batch = await scoped(() => client.from("client_workout_logs")
        .select(columns).eq("client_email", email).not("completed_at", "is", null)
        .order("entry_date", { ascending: true }).order("id", { ascending: true }).range(from, from + limit - 1));
      rows.push(...(batch || []));
      if (!batch || batch.length < limit) return rows;
    }
  }

  function updateProfile(updated) {
    profile = updated;
    discoveryVersion++;
    discoveryLoading = false;
    working = false;
    nextOffset = 0;
    discoveryError = "";
    members = [];
    more = false;
    browsingDemos = false;
    clearImages();
    if (tab) showTab(tab);
  }

  function currentRequestedTab() {
    const value = window.location.hash.slice(1);
    return tabs.has(value) ? value : "discover";
  }

  function showTab(value) {
    if (closed || !profileView || !networkView) return;
    const clubsOnly = Boolean(profile) && profile.active !== true;
    const next = clubsOnly ? (value === "profile" ? "profile" : "groups")
      : profile?.active === true && tabs.has(value) ? value : "profile";
    if (next !== tab) {
      if (dialog.open) dialog.close();
      if (tab === "discover") clearImages();
      if (tab && !["profile", "discover"].includes(tab)) networkView.dispose?.();
      if (tab) {
        content.scrollTop = 0;
        window.scrollTo(0, 0);
      }
    }
    tab = next;
    nav.hidden = notifications.hidden = !profile;
    nav.toggleAttribute("data-clubs-only", clubsOnly);
    nav.querySelectorAll("[data-spotter-tab]").forEach(node => {
      node.hidden = clubsOnly && !["groups", "profile"].includes(node.dataset.spotterTab);
      if (node.dataset.spotterTab === (["requests", "inbox"].includes(next) ? "matches" : next)) node.setAttribute("aria-current", "page");
      else node.removeAttribute("aria-current");
    });
    discover.hidden = next !== "discover";
    profileRoot.hidden = next !== "profile";
    networkRoot.hidden = !discover.hidden || !profileRoot.hidden;
    const fragment = next === "discover" ? "" : "#" + next;
    if (location.hash !== fragment) history.replaceState(null, "", location.pathname + location.search + fragment);
    if (next === "profile") {
      profileView.render();
    } else if (next === "discover") {
      if (nextOffset === 0 && !discoveryLoading) void loadMembers(true);
      else renderDiscover();
    } else {
      networkView.render(next);
    }
  }

  async function loadMembers(reset = false) {
    if (closed || profile?.active !== true || (discoveryLoading && !reset)) return;
    const version = ++discoveryVersion;
    if (reset) {
      clearImages();
      nextOffset = 0;
      members = [];
      browsingDemos = false;
      more = false;
    }
    discoveryLoading = true;
    discoveryError = "";
    if (tab === "discover") renderDiscover();
    try {
      const currentFilters = filters();
      const page = await rpc("spotter_discover_filtered", { p_filters: currentFilters, p_offset: nextOffset });
      if (version !== discoveryVersion) return;
      if (!Array.isArray(page)) throw new Error("Invalid discovery results.");
      const unique = new Map(members.map(member => [member.id, member]));
      for (const candidate of page) if (candidate?.id) unique.set(candidate.id, candidate);
      members = [...unique.values()];
      nextOffset += page.length;
      more = page.length === pageSize;
    } catch (_) {
      if (version === discoveryVersion) discoveryError = "Discover couldn’t refresh. Try again.";
    } finally {
      if (version === discoveryVersion) {
        discoveryLoading = false;
        if (tab === "discover") renderDiscover();
      }
    }
  }

  function filters() {
    return {
      gender: preferences.gender || null,
      photos_only: preferences.filters.photos_only === true,
      gym: typeof preferences.filters.gym === "string" ? preferences.filters.gym.slice(0, 80) : "",
      goals: goals.filter(item => Array.isArray(preferences.filters.goals) && preferences.filters.goals.includes(item)),
      days: days.map(([key]) => key).filter(item => Array.isArray(preferences.filters.days) && preferences.filters.days.includes(item)),
      periods: periods.map(([key]) => key).filter(item => Array.isArray(preferences.filters.periods) && preferences.filters.periods.includes(item))
    };
  }

  function demoMembers() {
    const options = filters();
    const filteredDemos = preferences.demos ? demos.filter(member =>
      (!options.gender || options.gender === member.gender) &&
      (!options.photos_only || member.image) &&
      (!options.gym || member.gyms.toLowerCase().includes(options.gym.toLowerCase())) &&
      (!options.goals.length || options.goals.some(item => member.goals.includes(item))) &&
      (!options.days.length || options.days.some(item => member.availabilityDays.includes(item))) &&
      (!options.periods.length || options.periods.some(item => member.availabilityPeriods.includes(item)))
    ) : [];
    return filteredDemos.filter(member => !preferences.hidden.has(member.id));
  }

  function portrait(member, className = "") {
    const figure = element("span", null, ("spotter-portrait " + className).trim());
    figure.setAttribute("aria-hidden", "true");
    figure.append(element("span", String(member.name || "?").slice(0, 1).toUpperCase()));
    if (member.image) {
      addPortrait(figure, "/images/spotter/" + member.image);
    } else if (member.portrait_path) {
      if (className === "spotter-row-portrait") {
        figure.dataset.photoPath = member.portrait_path;
        nearbyPhotos.observe(figure);
      } else {
        queueMicrotask(() => {
          if (figure.isConnected) void showStoredPhoto(figure, member.portrait_path);
        });
      }
    }
    return figure;
  }

  function addPortrait(container, source) {
    const image = element("img");
    image.alt = "";
    image.src = source;
    image.addEventListener("error", () => image.remove(), { once: true });
    if (container.classList.contains("spotter-portrait")) {
      image.addEventListener("load", () => container.replaceChildren(image), { once: true });
      if (image.complete && image.naturalWidth) container.replaceChildren(image);
    } else {
      container.append(image);
    }
  }

  async function showStoredPhoto(container, path) {
    try {
      let url = imageURLs.get(path);
      if (!url) {
        const blob = await scoped(() => client.storage.from(photoBucket).download(path));
        if (!container.isConnected || closed || !blob) return;
        url = imageURLs.get(path);
        if (!url) {
          url = URL.createObjectURL(blob);
          imageURLs.set(path, url);
        }
      }
      if (container.isConnected && !closed) addPortrait(container, url);
    } catch (_) { /* Profiles without an accessible photo keep their initials. */ }
  }

  function renderDiscover() {
    nearbyPhotos.disconnect();
    const nearby = members.filter(member => !preferences.hidden.has(member.id));
    const examples = demoMembers();
    const showingDemos = examples.length > 0 && (browsingDemos || (!nearby.length && !more && !discoveryLoading && !discoveryError));
    const heading = element("div", null, "spotter-heading-row");
    const title = element("div");
    title.append(element("h2", showingDemos ? "Demo profiles" : "Nearby"));
    if (!showingDemos && profile.zip) title.append(element("p", "Training ZIP " + profile.zip, "spotter-muted"));
    heading.append(title, button("Filters", openFilters));
    discover.replaceChildren(heading);

    if (showingDemos) {
      if (nearby.length) discover.append(button("Back to nearby profiles", () => {
        browsingDemos = false;
        content.scrollTop = 0;
        renderDiscover();
      }));
      else discover.append(element("p", "No nearby profiles match right now. You can browse these examples.", "spotter-muted"));
    } else {
      const controls = element("div", null, "spotter-actions spotter-discovery-controls");
      const area = profile.search_area === "radius" && profile.radius ? `Within ${profile.radius} mi` : "Same ZIP";
      const areaButton = button(area, openFilters);
      areaButton.setAttribute("aria-label", "Search area, " + area);
      controls.append(areaButton, element("span", "Closest first", "spotter-muted"));
      discover.append(controls);
    }

    const list = element("ul", null, "spotter-list");
    for (const member of showingDemos ? examples : nearby) {
      const row = element("li");
      const name = member.name || "Spotter member";
      const open = iconButton("View profile for " + name, "m9 18 6-6-6-6", () => showMember(member), "spotter-list-row");
      open.removeAttribute("title");
      const summary = element("span", null, "spotter-row-summary");
      summary.append(element("strong", name));
      const meta = [member.goals?.find(Boolean), member.schedule || member.availability?.find(Boolean)].filter(Boolean).join(" · ");
      if (meta) summary.append(element("span", meta, "spotter-muted"));
      open.prepend(portrait(member, "spotter-row-portrait"), summary);
      row.append(open);
      list.append(row);
    }
    if (list.children.length) discover.append(list);
    if (discoveryLoading) discover.append(element("p", "Finding workout partners…", "spotter-muted"));
    if (discoveryError) discover.append(element("p", discoveryError, "spotter-error"));
    if (!list.children.length && !discoveryLoading && !discoveryError) discover.append(element("p", "No profiles match your filters right now.", "spotter-muted"));

    const actions = element("div", null, "spotter-actions spotter-list-actions");
    if (more && !showingDemos) {
      const load = button("Load more", () => {
        const priorCount = list.children.length;
        void loadMembers().then(() => discover.querySelectorAll(".spotter-list-row")[priorCount]?.focus({ preventScroll: true }));
      });
      load.disabled = discoveryLoading;
      actions.append(load);
    }
    if (!showingDemos && nearby.length && examples.length) actions.append(button("Browse demo profiles", () => {
      browsingDemos = true;
      content.scrollTop = 0;
      renderDiscover();
    }));
    if (preferences.hidden.size) actions.append(button("Show hidden profiles", () => {
      preferences.hidden.clear();
      savePreferences();
      renderDiscover();
    }));
    const refresh = button("Refresh", () => { content.scrollTop = 0; void loadMembers(true); });
    refresh.disabled = discoveryLoading;
    actions.append(refresh);
    discover.append(actions);
  }

  async function connectMember(member, control, status) {
    if (member.demo) {
      status.textContent = "This is a demo profile.";
      return;
    }
    if (working) return;
    working = true;
    control.disabled = true;
    try {
      const result = await rpc("spotter_connect_intent", { p_member_id: member.id });
      if (result !== "saved" && result !== "matched") throw new Error();
      if (dialog.contains(control) && dialog.open) dialog.close();
      members = members.filter(candidate => candidate.id !== member.id);
      notify(result === "matched" ? "It’s a match! Open Matches to chat."
        : "Interest saved. They’ll only know if you both connect.");
      await loadMembers(true);
    } catch (_) {
      status.textContent = "Spotter couldn’t save your interest. Try again.";
    } finally {
      working = false;
      control.disabled = false;
    }
  }

  function openDialog(title, isProfile = false) {
    const request = ++activeDialog;
    dialog.toggleAttribute("data-member-preview", isProfile);
    dialog.querySelector("[data-spotter-member-back]").hidden = !isProfile;
    dialog.querySelector("[data-spotter-dialog-close]").hidden = isProfile;
    dialogTitle.textContent = title;
    dialogContent.replaceChildren();
    if (!dialog.open) dialog.showModal();
    return request;
  }

  function labeled(label, input) {
    const field = element("label", null, "spotter-field");
    field.append(element("span", label), input);
    return field;
  }

  function checkbox(label, value, checked, name) {
    const input = element("input");
    input.type = "checkbox";
    input.value = value;
    input.name = name;
    input.checked = checked;
    const field = element("label", null, "spotter-check");
    field.append(input, element("span", label));
    return field;
  }

  function openFilters() {
    openDialog("Discovery filters");
    const current = filters();
    const form = element("form", null, "spotter-stack");
    const gender = element("select");
    gender.name = "gender";
    for (const [value, label] of genders) {
      const option = element("option", label);
      option.value = value;
      option.selected = value === preferences.gender;
      gender.append(option);
    }
    const radius = element("select");
    radius.name = "radius";
    for (const miles of [0, ...radii]) {
      const option = element("option", miles ? `Within ${miles} miles` : "Same ZIP");
      option.value = String(miles);
      option.selected = miles === (profile.search_area === "radius" ? profile.radius : 0);
      radius.append(option);
    }
    form.append(labeled("Search radius", radius), element("p", "Distances are approximate and based on your training ZIP.", "spotter-muted"));
    const gym = element("input");
    gym.name = "gym";
    gym.maxLength = 80;
    gym.value = current.gym;
    form.append(checkbox("Profiles with a photo only", "1", current.photos_only, "photos_only"),
      labeled("Partner gender", gender), labeled("Shared gym name", gym));
    for (const [title, name, choices] of [
      ["Goals", "goals", goals.map(goal => [goal, goal])], ["Days available", "days", days], ["Times available", "periods", periods]
    ]) {
      const set = element("fieldset");
      set.append(element("legend", title));
      for (const [value, label] of choices) set.append(checkbox(label, value, current[name].includes(value), name));
      form.append(set);
    }
    form.append(checkbox("Show demo profiles", "1", preferences.demos, "demos"));
    let restore = false;
    if (demos.some(member => preferences.hidden.has(member.id))) {
      const restoreButton = button("Restore hidden demo profiles", () => {
        restore = true;
        form.elements.demos.checked = true;
        restoreButton.textContent = "Demo profiles will be restored";
        restoreButton.disabled = true;
      });
      form.append(restoreButton);
    }
    const actions = element("div", null, "spotter-actions");
    const failure = element("p", null, "spotter-error");
    failure.setAttribute("role", "alert");
    const apply = element("button", "Apply filters", "spotter-primary");
    apply.type = "submit";
    actions.append(apply, button("Reset filters", () => {
      for (const input of form.querySelectorAll("input[name], select[name]")) {
        if (input.type === "checkbox" && input.name !== "demos") input.checked = false;
        else if (input.name === "gender" || input.name === "gym") input.value = "";
        else if (input.name === "radius") input.value = "0";
      }
    }));
    form.append(actions, failure);
    form.addEventListener("submit", async event => {
      event.preventDefault();
      if (apply.disabled) return;
      const data = new FormData(form);
      const miles = Number(data.get("radius"));
      const savedMiles = profile.search_area === "radius" ? profile.radius : 0;
      if (miles !== savedMiles) {
        apply.disabled = true;
        try {
          const updated = await rpc("spotter_save_profile", {
            p_profile: { ...profile, search_area: miles ? "radius" : "same_zip", radius: miles || profile.radius }
          });
          if (!updated) throw new Error();
          profile = updated;
        } catch (_) {
          failure.textContent = "Your search radius couldn’t be saved. Try again.";
          apply.disabled = false;
          return;
        }
      }
      preferences.gender = cleanGender(data.get("gender"));
      preferences.filters = { photos_only: data.has("photos_only"), gym: gym.value.trim(),
        goals: data.getAll("goals"), days: data.getAll("days"), periods: data.getAll("periods") };
      preferences.demos = data.has("demos");
      if (restore) for (const member of demos) preferences.hidden.delete(member.id);
      savePreferences();
      if (dialog.contains(form) && dialog.open) dialog.close();
      content.scrollTop = 0;
      void loadMembers(true);
    });
    dialogContent.append(form);
  }

  function detailsRow(list, label, value) {
    if (value == null || value === "") return;
    const item = element("div");
    item.append(element("dt", label), element("dd", value));
    list.append(item);
  }

  function profileAvailability(member, schedule) {
    const summary = element("dl", null, "spotter-card spotter-availability-card");
    detailsRow(summary, "Availability", schedule || member.schedule || member.availability?.join(" · "));
    detailsRow(summary, "Looking for", member.preferences?.join(" · "));
    return summary;
  }

  async function showMember(member) {
    const request = openDialog(member.name || "Spotter profile", true);
    const summary = element("section", null, "spotter-preview-body");
    const availability = profileAvailability(member);
    const training = element("dl", null, "spotter-preview-training");
    detailsRow(training, "Training goals", member.goals?.join(" · "));
    detailsRow(training, "Training level", member.level);
    const photo = portrait(member, "spotter-preview-photo");
    summary.append(availability, photo, training);
    availability.hidden = !availability.children.length;

    const options = element("details", null, "spotter-member-options");
    options.append(element("summary", "Profile options"));
    const actions = element("div", null, "spotter-actions");
    actions.append(button("Hide profile", () => {
      preferences.hidden.add(member.id);
      savePreferences();
      dialog.close();
      renderDiscover();
      if (!members.some(candidate => !preferences.hidden.has(candidate.id)) && more) void loadMembers();
    }));
    if (!member.demo) {
      if (member.portrait_path) actions.append(button("Report photo", () => report(member, member.portrait_path)));
      actions.append(button("Report profile", () => report(member)), button("Block member", async () => {
        if (!window.confirm("Block this member on Spotter?")) return;
        try {
          if (await rpc("spotter_block", { p_member_id: member.id }) !== true) throw new Error();
          dialog.close();
          notify("Member blocked.");
          void loadMembers(true);
        } catch (_) { notify("This member couldn’t be blocked. Try again.", true); }
      }));
    }
    options.append(actions);
    summary.append(options);
    const footer = element("footer", null, "spotter-preview-footer");
    const status = element("p", member.demo ? "Demo profile" : "They’ll only know if they connect with you too.", "spotter-muted");
    status.setAttribute("role", "status");
    const connect = button("Connect", () => connectMember(member, connect, status), "spotter-primary");
    footer.append(status, connect);
    dialogContent.append(summary, footer);
    if (member.demo) return;
    try {
      const details = await rpc("spotter_profile_details", { p_member_id: member.id });
      if (activeDialog !== request || !dialog.open || !details) return;
      availability.replaceChildren(...profileAvailability(member, window.FWBSpotterProfile.formatAvailability(details.availability_schedule, member.availability)).children);
      availability.hidden = !availability.children.length;
      detailsRow(training, "Clubs joined", details.joined_clubs?.join(" · "));
    } catch (_) { /* The discovery summary remains visible if the detailed schedule fails. */ }
  }

  function report(member, photoPath) {
    openDialog(photoPath ? "Report photo" : "Report profile");
    const form = element("form", null, "spotter-stack");
    const reason = element("textarea");
    reason.required = true;
    reason.maxLength = 500;
    const submit = element("button", "Send report", "spotter-primary");
    submit.type = "submit";
    const error = element("p", "", "spotter-error");
    error.setAttribute("role", "status");
    form.append(labeled("Reason for reporting", reason), submit, error);
    form.addEventListener("submit", async event => {
      event.preventDefault();
      const value = reason.value.trim();
      if (!value || submit.disabled) return;
      submit.disabled = true;
      try {
        const result = photoPath ? await rpc("spotter_report_photo", { p_path: photoPath, p_reason: value })
          : await rpc("spotter_report", { p_member_id: member.id, p_reason: value, p_message_id: null });
        if (result !== true) throw new Error();
        dialog.close();
        notify("Report sent.");
      } catch (_) {
        error.textContent = "Your report couldn’t be sent. Try again.";
        submit.disabled = false;
      }
    });
    dialogContent.append(form);
  }

  async function start() {
    try {
      const config = window.FWB_SUPABASE_CONFIG;
      if (!config?.url || !config.anonKey || !auth || !window.supabase
          || !window.FWBSpotterProfile || !window.FWBSpotterConnections) throw new Error("Spotter could not start.");
      client = window.supabase.createClient(config.url, config.anonKey, {
        auth: { storage: auth.storage, persistSession: true, autoRefreshToken: true, detectSessionInUrl: false }
      });
      const { data, error } = await client.auth.getUser();
      if (auth.requiresLogin(error) || (!error && !data?.user)) return showSignedOutPreview();
      if (error) throw error;
      user = data.user;
      preferences = readPreferences();
      client.auth.onAuthStateChange((event, session) => {
        if (event === "SIGNED_OUT" || (session?.user?.id && session.user.id !== user.id)) {
          queueMicrotask(goToLogin);
        }
      });
      profile = await rpc("spotter_get_profile");
      const context = { client, rpc, user, getProfile: () => profile, showTab };
      profileView = window.FWBSpotterProfile.create({ ...context, root: profileRoot, updateProfile,
        getPreferredGender: () => preferences.gender,
        setPreferredGender: value => { preferences.gender = cleanGender(value); savePreferences(); },
        notify, loadWorkoutRows
      });
      networkView = window.FWBSpotterConnections.create({ ...context, root: networkRoot, refreshDiscovery: () => loadMembers(true) });
      status.hidden = true;
      showTab(currentRequestedTab());
    } catch (error) {
      if (auth?.requiresLogin(error)) return goToLogin();
      status.textContent = "Spotter couldn’t load.";
      status.append(" ", button("Try again", () => window.location.reload()));
    }
  }

  nav.addEventListener("click", event => {
    const target = event.target.closest?.("[data-spotter-tab]");
    if (target) { notify(); showTab(target.dataset.spotterTab); }
  });
  function fitKeyboard() {
    const viewport = window.visualViewport;
    const editing = document.activeElement?.matches("textarea, input:is([type=search], [type=text], [type=number], [type=time], :not([type]))");
    const obscured = editing && viewport && viewport.scale === 1 && window.innerHeight - viewport.height > 120;
    document.body.toggleAttribute("data-keyboard-open", Boolean(obscured));
    if (obscured) document.body.style.setProperty("--spotter-visible-height", viewport.height + "px");
    else document.body.style.removeProperty("--spotter-visible-height");
  }

  window.visualViewport?.addEventListener("resize", fitKeyboard);
  document.addEventListener("focusin", fitKeyboard);
  document.addEventListener("focusout", () => queueMicrotask(fitKeyboard));
  dialog.addEventListener("close", () => {
    if (dialog.open) return;
    activeDialog++;
    dialogContent.replaceChildren();
    dialog.removeAttribute("data-member-preview");
  });
  window.addEventListener("hashchange", () => { if (location.hash !== "#spotter-content") showTab(currentRequestedTab()); });
  window.addEventListener("pagehide", closePage);
  window.addEventListener("pageshow", event => { if (event.persisted) window.location.reload(); });
  void start();
})();
