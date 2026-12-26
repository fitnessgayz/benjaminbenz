-- Turn back on the 26 exercises that were switched off together on
-- Dec 11, 2026 (11:11 PM PT) outside any migration. Benz said the
-- Chest-Supported Dumbbell Wide Row was not meant to be off.
do $migration$
declare
  restored record;
begin
  for restored in
    select *
    from (values
      ('239fb6ab-d703-41cf-a942-79c670fbcb9b'::uuid, '90/90 Hip Switch'),
      ('299ae64d-0141-43e9-866b-244e5d45a61a'::uuid, 'Adductor Rock-Back'),
      ('b195db09-66c4-48e1-9fa1-bf38b5983b4c'::uuid, 'Adductor rock-back with rotation'),
      ('a393febd-515f-4130-b15e-5ad54f20e0aa'::uuid, 'Alternating Leg Lowers'),
      ('19923bf3-aef0-439a-bc3c-0912e2f27eeb'::uuid, 'Assisted Chest-Focused Dip'),
      ('ad7a4d35-17a5-4750-88a5-9e8ecb66173e'::uuid, 'Assisted Nordic Ham'),
      ('f977fea2-bf5a-4dbb-a54c-d869d759ea3e'::uuid, 'Assisted pull-up or lat pulldown'),
      ('053eb15a-4ba6-4d55-9bb3-fb6f0caea6bf'::uuid, 'ball crunchies'),
      ('b60df0df-72cd-4ad8-8ff0-1b94959e2f1a'::uuid, 'Band Pull-Apart'),
      ('42a28122-c3a1-4f0b-84a5-46f92b631211'::uuid, 'banded hip thrust - feet elevated'),
      ('ba19bfd6-3c10-467d-9b77-b72d86b6014f'::uuid, 'Barbell Curl — arm blaster'),
      ('dab9ae4b-e1d8-46e2-848e-b83fdceac469'::uuid, 'Bench Prayer Lat Stretch'),
      ('bda54417-f14e-45e9-bf7b-a059c763192d'::uuid, 'Bent-knee ankle rocks'),
      ('7f8b696b-0b19-4ab8-9fc6-6327ebd412a1'::uuid, 'Bicep curl (machine)'),
      ('50be474d-5455-4b8e-b94d-27b45516828f'::uuid, 'Body weight tricep dip'),
      ('dcdaefbd-587b-47f2-a256-383d84804c6d'::uuid, 'Cable Crossover'),
      ('fe728bc2-d251-4699-ba51-691d64e54918'::uuid, 'Cable Hip Adduction'),
      ('1460251c-982a-45ad-94ea-6681246fa43e'::uuid, 'Chest dips'),
      ('27bd265e-fa0c-433a-a2f9-7458ef95fd3a'::uuid, 'Chest-Supported Dumbbell Wide Row'),
      ('d2d298f2-f1f1-470e-860e-e26064562334'::uuid, 'Chest-supported rear-delt row'),
      ('803dd302-08af-4bf1-9dc2-e2b0b1563496'::uuid, 'Cool Down Walk'),
      ('eba38d45-8fd2-49a8-8cbe-ea3af6e95418'::uuid, 'Deficit Push-Up'),
      ('9b71f236-de9b-4078-bd18-a84f92d23423'::uuid, 'Dumbbell Supinating Curl'),
      ('ca6279fb-94eb-4855-aa8a-0c78632d6bf3'::uuid, 'Elevated floor bridge'),
      ('785456c6-0fe8-4c7a-8eba-2466871df9ba'::uuid, 'Figure-Four Glute Stretch'),
      ('7082811a-b0eb-4430-b1d7-c3ec8317f817'::uuid, 'Half-Kneeling Ankle Rock')
    ) as exercises(id, name)
  loop
    if not exists (
      select 1 from public.exercise_library where id = restored.id and name = restored.name
    ) then
      raise exception 'Exercise restore precondition failed for %', restored.name;
    end if;

    update public.exercise_library
    set is_active = true, updated_at = now()
    where id = restored.id and name = restored.name and not is_active;
  end loop;
end
$migration$;
