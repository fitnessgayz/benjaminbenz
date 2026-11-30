-- The profile reads only the signed-in client's own current coach display.
-- Keep the legacy assignment tables private to coaches and the owner.
create function trainer_workspace_private.client_profile_coach() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
    actor_email text;
    assignment jsonb;
    coach_name text;
    studio_name text;
begin
    if auth.jwt() ->> 'client_id' is not null then
        raise exception 'Open GRUNTR directly to view your coach.' using errcode = '42501';
    end if;
    actor_email := trainer_workspace_private.require_verified_email();
    if actor_email = 'benjaminbenz.fit@gmail.com' or public.is_coach_admin() then return null; end if;

    assignment := trainer_workspace_private.my_assignment();
    if assignment is not null then
        coach_name := assignment ->> 'trainer_name';
        studio_name := assignment ->> 'studio_name';
    elsif to_regclass('public.training_coach_client_assignments') is not null
        and to_regclass('public.training_coaches') is not null
        and (
            select p.membership_type in ('personal_training', 'online_training')
                and p.account_type is distinct from 'beta_tester'
            from public.client_programs p
            where lower(btrim(p.client_email)) = actor_email and p.active and p.client_archived is not true
            order by p.updated_at desc nulls last, p.id limit 1
        ) then
        select label.name, approved.studio_name into coach_name, studio_name
        from public.training_coach_client_assignments a
        join public.training_coaches c on c.coach_user_id = a.coach_user_id and c.is_active
        join auth.users coach on coach.id = c.coach_user_id
        cross join lateral (select trainer_workspace_private.verified_email(coach.id) as email) verified
        left join trainer_workspace_private.trainers approved
            on approved.id = coach.id and approved.enabled and approved.email = verified.email
        left join lateral (
            select label.name from (
                select left(btrim(regexp_replace(candidate.value, '[[:cntrl:]]', '', 'g')), 100) as name,
                    candidate.position
                from unnest(array[
                    approved.display_name, coach.raw_user_meta_data ->> 'full_name',
                    coach.raw_user_meta_data ->> 'display_name', coach.raw_user_meta_data ->> 'name',
                    case when verified.email = 'benjaminbenz.fit@gmail.com' then 'Benjamin' end
                ]) with ordinality candidate(value, position)
            ) label
            where label.name <> '' and label.name !~ '[^[:space:]@]+@[^[:space:]@]+'
                and label.name !~* '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}'
            order by label.position limit 1
        ) label on true
        where a.client_email = actor_email and coach.id <> auth.uid() and verified.email is not null;
    end if;

    if nullif(btrim(coach_name), '') is null or coach_name ~ '[^[:space:]@]+@[^[:space:]@]+'
        or coach_name ~* '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}' then return null; end if;
    if studio_name ~ '[^[:space:]@]+@[^[:space:]@]+'
        or studio_name ~* '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}' then studio_name := null; end if;
    return jsonb_strip_nulls(jsonb_build_object('coach_name', coach_name, 'studio_name', nullif(btrim(studio_name), '')));
end;
$$;

create function public.gruntr_client_profile_coach() returns jsonb
language sql stable security invoker set search_path = '' as $$
    select trainer_workspace_private.client_profile_coach();
$$;

revoke all on function trainer_workspace_private.client_profile_coach(), public.gruntr_client_profile_coach()
    from public, anon, authenticated, service_role;
grant execute on function trainer_workspace_private.client_profile_coach(), public.gruntr_client_profile_coach()
    to authenticated;

-- The existing relationship view includes the same coach display fields.
create or replace function public.gruntr_trainer_my_assignment() returns jsonb
language plpgsql stable security invoker set search_path = '' as $$
begin
    if auth.jwt() ->> 'client_id' is not null then
        raise exception 'Open GRUNTR directly to view your coach.' using errcode = '42501';
    end if;
    return trainer_workspace_private.my_assignment();
end;
$$;
