// Two-step sign-in for the coach and GRUNTR Admin pages.
// A coach account that signed in with only a password sees this gate first:
// the first time it sets up an authenticator app, after that it asks for the
// 6-digit code. The page behind it stays hidden until the session is upgraded
// to "aal2". The database enforces the same rule for admin data.
(() => {
  const coachEmails = ["benjaminbenz.fit@gmail.com"];
  const config = window.FWB_SUPABASE_CONFIG || {};
  if (!config.url || !config.anonKey || !window.supabase || !window.FWB_AUTH_SESSION) return;

  const client = window.supabase.createClient(config.url, config.anonKey, {
    auth: {
      storage: window.FWB_AUTH_SESSION.storage,
      persistSession: true,
      autoRefreshToken: true,
      detectSessionInUrl: false
    }
  });

  const style = document.createElement("style");
  style.textContent = `
    html.coach-mfa-locked body > :not(#coach-mfa-gate) { visibility: hidden !important; }
    #coach-mfa-gate { position: fixed; inset: 0; z-index: 2147483000; display: grid; justify-items: center; align-items: safe center;
      padding: 24px; overflow-y: auto; background: #121212; color: #f4f4f4; font: 16px/1.45 system-ui, -apple-system, sans-serif; }
    #coach-mfa-gate .mfa-card { width: min(420px, 100%); background: #1d1d1d; border: 1px solid #333;
      border-radius: 16px; padding: 28px; box-shadow: 0 12px 40px rgba(0,0,0,.45); }
    #coach-mfa-gate h1 { font-size: 22px; margin: 0 0 8px; }
    #coach-mfa-gate p { margin: 0 0 14px; color: #c9c9c9; }
    #coach-mfa-gate img { display: block; width: 200px; height: 200px; margin: 8px auto 12px; background: #fff;
      border-radius: 8px; padding: 8px; }
    #coach-mfa-gate code { display: block; word-break: break-all; font-size: 13px; background: #111;
      padding: 8px 10px; border-radius: 8px; margin-bottom: 14px; user-select: all; }
    #coach-mfa-gate input { width: 100%; box-sizing: border-box; font-size: 24px; letter-spacing: .3em;
      text-align: center; padding: 12px; border-radius: 10px; border: 1px solid #444; background: #111; color: #fff; }
    #coach-mfa-gate button { width: 100%; margin-top: 12px; padding: 12px; border-radius: 10px; border: 0;
      font-size: 16px; font-weight: 600; cursor: pointer; }
    #coach-mfa-gate .mfa-primary { background: #d8f34a; color: #111; }
    #coach-mfa-gate .mfa-secondary { background: transparent; color: #c9c9c9; border: 1px solid #444; }
    #coach-mfa-gate .mfa-link { display: block; text-align: center; padding: 12px; border-radius: 10px; margin: 4px 0 10px;
      background: #d8f34a; color: #111; font-weight: 600; text-decoration: none; }
    #coach-mfa-gate .mfa-status { min-height: 1.4em; margin-top: 10px; color: #ffb4a8; }
  `;
  document.head.append(style);

  function element(tag, props = {}, children = []) {
    const node = document.createElement(tag);
    Object.assign(node, props);
    node.append(...children);
    return node;
  }

  function lock() {
    document.documentElement.classList.add("coach-mfa-locked");
  }

  function unlock() {
    document.documentElement.classList.remove("coach-mfa-locked");
    document.getElementById("coach-mfa-gate")?.remove();
  }

  function showGate({ title, intro, qr, secret, uri, onVerify }) {
    document.getElementById("coach-mfa-gate")?.remove();
    const status = element("p", { className: "mfa-status", role: "status" });
    const input = element("input", {
      type: "text", inputMode: "numeric", autocomplete: "one-time-code", maxLength: 6,
      pattern: "[0-9]{6}", required: true, placeholder: "000000", ariaLabel: "6-digit code"
    });
    const submit = element("button", { type: "submit", className: "mfa-primary", textContent: "Verify" });
    const signOut = element("button", { type: "button", className: "mfa-secondary", textContent: "Sign out" });
    const form = element("form", {}, [input, submit]);
    const card = element("div", { className: "mfa-card" }, [
      element("h1", { textContent: title }),
      element("p", { textContent: intro })
    ]);
    if (uri && /^otpauth:\/\//.test(uri)) {
      card.append(element("a", { href: uri, className: "mfa-link", textContent: "Set up on this phone" }),
        element("p", { textContent: "On a phone, tap the button to add FWB Coach to Apple Passwords or your authenticator app, then come back and enter the code. On a computer, scan the QR code with your phone." }));
    }
    if (qr) card.append(element("img", { src: qr, alt: "QR code for your authenticator app" }));
    if (secret) {
      const copy = element("button", { type: "button", className: "mfa-secondary", textContent: "Copy setup key" });
      copy.addEventListener("click", async () => {
        try { await navigator.clipboard.writeText(secret); copy.textContent = "Copied"; }
        catch (_error) { copy.textContent = "Press and hold the key above to copy it"; }
      });
      card.append(element("p", { textContent: "Or add this setup key by hand:" }), element("code", { textContent: secret }), copy);
    }
    card.append(form, status, signOut);
    const gate = element("div", { id: "coach-mfa-gate", role: "dialog", ariaModal: "true" }, [card]);
    document.body.append(gate);
    if (!qr) input.focus();

    form.addEventListener("submit", async (event) => {
      event.preventDefault();
      const code = input.value.replace(/\D/g, "");
      if (code.length !== 6) {
        status.textContent = "Enter the 6-digit code from your authenticator app.";
        return;
      }
      submit.disabled = true;
      status.textContent = "Checking…";
      try {
        await onVerify(code);
        status.textContent = "";
        window.location.reload();
      } catch (_error) {
        status.textContent = "That code didn't work. Wait for a new code and try again.";
        input.value = "";
        input.focus();
      } finally {
        submit.disabled = false;
      }
    });

    signOut.addEventListener("click", async () => {
      await client.auth.signOut().catch(() => {});
      window.location.href = "/coach-login.html";
    });
  }

  async function verify(factorId, code) {
    const { error } = await client.auth.mfa.challengeAndVerify({ factorId, code });
    if (error) throw error;
  }

  async function gate() {
    const { data: sessionData } = await client.auth.getSession();
    const session = sessionData?.session;
    const email = String(session?.user?.email || "").trim().toLowerCase();
    if (!session || !coachEmails.includes(email)) return;

    const { data: level, error: levelError } = await client.auth.mfa.getAuthenticatorAssuranceLevel();
    if (!levelError && level?.currentLevel === "aal2") return;
    lock();

    const { data: factors, error: factorsError } = await client.auth.mfa.listFactors();
    if (factorsError) throw factorsError;
    const verified = (factors?.totp || []).find((factor) => factor.status === "verified");
    if (verified) {
      showGate({
        title: "Enter your code",
        intro: "Open your authenticator app and enter the 6-digit code for FWB Coach.",
        onVerify: (code) => verify(verified.id, code)
      });
      return;
    }

    // Clear any half-finished setup so a fresh QR code can be shown.
    for (const factor of factors?.all || []) {
      if (factor.status !== "verified") await client.auth.mfa.unenroll({ factorId: factor.id }).catch(() => {});
    }
    const { data: enrolled, error: enrollError } = await client.auth.mfa.enroll({
      factorType: "totp",
      friendlyName: `FWB Coach ${new Date().toISOString().slice(0, 10)}`
    });
    if (enrollError) {
      // Two-step setup is unavailable (for example, turned off in Supabase).
      // Don't lock the coach out of their own tools; the database still applies its rules.
      console.warn("Two-step sign-in setup is unavailable.", enrollError.message);
      unlock();
      return;
    }
    showGate({
      title: "Turn on two-step sign-in",
      intro: "Admin pages now need a code from an authenticator app (Apple Passwords, Google Authenticator, 1Password or similar). Set it up once, then enter the 6 digits it shows.",
      qr: enrolled.totp.qr_code,
      secret: enrolled.totp.secret,
      uri: enrolled.totp.uri,
      onVerify: (code) => verify(enrolled.id, code)
    });
  }

  function start() {
    gate().catch(() => {
      lock();
      showGate({
        title: "Sign in again",
        intro: "We couldn't confirm your two-step sign-in. Sign out and sign in again.",
        onVerify: async () => { throw new Error("unavailable"); }
      });
    });
  }

  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start);
  else start();
})();
