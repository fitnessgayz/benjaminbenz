// A coaching client's private health questionnaire, one question per screen.
// The link's token sits after "#", so it is never sent to the web server.
// Answers go to the database once and cannot be read back from this page or
// saved in this browser. Steps use the browser's history, so the phone's own
// back gesture goes to the previous question instead of losing the answers.
(() => {
  "use strict";

  const groups = window.GRUNTR_PARQ_GROUPS;
  const required = groups[0].fields;
  const config = window.FWB_SUPABASE_CONFIG;
  const token = location.hash.slice(1);
  const progress = document.getElementById("cq-progress");
  const stage = document.getElementById("cq-step");
  const status = document.getElementById("cq-status");
  const answers = {};
  let finished = "";
  let moving = false;
  const messages = {
    sent: "Your answers were sent to Benjamin. You can close this page.",
    unavailable: "This link doesn’t work anymore. Ask Benjamin for a new one.",
    offline: "We couldn’t open your questionnaire. Check your connection and refresh this page."
  };
  const emergency = "If you have chest pain or trouble breathing right now, call 911.";
  const api = window.supabase?.createClient(config.url, config.anonKey, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false }
  });

  function node(tag, text, className) {
    const element = document.createElement(tag);
    if (text != null) element.textContent = text;
    if (className) element.className = className;
    return element;
  }

  function button(text, className, onClick) {
    const element = node("button", text, className);
    element.type = "button";
    element.addEventListener("click", onClick);
    return element;
  }

  function title(tag, text) {
    const element = node(tag, text);
    element.tabIndex = -1;
    return element;
  }

  const hasAnswer = (field) => Boolean(answers[field.key]?.length);
  const answered = (group) => group.fields.filter(hasAnswer).length;
  const needsDoctor = () => required.some((field) => ["Yes", "Maybe"].includes(answers[field.key]));

  function show(done, ...content) {
    progress.hidden = false;
    progress.firstElementChild.style.width = done * 100 + "%";
    stage.replaceChildren(...content);
    window.scrollTo(0, 0);
    stage.querySelector("h1, h2").focus({ preventScroll: true });
  }

  function navigation(next, withBack = true) {
    const nav = node("div", null, "cq-nav");
    if (withBack) nav.append(button("Back", "cq-back", () => history.back()));
    if (next) nav.append(next);
    return nav;
  }

  function go(step) {
    history.pushState(step, "");
    render(step);
  }

  function render(step) {
    moving = false;
    if (finished) showFinished();
    else if (step.screen === "question") showQuestion(step.group, step.index);
    else if (step.screen === "more") showMore();
    else if (step.screen === "send") showSend();
    else showStart();
  }

  function showStart() {
    show(0, title("h1", "Health questionnaire"),
      node("p", "Benjamin uses your answers to plan training that’s safe for you. The first five questions are required. Everything else is optional.", "cq-soft"),
      node("div", null, "cq-grow"), node("p", emergency, "cq-soft"),
      navigation(button("Start", "cq-primary", () => go({ screen: "question", group: 0, index: 0 })), false));
  }

  function choiceButtons(field, onChange) {
    const box = node("div", null, "cq-choices");
    if (field.multiple) box.classList.add("is-week");
    if (field.number) box.classList.add("is-scale");
    box.setAttribute("role", "group");
    box.setAttribute("aria-label", field.label);
    const isChosen = (choice) => [].concat(answers[field.key] || []).includes(choice);
    for (const choice of field.choices || ["1", "2", "3", "4", "5"]) {
      const option = button(choice, "cq-choice", () => {
        if (moving) return;
        if (field.multiple) {
          // Keep the days in week order, whatever order they were tapped in.
          answers[field.key] = field.choices.filter((day) => (day === choice) !== isChosen(day));
        } else {
          answers[field.key] = choice;
        }
        for (const other of box.children) other.setAttribute("aria-pressed", String(isChosen(other.textContent)));
        onChange();
      });
      option.setAttribute("aria-pressed", String(isChosen(choice)));
      box.append(option);
    }
    return box;
  }

  function showQuestion(groupIndex, index) {
    const group = groups[groupIndex];
    const field = group.fields[index];
    const next = () => go(index + 1 < group.fields.length
      ? { screen: "question", group: groupIndex, index: index + 1 }
      : { screen: "more" });
    const nextButton = button("", "cq-primary", next);
    const update = () => { nextButton.textContent = hasAnswer(field) ? "Next" : "Skip"; };
    let control;
    if (field.choices || field.number) {
      control = choiceButtons(field, () => {
        update();
        if (field.multiple) return;
        // Show the choice for a moment, then move on.
        moving = true;
        setTimeout(() => { if (moving) next(); }, 220);
      });
    } else {
      control = node("textarea");
      control.maxLength = 1500;
      control.value = answers[field.key] || "";
      control.setAttribute("aria-label", field.label);
      control.addEventListener("input", () => { answers[field.key] = control.value.trim(); update(); });
    }
    update();
    show(group.optional ? 1 : index / group.fields.length,
      node("p", `${group.title}, ${index + 1} of ${group.fields.length}`, "cq-where"),
      title("h2", field.label), control, node("div", null, "cq-grow"),
      navigation(group.optional || hasAnswer(field) ? nextButton : null));
  }

  function showMore() {
    const sections = groups.slice(1).map((group, position) => {
      const count = answered(group);
      const row = button("", "cq-section", () => go({ screen: "question", group: position + 1, index: 0 }));
      const name = node("span", group.title);
      name.append(node("small", count ? `${count} of ${group.fields.length} answered` : `${group.fields.length} questions, optional`));
      row.append(name, node("b", count ? "Edit" : "Add"));
      return row;
    });
    show(1, title("h2", "The required questions are done. Want to tell Benjamin more?"), ...sections,
      node("div", null, "cq-grow"), navigation(button("Finish", "cq-primary", () => go({ screen: "send" }))));
  }

  function collectAnswers() {
    const result = {};
    for (const field of groups.flatMap((group) => group.fields)) {
      if (hasAnswer(field)) result[field.key] = field.number ? Number(answers[field.key]) : answers[field.key];
    }
    return result;
  }

  function showSend() {
    const box = node("div", null, "cq-send");
    if (needsDoctor()) {
      box.append(node("p", "You answered “Yes” or “Maybe” to a health question. Talk with your doctor before you start or change your training.", "cq-note"));
    }
    const consent = node("input");
    consent.type = "checkbox";
    const label = node("label", null, "cq-consent");
    label.append(consent, node("span", "I agree to share these health answers with Benjamin Benz Ventures LLC (Fitness with Benjamin) for my coaching. I can ask to have them deleted at any time."));
    const policy = node("a", "Privacy policy");
    policy.href = "/fwb-training-privacy.html";
    policy.target = "_blank";
    policy.rel = "noopener";
    const policyLine = node("p");
    policyLine.append(policy);
    const error = node("p", "", "cq-error");
    error.setAttribute("role", "alert");
    box.append(label, policyLine, error);
    const send = button("Send my answers", "cq-primary", async () => {
      if (!consent.checked) {
        error.textContent = "Check the box to agree first.";
        consent.focus();
        return;
      }
      send.disabled = true;
      send.textContent = "Sending…";
      error.textContent = "";
      try {
        const { data, error: failure } = await api.rpc("coaching_questionnaire_submit", {
          p_token: token, p_answers: collectAnswers(), p_consent: true
        });
        if (failure) throw failure;
        finished = data === "sent" ? "sent" : "unavailable";
        showFinished();
      } catch (_error) {
        error.textContent = "Your answers weren’t sent. They’re still on this page. Check your connection and try again.";
        send.disabled = false;
        send.textContent = "Send my answers";
      }
    });
    show(1, title("h2", "Send your answers"), box, node("div", null, "cq-grow"),
      node("p", emergency, "cq-soft"), navigation(send));
  }

  function showFinished() {
    const content = [title("h1", "Health questionnaire"), node("p", messages[finished])];
    if (finished === "sent" && needsDoctor()) {
      const advice = node("p", "Because of your health answers, talk with your doctor before you start or change your training.", "cq-note");
      advice.style.marginTop = "16px";
      content.push(advice);
    }
    show(1, ...content);
    progress.hidden = true;
  }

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
      // A refresh starts over, because answers are never kept in the browser.
      history.replaceState({ screen: "start" }, "");
      window.addEventListener("popstate", (event) => { if (event.state?.screen) render(event.state); });
      showStart();
    } catch (_error) {
      status.textContent = messages.offline;
    }
  }

  window.addEventListener("beforeunload", (event) => {
    if (!finished && Object.keys(answers).length) event.preventDefault();
  });
  window.addEventListener("hashchange", () => {
    if (location.hash.slice(1) !== token) location.reload();
  });
  open();
})();
