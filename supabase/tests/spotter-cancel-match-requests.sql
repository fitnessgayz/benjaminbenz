-- Run after the Spotter cancellation migration on a disposable database.
begin;

insert into auth.users (id, email, email_confirmed_at) values
    ('00000000-0000-4000-8000-000000000401', 'spotter-cancel-sender@example.invalid', now()),
    ('00000000-0000-4000-8000-000000000402', 'spotter-cancel-recipient@example.invalid', now()),
    ('00000000-0000-4000-8000-000000000403', 'spotter-cancel-other@example.invalid', now());

insert into spotter_private.profiles (user_id, preferences, zip, gender, waiver_version)
select id, '{"name":"Synthetic member", "search_area":"same_zip", "radius":5}',
    '94103', 'undisclosed', 'spotter-waiver-v1'
from auth.users where id in (
    '00000000-0000-4000-8000-000000000401', '00000000-0000-4000-8000-000000000402',
    '00000000-0000-4000-8000-000000000403'
);

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000401","role":"authenticated"}', true);
do $$
declare
    recipient constant uuid := '00000000-0000-4000-8000-000000000402';
    original_request uuid;
    request_id uuid;
begin
    assert public.spotter_connect(recipient);
    original_request := (public.spotter_connections()->0->>'id')::uuid;
    perform set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000402","role":"authenticated"}', true);
    begin
        perform public.spotter_cancel_request(original_request);
        raise exception 'A recipient canceled an incoming request';
    exception when insufficient_privilege then null;
    end;
    assert jsonb_array_length(public.spotter_connections()) = 1;

    perform set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000401","role":"authenticated"}', true);
    assert public.spotter_cancel_request(original_request);
    assert public.spotter_cancel_request(original_request);
    assert public.spotter_connections() = '[]'::jsonb;

    perform set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000402","role":"authenticated"}', true);
    assert public.spotter_connections() = '[]'::jsonb;
    assert not exists (select 1 from public.client_notifications where title = 'New Spotter connection request');

    perform set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000401","role":"authenticated"}', true);
    for attempt in 1..14 loop
        assert public.spotter_connect(recipient);
        request_id := (public.spotter_connections()->0->>'id')::uuid;
        assert request_id <> original_request;
        if attempt <> 14 then
            assert public.spotter_cancel_request(request_id);
        end if;
    end loop;

    perform set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000402","role":"authenticated"}', true);
    begin
        perform public.spotter_respond(original_request, true);
        raise exception 'A stale request was accepted';
    exception when insufficient_privilege then null;
    end;
    assert public.spotter_respond(request_id, true);

    perform set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000401","role":"authenticated"}', true);
    begin
        perform public.spotter_cancel_request(request_id);
        raise exception 'An accepted match was canceled';
    exception when insufficient_privilege then null;
    end;
    assert public.spotter_connections()->0->>'status' = 'accepted';
    begin
        perform public.spotter_connect('00000000-0000-4000-8000-000000000403');
        raise exception 'Canceled sends no longer counted toward the daily limit';
    exception when invalid_parameter_value then null;
    end;
end;
$$;

rollback;
