// The page where a member says yes or no to Claude or ChatGPT.
(() => {
  "use strict";
  const $ = id => document.getElementById(id);
  const say = text => { $("status").textContent = text; };
  const expired = "This request is no longer valid. Go back to Claude or ChatGPT and connect GRUNTR again.";
  if (window.top !== window) return say("Open this page in its own tab.");
  const id = new URLSearchParams(location.search).get("authorization_id");
  if (!id || !/^[A-Za-z0-9_-]{1,200}$/.test(id)) return say(expired);

  const { url, anonKey } = window.FWB_SUPABASE_CONFIG;
  const client = window.supabase.createClient(url, anonKey, { auth: {
    storage: window.FWB_AUTH_SESSION.storage, persistSession: true, autoRefreshToken: true, detectSessionInUrl: false
  }});
  const { auth } = client;
  const hosts = { "claude.ai": "Claude", "chatgpt.com": "ChatGPT" };
  const companies = { Claude: "Anthropic", ChatGPT: "OpenAI" };
  // What each kind of connection may do. "gruntr" and "coach" are the older
  // connections for coaching clients.
  const kinds = {
    member: {
      can: ["Your sets, reps, weights and dates", "Your routines and program", "Your name and hidden email"],
      never: ["Body weight, sleep or health data", "Photos, notes or gym names", "Messages, Squad or Spotter"],
      note: app => `It can only look. It can't change your log. What it reads goes to ${companies[app]}, under your settings there.`
    },
    gruntr: {
      can: ["See your workout history, training program and recent training check-ins",
        "Save sets and completed workouts to your Logs when you ask", "Prepare routine previews for your approval in GRUNTR"],
      note: app => `${app} provides exercise guidance. Contact your coach for coaching or emergency services for urgent help.`
    },
    coach: {
      can: ["See your coaching profile, active program and progress",
        "Save check-ins or progress notes only when you ask", "Queue a message for Benjamin only when you ask"],
      note: () => "FWB Training Assistant is not Benjamin, FWB Coach, medical care, or an emergency service."
    }
  };
  kinds.unnamed = kinds.coach;

  const hideEmail = email => String(email || "").replace(/^(.).*(@.*)$/, "$1***$2");
  const fill = (list, items) => list.replaceChildren(...items.map(text => {
    const item = document.createElement("li");
    item.textContent = text;
    return item;
  }));

  async function start() {
    const { data: account, error: accountError } = await auth.getUser();
    if (accountError || !account?.user) {
      if (accountError && !window.FWB_AUTH_SESSION.requiresLogin(accountError)) throw accountError;
      try { sessionStorage.setItem("gruntr.connect.pending", JSON.stringify({ id, started: Date.now() })); } catch { /* They sign in, then start again. */ }
      return location.replace("/client-login");
    }
    const { data, error } = await auth.oauth.getAuthorizationDetails(id);
    if (error || !data) return say(expired);
    // Already connected earlier: nothing new to ask.
    if (!("authorization_id" in data) && data.redirect_url) return location.replace(data.redirect_url);

    const { data: trust, error: trustError } = await client.rpc("oauth_authorization_trust", { p_authorization_id: data.authorization_id });
    if (trustError || !trust) return say("Couldn't check which app is asking. Try connecting again.");
    // An app picks its own display name, so that name is never shown here.
    const app = trust.app === "member" ? Object.values(hosts).find(name => name === trust.app_name) : hosts[trust.redirect_host];
    const kind = Object.hasOwn(kinds, trust.app) ? kinds[trust.app] : null;
    if (!trust.trusted || !app || !kind) {
      $("title").textContent = "Unknown app blocked";
      say("GRUNTR only connects to Claude and ChatGPT. If you didn't start this, close this page. Nothing was shared.");
      return;
    }
    document.title = $("title").textContent = `Connect GRUNTR to ${app}?`;
    $("account").textContent = `Signed in as ${hideEmail(account.user.email)}`;
    $("can-title").textContent = `${app} can`;
    if (trust.app === "member") $("can-title").textContent += " see";
    fill($("can"), kind.can);
    fill($("never"), kind.never || []);
    $("never-box").hidden = !kind.never;
    $("fine-print").textContent = kind.note(app);
    $("details").hidden = $("actions").hidden = false;
    say("");
    const decide = async approve => {
      $("approve").disabled = $("deny").disabled = true;
      say(approve ? "Connecting…" : "Cancelling…");
      try {
        const answer = approve
          ? await auth.oauth.approveAuthorization(id, { skipBrowserRedirect: true })
          : await auth.oauth.denyAuthorization(id, { skipBrowserRedirect: true });
        if (answer.error || !answer.data?.redirect_url) throw new Error();
        location.replace(answer.data.redirect_url);
      } catch {
        $("approve").disabled = $("deny").disabled = false;
        say("That didn't go through. Try again.");
      }
    };
    $("approve").addEventListener("click", () => void decide(true));
    $("deny").addEventListener("click", () => void decide(false));
  }
  start().catch(() => say("Couldn't reach GRUNTR. Check your internet and reload this page."));
})();
