(() => {
  const modeKey = "gruntr-coach-theme";
  const root = document.documentElement;
  const themeColor = document.querySelector('meta[name="theme-color"]');
  const toggleSelector = "[data-coach-theme-toggle]";
  const systemTheme = window.matchMedia("(prefers-color-scheme: dark)");
  let savedTheme;

  function readPreference() {
    try { return localStorage.getItem(modeKey); } catch { return null; }
  }

  function applyTheme(value) {
    const dark = value === "dark" || (value !== "light" && systemTheme.matches);
    root.dataset.coachTheme = dark ? "dark" : "light";
    themeColor?.setAttribute("content", dark ? "#15171b" : "#f4f3ee");
    for (const logo of document.querySelectorAll("img[data-light-icon][data-dark-icon]")) {
      const source = dark ? logo.dataset.darkIcon : logo.dataset.lightIcon;
      if (logo.getAttribute("src") !== source) logo.src = source;
    }
    for (const toggle of document.querySelectorAll(toggleSelector)) toggle.checked = dark;
  }

  savedTheme = readPreference();
  applyTheme(savedTheme);

  document.addEventListener("DOMContentLoaded", () => applyTheme(savedTheme));
  systemTheme.addEventListener("change", () => applyTheme(savedTheme));
  document.addEventListener("change", (event) => {
    if (!event.target.matches(toggleSelector)) return;
    savedTheme = event.target.checked ? "dark" : "light";
    applyTheme(savedTheme);
    try { localStorage.setItem(modeKey, savedTheme); } catch { /* Keep the current page usable. */ }
  });
  window.addEventListener("storage", (event) => {
    if (event.key !== modeKey && event.key !== null) return;
    savedTheme = readPreference();
    applyTheme(savedTheme);
  });
  window.addEventListener("pageshow", (event) => {
    if (!event.persisted) return;
    savedTheme = readPreference();
    applyTheme(savedTheme);
  });
})();
