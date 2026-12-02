-- Run on a disposable database after the member-invites migration.
begin;

insert into auth.users (id, email, email_confirmed_at)
values
  ('72750000-0000-4000-8000-000000000001', 'invite-member@example.invalid', now()),
  ('72750000-0000-4000-8000-000000000002', 'invite-archived@example.invalid', now()),
  ('72750000-0000-4000-8000-000000000003', 'invite-unverified@example.invalid', null),
  ('72750000-0000-4000-8000-000000000004', 'invite-second-member@example.invalid', now()),
  ('72750000-0000-4000-8000-000000000005', 'benjaminbenz.fit@gmail.com', now()),
  ('72750000-0000-4000-8000-000000000006', 'benzzzzy@gmail.com', now());

insert into public.client_programs (client_email, client_name, program_title, active, client_archived) values
  ('invite-member@example.invalid', 'Inviting member', 'GRUNTR', true, false),
  ('invite-archived@example.invalid', 'Archived member', 'GRUNTR', true, true),
  ('invite-unverified@example.invalid', 'Unverified account', 'GRUNTR', true, false),
  ('invite-second-member@example.invalid', 'Second member', 'GRUNTR', true, false),
  ('benzzzzy@gmail.com', 'Unlimited member', 'GRUNTR', true, false);
insert into public.client_access_requests (name, email) values
  ('Referred member', 'invite-recipient@example.invalid'),
  ('Public signup', 'invite-public@example.invalid');

set local role service_role;
do $$
begin
  assert not has_function_privilege('anon', 'public.issue_gruntr_member_invite(uuid,text)', 'execute');
  assert not has_function_privilege('authenticated', 'public.reserve_gruntr_member_invite(text,text,text)', 'execute');
  assert public.issue_gruntr_member_invite('72750000-0000-4000-8000-000000000002', repeat('1', 64)) = 'ineligible';
  assert public.issue_gruntr_member_invite('72750000-0000-4000-8000-000000000003', repeat('2', 64)) = 'ineligible';
  assert public.issue_gruntr_member_invite('72750000-0000-4000-8000-000000000001', repeat('a', 64)) = 'issued';
  assert public.issue_gruntr_member_invite('72750000-0000-4000-8000-000000000001', repeat('b', 64)) = 'issued';
  assert public.issue_gruntr_member_invite('72750000-0000-4000-8000-000000000001', repeat('c', 64)) = 'issued';
  assert public.issue_gruntr_member_invite('72750000-0000-4000-8000-000000000001', repeat('d', 64)) = 'issued';
  assert public.issue_gruntr_member_invite('72750000-0000-4000-8000-000000000001', repeat('e', 64)) = 'issued';
  for i in 1..5 loop
    assert public.issue_gruntr_member_invite('72750000-0000-4000-8000-000000000001',
      lpad(to_hex(i), 64, '0')) = 'issued';
  end loop;
  assert public.issue_gruntr_member_invite('72750000-0000-4000-8000-000000000001', repeat('f', 64)) = 'limit';
end;
$$;
reset role;

update gruntr_invite_private.member_invites set expires_at = now() - interval '1 minute' where link_hash = repeat('e', 64);
set local role service_role;
do $$
declare
  claim_hash text := encode(sha256(convert_to(repeat('1', 64), 'UTF8')), 'hex');
begin
  assert public.reserve_gruntr_member_invite(repeat('e', 64), 'invite-recipient@example.invalid', claim_hash) = 'invalid';
  assert public.reserve_gruntr_member_invite(repeat('f', 64), 'invite-recipient@example.invalid', claim_hash) = 'invalid';
  assert public.reserve_gruntr_member_invite(repeat('a', 64), 'invite-member@example.invalid', claim_hash) = 'existing';
  assert public.reserve_gruntr_member_invite(repeat('a', 64), 'invite-recipient@example.invalid', claim_hash) = 'reserved';
  assert public.reserve_gruntr_member_invite(repeat('a', 64), 'invite-recipient@example.invalid', repeat('2', 64)) = 'pending';
  assert public.reserve_gruntr_member_invite(repeat('a', 64), 'invite-other@example.invalid', repeat('2', 64)) = 'invalid';
  assert public.reserve_gruntr_member_invite(repeat('b', 64), 'invite-recipient@example.invalid', repeat('2', 64)) = 'pending';
end;
$$;
reset role;

do $$
begin
  begin
    insert into auth.users (id, email, raw_user_meta_data)
    values ('72750000-0000-4000-8000-000000000008', 'invite-other@example.invalid',
      jsonb_build_object('client_name', 'Wrong address', 'gruntr_member_claim', repeat('1', 64)));
    raise exception using errcode = '22000', message = 'Wrong email redeemed a reservation.';
  exception when raise_exception then null;
  end;
  assert not exists (select 1 from public.client_programs where client_email = 'invite-other@example.invalid');
end;
$$;

insert into auth.users (id, email, raw_user_meta_data)
values ('72750000-0000-4000-8000-000000000009', 'invite-recipient@example.invalid',
  jsonb_build_object('client_name', 'Referred member', 'gruntr_member_claim', repeat('1', 64)));

do $$
begin
  assert (select count(*) from public.client_programs
    where client_email = 'invite-recipient@example.invalid' and active and not client_archived
      and account_type = 'beta_tester' and membership_type = 'app_access_only'
      and session_count_total = 0 and workouts = '[]'::jsonb) = 1;
  assert (select status from public.client_access_requests where email = 'invite-recipient@example.invalid') = 'approved';
  assert (select status from public.client_access_requests where email = 'invite-public@example.invalid') = 'pending';
  assert exists (
    select 1 from public.client_notifications
    where user_id = '72750000-0000-4000-8000-000000000005' and title = 'Account request needs approval'
  );
  assert (select redeemed_by from gruntr_invite_private.member_invites where link_hash = repeat('a', 64))
    = '72750000-0000-4000-8000-000000000009'::uuid;
  assert not exists (select 1 from public.client_notifications where title = 'New GRUNTR member');
end;
$$;

-- Only verified, redeemed invites produce the informational alert.
update auth.users set email_confirmed_at = now() where email = 'invite-unverified@example.invalid';
update auth.users set email_confirmed_at = now() where email = 'invite-recipient@example.invalid';
update auth.users set email_confirmed_at = null where email = 'invite-recipient@example.invalid';
update auth.users set email_confirmed_at = now() where email = 'invite-recipient@example.invalid';

do $$
declare
  profile_id uuid;
  alert jsonb;
begin
  select id into profile_id from public.client_programs where client_email = 'invite-recipient@example.invalid';
  assert (select count(*) from public.client_notifications where title = 'New GRUNTR member') = 1;
  select to_jsonb(n) into alert
  from public.client_notifications n
  where n.title = 'New GRUNTR member' and n.user_id = '72750000-0000-4000-8000-000000000005';
  assert alert is not null;
  assert coalesce(alert->>'web_url', alert->>'action_url') = '/coach-admin.html?tab=profile&client=' || profile_id::text;
  assert coalesce(alert->>'web_dedupe_key', alert->>'dedupe_key') = 'member-invite-signup:' || profile_id::text;
  assert (alert->>'body') like '%joined with app-only access%';
  assert alert::text not like '%invite-recipient@example.invalid%';
  assert not has_function_privilege('authenticated', 'gruntr_invite_private.notify_verified_invite()', 'execute');
end;
$$;

set local role service_role;
do $$
begin
  assert public.reserve_gruntr_member_invite(repeat('a', 64), 'invite-recipient@example.invalid', repeat('3', 64)) = 'sent';
  assert public.reserve_gruntr_member_invite(repeat('a', 64), 'invite-other@example.invalid', repeat('3', 64)) = 'invalid';
  assert public.reserve_gruntr_member_invite(repeat('b', 64), 'invite-recipient@example.invalid', repeat('3', 64)) = 'existing';
end;
$$;
reset role;

-- One remaining spot for this inviter must be held during delivery.
insert into gruntr_invite_private.member_invites (link_hash, inviter_id, created_at, redeemed_at)
select 'pilot-fixture-' || i, '72750000-0000-4000-8000-000000000001', now() - interval '2 days', now()
from generate_series(1, 8) as series(i);

set local role service_role;
do $$
declare last_claim text := encode(sha256(convert_to(repeat('4', 64), 'UTF8')), 'hex');
begin
  assert public.reserve_gruntr_member_invite(repeat('b', 64), 'invite-tenth@example.invalid', last_claim) = 'reserved';
  assert public.reserve_gruntr_member_invite(repeat('d', 64), 'invite-eleventh@example.invalid', repeat('5', 64)) = 'member_limit';
end;
$$;
reset role;

insert into auth.users (id, email, raw_user_meta_data)
values ('72750000-0000-4000-8000-000000000010', 'invite-tenth@example.invalid',
  jsonb_build_object('client_name', 'Tenth invite', 'gruntr_member_claim', repeat('4', 64)));

set local role service_role;
do $$
begin
  assert public.reserve_gruntr_member_invite(repeat('b', 64), 'invite-tenth@example.invalid', repeat('3', 64)) = 'sent';
  assert public.reserve_gruntr_member_invite(repeat('d', 64), 'invite-eleventh@example.invalid', repeat('5', 64)) = 'member_limit';
  assert public.issue_gruntr_member_invite('72750000-0000-4000-8000-000000000001', repeat('f', 64)) = 'member_limit';
  assert public.issue_gruntr_member_invite('72750000-0000-4000-8000-000000000004', repeat('f', 64)) = 'issued';
  assert public.reserve_gruntr_member_invite(repeat('f', 64), 'invite-eleventh@example.invalid', repeat('5', 64)) = 'reserved';
end;
$$;
reset role;

-- A notification outage must never prevent an invited member from verifying their account.
alter table public.client_notifications add constraint member_invite_fixture_delivery_failure
  check (title <> 'New GRUNTR member') not valid;
update auth.users set email_confirmed_at = now() where email = 'invite-tenth@example.invalid';
do $$
begin
  assert (select email_confirmed_at from auth.users where email = 'invite-tenth@example.invalid') is not null;
  assert (select count(*) from public.client_notifications where title = 'New GRUNTR member') = 1;
end;
$$;

update public.client_programs set client_archived = true where client_email = 'invite-member@example.invalid';
set local role service_role;
do $$
begin
  assert public.reserve_gruntr_member_invite(repeat('c', 64), 'invite-other@example.invalid', repeat('3', 64)) = 'invalid';
end;
$$;
reset role;

do $$
declare
  unlimited_id uuid := '72750000-0000-4000-8000-000000000006';
  invite_link text;
  invite_nonce text;
  friend_email text;
begin
  for i in 1..11 loop
    invite_link := lpad(to_hex(100 + i), 64, '0');
    invite_nonce := lpad(to_hex(200 + i), 64, '0');
    friend_email := 'unlimited-invite-fixture-' || i || '@example.invalid';
    assert public.issue_gruntr_member_invite(unlimited_id, invite_link) = 'issued';
    assert public.reserve_gruntr_member_invite(invite_link, friend_email,
      encode(sha256(convert_to(invite_nonce, 'UTF8')), 'hex')) = 'reserved';
    insert into auth.users (id, email, raw_user_meta_data)
    values (gen_random_uuid(), friend_email,
      jsonb_build_object('client_name', 'Unlimited invite fixture', 'gruntr_member_claim', invite_nonce));
  end loop;
  assert (select count(*) from gruntr_invite_private.member_invites
    where inviter_id = unlimited_id and redeemed_at is not null) = 11;
  assert public.reserve_gruntr_member_invite(invite_link, 'another-friend@example.invalid',
    repeat('9', 64)) = 'invalid';
end;
$$;

rollback;
