create table gruntr_invite_private.public_signup_reservations (
  email text primary key,
  claim_hash text not null,
  name text not null,
  phone text not null,
  goals text not null,
  referral_code text references gruntr_invite_private.member_referral_codes(code) on delete set null,
  reserved_at timestamptz not null default now(),
  auth_user_id uuid unique references auth.users(id) on delete cascade
);

alter table gruntr_invite_private.public_signup_reservations enable row level security;
revoke all on gruntr_invite_private.public_signup_reservations from public, anon, authenticated, service_role;

create function gruntr_invite_private.reserve_public_signup(
  p_email text, p_name text, p_phone text, p_goals text, p_claim_hash text, p_referral_code text
)
returns text language plpgsql security definer set search_path = ''
as $$
declare
  inviter uuid;
begin
  if p_email is null or p_email <> lower(btrim(p_email)) or char_length(p_email) > 180
    or p_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
    or p_name is null or char_length(p_name) not between 2 and 120
    or p_phone is null or char_length(p_phone) > 60
    or p_goals is null or char_length(p_goals) > 2000
    or p_claim_hash is null or p_claim_hash !~ '^[0-9a-f]{64}$' then
    return 'invalid';
  end if;

  if p_referral_code is not null then
    select user_id into inviter from gruntr_invite_private.member_referral_codes
      where code = p_referral_code for key share;
    if inviter is null or not gruntr_invite_private.active_member(inviter) then
      return 'invalid_referral';
    end if;
  end if;

  if exists (select 1 from auth.users where lower(email) = p_email)
    or exists (select 1 from public.client_programs where lower(client_email) = p_email)
    or exists (select 1 from public.client_access_requests where lower(email) = p_email and status = 'declined') then
    return 'check_email';
  end if;

  insert into gruntr_invite_private.public_signup_reservations as signup (
    email, name, phone, goals, claim_hash, referral_code
  ) values (p_email, p_name, p_phone, p_goals, p_claim_hash, p_referral_code)
  on conflict (email) do update
    set name = excluded.name, phone = excluded.phone, goals = excluded.goals,
        claim_hash = excluded.claim_hash, referral_code = excluded.referral_code,
        reserved_at = excluded.reserved_at
    where signup.auth_user_id is null and signup.reserved_at <= now() - interval '2 minutes';

  return case when found then 'reserved' else 'check_email' end;
end;
$$;

create function public.reserve_gruntr_public_signup(
  p_email text, p_name text, p_phone text, p_goals text, p_claim_hash text, p_referral_code text
)
returns text language sql set search_path = ''
as $$
  select gruntr_invite_private.reserve_public_signup(p_email, p_name, p_phone, p_goals, p_claim_hash, p_referral_code)
$$;

revoke all on function gruntr_invite_private.reserve_public_signup(text, text, text, text, text, text) from public, anon, authenticated;
revoke all on function public.reserve_gruntr_public_signup(text, text, text, text, text, text) from public, anon, authenticated;
grant execute on function gruntr_invite_private.reserve_public_signup(text, text, text, text, text, text) to service_role;
grant execute on function public.reserve_gruntr_public_signup(text, text, text, text, text, text) to service_role;

create function gruntr_invite_private.activate_verified_public_signup()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  signup gruntr_invite_private.public_signup_reservations%rowtype;
  claim text := new.raw_user_meta_data ->> 'gruntr_public_signup_claim';
begin
  if tg_op = 'INSERT' then
    if claim is null or claim !~ '^[0-9a-f]{64}$' or new.email is null then return new; end if;
    update gruntr_invite_private.public_signup_reservations
      set auth_user_id = new.id
      where email = lower(new.email) and auth_user_id is null
        and claim_hash = encode(sha256(convert_to(claim, 'UTF8')), 'hex')
        and reserved_at > now() - interval '2 minutes';
  elsif old.email_confirmed_at is not null then
    return new;
  end if;

  if new.email_confirmed_at is null or new.deleted_at is not null or new.is_anonymous
    or new.banned_until > now() then return new; end if;

  select * into signup from gruntr_invite_private.public_signup_reservations
    where auth_user_id = new.id and email = lower(new.email) for update;
  if not found then return new; end if;

  if not exists (select 1 from public.client_programs where lower(client_email) = signup.email)
    and not exists (select 1 from public.client_access_requests where lower(email) = signup.email and status = 'declined') then
    insert into public.client_programs (
      client_email, client_name, client_phone, initials, program_title, program_summary,
      session_count_used, session_count_total, session_dates, fitness_goal, focus_target,
      height, starting_weight, starting_bodyfat, coach_note_title, coach_note_body, workouts,
      active, client_archived, account_type, membership_type
    ) values (
      signup.email, signup.name, signup.phone, upper(left(signup.name, 1)), 'GRUNTR', '',
      0, 0, '[]'::jsonb, '', '',
      'Not set', 'Not set', 'Not set', '', '', '[]'::jsonb,
      true, false, 'beta_tester', 'app_access_only'
    ) on conflict (lower(client_email)) where active do nothing;

    if found then
      update public.client_access_requests
        set status = 'approved', decided_at = now(), referral_code = coalesce(referral_code, signup.referral_code)
        where lower(email) = signup.email and status = 'pending';
      if not found then
        insert into public.client_access_requests (name, email, phone, goals, referral_code, status, decided_at)
          values (signup.name, signup.email, signup.phone, signup.goals, signup.referral_code, 'approved', now());
      end if;
    end if;
  end if;

  delete from gruntr_invite_private.public_signup_reservations where auth_user_id = new.id;
  return new;
end;
$$;

revoke all on function gruntr_invite_private.activate_verified_public_signup() from public, anon, authenticated, service_role;

create trigger gruntr_activate_verified_public_signup
after insert or update of email_confirmed_at on auth.users
for each row execute function gruntr_invite_private.activate_verified_public_signup();
