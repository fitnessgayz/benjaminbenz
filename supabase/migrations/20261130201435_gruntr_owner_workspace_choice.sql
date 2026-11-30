-- The owner uses the same assigned-client workspace as invited trainers.
alter table trainer_workspace_private.trainers add column personal_training_only boolean not null default false;
alter table trainer_workspace_private.assignments add column legacy_owner_link boolean not null default false;

create function trainer_workspace_private.is_personal_training(p_email text) returns boolean
language sql stable set search_path = '' as $$
    select coalesce((
        select program.membership_type = 'personal_training'
        from public.client_programs program
        where lower(btrim(program.client_email)) = p_email
            and program.active and program.client_archived is not true and program.account_type = 'client'
        order by program.updated_at desc nulls last, program.id
        limit 1
    ), false);
$$;

create function trainer_workspace_private.assignment_in_scope(
    p_assignment trainer_workspace_private.assignments, p_personal_training_only boolean
) returns boolean
language plpgsql stable set search_path = '' as $$
begin
    if not p_personal_training_only then return not p_assignment.legacy_owner_link; end if;
    if not trainer_workspace_private.is_personal_training(p_assignment.client_email) then return false; end if;
    if not p_assignment.legacy_owner_link then return true; end if;
    if to_regclass('public.training_coach_client_assignments') is null then return false; end if;
    return exists (
        select 1 from public.training_coach_client_assignments legacy
        where legacy.client_email = p_assignment.client_email and legacy.coach_user_id = p_assignment.trainer_id
    );
end;
$$;

revoke all on function trainer_workspace_private.is_personal_training(text),
    trainer_workspace_private.assignment_in_scope(trainer_workspace_private.assignments, boolean)
    from public, anon, authenticated;

create or replace function trainer_workspace_private.require_trainer() returns trainer_workspace_private.trainers
language plpgsql stable set search_path = '' as $$
declare
    actor_email text := trainer_workspace_private.require_verified_email();
    trainer trainer_workspace_private.trainers;
begin
    select t.* into trainer from trainer_workspace_private.trainers t
    where t.id = auth.uid() and t.email = actor_email and t.enabled
        and (not t.personal_training_only or spotter_private.can_review_photos());
    if not found then
        raise exception 'This account needs trainer approval.' using errcode = '42501';
    end if;
    return trainer;
end;
$$;

create or replace function trainer_workspace_private.require_assignment(p_assignment_id uuid) returns trainer_workspace_private.assignments
language plpgsql stable set search_path = '' as $$
declare
    actor_email text := trainer_workspace_private.require_verified_email();
    relationship trainer_workspace_private.assignments;
begin
    select a.* into relationship
    from trainer_workspace_private.assignments a
    join trainer_workspace_private.trainers t on t.id = a.trainer_id and t.enabled
    where a.id = p_assignment_id and a.ended_at is null
        and (a.trainer_id = auth.uid() or a.client_id = auth.uid())
        and t.email = trainer_workspace_private.verified_email(t.id)
        and (a.trainer_id <> auth.uid() or not t.personal_training_only or spotter_private.can_review_photos())
        and trainer_workspace_private.assignment_in_scope(a, t.personal_training_only)
        and a.client_email = trainer_workspace_private.verified_email(a.client_id)
        and (case when a.trainer_id = auth.uid() then t.email else a.client_email end) = actor_email
        and exists (
            select 1 from public.client_programs p
            where lower(p.client_email) = a.client_email and p.active and p.client_archived is not true
        );
    if not found then
        raise exception 'This client connection is unavailable.' using errcode = '42501';
    end if;
    return relationship;
end;
$$;

create or replace function trainer_workspace_private.trainer_home() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
    trainer trainer_workspace_private.trainers := trainer_workspace_private.require_trainer();
begin
    return jsonb_build_object(
        'trainer', jsonb_build_object('id', trainer.id, 'display_name', trainer.display_name, 'studio_name', trainer.studio_name,
            'owner_workspace', trainer.personal_training_only),
        'clients', (
            select coalesce(jsonb_agg(jsonb_build_object(
                'id', a.client_id, 'assignment_id', a.id, 'email', a.client_email,
                'display_name', p.client_name, 'assigned_at', a.assigned_at
            ) order by lower(p.client_name), a.client_id), '[]'::jsonb)
            from trainer_workspace_private.assignments a
            join public.client_programs p on lower(p.client_email) = a.client_email and p.active and p.client_archived is not true
            where a.trainer_id = trainer.id and a.ended_at is null and a.client_email = trainer_workspace_private.verified_email(a.client_id)
                and trainer_workspace_private.assignment_in_scope(a, trainer.personal_training_only)
        ),
        'invites', (
            select coalesce(jsonb_agg(jsonb_build_object(
                'id', i.id, 'email', i.email, 'created_at', i.created_at, 'expires_at', i.expires_at,
                'state', case
                    when i.accepted_at is not null then 'accepted'
                    when i.revoked_at is not null then 'cancelled'
                    when i.expires_at <= now() then 'expired'
                    else 'pending'
                end
            ) order by i.created_at desc, i.id), '[]'::jsonb)
            from (select * from trainer_workspace_private.invitations where trainer_id = trainer.id order by created_at desc, id limit 100) i
        )
    );
end;
$$;

create or replace function trainer_workspace_private.create_invite(p_email text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
    trainer trainer_workspace_private.trainers := trainer_workspace_private.require_trainer();
    invited_email text := lower(btrim(p_email));
    token text := 'gr_trainer_' || replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
    invitation trainer_workspace_private.invitations;
begin
    if invited_email is null or char_length(invited_email) > 254
        or invited_email !~ '^[^[:space:]@,;<>]+@[^[:space:]@,;<>]+\.[^[:space:]@,;<>]+$'
        or invited_email = trainer.email then
        raise exception 'Enter a valid client email.' using errcode = '22023';
    end if;
    if trainer.personal_training_only and not trainer_workspace_private.is_personal_training(invited_email) then
        raise exception 'Set this client up as Personal Training before inviting them.' using errcode = '22023';
    end if;
    perform 1 from trainer_workspace_private.trainers t where t.id = trainer.id for update;
    trainer := trainer_workspace_private.require_trainer();

    update trainer_workspace_private.invitations i set revoked_at = now()
    where i.trainer_id = trainer.id and i.email = invited_email
        and i.accepted_at is null and i.revoked_at is null and i.expires_at > now();

    insert into trainer_workspace_private.invitations (trainer_id, email, token_hash)
    values (trainer.id, invited_email, encode(sha256(convert_to(token, 'UTF8')), 'hex'))
    returning * into invitation;

    return jsonb_build_object(
        'id', invitation.id, 'email', invitation.email, 'created_at', invitation.created_at,
        'expires_at', invitation.expires_at, 'token', token
    );
end;
$$;

create or replace function trainer_workspace_private.accept_invite(p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
    invitation trainer_workspace_private.invitations := trainer_workspace_private.find_invite(p_token);
    actor_id uuid := auth.uid();
    actor_email text;
    name text;
    assignment_id uuid;
begin
    -- Trainer disable, invite replacement, and simultaneous acceptances cannot
    -- consume the same invitation or attach a second trainer.
    select left(btrim(regexp_replace(
        coalesce(account.raw_user_meta_data ->> 'full_name', account.raw_user_meta_data ->> 'display_name', ''),
        '[[:cntrl:]]', '', 'g'
    )), 100) into name from auth.users account where account.id = actor_id for update;
    perform 1 from trainer_workspace_private.trainers t where t.id = invitation.trainer_id for share;
    perform 1 from trainer_workspace_private.invitations i where i.id = invitation.id for update;
    invitation := trainer_workspace_private.find_invite(p_token);
    actor_email := trainer_workspace_private.require_verified_email();

    if trainer_workspace_private.verified_email(actor_id) is distinct from actor_email
        or actor_id = invitation.trainer_id
        or spotter_private.can_review_photos()
        or exists (select 1 from trainer_workspace_private.trainers t where t.id = actor_id and t.enabled) then
        raise exception 'This account cannot accept a client invitation.' using errcode = '42501';
    end if;

    -- A confirmed email change has already removed access through the previous
    -- relationship. End it before recording consent for the new address.
    update trainer_workspace_private.assignments a set ended_at = now(), ended_by = actor_id
    where a.client_id = actor_id and a.ended_at is null and a.client_email <> actor_email;

    if exists (select 1 from trainer_workspace_private.assignments a where a.client_id = actor_id and a.ended_at is null) then
        raise exception 'End the current trainer connection before accepting a new one.' using errcode = '23505';
    end if;

    if not exists (select 1 from public.client_programs p where lower(p.client_email) = actor_email) then
        insert into public.client_programs (client_email, client_name, program_title, account_type, membership_type)
        values (actor_email, coalesce(nullif(name, ''), 'GRUNTR client'), 'Training program', 'client', 'app_access_only')
        on conflict (lower(client_email)) where active do nothing;
    end if;

    if not exists (
        select 1 from public.client_programs p
        where lower(p.client_email) = actor_email and p.active and p.client_archived is not true
    ) then
        raise exception 'This client account is unavailable.' using errcode = '42501';
    end if;

    if exists (
        select 1 from trainer_workspace_private.trainers t
        where t.id = invitation.trainer_id and t.personal_training_only
    ) and not trainer_workspace_private.is_personal_training(actor_email) then
        raise exception 'This invitation requires an active Personal Training account.' using errcode = '42501';
    end if;

    insert into trainer_workspace_private.assignments (trainer_id, client_id, client_email)
    values (invitation.trainer_id, actor_id, actor_email) returning id into assignment_id;

    update trainer_workspace_private.invitations i set accepted_at = now() where i.id = invitation.id;
    return trainer_workspace_private.invite_info(invitation) || jsonb_build_object('assignment_id', assignment_id);
end;
$$;

create or replace function trainer_workspace_private.end_assignment(p_assignment_id uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
    actor_email text := trainer_workspace_private.require_verified_email();
    actor_id uuid := auth.uid();
    is_owner boolean := spotter_private.can_review_photos();
    ended trainer_workspace_private.assignments;
begin
    update trainer_workspace_private.assignments a
    set ended_at = now(), ended_by = actor_id
    where a.id = p_assignment_id and a.ended_at is null and (
        is_owner or a.client_id = actor_id or (
            a.trainer_id = actor_id and exists (
                select 1 from trainer_workspace_private.trainers t
                where t.id = actor_id and t.enabled and t.email = actor_email
                  and not t.personal_training_only
            )
        )
    ) returning * into ended;
    if not found then return false; end if;
    if ended.legacy_owner_link and to_regclass('public.training_coach_client_assignments') is not null then
        delete from public.training_coach_client_assignments legacy
        where legacy.client_email = ended.client_email and legacy.coach_user_id = ended.trainer_id;
    end if;
    return true;
end;
$$;

create or replace function trainer_workspace_private.my_assignment() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
    actor_email text := trainer_workspace_private.require_verified_email();
begin
    return (
        select jsonb_build_object(
            'id', a.id, 'trainer_id', t.id, 'trainer_name', t.display_name,
            'studio_name', t.studio_name, 'assigned_at', a.assigned_at, 'program_id', p.id
        )
        from trainer_workspace_private.assignments a
        join trainer_workspace_private.trainers t on t.id = a.trainer_id and t.enabled
        join lateral (
            select p.id from public.client_programs p
            where lower(p.client_email) = a.client_email and p.active and p.client_archived is not true
            order by p.updated_at desc nulls last, p.id limit 1
        ) p on true
        where trainer_workspace_private.assignment_in_scope(a, t.personal_training_only)
            and a.client_id = auth.uid() and a.client_email = actor_email and a.ended_at is null
            and t.email = trainer_workspace_private.verified_email(t.id)
    );
end;
$$;

create or replace function trainer_workspace_private.recent_activity()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  account trainer_workspace_private.trainers := trainer_workspace_private.require_trainer();
begin
  return (
    with assigned as (
      select a.client_id, a.client_email, a.assigned_at,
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
        and trainer_workspace_private.assignment_in_scope(a, account.personal_training_only)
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
      ) w on true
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
      ) c on true
    )
    select coalesce(jsonb_agg(jsonb_build_object(
      'client_id', e.client_id, 'display_name', e.display_name, 'kind', e.kind,
      'title', e.title, 'date', e.item_date, 'logged_by', e.logged_by
    ) order by e.logged_at desc, e.client_id, e.kind, e.item_key), '[]'::jsonb)
    from (select * from events order by logged_at desc, client_id, kind, item_key limit 20) e
  );
end;
$$;

create or replace function trainer_workspace_private.connection_message_inbox()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_trainer trainer_workspace_private.trainers;
begin
  v_trainer := trainer_workspace_private.require_trainer();
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
      'assignment_id', a.id, 'unread_count', summary.unread_count, 'latest_at', summary.latest_at
    ) order by summary.latest_at desc nulls last, a.id), '[]'::jsonb)
    from trainer_workspace_private.assignments a
    left join trainer_workspace_private.connection_message_cursors c
      on c.assignment_id = a.id and c.viewer_role = 'trainer'
    cross join lateral (
      select max(m.created_at) as latest_at,
        count(*) filter (where m.sender_role = 'client' and m.id > coalesce(c.through_id, 0)) as unread_count
      from trainer_workspace_private.connection_messages m where m.assignment_id = a.id
    ) summary
    where a.trainer_id = v_trainer.id and a.ended_at is null
      and trainer_workspace_private.assignment_in_scope(a, v_trainer.personal_training_only)
      and a.client_email = trainer_workspace_private.verified_email(a.client_id)
      and exists (
        select 1 from public.client_programs p
        where lower(p.client_email) = a.client_email and p.active and p.client_archived is not true
      )
  );
end;
$$;

create or replace function trainer_workspace_private.guard_legacy_assignment_overlap()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  email_key text := lower(btrim(new.client_email));
begin
  if tg_table_schema = 'trainer_workspace_private' and tg_table_name = 'assignments' then
    if new.ended_at is not null
      or to_regclass('public.training_coach_client_assignments') is null then
      return new;
    end if;

    perform pg_advisory_xact_lock(hashtextextended('gruntr-trainer:' || email_key, 0));
    -- A legacy assignment remains reserved while its trainer registration
    -- is paused. Its release must happen through the legacy owner workflow.
    if exists (
      select 1 from public.training_coach_client_assignments legacy
      where legacy.client_email = email_key
        and not (new.legacy_owner_link and new.trainer_id = auth.uid()
          and legacy.coach_user_id = new.trainer_id and spotter_private.can_review_photos())
    ) then
      raise exception 'This trainer connection is unavailable. Ask the GRUNTR owner to review it.'
        using errcode = '22023';
    end if;
  elsif tg_table_schema = 'public' and tg_table_name = 'training_coach_client_assignments' then
    perform pg_advisory_xact_lock(hashtextextended('gruntr-trainer:' || email_key, 0));

    if exists (
      select 1 from trainer_workspace_private.assignments assignment
      where assignment.client_email = email_key and assignment.ended_at is null
    ) then
      -- The legacy membership trigger tries to assign the sole GCoach trainer
      -- as a side effect. Keep the membership write and omit that auto-insert.
      if tg_op = 'INSERT' and pg_trigger_depth() > 1 then
        return null;
      end if;
      raise exception 'This trainer connection is unavailable. Ask the GRUNTR owner to review it.'
        using errcode = '22023';
    end if;
  else
    raise exception 'Unexpected trainer relationship table.' using errcode = '39P01';
  end if;
  return new;
end;
$$;

create function trainer_workspace_private.prepare_owner_gcoach() returns boolean
language plpgsql security definer set search_path = '' as $$
declare
    owner_id uuid := auth.uid();
    owner_email text;
    owner_name text;
begin
    perform spotter_private.require_gruntr_owner();
    owner_email := trainer_workspace_private.require_verified_email();
    select left(nullif(btrim(regexp_replace(
        coalesce(u.raw_user_meta_data ->> 'full_name', u.raw_user_meta_data ->> 'display_name', ''),
        '[[:cntrl:]]', '', 'g')), ''), 100)
      into owner_name from auth.users u where u.id = owner_id;
    insert into trainer_workspace_private.trainers (id, email, display_name, approved_by, personal_training_only)
    values (owner_id, owner_email, coalesce(owner_name, 'Benjamin'), owner_id, true)
    on conflict (id) do update set email = excluded.email, personal_training_only = true
    where trainer_workspace_private.trainers.enabled;

    perform trainer_workspace_private.require_trainer();
    if to_regclass('public.training_coach_client_assignments') is null then return true; end if;

    -- Keep the native coach assignments intact. Web access to the linked row
    -- is evaluated against that same owner assignment on every read or write.
    update trainer_workspace_private.assignments a
    set ended_at = now(), ended_by = owner_id
    where a.trainer_id = owner_id and a.legacy_owner_link and a.ended_at is null
      and not trainer_workspace_private.assignment_in_scope(a, true);

    insert into trainer_workspace_private.assignments (
        trainer_id, client_id, client_email, assigned_at, legacy_owner_link
    )
    select owner_id, u.id, legacy.client_email, coalesce(legacy.assigned_at, now()), true
    from public.training_coach_client_assignments legacy
    join auth.users u on lower(btrim(u.email)) = legacy.client_email
    where legacy.coach_user_id = owner_id and u.id <> owner_id
      and trainer_workspace_private.verified_email(u.id) = legacy.client_email
      and trainer_workspace_private.is_personal_training(legacy.client_email)
      and not exists (
          select 1 from trainer_workspace_private.assignments a
          where a.ended_at is null and (a.client_id = u.id or a.client_email = legacy.client_email)
      )
    order by legacy.client_email
    on conflict do nothing;
    return true;
end;
$$;

create function trainer_workspace_private.owner_app_users(p_search text, p_after uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
    search text := lower(btrim(left(coalesce(p_search, ''), 100)));
begin
    perform spotter_private.require_gruntr_owner();
    return (
        with page as (
            select u.id, lower(btrim(u.email)) as email, p.client_name as display_name
            from auth.users u
            join lateral (
                select pr.client_name, pr.membership_type
                from public.client_programs pr
                where lower(btrim(pr.client_email)) = lower(btrim(u.email))
                  and pr.active and pr.client_archived is not true and pr.account_type = 'client'
                order by pr.updated_at desc nulls last, pr.id
                limit 1
            ) p on p.membership_type = 'app_access_only'
            where u.id <> auth.uid() and (p_after is null or u.id > p_after)
              and trainer_workspace_private.verified_email(u.id) = lower(btrim(u.email))
              and not exists (select 1 from trainer_workspace_private.trainers t where t.id = u.id and t.enabled)
              and not exists (select 1 from trainer_workspace_private.assignments a where a.client_id = u.id and a.ended_at is null)
              and (search = '' or strpos(lower(concat_ws(' ', p.client_name, u.email)), search) > 0)
            order by u.id
            limit 51
        ), numbered as (
            select page.*, row_number() over (order by page.id) as position from page
        )
        select jsonb_build_object(
            'users', coalesce(jsonb_agg(jsonb_build_object(
                'id', id, 'email', email, 'display_name', display_name
            ) order by id) filter (where position <= 50), '[]'::jsonb),
            'next_cursor', case when count(*) > 50 then (select id from numbered where position = 50) end
        ) from numbered
    );
end;
$$;

create function trainer_workspace_private.owner_gcoach_trainers() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
    perform spotter_private.require_gruntr_owner();
    return (
        select coalesce(jsonb_agg(jsonb_build_object(
            'email', t.email, 'display_name', t.display_name, 'studio_name', t.studio_name
        ) order by lower(t.display_name), t.id), '[]'::jsonb)
        from trainer_workspace_private.trainers t
        where t.enabled and not t.personal_training_only
          and trainer_workspace_private.verified_email(t.id) = t.email
    );
end;
$$;

create table trainer_workspace_private.trainer_access_invites (
    email text primary key,
    display_name text not null,
    studio_name text check (studio_name is null or char_length(studio_name) between 1 and 100),
    invited_by uuid references auth.users(id) on delete cascade not null,
    expires_at timestamptz not null,
    accepted_at timestamptz
);
alter table trainer_workspace_private.trainer_access_invites enable row level security;
revoke all on trainer_workspace_private.trainer_access_invites from public, anon, authenticated;

create function trainer_workspace_private.normalize_studio_name(p_studio_name text) returns text
language plpgsql immutable set search_path = '' as $$
declare
    cleaned text := nullif(btrim(p_studio_name), '');
begin
    if char_length(cleaned) > 100 or cleaned ~ '[[:cntrl:]]' then
        raise exception 'Use up to 100 characters for the studio or company name.' using errcode = '22023';
    end if;
    return cleaned;
end;
$$;
revoke all on function trainer_workspace_private.normalize_studio_name(text) from public, anon, authenticated;

create function trainer_workspace_private.owner_invite_trainer(p_email text, p_name text, p_studio_name text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
    invite_email text := lower(btrim(p_email));
    invite_name text := btrim(p_name);
    invite_studio_name text;
    invite_expiry timestamptz := now() + interval '7 days';
begin
    perform spotter_private.require_gruntr_owner();
    if invite_email is null or length(invite_email) > 254 or
       invite_email !~ '^[^[:space:]@,;<>]+@[^[:space:]@,;<>]+\.[^[:space:]@,;<>]+$' or
       invite_email = trainer_workspace_private.require_verified_email() or
       invite_name is null or length(invite_name) not between 1 and 100 or invite_name ~ '[[:cntrl:]]' then
        raise exception 'Enter a valid trainer name and email.' using errcode = '22023';
    end if;
    if exists (select 1 from trainer_workspace_private.trainers t where t.email = invite_email and t.enabled) then
        raise exception 'This trainer already has access.' using errcode = '23505';
    end if;
    invite_studio_name := trainer_workspace_private.normalize_studio_name(p_studio_name);
    insert into trainer_workspace_private.trainer_access_invites (email, display_name, studio_name, invited_by, expires_at)
    values (invite_email, invite_name, invite_studio_name, auth.uid(), invite_expiry)
    on conflict (email) do update set display_name = excluded.display_name, studio_name = excluded.studio_name,
        invited_by = excluded.invited_by, expires_at = excluded.expires_at, accepted_at = null;
    return jsonb_build_object('email', invite_email, 'expires_at', invite_expiry);
end;
$$;

create function trainer_workspace_private.claim_trainer_access() returns boolean
language plpgsql security definer set search_path = '' as $$
declare
    actor_id uuid := auth.uid();
    actor_email text := trainer_workspace_private.require_verified_email();
    invite trainer_workspace_private.trainer_access_invites;
begin
    perform 1 from auth.users where id = actor_id for update;
    if actor_email is distinct from trainer_workspace_private.require_verified_email() then return false; end if;
    select i.* into invite from trainer_workspace_private.trainer_access_invites i
    where i.email = actor_email and i.accepted_at is null and i.expires_at > now() for update;
    if not found then return false; end if;
    if exists (select 1 from trainer_workspace_private.assignments a where a.client_id = actor_id and a.ended_at is null) then
        raise exception 'End your client connection before accepting trainer access.' using errcode = '42501';
    end if;

    insert into trainer_workspace_private.trainers as trainer (id, email, display_name, studio_name, approved_by)
    values (actor_id, actor_email, invite.display_name, invite.studio_name, invite.invited_by)
    on conflict (id) do update set display_name = excluded.display_name, enabled = true,
        studio_name = coalesce(trainer.studio_name, excluded.studio_name),
        approved_by = excluded.approved_by, approved_at = now()
    where trainer.email = actor_email and not trainer.personal_training_only;
    if not found then return false; end if;
    update trainer_workspace_private.trainer_access_invites set accepted_at = now() where email = actor_email;
    return true;
end;
$$;

create function trainer_workspace_private.set_affiliation(p_studio_name text) returns text
language plpgsql security definer set search_path = '' as $$
declare
    actor trainer_workspace_private.trainers := trainer_workspace_private.require_trainer();
    saved_name text := trainer_workspace_private.normalize_studio_name(p_studio_name);
begin
    update trainer_workspace_private.trainers t set studio_name = saved_name
    where t.id = actor.id and t.email = actor.email and t.enabled;
    if not found then
        raise exception 'This account needs trainer approval.' using errcode = '42501';
    end if;
    return saved_name;
end;
$$;

create function public.gruntr_prepare_owner_gcoach() returns boolean
language sql set search_path = '' as $$ select trainer_workspace_private.prepare_owner_gcoach(); $$;
create function public.gruntr_admin_app_users(p_search text default '', p_after uuid default null) returns jsonb
language sql stable set search_path = '' as $$ select trainer_workspace_private.owner_app_users(p_search, p_after); $$;
create function public.gruntr_admin_gcoach_trainers() returns jsonb
language sql stable set search_path = '' as $$ select trainer_workspace_private.owner_gcoach_trainers(); $$;
create function public.gruntr_admin_invite_trainer(p_email text, p_name text, p_studio_name text default null) returns jsonb
language sql set search_path = '' as $$ select trainer_workspace_private.owner_invite_trainer(p_email, p_name, p_studio_name); $$;
create function public.gruntr_trainer_set_affiliation(p_studio_name text) returns text
language sql set search_path = '' as $$ select trainer_workspace_private.set_affiliation(p_studio_name); $$;
create function public.gruntr_claim_trainer_access() returns boolean
language sql set search_path = '' as $$ select trainer_workspace_private.claim_trainer_access(); $$;

revoke all on function trainer_workspace_private.prepare_owner_gcoach(),
    trainer_workspace_private.owner_app_users(text, uuid), trainer_workspace_private.owner_gcoach_trainers(),
    trainer_workspace_private.owner_invite_trainer(text, text, text), trainer_workspace_private.claim_trainer_access(),
    trainer_workspace_private.set_affiliation(text),
    public.gruntr_prepare_owner_gcoach(), public.gruntr_admin_app_users(text, uuid), public.gruntr_admin_gcoach_trainers(),
    public.gruntr_admin_invite_trainer(text, text, text), public.gruntr_claim_trainer_access(),
    public.gruntr_trainer_set_affiliation(text)
    from public, anon, authenticated;
grant execute on function trainer_workspace_private.prepare_owner_gcoach(),
    trainer_workspace_private.owner_app_users(text, uuid), trainer_workspace_private.owner_gcoach_trainers(),
    trainer_workspace_private.owner_invite_trainer(text, text, text), trainer_workspace_private.claim_trainer_access(),
    trainer_workspace_private.set_affiliation(text),
    public.gruntr_prepare_owner_gcoach(), public.gruntr_admin_app_users(text, uuid), public.gruntr_admin_gcoach_trainers(),
    public.gruntr_admin_invite_trainer(text, text, text), public.gruntr_claim_trainer_access(),
    public.gruntr_trainer_set_affiliation(text) to authenticated;
