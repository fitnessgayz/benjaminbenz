-- Verify invitation and trainer authorization in a disposable database.
begin;

insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
    ('f1a85a10-1066-4b6f-89c0-84184a211101', 'benjaminbenz.fit@gmail.com', now(), '{}'::jsonb),
    ('f1a85a10-1066-4b6f-89c0-84184a211102', 'trainer-one@example.invalid', now(), '{}'::jsonb),
    ('f1a85a10-1066-4b6f-89c0-84184a211103', 'trainer-two@example.invalid', now(), '{}'::jsonb),
    ('f1a85a10-1066-4b6f-89c0-84184a211104', 'new-client@example.invalid', now(), '{"full_name":"New Client"}'::jsonb),
    ('f1a85a10-1066-4b6f-89c0-84184a211105', 'other-client@example.invalid', now(), '{}'::jsonb),
    ('f1a85a10-1066-4b6f-89c0-84184a211106', 'unverified@example.invalid', null, '{}'::jsonb)
on conflict (id) do nothing;

create function pg_temp.use_actor(p_id uuid, p_email text) returns void
language sql as $$
    select set_config('request.jwt.claims', jsonb_build_object('sub', p_id, 'email', p_email, 'role', 'authenticated')::text, true);
$$;

set local role anon;
do $$
begin
    assert not has_function_privilege(current_user, 'public.gruntr_trainer_home()', 'execute');
    assert not has_function_privilege(current_user, 'public.gruntr_trainer_identity()', 'execute');
    assert not has_function_privilege(current_user, 'public.gruntr_trainer_invite_preview(text)', 'execute');
end;
$$;
reset role;

set local role authenticated;

do $$
declare
    owner_id constant uuid := 'f1a85a10-1066-4b6f-89c0-84184a211101';
    trainer_one constant uuid := 'f1a85a10-1066-4b6f-89c0-84184a211102';
    trainer_two constant uuid := 'f1a85a10-1066-4b6f-89c0-84184a211103';
    client_id constant uuid := 'f1a85a10-1066-4b6f-89c0-84184a211104';
    other_id constant uuid := 'f1a85a10-1066-4b6f-89c0-84184a211105';
    unverified_id constant uuid := 'f1a85a10-1066-4b6f-89c0-84184a211106';
    first_invite jsonb;
    second_invite jsonb;
    cancelled_invite jsonb;
    unverified_invite jsonb;
    assignment_id uuid;
    reassign_id uuid;
begin
    perform pg_temp.use_actor(trainer_one, 'trainer-one@example.invalid');
    begin
        perform public.gruntr_trainer_home();
        raise exception 'Unapproved trainer entered workspace';
    exception when insufficient_privilege then null; end;

    begin
        perform public.gruntr_trainer_identity();
        raise exception 'Unapproved account read trainer identity';
    exception when insufficient_privilege then null; end;

    begin
        perform public.gruntr_owner_set_trainer('trainer-one@example.invalid', 'Trainer One', 'Studio', true);
        raise exception 'User approved themselves';
    exception when insufficient_privilege then null; end;

    begin
        perform id from trainer_workspace_private.assignments;
        raise exception 'Authenticated role could read assignment table directly';
    exception when insufficient_privilege then null; end;

    perform pg_temp.use_actor(owner_id, 'benjaminbenz.fit@gmail.com');
    perform public.gruntr_owner_set_trainer('trainer-one@example.invalid', 'Trainer One', 'Studio', true);
    perform public.gruntr_owner_set_trainer('trainer-two@example.invalid', 'Trainer Two', '', true);

    perform pg_temp.use_actor(trainer_one, 'trainer-one@example.invalid');
    assert public.gruntr_trainer_identity() = jsonb_build_object(
        'id', trainer_one, 'display_name', 'Trainer One', 'studio_name', 'Studio'
    );
    first_invite := public.gruntr_trainer_create_invite('NEW-CLIENT@example.invalid');
    cancelled_invite := public.gruntr_trainer_create_invite('cancelled@example.invalid');
    unverified_invite := public.gruntr_trainer_create_invite('unverified@example.invalid');

    assert jsonb_array_length(public.gruntr_trainer_home()->'clients') = 0;
    assert jsonb_array_length(public.gruntr_trainer_home()->'invites') = 3;

    perform pg_temp.use_actor(trainer_two, 'trainer-two@example.invalid');
    assert not public.gruntr_trainer_cancel_invite((cancelled_invite->>'id')::uuid);
    second_invite := public.gruntr_trainer_create_invite('new-client@example.invalid');

    perform pg_temp.use_actor(trainer_one, 'trainer-one@example.invalid');
    assert public.gruntr_trainer_cancel_invite((cancelled_invite->>'id')::uuid);

    perform pg_temp.use_actor(other_id, 'other-client@example.invalid');
    begin
        perform public.gruntr_trainer_invite_preview(first_invite->>'token');
        raise exception 'An invite purchaser with a different email revealed invite details';
    exception when insufficient_privilege then null; end;

    perform pg_temp.use_actor(other_id, 'new-client@example.invalid');
    begin
        perform public.gruntr_trainer_accept_invite(first_invite->>'token');
        raise exception 'A stale email claim accepted an invite on behalf of a different verified account';
    exception when insufficient_privilege then null; end;

    perform pg_temp.use_actor(unverified_id, 'unverified@example.invalid');
    begin
        perform public.gruntr_trainer_accept_invite(unverified_invite->>'token');
        raise exception 'Unverified client accepted a valid invitation';
    exception when insufficient_privilege then null; end;

    perform pg_temp.use_actor(client_id, 'new-client@example.invalid');
    assert (public.gruntr_trainer_invite_preview(first_invite->>'token')->>'trainer_name') = 'Trainer One';
    assignment_id := (public.gruntr_trainer_accept_invite(first_invite->>'token')->>'assignment_id')::uuid;
    assert (public.gruntr_trainer_my_assignment()->>'id')::uuid = assignment_id;
    assert (public.gruntr_trainer_my_assignment()->>'program_id') is not null;

    begin
        perform public.gruntr_trainer_accept_invite(first_invite->>'token');
        raise exception 'Invite redeemed twice';
    exception when insufficient_privilege then null; end;

    begin
        perform public.gruntr_trainer_accept_invite(second_invite->>'token');
        raise exception 'Client linked two primary trainers';
    exception when unique_violation then null; end;

    perform pg_temp.use_actor(trainer_two, 'trainer-two@example.invalid');
    assert jsonb_array_length(public.gruntr_trainer_home()->'clients') = 0;
    assert not public.gruntr_trainer_end_assignment(assignment_id);

    perform pg_temp.use_actor(trainer_one, 'trainer-one@example.invalid');
    assert (public.gruntr_trainer_home()->'clients'->0->>'id')::uuid = client_id;
    assert (public.gruntr_trainer_home()->'clients'->0->>'assignment_id')::uuid = assignment_id;
    assert (public.gruntr_trainer_home()->'clients'->0->>'display_name') = 'New Client';

    perform pg_temp.use_actor(client_id, 'new-client@example.invalid');
    assert public.gruntr_trainer_end_assignment(assignment_id);
    assert public.gruntr_trainer_my_assignment() is null;
    reassign_id := (public.gruntr_trainer_accept_invite(second_invite->>'token')->>'assignment_id')::uuid;

    perform pg_temp.use_actor(trainer_one, 'trainer-one@example.invalid');
    assert jsonb_array_length(public.gruntr_trainer_home()->'clients') = 0;

    perform pg_temp.use_actor(owner_id, 'benjaminbenz.fit@gmail.com');
    assert (public.gruntr_owner_trainers()->'assignments'->0->>'id')::uuid = reassign_id;
    perform public.gruntr_owner_set_trainer('trainer-two@example.invalid', 'Trainer Two', null, false);
    assert jsonb_array_length(public.gruntr_owner_trainers()->'assignments') = 0;

    perform pg_temp.use_actor(trainer_two, 'trainer-two@example.invalid');
    begin
        perform public.gruntr_trainer_home();
        raise exception 'Disabled trainer accessed workspace';
    exception when insufficient_privilege then null; end;
end;
$$;

reset role;
rollback;
