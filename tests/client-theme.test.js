const assert = require("node:assert/strict");
const fs = require("node:fs");
const test = require("node:test");
const vm = require("node:vm");

const source = fs.readFileSync(require.resolve("../js/client-theme.js"), "utf8");

function appearance({ choice = null, light = true, blocked = false } = {}) {
  const documentElement = { dataset: {}, style: {} };
  const meta = { content: "", dataset: {} };
  const inputs = ["light", "dark", "system"].map(value => ({
    value, checked: false, addEventListener(_, callback) { this.change = callback; }
  }));
  const media = { matches: light, addEventListener(_, callback) { this.change = callback; } };
  const logo = {
    src: "dark.png", dataset: { lightIcon: "light.png", darkIcon: "dark.png" },
    getAttribute(name) { return this[name]; }
  };
  const storage = {
    getItem() { if (blocked) throw Error("Storage unavailable"); return choice; },
    setItem(_, value) { if (blocked) throw Error("Storage unavailable"); choice = value; }
  };
  const document = {
    documentElement, querySelector: selector => selector.startsWith("meta") ? meta : null,
    querySelectorAll: selector => selector.startsWith("img") ? [logo] : inputs,
    addEventListener(_, ready) { ready(); }
  };
  vm.runInNewContext(source, { document, window: { localStorage: storage, matchMedia: () => media } });
  return {
    selected: () => inputs.find(input => input.checked)?.value,
    theme: () => documentElement.dataset.clientTheme,
    tint: () => meta.content,
    logo: () => logo.src,
    saved: () => choice,
    setDeviceMode(next) { media.matches = next === "light"; media.change(); },
    select(value) {
      const input = inputs.find(item => item.value === value);
      input.checked = true;
      input.change();
    }
  };
}

test("a fresh install selects System and follows the device appearance and logo", () => {
  const browser = appearance();
  assert.equal(browser.selected(), "system");
  assert.equal(browser.saved(), null);
  assert.equal(browser.theme(), "light");
  assert.equal(browser.tint(), "#f4f5ef");
  assert.equal(browser.logo(), "light.png");
  browser.setDeviceMode("dark");
  assert.equal(browser.theme(), "dark");
  assert.equal(browser.tint(), "#19191b");
  assert.equal(browser.logo(), "dark.png");
  assert.equal(appearance({ light: false }).theme(), "dark");
  assert.equal(appearance({ choice: "unknown" }).selected(), "system");
});

test("Light and Dark remain selected until the user returns to System", () => {
  for (const choice of ["light", "dark"]) {
    const browser = appearance({ choice });
    const opposite = choice === "light" ? "dark" : "light";
    browser.setDeviceMode(opposite);
    assert.equal(browser.selected(), choice);
    assert.equal(browser.theme(), choice);
    browser.select("system");
    assert.equal(browser.saved(), "system");
    assert.equal(browser.theme(), opposite);
  }
});

test("the current visit respects a manual override if browser storage is unavailable", () => {
  const browser = appearance({ blocked: true });
  assert.equal(browser.selected(), "system");
  browser.select("dark");
  browser.setDeviceMode("light");
  assert.equal(browser.selected(), "dark");
  assert.equal(browser.theme(), "dark");
});
