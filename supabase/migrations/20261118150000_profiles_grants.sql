-- New tables in this project are not exposed to the API automatically.
-- RLS decides WHICH rows; GRANT decides whether the role may touch the table at all.
-- Both are needed. (The update grant for full_name/phone already exists.)
grant select on public.profiles to authenticated;
