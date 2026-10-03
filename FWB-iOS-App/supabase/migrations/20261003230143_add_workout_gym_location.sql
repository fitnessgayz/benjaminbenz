alter table public.client_workout_logs
  add column if not exists gym_name text;

comment on column public.client_workout_logs.gym_name is
  'Gym selected once before a client workout. Repeated on each set for location-specific machine history; null preserves older logs.';
