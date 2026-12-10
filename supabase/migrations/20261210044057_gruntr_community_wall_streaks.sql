-- Compute Squad streaks from the same viewer-filtered activity used for the wall.
create function community_private.community_wall_activity_streaks(p_event_ids text[], p_today date)
returns table(event_id text, weeks integer)
language sql stable security definer set search_path = ''
as $$
  with visible_events as materialized (
    select event.event_id, event.owner_id, event.event_type, event.occurred_at
    from community_private.community_wall_events() event
    where (select auth.uid()) is not null
      and coalesce((select auth.jwt()) ->> 'is_anonymous', 'false') = 'false'
      and cardinality(p_event_ids) between 1 and 100
      and p_today between (now() at time zone 'UTC')::date - 1 and (now() at time zone 'UTC')::date + 1
      and event.event_type in ('workout', 'gym_visit')
      and event.occurred_at <= now()
  ),
  latest_posts as (
    select distinct on (event.owner_id, event.event_type)
      event.event_id, event.owner_id, event.event_type
    from visible_events event
    where event.event_id = any(p_event_ids)
      and event.occurred_at >= now() - interval '72 hours'
    order by event.owner_id, event.event_type, event.occurred_at desc, event.event_id
  ),
  activity_dates as (
    select event.owner_id, event.event_type,
      case when event.event_type = 'gym_visit' then split_part(event.event_id, ':', 3)::date
           else workout.entry_date end as activity_date
    from visible_events event
    join latest_posts post using (owner_id, event_type)
    left join lateral (
      select log.entry_date
      from auth.users owner
      join public.client_workout_logs log on lower(log.client_email) = lower(owner.email)
        and coalesce(log.workout_session_id, log.session_id, log.id) =
          case when event.event_type = 'workout' then split_part(event.event_id, ':', 3)::uuid end
      where owner.id = event.owner_id and log.completed_at is not null
      order by log.completed_at desc, log.id
      limit 1
    ) workout on event.event_type = 'workout'
  ),
  activity_weeks as materialized (
    select distinct activity.owner_id, activity.event_type,
      date_trunc('week', activity.activity_date::timestamp)::date as week_start
    from activity_dates activity
    where activity.activity_date <= p_today
  ),
  streak_starts as (
    select post.event_id, post.owner_id, post.event_type,
      case when week.week_start is not null then week.week_start
           else date_trunc('week', p_today::timestamp)::date - 7 end as start_week
    from latest_posts post
    left join activity_weeks week on week.owner_id = post.owner_id and week.event_type = post.event_type
      and week.week_start = date_trunc('week', p_today::timestamp)::date
  )
  select start.event_id, streak.weeks
  from streak_starts start
  cross join lateral (
    -- The wall covers 90 days. A contiguous 12-week result is a lower bound.
    select coalesce(min(prior.week_offset) filter (where week.week_start is null), 12) as weeks
    from generate_series(0, 11) prior(week_offset)
    left join activity_weeks week on week.owner_id = start.owner_id and week.event_type = start.event_type
      and week.week_start = start.start_week - 7 * prior.week_offset
  ) streak
  where streak.weeks >= 2;
$$;

create function public.community_wall_activity_streaks(p_event_ids text[], p_today date)
returns table(event_id text, weeks integer)
language sql stable security invoker set search_path = ''
as $$
  select * from community_private.community_wall_activity_streaks(p_event_ids, p_today);
$$;

revoke all on function community_private.community_wall_activity_streaks(text[], date) from public, anon;
revoke all on function public.community_wall_activity_streaks(text[], date) from public, anon;
grant execute on function community_private.community_wall_activity_streaks(text[], date) to authenticated;
grant execute on function public.community_wall_activity_streaks(text[], date) to authenticated;
