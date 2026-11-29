update public.exercise_library
set
    image_url = 'https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/anatomy/2026-11-29/jesus-christ-curl.webp',
    updated_at = now()
where id = '16f38a9d-d42e-44db-860c-fd8b6ffeab7f'::uuid
    and image_url = 'https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/anatomy/2026-11-29/jesus-christ-curl.png';
