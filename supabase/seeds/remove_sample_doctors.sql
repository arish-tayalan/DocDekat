-- Removes ONLY the sample doctors (is_sample = true).
-- Deleting the auth user cascades: auth.users -> profiles -> doctors.
-- Real doctors are never touched.
delete from auth.users
where id in (select id from public.doctors where is_sample);
