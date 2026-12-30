-- Sign-up bot protection that works for every app version (no app update needed).
--
-- A "Before User Created" auth hook that rejects throwaway email domains.
--    Supabase only calls it after it is switched on under
--    Authentication > Hooks > Before User Created (pick public.hook_before_user_created).

create schema if not exists signup_private;
revoke all on schema signup_private from public, anon, authenticated;

create table if not exists signup_private.blocked_email_domains (
  domain text primary key check (domain = lower(domain) and domain !~ '\s'),
  added_at timestamptz not null default now()
);
alter table signup_private.blocked_email_domains enable row level security;
revoke all on signup_private.blocked_email_domains from public, anon, authenticated;

insert into signup_private.blocked_email_domains (domain) values
  ('10minutemail.com'), ('10minutemail.net'), ('20minutemail.com'), ('33mail.com'),
  ('anonaddy.me'), ('burnermail.io'), ('byom.de'), ('cock.li'),
  ('discard.email'), ('discardmail.com'), ('dispostable.com'), ('dropmail.me'),
  ('emailondeck.com'), ('fakeinbox.com'), ('fakemail.net'), ('getairmail.com'),
  ('getnada.com'), ('guerrillamail.biz'), ('guerrillamail.com'), ('guerrillamail.de'),
  ('guerrillamail.info'), ('guerrillamail.net'), ('guerrillamail.org'), ('guerrillamailblock.com'),
  ('harakirimail.com'), ('incognitomail.org'), ('inboxkitten.com'), ('jetable.org'),
  ('mail.tm'), ('mail-temp.com'), ('mailcatch.com'), ('maildrop.cc'),
  ('mailinator.com'), ('mailinator.net'), ('mailinator2.com'), ('mailnesia.com'),
  ('mailpoof.com'), ('mailsac.com'), ('mintemail.com'), ('moakt.com'),
  ('mohmal.com'), ('mytemp.email'), ('nada.email'), ('sharklasers.com'),
  ('spam4.me'), ('spambog.com'), ('spamgourmet.com'), ('temp-mail.io'),
  ('temp-mail.org'), ('tempail.com'), ('tempinbox.com'), ('tempmail.com'),
  ('tempmail.dev'), ('tempmail.net'), ('tempmail.plus'), ('tempmailo.com'),
  ('tempr.email'), ('throwawaymail.com'), ('tmail.ws'), ('tmpmail.net'),
  ('tmpmail.org'), ('trashmail.com'), ('trashmail.de'), ('trashmail.net'),
  ('yopmail.com'), ('yopmail.fr'), ('yopmail.net'), ('emailfake.com'),
  ('grr.la'), ('pokemail.net'), ('spamex.com'), ('mvrht.net'),
  ('dropmail.cc'), ('minuteinbox.com'), ('linshiyouxiang.net'), ('1secmail.com'),
  ('1secmail.net'), ('1secmail.org'), ('emltmp.com'), ('tempmailaddress.com')
on conflict (domain) do nothing;

create or replace function public.hook_before_user_created(event jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_email text := lower(trim(coalesce(event #>> '{user,email}', '')));
  v_domain text := split_part(v_email, '@', 2);
begin
  -- Phone or provider sign-ups without an email are left to Supabase's own rules.
  if v_domain = '' then
    return '{}'::jsonb;
  end if;

  if exists (
    select 1 from signup_private.blocked_email_domains blocked
    where v_domain = blocked.domain or v_domain like '%.' || blocked.domain
  ) then
    return jsonb_build_object('error', jsonb_build_object(
      'http_code', 400,
      'message', 'Please sign up with a permanent email address.'
    ));
  end if;

  return '{}'::jsonb;
end;
$$;

revoke all on function public.hook_before_user_created(jsonb) from public, anon, authenticated;
grant usage on schema signup_private to supabase_auth_admin;
grant select on signup_private.blocked_email_domains to supabase_auth_admin;
grant execute on function public.hook_before_user_created(jsonb) to supabase_auth_admin;
drop policy if exists "Auth can read blocked domains" on signup_private.blocked_email_domains;
create policy "Auth can read blocked domains"
on signup_private.blocked_email_domains
for select
to supabase_auth_admin
using (true);
