(() => {
  "use strict";

  const groups = window.GRUNTR_PARQ_GROUPS;
  const pending = "pending";
  const completed = "completed";
  const cancelled = "cancelled";
  const labels = { [pending]: "Needs your response", [completed]: "Completed", [cancelled]: "Canceled" };
  const id = new URLSearchParams(location.search).get("request")?.toLowerCase() ?? null;
  const validId = (value) => typeof value === "string" && /^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$/i.test(value);
  const heading = document.querySelector("#parq-page-title");
  const requestsLink = document.querySelector("#parq-requests-link");
  const status = document.querySelector("#parq-status");
  const content = document.querySelector("#parq-content");
  const config = window.FWB_SUPABASE_CONFIG;
  const authStorage = window.FWB_AUTH_SESSION?.storage;
  const api = config?.url && config?.anonKey && authStorage && window.supabase?.createClient(
    config.url, config.anonKey,
    { auth: { storage: authStorage, persistSession: true, autoRefreshToken: true, detectSessionInUrl: true } }
  );
  let generation = 0;
  let accountId;

  function node(tag, text, className) {
    const element = document.createElement(tag);
    if (text != null) element.textContent = text;
    if (className) element.className = className;
    return element;
  }

  function message(element, text, isError = false) {
    element.textContent = text;
    element.toggleAttribute("data-trainer-error", isError);
  }

  function dateString(value) {
    if (!value) return "";
    const date = new Date(value);
    return Number.isNaN(date.getTime()) ? "" : date.toLocaleDateString([], { dateStyle: "medium" });
  }

  async function rpc(name, params) {
    const { data, error } = await api.rpc(name, params);
    if (error) throw error;
    return data;
  }

  function renderList(records) {
    if (!records.length) {
      message(status, "You don’t have any questionnaires from a trainer.");
      return;
    }
    message(status, "");
    const list = node("ul", null, "parq-requests");
    for (const record of records) {
      if (!validId(record.id) || !Object.hasOwn(labels, record.state)) continue;
      const card = node("li", null, "trainer-connection-card");
      card.append(node("h2", "PAR-Q fitness questionnaire"),
        node("p", record.trainer_name ? "Trainer: " + record.trainer_name : null),
        node("p", [labels[record.state], dateString(record.completed_at || record.sent_at)].filter(Boolean).join(" · "), "parq-request-state"));
      if (record.state !== cancelled) {
        const link = node("a", record.state === pending ? "Open questionnaire" : "View your answers");
        link.href = "/client-parq.html?request=" + encodeURIComponent(record.id);
        card.append(link);
      }
      list.append(card);
    }
    if (list.childElementCount) content.append(list);
    else message(status, "You don’t have any questionnaires from a trainer.");
  }

  function renderAnswerControl(field, required) {
    if (field.choices) {
      const box = node("fieldset", null, "parq-choice-group");
      box.append(node("legend", field.label));
      const choices = node("div", null, "parq-choices");
      for (const choice of field.choices) {
        const option = node("input");
        option.type = field.multiple ? "checkbox" : "radio";
        option.name = field.key;
        option.value = choice;
        option.required = required;
        const label = node("label");
        label.append(option, document.createTextNode(choice));
        choices.append(label);
      }
      box.append(choices);
      return box;
    }
    const label = node("label", field.label, "parq-field");
    const control = node(field.number ? "input" : "textarea");
    control.name = field.key;
    if (field.number) {
      control.type = "number";
      control.min = "1";
      control.max = "5";
    } else {
      control.rows = 2;
      control.maxLength = 1500;
    }
    label.append(control);
    return label;
  }

  function renderForm(request) {
    const form = node("form", null, "trainer-connection-form parq-form");
    form.method = "post";
    form.autocomplete = "off";
    for (const group of groups) {
      const section = node(group.optional ? "details" : "section", null, "trainer-connection-card");
      section.append(node(group.optional ? "summary" : "h2", group.title + (group.optional ? " (optional)" : "")));
      if (!group.optional) section.append(node("p", "Answer all five readiness questions."));
      for (const field of group.fields) section.append(renderAnswerControl(field, !group.optional));
      form.append(section);
    }
    const submit = node("button", "Submit questionnaire", "trainer-primary");
    submit.type = "submit";
    const feedback = node("p");
    feedback.setAttribute("role", "status");
    form.append(submit, feedback);
    form.addEventListener("submit", async (event) => {
      event.preventDefault();
      if (submit.disabled) return;
      const values = new FormData(form);
      const answers = {};
      for (const group of groups) {
        for (const field of group.fields) {
          if (field.multiple) {
            const days = values.getAll(field.key);
            if (days.length) answers[field.key] = days;
          } else {
            const value = String(values.get(field.key) ?? "").trim();
            if (value) answers[field.key] = field.number ? Number(value) : value;
          }
        }
      }
      submit.disabled = true;
      message(feedback, "Submitting…");
      const currentGeneration = generation;
      try {
        const result = await rpc("gruntr_client_submit_parq", { p_request_id: request.id, p_answers: answers });
        if (currentGeneration !== generation) return;
        if (result?.state !== completed || result.id !== request.id) {
          message(feedback, "We couldn’t confirm your submission. Try again.", true);
          return;
        }
        form.reset();
        renderDetail(result);
        message(status, "Your questionnaire was submitted to your trainer.");
        heading.focus();
      } catch (error) {
        if (currentGeneration !== generation) return;
        if (error?.code === "42501") {
          form.reset();
          content.replaceChildren();
          message(status, "This request is no longer available. Check your trainer requests.", true);
        } else {
          message(feedback, "We couldn’t save your answers. Check your connection and try again.", true);
        }
      } finally {
        submit.disabled = false;
      }
    });
    content.append(form);
  }

  function renderCompleted(answers) {
    if (!answers || typeof answers !== "object") return;
    for (const group of groups) {
      const fields = group.fields.filter(field => Object.hasOwn(answers, field.key));
      if (!fields.length) continue;
      const section = node("section", null, "trainer-connection-card");
      const list = node("dl", null, "parq-answers");
      for (const field of fields) {
        const value = answers[field.key];
        list.append(node("dt", field.label), node("dd", Array.isArray(value) ? value.join(", ") : String(value ?? "")));
      }
      section.append(node("h2", group.title), list);
      content.append(section);
    }
  }

  function renderDetail(request) {
    content.replaceChildren();
    if (!request || request.id !== id || !Object.hasOwn(labels, request.state)) {
      message(status, "This request is no longer available. Check your trainer requests.", true);
      return;
    }
    const card = node("section", null, "trainer-connection-card");
    const identities = node("dl", null, "parq-identity");
    identities.append(node("dt", "Client"), node("dd", request.client_name),
      node("dt", "Assigned trainer"), node("dd", request.trainer_name));
    card.append(identities, node("p", [labels[request.state], dateString(request.completed_at || request.sent_at)].filter(Boolean).join(" · "), "parq-request-state"));
    content.append(card);
    if (request.state === pending) {
      card.append(node("p", "Your answers include health and readiness information. Submitting shares them with the assigned trainer listed here for your coaching."));
      renderForm(request);
    } else if (request.state === completed) {
      renderCompleted(request.answers);
    }
    message(status, request.state === cancelled ? "This request was canceled." : "");
  }

  function clearAnswers() {
    generation++;
    content.querySelector("form")?.reset();
    content.replaceChildren();
  }

  async function load() {
    clearAnswers();
    const requestedGeneration = generation;
    if (id !== null) {
      heading.textContent = "PAR-Q fitness questionnaire";
      requestsLink.hidden = false;
      if (!validId(id)) {
        message(status, "This request is no longer available. Check your trainer requests.", true);
        return;
      }
    }
    if (!api) {
      message(status, "Trainer requests are temporarily unavailable.", true);
      return;
    }
    message(status, id ? "Loading your questionnaire…" : "Loading your requests…");
    try {
      const { data, error } = await api.auth.getSession();
      if (requestedGeneration !== generation) return;
      if (error && !window.FWB_AUTH_SESSION.requiresLogin(error)) throw error;
      accountId = data?.session?.user?.id || null;
      if (!accountId) {
        const returnTo = "/client-parq.html" + (id ? "?request=" + encodeURIComponent(id) : "");
        location.replace("/client-login.html?return_to=" + encodeURIComponent(returnTo));
        return;
      }
      const result = id
        ? await rpc("gruntr_client_parq_request", { p_request_id: id })
        : await rpc("gruntr_client_parq_requests");
      if (requestedGeneration !== generation) return;
      if (id) renderDetail(result);
      else renderList(Array.isArray(result) ? result : []);
    } catch (error) {
      if (requestedGeneration !== generation) return;
      message(status, error?.code === "42501"
        ? "This request is no longer available. Check your trainer requests."
        : "We couldn’t load your requests. Refresh to try again.", true);
    }
  }

  window.addEventListener("pagehide", clearAnswers);
  window.addEventListener("pageshow", (event) => {
    if (event.persisted) void load();
  });
  api?.auth.onAuthStateChange?.((_event, session) => {
    if (accountId !== undefined && accountId !== (session?.user?.id || null)) {
      clearAnswers();
      setTimeout(() => void load(), 0);
    }
  });
  void load();
})();
