create function spotter_private.local_club_post_page(
    p_club text, p_city_id text, p_before_at timestamptz, p_before_id uuid
) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
    actor uuid := spotter_private.club_account();
    area record;
begin
    select * into area from spotter_private.club_area(actor, p_city_id);
    perform spotter_private.require_club_membership(actor, p_club, area.city_id, area.legacy_zip);
    return coalesce((
        select jsonb_agg(jsonb_build_object(
            'id', post.id, 'author_name', post.author_name, 'body', post.body,
            'created_at', post.created_at, 'mine', post.author_id = actor
        ) order by post.created_at desc, post.id desc)
        from (
            select candidate.id, candidate.author_id, candidate.body, candidate.created_at,
                author.preferences ->> 'name' as author_name
            from spotter_private.local_club_posts candidate
            join spotter_private.profiles author on author.user_id = candidate.author_id
            where candidate.club_id = p_club and candidate.deleted_at is null and candidate.hidden_at is null
                and (candidate.city_id = area.city_id or candidate.training_zip = area.legacy_zip)
                and ((p_before_at is null and p_before_id is null) or
                     (candidate.created_at, candidate.id) < (p_before_at, p_before_id))
                and spotter_private.club_post_visible_in_area(actor, candidate, area.city_id, area.legacy_zip)
            order by candidate.created_at desc, candidate.id desc
            limit 40
        ) post
    ), '[]'::jsonb);
end;
$$;

create or replace function spotter_private.list_local_club_posts(p_club text, p_city_id text) returns jsonb
language sql stable set search_path = '' as $$
    select spotter_private.local_club_post_page(p_club, p_city_id, null, null);
$$;

create function public.spotter_older_club_posts(
    p_club text, p_before_at timestamptz, p_before_id uuid, p_city_id text default null
) returns jsonb
language sql stable set search_path = '' as $$
    select spotter_private.local_club_post_page(p_club, p_city_id, p_before_at, p_before_id);
$$;

revoke all on function spotter_private.local_club_post_page(text, text, timestamptz, uuid),
    public.spotter_older_club_posts(text, timestamptz, uuid, text) from public, anon, authenticated;
grant execute on function spotter_private.local_club_post_page(text, text, timestamptz, uuid),
    public.spotter_older_club_posts(text, timestamptz, uuid, text) to authenticated;
