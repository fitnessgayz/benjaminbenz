// Someone who had to sign in while connecting Claude or ChatGPT lands on the
// dashboard afterwards. Send them back to the question they were answering.
// Only an id saved by /connect-app in this tab is used, never the URL.
(() => {
  "use strict";
  const key = "gruntr.connect.pending";
  try {
    const pending = JSON.parse(sessionStorage.getItem(key) || "null");
    sessionStorage.removeItem(key);
    if (pending && /^[A-Za-z0-9_-]{1,200}$/.test(pending.id) && Date.now() - pending.started < 600000) {
      location.replace("/connect-app?authorization_id=" + encodeURIComponent(pending.id));
    }
  } catch { /* Without storage they can start again from Claude or ChatGPT. */ }
})();
