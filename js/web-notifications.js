(function attachFwbWebNotifications(global) {
  "use strict";

  const defaultServiceWorkerUrl = "/timer-notifications-sw.js?v=wave-barbell-1";
  const modernFunctionName = "send-web-push";
  const deployedFunctionName = "fwb-web-push";
  const maximumInboxItems = 12;
  const fitnessGoalsPath = "/client-dashboard.html?tab=profile&fitness_goals=1";
  const clientPreferenceKeys = new Set([
    "coach_replies",
    "program_updates",
    "session_reminders",
    "workout_reminders",
    "weekly_check_ins",
    "monthly_reports",
    "session_balance",
    "nutrition_reminders",
    "progress_reminders",
    "achievements"
  ]);
  const coachPreferenceKeys = new Set([
    "client_workout_completed",
    "client_achievements",
    "client_workout_comments",
    "client_check_ins",
    "client_progress_updates",
    "client_nutrition_activity",
    "client_form_checks",
    "client_dexa_uploads",
    "client_questionnaires",
    "client_coach_requests",
    "client_session_balance",
    "client_inactivity",
    "client_logins"
  ]);
  const deployedPreferenceCategories = Object.freeze({
    coach_replies: "coach_reply",
    program_updates: "program_update",
    session_reminders: "session_reminder",
    workout_reminders: "workout_reminder",
    weekly_check_ins: "weekly_check_in",
    monthly_reports: "monthly_report",
    session_balance: "low_sessions",
    nutrition_reminders: "nutrition_reminder",
    progress_reminders: "progress_reminder",
    achievements: "achievement",
    client_workout_completed: "workout_completed",
    client_achievements: "achievement",
    client_workout_comments: "client_message",
    client_check_ins: "check_in_submitted",
    client_progress_updates: "progress_submitted",
    client_nutrition_activity: "nutrition_activity",
    client_form_checks: "form_check_submitted",
    client_dexa_uploads: "dexa_uploaded",
    client_questionnaires: "questionnaire_submitted",
    client_coach_requests: "client_message",
    client_session_balance: "low_sessions",
    client_inactivity: "inactivity",
    client_logins: "client_login"
  });
  const deployedSchemaErrorCodes = new Set(["42703", "42P01", "PGRST204", "PGRST205"]);

  function isIosDevice() {
    return /iPad|iPhone|iPod/.test(global.navigator?.userAgent || "") ||
      (global.navigator?.platform === "MacIntel" && global.navigator?.maxTouchPoints > 1);
  }

  function isStandaloneWebApp() {
    return Boolean(
      global.matchMedia?.("(display-mode: standalone)")?.matches ||
      global.navigator?.standalone === true
    );
  }

  function pushSupport() {
    if (
      !global.isSecureContext ||
      !("Notification" in global) ||
      !("serviceWorker" in global.navigator) ||
      !("PushManager" in global)
    ) {
      return { supported: false, reason: "unsupported" };
    }
    if (isIosDevice() && !isStandaloneWebApp()) {
      return { supported: false, reason: "ios-home-screen" };
    }
    return { supported: true, reason: "" };
  }

  function base64UrlToUint8Array(value) {
    const padding = "=".repeat((4 - (value.length % 4)) % 4);
    const base64 = (value + padding).replace(/-/g, "+").replace(/_/g, "/");
    const decoded = global.atob(base64);
    return Uint8Array.from(decoded, (character) => character.charCodeAt(0));
  }

  function safeActionUrl(value, role) {
    const fallback = role === "coach" ? "/coach-admin.html" : "/client-dashboard.html?tab=home";
    if (typeof value !== "string" || !value.startsWith("/") || value.startsWith("//")) {
      return fallback;
    }

    try {
      const destination = new URL(value, global.location.origin);
      return destination.origin === global.location.origin
        ? `${destination.pathname}${destination.search}${destination.hash}`
        : fallback;
    } catch (error) {
      return fallback;
    }
  }

  function formatNotificationDate(value, dateOnly = false) {
    const date = new Date(value);
    if (Number.isNaN(date.getTime())) {
      return "Recently";
    }
    return new Intl.DateTimeFormat(undefined, {
      month: "short",
      day: "numeric",
      ...(dateOnly ? {} : { hour: "numeric", minute: "2-digit" })
    }).format(date);
  }

  function coachActivityWorkoutSource(row) {
    const key = String(row.dedupe_key || "").toLowerCase();
    const saved = key.match(/^workout:([^:]+):(.+)$/);
    const trigger = key.match(/^coach-workout-completed:(.+)$/);
    return {
      email: String(row.metadata?.client_email || saved?.[1] || "").trim().toLowerCase(),
      session: String(row.metadata?.session_id || row.metadata?.workout_session_id || saved?.[2] || trigger?.[1] || "")
        .trim().toLowerCase()
    };
  }

  function coachWorkoutDetails(workout) {
    if (!workout) return null;
    return {
      title: workout.workout_title,
      clientName: workout.client_name,
      exerciseCount: workout.exercise_count,
      setCount: workout.set_count
    };
  }

  function combineCoachActivity(notifications, workouts, workoutLogsUrl) {
    const matched = new Set();
    const rows = notifications.map((row) => {
      if (row.kind !== "workout_completed") return row;

      const { email, session } = coachActivityWorkoutSource(row);
      const candidates = session ? workouts.filter((workout) => {
        if (email && workout.client_email !== email) return false;
        const references = [
          workout.session_id,
          workout.workout_session_id,
          email && `${workout.entry_date}:${workout.workout_title}`
        ].filter(Boolean).map((reference) => String(reference).trim().toLowerCase());
        return references.includes(session);
      }) : [];
      const workout = candidates.length === 1 ? candidates[0] : null;
      const clientEmail = workout?.client_email || email;
      const logsUrl = clientEmail && workoutLogsUrl?.(clientEmail);
      if (workout) matched.add(workout);
      if (!logsUrl) return row;

      return {
        ...row,
        coach_workout: coachWorkoutDetails(workout),
        coach_workout_log_id: workout?.source_log_id,
        action_url: logsUrl,
        coach_workout_email: clientEmail
      };
    });

    workouts.forEach((workout) => {
      if (matched.has(workout)) return;
      const logsUrl = workoutLogsUrl?.(workout.client_email);
      if (!logsUrl) return;
      rows.push({
        kind: "workout_completed",
        title: `${workout.client_name} completed a workout`,
        coach_workout: coachWorkoutDetails(workout),
        coach_workout_log_id: workout.source_log_id,
        action_url: logsUrl,
        coach_workout_email: workout.client_email,
        created_at: workout.completed_at,
        read_at: workout.completed_at
      });
    });

    return rows.sort((a, b) => (Date.parse(b.created_at) || 0) - (Date.parse(a.created_at) || 0));
  }

  function renderCoachActivityContent(document, link, row, title, body, date, typeIcon, notificationKind) {
    const make = (tag, className, value) => {
      const node = document.createElement(tag);
      node.className = className;
      if (value != null) node.textContent = String(value);
      return node;
    };
    link.className = "coach-activity-entry";
    const isWorkout = notificationKind === "workout_completed";
    const workout = isWorkout ? row.coach_workout : null;
    const ending = isWorkout
      ? /^(.+) (completed a workout)$/i
      : notificationKind === "check_in_submitted"
        ? /^(.+) (checked in at the gym|completed a mood check-in|submitted a weekly check-in)$/i
        : null;
    const activity = ending?.exec(title.textContent);
    const author = workout?.clientName || activity?.[1];
    const summary = workout?.title || (activity && activity[2][0].toUpperCase() + activity[2].slice(1));
    const header = make("span", "coach-activity-entry-head");
    const name = make("strong", "coach-activity-entry-author", author || (isWorkout ? "Workout" : title.textContent));
    date.title = date.textContent;
    date.setAttribute("aria-label", date.textContent);
    date.textContent = formatNotificationDate(row.created_at, true);
    header.append(typeIcon, name, date);
    link.append(header);

    if (notificationKind === "workout_completed") {
      const heading = make("span", "coach-activity-workout-heading");
      title.className = "coach-activity-entry-title";
      if (summary) title.textContent = summary;
      heading.append(title);
      if (row.coach_workout_email) {
        const arrow = make("span", "coach-activity-chevron", "›");
        arrow.setAttribute("aria-hidden", "true");
        heading.append(arrow);
      }
      link.append(heading);
      if (!workout?.title && row.body) {
        body.className = "coach-activity-entry-detail";
        link.append(body);
      }
      if (workout) {
        const metrics = make("dl", "coach-activity-workout-metrics");
        for (const [label, count] of [["Exercises", workout.exerciseCount], ["Sets", workout.setCount]]) {
          if (!Number.isInteger(count) || count < 0) continue;
          const metric = make("div", "");
          metric.append(make("dt", "", label), make("dd", "", count));
          metrics.append(metric);
        }
        if (metrics.children.length) link.append(metrics);
      }
      if (row.coach_workout_email) link.append(make("span", "coach-activity-log-link", "Training logs"));
    } else {
      if (summary) link.append(make("span", "coach-activity-entry-title", summary));
      if (row.body && !(summary === "Checked in at the gym" && row.body === "Open Coach Admin to view their activity.")) {
        body.className = "coach-activity-entry-detail";
        link.append(body);
      }
    }
    if (!row.read_at) link.append(make("span", "coach-activity-unread-label", "Unread"));
  }

  function createController(options = {}) {
    const supabaseClient = options.supabaseClient;
    const user = options.user;
    const role = options.role === "coach" ? "coach" : "client";
    const appName = role === "coach" ? "GRUNTR Coach" : "GRUNTR";
    const root = options.root || global.document?.querySelector("[data-web-notifications]");
    const openWeeklyCheckIn = role === "client" ? options.openWeeklyCheckIn : null;
    const externalUnreadBadges = Array.from(options.unreadBadges || (options.unreadBadge ? [options.unreadBadge] : []));
    const externalUnreadStatus = options.unreadStatus || null;
    const serviceWorkerUrl = options.serviceWorkerUrl || defaultServiceWorkerUrl;
    const allowedPreferenceKeys = role === "coach" ? coachPreferenceKeys : clientPreferenceKeys;
    let preferences = null;
    let registrationPromise = null;
    let subscription = null;
    let backend = "modern";
    let preferenceSavePromise = Promise.resolve();
    let initialized = false;
    let destroyed = false;
    let busy = false;
    let refreshPromise = null;
    let inboxRows = [];
    let coachWorkouts = [];
    let localWeeklyReminder = null;
    let likedNotificationIds = new Set();

    function element(selector) {
      return root?.querySelector(selector) || null;
    }

    function setStatus(message, state = "", status = element("[data-web-notification-status]")) {
      if (!status) {
        return;
      }
      status.textContent = message;
      status.dataset.state = state;
    }

    function setSettingsStatus(message, state) {
      const status = element("[data-web-notification-settings-status]");
      setStatus(message, state, status || undefined);
    }

    function setBusy(nextBusy) {
      busy = Boolean(nextBusy);
      root?.querySelectorAll("button, input").forEach((control) => {
        if (control.matches("[data-web-notification-enable], [data-web-notification-test], [data-web-notification-mark-all]")) {
          control.disabled = busy || control.dataset.webNotificationUnavailable === "true";
        } else if (control.matches("[data-web-notification-preference]")) {
          control.disabled = busy;
        }
      });
    }

    function permissionHelp() {
      const support = pushSupport();
      if (!support.supported) {
        return support.reason === "ios-home-screen"
          ? `On iPhone, add ${appName} to your Home Screen and open that icon to receive alerts.`
          : "This browser does not support background alerts. Your notification inbox still works here.";
      }
      if (global.Notification.permission === "denied") {
        return `Notifications are blocked. Allow ${appName} in your browser or device settings, then reload this page.`;
      }
      return "Choose which private updates you want. You can change these anytime.";
    }

    async function serviceWorkerRegistration() {
      if (!pushSupport().supported) {
        return null;
      }
      if (!registrationPromise) {
        registrationPromise = global.navigator.serviceWorker
          .register(serviceWorkerUrl, { scope: "/" })
          .then(() => global.navigator.serviceWorker.ready)
          .catch(() => {
            registrationPromise = null;
            return null;
          });
      }
      return registrationPromise;
    }

    async function currentSubscription() {
      const registration = await serviceWorkerRegistration();
      subscription = registration ? await registration.pushManager.getSubscription() : null;
      return subscription;
    }

    async function invokeNotificationFunction(action) {
      const functionName = backend === "deployed" ? deployedFunctionName : modernFunctionName;
      const { data, error } = await supabaseClient.functions.invoke(functionName, {
        body: { action }
      });
      if (error) {
        throw error;
      }
      if (data?.error) {
        throw new Error(data.error);
      }
      return data || {};
    }

    function normalizeDeployedPreferences(row) {
      const categories = row?.categories && typeof row.categories === "object" ? row.categories : {};
      const normalized = {
        ...row,
        push_enabled: row?.push_enabled === true,
        _deployed_categories: categories
      };

      allowedPreferenceKeys.forEach((key) => {
        const category = deployedPreferenceCategories[key] || key;
        normalized[key] = categories[category] !== false;
      });

      return normalized;
    }

    async function modernPreferencesProbe() {
      return supabaseClient
        .from("client_notification_preferences")
        .select("user_id,push_enabled,client_workout_completed")
        .eq("user_id", user.id)
        .maybeSingle();
    }

    function isDeployedSchemaFallback(error) {
      return deployedSchemaErrorCodes.has(String(error?.code || ""));
    }

    async function ensurePreferences() {
      if (!global.FWB_AUTH_SESSION?.withAccount) return readPreferences();
      const result = await global.FWB_AUTH_SESSION.withAccount(supabaseClient, { id: user.id }, async () => {
        try { return { data: await readPreferences() }; }
        catch (error) { return { error }; }
      });
      if (result.error) throw result.error;
      return result.data;
    }

    async function readPreferences() {
      const probe = await modernPreferencesProbe();
      if (probe.error) {
        if (!isDeployedSchemaFallback(probe.error)) {
          throw probe.error;
        }
        backend = "deployed";
        const { data, error } = await supabaseClient
          .from("fwb_notification_settings")
          .select("*")
          .eq("user_id", user.id)
          .maybeSingle();

        if (error) {
          throw error;
        }
        if (data) {
          preferences = normalizeDeployedPreferences(data);
          return preferences;
        }

        const { data: created, error: createError } = await supabaseClient
          .from("fwb_notification_settings")
          .insert({ user_id: user.id })
          .select("*")
          .single();
        if (createError) {
          throw createError;
        }
        preferences = normalizeDeployedPreferences(created);
        return preferences;
      }

      backend = "modern";
      if (probe.data) {
        const { data, error } = await supabaseClient
          .from("client_notification_preferences")
          .select("*")
          .eq("user_id", user.id)
          .single();
        if (error) {
          throw error;
        }
        preferences = data;
        return preferences;
      }

      const { data, error } = await supabaseClient
        .from("client_notification_preferences")
        .select("*")
        .eq("user_id", user.id)
        .maybeSingle();

      if (error) {
        throw error;
      }
      if (data) {
        preferences = data;
        return preferences;
      }

      const { data: created, error: createError } = await supabaseClient
        .from("client_notification_preferences")
        .insert({ user_id: user.id })
        .select("*")
        .single();
      if (createError) {
        throw createError;
      }
      preferences = created;
      return preferences;
    }

    async function persistPreferences(updates) {
      if (backend === "deployed") {
        const { data: latest, error: latestError } = await supabaseClient
          .from("fwb_notification_settings")
          .select("*")
          .eq("user_id", user.id)
          .single();
        if (latestError) {
          throw latestError;
        }

        const categories = {
          ...(latest?.categories && typeof latest.categories === "object" ? latest.categories : {})
        };
        const payload = {};

        Object.entries(updates).forEach(([key, value]) => {
          if (key === "push_enabled") {
            payload.push_enabled = Boolean(value);
            return;
          }
          const category = deployedPreferenceCategories[key];
          if (category) {
            categories[category] = Boolean(value);
          }
        });
        payload.categories = categories;

        const { data, error } = await supabaseClient
          .from("fwb_notification_settings")
          .update(payload)
          .eq("user_id", user.id)
          .select("*")
          .single();
        if (error) {
          throw error;
        }
        preferences = normalizeDeployedPreferences(data);
        return preferences;
      }

      const payload = { ...updates, updated_at: new Date().toISOString() };
      const { data, error } = await supabaseClient
        .from("client_notification_preferences")
        .update(payload)
        .eq("user_id", user.id)
        .select("*")
        .single();
      if (error) {
        throw error;
      }
      preferences = data;
      return data;
    }

    function savePreferences(updates) {
      const nextSave = preferenceSavePromise.then(() => persistPreferences(updates));
      preferenceSavePromise = nextSave.catch(() => {});
      return nextSave;
    }

    async function storeSubscription(pushSubscription) {
      const serialized = pushSubscription?.toJSON?.() || {};
      const endpoint = String(serialized.endpoint || pushSubscription?.endpoint || "");
      const p256dh = String(serialized.keys?.p256dh || "");
      const auth = String(serialized.keys?.auth || "");
      if (!endpoint || !p256dh || !auth) {
        throw new Error("The browser did not return a complete push subscription.");
      }

      const subscriptionTable = backend === "deployed"
        ? "fwb_web_push_subscriptions"
        : "web_push_subscriptions";
      const subscriptionPayload = {
        user_id: user.id,
        endpoint,
        p256dh,
        auth
      };
      if (backend !== "deployed") {
        Object.assign(subscriptionPayload, {
          expiration_time: serialized.expirationTime || null,
          user_agent: String(global.navigator.userAgent || "").slice(0, 500),
          is_active: true,
          last_seen_at: new Date().toISOString()
        });
      }

      const { error } = await supabaseClient
        .from(subscriptionTable)
        .upsert(subscriptionPayload, {
          onConflict: backend === "deployed" ? "endpoint" : "user_id,endpoint"
        });
      if (error) {
        throw error;
      }
    }

    async function deactivateSubscription(pushSubscription, { unsubscribe = true } = {}) {
      const endpoint = String(pushSubscription?.endpoint || "");
      if (endpoint) {
        const query = supabaseClient
          .from(backend === "deployed" ? "fwb_web_push_subscriptions" : "web_push_subscriptions");
        let result;
        if (backend === "deployed") {
          result = await query.delete().eq("user_id", user.id).eq("endpoint", endpoint);
        } else {
          result = await query
            .update({ is_active: false, last_seen_at: new Date().toISOString() })
            .eq("user_id", user.id)
            .eq("endpoint", endpoint);
        }
        if (result.error) {
          throw result.error;
        }
      }
      if (unsubscribe && pushSubscription?.unsubscribe) {
        try {
          await pushSubscription.unsubscribe();
        } catch (error) {
          // The server record is already inactive; local cleanup can safely fail closed.
        }
      }
      subscription = null;
    }

    function renderPreferences() {
      root?.querySelectorAll("[data-web-notification-preference]").forEach((input) => {
        const key = input.dataset.webNotificationPreference;
        if (!allowedPreferenceKeys.has(key)) {
          input.closest("label")?.setAttribute("hidden", "");
          return;
        }
        input.checked = preferences?.[key] !== false;
      });
    }

    function renderEnableState() {
      const support = pushSupport();
      const enabled = Boolean(
        support.supported &&
        global.Notification.permission === "granted" &&
        subscription &&
        preferences?.push_enabled !== false
      );
      const enableButton = element("[data-web-notification-enable]");
      const testButton = element("[data-web-notification-test]");
      const help = element("[data-web-notification-help]");

      root?.classList.toggle("is-enabled", enabled);
      if (enableButton) {
        enableButton.textContent = enabled ? "Turn off alerts" : "Enable alerts";
        enableButton.setAttribute("aria-pressed", enabled ? "true" : "false");
        enableButton.dataset.webNotificationUnavailable = support.supported && global.Notification.permission !== "denied"
          ? "false"
          : "true";
        enableButton.disabled = busy || enableButton.dataset.webNotificationUnavailable === "true";
      }
      if (testButton) {
        testButton.dataset.webNotificationUnavailable = enabled ? "false" : "true";
        testButton.disabled = busy || !enabled;
      }
      if (help) {
        help.textContent = enabled
          ? "Background alerts are on for this device."
          : permissionHelp();
      }
    }

    function likeableCoachActivity(row) {
      return role === "coach" &&
        (row?.can_like === true || (
          ["workout_completed", "check_in_submitted", "achievement"].includes(row?.kind) &&
          Boolean(String(row?.metadata?.client_email || "").trim())
        ));
    }

    function notificationItem(row) {
      const item = global.document.createElement("li");
      const link = global.document.createElement("a");
      const typeIcon = global.document.createElement("span");
      const title = global.document.createElement("strong");
      const body = global.document.createElement("span");
      const date = global.document.createElement("time");
      const isLocal = row === localWeeklyReminder;
      const notificationKind = String(row.kind || "general").toLowerCase();
      const opensWeekly = notificationKind === "weekly_check_in" && typeof openWeeklyCheckIn === "function";
      const actionUrl = isLocal || opensWeekly ? "#client-weekly-dialog" : safeActionUrl(row.action_url, role);
      const opensFitnessGoals = role === "client" && notificationKind === "general" && actionUrl === fitnessGoalsPath;
      const activityType = String(row?.metadata?.activity_type || "").toLowerCase();
      const activityDescriptor = `${notificationKind} ${activityType} ${String(row.title || "")} ${String(row.body || "")}`.toLowerCase();
      const iconKind = activityDescriptor.includes("challenge")
        ? "challenge"
        : (activityType === "gym_checkin" || notificationKind === "check_in_submitted")
          ? "checkin"
          : notificationKind === "workout_completed"
            ? "workout"
            : notificationKind === "achievement"
              ? "achievement"
              : "general";
      const notificationIconMarkup = {
        achievement: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M8 4h8v4a4 4 0 0 1-8 0V4Z"/><path d="M6 5H4v2a4 4 0 0 0 4 4M18 5h2v2a4 4 0 0 1-4 4M12 12v5M8 21h8M9 17h6"/></svg>',
        challenge: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M8 4h8v4a4 4 0 0 1-8 0V4Z"/><path d="M6 5H4v2a4 4 0 0 0 4 4M18 5h2v2a4 4 0 0 1-4 4M12 12v5M8 21h8M9 17h6"/></svg>',
        checkin: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M6 7v10M3.5 9v6M18 7v10M20.5 9v6M6 12h12"/></svg>',
        general: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="8"/><path d="M12 8v4l3 2"/></svg>',
        workout: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="6" y="4" width="12" height="17" rx="2"/><path d="M9 4V2h6v2M9 10h6M9 14h6M9 18h4"/></svg>'
      };

      item.className = "web-notification-item";
      item.classList.toggle("is-unread", !row.read_at);
      link.href = actionUrl;
      if (isLocal) link.dataset.webLocalWeekly = "";
      else if (row.id) link.dataset.webNotificationOpen = row.id;
      if (row.coach_workout_email) link.dataset.webCoachWorkoutEmail = row.coach_workout_email;
      if (isLocal || opensWeekly) link.setAttribute("aria-haspopup", "dialog");
      if (!isLocal && opensWeekly) link.dataset.webWeeklyCheckIn = "";
      title.textContent = String(row.title || "GRUNTR update");
      body.textContent = String(row.body || "Open GRUNTR for the latest update.");
      date.dateTime = String(row.created_at || "");
      date.textContent = formatNotificationDate(row.created_at);
      if (role === "coach") {
        item.dataset.webNotificationKind = notificationKind;
        typeIcon.className = "web-notification-type-icon";
        typeIcon.dataset.webNotificationIcon = iconKind;
        typeIcon.setAttribute("aria-hidden", "true");
        typeIcon.innerHTML = notificationIconMarkup[iconKind] || notificationIconMarkup.general;
        renderCoachActivityContent(global.document, link, row, title, body, date, typeIcon, notificationKind);
      } else {
        link.append(title, body, date);
        if (isLocal || opensWeekly || opensFitnessGoals) {
          const action = global.document.createElement("strong");
          action.className = opensFitnessGoals ? "web-notification-fitness-action" : "web-notification-weekly-action";
          action.textContent = opensFitnessGoals ? "Update fitness goals" : "Open weekly check-in";
          link.append(action);
        }
      }
      item.append(link);
      if (opensFitnessGoals && row.id && !row.read_at) {
        const skip = global.document.createElement("button");
        skip.type = "button";
        skip.className = "button button-ghost web-notification-fitness-skip";
        skip.dataset.webFitnessGoalsSkip = row.id;
        skip.textContent = "Skip";
        item.append(skip);
      }
      const actions = global.document.createElement("div");
      actions.className = "coach-activity-actions";
      if (likeableCoachActivity(row)) {
        const liked = likedNotificationIds.has(row.id);
        const likeButton = global.document.createElement("button");
        const likeIcon = global.document.createElement("span");
        likeButton.type = "button";
        likeButton.className = "web-notification-like";
        likeButton.dataset.webNotificationLike = row.id;
        likeButton.setAttribute("aria-pressed", liked ? "true" : "false");
        likeButton.setAttribute("aria-label", liked ? "Remove props from this client update" : "Give props for this client update");
        likeButton.title = liked ? "Remove props" : "Give props";
        likeIcon.className = "web-notification-like-icon";
        likeIcon.setAttribute("aria-hidden", "true");
        likeIcon.innerHTML = '<svg viewBox="0 0 24 24" focusable="false"><use href="/images/gruntr/coach-feed-actions.svg#props"/></svg>';
        likeButton.append(likeIcon);
        actions.append(likeButton);
      }
      const workoutLogId = row.coach_workout_log_id || null;
      const notificationId = workoutLogId ? null : row.id || null;
      if (role === "coach" && (workoutLogId || notificationId) && ["workout_completed", "check_in_submitted", "achievement"].includes(notificationKind)
          && typeof options.openCoachActivityComment === "function") {
        const client = options.coachActivityCommentClient?.(row, actionUrl);
        if (client) {
          const commentButton = global.document.createElement("button");
          const icon = global.document.createElement("span");
          commentButton.type = "button";
          commentButton.className = "coach-activity-comment";
          commentButton.setAttribute("aria-label", "Comment privately");
          commentButton.title = "Send a private notification";
          commentButton.setAttribute("aria-haspopup", "dialog");
          icon.className = "coach-activity-comment-icon";
          icon.setAttribute("aria-hidden", "true");
          icon.innerHTML = '<svg viewBox="0 0 24 24" focusable="false"><use href="/images/gruntr/coach-feed-actions.svg#comment"/></svg>';
          commentButton.append(icon);
          commentButton.addEventListener("click", () => {
            const subject = row.coach_workout?.title || String(row.title || "Client activity");
            options.openCoachActivityComment(client, { notificationId, workoutLogId, context: `${subject} · ${date.title}` }, commentButton);
          });
          actions.append(commentButton);
        }
      }
      if (actions.children.length) item.append(actions);
      return item;
    }

    function renderInbox(serverRows) {
      const rows = role === "coach" && options.coachWorkoutLogsUrl
        ? combineCoachActivity(serverRows, coachWorkouts, options.coachWorkoutLogsUrl)
        : localWeeklyReminder
          ? [localWeeklyReminder, ...serverRows].sort((a,b) => Date.parse(b.created_at) - Date.parse(a.created_at))
          : serverRows;
      const list = element("[data-web-notification-list]");
      const empty = element("[data-web-notification-empty]");
      const unreadBadges = Array.from(new Set([
        element("[data-web-notification-unread]"),
        ...externalUnreadBadges
      ].filter(Boolean)));
      const markAllButton = element("[data-web-notification-mark-all]");
      const unreadCount = rows.filter((row) => !row.read_at).length;
      const workoutCount = rows.filter((row) => String(row?.kind || "").toLowerCase() === "workout_completed").length;
      const checkInCount = rows.filter((row) => {
        const kind = String(row?.kind || "").toLowerCase();
        const activityType = String(row?.metadata?.activity_type || "").toLowerCase();
        return kind === "check_in_submitted" || activityType === "gym_checkin";
      }).length;
      const unreadLabel = `${unreadCount} unread notification${unreadCount === 1 ? "" : "s"}`;

      [
        ["unread", unreadCount],
        ["workouts", workoutCount],
        ["checkins", checkInCount]
      ].forEach(([key, value]) => {
        const summaryValue = element(`[data-web-notification-summary="${key}"]`);
        if (summaryValue) summaryValue.textContent = String(value);
      });

      if (list) {
        list.replaceChildren(...rows.map(notificationItem));
      }
      if (empty) {
        empty.hidden = rows.length > 0;
      }
      unreadBadges.forEach((unreadBadge) => {
        unreadBadge.textContent = unreadCount ? String(unreadCount) : "";
        unreadBadge.hidden = unreadCount === 0;
        unreadBadge.setAttribute("aria-label", unreadLabel);
      });
      if (externalUnreadStatus) {
        externalUnreadStatus.textContent = unreadLabel;
      }
      if (markAllButton) {
        markAllButton.hidden = unreadCount === 0;
      }
    }

    async function loadInbox() {
      let result;
      if (backend === "deployed" && role === "coach") {
        result = await supabaseClient.rpc("coach_activity_feed");
      } else {
        let query = supabaseClient.from("client_notifications");
        if (backend === "deployed") {
          query = query
            .select("id,kind,title,body,web_url,created_at,read_at")
            .eq("user_id", user.id);
        } else {
          query = query
            .select(role === "coach" && options.coachWorkoutLogsUrl
              ? "id,recipient_role,kind,title,body,action_url,metadata,dedupe_key,created_at,read_at"
              : "id,recipient_role,kind,title,body,action_url,metadata,created_at,read_at")
            .eq("user_id", user.id)
            .eq("recipient_role", role);
        }
        result = await query.order("created_at", { ascending: false }).limit(maximumInboxItems);
      }
      const { data, error } = result;
      if (error) {
        throw error;
      }
      const rows = (data || []).map((row) => ({
        ...row,
        action_url: row.action_url || row.web_url
      }));
      if (role === "coach" && backend === "deployed") {
        likedNotificationIds = new Set(rows.filter((row) => row.liked).map((row) => row.id));
        // The deployed feed omits the source keys. Read only this coach's
        // returned workout notifications to match saved workouts precisely.
        const workouts = options.coachWorkoutLogsUrl ? rows.filter((row) => row.kind === "workout_completed") : [];
        if (workouts.length) {
          try {
            const { data: sources, error: sourceError } = await supabaseClient
              .from("client_notifications")
              .select("id,web_dedupe_key")
              .eq("user_id", user.id)
              .in("id", workouts.map((row) => row.id));
            if (!sourceError) {
              const keys = new Map((sources || []).map((source) => [source.id, source.web_dedupe_key]));
              workouts.forEach((row) => { row.dedupe_key = keys.get(row.id); });
            }
          } catch (_error) {
            // Activity and unread counts can still render without the optional keys.
          }
        }
      } else if (role === "coach") {
        const likeableIds = rows.filter(likeableCoachActivity).map((row) => row.id);
        likedNotificationIds = new Set();
        if (likeableIds.length) {
          const { data: likes, error: likeError } = await supabaseClient
            .from("coach_activity_likes")
            .select("source_notification_id")
            .eq("coach_user_id", user.id)
            .in("source_notification_id", likeableIds);
          if (likeError) throw likeError;
          likedNotificationIds = new Set((likes || []).map((like) => like.source_notification_id));
        }
      }
      inboxRows = rows;
      renderInbox(rows);
      return rows;
    }

    async function toggleActivityLike(button) {
      const notificationId = String(button?.dataset?.webNotificationLike || "");
      if (!notificationId || role !== "coach" || busy) return;
      button.disabled = true;
      setStatus("Sending encouragement…");
      try {
        const { data, error } = await supabaseClient.rpc("toggle_client_activity_like", {
          p_notification_id: notificationId
        });
        if (error) throw error;
        const result = Array.isArray(data) ? data[0] : data;
        if (result?.liked) likedNotificationIds.add(notificationId);
        else likedNotificationIds.delete(notificationId);
        renderInbox(inboxRows);
        setStatus(result?.liked ? "Client notified that you gave props for this update." : "Props removed.", "success");
      } catch (_error) {
        button.disabled = false;
        setStatus("Could not update those props. Please try again.", "error");
      }
    }

    async function enableAlerts() {
      const support = pushSupport();
      if (!support.supported) {
        renderEnableState();
        return false;
      }
      if (global.Notification.permission === "denied") {
        renderEnableState();
        return false;
      }

      let permission = global.Notification.permission;
      if (permission === "default") {
        permission = await global.Notification.requestPermission();
      }
      if (permission !== "granted") {
        renderEnableState();
        return false;
      }

      const registration = await serviceWorkerRegistration();
      if (!registration) {
        throw new Error("GRUNTR could not start background alerts on this device.");
      }
      const existing = await registration.pushManager.getSubscription();
      if (destroyed) return false;
      let nextSubscription = existing;
      if (!nextSubscription) {
        const { publicKey } = await invokeNotificationFunction("public-key");
        if (destroyed) return false;
        if (!publicKey) {
          throw new Error("Browser alerts are still being connected. Please try again soon.");
        }
        nextSubscription = await registration.pushManager.subscribe({
          userVisibleOnly: true,
          applicationServerKey: base64UrlToUint8Array(publicKey)
        });
      }

      if (destroyed) return false;
      await storeSubscription(nextSubscription);
      subscription = nextSubscription;
      await savePreferences({ push_enabled: true });
      renderEnableState();
      return true;
    }

    async function disableAlerts() {
      const existing = subscription || await currentSubscription();
      if (existing) {
        await deactivateSubscription(existing);
      }
      await savePreferences({ push_enabled: false });
      renderEnableState();
      return false;
    }

    async function restoreAlertsByDefault() {
      const support = pushSupport();

      if (
        !support.supported ||
        global.Notification.permission !== "granted" ||
        subscription ||
        preferences?.push_enabled === false
      ) {
        return false;
      }

      try {
        return await enableAlerts();
      } catch (error) {
        // The in-app inbox remains available if this device cannot restore push.
        return false;
      }
    }

    async function toggleAlerts() {
      if (busy) {
        return false;
      }
      setBusy(true);
      setSettingsStatus("Updating notification settings…");
      try {
        const enabled = Boolean(subscription && preferences?.push_enabled !== false);
        const result = enabled ? await disableAlerts() : await enableAlerts();
        setSettingsStatus(result ? "Alerts are on for this device." : "Background alerts are off.", result ? "success" : "");
        return result;
      } catch (error) {
        setSettingsStatus(error?.message || "Could not update notification settings.", "error");
        renderEnableState();
        return false;
      } finally {
        setBusy(false);
        renderEnableState();
      }
    }

    async function sendTest() {
      if (busy || !subscription || preferences?.push_enabled === false) {
        return false;
      }
      setBusy(true);
      setSettingsStatus("Sending a private test alert…");
      try {
        await invokeNotificationFunction("test");
        await loadInbox();
        setSettingsStatus("Test sent. It should appear on this device shortly.", "success");
        return true;
      } catch (error) {
        setSettingsStatus(error?.message || "Could not send the test alert.", "error");
        return false;
      } finally {
        setBusy(false);
        renderEnableState();
      }
    }

    async function updatePreference(input) {
      const key = input.dataset.webNotificationPreference;
      if (!allowedPreferenceKeys.has(key)) {
        return;
      }
      setSettingsStatus("Saving notification choices…");
      try {
        await savePreferences({ [key]: input.checked });
        renderPreferences();
        setSettingsStatus("Notification choices saved.", "success");
      } catch (error) {
        input.checked = !input.checked;
        setSettingsStatus("Could not save that choice. Please try again.", "error");
      }
    }

    async function markRead(notificationId, { updateInbox = false } = {}) {
      if (!notificationId) return false;
      const readAt = new Date().toISOString();
      const { error } = await supabaseClient
        .from("client_notifications")
        .update({ read_at: readAt })
        .eq("user_id", user.id)
        .eq("id", notificationId);
      if (updateInbox && !error && !destroyed) {
        const row = inboxRows.find(row => row.id === notificationId);
        if (row && !row.read_at) {
          row.read_at = readAt;
          renderInbox(inboxRows);
        }
      }
      return !error;
    }

    async function markAllRead() {
      if (localWeeklyReminder && !localWeeklyReminder.read_at) localWeeklyReminder.onRead();
      if (localWeeklyReminder && !inboxRows.some(row => !row.read_at)) {
        setStatus("Notifications marked as read.", "success");
        return;
      }
      let query = supabaseClient
        .from("client_notifications")
        .update({ read_at: new Date().toISOString() })
        .eq("user_id", user.id);
      if (backend !== "deployed") {
        query = query.eq("recipient_role", role);
      }
      const { error } = await query.is("read_at", null);
      if (error) {
        setStatus("Could not mark notifications as read.", "error");
        return;
      }
      await loadInbox();
      setStatus("Notifications marked as read.", "success");
    }

    async function handleClick(event) {
      const enableButton = event.target.closest("[data-web-notification-enable]");
      const testButton = event.target.closest("[data-web-notification-test]");
      const markAllButton = event.target.closest("[data-web-notification-mark-all]");
      const notificationLink = event.target.closest("[data-web-notification-open]");
      const likeButton = event.target.closest("[data-web-notification-like]");
      const fitnessGoalsSkip = event.target.closest("[data-web-fitness-goals-skip]");
      const workoutLink = event.target.closest("[data-web-coach-workout-email]");
      const modifiedClick = event.metaKey || event.ctrlKey || event.shiftKey || event.altKey;
      const opensWorkout = workoutLink && !modifiedClick && (event.button === 0 || event.button === undefined);

      if (event.target.closest("[data-web-local-weekly]")) {
        event.preventDefault();
        const reminder = localWeeklyReminder;
        reminder?.onRead();
        reminder?.onOpen(() => root.querySelector("[data-web-local-weekly]"));
      } else if (notificationLink?.dataset.webWeeklyCheckIn === "") {
        event.preventDefault();
        const id = notificationLink.dataset.webNotificationOpen;
        if (!destroyed) openWeeklyCheckIn(() => Array.from(root.querySelectorAll("[data-web-weekly-check-in]"))
          .find(link => link.dataset.webNotificationOpen === id));
        await markRead(id, { updateInbox: true });
      } else if (fitnessGoalsSkip && !fitnessGoalsSkip.disabled) {
        event.preventDefault();
        fitnessGoalsSkip.disabled = true;
        try {
          if (await markRead(fitnessGoalsSkip.dataset.webFitnessGoalsSkip, { updateInbox: true })) {
            Array.from(root.querySelectorAll("[data-web-notification-open]"))
              .find(link => link.dataset.webNotificationOpen === fitnessGoalsSkip.dataset.webFitnessGoalsSkip)?.focus();
          } else {
            setStatus("Could not skip this reminder. Try again.", "error");
          }
        } catch (_) {
          setStatus("Could not skip this reminder. Try again.", "error");
        } finally {
          fitnessGoalsSkip.disabled = false;
        }
      } else if (likeButton) {
        event.preventDefault();
        await toggleActivityLike(likeButton);
      } else if (enableButton) {
        event.preventDefault();
        toggleAlerts();
      } else if (testButton) {
        event.preventDefault();
        sendTest();
      } else if (markAllButton) {
        event.preventDefault();
        await markAllRead();
      } else if (opensWorkout && typeof options.openCoachWorkoutLogs === "function") {
        event.preventDefault();
        options.openCoachWorkoutLogs(workoutLink.dataset.webCoachWorkoutEmail);
        if (notificationLink) await markRead(notificationLink.dataset.webNotificationOpen, { updateInbox: true });
      } else if (notificationLink) {
        if (!modifiedClick && (event.button === 0 || event.button === undefined)) {
          event.preventDefault();
          await markRead(notificationLink.dataset.webNotificationOpen);
          global.location.assign(safeActionUrl(notificationLink.getAttribute("href"), role));
        } else {
          await markRead(notificationLink.dataset.webNotificationOpen);
        }
      }
    }

    function handleChange(event) {
      const input = event.target.closest("[data-web-notification-preference]");
      if (input) {
        updatePreference(input);
      }
    }

    async function refresh() {
      if (!initialized || destroyed) {
        return false;
      }
      if (!refreshPromise) {
        refreshPromise = (async () => {
          try {
            await ensurePreferences();
            if (destroyed) return false;
            let connectionError = false;
            try {
              subscription = pushSupport().supported && global.Notification.permission === "granted"
                ? await currentSubscription()
                : null;
              if (destroyed) return false;
              if (!subscription) {
                await restoreAlertsByDefault();
              }
              if (subscription && preferences?.push_enabled !== false) {
                await storeSubscription(subscription);
              }
            } catch (error) {
              connectionError = true;
            }
            renderPreferences();
            renderEnableState();
            // Inbox availability must not prevent restoring this device's alerts.
            await loadInbox();
            if (connectionError) {
              setSettingsStatus("Could not reconnect background alerts. Reopen GRUNTR or try again in Settings.", "error");
            }
            return !connectionError;
          } catch (error) {
            const expired = global.FWB_AUTH_SESSION?.requiresLogin(error);
            if (element("[data-web-notification-settings-status]")) {
              setStatus(expired ? "Your sign-in has expired. Sign in again to see activity." : "Could not load recent activity. Please try again.", "error");
            }
            setSettingsStatus(expired
              ? "Your sign-in has expired. Sign in again to reconnect notifications."
              : subscription && preferences?.push_enabled !== false
              ? "Alerts are on, but recent updates could not load. Please try again soon."
              : "Notifications are being connected. Please try again soon.", "error");
            return false;
          }
        })();
      }
      const pendingRefresh = refreshPromise;
      try {
        return await pendingRefresh;
      } finally {
        if (refreshPromise === pendingRefresh) {
          refreshPromise = null;
        }
      }
    }

    function handleResume() {
      if (global.document?.visibilityState === "hidden" || global.Notification?.permission !== "granted") return;
      return refresh();
    }

    async function init() {
      if (initialized || !root || !supabaseClient || !user?.id) {
        return false;
      }
      initialized = true;
      root.hidden = false;
      root.addEventListener("click", handleClick);
      root.addEventListener("change", handleChange);
      global.document?.addEventListener?.("visibilitychange", handleResume);
      global.addEventListener?.("focus", handleResume);
      setBusy(true);
      setSettingsStatus("Loading notification settings…");
      const loaded = await refresh();
      setBusy(false);
      renderEnableState();
      if (!loaded) {
        return false;
      }
      const support = pushSupport();
      if (!support.supported || global.Notification.permission === "denied") {
        setSettingsStatus(permissionHelp());
      } else {
        setSettingsStatus(subscription && preferences?.push_enabled !== false
          ? "Alerts are on for this device."
          : "Enable alerts when you’re ready.");
      }
      return true;
    }

    async function prepareForSignOut() {
      if (!supabaseClient || !user?.id || !pushSupport().supported) {
        return;
      }
      try {
        const existing = subscription || await currentSubscription();
        if (existing) {
          await deactivateSubscription(existing);
        }
      } catch (error) {
        // Signing out must continue even if this device is already unsubscribed.
      }
    }

    function destroy() {
      destroyed = true;
      root?.removeEventListener("click", handleClick);
      root?.removeEventListener("change", handleChange);
      global.document?.removeEventListener?.("visibilitychange", handleResume);
      global.removeEventListener?.("focus", handleResume);
    }

    return {
      init,
      refresh,
      setWeeklyReminder(row) {
        if (destroyed || role !== "client") return;
        localWeeklyReminder = row;
        renderInbox(inboxRows);
      },
      setCoachWorkouts(workouts) {
        if (destroyed || role !== "coach") return;
        coachWorkouts = workouts;
        renderInbox(inboxRows);
      },
      prepareForSignOut,
      destroy
    };
  }

  global.FWBWebNotifications = Object.freeze({
    createController,
    pushSupport,
    safeActionUrl,
    base64UrlToUint8Array
  });
})(window);
