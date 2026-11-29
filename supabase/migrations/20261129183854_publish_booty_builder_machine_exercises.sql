-- The exercise library defaults new entries to pending approval.
update public.exercise_library as exercise
set is_approved = true,
    updated_at = now()
where exercise.name in (
    'Standing Hip Thrust Machine',
    'Sliding Reverse Lunge Machine',
    'Selectorized Back Extension',
    'Standing Hip Abduction Machine',
    'Standing Hip Adduction Machine',
    'Machine Deadlift',
    'Machine Step-Up',
    'Pendulum Hip Press',
    'Multi-Angle Glute Press'
  )
  and exercise.equipment = 'machine'
  and exercise.is_active
  and not exercise.is_approved
  and exercise.demo_url is not null
  and exists (
    select 1 from unnest(exercise.aliases) as alias
    where alias like 'Booty Builder %'
  );
