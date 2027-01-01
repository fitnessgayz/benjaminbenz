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

  const shares = [...document.querySelectorAll("[data-trainer-share]")];
  const shareValues = () => Object.fromEntries(shares.map((input) => [`p_${input.dataset.trainerShare}`, input.checked]));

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
      tokenForm.hidden = !!token;
      authPanel.hidden = true;
      review.hidden = true;
      switchAccount.hidden = true;
      openConnection.hidden = true;
      accept.disabled = false;
      if (!token) {
        showMessage(status, "Open your invitation link or paste it here.");
        return;
      }
      showMessage(status, "Checking your invitation…");
      try {
        const user = await currentUser();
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

    authToggle.addEventListener("click", () => {
      createAccount = !createAccount;
      select("auth-title").textContent = createAccount ? "Create your GRUNTR account" : "Sign in to GRUNTR";
      authSubmit.textContent = createAccount ? "Create account" : "Sign in";
      authToggle.textContent = createAccount ? "Already have an account? Sign in" : "New to GRUNTR? Create an account";
      select("signup-name").hidden = !createAccount;
      authForm.elements.full_name.required = createAccount;
      authForm.elements.password.autocomplete = createAccount ? "new-password" : "current-password";
      authForm.elements.password.minLength = createAccount ? 8 : 0;
      authForm.elements.password.value = "";
    });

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
          const { data, error } = await supabase.auth.signUp({
            email,
            password,
            options: { data: { full_name: fullName }, emailRedirectTo: `${location.origin}/trainer-invite.html` }
          });
          if (error) throw error;
          if (!data?.session) {
            showMessage(status, "Check your email to confirm your account. Then reopen the original trainer invitation if needed.");
            authForm.elements.password.value = "";
            return;
          }
        } else {
          const { error } = await supabase.auth.signInWithPassword({ email, password });
          if (error) throw error;
        }
        authForm.elements.password.value = "";
        await loadInvite();
      } catch (_) {
        if (createAccount) select("access-fallback").hidden = false;
        showMessage(status, createAccount
          ? "We couldn’t create your account. If you’re already registered, sign in instead."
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

    accept.addEventListener("click", async () => {
      if (accept.disabled || !token) return;
      accept.disabled = true;
      switchAccount.disabled = true;
      showMessage(status, "Connecting to your trainer…");
      try {
        await rpc("accept_invite", { p_token: token, ...shareValues() });
        rememberToken(null);
        review.hidden = true;
        switchAccount.hidden = true;
        openConnection.hidden = false;
        showMessage(status, "You’re connected to your trainer.");
        openConnection.focus();
      } catch (error) {
        const explanations = {
          "23505": "You already train with a coach on GRUNTR, so this invitation can’t be added.",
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
    const sharing = select("sharing");
    const shareStatus = select("share-status");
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
      sharing.hidden = true;
      select("program").hidden = true;
      select("workouts").replaceChildren();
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

    async function saveSharing(changes = {}) {
      const savedFor = assignmentId;
      const { data, error } = await supabase.rpc("gruntr_client_trainer_sharing", { p_assignment_id: savedFor, ...changes });
      if (error) throw error;
      if (assignmentId !== savedFor) return;
      for (const input of shares) input.checked = data[input.dataset.trainerShare];
      sharing.hidden = false;
    }

    for (const input of shares) {
      input.addEventListener("change", async () => {
        const wanted = input.checked;
        for (const item of shares) item.disabled = true;
        showMessage(shareStatus, "Saving…");
        try {
          await saveSharing({ [`p_${input.dataset.trainerShare}`]: wanted });
          showMessage(shareStatus, wanted ? "Shared with your trainer." : "Hidden from your trainer.");
        } catch (error) {
          input.checked = !wanted;
          if (error?.code === "42501") connectionUnavailable();
          else showMessage(shareStatus, "We couldn’t save that. Your choice didn’t change.", true);
        } finally {
          for (const item of shares) item.disabled = false;
          input.focus();
        }
      });
    }

    // The workout pages hide coach programs from app-only members, so show it here.
    async function loadProgram(programId) {
      const loadedFor = assignmentId;
      const workouts = select("workouts");
      const programStatus = select("program-status");
      workouts.replaceChildren();
      select("program-summary").hidden = true;
      select("program").hidden = false;
      const { data, error } = await supabase.from("client_programs")
        .select("program_title,program_summary,workouts").eq("id", programId).maybeSingle();
      if (assignmentId !== loadedFor) return;
      if (error || !data) {
        showMessage(programStatus, "We couldn’t load your program. Refresh this page to try again.", true);
        return;
      }
      const list = Array.isArray(data.workouts) ? data.workouts : [];
      select("program-title").textContent = data.program_title || "Your program";
      select("program-summary").textContent = data.program_summary || "";
      select("program-summary").hidden = !data.program_summary;
      showMessage(programStatus, list.length ? "" : "Your trainer hasn’t added workouts yet.");
      workouts.replaceChildren(...list.map((workout, index) => {
        const item = document.createElement("details");
        const title = document.createElement("summary");
        const exercises = document.createElement("ul");
        item.className = "trainer-workout";
        item.open = index === 0;
        title.textContent = workout.title || `Workout ${index + 1}`;
        for (const exercise of Array.isArray(workout.exercises) ? workout.exercises : []) {
          const row = document.createElement("li");
          const name = document.createElement("strong");
          const plan = document.createElement("span");
          name.textContent = exercise.name || "Exercise";
          plan.textContent = exercise.prescription || "";
          row.append(name, plan);
          exercises.append(row);
        }
        item.append(title, exercises);
        return item;
      }));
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
        await Promise.all([saveSharing(), loadMessages(), loadProgram(assignment.program_id)]);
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
