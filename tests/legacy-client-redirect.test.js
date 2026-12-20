const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { test } = require('node:test');
const { runInNewContext } = require('node:vm');

const pages = [
  'client-access-request', 'client-dashboard', 'client-invite', 'client-login',
  'client-signup', 'coach-admin', 'coach-login'
];

for (const page of pages) {
  test(`${page} forwards directly to GRUNTR and keeps the original callback`, () => {
    const html = readFileSync(`${__dirname}/../${page}.html`, 'utf8');
    const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];
    const target = `https://gruntr.app/${page}.html`;
    const search = '?flow=recovery&return_to=%2Fgruntr-admin.html';
    const hash = '#access_token=fixture&type=recovery';
    const redirects = [];
    runInNewContext(script, { location: { search, hash, replace: url => redirects.push(url) } });
    assert.deepEqual(redirects, [target + search + hash]);
    assert.ok(html.includes(`href="${target}"`));
    assert.doesNotMatch(html, /<form\b|supabase/i);
    assert.match(html, /noindex, nofollow/);
    assert.match(html, /name="referrer" content="no-referrer"/);
  });
}
