(() => {
  "use strict";

  const address = document.querySelector("#gruntr-ai-connector-url");
  const copy = document.querySelector("#gruntr-ai-copy-url");
  const status = document.querySelector("#gruntr-ai-copy-status");
  if (!address || !copy || !status) return;

  copy.hidden = false;
  copy.addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText(address.value);
      status.textContent = "Server URL copied.";
    } catch {
      address.focus();
      address.select();
      status.textContent = "Select and copy the server URL.";
    }
  });
})();
