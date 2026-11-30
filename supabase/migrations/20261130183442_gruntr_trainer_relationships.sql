-- Trainer invitations and relationships are separate from the owner Coach role
-- and from existing membership and Studio API permissions.
create schema trainer_workspace_private;
revoke all on schema trainer_workspace_private from public, anon, authenticated;
grant usage on schema trainer_workspace_private to authenticated;

create table trainer_workspace_private.trainers (
    id uuid primary key references auth.users(id) on delete cascade,
    email text not null,
    display_name text not null check (char_length(display_name) between 1 and 100),
    studio_name text check (studio_name is null or char_length(studio_name) between 1 and 100),
    enabled boolean not null default true,
    approved_by uuid references auth.users(id) on delete set null,
    approved_at timestamptz not null default now()
);

create unique index trainers_one_enabled_per_email on trainer_workspace_private.trainers(email) where enabled;

create table trainer_workspace_private.invitations (
    id uuid primary key default gen_random_uuid(),
    trainer_id uuid not null references trainer_workspace_private.trainers(id) on delete cascade,
    email text not null,
    token_hash text not null unique,
    created_at timestamptz not null default now(),
    expires_at timestamptz not null default (now() + interval '7 days'),
    accepted_at timestamptz,
    revoked_at timestamptz
);

create index trainer_invitations_by_trainer on trainer_workspace_private.invitations(trainer_id, created_at desc);

create table trainer_workspace_private.assignments (
    id uuid primary key default gen_random_uuid(),
    trainer_id uuid not null references trainer_workspace_private.trainers(id) on delete cascade,
    client_id uuid not null references auth.users(id) on delete cascade,
    client_email text not null,
    assigned_at timestamptz not null default now(),
    ended_at timestamptz,
    ended_by uuid references auth.users(id) on delete set null,
    check (client_id <> trainer_id)
);

create unique index trainer_assignments_one_active on trainer_workspace_private.assignments(client_id) where ended_at is null;
create unique index trainer_assignments_one_active_email on trainer_workspace_private.assignments(client_email) where ended_at is null;
create index trainer_assignments_trainer on trainer_workspace_private.assignments(trainer_id, assigned_at desc);
create index trainer_assignments_client on trainer_workspace_private.assignments(client_id);
create index trainer_assignments_ended_by on trainer_workspace_private.assignments(ended_by) where ended_by is not null;
create index trainers_approved_by on trainer_workspace_private.trainers(approved_by) where approved_by is not null;

alter table trainer_workspace_private.trainers enable row level security;
alter table trainer_workspace_private.invitations enable row level security;
alter table trainer_workspace_private.assignments enable row level security;

revoke all on all tables in schema trainer_workspace_private from public, anon, authenticated;

create function trainer_workspace_private.verified_email(p_user_id uuid) returns text
language sql stable set search_path = '' as $$
    select lower(btrim(account.email))
    from auth.users account
    where account.id = p_user_id
        and nullif(btrim(account.email), '') is not null
        and account.email_confirmed_at is not null and account.deleted_at is null
        and not coalesce(account.is_anonymous, false)
        and coalesce(account.banned_until <= now(), true)
        and not exists (
            select 1 from auth.users duplicate
            where duplicate.id <> account.id and lower(btrim(duplicate.email)) = lower(btrim(account.email))
                and duplicate.email_confirmed_at is not null and duplicate.deleted_at is null
                and not coalesce(duplicate.is_anonymous, false)
        );
$$;

create function trainer_workspace_private.require_verified_email() returns text
language plpgsql stable set search_path = '' as $$
declare
    actor_email text := trainer_workspace_private.verified_email(auth.uid());
begin
    if actor_email is null or actor_email is distinct from lower(btrim(auth.jwt() ->> 'email')) then
        raise exception 'Sign in with a verified email address.' using errcode = '42501';
    end if;
    return actor_email;
end;
$$;

create function trainer_workspace_private.require_trainer() returns trainer_workspace_private.trainers
language plpgsql stable set search_path = '' as $$
declare
    actor_email text := trainer_workspace_private.require_verified_email();
    trainer trainer_workspace_private.trainers;
begin
    select t.* into trainer from trainer_workspace_private.trainers t
    where t.id = auth.uid() and t.email = actor_email and t.enabled;
    if not found then
        raise exception 'This account needs trainer approval.' using errcode = '42501';
    end if;
    return trainer;
end;
$$;

create function trainer_workspace_private.require_assignment(p_assignment_id uuid) returns trainer_workspace_private.assignments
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

create function trainer_workspace_private.lock_assignment(p_assignment_id uuid) returns trainer_workspace_private.assignments
language plpgsql set search_path = '' as $$
declare
    relationship trainer_workspace_private.assignments := trainer_workspace_private.require_assignment(p_assignment_id);
begin
    -- Keep relationship changes ordered with writes using this permission.
    perform 1 from auth.users u where u.id in (relationship.client_id, relationship.trainer_id) order by u.id for share;
    perform 1 from trainer_workspace_private.trainers t where t.id = relationship.trainer_id for share;
    perform 1 from trainer_workspace_private.assignments a where a.id = relationship.id for share;
    return trainer_workspace_private.require_assignment(p_assignment_id);
end;
$$;

create function trainer_workspace_private.require_assigned_client(p_client_user_id uuid) returns text
language plpgsql stable set search_path = '' as $$
declare
    trainer trainer_workspace_private.trainers := trainer_workspace_private.require_trainer();
    assignment_id uuid;
begin
    select a.id into assignment_id from trainer_workspace_private.assignments a
    where a.trainer_id = trainer.id and a.client_id = p_client_user_id and a.ended_at is null;
    return (trainer_workspace_private.require_assignment(assignment_id)).client_email;
end;
$$;

create function trainer_workspace_private.lock_assigned_client(p_client_user_id uuid) returns text
language plpgsql set search_path = '' as $$
declare
    trainer trainer_workspace_private.trainers := trainer_workspace_private.require_trainer();
    assignment_id uuid;
begin
    select a.id into assignment_id from trainer_workspace_private.assignments a
    where a.trainer_id = trainer.id and a.client_id = p_client_user_id and a.ended_at is null;
    return (trainer_workspace_private.lock_assignment(assignment_id)).client_email;
end;
$$;

-- The native coach roster can show a verified trainer's own workspace identity
-- without requesting their roster or granting the web trainer role to that app.
create function trainer_workspace_private.my_identity() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
    trainer trainer_workspace_private.trainers := trainer_workspace_private.require_trainer();
begin
    return jsonb_build_object('id', trainer.id, 'display_name', trainer.display_name, 'studio_name', trainer.studio_name);
end;
$$;

create function trainer_workspace_private.trainer_home() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
    trainer trainer_workspace_private.trainers := trainer_workspace_private.require_trainer();
begin
    return jsonb_build_object(
        'trainer', jsonb_build_object('id', trainer.id, 'display_name', trainer.display_name, 'studio_name', trainer.studio_name),
        'clients', (
            select coalesce(jsonb_agg(jsonb_build_object(
                'id', a.client_id, 'assignment_id', a.id, 'email', a.client_email,
                'display_name', p.client_name, 'assigned_at', a.assigned_at
            ) order by lower(p.client_name), a.client_id), '[]'::jsonb)
            from trainer_workspace_private.assignments a
            join public.client_programs p on lower(p.client_email) = a.client_email and p.active and p.client_archived is not true
            where a.trainer_id = trainer.id and a.ended_at is null and a.client_email = trainer_workspace_private.verified_email(a.client_id)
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

create function trainer_workspace_private.create_invite(p_email text) returns jsonb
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

create function trainer_workspace_private.cancel_invite(p_invite_id uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
    trainer trainer_workspace_private.trainers := trainer_workspace_private.require_trainer();
begin
    update trainer_workspace_private.invitations i set revoked_at = now()
    where i.id = p_invite_id and i.trainer_id = trainer.id and i.accepted_at is null and i.revoked_at is null;
    return found;
end;
$$;

create function trainer_workspace_private.find_invite(p_token text) returns trainer_workspace_private.invitations
language plpgsql stable set search_path = '' as $$
declare
    actor_email text := trainer_workspace_private.require_verified_email();
    invitation trainer_workspace_private.invitations;
begin
    if p_token is null or char_length(p_token) <> 75 or p_token !~ '^gr_trainer_[0-9a-f]{64}$' then
        raise exception 'This invitation is unavailable for this account.' using errcode = '42501';
    end if;

    select i.* into invitation
    from trainer_workspace_private.invitations i
    join trainer_workspace_private.trainers t on t.id = i.trainer_id and t.enabled
    where i.token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex')
        and i.email = actor_email and i.accepted_at is null and i.revoked_at is null
        and i.expires_at > now() and t.email = trainer_workspace_private.verified_email(t.id);
    if not found then
        raise exception 'This invitation is unavailable for this account.' using errcode = '42501';
    end if;
    return invitation;
end;
$$;

create function trainer_workspace_private.invite_info(
    invitation trainer_workspace_private.invitations
) returns jsonb
language sql stable set search_path = '' as $$
    select jsonb_build_object(
        'id', invitation.id, 'trainer_id', t.id, 'trainer_name', t.display_name,
        'studio_name', t.studio_name, 'expires_at', invitation.expires_at
    )
    from trainer_workspace_private.trainers t where t.id = invitation.trainer_id;
$$;

create function trainer_workspace_private.invite_preview(p_token text) returns jsonb
language sql stable security definer set search_path = '' as $$
    select trainer_workspace_private.invite_info(trainer_workspace_private.find_invite(p_token));
$$;

create function trainer_workspace_private.accept_invite(p_token text) returns jsonb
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

    insert into trainer_workspace_private.assignments (trainer_id, client_id, client_email)
    values (invitation.trainer_id, actor_id, actor_email) returning id into assignment_id;

    update trainer_workspace_private.invitations i set accepted_at = now() where i.id = invitation.id;
    return trainer_workspace_private.invite_info(invitation) || jsonb_build_object('assignment_id', assignment_id);
end;
$$;

create function trainer_workspace_private.my_assignment() returns jsonb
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
        where a.client_id = auth.uid() and a.client_email = actor_email and a.ended_at is null
            and t.email = trainer_workspace_private.verified_email(t.id)
    );
end;
$$;

create function trainer_workspace_private.end_assignment(p_assignment_id uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
    actor_email text := trainer_workspace_private.require_verified_email();
    actor_id uuid := auth.uid();
    is_owner boolean := spotter_private.can_review_photos();
begin
    update trainer_workspace_private.assignments a
    set ended_at = now(), ended_by = actor_id
    where a.id = p_assignment_id and a.ended_at is null and (
        is_owner or a.client_id = actor_id or (
            a.trainer_id = actor_id and exists (
                select 1 from trainer_workspace_private.trainers t
                where t.id = actor_id and t.enabled and t.email = actor_email
            )
        )
    );
    return found;
end;
$$;

create function trainer_workspace_private.owner_set_trainer(
    p_email text, p_display_name text, p_studio_name text, p_enabled boolean
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
    trainer_email text := lower(btrim(p_email));
    display_name text := btrim(p_display_name);
    studio_name text := nullif(btrim(p_studio_name), '');
    trainer_account uuid;
    previous_trainer_email text;
    trainer trainer_workspace_private.trainers;
begin
    perform spotter_private.require_gruntr_owner();
    if trainer_email is null or char_length(trainer_email) > 254 or p_enabled is null
        or display_name is null or char_length(display_name) not between 1 and 100
        or display_name ~ '[[:cntrl:]]' or char_length(studio_name) > 100 or studio_name ~ '[[:cntrl:]]' then
        raise exception 'Enter a trainer email and display name.' using errcode = '22023';
    end if;

    if p_enabled then
        select u.id into trainer_account from auth.users u
        where lower(btrim(u.email)) = trainer_email and trainer_workspace_private.verified_email(u.id) = trainer_email
        for share;
        if trainer_account is null or trainer_account = auth.uid()
            or exists (
                select 1 from trainer_workspace_private.assignments a where a.client_id = trainer_account and a.ended_at is null
            ) then
            raise exception 'The trainer needs a separate verified GRUNTR account without an active client connection.' using errcode = '22023';
        end if;

        select t.email into previous_trainer_email from trainer_workspace_private.trainers t
        where t.id = trainer_account for update;
        if previous_trainer_email is not null and previous_trainer_email <> trainer_email then
            update trainer_workspace_private.invitations i set revoked_at = now()
            where i.trainer_id = trainer_account and i.revoked_at is null and i.accepted_at is null;
            update trainer_workspace_private.assignments a set ended_at = now(), ended_by = auth.uid()
            where a.trainer_id = trainer_account and a.ended_at is null;
        end if;

        insert into trainer_workspace_private.trainers (id, email, display_name, studio_name, enabled, approved_by, approved_at)
        values (trainer_account, trainer_email, display_name, studio_name, true, auth.uid(), now())
        on conflict (id) do update set email = excluded.email, display_name = excluded.display_name,
            studio_name = excluded.studio_name, enabled = true, approved_by = excluded.approved_by, approved_at = excluded.approved_at
        returning * into trainer;
    else
        update trainer_workspace_private.trainers t set enabled = false
        where t.email = trainer_email and t.enabled returning * into trainer;
        if not found then
            raise exception 'This trainer is not enabled.' using errcode = '22023';
        end if;

        update trainer_workspace_private.invitations i set revoked_at = now()
        where i.trainer_id = trainer.id and i.revoked_at is null and i.accepted_at is null;

        update trainer_workspace_private.assignments a set ended_at = now(), ended_by = auth.uid()
        where a.trainer_id = trainer.id and a.ended_at is null;
    end if;

    return jsonb_build_object('id', trainer.id, 'email', trainer.email, 'display_name', trainer.display_name,
        'studio_name', trainer.studio_name, 'enabled', trainer.enabled);
end;
$$;

create function trainer_workspace_private.owner_trainers() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
    perform spotter_private.require_gruntr_owner();

    return jsonb_build_object(
        'trainers', (
            select coalesce(jsonb_agg(jsonb_build_object(
                'id', t.id, 'display_name', t.display_name, 'studio_name', t.studio_name,
                'email', t.email, 'enabled', t.enabled, 'approved_at', t.approved_at
            ) order by lower(t.display_name), t.id), '[]'::jsonb)
            from trainer_workspace_private.trainers t
        ),
        'assignments', (
            select coalesce(jsonb_agg(jsonb_build_object(
                'id', a.id, 'trainer_id', t.id, 'trainer_name', t.display_name, 'client_id', a.client_id,
                'client_email', a.client_email, 'assigned_at', a.assigned_at
            ) order by a.assigned_at desc, a.id), '[]'::jsonb)
            from trainer_workspace_private.assignments a
            join trainer_workspace_private.trainers t on t.id = a.trainer_id
            where a.ended_at is null
        )
    );
end;
$$;

create function public.gruntr_trainer_identity() returns jsonb
language sql stable set search_path = '' as $$ select trainer_workspace_private.my_identity(); $$;
create function public.gruntr_trainer_home() returns jsonb
language sql stable set search_path = '' as $$ select trainer_workspace_private.trainer_home(); $$;
create function public.gruntr_trainer_create_invite(p_email text) returns jsonb
language sql set search_path = '' as $$ select trainer_workspace_private.create_invite(p_email); $$;
create function public.gruntr_trainer_cancel_invite(p_invite_id uuid) returns boolean
language sql set search_path = '' as $$ select trainer_workspace_private.cancel_invite(p_invite_id); $$;
create function public.gruntr_trainer_invite_preview(p_token text) returns jsonb
language sql stable set search_path = '' as $$ select trainer_workspace_private.invite_preview(p_token); $$;
create function public.gruntr_trainer_accept_invite(p_token text) returns jsonb
language sql set search_path = '' as $$ select trainer_workspace_private.accept_invite(p_token); $$;
create function public.gruntr_trainer_my_assignment() returns jsonb
language sql stable set search_path = '' as $$ select trainer_workspace_private.my_assignment(); $$;
create function public.gruntr_trainer_end_assignment(p_assignment_id uuid) returns boolean
language sql set search_path = '' as $$ select trainer_workspace_private.end_assignment(p_assignment_id); $$;
create function public.gruntr_owner_set_trainer(p_email text, p_display_name text, p_studio_name text, p_enabled boolean) returns jsonb
language sql set search_path = '' as $$ select trainer_workspace_private.owner_set_trainer(p_email, p_display_name, p_studio_name, p_enabled); $$;
create function public.gruntr_owner_trainers() returns jsonb
language sql stable set search_path = '' as $$ select trainer_workspace_private.owner_trainers(); $$;

revoke all on all functions in schema trainer_workspace_private from public, anon, authenticated;
grant execute on function trainer_workspace_private.my_identity(), trainer_workspace_private.trainer_home(), trainer_workspace_private.create_invite(text),
    trainer_workspace_private.cancel_invite(uuid), trainer_workspace_private.invite_preview(text),
    trainer_workspace_private.accept_invite(text), trainer_workspace_private.my_assignment(),
    trainer_workspace_private.end_assignment(uuid), trainer_workspace_private.owner_set_trainer(text, text, text, boolean),
    trainer_workspace_private.owner_trainers() to authenticated;

revoke all on function public.gruntr_trainer_identity(), public.gruntr_trainer_home(), public.gruntr_trainer_create_invite(text), public.gruntr_trainer_cancel_invite(uuid),
    public.gruntr_trainer_invite_preview(text), public.gruntr_trainer_accept_invite(text), public.gruntr_trainer_my_assignment(),
    public.gruntr_trainer_end_assignment(uuid), public.gruntr_owner_set_trainer(text, text, text, boolean), public.gruntr_owner_trainers()
from public, anon, authenticated;
grant execute on function public.gruntr_trainer_identity(), public.gruntr_trainer_home(), public.gruntr_trainer_create_invite(text), public.gruntr_trainer_cancel_invite(uuid),
    public.gruntr_trainer_invite_preview(text), public.gruntr_trainer_accept_invite(text), public.gruntr_trainer_my_assignment(),
    public.gruntr_trainer_end_assignment(uuid), public.gruntr_owner_set_trainer(text, text, text, boolean), public.gruntr_owner_trainers()
to authenticated;
