create or replace function gruntr_invite_private.activate_verified_public_signup()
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
      true, false, 'client', 'app_access_only'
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
