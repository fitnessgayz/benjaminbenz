-- Group the directory by each profile's training city, independent of club membership.
create function spotter_private.owner_spotter_users(
    p_city_query text, p_limit integer, p_after_city text, p_after_name text, p_after_id uuid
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
            where (search = '' or strpos(lower(concat_ws(' ', city_name, city_region, city_country)), search) > 0)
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

create function public.gruntr_admin_spotter_users(
    p_city_query text default null, p_limit integer default 50,
    p_after_city text default null, p_after_name text default null, p_after_id uuid default null
) returns jsonb language sql stable set search_path = '' as $$
    select spotter_private.owner_spotter_users(p_city_query, p_limit, p_after_city, p_after_name, p_after_id);
$$;

revoke all on function spotter_private.owner_spotter_users(text, integer, text, text, uuid),
    public.gruntr_admin_spotter_users(text, integer, text, text, uuid) from public, anon, authenticated;
grant execute on function spotter_private.owner_spotter_users(text, integer, text, text, uuid),
    public.gruntr_admin_spotter_users(text, integer, text, text, uuid) to authenticated;
