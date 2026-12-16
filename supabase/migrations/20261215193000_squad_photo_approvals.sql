-- Squad photos need coach approval before other members can see them.
-- Additive only: this does not change the existing Squad profile functions.
-- Clients ask community_approved_avatar_paths which saved paths may be shown.
create table if not exists community_private.squad_photo_reviews (
  path text primary key check (char_length(path) between 3 and 300),
  user_id uuid not null references auth.users (id) on delete cascade,
  display_name text check (display_name is null or char_length(display_name) <= 80),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'replaced')),
  submitted_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid references auth.users (id) on delete set null
);

create index if not exists squad_photo_reviews_pending_idx
  on community_private.squad_photo_reviews (submitted_at)
  where status = 'pending';
create index if not exists squad_photo_reviews_user_idx
  on community_private.squad_photo_reviews (user_id, submitted_at desc);

alter table community_private.squad_photo_reviews enable row level security;
revoke all on community_private.squad_photo_reviews from public, anon, authenticated;

-- Photos already shared before this change stay visible.
insert into community_private.squad_photo_reviews (path, user_id, status, submitted_at, reviewed_at)
select object.name, account.id, 'approved', coalesce(object.created_at, now()), now()
from storage.objects object
join auth.users account on account.id::text = split_part(object.name, '/', 1)
where object.bucket_id = 'community-avatars'
on conflict (path) do nothing;

-- Members submit their own newly uploaded photo for review.
create or replace function public.community_submit_avatar_photo(p_path text, p_display_name text default null)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  member uuid := (select auth.uid());
begin
  if member is null then
    raise exception 'Sign in to share a photo.' using errcode = '42501';
  end if;
  if p_path is null or split_part(p_path, '/', 1) <> member::text or not exists (
    select 1 from storage.objects object
    where object.bucket_id = 'community-avatars' and object.name = p_path
  ) then
    raise exception 'That photo could not be found.' using errcode = '22023';
  end if;

  update community_private.squad_photo_reviews
  set status = 'replaced'
  where user_id = member and status = 'pending' and path <> p_path;

  insert into community_private.squad_photo_reviews (path, user_id, display_name)
  values (p_path, member, nullif(left(btrim(coalesce(p_display_name, '')), 80), ''))
  on conflict (path) do nothing;

  return (select review.status from community_private.squad_photo_reviews review where review.path = p_path);
end;
$$;

-- Returns the paths from the list that are approved. A member always sees their own photo.
create or replace function public.community_approved_avatar_paths(p_paths text[])
returns text[]
language sql stable security definer set search_path = ''
as $$
  select coalesce(array_agg(review.path), '{}')
  from community_private.squad_photo_reviews review
  where review.path = any (coalesce(p_paths[1:101], '{}'))
    and (review.status = 'approved' or review.user_id = (select auth.uid()));
$$;

-- A member's own latest photo status, so the app can say "waiting for approval".
create or replace function public.community_my_avatar_photo_status()
returns table (path text, status text, submitted_at timestamptz)
language sql stable security definer set search_path = ''
as $$
  select review.path, review.status, review.submitted_at
  from community_private.squad_photo_reviews review
  where review.user_id = (select auth.uid()) and review.status <> 'replaced'
  order by review.submitted_at desc
  limit 1;
$$;

-- Coach review uses the same owner check as Spotter photo approvals.
create or replace function public.squad_list_pending_photo_reviews()
returns table (path text, user_id uuid, display_name text, submitted_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not coalesce((select spotter_private.can_review_photos()), false) then
    raise exception 'Photo review access required.' using errcode = '42501';
  end if;
  return query
    select review.path, review.user_id, review.display_name, review.submitted_at
    from community_private.squad_photo_reviews review
    where review.status = 'pending'
    order by review.submitted_at
    limit 30;
end;
$$;

create or replace function public.squad_review_photo(p_path text, p_approve boolean)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  changed integer;
begin
  if not coalesce((select spotter_private.can_review_photos()), false) then
    raise exception 'Photo review access required.' using errcode = '42501';
  end if;
  update community_private.squad_photo_reviews
  set status = case when p_approve then 'approved' else 'rejected' end,
      reviewed_at = now(),
      reviewed_by = (select auth.uid())
  where path = p_path and status = 'pending';
  get diagnostics changed = row_count;
  return changed = 1;
end;
$$;

revoke all on function public.community_submit_avatar_photo(text, text),
  public.community_approved_avatar_paths(text[]),
  public.community_my_avatar_photo_status(),
  public.squad_list_pending_photo_reviews(),
  public.squad_review_photo(text, boolean) from public, anon;
grant execute on function public.community_submit_avatar_photo(text, text),
  public.community_approved_avatar_paths(text[]),
  public.community_my_avatar_photo_status(),
  public.squad_list_pending_photo_reviews(),
  public.squad_review_photo(text, boolean) to authenticated;

-- The coach can open pending Squad photos directly (no listing, no signed links).
create or replace function community_private.can_download_squad_review_photo(p_path text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce((select spotter_private.can_review_photos()), false) and exists (
    select 1 from community_private.squad_photo_reviews review
    where review.path = p_path and review.status = 'pending'
  );
$$;
revoke all on function community_private.can_download_squad_review_photo(text) from public, anon;
grant execute on function community_private.can_download_squad_review_photo(text) to authenticated;
grant usage on schema community_private to authenticated;

drop policy if exists "Coach administrator can open pending Squad photos" on storage.objects;
create policy "Coach administrator can open pending Squad photos" on storage.objects
for select to authenticated using (
  bucket_id = 'community-avatars'
  and storage.allow_any_operation(array['object.get_authenticated', 'object.get_authenticated_info'])
  and community_private.can_download_squad_review_photo(name)
);

-- One coach alert per submitted Squad photo.
create or replace function community_private.notify_coach_squad_photo()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  coach_email constant text := 'benjaminbenz.fit@gmail.com';
  coach_id uuid;
begin
  if new.status <> 'pending' then
    return new;
  end if;
  select account.id into coach_id
  from auth.users account
  where lower(btrim(account.email)) = coach_email and account.deleted_at is null
  order by account.created_at
  limit 1;
  if coach_id is null then
    return new;
  end if;
  insert into public.client_notifications
    (user_id, kind, title, body, web_category, web_url, web_dedupe_key)
  values
    (coach_id, 'general', 'Squad photo needs approval',
     'A Squad photo is ready for review in Photo approvals.',
     'general', '/gruntr-admin.html?tab=approvals', 'squad-photo-approval:' || new.path)
  on conflict (user_id, web_dedupe_key) where web_dedupe_key is not null do nothing;
  return new;
exception when others then
  raise warning 'Squad photo approval notification failed (SQLSTATE %).', sqlstate;
  return new;
end;
$$;
revoke all on function community_private.notify_coach_squad_photo()
  from public, anon, authenticated, service_role;

drop trigger if exists squad_notify_coach_photo on community_private.squad_photo_reviews;
create trigger squad_notify_coach_photo
after insert on community_private.squad_photo_reviews
for each row execute function community_private.notify_coach_squad_photo();
