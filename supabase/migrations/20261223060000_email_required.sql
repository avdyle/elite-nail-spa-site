-- Customer email is now required when requesting a booking.
-- Rewrites the existing request_booking function so a missing or badly formed email is refused.
do $$
declare
  d text;
  d2 text;
begin
  select pg_get_functiondef(p.oid) into d
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'request_booking';
  d2 := replace(d, 'if v_email is not null and (char_length(v_email) > 160', 'if v_email is null or (char_length(v_email) > 160');
  if d2 = d then
    raise exception 'request_booking was not changed';
  end if;
  execute d2;
end $$;
