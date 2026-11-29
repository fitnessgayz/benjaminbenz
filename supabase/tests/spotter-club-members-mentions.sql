begin;

insert into auth.users (id, email, email_confirmed_at) values
    ('00000000-0000-4000-8000-000000000411', 'directory-avery@example.invalid', now()),
    ('00000000-0000-4000-8000-000000000412', 'directory-jordan@example.invalid', now()),
    ('00000000-0000-4000-8000-000000000413', 'directory-riley@example.invalid', now()),
    ('00000000-0000-4000-8000-000000000414', 'directory-sam@example.invalid', now());
insert into spotter_private.profiles (user_id, preferences, zip, gender, waiver_version) values
    ('00000000-0000-4000-8000-000000000411', '{"name":"Avery"}', '94103', 'woman', 'spotter-waiver-v1'),
    ('00000000-0000-4000-8000-000000000412', '{"name":"Jordan Lee"}', '94103', 'man', 'spotter-waiver-v1'),
    ('00000000-0000-4000-8000-000000000413', '{"name":"Riley"}', '94110', 'man', 'spotter-waiver-v1'),
    ('00000000-0000-4000-8000-000000000414', '{"name":"Sam"}', '94612', 'woman', 'spotter-waiver-v1');
insert into spotter_private.profile_photos (upload_id, member_id, slot, status) values
    ('10000000-0000-4000-8000-000000000411', '00000000-0000-4000-8000-000000000412', 0, 'approved'),
    ('10000000-0000-4000-8000-000000000412', '00000000-0000-4000-8000-000000000412', 1, 'approved'),
    ('10000000-0000-4000-8000-000000000413', '00000000-0000-4000-8000-000000000413', 0, 'approved');
insert into storage.objects (bucket_id, name, owner_id)
select 'spotter-profile-photos', photo.path, photo.member_id::text
from spotter_private.profile_photos photo
where photo.upload_id in ('10000000-0000-4000-8000-000000000411', '10000000-0000-4000-8000-000000000412', '10000000-0000-4000-8000-000000000413');

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000412","role":"authenticated"}', true);
select public.spotter_accept_club_waiver_and_join('running', 'spotter-club-waiver-v1', 'us-place-0667000');
select public.spotter_post_to_club('running', '10000000-0000-4000-8000-000000000415', 'Welcome runners!', 'us-place-0667000');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000413","role":"authenticated"}', true);
select public.spotter_accept_club_waiver_and_join('running', 'spotter-club-waiver-v1', 'us-place-0667000');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000414","role":"authenticated"}', true);
select public.spotter_accept_club_waiver_and_join('running', 'spotter-club-waiver-v1', 'us-place-0653000');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000411","role":"authenticated"}', true);
do $$
declare
    city constant text := 'us-place-0667000';
    target constant uuid := '00000000-0000-4000-8000-000000000412';
    post_id constant uuid := '10000000-0000-4000-8000-000000000416';
    portrait constant text := target::text || '/10000000-0000-4000-8000-000000000411.jpg';
    members jsonb;
    post jsonb;
begin
    assert not has_function_privilege('anon', 'public.spotter_club_members(text,text,text,integer)', 'execute');
    assert not has_table_privilege('authenticated', 'spotter_private.club_post_mentions', 'select');
    begin
        perform public.spotter_club_members('running', city);
        raise exception 'Nonmember accessed directory.';
    exception when insufficient_privilege then null;
    end;

    assert public.spotter_accept_club_waiver_and_join('running', 'spotter-club-waiver-v1', city);
    members := public.spotter_club_members('running', city);
    assert jsonb_array_length(members) = 3;
    assert public.spotter_club_members('running', city, 'jOr') = jsonb_build_array(
        jsonb_build_object('id', target, 'name', 'Jordan Lee', 'portrait_path', portrait));
    assert public.spotter_club_members('running', city, '%') = '[]'::jsonb;
    assert public.spotter_club_members('running', city, 'riley') #> '{0,portrait_path}' = 'null'::jsonb;
    assert public.spotter_club_members('running', city, '', 2) #>> '{0,name}' = 'Riley';
    post := public.spotter_club_posts('running', city) -> 0;
    assert post #>> '{author,portrait_path}' = portrait and post ->> 'author_name' = 'Jordan Lee';
    assert not spotter_private.can_download_photo(target || '/10000000-0000-4000-8000-000000000412.jpg', target::text);

    begin
        perform public.spotter_post_to_club_with_mentions('running', post_id, '@Sam Friday?',
            '[{"id":"00000000-0000-4000-8000-000000000414","label":"Sam"}]', city);
        raise exception 'Out-of-board tag succeeded.';
    exception when invalid_parameter_value then null;
    end;
    assert jsonb_array_length(public.spotter_club_posts('running', city)) = 1, 'A failed tag never publishes the post.';
    assert public.spotter_post_to_club_with_mentions('running', post_id, '@Jordan Lee Friday?',
        jsonb_build_array(jsonb_build_object('id', target, 'label', 'Jordan Lee')), city);
    post := public.spotter_club_posts('running', city) -> 0;
    assert post -> 'mentions' = jsonb_build_array(jsonb_build_object('id', target, 'name', 'Jordan Lee'));
end;
$$;

reset role;
update spotter_private.profiles set preferences = '{"name":"Jordy"}' where user_id = '00000000-0000-4000-8000-000000000412';
insert into community_private.member_blocks (blocker_id, blocked_id) values
    ('00000000-0000-4000-8000-000000000411', '00000000-0000-4000-8000-000000000412');
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000411","role":"authenticated"}', true);
do $$
declare
    city constant text := 'us-place-0667000';
    post_id constant uuid := '10000000-0000-4000-8000-000000000416';
begin
    assert public.spotter_post_to_club_with_mentions('running', post_id, '@Jordan Lee Friday?',
        '[{"id":"00000000-0000-4000-8000-000000000412","label":"Jordan Lee"}]', city);
    assert public.spotter_club_members('running', city, 'jordy') = '[]'::jsonb;
    assert jsonb_array_length(public.spotter_club_posts('running', city)) = 1;
    assert public.spotter_club_posts('running', city) #> '{0,mentions}' = '[]'::jsonb;
end;
$$;
reset role;
do $$
begin
    assert (select count(*) from spotter_private.club_post_mentions
        where post_id = '10000000-0000-4000-8000-000000000416'
            and member_id = '00000000-0000-4000-8000-000000000412') = 1, 'Retry preserves the original tag.';
end;
$$;
rollback;
