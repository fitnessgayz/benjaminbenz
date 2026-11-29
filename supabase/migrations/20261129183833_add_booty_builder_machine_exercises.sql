-- Manufacturer demos: https://bootybuilder.com/how-to-use-the-booty-builder/
insert into public.exercise_library
  (name, aliases, primary_muscle, secondary_muscles, equipment, difficulty, movement_pattern,
   default_reps, default_rest_seconds, substitution_group, demo_url, instructions, sort_order)
values
  ('Standing Hip Thrust Machine',
   array['Booty Builder Standing Hip Thrust', 'Booty Builder Selectorized Standing Hip Thrust'],
   'glutes', array['hamstrings'], 'machine', 'beginner', 'hip_extension',
   '8-12', 90, 'hip_extension', 'https://www.youtube.com/watch?v=nDRdod5ETSs',
   'Position the pad across your hips and take the handles. Hinge slightly, then drive your hips forward until you stand tall. Lower under control.', 475),
  ('Sliding Reverse Lunge Machine',
   array['Booty Builder Reverse Lunge Machine', 'Booty Builder Reverse Sliding Lunge'],
   'quads', array['glutes', 'hamstrings'], 'machine', 'intermediate', 'single_leg_squat',
   '8-12 each', 90, 'single_leg_squat', 'https://www.youtube.com/watch?v=zBwHcEa0PcM',
   'Plant your front foot on the fixed platform and place your other foot on the slider. Glide back into a lunge, then push through the front foot to return.', 435),
  ('Selectorized Back Extension',
   array['Booty Builder Selectorized Back Extension', 'Booty Builder Back Extension'],
   'glutes', array['hamstrings', 'back'], 'machine', 'beginner', 'hip_extension',
   '10-15', 75, 'hip_extension', 'https://www.youtube.com/watch?v=OXKF2jtjJ5Y',
   'Adjust the hip pad so you can hinge freely. Lower your torso with control, then straighten at the hips until your torso and legs line up.', 515),
  ('Standing Hip Abduction Machine',
   array['Booty Builder Standing Abductor', 'Booty Builder Selectorized Standing Abductor', 'Booty Builder Standing Hip Abduction'],
   'glutes', array[]::text[], 'machine', 'beginner', 'hip_abduction',
   '12-15', 60, 'hip_abduction', 'https://www.youtube.com/watch?v=d_blgROsAik',
   'Take the handles and brace your torso. Press outward against the pads in a comfortable range, then return slowly.', 535),
  ('Standing Hip Adduction Machine',
   array['Booty Builder Standing Hip Adduction', 'Booty Builder Selectorized Standing Hip Adduction'],
   'adductors', array[]::text[], 'machine', 'beginner', 'hip_adduction',
   '12-15', 60, 'hip_adduction', 'https://www.youtube.com/watch?v=l8vSo9CMSmM',
   'Adjust the machine to a comfortable starting stance. Hold the supports, draw your legs inward against the resistance, and control the return.', 545),
  ('Machine Deadlift',
   array['Booty Builder Selectorized Deadlift', 'Booty Builder Deadlift', 'Booty Builder Deadlift/Split Squat (Deadlift)'],
   'glutes', array['hamstrings', 'quads', 'back'], 'machine', 'intermediate', 'hinge',
   '8-12', 90, 'hinge', 'https://www.youtube.com/watch?v=XfXFyGch1F8',
   'Set the handle height for a comfortable start. Grip the handles, brace, and stand by driving through your feet and extending your hips. Lower under control.', 455),
  ('Machine Step-Up',
   array['Booty Builder Selectorized Step-Up', 'Booty Builder Step-Up Machine'],
   'quads', array['glutes', 'hamstrings'], 'machine', 'intermediate', 'single_leg_squat',
   '8-12 each', 75, 'single_leg_squat', 'https://www.youtube.com/watch?v=YjTp2g8x-lg',
   'Adjust the step and shoulder pads. Place one foot fully on the step and drive through that leg to stand, then lower with control.', 438),
  ('Pendulum Hip Press',
   array['Booty Builder Selectorized Pendulum Hip Press', 'Booty Builder Pendulum Hip Press'],
   'glutes', array['quads', 'hamstrings'], 'machine', 'beginner', 'squat',
   '8-12', 90, 'squat', 'https://www.youtube.com/watch?v=gkzdEvabaP8',
   'Adjust the seat and footplate so your back stays supported. Press through your feet and lower until you reach a depth you can control.', 425),
  ('Multi-Angle Glute Press',
   array['Booty Builder Selectorized Multi-Angle Glute Press', 'Booty Builder Multi-Angle Glute Press'],
   'glutes', array['hamstrings'], 'machine', 'intermediate', 'hip_extension',
   '10-15 each', 75, 'hip_extension', 'https://www.youtube.com/watch?v=zBf8VdU4Alo',
   'Adjust the support for the side you are training. Brace and drive the working leg through the selected angle, then return slowly.', 527)
on conflict (lower(name)) do nothing;

-- Add brand terms to existing entries so programs and logged sets keep their current exercise.
with brand_matches(name, aliases, video_id) as (
  values
    ('Hip Thrust Machine', array['Booty Builder', 'Booty Builder Hip Thrust', 'Booty Builder Hip Thrust Machine',
       'Booty Builder V8', 'Booty Builder Platinum V4', 'Booty Builder Dual Hip Thrust'], '0xfdeCBwoYw'),
    ('Belt Squat', array['Booty Builder Belt Squat'], 'Z4Cd2HNfhA0'),
    ('V-squat', array['Booty Builder V Squat', 'Booty Builder V-Squat'], 'eDsn2yiwXZs'),
    ('Glute Kickback Machine', array['Booty Builder Selectorized Kick Back', 'Booty Builder Kickback', 'Booty Builder Glute Kickback'], '2UQ15qXPIk4'),
    ('Hip Abduction Machine', array['Booty Builder Selectorized 3D Multi-Abductor', 'Booty Builder 3D Multi-Abductor'], 'yYYfaQ0hTs4'),
    ('Leg Press', array['Booty Builder Leg Press', 'Booty Builder Multi Leg Press'], 't4lNIRtOI2Q'),
    ('Hack Squat', array['Booty Builder Hack Squat', 'Booty Builder Multi Leg Press/Hack Squat'], 't4lNIRtOI2Q'),
    ('Glute Machine Bulgarian Split Squat', array['Booty Builder Split Squat', 'Booty Builder Deadlift/Split Squat (Split Squat)'], 'q7jyxdJAr48')
)
update public.exercise_library as exercise
set aliases = exercise.aliases || array(
      select brand_alias
      from unnest(brand_matches.aliases) as brand_alias
      where not exists (
        select 1 from unnest(exercise.aliases) as existing_alias
        where lower(existing_alias) = lower(brand_alias)
      )
    ),
    demo_url = coalesce(exercise.demo_url, 'https://www.youtube.com/watch?v=' || brand_matches.video_id),
    equipment = case when exercise.name = 'V-squat' and exercise.equipment = 'other'
      then 'machine' else exercise.equipment end,
    updated_at = now()
from brand_matches
where lower(exercise.name) = lower(brand_matches.name)
  and exercise.is_active and exercise.is_approved
  and (
    exercise.demo_url is null
    or (exercise.name = 'V-squat' and exercise.equipment = 'other')
    or exists (
      select 1 from unnest(brand_matches.aliases) as brand_alias
      where not exists (
        select 1 from unnest(exercise.aliases) as existing_alias
        where lower(existing_alias) = lower(brand_alias)
      )
    )
  );
