const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const root = path.resolve(__dirname, "..");
const homepage = fs.readFileSync(path.join(root, "index.html"), "utf8");
const services = fs.readFileSync(path.join(root, "personal-training.html"), "utf8");
const styles = fs.readFileSync(path.join(root, "css/homepage-login-first.css"), "utf8");
const charcoalStyles = fs.readFileSync(path.join(root, "css/fwb-public-charcoal.css"), "utf8");
const script = fs.readFileSync(path.join(root, "js/homepage-one-page.js"), "utf8");

test("puts the personal training page at the root and points app visitors to GRUNTR", () => {
  assert.match(homepage, /<main class="services-main" id="training">/);
  assert.doesNotMatch(homepage, /id="home-login-form"|supabase-config\.js/);
  assert.match(homepage, /href="https:\/\/gruntr\.app\/">GRUNTR/);
  assert.match(homepage, /href="fwb-training-privacy\.html"/);
  assert.match(homepage, /href="mailto:fwb@benjaminbenz\.com[^"]*">Email Benjamin/);
  for (const name of ["Personal Training", "Online Coaching", "Hybrid Coaching"]) {
    assert.ok(homepage.includes(name));
  }
  assert.match(styles, /@media \(max-width: 850px\)/);
});

test("uses the charcoal palette and places artwork behind the training content", () => {
  assert.match(charcoalStyles, /--canvas: #15171b;/);
  assert.match(charcoalStyles, /--brand-primary: #37a6ff;/);
  assert.match(styles, /\.artwork \{[^}]*opacity: \.25;/);
  assert.match(homepage, /aria-label="Fitness with Benjamin home"><img src="\/fwb-home-icon-192\.png\?v=fwb-charcoal-1" alt=""[^>]*><b>Fitness with Benjamin<\/b><\/a>/);
  assert.match(homepage, /theme-color" content="#15171b"/);
});

test("ships every rotating anatomy image referenced by the homepage", () => {
  const names = [...script.matchAll(/^    "([\w-]+\.png)"/gm)].map(match => match[1]);
  assert.equal(names.length, 13);
  for (const name of names) {
    assert.ok(fs.existsSync(path.join(root, "images/home/anatomy", name)), `${name} is missing`);
  }
});

test("preserves campaign links and anchors when the old personal training URL opens", () => {
  const redirectScript = services.match(/<script>([\s\S]*?)<\/script>/)[1];
  const navigation = [];
  const window = {
    location: {
      search: "?utm_source=profile",
      hash: "#start",
      replace(url) { navigation.push(url); }
    }
  };
  vm.runInNewContext(redirectScript, { window });
  assert.deepEqual(navigation, ["/?utm_source=profile#start"]);
  assert.match(services, /http-equiv="refresh" content="0; url=\/"/);
  assert.match(services, /<a href="\/">Continue to Fitness with Benjamin personal training<\/a>/);
});
