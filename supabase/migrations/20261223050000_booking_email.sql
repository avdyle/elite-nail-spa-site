-- Optional customer email on booking requests.
drop function if exists public.request_booking(text, text, bigint[], date, int, bigint, text);

create or replace function public.request_booking(
  p_name      text,
  p_phone     text,
  p_services  bigint[],
  p_day       date,
  p_start_min int,
  p_staff_id  bigint default null,
  p_notes     text default null,
  p_email     text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_name   text := btrim(coalesce(p_name, ''));
  v_phone  text := btrim(coalesce(p_phone, ''));
  v_notes  text := nullif(btrim(coalesce(p_notes, '')), '');
  v_email  text := nullif(btrim(coalesce(p_email, '')), '');
  v_digits text := regexp_replace(v_phone, '\D', '', 'g');
  v_n      int;
  v_dur    int;
  v_start  timestamptz;
  v_end    timestamptz;
  v_open   int;
  v_close  int;
  v_closed boolean;
  v_staff  bigint;
  v_staff_name text;
  v_id     uuid;
  v_today  date := (now() at time zone 'America/New_York')::date;
  v_opens  date;
  v_max    int;
  v_floor  date;
begin
  select booking_opens_on, max_days_ahead into v_opens, v_max from public.site_settings where id = 1;
  v_floor := greatest(v_today, coalesce(v_opens, date '2027-01-01'));
  v_max := coalesce(v_max, 365);

  if char_length(v_name) < 1 or char_length(v_name) > 120 then
    raise exception 'invalid_name' using errcode = 'P0001';
  end if;
  if char_length(v_phone) > 30 or char_length(v_digits) not between 10 and 11 then
    raise exception 'invalid_phone' using errcode = 'P0001';
  end if;
  if v_email is not null and (char_length(v_email) > 160 or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') then
    raise exception 'invalid_email' using errcode = 'P0001';
  end if;
  if v_notes is not null and char_length(v_notes) > 500 then
    raise exception 'invalid_notes' using errcode = 'P0001';
  end if;
  if p_services is null or cardinality(p_services) < 1 or cardinality(p_services) > 12 then
    raise exception 'invalid_services' using errcode = 'P0001';
  end if;
  if p_day is null or p_start_min is null or p_start_min % 30 <> 0 then
    raise exception 'invalid_time' using errcode = 'P0001';
  end if;
  if p_day < v_floor or p_day > v_today + v_max then
    raise exception 'date_unavailable' using errcode = 'P0001';
  end if;

  select h.open_min, h.close_min, h.closed into v_open, v_close, v_closed
  from public.business_hours h where h.dow = extract(dow from p_day)::int;
  if v_open is null or v_closed or exists (select 1 from public.closures c where c.on_date = p_day) then
    raise exception 'closed_day' using errcode = 'P0001';
  end if;
  if p_start_min < v_open or p_start_min >= v_close then
    raise exception 'outside_hours' using errcode = 'P0001';
  end if;

  v_start := (p_day::timestamp + make_interval(mins => p_start_min)) at time zone 'America/New_York';
  if v_start <= now() then
    raise exception 'in_the_past' using errcode = 'P0001';
  end if;

  select count(*), coalesce(sum(duration_min), 0)
    into v_n, v_dur
  from public.services
  where id = any (select distinct unnest(p_services)) and active;
  if v_n <> (select count(distinct x) from unnest(p_services) x) then
    raise exception 'invalid_services' using errcode = 'P0001';
  end if;
  v_dur := greatest(30, v_dur);
  v_end := v_start + make_interval(mins => v_dur);

  if (select count(*) from public.booking_contacts c
        join public.bookings b on b.id = c.booking_id
       where regexp_replace(coalesce(c.phone, ''), '\D', '', 'g') = v_digits
         and b.status in ('pending', 'confirmed') and b.starts_at > now() and not b.is_test) >= 5 then
    raise exception 'too_many_requests' using errcode = 'P0001';
  end if;
  if (select count(*) from public.bookings
       where created_at > now() - interval '1 hour' and not is_test) >= 60 then
    raise exception 'too_many_requests' using errcode = 'P0001';
  end if;

  perform pg_advisory_xact_lock(hashtext('booking:' || p_day::text));

  select s.id, s.name into v_staff, v_staff_name
  from public.staff s
  where s.active and s.bookable
    and (p_staff_id is null or s.id = p_staff_id)
    and not exists (select 1 from public.time_off t
                    where t.staff_id = s.id and p_day between t.starts_on and t.ends_on)
    and not exists (select 1 from public.bookings b
                    where b.staff_id = s.id
                      and b.status not in ('cancelled', 'no_show') and not b.is_test
                      and b.starts_at < v_end and v_start < b.ends_at)
  order by s.id
  limit 1;

  if v_staff is null then
    raise exception 'slot_taken' using errcode = 'P0001';
  end if;

  insert into public.bookings (client_name, staff_id, starts_at, ends_at, status, notes)
  values (v_name, v_staff, v_start, v_end, 'pending', v_notes)
  returning id into v_id;

  insert into public.booking_services (booking_id, service_id, price_cents, duration_min)
  select v_id, s.id, s.price_cents, s.duration_min
  from public.services s
  where s.id = any (select distinct unnest(p_services));

  insert into public.booking_contacts (booking_id, phone, email, sms_consent)
  values (v_id, v_phone, v_email, false);

  return jsonb_build_object('id', v_id, 'staff_name', v_staff_name,
                            'day', p_day, 'start_min', p_start_min, 'duration_min', v_dur);
end;
$$;

revoke all on function public.request_booking(text, text, bigint[], date, int, bigint, text, text) from public;
grant execute on function public.request_booking(text, text, bigint[], date, int, bigint, text, text) to anon, authenticated;
