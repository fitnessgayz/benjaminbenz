-- Joining groups requires a Spotter profile and group consent. The active flag controls partner matching.
-- Preserve membership visibility and access when a member turns matching off.

CREATE OR REPLACE FUNCTION spotter_private.club_account()
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
    actor uuid := spotter_private.account_id();
begin
    if not exists (
        select 1 from spotter_private.profiles profile
        where profile.user_id = actor
            and spotter_private.profile_is_visible(actor)
    ) then
        raise exception 'Set up Spotter club access first.' using errcode = '42501';
    end if;
    return actor;
end;
$function$;

CREATE OR REPLACE FUNCTION spotter_private.lock_club_actor_zip(p_actor uuid)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
    area text;
begin
    select zip into area from spotter_private.profiles
    where user_id = p_actor and spotter_private.profile_is_visible(p_actor) for update;
    if not found then
        raise exception 'Set up Spotter club access first.' using errcode = '42501';
    end if;
    return area;
end;
$function$;

CREATE OR REPLACE FUNCTION spotter_private.current_club_memberships(p_city_id text, p_legacy_zip text, p_member uuid DEFAULT NULL::uuid, p_club text DEFAULT NULL::text)
 RETURNS SETOF spotter_private.local_club_memberships
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
    select membership.* from spotter_private.local_club_memberships membership
    join spotter_private.profiles profile on profile.user_id = membership.member_id
        and (membership.city_id is not null or profile.zip = membership.training_zip)
    join spotter_private.local_club_waivers waiver on waiver.member_id = membership.member_id
        and waiver.club_id = membership.club_id and waiver.version = spotter_private.current_club_waiver_version()
    where (membership.city_id = p_city_id or (p_city_id is null and membership.training_zip = p_legacy_zip))
        and (p_member is null or membership.member_id = p_member)
        and (p_club is null or membership.club_id = p_club)
        and spotter_private.profile_is_visible(membership.member_id);
$function$;

CREATE OR REPLACE FUNCTION spotter_private.owner_city_memberships(p_city_id text)
 RETURNS TABLE(member_id uuid, club_id text)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
    select membership.member_id, membership.club_id
    from spotter_private.local_club_memberships membership
    join spotter_private.profiles profile on profile.user_id = membership.member_id
    join spotter_private.local_club_waivers waiver on waiver.member_id = membership.member_id
        and waiver.club_id = membership.club_id and waiver.version = spotter_private.current_club_waiver_version()
    where spotter_private.profile_is_visible(profile.user_id)
        and (membership.city_id = p_city_id or (
            p_city_id = 'legacy-unmapped' and membership.city_id is null and profile.zip = membership.training_zip
            and not exists (select 1 from spotter_private.training_zip_cities mapping where mapping.zip = membership.training_zip)
        ));
$function$;

