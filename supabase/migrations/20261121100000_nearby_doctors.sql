-- Step 5: nearby doctor search.
--
-- nearby_doctors(lat, lng, radius_km) returns ONLY verified + online doctors within the radius,
-- nearest first (max 30), with exactly the same public columns as the doctor_directory view
-- plus distance_km. No phone, no MMC number, no followup_rate, no raw location.
--
-- It runs as the function owner (security definer) on purpose: patients have no RLS access to
-- the doctors/profiles tables, so the function is the only door, and it only returns the
-- public columns. search_path is locked to '' so nothing can be hijacked.
-- Note: PostGIS order is LONGITUDE, latitude: st_makepoint(lng, lat).

create function public.nearby_doctors(lat double precision, lng double precision, radius_km double precision)
returns table (
  id                uuid,
  full_name         text,
  specialty         text,
  clinic_name       text,
  clinic_address    text,
  clinic_lat        double precision,
  clinic_lng        double precision,
  tier              text,
  rating            numeric,
  avg_reply_minutes numeric,
  is_online         boolean,
  is_sample         boolean,
  distance_km       numeric
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  here extensions.geography;
begin
  if lat is null or lng is null or radius_km is null
     or lat not between -90 and 90 or lng not between -180 and 180
     or radius_km <= 0 or radius_km > 100 then
    raise exception 'Invalid search: lat/lng out of range or radius not between 0 and 100 km';
  end if;

  here := extensions.st_setsrid(extensions.st_makepoint(lng, lat), 4326)::extensions.geography;

  return query
  select
    d.id,
    p.full_name,
    d.specialty,
    d.clinic_name,
    d.clinic_address,
    extensions.st_y(d.location::extensions.geometry),
    extensions.st_x(d.location::extensions.geometry),
    d.tier,
    d.rating,
    d.avg_reply_minutes,
    d.is_online,
    d.is_sample,
    round((extensions.st_distance(d.location, here) / 1000)::numeric, 1)
  from public.doctors d
  join public.profiles p on p.id = d.id
  where d.verified
    and d.is_online
    and d.location is not null
    and extensions.st_dwithin(d.location, here, radius_km * 1000)
  order by extensions.st_distance(d.location, here)
  limit 30;
end;
$$;

-- Only logged-in users may call it (explicit GRANT, as this project requires).
revoke all on function public.nearby_doctors(double precision, double precision, double precision) from public, anon;
grant execute on function public.nearby_doctors(double precision, double precision, double precision) to authenticated;
