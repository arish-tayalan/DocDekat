-- Fix: the watermark CHECK on public.records let a NULL watermark through.
--
--   check (type not in ('mc','prescription') or watermark = 'SAMPLE – NOT VALID')
--
-- When watermark is NULL, "watermark = '...'" is NULL (not false), and a CHECK only rejects
-- FALSE, so an MC or prescription with no watermark could be inserted directly (for example by an
-- admin or a future bug). The app and issue_record() always set it, so nothing wrong was ever
-- issued, but the database rule must hold on its own. The security test caught it.

do $$
declare
  c record;
begin
  -- The old constraint was unnamed, so find it by what it says.
  for c in
    select conname from pg_constraint
    where conrelid = 'public.records'::regclass and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%watermark%'
  loop
    execute format('alter table public.records drop constraint %I', c.conname);
  end loop;
end;
$$;

alter table public.records
  add constraint records_watermark_required
  check (type not in ('mc', 'prescription') or watermark is not distinct from 'SAMPLE – NOT VALID');
