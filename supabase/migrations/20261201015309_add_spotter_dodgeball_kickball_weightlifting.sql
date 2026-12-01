do $migration$
begin
    lock table spotter_private.local_club_catalog in share row exclusive mode;

    insert into spotter_private.local_club_catalog (id, position)
    select proposed.id, tail.position + proposed.sort_offset
    from (values ('dodgeball', 1), ('kickball', 2), ('weightlifting', 3)) proposed(id, sort_offset)
    cross join (
        select coalesce(max(position), 0) as position
        from spotter_private.local_club_catalog
    ) tail
    on conflict (id) do nothing;
end;
$migration$;
