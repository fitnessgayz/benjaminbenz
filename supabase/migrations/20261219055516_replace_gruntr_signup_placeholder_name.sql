-- The email setup page and native profile editor both save profile_display_name.
create function gruntr_invite_private.replace_signup_placeholder_name(p_user auth.users)
returns void
language plpgsql
set search_path = ''
as $$
declare
  profile_name text := nullif(btrim(p_user.raw_user_meta_data ->> 'profile_display_name'), '');
  verified_email text := lower(p_user.email);
begin
  if p_user.email_confirmed_at is null or verified_email is null or p_user.deleted_at is not null
    or p_user.is_anonymous or p_user.banned_until > now()
    or jsonb_typeof(p_user.raw_user_meta_data -> 'profile_display_name') is distinct from 'string'
    or profile_name is null or char_length(profile_name) > 160 or lower(profile_name) = 'gruntr member'
    or profile_name ~ '[[:cntrl:]]' or strpos(profile_name, chr(8232)) > 0 or strpos(profile_name, chr(8233)) > 0 then
    return;
  end if;

  update public.client_programs
    set client_name = profile_name, initials = upper(left(profile_name, 1))
    where lower(client_email) = verified_email and active and not client_archived
      and account_type = 'client' and membership_type = 'app_access_only' and client_name = 'GRUNTR Member';

  if found then
    update public.client_access_requests set name = profile_name
      where lower(email) = verified_email and status = 'approved' and name = 'GRUNTR Member';
  end if;
end;
$$;

revoke all on function gruntr_invite_private.replace_signup_placeholder_name(auth.users)
  from public, anon, authenticated, service_role;

create function gruntr_invite_private.sync_signup_placeholder_name()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform gruntr_invite_private.replace_signup_placeholder_name(new);
  return new;
end;
$$;

revoke all on function gruntr_invite_private.sync_signup_placeholder_name()
  from public, anon, authenticated, service_role;

create trigger gruntr_sync_signup_placeholder_name
  after update of raw_user_meta_data on auth.users
  for each row
  when ((old.raw_user_meta_data ->> 'profile_display_name') is distinct from
        (new.raw_user_meta_data ->> 'profile_display_name'))
  execute function gruntr_invite_private.sync_signup_placeholder_name();

-- Apply a name already chosen in the app to accounts still showing the placeholder.
do $$
begin
  perform gruntr_invite_private.replace_signup_placeholder_name(account)
  from auth.users as account
  join public.client_programs as program on lower(program.client_email) = lower(account.email)
  where program.active and not program.client_archived
    and program.account_type = 'client' and program.membership_type = 'app_access_only'
    and program.client_name = 'GRUNTR Member' and account.raw_user_meta_data ? 'profile_display_name';
end;
$$;
