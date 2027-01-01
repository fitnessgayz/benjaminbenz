// Shows which apps can read this member's GRUNTR account, with a way to stop each one.
(() => {
  "use strict";
  const list = document.getElementById("apps");
  const status = document.getElementById("status");
  const { url, anonKey } = window.FWB_SUPABASE_CONFIG;
  const { auth } = window.supabase.createClient(url, anonKey, { auth: {
    storage: window.FWB_AUTH_SESSION.storage, persistSession: true, autoRefreshToken: true, detectSessionInUrl: false
  }});

  async function load(message = "") {
    const { data: account, error: accountError } = await auth.getUser();
    if (accountError || !account?.user) {
      if (accountError && !window.FWB_AUTH_SESSION.requiresLogin(accountError)) throw accountError;
      return location.replace("/client-login");
    }
    const { data: grants, error } = await auth.oauth.listGrants();
    if (error) throw error;
    list.replaceChildren(...(grants || []).map(row));
    status.textContent = message || (grants?.length ? "These apps can read your GRUNTR workouts." : "Nothing is connected.");
  }

  function row(grant) {
    const name = grant.client?.name || "Unnamed app";
    const item = document.createElement("li");
    const text = document.createElement("div");
    const title = document.createElement("h2");
    const since = document.createElement("p");
    const button = document.createElement("button");
    title.textContent = name;
    since.className = "quiet";
    since.textContent = `Connected ${new Date(grant.granted_at).toLocaleDateString(undefined, { dateStyle: "medium" })}`;
    button.type = "button";
    button.textContent = "Disconnect";
    button.setAttribute("aria-label", `Disconnect ${name}`);
    button.addEventListener("click", async () => {
      button.disabled = true;
      try {
        const { error } = await auth.oauth.revokeGrant({ clientId: grant.client.id });
        if (error) throw error;
      } catch {
        button.disabled = false;
        status.textContent = `Couldn't disconnect ${name}. Try again.`;
        return;
      }
      item.remove();
      load(`Done. ${name} can't read your workouts any more.`).catch(() => { status.textContent = `Done. ${name} is disconnected.`; });
    });
    text.append(title, since);
    item.append(text, button);
    return item;
  }

  load().catch(() => { status.textContent = "Couldn't load your connected apps. Check your internet and reload this page."; });
})();
