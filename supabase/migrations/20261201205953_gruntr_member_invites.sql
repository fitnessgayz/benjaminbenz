create schema gruntr_invite_private;
revoke all on schema gruntr_invite_private from public, anon, authenticated;
grant usage on schema gruntr_invite_private to service_role;

create table gruntr_invite_private.member_invites (
  link_hash text primary key,
  inviter_id uuid not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '7 days',
  email_hash text,
  claim_hash text unique,
  claim_expires_at timestamptz,
  redeemed_at timestamptz,
  redeemed_by uuid,
  program_id uuid references public.client_programs(id) on delete set null
);

alter table gruntr_invite_private.member_invites enable row level security;
revoke all on gruntr_invite_private.member_invites from public, anon, authenticated, service_role;
create index member_invites_inviter_recent on gruntr_invite_private.member_invites (inviter_id, created_at);
create index member_invites_open_email on gruntr_invite_private.member_invites (email_hash)
  where redeemed_at is null and email_hash is not null;
create unique index member_invites_redeemed_by on gruntr_invite_private.member_invites (redeemed_by)
  where redeemed_by is not null;
create index member_invites_program on gruntr_invite_private.member_invites (program_id)
  where program_id is not null;

create function gruntr_invite_private.active_member(p_id uuid)
returns boolean
language sql stable
set search_path = ''
as $$
  select exists (
    select 1 from auth.users u
    join public.client_programs p on lower(p.client_email) = lower(u.email)
    where u.id = p_id and u.email_confirmed_at is not null
      and u.deleted_at is null and not coalesce(u.is_anonymous, false)
      and (u.banned_until is null or u.banned_until <= now())
      and p.active and p.client_archived is not true
  );
$$;

create function gruntr_invite_private.has_unlimited_invites(p_id uuid)
returns boolean
language sql stable
set search_path = ''
as $$
  select exists (
    select 1 from auth.users
    where id = p_id and lower(email) = 'benzzzzy@gmail.com' and email_confirmed_at is not null
  );
$$;

create function gruntr_invite_private.member_referral_limit()
returns integer language sql immutable set search_path = ''
as $$ select 10 $$;

create function gruntr_invite_private.issue(p_id uuid, p_hash text)
returns text
language plpgsql security definer
set search_path = ''
as $$
begin
  if not gruntr_invite_private.active_member(p_id) then return 'ineligible'; end if;
  perform pg_advisory_xact_lock(hashtextextended('gruntr-member-inviter:' || p_id::text, 0));
  if not gruntr_invite_private.has_unlimited_invites(p_id) then
    if (select count(*) from gruntr_invite_private.member_invites
        where inviter_id = p_id and redeemed_at is not null) >= gruntr_invite_private.member_referral_limit() then
      return 'member_limit';
    end if;
    if (select count(*) from gruntr_invite_private.member_invites
        where inviter_id = p_id and created_at > now() - interval '24 hours') >= gruntr_invite_private.member_referral_limit() then
      return 'limit';
    end if;
  end if;
  insert into gruntr_invite_private.member_invites (link_hash, inviter_id) values (p_hash, p_id);
  return 'issued';
end;
$$;

create function gruntr_invite_private.reserve(p_hash text, p_email text, p_claim text)
returns text
language plpgsql security definer
set search_path = ''
as $$
declare
  invite gruntr_invite_private.member_invites%rowtype;
  target_hash text := encode(sha256(convert_to(p_email, 'UTF8')), 'hex');
begin
  select * into invite from gruntr_invite_private.member_invites where link_hash = p_hash for update;
  if not found then return 'invalid'; end if;
  if invite.redeemed_at is not null then
    return case when invite.email_hash = target_hash then 'sent' else 'invalid' end;
  end if;
  if invite.expires_at <= now() or not gruntr_invite_private.active_member(invite.inviter_id) then
    return 'invalid';
  end if;
  if invite.claim_expires_at > now() then
    return case when invite.email_hash = target_hash then 'pending' else 'invalid' end;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('gruntr-member-email:' || target_hash, 0));
  if exists (select 1 from auth.users where lower(email) = p_email)
    or exists (select 1 from public.client_programs where lower(client_email) = p_email) then
    return 'existing';
  end if;
  if exists (select 1 from gruntr_invite_private.member_invites
      where email_hash = target_hash and redeemed_at is null and claim_expires_at > now()) then
    return 'pending';
  end if;
  -- Hold an in-flight slot for the email send. Failed sends release it when their lease expires.
  perform pg_advisory_xact_lock(hashtextextended('gruntr-member-inviter:' || invite.inviter_id::text, 0));
  if not gruntr_invite_private.has_unlimited_invites(invite.inviter_id)
    and (select count(*) from gruntr_invite_private.member_invites
      where inviter_id = invite.inviter_id and (redeemed_at is not null or claim_expires_at > now())) >= gruntr_invite_private.member_referral_limit() then
    return 'member_limit';
  end if;
  update gruntr_invite_private.member_invites
  set email_hash = target_hash, claim_hash = p_claim, claim_expires_at = now() + interval '2 minutes'
  where link_hash = p_hash;
  return 'reserved';
end;
$$;

-- PostgREST entry points are invoker functions for the Edge Function's service role.
create function public.issue_gruntr_member_invite(p_id uuid, p_hash text)
returns text language sql set search_path = ''
as $$ select gruntr_invite_private.issue(p_id, p_hash) $$;

create function public.reserve_gruntr_member_invite(p_hash text, p_email text, p_claim text)
returns text language sql set search_path = ''
as $$ select gruntr_invite_private.reserve(p_hash, p_email, p_claim) $$;

revoke execute on all functions in schema gruntr_invite_private from public, anon, authenticated, service_role;
grant execute on function gruntr_invite_private.issue(uuid, text), gruntr_invite_private.reserve(text, text, text) to service_role;
revoke execute on function public.issue_gruntr_member_invite(uuid, text),
  public.reserve_gruntr_member_invite(text, text, text) from public, anon, authenticated;
grant execute on function public.issue_gruntr_member_invite(uuid, text),
  public.reserve_gruntr_member_invite(text, text, text) to service_role;

-- Auth inserts the invited user and sends the setup email in one transaction.
-- The server-only nonce, exact recipient email, and live reservation authorize the app-only profile.
create function gruntr_invite_private.provision_invited_member()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  invite gruntr_invite_private.member_invites%rowtype;
  claim text := new.raw_user_meta_data ->> 'gruntr_member_claim';
  recipient text := lower(new.email);
  display_name text := btrim(new.raw_user_meta_data ->> 'client_name');
  new_program_id uuid;
begin
  if claim !~ '^[0-9a-f]{64}$' or recipient is null then return new; end if;
  select * into invite from gruntr_invite_private.member_invites
  where claim_hash = encode(sha256(convert_to(claim, 'UTF8')), 'hex')
    and email_hash = encode(sha256(convert_to(recipient, 'UTF8')), 'hex')
  for update;
  if not found then raise exception 'Member invite reservation not found.'; end if;
  if invite.redeemed_at is not null or invite.claim_expires_at <= now() or invite.expires_at <= now()
    or not gruntr_invite_private.active_member(invite.inviter_id) then
    raise exception 'Member invite is no longer valid.';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('gruntr-member-inviter:' || invite.inviter_id::text, 0));
  if not gruntr_invite_private.has_unlimited_invites(invite.inviter_id)
    and (select count(*) from gruntr_invite_private.member_invites
      where inviter_id = invite.inviter_id and redeemed_at is not null) >= gruntr_invite_private.member_referral_limit() then
    raise exception 'The member has reached their invite limit.';
  end if;
  if display_name is null or char_length(display_name) not between 2 and 120
    or exists (select 1 from public.client_programs where lower(client_email) = recipient) then
    raise exception 'Member invite cannot create a profile for this address.';
  end if;
  insert into public.client_programs (
    client_email, client_name, client_phone, initials, program_title, program_summary,
    session_count_used, session_count_total, session_dates, fitness_goal, focus_target,
    height, starting_weight, starting_bodyfat, coach_note_title, coach_note_body, workouts,
    active, client_archived, account_type, membership_type
  ) values (
    recipient, display_name, '', upper(left(display_name, 1)), 'GRUNTR', '',
    0, 0, '[]'::jsonb, '', '',
    'Not set', 'Not set', 'Not set', '', '', '[]'::jsonb,
    true, false, 'beta_tester', 'app_access_only'
  ) returning id into new_program_id;
  update gruntr_invite_private.member_invites
    set redeemed_at = now(), redeemed_by = new.id, program_id = new_program_id,
        claim_hash = null, claim_expires_at = null
    where link_hash = invite.link_hash;
  update public.client_access_requests set status = 'approved', decided_at = now()
    where status = 'pending' and lower(email) = recipient;
  return new;
end;
$$;

revoke execute on function gruntr_invite_private.provision_invited_member() from public, anon, authenticated, service_role;
create trigger gruntr_provision_invited_member
  after insert on auth.users
  for each row when ((new.raw_user_meta_data ->> 'gruntr_member_claim') is not null)
  execute function gruntr_invite_private.provision_invited_member();

-- Extend the existing coach inbox and device delivery path.
create or replace function spotter_private.enqueue_coach_approval_notice(p_category text, p_request_id uuid)
returns void
language plpgsql
set search_path = ''
as $$
declare
    coach_id uuid;
    alert_title text;
    alert_body text;
    alert_url text;
    dedupe_key text;
begin
    case p_category
        when 'account_approval' then
            alert_title := 'Account request needs approval';
            alert_body := 'Open Coach to review the sign-up request.';
            alert_url := '/coach-admin.html?tab=clients&section=approvals';
            dedupe_key := 'coach-account-approval:' || p_request_id::text;
        when 'spotter_photo_approval' then
            alert_title := 'Spotter photo needs approval';
            alert_body := 'Open Coach to review the pending Spotter photo.';
            alert_url := '/gruntr-admin.html?tab=approvals';
            dedupe_key := 'spotter-photo-approval:' || p_request_id::text;
        when 'member_invite_signup' then
            alert_title := 'New GRUNTR member';
            alert_body := 'A friend invited by a GRUNTR member verified their email and joined with app-only access.';
            alert_url := '/coach-admin.html?tab=profile&client=' || p_request_id::text;
            dedupe_key := 'member-invite-signup:' || p_request_id::text;
        else
            return;
    end case;

    select account.id into coach_id
    from auth.users account
    where lower(btrim(account.email)) = 'benjaminbenz.fit@gmail.com'
        and account.email_confirmed_at is not null
        and account.deleted_at is null
        and not coalesce(account.is_anonymous, false)
        and coalesce(account.banned_until <= now(), true)
    order by account.created_at, account.id
    limit 1;
    if coach_id is null then return; end if;

    if exists (
        select 1 from information_schema.columns
        where table_schema = 'public' and table_name = 'client_notifications' and column_name = 'web_dedupe_key'
    ) then
        insert into public.client_notifications
            (user_id, kind, title, body, web_category, web_url, web_dedupe_key)
        values (coach_id, 'general', alert_title, alert_body, p_category, alert_url, dedupe_key)
        on conflict (user_id, web_dedupe_key) where web_dedupe_key is not null do nothing;
    else
        perform private.fwb_queue_notification_for_user(
            coach_id, 'coach', 'general', alert_title, alert_body, alert_url, dedupe_key
        );
    end if;
exception when others then
    -- A delivery problem must not block sign-up or discard the request.
    raise warning 'Coach account or photo notification failed (SQLSTATE %).', sqlstate;
end;
$$;

create function gruntr_invite_private.notify_verified_invite()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  invited_program_id uuid;
begin
  select invite.program_id into invited_program_id
  from gruntr_invite_private.member_invites invite
  join public.client_programs profile on profile.id = invite.program_id
  where invite.redeemed_by = new.id and profile.active and profile.client_archived is not true
    and profile.membership_type = 'app_access_only';
  if invited_program_id is not null then
    perform spotter_private.enqueue_coach_approval_notice('member_invite_signup', invited_program_id);
  end if;
  return new;
end;
$$;

revoke execute on function gruntr_invite_private.notify_verified_invite() from public, anon, authenticated, service_role;
create trigger gruntr_notify_verified_invite
  after update of email_confirmed_at on auth.users
  for each row when (old.email_confirmed_at is null and new.email_confirmed_at is not null)
  execute function gruntr_invite_private.notify_verified_invite();
