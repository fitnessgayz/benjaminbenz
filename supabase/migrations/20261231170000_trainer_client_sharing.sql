-- Free trainer test: the client decides what a trainer sees, and the trainer
-- health questionnaire stays off. Workouts are shared by default because a
-- trainer can't coach without them; body stats and check-ins start private.
alter table trainer_workspace_private.assignments
  add column share_workouts boolean not null default true,
  add column share_body_stats boolean not null default false,
  add column share_check_ins boolean not null default false;

create function trainer_workspace_private.sharing_json(p_assignment trainer_workspace_private.assignments)
returns jsonb language sql immutable set search_path = '' as $$
  select jsonb_build_object('workouts', p_assignment.share_workouts,
    'body_stats', p_assignment.share_body_stats, 'check_ins', p_assignment.share_check_ins);
$$;

-- Only the connected client can read or change these. Null keeps a value.
create function trainer_workspace_private.client_sharing(
  p_assignment_id uuid, p_workouts boolean, p_body_stats boolean, p_check_ins boolean
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  relationship trainer_workspace_private.assignments;
begin
  if auth.jwt() ->> 'client_id' is not null then
    raise exception 'Open GRUNTR directly to change sharing.' using errcode = '42501';
  end if;
  relationship := trainer_workspace_private.require_assignment(p_assignment_id);
  if relationship.client_id is distinct from auth.uid() then
    raise exception 'Only the client can change sharing.' using errcode = '42501';
  end if;
  update trainer_workspace_private.assignments a set
    share_workouts = coalesce(p_workouts, a.share_workouts),
    share_body_stats = coalesce(p_body_stats, a.share_body_stats),
    share_check_ins = coalesce(p_check_ins, a.share_check_ins)
  where a.id = relationship.id and a.ended_at is null
  returning a.* into relationship;
  if not found then
    raise exception 'This trainer connection has ended.' using errcode = '42501';
  end if;
  return trainer_workspace_private.sharing_json(relationship);
end;
$$;

create function public.gruntr_client_trainer_sharing(
  p_assignment_id uuid, p_workouts boolean default null,
  p_body_stats boolean default null, p_check_ins boolean default null
) returns jsonb language sql security invoker set search_path = '' as $$
  select trainer_workspace_private.client_sharing(p_assignment_id, p_workouts, p_body_stats, p_check_ins);
$$;

-- The choices are saved in the same step as the connection, so a trainer never
-- sees anything before the client has chosen. Fitness with Benjamin clients
-- keep their own coach and can't be taken over by an invitation.
create function trainer_workspace_private.accept_invite_with_sharing(
  p_token text, p_workouts boolean, p_body_stats boolean, p_check_ins boolean
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  actor_email text := trainer_workspace_private.require_verified_email();
  result jsonb;
begin
  if exists (
    select 1 from public.client_programs p
    where lower(btrim(p.client_email)) = actor_email and p.active and p.client_archived is not true
      and p.membership_type in ('personal_training', 'online_training')
  ) then
    raise exception 'This account already trains with a coach.' using errcode = '23505';
  end if;
  result := trainer_workspace_private.accept_invite(p_token);
  return result || jsonb_build_object('sharing', trainer_workspace_private.client_sharing(
    (result ->> 'assignment_id')::uuid, coalesce(p_workouts, true),
    coalesce(p_body_stats, false), coalesce(p_check_ins, false)));
end;
$$;

-- Same name, so an older page or app that only sends the token keeps working.
drop function public.gruntr_trainer_accept_invite(text);
create function public.gruntr_trainer_accept_invite(
  p_token text, p_workouts boolean default true,
  p_body_stats boolean default false, p_check_ins boolean default false
) returns jsonb language sql security invoker set search_path = '' as $$
  select trainer_workspace_private.accept_invite_with_sharing(p_token, p_workouts, p_body_stats, p_check_ins);
$$;

-- Everything private is replaced by an empty list on the server, never only hidden.
alter function trainer_workspace_private.client_detail(uuid) rename to client_detail_unfiltered;
create function trainer_workspace_private.client_detail(p_client_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  detail jsonb := trainer_workspace_private.client_detail_unfiltered(p_client_id);
  relationship trainer_workspace_private.assignments;
begin
  select a.* into strict relationship from trainer_workspace_private.assignments a
  where a.client_id = p_client_id and a.trainer_id = (select auth.uid()) and a.ended_at is null;
  return detail || jsonb_build_object('sharing', trainer_workspace_private.sharing_json(relationship))
    || case when relationship.share_workouts then '{}'::jsonb else '{"workouts": []}'::jsonb end
    || case when relationship.share_body_stats then '{}'::jsonb else '{"progress": []}'::jsonb end
    || case when relationship.share_check_ins then '{}'::jsonb else '{"check_ins": []}'::jsonb end;
end;
$$;

create or replace function trainer_workspace_private.recent_activity()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  account trainer_workspace_private.trainers := trainer_workspace_private.require_trainer();
begin
  return (
    with assigned as (
      select a.client_id, a.client_email, a.assigned_at, a.share_workouts, a.share_check_ins,
        coalesce(nullif(btrim(p.client_name), ''), 'Client') as display_name
      from trainer_workspace_private.assignments a
      join lateral (
        select p.client_name from public.client_programs p
        where lower(btrim(p.client_email)) = a.client_email
          and p.active and p.client_archived is not true
        order by p.updated_at desc nulls last, p.id
        limit 1
      ) p on true
      where a.trainer_id = account.id and a.ended_at is null
        and trainer_workspace_private.verified_email(a.client_id) = a.client_email
    ), events as (
      select a.client_id, a.display_name, 'workout' as kind,
        w.workout_title as title, w.entry_date as item_date, w.logged_at,
        coalesce(w.session_key::text, w.workout_title) as item_key, r.trainer_name as logged_by
      from assigned a
      join lateral (
        select coalesce(l.session_id, l.workout_session_id) as session_key,
          l.workout_title, l.entry_date, max(l.completed_at) as logged_at
        from public.client_workout_logs l
        where lower(btrim(l.client_email)) = a.client_email
          and l.completed_at >= now() - interval '30 days'
        group by coalesce(l.session_id, l.workout_session_id), l.workout_title, l.entry_date
        order by max(l.completed_at) desc, l.entry_date desc, l.workout_title
        limit 20
      ) w on a.share_workouts
      left join trainer_workspace_private.workout_receipts r
        on r.client_id = a.client_id and r.session_id = w.session_key
      union all
      select a.client_id, a.display_name, 'check_in', 'Check-in', c.occurred_on, c.created_at, c.id::text, null
      from assigned a
      join lateral (
        select c.id, c.occurred_on, c.created_at from public.client_check_ins c
        where lower(btrim(c.client_email)) = a.client_email
          and c.created_at >= greatest(a.assigned_at, now() - interval '30 days')
        order by c.created_at desc, c.id
        limit 20
      ) c on a.share_check_ins
    )
    select coalesce(jsonb_agg(jsonb_build_object(
      'client_id', e.client_id, 'display_name', e.display_name, 'kind', e.kind,
      'title', e.title, 'date', e.item_date, 'logged_by', e.logged_by
    ) order by e.logged_at desc, e.client_id, e.kind, e.item_key), '[]'::jsonb)
    from (select * from events order by logged_at desc, client_id, kind, item_key limit 20) e
  );
end;
$$;

revoke all on function trainer_workspace_private.sharing_json(trainer_workspace_private.assignments),
  trainer_workspace_private.client_sharing(uuid, boolean, boolean, boolean),
  trainer_workspace_private.accept_invite_with_sharing(text, boolean, boolean, boolean),
  trainer_workspace_private.accept_invite(text),
  trainer_workspace_private.client_detail_unfiltered(uuid),
  trainer_workspace_private.client_detail(uuid),
  public.gruntr_client_trainer_sharing(uuid, boolean, boolean, boolean),
  public.gruntr_trainer_accept_invite(text, boolean, boolean, boolean)
from public, anon, authenticated, service_role;
grant execute on function
  trainer_workspace_private.client_sharing(uuid, boolean, boolean, boolean),
  trainer_workspace_private.accept_invite_with_sharing(text, boolean, boolean, boolean),
  trainer_workspace_private.client_detail(uuid),
  public.gruntr_client_trainer_sharing(uuid, boolean, boolean, boolean),
  public.gruntr_trainer_accept_invite(text, boolean, boolean, boolean)
to authenticated;

-- Health questionnaire off for trainers until the legal review is done.
-- Nothing is deleted. Granting these two again turns it back on.
revoke execute on function public.gruntr_trainer_request_parq(uuid),
  trainer_workspace_private.request_parq(uuid) from authenticated;
