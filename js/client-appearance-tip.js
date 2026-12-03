/* One-time, opt-in appearance discovery on signed-in client Home. */
(function (root) {
"use strict";
function createAppearanceTip(options) {
  const key = "gruntr-appearance-tip-v1";
  let counted = false, shown = null, closed = false;
  function read() {
    try {
      const state = JSON.parse(options.storage.getItem(key) || "null");
      return { visits: Number.isSafeInteger(state?.visits) && state.visits >= 0 ? Math.min(state.visits, 3) : 0, light: state?.light === true, dark: state?.dark === true };
    } catch (_) { return null; }
  }
  function save(state) {
    try { options.storage.setItem(key, JSON.stringify(state)); return true; }
    catch (_) { return false; }
  }
  function dismiss() {
    if (!shown) return;
    shown = null;
    closed = true;
    options.hide();
  }
  function sync() {
    if (!options.canShow() || options.isWorkoutActive()) { dismiss(); return; }
    if (shown && options.getTheme() !== shown.from) dismiss();
    if (closed || shown) return;
    let state = read();
    if (!state) return;
    if (!counted) {
      state.visits = Math.min(state.visits + 1, 3);
      if (!save(state)) return;
      counted = true;
    }
    const from = options.getTheme();
    const target = from === "light" ? "dark" : from === "dark" ? "light" : null;
    if (state.visits < 3 || !target || state[target] || !options.canSwitch(target)) return;
    state[target] = true;
    if (!save(state)) return;
    shown = { from, target };
    options.render(target, () => {
      if (!shown || !options.canShow() || options.isWorkoutActive() || options.getTheme() !== from) { dismiss(); return; }
      dismiss();
      options.applyTheme(target);
    }, dismiss);
  }
  return { sync };
}
function mountAppearanceTip(root) {
  const page = root.document;
  const content = page.getElementById("dashboard-content");
  const home = page.querySelector('[data-client-dashboard-panel="home"]');
  const intro = home?.querySelector(".client-home-intro");
  if (!content || !home || !intro) return;
  let storage;
  try { storage = root.localStorage; } catch (_) { return; }
  const preview = page.getElementById("coach-preview-toolbar");
  const activeNote = home.querySelector("[data-home-workout-active-note]");
  let banner = null;
  function themeInput(mode) { return page.querySelector(`input[name="client-theme"][value="${mode}"]`); }
  const controller = createAppearanceTip({
    storage,
    canShow: () => !content.hidden && !home.hidden && !page.hidden && !page.body.classList.contains("is-loading") && (!preview || preview.hidden),
    isWorkoutActive: () => {
      try { return typeof workoutElapsedTimerState === "undefined" || !!workoutElapsedTimerState || !!(activeNote && !activeNote.hidden); }
      catch (_) { return true; }
    },
    getTheme: () => page.documentElement.dataset.clientTheme,
    canSwitch: mode => !!themeInput(mode),
    applyTheme: mode => themeInput(mode)?.click(),
    hide: () => { banner?.remove(); banner = null; },
    render: (target, accept, dismiss) => {
      const dark = target === "dark";
      const title = dark ? "Come to the dark side." : "Lighten things up.";
      const message = dark ? "Give your workouts a different look with Dark Mode." : "Give your workouts a fresh look with Light Mode.";
      const action = dark ? "Try Dark Mode" : "Try Light Mode";
      const path = dark ? '<path d="M20.9 13.35A9 9 0 0 1 10.65 3.1 9 9 0 1 0 20.9 13.35Z"/>' : '<circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5"/>';
      banner = page.createElement("aside");
      banner.className = "client-appearance-tip";
      banner.setAttribute("aria-labelledby", "client-appearance-tip-title");
      banner.innerHTML = `<div class="client-appearance-tip-top"><svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" aria-hidden="true">${path}</svg><button type="button" data-appearance-tip-dismiss aria-label="Dismiss appearance tip">×</button></div><strong id="client-appearance-tip-title">${title}</strong><p>${message}</p><div class="client-appearance-tip-actions"><button type="button" data-appearance-tip-accept>${action}</button><button type="button" data-appearance-tip-dismiss>Maybe later</button></div>`;
      banner.addEventListener("click", event => {
        if (event.target.closest("[data-appearance-tip-accept]")) accept();
        else if (event.target.closest("[data-appearance-tip-dismiss]")) dismiss();
      });
      intro.after(banner);
    }
  });
  const observer = new root.MutationObserver(controller.sync);
  for (const node of [content, home, preview, activeNote].filter(Boolean)) observer.observe(node, { attributes: true, attributeFilter: ["hidden"] });
  observer.observe(page.body, { attributes: true, attributeFilter: ["class"] });
  observer.observe(page.documentElement, { attributes: true, attributeFilter: ["data-client-theme"] });
  page.addEventListener("visibilitychange", controller.sync);
  root.addEventListener("pageshow", controller.sync);
  root.addEventListener("focus", controller.sync);
  controller.sync();
}
if (typeof module !== "undefined" && module.exports) module.exports = { createAppearanceTip };
if (root?.document) {
  if (root.document.readyState === "loading") root.document.addEventListener("DOMContentLoaded", () => mountAppearanceTip(root), { once: true });
  else mountAppearanceTip(root);
}
})(typeof window === "undefined" ? null : window);
