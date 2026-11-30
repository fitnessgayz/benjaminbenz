-- Manual attendance belongs to a specific trainer/client assignment. The owner's
-- counters continue to use their existing client programs and reconciliation data.
create table trainer_workspace_private.session_logs (
    id uuid primary key,
    assignment_id uuid not null references trainer_workspace_private.assignments(id) on delete cascade,
    session_date date not null check (isfinite(session_date)),
    start_time time check (start_time < time '24:00:00'),
    note text check (char_length(note) <= 500)
);

create index gcoach_session_logs_assignment_date
    on trainer_workspace_private.session_logs (assignment_id, session_date desc, id desc);
alter table trainer_workspace_private.session_logs enable row level security;
revoke all on trainer_workspace_private.session_logs from public, anon, authenticated;

create function trainer_workspace_private.owner_session_counts() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
    actor trainer_workspace_private.trainers := trainer_workspace_private.require_trainer();
begin
    perform spotter_private.require_gruntr_owner();
    if not actor.personal_training_only then
        raise exception 'Open your owner GCoach workspace first.' using errcode = '42501';
    end if;

    return (
        select coalesce(jsonb_agg(jsonb_build_object(
            'assignment_id', a.id, 'program_id', p.id, 'name', p.client_name,
            'used', p.session_count_used, 'total', p.session_count_total,
            'dates', p.session_dates
        ) order by lower(p.client_name), a.id), '[]'::jsonb)
        from trainer_workspace_private.assignments a
        join lateral (
            select p.id, p.client_name, p.session_count_used, p.session_count_total, p.session_dates
            from public.client_programs p
            where lower(btrim(p.client_email)) = a.client_email
                and p.active and p.client_archived is not true and p.account_type = 'client'
                and p.membership_type = 'personal_training'
            order by p.updated_at desc nulls last, p.id
            limit 1
        ) p on true
        where a.trainer_id = actor.id and a.ended_at is null
            and trainer_workspace_private.verified_email(a.client_id) = a.client_email
            and trainer_workspace_private.assignment_in_scope(a, true)
    );
end;
$$;

create function trainer_workspace_private.save_owner_session_counts(
    p_assignment_id uuid, p_program_id uuid, p_previous_used integer, p_previous_total integer,
    p_used integer, p_total integer
) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
    actor trainer_workspace_private.trainers := trainer_workspace_private.require_trainer();
    relationship trainer_workspace_private.assignments;
    current_program public.client_programs;
begin
    perform spotter_private.require_gruntr_owner();
    if not actor.personal_training_only then
        raise exception 'Open your owner GCoach workspace first.' using errcode = '42501';
    end if;
    relationship := trainer_workspace_private.lock_assignment(p_assignment_id);
    if relationship.trainer_id <> actor.id then
        raise exception 'This client connection is unavailable.' using errcode = '42501';
    end if;
    if p_used is null or p_used < 0 or p_total is null or p_total < 0 then
        raise exception 'Enter nonnegative whole numbers for used and total sessions.' using errcode = '22023';
    end if;

    select p.* into current_program from public.client_programs p
    where lower(btrim(p.client_email)) = relationship.client_email
        and p.active and p.client_archived is not true and p.account_type = 'client'
    order by p.updated_at desc nulls last, p.id
    limit 1 for update;
    if not found or current_program.id is distinct from p_program_id
        or current_program.membership_type is distinct from 'personal_training' then
        raise exception 'The client’s active program changed.' using errcode = '40001';
    end if;
    if (current_program.session_count_used, current_program.session_count_total)
        is not distinct from (p_used, p_total) then return true; end if;
    if (current_program.session_count_used, current_program.session_count_total)
        is distinct from (p_previous_used, p_previous_total) then
        raise exception 'The client’s session counts changed.' using errcode = '40001';
    end if;
    update public.client_programs set session_count_used = p_used, session_count_total = p_total
    where id = current_program.id;
    return true;
end;
$$;

create function trainer_workspace_private.list_session_logs(
    p_assignment_id uuid, p_before_date date, p_before_id uuid
) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
    actor trainer_workspace_private.trainers := trainer_workspace_private.require_trainer();
    relationship trainer_workspace_private.assignments := trainer_workspace_private.require_assignment(p_assignment_id);
begin
    if actor.personal_training_only or relationship.trainer_id <> actor.id then
        raise exception 'This session log is unavailable.' using errcode = '42501';
    end if;
    if num_nonnulls(p_before_date, p_before_id) not in (0, 2) then
        raise exception 'Use the complete session history cursor.' using errcode = '22023';
    end if;

    return (
        with page as (
            select l.id, l.session_date, l.start_time, l.note
            from trainer_workspace_private.session_logs l
            where l.assignment_id = relationship.id
                and (p_before_id is null or (l.session_date, l.id) < (p_before_date, p_before_id))
            order by l.session_date desc, l.id desc
            limit 51
        ), numbered as (
            select page.*, row_number() over (order by session_date desc, id desc) as position from page
        )
        select jsonb_build_object(
            'sessions', coalesce(jsonb_agg(
                to_jsonb(numbered) - 'position' order by position
            ) filter (where position <= 50), '[]'::jsonb),
            'count', (select count(*) from trainer_workspace_private.session_logs l where l.assignment_id = relationship.id),
            'next_cursor', case when count(*) > 50 then (
                select jsonb_build_object('date', n.session_date, 'id', n.id) from numbered n where n.position = 50
            ) end
        ) from numbered
    );
end;
$$;

create function trainer_workspace_private.add_session_log(
    p_assignment_id uuid, p_id uuid, p_date date, p_time time, p_note text
) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
    actor trainer_workspace_private.trainers := trainer_workspace_private.require_trainer();
    relationship trainer_workspace_private.assignments := trainer_workspace_private.lock_assignment(p_assignment_id);
    clean_note text := nullif(btrim(p_note), '');
begin
    if actor.personal_training_only or relationship.trainer_id <> actor.id then
        raise exception 'This session log is unavailable.' using errcode = '42501';
    end if;
    if p_id is null or p_date is null or not isfinite(p_date) or p_time >= time '24:00:00'
        or char_length(clean_note) > 500 then
        raise exception 'Enter a valid date, optional time, and a note of up to 500 characters.' using errcode = '22023';
    end if;

    insert into trainer_workspace_private.session_logs (id, assignment_id, session_date, start_time, note)
    values (p_id, relationship.id, p_date, p_time, clean_note)
    on conflict (id) do nothing;
    if not found and not exists (
        select 1 from trainer_workspace_private.session_logs l
        where l.id = p_id and l.assignment_id = relationship.id
            and (l.session_date, l.start_time, l.note) is not distinct from (p_date, p_time, clean_note)
    ) then
        raise exception 'This save does not match the original session. Reload the log before trying again.' using errcode = '22023';
    end if;
    return true;
end;
$$;

create function public.gruntr_owner_client_session_counts() returns jsonb
language sql stable set search_path = '' as $$ select trainer_workspace_private.owner_session_counts(); $$;
create function public.gruntr_owner_save_client_session_counts(
    p_assignment_id uuid, p_program_id uuid, p_previous_used integer, p_previous_total integer,
    p_used integer, p_total integer
) returns boolean language sql set search_path = '' as $$
    select trainer_workspace_private.save_owner_session_counts(
        p_assignment_id, p_program_id, p_previous_used, p_previous_total, p_used, p_total
    );
$$;
create function public.gruntr_trainer_client_session_logs(
    p_assignment_id uuid, p_before_date date default null, p_before_id uuid default null
) returns jsonb language sql stable set search_path = '' as $$
    select trainer_workspace_private.list_session_logs(p_assignment_id, p_before_date, p_before_id);
$$;
create function public.gruntr_trainer_add_session_log(
    p_assignment_id uuid, p_id uuid, p_date date, p_time time default null, p_note text default null
) returns boolean language sql set search_path = '' as $$
    select trainer_workspace_private.add_session_log(p_assignment_id, p_id, p_date, p_time, p_note);
$$;

revoke all on function trainer_workspace_private.owner_session_counts(),
    trainer_workspace_private.save_owner_session_counts(uuid, uuid, integer, integer, integer, integer),
    trainer_workspace_private.list_session_logs(uuid, date, uuid),
    trainer_workspace_private.add_session_log(uuid, uuid, date, time, text),
    public.gruntr_owner_client_session_counts(),
    public.gruntr_owner_save_client_session_counts(uuid, uuid, integer, integer, integer, integer),
    public.gruntr_trainer_client_session_logs(uuid, date, uuid),
    public.gruntr_trainer_add_session_log(uuid, uuid, date, time, text)
from public, anon, authenticated;

grant execute on function trainer_workspace_private.owner_session_counts(),
    trainer_workspace_private.save_owner_session_counts(uuid, uuid, integer, integer, integer, integer),
    trainer_workspace_private.list_session_logs(uuid, date, uuid),
    trainer_workspace_private.add_session_log(uuid, uuid, date, time, text),
    public.gruntr_owner_client_session_counts(),
    public.gruntr_owner_save_client_session_counts(uuid, uuid, integer, integer, integer, integer),
    public.gruntr_trainer_client_session_logs(uuid, date, uuid),
    public.gruntr_trainer_add_session_log(uuid, uuid, date, time, text)
to authenticated;
