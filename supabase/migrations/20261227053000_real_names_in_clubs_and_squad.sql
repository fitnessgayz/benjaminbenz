-- A name saved in the app also replaces "GRUNTR Member" in Spotter (clubs, Nearby) and Squad.
-- Names people chose for themselves there are never changed.
create function gruntr_invite_private.replace_shared_placeholder_name(p_user auth.users)
returns void
language plpgsql
set search_path = ''
as $$
declare
  profile_name text := nullif(btrim(p_user.raw_user_meta_data ->> 'profile_display_name'), '');
begin
  -- Other members see these names, so an email address never goes in.
  if p_user.email_confirmed_at is null or p_user.deleted_at is not null
    or p_user.is_anonymous or p_user.banned_until > now()
    or jsonb_typeof(p_user.raw_user_meta_data -> 'profile_display_name') is distinct from 'string'
    or profile_name is null or lower(profile_name) = 'gruntr member' or strpos(profile_name, '@') > 0
    or profile_name ~ '[[:cntrl:]]' or strpos(profile_name, chr(8232)) > 0 or strpos(profile_name, chr(8233)) > 0 then
    return;
  end if;

  -- A name that Spotter or Squad refuses stays out of there, but is still saved on the account.
  begin
    update spotter_private.profiles
      set preferences = jsonb_set(preferences, '{name}', to_jsonb(spotter_private.clean_text(profile_name, 60))),
          updated_at = now()
      where user_id = p_user.id and lower(btrim(preferences ->> 'name')) = 'gruntr member';
  exception when invalid_parameter_value or check_violation then
    null;
  end;

  begin
    update public.client_community_profiles set display_name = profile_name
      where user_id = p_user.id and lower(btrim(display_name)) = 'gruntr member'
        and char_length(profile_name) between 2 and 40;
  exception when invalid_parameter_value or check_violation then
    null;
  end;
end;
$$;

revoke all on function gruntr_invite_private.replace_shared_placeholder_name(auth.users)
  from public, anon, authenticated, service_role;

create or replace function gruntr_invite_private.sync_signup_placeholder_name()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform gruntr_invite_private.replace_signup_placeholder_name(new);
  perform gruntr_invite_private.replace_shared_placeholder_name(new);
  return new;
end;
$$;

-- Apply a name already saved in the app to profiles still showing the placeholder.
do $$
begin
  perform gruntr_invite_private.replace_shared_placeholder_name(account)
  from auth.users as account
  where account.raw_user_meta_data ? 'profile_display_name'
    and (exists (select 1 from spotter_private.profiles as profile
                 where profile.user_id = account.id and lower(btrim(profile.preferences ->> 'name')) = 'gruntr member')
      or exists (select 1 from public.client_community_profiles as profile
                 where profile.user_id = account.id and lower(btrim(profile.display_name)) = 'gruntr member'));
end;
$$;
