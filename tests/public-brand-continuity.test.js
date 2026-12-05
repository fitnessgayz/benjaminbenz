const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const root = path.resolve(__dirname, "..");
const read = (name) => fs.readFileSync(path.join(root, name), "utf8");

const homepage = read("index.html");
const services = read("personal-training.html");
const questionnaire = read("questionnaire.html");
const interest = read("app-interest.html");
const privateInterest = read("fwb-ios-invite-d00108bdaab031f8.html");
const publicStyles = read("css/public-brand.css");
const support = read("fwb-training-support.html");
const privacy = read("fwb-training-privacy.html");
const assistantTerms = read("ai-coach-terms.html");
const publicConversionPages = [homepage, questionnaire, interest, privateInterest];

test("leads with personal training and links GRUNTR from the public navigation", () => {
  assert.match(homepage, /<h1 id="services-title">Coaching built<br>around <em>you\.<\/em><\/h1>/);
  assert.match(homepage, /href="https:\/\/gruntr\.app\/">GRUNTR/);
  assert.match(questionnaire, /href="https:\/\/gruntr\.app\/">GRUNTR/);
});

test("keeps the training options and questionnaire on the homepage", () => {
  for (const service of ["Personal Training", "Online Coaching", "Hybrid Coaching"]) assert.match(homepage, new RegExp(service));
  assert.match(homepage, /href="questionnaire\.html">Fitness questionnaire/);
  assert.doesNotMatch(homepage, /id="home-login-form"|Keep me signed in|href="coach-login\.html"/);
  assert.match(homepage, /SAN FRANCISCO \+ ONLINE COACHING/);
  assert.match(services, /rel="canonical" href="https:\/\/benjaminbenz\.com\/"/);
});

test("uses the anatomy artwork and complete sharing metadata", () => {
  assert.match(homepage, /images\/home\/anatomy\/curl\.png/);
  assert.match(homepage, /rel="canonical" href="https:\/\/benjaminbenz\.com\/"/);
  assert.match(homepage, /property="og:title" content="Fitness with Benjamin \| Personal Training"/);
  assert.match(homepage, /name="twitter:card" content="summary_large_image"/);
});

test("removes DTF language from public conversion pages", () => {
  for (const page of publicConversionPages) {
    assert.doesNotMatch(page, /\bDTF\b|Dedicated To Fitness/i);
  }
});

test("keeps the questionnaire field contract while using clear commitment language", () => {
  assert.match(questionnaire, /how ready are you to make consistent changes to your training\?/i);
  assert.match(questionnaire, /name="commitment_level" min="1" max="5"/);
});

test("sets expectations and privacy context before the public questionnaire", () => {
  const formIndex = questionnaire.indexOf('<form class="questionnaire-form"');
  const expectationsIndex = questionnaire.indexOf('class="public-form-intro"');
  const privacyIndex = questionnaire.indexOf('id="questionnaire-privacy-note"');

  assert.ok(expectationsIndex >= 0 && expectationsIndex < formIndex);
  assert.ok(privacyIndex >= 0 && privacyIndex < formIndex);
  assert.match(questionnaire, /Your information is reviewed privately—not scored by an automated system/);
  assert.match(questionnaire, /aria-describedby="questionnaire-privacy-note"/);
  assert.match(questionnaire, /Send questionnaire to Benjamin/);
});

test("uses the appropriate site brand on public client pages", () => {
  const appIcons = path.join(root, "images/gruntr/wave-barbell-dark");
  assert.deepEqual(fs.readFileSync(path.join(root, "apple-touch-icon.png")), fs.readFileSync(path.join(appIcons, "icon-180.png")));
  for (const [file, size] of [
    ["apple-touch-icon-120x120.png", 120],
    ["apple-touch-icon-152x152.png", 152],
    ["apple-touch-icon-167x167.png", 167],
    ["apple-touch-icon-180x180.png", 180],
    ["apple-touch-icon-precomposed.png", 180],
  ]) {
    const icon = fs.readFileSync(path.join(root, file));
    assert.equal(icon.readUInt32BE(16), size);
    assert.equal(icon.readUInt32BE(20), size);
    if (size === 180) assert.deepEqual(icon, fs.readFileSync(path.join(appIcons, "icon-180.png")));
  }
  const favicon = fs.readFileSync(path.join(root, "favicon.ico"));
  for (const size of [16, 32]) {
    assert.ok(favicon.includes(fs.readFileSync(path.join(appIcons, `icon-${size}.png`))));
  }
  for (const page of [homepage, questionnaire]) {
    assert.match(page, /aria-label="Fitness with Benjamin home"><img src="\/fwb-home-icon-192\.png\?v=fwb-charcoal-1" alt=""[^>]*><b>Fitness with Benjamin<\/b><\/a>/);
    assert.match(page, /rel="apple-touch-icon" sizes="180x180" href="\/fwb-home-icon-180\.png\?v=fwb-charcoal-1"/);
    assert.match(page, /name="theme-color" content="#15171b"/);
  }
  for (const page of [interest, privateInterest, read("app-preview.html")]) {
    assert.match(page, /aria-label="GRUNTR home"><img src="\/images\/gruntr\/wave-barbell-dark\/icon-192\.png\?v=wave-barbell-1" alt=""[^>]*><b>GRUNTR<\/b><\/a>/);
    assert.match(page, /rel="icon" type="image\/png" sizes="32x32" href="\/images\/gruntr\/wave-barbell-dark\/icon-32\.png\?v=wave-barbell-1"/);
    assert.match(page, /rel="apple-touch-icon" sizes="180x180" href="\/images\/gruntr\/wave-barbell-dark\/icon-180\.png\?v=wave-barbell-1"/);
  }
  for (const page of [interest, privateInterest]) {
    assert.match(page, /GRUNTR app interest list/);
    assert.match(page, /GRUNTR brings your workouts, progress, and connection with Benjamin together/);
    assert.doesNotMatch(page, /Android coming soon|iOS only|available now/i);
  }
});

test("makes support and privacy visible on public conversion pages", () => {
  for (const page of publicConversionPages) {
    assert.match(page, /fwb-training-support\.html/);
    assert.match(page, /fwb-training-privacy\.html/);
  }
});

test("keeps public styling isolated and based on canonical tokens", () => {
  for (const page of [questionnaire, interest]) {
    assert.match(page, /css\/public-brand\.css\?v=public-nav-3/);
    assert.match(page, /public-page/);
  }
  assert.match(homepage, /css\/homepage-login-first\.css\?v=3/);
  assert.match(homepage, /public-page/);

  assert.match(publicStyles, /\.public-page \{/);
  assert.doesNotMatch(publicStyles, /(?:^|\n)\s*(?:body|:root|\.dashboard-page|\.coach-admin-page)\s*\{/);
  for (const token of ["--brand-primary", "--brand-primary-hover", "--brand-primary-ink", "--ink-deep", "--canvas", "--surface", "--text-muted", "--border", "--focus"]) {
    assert.match(publicStyles, new RegExp(`var\\(${token}\\)`));
  }
});

test("uses shared surface roles for proof and coaching offers", () => {
  assert.match(publicStyles, /\.homepage\.public-page \.review-card\s*\{[^}]*background:\s*var\(--surface\)/s);
  assert.match(publicStyles, /\.homepage\.public-page \.review-card span\s*\{[^}]*background:\s*var\(--brand-primary\)/s);
  assert.match(publicStyles, /\.homepage\.public-page \.coaching-option-card-featured\s*\{[^}]*background:\s*var\(--surface-soft\)/s);
  assert.match(publicStyles, /box-shadow:\s*inset 0 5px 0 var\(--brand-primary\)/);
});

test("uses a dark translucent primary dock with a neon selected state", () => {
  assert.match(publicStyles, /:root body\.homepage\.public-page \.home-tabs\s*\{[^}]*background:\s*rgb\(11 24 17 \/ 94%\)/s);
  assert.match(publicStyles, /backdrop-filter:\s*blur\(28px\) saturate\(135%\)/);
  assert.match(publicStyles, /:root body\.homepage\.public-page \.home-tab\s*\{[^}]*color:\s*var\(--ink\)[^}]*background:\s*transparent/s);
  assert.match(publicStyles, /:root body\.homepage\.public-page \.home-tab\.is-active\s*\{[^}]*background:\s*var\(--brand-primary\)/s);
});

test("keeps the master identity and legal navigation on public support and policy pages", () => {
  for (const page of [support, privacy, assistantTerms]) {
    assert.match(page, /Fitness with Benjamin/);
    assert.match(page, /<footer>/);
  }
  assert.match(support, /fwb-training-privacy\.html/);
  assert.match(privacy, /fwb-training-support\.html/);
  assert.match(assistantTerms, /ai-coach-support\.html/);
  assert.match(assistantTerms, /ai-coach-privacy\.html/);
});
