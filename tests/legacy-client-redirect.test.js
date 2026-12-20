const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { test } = require('node:test');

for (const page of ['client-login', 'client-dashboard']) {
  test(`${page} routes existing links to GRUNTR`, () => {
    const html = readFileSync(`${__dirname}/../${page}.html`, 'utf8');
    assert.match(html, new RegExp(`https://gruntr\\.app/${page}\\.html`));
    assert.match(html, /location\.replace\([^;]+\+ location\.search \+ location\.hash\)/);
    assert.doesNotMatch(html, /<form\b|supabase/i);
    assert.match(html, /noindex, nofollow/);
  });
}
