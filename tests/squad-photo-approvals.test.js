const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { approvedPhotoPaths } = require('../js/client-community-social.js');

const read = (file) => fs.readFileSync(path.join(__dirname, '..', file), 'utf8');
const migration = read('supabase/migrations/20261215193000_squad_photo_approvals.sql');

test('Squad photos come from community_avatar_paths, which already holds back unapproved ones', async () => {
  const noRpc = { rpc: async () => { throw new Error('no extra approval call expected'); } };
  const approved = await approvedPhotoPaths(noRpc, ['a/1.jpg', 'b/2.jpg', null]);
  assert.deepEqual([...approved], ['a/1.jpg', 'b/2.jpg']);
});

test('migration is additive, keeps existing photos approved and limits review to the coach', () => {
  assert.doesNotMatch(migration, /community_save_avatar_profile|community_avatar_paths|drop table|delete from/i);
  assert.match(migration, /insert into community_private\.squad_photo_reviews[\s\S]*'approved'[\s\S]*bucket_id = 'community-avatars'/);
  for (const name of ['squad_list_pending_photo_reviews', 'squad_review_photo']) {
    const body = migration.slice(migration.indexOf(`function public.${name}`));
    assert.match(body.slice(0, 600), /spotter_private\.can_review_photos\(\)[\s\S]*errcode = '42501'/);
  }
  assert.match(migration, /split_part\(p_path, '\/', 1\) <> member::text/);
  assert.match(migration, /from public, anon;\s*grant execute[\s\S]*to authenticated;/);
});

test('Photo approvals page has a Squad queue and a Spotter queue', () => {
  const html = read('gruntr-admin.html');
  assert.match(html, /data-photo-source="squad"[\s\S]*Squad photos[\s\S]*data-photo-source="spotter"[\s\S]*Spotter photos/);
  assert.match(html, /Accounts don’t need approval/);

  const calls = [];
  const element = () => ({ hidden: false, disabled: false, textContent: '', dataset: {}, children: [],
    addEventListener() {}, querySelector: () => element(), setAttribute() {}, removeAttribute() {},
    append() {}, insertBefore() {}, contains: () => false, close() {}, focus() {} });
  const window = { addEventListener() {}, removeEventListener() {} };
  const context = { window, document: { querySelectorAll: () => [], createElement: element, activeElement: null },
    Intl, Array, Object, Set, Map, Date, Number, Promise };
  vm.runInNewContext(read('js/coach-spotter-approvals.js'), context);
  const client = {
    auth: { onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }) },
    rpc: async (name, args) => { calls.push([name, args]); return { data: name.endsWith('can_review_photos') ? true : [], error: null }; }
  };
  const queue = window.FWBSpotterApprovals.create({ root: element(), client, userId: 'owner', source: 'squad' });
  return queue.checkAccess().then(async () => {
    queue.setActive(true);
    await new Promise((resolve) => setImmediate(resolve));
    assert.deepEqual(calls.map(([name]) => name), ['spotter_can_review_photos', 'gruntr_admin_list_squad_photo_reviews']);
    queue.destroy();
  });
});
