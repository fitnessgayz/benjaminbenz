-- Sign-up bot protection that works for every app version (no app update needed).
--
-- 1. A "Before User Created" auth hook that rejects throwaway email domains.
--    Supabase only calls it after it is switched on under
--    Authentication > Hooks > Before User Created (pick public.hook_before_user_created).
-- 2. A per-user daily limit for the food-label photo reader, which calls OpenAI
--    and had no per-user limit.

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

-- Food-label photo reader: daily per-user allowance, smaller for brand-new accounts.
create table if not exists signup_private.food_label_extractions (
  user_id uuid not null,
  day date not null,
  attempts integer not null default 0,
  primary key (user_id, day)
);
alter table signup_private.food_label_extractions enable row level security;
revoke all on signup_private.food_label_extractions from public, anon, authenticated;

create or replace function public.consume_food_label_extraction(
  p_user_id uuid,
  p_daily_limit integer default 20,
  p_new_account_daily_limit integer default 5
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_created timestamptz;
  v_limit integer;
  v_attempts integer;
begin
  select created_at into v_created from auth.users where id = p_user_id;
  if v_created is null then
    return false;
  end if;
  v_limit := case when v_created > now() - interval '7 days'
    then greatest(coalesce(p_new_account_daily_limit, 5), 1)
    else greatest(coalesce(p_daily_limit, 20), 1) end;

  insert into signup_private.food_label_extractions as usage (user_id, day, attempts)
  values (p_user_id, (now() at time zone 'utc')::date, 1)
  on conflict (user_id, day) do update
    set attempts = usage.attempts + 1
    where usage.attempts < v_limit
  returning attempts into v_attempts;

  return v_attempts is not null;
end;
$$;

revoke all on function public.consume_food_label_extraction(uuid, integer, integer) from public, anon, authenticated;
grant usage on schema signup_private to service_role;
grant select, insert, update on signup_private.food_label_extractions to service_role;
grant execute on function public.consume_food_label_extraction(uuid, integer, integer) to service_role;
