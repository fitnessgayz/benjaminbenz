do $$
declare
    image_root constant text := 'https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/';
    updated_count integer;
begin
    -- Match the unique catalog names, including when the seed migration generates fresh IDs.
    with artwork(name, previous_path, new_path, extra_aliases) as (
        values
            (
                'Machine Deadlift',
                null::text,
                'anatomy/2026-11-29/booty-builder-deadlift.webp',
                array['Deadlift (BootyBuilder)', 'Deadlift (Booty Builder)', 'BootyBuilder Deadlift']
            ),
            (
                'Glute Machine Bulgarian Split Squat',
                'anatomy/2026-11-21/glute-machine-bulgarian-split-squat.webp',
                'anatomy/2026-11-29/booty-builder-split-squat.webp',
                array['Split Squat (BootyBuilder)', 'Split Squat (Booty Builder)', 'BootyBuilder Split Squat']
            ),
            (
                'Hip Thrust Machine',
                'anatomy/2026-11-21/hip-thrust-machine.webp',
                'anatomy/2026-11-29/booty-builder-hip-thrust.webp',
                array['Hip Thrust (BootyBuilder)', 'Hip Thrust (Booty Builder)', 'BootyBuilder Hip Thrust']
            ),
            (
                'Machine Step-Up',
                null,
                'anatomy/2026-11-29/booty-builder-step-up.webp',
                array['Step-Up Machine', 'Step-Up Machine (BootyBuilder)', 'Step-Up Machine (Booty Builder)',
                      'BootyBuilder Step-Up Machine']
            ),
            (
                'Pendulum Hip Press',
                null,
                'anatomy/2026-11-29/booty-builder-pendulum-hip-press.webp',
                array['Pendulum Hip Press (BootyBuilder)', 'Pendulum Hip Press (Booty Builder)',
                      'Pendum Hip Press (BootyBuilder)', 'Pendum Hip Press (Booty Builder)',
                      'BootyBuilder Pendulum Hip Press', 'BootyBuilder Pendum Hip Press', 'Booty Builder Pendum Hip Press']
            )
    )
    update public.exercise_library as exercise
    set image_url = image_root || artwork.new_path,
        aliases = exercise.aliases || array(
            select candidate.name
            from unnest(artwork.extra_aliases) with ordinality as candidate(name, position)
            where not exists (
                select 1
                from unnest(exercise.aliases) as existing(name)
                where lower(existing.name) = lower(candidate.name)
            )
            order by candidate.position
        ),
        updated_at = case
            when exercise.image_url is distinct from (image_root || artwork.new_path) then now()
            else exercise.updated_at
        end
    from artwork
    where exercise.name = artwork.name
        and exercise.equipment = 'machine'
        and exercise.is_active
        and exercise.is_approved
        and (
            exercise.image_url is null
            or exercise.image_url = image_root || artwork.previous_path
            or exercise.image_url = image_root || artwork.new_path
        );

    get diagnostics updated_count = row_count;
    if updated_count <> 5 then
        raise exception 'Expected to map artwork for five Booty Builder exercises, found %', updated_count;
    end if;
end;
$$;
