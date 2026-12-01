(() => {
  const key = "fwb-client-theme";
  const choices = new Set(["light", "dark", "system"]);
  const systemTheme = window.matchMedia?.("(prefers-color-scheme: light)");
  let choice = savedChoice();

  function savedChoice() {
    try {
      const value = window.localStorage.getItem(key);
      return choices.has(value) ? value : "system";
    } catch (_) {
      return "system";
    }
  }

  function applyTheme() {
    const resolved = choice === "system" ? (systemTheme?.matches ? "light" : "dark") : choice;
    document.documentElement.dataset.clientTheme = resolved;
    document.documentElement.style.colorScheme = resolved;
    const meta = document.querySelector('meta[name="theme-color"]');
    if (meta) meta.content = resolved === "light" ? (meta.dataset.lightThemeColor || "#f4f5ef") : "#19191b";
    for (const logo of document.querySelectorAll("img[data-light-icon][data-dark-icon]")) {
      const source = resolved === "light" ? logo.dataset.lightIcon : logo.dataset.darkIcon;
      if (logo.getAttribute("src") !== source) logo.src = source;
    }
    document.querySelectorAll('input[name="client-theme"]').forEach((input) => {
      input.checked = input.value === choice;
    });
    const toggle = document.querySelector("[data-client-home-theme-toggle]");
    if (toggle) {
      const dark = resolved === "dark";
      toggle.setAttribute("aria-label", dark ? "Switch to light mode" : "Switch to dark mode");
      toggle.querySelector("[data-client-theme-sun]").toggleAttribute("hidden", !dark);
      toggle.querySelector("[data-client-theme-moon]").toggleAttribute("hidden", dark);
    }
  }

  function setChoice(value) {
    choice = value;
    try { window.localStorage.setItem(key, choice); } catch (_) { /* Keep this visit's choice. */ }
    applyTheme();
  }

  applyTheme();
  systemTheme?.addEventListener?.("change", () => {
    if (choice === "system") applyTheme();
  });

  document.addEventListener("DOMContentLoaded", () => {
    applyTheme();
    document.querySelector("[data-client-home-theme-toggle]")?.addEventListener("click", () => {
      setChoice(document.documentElement.dataset.clientTheme === "dark" ? "light" : "dark");
    });
    document.querySelectorAll('input[name="client-theme"]').forEach((input) => {
      input.addEventListener("change", () => {
        if (!input.checked || !choices.has(input.value)) return;
        setChoice(input.value);
      });
    });
  });
})();
