(function (global) {
  "use strict";

  const clubNames = {
    running: "Run Club", pickleball: "Pickleball", volleyball: "Volleyball", tennis: "Tennis",
    hiking: "Hiking", cycling: "Cycling", basketball: "Basketball", soccer: "Soccer",
    frisbee: "Frisbee", swimming: "Swim Club", dodgeball: "Dodgeball", kickball: "Kickball", weightlifting: "Weightlifting"
  };
  const clubIcons = {
    running: "m4 17 6-2 2-5 4 3h4m-8-3-4 1-3 3m5 1 2 4 4 2M16 4h.01",
    cycling: "M7 17a4 4 0 1 1-8 0 4 4 0 0 1 8 0Zm17 0a4 4 0 1 1-8 0 4 4 0 0 1 8 0ZM4 17l5-9 7 9H4m12 0 3-10h-4",
    hiking: "m2 19 7-12 4 6 3-4 6 10H2Zm5-8 2 2 2-2",
    weightlifting: "M2 9v6m4-9v12m12-12v12m4-9v6M6 12h12",
    swimming: "M3 17q3-4 6 0t6 0 6 0M4 13l5-3 5 3m-5-3 2-5 4 1m3 3h.01"
  };
  const ballIcon = "M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0ZM5 7c5 0 9 5 9 13m5-13c-5 0-9 5-9 13M3 12h18";
  const arrowIcon = "m9 18 6-6-6-6";
  const chatIcon = "M21 11.5a8 8 0 0 1-8 8H4l1.5-4A8 8 0 1 1 21 11.5ZM9 11.5h.01m4 0h.01m4 0h.01";
  const waiverVersion = "spotter-club-waiver-v1";
  const waiverTerms = [
    ["Activity and meetup risks", "Participation is voluntary. Member-organized activities and in-person meetups can involve injury, illness, or property loss from falls, collisions, traffic, weather, water conditions, or other people's conduct. I accept the inherent risks of activities and meetups I choose to attend."],
    ["Online and in-person conduct", "I’ll treat members with respect and use my own judgment when making plans. I won’t harass, threaten, impersonate, or share another person's private information, location, photos, or messages without their permission."],
    ["Limited release", "To the extent permitted by law, I release the operator of GRUNTR from claims arising solely from the inherent risks of member-organized activities and meetups I choose to attend. This preserves claims for gross negligence, intentional misconduct, fraud, and any rights or liability the law protects from waiver."]
  ];
  const bodyTypes = {
    ectomorph: "Typically describes a leaner build with a narrower frame.",
    mesomorph: "Typically describes a naturally muscular build.",
    endomorph: "Typically describes a broader or rounder build."
  };
  const date = new Intl.DateTimeFormat(undefined, {dateStyle: "medium", timeStyle: "short"});

  function cityName(city) {
    return city ? [city.name, city.region, city.country === "US" ? "" : city.country].filter(Boolean).join(", ") : "";
  }

  function clubName(club) {
    const sport = clubNames[club.id] || club.id;
    return club.city ? `${club.city.name} ${sport}` : sport;
  }

  function clubKey(club) {
    return `${club.city?.id || ""}:${club.id}`;
  }

  function clubParameters(club) {
    return {p_club: club.id, ...(club.city ? {p_city_id: club.city.id} : {})};
  }

  function formattedDate(value) {
    const time = new Date(value);
    return value && Number.isFinite(time.getTime()) ? date.format(time) : "";
  }

  function create({root, client, rpc, getProfile, showTab, refreshDiscovery}) {
    const doc = root.ownerDocument;
    const urls = new Set();
    const pendingWrites = new Map();
    let screen;
    let selectedCity;
    let chatRefresh;

    function element(tag, value, className) {
      const node = doc.createElement(tag);
      if (value != null) node.textContent = value;
      if (className) node.className = className;
      return node;
    }

    function button(label, action, primary = false) {
      const node = element("button", label, primary ? "spotter-primary" : "spotter-secondary");
      node.type = "button";
      node.addEventListener("click", action);
      return node;
    }

    function icon(path) {
      const namespace = "http://www.w3.org/2000/svg";
      const svg = doc.createElementNS(namespace, "svg");
      svg.setAttribute("viewBox", "0 0 24 24");
      svg.setAttribute("aria-hidden", "true");
      const outline = doc.createElementNS(namespace, "path");
      outline.setAttribute("d", path);
      svg.append(outline);
      return svg;
    }

    function cleanup() {
      clearInterval(chatRefresh);
      urls.forEach((url) => URL.revokeObjectURL(url));
      urls.clear();
    }

    function page(title, back) {
      cleanup();
      const panel = element("section", null, "spotter-stack");
      const heading = element("h2", title);
      if (back) panel.append(button("Back", back));
      panel.append(heading);
      root.replaceChildren(panel);
      root.closest("main").scrollTop = 0;
      screen = panel;
      return panel;
    }

    function current(panel) {
      return screen === panel && root.contains(panel);
    }

    function announce(panel, message, failure = false) {
      if (!current(panel)) return;
      let notice = panel.querySelector("[data-spotter-notice]");
      if (!notice) {
        notice = element("p");
        notice.dataset.spotterNotice = "";
        (panel.querySelector(".spotter-member-name") || panel.querySelector("h2")).after(notice);
      }
      notice.className = failure ? "spotter-error" : "spotter-muted";
      notice.setAttribute("role", failure ? "alert" : "status");
      notice.textContent = message;
    }

    async function call(name, params = {}) {
      const result = await rpc(name, params);
      if (result?.error) throw result.error;
      return result && Object.hasOwn(result, "data") ? result.data : result;
    }

    async function confirmWrite(name, params) {
      if (await call(name, params) !== true) throw new Error("Spotter could not confirm the change.");
    }

    async function mutate(panel, control, fallback, action) {
      if (control.disabled || !current(panel)) return;
      control.disabled = true;
      try {
        await action();
      } catch {
        announce(panel, fallback, true);
      } finally {
        control.disabled = false;
      }
    }

    async function portrait(panel, path, host, name) {
      if (!path) return;
      try {
        const {data, error} = await client.storage.from("spotter-profile-photos").download(path);
        if (error || !data || !current(panel) || !panel.contains(host)) return;
        const image = element("img");
        const url = URL.createObjectURL(data);
        urls.add(url);
        image.src = url;
        image.alt = name;
        image.loading = "lazy";
        const fallback = host.textContent;
        image.addEventListener("error", () => { host.textContent = fallback; }, {once: true});
        host.replaceChildren(image);
      } catch {
        // The initial remains available when the private image cannot be read.
      }
    }

    function addField(container, name, value) {
      if (value === "" || value == null) return;
      const row = element("div");
      row.append(element("dt", name), element("dd", value));
      container.append(row);
      return row;
    }

    function textForm(panel, label, limit, submitLabel, fallback, onSubmit) {
      const form = element("form", null, "spotter-stack");
      const field = element("label", label, "spotter-field");
      const input = element("textarea");
      input.rows = 2;
      input.required = true;
      const submit = element("button", submitLabel, "spotter-primary");
      submit.type = "submit";
      field.append(input);
      form.append(field, submit);
      form.addEventListener("submit", (event) => {
        event.preventDefault();
        const body = input.value.trim();
        if (!body || Array.from(body).length > limit) {
          announce(panel, `Enter up to ${limit.toLocaleString()} characters.`, true);
          input.focus();
          return;
        }
        void mutate(panel, submit, fallback, async () => {
          await onSubmit(body);
          if (input.value.trim() === body) input.value = "";
        });
      });
      return form;
    }

    async function withStableWrite(key, body, action) {
      const previous = pendingWrites.get(key);
      const id = previous?.body === body ? previous.id : global.crypto.randomUUID();
      pendingWrites.set(key, {id, body});
      const result = await action(id);
      if (pendingWrites.get(key)?.id === id) pendingWrites.delete(key);
      return result;
    }

    function report(title, back, submit) {
      const panel = page(title, back);
      panel.append(textForm(panel, "Reason for reporting", 500, "Send report", "Spotter couldn’t send your report. Try again.", async (reason) => {
        await submit(reason);
        announce(panel, "Report sent.");
        panel.querySelector("form")?.remove();
      }));
    }

    function profilePhotos(panel, carousel, mainPhoto, photos, member, onReport) {
      const track = mainPhoto.parentElement;
      const slides = [mainPhoto];
      const paths = [member.portrait_path];
      photos.forEach((photo) => {
        const slide = element("div", member.name?.slice(0, 1), "spotter-portrait");
        track.append(slide);
        slides.push(slide);
        paths.push(photo.path);
      });
      const counter = element("span", "", "spotter-photo-counter");
      counter.setAttribute("aria-live", "polite");
      const controls = element("div", null, "spotter-photo-controls");
      const dots = element("div", null, "spotter-photo-dots");
      dots.setAttribute("aria-hidden", "true");
      slides.forEach(() => dots.append(element("span")));
      const previous = button("‹", () => move(-1));
      previous.setAttribute("aria-label", "Previous photo");
      const next = button("›", () => move(1));
      next.setAttribute("aria-label", "Next photo");
      const reportPhoto = button("Report photo", () => onReport(paths[index]));
      controls.append(previous, reportPhoto, next);
      carousel.append(counter, dots, controls);
      let index = 0;
      const requested = new Set([0]);
      function update() {
        counter.textContent = `${index + 1} of ${slides.length}`;
        previous.disabled = index === 0;
        next.disabled = index === slides.length - 1;
        reportPhoto.hidden = !paths[index];
        slides.forEach((slide, position) => {
          slide.setAttribute("aria-hidden", String(position !== index));
          dots.children[position].toggleAttribute("data-active", position === index);
        });
        for (const position of [index, index + 1]) {
          if (!paths[position] || requested.has(position)) continue;
          requested.add(position);
          void portrait(panel, paths[position], slides[position], `${member.name}, photo ${position + 1}`);
        }
      }
      function move(delta) {
        const target = Math.max(0, Math.min(index + delta, slides.length - 1));
        const distance = slides[target].getBoundingClientRect().left - slides[0].getBoundingClientRect().left;
        track.scrollTo({left: distance});
      }
      track.tabIndex = 0;
      track.setAttribute("aria-label", "Profile photos");
      track.addEventListener("scroll", () => {
        const closest = Math.min(slides.length - 1, Math.max(0, Math.round(track.scrollLeft / track.clientWidth)));
        if (closest !== index) { index = closest; update(); }
      }, {passive: true});
      track.addEventListener("keydown", (event) => {
        if (event.key !== "ArrowLeft" && event.key !== "ArrowRight") return;
        event.preventDefault();
        move(event.key === "ArrowLeft" ? -1 : 1);
      });
      update();
    }

    async function renderProfile(connection, back, chatBack = back) {
      const {member} = connection;
      const matched = connection.status === "accepted";
      const panel = page("Profile", back);
      const header = element("header", null, "spotter-member-header");
      const [backButton, title] = panel.children;
      backButton.setAttribute("aria-label", "Back");
      backButton.classList.add("client-ios-back");
      backButton.textContent = "";
      const chevron = icon("m15 5-7 7 7 7");
      chevron.classList.add("client-ios-chevron");
      backButton.append(chevron);
      header.append(backButton, title);
      panel.append(header);
      const avatar = element("div", member.name?.slice(0, 1), "spotter-portrait");
      const info = element("div", null, "spotter-stack spotter-member-summary");
      const summary = element("dl", null, "spotter-card spotter-availability-card");
      const details = element("dl", null, "spotter-profile-details spotter-profile-rows");
      const actions = element("div", null, "spotter-actions");
      const options = element("details", null, "spotter-member-options");
      const optionsButton = element("summary", "…");
      optionsButton.setAttribute("aria-label", "Profile options");
      options.append(optionsButton, actions);
      header.append(options);
      const gallery = element("div", null, "spotter-photo-carousel");
      const track = element("div", null, "spotter-photo-track");
      track.append(avatar);
      gallery.append(track);
      function updateAvailability(schedule) {
        summary.replaceChildren();
        addField(summary, "Availability", global.FWBSpotterProfile.formatAvailability(schedule, member.availability));
        addField(summary, "Looking for", member.preferences?.join(" · "));
        summary.hidden = !summary.children.length;
      }
      function addTraining() {
        addField(details, "Training goals", member.goals?.join(" · "));
        addField(details, "Training level", member.level);
      }
      updateAvailability([]);
      if (!matched) addTraining();
      panel.classList.add("spotter-member-profile");
      const name = element("h2", member.name, "spotter-member-name");
      if (matched) name.append(element("span", "Matched", "spotter-match-badge"));
      info.append(name, summary, gallery, details);
      panel.append(info);
      void portrait(panel, member.portrait_path, avatar, member.name);
      const openProfile = () => renderProfile(connection, back, chatBack);
      if (matched && chatBack === back) {
        const message = button("Message", () => openChat(connection, openProfile), true);
        message.classList.add("spotter-profile-message");
        panel.append(message);
      }
      actions.append(button("Report profile", () => report("Report profile", openProfile, (reason) =>
        confirmWrite("spotter_report", {p_member_id: member.id, p_reason: reason}))));
      const reportPhoto = (path) => report("Report photo", openProfile, (reason) =>
        confirmWrite("spotter_report_photo", {p_path: path, p_reason: reason}));
      if (member.portrait_path) actions.append(button("Report profile photo", () => reportPhoto(member.portrait_path)));
      actions.append(button("Block", () => {
        const confirm = page(`Block ${member.name}?`, openProfile);
        confirm.append(element("p", "Blocking removes this member from your Spotter conversations and discovery."));
        confirm.append(button("Block member", (event) => mutate(confirm, event.currentTarget, "Spotter couldn’t block this member. Try again.", async () => {
          await confirmWrite("spotter_block", {p_member_id: member.id});
          if (current(confirm)) chatBack();
        })));
      }));
      try {
        const result = await call("spotter_profile_details", {p_member_id: member.id});
        if (!result || !current(panel)) return;
        updateAvailability(result.availability_schedule);
        if (!matched) {
          addField(details, "Clubs joined", result.joined_clubs?.join(" · "));
          return;
        }
        const height = result.height_inches;
        addField(details, "Height", height == null ? null : `${Math.floor(height / 12)} ft ${height % 12} in`);
        addField(details, "Weight", result.weight_lb == null ? null : `${result.weight_lb} lb`);
        addField(details, "Body type", result.body_type);
        const explanation = bodyTypes[result.body_type?.toLowerCase()];
        if (explanation) {
          const glossary = element("details");
          glossary.append(element("summary", "About this body type"), element("p", explanation));
          details.lastElementChild.querySelector("dd").append(glossary);
        }
        addField(details, "About", member.about);
        addTraining();
        addField(details, "Current program", result.current_program);
        addField(details, "Training setup", [member.gym, member.frequency].filter(Boolean).join(" · "));
        addField(details, "Gyms", result.gym_names?.join(" · "));
        addField(details, "Current supplements", result.supplements);
        addField(details, "Clubs joined", result.joined_clubs?.join(" · "));
        addField(details, "Activities", result.activities);
        const photos = (result.photos || [])
          .filter((photo) => photo.status === "approved" && photo.slot > 0 && photo.path && photo.path !== member.portrait_path)
          .sort((first, second) => first.slot - second.slot);
        if (photos.length) profilePhotos(panel, gallery, avatar, photos, member, reportPhoto);
        const stats = element("dl", null, "spotter-profile-details spotter-profile-rows");
        addField(stats, "Strength workouts · last 30 days", result.shared_stats?.workouts);
        addField(stats, "Working sets · last 30 days", result.shared_stats?.working_sets);
        addField(stats, "Current training streak · weeks", result.shared_stats?.streak_weeks);
        if (stats.children.length) info.append(element("h3", "Shared training stats"), stats);
      } catch {
        if (matched && current(panel)) addTraining();
        announce(panel, "Spotter couldn’t load additional profile details.", true);
      }
    }

    async function openConnections(tab, message) {
      const title = {matches: "Matches", requests: "Saved interests", inbox: "Inbox"}[tab];
      const back = ["requests", "inbox"].includes(tab) ? () => showTab("matches") : null;
      const panel = page(title, back);
      const list = element("div", null, "spotter-stack");
      const reload = () => render(tab);
      const tools = element("div", null, "spotter-actions");
      if (tab === "matches") tools.append(button("Saved interests", () => showTab("requests")), button("Inbox", () => showTab("inbox")));
      tools.append(button("Refresh", reload));
      const count = element("p", null, "spotter-muted");
      count.hidden = true;
      panel.append(count, tools, list);
      if (message) announce(panel, message);
      list.textContent = "Loading…";
      try {
        const connections = await call("spotter_connections");
        if (!current(panel)) return;
        const rows = (connections || []).filter(({status, direction}) =>
          tab === "requests" ? status === "pending" && direction === "outgoing" : status === "accepted");
        list.replaceChildren();
        if (!rows.length) {
          list.append(element("p", {matches: "When you both tap Connect, you’ll match and can message each other here.", requests: "You have no saved interests.", inbox: "Your conversations will appear here."}[tab], "spotter-muted"));
        }
        if (tab === "matches" && rows.length) {
          count.textContent = `${rows.length} ${rows.length === 1 ? "connection" : "connections"}`;
          count.hidden = false;
          const groups = new Map();
          for (const connection of rows) {
            const goal = connection.member.goals?.map(value => value.trim()).find(Boolean);
            const key = goal?.toLowerCase().replace(/^improve endurance$/, "endurance") || "";
            if (!groups.has(key)) groups.set(key, {title: key === "endurance" ? "Endurance" : goal || "Other connections", connections: []});
            groups.get(key).connections.push(connection);
          }
          const ordered = [...groups].sort(([first], [second]) => first && second ? first.localeCompare(second) : Number(!first) - Number(!second));
          for (const [, group] of ordered) {
            const section = element("section", null, "spotter-stack");
            const matchList = element("div", null, "spotter-match-list");
            section.append(element("h3", group.title), matchList);
            list.append(section);
            for (const connection of group.connections) {
              const {member} = connection;
              const row = element("div");
              const profileButton = button("", () => renderProfile(connection, reload));
              profileButton.className = "spotter-list-row";
              profileButton.setAttribute("aria-label", "View profile for " + member.name);
              const avatar = element("span", member.name?.slice(0, 1), "spotter-portrait spotter-row-portrait");
              avatar.setAttribute("aria-hidden", "true");
              const label = element("span", null, "spotter-row-summary");
              label.append(element("strong", member.name));
              const availability = member.availability?.find(value => value.trim());
              if (availability) label.append(element("span", availability, "spotter-muted"));
              profileButton.append(avatar, label);
              const chat = button("", () => openChat(connection, reload));
              chat.classList.add("spotter-match-chat");
              const unread = Number(connection.unread_count) || 0;
              chat.setAttribute("aria-label", "Message " + member.name + (unread ? `, ${unread} unread` : ""));
              chat.append(icon(chatIcon));
              if (unread > 0) chat.append(element("span", unread > 99 ? "99+" : unread, "spotter-match-unread"));
              row.append(profileButton, chat);
              matchList.append(row);
              void portrait(panel, member.portrait_path, avatar, "");
            }
          }
          return;
        }
        rows.forEach((connection) => {
          const {member} = connection;
          const unread = Number(connection.unread_count) || 0;
          const isInbox = tab === "inbox";
          const item = element("article", null, "spotter-card spotter-stack");
          const label = unread > 0 ? `${member.name} · ${unread} new` : member.name;
          const open = button(label, isInbox ? () => openChat(connection, reload) : () => renderProfile(connection, reload));
          item.append(open);
          list.append(item);
          if (tab === "requests") {
            const actions = element("div", null, "spotter-actions");
            const cancel = button("Remove interest", (event) => {
              void mutate(panel, event.currentTarget, "Spotter couldn’t remove your interest. Refresh to check its status.", async () => {
                await confirmWrite("spotter_cancel_request", {p_connection_id: connection.id});
                void refreshDiscovery();
                if (current(panel)) await openConnections(tab, "Interest removed.");
              });
            });
            cancel.setAttribute("aria-label", `Remove interest in ${member.name}`);
            actions.append(cancel);
            item.append(element("p", "Private until you both connect", "spotter-muted"), actions);
          }
        });
      } catch {
        list.replaceChildren();
        announce(panel, "Spotter couldn’t load your connections. Try again.", true);
      }
    }

    function openChat(connection, back) {
      const {id, member} = connection;
      const panel = page(member.name, back);
      const profile = button("View profile", () => renderProfile(connection, () => openChat(connection, back), back));
      const avatar = element("span", member.name?.slice(0, 1), "spotter-portrait spotter-chat-avatar");
      profile.prepend(avatar);
      const historyButton = button("Load older messages", () => refresh(messages[0]?.created_at));
      historyButton.hidden = true;
      const log = element("div", null, "spotter-chat-log spotter-stack");
      log.setAttribute("role", "log");
      let messages = [];
      let lastRead;
      let isRefreshing = false;

      function updateLog() {
        log.replaceChildren();
        if (!messages.length) log.append(element("p", "No messages yet.", "spotter-muted"));
        messages.forEach((message) => {
          const bubble = element("article", null, "spotter-card spotter-chat-message");
          bubble.dataset.mine = String(message.mine);
          const stamp = [message.mine ? "You" : member.name, formattedDate(message.created_at)].filter(Boolean).join(" · ");
          bubble.append(element("p", stamp, "spotter-muted"), element("p", message.body));
          if (!message.mine) {
            bubble.append(button("Report message", () => report("Report message", () => openChat(connection, back), (reason) =>
              confirmWrite("spotter_report", {p_member_id: member.id, p_reason: reason, p_message_id: message.id}))));
          }
          log.append(bubble);
        });
      }

      async function refresh(before, quietly = false) {
        if (isRefreshing || !current(panel)) return;
        isRefreshing = true;
        historyButton.disabled = true;
        try {
          const latest = await call("spotter_messages", {p_connection_id: id, ...(before ? {p_before: before} : {})}) || [];
          if (!current(panel)) return;
          const merged = new Map(messages.map((message) => [message.id, message]));
          latest.forEach((message) => merged.set(message.id, message));
          if (merged.size !== messages.length || !quietly) {
            messages = [...merged.values()].sort((a, b) => a.created_at.localeCompare(b.created_at));
            updateLog();
          }
          if (!quietly) historyButton.hidden = latest.length < 50;
          const mark = latest.findLast((message) => !message.mine);
          if (mark && lastRead !== mark.id && doc.visibilityState !== "hidden") {
            try {
              await confirmWrite("spotter_mark_chat_read", {p_connection_id: id, p_message_id: mark.id});
              lastRead = mark.id;
            } catch {
              // Keep the conversation usable when only the unread marker fails.
            }
          }
        } catch (error) {
          if (error?.code === "42501" || error?.code === "P0002") {
            if (current(panel)) back();
          } else if (!quietly) {
            announce(panel, "Spotter couldn’t load this conversation. Try again.", true);
          }
        } finally {
          isRefreshing = false;
          historyButton.disabled = false;
        }
      }

      panel.append(profile, historyButton, log,
        textForm(panel, "Message", 1000, "Send", "Spotter couldn’t confirm your message. Retry to check or send it.", async (body) => {
          const message = await withStableWrite(`chat:${id}`, body, async (messageID) => {
            const sent = await call("spotter_send_message", {p_connection_id: id, p_message_id: messageID, p_body: body});
            if (!sent?.mine || sent.id !== messageID) throw new Error("Message not confirmed.");
            return sent;
          });
          if (current(panel) && !messages.some((row) => row.id === message.id)) {
            messages.push(message);
            messages.sort((a, b) => a.created_at.localeCompare(b.created_at));
            updateLog();
          }
        })
      );
      void portrait(panel, member.portrait_path, avatar, "");
      void refresh();
      chatRefresh = global.setInterval(() => {
        if (!current(panel)) clearInterval(chatRefresh);
        else if (doc.visibilityState !== "hidden") void refresh(undefined, true);
      }, 8000);
    }

    function showClubWaiver(club, afterJoin, back) {
      const panel = page("Club waiver", back);
      const card = element("article", null, "spotter-card spotter-stack");
      const consent = element("label", null, "spotter-field");
      const checkbox = element("input");
      checkbox.type = "checkbox";
      consent.append(checkbox, doc.createTextNode(" I’ve read and agree to this club waiver."));
      const join = button("Agree and join", () => {
        if (!checkbox.checked) return;
        void mutate(panel, join, "Spotter couldn’t join this group. Try again.", async () => {
          checkbox.disabled = true;
          try {
            await confirmWrite("spotter_accept_club_waiver_and_join", {...clubParameters(club), p_version: waiverVersion});
            if (current(panel)) afterJoin({...club, joined: true, waiver_accepted: true});
          } finally {
            checkbox.disabled = false;
          }
        });
      }, true);
      join.disabled = true;
      checkbox.addEventListener("change", () => { join.disabled = !checkbox.checked; });
      card.append(element("h3", `Join ${clubName(club)}`), element("p", "Draft for legal review · v1", "spotter-muted"));
      waiverTerms.forEach(([title, body]) => card.append(element("h4", title), element("p", body)));
      panel.append(card, consent, join);
    }

    function openBoard(club) {
      const back = () => render("groups");
      if (!club.joined || !club.waiver_accepted) return showClubWaiver(club, openBoard, back);
      const panel = page(clubName(club), back);
      const params = clubParameters(club);
      const log = element("div", null, "spotter-stack");
      const refresh = async () => {
        log.textContent = "Loading posts…";
        try {
          const posts = await call("spotter_club_posts", params) || [];
          if (!current(panel)) return;
          log.replaceChildren();
          if (!posts.length) log.append(element("p", "No posts yet. Start the conversation with your club.", "spotter-muted"));
          posts.forEach((post) => {
            const card = element("article", null, "spotter-card spotter-stack");
            const stamp = [post.mine ? "You" : post.author_name, formattedDate(post.created_at)].filter(Boolean).join(" · ");
            card.append(element("h3", stamp), element("p", post.body));
            if (post.mine) {
              card.append(button("Delete post", () => {
                const confirm = page("Delete this post?", () => openBoard(club));
                confirm.append(element("p", post.body));
                confirm.append(button("Delete post", (event) => mutate(confirm, event.currentTarget, "Spotter couldn’t delete this post. Try again.", async () => {
                  await confirmWrite("spotter_delete_club_post", {...params, p_post_id: post.id});
                  if (current(confirm)) openBoard(club);
                })));
              }));
            } else {
              card.append(button("Report post", () => report("Report post", () => openBoard(club), (reason) =>
                confirmWrite("spotter_report_club_post", {...params, p_post_id: post.id, p_reason: reason}))));
            }
            log.append(card);
          });
        } catch {
          log.replaceChildren();
          announce(panel, "Spotter couldn’t load club posts. Try again.", true);
        }
      };

      const options = element("details", null, "spotter-member-options");
      options.append(element("summary", "Club options"), button("Leave", () => {
        const confirm = page(`Leave ${clubName(club)}?`, () => openBoard(club));
        confirm.append(element("p", "You’ll need to rejoin to open the club board."));
        confirm.append(button("Leave group", (event) => mutate(confirm, event.currentTarget, "Spotter couldn’t leave this group. Try again.", async () => {
          await confirmWrite("spotter_set_club_membership", {...params, p_joined: false});
          if (current(confirm)) back();
        })));
      }));
      panel.append(options, textForm(panel, "Write a post", 1000, "Post", "Spotter couldn’t confirm your post. Try again.", async (body) => {
        await withStableWrite(`post:${clubKey(club)}`, body, (postID) =>
          confirmWrite("spotter_post_to_club", {...params, p_post_id: postID, p_body: body}));
        if (current(panel)) await refresh();
      }), button("Refresh posts", refresh), log);
      void refresh();
    }

    function groupRow(panel, club) {
      const row = element("article", null, "spotter-club-row");
      const badge = element("span", null, "spotter-club-icon");
      badge.append(icon(clubIcons[club.id] || ballIcon));
      const info = element("span", null, "spotter-row-summary");
      const count = club.member_count || 0;
      const title = clubName(club);
      info.append(element("strong", title), element("span", `${count} ${count === 1 ? "member" : "members"}`, "spotter-muted"));
      const reload = () => render("groups");
      if (club.joined) {
        const open = button("", () => openBoard(club));
        open.className = "spotter-list-row";
        open.setAttribute("aria-label", "Open club board for " + title);
        open.append(badge, info, icon(arrowIcon));
        return open;
      }
      const join = button("Join", (event) => {
        if (!club.waiver_accepted) return showClubWaiver(club, reload, reload);
        return mutate(panel, event.currentTarget, "Spotter couldn’t join this group. Try again.", async () => {
          await confirmWrite("spotter_set_club_membership", {...clubParameters(club), p_joined: true});
          if (current(panel)) reload();
        });
      }, true);
      join.setAttribute("aria-label", "Join " + title);
      row.append(badge, info, join);
      return row;
    }

    async function openGroups() {
      const panel = page("Groups");
      const loading = element("p", "Loading groups…", "spotter-muted");
      panel.append(loading);
      try {
        let context = null;
        try {
          context = await call("spotter_group_cities", {p_query: ""});
        } catch (error) {
          if (error?.code !== "PGRST202") throw error;
        }
        if (!current(panel)) return;
        const city = context ? selectedCity || context.default_city || null : null;
        const [clubs, joined, legacy] = await Promise.all([
          context && !city ? [] : call("spotter_local_clubs", city ? {p_city_id: city.id} : {}),
          context ? call("spotter_joined_city_clubs") : [],
          context && !context.default_city ? call("spotter_local_clubs") : []
        ]);
        if (!current(panel)) return;
        loading.remove();

        if (context) {
          const cityForm = element("form", null, "spotter-stack");
          const field = element("label", "Find a city", "spotter-field");
          const search = element("input");
          search.type = "search";
          search.maxLength = 80;
          search.placeholder = "City name";
          const submit = element("button", "Search", "spotter-secondary");
          submit.type = "submit";
          const results = element("div", null, "spotter-actions");
          field.append(search);
          const fields = element("div", null, "spotter-actions spotter-city-search");
          fields.append(field, submit);
          cityForm.append(fields, results);
          const listCities = (cities) => {
            results.replaceChildren();
            if (!cities?.length) results.append(element("p", "No cities found.", "spotter-muted"));
            (cities || []).forEach((place) => {
              results.append(button(cityName(place), () => { selectedCity = place; void render("groups"); }));
            });
          };
          cityForm.addEventListener("submit", (event) => {
            event.preventDefault();
            void mutate(panel, submit, "Spotter couldn’t search cities. Try again.", async () => {
              const result = await call("spotter_group_cities", {p_query: search.value.trim()});
              if (current(panel)) listCities(result?.cities);
            });
          });
          const picker = element("details", null, "spotter-city-picker spotter-card");
          picker.append(element("summary", city ? cityName(city) : "Choose a city"), cityForm);
          picker.open = !city;
          if (!city && context.cities?.length) listCities(context.cities);
          panel.append(picker);
        }

        const shownClubs = (clubs || []).map((club) => ({...club, city}));
        const mine = new Map([
          ...(joined || []).map((entry) => ({...entry.club, city: entry.city})),
          ...(legacy || []).filter((club) => club.joined),
          ...shownClubs.filter((club) => club.joined)
        ].map((club) => [clubKey(club), club]));
        if (mine.size) {
          const joinedList = element("div", null, "spotter-club-list");
          for (const club of mine.values()) joinedList.append(groupRow(panel, club));
          panel.append(element("h3", "Joined groups"), joinedList);
        }
        const nearby = shownClubs.filter((club) => !club.joined);
        if (nearby.length) {
          const localList = element("div", null, "spotter-club-list");
          nearby.forEach((club) => localList.append(groupRow(panel, club)));
          panel.append(element("h3", city ? cityName(city) : "Local groups"), localList);
        }
        if (!nearby.length && !mine.size) {
          panel.append(element("p", city || !context ? "No groups are available here yet." : "Choose a city to browse groups.", "spotter-muted"));
        }
      } catch {
        loading.remove();
        announce(panel, "Spotter couldn’t load groups. Try again.", true);
        if (current(panel)) panel.append(button("Retry", () => render("groups")));
      }
    }

    async function render(tab) {
      if (!["groups", "matches", "inbox", "requests"].includes(tab)) return;
      const profile = getProfile();
      if (!profile || (tab !== "groups" && !profile.active)) {
        const panel = page({groups: "Groups", matches: "Matches", inbox: "Inbox", requests: "Saved interests"}[tab]);
        panel.append(element("p", "Set up your Spotter profile to use this section.", "spotter-muted"));
        panel.append(button("Go to Spotter profile", () => showTab("profile"), true));
        return;
      }
      if (tab === "groups") await openGroups();
      else await openConnections(tab);
    }

    return {
      render,
      dispose() {
        cleanup();
        pendingWrites.clear();
        selectedCity = undefined;
        screen = undefined;
      }
    };
  }

  global.FWBSpotterConnections = {create};
})(window);
