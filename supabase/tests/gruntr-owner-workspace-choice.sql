begin;

-- This legacy assignment table is provisioned by the native release in production.
create table if not exists public.training_coach_client_assignments (
    client_email text primary key,
    coach_user_id uuid not null references auth.users(id),
    assigned_at timestamptz not null
);

insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
    ('18b210bf-89bd-4928-90df-994af05c0001', 'benjaminbenz.fit@gmail.com', now(), '{"full_name":"Owner Fixture"}'),
    ('18b210bf-89bd-4928-90df-994af05c0002', 'personal-fixture@example.test', now(), '{}'),
    ('18b210bf-89bd-4928-90df-994af05c0003', 'app-only-fixture@example.test', now(), '{}'),
    ('18b210bf-89bd-4928-90df-994af05c0004', 'invited-fixture@example.test', now(), '{}'),
    ('18b210bf-89bd-4928-90df-994af05c0005', 'other-coach-fixture@example.test', now(), '{}'),
    ('18b210bf-89bd-4928-90df-994af05c0006', 'other-client-fixture@example.test', now(), '{}');

insert into public.client_programs (client_email, client_name, program_title, membership_type) values
    ('personal-fixture@example.test', 'Owner client', 'Owner program', 'personal_training'),
    ('app-only-fixture@example.test', 'App-only', 'App program', 'app_access_only'),
    ('other-client-fixture@example.test', 'Other trainer client', 'Other program', 'personal_training');

insert into trainer_workspace_private.trainers (id, email, display_name) values
    ('18b210bf-89bd-4928-90df-994af05c0005', 'other-coach-fixture@example.test', 'Other trainer');
insert into public.training_coach_client_assignments (client_email, coach_user_id, assigned_at) values
    ('personal-fixture@example.test', '18b210bf-89bd-4928-90df-994af05c0001', now() - interval '1 year'),
    ('app-only-fixture@example.test', '18b210bf-89bd-4928-90df-994af05c0001', now());
insert into trainer_workspace_private.assignments (trainer_id, client_id, client_email) values
    ('18b210bf-89bd-4928-90df-994af05c0005', '18b210bf-89bd-4928-90df-994af05c0006', 'other-client-fixture@example.test');

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"18b210bf-89bd-4928-90df-994af05c0001","email":"benjaminbenz.fit@gmail.com"}', true);

do $$
declare
    home jsonb;
    directory jsonb;
begin
    assert public.gruntr_prepare_owner_gcoach(), 'Owner could not open GCoach';
    assert public.gruntr_prepare_owner_gcoach(), 'Opening GCoach twice must be safe';
    home := public.gruntr_trainer_home();
    assert home #>> '{trainer,owner_workspace}' = 'true';
    assert jsonb_array_length(home->'clients') = 1;
    assert home #>> '{clients,0,email}' = 'personal-fixture@example.test';
    assert public.trainer_get_client('18b210bf-89bd-4928-90df-994af05c0002') is not null;
    begin
        perform public.trainer_get_client('18b210bf-89bd-4928-90df-994af05c0006');
        raise exception 'Owner GCoach client read escaped the assigned roster';
    exception when insufficient_privilege then null;
    end;
    directory := public.gruntr_admin_app_users('', null);
    assert jsonb_array_length(directory->'users') = 1;
    assert directory #>> '{users,0,email}' = 'app-only-fixture@example.test';
    assert jsonb_array_length(public.gruntr_admin_app_users('Owner client', null)->'users') = 0;
    assert jsonb_array_length(public.gruntr_admin_gcoach_trainers()) = 1;
    begin
        perform public.gruntr_admin_invite_trainer('invited-fixture@example.test', 'Invited coach', repeat('x', 101));
        raise exception 'An oversized company name was accepted';
    exception when invalid_parameter_value then null;
    end;
    perform public.gruntr_admin_invite_trainer(
        'invited-fixture@example.test', 'Invited coach', '  Eastside Strength  '
    );
end;
$$;

select set_config('request.jwt.claims', '{"sub":"18b210bf-89bd-4928-90df-994af05c0003","email":"app-only-fixture@example.test"}', true);
do $$
begin
    assert not public.gruntr_claim_trainer_access();
    begin
        perform public.gruntr_trainer_set_affiliation('Unapproved member company');
        raise exception 'An app-only member set a trainer affiliation';
    exception when insufficient_privilege then null;
    end;
    begin
        perform public.gruntr_admin_app_users('', null);
        raise exception 'An app-only member read the admin directory';
    exception when insufficient_privilege then null;
    end;
end;
$$;

select set_config('request.jwt.claims', '{"sub":"18b210bf-89bd-4928-90df-994af05c0004","email":"invited-fixture@example.test"}', true);
do $$
begin
    assert public.gruntr_claim_trainer_access();
    assert not public.gruntr_claim_trainer_access(), 'Invitation was replayable';
    assert jsonb_array_length(public.gruntr_trainer_home()->'clients') = 0;
    assert public.gruntr_trainer_home() #>> '{trainer,studio_name}' = 'Eastside Strength';
    assert public.gruntr_trainer_set_affiliation('  Avery Brooks Training  ') = 'Avery Brooks Training';
    assert public.gruntr_trainer_home() #>> '{trainer,studio_name}' = 'Avery Brooks Training';
    assert public.gruntr_trainer_set_affiliation('   ') is null, 'Blank affiliation should clear the field';
    assert public.gruntr_trainer_home() #>> '{trainer,studio_name}' is null;
    assert public.gruntr_trainer_set_affiliation('Independent Coaching') = 'Independent Coaching';
    begin
        perform public.gruntr_prepare_owner_gcoach();
        raise exception 'A trainer could enter owner mode';
    exception when insufficient_privilege then null;
    end;
    begin
        perform public.gruntr_admin_invite_trainer('another@example.test', 'Unauthorized invite');
        raise exception 'A trainer could invite a trainer';
    exception when insufficient_privilege then null;
    end;
    begin
        perform public.trainer_get_client('18b210bf-89bd-4928-90df-994af05c0002');
        raise exception 'Trainer could read the owner client';
    exception when insufficient_privilege then null;
    end;
end;
$$;

reset role;
update public.client_programs set membership_type = 'app_access_only' where client_email = 'personal-fixture@example.test';
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"18b210bf-89bd-4928-90df-994af05c0001","email":"benjaminbenz.fit@gmail.com"}', true);
do $$
begin
    assert jsonb_array_length(public.gruntr_trainer_home()->'clients') = 0;
    assert exists (
        select 1 from jsonb_array_elements(public.gruntr_admin_gcoach_trainers()) trainer
        where trainer->>'email' = 'invited-fixture@example.test' and trainer->>'studio_name' = 'Independent Coaching'
    ), 'Admin should see the trainer’s current company name';
    begin
        perform public.trainer_get_client('18b210bf-89bd-4928-90df-994af05c0002');
        raise exception 'A former personal-training member stayed accessible';
    exception when insufficient_privilege then null;
    end;
end;
$$;

rollback;
