-- Alerts for new messages in the Spotter clubs a member has joined.
-- Nobody gets an alert until their app has the per-club switch: the app calls
-- spotter_club_alerts() once, and that is what adds the member below.
-- Nothing existing is changed. Two new tables, one new trigger, three new app functions.

create table spotter_private.club_alert_members (
    member_id uuid primary key references spotter_private.profiles(user_id) on delete cascade,
    enabled_at timestamptz not null default now()
);

create table spotter_private.club_alert_mutes (
    member_id uuid not null references spotter_private.profiles(user_id) on delete cascade,
    club_id text not null references spotter_private.local_club_catalog(id),
    city_id text not null references spotter_private.club_cities(id),
    primary key (member_id, club_id, city_id)
);

alter table spotter_private.club_alert_members enable row level security;
alter table spotter_private.club_alert_mutes enable row level security;
revoke all on spotter_private.club_alert_members, spotter_private.club_alert_mutes from public, anon, authenticated;

-- The iPhone app reads the club from this link. Its form is city:club.
create function spotter_private.club_alert_url(p_club text, p_city_id text)
returns text language sql immutable set search_path to '' as $$
    select '/client-spotter.html#club=' || p_city_id || ':' || p_club;
$$;

-- The same names the app shows.
create function spotter_private.club_alert_name(p_club text)
returns text language sql immutable set search_path to '' as $$
    select case p_club when 'running' then 'Run Club' when 'swimming' then 'Swim Club'
        else initcap(replace(p_club, '_', ' ')) end;
$$;

-- One alert per club until the member opens it, then the next message can alert again.
-- Someone who never opens it hears about that club at most once a day.
create function spotter_private.notify_club_post()
returns trigger language plpgsql security definer set search_path to '' as $$
declare
    link text := spotter_private.club_alert_url(new.club_id, new.city_id);
    place text;
begin
    -- Two messages at the same moment must not both alert.
    perform pg_advisory_xact_lock(hashtextextended('gruntr:club-alert:' || link, 0));

    select case when city.id = 'spotter-worldwide' then 'Worldwide' else city.name end into place
    from spotter_private.club_cities city where city.id = new.city_id;

    with recipients as (
        select membership.member_id
        from spotter_private.current_club_memberships(new.city_id, null, null, new.club_id) membership
        join spotter_private.club_alert_members ready on ready.member_id = membership.member_id
        join auth.users account on account.id = membership.member_id
        where membership.member_id <> new.author_id
            and account.deleted_at is null
            and (account.banned_until is null or account.banned_until <= now())
            and spotter_private.club_post_visible_in_area(membership.member_id, new, new.city_id, null)
            and not exists (
                select 1 from spotter_private.club_alert_mutes mute
                where mute.member_id = membership.member_id and mute.club_id = new.club_id and mute.city_id = new.city_id
            )
            and not exists (
                select 1 from public.client_notifications waiting
                where waiting.user_id = membership.member_id and waiting.web_url = link
                    and waiting.read_at is null and waiting.created_at > now() - interval '24 hours'
            )
    ), replaced as (
        -- The Notifications page keeps one line per club.
        delete from public.client_notifications earlier using recipients
        where earlier.user_id = recipients.member_id and earlier.web_url = link
    )
    insert into public.client_notifications (user_id, kind, title, body, web_category, web_url, web_dedupe_key)
    select recipients.member_id, 'general',
        'New Message in ' || spotter_private.club_alert_name(new.club_id),
        'Open the ' || coalesce(place, 'club''s') || ' Club chat to read it.',
        'general', link, 'spotter-club:' || new.id::text
    from recipients
    on conflict (user_id, web_dedupe_key) where web_dedupe_key is not null do nothing;
    return new;
exception when others then
    -- An alert problem must never stop the message itself.
    raise warning 'Club alert skipped (SQLSTATE %)', sqlstate;
    return new;
end;
$$;

create trigger notify_club_post after insert on spotter_private.local_club_posts
    for each row when (new.city_id is not null) execute function spotter_private.notify_club_post();

-- Marks this member's app as ready for club alerts, and says which clubs are muted or have something new.
create function spotter_private.club_alerts()
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
    actor uuid := spotter_private.account_id();
begin
    insert into spotter_private.club_alert_members (member_id)
    select profile.user_id from spotter_private.profiles profile where profile.user_id = actor
    on conflict do nothing;
    return coalesce((
        select jsonb_agg(jsonb_build_object(
            'club_id', own.club_id, 'city_id', own.city_id,
            'muted', exists (select 1 from spotter_private.club_alert_mutes mute
                where mute.member_id = actor and mute.club_id = own.club_id and mute.city_id = own.city_id),
            'unread', exists (select 1 from public.client_notifications notice
                where notice.user_id = actor and notice.read_at is null
                    and notice.web_url = spotter_private.club_alert_url(own.club_id, own.city_id))
        ) order by own.city_id, own.club_id)
        from spotter_private.local_club_memberships own
        where own.member_id = actor and own.city_id is not null
    ), '[]'::jsonb);
end;
$$;

create function spotter_private.set_club_alerts(p_club text, p_city_id text, p_on boolean)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
    actor uuid := spotter_private.club_account();
begin
    if p_on is null or p_city_id is null then
        raise exception 'Choose a club and whether to get alerts.' using errcode = '22023';
    end if;
    perform spotter_private.require_club_membership(actor, p_club, p_city_id, null);
    if p_on then
        delete from spotter_private.club_alert_mutes
        where member_id = actor and club_id = p_club and city_id = p_city_id;
    else
        insert into spotter_private.club_alert_mutes (member_id, club_id, city_id)
        values (actor, p_club, p_city_id) on conflict do nothing;
        -- An alert that is still waiting to be sent is skipped once it is read.
        update public.client_notifications set read_at = now()
        where user_id = actor and read_at is null and web_url = spotter_private.club_alert_url(p_club, p_city_id);
    end if;
    return true;
end;
$$;

-- The member has the newest messages on screen.
create function spotter_private.club_seen(p_club text, p_city_id text)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
    actor uuid := spotter_private.account_id();
begin
    update public.client_notifications set read_at = now()
    where user_id = actor and read_at is null and web_url = spotter_private.club_alert_url(p_club, p_city_id);
    return true;
end;
$$;

create function public.spotter_club_alerts() returns jsonb
language sql set search_path to '' as $$ select spotter_private.club_alerts(); $$;
create function public.spotter_set_club_alerts(p_club text, p_city_id text, p_on boolean) returns boolean
language sql set search_path to '' as $$ select spotter_private.set_club_alerts(p_club, p_city_id, p_on); $$;
create function public.spotter_club_seen(p_club text, p_city_id text) returns boolean
language sql set search_path to '' as $$ select spotter_private.club_seen(p_club, p_city_id); $$;

revoke all on function spotter_private.club_alert_url(text, text), spotter_private.club_alert_name(text),
    spotter_private.notify_club_post(), spotter_private.club_alerts(),
    spotter_private.set_club_alerts(text, text, boolean), spotter_private.club_seen(text, text),
    public.spotter_club_alerts(), public.spotter_set_club_alerts(text, text, boolean),
    public.spotter_club_seen(text, text) from public, anon;
grant execute on function spotter_private.club_alerts(), spotter_private.set_club_alerts(text, text, boolean),
    spotter_private.club_seen(text, text), public.spotter_club_alerts(),
    public.spotter_set_club_alerts(text, text, boolean), public.spotter_club_seen(text, text) to authenticated;

