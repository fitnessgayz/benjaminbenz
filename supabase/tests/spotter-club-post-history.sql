begin;

insert into auth.users (id, email, email_confirmed_at) values
    ('00000000-0000-4000-8000-000000000401', 'board-author@example.invalid', now()),
    ('00000000-0000-4000-8000-000000000402', 'board-reader@example.invalid', now());
insert into spotter_private.profiles (user_id, preferences, zip, gender, waiver_version) values
    ('00000000-0000-4000-8000-000000000401', '{"name":"Author"}', '94103', 'woman', 'spotter-waiver-v1'),
    ('00000000-0000-4000-8000-000000000402', '{"name":"Reader"}', '94110', 'man', 'spotter-waiver-v1');

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000401","role":"authenticated"}', true);
select public.spotter_accept_club_waiver_and_join('running', 'spotter-club-waiver-v1', 'us-place-0667000');
reset role;

insert into spotter_private.local_club_posts (id, author_id, club_id, city_id, body, created_at, hidden_at, deleted_at)
select ('10000000-0000-4000-8000-' || lpad(number::text, 12, '0'))::uuid,
    '00000000-0000-4000-8000-000000000401', 'running',
    case when number = 1 then 'us-place-0653000' else 'us-place-0667000' end,
    case when number <> 3 then 'Post ' || number end, '2025-01-01T10:00:00Z',
    case when number = 2 then now() end, case when number = 3 then now() end
from generate_series(1, 47) number;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000402","role":"authenticated"}', true);
do $$
declare
    city constant text := 'us-place-0667000';
    page jsonb;
    history jsonb;
begin
    assert not has_function_privilege('anon', 'public.spotter_older_club_posts(text,timestamptz,uuid,text)', 'execute');
    begin
        perform public.spotter_older_club_posts('running', '2025-02-01T10:00:00Z', gen_random_uuid(), city);
        raise exception 'Nonmember could page through the board.';
    exception when insufficient_privilege then null;
    end;

    assert public.spotter_accept_club_waiver_and_join('running', 'spotter-club-waiver-v1', city);
    page := public.spotter_club_posts('running', city);
    assert jsonb_array_length(page) = 40 and page #>> '{0,body}' = 'Post 47' and page #>> '{39,body}' = 'Post 8';
    history := public.spotter_older_club_posts('running', (page #>> '{39,created_at}')::timestamptz,
        (page #>> '{39,id}')::uuid, city);
    assert jsonb_array_length(history) = 4 and history #>> '{0,body}' = 'Post 7' and history #>> '{3,body}' = 'Post 4',
        'A new member can read earlier posts, except posts from other boards or removed posts.';
    assert public.spotter_older_club_posts('running', (history #>> '{3,created_at}')::timestamptz,
        (history #>> '{3,id}')::uuid) = '[]'::jsonb, 'A missing explicit city uses the member’s default board.';
end;
$$;

reset role;
rollback;
