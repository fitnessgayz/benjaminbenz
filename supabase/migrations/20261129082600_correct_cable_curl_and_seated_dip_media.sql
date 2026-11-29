update public.exercise_library
set
    instructions = 'Set both pulleys high with a D-handle on each side. Step slightly forward into a staggered stance and hold your upper arms out near shoulder height. Keep your elbows in place as you curl the handles toward your temples, palms facing in at the finish. Slowly extend your arms to the start.',
    image_url = 'https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/anatomy/2026-11-29/jesus-christ-curl.webp',
    demo_url = 'https://www.youtube.com/watch?v=YJV2omshaFY',
    updated_at = now()
where id = '16f38a9d-d42e-44db-860c-fd8b6ffeab7f'::uuid
    and name = 'Jesus Christ Curl'
    and image_url = 'https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/anatomy/2026-11-23/jesus-christ-curl.webp';

-- Keep fresh catalogs in sync with the corrected Seated Dip media already in production.
update public.exercise_library
set
    image_url = 'https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/anatomy/2026-11-24/seated-dip-machine.webp',
    motion_url = 'https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/approved/2026-11-24/motion-webp/seated-dip-machine.webp',
    updated_at = now()
where id = '0b03ae4c-6bd4-48be-8158-a9b60ae7dbd9'::uuid
    and name = 'Seated Dip Machine'
    and image_url = 'https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/anatomy/2026-11-21/seated-dip-machine.webp'
    and motion_url = 'https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/approved/2026-11-21/motion-webp/seated-dip-machine-anatomy.webp';
