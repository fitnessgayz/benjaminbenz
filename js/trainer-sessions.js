(() => {
  "use strict";

  const shortDate = new Intl.DateTimeFormat("en-US", { dateStyle: "medium", timeZone: "UTC" });
  const monthName = new Intl.DateTimeFormat("en-US", { month: "long", year: "numeric", timeZone: "UTC" });
  const pacificMonth = new Intl.DateTimeFormat("en-CA", { year: "numeric", month: "2-digit", timeZone: "America/Los_Angeles" });
  const syncDate = new Intl.DateTimeFormat("en-US", { dateStyle: "medium", timeZone: "America/Los_Angeles" });
  const packPageSize = 25;

  function currentMonth() {
    const parts = Object.fromEntries(pacificMonth.formatToParts().map(({ type, value }) => [type, value]));
    return Number(parts.year) * 12 + Number(parts.month) - 1;
  }

  function dated(value) {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(value ?? "")) return value || "";
    const date = new Date(value + "T00:00:00Z");
    return Number.isNaN(date.valueOf()) ? value : shortDate.format(date);
  }

  function clock(value) {
    if (!value) return "—";
    const [hours, minutes] = value.split(":").map(Number);
    return (hours % 12 || 12) + ":" + String(minutes).padStart(2, "0") + (hours < 12 ? " AM" : " PM");
  }

  function create({ api, get, rpc, bindForm, localDate, element }) {
    const $ = (key) => get("session-" + key);
    const countsForm = $("count-form");
    const logForm = $("log-form");
    const logClient = $("log-client");
    const packPicker = $("pack");
    const packs = new Map();
    let owner = false;
    let alexSelected = false;
    let month = currentMonth();
    let packPage = 0;
    let counts = [];
    let edited;
    let logCursor;
    let logDraft;
    let countsRequest = 0;
    let monthRequest = 0;
    let alexRequest = 0;
    let logRequest = 0;

    function showCounts(record) {
      edited = record;
      countsForm.hidden = !record;
      $("count-client").textContent = record?.name || "";
      countsForm.elements.used.value = record?.used ?? "";
      countsForm.elements.total.value = record?.total ?? "";
      const dates = Array.isArray(record?.dates) ? record.dates : [];
      $("owner-dates").replaceChildren(...dates.map(value => element("li", dated(value))));
      $("saved-dates").hidden = !dates.length;
      $("saved-dates").open = false;
    }

    async function loadCounts() {
      const request = ++countsRequest;
      const status = $("count-status");
      status.textContent = "Loading client counts…";
      try {
        const data = await rpc("gruntr_owner_client_session_counts");
        if (request !== countsRequest) return;
        counts = data;
        $("counts").replaceChildren(...counts.map(record => {
          const row = element("tr");
          const heading = element("th");
          heading.scope = "row";
          const edit = element("button", record.name || "Client", "trainer-text-button");
          edit.type = "button";
          edit.addEventListener("click", () => {
            showCounts(record);
            $("count-client").focus();
          });
          heading.append(edit);
          row.append(heading, ...[
            record.total || record.used ? record.used : "—",
            record.total || "—",
            record.total ? Math.max(0, record.total - record.used) : "—"
          ].map(value => element("td", String(value))));
          return row;
        }));
        if (edited && !counts.some(record => record.assignment_id === edited.assignment_id)) showCounts(null);
        status.textContent = counts.length ? "" : "No assigned personal-training clients.";
      } catch (error) {
        if (request === countsRequest && error.name !== "AbortError") status.textContent = "Couldn’t load client counts. Open Sessions to retry.";
      }
    }

    async function loadMonth() {
      const request = ++monthRequest;
      const key = String(Math.floor(month / 12)).padStart(4, "0") + "-" + String(month % 12 + 1).padStart(2, "0") + "-01";
      const status = $("month-status");
      $("next-month").disabled = month >= currentMonth();
      $("month-label").textContent = monthName.format(new Date(key + "T00:00:00Z"));
      $("month-count").textContent = "—";
      status.textContent = "Loading monthly total…";
      try {
        const { data, error } = await api.from("coach_fwb_monthly_session_totals")
          .select("completed_count,cancelled_count,refreshed_at").eq("month_start", key).maybeSingle();
        if (request !== monthRequest) return;
        if (error) throw error;
        if (!data) {
          status.textContent = "No sync for this month yet.";
          return;
        }
        $("month-count").textContent = String(data.completed_count + data.cancelled_count);
        status.textContent = data.completed_count + " completed · " + data.cancelled_count + " cancelled · Updated "
          + syncDate.format(new Date(data.refreshed_at));
      } catch {
        if (request === monthRequest) status.textContent = "Couldn’t load the monthly total.";
      }
    }

    function showPack() {
      const entries = packs.get(packPicker.value) || [];
      const start = packPage * packPageSize;
      const rows = entries.slice(start, start + packPageSize);
      const firstDate = entries.at(-1)?.session_date;
      $("pack-count").textContent = entries.length ? entries.length + " recorded · "
        + Math.max(0, 100 - entries.length) + " left"
        + (firstDate ? " · Started " + dated(firstDate) : "") : "";
      $("alex-history").hidden = !rows.length;
      $("alex-rows").replaceChildren(...rows.map(entry => {
        const row = element("tr");
        row.append(...[dated(entry.session_date), clock(entry.start_time), "#" + entry.session_number]
          .map(value => element("td", value)));
        return row;
      }));
      $("alex-pages").hidden = entries.length <= packPageSize;
      $("alex-newer").disabled = packPage === 0;
      $("alex-older").disabled = start + rows.length >= entries.length;
      $("alex-range").textContent = rows.length ? (start + 1) + "–" + (start + rows.length) + " of " + entries.length : "";
    }

    async function loadAlex() {
      const request = ++alexRequest;
      const status = $("alex-status");
      status.textContent = "Loading Alex Fitness history…";
      try {
        const { data, error } = await api.from("coach_alex_fitness_history")
          .select("source_read_at,sessions").eq("singleton", true).maybeSingle();
        if (request !== alexRequest) return;
        if (error) throw error;
        const previous = packPicker.value;
        packs.clear();
        for (const entry of data?.sessions || []) {
          const key = String(entry.package_number);
          if (!packs.has(key)) packs.set(key, []);
          packs.get(key).push(entry);
        }
        const numbers = [...packs.keys()].sort((a, b) => Number(b) - Number(a));
        for (const entries of packs.values()) {
          entries.sort((a, b) => b.session_date.localeCompare(a.session_date)
            || String(b.start_time || "").localeCompare(String(a.start_time || ""))
            || b.session_number - a.session_number);
        }
        packPicker.replaceChildren(...numbers.map(number => new Option("Pack " + number, number)));
        if (packs.has(previous)) packPicker.value = previous;
        else packPage = 0;
        packPage = Math.min(packPage, Math.max(0, Math.ceil((packs.get(packPicker.value)?.length || 0) / packPageSize) - 1));
        $("pack-control").hidden = !numbers.length;
        status.textContent = numbers.length ? "Last synced " + syncDate.format(new Date(data.source_read_at))
          : "Alex Fitness history has not been imported yet.";
        showPack();
      } catch {
        if (request === alexRequest) status.textContent = "Couldn’t load Alex Fitness history.";
      }
    }

    function selectOwnerPanel(showAlex) {
      alexSelected = showAlex;
      $("client-tab").setAttribute("aria-pressed", String(!showAlex));
      $("alex-tab").setAttribute("aria-pressed", String(showAlex));
      $("client-panel").hidden = showAlex;
      $("alex-panel").hidden = !showAlex;
      if (showAlex) loadAlex();
      else {
        loadMonth();
        loadCounts();
      }
    }

    async function loadLogs(append = false) {
      const assignment = logClient.value;
      const request = ++logRequest;
      const rows = $("log-rows");
      const status = $("log-status");
      const more = $("log-more");
      if (!append) {
        rows.replaceChildren();
        logCursor = null;
        more.hidden = true;
      }
      $("log-history").hidden = !assignment;
      if (!assignment) return;
      more.disabled = true;
      status.textContent = "Loading sessions…";
      try {
        const page = await rpc("gruntr_trainer_client_session_logs", {
          p_assignment_id: assignment,
          p_before_date: logCursor?.date ?? null,
          p_before_id: logCursor?.id ?? null
        });
        if (request !== logRequest) return;
        rows.append(...page.sessions.map(entry => {
          const row = element("li");
          row.append(element("strong", dated(entry.session_date)
            + (entry.start_time ? " · " + clock(entry.start_time) : "")));
          if (entry.note) row.append(element("p", entry.note, "trainer-small"));
          return row;
        }));
        logCursor = page.next_cursor;
        more.hidden = !logCursor;
        status.textContent = page.count ? page.count + (page.count === 1 ? " session logged" : " sessions logged")
          : "No sessions logged for this client.";
      } catch (error) {
        if (request === logRequest && error.name !== "AbortError") status.textContent = "Couldn’t load sessions. Select the client to retry.";
      } finally {
        if (request === logRequest) more.disabled = false;
      }
    }

    function open(home) {
      owner = home.trainer.owner_workspace === true;
      $("owner").hidden = !owner;
      $("manual").hidden = owner;
      if (owner) {
        selectOwnerPanel(alexSelected);
        return;
      }
      const previous = logClient.value;
      logClient.replaceChildren(new Option("Select an assigned client", ""), ...home.clients.map(client =>
        new Option(client.display_name || client.email, client.assignment_id)));
      if (home.clients.some(client => client.assignment_id === previous)) logClient.value = previous;
      else if (previous) logDraft = null;
      if (!$("log-date").value) $("log-date").value = localDate();
      logForm.querySelector("button").disabled = !logClient.value;
      loadLogs();
    }

    function reset() {
      countsRequest++;
      monthRequest++;
      alexRequest++;
      logRequest++;
      owner = false;
      alexSelected = false;
      month = currentMonth();
      packPage = 0;
      counts = [];
      packs.clear();
      logCursor = logDraft = null;
      showCounts(null);
      $("owner").hidden = $("manual").hidden = $("log-history").hidden = true;
      logForm.reset();
      $("month-count").textContent = "—";
      for (const key of ["pack-count", "alex-status", "month-status", "count-status", "log-status", "save-status"]) {
        $(key).textContent = "";
      }
      for (const key of ["counts", "alex-rows", "pack", "log-client", "log-rows"]) $(key).replaceChildren();
    }

    $("client-tab").addEventListener("click", () => selectOwnerPanel(false));
    $("alex-tab").addEventListener("click", () => selectOwnerPanel(true));
    $("previous-month").addEventListener("click", () => { if (month > 12) { month--; loadMonth(); } });
    $("next-month").addEventListener("click", () => { if (month < currentMonth()) { month++; loadMonth(); } });
    packPicker.addEventListener("change", () => { packPage = 0; showPack(); });
    $("alex-newer").addEventListener("click", () => { packPage--; showPack(); });
    $("alex-older").addEventListener("click", () => { packPage++; showPack(); });
    logClient.addEventListener("change", () => {
      logDraft = null;
      $("save-status").textContent = "";
      logForm.querySelector("button").disabled = !logClient.value;
      loadLogs();
    });
    $("log-more").addEventListener("click", () => loadLogs(true));

    bindForm(countsForm, $("count-status"), async (data) => {
      const record = edited;
      if (!owner || !record) return;
      const update = {
        p_assignment_id: record.assignment_id, p_program_id: record.program_id,
        p_previous_used: record.used, p_previous_total: record.total,
        p_used: Number(data.get("used")), p_total: Number(data.get("total"))
      };
      try {
        await rpc("gruntr_owner_save_client_session_counts", update);
      } catch (error) {
        if (error.code !== "40001") throw error;
        await loadCounts();
        if (edited === record) showCounts(counts.find(item => item.assignment_id === record.assignment_id));
        $("count-status").textContent = "The counts changed elsewhere. Review the current values before saving.";
        return;
      }
      await loadCounts();
      if (edited === record) showCounts(counts.find(item => item.assignment_id === record.assignment_id));
      $("count-status").textContent = "Session counts saved.";
    }, "Couldn’t save client session counts.");

    bindForm(logForm, $("save-status"), async (data) => {
      if (owner || !logClient.value) return;
      const assignment = logClient.value;
      logDraft ??= crypto.randomUUID();
      logClient.disabled = true;
      try {
        await rpc("gruntr_trainer_add_session_log", {
          p_assignment_id: assignment,
          p_id: logDraft,
          p_date: data.get("date"),
          p_time: data.get("time") || null,
          p_note: String(data.get("note") || "").trim() || null
        });
        logDraft = null;
        logForm.elements.time.value = "";
        logForm.elements.note.value = "";
        $("save-status").textContent = "Session logged.";
        await loadLogs();
      } finally {
        logClient.disabled = false;
      }
    }, "Couldn’t log the session. Try again.");

    return { open, reset };
  }

  window.FWBGCoachSessions = { create };
})();
