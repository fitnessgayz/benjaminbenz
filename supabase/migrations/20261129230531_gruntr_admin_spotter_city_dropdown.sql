-- Keep one directory query for both city search and exact city selection.
create function spotter_private.owner_spotter_user_page(
    p_city_query text, p_city_id text, p_limit integer, p_after_city text, p_after_name text, p_after_id uuid
) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
    search text := btrim(regexp_replace(lower(left(coalesce(p_city_query, ''), 100)), '[,[:space:]]+', ' ', 'g'));
    page_size integer := least(greatest(coalesce(p_limit, 50), 1), 100);
begin
    perform spotter_private.require_gruntr_owner();
    if num_nonnulls(p_after_city, p_after_name, p_after_id) not in (0, 3) then
        raise exception 'Use the complete Spotter directory cursor.' using errcode = '22023';
    end if;

    return (
        with users as (
            select profile.user_id as id,
                coalesce(nullif(btrim(profile.preferences ->> 'name'), ''), 'Spotter member') as display_name,
                coalesce(city.id, 'unassigned') as city_id,
                coalesce(city.name, 'City not available') as city_name,
                city.region as city_region,
                city.country as city_country,
                profile.active,
                profile.clubs_only,
                profile.accepted_at,
                -- The city ID breaks ties between identically named locations.
                (case when city.id is null then '1' else concat_ws(
                    chr(31), '0', lower(city.name), lower(city.region), lower(city.country), city.id
                ) end) collate "C" as city_key
            from spotter_private.profiles profile
            left join spotter_private.training_zip_cities mapping on mapping.zip = profile.zip
            left join spotter_private.club_cities city on city.id = mapping.city_id
        ), candidates as (
            select users.*, lower(display_name) collate "C" as name_key
            from users
            where (p_city_id is null or city_id = p_city_id)
                and (search = '' or strpos(lower(concat_ws(' ', city_name, city_region, city_country)), search) > 0)
                and (p_after_id is null or (city_key, lower(display_name) collate "C", id)
                    > (p_after_city, p_after_name, p_after_id))
            order by city_key, name_key, id
            limit page_size + 1
        ), numbered as (
            select candidates.*, row_number() over (order by city_key, name_key, id) as position
            from candidates
        )
        select jsonb_build_object(
            'users', coalesce(jsonb_agg(jsonb_build_object(
                'id', id, 'display_name', display_name, 'city_id', city_id, 'city_name', city_name,
                'city_region', city_region, 'city_country', city_country,
                'active', active, 'clubs_only', clubs_only, 'accepted_at', accepted_at
            ) order by position) filter (where position <= page_size), '[]'::jsonb),
            'next_cursor', case when count(*) > page_size then (
                select jsonb_build_object('city', city_key, 'name', name_key, 'id', id)
                from numbered where position = page_size
            ) end
        )
        from numbered
    );
end;
$$;

-- Keep the earlier text-search endpoint compatible with cached Admin pages.
create or replace function spotter_private.owner_spotter_users(
    p_city_query text, p_limit integer, p_after_city text, p_after_name text, p_after_id uuid
) returns jsonb language sql stable set search_path = '' as $$
    select spotter_private.owner_spotter_user_page(
        p_city_query, null, p_limit, p_after_city, p_after_name, p_after_id
    );
$$;

create function public.gruntr_admin_spotter_users_in_city(
    p_city_id text default null, p_limit integer default 50,
    p_after_city text default null, p_after_name text default null, p_after_id uuid default null
) returns jsonb language sql stable set search_path = '' as $$
    select spotter_private.owner_spotter_user_page(
        null, p_city_id, p_limit, p_after_city, p_after_name, p_after_id
    );
$$;

-- Keep the picker focused on locations with profiles or club activity.
create function spotter_private.owner_spotter_city_options() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
    perform spotter_private.require_gruntr_owner();
    return (
        with locations as (
            select coalesce(mapping.city_id, 'unassigned') as id
            from spotter_private.profiles profile
            left join spotter_private.training_zip_cities mapping on mapping.zip = profile.zip
            union
            select coalesce(membership.city_id, 'legacy-unmapped')
            from spotter_private.local_club_memberships membership
            where membership.city_id is not null or not exists (
                select 1 from spotter_private.training_zip_cities mapping where mapping.zip = membership.training_zip
            )
            union
            select post.city_id from spotter_private.owner_club_posts post
        ), labels as (
            select city.id, city.name, city.region, city.country
            from spotter_private.owner_group_locations city
            join locations on locations.id = city.id
            union all
            select id, 'City not available', null, null
            from locations where id = 'unassigned'
        )
        select coalesce(jsonb_agg(jsonb_build_object(
            'id', id, 'name', name, 'region', region, 'country', country
        ) order by (id in ('unassigned', 'legacy-unmapped')), name, region, country, id), '[]'::jsonb)
        from labels
    );
end;
$$;

create function public.gruntr_admin_spotter_city_options() returns jsonb
language sql stable set search_path = '' as $$
    select spotter_private.owner_spotter_city_options();
$$;

revoke all on function spotter_private.owner_spotter_user_page(text, text, integer, text, text, uuid),
    spotter_private.owner_spotter_city_options(), public.gruntr_admin_spotter_city_options(),
    public.gruntr_admin_spotter_users_in_city(text, integer, text, text, uuid) from public, anon, authenticated;
grant execute on function spotter_private.owner_spotter_user_page(text, text, integer, text, text, uuid),
    spotter_private.owner_spotter_city_options(), public.gruntr_admin_spotter_city_options(),
    public.gruntr_admin_spotter_users_in_city(text, integer, text, text, uuid) to authenticated;
