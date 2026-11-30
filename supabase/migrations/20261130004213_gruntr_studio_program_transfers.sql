-- A Studio credential is scoped to one verified, coached GRUNTR account.
create schema studio_program_private;
revoke all on schema studio_program_private from public, anon, authenticated, service_role;
grant usage on schema studio_program_private to authenticated, service_role;

create table studio_program_private.links (
    id uuid primary key default gen_random_uuid(),
    client_id uuid not null references auth.users(id) on delete cascade,
    trainer_label text not null,
    token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
    created_at timestamptz not null default clock_timestamp(),
    revoked_at timestamptz
);

create index studio_program_links_by_client on studio_program_private.links(client_id);

create table studio_program_private.transfers (
    link_id uuid not null references studio_program_private.links(id) on delete cascade,
    idempotency_key text not null,
    program_hash text not null,
    assignment_id uuid not null unique default gen_random_uuid(),
    revision text not null,
    previous_program jsonb not null,
    created_at timestamptz not null default clock_timestamp(),
    primary key (link_id, idempotency_key)
);

alter table studio_program_private.links enable row level security;
alter table studio_program_private.transfers enable row level security;
revoke all on studio_program_private.links, studio_program_private.transfers
    from public, anon, authenticated, service_role;

-- The write and its authorization checks share the same transaction and row locks.
create function studio_program_private.active_program(p_client_id uuid) returns public.client_programs
language plpgsql set search_path = '' as $$
declare
    program public.client_programs;
    target_email text;
begin
    select lower(account.email) into target_email from auth.users account
    where account.id = p_client_id
        and account.email_confirmed_at is not null and account.deleted_at is null
        and not coalesce(account.is_anonymous, false)
        and coalesce(account.banned_until <= now(), true)
    for share;
    if not found then
        raise exception 'The linked client is unavailable.' using errcode = 'P0002';
    end if;

    select current_program.* into program from public.client_programs current_program
    where lower(current_program.client_email) = target_email
        and current_program.active and not current_program.client_archived
        and current_program.account_type = 'client'
        and current_program.membership_type in ('personal_training', 'online_training')
    for update;

    if not found then
        raise exception 'The linked client is unavailable.' using errcode = 'P0002';
    end if;
    return program;
end;
$$;

create function studio_program_private.client_candidates() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
    perform spotter_private.require_gruntr_owner();
    return (
        select coalesce(jsonb_agg(jsonb_build_object(
            'client_id', account.id, 'display_name', program.client_name, 'email', account.email
        ) order by lower(program.client_name), lower(account.email), account.id), '[]'::jsonb)
        from auth.users account
        join public.client_programs program on lower(program.client_email) = lower(account.email)
        where account.email_confirmed_at is not null and account.deleted_at is null
            and not coalesce(account.is_anonymous, false)
            and coalesce(account.banned_until <= now(), true)
            and program.active and not program.client_archived and program.account_type = 'client'
            and program.membership_type in ('personal_training', 'online_training')
    );
end;
$$;

create function studio_program_private.owner_links() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
    perform spotter_private.require_gruntr_owner();
    return (
        select coalesce(jsonb_agg(jsonb_build_object(
            'id', link.id, 'client_name', coalesce(program.client_name, 'Client unavailable'),
            'trainer_label', link.trainer_label, 'created_at', link.created_at, 'revoked_at', link.revoked_at
        ) order by link.created_at desc, link.id), '[]'::jsonb)
        from studio_program_private.links link
        join auth.users account on account.id = link.client_id
        left join public.client_programs program on lower(program.client_email) = lower(account.email)
            and program.active and not program.client_archived
    );
end;
$$;

create function studio_program_private.create_link(p_client_id uuid, p_trainer_label text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
    token text;
    trainer_label text := btrim(p_trainer_label);
    link_id uuid;
begin
    perform spotter_private.require_gruntr_owner();
    if p_client_id is null or trainer_label is null or char_length(trainer_label) not between 1 and 100
        or trainer_label ~ '[[:cntrl:]]' then
        raise exception 'Choose a client and enter a trainer label.' using errcode = '22023';
    end if;
    perform studio_program_private.active_program(p_client_id);

    token := 'gr_studio_' || replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
    insert into studio_program_private.links (client_id, trainer_label, token_hash)
    values (p_client_id, trainer_label, encode(sha256(convert_to(token, 'UTF8')), 'hex'))
    returning id into link_id;

    return jsonb_build_object('id', link_id, 'token', token);
end;
$$;

create function studio_program_private.revoke_link(p_link_id uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
    perform spotter_private.require_gruntr_owner();
    update studio_program_private.links set revoked_at = clock_timestamp()
    where id = p_link_id and revoked_at is null;
    return found;
end;
$$;

create function studio_program_private.authorized_link(p_token_hash text) returns studio_program_private.links
language plpgsql set search_path = '' as $$
declare
    link studio_program_private.links;
begin
    if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then
        raise exception 'The Studio credential is invalid or revoked.' using errcode = '28000';
    end if;

    -- Account changes and foreign-key cascades already take the account row first.
    perform 1 from auth.users account
    join studio_program_private.links candidate on candidate.client_id = account.id
    where candidate.token_hash = p_token_hash and candidate.revoked_at is null
    for share of account;
    if not found then
        raise exception 'The Studio credential is invalid or revoked.' using errcode = '28000';
    end if;

    select * into link from studio_program_private.links
    where token_hash = p_token_hash and revoked_at is null
    for update;
    if not found then
        raise exception 'The Studio credential is invalid or revoked.' using errcode = '28000';
    end if;
    return link;
end;
$$;

create function studio_program_private.snapshot(p_program public.client_programs) returns jsonb
language sql immutable set search_path = '' as $$
    select jsonb_build_object(
        'title', p_program.program_title, 'summary', p_program.program_summary, 'workouts', p_program.workouts
    );
$$;

create function studio_program_private.revision(p_program public.client_programs) returns text
language sql immutable set search_path = '' as $$
    select encode(sha256(convert_to(
        jsonb_build_array(p_program.id, studio_program_private.snapshot(p_program))::text, 'UTF8'
    )), 'hex');
$$;

create function studio_program_private.transfer_state(p_token_hash text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
    link studio_program_private.links := studio_program_private.authorized_link(p_token_hash);
    program public.client_programs := studio_program_private.active_program(link.client_id);
begin
    return jsonb_build_object('revision', studio_program_private.revision(program));
end;
$$;

create function studio_program_private.transfer_apply(
    p_token_hash text, p_idempotency_key text, p_expected_revision text, p_program jsonb
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
    link studio_program_private.links := studio_program_private.authorized_link(p_token_hash);
    program public.client_programs;
    receipt studio_program_private.transfers;
    assignment_id uuid;
    next_revision text;
    program_hash text;
    previous_program jsonb;
begin
    if p_idempotency_key is null or p_idempotency_key !~ '^[A-Za-z0-9._-]{1,100}$'
        or p_expected_revision is null or p_expected_revision !~ '^[0-9a-f]{64}$'
        or jsonb_typeof(p_program) is distinct from 'object'
        or jsonb_typeof(p_program -> 'title') is distinct from 'string'
        or jsonb_typeof(p_program -> 'summary') is distinct from 'string'
        or jsonb_typeof(p_program -> 'workouts') is distinct from 'array'
        or p_program - array['title', 'summary', 'workouts'] <> '{}'::jsonb
        or char_length(btrim(p_program ->> 'title')) not between 1 and 120
        or char_length(p_program ->> 'summary') > 1500 then
        raise exception 'Invalid Studio transfer request.' using errcode = '22023';
    end if;
    if jsonb_array_length(p_program -> 'workouts') not between 1 and 7 then
        raise exception 'The program must include between one and seven workouts.' using errcode = '22023';
    end if;

    program := studio_program_private.active_program(link.client_id);
    program_hash := encode(sha256(convert_to(p_program::text, 'UTF8')), 'hex');
    select * into receipt from studio_program_private.transfers
    where link_id = link.id and idempotency_key = p_idempotency_key;
    if found then
        if receipt.program_hash <> program_hash then
            raise exception 'This idempotency key already identifies a different program.' using errcode = '23505';
        end if;
        return jsonb_build_object('assignment_id', receipt.assignment_id, 'revision', receipt.revision, 'replayed', true);
    end if;

    if studio_program_private.revision(program) <> p_expected_revision then
        raise exception 'The assigned program has changed.' using errcode = '40001';
    end if;

    previous_program := studio_program_private.snapshot(program);
    -- Leave the row ID and all client-owned fields intact. The existing source check on
    -- client_workout_layout ignores edits associated with a different assigned workout set.
    if p_program <> previous_program then
        update public.client_programs as assigned
        set program_title = p_program ->> 'title', program_summary = p_program ->> 'summary',
            workouts = p_program -> 'workouts'
        where assigned.id = program.id
        returning * into program;
    end if;
    next_revision := studio_program_private.revision(program);

    insert into studio_program_private.transfers (
        link_id, idempotency_key, program_hash, revision, previous_program
    ) values (
        link.id, p_idempotency_key, program_hash, next_revision, previous_program
    ) returning transfers.assignment_id into assignment_id;
    return jsonb_build_object('assignment_id', assignment_id, 'revision', next_revision, 'replayed', false);
end;
$$;

create function public.studio_program_link_candidates() returns jsonb
language sql stable set search_path = '' as $$ select studio_program_private.client_candidates(); $$;

create function public.studio_program_links() returns jsonb
language sql stable set search_path = '' as $$ select studio_program_private.owner_links(); $$;

create function public.create_studio_program_link(p_client_id uuid, p_trainer_label text) returns jsonb
language sql set search_path = '' as $$ select studio_program_private.create_link(p_client_id, p_trainer_label); $$;

create function public.revoke_studio_program_link(p_link_id uuid) returns boolean
language sql set search_path = '' as $$ select studio_program_private.revoke_link(p_link_id); $$;

create function public.studio_program_transfer_state(p_token_hash text) returns jsonb
language sql set search_path = '' as $$ select studio_program_private.transfer_state(p_token_hash); $$;

create function public.studio_program_transfer_apply(
    p_token_hash text, p_idempotency_key text, p_expected_revision text, p_program jsonb
) returns jsonb language sql set search_path = '' as $$
    select studio_program_private.transfer_apply(p_token_hash, p_idempotency_key, p_expected_revision, p_program);
$$;

revoke all on all functions in schema studio_program_private from public, anon, authenticated, service_role;
revoke all on function public.studio_program_link_candidates(), public.studio_program_links(),
    public.create_studio_program_link(uuid, text), public.revoke_studio_program_link(uuid),
    public.studio_program_transfer_state(text), public.studio_program_transfer_apply(text, text, text, jsonb)
    from public, anon, authenticated, service_role;

grant execute on function studio_program_private.client_candidates(), studio_program_private.owner_links(),
    studio_program_private.create_link(uuid, text), studio_program_private.revoke_link(uuid),
    public.studio_program_link_candidates(), public.studio_program_links(),
    public.create_studio_program_link(uuid, text), public.revoke_studio_program_link(uuid)
    to authenticated;

grant execute on function studio_program_private.transfer_state(text),
    studio_program_private.transfer_apply(text, text, text, jsonb),
    public.studio_program_transfer_state(text), public.studio_program_transfer_apply(text, text, text, jsonb)
    to service_role;
