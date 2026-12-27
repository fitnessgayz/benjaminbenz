// FWB Coach: make a private health questionnaire link per coaching client and
// read the answers. The database checks the coach account and two-step sign-in.
(() => {
  "use strict";

  const formPage = "https://benjaminbenz.com/coaching-questionnaire.html#";
  const groups = window.GRUNTR_PARQ_GROUPS;
  const config = window.FWB_SUPABASE_CONFIG;
  const status = document.getElementById("questionnaire-status");
  const list = document.getElementById("questionnaire-list");
  const form = document.getElementById("questionnaire-new");
  const signOut = document.getElementById("wall-sign-out");
  const create = form.querySelector("button");
  const api = window.supabase.createClient(config.url, config.anonKey, {
    auth: { storage: window.FWB_AUTH_SESSION.storage, persistSession: true, autoRefreshToken: true, detectSessionInUrl: false }
  });

  function node(tag, text, className) {
    const element = document.createElement(tag);
    if (text != null) element.textContent = text;
    if (className) element.className = className;
    return element;
  }

  function button(text, onClick, className) {
    const element = node("button", text, className);
    element.type = "button";
    element.addEventListener("click", () => void onClick(element));
    return element;
  }

  const day = (value) => new Date(value).toLocaleDateString([], { month: "short", day: "numeric", year: "numeric" });

  async function rpc(name, params) {
    const { data, error } = await api.rpc(name, params);
    if (error) throw error;
    return data;
  }

  function failed(error, text) {
    status.textContent = error?.code === "42501"
      ? "Sign in to FWB Coach with your 6-digit code to see questionnaires."
      : text;
  }

  function renderAnswers(answers) {
    const box = node("div", null, "questionnaire-answers");
    for (const group of groups) {
      const fields = group.fields.filter((field) => Object.hasOwn(answers, field.key));
      if (!fields.length) continue;
      const details = node("dl");
      for (const field of fields) {
        const value = answers[field.key];
        const answer = node("dd", Array.isArray(value) ? value.join(", ") : String(value));
        if (!group.optional && value !== "No") answer.className = "questionnaire-flag";
        details.append(node("dt", field.label), answer);
      }
      box.append(node("h3", group.title), details);
    }
    return box;
  }

  async function toggleAnswers(item, card, control) {
    const open = card.querySelector(".questionnaire-answers");
    if (open) {
      open.remove();
      control.textContent = "Read answers";
      control.setAttribute("aria-expanded", "false");
      return;
    }
    control.disabled = true;
    try {
      card.append(renderAnswers(await rpc("coach_questionnaire_answers", { p_id: item.id })));
      control.textContent = "Hide answers";
      control.setAttribute("aria-expanded", "true");
      status.textContent = "";
    } catch (error) {
      failed(error, "We couldn’t open those answers. Try again.");
    } finally {
      control.disabled = false;
    }
  }

  async function copyLink(item, card, control) {
    const link = formPage + item.token;
    try {
      await navigator.clipboard.writeText(link);
      control.textContent = "Copied";
      setTimeout(() => { control.textContent = "Copy link"; }, 2000);
    } catch (_error) {
      if (card.querySelector(".questionnaire-link")) return;
      const field = node("input", null, "questionnaire-link");
      field.readOnly = true;
      field.value = link;
      field.setAttribute("aria-label", "Private link for " + item.client_name);
      card.append(field);
      field.select();
    }
  }

  function confirmDelete(item, actions) {
    const answered = item.state === "answered";
    const cancel = button("Keep", () => {
      actions.replaceChildren(...original);
      original.at(-1).focus();
    });
    const original = [...actions.children];
    actions.replaceChildren(
      node("span", answered ? "Delete these answers for good?" : "Remove this link? It will stop working."),
      button(answered ? "Delete answers" : "Remove link", async (control) => {
        control.disabled = true;
        try {
          await rpc("coach_questionnaire_delete", { p_id: item.id });
          await load();
        } catch (error) {
          control.disabled = false;
          failed(error, "That wasn’t deleted. Try again.");
        }
      }, "questionnaire-danger"),
      cancel
    );
    cancel.focus();
  }

  function render(item) {
    const card = node("li", null, "questionnaire-card");
    const text = {
      answered: "Answered " + day(item.completed_at),
      waiting: "Waiting for answers. Link ends " + day(item.expires_at),
      expired: "Link ended " + day(item.expires_at) + " with no answers"
    }[item.state];
    const actions = node("div", null, "questionnaire-actions");
    if (item.state === "answered") {
      const read = button("Read answers", (control) => toggleAnswers(item, card, control), "questionnaire-primary");
      read.setAttribute("aria-expanded", "false");
      actions.append(read);
    } else if (item.state === "waiting") {
      actions.append(button("Copy link", (control) => copyLink(item, card, control), "questionnaire-primary"));
    }
    actions.append(button(item.state === "answered" ? "Delete" : "Remove", () => confirmDelete(item, actions)));
    card.append(node("h2", item.client_name), node("p", text), actions);
    return card;
  }

  async function load() {
    try {
      const items = await rpc("coach_questionnaire_list");
      list.replaceChildren(...items.map(render));
      status.textContent = items.length ? "" : "No questionnaires yet. Make your first link above.";
    } catch (error) {
      list.replaceChildren();
      failed(error, "We couldn’t load questionnaires. Refresh to try again.");
    }
  }

  form.addEventListener("submit", async (event) => {
    event.preventDefault();
    if (create.disabled) return;
    create.disabled = true;
    try {
      await rpc("coach_questionnaire_create", { p_client_name: form.elements.client.value });
      form.reset();
      await load();
      status.textContent = "Link ready. Tap Copy link and text it to your client.";
    } catch (error) {
      failed(error, "The link wasn’t made. Try again.");
    } finally {
      create.disabled = false;
    }
  });

  signOut.hidden = false;
  signOut.addEventListener("click", async () => {
    await api.auth.signOut();
    location.replace("/coach-login.html");
  });

  void load();
})();
