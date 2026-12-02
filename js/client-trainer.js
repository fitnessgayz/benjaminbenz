(() => {
  "use strict";

  const page = document.body.dataset.trainerPage;
  const select = (name) => document.querySelector(`[data-trainer-${name}]`);
  const status = select("status");
  const config = window.FWB_SUPABASE_CONFIG;
  const authStorage = window.FWB_AUTH_SESSION?.storage;
  const supabase = config?.url && config?.anonKey && authStorage && window.supabase?.createClient(
    config.url, config.anonKey,
    { auth: { storage: authStorage, persistSession: true, autoRefreshToken: true, detectSessionInUrl: true } }
  );

  if (!supabase) {
    status.textContent = "Trainer connections are temporarily unavailable.";
    return;
  }

  async function rpc(name, params) {
    const { data, error } = await supabase.rpc(`gruntr_trainer_${name}`, params);
    if (error) throw error;
    return data;
  }

  function showMessage(element, text, isError = false) {
    element.textContent = text;
    element.toggleAttribute("data-trainer-error", isError);
  }

  function showTrainer(assignment) {
    select("name").textContent = assignment.trainer_name;
    select("studio").textContent = assignment.studio_name || "";
    select("studio").hidden = !assignment.studio_name;
  }

  async function currentUser() {
    const { data, error } = await supabase.auth.getSession();
    if (error && !window.FWB_AUTH_SESSION.requiresLogin(error)) throw error;
    return data?.session?.user || null;
  }

  function invitePage() {
    const inviteStorageKey = "gruntr-pending-trainer-invitation";
    const tokenForm = select("token-form");
    const authPanel = select("auth");
    const switchAccount = select("switch-account");
    const authForm = select("auth-form");
    const authSubmit = select("auth-submit");
    const authToggle = select("auth-toggle");
    const review = select("review");
    const openConnection = select("open-connection");
    const accept = select("accept");
    const acceptForm = select("accept-form");
    const newPassword = acceptForm.elements.password;
    let token = null;
    let createAccount = false;

    function validatedToken(raw) {
      let value = String(raw || "").trim();
      if (!/^gr_trainer_[0-9a-f]{64}$/.test(value)) {
        try {
          const url = new URL(value, location.origin);
          if (url.origin === location.origin && url.pathname === "/trainer-invite.html") {
            value = new URLSearchParams(url.hash.slice(1)).get("token") || url.searchParams.get("token") || "";
          }
        } catch (_) {
          return null;
        }
      }
      return /^gr_trainer_[0-9a-f]{64}$/.test(value) ? value : null;
    }

    function rememberToken(value) {
      token = value;
      try {
        if (value) sessionStorage.setItem(inviteStorageKey, value);
        else sessionStorage.removeItem(inviteStorageKey);
      } catch (_) {
        // The current tab can continue without browser storage.
      }
    }

    function initializeToken() {
      const url = new URL(location.href);
      const hash = new URLSearchParams(url.hash.slice(1));
      const raw = hash.get("token") ?? url.searchParams.get("token");
      if (raw !== null) {
        rememberToken(validatedToken(raw));
        if (hash.has("token")) url.hash = "";
        url.searchParams.delete("token");
        history.replaceState(history.state, "", url.pathname + url.search + url.hash);
      } else {
        try { token = validatedToken(sessionStorage.getItem(inviteStorageKey)); } catch (_) { /* Tokens can be pasted instead. */ }
      }
    }

    async function loadInvite() {
      tokenForm.hidden = true;
      authPanel.hidden = true;
      review.hidden = true;
      switchAccount.hidden = true;
      openConnection.hidden = true;
      accept.disabled = false;
      showMessage(status, "Checking your invitation…");
      try {
        const user = await currentUser();
        const resumedToken = validatedToken(user?.user_metadata?.gruntr_trainer_invite);
        if (!token && resumedToken) rememberToken(resumedToken);
        if (!token) {
          tokenForm.hidden = false;
          showMessage(status, "Open your invitation link or paste it here.");
          return;
        }
        if (!user) {
          authPanel.hidden = false;
          showMessage(status, "Sign in or create an account to review this invitation.");
          return;
        }
        switchAccount.hidden = false;
        const invitation = await rpc("invite_preview", { p_token: token });
        if (!invitation?.trainer_name) {
          openConnection.hidden = false;
          showMessage(status, "This invitation is unavailable for the signed-in account. Use the email your trainer invited or ask for a new link.", true);
          return;
        }
        showTrainer(invitation);
        newPassword.required = resumedToken === token;
        select("new-password").hidden = !newPassword.required;
        review.hidden = false;
        showMessage(status, "");
      } catch (error) {
        if (error?.code === "42501") openConnection.hidden = false;
        showMessage(status, error?.code === "42501"
          ? "This invitation is unavailable for the signed-in account. Use the email your trainer invited or ask for a new link."
          : "We couldn’t load your invitation. Refresh and try again.", true);
      }
    }

    tokenForm.addEventListener("submit", (event) => {
      event.preventDefault();
      const value = validatedToken(tokenForm.elements.invitation.value);
      if (!value) {
        showMessage(status, "Enter the invitation link or code your trainer sent.", true);
        return;
      }
      rememberToken(value);
      tokenForm.reset();
      void loadInvite();
    });

    function setCreateAccount(value) {
      createAccount = value;
      select("auth-title").textContent = value ? "Create your GRUNTR account" : "Sign in to GRUNTR";
      authSubmit.textContent = value ? "Email me a signup link" : "Sign in";
      authToggle.textContent = value ? "Already have an account? Sign in" : "New to GRUNTR? Create an account";
      select("signup-name").hidden = !value;
      select("signin-password").hidden = value;
      authForm.elements.full_name.required = value;
      authForm.elements.password.required = !value;
      authForm.elements.password.value = "";
    }

    authToggle.addEventListener("click", () => setCreateAccount(!createAccount));

    authForm.addEventListener("submit", async (event) => {
      event.preventDefault();
      if (!token || authSubmit.disabled) return;
      authSubmit.disabled = true;
      authToggle.disabled = true;
      const email = authForm.elements.email.value.trim();
      const password = authForm.elements.password.value;
      const fullName = authForm.elements.full_name.value.trim();
      showMessage(status, createAccount ? "Creating your account…" : "Signing in…");
      try {
        if (createAccount) {
          if (!fullName) {
            showMessage(status, "Enter your name.", true);
            authForm.elements.full_name.focus();
            return;
          }
          const response = await fetch(`${config.url}/functions/v1/request-client-access`, {
            method: "POST",
            headers: { "Content-Type": "application/json", apikey: config.anonKey },
            body: JSON.stringify({ action: "send_trainer_signup", inviteToken: token, email, name: fullName })
          });
          const result = await response.json();
          if (!response.ok) {
            showMessage(status, result.error || "We couldn’t send a signup link. Try again.", true);
          } else if (result.status === "sign_in") {
            setCreateAccount(false);
            showMessage(status, "You already have a GRUNTR account. Sign in to accept your trainer’s invitation.");
            authForm.elements.password.focus();
          } else {
            showMessage(status, "Check your email for a link to set your password and accept your trainer’s invitation.");
          }
          return;
        }
        const { error } = await supabase.auth.signInWithPassword({ email, password });
        if (error) throw error;
        authForm.elements.password.value = "";
        await loadInvite();
      } catch (_) {
        showMessage(status, createAccount
          ? "We couldn’t send your signup link. Check your connection and try again."
          : "We couldn’t sign in. Check your email and password and try again.", true);
      } finally {
        authSubmit.disabled = false;
        authToggle.disabled = false;
      }
    });

    switchAccount.addEventListener("click", async () => {
      switchAccount.disabled = true;
      try {
        const { error } = await supabase.auth.signOut({ scope: "local" });
        if (error) throw error;
        await loadInvite();
      } catch (_) {
        showMessage(status, "We couldn’t switch accounts. Try again.", true);
      } finally {
        switchAccount.disabled = false;
      }
    });

    acceptForm.addEventListener("submit", async (event) => {
      event.preventDefault();
      if (accept.disabled || !token) return;
      accept.disabled = true;
      switchAccount.disabled = true;
      showMessage(status, "Connecting to your trainer…");
      try {
        if (newPassword.required) {
          const { error } = await supabase.auth.updateUser({ password: newPassword.value });
          if (error) {
            showMessage(status, "We couldn’t set your password. Choose a strong password or try again.", true);
            return;
          }
          newPassword.value = "";
          newPassword.required = false;
          select("new-password").hidden = true;
        }
        await rpc("accept_invite", { p_token: token });
        rememberToken(null);
        review.hidden = true;
        switchAccount.hidden = true;
        openConnection.hidden = false;
        showMessage(status, "You’re connected to your trainer.");
        openConnection.focus();
      } catch (error) {
        const explanations = {
          "23505": "You’re already connected to a trainer. Disconnect in Your trainer before accepting a new invitation.",
          "22023": "This connection is unavailable. Ask your GRUNTR admin to review your trainer assignment."
        };
        showMessage(status, explanations[error?.code] || "We couldn’t accept this invitation. Check with your trainer or try again.", true);
        openConnection.hidden = false;
      } finally {
        accept.disabled = false;
        switchAccount.disabled = false;
      }
    });

    initializeToken();
    setCreateAccount(true);
    void loadInvite();
  }

  function connectionPage() {
    const conversation = select("conversation");
    const messageStatus = select("message-status");
    const list = select("messages");
    const messageForm = select("message-form");
    const refresh = select("refresh");
    const send = messageForm.querySelector('button[type="submit"]');
    const older = select("load-older");
    const disconnect = select("disconnect");
    const dialog = select("disconnect-dialog");
    let assignmentId = null;
    let oldestId = null;
    let pending = null;
    let loading = false;

    function clearMessages() {
      list.replaceChildren();
      messageForm.reset();
      pending = null;
      oldestId = null;
      older.hidden = true;
      showMessage(messageStatus, "");
    }

    function renderMessage(message) {
      const row = document.createElement("li");
      row.dataset.messageId = message.id;
      const label = document.createElement("strong");
      const time = document.createElement("span");
      const body = document.createElement("p");
      label.textContent = message.sender_role === "client" ? "You" : select("name").textContent;
      const created = new Date(message.created_at);
      time.textContent = Number.isNaN(created.getTime()) ? "" : ` · ${created.toLocaleString([], { dateStyle: "medium", timeStyle: "short" })}`;
      body.textContent = message.body;
      row.append(label, time, body);
      return row;
    }

    function clearConnection() {
      assignmentId = null;
      select("assignment").hidden = true;
      conversation.hidden = true;
      clearMessages();
    }

    function connectionUnavailable() {
      clearConnection();
      select("none").hidden = false;
      showMessage(status, "You don’t have a connected trainer.");
    }

    async function loadMessages(beforeId = null) {
      if (!assignmentId || loading || send.disabled) return;
      loading = true;
      send.disabled = true;
      refresh.disabled = true;
      older.disabled = true;
      const loadedFor = assignmentId;
      try {
        const rows = await rpc("messages", { p_assignment_id: loadedFor, p_before_id: beforeId });
        if (assignmentId !== loadedFor) return;
        const recent = Array.isArray(rows) ? rows : [];
        const entries = [...recent].reverse().map(renderMessage);
        if (beforeId) list.prepend(...entries);
        else list.replaceChildren(...entries);
        oldestId = recent.at(-1)?.id || oldestId;
        older.hidden = recent.length < 50;
        showMessage(messageStatus, list.childElementCount ? "" : "You haven’t exchanged any messages yet.");
        if (!beforeId && recent.length) {
          void rpc("mark_messages_read", { p_assignment_id: loadedFor, p_through_id: recent[0].id }).catch(() => {});
        }
      } catch (error) {
        if (assignmentId !== loadedFor) return;
        if (error?.code === "42501") connectionUnavailable();
        else showMessage(messageStatus, "We couldn’t load messages. Refresh to try again.", true);
      } finally {
        loading = false;
        send.disabled = false;
        refresh.disabled = false;
        older.disabled = false;
      }
    }

    async function loadConnection() {
      clearConnection();
      showMessage(status, "Loading your trainer…");
      try {
        if (!(await currentUser())) {
          location.replace("/client-login.html?return_to=%2Fclient-trainer.html");
          return;
        }
        const assignment = await rpc("my_assignment");
        if (!assignment?.id) {
          connectionUnavailable();
          return;
        }
        assignmentId = assignment.id;
        showTrainer(assignment);
        select("assignment").hidden = false;
        select("none").hidden = true;
        conversation.hidden = false;
        showMessage(status, "");
        await loadMessages();
      } catch (_) {
        showMessage(status, "We couldn’t load your trainer. Refresh and try again.", true);
      }
    }

    refresh.addEventListener("click", () => void loadMessages());
    older.addEventListener("click", () => {
      if (oldestId) void loadMessages(oldestId);
    });

    messageForm.addEventListener("submit", async (event) => {
      event.preventDefault();
      const body = messageForm.elements.message.value.trim();
      if (!assignmentId || !body || send.disabled) return;
      const sentFor = assignmentId;
      if (!pending || pending.body !== body) pending = { body, id: window.crypto.randomUUID() };
      send.disabled = true;
      messageForm.elements.message.disabled = true;
      showMessage(messageStatus, "Sending…");
      try {
        const message = await rpc("send_message", {
          p_assignment_id: sentFor, p_request_id: pending.id, p_body: body
        });
        if (assignmentId !== sentFor) return;
        pending = null;
        messageForm.reset();
        if (message?.id && ![...list.children].some(row => row.dataset.messageId === message.id)) {
          list.append(renderMessage(message));
        }
        showMessage(messageStatus, "Message sent.");
      } catch (error) {
        if (assignmentId !== sentFor) return;
        if (error?.code === "42501") connectionUnavailable();
        else showMessage(messageStatus, "We couldn’t send your message. Try again.", true);
      } finally {
        messageForm.elements.message.disabled = false;
        send.disabled = false;
      }
    });

    disconnect.addEventListener("click", () => {
      dialog.returnValue = "";
      dialog.showModal();
    });
    dialog.addEventListener("close", async () => {
      if (dialog.returnValue !== "disconnect" || !assignmentId) return;
      disconnect.disabled = true;
      try {
        await rpc("end_assignment", { p_assignment_id: assignmentId });
        connectionUnavailable();
        showMessage(status, "Your trainer has been disconnected.");
      } catch (_) {
        showMessage(status, "We couldn’t disconnect your trainer. Refresh and try again.", true);
      } finally {
        disconnect.disabled = false;
      }
    });

    window.addEventListener("pageshow", (event) => {
      if (event.persisted) void loadConnection();
    });
    void loadConnection();
  }

  if (page === "invite") invitePage();
  if (page === "connection") connectionPage();
})();
