-- Only the mail endpoint can reserve delivery for a pending trainer invitation.
-- The existing acceptance RPC still requires the recipient's verified account and consent.
alter table trainer_workspace_private.invitations
  add column signup_mail_requested_at timestamptz;

create function trainer_workspace_private.reserve_signup(p_token text, p_email text)
returns text
language plpgsql security definer
set search_path = ''
as $$
declare
  v_invite_id uuid;
  v_last_requested timestamptz;
  v_email text := lower(btrim(p_email));
begin
  if p_token is null or p_token !~ '^gr_trainer_[0-9a-f]{64}$' or v_email is null then
    return 'unavailable';
  end if;

  select i.id, i.signup_mail_requested_at into v_invite_id, v_last_requested
  from trainer_workspace_private.invitations i
  join trainer_workspace_private.trainers t on t.id = i.trainer_id and t.enabled
  where i.token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex')
    and i.email = v_email and i.revoked_at is null and i.accepted_at is null
    and i.expires_at > now() and t.email = trainer_workspace_private.verified_email(t.id)
  for update of i;

  if not found then return 'unavailable'; end if;
  if exists (
    select 1 from auth.users u
    where lower(btrim(u.email)) = v_email and u.email_confirmed_at is not null
      and u.deleted_at is null and not coalesce(u.is_anonymous, false)
  ) then
    return 'sign_in';
  end if;
  if v_last_requested > now() - interval '2 minutes' then return 'wait'; end if;

  update trainer_workspace_private.invitations
  set signup_mail_requested_at = now()
  where id = v_invite_id;
  return 'send';
end;
$$;

-- Expose a service-only invoker wrapper; authenticated clients have no
-- access to either function or the invitation table.
create function public.reserve_gruntr_trainer_signup(p_token text, p_email text)
returns text language sql set search_path = '' as $$
  select trainer_workspace_private.reserve_signup(p_token, p_email);
$$;

revoke all on function trainer_workspace_private.reserve_signup(text, text) from public, anon, authenticated;
revoke all on function public.reserve_gruntr_trainer_signup(text, text) from public, anon, authenticated;
grant usage on schema trainer_workspace_private to service_role;
grant execute on function trainer_workspace_private.reserve_signup(text, text) to service_role;
grant execute on function public.reserve_gruntr_trainer_signup(text, text) to service_role;
