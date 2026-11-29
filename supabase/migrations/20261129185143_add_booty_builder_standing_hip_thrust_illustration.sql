do $$
declare
    artwork_url constant text := 'https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/anatomy/2026-11-29/booty-builder-standing-hip-thrust.webp';
    extra_aliases constant text[] := array[
        'Standing Hip Thrust (BootyBuilder)',
        'Standing Hip Thrust (Booty Builder)',
        'Standing Hip Thrust Machine (BootyBuilder)',
        'Standing Hip Thrust Machine (Booty Builder)',
        'BootyBuilder Standing Hip Thrust'
    ];
    updated_count integer;
begin
    update public.exercise_library as exercise
    set image_url = artwork_url,
        aliases = exercise.aliases || array(
            select candidate.name
            from unnest(extra_aliases) with ordinality as candidate(name, position)
            where not exists (
                select 1
                from unnest(exercise.aliases) as existing(name)
                where lower(existing.name) = lower(candidate.name)
            )
            order by candidate.position
        ),
        updated_at = case
            when exercise.image_url is distinct from artwork_url then now()
            else exercise.updated_at
        end
    where exercise.name = 'Standing Hip Thrust Machine'
        and exercise.equipment = 'machine'
        and exercise.is_active
        and exercise.is_approved
        and (exercise.image_url is null or exercise.image_url = artwork_url);

    get diagnostics updated_count = row_count;
    if updated_count <> 1 then
        raise exception 'Expected to map artwork for Standing Hip Thrust Machine, found % eligible rows', updated_count;
    end if;
end;
$$;
