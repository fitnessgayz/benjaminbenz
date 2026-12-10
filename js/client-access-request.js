(function (root) {
  "use strict";
  const form = root.document?.getElementById("client-access-request-form");
  if (!form) return;
  const status = root.document.getElementById("client-access-request-status");
  const button = form.querySelector('button[type="submit"]');
  const config = root.FWB_SUPABASE_CONFIG || {};
  const inviteToken = new URLSearchParams(root.location.hash.slice(1)).get("invite");
  const invited = inviteToken !== null;
  const signupLink = root.document.querySelector("[data-client-invite-full]");
  const installLink = root.document.querySelector("[data-client-invite-install]");
  let submitting = false;
  let completed = false;

  function message(text) { if (status) status.textContent = text; }

  if (invited) {
    root.document.getElementById("client-access-request-title").textContent = "Accept your GRUNTR invite";
    root.document.getElementById("client-access-request-intro").textContent =
      "A GRUNTR member invited you. Enter your name and email to set up your app account.";
    button.textContent = "Accept invite";
    form.querySelectorAll("[data-client-signup-details]").forEach((field) => { field.hidden = true; });
    message("We’ll email you a secure setup link.");
    if (!/^[0-9a-f]{64}$/.test(inviteToken)) {
      button.disabled = true;
      message("This invite link is invalid. Ask your friend for a new one.");
      return;
    }
  }

  form.addEventListener("submit", async (event) => {
    event.preventDefault();
    if (submitting || completed) return;
    const name = String(form.elements.name.value || "").trim();
    const email = String(form.elements.email.value || "").trim().toLowerCase();
    const phone = String(form.elements.phone.value || "").trim();
    const goals = String(form.elements.goals.value || "").trim();
    const website = String(form.elements.website.value || "").trim();
    if (name.length < 2 || !form.elements.email.validity.valid) {
      message("Add your name and a valid email.");
      return;
    }
    if (!/^https:\/\/[^/]+\.supabase\.co\/?$/.test(config.url || "") || !config.anonKey) {
      message("Sign-up is temporarily unavailable. Please try again later.");
      return;
    }

    submitting = true;
    button.disabled = true;
    message(invited ? "Accepting your invite…" : "Starting account setup…");
    const controller = new AbortController();
    const timeout = root.setTimeout(() => controller.abort(), 12000);
    try {
      const response = await root.fetch(`${config.url.replace(/\/$/, "")}/functions/v1/request-client-access`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          apikey: config.anonKey,
          Authorization: `Bearer ${config.anonKey}`
        },
        body: JSON.stringify(invited ? { name, email, website, inviteToken } : { name, email, phone, goals, website }),
        signal: controller.signal
      });
      const result = await response.json();
      if (invited) {
        if (!response.ok || result.inviteAccepted !== true) {
          message(result.error || "We couldn’t complete this invite. Try again in a few minutes.");
          if (signupLink) signupLink.hidden = result.code !== "invite_limit_reached";
          return;
        }
        completed = true;
        if (signupLink) signupLink.hidden = true;
        if (installLink) installLink.hidden = false;
        form.reset();
        message("Check your email for the secure link to set up your GRUNTR account.");
        return;
      }
      if (!response.ok || result.signupAccepted !== true) {
        message(result.error || "We couldn’t start account setup. Try again in a few minutes.");
        return;
      }
      completed = true;
      if (installLink) installLink.hidden = false;
      form.reset();
      message("Check your email for a secure setup link. If you already have an account, sign in.");
    } catch (_error) {
      message(invited ? "We couldn’t complete this invite. Check your connection and try again."
        : "We couldn’t start account setup. Check your connection and try again.");
    } finally {
      root.clearTimeout(timeout);
      button.disabled = completed;
      submitting = false;
    }
  });
})(typeof window === "undefined" ? globalThis : window);
