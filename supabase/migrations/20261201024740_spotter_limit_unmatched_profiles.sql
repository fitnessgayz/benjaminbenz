-- Limit profile data before a mutual Spotter match while preserving owner access.
alter table spotter_private.profile_details
    add column activities text not null default '' check (char_length(activities) <= 240);

create or replace function spotter_private.profile_payload(profile spotter_private.profiles, own boolean)
returns jsonb language sql stable set search_path = '' as $$
    select case when own then
        profile.preferences || jsonb_build_object(
            'zip', profile.zip, 'gender', profile.gender, 'active', profile.active, 'clubs_only', profile.clubs_only
        )
    else
        (case when access.is_matched then
            profile.preferences - array['gym_name', 'other_gym', 'search_area', 'radius']
        else
            -- Keep empty legacy keys for older native decoders without exposing their values.
            jsonb_build_object(
                'name', coalesce(profile.preferences ->> 'name', ''),
                'availability', coalesce(nullif(profile.preferences -> 'availability', 'null'::jsonb), '[]'::jsonb),
                'preferences', coalesce(nullif(profile.preferences -> 'preferences', 'null'::jsonb), '[]'::jsonb),
                'goals', coalesce(nullif(profile.preferences -> 'goals', 'null'::jsonb), '[]'::jsonb),
                'level', coalesce(profile.preferences ->> 'level', ''),
                'about', '', 'gym', '', 'frequency', ''
            )
        end)
            || jsonb_build_object('id', profile.user_id,
                'gender', case when access.is_matched then profile.gender else 'undisclosed' end)
            || coalesce((
                select jsonb_build_object('portrait_path', photo.path)
                from spotter_private.profile_photos photo
                join storage.objects object on object.bucket_id = 'spotter-profile-photos'
                    and object.name = photo.path and object.owner_id = photo.member_id::text
                where photo.member_id = profile.user_id and photo.slot = 0
                    and spotter_private.photo_is_public_to_member((select auth.uid()), photo)
            ), '{}'::jsonb)
    end
    from (
        select spotter_private.accepted_connection((select auth.uid()), profile.user_id) as is_matched
    ) access;
$$;

create or replace function spotter_private.profile_details_payload(viewer uuid, member uuid)
returns jsonb language sql stable set search_path = '' as $$
    select jsonb_build_object(
        'body_type', case when access.is_owner or access.is_accepted
            then coalesce(details.body_type, '') else '' end,
        'supplements', case when access.is_owner or access.is_accepted
            then coalesce(details.supplements, '') else '' end,
        'current_program', case when access.is_owner or access.is_accepted
            then coalesce(details.current_program, '') else '' end,
        'shared_stats', case when access.is_owner or access.is_accepted
            then coalesce(details.shared_stats, '{}'::jsonb) else '{}'::jsonb end,
        'height_inches', case when access.is_owner or (details.share_measurements and access.is_accepted)
            then details.height_inches end,
        'weight_lb', case when access.is_owner or (details.share_measurements and access.is_accepted)
            then details.weight_lb end,
        'share_measurements', case when access.is_owner then coalesce(details.share_measurements, false) end,
        'availability_schedule', coalesce(details.availability_schedule, '[]'::jsonb),
        'gym_names', case when access.is_owner or (access.is_accepted and details.share_gyms)
            then coalesce(details.gym_names, '[]'::jsonb) else '[]'::jsonb end,
        'share_gyms', case when access.is_owner then coalesce(details.share_gyms, false) else false end,
        'activities', case when access.is_owner or access.is_accepted
            then coalesce(details.activities, '') else '' end,
        'joined_clubs', case when access.is_owner or access.is_accepted then coalesce((
            select jsonb_agg(clubs.label order by clubs.label)
            from (
                select distinct concat_ws(' ', city.name,
                    case club.id when 'running' then 'Run Club' when 'swimming' then 'Swim Club'
                        else initcap(replace(club.id, '_', ' ')) end) as label
                from spotter_private.local_club_memberships membership
                join spotter_private.local_club_catalog club on club.id = membership.club_id
                left join spotter_private.club_cities city on city.id = membership.city_id
                where membership.member_id = member and exists (
                    select 1 from spotter_private.current_club_memberships(
                        membership.city_id, membership.training_zip, member, membership.club_id
                    )
                )
            ) clubs
        ), '[]'::jsonb) else '[]'::jsonb end,
        'photos', coalesce((
            select jsonb_agg(jsonb_build_object(
                'slot', photo.slot, 'path', photo.path,
                'status', case when community_private.viewer_can_see_content('spotter_photo', photo.upload_id::text)
                               then photo.status else 'rejected' end
            ) order by photo.slot)
            from spotter_private.profile_photos photo
            join storage.objects object on object.bucket_id = 'spotter-profile-photos'
                and object.name = photo.path and object.owner_id = photo.member_id::text
            where photo.member_id = member and photo.status in ('pending', 'approved', 'rejected')
                and (viewer = member or spotter_private.photo_is_public_to_member(viewer, photo))
        ), '[]'::jsonb)
    )
    from (values (member)) subject(user_id)
    left join spotter_private.profile_details details on details.member_id = subject.user_id
    cross join lateral (
        select viewer = member as is_owner, spotter_private.accepted_connection(viewer, member) as is_accepted
    ) access;
$$;

-- Keep legacy callers compatible, and save the new field in the same transaction as other edits.
create function spotter_private.save_profile_details_with_activities(
    p_body_type text, p_supplements text, p_current_program text, p_shared_stats jsonb,
    p_height_inches integer, p_weight_lb numeric, p_share_measurements boolean,
    p_availability_schedule jsonb, p_gym_names jsonb, p_share_gyms boolean, p_activities text
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.account_id();
    clean_activities text;
begin
    if p_activities is not null then
        clean_activities := spotter_private.clean_text(regexp_replace(p_activities, '[[:space:]]+', ' ', 'g'), 240);
    end if;

    perform spotter_private.save_profile_details(
        p_body_type, p_supplements, p_current_program, p_shared_stats, p_height_inches, p_weight_lb,
        p_share_measurements, p_availability_schedule, p_gym_names, p_share_gyms
    );
    if p_activities is not null then
        update spotter_private.profile_details set activities = clean_activities where member_id = actor;
    end if;
    return spotter_private.profile_details_payload(actor, actor);
end;
$$;

create function public.spotter_save_profile_details_with_activities(
    p_body_type text, p_supplements text, p_current_program text, p_shared_stats jsonb,
    p_height_inches integer, p_weight_lb numeric, p_share_measurements boolean,
    p_availability_schedule jsonb, p_gym_names jsonb, p_share_gyms boolean, p_activities text default null
) returns jsonb
language sql set search_path = '' as $$
    select spotter_private.save_profile_details_with_activities(
        p_body_type, p_supplements, p_current_program, p_shared_stats, p_height_inches, p_weight_lb,
        p_share_measurements, p_availability_schedule, p_gym_names, p_share_gyms, p_activities
    );
$$;

revoke execute on function
    spotter_private.save_profile_details_with_activities(text, text, text, jsonb, integer, numeric, boolean, jsonb, jsonb, boolean, text),
    public.spotter_save_profile_details_with_activities(text, text, text, jsonb, integer, numeric, boolean, jsonb, jsonb, boolean, text)
from public, anon, authenticated, service_role;
grant execute on function
    spotter_private.save_profile_details_with_activities(text, text, text, jsonb, integer, numeric, boolean, jsonb, jsonb, boolean, text),
    public.spotter_save_profile_details_with_activities(text, text, text, jsonb, integer, numeric, boolean, jsonb, jsonb, boolean, text)
to authenticated;
