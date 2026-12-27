// A coaching client's private health questionnaire. The link's token sits after
// "#", so it is never sent to the web server. Answers go to the database once
// and cannot be read back from this page or saved in this browser.
(() => {
  "use strict";

  const groups = window.GRUNTR_PARQ_GROUPS;
  const config = window.FWB_SUPABASE_CONFIG;
  const token = location.hash.slice(1);
  const heading = document.getElementById("coaching-form-title");
  const status = document.getElementById("coaching-form-status");
  const form = document.getElementById("coaching-form");
  const questions = document.getElementById("coaching-form-questions");
  const doctorNote = document.getElementById("coaching-form-doctor");
  const feedback = document.getElementById("coaching-form-feedback");
  const submit = form.querySelector("button[type=submit]");
  const messages = {
    sent: "Your answers were sent to Benjamin. You can close this page.",
    unavailable: "This link doesn’t work anymore. Ask Benjamin for a new one.",
    offline: "We couldn’t open your questionnaire. Check your connection and refresh this page."
  };
  const api = window.supabase?.createClient(config.url, config.anonKey, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false }
  });

  function node(tag, text, className) {
    const element = document.createElement(tag);
    if (text != null) element.textContent = text;
    if (className) element.className = className;
    return element;
  }

  function question(field, required) {
    if (!field.choices && !field.number) {
      const label = node("label", field.label, "coaching-form-field");
      const input = node("textarea");
      input.name = field.key;
      input.rows = 2;
      input.maxLength = 1500;
      label.append(input);
      return label;
    }
    const box = node("fieldset", null, "coaching-form-field");
    box.append(node("legend", field.label));
    const choices = node("div", null, "coaching-form-choices");
    for (const choice of field.choices || ["1", "2", "3", "4", "5"]) {
      const label = node("label");
      const input = node("input");
      input.type = field.multiple ? "checkbox" : "radio";
      input.name = field.key;
      input.value = choice;
      input.required = required;
      label.append(input, node("span", choice));
      choices.append(label);
    }
    box.append(choices);
    return box;
  }

  function renderQuestions() {
    for (const group of groups) {
      const section = node(group.optional ? "details" : "section", null, "coaching-form-group");
      section.append(node(group.optional ? "summary" : "h2", group.title + (group.optional ? " (optional)" : "")));
      for (const field of group.fields) section.append(question(field, !group.optional));
      questions.append(section);
    }
  }

  function readAnswers() {
    const values = new FormData(form);
    const answers = {};
    for (const field of groups.flatMap((group) => group.fields)) {
      if (field.multiple) {
        const chosen = values.getAll(field.key);
        if (chosen.length) answers[field.key] = chosen;
        continue;
      }
      const value = String(values.get(field.key) ?? "").trim();
      if (value) answers[field.key] = field.number ? Number(value) : value;
    }
    return answers;
  }

  function close(message) {
    form.reset();
    form.hidden = true;
    questions.replaceChildren();
    status.textContent = message;
    heading.focus();
  }

  function needsDoctor() {
    const values = new FormData(form);
    return groups[0].fields.some((field) => ["Yes", "Maybe"].includes(values.get(field.key)));
  }

  form.addEventListener("change", () => { doctorNote.hidden = !needsDoctor(); });

  form.addEventListener("submit", async (event) => {
    event.preventDefault();
    if (submit.disabled) return;
    submit.disabled = true;
    feedback.textContent = "Sending…";
    try {
      const { data, error } = await api.rpc("coaching_questionnaire_submit", {
        p_token: token, p_answers: readAnswers(), p_consent: form.elements.consent.checked
      });
      if (error) throw error;
      const advice = data === "sent" && needsDoctor()
        ? " Because of your health answers, talk with your doctor before you start or change your training."
        : "";
      close((messages[data] || messages.unavailable) + advice);
    } catch (_error) {
      feedback.textContent = "Your answers weren’t sent. They’re still on this page. Check your connection and try again.";
    } finally {
      submit.disabled = false;
    }
  });

  async function open() {
    if (!/^[0-9a-f]{64}$/.test(token)) {
      status.textContent = messages.unavailable;
      return;
    }
    try {
      if (!api) throw new Error("unavailable");
      const { data, error } = await api.rpc("coaching_questionnaire_state", { p_token: token });
      if (error) throw error;
      if (data !== "open") {
        status.textContent = messages[data] || messages.unavailable;
        return;
      }
      renderQuestions();
      status.textContent = "";
      form.hidden = false;
    } catch (_error) {
      status.textContent = messages.offline;
    }
  }

  window.addEventListener("hashchange", () => location.reload());
  open();
})();
