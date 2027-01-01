(() => {
  "use strict";

  const form = document.getElementById("trainer-login-form");
  const status = document.getElementById("trainer-login-status");
  const reset = document.getElementById("trainer-login-reset");
  const mode = document.getElementById("trainer-login-mode");
  const submit = form.querySelector('[type="submit"]');
  const { email, password, remember_me: remember } = form.elements;
  const workspace = new URL("/trainer-workspace.html", location.origin).href;
  const config = window.FWB_SUPABASE_CONFIG;
  const session = window.FWB_AUTH_SESSION;
  const api = config?.url && config?.anonKey && session && window.supabase
    ? window.supabase.createClient(config.url, config.anonKey, { auth: { storage: session.storage } })
    : null;
  let creating = false;
  let busy = false;

  function say(text) { status.textContent = text; }

  function setMode(next) {
    creating = next;
    document.getElementById("trainer-login-title").textContent = next ? "Create trainer account" : "Trainer login";
    submit.textContent = next ? "Create account" : "Sign in";
    mode.textContent = next ? "I have an account" : "Create trainer account";
    password.autocomplete = next ? "new-password" : "current-password";
    reset.hidden = next;
    say("");
  }

  async function run(action, failure) {
    if (busy || !api) return;
    busy = true;
    for (const control of [submit, reset, mode]) control.disabled = true;
    try {
      await action();
    } catch {
      say(failure);
    } finally {
      busy = false;
      for (const control of [submit, reset, mode]) control.disabled = false;
    }
  }

  if (!api) {
    say("Can’t connect to GRUNTR. Reload this page to try again.");
    return;
  }

  remember.checked = session.getRememberMe();
  mode.addEventListener("click", () => setMode(!creating));

  reset.addEventListener("click", () => {
    const address = email.value.trim().toLowerCase();
    if (!address || !email.checkValidity()) {
      say("Enter your email first, then tap Forgot password.");
      email.focus();
      return;
    }
    run(async () => {
      say("Sending your reset link…");
      const { error } = await api.auth.resetPasswordForEmail(address, {
        redirectTo: `${location.origin}/client-invite.html?flow=recovery`
      });
      if (error) throw error;
      say("If that account exists, a password reset link was sent.");
    }, "Couldn’t send the reset link. Wait a minute, then try again.");
  });

  form.addEventListener("submit", (event) => {
    event.preventDefault();
    const address = email.value.trim();
    if (creating && password.value.length < 8) {
      say("Choose a password with at least 8 characters.");
      password.focus();
      return;
    }
    run(async () => {
      say(creating ? "Creating your account…" : "Signing in…");
      // Finish restoring an older session before changing where it is kept.
      await api.auth.initialize();
      session.setRememberMe(remember.checked);
      if (creating) {
        const { data, error } = await api.auth.signUp({
          email: address, password: password.value, options: { emailRedirectTo: workspace }
        });
        if (error) throw error;
        password.value = "";
        if (data.session) location.replace(workspace);
        else {
          setMode(false);
          say("Check your email to confirm your account. GRUNTR then needs to approve it.");
        }
        return;
      }
      const { error } = await api.auth.signInWithPassword({ email: address, password: password.value });
      if (error) {
        say("Check your email and password, then try again.");
        return;
      }
      location.replace(workspace);
    }, creating ? "Couldn’t create your account. Please try again." : "Couldn’t sign in. Please try again.");
  });

  api.auth.getSession().then(({ data }) => {
    if (data?.session?.user && !busy) location.replace(workspace);
  }).catch(() => {});
})();
